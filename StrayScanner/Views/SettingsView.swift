//
//  SettingsView.swift
//  StrayScanner
//

import SwiftUI

struct SettingsView: View {
    @StateObject private var settings = RecordingSettings()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Resolution", selection: $settings.resolution) {
                        ForEach(VideoResolution.available) { resolution in
                            Text(resolution.rawValue).tag(resolution)
                        }
                    }
                    Picker("Frame rate", selection: $settings.fps) {
                        ForEach(RecordingSettings.frameRates.filter { $0 <= settings.cameraFps }, id: \.self) { fps in
                            Text("\(fps) fps").tag(fps)
                        }
                    }
                    Toggle("Photos", isOn: $settings.photosEnabled)
                } header: {
                    Text("Recording")
                } footer: {
                    Text("\(settings.sizeEstimate.description). Photos are taken every \(Int(PhotoInterval)) seconds while recording, and are sharper than the video.")
                }
                Section {
                    Toggle("GPS", isOn: $settings.gpsEnabled)
                } footer: {
                    Text("Saves your location with each recording.")
                }
                Section {
                    NavigationLink("About") {
                        InformationView()
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        SettingsView()
    }
}
