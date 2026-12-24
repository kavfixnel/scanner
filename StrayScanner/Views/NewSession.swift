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

    // The height of the slider and the controls, with the space around them.
    private let bottomHeight: CGFloat = 172
    private let topBarHeight: CGFloat = 44

    var body: some View {
        GeometryReader { geometry in
            // The camera image is in landscape, and is shown upright and whole, as wide as the screen.
            let image = settings.resolution.size
            let width = min(geometry.size.width, geometry.size.height * image.height / image.width)
            let height = width * image.width / image.height
            // Ends above the slider if there is room. Taller images start at the top, with the controls over them.
            let controlsTop = geometry.size.height - bottomHeight
            let imageTop = max(0, controlsTop - height)

            ZStack(alignment: .top) {
                RecordSessionManager(controller: controller)
                    .frame(width: width, height: height)
                    .padding(.top, imageTop)
                if controller.depthOpacity > 0 {
                    DepthLegend()
                        .padding(.leading, 12)
                        .padding(.top, max(imageTop, topBarHeight) + 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(spacing: 16) {
                    topBar
                    Spacer(minLength: 0)
                    depthSlider
                    controls
                }
                .padding(.bottom, 16)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            controller.onFinished = { dismiss() }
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
                    .glassCapsule(interactive: true)
                    .accessibilityLabel("Back to recordings")
                }
                Spacer()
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
        .padding(.horizontal, 14)
        .frame(height: 32)
        .background(isRecording ? Color.red : Color(white: 0.17), in: Capsule())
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
        .frame(height: 44)
        // Dark, so that the labels stay readable over a bright image.
        .background(.black.opacity(0.6), in: Capsule())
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

    private var controls: some View {
        ZStack {
            HStack {
                settingsButton
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.plain)
                    .disabled(isRecording)
                    .opacity(isRecording ? 0.45 : 1.0)
                Spacer()
                if settings.gpsEnabled {
                    gpsStatus
                }
            }
            RecordButton(isRecording: isRecording) {
                controller.toggleRecording()
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
    }

    private var settingsButton: some View {
        Button(action: { showingSettings = true }) {
            HStack(spacing: 6) {
                Text("\(settings.resolution.rawValue) · \(settings.fps)")
                if settings.photosEnabled {
                    Image(systemName: "photo")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .contentShape(Capsule())
        }
        .glassCapsule(interactive: true)
        .accessibilityLabel("Recording settings")
        .accessibilityValue("\(settings.resolution.rawValue), \(settings.fps) frames per second")
        .popover(isPresented: $showingSettings) {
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
        .background(.black.opacity(0.6), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private func formatTime(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        return String(format: "%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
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
        .background(.black.opacity(0.6), in: Capsule())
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
            toggle("Photos", detail: "One every \(Int(PhotoInterval)) seconds while recording", isOn: $settings.photosEnabled)
            toggle("GPS", detail: "Saves your location with the recording", isOn: $settings.gpsEnabled)
            Divider().padding(.vertical, 6)
            Text(settings.sizeEstimate.description)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
        }
        .padding(.vertical, 10)
        .frame(width: 290)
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
                if selected {
                    Image(systemName: "checkmark").fontWeight(.semibold)
                }
            }
            .padding(.horizontal, 18)
            .frame(minHeight: detail == nil ? 40 : 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
