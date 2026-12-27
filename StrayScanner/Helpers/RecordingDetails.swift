//
//  RecordingDetails.swift
//  StrayScanner
//

import AVFoundation
import CoreLocation

/// The size of each recording's ZIP file or folder. A long recording has thousands of files, so each folder is only measured once.
actor RecordingSizes {
    static let shared = RecordingSizes()

    private static let key = "RecordingSizes"
    private var sizes = UserDefaults.standard.dictionary(forKey: RecordingSizes.key) as? [String: Int64] ?? [:]

    /// Recordings are only listed once their files are complete, so the size doesn't change anymore.
    func size(of directory: URL) -> Int64? {
        // Quick to read, and the name of a ZIP file can be used again.
        if RecordingFiles.isZip(directory) { return Self.measure(directory) }
        let name = directory.lastPathComponent
        if let size = sizes[name] {
            return size
        }
        guard let size = Self.measure(directory) else { return nil }
        sizes[name] = size
        save()
        return size
    }

    func forget(_ directory: URL) {
        sizes[directory.lastPathComponent] = nil
        save()
    }

    static func measure(_ directory: URL) -> Int64? {
        if RecordingFiles.isZip(directory) {
            return (try? FileManager.default.attributesOfItem(atPath: directory.path))?[.size] as? Int64
        }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey]
        guard FileManager.default.fileExists(atPath: directory.path),
              let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys)) else { return nil }
        var total: Int64 = 0
        for case let file as URL in files {
            autoreleasepool {
                let values = try? file.resourceValues(forKeys: keys)
                if values?.isRegularFile == true {
                    total += Int64(values?.fileSize ?? 0)
                }
            }
        }
        return total
    }

    private func save() {
        UserDefaults.standard.set(sizes, forKey: Self.key)
    }
}

/// What the recording page shows about a recording. It is read from the files, so it also works for old recordings.
struct RecordingDetails {
    struct Place: Equatable {
        var latitude: Double
        var longitude: Double
        /// Radius in meters.
        var accuracy: Double

        var coordinate: CLLocationCoordinate2D {
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
    }

    var size: Int64?
    /// For example "2K, 30 fps".
    var video: String?
    var photoCount: Int
    var place: Place?

    static func load(from directory: URL) async -> RecordingDetails {
        async let size = RecordingSizes.shared.size(of: directory)
        async let video = describeVideo(in: directory)
        return await RecordingDetails(size: size, video: video, photoCount: countPhotos(in: directory), place: place(in: directory))
    }

    private static func describeVideo(in directory: URL) async -> String? {
        guard let video = try? await RecordingFiles.video(in: directory), let track = try? await video.loadTracks(withMediaType: .video).first,
              let (size, frameRate) = try? await track.load(.naturalSize, .nominalFrameRate) else { return nil }
        return videoDescription(size: size, frameRate: frameRate)
    }

    /// The frame rate is the recorded one, which is lower than the chosen one if frames were skipped.
    static func videoDescription(size: CGSize, frameRate: Float) -> String {
        let resolution = VideoResolution.allCases.first { $0.size == size }?.rawValue ?? "\(Int(size.width)) × \(Int(size.height))"
        guard frameRate.isFinite, frameRate > 0 else { return resolution }
        return "\(resolution), \(max(1, Int(frameRate.rounded()))) fps"
    }

    static func countPhotos(in directory: URL) -> Int {
        return (try? RecordingFiles(directory).photoCount) ?? 0
    }

    /// The most accurate GPS fix of the recording, or nil if it has none.
    static func place(in directory: URL) -> Place? {
        guard let data = try? RecordingFiles(directory).data(of: "gps.csv") else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let lines = text.split(separator: "\n").map { line in
            line.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        guard let header = lines.first,
              let latitude = header.firstIndex(of: "latitude"),
              let longitude = header.firstIndex(of: "longitude"),
              let accuracy = header.firstIndex(of: "horizontal_accuracy") else { return nil }
        let places = lines.dropFirst().compactMap { values -> Place? in
            // The last line can be cut off.
            guard values.count == header.count,
                  let latitude = Double(values[latitude]),
                  let longitude = Double(values[longitude]),
                  let accuracy = Double(values[accuracy]) else { return nil }
            let place = Place(latitude: latitude, longitude: longitude, accuracy: accuracy)
            return CLLocationCoordinate2DIsValid(place.coordinate) ? place : nil
        }
        return places.min { $0.accuracy < $1.accuracy }
    }
}

extension Int64 {
    /// For example "84 MB".
    var fileSizeText: String {
        return formatted(.byteCount(style: .file))
    }
}
