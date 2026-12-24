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
import Combine

// Seconds between two photos while recording.
let PhotoInterval: TimeInterval = 2.0
// Locations older than this many seconds are not recorded, and the GPS status shows that there is no signal.
let MaxLocationAge: TimeInterval = 15.0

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
class RecordSessionViewController : UIViewController, ObservableObject, ARSessionDelegate, CLLocationManagerDelegate {
    let settings = RecordingSettings()
    /// How much of the depth map is visible, from 0 for only the camera image to 1 for only the depth map.
    @Published var depthOpacity: Float = 0.5 {
        didSet { renderer?.depthOpacity = depthOpacity }
    }
    @Published private(set) var photoCount: Int = 0
    @Published private(set) var gpsLabel: String = "GPS off"
    @Published private(set) var hasGpsFix: Bool = false
    @Published private(set) var startedRecording: Date?
    /// The size of the files of the current recording so far.
    @Published private(set) var recordedBytes: Int64 = 0
    /// Called when a recording is done and the view can be closed.
    var onFinished: (() -> Void)?

    private var settingsObservers: Set<AnyCancellable> = []
    private var unsupported: Bool = false
    private var arConfiguration: ARWorldTrackingConfiguration?
    private let session = ARSession()
    private let motionManager = CMMotionManager()
    private let locationManager = CLLocationManager()
    private var latestLocation: CLLocation?
    private let metalView = MetalView()
    private var renderer: CameraRenderer?
    private var updateGpsLabelTimer: Timer?
    private var updateSizeTimer: Timer?
    private var dataContext: NSManagedObjectContext!
    private var datasetEncoder: DatasetEncoder?
    private let imuOperationQueue = OperationQueue()
    private var isTakingPhoto: Bool = false
    private var lastPhotoTimestamp: TimeInterval?

    override func loadView() {
        view = metalView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let appDelegate = UIApplication.shared.delegate as? AppDelegate else { return }
        self.dataContext = appDelegate.persistentContainer.newBackgroundContext()
        self.renderer = CameraRenderer(layer: metalView.layer)
        renderer?.depthOpacity = depthOpacity

        metalView.backgroundColor = .black
        session.delegate = self
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        // Otherwise iOS can stop the updates for good when the device is held still during a recording.
        locationManager.pausesLocationUpdatesAutomatically = false

        imuOperationQueue.qualityOfService = .userInitiated
        observeSettings()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateGpsLabel()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        startSession()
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
        datasetEncoder = nil
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        session.pause()
    }

    private func observeSettings() {
        // Published values arrive just before they are set, so wait for the next turn of the run loop.
        settings.$resolution.removeDuplicates().dropFirst().map { _ in }
            .merge(with: settings.$photosEnabled.removeDuplicates().dropFirst().map { _ in })
            // Restarting the camera blocks the main thread, so let the settings menu show the new choice first.
            .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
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
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
    }

