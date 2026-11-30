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
    @ObservedObject var companion: SunlightCompanion
    let game: LauncherGame
    let size: CGSize

    /// Sunlight's metadata: the full page once loaded, or what the library listing had.
    private var details: SunlightDetails? {
        game.sunlightKey.flatMap { companion.detailed[$0]?.details } ?? game.remote?.details
    }

    var body: some View {
        let heroHeight = min(640, max(440, size.height * 0.71))

        ZStack(alignment: .topLeading) {
            LauncherPalette.background

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    hero(height: heroHeight)
                    DetailBody(model: model, artwork: artwork, companion: companion, game: game, details: details, width: size.width)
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

            if let url = model.lightbox {
                Lightbox(artwork: artwork, url: url) {
                    model.lightbox = nil
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.lightbox)
        .onAppear {
            if let key = game.sunlightKey {
                companion.loadDetails(key)
            }
        }
    }

    private func hero(height: CGFloat) -> some View {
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
                Text(art?.fromSunlight == true ? "Artwork · Sunlight" : "Hero, Logo and Cover · SteamGridDB")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 40)
                    .padding(.bottom, 30)
            }

            let tags = detailTags(art: art)
            let layout = heroLayout(height: height, hasTags: !tags.isEmpty)
            VStack(alignment: .leading, spacing: 14) {
                if layout.showsTags {
                    HStack(spacing: 8) {
                        ForEach(tags, id: \.self) { tag in
                            Chip(text: tag, large: true)
                        }
                    }
                }

                if let logoHeight = layout.logoHeight {
                    GameLogo(game: game, artwork: artwork, maxWidth: 700, maxHeight: logoHeight,
                             fontSize: min(height < 560 ? 60 : 84, logoHeight * 0.4))
                }

                Text(verbatim: metaLine(art: art))
                    .font(.system(size: 14))
                    .foregroundColor(.white.opacity(0.8))

                GameActionButtons(model: model, downloads: companion.downloads, game: game, large: true)
                    .padding(.top, 8)
            }
            .frame(maxWidth: min(860, size.width - 80), alignment: .leading)
            .padding(.leading, 40)
            .padding(.bottom, 34)
        }
        .frame(width: size.width, height: height)
    }

    /// What fits between the Library button and the bottom of the hero, from the bottom up: the line of facts,
    /// the buttons and a download's progress or an update's hint always; then the logo, as tall as the room
    /// allows; then the tags. The details are anchored at the bottom and must not rise under the Library button.
    private func heroLayout(height: CGFloat, hasTags: Bool) -> (logoHeight: CGFloat?, showsTags: Bool) {
        let state = model.installState(of: game)
        let libraryButtonBottom: CGFloat = 66 + 30 + 12
        let room = height - 34 - libraryButtonBottom
        let tagsHeight: CGFloat = 30 + 14
        var left = room - 31 - 68 - (state.isBusy || state == .updateRequired ? 56 : 0)
        let logoRoom = left - (hasTags ? tagsHeight : 0) - 14
        let logoHeight = logoRoom >= 44 ? min(height < 560 ? 120 : 180, logoRoom) : nil
        if let logoHeight {
            left -= logoHeight + 14
        }
        return (logoHeight, hasTags && left >= tagsHeight)
    }

    /// Platform, the first genres (or stores), HDR and Pinned.
    private func detailTags(art: LauncherArt?) -> [String] {
        var tags: [String] = []
        if let platform = game.platformName {
            tags.append(platform)
        }
        if let genres = details?.genres, !genres.isEmpty {
            tags.append(contentsOf: genres.prefix(2))
        } else {
            tags.append(contentsOf: (art?.game?.storeNames ?? []).prefix(2))
        }
        if game.hdrSupported {
            tags.append("HDR")
        }
        if game.isPinned {
            tags.append(String(localized: "Pinned"))
        }
        return tags
    }

    private func metaLine(art: LauncherArt?) -> String {
        var parts: [String] = []
        if let year = details?.year ?? art?.game?.releaseYear {
            parts.append(String(localized: "Released in \(String(year))"))
        }
        parts.append(LauncherFormat.activityLine(game.activity))
        if let onPC = LauncherFormat.hostPlayTime(game.remote) {
            parts.append(onPC)
        }
        return parts.joined(separator: " · ")
    }
}

