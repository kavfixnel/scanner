//
//  SampleRecordings.swift
//  StrayScanner
//

#if DEBUG && targetEnvironment(simulator)
import CoreData
import CoreVideo
import Foundation

/// Recordings for the UI tests, because the simulator has no camera. Only exists in the simulator, since it replaces all recordings.
enum SampleRecordings {
    /// Launch argument, followed by the number of recordings.
    static let argument = "-sampleRecordings"

    /// Call this before looking for missing recordings, which adds the new folders to the list.
    static func replaceAllIfRequested(in context: NSManagedObjectContext) {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: argument), arguments.indices.contains(index + 1),
              let count = Int(arguments[index + 1]) else { return }
        do {
            Recording.delete(try context.fetch(Recording.fetchRequest()))
            for _ in 0..<count { try makeRecording() }
        } catch {
            fatalError("Could not make the sample recordings. \(error)")
        }
    }

    private static func makeRecording() throws {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        // Named like a real one, with 10 hexadecimal digits.
        let name = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10).lowercased()
        let folder = documents.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let video = VideoEncoder(file: folder.appendingPathComponent("rgb.mp4"), width: 640, height: 480, framesPerSecond: 1)
        var image: CVPixelBuffer?
        let options = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        CVPixelBufferCreate(kCFAllocatorDefault, 640, 480, kCVPixelFormatType_32BGRA, options as CFDictionary, &image)
        for frame in 0..<3 {
            video.add(frame: VideoEncoderInput(buffer: image!, time: Double(frame)), currentFrame: frame)
        }
        video.finishEncoding()
        try "timestamp, frame\n0.0, 000000\n1.0, 000001\n2.0, 000002\n"
            .write(to: folder.appendingPathComponent("odometry.csv"), atomically: true, encoding: .utf8)
    }
}
#endif
