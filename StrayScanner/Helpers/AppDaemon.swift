//
//  AppDaemon.swift
//  StrayScanner
//
//  Created by Kenneth Blomqvist on 1/17/21.
//  Copyright © 2021 Stray Robots. All rights reserved.
//

import Foundation
import CoreData
import UIKit

class AppDaemon {
    private let dataContext: NSManagedObjectContext?

    init(appDelegate: AppDelegate) {
        dataContext = appDelegate.persistentContainer.viewContext
    }

    /// Earlier versions gave names that were never shown and could repeat. Replaces them once, before any name can be changed.
    public func nameOldRecordings() {
        guard ScanNames.isFirstUse, let context = dataContext else { return }
        let request = NSFetchRequest<Recording>(entityName: "Recording")
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        do {
            for recording in try context.fetch(request) {
                recording.name = ScanNames.next()
            }
            if context.hasChanges {
                try context.save()
            }
        } catch let error {
            print("Could not name the old recordings. \(error.localizedDescription)")
        }
    }

    /// Adds recordings to the list that are missing there, because the app ended before they were completely saved.
    public func recoverRecordings() {
        guard let context = dataContext,
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        do {
            let request = NSFetchRequest<Recording>(entityName: "Recording")
            let known = Set(try context.fetch(request).compactMap { $0.absoluteRgbPath()?.deletingLastPathComponent().lastPathComponent })
            let folders = try FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: [.creationDateKey])
            for folder in folders {
                let name = folder.lastPathComponent
                guard name.range(of: "^[0-9a-f]{10}$", options: .regularExpression) != nil, !known.contains(name),
                      FileManager.default.fileExists(atPath: folder.appendingPathComponent("rgb.mp4").path),
                      let duration = recordedDuration(folder) else { continue }
                let recording = Recording(context: context)
                recording.setValue(UUID(), forKey: "id")
                recording.setValue(duration, forKey: "duration")
                recording.setValue(try folder.resourceValues(forKeys: [.creationDateKey]).creationDate ?? Date(), forKey: "createdAt")
                recording.setValue(ScanNames.next(), forKey: "name")
                recording.setValue("\(name)/rgb.mp4", forKey: "rgbFilePath")
                recording.setValue("\(name)/depth/", forKey: "depthFilePath")
            }
            if context.hasChanges {
                try context.save()
            }
        } catch let error {
            print("Could not look for missing recordings. \(error.localizedDescription)")
        }
    }

    /// The time from the first to the last recorded frame, or nil if there are no frames.
    private func recordedDuration(_ folder: URL) -> TimeInterval? {
        guard let odometry = try? String(contentsOf: folder.appendingPathComponent("odometry.csv"), encoding: .utf8) else { return nil }
        let lines = odometry.split(separator: "\n")
        let columns = lines.first?.split(separator: ",").count ?? 0
        let timestamps = lines.dropFirst().compactMap { line -> Double? in
            // The last line can be cut off.
            let values = line.split(separator: ",", omittingEmptySubsequences: false)
            return values.count == columns ? Double(values[0]) : nil
        }
        guard let first = timestamps.first, let last = timestamps.last else { return nil }
        return last - first
    }

    public func removeDeletedEntries() {
        let request = NSFetchRequest<NSManagedObject>(entityName: "Recording")
        do {
            let fetched: [NSManagedObject] = try dataContext?.fetch(request) ?? []
            let sessions = fetched.map { session in
                return session as! Recording
            }
            sessions.forEach { session in
                if let path = session.absoluteRgbPath() {
                    let enclosingFolder = path.deletingLastPathComponent()
                    if !FileManager.default.fileExists(atPath: enclosingFolder.path) {
                        // This means that the files have been removed from the device.
                        // For example through finder/iTunes.
                        // This is the main mechanism through which datasets are exported.
                        print("The dataset folder has been removed.")
                        DispatchQueue.main.async {
                            self.removeEntry(session)
                        }
                    }
                } else {
                    print("Session \(session) does not have an rgb file.")
                }
            }

            NotificationCenter.default.post(name: NSNotification.Name("sessionsChanged"), object: nil)
        } catch let error as NSError {
            print("Something went wrong. Error: \(error), \(error.userInfo)")
        }
        
    }

    private func removeEntry(_ session: Recording) {
        session.deleteFiles()
        self.dataContext?.delete(session)
        do {
            try self.dataContext?.save()
        } catch let error as NSError {
            print("Could not delete recording. \(error), \(error.userInfo)")
        }
    }
}
