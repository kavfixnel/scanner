//
//  OdometryEncoder.swift
//  StrayScanner
//
//  Created by Kenneth Blomqvist on 1/31/21.
//  Copyright © 2021 Stray Robots. All rights reserved.
//

import Foundation
import Accelerate
import ARKit
import AVFoundation

class OdometryEncoder {
    let path: URL
    var transforms: [simd_float4x4] = []
    let fileHandle: FileHandle
    private(set) var hasFailed = false
    
    init(url: URL) {
        self.path = url
        do {
            try "".write(to: self.path, atomically: true, encoding: .utf8)
            self.fileHandle = try FileHandle(forWritingTo: self.path)
            self.fileHandle.write("timestamp, frame, x, y, z, qx, qy, qz, qw, fx, fy, cx, cy, distortion_center_x, distortion_center_y\n".data(using: .utf8)!)
        } catch let error {
            print("Can't create file \(self.path.absoluteString). \(error.localizedDescription)")
            preconditionFailure("Can't open odometry file for writing.")
        }
        
    }

    func add(frame: ARFrame, currentFrame: Int) {
        // After a failed write, the last line can be cut off, so nothing may follow it.
        if hasFailed { return }
        let transform = frame.camera.transform
        transforms.append(transform)
        let (xyz, q) = OdometryEncoder.pose(of: frame.camera)
        let frameNumber = String(format: "%06d", currentFrame)

        let intrinsics = frame.camera.intrinsics
        let fx = intrinsics.columns.0.x
        let fy = intrinsics.columns.1.y
        let cx = intrinsics.columns.2.x
        let cy = intrinsics.columns.2.y

        let distortionCenter = frame.capturedDepthData?.cameraCalibrationData?.lensDistortionCenter
        let dcx = distortionCenter.map { "\($0.x)" } ?? ""
        let dcy = distortionCenter.map { "\($0.y)" } ?? ""

        let line = "\(frame.timestamp), \(frameNumber), \(xyz.x), \(xyz.y), \(xyz.z), \(q.x), \(q.y), \(q.z), \(q.w), \(fx), \(fy), \(cx), \(cy), \(dcx), \(dcy)\n"
        do {
            try self.fileHandle.write(contentsOf: line.data(using: .utf8)!)
        } catch let error {
            // For example because the storage is full.
            print("Could not write odometry. \(error.localizedDescription)")
            hasFailed = true
        }
    }

    func done() {
        do {
            try self.fileHandle.close()
        } catch let error {
            print("Can't close odometry file \(self.path.absoluteString). \(error.localizedDescription)")
        }
    }

    /// Position and rotation (as x, y, z, w) of the camera, in the convention used in the dataset.
    static func pose(of camera: ARCamera) -> (vector_float3, vector_float4) {
        let q_AC = simd_quatf(ix: 1.0, iy: 0.0, iz: 0.0, r: 0.0)
        let q_WA = simd_quatf(camera.transform)
        return (getTranslation(T: camera.transform), (q_WA * q_AC).vector)
    }

    private static func getTranslation(T: simd_float4x4) -> vector_float3 {
        let t = T[3]
        return vector_float3(t.x, t.y, t.z)
    }
}
