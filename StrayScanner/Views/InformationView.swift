//
//  InformationView.swift
//  StrayScanner
//
//  Created by Kenneth Blomqvist on 2/28/21.
//  Copyright © 2021 Stray Robots. All rights reserved.
//

import SwiftUI

struct InformationView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("This app lets you record video and depth datasets using the camera and LiDAR scanner.")
                }
                Section("Move recordings to a computer") {
                    item("Share from the app", "Open a recording and tap Share to export it as a ZIP archive via AirDrop or email, or save it to Files.")
                    item("Connect with a cable", "On a Mac, open Finder and select your device in the sidebar, then Files > Stray Scanner. On Windows, use iTunes. Drag the folders to where you want them. There is one folder per recording.")
                    item("Use the Files app", "Go to Browse > On My iPhone > Stray Scanner, then export to another app or iCloud Drive.")
                }
                Section {
                    Link("GitHub project", destination: URL(string: "https://github.com/StrayRobots/scanner")!)
                } header: {
                    Text("Source code")
                } footer: {
                    Text("This app is open source. The GitHub project also contains documentation and links to related projects. To report bugs, please open an issue there. Contributions are more than welcome.")
                }
                Section("Disclaimer") {
                    Text("This application is provided as is. In no event shall the authors or copyright holders be liable for any claim, damages or other liability arising from using, or in connection with using the software.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("About This App")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
            }
        }
    }

    private func item(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

struct InformationView_Previews: PreviewProvider {
    static var previews: some View {
        InformationView()
    }
}
