//
//  RecordingMetadata.swift
//  StrayScanner
//

import CoreVideo
import Foundation

/// Describes how a recording was made. It is saved as metadata.json, which is explained in docs/format.md.
/// It must not contain names or the location. The name of the device can contain the name of its owner.
struct RecordingMetadata: Codable, Equatable {
    static let fileName = "metadata.json"
    /// Increase this when the meaning of the recorded files changes, and describe the change in docs/format.md.
    static let currentFormatVersion = 2

    struct App: Codable, Equatable {
        var name: String
        var version: String
        var build: String
    }

    struct Device: Codable, Equatable {
        var model: String
        var systemVersion: String
    }

    struct Settings: Codable, Equatable {
        var resolution: String
        var framesPerSecond: Int
        var photos: Bool
        var gps: Bool
        /// Missing in recordings from before this setting was added.
        var exposureLocked: Bool?
    }

    struct ImageSize: Codable, Equatable {
        var width: Int
        var height: Int
    }

    struct Frames: Codable, Equatable {
        var saved: Int
        var skipped: Int
    }

    struct Photos: Codable, Equatable {
        var saved: Int
        var size: ImageSize?
    }

    struct Units: Codable, Equatable {
        var timestamp = "s"
        var depth = "mm"
        var position = "m"
        var acceleration = "m/s^2"
        var rotationRate = "rad/s"
    }

    var formatVersion = currentFormatVersion
    var app: App
    var device: Device
    var startedAt: String
    var settings: Settings
    var units = Units()
    /// The video, depth maps, confidence maps and photos are all stored like this, however the device was held.
    var imageOrientation = "landscape_sensor"
    var videoSize: ImageSize

    // Only known at the end, so these are missing if the app was closed in the middle of the recording.
    var durationSeconds: Double?
    var depthSize: ImageSize?
    var frames: Frames?
    var photos: Photos?

    init(settings: Settings, videoSize: ImageSize, startedAt: Date = Date(), timeZone: TimeZone = .current) {
        self.app = .current
        self.device = .current
        self.settings = settings
        self.videoSize = videoSize
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        self.startedAt = formatter.string(from: startedAt)
    }

    /// Returns nil for recordings from before this file was added.
    static func read(from directory: URL) -> RecordingMetadata? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(fileName)) else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try? decoder.decode(RecordingMetadata.self, from: data)
    }

    func write(to directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: .atomic)
    }
}

extension RecordingMetadata.ImageSize {
    init(_ buffer: CVPixelBuffer) {
        self.init(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
    }
}

extension RecordingMetadata.App {
    static var current: Self {
        func info(_ key: String) -> String {
            return Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
        }
        return Self(name: info("CFBundleDisplayName"), version: info("CFBundleShortVersionString"), build: info("CFBundleVersion"))
    }

    /// The version with the build number, such as 1.5.0 (2).
    var fullVersion: String {
        return build.isEmpty ? version : "\(version) (\(build))"
    }
}

extension RecordingMetadata.Device {
    static var current: Self {
        // The model is an identifier such as iPhone18,1.
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return Self(model: model, systemVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")
    }
}
