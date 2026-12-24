//
//  PhotoEncoder.swift
//  StrayScanner
//

import ARKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Writes the high resolution photos taken during a recording, and the camera pose and intrinsics of each one.
class PhotoEncoder {
    private let photoDirectory: URL
    private let csvPath: URL
    private let queue = DispatchQueue(label: "photoEncoderQueue", qos: .utility)
    private let semaphore = DispatchSemaphore(value: 2) // Limit queued photos to avoid ARFrame retention.
    private let ciContext = CIContext()
    private let sizeCounter: FileSizeCounter
    private var fileHandle: FileHandle?
    // Read these only after done().
    private(set) var savedPhotos: Int = 0
    private(set) var photoSize: RecordingMetadata.ImageSize?
    private(set) var hasFailed = false

    init(datasetDirectory: URL, sizeCounter: FileSizeCounter) {
        self.sizeCounter = sizeCounter
        self.photoDirectory = datasetDirectory.appendingPathComponent("photos", isDirectory: true)
        self.csvPath = datasetDirectory.appendingPathComponent("photos.csv", isDirectory: false)
    }

    /// Returns false if the photo was skipped because earlier ones are still being written.
    func add(frame: CapturedFrame) -> Bool {
        guard semaphore.wait(timeout: .now()) == .success else { return false }
        queue.async {
            defer { self.semaphore.signal() }
            autoreleasepool {
                do {
                    try self.write(frame)
                } catch let error {
                    print("Could not save photo. \(error.localizedDescription)")
                    self.hasFailed = true
                }
            }
        }
        return true
    }

    func done() {
        queue.sync {
            try? fileHandle?.close()
            fileHandle = nil
        }
    }

    private func write(_ frame: CapturedFrame) throws {
        let handle = try openFile()
        let name = String(format: "%06d", savedPhotos)
        let imagePath = photoDirectory.appendingPathComponent(name).appendingPathExtension("jpg")
        try writeImage(frame, to: imagePath)
        sizeCounter.add([imagePath])

        let (position, rotation) = OdometryEncoder.pose(of: frame.cameraTransform)
        let intrinsics = frame.cameraIntrinsics
        let size = RecordingMetadata.ImageSize(frame.capturedImage)
        let line = "\(frame.timestamp), \(name), \(position.x), \(position.y), \(position.z), \(rotation.x), \(rotation.y), \(rotation.z), \(rotation.w), \(intrinsics.columns.0.x), \(intrinsics.columns.1.y), \(intrinsics.columns.2.x), \(intrinsics.columns.2.y), \(size.width), \(size.height)\n"
        try handle.write(contentsOf: line.data(using: .utf8)!)
        savedPhotos += 1
        photoSize = size
    }

    private func writeImage(_ frame: CapturedFrame, to url: URL) throws {
        let image = CIImage(cvPixelBuffer: frame.capturedImage)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let cgImage = ciContext.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: colorSpace),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.95,
            kCGImagePropertyExifDictionary: frame.exifData
        ]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private func openFile() throws -> FileHandle {
        if let fileHandle = fileHandle {
            return fileHandle
        }
        try FileManager.default.createDirectory(at: photoDirectory, withIntermediateDirectories: true, attributes: nil)
        let heading = "timestamp, photo, x, y, z, qx, qy, qz, qw, fx, fy, cx, cy, width, height\n"
        try heading.write(to: csvPath, atomically: true, encoding: .utf8)
        let handle = try FileHandle(forWritingTo: csvPath)
        try handle.seekToEnd()
        fileHandle = handle
        return handle
    }
}
