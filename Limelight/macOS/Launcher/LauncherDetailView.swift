//
//  LauncherDetailView.swift
//  Moonlight for macOS
//
//  A game's page, and the panel shown while its stream starts.
//

import SwiftUI

// MARK: - Game details

struct GameDetailScreen: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let game: LauncherGame
    let size: CGSize

    var body: some View {
        let heroHeight = min(640, max(440, size.height * 0.71))

        ZStack(alignment: .topLeading) {
            LauncherPalette.background

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    hero(height: heroHeight)
                    DetailBody(model: model, artwork: artwork, game: game, width: size.width)
                        .padding(.horizontal, 40)
                        .padding(.top, 6)
                        .padding(.bottom, 56)
                }
                .frame(width: size.width, alignment: .leading)
            }

            GlassButton(title: String(localized: "Library"), systemImage: "chevron.left", height: 30) {
                model.backToLibrary()
            }
            .help(Text("Back to the library (Esc)"))
            .padding(.leading, 40)
            .padding(.top, 66)
        }
    }

    private func hero(height: CGFloat) -> some View {
        let running = model.isRunning(game)
        let art = artwork.arts[game.id]

        return ZStack(alignment: .bottomLeading) {
            HeroArt(game: game, artwork: artwork)
                .frame(width: size.width, height: height)
                .clipped()
            LinearGradient(stops: [
                .init(color: LauncherPalette.background.opacity(0), location: 0.3),
                .init(color: LauncherPalette.background.opacity(0.6), location: 0.65),
                .init(color: LauncherPalette.background, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [
                .init(color: LauncherPalette.background.opacity(0.8), location: 0),
                .init(color: LauncherPalette.background.opacity(0), location: 0.6),
            ], startPoint: .leading, endPoint: .trailing)

            if art?.hero != nil || art?.logo != nil {
                Text("Hero, Logo and Cover · SteamGridDB")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 40)
                    .padding(.bottom, 30)
            }

            VStack(alignment: .leading, spacing: 14) {
                let tags = detailTags(art: art)
                if !tags.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(tags, id: \.self) { tag in
                            Chip(text: tag, large: true)
                        }
                    }
                }

                GameLogo(game: game, artwork: artwork, maxWidth: 700, maxHeight: height < 560 ? 120 : 180, fontSize: height < 560 ? 60 : 84)

                Text(verbatim: metaLine(art: art))
                    .font(.system(size: 14))
                    .foregroundColor(.white.opacity(0.8))

                HStack(spacing: 14) {
                    if running {
                        RunningChip(text: String(localized: "Running on \(model.hostLabel)"), height: 60)
                        PrimaryButton(title: String(localized: "Resume"), height: 60) {
                            model.play(game)
                        }
                        GlassButton(title: String(localized: "Stop the Game"), height: 60, fontSize: 16) {
                            model.quit(game)
                        }
                    } else {
                        PrimaryButton(title: String(localized: "Play"), height: 60) {
                            model.play(game)
                        }
                        .help(Text("Start streaming this game"))
                    }
                    GameMoreButton(model: model, game: game, size: 44, includesDetails: false)
                }
                .padding(.top, 8)
            }
            .frame(maxWidth: min(860, size.width - 80), alignment: .leading)
            .padding(.leading, 40)
            .padding(.bottom, 34)
        }
        .frame(width: size.width, height: height)
    }

    /// Platform, stores, HDR and Pinned. Genres aren't known yet.
    private func detailTags(art: LauncherArt?) -> [String] {
        var tags: [String] = []
        if let platform = game.title.platform {
            tags.append(platform)
        }
        tags.append(contentsOf: (art?.game?.storeNames ?? []).prefix(2))
        if game.app.hdrSupported {
            tags.append("HDR")
        }
        if game.isPinned {
            tags.append(String(localized: "Pinned"))
        }
        return tags
    }

    private func metaLine(art: LauncherArt?) -> String {
        var parts: [String] = []
        if let year = art?.game?.releaseYear {
            parts.append(String(localized: "Released in \(String(year))"))
        }
        parts.append(LauncherFormat.activityLine(game.activity))
        return parts.joined(separator: " · ")
    }
}

