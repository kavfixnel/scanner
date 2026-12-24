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

    /// Changes the name shown in the app. The files keep theirs. Does nothing if the new name is empty.
    func rename(to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != name else { return }
        name = trimmed
        do {
            try managedObjectContext?.save()
        } catch let error as NSError {
            print("Could not rename recording. \(error), \(error.userInfo)")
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

    /// A long recording has thousands of files, so the folder is moved away at once and then deleted in the background.
    func deleteFiles() {
        guard let directory = directoryPath(), FileManager.default.fileExists(atPath: directory.path) else { return }
        Task { await RecordingSizes.shared.forget(directory) }
        let trash = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.moveItem(at: directory, to: trash)
            DispatchQueue.global(qos: .utility).async { Self.deleteFolder(trash) }
        } catch {
            Self.deleteFolder(directory)
        }
    }

    private static func deleteFolder(_ folder: URL) {
        do {
            try FileManager.default.removeItem(at: folder)
        } catch let error as NSError {
            print("Could not delete \(folder.path). \(error), \(error.userInfo)")
        }
    }
}

/// The names of new recordings: "Scan 1", "Scan 2" and so on. Numbers are not used again after a recording is deleted.
enum ScanNames {
    private static let key = "LastScanNumber"

    static func next(defaults: UserDefaults = .standard) -> String {
        let number = defaults.integer(forKey: key) + 1
        defaults.set(number, forKey: key)
        return "Scan \(number)"
    }

    /// Earlier versions gave names that were never shown and could repeat. Replaces them once, oldest first, before any name can be changed.
    static func nameOldRecordings(in context: NSManagedObjectContext, defaults: UserDefaults = .standard) throws {
        guard defaults.object(forKey: key) == nil else { return }
        let request = NSFetchRequest<Recording>(entityName: "Recording")
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        for recording in try context.fetch(request) {
            recording.name = next(defaults: defaults)
        }
        if context.hasChanges {
            try context.save()
        }
    }
}
