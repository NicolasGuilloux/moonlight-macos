//
//  LauncherLibraryView.swift
//  Moonlight for macOS
//
//  The top bar and the library: the selected game over its hero image with a shelf of covers, or,
//  while a game runs on the host, a banner for it above a grid of every game.
//

import SwiftUI

// MARK: - Top bar

struct LauncherTopBar: View {
    static let height: CGFloat = 52
    /// Room for the window's close, minimize and zoom buttons.
    private static let windowButtonsWidth: CGFloat = 88

    @ObservedObject var model: GameLauncherModel
    let width: CGFloat

    var body: some View {
        ZStack {
            HStack(spacing: 10) {
                MachineButton(model: model)

                Spacer(minLength: 16)

                GlassIconButton(symbol: "magnifyingglass", isOn: model.popover == .search, help: String(localized: "Search for a Game")) {
                    model.toggle(.search)
                }
                .disabled(model.hostName == nil)
                .searchButtonAnchor()

                GlassIconButton(symbol: "slider.horizontal.3", isOn: model.settingsOpen, help: String(localized: "Settings")) {
                    model.closePanels()
                    model.settingsOpen = true
                }

                ForEach(LauncherSystemButton.allCases, id: \.self) { button in
                    if model.systemTarget(button) != nil {
                        SystemAppButton(model: model, button: button)
                    }
                }
            }

            if model.screen == .library, model.status == nil, width >= 900 {
                HStack(spacing: 8) {
                    FilterControl(model: model)
                    if model.hasCompanion, !model.labels.isEmpty, width >= 1100 {
                        LabelFilterMenu(model: model)
                    }
                }
            }
        }
        .padding(.leading, Self.windowButtonsWidth)
        .padding(.trailing, 12)
        .frame(height: Self.height)
        .background(
            ZStack {
                // Keeps the bar readable over bright artwork.
                LinearGradient(colors: [.black.opacity(0.45), .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.height * 2)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
                WindowDragArea()
            }
        )
    }
}

/// The current host's name, status dot and address; opens the machines panel.
private struct MachineButton: View {
    @ObservedObject var model: GameLauncherModel

    var body: some View {
        Button {
            model.toggle(.machines)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "pc")
                    .font(.system(size: 14, weight: .medium))
                VStack(alignment: .leading, spacing: 1) {
                    if let name = model.hostName {
                        HStack(spacing: 5) {
                            Text(verbatim: name)
                                .font(.system(size: 13, weight: .semibold))
                            if model.hostOnline {
                                RunningDot(size: 7)
                            } else {
                                Circle()
                                    .fill(Color.white.opacity(0.35))
                                    .frame(width: 7, height: 7)
                            }
                        }
                        if let address = model.hostAddress {
                            Text(verbatim: address)
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundColor(.white.opacity(0.72))
                        }
                    } else {
                        Text("Choose a Host")
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .opacity(0.75)
            }
            .foregroundColor(.white)
            .padding(.leading, 11)
            .padding(.trailing, 10)
            .frame(height: 30)
            .glass(Capsule(), fill: model.popover == .machines ? 0.2 : 0.10)
            .contentShape(Capsule())
        }
        .buttonStyle(LauncherButtonStyle())
        .help(Text("Switch or add hosts"))
    }
}

/// All, Installed and Available games. Available, the games the host could install, needs Sunlight on the host.
private struct FilterControl: View {
    @ObservedObject var model: GameLauncherModel

    var body: some View {
        HStack(spacing: 0) {
            segment(.all, title: String(localized: "All"))
            segment(.installed, title: String(localized: "Installed"))
            segment(.available, title: String(localized: "Available"))
                .disabled(!model.hasCompanion && model.companion.status != .found)
                .opacity(model.hasCompanion || model.companion.status == .found ? 1 : 0.4)
                .help(model.hasCompanion ? Text("Games you can install on \(model.hostLabel)") : Text("Needs Sunlight on \(model.hostLabel)"))
        }
        .padding(1)
        .glass(Capsule(), fill: 0.10)
    }

