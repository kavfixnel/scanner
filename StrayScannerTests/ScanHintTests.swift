//
//  ScanHintTests.swift
//  StrayScannerTests
//

import CoreVideo
import ImageIO
import simd
import XCTest
@testable import StrayScanner

class ScanHintTests: XCTestCase {
    private struct Frame: CapturedFrame {
        var timestamp: TimeInterval
        var capturedImage: CVPixelBuffer
        var depthMap: CVPixelBuffer?
        var confidenceMap: CVPixelBuffer?
        var cameraTransform = matrix_identity_float4x4
        var cameraIntrinsics = matrix_identity_float3x3
        var lensDistortionCenter: CGPoint?
        var lensDistortionLookupTable: Data?
        var exifData: [String: Any] = [:]
    }

    private let fps = 60.0
    private var detector = ScanHintDetector()
    private var time: TimeInterval = 0.0
    private var position: Float = 0.0
    private var angle: Float = 0.0
    private var image: CVPixelBuffer!

    override func setUpWithError() throws {
        detector = ScanHintDetector()
        time = 1000.0
        position = 0.0
        angle = 0.0
        image = try makeDepthMap { _ in 0 }
    }

    /// Adds frames for this many seconds, in meters and degrees per second. Returns the hint after each frame.
    @discardableResult
    private func scan(_ seconds: Double, speed: Float = 0.3, turnRate: Float = 20.0, iso: Int? = 1600, exposureTime: Double = 0.01,
                      depth: CVPixelBuffer? = nil, movesTooFast: Bool = false) -> [ScanHint?] {
        return (0..<Int((seconds * fps).rounded())).map { _ in
            time += 1.0 / fps
            position += speed / Float(fps)
            angle += turnRate / Float(fps)
            var transform = simd_float4x4(simd_quatf(angle: angle * .pi / 180, axis: SIMD3(0, 1, 0)))
            transform.columns.3 = SIMD4(position, 1, 2, 1)
            let frame = Frame(timestamp: time, capturedImage: image, depthMap: depth,
                cameraTransform: transform, exifData: iso.map { exif(iso: $0, seconds: exposureTime) } ?? [:])
            return detector.add(frame, movesTooFast: movesTooFast)
        }
    }

    private func exif(iso: Int, seconds: Double) -> [String: Any] {
        return [kCGImagePropertyExifISOSpeedRatings as String: [iso], kCGImagePropertyExifExposureTime as String: seconds]
    }

