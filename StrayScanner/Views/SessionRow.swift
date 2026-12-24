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
    @State private var thumbnail: UIImage?

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Color(.tertiarySystemFill)
                if let thumbnail = thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: 57, height: 76)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text(duration)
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

    private var duration: String {
        let seconds = Duration.seconds(Int(session.duration.rounded()))
        return seconds.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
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