    private func segment(_ filter: LauncherFilter, title: String) -> some View {
        let isOn = model.filter == filter
        return Button {
            model.filter = filter
        } label: {
            Text(verbatim: title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 13)
                .frame(height: 26)
                .background(Capsule().fill(Color.white.opacity(isOn ? 0.24 : 0)))
                .shadow(color: .black.opacity(isOn ? 0.2 : 0), radius: 4, y: 2)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The host's desktop or Steam Big Picture: opens or resumes it; right-click to quit. Green while running.
/// The desktop or Big Picture: Sunshine's app, or Sunlight's shortcut when the companion has them.
private struct SystemAppButton: View {
    @ObservedObject var model: GameLauncherModel
    let button: LauncherSystemButton

    private var title: String {
        switch button {
        case .bigPicture: return String(localized: "Big Picture")
        case .desktop: return String(localized: "Desktop")
        }
    }

    private var symbol: String {
        switch button {
        case .bigPicture: return "gamecontroller"
        case .desktop: return "display"
        }
    }

    var body: some View {
        let running = model.isRunning(button)
        Button {
            model.open(button)
        } label: {
            HStack(spacing: 6) {
                if running {
                    RunningDot(size: 7)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .medium))
                }
                Text(verbatim: title)
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundColor(.white)
            .padding(.leading, 9)
            .padding(.trailing, 12)
            .frame(height: 30)
            .glass(Capsule(), fill: 0.10, border: running ? 0 : 0.22)
            .overlay(Capsule().strokeBorder(LauncherPalette.runningBorder.opacity(running ? 0.55 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(LauncherButtonStyle())
        .help(running ? String(localized: "\(title) is running. Click to resume, or right-click to quit.") : String(localized: "Open \(title)"))
        .contextMenu {
            Button(running ? String(localized: "Resume \(title)") : String(localized: "Open \(title)")) {
                model.open(button)
            }
            Button(String(localized: "Quit \(title)")) {
                model.quit(button)
            }
            .disabled(!running)
        }
    }
}

// MARK: - Game menus

/// The actions on a game, for its context menu and its "…" button.
struct GameMenuItems: View {
    @ObservedObject var model: GameLauncherModel
    let game: LauncherGame
    var includesPlay = true
    var includesDetails = true

    var body: some View {
        let running = model.isRunning(game)
        let state = model.installState(of: game)
        if includesPlay {
            if game.isInstalled {
                Button(running ? String(localized: "Resume") : String(localized: "Play")) {
                    model.play(game)
                }
            } else if !state.isBusy {
                Button(String(localized: "Install on \(model.hostLabel)")) {
                    model.install(game)
                }
                .disabled(!model.can("install", game))
            }
        }
        if includesDetails {
            Button(String(localized: "See Game Details")) {
                model.openDetail(game)
            }
        }
        if includesPlay || includesDetails {
            Divider()
        }
        Button(game.isPinned ? String(localized: "Unpin") : String(localized: "Pin")) {
            model.togglePin(game)
        }
        Button(String(localized: "Reload Artwork")) {
            model.refreshArtwork(game)
        }
        .disabled((!model.usesSteamGridDB || game.title.isSystemApp) && game.remote?.artwork?.isEmpty != false)
        Button(String(localized: "Customize…")) {
            model.customize(game)
        }
        Divider()
        Button(game.isHidden ? String(localized: "Show Game") : String(localized: "Hide Game")) {
            model.toggleHidden(game)
        }
        if running {
            Button(String(localized: "Quit Game")) {
                model.quit(game)
            }
        }
        if state.isBusy, state != .uninstalling, model.can("cancel", game) {
            Button(String(localized: "Cancel the Installation")) {
                model.cancelInstall(game)
            }
        }
        if state == .updateRequired, model.can("update", game) {
            Button(String(localized: "Update on \(model.hostLabel)")) {
                model.update(game)
            }
        }
        if game.remote == nil {
            // Uninstalling needs Sunlight on the host, and a Sunlight game.
            Button(String(localized: "Uninstall from \(model.hostLabel)…")) {}
                .disabled(true)
        } else if game.isInstalled {
            Button(String(localized: "Uninstall from \(model.hostLabel)…")) {
                model.uninstall(game)
            }
            .disabled(!model.can("install", game) || state.isBusy || running)
        }
    }
}

/// Round "…" button with the game's actions.
struct GameMoreButton: View {
    @ObservedObject var model: GameLauncherModel
    let game: LauncherGame
    var size: CGFloat = 32
    var includesDetails = true

    var body: some View {
        Menu {
            GameMenuItems(model: model, game: game, includesPlay: false, includesDetails: includesDetails)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: size * 0.45, weight: .bold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: size, height: size)
        .glass(Circle(), fill: 0.10)
        .help(Text("More actions for \(game.name)"))
    }
}

// MARK: - Library with the selected game

struct LibraryHeroScreen: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let size: CGSize

    static let shelfHeight: CGFloat = 196
    /// How much of the grid's title shows under the first page, so it reads as more to scroll to.
    static let gridPeek: CGFloat = 44

    /// How far the page is scrolled, to fade a backdrop in under the top bar.
    @State private var scrolled: CGFloat = 0

    var body: some View {
        let pinned = model.pinnedGames
        let others = model.unpinnedGames
        let pageHeight = others.isEmpty ? size.height : size.height - Self.gridPeek

        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                hero(height: pageHeight, hasShelf: !pinned.isEmpty)
                    .frame(width: size.width, height: pageHeight)
                    .clipped()

                if !others.isEmpty {
                    LibraryGridSection(model: model, artwork: artwork, games: others, width: size.width - 80)
                        .padding(.horizontal, 40)
                        .padding(.top, 10)
                        .padding(.bottom, 40)
                }
            }
            .background(ScrollOffsetReader { scrolled = $0 })
        }
        .background(LauncherPalette.heroBackground)
        .overlay(alignment: .top) {
            // The covers scrolled up don't show through the top bar.
            LinearGradient(stops: [
                .init(color: LauncherPalette.heroBackground, location: 0),
                .init(color: LauncherPalette.heroBackground.opacity(0.85), location: 0.6),
                .init(color: LauncherPalette.heroBackground.opacity(0), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: LauncherTopBar.height + 36)
            .opacity(min(max(scrolled / 120, 0), 1))
            .allowsHitTesting(false)
        }
    }

    /// The selected game over its artwork, with the pinned games in a row at the bottom.
    private func hero(height: CGFloat, hasShelf: Bool) -> some View {
        let game = model.selectedGame
        let artHeight = height * 0.87
        let shelfHeight = hasShelf ? Self.shelfHeight : 0

        return ZStack(alignment: .topLeading) {
            LauncherPalette.heroBackground

            HeroArt(game: game, artwork: artwork)
                .frame(width: size.width, height: artHeight)
                .clipped()
                .id(game?.id)
                .transition(.opacity)

            LinearGradient(stops: [
                .init(color: LauncherPalette.heroBackground.opacity(0.35), location: 0),
                .init(color: LauncherPalette.heroBackground.opacity(0), location: 0.14),
                .init(color: LauncherPalette.heroBackground.opacity(0), location: 0.42),
                .init(color: LauncherPalette.heroBackground.opacity(0.6), location: 0.66),
                .init(color: LauncherPalette.heroBackground, location: 0.86),
            ], startPoint: .top, endPoint: .bottom)
            .frame(width: size.width, height: artHeight + 1)
            .allowsHitTesting(false)

            LinearGradient(stops: [
                .init(color: LauncherPalette.heroBackground.opacity(0.7), location: 0),
                .init(color: LauncherPalette.heroBackground.opacity(0.2), location: 0.4),
                .init(color: LauncherPalette.heroBackground.opacity(0), location: 0.65),
            ], startPoint: .leading, endPoint: .trailing)
            .frame(width: size.width, height: artHeight)
            .allowsHitTesting(false)

            if let game, let art = artwork.arts[game.id], art.hero != nil {
                Text(art.fromSunlight ? "Artwork · Sunlight" : "Artwork · SteamGridDB")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.6))
                    .frame(width: size.width - 24, alignment: .trailing)
                    // Above the shelf, which covers it in a short window.
                    .offset(y: min(artHeight * 0.73, height - shelfHeight - 34))
            }

            if let game {
                let detailsHeight = max(height - shelfHeight - 30, 0)
                HeroDetails(model: model, artwork: artwork, game: game, height: height,
                            room: detailsHeight - LauncherTopBar.height - 8)
                    .id(game.id)
                    .transition(.opacity)
                    .frame(maxWidth: min(760, size.width - 96), alignment: .leading)
                    .padding(.leading, 48)
                    .frame(width: size.width, height: detailsHeight, alignment: .bottomLeading)
            }

            if hasShelf {
                GameShelf(model: model, artwork: artwork)
                    .frame(width: size.width, height: Self.shelfHeight)
                    .offset(y: height - Self.shelfHeight - 12)
            }
        }
        .animation(.easeOut(duration: 0.25), value: game?.id)
    }
}

/// How far the enclosing scroll view is scrolled. SwiftUI doesn't update its content's geometry when AppKit
/// scrolls it, so this follows the clip view's bounds.
private struct ScrollOffsetReader: NSViewRepresentable {
    let onChange: (CGFloat) -> Void

    func makeNSView(context: Context) -> ReaderView {
        ReaderView()
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.onChange = onChange
    }

    final class ReaderView: NSView {
        var onChange: ((CGFloat) -> Void)?
        private var observer: NSObjectProtocol?
        private var last: CGFloat = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observer.map(NotificationCenter.default.removeObserver)
            observer = nil
            guard window != nil, let clip = enclosingScrollView?.contentView else { return }
            clip.postsBoundsChangedNotifications = true
            observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                self?.report(clip)
            }
            report(clip)
        }

        private func report(_ clip: NSClipView) {
            // Flipped document: the origin's y is how far it's scrolled. Only big enough changes, so scrolling
            // doesn't redraw the page on every pixel once the backdrop is fully shown.
            let offset = min(max(clip.bounds.origin.y, 0), 200)
            guard abs(offset - last) >= 4 || (offset == 0) != (last == 0) else { return }
            last = offset
            onChange?(offset)
        }

        deinit {
            observer.map(NotificationCenter.default.removeObserver)
        }
    }
}

/// The games that aren't pinned, in a grid under the first page.
private struct LibraryGridSection: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let games: [LauncherGame]
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(model.pinnedGames.isEmpty ? LocalizedStringKey("Library") : "Games")
                    .font(.system(size: 20, weight: .bold))
                Text(games.count == 1 ? String(localized: "1 game") : String(localized: "\(games.count) games"))
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.62))
            }
            LibraryGrid(model: model, artwork: artwork, games: games, width: width)
        }
    }
}

