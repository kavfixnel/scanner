//
//  RecordingPacker.swift
//  StrayScanner
//

import CoreData
import UIKit

/// Turns the folder of each recording into one ZIP file. The iPhone's storage settings list every single file of an app,
/// so a recording can only be seen and deleted there as a whole if it is one file.
@MainActor
final class RecordingPacker {
    static let shared = RecordingPacker()
    private static let packedFoldersKey = "PackedFolders"

    private let defaults: UserDefaults
    private let temporary: URL
    private let time: BackgroundTime
    private var task: Task<Void, Never>?
    private var runsAgain = false

    /// Set this while the camera is used, because packing would slow it down.
    var isPaused = false {
        didSet { if isPaused { task?.cancel() } }
    }

    init(defaults: UserDefaults = .standard, temporary: URL = FileManager.default.temporaryDirectory, time: BackgroundTime = .app) {
        self.defaults = defaults
        self.temporary = temporary
        self.time = time
    }

    /// Packs all recordings that are still folders, one after the other. What doesn't work, for example because there is
    /// not enough free storage, stays a folder until this is called again.
    func packAll(in context: NSManagedObjectContext, freeSpace: @escaping () -> Int64? = RecordingArchives.availableSpace) {
        guard !isPaused else { return }
        guard task == nil else {
            runsAgain = true
            return
        }
        let waiting = Self.folders(in: context)
        guard !waiting.isEmpty else { return }

        var background = UIBackgroundTaskIdentifier.invalid
        let end: () -> Void = { [time] in
            guard background != .invalid else { return }
            time.end(background)
            background = .invalid
        }
        let newTask = Task {
            for recording in waiting where !Task.isCancelled {
                do {
                    try await pack(recording, freeSpace: freeSpace())
                } catch {
                    print("Could not pack a recording. \(error)")
                }
            }
            end()
            task = nil
            if runsAgain {
                runsAgain = false
                packAll(in: context, freeSpace: freeSpace)
            }
        }
        task = newTask
        background = time.begin {
            newTask.cancel()
            end()
        }
    }

    /// Only for tests.
    func waitUntilDone() async {
        while let task { await task.value }
    }

    private static func folders(in context: NSManagedObjectContext) -> [Recording] {
        let request = NSFetchRequest<Recording>(entityName: "Recording")
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
        return ((try? context.fetch(request)) ?? []).filter { recording in
            guard let url = recording.filesURL(), !RecordingFiles.isZip(url) else { return false }
            return FileManager.default.fileExists(atPath: url.path)
        }
    }

