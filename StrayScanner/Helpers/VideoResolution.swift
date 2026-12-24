//
//  VideoResolution.swift
//  StrayScanner
//

import ARKit

/// The video resolutions the user can choose from. All of them can be recorded together with LiDAR depth.
enum VideoResolution: String, CaseIterable, Identifiable {
    case hd = "1080p"
    case standard = "2K"
    case uhd = "4K"

    var id: String { rawValue }

    /// The size of the camera image, which is in landscape.
    var size: CGSize {
        switch self {
            case .hd: return CGSize(width: 1920, height: 1080)
            case .standard: return CGSize(width: 1920, height: 1440)
            case .uhd: return CGSize(width: 3840, height: 2160)
        }
    }

    /// The fastest format of this size. When photos are taken while recording, prefers one meant for that.
    func videoFormat(forPhotos: Bool) -> ARConfiguration.VideoFormat? {
        let formats = ARWorldTrackingConfiguration.supportedVideoFormats.filter {
            $0.imageResolution == size && $0.captureDevicePosition == .back && $0.captureDeviceType == .builtInWideAngleCamera
        }
        let photoFormats = formats.filter { $0.isRecommendedForHighResolutionFrameCapturing }
        let candidates = forPhotos && !photoFormats.isEmpty ? photoFormats : formats
        let highestRate = candidates.map { $0.framesPerSecond }.max()
        return candidates.first { $0.framesPerSecond == highestRate }
    }

    static let available: [VideoResolution] = allCases.filter { $0.videoFormat(forPhotos: false) != nil }
}