/// Covers in as many columns as fit.
private struct LibraryGrid: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let games: [LauncherGame]
    let width: CGFloat

    var body: some View {
        let columns = max(3, min(7, Int((width + 16) / (170 + 16))))
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: columns), alignment: .leading, spacing: 18) {
            ForEach(games) { game in
                GridTile(model: model, artwork: artwork, game: game)
            }
        }
    }
}

private struct HeroDetails: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let game: LauncherGame
    let height: CGFloat
    /// The height between the top bar and the shelf: the details are anchored at the bottom and must not rise
    /// under the top bar and the window's buttons.
    let room: CGFloat

    var body: some View {
        let running = model.isRunning(game)
        let compact = height < 700
        let chips = LauncherChips.forGame(game, art: artwork.arts[game.id])
        let layout = layout(compact: compact, hasChips: !chips.isEmpty || game.isPinned)

        VStack(alignment: .leading, spacing: 0) {
            if let logoHeight = layout.logoHeight {
                GameLogo(game: game, artwork: artwork, maxWidth: 640, maxHeight: logoHeight, fontSize: min(compact ? 52 : 76, logoHeight * 0.4))
            }

            if layout.showsChips {
                HStack(spacing: 7) {
                    ForEach(chips, id: \.self) { chip in
                        Chip(text: chip)
                    }
                    if game.isPinned {
                        Chip(text: String(localized: "Pinned"), systemImage: "pin.fill")
                    }
                }
                .padding(.top, layout.logoHeight == nil ? 0 : (compact ? 14 : 20))
            }

            Text(verbatim: statusLine(running: running))
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.82))
                .padding(.top, 12)

            GameActionButtons(model: model, downloads: model.companion.downloads, game: game)
                .padding(.top, 18)

            if !model.hasKey && game.remote == nil && !game.title.isSystemApp && !compact {
                Text("Add a SteamGridDB API key in the launcher's Settings › Sunshine to show game artwork.")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.6))
                    .padding(.top, 12)
            }
        }
    }

    /// What fits in the room, from the bottom up: the status line, the buttons and a download's progress
    /// always; then the chips; then the logo, as tall as the room allows.
    private func layout(compact: Bool, hasChips: Bool) -> (logoHeight: CGFloat?, showsChips: Bool) {
        let state = model.installState(of: game)
        var left = room - 28 - 50 - (state.isBusy ? 46 : state == .updateRequired ? 32 : 0)
        let showsChips = hasChips && left >= 40
        if showsChips {
            left -= 40
        }
        let logoHeight = min(compact ? 110 : 170, left - (showsChips ? (compact ? 14 : 20) : 0))
        return (logoHeight >= 44 ? logoHeight : nil, showsChips)
    }

    private func statusLine(running: Bool) -> String {
        if running {
            return String(localized: "Running on \(model.hostLabel)")
        }
        if !game.isInstalled {
            if let size = game.remote?.sizeOnDisk, size > 0 {
                return String(localized: "Not installed on \(model.hostLabel) · \(SunlightFormat.bytes(size))")
            }
            return String(localized: "Not installed on \(model.hostLabel)")
        }
        let onPC = LauncherFormat.hostPlayTime(game.remote)
        guard let activity = game.activity, activity.sessions > 0, let last = activity.lastPlayed else {
            return [String(localized: "Never played from this Mac"), onPC].compactMap { $0 }.joined(separator: " · ")
        }
        return [String(localized: "Last session: \(LauncherFormat.relativeDate(last)) · \(LauncherFormat.playTime(activity.totalSeconds)) played"), onPC]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

enum LauncherChips {
    /// Release year, platform, Sunlight's first category and HDR.
    static func forGame(_ game: LauncherGame, art: LauncherArt?) -> [String] {
        var chips: [String] = []
        if let year = art?.game?.releaseYear {
            chips.append(String(year))
        }
        if let platform = game.title.platform {
            chips.append(platform)
        } else if game.title.isSystemApp {
            chips.append(String(localized: "Desktop"))
        }
        if let category = game.remote?.categories?.first {
            chips.append(category)
        }
        if game.hdrSupported {
            chips.append("HDR")
        }
        return chips
    }
}

/// The row of pinned covers at the bottom of the first page: click to select, double-click for details.
private struct GameShelf: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 20) {
                    ForEach(model.pinnedGames) { game in
                        ShelfTile(model: model, artwork: artwork, game: game, isSelected: game.id == model.selectedGame?.id)
                            .id(game.id)
                    }
                }
                .padding(.horizontal, 40)
                .padding(.top, 8)
                .padding(.bottom, 4)
            }
            .onChange(of: model.selectedID) { id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
            .onAppear {
                if let id = model.selectedID {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }
}

private struct ShelfTile: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let game: LauncherGame
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 10) {
            CoverArt(game: game, artwork: artwork, cornerRadius: 12)
                .frame(width: 96, height: 144)
                .notInstalledStyle(game)
                .overlay(alignment: .bottom) {
                    CoverStateOverlay(model: model, downloads: model.companion.downloads, game: game)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .overlay(alignment: .topLeading) {
                    if model.isRunning(game) {
                        RunningDot(size: 9)
                            .padding(7)
                    }
                }
                .shadow(color: .black.opacity(isSelected ? 0.5 : 0.45), radius: isSelected ? 14 : 12, y: isSelected ? 12 : 10)
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(Color.white.opacity(isSelected ? 0.92 : 0), lineWidth: 2)
                        .padding(-4)
                )
                .scaleEffect(isSelected ? 1.04 : 1)
                .animation(.easeOut(duration: 0.18), value: isSelected)

            Text(verbatim: game.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(isSelected ? .white : .white.opacity(0.7))
                .lineLimit(1)
                .frame(width: 112)
        }
        .frame(width: 112)
        .opacity(game.isHidden ? 0.45 : 1)
        .contentShape(Rectangle())
        .onTapGesture {
            if (NSApp.currentEvent?.clickCount ?? 1) >= 2 {
                model.openDetail(game)
            } else {
                model.select(game)
            }
        }
        .contextMenu {
            GameMenuItems(model: model, game: game)
        }
        .help(Text(verbatim: game.name))
    }
}

