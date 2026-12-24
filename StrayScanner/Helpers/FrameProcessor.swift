//
//  FrameProcessor.swift
//  StrayScanner
//

import ARKit
import os

/// Receives the camera frames, draws them and records them, all away from the main thread, so that the app stays responsive.
class FrameProcessor: NSObject, ARSessionDelegate {
    /// Called on the main thread when a photo is being saved.
    var onPhoto: (() -> Void)?
    /// Called on the main thread when another hint, or none, should be shown while recording.
    var onHint: ((ScanHint?) -> Void)?

    // The other properties are only used on this queue. The session delivers its frames there.
    let queue = DispatchQueue(label: "frameQueue", qos: .userInitiated)
    private let renderQueue = DispatchQueue(label: "renderQueue", qos: .userInteractive)
    // Drawing waits for the screen. While it does, newer frames are not drawn, but still recorded.
    private let renderSemaphore = DispatchSemaphore(value: 1)
    private let renderer: CameraRenderer
    private var imageSize: CGSize = .zero
    private var isDrawing: Bool = true
    private var encoder: DatasetEncoder?
    private var takesPhotos: Bool = false
    private var isTakingPhoto: Bool = false
    private var lastPhotoTimestamp: TimeInterval?
    private var hintDetector = ScanHintDetector()
    private var formatChange: OSSignpostIntervalState?

    init(renderer: CameraRenderer) {
        self.renderer = renderer
    }

    func setDepthOpacity(_ opacity: Float) {
        renderQueue.async { self.renderer.depthOpacity = opacity }
    }

    /// Frames of another size are ignored. After changing the resolution, a few can still arrive in the old one.
    func expectFrames(size: CGSize) {
        queue.async {
            self.imageSize = size
            self.isDrawing = true
            self.endFormatChange()
            self.formatChange = signposter.beginInterval("Start camera")
        }
    }

    func startRecording(encoder: DatasetEncoder, takesPhotos: Bool, exposureLocked: Bool) {
        queue.async {
            self.encoder = encoder
            self.takesPhotos = takesPhotos
            self.isTakingPhoto = false
            self.lastPhotoTimestamp = nil
            self.hintDetector = ScanHintDetector(exposureLocked: exposureLocked)
        }
    }

    /// When this returns, no more frames are added to the recording. The last picture stays on the screen.
    func stop() {
        queue.sync {
            encoder = nil
            isDrawing = false
        }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard frame.camera.imageResolution == imageSize else { return }
        endFormatChange()
        if isDrawing {
            draw(frame)
        }
        if let encoder = encoder {
            encoder.add(frame: frame)
            if takesPhotos {
                takePhotoIfNeeded(session: session, encoder: encoder, timestamp: frame.timestamp)
            }
            updateHint(frame)
        }
    }

    private func updateHint(_ frame: ARFrame) {
        var movesTooFast = false
        if case .limited(.excessiveMotion) = frame.camera.trackingState {
            movesTooFast = true
        }
        let previous = hintDetector.hint
        let hint = hintDetector.add(frame, movesTooFast: movesTooFast)
        if hint != previous {
            DispatchQueue.main.async { self.onHint?(hint) }
        }
    }

    private func endFormatChange() {
        if let interval = formatChange {
            signposter.endInterval("Start camera", interval)
            formatChange = nil
        }
    }

    private func draw(_ frame: ARFrame) {
        guard renderSemaphore.wait(timeout: .now()) == .success else { return }
        renderQueue.async {
            autoreleasepool {
                signposter.withIntervalSignpost("Draw frame") {
                    self.renderer.render(frame: frame)
                }
            }
            self.renderSemaphore.signal()
        }
    }

    private func takePhotoIfNeeded(session: ARSession, encoder: DatasetEncoder, timestamp: TimeInterval) {
        if isTakingPhoto { return }
        if let last = lastPhotoTimestamp, timestamp - last < PhotoInterval { return }
        isTakingPhoto = true
        lastPhotoTimestamp = timestamp
        session.captureHighResolutionFrame { [weak self, weak encoder] (photo, error) in
            guard let self = self else { return }
            self.queue.async {
                // The recording can be over by the time the photo arrives.
                guard let encoder = encoder, self.encoder === encoder else { return }
                self.isTakingPhoto = false
                if let photo = photo {
                    if encoder.add(photo: photo) {
                        DispatchQueue.main.async { self.onPhoto?() }
                    }
                } else {
                    print("Could not take photo. \(error?.localizedDescription ?? "")")
                }
            }
        }
    }
}