private struct DetailBody: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    @ObservedObject var companion: SunlightCompanion
    let game: LauncherGame
    let details: SunlightDetails?
    let width: CGFloat

    var body: some View {
        let available = width - 80 - 32
        let wide = available > 760

        Group {
            if wide {
                HStack(alignment: .top, spacing: 32) {
                    mainColumn(width: available * 1.75 / 2.75)
                        .frame(width: available * 1.75 / 2.75)
                    InfoPanel(model: model, artwork: artwork, game: game, details: details)
                        .frame(width: available / 2.75)
                }
            } else {
                VStack(alignment: .leading, spacing: 22) {
                    mainColumn(width: available + 32)
                    InfoPanel(model: model, artwork: artwork, game: game, details: details)
                }
            }
        }
    }

    private func mainColumn(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            about

            let screenshots = (details?.screenshots ?? []).filter { ($0.thumbnail ?? $0.full)?.isEmpty == false }
            if !screenshots.isEmpty {
                ScreenshotStrip(artwork: artwork, screenshots: screenshots, width: width) { shot in
                    model.lightbox = shot.full?.nonEmpty ?? shot.thumbnail
                }
            }

            HStack(spacing: 14) {
                StatTile(title: String(localized: "Play Time"), value: playTime)
                StatTile(title: String(localized: "Last Session"), value: lastSession)
                if let seconds = game.remote?.hostPlaySeconds, seconds >= 60 {
                    StatTile(title: String(localized: "On the PC"), value: LauncherFormat.playTime(seconds))
                }
                StatTile(title: game.isInstalled || game.remote == nil ? String(localized: "Size on Disk") : String(localized: "Install Size"),
                         value: sizeOnDisk)
                    .needsSunlight(game.remote == nil)
                StatTile(title: String(localized: "Status"), value: status)
            }
        }
    }

    @ViewBuilder
    private var about: some View {
        let text = details?.description?.nonEmpty ?? details?.shortDescription?.nonEmpty
        if let text {
            VStack(alignment: .leading, spacing: 10) {
                Text("About the Game")
                    .font(.system(size: 20, weight: .bold))
                ExpandableText(text: text)
            }
        } else if game.remote == nil && companion.status != .connected && !game.title.isSystemApp {
            VStack(alignment: .leading, spacing: 10) {
                Text("About the Game")
                    .font(.system(size: 20, weight: .bold))
                Text("With Sunlight on the PC, the game's description, screenshots, genres and developer appear here.")
                    .font(.system(size: 15))
                    .foregroundColor(.white.opacity(0.55))
                    .frame(maxWidth: 620, alignment: .leading)
            }
        } else if let key = game.sunlightKey, companion.detailed[key] == nil {
            ProgressView()
                .controlSize(.small)
        }
    }

    private var playTime: String {
        guard let activity = game.activity, activity.sessions > 0 else {
            return "—"
        }
        return LauncherFormat.playTime(activity.totalSeconds)
    }

    private var lastSession: String {
        guard let last = game.lastPlayed else {
            // Steam counted a play time without keeping the date.
            return game.remote?.hasPlayTimeWithoutDate == true ? String(localized: "Unknown date") : String(localized: "Never")
        }
        return LauncherFormat.relativeDate(last).capitalizedFirstLetter
    }

    private var sizeOnDisk: String {
        guard let size = game.sizeInfo else { return "—" }
        return SunlightFormat.bytes(size.bytes)
    }

    private var status: String {
        if model.isRunning(game) {
            return String(localized: "Running")
        }
        return SunlightFormat.state(model.installState(of: game), download: nil, isInstalled: game.isInstalled)
    }
}

/// A long description, cut to a few lines until expanded.
private struct ExpandableText: View {
    let text: String
    @SwiftUI.State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: text)
                .font(.system(size: 16))
                .lineSpacing(5)
                .foregroundColor(.white.opacity(0.82))
                .lineLimit(expanded ? nil : 5)
                .textSelection(.enabled)
                .frame(maxWidth: 680, alignment: .leading)
            if text.count > 360 {
                Button(expanded ? String(localized: "Show Less") : String(localized: "Read More")) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        expanded.toggle()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(LauncherPalette.accent)
            }
        }
    }
}

/// Sunlight's screenshots of the game, in a row; a click shows one in full.
private struct ScreenshotStrip: View {
    @ObservedObject var artwork: LauncherArtwork
    let screenshots: [SunlightMedia]
    let width: CGFloat
    let open: (SunlightMedia) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Screenshots")
                .font(.system(size: 20, weight: .bold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(screenshots.prefix(12).enumerated()), id: \.offset) { _, shot in
                        Button {
                            open(shot)
                        } label: {
                            SunlightImage(artwork: artwork, url: shot.thumbnail?.nonEmpty ?? shot.full)
                                .frame(width: 256, height: 144)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
                        }
                        .buttonStyle(LauncherButtonStyle())
                    }
                }
            }
            .frame(width: width, alignment: .leading)
        }
    }
}

/// One of Sunlight's images, from the disk cache.
struct SunlightImage: View {
    @ObservedObject var artwork: LauncherArtwork
    let url: String?
    var contentMode: ContentMode = .fill

    @SwiftUI.State private var image: NSImage?