// MARK: - Library while a game runs

struct LibraryPlayingScreen: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let running: LauncherGame
    let size: CGSize

    var body: some View {
        ZStack {
            LauncherPalette.background

            // The running game's colors, blurred behind everything.
            HeroArt(game: running, artwork: artwork)
                .frame(width: size.width + 240, height: size.height + 240)
                .blur(radius: 80)
                .saturation(1.5)
                .opacity(0.6)
                .frame(width: size.width, height: size.height)
                .clipped()
            LinearGradient(colors: [LauncherPalette.background.opacity(0.15), LauncherPalette.background.opacity(0.8)],
                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.75))
                .allowsHitTesting(false)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 24) {
                    RunningBanner(model: model, artwork: artwork, game: running)

                    if model.filter != .available {
                        installedSection
                    }

                    if model.filter != .installed {
                        AvailableSection(model: model, artwork: artwork, width: size.width - 80)
                    }
                }
                .padding(.top, 70)
                .padding(.horizontal, 40)
                .padding(.bottom, 40)
            }
        }
    }

    private var installedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Installed")
                    .font(.system(size: 20, weight: .bold))
                let count = model.installedGames.count
                Text(count == 1 ? String(localized: "1 game · ready to play") : String(localized: "\(count) games · ready to play"))
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.62))
            }
            LibraryGrid(model: model, artwork: artwork, games: model.installedGames, width: size.width - 80)
        }
    }
}