    private func pack(_ recording: Recording, freeSpace: Int64?) async throws {
        guard let context = recording.managedObjectContext, let folder = recording.filesURL() else { return }
        let work = temporary.appendingPathComponent(UUID().uuidString, isDirectory: true)
        // Finds this name if the app is closed before it is done, see TemporaryFiles.leftovers.
        defer { TemporaryFiles.remove([work]) }
        // The app may have been closed just before it saved where the ZIP file is.
        var zip = await RecordingLibrary.intactZip(containing: folder.lastPathComponent)
        if zip == nil {
            zip = try await Self.makeZip(of: folder, in: work, freeSpace: freeSpace)
        }
        // The folder can't go away while it is being shared.
        while RecordingShare.isPreparing {
            try await Task.sleep(for: .milliseconds(200))
        }
        try Task.checkCancellation()
        // It can have been deleted or renamed in the meantime.
        guard let zip, !recording.isDeleted, recording.managedObjectContext != nil,
              FileManager.default.fileExists(atPath: folder.path) else { return }

        let target = RecordingLibrary.zipURL(for: recording.displayName, current: zip)
        if target.path != zip.path { try FileManager.default.moveItem(at: zip, to: target) }
        // The date that the storage settings show.
        if let date = recording.createdAt {
            try? FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: target.path)
        }
        let oldPath = recording.rgbFilePath
        recording.setZip(target, folder: folder.lastPathComponent)
        rememberPackedFolders(packedFolders + [folder.lastPathComponent])
        do {
            try context.save()
        } catch {
            recording.rgbFilePath = oldPath
            rememberPackedFolders(packedFolders.filter { $0 != folder.lastPathComponent })
            TemporaryFiles.remove([target])
            throw error
        }
        discard(folder)
        NotificationCenter.default.post(name: NSNotification.Name("sessionsChanged"), object: nil)
    }

    nonisolated private static func makeZip(of folder: URL, in work: URL, freeSpace: Int64?) async throws -> URL {
        if let freeSpace, let needed = RecordingSizes.measure(folder), needed + 50_000_000 > freeSpace {
            throw RecordingArchives.NotEnoughSpace(needed: needed + 50_000_000, free: freeSpace)
        }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let file = work.appendingPathComponent("recording.zip")
        try RecordingZip.pack(folder, to: file)
        return file
    }

    // MARK: Folders that are not needed anymore

    private var packedFolders: [String] {
        return defaults.stringArray(forKey: Self.packedFoldersKey) ?? []
    }

    private func rememberPackedFolders(_ folders: [String]) {
        defaults.set(folders, forKey: Self.packedFoldersKey)
    }

    private func discard(_ folder: URL) {
        TemporaryFiles.discard(folder, time: time)
        rememberPackedFolders(packedFolders.filter { $0 != folder.lastPathComponent })
    }

    /// Removes folders that stayed because the app was closed right after packing them. Leaves alone what the user unpacked in the Files app.
    func removePackedFolders(in context: NSManagedObjectContext) {
        let folders = packedFolders
        guard !folders.isEmpty else { return }
        let recordings = (try? context.fetch(NSFetchRequest<Recording>(entityName: "Recording"))) ?? []
        for name in folders {
            let isPacked = recordings.contains { recording in
                guard recording.folderName == name, let url = recording.filesURL() else { return false }
                return RecordingFiles.isZip(url) && FileManager.default.fileExists(atPath: url.path)
            }
            let folder = RecordingLibrary.documents.appendingPathComponent(name, isDirectory: true)
            if isPacked, FileManager.default.fileExists(atPath: folder.path) {
                discard(folder)
            }
        }
        rememberPackedFolders([])
    }
}

/// The recordings in the app's documents, which the user can also change in the Files app and in the storage settings.
enum RecordingLibrary {
    static var documents: URL {
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// A free file name for a recording, for example "Living room.zip", or "Living room (2).zip" if there is one already.
    /// - Parameter current: Where the ZIP file is now. Its own name counts as free.
    static func zipURL(for name: String, current: URL? = nil, in directory: URL = documents) -> URL {
        let base = fileName(for: name)
        var number = 1
        while true {
            let url = directory.appendingPathComponent(number == 1 ? "\(base).zip" : "\(base) (\(number)).zip", isDirectory: false)
            if url.path == current?.path || !FileManager.default.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }

    /// Leaves out what a file name can't have. Files that start with a dot are hidden, also in the storage settings.
    static func fileName(for name: String) -> String {
        var result = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-")
        result = String(result.drop { $0 == "." || $0 == " " })
        // iOS allows 255 bytes, with the number and the extension.
        while result.utf8.count > 200 { result.removeLast() }
        return result.isEmpty ? "Recording" : result
    }

    /// Finds the ZIP file of a recording, and checks outside of the main thread that nothing in it is damaged.
    static func intactZip(containing folder: String, in directory: URL = documents) async -> URL? {
        guard let zip = findZip(containing: folder, in: directory), (try? RecordingZip(zip).verify()) != nil else { return nil }
        return zip
    }

    /// Finds the ZIP file of a recording by what is in it, for example after it was renamed in the Files app.
    static func findZip(containing folder: String, in directory: URL = documents) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.first { file in
            return RecordingFiles.isZip(file) && (try? RecordingZip(file))?.folderName == folder
        }
    }

    /// Removes recordings from the list whose files are gone, for example because they were deleted in the storage settings.
    static func removeMissing(in context: NSManagedObjectContext) throws {
        for recording in try context.fetch(NSFetchRequest<Recording>(entityName: "Recording")) {
            guard let url = recording.filesURL(), !FileManager.default.fileExists(atPath: url.path) else { continue }
            if let folder = recording.folderName, let zip = findZip(containing: folder) {
                recording.setZip(zip, folder: folder)
            } else {
                context.delete(recording)
            }
        }
        if context.hasChanges { try context.save() }
    }
}
