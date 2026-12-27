//
//  RecordingZip.swift
//  StrayScanner
//

import Foundation
import zlib

/// A ZIP file with one recording. The files in it are not compressed, because videos and images hardly get smaller.
/// So they can be read right where they are, without unpacking them first.
struct RecordingZip {
    struct Entry: Equatable {
        /// With the folder of the recording, for example "71de12f9ab/depth/000000.png".
        var path: String
        var size: UInt64
        fileprivate(set) var checksum: UInt32
        /// Where the entry starts in the ZIP file. Its content comes after a short header.
        fileprivate(set) var offset: UInt64
    }

    enum Failure: Error {
        case notAZip
        case compressed(String)
        case missing(String)
        case damaged(String)
        case changedWhilePacking(String)
    }

    let file: URL
    let entries: [Entry]

    /// Reads the list of files at the end of the ZIP file.
    init(_ file: URL) throws {
        self.file = file
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        entries = try Self.readEntries(handle)
    }

    /// The name of the folder that the recording had, for example "71de12f9ab".
    var folderName: String? {
        return entries.first?.path.split(separator: "/").first.map(String.init)
    }

    /// Reads everything once, and fails if something is damaged.
    func verify() throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        for entry in entries {
            var position = try contentOffset(of: entry, in: handle)
            let end = position + entry.size
            var checksum: UInt = 0
            while position < end {
                try Task.checkCancellation()
                try autoreleasepool {
                    let part = try handle.read(position..<min(end, position + (1 << 20)))
                    checksum = Self.checksum(part, checksum)
                    position += UInt64(part.count)
                }
            }
            guard UInt32(checksum) == entry.checksum else { throw Failure.damaged(entry.path) }
        }
    }

    /// - Parameter name: Without the folder of the recording, for example "rgb.mp4".
    func entry(_ name: String) -> Entry? {
        return entries.first { $0.path.split(separator: "/", maxSplits: 1).last.map(String.init) == name }
    }

    func data(of name: String) throws -> Data {
        guard let entry = entry(name) else { throw Failure.missing(name) }
        let start = try contentOffset(of: entry)
        let data = try read(start..<(start + entry.size))
        guard UInt32(Self.checksum(data, 0)) == entry.checksum else { throw Failure.damaged(name) }
        return data
    }

    /// Where the content of the entry starts in the ZIP file.
    func contentOffset(of entry: Entry) throws -> UInt64 {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        return try contentOffset(of: entry, in: handle)
    }

    private func contentOffset(of entry: Entry, in handle: FileHandle) throws -> UInt64 {
        let header = try handle.read(entry.offset..<(entry.offset + 30))
        guard header.number(at: 0, bytes: 4) == Self.entrySignature else { throw Failure.damaged(entry.path) }
        return entry.offset + 30 + header.number(at: 26, bytes: 2) + header.number(at: 28, bytes: 2)
    }

    private func read(_ range: Range<UInt64>) throws -> Data {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        return try handle.read(range)
    }
}

// MARK: Packing

extension RecordingZip {
    /// Packs a folder with all its files, and checks the result. Needs as much free storage as the folder has, and leaves the folder as it is.
    /// If it fails, nothing is left behind.
    /// - Parameter file: Must not exist yet.
    @discardableResult
    static func pack(_ folder: URL, to file: URL) throws -> RecordingZip {
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let handle = try FileHandle(forUpdating: file)
            defer { try? handle.close() }
            var entries: [Entry] = []
            for path in try filePaths(in: folder) {
                try Task.checkCancellation()
                try autoreleasepool {
                    entries.append(try append(folder.appendingPathComponent(path), path: "\(folder.lastPathComponent)/\(path)", to: handle))
                }
            }
            try appendDirectory(entries, to: handle)
            // Otherwise the original could be deleted before iOS has really saved this file.
            try handle.synchronize()
            let zip = try RecordingZip(file)
            guard zip.entries == entries else { throw Failure.damaged(file.lastPathComponent) }
            try zip.verify()
            return zip
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    /// The paths of all files relative to the folder, sorted.
    private static func filePaths(in folder: URL) throws -> [String] {
        return try FileManager.default.subpathsOfDirectory(atPath: folder.path).filter { path in
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path, isDirectory: &isDirectory)
            return exists && !isDirectory.boolValue
        }.sorted()
    }

    private static func append(_ source: URL, path: String, to handle: FileHandle) throws -> Entry {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let size = try input.seekToEnd()
        try input.seek(toOffset: 0)
        var entry = Entry(path: path, size: size, checksum: 0, offset: try handle.offset())
        let header = entry.header
        try handle.write(contentsOf: header)

        var checksum: UInt = 0
        var written: UInt64 = 0
        while let data = try autoreleasepool(invoking: { try input.read(upToCount: 1 << 20) }), !data.isEmpty {
            try Task.checkCancellation()
            checksum = Self.checksum(data, checksum)
            written += UInt64(data.count)
            try handle.write(contentsOf: data)
        }
        guard written == size else { throw Failure.changedWhilePacking(path) }
        // The checksum is only known now, but belongs in front of the content.
        entry.checksum = UInt32(checksum)
        let end = try handle.offset()
        try handle.seek(toOffset: entry.offset)
        try handle.write(contentsOf: entry.header)
        try handle.seek(toOffset: end)
        return entry
    }

