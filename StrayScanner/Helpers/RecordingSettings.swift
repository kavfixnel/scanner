//
//  RecordingSettings.swift
//  StrayScanner
//

import Foundation

/// The user's choices for new recordings. They are saved when they change.
class RecordingSettings: ObservableObject {
    static let frameRates: [Int] = [60, 30, 15, 5, 1]

    private enum Key {
        static let fps = "FPS" // Index in frameRates.
        static let resolution = "Resolution"
        static let photosEnabled = "PhotosEnabled"
        static let gpsEnabled = "GPSEnabled"
        static let exposureLockEnabled = "ExposureLockEnabled"
    }

    @Published var resolution: VideoResolution {
        didSet {
            defaults.set(resolution.rawValue, forKey: Key.resolution)
            limitFps()
        }
    }
    @Published var fps: Int {
        didSet { defaults.set(Self.frameRates.firstIndex(of: fps) ?? 0, forKey: Key.fps) }
    }
    @Published var photosEnabled: Bool {
        didSet {
            defaults.set(photosEnabled, forKey: Key.photosEnabled)
            limitFps()
        }
    }
    // Off until the user turns it on, so that nobody shares their location by accident.
    @Published var gpsEnabled: Bool {
        didSet { defaults.set(gpsEnabled, forKey: Key.gpsEnabled) }
    }
    /// Also locks white balance. Off by default, because rooms with both bright and dark parts lose detail with it.
    @Published var exposureLockEnabled: Bool {
        didSet { defaults.set(exposureLockEnabled, forKey: Key.exposureLockEnabled) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let savedResolution = defaults.string(forKey: Key.resolution).flatMap { VideoResolution(rawValue: $0) }
        resolution = savedResolution.flatMap { VideoResolution.available.contains($0) ? $0 : nil } ?? .standard
        let fpsIndex = defaults.integer(forKey: Key.fps)
        fps = Self.frameRates.indices.contains(fpsIndex) ? Self.frameRates[fpsIndex] : Self.frameRates[0]
        photosEnabled = defaults.bool(forKey: Key.photosEnabled)
        gpsEnabled = defaults.bool(forKey: Key.gpsEnabled)
        exposureLockEnabled = defaults.bool(forKey: Key.exposureLockEnabled)
        limitFps()
    }

    /// The frame rate of the camera. Lower rates are recorded by skipping frames.
    var cameraFps: Int {
        return resolution.videoFormat(forPhotos: photosEnabled)?.framesPerSecond ?? Self.frameRates[0]
    }

    var sizeEstimate: RecordingSizeEstimate {
        return RecordingSizeEstimate(resolution: resolution, fps: fps, takesPhotos: photosEnabled)
    }

    private func limitFps() {
        if fps > cameraFps {
            fps = Self.frameRates.first { $0 <= cameraFps } ?? fps
        }
    }
}