private struct DetailBody: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let game: LauncherGame
    let width: CGFloat

    var body: some View {
        let available = width - 80 - 32
        let wide = available > 760

        Group {
            if wide {
                HStack(alignment: .top, spacing: 32) {
                    mainColumn
                        .frame(width: available * 1.75 / 2.75)
                    InfoPanel(model: model, artwork: artwork, game: game)
                        .frame(width: available / 2.75)
                }
            } else {
                VStack(alignment: .leading, spacing: 22) {
                    mainColumn
                    InfoPanel(model: model, artwork: artwork, game: game)
                }
            }
        }
    }

    private var mainColumn: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("About the Game")
                        .font(.system(size: 20, weight: .bold))
                    SoonBadge()
                }
                Text("The game's description, genres and developer will appear here in a future version.")
                    .font(.system(size: 16))
                    .lineSpacing(5)
                    .foregroundColor(.white.opacity(0.82))
                    .frame(maxWidth: 620, alignment: .leading)
                    .opacity(0.5)
            }

            HStack(spacing: 14) {
                StatTile(title: String(localized: "Play Time"), value: playTime)
                StatTile(title: String(localized: "Last Session"), value: lastSession)
                StatTile(title: String(localized: "Size on Disk"), value: "—")
                    .comingSoon()
                StatTile(title: String(localized: "Status"), value: model.isRunning(game) ? String(localized: "Running") : String(localized: "Installed.state", defaultValue: "Installed"))
            }
        }
    }

    private var playTime: String {
        guard let activity = game.activity, activity.sessions > 0 else {
            return "—"
        }
        return LauncherFormat.playTime(activity.totalSeconds)
    }

    private var lastSession: String {
        guard let last = game.activity?.lastPlayed else {
            return String(localized: "Never")
        }
        return LauncherFormat.relativeDate(last).capitalizedFirstLetter
    }
}

private struct StatTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.62))
            Text(verbatim: value)
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
    }
}

private struct InfoPanel: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let game: LauncherGame

    private struct Row: Identifiable {
        let id = UUID()
        let title: String
        let value: String
        var soon = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: String(localized: "Information").uppercased())
                .font(.system(size: 13, weight: .semibold))
                .tracking(0.4)
                .foregroundColor(.white.opacity(0.6))
                .padding(.top, 12)
                .padding(.bottom, 4)

            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(verbatim: row.title)
                        .foregroundColor(.white.opacity(0.65))
                    Spacer(minLength: 8)
                    Text(verbatim: row.value)
                        .fontWeight(.medium)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
                .font(.system(size: 13.5))
                .padding(.vertical, 11)
                .opacity(row.soon ? 0.4 : 1)
                .help(row.soon ? Text("Coming soon") : Text(verbatim: row.value))
                if index < rows.count - 1 {
                    Divider().overlay(Color.white.opacity(0.08))
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .glass(RoundedRectangle(cornerRadius: 26, style: .continuous), fill: 0.08, border: 0.18, material: .thinMaterial)
    }

    private var rows: [Row] {
        let art = artwork.arts[game.id]
        let soon = String(localized: "Coming soon")
        var rows = [
            Row(title: String(localized: "Developer"), value: soon, soon: true),
            Row(title: String(localized: "Release"), value: art?.game?.releaseYear.map(String.init) ?? "—"),
            Row(title: String(localized: "Genre"), value: soon, soon: true),
            Row(title: String(localized: "Game Modes"), value: soon, soon: true),
            Row(title: String(localized: "Platform"), value: game.title.platform ?? (game.title.isSystemApp ? String(localized: "Desktop") : "PC")),
        ]
        if let stores = art?.game?.storeNames, !stores.isEmpty {
            rows.append(Row(title: String(localized: "Stores"), value: stores.joined(separator: ", ")))
        }
        if let path = game.app.installPath, !path.isEmpty {
            rows.append(Row(title: String(localized: "Location"), value: path))
        } else {
            rows.append(Row(title: String(localized: "Location"), value: soon, soon: true))
        }
        rows.append(Row(title: String(localized: "HDR"), value: game.app.hdrSupported ? String(localized: "Supported") : String(localized: "Not Supported")))
        rows.append(Row(title: String(localized: "Artwork"), value: artworkSource(art)))
        return rows
    }

    private func artworkSource(_ art: LauncherArt?) -> String {
        if !model.hasKey || SteamGridDBService.shared.usesHostArtwork(for: game.title) {
            return String(localized: "Host")
        }
        if !GameCustomizationStore.customization(for: game.title).images.isEmpty {
            return String(localized: "SteamGridDB, chosen")
        }
        return art?.game != nil ? "SteamGridDB" : String(localized: "Host")
    }
}

