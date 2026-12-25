//
//  ScanHint.swift
//  StrayScanner
//

import CoreVideo
import Foundation
import ImageIO
import simd

/// Tells the user while recording what to change, because problems with a scan are otherwise only noticed later.
enum ScanHint: CaseIterable {
    // The most urgent one comes first.
    case slowDown
    case addLight
    case moveCloser

    var title: String {
        switch self {
            case .slowDown: return "Slow down"
            case .addLight: return "Add more light"
            case .moveCloser: return "Move closer"
        }
    }

    var symbol: String {
        switch self {
            case .slowDown: return "tortoise.fill"
            case .addLight: return "sun.max.fill"
            case .moveCloser: return "arrow.down.right.and.arrow.up.left"
        }
    }

    /// The problem has to last this many seconds before the hint is shown.
    fileprivate var delay: TimeInterval {
        return self == .slowDown ? 0.3 : 1.0
    }
}

/// Decides from the camera frames which hint to show. The limits come from real recordings of rooms, where hints should be rare.
struct ScanHintDetector {
    /// In meters per second. Normal scanning stays below 0.6.
    static let maxSpeed: Float = 0.8
    /// In degrees per second. Normal scanning stays below 50.
    static let maxTurnRate: Float = 60.0
    /// ISO times exposure time in seconds. The camera of an iPhone 17 Pro exposes for 1/100 s, and lit rooms need at most ISO 3200.
    /// The reported ISO is rounded to steps such as 4000 and 5000. The limit is between these two, so that tiny differences in the time don't matter.
    static let maxExposure: Double = 45.0
    /// In meters. The LiDAR sensor doesn't reach farther.
    static let maxDistance: Float = 5.0

    // Speed is measured over this many seconds. It is shorter than the delay of the hint, so a single jump of the tracking shows no hint.
    private static let speedInterval: TimeInterval = 0.25
    // Light and distance change slowly, so they are not checked in each frame.
    private static let checkInterval: TimeInterval = 0.25
    // The problem has to be gone for this many seconds before the hint disappears.
    private static let clearDelay: TimeInterval = 1.5
    // After a longer time without frames, for example because of a phone call, everything starts anew.
    private static let maxGap: TimeInterval = 0.5

    /// With locked exposure, the camera doesn't react to the light anymore, so the hint for more light looks at the image instead.
    let exposureLocked: Bool
    // The exposure that the camera chose, and how bright the image was with it.
    private var lockedExposure: (exposure: Double, brightness: Double)?
    private(set) var hint: ScanHint?
    private var poses: [(time: TimeInterval, transform: simd_float4x4)] = []
    private var lastCheck: TimeInterval?
    private var isDark = false
    private var isFar = false
    // The problems that lasted long enough, and since when the others differ from that.
    private var problems: Set<ScanHint> = []
    private var changes: [ScanHint: TimeInterval] = [:]

    init(exposureLocked: Bool = false) {
        self.exposureLocked = exposureLocked
    }

    /// Returns the hint to show after this frame. `movesTooFast` is true when the tracking reports it.
    mutating func add(_ frame: CapturedFrame, movesTooFast: Bool = false) -> ScanHint? {
        let time = frame.timestamp
        if let last = poses.last, time - last.time > Self.maxGap || time < last.time {
            let lockedExposure = self.lockedExposure
            self = ScanHintDetector(exposureLocked: exposureLocked)
            // The camera is still locked in the same way.
            self.lockedExposure = lockedExposure
        }
        let isFast = isMovingFast(time, frame.cameraTransform) || movesTooFast
        if lastCheck.map({ time - $0 >= Self.checkInterval }) ?? true {
            lastCheck = time
            isDark = neededExposure(for: frame) >= Self.maxExposure
            isFar = frame.depthMap.map(Self.isFar) ?? false
        }
        update(.slowDown, isFast, time)
        update(.addLight, isDark, time)
        update(.moveCloser, isFar, time)
        // A hint stays until its problem is solved, so that they don't alternate.
        if hint.map({ !problems.contains($0) }) ?? true {
            hint = ScanHint.allCases.first { problems.contains($0) }
        }
        return hint
    }

