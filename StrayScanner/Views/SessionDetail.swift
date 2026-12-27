//
//  SessionDetailView.swift
//  StrayScanner
//
//  Created by Kenneth Blomqvist on 12/30/20.
//  Copyright © 2020 Stray Robots. All rights reserved.
//

import SwiftUI
import MapKit

struct SessionDetailView: View {
    @ObservedObject var recording: Recording
    @Environment(\.dismiss) private var dismiss
    @StateObject private var share = RecordingShare()
    @State private var showingDeleteAlert = false
    @State private var showingRenameAlert = false
    @State private var newName = ""
    @StateObject private var playback = VideoPlayback()
    @State private var details: RecordingDetails?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                // Not taller than this, so that the details below are visible without scrolling.
                RecordingVideo(playback: playback)
                    .frame(maxHeight: 400)
                detailRows
                if let place = details?.place {
                    location(place)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom) { buttons }
        .navigationTitle(recording.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { nameButton }
        }
        // Again when the files are packed or renamed.
        .task(id: recording.rgbFilePath) {
            if let files = recording.filesURL() {
                await playback.load(files)
            }
        }
        .task(id: recording.rgbFilePath) {
            if let files = recording.filesURL() {
                details = await RecordingDetails.load(from: files)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            // The list finds out if it was only renamed.
            DispatchQueue.main.async {
                if recording.managedObjectContext == nil || recording.isDeleted { dismiss() }
            }
        }
        .onDisappear {
            playback.pause()
            share.cancel()
        }
        .shareSheet(for: share)
        .alert("Rename recording", isPresented: $showingRenameAlert) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { recording.rename(to: newName) }
        }
        .alert("Delete this recording?", isPresented: $showingDeleteAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: deleteItem)
        } message: {
            let frees = details?.size.map { "This frees \($0.fileSizeText). " } ?? ""
            Text(frees + "The video and all its scan data are removed from this iPhone.")
        }
    }

    private var nameButton: some View {
        Button(action: startRenaming) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(recording.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    Image(systemName: "pencil")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if let created = recording.createdAt {
                    Text(created.formatted(date: .long, time: .shortened))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Renames the recording")
        .accessibilityIdentifier("recordingName")
    }

    private func startRenaming() {
        playback.pause()
        newName = recording.displayName
        showingRenameAlert = true
    }

    private var detailRows: some View {
        VStack(spacing: 0) {
            detailRow("Length", recording.durationText())
            Divider().padding(.leading, 16)
            detailRow("Size", details?.size?.fileSizeText ?? "–")
            Divider().padding(.leading, 16)
            detailRow("Video", details?.video ?? "–")
            if let count = details?.photoCount, count > 0 {
                Divider().padding(.leading, 16)
                detailRow("Photos", count.formatted())
            }
            if let folder = recording.folderName {
                Divider().padding(.leading, 16)
                detailRow("Folder", folder)
                    .textSelection(.enabled)
            }
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 26))
    }

    private func detailRow(_ name: String, _ value: String) -> some View {
        LabeledContent(name, value: value)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
    }

    private func location(_ place: RecordingDetails.Place) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Location")
                .font(.title3.weight(.bold))
                .padding(.leading, 16)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                let meters = max(400.0, place.accuracy * 5.0)
                Map(initialPosition: .region(MKCoordinateRegion(center: place.coordinate, latitudinalMeters: meters, longitudinalMeters: meters)),
                    interactionModes: []) {
                    MapCircle(center: place.coordinate, radius: place.accuracy)
                        .foregroundStyle(.blue.opacity(0.16))
                    Marker("Recording", coordinate: place.coordinate)
                }
                .frame(height: 180)
                .allowsHitTesting(false)
                detailRow("GPS accuracy", "about \(Int(place.accuracy.rounded(.up))) m")
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 26))
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button(action: shareItem) {
                HStack(spacing: 8) {
                    if share.progress != nil {
                        ProgressView()
                            .controlSize(.regular)
                        Text("Preparing ZIP…")
                    } else {
                        Image(systemName: "square.and.arrow.up")
                        Text("Share")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
            }
            .glassButtonStyle(prominent: true)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(share.progress != nil)

            Button(action: { showingDeleteAlert = true }) {
                Image(systemName: "trash")
                    .font(.title3)
                    .foregroundStyle(.red)
                    .frame(width: 50, height: 50)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glass(in: Circle(), interactive: true)
            .accessibilityLabel("Delete recording")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    func deleteItem() {
        Recording.delete([recording])
        dismiss()
    }
    
    func shareItem() {
        if let files = recording.filesURL() {
            share.start([files])
        }
    }
}

extension View {
    /// Shows the share sheet once the ZIP files are ready, or an alert if they can't be made.
    /// - Parameter completed: Called after the user has sent them.
    func shareSheet(for share: RecordingShare, completed: @escaping () -> Void = {}) -> some View {
        modifier(RecordingShareSheet(share: share, completed: completed))
    }
}

private struct RecordingShareSheet: ViewModifier {
    @ObservedObject var share: RecordingShare
    let completed: () -> Void

    func body(content: Content) -> some View {
        content
            .background {
                ShareSheet(archives: share.archives) { archives, sent in
                    share.finish(archives)
                    if sent { completed() }
                }
            }
            .alert("Export Failed", isPresented: Binding(get: { share.error != nil }, set: { if !$0 { share.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(share.error ?? "")
            }
    }
}

/// An empty view that opens the share sheet when there are archives. In a SwiftUI sheet, iOS wouldn't tell the app
/// when the user swipes it down, and the ZIP files would stay.
private struct ShareSheet: UIViewControllerRepresentable {
    let archives: RecordingArchives?
    /// Called when iOS is done with the files, with true if they were sent.
    let finished: (RecordingArchives, Bool) -> Void

    final class Coordinator {
        var shown: UUID?
    }

    func makeCoordinator() -> Coordinator {
        return Coordinator()
    }

    func makeUIViewController(context: Context) -> UIViewController {
        return UIViewController()
    }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        guard let archives, context.coordinator.shown != archives.id else { return }
        context.coordinator.shown = archives.id
        // Not while SwiftUI is updating its views.
        DispatchQueue.main.async { [weak host] in
            guard let host, host.view.window != nil else { return finished(archives, false) }
            let sheet = UIActivityViewController(activityItems: archives.files, applicationActivities: nil)
            sheet.completionWithItemsHandler = { [weak host] _, sent, _, _ in
                DispatchQueue.main.async {
                    // The sheet can still be open, for example after cancelling in the app that was picked.
                    if let host, host.presentedViewController is UIActivityViewController {
                        host.dismiss(animated: true)
                    }
                    finished(archives, sent)
                }
            }
            sheet.popoverPresentationController?.sourceView = host.view
            host.present(sheet, animated: true)
        }
    }
}

struct SessionDetailView_Previews: PreviewProvider {
    static var recording: Recording = { () -> Recording in
        let rec = Recording()
        rec.id = UUID()
        rec.name = "Placeholder name"
        rec.createdAt = Date()
        rec.duration = 30.0
        return rec
    }()

    static var previews: some View {
        SessionDetailView(recording: recording)
    }
}
