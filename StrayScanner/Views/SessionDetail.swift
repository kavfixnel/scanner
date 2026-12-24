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
    let recording: Recording
    @Environment(\.dismiss) private var dismiss
    @State private var showingShareSheet = false
    @State private var showingDeleteAlert = false
    @State private var tempPackageURL: URL?
    @State private var isCreatingPackage = false
    @StateObject private var playback = VideoPlayback()
    @State private var details: RecordingDetails?
    @State private var shareError: String?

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
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let created = recording.createdAt {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(created.formatted(date: .long, time: .omitted))
                            .font(.headline)
                        Text(created.formatted(date: .omitted, time: .shortened))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .task {
            if let url = recording.absoluteRgbPath() {
                await playback.load(url)
            }
        }
        .task {
            if let directory = recording.directoryPath() {
                details = await RecordingDetails.load(from: directory)
            }
        }
        .onDisappear { playback.pause() }
        .sheet(isPresented: $showingShareSheet) {
            if let packageURL = tempPackageURL {
                ShareSheet(activityItems: [packageURL]) { activityType, completed, returnedItems, activityError in
                    DispatchQueue.main.async {
                        // Clean up temporary package after sharing
                        try? FileManager.default.removeItem(at: packageURL)
                        tempPackageURL = nil
                        showingShareSheet = false
                    }
                }
            }
        }
        .alert("Delete this recording?", isPresented: $showingDeleteAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: deleteItem)
        } message: {
            let frees = details?.size.map { "This frees \($0.fileSizeText). " } ?? ""
            Text(frees + "The video and all its scan data are removed from this iPhone.")
        }
        .alert("Export Failed", isPresented: Binding(
            get: { shareError != nil },
            set: { if !$0 { shareError = nil } }
        )) {
            Button("OK", role: .cancel) { shareError = nil }
        } message: {
            Text(shareError ?? "")
        }
    }

    private var title: String {
        return recording.createdAt?.formatted(date: .long, time: .shortened) ?? recording.name ?? "Recording"
    }

    private var detailRows: some View {
        VStack(spacing: 0) {
            detailRow("Length", recording.durationText)
            Divider().padding(.leading, 16)
            detailRow("Size", details?.size?.fileSizeText ?? "–")
            Divider().padding(.leading, 16)
            detailRow("Video", details?.video ?? "–")
            if let count = details?.photoCount, count > 0 {
                Divider().padding(.leading, 16)
                detailRow("Photos", count.formatted())
            }
            if let folder = recording.directoryPath()?.lastPathComponent {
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
                    if isCreatingPackage {
                        ProgressView()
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
            .disabled(isCreatingPackage)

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
        isCreatingPackage = true
        
        Task {
            do {
                let packageURL = try await ShareUtility.createShareableArchive(for: recording)
                await MainActor.run {
                    tempPackageURL = packageURL
                    isCreatingPackage = false
                    showingShareSheet = true
                }
            } catch {
                await MainActor.run {
                    isCreatingPackage = false
                    shareError = error.localizedDescription
                }
            }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]
    let applicationActivities: [UIActivity]? = nil
    let completionWithItemsHandler: UIActivityViewController.CompletionWithItemsHandler?
    
    init(activityItems: [Any], completionHandler: UIActivityViewController.CompletionWithItemsHandler? = nil) {
        self.activityItems = activityItems
        self.completionWithItemsHandler = completionHandler
    }
    
    func makeUIViewController(context: UIViewControllerRepresentableContext<ShareSheet>) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: activityItems,
            applicationActivities: applicationActivities
        )
        controller.completionWithItemsHandler = completionWithItemsHandler
        return controller
    }
    
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: UIViewControllerRepresentableContext<ShareSheet>) {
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
