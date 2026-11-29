//
//  LauncherStyle.swift
//  Moonlight for macOS
//
//  Colors, glass surfaces, buttons and chips shared by the launcher's screens.
//

import SwiftUI

enum LauncherPalette {
    static let background = Color(hex: 0x08080F)
    static let heroBackground = Color(hex: 0x0B0B12)
    static let ink = Color(hex: 0x0B0B14)
    static let accent = Color(hex: 0x5EEAD4)
    static let running = Color(hex: 0x34D399)
    static let runningBorder = Color(hex: 0x6EE7B7)
    static let danger = Color(hex: 0xFCA5A5)
    /// Something waits for the user, such as an update.
    static let warning = Color(hex: 0xFCD34D)
    static let switchOn = Color(hex: 0x2FBF77)
    static let secondaryText = Color.white.opacity(0.65)
    static let tertiaryText = Color.white.opacity(0.5)
    /// Fallback artwork when a game has none.
    static let placeholder = LinearGradient(colors: [Color(hex: 0x1E2A44), Color(hex: 0x3A1F4D)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension View {
    /// Frosted glass: a blurred, lightly tinted surface with a thin light border.
    func glass<S: InsettableShape>(_ shape: S, fill: Double = 0.10, border: Double = 0.22,
                                   material: Material = .ultraThinMaterial) -> some View {
        background(shape.fill(Color.white.opacity(fill)))
            .background(material, in: shape)
            .overlay(shape.strokeBorder(Color.white.opacity(border), lineWidth: 1))
    }

    /// A floating panel, such as the machines and search panels.
    func glassPanel(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(shape.fill(Color(red: 30 / 255, green: 30 / 255, blue: 44 / 255).opacity(0.55)))
            .background(.regularMaterial, in: shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 35, y: 30)
    }

    /// Greys out a feature that isn't available yet.
    @ViewBuilder
    func comingSoon(_ unavailable: Bool = true) -> some View {
        if unavailable {
            disabled(true)
                .opacity(0.4)
                .help(Text("Coming soon"))
        } else {
            self
        }
    }
}

struct LauncherButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// White button for the main action: Play, Resume.
struct PrimaryButton: View {
    let title: String
    var systemImage: String? = "play.fill"
    var height: CGFloat = 32
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: height > 40 ? 10 : 7) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: height > 40 ? 17 : 12, weight: .bold))
                }
                Text(verbatim: title)
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(.system(size: height > 40 ? 18 : 14, weight: .bold))
            .foregroundColor(LauncherPalette.ink)
            .padding(.leading, height > 40 ? 36 : 14)
            .padding(.trailing, height > 40 ? 40 : 17)
            .frame(height: height)
            .background(Capsule().fill(Color.white.opacity(0.95)))
            .shadow(color: .black.opacity(0.35), radius: height > 40 ? 17 : 11, y: height > 40 ? 12 : 8)
            .contentShape(Capsule())
        }
        .buttonStyle(LauncherButtonStyle())
    }
}

/// Glass button for secondary actions: Stop, See Details, Wake.
struct GlassButton: View {
    let title: String
    var systemImage: String?
    var height: CGFloat = 32
    var fontSize: CGFloat = 13
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: fontSize, weight: .semibold))
                }
                Text(verbatim: title)
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundColor(tint)
            .padding(.horizontal, height > 40 ? 26 : 14)
            .frame(height: height)
            .glass(Capsule(), fill: 0.12, border: 0.24)
            .contentShape(Capsule())
        }
        .buttonStyle(LauncherButtonStyle())
    }
}

/// Round glass button with a symbol, in the top bar.
struct GlassIconButton: View {
    let symbol: String
    var size: CGFloat = 30
    var isOn = false
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: size, height: size)
                .glass(Circle(), fill: isOn ? 0.24 : 0.10)
                .contentShape(Circle())
        }
        .buttonStyle(LauncherButtonStyle())
        .help(help)
    }
}

/// Small glass label: release year, platform, Pinned.
struct Chip: View {
    let text: String
    var systemImage: String?
    var large = false

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .bold))
            }
            Text(verbatim: text)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundColor(.white)
        .padding(.horizontal, large ? 12 : 9)
        .frame(height: large ? 28 : 22)
        .glass(Capsule(), fill: large ? 0.14 : 0.12)
    }
}

/// Green label for the game running on the host.
struct RunningChip: View {
    let text: String
    var height: CGFloat = 22

    var body: some View {
        HStack(spacing: height > 40 ? 12 : 7) {
            RunningDot(size: height > 40 ? 10 : (height > 24 ? 8 : 7))
            Text(verbatim: text)
        }
        .font(.system(size: height > 40 ? 16 : (height > 24 ? 13 : 12), weight: .semibold))
        .foregroundColor(.white)
        .padding(.horizontal, height > 40 ? 26 : (height > 24 ? 14 : 10))
        .frame(height: height)
        .background(Capsule().fill(Color(hex: 0x10B981).opacity(0.22)))
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(LauncherPalette.runningBorder.opacity(0.45)))
    }
}

struct RunningDot: View {
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(LauncherPalette.running)
            .frame(width: size, height: size)
            .shadow(color: LauncherPalette.running, radius: size)
    }
}