    /// Restarts the camera if the chosen settings need another video format.
    private func updateVideoFormat() {
        guard startedRecording == nil, let configuration = arConfiguration,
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

    private func startRawIMU() {
        if self.motionManager.isAccelerometerAvailable {
            self.motionManager.accelerometerUpdateInterval = 1.0 / 1200.0 // Set update rate
            self.motionManager.startAccelerometerUpdates(to: imuOperationQueue) { [weak self] (data, error) in
                guard let data = data else {
                    if let error = error {
                        print("Error retrieving accelerometer data: \(error.localizedDescription)")
                    }
                    return
                }
                self?.datasetEncoder?.addRawAccelerometer(data: data)
            }
        } else {
            print("Accelerometer not available on this device.")
        }

        if self.motionManager.isGyroAvailable {
            self.motionManager.gyroUpdateInterval = 1.0 / 1200.0 // Set update rate
            self.motionManager.startGyroUpdates(to: imuOperationQueue) { [weak self] (data, error) in
                guard let data = data else {
                    if let error = error {
                        print("Error retrieving gyroscope data: \(error.localizedDescription)")
                    }
                    return
                }
                self?.datasetEncoder?.addRawGyroscope(data: data)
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
        if unsupported {
            showUnsupportedAlert()
        } else if startedRecording == nil {
            startRecording()
        } else {
            stopRecording()
        }
    }

    private func startRecording() {
        // The settings may have changed just before.
        updateVideoFormat()
        guard let configuration = arConfiguration else { return }
        // The settings can't be changed in the middle of a recording.
        startedRecording = Date()
        photoCount = 0
        isTakingPhoto = false
        lastPhotoTimestamp = nil
        datasetEncoder = DatasetEncoder(arConfiguration: configuration, fpsDivider: configuration.videoFormat.framesPerSecond / settings.fps)
        // Updates can be sparse when standing still, so begin with the most recent fix.
        if let location = latestLocation, -location.timestamp.timeIntervalSinceNow < MaxLocationAge {
            datasetEncoder?.add(location: location)
        }
        recordedBytes = 0
        updateSizeTimer?.invalidate()
        updateSizeTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self, let encoder = self.datasetEncoder else { return }
            self.recordedBytes = encoder.writtenBytes()
        }
        startRawIMU()
    }

    private func stopRecording() {
        guard let started = self.startedRecording else {
            print("Hasn't started recording. Something is wrong.")
            return
        }
        startedRecording = nil
        updateSizeTimer?.invalidate()
        // Stop IMU updates
        stopRawIMU()
        datasetEncoder?.wrapUp()
        if let encoder = datasetEncoder {
            switch encoder.status {
                case .allGood:
                    saveRecording(started, encoder)
                case .videoEncodingError, .directoryCreationError:
                    showError()
                    return
            }
        } else {
            print("No dataset encoder. Something is wrong.")
        }
        onFinished?()
    }

    private func saveRecording(_ started: Date, _ encoder: DatasetEncoder) {
        let sessionCount = countSessions()
        
        let duration = Date().timeIntervalSince(started)
        let entity = NSEntityDescription.entity(forEntityName: "Recording", in: self.dataContext)!
        let recording: Recording = Recording(entity: entity, insertInto: self.dataContext)
        recording.setValue(datasetEncoder!.id, forKey: "id")
        recording.setValue(duration, forKey: "duration")
        recording.setValue(started, forKey: "createdAt")
        recording.setValue("Recording \(sessionCount)", forKey: "name")
        recording.setValue(datasetEncoder!.rgbFilePath.relativeString, forKey: "rgbFilePath")
        recording.setValue(datasetEncoder!.depthFilePath.relativeString, forKey: "depthFilePath")
        do {
            try self.dataContext.save()
        } catch let error as NSError {
            print("Could not save recording. \(error), \(error.userInfo)")
        }
    }

    private func showError() {
        let controller = UIAlertController(title: "Error",
            message: "Something went wrong when encoding video. This should not have happened. You might want to file a bug report.",
            preferredStyle: .alert)
        controller.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default Action"), style: .default, handler: { _ in
            self.onFinished?()
        }))
        self.present(controller, animated: true, completion: nil)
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

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        // After changing the resolution, a few frames can still arrive in the old one.
        guard frame.camera.imageResolution == arConfiguration?.videoFormat.imageResolution else { return }
        renderer?.render(frame: frame)
        if startedRecording != nil {
            if let encoder = datasetEncoder {
                encoder.add(frame: frame)
                if settings.photosEnabled {
                    takePhotoIfNeeded(encoder: encoder, timestamp: frame.timestamp)
                }
            } else {
                print("There is no video encoder. That can't be good.")
            }
        }
    }

    private func takePhotoIfNeeded(encoder: DatasetEncoder, timestamp: TimeInterval) {
        if isTakingPhoto { return }
        if let last = lastPhotoTimestamp, timestamp - last < PhotoInterval { return }
        isTakingPhoto = true
        lastPhotoTimestamp = timestamp
        session.captureHighResolutionFrame { [weak self, weak encoder] (photo, error) in
            DispatchQueue.main.async {
                // The recording can be over by the time the photo arrives.
                guard let self = self, let encoder = encoder, self.startedRecording != nil, self.datasetEncoder === encoder else { return }
                self.isTakingPhoto = false
                if let photo = photo {
                    if encoder.add(photo: photo) {
                        self.photoCount += 1
                    }
                } else {
                    print("Could not take photo. \(error?.localizedDescription ?? "")")
                }
            }
        }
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
        // The settings popover is usually still open, and only the topmost view controller can show an alert.
        var presenter: UIViewController = view.window?.rootViewController ?? self
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        presenter.present(alert, animated: true)
    }

    private func showUnsupportedAlert() {
        let alert = UIAlertController(title: "Unsupported device", message: "This device doesn't seem to have the required level of ARKit support.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default, handler: { _ in
            self.onFinished?()
        }))
        self.present(alert, animated: true)
    }
    
    private func countSessions() -> Int {
        guard let appDelegate = UIApplication.shared.delegate as? AppDelegate else { return 0 }
        let request = NSFetchRequest<NSManagedObject>(entityName: "Recording")
        do {
            let fetched: [NSManagedObject] = try appDelegate.persistentContainer.viewContext.fetch(request)
            return fetched.count
        } catch let error {
            print("Could not fetch sessions for counting. \(error.localizedDescription)")
        }
        return 0
    }
}
