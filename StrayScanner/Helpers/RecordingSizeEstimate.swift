//
//  RecordingSizeEstimate.swift
//  StrayScanner
//

import Foundation

/// A rough estimate of the storage a recording needs. The real size depends a lot on what is recorded.
struct RecordingSizeEstimate {
    // Average file sizes in bytes, measured in recordings made with an iPhone 17 Pro.
    private static let mapBytesPerPixel = 0.75 // Depth and confidence.
    private static let odometryBytesPerFrame = 160.0
    private static let imuBytesPerSecond = 15_000.0

    let resolution: VideoResolution
    let fps: Int
    let takesPhotos: Bool

    var bytesPerMinute: Int64 {
        // The depth and confidence maps have a width of 256 and the aspect ratio of the video.
        let mapPixels = 256.0 * 256.0 * Double(resolution.size.height / resolution.size.width)
        let frameBytes = mapPixels * Self.mapBytesPerPixel + Self.odometryBytesPerFrame
        var bytesPerSecond = videoBytesPerSecond + Double(fps) * frameBytes + Self.imuBytesPerSecond
        if takesPhotos {
            bytesPerSecond += bytesPerPhoto / PhotoInterval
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

    /// The encoder aims for a data rate that depends on the resolution, but hardly on the frame rate.
    private var videoBytesPerSecond: Double {
        switch resolution {
            case .hd: return 880_000
            case .standard: return 1_170_000
            case .uhd: return 3_500_000
        }
    }

    /// The photos have the same field of view as the video, so they are larger with 2K.
    private var bytesPerPhoto: Double {
        return resolution == .standard ? 4_100_000 : 3_200_000
    }
}
