//
//  StrayScannerTests.swift
//  StrayScannerTests
//
//  Created by Kenneth Blomqvist on 2/27/21.
//  Copyright © 2021 Stray Robots. All rights reserved.
//

import XCTest
import CoreData
import CoreVideo
import simd
@testable import StrayScanner

class FrameTimingTests: XCTestCase {
    /// The video times of the saved frames, for frames that arrive at these times.
    private func videoFrames(_ timestamps: [Double], cameraFps: Int, savedFps: Int) -> [Int] {
        var timing = FrameTiming(cameraFps: cameraFps, savedFps: savedFps)
        return timestamps.compactMap { timing.isDue($0) ? timing.save($0) : nil }
    }

    private func steady(_ fps: Double, seconds: Double) -> [Double] {
        return (0..<Int(fps * seconds)).map { 1000.0 + Double($0) / fps }
    }

    func testSteadyCamera() {
        for fps in [60, 30, 15, 5, 1] {
            let expected = stride(from: 0, to: 600, by: 60 / fps).map { $0 }
            XCTAssertEqual(videoFrames(steady(60, seconds: 10), cameraFps: 60, savedFps: fps), expected)
        }
    }

    func testHotDeviceDeliversHalfOfTheFrames() {
        let frames = videoFrames(steady(30, seconds: 10), cameraFps: 60, savedFps: 30)
        XCTAssertEqual(frames.count, 300)
        // The video still takes 10 seconds.
        XCTAssertEqual(frames.last, 598)
    }

    func testSkippedFramesAreCounted() {
        func skipped(_ timestamps: [Double], savedFps: Int) -> Int {
            var timing = FrameTiming(cameraFps: 60, savedFps: savedFps)
            for timestamp in timestamps where timing.isDue(timestamp) { _ = timing.save(timestamp) }
            return timing.skippedFrames
        }
        XCTAssertEqual(FrameTiming(cameraFps: 60, savedFps: 60).skippedFrames, 0)
        for fps in [60, 30, 15, 5, 1] {
            XCTAssertEqual(skipped(steady(60, seconds: 10), savedFps: fps), 0)
        }
        // A real camera is a little slower than 60 fps. That doesn't add up to skipped frames in a long recording.
        XCTAssertEqual(skipped(steady(59.97, seconds: 600), savedFps: 60), 0)
        XCTAssertEqual(skipped(steady(59.97, seconds: 600), savedFps: 30), 0)
        // The camera delivers only half of the frames.
        XCTAssertEqual(skipped(steady(30, seconds: 10), savedFps: 30), 0)
        XCTAssertEqual(skipped(steady(30, seconds: 10), savedFps: 60), 299)
    }

    func testUnevenTimesNeverRepeatInTheVideo() {
        let timestamps = steady(60, seconds: 10).enumerated().map { $1 + ($0 % 3 == 0 ? 0.005 : -0.005) }
        let frames = videoFrames(timestamps, cameraFps: 60, savedFps: 60)
        XCTAssertEqual(frames.count, 600)
        XCTAssertTrue(zip(frames, frames.dropFirst()).allSatisfy { $0 < $1 })
    }
}

class RecordingFilesTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeMetadata() throws -> RecordingMetadata {
        return RecordingMetadata(
            settings: .init(resolution: "4K", framesPerSecond: 30, photos: true, gps: false),
            videoSize: .init(width: 3840, height: 2160),
            startedAt: Date(timeIntervalSince1970: 0),
            timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 3600)))
    }

    func testMetadataCanBeReadAgain() throws {
        var metadata = try makeMetadata()
        try metadata.write(to: directory)
        XCTAssertEqual(RecordingMetadata.read(from: directory), metadata)

        metadata.durationSeconds = 12.5
        metadata.depthSize = .init(width: 256, height: 144)
        metadata.frames = .init(saved: 370, skipped: 6)
        metadata.photos = .init(saved: 6, size: .init(width: 4224, height: 2376))
        try metadata.write(to: directory)
        XCTAssertEqual(RecordingMetadata.read(from: directory), metadata)
    }

    func testMetadataNamesInTheFile() throws {
        try makeMetadata().write(to: directory)
        let data = try Data(contentsOf: directory.appendingPathComponent("metadata.json"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["format_version"] as? Int, 2)
        XCTAssertEqual(json["started_at"] as? String, "1970-01-01T01:00:00+01:00")
        XCTAssertEqual((json["settings"] as? [String: Any])?["frames_per_second"] as? Int, 30)
        let device = try XCTUnwrap(json["device"] as? [String: String])
        XCTAssertEqual(Set(device.keys), ["model", "system_version"])
        XCTAssertFalse(try XCTUnwrap(device["model"]).isEmpty)
    }

    func testExposureLockInTheMetadata() throws {
        func settings() throws -> [String: Any] {
            let data = try Data(contentsOf: directory.appendingPathComponent("metadata.json"))
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return try XCTUnwrap(json["settings"] as? [String: Any])
        }
        var metadata = try makeMetadata()
        // Like a recording from before this setting was added. It must stay readable.
        try metadata.write(to: directory)
        XCTAssertNil(try settings()["exposure_locked"])
        XCTAssertEqual(RecordingMetadata.read(from: directory), metadata)

        for locked in [true, false] {
            metadata.settings.exposureLocked = locked
            try metadata.write(to: directory)
            XCTAssertEqual(try settings()["exposure_locked"] as? Bool, locked)
            XCTAssertEqual(RecordingMetadata.read(from: directory), metadata)
        }
    }

    func testOldRecordingsHaveNoMetadata() {
        XCTAssertNil(RecordingMetadata.read(from: directory))
    }

    func testAccelerationIsInMetersPerSecondSquared() throws {
        let file = directory.appendingPathComponent("imu.csv")
        let encoder = IMUEncoder(url: file)
        encoder.add(timestamp: 1.0, linear: simd_double3(0.0, 0.5, -1.0), angular: simd_double3(0.1, 0.2, 0.3))
        encoder.done()
        let row = try XCTUnwrap(String(contentsOf: file, encoding: .utf8).split(separator: "\n").last)
        let values = row.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        XCTAssertEqual(values, [1.0, 0.0, 4.903325, -9.80665, 0.1, 0.2, 0.3])
    }
}

/// Times the slowest parts of saving a frame. Only compare results from the same device and build configuration.
class SpeedTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testSavingDepthMaps() throws {
        let map = try makeMap(format: kCVPixelFormatType_DepthFloat32) { (base: UnsafeMutablePointer<Float32>, x: Int, y: Int, stride: Int) in
            // A sloped surface with some texture, because a flat one would be unusually fast to compress.
            base[y * stride + x] = 1.0 + Float32(y) * 0.01 + Float32((x * 7919 + y * 104_729) % 13) * 0.001
        }
        let encoder = DepthEncoder(outDirectory: directory)
        measure {
            for frame in 0..<30 { encoder.encodeFrame(frame: map, frameNumber: frame) }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 30)
    }

    func testSavingConfidenceMaps() throws {
        let map = try makeMap(format: kCVPixelFormatType_OneComponent8) { (base: UnsafeMutablePointer<UInt8>, x: Int, y: Int, stride: Int) in
            base[y * stride + x] = UInt8((x / 16 + y / 16) % 3)
        }
        let encoder = ConfidenceEncoder(outDirectory: directory)
        measure {
            for frame in 0..<30 { encoder.encodeFrame(frame: map, frameNumber: frame) }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 30)
    }

    private func makeMap<T>(format: OSType, fill: (UnsafeMutablePointer<T>, Int, Int, Int) -> Void) throws -> CVPixelBuffer {
        let (width, height) = (256, 192)
        var created: CVPixelBuffer?
        let options = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, options as CFDictionary, &created)
        let buffer = try XCTUnwrap(created)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: T.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer) / MemoryLayout<T>.stride
        for y in 0..<height {
            for x in 0..<width { fill(base, x, y, stride) }
        }
        return buffer
    }
}

class RecordingDetailsTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("photos"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ text: String, to name: String) throws {
        try text.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    func testMostAccurateFixIsShown() throws {
        try write("""
        timestamp, unix_timestamp, latitude, longitude, altitude, ellipsoidal_altitude, horizontal_accuracy, vertical_accuracy
        1.0, 2.0, 10.0, 20.0, , , 30.0,
        2.0, 3.0, 10.5, 20.5, 1.0, 2.0, 4.5, 3.0
        3.0, 4.0, 11.0, 21.0, 1.0, 2.0, 1
        """, to: "gps.csv")
        XCTAssertEqual(RecordingDetails.place(in: directory), RecordingDetails.Place(latitude: 10.5, longitude: 20.5, accuracy: 4.5))
    }

