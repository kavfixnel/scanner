//
//  SessionRow.swift
//  Stray Scanner
//
//  Created by Kenneth Blomqvist on 11/15/20.
//  Copyright © 2020 Stray Robots. All rights reserved.
//

import SwiftUI
import AVFoundation

struct SessionRow: View {
    @ObservedObject var session: Recording
    /// In bytes, or nil until it is known.
    let size: Int64?
    @State private var thumbnail: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Color(.tertiarySystemFill)
                if let thumbnail = thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: 42, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(session.displayName)
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: session.id) {
            thumbnail = await ThumbnailLoader.thumbnail(for: session)
        }
    }

    private var subtitle: String {
        let parts = [
            session.createdAt?.formatted(date: .omitted, time: .shortened),
            session.durationText(abbreviated: true),
            size?.fileSizeText
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}

/// Makes preview pictures from the first frame of the recorded videos. They are only kept in memory.
@MainActor
enum ThumbnailLoader {
    private static let cache = NSCache<NSString, UIImage>()

    static func thumbnail(for recording: Recording) async -> UIImage? {
        // The video of a new recording can still be finishing, so try a few times.
        for _ in 0..<3 {
            // Each time, because the files move when they are packed.
            guard let url = recording.filesURL(), let folder = recording.folderName else { return nil }
            if let cached = cache.object(forKey: folder as NSString) {
                return cached
            }
            let generator = (try? await RecordingFiles.video(in: url)).map { AVAssetImageGenerator(asset: $0) }
            generator?.maximumSize = CGSize(width: 320, height: 320)
            if let image = try? await generator?.image(at: .zero).image {
                // The video is stored in landscape, as the camera sensor delivers it.
                let thumbnail = UIImage(cgImage: image, scale: 1.0, orientation: .right)
                cache.setObject(thumbnail, forKey: folder as NSString)
                return thumbnail
            }
            do {
                try await Task.sleep(for: .seconds(1))
            } catch {
                return nil
            }
        }
        return nil
    }
}
