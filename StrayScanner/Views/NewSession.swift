//
//  NewSession.swift
//  Stray Scanner
//
//  Created by Kenneth Blomqvist on 11/28/20.
//  Copyright © 2020 Stray Robots. All rights reserved.
//

import SwiftUI

struct RecordSessionManager: UIViewControllerRepresentable {
    let controller: RecordSessionViewController

    func makeUIViewController(context: Context) -> RecordSessionViewController {
        return controller
    }

    func updateUIViewController(_ uiViewController: RecordSessionViewController, context: Context) {}
}

struct NewSessionView: View {
    @StateObject private var controller = RecordSessionViewController()

    var body: some View {
        RecordingView(controller: controller, settings: controller.settings)
    }
}

private struct RecordingView: View {
    @ObservedObject var controller: RecordSessionViewController
    @ObservedObject var settings: RecordingSettings
    @State private var showingSettings = false
    @Environment(\.dismiss) private var dismiss

    private var isRecording: Bool { controller.startedRecording != nil }

    private let topBarHeight: CGFloat = 44
    private let sliderHeight: CGFloat = 44
    // The space below the record button, above the home indicator.
    private let bottomMargin: CGFloat = 23

    var body: some View {
        GeometryReader { geometry in
            // Positions are measured from the top of the safe area, so the top of the screen is at a negative one.
            let screenTop = -geometry.safeAreaInsets.top
            let recordButtonTop = geometry.size.height - bottomMargin - RecordButton.size
            // The camera image is in landscape, and is shown upright and whole, as wide as the screen if there is room.
            let image = settings.resolution.size
            let maxHeight = recordButtonTop - 12 - screenTop
            let width = min(geometry.size.width, maxHeight * image.height / image.width)
            let height = width * image.width / image.height
            // In the middle between the top bar and the record button. Taller images start at the top of the screen, behind the top bar.
            let freeHeight = recordButtonTop - topBarHeight
            let imageTop = height <= freeHeight ? topBarHeight + (freeHeight - height) / 2 : screenTop

            ZStack(alignment: .top) {
                RecordSessionManager(controller: controller)
                    .frame(width: width, height: height)
                    .offset(y: imageTop)
                topBar
                imageLabels
                    .offset(y: max(imageTop, topBarHeight) + 12)
                depthSlider
                    .offset(y: imageTop + height - 14 - sliderHeight)
                RecordButton(isRecording: isRecording) {
                    controller.toggleRecording()
                }
                .offset(y: recordButtonTop)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            // Without the list, the closure would hold on to this view and its controller, which would then never be released.
            controller.onFinished = { [dismiss] in dismiss() }
        }
    }

    private var topBar: some View {
        ZStack {
            HStack {
                if !isRecording {
                    Button(action: { dismiss() }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .cameraGlassButton(in: Circle())
                    .accessibilityLabel("Back to recordings")
                    Spacer()
                    settingsButton
                }
            }
            timer
        }
        .foregroundStyle(.white)
        .frame(height: topBarHeight)
        .padding(.horizontal, 16)
    }

    private var timer: some View {
        HStack(spacing: 10) {
            if let started = controller.startedRecording {
                TimelineView(.periodic(from: started, by: 1)) { context in
                    Text(formatTime(context.date.timeIntervalSince(started)))
                }
                Text(controller.recordedBytes.formatted(.byteCount(style: .file)))
                if settings.photosEnabled {
                    Label("\(controller.photoCount)", systemImage: "photo")
                        .accessibilityLabel("\(controller.photoCount) photos")
                }
            } else {
                Text(formatTime(0))
            }
        }
        .font(.headline)
        .monospacedDigit()
        // The top bar has no room for larger text.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .padding(.horizontal, 14)
        .frame(height: 32)
        .cameraGlassLabel(in: Capsule(), tint: isRecording ? .red : .black.opacity(0.45))
    }

    private var imageLabels: some View {
        ZStack {
            // A hint takes the place of the other labels, so that it covers little of the image.
            if let hint = controller.hint {
                ScanHintLabel(hint: hint)
                    .transition(.opacity)
            } else {
                HStack {
                    if controller.depthOpacity > 0 {
                        DepthLegend()
                    }
                    Spacer()
                    if settings.gpsEnabled {
                        gpsStatus
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(height: 28)
        .padding(.horizontal, 16)
        .animation(.easeInOut(duration: 0.2), value: controller.hint)
        .onChange(of: controller.hint) { _, hint in
            if let hint = hint {
                AccessibilityNotification.Announcement(hint.title).post()
            }
        }
    }

    /// Blends from only the camera image to only the depth map. Tapping a label goes all the way to its end.
    private var depthSlider: some View {
        HStack(spacing: 0) {
            sliderLabel("Camera", depthOpacity: 0)
            Slider(value: $controller.depthOpacity, in: 0...1) {
                Text("Blend between camera and LiDAR")
            }
            .tint(.white)
            sliderLabel("LiDAR", depthOpacity: 1)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.white)
        .frame(height: sliderHeight)
        .cameraGlassLabel(in: Capsule())
        .padding(.horizontal, 16)
    }

    private func sliderLabel(_ title: String, depthOpacity: Float) -> some View {
        Button(action: { withAnimation { controller.depthOpacity = depthOpacity } }) {
            Text(title)
                .padding(.horizontal, 16)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show only \(title)")
    }

    private var settingsButton: some View {
        Button(action: { showingSettings = true }) {
            HStack(spacing: 4) {
                Text("\(settings.resolution.rawValue) · \(settings.fps)")
                if settings.photosEnabled {
                    Image(systemName: "photo")
                }
            }
            .font(.subheadline.weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.large)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .cameraGlassButton(in: Capsule())
        .accessibilityLabel("Recording settings")
        .accessibilityValue("\(settings.resolution.rawValue), \(settings.fps) frames per second")
        .popover(isPresented: $showingSettings, arrowEdge: .top) {
            RecordingSettingsView(settings: settings)
                .presentationCompactAdaptation(.popover)
        }
    }

    private var gpsStatus: some View {
        HStack(spacing: 6) {
            Image(systemName: "location.fill")
            Text(controller.gpsLabel)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(controller.hasGpsFix ? Color.yellow : Color.white)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .cameraGlassLabel(in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private func formatTime(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        return String(format: "%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
    }
}

private struct ScanHintLabel: View {
    let hint: ScanHint

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: hint.symbol)
                .accessibilityHidden(true)
            Text(hint.title)
        }
        .font(.headline)
        // The row has no room for larger text.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .foregroundStyle(.black)
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(.yellow, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// Explains the depth colors. These are the same as in Shaders.metal.
private struct DepthLegend: View {
    private let gradient = Gradient(stops: [
        .init(color: Color(red: 1.000, green: 0.925, blue: 0.588), location: 0.0),
        .init(color: Color(red: 1.000, green: 0.690, blue: 0.282), location: 0.18),
        .init(color: Color(red: 0.941, green: 0.361, blue: 0.314), location: 0.38),
        .init(color: Color(red: 0.659, green: 0.212, blue: 0.549), location: 0.58),
        .init(color: Color(red: 0.322, green: 0.180, blue: 0.588), location: 0.78),
        .init(color: Color(red: 0.094, green: 0.094, blue: 0.329), location: 1.0)
    ])

    var body: some View {
        HStack(spacing: 8) {
            Text("Near")
            Capsule()
                .fill(LinearGradient(gradient: gradient, startPoint: .leading, endPoint: .trailing))
                .frame(width: 72, height: 6)
            Text("Far")
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .cameraGlassLabel(in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Distance colors, from light for near to dark for far")
    }
}

private struct RecordingSettingsView: View {
    @ObservedObject var settings: RecordingSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Resolution")
            ForEach(VideoResolution.available) { resolution in
                row(title: resolution.rawValue, detail: detail(resolution), selected: resolution == settings.resolution) {
                    settings.resolution = resolution
                }
            }
            Divider().padding(.vertical, 6)
            heading("Frame rate")
            ForEach(RecordingSettings.frameRates, id: \.self) { fps in
                row(title: "\(fps) fps", detail: nil, selected: fps == settings.fps) {
                    settings.fps = fps
                }
                .disabled(fps > settings.cameraFps)
                .opacity(fps > settings.cameraFps ? 0.4 : 1.0)
            }
            Divider().padding(.vertical, 6)
            toggle("Photos", detail: "One every \(Int(PhotoInterval)) seconds", isOn: $settings.photosEnabled)
            toggle("GPS", detail: "Saves your location", isOn: $settings.gpsEnabled)
            toggle("Lock exposure", detail: "Steadier brightness and colors", isOn: $settings.exposureLockEnabled)
            Divider().padding(.vertical, 6)
            Text(settings.sizeEstimate.description)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
        }
        .padding(.vertical, 10)
        .frame(width: 268)
    }

    private func detail(_ resolution: VideoResolution) -> String {
        let maxFps = resolution.videoFormat(forPhotos: false)?.framesPerSecond ?? 0
        return "\(Int(resolution.size.width)) × \(Int(resolution.size.height)), up to \(maxFps) fps"
    }

    private func toggle(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
    }

    private func row(title: String, detail: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let detail = detail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                // Always there, so that it moves at once instead of fading in and out.
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .transaction { $0.animation = nil }
            .padding(.horizontal, 18)
            .frame(minHeight: detail == nil ? 40 : 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
