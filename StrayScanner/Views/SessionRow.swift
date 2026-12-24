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
    let session: Recording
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
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: session.id) {
            thumbnail = await ThumbnailLoader.thumbnail(for: session)
        }
    }

    private var title: String {
        return session.createdAt?.formatted(date: .omitted, time: .shortened) ?? "Session"
    }

    private var subtitle: String {
        guard let size = size else { return session.durationText }
        return "\(session.durationText) · \(size.fileSizeText)"
    }
}

/// Makes preview pictures from the first frame of the recorded videos. They are only kept in memory.
@MainActor
enum ThumbnailLoader {
    private static let cache = NSCache<NSURL, UIImage>()

    static func thumbnail(for recording: Recording) async -> UIImage? {
        guard let url = recording.absoluteRgbPath()?.absoluteURL else { return nil }
        if let cached = cache.object(forKey: url as NSURL) {
            return cached
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.maximumSize = CGSize(width: 320, height: 320)
        // The video of a new recording can still be finishing, so try a few times.
        for _ in 0..<3 {
            if let image = try? await generator.image(at: .zero).image {
                // The video is stored in landscape, as the camera sensor delivers it.
                let thumbnail = UIImage(cgImage: image, scale: 1.0, orientation: .right)
                cache.setObject(thumbnail, forKey: url as NSURL)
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
