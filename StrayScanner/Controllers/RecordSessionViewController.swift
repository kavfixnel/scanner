//
//  RecordSessionViewController.swift
//  Stray Scanner
//
//  Created by Kenneth Blomqvist on 11/28/20.
//  Copyright © 2020 Stray Robots. All rights reserved.
//

import Foundation
import UIKit
import Metal
import ARKit
import CoreData
import CoreMotion
import CoreLocation
import os
import Combine

// Seconds between two photos while recording.
let PhotoInterval: TimeInterval = 2.0
// Locations older than this many seconds are not recorded, and the GPS status shows that there is no signal.
let MaxLocationAge: TimeInterval = 15.0
// About one minute of 4K video with photos.
let MinFreeStorage: Int64 = 400_000_000

class MetalView : UIView {
    override class var layerClass: AnyClass {
        get {
            return CAMetalLayer.self
        }
    }
    override var layer: CAMetalLayer {
        return super.layer as! CAMetalLayer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = traitCollection.displayScale
        layer.contentsScale = scale
        layer.drawableSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
    }
}

/// Runs the camera session and records it. NewSessionView shows its published state and the controls.
class RecordSessionViewController : UIViewController, ObservableObject, CLLocationManagerDelegate {
    let settings = RecordingSettings()
    /// How much of the depth map is visible, from 0 for only the camera image to 1 for only the depth map.
    @Published var depthOpacity: Float = 0.5 {
        didSet { frameProcessor?.setDepthOpacity(depthOpacity) }
    }
    @Published private(set) var photoCount: Int = 0
    @Published private(set) var gpsLabel: String = "GPS off"
    @Published private(set) var hasGpsFix: Bool = false
    @Published private(set) var startedRecording: Date?
    /// The size of the files of the current recording so far.
    @Published private(set) var recordedBytes: Int64 = 0
    /// What to change for a better scan. Only while recording.
    @Published private(set) var hint: ScanHint?
    /// Called when a recording is done and the view can be closed.
    var onFinished: (() -> Void)?

    private var settingsObservers: Set<AnyCancellable> = []
    private var unsupported: Bool = false
    private var arConfiguration: ARWorldTrackingConfiguration?
    private let session = ARSession()
    private let motionManager = CMMotionManager()
    private let locationManager = CLLocationManager()
    private let exposureLock = ExposureLock()
    private var latestLocation: CLLocation?
    private let metalView = MetalView()
    private var frameProcessor: FrameProcessor?
    private var updateGpsLabelTimer: Timer?
    private var updateSizeTimer: Timer?
    private var dataContext: NSManagedObjectContext!
    private var datasetEncoder: DatasetEncoder?
    private let imuOperationQueue = OperationQueue()
    // Set when a recording was made. The view is closing then, and must not start another one.
    private var isFinished: Bool = false

    override func loadView() {
        view = metalView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let appDelegate = UIApplication.shared.delegate as? AppDelegate else { return }
        self.dataContext = appDelegate.persistentContainer.newBackgroundContext()
        let frameProcessor = FrameProcessor(renderer: CameraRenderer(layer: metalView.layer))
        frameProcessor.setDepthOpacity(depthOpacity)
        frameProcessor.onPhoto = { [weak self] in
            guard let self = self, self.startedRecording != nil else { return }
            self.photoCount += 1
        }
        frameProcessor.onHint = { [weak self] hint in
            guard let self = self, self.startedRecording != nil else { return }
            self.hint = hint
        }
        self.frameProcessor = frameProcessor

        metalView.backgroundColor = .black
        session.delegateQueue = frameProcessor.queue
        session.delegate = frameProcessor
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        // Otherwise iOS can stop the updates for good when the device is held still during a recording.
        locationManager.pausesLocationUpdatesAutomatically = false

        imuOperationQueue.qualityOfService = .userInitiated
        imuOperationQueue.maxConcurrentOperationCount = 1
        observeSettings()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        RecordingPacker.shared.isPaused = true
        updateGpsLabel()
        // The camera takes a while to start, so don't wait for the end of the opening animation.
        startSession()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        startLocationUpdates()
        // Without a signal there are no location updates, so check regularly if the latest location is too old.
        updateGpsLabelTimer?.invalidate()
        updateGpsLabelTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.updateGpsLabel()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        updateGpsLabelTimer?.invalidate()
        updateSizeTimer?.invalidate()
        locationManager.stopUpdatingLocation()
        exposureLock.unlock()
        frameProcessor?.stop()
        stopRawIMU()
        datasetEncoder = nil
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        session.pause()
        RecordingPacker.shared.isPaused = false
        packRecordings()
    }

    private func packRecordings() {
        (UIApplication.shared.delegate as? AppDelegate)?.appDaemon?.packRecordings()
    }