/// Marks a feature that isn't available yet.
struct SoonBadge: View {
    var body: some View {
        Text("Coming Soon")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(.white.opacity(0.75))
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(Capsule().fill(Color.white.opacity(0.12)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18)))
    }
}

/// Uppercase heading of a panel section.
struct PanelHeading: View {
    let text: String

    var body: some View {
        Text(verbatim: text.uppercased())
            .font(.system(size: 12, weight: .semibold))
            .tracking(0.4)
            .foregroundColor(.white.opacity(0.6))
    }
}

/// A game's cover, or its name over a gradient when it has none.
struct CoverArt: View {
    let game: LauncherGame
    @ObservedObject var artwork: LauncherArtwork
    var cornerRadius: CGFloat = 12
    var titleSize: CGFloat = 13
    /// The cover without its logo, for a screen that shows the game's name next to it.
    var logoFree = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            if logoFree, let cover = artwork.logoFreeCover(for: game) {
                // Fills the frame, centered, without growing it: the hero is wide.
                Color.clear
                    .overlay(
                        Image(nsImage: cover.image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    )
                    .clipped()
                    .transition(.opacity)
            } else if !logoFree, let image = artwork.cover(for: game) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                LauncherPalette.placeholder
                LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: UnitPoint(x: 0.5, y: 0.45), endPoint: .bottom)
                Text(verbatim: game.name.uppercased())
                    .font(.system(size: titleSize, weight: .heavy))
                    .foregroundColor(.white)
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
                    .shadow(color: .black.opacity(0.6), radius: 6, y: 2)
                    .padding(titleSize * 0.65)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.12)))
        .onAppear {
            if logoFree {
                artwork.requestLogoFreeCover(for: game)
            } else {
                artwork.requestCover(for: game)
            }
        }
    }
}

/// A game's hero image, or its blurred cover, or a gradient.
struct HeroArt: View {
    let game: LauncherGame?
    @ObservedObject var artwork: LauncherArtwork

    var body: some View {
        ZStack {
            LauncherPalette.placeholder
            if let game, let hero = artwork.arts[game.id]?.hero {
                Image(nsImage: hero)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else if let game, let cover = artwork.cover(for: game) {
                Image(nsImage: cover)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .blur(radius: 60, opaque: true)
                    .saturation(1.3)
                    .overlay(Color.black.opacity(0.25))
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .onAppear(perform: request)
        .onChange(of: game?.id) { _ in request() }
    }

    private func request() {
        if let game {
            artwork.requestArt(for: game)
            artwork.requestCover(for: game)
        }
    }
}

/// A game's SteamGridDB logo, or its name in large letters.
struct GameLogo: View {
    let game: LauncherGame
    @ObservedObject var artwork: LauncherArtwork
    var maxWidth: CGFloat = 640
    var maxHeight: CGFloat = 160
    var fontSize: CGFloat = 76

    var body: some View {
        if let logo = artwork.arts[game.id]?.logo {
            Image(nsImage: logo)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: .leading)
                .shadow(color: .black.opacity(0.45), radius: 20, y: 6)
                .accessibilityLabel(Text(verbatim: game.name))
        } else {
            Text(verbatim: game.name.uppercased())
                .font(.system(size: fontSize, weight: .heavy))
                .tracking(1)
                .foregroundColor(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.4)
                .frame(maxWidth: maxWidth, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .shadow(color: .black.opacity(0.55), radius: 15, y: 6)
        }
    }
}

/// Empty space that moves the window when dragged and zooms it when double-clicked, like a title bar.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
                if action == "Minimize" {
                    window?.performMiniaturize(nil)
                } else if action != "None" {
                    window?.performZoom(nil)
                }
            } else {
                window?.performDrag(with: event)
            }
        }
    }

    func makeNSView(context: Context) -> NSView {
        DragView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

enum LauncherFormat {
    static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        return formatter
    }()

    static let duration: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = [.hour, .minute]
        return formatter
    }()

    /// "yesterday", "3 days ago".
    static func relativeDate(_ date: Date) -> String {
        relative.localizedString(for: date, relativeTo: Date())
    }

    /// "42h 5m".
    static func playTime(_ seconds: TimeInterval) -> String {
        duration.string(from: max(seconds, 60)) ?? ""
    }

    /// "42h 5m played on the PC", from Sunlight, when it knows.
    static func hostPlayTime(_ game: SunlightGame?) -> String? {
        guard let seconds = game?.hostPlaySeconds, seconds >= 60 else { return nil }
        return String(localized: "\(playTime(seconds)) played on the PC")
    }

    /// "Yesterday · 42h 5m", or "Never played from this Mac".
    static func activityLine(_ activity: GameActivity?) -> String {
        guard let activity, activity.sessions > 0, let last = activity.lastPlayed else {
            return String(localized: "Never played from this Mac")
        }
        return "\(relativeDate(last).capitalizedFirstLetter) · \(playTime(activity.totalSeconds))"
    }
}

extension String {
    var capitalizedFirstLetter: String {
        prefix(1).uppercased() + dropFirst()
    }
}
