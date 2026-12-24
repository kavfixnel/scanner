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
    @State private var showingSettings = false
    @Environment(\.dismiss) private var dismiss

    private var isRecording: Bool { controller.startedRecording != nil }

    var body: some View {
        VStack(spacing: 16) {
            topBar
            viewfinder
            Picker("View", selection: $controller.viewMode) {
                ForEach(ViewMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 300)
            Spacer(minLength: 0)
            controls
        }
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        .frame(height: 44)
        .padding(.horizontal, 16)
    }

    private var timer: some View {
        HStack(spacing: 10) {
            if let started = controller.startedRecording {
                TimelineView(.periodic(from: started, by: 1)) { context in
                    Text(formatTime(context.date.timeIntervalSince(started)))
                }
                Text(controller.recordedBytes.formatted(.byteCount(style: .file)))
                if controller.photosEnabled {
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

    private var viewfinder: some View {
        // The camera image is in landscape, and is shown upright.
        let size = controller.resolution.size
        return Color.black
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                RecordSessionManager(controller: controller)
                    .aspectRatio(size.height / size.width, contentMode: .fit)
            }
            .overlay(alignment: .topLeading) {
                if controller.viewMode != .camera {
                    DepthLegend().padding(12)
                }
            }
            .overlay(alignment: .bottom) {
                if controller.viewMode == .blend {
                    blendSlider
                }
            }
    }

    private var blendSlider: some View {
        HStack(spacing: 12) {
            Text("Camera")
            Slider(value: $controller.blend, in: 0...1) {
                Text("Blend between camera and LiDAR")
            }
            .tint(.white)
            Text("LiDAR")
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 44)
        .glassCapsule()
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    private var controls: some View {
        ZStack {
            HStack {
                settingsButton
                Spacer()
                gpsButton
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.plain)
            .disabled(isRecording)
            .opacity(isRecording ? 0.45 : 1.0)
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
                Text("\(controller.resolution.rawValue) · \(controller.fps)")
                if controller.photosEnabled {
                    Image(systemName: "photo")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .contentShape(Capsule())
        }
        .glassCapsule(interactive: true)
        .accessibilityLabel("Recording settings")
        .accessibilityValue("\(controller.resolution.rawValue), \(controller.fps) frames per second")
        .popover(isPresented: $showingSettings) {
            RecordingSettingsView(controller: controller)
                .presentationCompactAdaptation(.popover)
        }
    }

    private var gpsButton: some View {
        Button(action: { controller.toggleGps() }) {
            HStack(spacing: 6) {
                Image(systemName: controller.gpsEnabled ? "location.fill" : "location.slash")
                Text(controller.gpsLabel)
            }
            .foregroundStyle(controller.hasGpsFix ? Color.yellow : Color.white)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .contentShape(Capsule())
        }
        .glassCapsule(interactive: true)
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

struct RecordingSettingsView: View {
    @ObservedObject var controller: RecordSessionViewController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Resolution")
            ForEach(VideoResolution.available) { resolution in
                row(title: resolution.rawValue, detail: detail(resolution), selected: resolution == controller.resolution) {
                    controller.select(resolution: resolution)
                }
            }
            Divider().padding(.vertical, 6)
            heading("Frame rate")
            ForEach(AvailableFpsSettings, id: \.self) { fps in
                row(title: "\(fps) fps", detail: nil, selected: fps == controller.fps) {
                    controller.select(fps: fps)
                }
                .disabled(fps > controller.cameraFps)
                .opacity(fps > controller.cameraFps ? 0.4 : 1.0)
            }
            Divider().padding(.vertical, 6)
            Toggle(isOn: Binding(get: { controller.photosEnabled }, set: { controller.setPhotosEnabled($0) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Photos")
                    Text("One every \(Int(PhotoInterval)) seconds while recording")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
            Divider().padding(.vertical, 6)
            Text(estimate.description)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
        }
        .padding(.vertical, 10)
        .frame(width: 290)
    }

    private var estimate: RecordingSizeEstimate {
        RecordingSizeEstimate(resolution: controller.resolution, fps: controller.fps, takesPhotos: controller.photosEnabled)
    }

    private func detail(_ resolution: VideoResolution) -> String {
        let maxFps = resolution.videoFormat(forPhotos: false)?.framesPerSecond ?? 0
        return "\(Int(resolution.size.width)) × \(Int(resolution.size.height)), up to \(maxFps) fps"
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
