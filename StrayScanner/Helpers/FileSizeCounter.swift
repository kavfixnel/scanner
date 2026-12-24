//
//  FileSizeCounter.swift
//  StrayScanner
//

import Foundation

/// Adds up the sizes of the files of a recording while they are written, so that the folder never has to be listed.
class FileSizeCounter {
    private let lock = NSLock()
    private var bytes: Int64 = 0

    var total: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return bytes
    }

    func add(_ files: [URL]) {
        let size = FileSizeCounter.size(of: files)
        lock.lock()
        bytes += size
        lock.unlock()
    }

    /// Files that don't exist count as empty.
    static func size(of files: [URL]) -> Int64 {
        return files.reduce(0) { sum, url in
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            return sum + ((attributes?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }
}