    private mutating func update(_ hint: ScanHint, _ isProblem: Bool, _ time: TimeInterval) {
        let isKnown = problems.contains(hint)
        guard isProblem != isKnown else {
            changes[hint] = nil
            return
        }
        let start = changes[hint] ?? time
        changes[hint] = start
        guard time - start >= (isKnown ? Self.clearDelay : hint.delay) else { return }
        changes[hint] = nil
        if isProblem {
            problems.insert(hint)
        } else {
            problems.remove(hint)
        }
    }

    private mutating func isMovingFast(_ time: TimeInterval, _ transform: simd_float4x4) -> Bool {
        poses.append((time, transform))
        // Keep one pose that is at least as old as the interval.
        while poses.count > 2 && time - poses[1].time >= Self.speedInterval {
            poses.removeFirst()
        }
        let first = poses[0]
        guard time - first.time >= Self.speedInterval else { return false }
        let seconds = Float(time - first.time)
        let distance = simd_distance(first.transform.columns.3, transform.columns.3)
        let turn = (simd_quatf(first.transform).inverse * simd_quatf(transform)).normalized
        // The same rotation can be written with both signs. This takes the shorter way.
        let degrees = 2 * acos(min(1, abs(turn.real))) * 180 / .pi
        return distance / seconds > Self.maxSpeed || degrees / seconds > Self.maxTurnRate
    }

    /// The exposure that the camera would choose for this frame, or 0 if nothing is known about the light.
    private mutating func neededExposure(for frame: CapturedFrame) -> Double {
        guard let exposure = Self.exposure(exif: frame.exifData) else { return 0 }
        guard exposureLocked, let brightness = Self.brightness(of: frame.capturedImage) else { return exposure }
        guard let locked = lockedExposure, abs(exposure - locked.exposure) <= 0.01 * locked.exposure else {
            // The camera chose this exposure just now, for example because it was still adjusting when the recording started.
            lockedExposure = (exposure, brightness)
            return exposure
        }
        // Half as much light needs twice the exposure.
        return exposure * locked.brightness / brightness
    }

    /// ISO times exposure time in seconds.
    private static func exposure(exif: [String: Any]) -> Double? {
        guard let iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue,
              let seconds = (exif[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue else { return nil }
        return iso * seconds
    }

    // Images store brightness with a gamma curve. This is the amount of light for each stored value.
    private static let light = (0...255).map { pow(Double($0) / 255, 2.2) }

    /// The average amount of light in a camera image, from just above 0 for black to 1 for white. Nil for other image formats.
    static func brightness(of image: CVPixelBuffer) -> Double? {
        guard CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
              CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        // A small part of the pixels is enough.
        let step = 16
        var count = 0
        var sum = 0.0
        for y in stride(from: 0, to: CVPixelBufferGetHeight(image), by: step) {
            let row = (base + y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
            for x in stride(from: 0, to: CVPixelBufferGetWidth(image), by: step) {
                count += 1
                sum += light[Int(row[x])]
            }
        }
        // Never 0, because the light is divided by it.
        return max(sum / Double(count), 0.0001)
    }

    /// True if more than half of the depth map is out of reach.
    static func isFar(depthMap: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPixelFormatType(depthMap) == kCVPixelFormatType_DepthFloat32,
              CVPixelBufferLockBaseAddress(depthMap, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(depthMap) else { return false }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(depthMap)
        // A part of the pixels is enough.
        let step = 4
        var count = 0
        var far = 0
        for y in stride(from: 0, to: CVPixelBufferGetHeight(depthMap), by: step) {
            let row = (base + y * bytesPerRow).assumingMemoryBound(to: Float32.self)
            for x in stride(from: 0, to: CVPixelBufferGetWidth(depthMap), by: step) {
                count += 1
                if row[x] > maxDistance { far += 1 }
            }
        }
        return far * 2 > count
    }
}
