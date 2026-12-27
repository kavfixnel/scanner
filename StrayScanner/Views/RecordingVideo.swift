//
//  RecordingVideo.swift
//  StrayScanner
//

import AVFoundation
import Combine
import SwiftUI

/// Plays the video of a recording and decides when its controls are visible.
@MainActor
final class VideoPlayback: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var aspectRatio: CGFloat = 3.0 / 4.0
    @Published private(set) var duration: Double = 0.0
    @Published private(set) var time: Double = 0.0
    @Published private(set) var isPlaying = false
    @Published private(set) var showsControls = true

    private var loaded: URL?
    private var isSeeking = false
    private var resumesAfterSeeking = false
    private var hideControls: Task<Void, Never>?
    private var timeObserver: Any?
    private var subscription: AnyCancellable?

    init() {
        subscription = player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in self?.statusChanged(status) }
        let interval = CMTime(value: 1, timescale: 10)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self = self, !self.isSeeking else { return }
                self.time = min(max(time.seconds, 0.0), self.duration)
            }
        }
    }

    deinit {
        if let timeObserver = timeObserver {
            player.removeTimeObserver(timeObserver)
        }
    }

    /// Goes on at the same place if the files of the recording have moved.
    /// - Parameter files: The ZIP file or the folder of the recording.
    func load(_ files: URL) async {
        guard loaded != files else { return }
        let isFirst = loaded == nil
        loaded = files
        do {
            let asset = try await RecordingFiles.video(in: files)
            guard let source = try await asset.loadTracks(withMediaType: .video).first else { return }
            let (size, timeRange) = try await source.load(.naturalSize, .timeRange)
            guard loaded == files else { return }
            let (position, wasPlaying) = (time, isPlaying)
            aspectRatio = size.height / size.width
            duration = timeRange.duration.seconds
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            if !isFirst {
                seek(to: position)
                if wasPlaying { player.play() }
            }
        } catch let error {
            if loaded == files { loaded = nil }
            print("Could not load video. \(error.localizedDescription)")
        }
    }

    func togglePlaying() {
        if isPlaying {
            player.pause()
        } else {
            // Start again after the end.
            if time >= duration - 0.1 {
                player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            player.play()
        }
    }

    func pause() {
        player.pause()
    }

    /// Shows or hides the controls during playback. They always stay visible while the video is stopped.
    func toggleControls() {
        guard isPlaying else { return }
        showsControls.toggle()
        if showsControls {
            hideControlsLater()
        }
    }

    func seek(to seconds: Double) {
        time = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func seekingChanged(_ seeking: Bool) {
        if seeking {
            resumesAfterSeeking = isPlaying
            isSeeking = true
            player.pause()
        } else {
            isSeeking = false
            if resumesAfterSeeking {
                player.play()
            }
        }
    }

    private func statusChanged(_ status: AVPlayer.TimeControlStatus) {
        isPlaying = status != .paused
        hideControls?.cancel()
        showsControls = !isPlaying
    }

    private func hideControlsLater() {
        hideControls?.cancel()
        hideControls = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self = self, self.isPlaying else { return }
            self.showsControls = false
        }
    }
}

struct RecordingVideo: View {
    @ObservedObject var playback: VideoPlayback

    var body: some View {
        ZStack {
            Color.black
            PlayerLayerView(player: playback.player)
        }
        .aspectRatio(playback.aspectRatio, contentMode: .fit)
        .contentShape(Rectangle())
        .onTapGesture { playback.toggleControls() }
        .accessibilityElement()
        .accessibilityLabel("Recorded video")
        .accessibilityAddTraits(.startsMediaSession)
        .accessibilityAction { playback.togglePlaying() }
        .overlay {
            if playback.showsControls {
                playButton.transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if playback.showsControls && playback.duration > 0.0 {
                timeline.transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: playback.showsControls)
        .clipShape(RoundedRectangle(cornerRadius: 28))
    }

    private var playButton: some View {
        Button(action: playback.togglePlaying) {
            Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 34))
                .foregroundStyle(.white)
                .frame(width: 84, height: 84)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .cameraGlassButton(in: Circle())
        .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
    }

    private var timeline: some View {
        HStack(spacing: 12) {
            Text(timeText(playback.time))
            Slider(value: Binding(get: { playback.time }, set: { playback.seek(to: $0) }),
                   in: 0.0...playback.duration,
                   onEditingChanged: playback.seekingChanged)
                .tint(.white)
                .accessibilityLabel("Position in the video")
            Text(timeText(playback.duration))
        }
        .font(.footnote.weight(.semibold).monospacedDigit())
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 44)
        .cameraGlassLabel(in: Capsule())
        .padding(12)
    }

    private func timeText(_ seconds: Double) -> String {
        return Duration.seconds(Int(seconds.rounded())).formatted(.time(pattern: .minuteSecond))
    }
}

private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.isUserInteractionEnabled = false
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {}

    /// The video is stored in landscape, as the camera sensor delivers it. This shows it upright.
    final class PlayerView: UIView {
        let playerLayer = AVPlayerLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            playerLayer.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 2))
            layer.addSublayer(playerLayer)
        }

        required init?(coder: NSCoder) {
            fatalError("Not used")
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.bounds = CGRect(x: 0, y: 0, width: bounds.height, height: bounds.width)
            playerLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
        }
    }
}
