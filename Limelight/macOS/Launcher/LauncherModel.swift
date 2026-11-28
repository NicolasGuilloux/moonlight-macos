//
//  LauncherModel.swift
//  Moonlight for macOS
//
//  State of the launcher: the host's games, the selected game, the screen shown, the panels open over it,
//  and the artwork loaded from SteamGridDB. AppsViewController fills it through GameLauncherPanel.
//

import AppKit
import SwiftUI

// MARK: - Images

enum LauncherImages {
    /// Decodes an image file, scaled down so its longest side is at most `maxPixels`.
    static func load(_ file: URL, maxPixels: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

// MARK: - Games and hosts

/// A game on the current host, as the launcher shows it.
struct LauncherGame: Identifiable, Equatable {
    let app: TemporaryApp
    let id: String
    /// The custom name, or the host's name without a platform suffix.
    let name: String
    let title: GameTitle
    let isPinned: Bool
    let isHidden: Bool
    let activity: GameActivity?

    init(app: TemporaryApp) {
        self.app = app
        id = app.id ?? String(UInt(bitPattern: ObjectIdentifier(app).hashValue))
        let title = GameTitle(app.name ?? "")
        self.title = title
        name = GameCustomizationStore.displayName(for: app) ?? title.displayName
        isPinned = app.pinned
        isHidden = app.hidden
        activity = GameActivityStore.shared.activity(for: app)
    }

    static func == (lhs: LauncherGame, rhs: LauncherGame) -> Bool {
        lhs.app === rhs.app && lhs.name == rhs.name && lhs.isPinned == rhs.isPinned
            && lhs.isHidden == rhs.isHidden && lhs.activity == rhs.activity
    }

    var lastPlayed: Date? {
        activity?.lastPlayed
    }
}

/// A host in the machines panel and the settings.
struct LauncherHost: Identifiable, Equatable {
    enum Status: Equatable {
        case online
        case offline
        case connecting
        case unpaired
    }

    let host: TemporaryHost
    let id: String
    let name: String
    let address: String?
    let status: Status
    let canWake: Bool
    let isCurrent: Bool

    init(host: TemporaryHost, isCurrent: Bool) {
        self.host = host
        id = host.uuid
        name = host.name
        address = host.activeAddress ?? host.address ?? host.localAddress
        if host.state == .offline {
            status = .offline
        } else if host.state == .unknown {
            status = .connecting
        } else if host.pairState != .paired {
            status = .unpaired
        } else {
            status = .online
        }
        canWake = !(host.mac ?? "").isEmpty && host.mac != "00:00:00:00:00:00"
        self.isCurrent = isCurrent
    }

    static func == (lhs: LauncherHost, rhs: LauncherHost) -> Bool {
        lhs.host === rhs.host && lhs.name == rhs.name && lhs.address == rhs.address
            && lhs.status == rhs.status && lhs.canWake == rhs.canWake && lhs.isCurrent == rhs.isCurrent
    }

    var statusText: String {
        switch status {
        case .online: return String(localized: "Online")
        case .offline: return String(localized: "Asleep or Offline")
        case .connecting: return String(localized: "Connecting…")
        case .unpaired: return String(localized: "Not Paired")
        }
    }

    /// "192.168.1.42 · Online"
    var detailText: String {
        [address, statusText].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A message shown in place of the library, with up to two buttons: no host, loading, offline, not paired or no games.
struct LauncherStatus: Equatable {
    struct Action {
        let title: String
        let isPrimary: Bool
        let perform: () -> Void
    }

    let symbol: String
    let title: String
    let message: String?
    let actions: [Action]

    static func == (lhs: LauncherStatus, rhs: LauncherStatus) -> Bool {
        lhs.symbol == rhs.symbol && lhs.title == rhs.title && lhs.message == rhs.message
            && lhs.actions.map(\.title) == rhs.actions.map(\.title)
    }
}

/// A stream starting: shown over the launcher until the first frame arrives.
struct LaunchProgress: Equatable {
    enum Step: Int, Comparable {
        case connecting
        case starting
        case waitingForVideo

        static func < (lhs: Step, rhs: Step) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    let gameID: String
    let started: Date
    var step: Step
}

enum LauncherScreen: Equatable {
    case library
    case detail(String)
}

enum LauncherPopover: Equatable {
    case machines
    case search
}

enum LauncherFilter: String, CaseIterable {
    case all
    case installed
    /// Games the host could install; not available yet.
    case available
}

// MARK: - Preferences

/// The launcher's own settings, in its Settings panel. Moonlight's streaming settings stay in the Settings window.
enum LauncherPreferences {
    static let sortKey = "launcherSort"
    static let refreshMinutesKey = "launcherRefreshMinutes"
    static let quitRunningGameKey = "launcherQuitRunningGameWithoutAsking"
    static let defaultHostKey = "defaultHostUUID"

    enum Sort: String {
        case recent
        case name
    }

    static var sort: Sort {
        Sort(rawValue: UserDefaults.standard.string(forKey: sortKey) ?? "") ?? .recent
    }

    /// Minutes between refreshes of the host's game list; 0 refreshes only when asked.
    static var refreshMinutes: Int {
        UserDefaults.standard.object(forKey: refreshMinutesKey) as? Int ?? 5
    }
}

// MARK: - Artwork

/// SteamGridDB artwork for one game, decoded for display.
struct LauncherArt {
    var game: SteamGridDBGame?
    var hero: NSImage?
    var logo: NSImage?
}

/// Covers and artwork loaded on demand. When the artwork changes, what's on screen stays until its replacement is loaded.
final class LauncherArtwork: ObservableObject {
    @Published private(set) var covers: [String: NSImage] = [:]
    @Published private(set) var arts: [String: LauncherArt] = [:]
    /// The host's box art, used without a SteamGridDB cover.
    @Published private(set) var hostCovers: [String: NSImage] = [:]

    private var requestedCovers: [String: GameTitle] = [:]
    private var requestedArts: [String: GameTitle] = [:]
    private var artOrder: [String] = []
    private var generation = 0
    /// Heroes are large; only the most recently shown are kept.
    private static let maxArts = 10

    func setHostCover(_ image: NSImage?, for id: String) {
        hostCovers[id] = image
    }

    func cover(for game: LauncherGame) -> NSImage? {
        covers[game.id] ?? hostCovers[game.id]
    }

    func requestCover(for game: LauncherGame) {
        guard requestedCovers[game.id] == nil else {
            return
        }
        requestedCovers[game.id] = game.title
        loadCover(id: game.id, title: game.title)
    }

    func requestArt(for game: LauncherGame) {
        artOrder.removeAll { $0 == game.id }
        artOrder.append(game.id)
        if artOrder.count > Self.maxArts {
            let dropped = artOrder.removeFirst()
            arts[dropped] = nil
            requestedArts[dropped] = nil
        }
        guard requestedArts[game.id] == nil else {
            return
        }
        requestedArts[game.id] = game.title
        loadArt(id: game.id, title: game.title)
    }

    /// After the SteamGridDB key, a game's match or its chosen images changed.
    func reload() {
        generation += 1
        for (id, title) in requestedCovers {
            loadCover(id: id, title: title)
        }
        for (id, title) in requestedArts {
            loadArt(id: id, title: title)
        }
    }

    private func loadCover(id: String, title: GameTitle) {
        let generation = generation
        guard SteamGridDBKey.isSet, !title.isSystemApp else {
            covers[id] = nil
            return
        }
        Task {
            let artwork = await SteamGridDBService.shared.artwork(for: title, kinds: [.grid])
            let image = await Task.detached(priority: .utility) {
                artwork?.grid.flatMap { LauncherImages.load($0, maxPixels: 640) }
            }.value
            await MainActor.run {
                // A load started before the artwork changed would bring back the previous cover.
                guard generation == self.generation else { return }
                withAnimation(.easeOut(duration: 0.3)) {
                    self.covers[id] = image
                }
            }
        }
    }

    private func loadArt(id: String, title: GameTitle) {
        let generation = generation
        guard SteamGridDBKey.isSet, !title.isSystemApp else {
            arts[id] = LauncherArt()
            return
        }
        Task {
            let artwork = await SteamGridDBService.shared.artwork(for: title, kinds: [.hero, .logo])
            let images = await Task.detached(priority: .userInitiated) { () -> (NSImage?, NSImage?) in
                (artwork?.hero.flatMap { LauncherImages.load($0, maxPixels: 2560) },
                 artwork?.logo.flatMap { LauncherImages.load($0, maxPixels: 1000) })
            }.value
            await MainActor.run {
                guard generation == self.generation, self.requestedArts[id] != nil else { return }
                withAnimation(.easeOut(duration: 0.35)) {
                    self.arts[id] = LauncherArt(game: artwork?.game, hero: images.0, logo: images.1)
                }
            }
        }
    }
}

// MARK: - Model

final class GameLauncherModel: ObservableObject {
    let artwork = LauncherArtwork()

    // The host's games.
    @Published private(set) var games: [LauncherGame] = []
    @Published var runningID: String?
    @Published var selectedID: String?
    @Published var screen: LauncherScreen = .library
    @Published var filter: LauncherFilter = .all
    /// When the game list was last fetched from the host.
    @Published var syncDate: Date?

    // The host.
    /// Nil before a host is chosen.
    @Published var hostName: String?
    @Published var hostAddress: String?
    @Published var hostOnline = false
    @Published var hostCanWake = false
    @Published var hosts: [LauncherHost] = []
    @Published var showsHiddenGames = false
    /// Shown instead of the library: no host, loading, offline, not paired or no games.
    @Published var status: LauncherStatus?
    @Published var desktopApp: TemporaryApp?
    @Published var bigPictureApp: TemporaryApp?

    // Panels over the launcher.
    @Published var popover: LauncherPopover?
    @Published var heroMenuOpen = false
    @Published var settingsOpen = false
    @Published var launch: LaunchProgress?
    @Published var toast: String?
    @Published var searchText = ""
    /// Incremented to move the keyboard focus to the search field.
    @Published var searchFocusRequest = 0
    /// The game whose name and artwork are being customized.
    @Published var customizing: CustomizeTarget?

    // Actions, performed by AppsViewController and HostsViewController.
    var onPlay: ((TemporaryApp) -> Void)?
    var onQuit: ((TemporaryApp) -> Void)?
    var onTogglePin: ((TemporaryApp) -> Void)?
    var onToggleHidden: ((TemporaryApp) -> Void)?
    var onSelectHost: ((TemporaryHost) -> Void)?
    var onWakeHost: ((TemporaryHost) -> Void)?
    var onRemoveHost: ((TemporaryHost) -> Void)?
    var onAddHost: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onShowHiddenGames: ((Bool) -> Void)?
    var onStreamSettings: (() -> Void)?
    var onCancelLaunch: (() -> Void)?

    private var toastTask: Task<Void, Never>?

    var hasKey: Bool {
        SteamGridDBKey.isSet
    }

    /// The host's name, or a generic one before a host is chosen.
    var hostLabel: String {
        hostName ?? String(localized: "the host")
    }

    // MARK: Games

    func setGames(_ apps: [TemporaryApp]) {
        var list = apps.map(LauncherGame.init(app:))
        let sort = LauncherPreferences.sort
        list.sort { a, b in
            if a.isPinned != b.isPinned {
                return a.isPinned
            }
            if sort == .recent, a.lastPlayed != b.lastPlayed {
                return (a.lastPlayed ?? .distantPast) > (b.lastPlayed ?? .distantPast)
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        if list != games {
            games = list
        }
        if selectedID == nil || !list.contains(where: { $0.id == selectedID }) {
            selectedID = (runningID.flatMap { id in list.first { $0.id == id } } ?? list.first)?.id
        }
        if case .detail(let id) = screen, !list.contains(where: { $0.id == id }) {
            screen = .library
        }
    }

    /// After the sort order or a game's name changed.
    func resort() {
        setGames(games.map(\.app))
    }

    func game(_ id: String?) -> LauncherGame? {
        guard let id else { return nil }
        return games.first { $0.id == id }
    }

    var selectedGame: LauncherGame? {
        game(selectedID) ?? games.first
    }

    var runningGame: LauncherGame? {
        game(runningID)
    }

    /// Games on the shelf for the current filter.
    var shelfGames: [LauncherGame] {
        filter == .available ? [] : games
    }

    var detailGame: LauncherGame? {
        if case .detail(let id) = screen {
            return game(id)
        }
        return nil
    }

    func isRunning(_ game: LauncherGame) -> Bool {
        game.id == runningID
    }

    // MARK: Navigation

    func select(_ game: LauncherGame) {
        heroMenuOpen = false
        selectedID = game.id
    }

    func openDetail(_ game: LauncherGame) {
        closePanels()
        selectedID = game.id
        withAnimation(.easeOut(duration: 0.25)) {
            screen = .detail(game.id)
        }
    }

    func backToLibrary() {
        closePanels()
        withAnimation(.easeOut(duration: 0.25)) {
            screen = .library
        }
    }

    func closePanels() {
        popover = nil
        heroMenuOpen = false
    }

    func toggle(_ panel: LauncherPopover) {
        heroMenuOpen = false
        popover = popover == panel ? nil : panel
        if popover == .search {
            searchFocusRequest += 1
        }
    }

    func openSearch() {
        heroMenuOpen = false
        popover = .search
        searchFocusRequest += 1
    }

    /// Moves the selection on the shelf with the arrow keys.
    func moveSelection(by offset: Int) {
        let list = shelfGames
        guard !list.isEmpty else { return }
        let index = list.firstIndex { $0.id == selectedID } ?? 0
        let next = min(max(index + offset, 0), list.count - 1)
        selectedID = list[next].id
        heroMenuOpen = false
    }

    /// Return: plays the selected game, or the game shown.
    func performDefaultAction() {
        guard let game = detailGame ?? selectedGame else { return }
        play(game)
    }

    /// Escape: closes the topmost panel, or goes back to the library.
    @discardableResult
    func cancel() -> Bool {
        if heroMenuOpen || popover != nil {
            closePanels()
            return true
        }
        if settingsOpen {
            settingsOpen = false
            return true
        }
        if detailGame != nil {
            backToLibrary()
            return true
        }
        return false
    }

    // MARK: Actions

    func play(_ game: LauncherGame) {
        closePanels()
        onPlay?(game.app)
    }

    func quit(_ game: LauncherGame) {
        closePanels()
        onQuit?(game.app)
    }

    func customize(_ game: LauncherGame) {
        closePanels()
        customizing = CustomizeTarget(app: game.app, title: game.title)
    }

    func refreshArtwork(_ game: LauncherGame) {
        closePanels()
        let title = game.title
        Task {
            await SteamGridDBService.shared.refresh(title)
        }
        showToast(String(localized: "Reloading the artwork of \(game.name) from SteamGridDB"))
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            toast = message
        }
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) {
                self?.toast = nil
            }
        }
    }
}