private struct RunningBanner: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let game: LauncherGame

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        ZStack(alignment: .leading) {
            HeroArt(game: game, artwork: artwork)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            LinearGradient(stops: [
                .init(color: Color(hex: 0x05050A).opacity(0.85), location: 0),
                .init(color: Color(hex: 0x05050A).opacity(0.35), location: 0.55),
                .init(color: Color(hex: 0x05050A).opacity(0), location: 1),
            ], startPoint: .leading, endPoint: .trailing)

            VStack(alignment: .leading, spacing: 11) {
                RunningChip(text: String(localized: "Running on \(model.hostLabel)"))
                GameLogo(game: game, artwork: artwork, maxWidth: 420, maxHeight: 56, fontSize: 44)
                if let subtitle {
                    Text(verbatim: subtitle)
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundColor(.white.opacity(0.8))
                }
                HStack(spacing: 10) {
                    PrimaryButton(title: String(localized: "Resume")) {
                        model.play(game)
                    }
                    GlassButton(title: String(localized: "Stop the Game")) {
                        model.quit(game)
                    }
                    GlassButton(title: String(localized: "See Details")) {
                        model.openDetail(game)
                    }
                }
                .padding(.top, 2)
            }
            .padding(.leading, 36)

            if let art = artwork.arts[game.id], art.hero != nil {
                Text(art.fromSunlight ? "Artwork · Sunlight" : "Artwork · SteamGridDB")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.75))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 20)
                    .padding(.bottom, 14)
            }
        }
        .frame(height: 200)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.45), radius: 30, y: 24)
    }

    /// "Started 12 min ago", when the stream was started from this Mac.
    private var subtitle: String? {
        guard let start = GameActivityStore.shared.sessionStart(forKey: game.activityKey) else {
            return game.title.platform
        }
        let minutes = Int(Date().timeIntervalSince(start) / 60)
        let since = minutes < 1 ? String(localized: "less than a minute") : LauncherFormat.playTime(TimeInterval(minutes * 60))
        return [game.title.platform, String(localized: "started \(since) ago")].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct GridTile: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let game: LauncherGame

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CoverArt(game: game, artwork: artwork, cornerRadius: 20, titleSize: 20)
                .aspectRatio(2 / 3, contentMode: .fit)
                .notInstalledStyle(game)
                .overlay(alignment: .bottom) {
                    CoverStateOverlay(model: model, downloads: model.companion.downloads, game: game)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .overlay(alignment: .topLeading) {
                    if model.isRunning(game) {
                        Text("Running")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Color(hex: 0x04120C))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color(hex: 0x10B981).opacity(0.85)))
                            .padding(10)
                    }
                }
                .shadow(color: .black.opacity(0.45), radius: 15, y: 14)
            Text(verbatim: game.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            if game.isInstalled {
                Text(verbatim: LauncherFormat.activityLine(game.activity))
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.65))
                    .lineLimit(1)
            } else {
                InstallLine(model: model, downloads: model.companion.downloads, game: game)
            }
        }
        .opacity(game.isHidden ? 0.45 : 1)
        .contentShape(Rectangle())
        .onTapGesture {
            model.openDetail(game)
        }
        .contextMenu {
            GameMenuItems(model: model, game: game)
        }
    }
}