// MARK: - Launching

struct LaunchOverlay: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let launch: LaunchProgress
    let size: CGSize

    var body: some View {
        let game = model.game(launch.gameID)

        ZStack {
            Color(hex: 0x05050A).opacity(0.45)
                .background(.ultraThinMaterial)
                .onTapGesture {}

            HStack(alignment: .top, spacing: 26) {
                if let game {
                    CoverArt(game: game, artwork: artwork, cornerRadius: 20, titleSize: 18)
                        .frame(width: 150, height: 225)
                        .shadow(color: .black.opacity(0.5), radius: 20, y: 18)
                }

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        TimelineView(.periodic(from: launch.started, by: 1)) { context in
                            Text("Launching on \(model.hostLabel) · \(elapsed(at: context.date))")
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundColor(.white.opacity(0.7))
                        }
                        Text(verbatim: game?.name ?? "")
                            .font(.system(size: 26, weight: .bold))
                            .lineLimit(2)
                    }

                    VStack(alignment: .leading, spacing: 11) {
                        step(.connecting, text: connectingText)
                        step(.starting, text: String(localized: "Starting \(game?.name ?? "")"))
                        step(.waitingForVideo, text: String(localized: "Waiting for the game's picture"))
                    }

                    SweepBar()
                        .padding(.top, 4)

                    Spacer(minLength: 0)

                    HStack {
                        Text("The stream opens in its own window.")
                            .font(.system(size: 12.5))
                            .foregroundColor(.white.opacity(0.62))
                        Spacer(minLength: 12)
                        GlassButton(title: String(localized: "Cancel"), height: 38) {
                            model.onCancelLaunch?()
                        }
                        .keyboardShortcut(.cancelAction)
                    }
                }
                .frame(minHeight: 225)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(28)
            .frame(width: min(600, size.width - 48))
            .glass(RoundedRectangle(cornerRadius: 34, style: .continuous), fill: 0.10, border: 0.26, material: .thinMaterial)
            .shadow(color: .black.opacity(0.55), radius: 45, y: 40)
        }
    }

    private var connectingText: String {
        if let address = model.hostAddress {
            return String(localized: "Connecting to \(model.hostLabel) (\(address))")
        }
        return String(localized: "Connecting to \(model.hostLabel)")
    }

    private func elapsed(at date: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(launch.started)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    @ViewBuilder
    private func step(_ step: LaunchProgress.Step, text: String) -> some View {
        let done = launch.step > step
        let active = launch.step == step
        HStack(spacing: 10) {
            Group {
                if done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundColor(LauncherPalette.running)
                } else if active {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.8)
                } else {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.3), lineWidth: 2)
                }
            }
            .frame(width: 18, height: 18)
            Text(verbatim: text)
                .lineLimit(1)
        }
        .font(.system(size: 14))
        .foregroundColor(done ? .white.opacity(0.7) : (active ? .white : .white.opacity(0.5)))
    }
}

/// A light sweeping along a track, while waiting.
private struct SweepBar: View {
    @SwiftUI.State private var phase: CGFloat = -0.35

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14))
                Capsule()
                    .fill(LinearGradient(colors: [.white.opacity(0), .white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: geometry.size.width * 0.35)
                    .offset(x: geometry.size.width * phase)
            }
            .clipShape(Capsule())
        }
        .frame(height: 6)
        .onAppear {
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) {
                phase = 1
            }
        }
    }
}
