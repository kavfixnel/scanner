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

/// Keeps the brightness and colors of the camera image the same for a whole recording.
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
