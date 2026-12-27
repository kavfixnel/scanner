//
//  Recording+CoreDataProperties.swift
//  StrayScanner
//
//  Created by Kenneth Blomqvist on 12/30/20.
//  Copyright © 2020 Stray Robots. All rights reserved.
//
//

import Foundation
import CoreData


extension Recording {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<Recording> {
        return NSFetchRequest<Recording>(entityName: "Recording")
    }

    @NSManaged public var createdAt: Date?
    @NSManaged public var duration: Double
    @NSManaged public var name: String?
    @NSManaged public var id: UUID?
    @NSManaged public var rgbFilePath: String?
    @NSManaged public var depthFilePath: String?

    /// The ZIP file with the recording, or its folder if it isn't packed yet.
    /// `rgbFilePath` is "71de12f9ab/rgb.mp4" for a folder, and "Scan 1.zip/71de12f9ab/rgb.mp4" for a ZIP file.
    func filesURL() -> URL? {
        guard let path = rgbFilePath, let first = path.split(separator: "/").first else { return nil }
        let documents = RecordingLibrary.documents
        if first.lowercased().hasSuffix(".zip") {
            return documents.appendingPathComponent(String(first), isDirectory: false)
        }
        return URL(fileURLWithPath: path, relativeTo: documents).deletingLastPathComponent().absoluteURL
    }

    /// The name that the folder has, or had before it was packed. It stays the same, also inside the ZIP file.
    var folderName: String? {
        return rgbFilePath.map { URL(fileURLWithPath: $0).deletingLastPathComponent().lastPathComponent }
    }

    func setZip(_ zip: URL, folder: String) {
        rgbFilePath = "\(zip.lastPathComponent)/\(folder)/rgb.mp4"
        depthFilePath = "\(zip.lastPathComponent)/\(folder)/depth/"
    }

    var displayName: String {
        return name ?? "Recording"
    }

    /// For example "1 minute, 24 seconds", or "1 min, 24 sec" if abbreviated.
    func durationText(abbreviated: Bool = false) -> String {
        let seconds = Duration.seconds(Int(duration.rounded()))
        return seconds.formatted(.units(allowed: [.hours, .minutes, .seconds], width: abbreviated ? .abbreviated : .wide))
    }
}

extension Recording : Identifiable {

}
