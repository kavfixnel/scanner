//
//  OdometryEncoder.swift
//  StrayScanner
//
//  Created by Kenneth Blomqvist on 1/31/21.
//  Copyright © 2021 Stray Robots. All rights reserved.
//

import Foundation
import ARKit

class IMUEncoder {
    // Core Motion measures acceleration in units of this many m/s^2.
    private static let standardGravity = 9.80665

    let path: URL
    let fileHandle: FileHandle
    private let lock = NSLock()
    private var closed = false
    private(set) var hasFailed = false

    init(url: URL) {
        self.path = url
        FileManager.default.createFile(atPath: self.path.absoluteString,  contents:Data("".utf8), attributes: nil)
        do {
            try "".write(to: self.path, atomically: true, encoding: .utf8)
            self.fileHandle = try FileHandle(forWritingTo: self.path)
            let heading: String = "timestamp, a_x, a_y, a_z, alpha_x, alpha_y, alpha_z\n"
            self.fileHandle.write(heading.data(using: .utf8)!)
        } catch let error {
            print("Can't create file \(self.path.absoluteString). \(error.localizedDescription)")
            preconditionFailure("Can't open imu file for writing.")
        }
    }

    /// Takes the acceleration in g, as Core Motion delivers it.
    func add(timestamp: Double, linear: simd_double3, angular: simd_double3) {
        let linear = linear * Self.standardGravity
        let line = "\(timestamp), \(linear.x), \(linear.y), \(linear.z), \(angular.x), \(angular.y), \(angular.z)\n"
        lock.lock()
        defer { lock.unlock() }
        // Writing to a closed file would crash.
        // After a failed write, the last line can be cut off, so nothing may follow it.
        if closed || hasFailed { return }
        do {
            try self.fileHandle.write(contentsOf: line.data(using: .utf8)!)
        } catch let error {
            // For example because the storage is full.
            print("Could not write imu data. \(error.localizedDescription)")
            hasFailed = true
        }
    }

    func done() {
        lock.lock()
        defer { lock.unlock() }
        closed = true
        do {
            try self.fileHandle.close()
        } catch let error {
            print("Closing imu \(self.path.absoluteString) file handle failed. \(error.localizedDescription)")
        }
    }
}