    func testRecordingWithoutGpsAndPhotos() {
        XCTAssertNil(RecordingDetails.place(in: directory))
        XCTAssertEqual(RecordingDetails.countPhotos(in: directory), 0)
    }

    func testSizeCountsAllFolders() throws {
        try write("12345", to: "odometry.csv")
        try write("123", to: "photos/000000.jpg")
        XCTAssertEqual(RecordingSizes.measure(directory), 8)
        XCTAssertEqual(RecordingDetails.countPhotos(in: directory), 1)
        XCTAssertNil(RecordingSizes.measure(directory.appendingPathComponent("missing")))
    }

    func testVideoDescription() {
        XCTAssertEqual(RecordingDetails.videoDescription(size: CGSize(width: 1920, height: 1440), frameRate: 29.97), "2K, 30 fps")
        XCTAssertEqual(RecordingDetails.videoDescription(size: CGSize(width: 640, height: 480), frameRate: 0), "640 × 480")
    }
}

class RecordingNamesTests: XCTestCase {
    private var container: NSPersistentContainer!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUpWithError() throws {
        // The model of the running app, because loading it a second time would make the class of its recordings ambiguous.
        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        container = NSPersistentContainer(name: "Test", managedObjectModel: app.persistentContainer.managedObjectModel)
        let store = NSPersistentStoreDescription()
        store.type = NSInMemoryStoreType
        container.persistentStoreDescriptions = [store]
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        XCTAssertNil(loadError)

        suite = UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
    }

    @discardableResult
    private func addRecording(_ name: String, secondsAgo: Double = 0.0) throws -> Recording {
        let recording = Recording(context: container.viewContext)
        recording.id = UUID()
        recording.name = name
        recording.createdAt = Date(timeIntervalSinceNow: -secondsAgo)
        try container.viewContext.save()
        return recording
    }

    /// The name as it was saved, and not only changed in memory.
    private func savedName(_ recording: Recording) throws -> String? {
        let context = container.newBackgroundContext()
        return try context.performAndWait {
            try XCTUnwrap(context.existingObject(with: recording.objectID) as? Recording).name
        }
    }

    private func nextName() throws -> String {
        return try ScanNames.next(in: container.viewContext, defaults: defaults)
    }

    func testNumbersOfDeletedRecordingsAreNotUsedAgain() throws {
        let recording = try addRecording(nextName())
        XCTAssertEqual(recording.name, "Scan 1")
        container.viewContext.delete(recording)
        try container.viewContext.save()
        XCTAssertEqual(try nextName(), "Scan 2")
    }

    func testNumbersDontRepeatIfTheLastOneWasLost() throws {
        try addRecording("Scan 9")
        try addRecording("Scan 10")
        try addRecording("Scan 99999999999999999999")
        try addRecording("Living room")
        XCTAssertEqual(try nextName(), "Scan 11")
    }

    func testNamesSurviveIfTheLastNumberWasLost() throws {
        let renamed = try addRecording("Living room")
        let numbered = try addRecording("Scan 7")
        try ScanNames.nameOldRecordings(in: container.viewContext, defaults: defaults)
        XCTAssertEqual(try [renamed, numbered].map(savedName), ["Living room", "Scan 7"])
    }

    func testOldRecordingsAreNumberedOldestFirst() throws {
        let newest = try addRecording("Recording 1", secondsAgo: 10.0)
        let oldest = try addRecording("Recording 1", secondsAgo: 30.0)
        let middle = try addRecording("Recovered recording", secondsAgo: 20.0)
        try ScanNames.nameOldRecordings(in: container.viewContext, defaults: defaults)
        XCTAssertEqual(try [oldest, middle, newest].map(savedName), ["Scan 1", "Scan 2", "Scan 3"])
        XCTAssertEqual(try nextName(), "Scan 4")
    }

    func testChangedNamesAreKeptAtTheNextStart() throws {
        let recording = try addRecording("Recording 1")
        try ScanNames.nameOldRecordings(in: container.viewContext, defaults: defaults)
        recording.rename(to: "Recording 5")
        try ScanNames.nameOldRecordings(in: container.viewContext, defaults: defaults)
        XCTAssertEqual(try savedName(recording), "Recording 5")
    }

