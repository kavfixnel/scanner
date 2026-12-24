//
//  GlassStyle.swift
//  StrayScanner
//

import SwiftUI

extension View {
    /// The system's glass look for a floating control. Before iOS 26, a blurred material.
    @ViewBuilder
    func glassCapsule(interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: .capsule)
        } else {
            self.background(.ultraThinMaterial, in: Capsule())
        }
    }
}
