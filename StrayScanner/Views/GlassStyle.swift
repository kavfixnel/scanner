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

    /// Glass for a control over the camera image. It is darkened, so that white text stays readable over a bright image.
    func cameraGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        glass(in: shape, tint: .black.opacity(0.45), interactive: interactive)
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
