//
//  ShareUtility.swift
//  StrayScanner
//
//  Created by Claude on 6/24/25.
//

import Foundation
import UIKit

/// Asks iOS to keep the app running for a while after the user leaves it. Tests replace it.
struct BackgroundTime {
    /// Gets what to do when the time is up.
    var begin: (@escaping () -> Void) -> UIBackgroundTaskIdentifier
    var end: (UIBackgroundTaskIdentifier) -> Void

    static let app = BackgroundTime(
        begin: { expired in UIApplication.shared.beginBackgroundTask { expired() } },
        end: { UIApplication.shared.endBackgroundTask($0) })
}

/// The app's temporary files: ZIP files made for sharing, and the folders of recordings that are being deleted.
enum TemporaryFiles {
    /// Removes what is left if the app was closed before it could clean up. Call this when the app starts, while nothing uses these files.
    static func removeLeftovers(in directory: URL = FileManager.default.temporaryDirectory) {
        // Looks for them right away, so that files made later are never touched.
        let files = leftovers(in: directory)
        guard !files.isEmpty else { return }
        removeInBackground(files)
    }

    /// Removes a recording. A folder can have thousands of files, so it is moved away at once and then deleted in the background.
    static func discard(_ recording: URL, time: BackgroundTime = .app) {
        Task { await RecordingSizes.shared.forget(recording) }
        let trash = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: recording, to: trash)
            removeInBackground([trash], time: time)
        } catch {
            remove([recording])
        }
    }

    /// Goes on if the user leaves the app, for example to check the free storage. What iOS doesn't give enough time for
    /// is removed when the app is opened again. Call this on the main thread.
    static func removeInBackground(_ files: [URL], time: BackgroundTime = .app) {
        // Only used on the main thread, so that the task ends exactly once.
        var task = UIBackgroundTaskIdentifier.invalid
        let end: () -> Void = {
            guard task != .invalid else { return }
            time.end(task)
            task = .invalid
        }
        task = time.begin(end)
        // Not a low priority, because the user expects the storage to be free right away.
        DispatchQueue.global(qos: .userInitiated).async {
            remove(files)
            DispatchQueue.main.async(execute: end)
        }
    }

    /// Removes the large files first. In a recording, the video and the photos take most of the storage but are few files,
    /// so most of it is free at once, even if iOS stops the app before the thousands of small files are gone.
    /// - Parameter removeItem: Tests replace it to see the order.
    static func remove(_ files: [URL], removeItem: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) {
        for file in files.flatMap(largeFiles) + files {
            do {
                try removeItem(file)
            } catch let error {
                print("Could not delete \(file.lastPathComponent). \(error.localizedDescription)")
            }
        }
    }

    /// The files in a folder that have at least 1 MB. None if it isn't a folder.
    private static func largeFiles(in folder: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return [] }
        var large: [URL] = []
        for case let file as URL in files {
            autoreleasepool {
                let values = try? file.resourceValues(forKeys: keys)
                if values?.isRegularFile == true, (values?.fileSize ?? 0) >= 1_000_000 {
                    large.append(file)
                }
            }
        }
        return large
    }

    /// iOS keeps files of its own in the same place, so this only finds names that the app gives.
    static func leftovers(in directory: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { file in
            let name = file.lastPathComponent
            return name.wholeMatch(of: /[0-9a-f]{10}\.zip/) != nil || UUID(uuidString: name) != nil
        }
    }
}

/// ZIP files of recordings, made for sharing. Each share has a folder of its own, so it never touches the files of another one that is still being sent.
struct RecordingArchives: Identifiable {
    let id: UUID
    let folder: URL
    /// One per recording, in the same order.
    let files: [URL]

    func remove() {
        TemporaryFiles.remove([folder])
    }