    /// An evenly lit camera image. The light goes from 0 for black to 1 for white.
    private func makeImage(light: Double) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 640, 480, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, nil, &buffer)
        let image = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(image, [])
        defer { CVPixelBufferUnlockBaseAddress(image, []) }
        let value = Int32((pow(light, 1 / 2.2) * 255).rounded())
        memset(try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(image, 0)), value, CVPixelBufferGetBytesPerRowOfPlane(image, 0) * 480)
        return image
    }

    /// The closure gets the position in the map, from 0 at the left to 1 at the right.
    private func makeDepthMap(_ depth: (Float) -> Float32) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 256, 144, kCVPixelFormatType_DepthFloat32, nil, &buffer)
        let map = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(map, [])
        defer { CVPixelBufferUnlockBaseAddress(map, []) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(map))
        for y in 0..<144 {
            let row = (base + y * CVPixelBufferGetBytesPerRow(map)).assumingMemoryBound(to: Float32.self)
            for x in 0..<256 { row[x] = depth(Float(x) / 256) }
        }
        return map
    }

    func testNoHintInANormalScan() throws {
        let hints = scan(20, speed: 0.6, turnRate: 50, iso: 3200, depth: try makeDepthMap { _ in 3 })
        XCTAssertTrue(hints.allSatisfy { $0 == nil })
    }

    func testMovingTooFast() {
        scan(2)
        XCTAssertEqual(scan(1, speed: 1.0).last, .slowDown)
    }

    func testTurningTooFast() {
        scan(2)
        XCTAssertEqual(scan(1, turnRate: 75).last, .slowDown)
        setUpAgain()
        scan(2)
        XCTAssertEqual(scan(1, turnRate: -75).last, .slowDown)
    }

    func testTrackingReportsFastMotion() {
        XCTAssertEqual(scan(1, movesTooFast: true).last, .slowDown)
    }

    func testShortFastMotionShowsNoHint() {
        scan(2)
        XCTAssertTrue((scan(0.2, turnRate: 90) + scan(2)).allSatisfy { $0 == nil })
    }

    func testTrackingJumpShowsNoHint() {
        scan(2)
        position += 0.5
        XCTAssertTrue(scan(2).allSatisfy { $0 == nil })
    }

    func testHintStaysForAMomentAndThenDisappears() {
        scan(1, speed: 1.2)
        XCTAssertEqual(scan(1).last, .slowDown)
        XCTAssertEqual(scan(1).last, .some(nil))
    }

    func testTooDark() {
        XCTAssertEqual(scan(0.8, iso: 6400).last, .some(nil))
        XCTAssertEqual(scan(1, iso: 6400).last, .addLight)
        XCTAssertEqual(scan(3).last, .some(nil))
    }

    func testDarknessDependsOnIsoAndExposureTime() {
        XCTAssertEqual(scan(2, iso: 3200, exposureTime: 0.01).last, .some(nil))
        XCTAssertEqual(scan(2, iso: 6400, exposureTime: 0.01).last, .addLight)
        setUpAgain()
        XCTAssertEqual(scan(2, iso: 3200, exposureTime: 0.02).last, .addLight)
        setUpAgain()
        // The reported time can be slightly different from 1/100 s.
        XCTAssertEqual(scan(2, iso: 4000, exposureTime: 0.0100001).last, .some(nil))
        XCTAssertEqual(scan(2, iso: 5000, exposureTime: 0.0099999).last, .addLight)
        setUpAgain()
        // Nothing is known about the light.
        XCTAssertEqual(scan(2, iso: nil).last, .some(nil))
    }

    func testDarkerPartOfTheRoomWithLockedExposure() throws {
        setUpAgain(exposureLocked: true)
        image = try makeImage(light: 0.2)
        XCTAssertEqual(scan(2, iso: 1600).last, .some(nil))
        // The camera would need ISO 3200 here, and then ISO 6400.
        image = try makeImage(light: 0.1)
        XCTAssertEqual(scan(2, iso: 1600).last, .some(nil))
        image = try makeImage(light: 0.05)
        XCTAssertEqual(scan(2, iso: 1600).last, .addLight)
        image = try makeImage(light: 0.0)
        XCTAssertEqual(scan(2, iso: 1600).last, .addLight)
        image = try makeImage(light: 0.2)
        XCTAssertEqual(scan(3, iso: 1600).last, .some(nil))
    }

    func testStartingInTheDarkWithLockedExposure() throws {
        setUpAgain(exposureLocked: true)
        image = try makeImage(light: 0.2)
        XCTAssertEqual(scan(2, iso: 6400).last, .addLight)
        image = try makeImage(light: 0.4)
        XCTAssertEqual(scan(3, iso: 6400).last, .some(nil))
    }

    func testCameraStillAdjustingWhenItIsLocked() throws {
        setUpAgain(exposureLocked: true)
        // Much too bright at first. That must not count as the right brightness.
        image = try makeImage(light: 0.9)
        scan(0.5, iso: 3200)
        image = try makeImage(light: 0.2)
        XCTAssertTrue(scan(3, iso: 800).allSatisfy { $0 == nil })
    }

    func testLockedExposureIsRememberedAfterAPause() throws {
        setUpAgain(exposureLocked: true)
        image = try makeImage(light: 0.2)
        scan(2, iso: 1600)
        time += 5
        image = try makeImage(light: 0.02)
        XCTAssertEqual(scan(2, iso: 1600).last, .addLight)
    }

    func testImageDoesNotMatterWithoutTheLock() throws {
        image = try makeImage(light: 0.2)
        scan(2, iso: 1600)
        // A black sofa in a lit room, for example.
        image = try makeImage(light: 0.02)
        XCTAssertTrue(scan(2, iso: 1600).allSatisfy { $0 == nil })
    }

    func testBrightnessOfAnImage() throws {
        XCTAssertEqual(try XCTUnwrap(ScanHintDetector.brightness(of: makeImage(light: 0.5))), 0.5, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(ScanHintDetector.brightness(of: makeImage(light: 1))), 1, accuracy: 0.001)
        XCTAssertGreaterThan(try XCTUnwrap(ScanHintDetector.brightness(of: makeImage(light: 0))), 0)
        XCTAssertNil(ScanHintDetector.brightness(of: try makeDepthMap { _ in 1 }))
    }

    func testTooFar() throws {
        XCTAssertEqual(scan(2, depth: try makeDepthMap { _ in 7 }).last, .moveCloser)
        XCTAssertEqual(scan(3, depth: try makeDepthMap { _ in 3 }).last, .some(nil))
    }

    func testFarMeansMoreThanHalfOfTheDepthMap() throws {
        XCTAssertTrue(ScanHintDetector.isFar(depthMap: try makeDepthMap { $0 < 0.6 ? 7 : 2 }))
        // For example a door to another room.
        XCTAssertFalse(ScanHintDetector.isFar(depthMap: try makeDepthMap { $0 < 0.4 ? 7 : 2 }))
        XCTAssertFalse(ScanHintDetector.isFar(depthMap: try makeDepthMap { _ in 4.9 }))
        XCTAssertFalse(ScanHintDetector.isFar(depthMap: try makeDepthMap { _ in .nan }))
    }

    func testOneHintAtATime() throws {
        let far = try makeDepthMap { _ in 7 }
        // The hint that is already there stays, even when a more urgent problem comes up.
        XCTAssertEqual(scan(2, depth: far).last, .moveCloser)
        XCTAssertTrue(scan(2, speed: 1.2, iso: 6400, depth: far).allSatisfy { $0 == .moveCloser })
        // Then the most urgent one of the others follows.
        XCTAssertEqual(scan(3, speed: 1.2, iso: 6400).last, .slowDown)
        XCTAssertEqual(scan(3, iso: 6400).last, .addLight)
    }

    func testStartsAnewAfterAPause() {
        XCTAssertEqual(scan(1, speed: 1.2).last, .slowDown)
        time += 5
        position += 10
        XCTAssertTrue(scan(2).allSatisfy { $0 == nil })
    }

    func testEveryHintHasASymbol() {
        for hint in ScanHint.allCases {
            XCTAssertNotNil(UIImage(systemName: hint.symbol), hint.title)
        }
    }

    private func setUpAgain(exposureLocked: Bool = false) {
        detector = ScanHintDetector(exposureLocked: exposureLocked)
        time += 100
    }
}
