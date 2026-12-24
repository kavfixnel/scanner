//
//  DatasetEncoder.swift
//  StrayScanner
//
//  Created by Kenneth Blomqvist on 1/2/21.
//  Copyright © 2021 Stray Robots. All rights reserved.
//

import Foundation
import ARKit
import CryptoKit
import CoreMotion
import CoreLocation
import os

/// Chooses which camera frames are saved, and their times in the video. It goes by the timestamps and doesn't count frames,
/// because the camera delivers fewer frames when the device is hot.
struct FrameTiming {
    private let cameraFps: Double
    private let savedFps: Double
    private let minInterval: TimeInterval
    private var firstTimestamp: TimeInterval?
    private var lastTimestamp: TimeInterval?
    private var videoFrame: Int = -1
    private var savedFrames: Int = 0
    private var elapsedCameraFrames: Double = 0.0

    init(cameraFps: Int, savedFps: Int) {
        self.cameraFps = Double(cameraFps)
        self.savedFps = Double(savedFps)
        // Half a camera frame less, because the times between frames vary a little.
        self.minInterval = savedFps >= cameraFps ? 0.0 : 1.0 / Double(savedFps) - 0.5 / Double(cameraFps)
    }

    func isDue(_ timestamp: TimeInterval) -> Bool {
        guard let last = lastTimestamp else { return true }
        return timestamp - last >= minInterval
    }

    /// Call this for each saved frame. Returns its time in the video, counted in camera frames.
    /// The first one is at 0. It was at -1 in format version 1, and video players skipped it.
    mutating func save(_ timestamp: TimeInterval) -> Int {
        let first = firstTimestamp ?? timestamp
        firstTimestamp = first
        // Rounded for each step, because the camera is often a little slower than its nominal frame rate, which would add up.
        elapsedCameraFrames += ((timestamp - (lastTimestamp ?? timestamp)) * cameraFps).rounded()
        lastTimestamp = timestamp
        savedFrames += 1
        videoFrame = max(Int(((timestamp - first) * cameraFps).rounded()), videoFrame + 1)
        return videoFrame
    }

    /// The time from the first to the last saved frame.
    var duration: TimeInterval {
        guard let first = firstTimestamp, let last = lastTimestamp else { return 0.0 }
        return last - first
    }

    /// How many frames are missing for the chosen frame rate, because the camera or the app was too slow.
    var skippedFrames: Int {
        if savedFrames == 0 { return 0 }
        return max(0, Int((elapsedCameraFrames * savedFps / cameraFps).rounded()) + 1 - savedFrames)
    }
}

class DatasetEncoder {
    enum Status {
        case allGood
        case videoEncodingError
        case directoryCreationError
    }
    private let rgbEncoder: VideoEncoder
    private let depthEncoder: DepthEncoder
    private let confidenceEncoder: ConfidenceEncoder
    private let datasetDirectory: URL
    private let odometryEncoder: OdometryEncoder
    private let imuEncoder: IMUEncoder
    private let distortionEncoder: DistortionEncoder
    private let locationEncoder: LocationEncoder
    private let photoEncoder: PhotoEncoder
    private let sizeCounter = FileSizeCounter()
    private var metadata: RecordingMetadata
    private var lastFrame: ARFrame?
    private var dispatchGroup = DispatchGroup()
    private var savedFrames: Int = 0
    private var frameTiming: FrameTiming
    private let encodingSemaphore = DispatchSemaphore(value: 3) // Limit queued frames to avoid ARFrame retention
    public let id: UUID
    public let rgbFilePath: URL // Relative to app document directory.
    public let depthFilePath: URL // Relative to app document directory.
    public let cameraMatrixPath: URL
    public let odometryPath: URL
    public let imuPath: URL
    public let gpsPath: URL
    public var status = Status.allGood
    private let queue: DispatchQueue
    
    private var latestAccelerometerData: (timestamp: Double, data: simd_double3)?
    private var latestGyroscopeData: (timestamp: Double, data: simd_double3)?


