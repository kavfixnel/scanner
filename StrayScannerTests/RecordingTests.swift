//
//  RecordingTests.swift
//  StrayScannerTests
//

import AVFoundation
import CoreLocation
import CoreMotion
import CoreVideo
import ImageIO
import XCTest
@testable import StrayScanner

/// Makes a complete recording from made-up camera data, and checks the files that docs/format.md describes.
class RecordingTests: XCTestCase {
    private static let videoSize = CGSize(width: 640, height: 480)
    private static let intrinsics = simd_float3x3(rows: [
        SIMD3(500.0, 0.0, 320.0), SIMD3(0.0, 501.0, 240.0), SIMD3(0.0, 0.0, 1.0)
    ])

    private struct Frame: CapturedFrame {
        var timestamp: TimeInterval
        var capturedImage: CVPixelBuffer
        var depthMap: CVPixelBuffer?
        var confidenceMap: CVPixelBuffer?
        var cameraTransform: simd_float4x4
        var cameraIntrinsics = RecordingTests.intrinsics
        var lensDistortionCenter: CGPoint? = CGPoint(x: 321.0, y: 241.0)
        var lensDistortionLookupTable: Data?
        var exifData: [String: Any] = [:]
    }

    private class Acceleration: CMAccelerometerData {
        override var timestamp: TimeInterval { 1000.0 }
        override var acceleration: CMAcceleration { CMAcceleration(x: 0.0, y: 0.0, z: -1.0) }
    }

    private class Rotation: CMGyroData {
        override var timestamp: TimeInterval { 1000.001 }
        override var rotationRate: CMRotationRate { CMRotationRate(x: 0.1, y: 0.2, z: 0.3) }
    }

    private var encoder: DatasetEncoder!
    private var directory: URL { encoder.rgbFilePath.deletingLastPathComponent() }

    override func tearDownWithError() throws {
        if let encoder = encoder {
            try? FileManager.default.removeItem(at: encoder.rgbFilePath.deletingLastPathComponent())
        }
        encoder = nil
    }

    private func startRecording(fps: Int = 60, photos: Bool = false, gps: Bool = false) {
        encoder = DatasetEncoder(videoSize: Self.videoSize, cameraFps: 60,
            settings: .init(resolution: "2K", framesPerSecond: fps, photos: photos, gps: gps))
    }

    /// Frames are told apart by their brightness, depth, confidence and position.
    private func makeFrame(_ number: Int, time: TimeInterval) throws -> Frame {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(Float(number), 2.0, 3.0, 1.0)
        return Frame(
            timestamp: time,
            capturedImage: try Self.makeImage(brightness: Self.brightness(number)),
            depthMap: try Self.makeMap(kCVPixelFormatType_DepthFloat32, value: Float32(number + 1)),
            confidenceMap: try Self.makeMap(kCVPixelFormatType_OneComponent8, value: UInt8(number % 3)),
            cameraTransform: transform,
            lensDistortionLookupTable: withUnsafeBytes(of: Float32(number)) { Data($0) })
    }

    private static func brightness(_ number: Int) -> UInt8 {
        return UInt8(30 + number * 40)
    }

