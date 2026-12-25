//
//  ExposureLock.swift
//  StrayScanner
//

import AVFoundation

/// The parts of a camera that ExposureLock needs. The simulator has no camera, so tests use a made-up one.
protocol LockableCamera: AnyObject {
    var exposureMode: AVCaptureDevice.ExposureMode { get set }
    var whiteBalanceMode: AVCaptureDevice.WhiteBalanceMode { get set }
    var isAdjustingExposure: Bool { get }
    var isAdjustingWhiteBalance: Bool { get }
    func isExposureModeSupported(_ exposureMode: AVCaptureDevice.ExposureMode) -> Bool
    func isWhiteBalanceModeSupported(_ whiteBalanceMode: AVCaptureDevice.WhiteBalanceMode) -> Bool
    func lockForConfiguration() throws
    func unlockForConfiguration()
}

extension AVCaptureDevice: LockableCamera {}

/// Keeps the exposure time, ISO and white balance of the camera the same for a whole recording.
///
/// iOS still adjusts the brightness of the finished picture for a few seconds after a change from dark to bright, or back.
/// Custom exposure and global tone mapping didn't change that on an iPhone 17 Pro with iOS 27.2.1.
class ExposureLock {
    // Only set while locked.
    private var camera: LockableCamera?

    var isLocked: Bool { camera != nil }

    /// Locks both exposure and white balance, or neither. Returns whether they are locked.
    @discardableResult
    func lock(_ camera: LockableCamera?) -> Bool {
        if isLocked { return true }
        guard let camera = camera,
              camera.isExposureModeSupported(.locked), camera.isWhiteBalanceModeSupported(.locked),
              configure(camera, {
                  // Right after the camera starts, it is still adjusting. The automatic modes finish that once, and then lock.
                  let finishExposure = camera.isAdjustingExposure && camera.isExposureModeSupported(.autoExpose)
                  let finishWhiteBalance = camera.isAdjustingWhiteBalance && camera.isWhiteBalanceModeSupported(.autoWhiteBalance)
                  camera.exposureMode = finishExposure ? .autoExpose : .locked
                  camera.whiteBalanceMode = finishWhiteBalance ? .autoWhiteBalance : .locked
              }) else {
            print("Could not lock exposure and white balance.")
            return false
        }
        self.camera = camera
        return true
    }

    /// Lets the camera adjust itself again. Does nothing if it isn't locked.
    func unlock() {
        guard let camera = camera else { return }
        self.camera = nil
        _ = configure(camera) {
            if camera.isExposureModeSupported(.continuousAutoExposure) {
                camera.exposureMode = .continuousAutoExposure
            }
            if camera.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                camera.whiteBalanceMode = .continuousAutoWhiteBalance
            }
        }
    }

    private func configure(_ camera: LockableCamera, _ change: () -> Void) -> Bool {
        do {
            try camera.lockForConfiguration()
        } catch {
            print("Could not configure the camera. \(error.localizedDescription)")
            return false
        }
        change()
        camera.unlockForConfiguration()
        return true
    }
}
