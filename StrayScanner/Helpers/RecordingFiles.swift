//
//  RecordingFiles.swift
//  StrayScanner
//

import AVFoundation
import ObjectiveC
import UniformTypeIdentifiers

/// Reads the files of a recording, which are in one ZIP file, or in a folder until they are packed.
struct RecordingFiles {
    private let folder: URL
    private let zip: RecordingZip?

    /// - Parameter url: The ZIP file or the folder.
    init(_ url: URL) throws {
        folder = url
        zip = Self.isZip(url) ? try RecordingZip(url) : nil
    }

    static func isZip(_ url: URL) -> Bool {
        return url.pathExtension.lowercased() == "zip"
    }

    /// - Parameter name: For example "gps.csv".
    func data(of name: String) throws -> Data {
        return try zip?.data(of: name) ?? Data(contentsOf: folder.appendingPathComponent(name))
    }

    var photoCount: Int {
        let photos: [String]
        if let zip {
            photos = zip.entries.map(\.path).filter { $0.hasSuffix(".jpg") && $0.split(separator: "/").dropFirst().first == "photos" }
        } else {
            photos = ((try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("photos").path)) ?? [])
                .filter { $0.hasSuffix(".jpg") }
        }
        return photos.count
    }

    /// The video, which is played from inside the ZIP file.
    func video() throws -> AVURLAsset {
        guard let zip else { return AVURLAsset(url: folder.appendingPathComponent("rgb.mp4")) }
        let loader = try ZipVideoLoader(zip, "rgb.mp4")
        let asset = AVURLAsset(url: ZipVideoLoader.url)
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        // The asset doesn't keep its delegate alive.
        objc_setAssociatedObject(asset, &ZipVideoLoader.key, loader, .OBJC_ASSOCIATION_RETAIN)
        return asset
    }

    /// Reads the list of files outside of the main thread.
    static func video(in url: URL) async throws -> AVURLAsset {
        return try RecordingFiles(url).video()
    }
}

/// Gives iOS the parts of a video that it asks for, straight from the ZIP file.
private final class ZipVideoLoader: NSObject, AVAssetResourceLoaderDelegate {
    static var key: UInt8 = 0
    // iOS only asks the app for addresses that it can't open itself.
    static let url = URL(string: "recordingzip://recording/rgb.mp4")!

    let queue = DispatchQueue(label: "ZipVideoLoader", qos: .userInitiated)
    private let handle: FileHandle
    private let start: UInt64
    private let size: UInt64

    init(_ zip: RecordingZip, _ name: String) throws {
        guard let entry = zip.entry(name) else { throw RecordingZip.Failure.missing(name) }
        start = try zip.contentOffset(of: entry)
        size = entry.size
        handle = try FileHandle(forReadingFrom: zip.file)
    }

    deinit {
        try? handle.close()
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if let info = request.contentInformationRequest {
            info.contentType = UTType.mpeg4Movie.identifier
            info.contentLength = Int64(size)
            info.isByteRangeAccessSupported = true
        }
        queue.async { self.serve(request) }
        return true
    }

    /// One piece at a time, so that cancelled requests end early. iOS often asks for much more than it needs.
    private func serve(_ request: AVAssetResourceLoadingRequest) {
        guard !request.isCancelled else { return }
        guard let data = request.dataRequest else { return request.finishLoading() }
        let position = UInt64(data.currentOffset)
        let end = data.requestsAllDataToEndOfResource ? size : min(size, UInt64(data.requestedOffset) + UInt64(data.requestedLength))
        guard position < end else { return request.finishLoading() }
        do {
            try handle.seek(toOffset: start + position)
            guard let part = try handle.read(upToCount: Int(min(1 << 18, end - position))), !part.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            data.respond(with: part)
            queue.async { self.serve(request) }
        } catch {
            request.finishLoading(with: error)
        }
    }
}