    private static func appendDirectory(_ entries: [Entry], to handle: FileHandle) throws {
        let start = try handle.offset()
        try handle.write(contentsOf: directory(of: entries, at: start))
    }

    fileprivate static func checksum(_ data: Data, _ previous: UInt) -> UInt {
        return data.withUnsafeBytes { bytes in
            UInt(crc32_z(uLong(previous), bytes.bindMemory(to: Bytef.self).baseAddress, bytes.count))
        }
    }
}

// MARK: The ZIP format
// See https://pkware.cachefly.net/webdocs/casestudies/APPNOTE.TXT. Numbers that are too large for the original format
// are replaced by the highest possible value, and written in the additional fields of ZIP64. A recording of
// about 12 minutes already has more files than the original format allows.

extension RecordingZip {
    fileprivate static let entrySignature: UInt64 = 0x04034b50
    private static let directorySignature: UInt64 = 0x02014b50
    private static let endSignature: UInt64 = 0x06054b50
    private static let zip64EndSignature: UInt64 = 0x06064b50
    private static let zip64LocatorSignature: UInt64 = 0x07064b50
    fileprivate static let max32 = UInt64(UInt32.max)
    private static let max16 = UInt64(UInt16.max)

    /// The list of all entries and the end of the ZIP file.
    /// - Parameter start: Where the list starts in the ZIP file.
    static func directory(of entries: [Entry], at start: UInt64) -> Data {
        var data = Data()
        for entry in entries {
            // Only the numbers that are too large, in this order.
            let large = [entry.size, entry.size, entry.offset].filter { $0 >= max32 }
            data.append(directorySignature, bytes: 4)
            data.append(large.isEmpty ? 20 : 45, bytes: 2) // Made by version
            data.append(entry.commonFields(needsZip64: !large.isEmpty))
            data.append(UInt64(large.isEmpty ? 0 : 4 + 8 * large.count), bytes: 2)
            data.append(0, bytes: 2) // Comment
            data.append(0, bytes: 2) // Disk
            data.append(0, bytes: 2) // Internal attributes
            data.append(0, bytes: 4) // External attributes
            data.append(min(entry.offset, max32), bytes: 4)
            data.append(Data(entry.path.utf8))
            if !large.isEmpty { data.appendZip64Field(large) }
        }
        let size = UInt64(data.count)
        let count = UInt64(entries.count)
        if count >= max16 || size >= max32 || start >= max32 {
            data.append(zip64EndSignature, bytes: 4)
            data.append(44, bytes: 8) // Length of the rest of this part
            data.append(45, bytes: 2)
            data.append(45, bytes: 2)
            data.append(0, bytes: 4)
            data.append(0, bytes: 4)
            data.append(count, bytes: 8)
            data.append(count, bytes: 8)
            data.append(size, bytes: 8)
            data.append(start, bytes: 8)
            data.append(zip64LocatorSignature, bytes: 4)
            data.append(0, bytes: 4)
            data.append(start + size, bytes: 8)
            data.append(1, bytes: 4)
        }
        data.append(endSignature, bytes: 4)
        data.append(0, bytes: 2)
        data.append(0, bytes: 2)
        data.append(min(count, max16), bytes: 2)
        data.append(min(count, max16), bytes: 2)
        data.append(min(size, max32), bytes: 4)
        data.append(min(start, max32), bytes: 4)
        data.append(0, bytes: 2)
        return data
    }

    private static func readEntries(_ handle: FileHandle) throws -> [Entry] {
        let length = try handle.seekToEnd()
        // The app writes no comment, so the end always has the same length.
        guard length >= 22 else { throw Failure.notAZip }
        let end = try handle.read((length - 22)..<length)
        guard end.number(at: 0, bytes: 4) == endSignature else { throw Failure.notAZip }
        var count = end.number(at: 10, bytes: 2)
        var size = end.number(at: 12, bytes: 4)
        var start = end.number(at: 16, bytes: 4)
        if count == max16 || size == max32 || start == max32 {
            guard length >= 42 else { throw Failure.notAZip }
            let locator = try handle.read((length - 42)..<(length - 22))
            guard locator.number(at: 0, bytes: 4) == zip64LocatorSignature else { throw Failure.notAZip }
            let position = locator.number(at: 8, bytes: 8)
            guard position < length, length - position >= 56 else { throw Failure.notAZip }
            let zip64End = try handle.read(position..<(position + 56))
            guard zip64End.number(at: 0, bytes: 4) == zip64EndSignature else { throw Failure.notAZip }
            count = zip64End.number(at: 32, bytes: 8)
            size = zip64End.number(at: 40, bytes: 8)
            start = zip64End.number(at: 48, bytes: 8)
        }
        guard start <= length, size <= length - start else { throw Failure.notAZip }
        let entries = try parseDirectory(try handle.read(start..<(start + size)))
        guard UInt64(entries.count) == count else { throw Failure.notAZip }
        for entry in entries where entry.offset >= start || entry.size > start - entry.offset {
            throw Failure.damaged(entry.path)
        }
        return entries
    }