    /// Makes one ZIP file after the other, or copies it if the recording is one already. Leaves nothing behind if one fails or the task is cancelled.
    /// - Parameters:
    ///   - recordings: The ZIP files or folders of the recordings.
    ///   - freeSpace: In bytes, or nil if unknown.
    ///   - progress: Called before each ZIP file, with 1 for the first.
    static func create(for recordings: [URL], in directory: URL = FileManager.default.temporaryDirectory,
                       freeSpace: Int64? = availableSpace(), progress: @MainActor (Int) -> Void = { _ in }) async throws -> RecordingArchives {
        let id = UUID()
        // TemporaryFiles.leftovers finds this name if the app is closed before the files are removed.
        let folder = directory.appendingPathComponent(id.uuidString, isDirectory: true)
        try await inBackground {
            try checkSpace(for: recordings, freeSpace: freeSpace)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        do {
            var files: [URL] = []
            for recording in recordings {
                try Task.checkCancellation()
                await progress(files.count + 1)
                let isZip = RecordingFiles.isZip(recording)
                let file = folder.appendingPathComponent(recording.lastPathComponent + (isZip ? "" : ".zip"))
                if isZip {
                    // Takes no time and no storage, because iOS only copies the data once one of the two changes.
                    try await inBackground { try FileManager.default.copyItem(at: recording, to: file) }
                } else {
                    try await zip(recording, to: file)
                }
                files.append(file)
            }
            try Task.checkCancellation()
            return RecordingArchives(id: id, folder: folder, files: files)
        } catch {
            TemporaryFiles.remove([folder])
            throw error
        }
    }

    static func availableSpace() -> Int64? {
        let values = try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    struct NotEnoughSpace: LocalizedError {
        let needed: Int64
        let free: Int64

        var errorDescription: String? {
            return "Sharing needs about \(needed.fileSizeText) of free storage for the ZIP files, but only \(free.fileSizeText) is free."
        }
    }

    /// Videos and images hardly get smaller in a ZIP file, so it needs as much space as the recording. Leaves a little for the iPhone.
    private static func checkSpace(for recordings: [URL], freeSpace: Int64?) throws {
        guard let freeSpace else { return }
        let folders = recordings.filter { !RecordingFiles.isZip($0) }
        guard !folders.isEmpty else { return }
        let needed = folders.compactMap { RecordingSizes.measure($0) }.reduce(0, +)
        if needed + 50_000_000 > freeSpace {
            throw NotEnoughSpace(needed: needed + 50_000_000, free: freeSpace)
        }
    }

    private static func zip(_ recording: URL, to file: URL) async throws {
        let coordinator = NSFileCoordinator()
        try await withTaskCancellationHandler {
            try await inBackground {
                var coordinatorError: NSError?
                var copyError: Error?
                coordinator.coordinate(readingItemAt: recording, options: [.forUploading], error: &coordinatorError) { zipURL in
                    do {
                        try FileManager.default.copyItem(at: zipURL, to: file)
                    } catch {
                        copyError = error
                    }
                }
                if let error = coordinatorError ?? copyError {
                    throw error
                }
            }
        } onCancel: {
            coordinator.cancel()
        }
    }

    private static func inBackground(_ work: @escaping () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result(catching: work))
            }
        }
    }
}

/// Prepares the ZIP files for the share sheet.
@MainActor
final class RecordingShare: ObservableObject {
    struct Progress: Equatable {
        var current: Int
        var total: Int
    }

    /// Set while the ZIP files are made.
    @Published private(set) var progress: Progress?
    /// Set once they are ready for the share sheet.
    @Published private(set) var archives: RecordingArchives?
    @Published var error: String?

    private var task: Task<Void, Never>?
    private static var preparing = 0
    /// True while the files of any recording are read for sharing.
    static var isPreparing: Bool { return preparing > 0 }

    /// - Parameter recordings: The ZIP files or folders of the recordings.
    func start(_ recordings: [URL], in directory: URL = FileManager.default.temporaryDirectory,
               freeSpace: Int64? = RecordingArchives.availableSpace()) {
        guard progress == nil, archives == nil, !recordings.isEmpty else { return }
        progress = Progress(current: 1, total: recordings.count)
        Self.preparing += 1
        task = Task {
            defer { Self.preparing -= 1 }
            do {
                let archives = try await RecordingArchives.create(for: recordings, in: directory, freeSpace: freeSpace) { current in
                    // After a cancel, this could already belong to the next share.
                    if !Task.isCancelled {
                        self.progress?.current = current
                    }
                }
                guard !Task.isCancelled else { return archives.remove() }
                self.archives = archives
                progress = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                progress = nil
            }
        }
    }

    /// Takes effect at once. The files are removed in the background.
    func cancel() {
        task?.cancel()
        progress = nil
    }

    /// Call this when iOS is done with the files.
    func finish(_ archives: RecordingArchives) {
        archives.remove()
        if self.archives?.id == archives.id {
            self.archives = nil
        }
    }
}
