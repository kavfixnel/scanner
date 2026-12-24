//
//  GlassStyle.swift
//  StrayScanner
//

import SwiftUI

extension View {
    /// The system's Liquid Glass for a floating control. Before iOS 26, a blurred material.
    @ViewBuilder
    func glass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            self.background(tint ?? .clear, in: shape)
                .background(.ultraThinMaterial, in: shape)
        }
    }

    /// Glass for a button over the camera image. It is darkened, so that white text stays readable over a bright image.
    func cameraGlassButton<S: Shape>(in shape: S) -> some View {
        self.background(.black.opacity(0.3), in: shape)
            .glass(in: shape, tint: .black.opacity(0.45), interactive: true)
    }

    /// The same glass for a label. It lies behind the label, because glass changes the colors of the text inside it.
    func cameraGlassLabel<S: Shape>(in shape: S, tint: Color = .black.opacity(0.45)) -> some View {
        self.background(.black.opacity(0.3), in: shape)
            .background {
                Color.clear.glass(in: shape, tint: tint)
            }
    }

    /// The system's Liquid Glass button style. Before iOS 26, the bordered styles.
    @ViewBuilder
    func glassButtonStyle(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent)
            } else {
                self.buttonStyle(.bordered)
            }
        }
    }
}
