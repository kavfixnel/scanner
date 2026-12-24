//
//  ShareUtility.swift
//  StrayScanner
//
//  Created by Claude on 6/24/25.
//

import Foundation

/// The app's temporary files: ZIP files made for sharing, and the folders of recordings that are being deleted.
enum TemporaryFiles {
    /// Removes what is left if the app was closed before it could clean up. Call this when the app starts, while nothing uses these files.
    static func removeLeftovers(in directory: URL = FileManager.default.temporaryDirectory) {
        // Looks for them right away, so that files made later are never touched.
        let files = leftovers(in: directory)
        guard !files.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async { remove(files) }
    }

    static func remove(_ files: [URL]) {
        for file in files {
            do {
                try FileManager.default.removeItem(at: file)
            } catch let error {
                print("Could not delete \(file.lastPathComponent). \(error.localizedDescription)")
            }
        }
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

/// Utility class for creating shareable archives from recording datasets
class ShareUtility {
    
    /// Creates a shareable ZIP archive from a recording's dataset
    /// - Parameter recording: The recording to create a ZIP archive for
    /// - Returns: URL of the created ZIP file
    static func createShareableArchive(for recording: Recording) async throws -> URL {
        guard let sourceDirectory = recording.directoryPath() else {
            throw NSError(domain: "ShareError", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unable to get recording directory path"])
        }
        
        let tempDirectory = FileManager.default.temporaryDirectory
        let archiveURL = tempDirectory.appendingPathComponent(sourceDirectory.lastPathComponent + ".zip")
        
        // Remove existing archive if it exists
        try? FileManager.default.removeItem(at: archiveURL)
        
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try createZipArchive(sourceDirectory: sourceDirectory, destinationURL: archiveURL)
                    continuation.resume(returning: archiveURL)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
    
    private static func createZipArchive(sourceDirectory: URL, destinationURL: URL) throws {
        let coordinator = NSFileCoordinator()
        var coordinatorError: NSError?
        var copyError: Error?

        coordinator.coordinate(readingItemAt: sourceDirectory, options: [.forUploading], error: &coordinatorError) { zipURL in
            do {
                try FileManager.default.copyItem(at: zipURL, to: destinationURL)
            } catch {
                copyError = error
            }
        }

        if let error = coordinatorError ?? copyError {
            throw error
        }
    }
}