    func testRenamingSavesTheTrimmedName() throws {
        let recording = try addRecording("Scan 1")
        recording.rename(to: "  Living room\n")
        XCTAssertEqual(recording.displayName, "Living room")
        XCTAssertEqual(try savedName(recording), "Living room")
    }

    func testAnEmptyNameChangesNothing() throws {
        let recording = try addRecording("Scan 1")
        recording.rename(to: "")
        recording.rename(to: "  \n")
        XCTAssertEqual(try savedName(recording), "Scan 1")
    }
}

class TemporaryFilesTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testOnlyFilesOfTheAppAreRemoved() throws {
        let deletedRecording = UUID().uuidString
        let folder = directory.appendingPathComponent(deletedRecording, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["\(deletedRecording)/rgb.mp4", "0123456789.zip", "abcdef0123.zip", "other.zip", "0123456789.zip.part", "system.cache"] {
            try Data([1]).write(to: directory.appendingPathComponent(name))
        }

        let leftovers = TemporaryFiles.leftovers(in: directory)
        XCTAssertEqual(Set(leftovers.map(\.lastPathComponent)), [deletedRecording, "0123456789.zip", "abcdef0123.zip"])

        TemporaryFiles.remove(leftovers)
        let remaining = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(Set(remaining), ["other.zip", "0123456789.zip.part", "system.cache"])
    }

    func testRemovesLeftoversInTheBackground() throws {
        let archive = directory.appendingPathComponent("0123456789.zip")
        try Data([1]).write(to: archive)
        TemporaryFiles.removeLeftovers(in: directory)
        let removed = expectation(for: NSPredicate { _, _ in !FileManager.default.fileExists(atPath: archive.path) }, evaluatedWith: nil)
        wait(for: [removed], timeout: 10.0)
    }

    func testDeletingARecordingFinishesAfterLeavingTheApp() throws {
        let documents = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let folder = documents.appendingPathComponent("test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appendingPathComponent("rgb.mp4"))

        let context = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate).persistentContainer.viewContext
        let recording = Recording(context: context)
        defer { context.delete(recording) }
        recording.rgbFilePath = "\(folder.lastPathComponent)/rgb.mp4"

        let temporary = FileManager.default.temporaryDirectory
        let before = Set(TemporaryFiles.leftovers(in: temporary).map(\.lastPathComponent))
        var begun = 0
        let ended = expectation(description: "The extra time ends")
        recording.deleteFiles(time: BackgroundTime(
            begin: { _ in
                begun += 1
                return UIBackgroundTaskIdentifier(rawValue: 7)
            },
            end: { task in
                XCTAssertEqual(task.rawValue, 7)
                // Not before everything is deleted.
                let left = Set(TemporaryFiles.leftovers(in: temporary).map(\.lastPathComponent))
                XCTAssertEqual(left.subtracting(before), [])
                ended.fulfill()
            }))
        XCTAssertEqual(begun, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        wait(for: [ended], timeout: 10.0)
    }

    func testLargeFilesAreRemovedFirst() throws {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        for name in ["depth", "photos"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let sizes = ["depth/000000.png": 30_000, "photos/000000.jpg": 1_000_000, "photos/000001.jpg": 999_999, "rgb.mp4": 2_000_000]
        for (name, size) in sizes {
            try Data(count: size).write(to: folder.appendingPathComponent(name))
        }

        var removed: [String] = []
        TemporaryFiles.remove([folder]) { file in
            removed.append(file.lastPathComponent)
            try FileManager.default.removeItem(at: file)
        }
        XCTAssertEqual(Set(removed.dropLast()), ["000000.jpg", "rgb.mp4"])
        XCTAssertEqual(removed.count, 3)
        // The rest goes with the folder.
        XCTAssertEqual(removed.last, folder.lastPathComponent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testTheRestIsRemovedIfALargeFileFails() throws {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: 2_000_000).write(to: folder.appendingPathComponent("rgb.mp4"))
        TemporaryFiles.remove([folder]) { file in
            if file.lastPathComponent == "rgb.mp4" { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.removeItem(at: file)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testExtraTimeEndsOnlyOnceIfItRunsOut() throws {
        let archive = directory.appendingPathComponent("0123456789.zip")
        try Data([1]).write(to: archive)
        var expire: (() -> Void)?
        var ended: [Int] = []
        TemporaryFiles.removeInBackground([archive], time: BackgroundTime(
            begin: { expired in
                expire = expired
                return UIBackgroundTaskIdentifier(rawValue: 7)
            },
            end: { ended.append($0.rawValue) }))
        try XCTUnwrap(expire)()
        XCTAssertEqual(ended, [7])

        let removed = expectation(for: NSPredicate { _, _ in !FileManager.default.fileExists(atPath: archive.path) }, evaluatedWith: nil)
        wait(for: [removed], timeout: 10.0)
        // Lets the end of the removal arrive on the main thread.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertEqual(ended, [7])
    }

    func testMissingFolder() {
        XCTAssertEqual(TemporaryFiles.leftovers(in: directory.appendingPathComponent("missing")), [])
    }
}

/// What Apple checks when the app is uploaded.
class AppStoreRequirementsTests: XCTestCase {
    func testPrivacyManifestDeclaresTheUsedAPIs() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let manifest = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)

        let declared = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let reasons = Dictionary(uniqueKeysWithValues: declared.map {
            ($0["NSPrivacyAccessedAPIType"] as? String ?? "", $0["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? [])
        })
        XCTAssertEqual(reasons, [
            "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
            "NSPrivacyAccessedAPICategoryDiskSpace": ["E174.1"],
            "NSPrivacyAccessedAPICategorySystemBootTime": ["35F9.1", "8FFB.1"],
            "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1"]
        ])
    }

    func testExplainsWhyItNeedsEachPermission() throws {
        for key in ["NSCameraUsageDescription", "NSLocationWhenInUseUsageDescription", "NSMotionUsageDescription"] {
            let text = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: key) as? String, key)
            XCTAssertTrue(text.contains("Spolia"), key)
        }
    }

    func testAnswersTheEncryptionQuestion() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "ITSAppUsesNonExemptEncryption") as? Bool, false)
    }
}

