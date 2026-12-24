//
//  ExposureLockTests.swift
//  StrayScannerTests
//

import XCTest
import AVFoundation
@testable import StrayScanner

/// Like a real camera, it only accepts supported modes, and only while it is locked for configuration.
private class MadeUpCamera: LockableCamera {
    var supportedExposureModes: Set<AVCaptureDevice.ExposureMode> = [.locked, .autoExpose, .continuousAutoExposure]
    var supportedWhiteBalanceModes: Set<AVCaptureDevice.WhiteBalanceMode> = [.locked, .autoWhiteBalance, .continuousAutoWhiteBalance]
    var isAdjustingExposure = false
    var isAdjustingWhiteBalance = false
    var isBusy = false
    private(set) var isConfiguring = false
    private(set) var changes = 0

    var exposureMode = AVCaptureDevice.ExposureMode.continuousAutoExposure {
        didSet { checkChange(supported: supportedExposureModes.contains(exposureMode)) }
    }
    var whiteBalanceMode = AVCaptureDevice.WhiteBalanceMode.continuousAutoWhiteBalance {
        didSet { checkChange(supported: supportedWhiteBalanceModes.contains(whiteBalanceMode)) }
    }

    private func checkChange(supported: Bool) {
        changes += 1
        XCTAssertTrue(supported)
        XCTAssertTrue(isConfiguring)
    }

    func isExposureModeSupported(_ mode: AVCaptureDevice.ExposureMode) -> Bool { supportedExposureModes.contains(mode) }
    func isWhiteBalanceModeSupported(_ mode: AVCaptureDevice.WhiteBalanceMode) -> Bool { supportedWhiteBalanceModes.contains(mode) }

    func lockForConfiguration() throws {
        if isBusy { throw CocoaError(.fileLocking) }
        XCTAssertFalse(isConfiguring)
        isConfiguring = true
    }

    func unlockForConfiguration() {
        XCTAssertTrue(isConfiguring)
        isConfiguring = false
    }
}

class ExposureLockTests: XCTestCase {
    private let camera = MadeUpCamera()
    private let exposureLock = ExposureLock()

    func testLocksBothAndUnlocksBoth() {
        XCTAssertTrue(exposureLock.lock(camera))
        XCTAssertTrue(exposureLock.isLocked)
        XCTAssertEqual(camera.exposureMode, .locked)
        XCTAssertEqual(camera.whiteBalanceMode, .locked)
        XCTAssertFalse(camera.isConfiguring)

        exposureLock.unlock()
        XCTAssertFalse(exposureLock.isLocked)
        XCTAssertEqual(camera.exposureMode, .continuousAutoExposure)
        XCTAssertEqual(camera.whiteBalanceMode, .continuousAutoWhiteBalance)
        XCTAssertFalse(camera.isConfiguring)
    }

    func testCanLockAgainForTheNextRecording() {
        exposureLock.lock(camera)
        exposureLock.unlock()
        XCTAssertTrue(exposureLock.lock(camera))
        XCTAssertEqual(camera.exposureMode, .locked)
        XCTAssertEqual(camera.whiteBalanceMode, .locked)
    }

    func testLetsTheCameraFinishAdjustingFirst() {
        camera.isAdjustingExposure = true
        camera.isAdjustingWhiteBalance = true
        XCTAssertTrue(exposureLock.lock(camera))
        // These modes adjust once and then lock.
        XCTAssertEqual(camera.exposureMode, .autoExpose)
        XCTAssertEqual(camera.whiteBalanceMode, .autoWhiteBalance)
    }

    func testLocksRightAwayIfTheCameraCantAdjustOnce() {
        camera.isAdjustingExposure = true
        camera.isAdjustingWhiteBalance = true
        camera.supportedExposureModes.remove(.autoExpose)
        camera.supportedWhiteBalanceModes.remove(.autoWhiteBalance)
        XCTAssertTrue(exposureLock.lock(camera))
        XCTAssertEqual(camera.exposureMode, .locked)
        XCTAssertEqual(camera.whiteBalanceMode, .locked)
    }

    func testChangesNothingIfOnlyOneCanBeLocked() {
        camera.supportedWhiteBalanceModes.remove(.locked)
        XCTAssertFalse(exposureLock.lock(camera))
        XCTAssertFalse(exposureLock.isLocked)
        XCTAssertEqual(camera.changes, 0)
    }

    func testChangesNothingIfTheCameraIsBusy() {
        camera.isBusy = true
        XCTAssertFalse(exposureLock.lock(camera))
        XCTAssertFalse(exposureLock.isLocked)
        XCTAssertEqual(camera.changes, 0)
    }

    func testDeviceWithoutAConfigurableCamera() {
        XCTAssertFalse(exposureLock.lock(nil))
        XCTAssertFalse(exposureLock.isLocked)
    }

    func testUnlockingWithoutALockChangesNothing() {
        exposureLock.unlock()
        XCTAssertEqual(camera.changes, 0)
    }
}

class ExposureLockSettingTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUpWithError() throws {
        suite = UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testIsOffUntilTurnedOnAndThenRemembered() {
        let settings = RecordingSettings(defaults: defaults)
        XCTAssertFalse(settings.exposureLockEnabled)
        settings.exposureLockEnabled = true
        XCTAssertTrue(RecordingSettings(defaults: defaults).exposureLockEnabled)
        settings.exposureLockEnabled = false
        XCTAssertFalse(RecordingSettings(defaults: defaults).exposureLockEnabled)
    }
}
