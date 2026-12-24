//
//  CapturedFrame.swift
//  StrayScanner
//

import ARKit
import AVFoundation

/// The parts of a camera frame that are saved in a recording. The tests record made-up frames, because an ARFrame can't be created.
protocol CapturedFrame {
    var timestamp: TimeInterval { get }
    var capturedImage: CVPixelBuffer { get }
    var depthMap: CVPixelBuffer? { get }
    var confidenceMap: CVPixelBuffer? { get }
    var cameraTransform: simd_float4x4 { get }
    var cameraIntrinsics: simd_float3x3 { get }
    var lensDistortionCenter: CGPoint? { get }
    var lensDistortionLookupTable: Data? { get }
    var exifData: [String: Any] { get }
}

extension ARFrame: CapturedFrame {
    var depthMap: CVPixelBuffer? { sceneDepth?.depthMap }
    var confidenceMap: CVPixelBuffer? { sceneDepth?.confidenceMap }
    var cameraTransform: simd_float4x4 { camera.transform }
    var cameraIntrinsics: simd_float3x3 { camera.intrinsics }
    var lensDistortionCenter: CGPoint? { capturedDepthData?.cameraCalibrationData?.lensDistortionCenter }
    var lensDistortionLookupTable: Data? { capturedDepthData?.cameraCalibrationData?.lensDistortionLookupTable }
}