    init(arConfiguration: ARWorldTrackingConfiguration, settings: RecordingMetadata.Settings) {
        self.frameTiming = FrameTiming(cameraFps: arConfiguration.videoFormat.framesPerSecond, savedFps: settings.framesPerSecond)
        self.queue = DispatchQueue(label: "encoderQueue")
        
        let width = arConfiguration.videoFormat.imageResolution.width
        let height = arConfiguration.videoFormat.imageResolution.height
        var theId: UUID = UUID()
        datasetDirectory = DatasetEncoder.createDirectory(id: &theId)
        self.id = theId
        self.rgbFilePath = datasetDirectory.appendingPathComponent("rgb.mp4")
        self.rgbEncoder = VideoEncoder(file: self.rgbFilePath, width: width, height: height, framesPerSecond: arConfiguration.videoFormat.framesPerSecond)
        self.depthFilePath = datasetDirectory.appendingPathComponent("depth", isDirectory: true)
        self.depthEncoder = DepthEncoder(outDirectory: self.depthFilePath)
        let confidenceFilePath = datasetDirectory.appendingPathComponent("confidence", isDirectory: true)
        self.confidenceEncoder = ConfidenceEncoder(outDirectory: confidenceFilePath)
        self.cameraMatrixPath = datasetDirectory.appendingPathComponent("camera_matrix.csv", isDirectory: false)
        self.odometryPath = datasetDirectory.appendingPathComponent("odometry.csv", isDirectory: false)
        self.odometryEncoder = OdometryEncoder(url: self.odometryPath)
        self.imuPath = datasetDirectory.appendingPathComponent("imu.csv", isDirectory: false)
        self.imuEncoder = IMUEncoder(url: self.imuPath)
        self.distortionEncoder = DistortionEncoder(datasetDirectory: datasetDirectory)
        self.gpsPath = datasetDirectory.appendingPathComponent("gps.csv", isDirectory: false)
        self.locationEncoder = LocationEncoder(url: self.gpsPath)
        self.photoEncoder = PhotoEncoder(datasetDirectory: datasetDirectory, sizeCounter: sizeCounter)
        self.metadata = RecordingMetadata(settings: settings, videoSize: .init(width: Int(width), height: Int(height)))
        // Written again with the rest of the details at the end, but the app can be closed before that.
        writeMetadata()
    }

    func add(frame: ARFrame) {
        if !frameTiming.isDue(frame.timestamp) {
            return
        }
        // Drop frame if encoding is backed up to avoid accumulating ARFrame references.
        guard encodingSemaphore.wait(timeout: .now()) == .success else {
            signposter.emitEvent("Skipped frame")
            return
        }
        let videoFrame = frameTiming.save(frame.timestamp)
        let frameNumber: Int = savedFrames
        savedFrames = savedFrames + 1
        dispatchGroup.enter()
        queue.async {
            let interval = signposter.beginInterval("Save frame")
            defer {
                signposter.endInterval("Save frame", interval)
                self.encodingSemaphore.signal()
                self.dispatchGroup.leave()
            }
            if let sceneDepth = frame.sceneDepth {
                self.metadata.depthSize = .init(sceneDepth.depthMap)
                // These take the most time, so do them at the same time.
                DispatchQueue.concurrentPerform(iterations: 2) { index in
                    if index == 0 {
                        self.depthEncoder.encodeFrame(frame: sceneDepth.depthMap, frameNumber: frameNumber)
                    } else if let confidence = sceneDepth.confidenceMap {
                        self.confidenceEncoder.encodeFrame(frame: confidence, frameNumber: frameNumber)
                    } else {
                        print("warning: confidence map missing.")
                    }
                }
            } else {
                print("warning: scene depth missing.")
            }
            self.rgbEncoder.add(frame: VideoEncoderInput(buffer: frame.capturedImage, time: frame.timestamp), currentFrame: videoFrame)
            self.odometryEncoder.add(frame: frame, currentFrame: frameNumber)
            self.distortionEncoder.add(frame: frame, currentFrame: frameNumber)
            self.lastFrame = frame
            self.sizeCounter.add(self.frameFiles(frameNumber))
        }
    }
    
    func addRawAccelerometer(data: CMAccelerometerData) {
        let acceleration = simd_double3(data.acceleration.x, data.acceleration.y, data.acceleration.z)
        latestAccelerometerData = (timestamp: data.timestamp, data: acceleration)
        tryWritingIMUData()
    }

    func addRawGyroscope(data: CMGyroData) {
        let rotationRate = simd_double3(data.rotationRate.x, data.rotationRate.y, data.rotationRate.z)
        latestGyroscopeData = (timestamp: data.timestamp, data: rotationRate)
        tryWritingIMUData()
    }

    func add(location: CLLocation) {
        locationEncoder.add(location: location)
    }