    var body: some View {
        ZStack {
            Color.white.opacity(0.06)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            }
        }
        .task(id: url) {
            guard let url, let file = await artwork.sunlightFile(url) else { return }
            image = NSImage(contentsOf: file)
        }
    }
}

/// A screenshot over the whole window. Esc or a click closes it.
private struct Lightbox: View {
    @ObservedObject var artwork: LauncherArtwork
    let url: String
    let close: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.85)
                .onTapGesture(perform: close)
            SunlightImage(artwork: artwork, url: url, contentMode: .fit)
                .background(Color.clear)
                .padding(.horizontal, 56)
                .padding(.top, LauncherTopBar.height + 46)
                .padding(.bottom, 56)
                .onTapGesture(perform: close)
            // Below the top bar, which stays over the screen and would cover it.
            GlassButton(title: String(localized: "Close"), systemImage: "xmark", height: 30, action: close)
                .padding(.top, LauncherTopBar.height + 8)
                .padding(.trailing, 24)
        }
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

private extension View {
    /// Greys out what only Sunlight on the PC can tell.
    @ViewBuilder
    func needsSunlight(_ unavailable: Bool) -> some View {
        if unavailable {
            opacity(0.4)
                .help(Text("Shown when Sunlight runs on the PC"))
        } else {
            self
        }
    }
}

private struct InfoPanel: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let game: LauncherGame
    let details: SunlightDetails?

    private struct Row: Identifiable {
        let id = UUID()
        let title: String
        let value: String
        /// Only Sunlight knows it, and this game isn't one of Sunlight's.
        var needsSunlight = false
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
                .opacity(row.needsSunlight ? 0.4 : 1)
                .help(row.needsSunlight ? Text("Shown when Sunlight runs on the PC") : Text(verbatim: row.value))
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
        let unknown = game.remote == nil && !game.title.isSystemApp
        func list(_ values: [String]?) -> String? {
            guard let values, !values.isEmpty else { return nil }
            return values.joined(separator: ", ")
        }
        func row(_ title: String, _ value: String?) -> Row {
            Row(title: title, value: value ?? "—", needsSunlight: value == nil && unknown)
        }

        var rows = [
            row(String(localized: "Developer"), list(details?.developers)),
        ]
        if let publishers = list(details?.publishers), publishers != list(details?.developers) {
            rows.append(row(String(localized: "Publisher"), publishers))
        }
        rows.append(Row(title: String(localized: "Release"), value: details?.releaseDate?.nonEmpty ?? (details?.year ?? art?.game?.releaseYear).map(String.init) ?? "—"))
        // No placeholder for a game without genres, except to say Sunlight would tell.
        if let genres = list(details?.genres) ?? list(game.remote?.categories) {
            rows.append(Row(title: String(localized: "Genre"), value: genres))
        } else if unknown {
            rows.append(row(String(localized: "Genre"), nil))
        }
        rows.append(row(String(localized: "Game Modes"), list(details?.features.map { Array($0.prefix(4)) })))
        rows.append(Row(title: String(localized: "Platform"), value: game.platformName ?? (game.title.isSystemApp ? String(localized: "Desktop") : "PC")))
        if let stores = art?.game?.storeNames, !stores.isEmpty {
            rows.append(Row(title: String(localized: "Stores"), value: stores.joined(separator: ", ")))
        } else if let provider = game.remote?.provider {
            rows.append(Row(title: String(localized: "Stores"), value: model.companion.providers[provider]?.name?.nonEmpty ?? provider.capitalized))
        }
        if let controller = details?.controllerSupport?.nonEmpty {
            rows.append(Row(title: String(localized: "Controllers"), value: controller == "full" ? String(localized: "Full support") : String(localized: "Partial support")))
        }
        if let score = details?.metacritic?.score, score > 0 {
            rows.append(Row(title: "Metacritic", value: String(score)))
        }
        if let library = game.remote?.libraryText {
            rows.append(Row(title: String(localized: "Library"), value: library))
        }
        rows.append(row(String(localized: "Location"), game.installPath))
        rows.append(Row(title: String(localized: "HDR"), value: game.hdrSupported ? String(localized: "Supported") : String(localized: "Not Supported")))
        rows.append(Row(title: String(localized: "Artwork"), value: artworkSource(art)))
        return rows
    }

    private func artworkSource(_ art: LauncherArt?) -> String {
        if art?.fromSunlight == true {
            return "Sunlight"
        }
        if !model.usesSteamGridDB || SteamGridDBService.shared.usesHostArtwork(for: game.title) {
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
                    CoverArt(game: game, artwork: artwork, cornerRadius: 20, titleSize: 18, logoFree: true)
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
                            model.cancelLaunch()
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
struct SweepBar: View {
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
