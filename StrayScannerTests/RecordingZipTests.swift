//
//  RecordingZipTests.swift
//  StrayScannerTests
//

import XCTest
@testable import StrayScanner

class RecordingZipTests: XCTestCase {
    private var directory: URL!
    private var folder: URL { directory.appendingPathComponent("0123456789", isDirectory: true) }
    private var file: URL { directory.appendingPathComponent("Scan 1.zip") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)", isDirectory: true)
        for name in ["depth", "photos"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ files: [String: Data]) throws {
        for (name, data) in files {
            try data.write(to: folder.appendingPathComponent(name))
        }
    }

    func testFilesComeBackUnchanged() throws {
        let files = [
            // More than is copied at once.
            "rgb.mp4": Data((0..<2_500_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }),
            "depth/000000.png": Data([1, 2, 3]),
            "metadata.json": Data("{}".utf8),
            "gps.csv": Data()]
        try write(files)
        try RecordingZip.pack(folder, to: file)

        let zip = try RecordingZip(file)
        XCTAssertEqual(zip.entries.map(\.path), ["depth/000000.png", "gps.csv", "metadata.json", "rgb.mp4"].map { "0123456789/\($0)" })
        for (name, data) in files {
            XCTAssertEqual(try zip.data(of: name), data, name)
        }
        XCTAssertNil(zip.entry("000000.png"))
        XCTAssertThrowsError(try zip.data(of: "photos.csv"))
        // The original is still there.
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("rgb.mp4").path))
    }

    func testTheVideoCanBeReadInPlace() throws {
        let video = Data((0..<1000).map { UInt8($0 % 251) })
        try write(["depth/000000.png": Data([9, 9]), "rgb.mp4": video])
        let zip = try RecordingZip.pack(folder, to: file)
        let entry = try XCTUnwrap(zip.entry("rgb.mp4"))
        let start = Int(try zip.contentOffset(of: entry))
        XCTAssertEqual(try Data(contentsOf: file)[start..<(start + 1000)], video)
    }

    func testDamagedFilesAreFound() throws {
        try write(["rgb.mp4": Data(count: 1000)])
        let zip = try RecordingZip.pack(folder, to: file)
        let start = Int(try zip.contentOffset(of: try XCTUnwrap(zip.entry("rgb.mp4"))))
        var data = try Data(contentsOf: file)
        data[start + 500] = 1
        try data.write(to: file)
        XCTAssertThrowsError(try RecordingZip(file).data(of: "rgb.mp4"))

        // Cut off, for example because the app was closed.
        try data.dropLast(10).write(to: file)
        XCTAssertThrowsError(try RecordingZip(file))
        try Data().write(to: file)
        XCTAssertThrowsError(try RecordingZip(file))
    }

    func testAFailureLeavesNothingBehind() {
        XCTAssertThrowsError(try RecordingZip.pack(directory.appendingPathComponent("missing"), to: file))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testMoreFilesThanTheOriginalFormatAllows() throws {
        // 65,535 is already too many, because that number stands for "see ZIP64".
        for count in [65_534, 65_535, 70_000] {
            let entries = (0..<count).map { RecordingZip.Entry(path: "a/\($0)", size: 0, checksum: 0, offset: UInt64($0)) }
            // Enough space for the entries, which are not checked here.
            let start = 70_000
            try (Data(count: start) + RecordingZip.directory(of: entries, at: UInt64(start))).write(to: file)
            XCTAssertEqual(try RecordingZip(file).entries, entries, "\(count) files")
        }
    }

    func testFilesOverFourGigabytes() throws {
        let limit = UInt64(UInt32.max)
        let entries = [
            RecordingZip.Entry(path: "a/small", size: 5, checksum: 1, offset: 0),
            RecordingZip.Entry(path: "a/below", size: limit - 1, checksum: 2, offset: limit - 1),
            RecordingZip.Entry(path: "a/exact", size: limit, checksum: 3, offset: 7),
            RecordingZip.Entry(path: "a/late", size: 6, checksum: 4, offset: limit + 9),
            RecordingZip.Entry(path: "a/both", size: limit * 2, checksum: 5, offset: limit * 3)]
        XCTAssertEqual(try RecordingZip.parseDirectory(RecordingZip.directory(of: entries, at: limit * 6)), entries)
    }

    /// iOS only unpacks ZIP files for reading when they are opened in other apps, so this writes one for `unzip` on the Mac.
    func testLeavesASampleForOtherSoftware() throws {
        guard let path = ProcessInfo.processInfo.environment["SAMPLE_ZIP"] else { throw XCTSkip("Only needed after changing the format") }
        try write(["rgb.mp4": Data(count: 3_000_000), "depth/000000.png": Data([1, 2, 3]), "gps.csv": Data()])
        for index in 0..<66_000 {
            try Data([UInt8(index % 256)]).write(to: folder.appendingPathComponent("photos/\(index).jpg"))
        }
        try RecordingZip.pack(folder, to: URL(fileURLWithPath: path))
    }
}
