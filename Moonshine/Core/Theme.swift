//
//  Theme.swift
//  Moonshine
//

import AppKit
import SwiftUI

typealias PlatformImage = NSImage

extension Image {
    init(platformImage: PlatformImage) {
        self.init(nsImage: platformImage)
    }
}

enum Theme {
    static let background = Color(red: 0.035, green: 0.047, blue: 0.086)
    static let surface = Color(red: 0.09, green: 0.11, blue: 0.17)
    static let surfaceHigh = Color(red: 0.14, green: 0.16, blue: 0.24)
    static let accent = Color(red: 0.98, green: 0.78, blue: 0.33)
    static let accentSoft = Color(red: 0.98, green: 0.78, blue: 0.33).opacity(0.18)
    static let text = Color.white
    static let textDim = Color.white.opacity(0.62)
    static let online = Color(red: 0.36, green: 0.86, blue: 0.55)
    static let offline = Color(red: 0.95, green: 0.38, blue: 0.4)

    static let corner: CGFloat = 14
    static let focusSpring = Animation.spring(response: 0.28, dampingFraction: 0.72)
}

/// The look of a focused element: lifted, outlined in the accent colour.
struct FocusRing: ViewModifier {
    let focused: Bool
    var corner: CGFloat = Theme.corner
    var scale: CGFloat = 1.06

    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(Theme.accent, lineWidth: focused ? 3 : 0)
            )
            .shadow(color: focused ? Theme.accent.opacity(0.45) : .black.opacity(0.35),
                    radius: focused ? 18 : 8, y: focused ? 8 : 4)
            .scaleEffect(focused ? scale : 1)
            .animation(Theme.focusSpring, value: focused)
    }
}

extension View {
    func focusRing(_ focused: Bool, corner: CGFloat = Theme.corner, scale: CGFloat = 1.06) -> some View {
        modifier(FocusRing(focused: focused, corner: corner, scale: scale))
    }
}

/// Button glyphs shown in the hint bar.
struct PadGlyph: View {
    let label: String
    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .heavy, design: .rounded))
            .foregroundStyle(Theme.background)
            .frame(minWidth: 22, minHeight: 22)
            .padding(.horizontal, label.count > 1 ? 5 : 0)
            .background(Capsule().fill(Color.white.opacity(0.9)))
    }
}

struct HintBar: View {
    let hints: [(String, String)]
    @ObservedObject private var pad = Gamepad.shared

    var body: some View {
        if pad.isConnected {
            HStack(spacing: 14) {
                ForEach(Array(hints.enumerated()), id: \.offset) { _, hint in
                    HStack(spacing: 5) {
                        PadGlyph(label: hint.0).fixedSize()
                        Text(hint.1).font(.footnote.weight(.semibold)).foregroundStyle(Theme.textDim)
                            .lineLimit(1).fixedSize()
                    }
                }
            }
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .environment(\.colorScheme, .dark)
        }
    }
}
