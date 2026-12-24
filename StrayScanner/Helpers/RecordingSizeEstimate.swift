//
//  RecordingSizeEstimate.swift
//  StrayScanner
//

import Foundation

/// A rough estimate of the storage a recording needs. The real size depends a lot on what is recorded.
struct RecordingSizeEstimate {
    // Average file sizes in bytes.
    private static let depthBytesPerPixel = 1.1
    private static let otherBytesPerFrame = 3_000.0
    private static let bytesPerPhoto = 5_000_000.0
    private static let imuBytesPerSecond = 15_000.0

    let resolution: VideoResolution
    let fps: Int
    let takesPhotos: Bool

    var bytesPerMinute: Int64 {
        // The depth map has a width of 256 and the aspect ratio of the video.
        let depthPixels = 256.0 * 256.0 * Double(resolution.size.height / resolution.size.width)
        let frameBytes = depthPixels * Self.depthBytesPerPixel + Self.otherBytesPerFrame
        var bytesPerSecond = videoBytesPerSecond + Double(fps) * frameBytes + Self.imuBytesPerSecond
        if takesPhotos {
            bytesPerSecond += Self.bytesPerPhoto / PhotoInterval
        }
        return Int64(bytesPerSecond * 60.0)
    }

    var description: String {
        // Two significant digits, so that it doesn't look more exact than it is.
        let megabytes = Double(bytesPerMinute) / 1_000_000.0
        let step = pow(10.0, floor(log10(megabytes)) - 1.0)
        let rounded = Int64((megabytes / step).rounded() * step * 1_000_000.0)
        return "About \(rounded.formatted(.byteCount(style: .file))) per minute"
    }

    private var videoBytesPerSecond: Double {
        let bytesPerFrame: Double
        switch resolution {
            case .hd: bytesPerFrame = 25_000
            case .standard: bytesPerFrame = 33_000
            case .uhd: bytesPerFrame = 100_000
        }
        return bytesPerFrame * Double(fps)
    }
}
