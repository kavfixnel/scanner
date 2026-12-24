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
