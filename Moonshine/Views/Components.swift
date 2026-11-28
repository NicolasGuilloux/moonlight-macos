//
//  Components.swift
//  Moonshine
//

import SwiftUI

/// Box art, or a generated cover when the PC has none.
struct CoverArt: View {
    let app: TemporaryApp
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var artwork: ArtworkStore

    var body: some View {
        let _ = (store.artVersion, artwork.version)
        ZStack {
            if let image = artwork.image(.grid, for: app.name ?? "") ?? store.boxArt(for: app) {
                Image(platformImage: image).resizable().scaledToFill()
            } else {
                GeneratedCover(title: app.name ?? "?")
            }
        }
    }
}

struct GeneratedCover: View {
    let title: String

    var body: some View {
        let hue = Double(title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.45),
                                    Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.18)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 54))
                .foregroundStyle(.white.opacity(0.12))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(title)
                .font(.system(.headline, design: .rounded).weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(3)
                .padding(12)
        }
    }
}

/// The blurred art behind a screen.
struct Backdrop: View {
    let image: PlatformImage?

    var body: some View {
        ZStack {
            Theme.background
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 40)
                    .opacity(0.45)
                    .transition(.opacity)
                    .id(image)
            }
            LinearGradient(colors: [Theme.background.opacity(0.2), Theme.background.opacity(0.85), Theme.background],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.35), value: image)
    }
}

/// A chip in a screen header.
struct HeaderChip: View {
    let symbol: String
    let text: String
    let focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold))
            Text(text).font(.subheadline.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(focused ? Theme.background : Theme.text)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Capsule().fill(focused ? Theme.accent : Color.white.opacity(0.1)))
        .scaleEffect(focused ? 1.05 : 1)
        .animation(Theme.focusSpring, value: focused)
    }
}

/// A full-width menu row.
struct MenuRow<Trailing: View>: View {
    let symbol: String?
    let title: String
    var subtitle: String? = nil
    let focused: Bool
    var destructive = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .frame(width: 26)
                    .foregroundStyle(destructive ? Theme.offline : (focused ? Theme.accent : Theme.textDim))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                    .foregroundStyle(destructive ? Theme.offline : Theme.text)
                if let subtitle {
                    Text(subtitle).font(.footnote).foregroundStyle(Theme.textDim).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(focused ? Theme.surfaceHigh : Theme.surface.opacity(0.75))
        )
        .focusRing(focused, scale: 1.02)
    }
}

extension MenuRow where Trailing == EmptyView {
    init(symbol: String?, title: String, subtitle: String? = nil, focused: Bool, destructive: Bool = false) {
        self.init(symbol: symbol, title: title, subtitle: subtitle, focused: focused, destructive: destructive) { EmptyView() }
    }
}

/// "‹ value ›" shown on rows changed with left and right.
struct ValueStepper: View {
    let value: String
    let focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "chevron.left").opacity(focused ? 1 : 0.25)
            Text(value).font(.callout.weight(.semibold)).monospacedDigit()
                .frame(minWidth: 70)
            Image(systemName: "chevron.right").opacity(focused ? 1 : 0.25)
        }
        .foregroundStyle(focused ? Theme.accent : Theme.textDim)
    }
}

struct ToggleBadge: View {
    let on: Bool
    var body: some View {
        Capsule()
            .fill(on ? Theme.accent : Color.white.opacity(0.15))
            .frame(width: 46, height: 28)
            .overlay(alignment: on ? .trailing : .leading) {
                Circle().fill(.white).padding(3)
            }
            .animation(Theme.focusSpring, value: on)
    }
}

/// A screen title with a back button.
struct ScreenHeader: View {
    let title: String
    var subtitle: String? = nil
    let back: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Button(action: back) {
                Image(systemName: "chevron.left")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.text)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white.opacity(0.1)))
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(.title, design: .rounded).weight(.bold)).foregroundStyle(Theme.text)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(Theme.textDim)
                }
            }
            Spacer()
        }
    }
}

struct ToastView: View {
    let toast: Toast
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(toast.isError ? Theme.offline : Theme.online)
            Text(toast.text).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 24)
    }
}

/// Moves a list index with up and down, wrapping off.
func step(_ index: Int, by delta: Int, count: Int) -> Int {
    guard count > 0 else { return 0 }
    return min(max(index + delta, 0), count - 1)
}

extension HostStore {
    /// The wide background of a game: SteamGridDB hero, else its cover.
    func backdrop(for app: TemporaryApp?, artwork: ArtworkStore) -> PlatformImage? {
        guard let app else { return nil }
        return artwork.image(.hero, for: app.name ?? "") ?? artwork.image(.grid, for: app.name ?? "") ?? boxArt(for: app)
    }
}