    private func observeSettings() {
        // Published values arrive just before they are set, so wait for the next turn of the run loop.
        settings.$resolution.removeDuplicates().dropFirst().map { _ in }
            .merge(with: settings.$photosEnabled.removeDuplicates().dropFirst().map { _ in })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.updateVideoFormat() }
            .store(in: &settingsObservers)
        settings.$gpsEnabled.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.gpsSettingChanged() }
            .store(in: &settingsObservers)
    }

    private func startSession() {
        guard ARWorldTrackingConfiguration.isSupported && ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) else {
            print("AR is not supported.")
            unsupported = true
            return
        }
        let config = ARWorldTrackingConfiguration()
        if let videoFormat = settings.resolution.videoFormat(forPhotos: settings.photosEnabled) {
            config.videoFormat = videoFormat
        }
        config.frameSemantics.insert(.sceneDepth)
        arConfiguration = config
        frameProcessor?.expectFrames(size: config.videoFormat.imageResolution)
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
    }

    /// Restarts the camera if the chosen settings need another video format.
    private func updateVideoFormat() {
        guard !isFinished, startedRecording == nil, let configuration = arConfiguration,
              let videoFormat = settings.resolution.videoFormat(forPhotos: settings.photosEnabled),
              videoFormat != configuration.videoFormat else { return }
        startSession()
    }

    // When GPS is on, location updates run whenever this view is visible, so that there is time to get a good fix before recording starts.
    private func startLocationUpdates() {
        if unsupported || !settings.gpsEnabled { return }
        switch locationManager.authorizationStatus {
            case .notDetermined:
                locationManager.requestWhenInUseAuthorization()
            case .authorizedWhenInUse, .authorizedAlways:
                locationManager.startUpdatingLocation()
            default:
                print("No location access. Recording without GPS.")
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Also called when the manager is created. In that case, viewDidAppear starts the updates.
        if viewIfLoaded?.window != nil {
            startLocationUpdates()
            updateGpsLabel()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // An update can still arrive right after GPS was turned off.
        if !settings.gpsEnabled { return }
        for location in locations where -location.timestamp.timeIntervalSinceNow < MaxLocationAge {
            latestLocation = location
            if startedRecording != nil {
                datasetEncoder?.add(location: location)
            }
        }
        updateGpsLabel()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        print("Error retrieving location: \(error.localizedDescription)")
    }

    private func startRawIMU(encoder: DatasetEncoder) {
        if self.motionManager.isAccelerometerAvailable {
            self.motionManager.accelerometerUpdateInterval = 1.0 / 1200.0 // Set update rate
            self.motionManager.startAccelerometerUpdates(to: imuOperationQueue) { (data, error) in
                guard let data = data else {
                    if let error = error {
                        print("Error retrieving accelerometer data: \(error.localizedDescription)")
                    }
                    return
                }
                encoder.addRawAccelerometer(data: data)
            }
        } else {
            print("Accelerometer not available on this device.")
        }

        if self.motionManager.isGyroAvailable {
            self.motionManager.gyroUpdateInterval = 1.0 / 1200.0 // Set update rate
            self.motionManager.startGyroUpdates(to: imuOperationQueue) { (data, error) in
                guard let data = data else {
                    if let error = error {
                        print("Error retrieving gyroscope data: \(error.localizedDescription)")
                    }
                    return
                }
                encoder.addRawGyroscope(data: data)
            }
        } else {
            print("Gyroscope not available on this device.")
        }
    }

    private func stopRawIMU() {
        if self.motionManager.isAccelerometerActive {
            self.motionManager.stopAccelerometerUpdates()
            print("Stopped accelerometer updates.")
        }
        if self.motionManager.isGyroActive {
            self.motionManager.stopGyroUpdates()
            print("Stopped gyroscope updates.")
        }
    }
    
    func toggleRecording() {
        if isFinished { return }
        if unsupported {
            showUnsupportedAlert()
        } else if startedRecording == nil {
            startRecording()
        } else {
            stopRecording()
        }
    }

    private func hasFreeStorage() -> Bool {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        // Recordings can still be made if the system doesn't tell.
        guard let bytes = values?.volumeAvailableCapacityForImportantUsage else { return true }
        return bytes > MinFreeStorage
    }

    private func startRecording() {
        // The settings may have changed just before.
        updateVideoFormat()
        guard let configuration = arConfiguration else { return }
        if !hasFreeStorage() {
            let alert = UIAlertController(title: "Not enough storage", message: "Free up some storage on this device to make a recording.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .cancel))
            Self.presentOnTop(alert)
            return
        }
        // The settings can't be changed in the middle of a recording.
        startedRecording = Date()
        photoCount = 0
        if settings.exposureLockEnabled {
            exposureLock.lock(ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera)
        }
        let encoder = DatasetEncoder(videoSize: configuration.videoFormat.imageResolution, cameraFps: configuration.videoFormat.framesPerSecond, settings: .init(
            resolution: settings.resolution.rawValue,
            framesPerSecond: settings.fps,
            photos: settings.photosEnabled,
            gps: settings.gpsEnabled,
            exposureLocked: exposureLock.isLocked))
        datasetEncoder = encoder
        // Updates can be sparse when standing still, so begin with the most recent fix.
        if let location = latestLocation, -location.timestamp.timeIntervalSinceNow < MaxLocationAge {
            encoder.add(location: location)
        }
        frameProcessor?.startRecording(encoder: encoder, takesPhotos: settings.photosEnabled, exposureLocked: exposureLock.isLocked)
        recordedBytes = 0
        updateSizeTimer?.invalidate()
        updateSizeTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self, let encoder = self.datasetEncoder else { return }
            self.recordedBytes = encoder.writtenBytes()
        }
        startRawIMU(encoder: encoder)
    }

    /// Closes the view right away. The recording appears in the list once all of its files are complete.
    private func stopRecording() {
        guard let started = startedRecording, let encoder = datasetEncoder else {
            print("Hasn't started recording. Something is wrong.")
            return
        }
        let interval = signposter.beginInterval("Save recording")
        let duration = Date().timeIntervalSince(started)
        isFinished = true
        startedRecording = nil
        hint = nil
        datasetEncoder = nil
        updateSizeTimer?.invalidate()
        exposureLock.unlock()
        frameProcessor?.stop()
        stopRawIMU()

        // Keeps the app running until the recording is saved, even if the user leaves it now.
        var backgroundTask = UIBackgroundTaskIdentifier.invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
        let imuQueue = imuOperationQueue
        DispatchQueue.global(qos: .userInitiated).async {
            imuQueue.waitUntilAllOperationsAreFinished()
            encoder.wrapUp()
            DispatchQueue.main.async {
                if !encoder.deleteIfEmpty() {
                    // Also list a recording with an error, because the rest of its files can still be useful.
                    self.saveRecording(started, duration, encoder)
                    self.packRecordings()
                    if encoder.status != .allGood {
                        self.showError()
                    }
                }
                signposter.endInterval("Save recording", interval)
                if backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundTask)
                    backgroundTask = .invalid
                }
            }
        }
        onFinished?()
    }

    private func saveRecording(_ started: Date, _ duration: TimeInterval, _ encoder: DatasetEncoder) {
        let context: NSManagedObjectContext = dataContext
        context.performAndWait {
            let entity = NSEntityDescription.entity(forEntityName: "Recording", in: context)!
            let recording: Recording = Recording(entity: entity, insertInto: context)
            recording.setValue(encoder.id, forKey: "id")
            recording.setValue(duration, forKey: "duration")
            recording.setValue(started, forKey: "createdAt")
            recording.setValue((try? ScanNames.next(in: context)) ?? "Scan", forKey: "name")
            recording.setValue(encoder.rgbFilePath.relativeString, forKey: "rgbFilePath")
            recording.setValue(encoder.depthFilePath.relativeString, forKey: "depthFilePath")
            do {
                try context.save()
            } catch let error as NSError {
                print("Could not save recording. \(error), \(error.userInfo)")
            }
        }
        NotificationCenter.default.post(name: NSNotification.Name("sessionsChanged"), object: nil)
    }

    private func showError() {
        let alert = UIAlertController(title: "Error",
            message: "Something went wrong when saving the last recording. Some of its data may be missing. Check that your device has enough free storage.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default Action"), style: .default))
        // This view is closing, and nothing can be shown until it is gone.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            RecordSessionViewController.presentOnTop(alert)
        }
    }

    /// Only the topmost view controller can show an alert.
    private static func presentOnTop(_ alert: UIAlertController) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard var presenter = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController else { return }
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        presenter.present(alert, animated: true)
    }

    private func gpsSettingChanged() {
        if settings.gpsEnabled {
            startLocationUpdates()
            if [.denied, .restricted].contains(locationManager.authorizationStatus) {
                showLocationAccessAlert()
            }
        } else {
            locationManager.stopUpdatingLocation()
            latestLocation = nil
        }
        updateGpsLabel()
    }

    private func updateGpsLabel() {
        let label = makeGpsLabel()
        if gpsLabel != label {
            gpsLabel = label
        }
        let hasFix = label.hasPrefix("GPS ±")
        if hasGpsFix != hasFix {
            hasGpsFix = hasFix
        }
    }

    private func makeGpsLabel() -> String {
        if !settings.gpsEnabled {
            return "GPS off"
        }
        let hasAccess = [.authorizedWhenInUse, .authorizedAlways].contains(locationManager.authorizationStatus)
        if hasAccess && locationManager.accuracyAuthorization == .reducedAccuracy {
            // Precise Location is turned off for this app.
            return "GPS coarse"
        }
        guard hasAccess, let location = latestLocation, location.horizontalAccuracy >= 0,
              -location.timestamp.timeIntervalSinceNow < MaxLocationAge else {
            return "No GPS"
        }
        return "GPS ±\(Int(location.horizontalAccuracy.rounded(.up))) m"
    }

    private func showLocationAccessAlert() {
        let alert = UIAlertController(title: "No location access", message: "To record GPS, allow location access for this app in Settings.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        alert.addAction(UIAlertAction(title: "Settings", style: .default, handler: { _ in
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }))
        // The settings popover is usually still open.
        Self.presentOnTop(alert)
    }

    private func showUnsupportedAlert() {
        let alert = UIAlertController(title: "Unsupported device", message: "This device doesn't seem to have the required level of ARKit support.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default, handler: { _ in
            self.onFinished?()
        }))
        self.present(alert, animated: true)
    }
}