    /// Reads what `directory(of:at:)` has written, up to the end of the list.
    static func parseDirectory(_ data: Data) throws -> [Entry] {
        var entries: [Entry] = []
        var position = 0
        while position + 46 <= data.count, data.number(at: position, bytes: 4) == directorySignature {
            let pathLength = Int(data.number(at: position + 28, bytes: 2))
            let extraLength = Int(data.number(at: position + 30, bytes: 2))
            let commentLength = Int(data.number(at: position + 32, bytes: 2))
            let next = position + 46 + pathLength + extraLength + commentLength
            guard next <= data.count else { throw Failure.notAZip }
            let path = String(decoding: data.part(at: position + 46, bytes: pathLength), as: UTF8.self)
            guard data.number(at: position + 10, bytes: 2) == 0 else { throw Failure.compressed(path) }

            var numbers = [data.number(at: position + 24, bytes: 4), data.number(at: position + 20, bytes: 4),
                           data.number(at: position + 42, bytes: 4)]
            var large = zip64Field(in: data.part(at: position + 46 + pathLength, bytes: extraLength))
            for index in numbers.indices where numbers[index] == max32 {
                guard large.count >= 8 else { throw Failure.damaged(path) }
                numbers[index] = large.number(at: 0, bytes: 8)
                large = Data(large.dropFirst(8))
            }
            guard numbers[0] == numbers[1] else { throw Failure.damaged(path) }
            entries.append(Entry(path: path, size: numbers[0], checksum: UInt32(data.number(at: position + 16, bytes: 4)), offset: numbers[2]))
            position = next
        }
        return entries
    }

    /// Empty if there is none.
    private static func zip64Field(in extra: Data) -> Data {
        var position = 0
        while position + 4 <= extra.count {
            let length = Int(extra.number(at: position + 2, bytes: 2))
            guard position + 4 + length <= extra.count else { break }
            if extra.number(at: position, bytes: 2) == 1 {
                return extra.part(at: position + 4, bytes: length)
            }
            position += 4 + length
        }
        return Data()
    }
}

private extension RecordingZip.Entry {
    /// What comes before the content.
    var header: Data {
        let isLarge = size >= RecordingZip.max32
        var data = Data()
        data.append(RecordingZip.entrySignature, bytes: 4)
        data.append(commonFields(needsZip64: isLarge))
        data.append(isLarge ? 20 : 0, bytes: 2)
        data.append(Data(path.utf8))
        if isLarge { data.appendZip64Field([size, size]) }
        return data
    }

    /// The fields from the needed version to the length of the path, which the header and the list have in common.
    func commonFields(needsZip64: Bool) -> Data {
        var data = Data()
        data.append(needsZip64 ? 45 : 20, bytes: 2) // Needed version
        data.append(1 << 11, bytes: 2) // The path is UTF-8
        data.append(0, bytes: 2) // Not compressed
        data.append(0, bytes: 2) // Time
        data.append(1 << 5 | 1, bytes: 2) // Date, 1980-01-01. The real times are in the files.
        data.append(UInt64(checksum), bytes: 4)
        data.append(min(size, RecordingZip.max32), bytes: 4)
        data.append(min(size, RecordingZip.max32), bytes: 4)
        data.append(UInt64(path.utf8.count), bytes: 2)
        return data
    }
}

private extension FileHandle {
    /// Fails if the file is shorter.
    func read(_ range: Range<UInt64>) throws -> Data {
        guard !range.isEmpty else { return Data() }
        try seek(toOffset: range.lowerBound)
        guard let data = try read(upToCount: range.count), data.count == range.count else { throw RecordingZip.Failure.notAZip }
        return data
    }
}

private extension Data {
    mutating func append(_ number: UInt64, bytes: Int) {
        for index in 0..<bytes {
            append(UInt8(truncatingIfNeeded: number >> (8 * UInt64(index))))
        }
    }

    mutating func appendZip64Field(_ numbers: [UInt64]) {
        append(1, bytes: 2)
        append(UInt64(8 * numbers.count), bytes: 2)
        numbers.forEach { append($0, bytes: 8) }
    }

    func part(at position: Int, bytes: Int) -> Data {
        return Data(self[(startIndex + position)..<(startIndex + position + bytes)])
    }

    /// Lowest byte first, like all numbers in a ZIP file.
    func number(at position: Int, bytes: Int) -> UInt64 {
        return (0..<bytes).reduce(0) { $0 | UInt64(self[startIndex + position + $1]) << (8 * UInt64($1)) }
    }
}