    /// Adds a frame and waits until its files are there, because the encoder skips frames that arrive faster than it can save them.
    private func record(_ frame: Frame, savedAs number: Int) {
        encoder.add(frame: frame)
        // This is the last file that is written for a frame.
        let file = directory.appendingPathComponent(String(format: "distortion/%06d.bin", number)).path
        let deadline = Date(timeIntervalSinceNow: 20.0)
        while !FileManager.default.fileExists(atPath: file) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.005)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file), "Frame \(number) was not saved")
    }

    func testCompleteRecording() async throws {
        startRecording(photos: true, gps: true)
        encoder.add(location: CLLocation(coordinate: .init(latitude: 47.5, longitude: 8.5), altitude: 400.0,
            horizontalAccuracy: 5.0, verticalAccuracy: 3.0, timestamp: Date()))
        // The third time is missing, as if the camera had left out a frame.
        let videoFrames = [0, 1, 3, 4, 5]
        for (number, videoFrame) in videoFrames.enumerated() {
            record(try makeFrame(number, time: 1000.0 + Double(videoFrame) / 60.0), savedAs: number)
        }
        XCTAssertTrue(encoder.add(photo: try makeFrame(1, time: 1000.05)))
        encoder.addRawAccelerometer(data: Acceleration())
        encoder.addRawGyroscope(data: Rotation())
        encoder.wrapUp()
        XCTAssertEqual(encoder.status, .allGood)
        XCTAssertFalse(encoder.deleteIfEmpty())

        XCTAssertEqual(try list(), ["camera_matrix.csv", "confidence", "depth", "distortion", "gps.csv", "imu.csv",
            "metadata.json", "odometry.csv", "photos", "photos.csv", "rgb.mp4"])
        let names = (0..<5).map { String(format: "%06d", $0) }
        XCTAssertEqual(try list("depth"), names.map { $0 + ".png" })
        XCTAssertEqual(try list("confidence"), names.map { $0 + ".png" })
        XCTAssertEqual(try list("distortion"), names.map { $0 + ".bin" })
        XCTAssertEqual(try list("photos"), ["000000.jpg"])

        // The video frames, maps and rows with the same number belong together.
        let video = try await readVideo()
        XCTAssertEqual(video.times.count, 5)
        for (time, videoFrame) in zip(video.times, videoFrames) {
            XCTAssertEqual(time, Double(videoFrame) / 60.0, accuracy: 0.001)
        }
        let odometry = try readTable("odometry.csv")
        XCTAssertEqual(odometry.count, 5)
        for number in 0..<5 {
            XCTAssertEqual(video.brightness[number], Double(Self.brightness(number)), accuracy: 12.0)
            let depth = try readPixel("depth/\(names[number]).png")
            XCTAssertEqual(depth.value, (number + 1) * 1000)
            XCTAssertEqual(depth.bits, 16)
            XCTAssertEqual(try readPixel("confidence/\(names[number]).png").value, number % 3)
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("distortion/\(names[number]).bin")),
                withUnsafeBytes(of: Float32(number)) { Data($0) })

            let row = odometry[number]
            XCTAssertEqual(row["frame"], names[number])
            XCTAssertEqual(try value(row["timestamp"]), 1000.0 + Double(videoFrames[number]) / 60.0, accuracy: 1e-6)
            XCTAssertEqual(try ["x", "y", "z"].map { try value(row[$0]) }, [Double(number), 2.0, 3.0])
            // The camera is turned half around the x-axis compared to ARKit.
            XCTAssertEqual(try ["qx", "qy", "qz", "qw"].map { try value(row[$0]) }, [1.0, 0.0, 0.0, 0.0])
            XCTAssertEqual(try ["fx", "fy", "cx", "cy"].map { try value(row[$0]) }, [500.0, 501.0, 320.0, 240.0])
            XCTAssertEqual(try ["distortion_center_x", "distortion_center_y"].map { try value(row[$0]) }, [321.0, 241.0])
        }

        let matrix = try text("camera_matrix.csv").split(separator: "\n").map { line in
            line.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        }
        XCTAssertEqual(matrix, [[500.0, 0.0, 320.0], [0.0, 501.0, 240.0], [0.0, 0.0, 1.0]])

        let imu = try readTable("imu.csv")
        XCTAssertEqual(imu.count, 1)
        XCTAssertEqual(try value(imu[0]["timestamp"]), 1000.001)
        XCTAssertEqual(try value(imu[0]["a_z"]), -9.80665, accuracy: 1e-9)
        XCTAssertEqual(try value(imu[0]["alpha_y"]), 0.2)

        let gps = try readTable("gps.csv")
        XCTAssertEqual(gps.count, 1)
        XCTAssertEqual(try value(gps[0]["latitude"]), 47.5)
        XCTAssertEqual(try value(gps[0]["longitude"]), 8.5)
        XCTAssertEqual(try value(gps[0]["horizontal_accuracy"]), 5.0)
        // On the clock of the camera, which counts from when the device was started.
        XCTAssertEqual(try value(gps[0]["timestamp"]), ProcessInfo.processInfo.systemUptime, accuracy: 60.0)

        let photos = try readTable("photos.csv")
        XCTAssertEqual(photos.count, 1)
        XCTAssertEqual(photos[0]["photo"], "000000")
        XCTAssertEqual(try value(photos[0]["x"]), 1.0)
        XCTAssertEqual(try ["width", "height"].map { try value(photos[0][$0]) }, [640.0, 480.0])
        let photo = try image("photos/000000.jpg")
        XCTAssertEqual([photo.width, photo.height], [640, 480])

        let metadata = try XCTUnwrap(RecordingMetadata.read(from: directory))
        XCTAssertEqual(metadata.videoSize, .init(width: 640, height: 480))
        XCTAssertEqual(metadata.depthSize, .init(width: 256, height: 192))
        XCTAssertEqual(metadata.frames, .init(saved: 5, skipped: 1))
        XCTAssertEqual(metadata.photos, .init(saved: 1, size: .init(width: 640, height: 480)))
        XCTAssertEqual(try XCTUnwrap(metadata.durationSeconds), 5.0 / 60.0, accuracy: 1e-6)

        // The size that is shown while recording counts everything except for the small files that are written at the end.
        let small = FileSizeCounter.size(of: ["metadata.json", "camera_matrix.csv", "photos.csv"].map { directory.appendingPathComponent($0) })
        XCTAssertEqual(encoder.writtenBytes(), try XCTUnwrap(RecordingSizes.measure(directory)) - small)

        let details = await RecordingDetails.load(from: directory)
        await RecordingSizes.shared.forget(directory)
        XCTAssertEqual(details.photoCount, 1)
        XCTAssertEqual(details.place, .init(latitude: 47.5, longitude: 8.5, accuracy: 5.0))
        XCTAssertTrue(try XCTUnwrap(details.video).hasPrefix("640 × 480"))
    }

    func testLowerFrameRateSkipsFrames() async throws {
        startRecording(fps: 30)
        for number in 0..<6 {
            let frame = try makeFrame(number, time: 1000.0 + Double(number) / 60.0)
            if number % 2 == 0 {
                record(frame, savedAs: number / 2)
            } else {
                encoder.add(frame: frame)
            }
        }
        encoder.wrapUp()
        XCTAssertEqual(try list("depth").count, 3)
        XCTAssertEqual(try readTable("odometry.csv").map { try value($0["x"]) }, [0.0, 2.0, 4.0])
        let times = try await readVideo().times
        XCTAssertEqual(times.count, 3)
        XCTAssertEqual(try XCTUnwrap(times.last), 4.0 / 60.0, accuracy: 0.001)
        XCTAssertEqual(RecordingMetadata.read(from: directory)?.frames, .init(saved: 3, skipped: 0))
    }

    func testOptionalFilesAreLeftOut() throws {
        startRecording()
        var frame = try makeFrame(0, time: 1000.0)
        frame.lensDistortionCenter = nil
        frame.lensDistortionLookupTable = nil
        encoder.add(frame: frame)
        encoder.wrapUp()
        XCTAssertEqual(encoder.status, .allGood)
        XCTAssertEqual(try list(), ["camera_matrix.csv", "confidence", "depth", "imu.csv", "metadata.json", "odometry.csv", "rgb.mp4"])
        XCTAssertEqual(try readTable("odometry.csv").first?["distortion_center_x"], "")
    }

    func testRecordingWithoutFramesIsDeleted() {
        startRecording()
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
        encoder.wrapUp()
        XCTAssertTrue(encoder.deleteIfEmpty())
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    // MARK: - Reading the files

    private func list(_ folder: String = "") throws -> [String] {
        return try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent(folder).path).sorted()
    }

    private func text(_ name: String) throws -> String {
        return try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
    }

    /// The rows of a csv file, by the names in its header.
    private func readTable(_ name: String) throws -> [[String: String]] {
        let lines = try text(name).split(separator: "\n").map { line in
            line.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let header = try XCTUnwrap(lines.first)
        return lines.dropFirst().map { values in
            XCTAssertEqual(values.count, header.count, name)
            return Dictionary(uniqueKeysWithValues: zip(header, values))
        }
    }

    private func value(_ text: String?) throws -> Double {
        return try XCTUnwrap(Double(try XCTUnwrap(text)))
    }

    private func image(_ name: String) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(directory.appendingPathComponent(name) as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    /// The first pixel of a grayscale image, as it is stored in the file.
    private func readPixel(_ name: String) throws -> (value: Int, bits: Int) {
        let image = try image(name)
        XCTAssertEqual([image.width, image.height], [256, 192])
        let data = try XCTUnwrap(image.dataProvider?.data as Data?)
        guard image.bitsPerComponent == 16 else { return (Int(data[0]), image.bitsPerComponent) }
        let isLittleEndian = image.byteOrderInfo == .order16Little
        let bytes = (Int(data[0]), Int(data[1]))
        return (isLittleEndian ? bytes.1 << 8 | bytes.0 : bytes.0 << 8 | bytes.1, 16)
    }

    /// The time and the average brightness of each video frame.
    private func readVideo() async throws -> (times: [Double], brightness: [Double]) {
        let asset = AVURLAsset(url: encoder.rgbFilePath.absoluteURL)
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var times: [Double] = []
        var brightness: [Double] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
            let row = base + CVPixelBufferGetBytesPerRow(buffer) * (CVPixelBufferGetHeight(buffer) / 2)
            let width = CVPixelBufferGetWidth(buffer)
            brightness.append((0..<width).reduce(0.0) { $0 + Double(row[$1 * 4 + 1]) } / Double(width))
        }
        XCTAssertEqual(reader.status, .completed)
        return (times, brightness)
    }

    // MARK: - Making the camera data

    private static func makeBuffer(_ width: Int, _ height: Int, _ format: OSType) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let options = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, options as CFDictionary, &buffer)
        return try XCTUnwrap(buffer)
    }

    private static func makeImage(brightness: UInt8) throws -> CVPixelBuffer {
        let buffer = try makeBuffer(Int(videoSize.width), Int(videoSize.height), kCVPixelFormatType_32BGRA)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        memset(try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)), Int32(brightness), CVPixelBufferGetDataSize(buffer))
        return buffer
    }

    /// A depth or confidence map with the same value everywhere.
    private static func makeMap<T>(_ format: OSType, value: T) throws -> CVPixelBuffer {
        let buffer = try makeBuffer(256, 192, format)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let count = CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer) / MemoryLayout<T>.stride
        try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: T.self).update(repeating: value, count: count)
        return buffer
    }
}