class RecordingArchivesTests: XCTestCase {
    private var recordings: URL!
    private var temporary: URL!

    override func setUpWithError() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)", isDirectory: true)
        recordings = directory.appendingPathComponent("recordings", isDirectory: true)
        temporary = directory.appendingPathComponent("temporary", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: recordings.deletingLastPathComponent())
    }

    private func makeRecording(_ name: String) throws -> URL {
        let folder = recordings.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("depth"), withIntermediateDirectories: true)
        try Data(name.utf8).write(to: folder.appendingPathComponent("rgb.mp4"))
        try Data([1, 2, 3]).write(to: folder.appendingPathComponent("depth/000000.png"))
        return folder
    }

    private func temporaryFiles() throws -> [String] {
        return try FileManager.default.contentsOfDirectory(atPath: temporary.path)
    }

    private func assertFails(_ recordings: [URL], freeSpace: Int64? = nil, line: UInt = #line, check: (Error) -> Void) async throws {
        do {
            _ = try await RecordingArchives.create(for: recordings, in: temporary, freeSpace: freeSpace)
            XCTFail("There is no error", line: line)
        } catch {
            check(error)
        }
        XCTAssertEqual(try temporaryFiles(), [], line: line)
    }

    func testOneCompleteFilePerRecording() async throws {
        let folders = try ["bbbbbbbbbb", "aaaaaaaaaa"].map(makeRecording)
        var steps: [Int] = []
        let archives = try await RecordingArchives.create(for: folders, in: temporary, freeSpace: nil) { steps.append($0) }

        XCTAssertEqual(steps, [1, 2])
        XCTAssertEqual(archives.files.map(\.lastPathComponent), ["bbbbbbbbbb.zip", "aaaaaaaaaa.zip"])
        for (file, folder) in zip(archives.files, folders) {
            let data = try Data(contentsOf: file)
            XCTAssertEqual(data.prefix(2), Data("PK".utf8))
            for path in ["rgb.mp4", "depth/000000.png"] {
                XCTAssertNotNil(data.range(of: Data("\(folder.lastPathComponent)/\(path)".utf8)), path)
            }
        }

        // The app finds them at the next start if it is closed now.
        XCTAssertEqual(TemporaryFiles.leftovers(in: temporary).map(\.lastPathComponent), [archives.folder.lastPathComponent])
        archives.remove()
        XCTAssertEqual(try temporaryFiles(), [])
        for folder in folders {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("rgb.mp4").path))
        }
    }

    func testSharesOfTheSameRecordingAreSeparate() async throws {
        let folder = try makeRecording("aaaaaaaaaa")
        let first = try await RecordingArchives.create(for: [folder], in: temporary, freeSpace: nil)
        let second = try await RecordingArchives.create(for: [folder], in: temporary, freeSpace: nil)
        first.remove()
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.files[0].path))
    }

    func testNotEnoughSpace() async throws {
        let folders = try ["aaaaaaaaaa", "bbbbbbbbbb"].map(makeRecording)
        // Both recordings have 26 bytes together.
        try await assertFails(folders, freeSpace: 50_000_025) { XCTAssertTrue($0 is RecordingArchives.NotEnoughSpace, "\($0)") }
        let archives = try await RecordingArchives.create(for: folders, in: temporary, freeSpace: 50_000_026)
        XCTAssertEqual(archives.files.count, 2)
    }

    func testErrorLeavesNothingBehind() async throws {
        let folder = try makeRecording("aaaaaaaaaa")
        try await assertFails([folder, recordings.appendingPathComponent("missing")]) { _ in }
    }

    func testCancelLeavesNothingBehind() async throws {
        let folders = try ["aaaaaaaaaa", "bbbbbbbbbb", "cccccccccc"].map(makeRecording)
        var steps: [Int] = []
        let task = Task { [temporary] in
            _ = try await RecordingArchives.create(for: folders, in: temporary!, freeSpace: nil) { step in
                steps.append(step)
                if step == 2 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        let result = await task.result
        XCTAssertThrowsError(try result.get())
        XCTAssertEqual(steps, [1, 2])
        XCTAssertEqual(try temporaryFiles(), [])
    }

    @MainActor
    private func waitUntil(_ condition: () throws -> Bool, line: UInt = #line) async rethrows {
        for _ in 0..<1000 {
            if try condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("It took too long", line: line)
    }

    @MainActor
    func testShare() async throws {
        let share = RecordingShare()
        share.start([], in: temporary, freeSpace: nil)
        XCTAssertNil(share.progress)

        share.start(try ["aaaaaaaaaa", "bbbbbbbbbb"].map(makeRecording), in: temporary, freeSpace: nil)
        XCTAssertEqual(share.progress, .init(current: 1, total: 2))
        await waitUntil { share.archives != nil }
        XCTAssertNil(share.progress)
        XCTAssertNil(share.error)
        let archives = try XCTUnwrap(share.archives)
        XCTAssertEqual(archives.files.count, 2)

        XCTAssertEqual(try temporaryFiles(), [archives.folder.lastPathComponent])

        share.finish(archives)
        XCTAssertNil(share.archives)
        XCTAssertEqual(try temporaryFiles(), [])
    }

    @MainActor
    func testShareAgainAfterCancel() async throws {
        let share = RecordingShare()
        let folders = try ["aaaaaaaaaa", "bbbbbbbbbb"].map(makeRecording)
        share.start(folders, in: temporary, freeSpace: nil)
        share.cancel()
        XCTAssertNil(share.progress)

        share.start([folders[1]], in: temporary, freeSpace: nil)
        await waitUntil { share.archives != nil }
        XCTAssertEqual(share.archives?.files.map(\.lastPathComponent), ["bbbbbbbbbb.zip"])
        XCTAssertNil(share.error)
        // The files of the cancelled share go away.
        try await waitUntil { try temporaryFiles() == [share.archives?.folder.lastPathComponent] }
    }

    @MainActor
    func testShareShowsErrors() async throws {
        let share = RecordingShare()
        share.start([try makeRecording("aaaaaaaaaa")], in: temporary, freeSpace: 0)
        await waitUntil { share.error != nil }
        XCTAssertNil(share.progress)
        XCTAssertNil(share.archives)
    }
}

class AppVersionTests: XCTestCase {
    func testVersionComesFromTheApp() throws {
        let version = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        XCTAssertEqual(RecordingMetadata.App.current.version, version)
        // Semantic versioning, see docs/releasing.md
        XCTAssertNotNil(version.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression), version)
    }

    func testAboutPageHasItsIcon() {
        XCTAssertNotNil(UIImage(named: "AboutIcon"))
    }
}
