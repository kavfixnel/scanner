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
            content
                .navigationTitle("About")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }

    private var content: some View {
        List {
            Section {
                header
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
            Section {
                Text("Spolia records video together with LiDAR depth and the movement of the camera, so that software on a computer can rebuild the place in 3D.")
            }
            Section("Copy to a computer") {
                Text("Open a recording and tap Share to send it as a ZIP file.")
                Text("With a cable, find the recordings in Finder: select your device, then Files > Spolia. On Windows, use iTunes.")
            }
            Section {
                Link("Spolia source code", destination: URL(string: "https://github.com/kavfixnel/scanner")!)
                NavigationLink("License") {
                    LicenseView()
                }
            } footer: {
                Text("Spolia is based on Stray Scanner, an open source app by Stray Robots.")
            }
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image("AboutIcon")
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityHidden(true)
            Text("Spolia")
                .font(.title2.bold())
            Text("Version \(RecordingMetadata.App.current.fullVersion)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

private struct LicenseView: View {
    // The same text as in LICENSE.md.
    private let text = """
Copyright 2023 Stray Robots, Inc.

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the “Software”), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED “AS IS”, WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
"""

    var body: some View {
        ScrollView {
            Text(text)
                .font(.footnote)
                .padding()
        }
        .navigationTitle("License")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct InformationView_Previews: PreviewProvider {
    static var previews: some View {
        InformationView()
    }
}
