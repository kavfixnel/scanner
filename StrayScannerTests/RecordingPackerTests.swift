//
//  RecordingPackerTests.swift
//  StrayScannerTests
//

import AVFoundation
import CoreData
import XCTest
@testable import StrayScanner

@MainActor
class RecordingPackerTests: XCTestCase {
    private var container: NSPersistentContainer!
    private var defaults: UserDefaults!
    private var suite = UUID().uuidString
    private var temporary: URL!
    private var packer: RecordingPacker!
    /// Makes the names of this test unique, because the files are in the documents of the app.
    private let prefix = "test-" + UUID().uuidString.prefix(8)

    private var context: NSManagedObjectContext { container.viewContext }
    private var documents: URL { RecordingLibrary.documents }

    override func setUp() async throws {
        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        container = NSPersistentContainer(name: "Test", managedObjectModel: app.persistentContainer.managedObjectModel)
        let store = NSPersistentStoreDescription()
        store.type = NSInMemoryStoreType
        container.persistentStoreDescriptions = [store]
        container.loadPersistentStores { _, error in XCTAssertNil(error) }
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-temporary", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        packer = makePacker()
    }

    override func tearDown() async throws {
        await packer.waitUntilDone()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: temporary)
        for name in try documentNames() {
            try? FileManager.default.removeItem(at: documents.appendingPathComponent(name))
        }
    }

    private func makePacker(expired: Bool = false) -> RecordingPacker {
        return RecordingPacker(defaults: defaults, temporary: temporary, time: BackgroundTime(
            begin: { end in
                if expired { end() }
                return UIBackgroundTaskIdentifier(rawValue: 7)
            }, end: { _ in }))
    }

    private func documentNames() throws -> [String] {
        return try FileManager.default.contentsOfDirectory(atPath: documents.path).filter { $0.hasPrefix(prefix) }.sorted()
    }

    /// A recording that is still a folder.
    private func addRecording(_ folder: String, name: String) throws -> Recording {
        let url = documents.appendingPathComponent("\(prefix)-\(folder)", isDirectory: true)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("photos"), withIntermediateDirectories: true)
        try Data("video \(folder)".utf8).write(to: url.appendingPathComponent("rgb.mp4"))
        try Data([1]).write(to: url.appendingPathComponent("photos/000000.jpg"))
        try Data("latitude,longitude,horizontal_accuracy\n10,20,5\n".utf8).write(to: url.appendingPathComponent("gps.csv"))
        let recording = Recording(context: context)
        recording.id = UUID()
        recording.name = "\(prefix) \(name)"
        recording.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        recording.rgbFilePath = "\(url.lastPathComponent)/rgb.mp4"
        recording.depthFilePath = "\(url.lastPathComponent)/depth/"
        try context.save()
        return recording
    }

    private func packAll(freeSpace: Int64? = nil) async {
        packer.packAll(in: context, freeSpace: { freeSpace })
        await packer.waitUntilDone()
    }

    func testEachRecordingBecomesOneFile() async throws {
        let first = try addRecording("a", name: "Attic")
        let second = try addRecording("b", name: "Attic")
        await packAll()
        XCTAssertEqual(try documentNames(), ["\(prefix) Attic (2).zip", "\(prefix) Attic.zip"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temporary.path), [])
        for (recording, folder) in [(first, "a"), (second, "b")] {
            let url = try XCTUnwrap(recording.filesURL())
            XCTAssertEqual(try RecordingFiles(url).data(of: "rgb.mp4"), Data("video \(folder)".utf8))
            // What the app shows stays the same.
            XCTAssertEqual(recording.folderName, "\(prefix)-\(folder)")
            XCTAssertEqual(RecordingDetails.countPhotos(in: url), 1)
            XCTAssertEqual(RecordingDetails.place(in: url), .init(latitude: 10, longitude: 20, accuracy: 5))
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual(attributes[.modificationDate] as? Date, recording.createdAt)
            XCTAssertEqual(RecordingSizes.measure(url), attributes[.size] as? Int64)
            XCTAssertFalse(recording.hasChanges)
        }
    }

    func testStaysAFolderWithoutEnoughSpace() async throws {
        let recording = try addRecording("a", name: "Attic")
        await packAll(freeSpace: 50_000_000)
        XCTAssertEqual(try documentNames(), ["\(prefix)-a"])
        XCTAssertEqual(recording.rgbFilePath, "\(prefix)-a/rgb.mp4")
        // Works once there is.
        await packAll(freeSpace: 60_000_000)
        XCTAssertEqual(try documentNames(), ["\(prefix) Attic.zip"])
    }

    func testWaitsWhileTheCameraIsUsed() async throws {
        _ = try addRecording("a", name: "Attic")
        packer.isPaused = true
        await packAll()
        XCTAssertEqual(try documentNames(), ["\(prefix)-a"])
        packer.isPaused = false
        packer.packAll(in: context, freeSpace: { nil })
        packer.isPaused = true
        await packer.waitUntilDone()
        XCTAssertEqual(try documentNames(), ["\(prefix)-a"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temporary.path), [])
    }

    func testNothingIsLostIfTheTimeInTheBackgroundEnds() async throws {
        let recording = try addRecording("a", name: "Attic")
        packer = makePacker(expired: true)
        await packAll()
        XCTAssertEqual(try documentNames(), ["\(prefix)-a"])
        XCTAssertEqual(recording.rgbFilePath, "\(prefix)-a/rgb.mp4")
    }

    func testDeletedWhilePacking() async throws {
        let recording = try addRecording("a", name: "Attic")
        packer.packAll(in: context, freeSpace: { nil })
        Recording.delete([recording])
        await packer.waitUntilDone()
        XCTAssertEqual(try documentNames(), [])
    }

    func testGoesOnAfterTheAppWasClosedBeforeSaving() async throws {
        let recording = try addRecording("a", name: "Attic")
        let folder = try XCTUnwrap(recording.filesURL())
        try RecordingZip.pack(folder, to: documents.appendingPathComponent("\(prefix) Attic.zip"))
        await packAll()
        XCTAssertEqual(try documentNames(), ["\(prefix) Attic.zip"])
        XCTAssertEqual(recording.filesURL()?.lastPathComponent, "\(prefix) Attic.zip")
    }

    func testRemovesOnlyFoldersThatThePackerLeft() async throws {
        let left = try addRecording("a", name: "Attic")
        let unpacked = try addRecording("b", name: "Barn")
        for recording in [left, unpacked] {
            let folder = try XCTUnwrap(recording.filesURL())
            let zip = RecordingLibrary.zipURL(for: recording.displayName)
            try RecordingZip.pack(folder, to: zip)
            recording.setZip(zip, folder: folder.lastPathComponent)
        }
        // The app was closed before it could remove the first folder. The second one was unpacked by the user.
        defaults.set(["\(prefix)-a"], forKey: "PackedFolders")
        packer.removePackedFolders(in: context)
        XCTAssertEqual(try documentNames(), ["\(prefix) Attic.zip", "\(prefix) Barn.zip", "\(prefix)-b"])
    }

    func testAFolderIsNotRemovedWithoutItsZip() async throws {
        _ = try addRecording("a", name: "Attic")
        defaults.set(["\(prefix)-a"], forKey: "PackedFolders")
        packer.removePackedFolders(in: context)
        XCTAssertEqual(try documentNames(), ["\(prefix)-a"])
    }

    func testRenamingAlsoRenamesTheFile() async throws {
        let recording = try addRecording("a", name: "Attic")
        await packAll()
        recording.rename(to: "\(prefix) Living/room")
        XCTAssertEqual(recording.displayName, "\(prefix) Living/room")
        XCTAssertEqual(try documentNames(), ["\(prefix) Living-room.zip"])
        XCTAssertEqual(try RecordingFiles(XCTUnwrap(recording.filesURL())).data(of: "rgb.mp4"), Data("video a".utf8))
    }

    func testDeletingRemovesTheFile() async throws {
        let recording = try addRecording("a", name: "Attic")
        await packAll()
        Recording.delete([recording])
        XCTAssertEqual(try documentNames(), [])
        XCTAssertEqual(try context.count(for: Recording.fetchRequest()), 0)
    }

    func testDeletedInTheStorageSettings() async throws {
        let deleted = try addRecording("a", name: "Attic")
        let kept = try addRecording("b", name: "Barn")
        await packAll()
        try FileManager.default.removeItem(at: XCTUnwrap(deleted.filesURL()))
        try RecordingLibrary.removeMissing(in: context)
        XCTAssertEqual(try context.fetch(Recording.fetchRequest()), [kept])
        XCTAssertEqual(try documentNames(), ["\(prefix) Barn.zip"])
    }

    func testRenamedInTheFilesApp() async throws {
        let recording = try addRecording("a", name: "Attic")
        await packAll()
        let renamed = documents.appendingPathComponent("\(prefix) other.zip")
        try FileManager.default.moveItem(at: XCTUnwrap(recording.filesURL()), to: renamed)
        try RecordingLibrary.removeMissing(in: context)
        XCTAssertEqual(try context.count(for: Recording.fetchRequest()), 1)
        XCTAssertEqual(recording.filesURL()?.path, renamed.path)
    }

    func testSharingAZipCopiesIt() async throws {
        let recording = try addRecording("a", name: "Attic")
        await packAll()
        let url = try XCTUnwrap(recording.filesURL())
        // Needs no free storage.
        let archives = try await RecordingArchives.create(for: [url], in: temporary, freeSpace: 0)
        XCTAssertEqual(archives.files.map(\.lastPathComponent), ["\(prefix) Attic.zip"])
        XCTAssertEqual(try Data(contentsOf: archives.files[0]), try Data(contentsOf: url))
        archives.remove()
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testFileNames() {
        XCTAssertEqual(RecordingLibrary.fileName(for: "Living room"), "Living room")
        XCTAssertEqual(RecordingLibrary.fileName(for: "a/b:c\nd"), "a-b-c-d")
        XCTAssertEqual(RecordingLibrary.fileName(for: " ..hidden"), "hidden")
        XCTAssertEqual(RecordingLibrary.fileName(for: "..."), "Recording")
        XCTAssertEqual(RecordingLibrary.fileName(for: String(repeating: "🏛", count: 100)), String(repeating: "🏛", count: 50))
    }

    func testVideoPlaysFromInsideTheZip() async throws {
        let recording = try addRecording("a", name: "Attic")
        let folder = try XCTUnwrap(recording.filesURL())
        let file = folder.appendingPathComponent("rgb.mp4")
        try FileManager.default.removeItem(at: file)
        let video = VideoEncoder(file: file, width: 640, height: 480, framesPerSecond: 1)
        var image: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 640, 480, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &image)
        for frame in 0..<3 {
            video.add(frame: VideoEncoderInput(buffer: try XCTUnwrap(image), time: Double(frame)), currentFrame: frame)
        }
        video.finishEncoding()

        let original = try await RecordingFiles.video(in: folder).load(.duration)
        await packAll()
        let url = try XCTUnwrap(recording.filesURL())
        XCTAssertTrue(RecordingFiles.isZip(url))
        let packed = try await RecordingFiles.video(in: url).load(.duration)
        XCTAssertEqual(packed, original)
        let frame = try await AVAssetImageGenerator(asset: RecordingFiles.video(in: url)).image(at: .zero).image
        XCTAssertEqual(CGSize(width: frame.width, height: frame.height), CGSize(width: 640, height: 480))

        let playback = VideoPlayback()
        await playback.load(url)
        XCTAssertEqual(playback.duration, original.seconds, accuracy: 0.01)
        XCTAssertEqual(playback.aspectRatio, 480.0 / 640.0, accuracy: 0.001)
        for _ in 0..<500 where playback.player.currentItem?.status == .unknown {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(playback.player.currentItem?.status, .readyToPlay)
    }
}
