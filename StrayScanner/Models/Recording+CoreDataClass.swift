//
//  Recording+CoreDataClass.swift
//  StrayScanner
//
//  Created by Kenneth Blomqvist on 12/29/20.
//  Copyright © 2020 Stray Robots. All rights reserved.
//
//

import Foundation
import CoreData

@objc(Recording)
public class Recording: NSManagedObject {

    /// Changes the name shown in the app, and the one of the ZIP file. Does nothing if the new name is empty.
    func rename(to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != name else { return }
        name = trimmed
        renameZip()
        do {
            try managedObjectContext?.save()
        } catch let error as NSError {
            print("Could not rename recording. \(error), \(error.userInfo)")
        }
    }

    private func renameZip() {
        guard let zip = filesURL(), let folder = folderName, RecordingFiles.isZip(zip),
              FileManager.default.fileExists(atPath: zip.path) else { return }
        let target = RecordingLibrary.zipURL(for: displayName, current: zip)
        guard target.path != zip.path else { return }
        do {
            try FileManager.default.moveItem(at: zip, to: target)
            setZip(target, folder: folder)
        } catch let error {
            print("Could not rename the ZIP file. \(error.localizedDescription)")
        }
    }

    /// Removes the recordings and their files.
    static func delete(_ recordings: [Recording]) {
        guard let context = recordings.first?.managedObjectContext else { return }
        for recording in recordings {
            recording.deleteFiles()
            context.delete(recording)
        }
        do {
            try context.save()
        } catch let error as NSError {
            print("Could not delete recordings. \(error), \(error.userInfo)")
        }
    }

    func deleteFiles(time: BackgroundTime = .app) {
        guard let files = filesURL(), FileManager.default.fileExists(atPath: files.path) else { return }
        TemporaryFiles.discard(files, time: time)
    }
}

/// The names of new recordings: "Scan 1", "Scan 2" and so on. Numbers are not used again after a recording is deleted.
enum ScanNames {
    private static let key = "LastScanNumber"

    static func next(in context: NSManagedObjectContext, defaults: UserDefaults = .standard) throws -> String {
        // iOS stores the last number with a delay, so it can be too low after a crash. The names in the list show that.
        let used = try context.fetch(NSFetchRequest<Recording>(entityName: "Recording")).compactMap { number(in: $0.name) }.max() ?? 0
        let newNumber = max(defaults.integer(forKey: key), used) + 1
        defaults.set(newNumber, forKey: key)
        return "Scan \(newNumber)"
    }

    /// Earlier versions gave names that were never shown and could repeat. Replaces them once, oldest first, before any name can be changed.
    static func nameOldRecordings(in context: NSManagedObjectContext, defaults: UserDefaults = .standard) throws {
        guard defaults.object(forKey: key) == nil else { return }
        let request = NSFetchRequest<Recording>(entityName: "Recording")
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        for recording in try context.fetch(request) where isOldName(recording.name) {
            recording.name = try next(in: context, defaults: defaults)
        }
        if context.hasChanges {
            try context.save()
        }
    }

    private static func isOldName(_ name: String?) -> Bool {
        return name?.wholeMatch(of: /Recording \d+|Recovered recording/) != nil
    }

    /// The number in a name such as "Scan 12". Leaves out very long numbers, which only a user can have typed.
    private static func number(in name: String?) -> Int? {
        return name?.wholeMatch(of: /Scan (\d{1,6})/).flatMap { Int($0.1) }
    }
}