    /// The size in bytes of the files written so far.
    func writtenBytes() -> Int64 {
        return sizeCounter.total + FileSizeCounter.size(of: [rgbFilePath, odometryPath, imuPath, gpsPath])
    }

    private func frameFiles(_ frameNumber: Int) -> [URL] {
        let name = String(format: "%06d", frameNumber)
        return ["depth/\(name).png", "confidence/\(name).png", "distortion/\(name).bin"].map {
            datasetDirectory.appendingPathComponent($0, isDirectory: false)
        }
    }

    func add(photo: ARFrame) -> Bool {
        return photoEncoder.add(frame: photo)
    }

    private func tryWritingIMUData() {
        guard
            let accelerometer = latestAccelerometerData,
            let gyroscope = latestGyroscopeData
        else {
            return
        }

        // Write the row to the CSV with the most recent timestamp
        let timestamp = max(accelerometer.timestamp, gyroscope.timestamp)
        imuEncoder.add(
            timestamp: timestamp,
            linear: accelerometer.data,
            angular: gyroscope.data
        )

        // Clear the buffers after writing
        latestAccelerometerData = nil
        latestGyroscopeData = nil
    }

    /// Finishes all the files. This can take a moment, so don't call it on the main thread.
    func wrapUp() {
        dispatchGroup.wait()
        self.rgbEncoder.finishEncoding()
        self.imuEncoder.done()
        self.odometryEncoder.done()
        self.distortionEncoder.done()
        self.locationEncoder.done()
        self.photoEncoder.done()
        writeIntrinsics()
        metadata.durationSeconds = frameTiming.duration
        metadata.frames = .init(saved: savedFrames, skipped: frameTiming.skippedFrames)
        metadata.photos = .init(saved: photoEncoder.savedPhotos, size: photoEncoder.photoSize)
        writeMetadata()
        if case .error = rgbEncoder.status {
            status = .videoEncodingError
        }
        if case .frameEncodingError = depthEncoder.status {
            status = .videoEncodingError
            print("Something went wrong encoding depth.")
        }
        if case .encodingError = confidenceEncoder.status {
            status = .videoEncodingError
            print("Something went wrong encoding confidence values.")
        }
        if odometryEncoder.hasFailed || imuEncoder.hasFailed || locationEncoder.hasFailed || photoEncoder.hasFailed {
            status = .videoEncodingError
        }
    }

    /// Removes the files of a recording that ended before the first frame.
    func deleteIfEmpty() -> Bool {
        if savedFrames > 0 { return false }
        try? FileManager.default.removeItem(at: datasetDirectory)
        return true
    }

    private func writeMetadata() {
        do {
            try metadata.write(to: datasetDirectory)
        } catch let error {
            print("Could not write the metadata. \(error.localizedDescription)")
            status = .videoEncodingError
        }
    }

    private func writeIntrinsics() {
        if let cameraMatrix = lastFrame?.camera.intrinsics {
            let rows = cameraMatrix.transpose.columns
            var csv: [String] = []
            for row in [rows.0, rows.1, rows.2] {
                let csvLine = "\(row.x), \(row.y), \(row.z)"
                csv.append(csvLine)
            }
            let contents = csv.joined(separator: "\n")
            do {
                try contents.write(to: self.cameraMatrixPath, atomically: true, encoding: String.Encoding.utf8)
            } catch let error {
                print("Could not write camera matrix. \(error.localizedDescription)")
            }
        }
    }

    static private func createDirectory(id: inout UUID) -> URL {
        let directoryId = hashUUID(id: id)
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        var directory = URL(fileURLWithPath: directoryId, relativeTo: url)
        if FileManager.default.fileExists(atPath: directory.absoluteString) {
            // Just in case the first 5 characters clash, try again.
            id = UUID()
            directory = DatasetEncoder.createDirectory(id: &id)
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        } catch let error as NSError {
            print("Error creating directory. \(error), \(error.userInfo)")
        }
        return directory
    }

    static private func hashUUID(id: UUID) -> String {
        var hasher: SHA256 = SHA256()
        hasher.update(data: id.uuidString.data(using: .ascii)!)
        let digest = hasher.finalize()
        var string = ""
        digest.makeIterator().prefix(5).forEach { (byte: UInt8) in
            string += String(format: "%02x", byte)
        }
        print("Hash: \(string)")
        return string
    }
}
