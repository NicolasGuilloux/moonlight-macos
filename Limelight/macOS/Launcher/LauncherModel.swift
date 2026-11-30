//
//  LauncherModel.swift
//  Moonlight for macOS
//
//  State of the launcher: the host's games (its Sunlight companion's library when it has a usable one,
//  Sunshine's app list otherwise), the selected game, the screen shown, the panels open over it, and the
//  artwork from Sunlight, or from SteamGridDB for hosts without Sunlight.
//  AppsViewController fills it through GameLauncherPanel.
//

import AppKit
import Combine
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

/// A game on the current host, as the launcher shows it: a game of the host's Sunlight companion, or a
/// Sunshine app for a host without one.
struct LauncherGame: Identifiable, Equatable {
    /// The Sunshine app; nil for a Sunlight game, which streams through the app Sunlight names.
    let app: TemporaryApp?
    /// The game in Sunlight's library, with its install state and metadata.
    let remote: SunlightGame?
    let id: String
    /// The custom name, or the host's name without a platform suffix.
    let name: String
    let title: GameTitle
    let isPinned: Bool
    let isHidden: Bool
    let activity: GameActivity?
    /// Where the play history of the game is kept.
    let activityKey: String

    init(app: TemporaryApp, remote: SunlightGame? = nil) {
        self.app = app
        self.remote = remote
        id = app.id ?? String(UInt(bitPattern: ObjectIdentifier(app).hashValue))
        let title = GameTitle(app.name ?? "")
        self.title = title
        name = GameCustomizationStore.displayName(for: app) ?? title.displayName
        isPinned = app.pinned
        isHidden = app.hidden
        activityKey = GameActivityStore.key(for: app)
        activity = GameActivityStore.shared.activity(forKey: activityKey)
    }

    /// `sharedMarks`: the server keeps favorites and hidden games for every client; otherwise this Mac does.
    init(remote: SunlightGame, hostID: String, sharedMarks: Bool) {
        app = nil
        self.remote = remote
        id = Self.id(for: remote.key)
        let title = GameTitle(remote.name)
        self.title = title
        name = GameCustomizationStore.customization(for: title).displayName ?? title.displayName
        activityKey = SunlightGameFlags.key(hostID: hostID, game: remote.key)
        isPinned = sharedMarks ? remote.favorite ?? false : SunlightGameFlags.isPinned(activityKey)
        isHidden = sharedMarks ? remote.hidden ?? false : SunlightGameFlags.isHidden(activityKey)
        activity = GameActivityStore.shared.activity(forKey: activityKey)
    }

    static func id(for key: SunlightGameKey) -> String {
        "sunlight:\(key)"
    }

    static func == (lhs: LauncherGame, rhs: LauncherGame) -> Bool {
        lhs.app === rhs.app && lhs.remote == rhs.remote && lhs.name == rhs.name && lhs.isPinned == rhs.isPinned
            && lhs.isHidden == rhs.isHidden && lhs.activity == rhs.activity
    }

    /// From this Mac, or on the PC as Sunlight reports it.
    var lastPlayed: Date? {
        [activity?.lastPlayed, remote?.lastPlayed?.date].compactMap { $0 }.max()
    }

    var sunlightKey: SunlightGameKey? {
        remote?.key
    }

    /// Sunshine apps are installed; Sunlight says for its games.
    var isInstalled: Bool {
        remote?.isInstalled ?? true
    }

    var hdrSupported: Bool {
        app?.hdrSupported ?? false
    }

    var installPath: String? {
        remote?.installDir?.nonEmpty ?? app?.installPath?.nonEmpty
    }

    /// The platform for people: Sunlight's name ("Nintendo Switch"), else the hint in the host's app name.
    var platformName: String? {
        remote?.platformName?.nonEmpty ?? title.platform
    }

    /// Sunlight's size of the game: on disk once installed, else the estimated size of its install.
    var sizeInfo: (bytes: Int64, installed: Bool)? {
        if isInstalled {
            return remote?.sizeOnDisk.flatMap { $0 > 0 ? ($0, true) : nil }
        }
        if let size = remote?.installSize, size > 0 {
            return (size, false)
        }
        return remote?.sizeOnDisk.flatMap { $0 > 0 ? ($0, false) : nil }
    }

    /// Sunlight's categories and tags, for the library filter.
    var labels: [String] {
        (remote?.categories ?? []) + (remote?.tags ?? [])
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
    /// Games the host could install, from its Sunlight companion.
    case available
}

// MARK: - Preferences

/// The launcher's own settings, in its Settings panel. Moonlight's streaming settings stay in the Settings window.
enum LauncherPreferences {
    static let sortKey = "launcherSort"
    static let refreshMinutesKey = "launcherRefreshMinutes"
    static let quitRunningGameKey = "launcherQuitRunningGameWithoutAsking"
    static let defaultHostKey = "defaultHostUUID"
    static let showsAvailableKey = "launcherShowsAvailableGames"
    static func installLibraryKey(hostID: String) -> String {
        "sunlightInstallLibrary.\(hostID)"
    }

    enum Sort: String {
        case recent
        case name
        /// Biggest first, with Sunlight's sizes on disk.
        case size
    }

    /// Whether All lists the games Sunlight could install, after the installed ones.
    static var showsAvailableGames: Bool {
        UserDefaults.standard.object(forKey: showsAvailableKey) as? Bool ?? true
    }

    static let launchTimeoutKey = "sunlightLaunchTimeout"

    /// How long Sunlight waits for the stream of a game it queued, in seconds.
    static var launchTimeout: Int {
        UserDefaults.standard.object(forKey: launchTimeoutKey) as? Int ?? 120
    }

    /// The library new games are installed into on the host, when Sunlight lets the Mac choose.
    static func installLibrary(hostID: String) -> String? {
        UserDefaults.standard.string(forKey: installLibraryKey(hostID: hostID))?.nonEmpty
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

/// A game's artwork, decoded for display.
struct LauncherArt {
    /// The SteamGridDB match, for its release year and stores.
    var game: SteamGridDBGame?
    var hero: NSImage?
    var logo: NSImage?
    /// The hero or the logo came from the host's Sunlight companion.
    var fromSunlight = false
}

/// A portrait cover without the game's logo baked in, for a screen that shows the title or the logo itself.
struct LogoFreeCover {
    let image: NSImage
    /// False when only the regular cover was available, with its logo: a view adds no logo over it.
    let isLogoFree: Bool
}

/// Covers and artwork loaded on demand: Sunlight's artwork for its games, SteamGridDB for the Sunshine apps of
/// a host without Sunlight (its lookups are off while Sunlight serves the artwork), and the images chosen in
/// the Customize sheet over both. When the artwork changes, what's on screen stays until
/// its replacement is loaded.
final class LauncherArtwork: ObservableObject {
    @Published private(set) var covers: [String: NSImage] = [:]
    /// Sunlight's covers without the logo (`portrait_clean`), loaded only for the screens that ask for them.
    @Published private(set) var cleanCovers: [String: NSImage] = [:]
    @Published private(set) var arts: [String: LauncherArt] = [:]
    /// The host's box art, used without another cover.
    @Published private(set) var hostCovers: [String: NSImage] = [:]

    /// Downloads one of Sunlight's images: from the companion, with its token, or a CDN.
    var sunlightImages: ((String) async throws -> Data)?

    private struct Source {
        let title: GameTitle
        let remote: SunlightArtwork?
    }

    private var requestedCovers: [String: Source] = [:]
    private var requestedCleanCovers: [String: Source] = [:]
    private var requestedArts: [String: Source] = [:]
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

    /// The cover without its logo: Sunlight's clean portrait, else the hero (to be filled into the portrait
    /// frame, centered), else the regular cover. Needs `requestLogoFreeCover(for:)`.
    func logoFreeCover(for game: LauncherGame) -> LogoFreeCover? {
        if let image = cleanCovers[game.id] ?? arts[game.id]?.hero {
            return LogoFreeCover(image: image, isLogoFree: true)
        }
        return cover(for: game).map { LogoFreeCover(image: $0, isLogoFree: false) }
    }

    /// Loads what `logoFreeCover(for:)` chooses from, and the logo to put over it.
    func requestLogoFreeCover(for game: LauncherGame) {
        requestCover(for: game)
        requestArt(for: game)
        let source = Self.source(for: game)
        if let previous = requestedCleanCovers[game.id], previous.remote == source.remote {
            return
        }
        requestedCleanCovers[game.id] = source
        loadCleanCover(id: game.id, source: source)
    }

    private static func source(for game: LauncherGame) -> Source {
        Source(title: game.title, remote: game.remote?.artwork)
    }

    func requestCover(for game: LauncherGame) {
        let source = Self.source(for: game)
        if let previous = requestedCovers[game.id], previous.remote == source.remote {
            return
        }
        requestedCovers[game.id] = source
        loadCover(id: game.id, source: source)
    }

    func requestArt(for game: LauncherGame) {
        artOrder.removeAll { $0 == game.id }
        artOrder.append(game.id)
        if artOrder.count > Self.maxArts {
            let dropped = artOrder.removeFirst()
            arts[dropped] = nil
            requestedArts[dropped] = nil
        }
        let source = Self.source(for: game)
        if let previous = requestedArts[game.id], previous.remote == source.remote {
            return
        }
        requestedArts[game.id] = source
        loadArt(id: game.id, source: source)
    }

    /// After the SteamGridDB key, a game's match or its chosen images changed.
    func reload() {
        generation += 1
        for (id, source) in requestedCovers {
            loadCover(id: id, source: source)
        }
        for (id, source) in requestedArts {
            loadArt(id: id, source: source)
        }
        for (id, source) in requestedCleanCovers {
            loadCleanCover(id: id, source: source)
        }
    }

    /// After Sunlight changed a game's artwork: images at the same URL are downloaded again.
    func reload(_ game: LauncherGame) {
        let artwork = game.remote?.artwork
        let urls = [artwork?.portrait, artwork?.portraitClean, artwork?.hero, artwork?.logo].compactMap { $0 }
        let id = game.id
        let source = Self.source(for: game)
        Task {
            await SunlightImageCache.shared.remove(urls)
            await MainActor.run {
                if self.requestedCovers[id] != nil {
                    self.requestedCovers[id] = source
                    self.loadCover(id: id, source: source)
                }
                if self.requestedArts[id] != nil {
                    self.requestedArts[id] = source
                    self.loadArt(id: id, source: source)
                }
                if self.requestedCleanCovers[id] != nil {
                    self.requestedCleanCovers[id] = source
                    self.loadCleanCover(id: id, source: source)
                }
            }
        }
    }

    /// The Sunlight URL to use for a kind of image, unless one was chosen in the Customize sheet.
    private func remoteURL(_ url: String?, kind: SteamGridDBArtKind, title: GameTitle) -> String? {
        guard let url = url?.nonEmpty, sunlightImages != nil else { return nil }
        return GameCustomizationStore.customization(for: title).images[kind.rawValue] == nil ? url : nil
    }

    /// One of Sunlight's images on disk, such as a screenshot.
    func sunlightFile(_ url: String) async -> URL? {
        await remoteFile(url)
    }

    private func remoteFile(_ url: String?) async -> URL? {
        guard let url, let load = sunlightImages else { return nil }
        return await SunlightImageCache.shared.file(for: url, load: load)
    }

    private func loadCover(id: String, source: Source) {
        let generation = generation
        let title = source.title
        let remote = remoteURL(source.remote?.portrait, kind: .grid, title: title)
        let usesSteamGridDB = SteamGridDBKey.isSet && !title.isSystemApp && !SteamGridDBAvailability.isSuspended
        guard remote != nil || usesSteamGridDB else {
            covers[id] = nil
            return
        }
        Task {
            var file = await remoteFile(remote)
            if file == nil, usesSteamGridDB {
                file = await SteamGridDBService.shared.artwork(for: title, kinds: [.grid])?.grid
            }
            let image = await Self.loadCover(file)
            await MainActor.run {
                // A load started before the artwork changed would bring back the previous cover.
                guard generation == self.generation else { return }
                withAnimation(.easeOut(duration: 0.3)) {
                    self.covers[id] = image
                }
            }
        }
    }

    /// Decodes a cover off the main thread.
    private static func loadCover(_ file: URL?) async -> NSImage? {
        await Task.detached(priority: .utility) {
            file.flatMap { LauncherImages.load($0, maxPixels: 640) }
        }.value
    }

    /// Sunlight's cover without the logo. A cover chosen in the Customize sheet replaces Sunlight's, clean one included.
    private func loadCleanCover(id: String, source: Source) {
        let generation = generation
        guard let remote = remoteURL(source.remote?.portraitClean, kind: .grid, title: source.title) else {
            cleanCovers[id] = nil
            return
        }
        Task {
            let file = await remoteFile(remote)
            let image = await Self.loadCover(file)
            await MainActor.run {
                guard generation == self.generation, self.requestedCleanCovers[id] != nil else { return }
                withAnimation(.easeOut(duration: 0.3)) {
                    self.cleanCovers[id] = image
                }
            }
        }
    }

    private func loadArt(id: String, source: Source) {
        let generation = generation
        let title = source.title
        let remoteHero = remoteURL(source.remote?.hero, kind: .hero, title: title)
        let remoteLogo = remoteURL(source.remote?.logo, kind: .logo, title: title)
        let usesSteamGridDB = SteamGridDBKey.isSet && !title.isSystemApp && !SteamGridDBAvailability.isSuspended
        guard remoteHero != nil || remoteLogo != nil || usesSteamGridDB else {
            arts[id] = LauncherArt()
            return
        }
        Task {
            var heroFile = await remoteFile(remoteHero)
            var logoFile = await remoteFile(remoteLogo)
            let fromSunlight = heroFile != nil || logoFile != nil
            var game: SteamGridDBGame?
            if usesSteamGridDB, heroFile == nil || logoFile == nil {
                let kinds = [heroFile == nil ? SteamGridDBArtKind.hero : nil, logoFile == nil ? .logo : nil].compactMap { $0 }
                let artwork = await SteamGridDBService.shared.artwork(for: title, kinds: kinds)
                game = artwork?.game
                heroFile = heroFile ?? artwork?.hero
                logoFile = logoFile ?? artwork?.logo
            }
            let images = await Task.detached(priority: .userInitiated) { [heroFile, logoFile] () -> (NSImage?, NSImage?) in
                (heroFile.flatMap { LauncherImages.load($0, maxPixels: 2560) },
                 logoFile.flatMap { LauncherImages.load($0, maxPixels: 1000) })
            }.value
            await MainActor.run { [game] in
                guard generation == self.generation, self.requestedArts[id] != nil else { return }
                withAnimation(.easeOut(duration: 0.35)) {
                    self.arts[id] = LauncherArt(game: game, hero: images.0, logo: images.1, fromSunlight: fromSunlight)
                }
            }
        }
    }
}

// MARK: - Model

final class GameLauncherModel: ObservableObject {
    let artwork = LauncherArtwork()
    /// The host's Sunlight companion, when it has one.
    let companion = SunlightCompanion()

    // The host's games.
    @Published private(set) var games: [LauncherGame] = []
    /// Where the games come from: Sunlight's library replaces Sunshine's app list when the companion is usable.
    @Published private(set) var librarySource: LauncherLibrarySource = .sunshine
    /// The Sunshine app running on the host.
    @Published var runningID: String?
    @Published var selectedID: String?
    @Published var screen: LauncherScreen = .library
    @Published var filter: LauncherFilter = .all
    /// A category or tag from Sunlight that the library is narrowed to.
    @Published var labelFilter: String?
    /// When the game list was last fetched from the host.
    @Published var syncDate: Date?

    // The host.
    /// Nil before a host is chosen.
    @Published var hostName: String?
    @Published var hostID: String?
    @Published var hostAddress: String?
    @Published var hostOnline = false
    @Published var hostCanWake = false
    @Published var hosts: [LauncherHost] = []
    @Published var showsHiddenGames = false
    /// What the host's state shows instead of its Sunshine apps: no host, loading, offline, not paired or no games.
    @Published var hostStatus: LauncherStatus?
    /// The game list couldn't be read though the PC answers, such as Sunshine's malformed replies: a banner.
    @Published var hostIssue: HostFailure?
    var hostIssueRetry: (() -> Void)?
    /// A stream from this Mac is open.
    @Published var isStreaming = false
    /// The launcher's window, for the alerts.
    var alertWindow: (() -> NSWindow?)?
    @Published var desktopApp: TemporaryApp?
    @Published var bigPictureApp: TemporaryApp?
    /// The generic Sunshine app that starts the game queued in Sunlight.
    @Published var sunlightApp: TemporaryApp?
    /// The Sunlight game a stream from this Mac is for, while it starts and runs.
    @Published var sunlightStreamGameID: String?
    /// The Sunlight shortcut (desktop or Big Picture) a stream from this Mac is for, while it starts and runs.
    @Published var sunlightStreamShortcut: SunlightGameKey?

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
    /// The pairing panel with Sunlight's PIN.
    @Published var pairingOpen = false
    /// The screenshot shown over the game page.
    @Published var lightbox: String?

    // Actions, performed by AppsViewController and HostsViewController.
    var onPlay: ((TemporaryApp) -> Void)?
    /// Streams Sunlight's app; true when it must be restarted for another game.
    var onPlaySunlight: ((TemporaryApp, Bool) -> Void)?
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
    /// Sunshine's app list, shown without Sunlight, and where the app Sunlight names is found to stream.
    private var hostApps: [TemporaryApp] = []
    private var sourceSelector = LauncherLibrarySourceSelector()
    /// Looks at the source again when a connecting companion's grace period ends.
    private var sourceDeadline: DispatchWorkItem?
    private var cancellables: Set<AnyCancellable> = []

    init() {
        artwork.sunlightImages = { [weak companion] url in
            guard let companion else { throw SunlightError.transport("") }
            return try await companion.imageData(url)
        }
        companion.$games.combineLatest(companion.$status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in self?.rebuild() }
            .store(in: &cancellables)
        // Sessions, pairing and providers change what the views show.
        companion.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
        companion.onArtworkChange = { [weak self] key in
            guard let self, let game = self.games.first(where: { $0.sunlightKey == key }) else { return }
            self.artwork.reload(game)
        }
    }

    var hasKey: Bool {
        SteamGridDBKey.isSet
    }

    /// Whether the app looks up artwork on SteamGridDB for this host: not when Sunlight serves it.
    var usesSteamGridDB: Bool {
        SteamGridDBPolicy.isEnabled(hasKey: hasKey, source: librarySource)
    }

    /// What a top bar button starts: Sunlight's shortcut when the companion lists them, else Sunshine's app.
    /// Nil hides the button.
    func systemTarget(_ button: LauncherSystemButton) -> LauncherSystemTarget<TemporaryApp>? {
        LauncherSystemButtons.target(for: button, source: librarySource, shortcuts: companion.shortcuts,
                                     sunshineApp: button == .desktop ? desktopApp : bigPictureApp)
    }

    func isRunning(_ button: LauncherSystemButton) -> Bool {
        switch systemTarget(button) {
        case .sunshine(let app):
            return runningID != nil && runningID == app.id
        case .sunlight(let shortcut):
            if companion.activeSession(for: shortcut.key) != nil {
                return true
            }
            return sunlightStreamShortcut == shortcut.key && runningID != nil && runningID == sunlightApp?.id
        case nil:
            return false
        }
    }

    /// Opens the desktop or Big Picture: Sunshine's app directly, or Sunlight's shortcut like a Sunlight game.
    func open(_ button: LauncherSystemButton) {
        closePanels()
        switch systemTarget(button) {
        case .sunshine(let app):
            onPlay?(app)
        case .sunlight(let shortcut):
            if isRunning(button), let sunlightApp, runningID == sunlightApp.id {
                // Already streamed through Sunlight's app: resume.
                onPlay?(sunlightApp)
            } else {
                launchWithSunlight(shortcut.key, name: shortcut.name, gameID: nil)
            }
        case nil:
            break
        }
    }

    func quit(_ button: LauncherSystemButton) {
        closePanels()
        switch systemTarget(button) {
        case .sunshine(let app):
            onQuit?(app)
        case .sunlight(let shortcut):
            if let sunlightApp, runningID == sunlightApp.id, isRunning(button) {
                onQuit?(sunlightApp)
            } else if companion.activeSession(for: shortcut.key) != nil {
                perform(.stop(shortcut.name)) {
                    try await self.companion.stop(shortcut.key)
                } done: {
                    self.showToast(String(localized: "\(shortcut.name) was closed on \(self.hostLabel)"))
                }
            }
        case nil:
            break
        }
    }

    /// The name of the Sunlight shortcut streamed from this Mac, or running on the host.
    var sunlightShortcutName: String? {
        let key = sunlightStreamShortcut ?? companion.activeSession.flatMap { $0.provider == SunlightShortcuts.provider ? $0.key : nil }
        guard let key else { return nil }
        return companion.shortcuts?.first { $0.key == key }?.name ?? companion.activeSession(for: key)?.name
    }

    /// The host's name, or a generic one before a host is chosen.
    var hostLabel: String {
        hostName ?? String(localized: "the host")
    }

    /// Shown instead of the library. Sunlight's games don't depend on the host's Sunshine apps: they show even
    /// when those can't load, as when Sunshine is offline or has never listed its apps. While the companion
    /// connects, a short loading state rather than Sunshine's apps first.
    var status: LauncherStatus? {
        switch librarySource {
        case .sunlight:
            return nil
        case .waiting:
            return LauncherStatus(symbol: "", title: String(localized: "Connecting to Sunlight…"), message: nil, actions: [])
        case .sunshine:
            return hostStatus
        }
    }

    /// Whether the library shows Sunlight's games.
    var hasCompanion: Bool {
        librarySource == .sunlight
    }

    /// Another host was chosen: its companion decides the source again, waiting a little for one connecting.
    func hostDidChange() {
        sourceSelector.hostChanged(phase: companion.libraryPhase, at: Date())
        rebuild()
    }

    /// Follows the companion: Sunlight's games once it's connected, Sunshine's apps when it's absent, refused,
    /// or still not connected at the end of the grace period.
    private func updateSource() {
        let source = hostID == nil ? .sunshine : sourceSelector.update(phase: companion.libraryPhase, at: Date())
        sourceDeadline?.cancel()
        sourceDeadline = nil
        if let deadline = sourceSelector.deadline {
            let work = DispatchWorkItem { [weak self] in self?.rebuild() }
            sourceDeadline = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline.timeIntervalSinceNow) + 0.05, execute: work)
        }
        if source != librarySource {
            librarySource = source
        }
        SteamGridDBAvailability.shared.update(sunlightHost: SteamGridDBPolicy.isHandledBySunlight(source) ? hostLabel : nil)
    }

    // MARK: Games

    func setGames(_ apps: [TemporaryApp]) {
        hostApps = apps
        rebuild()
    }

    /// Builds the library from its source: only Sunlight's games when the companion is usable, with no
    /// Sunshine app at all (they start through Sunlight's launch); Sunshine's app list otherwise, as before
    /// Sunlight; nothing while waiting for the companion.
    func rebuild() {
        updateSource()
        let content = LauncherLibraryContent.select(source: librarySource, sunshineApps: hostApps, sunlightGames: companion.games)
        var list: [LauncherGame] = content.apps.map { LauncherGame(app: $0) }
        if let hostID {
            let sharedMarks = companion.has("marks")
            for remote in content.games {
                let game = LauncherGame(remote: remote, hostID: hostID, sharedMarks: sharedMarks)
                if game.isHidden && !showsHiddenGames {
                    continue
                }
                list.append(game)
            }
        }
        let sort = LauncherPreferences.sort
        list.sort { a, b in
            if a.isPinned != b.isPinned {
                return a.isPinned
            }
            if a.isInstalled != b.isInstalled {
                return a.isInstalled
            }
            if sort == .recent, a.lastPlayed != b.lastPlayed {
                return (a.lastPlayed ?? .distantPast) > (b.lastPlayed ?? .distantPast)
            }
            if sort == .size, a.remote?.sizeOnDisk != b.remote?.sizeOnDisk {
                return (a.remote?.sizeOnDisk ?? -1) > (b.remote?.sizeOnDisk ?? -1)
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        if list != games {
            games = list
        }
        if let labelFilter, !list.contains(where: { $0.labels.contains(labelFilter) }) {
            self.labelFilter = nil
        }
        let shelf = shelfGames
        if selectedID == nil || !shelf.contains(where: { $0.id == selectedID }) {
            selectedID = (runningGameID.flatMap { id in shelf.first { $0.id == id } } ?? shelf.first)?.id
        }
        if case .detail(let id) = screen, !list.contains(where: { $0.id == id }) {
            screen = .library
        }
    }

    /// After the sort order or a game's name changed.
    func resort() {
        rebuild()
    }

    func game(_ id: String?) -> LauncherGame? {
        guard let id else { return nil }
        return games.first { $0.id == id }
    }

    var selectedGame: LauncherGame? {
        game(selectedID) ?? shelfGames.first
    }

    /// The game running on the host: the Sunshine app, or the game Sunlight's app started.
    var runningGameID: String? {
        let sessionGameID = companion.activeSession.flatMap { session in games.first { $0.sunlightKey == session.key } }?.id
        guard let runningID, runningID != "0" else {
            // Sunlight may run a game started by another device without a stream from here.
            return sessionGameID
        }
        if let sunlightApp, runningID == sunlightApp.id {
            return sessionGameID ?? sunlightStreamGameID
        }
        if librarySource == .sunlight {
            // Sunshine's apps aren't in Sunlight's library: what Sunlight says runs.
            return sessionGameID
        }
        return runningID
    }

    var runningGame: LauncherGame? {
        game(runningGameID)
    }

    /// Games of the library after the category or tag filter.
    var libraryGames: [LauncherGame] {
        guard let labelFilter else { return games }
        return games.filter { $0.labels.contains(labelFilter) }
    }

    var installedGames: [LauncherGame] {
        libraryGames.filter(\.isInstalled)
    }

    /// Games Sunlight could install.
    var availableGames: [LauncherGame] {
        libraryGames.filter { !$0.isInstalled }
    }

    /// Games on the shelf for the current filter.
    var shelfGames: [LauncherGame] {
        switch filter {
        case .all: return LauncherPreferences.showsAvailableGames ? libraryGames : libraryGames.filter { $0.isInstalled || isBusy($0) }
        case .installed: return installedGames
        case .available: return availableGames
        }
    }

    /// The pinned games of the shelf: the horizontal row under the selected game.
    var pinnedGames: [LauncherGame] {
        shelfGames.filter(\.isPinned)
    }

    /// The other games of the shelf: the grid below the row.
    var unpinnedGames: [LauncherGame] {
        shelfGames.filter { !$0.isPinned }
    }

    /// Sunlight's categories and tags of the games, most used first.
    var labels: [String] {
        var counts: [String: Int] = [:]
        for game in games {
            for label in Set(game.labels) {
                counts[label, default: 0] += 1
            }
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map(\.key)
    }

    var detailGame: LauncherGame? {
        if case .detail(let id) = screen {
            return game(id)
        }
        return nil
    }

    func isRunning(_ game: LauncherGame) -> Bool {
        game.id == runningGameID
    }

    // MARK: Install state

    func download(for game: LauncherGame) -> SunlightDownload? {
        game.sunlightKey.flatMap { companion.downloads[$0] }
    }

    /// The install state, with the live downloads over the library's.
    func installState(of game: LauncherGame) -> SunlightInstallState {
        guard let remote = game.remote else { return .installed }
        return download(for: game)?.installState ?? remote.installState
    }

    func isBusy(_ game: LauncherGame) -> Bool {
        installState(of: game).isBusy
    }

    func can(_ capability: String, _ game: LauncherGame) -> Bool {
        guard let key = game.sunlightKey, companion.isConnected else { return false }
        return companion.can(capability, key)
    }

    /// Why Update is greyed for a game that needs an update: its provider can't update it through Sunlight,
    /// so its store updates it on the PC. Nil when Sunlight can update it, or when no update is needed.
    func updateUnavailableReason(_ game: LauncherGame) -> String? {
        guard installState(of: game) == .updateRequired, !can("update", game), let provider = game.sunlightKey?.provider else {
            return nil
        }
        if provider == "steam" {
            return String(localized: "Steam updates it on the PC: start the update from Steam there.")
        }
        if let name = companion.providers[provider]?.name, !name.isEmpty {
            return String(localized: "\(name) updates it on the PC.")
        }
        return String(localized: "Its store updates it on the PC.")
    }

    /// Whether Play can start the game: a Sunshine app, or an installed Sunlight game it can launch.
    func canPlay(_ game: LauncherGame) -> Bool {
        if game.app != nil {
            return game.isInstalled || game.remote == nil
        }
        return game.isInstalled && sunlightApp != nil && can("launch", game)
    }

    // MARK: Navigation

    func select(_ game: LauncherGame) {
        heroMenuOpen = false
        selectedID = game.id
    }

    func openDetail(_ game: LauncherGame) {
        closePanels()
        selectedID = game.id
        if let key = game.sunlightKey {
            companion.loadDetails(key)
        }
        withAnimation(.easeOut(duration: 0.25)) {
            screen = .detail(game.id)
        }
    }

    func backToLibrary() {
        closePanels()
        lightbox = nil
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

    /// Moves the selection along the pinned row with the arrow keys, or the whole shelf when nothing is pinned.
    func moveSelection(by offset: Int) {
        let pinned = pinnedGames
        let list = pinned.isEmpty ? shelfGames : pinned
        guard !list.isEmpty else { return }
        // From a game of the grid, the row starts at its first game.
        let next = list.firstIndex { $0.id == selectedID }.map { min(max($0 + offset, 0), list.count - 1) } ?? 0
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
        if lightbox != nil {
            lightbox = nil
            return true
        }
        if heroMenuOpen || popover != nil {
            closePanels()
            return true
        }
        if pairingOpen {
            closePairing()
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

    /// Streams the game. A Sunlight game is queued in Sunlight first, then Sunlight's app is streamed;
    /// a game that isn't installed is installed instead.
    func play(_ game: LauncherGame) {
        closePanels()
        if let app = game.app, game.isInstalled || game.remote == nil {
            onPlay?(app)
            return
        }
        guard game.remote != nil else { return }
        guard game.isInstalled else {
            if !isBusy(game) {
                install(game)
            }
            return
        }
        if isRunning(game), let sunlightApp, runningID == sunlightApp.id {
            // Already running through Sunlight's app: resume the stream.
            onPlay?(sunlightApp)
            return
        }
        if let key = game.sunlightKey {
            launchWithSunlight(key, name: game.name, gameID: game.id)
        }
    }

    /// Queues a game (`gameID`) or a shortcut (no `gameID`) in Sunlight, then streams the app it names.
    func launchWithSunlight(_ key: SunlightGameKey, name: String, gameID: String?) {
        guard sunlightApp != nil else {
            showToast(String(localized: "Add an app named “Sunlight” in Sunshine, running “sunlight launch”, to start Sunlight's games."))
            return
        }
        Task {
            do {
                let appName = try await companion.launch(key, timeout: LauncherPreferences.launchTimeout)
                await MainActor.run {
                    let app = self.hostApps.first { ($0.name ?? "").caseInsensitiveCompare(appName) == .orderedSame } ?? self.sunlightApp
                    guard let app else { return }
                    // Sunlight's app already runs something else: it's quit, and started again for this one.
                    let isRunning = gameID.map { self.runningGameID == $0 } ?? (self.companion.activeSession(for: key) != nil)
                    let restart = self.runningID != nil && self.runningID == app.id && !isRunning
                    self.sunlightStreamGameID = gameID
                    self.sunlightStreamShortcut = gameID == nil ? key : nil
                    self.onPlaySunlight?(app, restart)
                }
            } catch {
                await MainActor.run {
                    self.present(HostFailure.classify(error, action: .launch(name), host: self.hostLabel), retry: {
                        self.launchWithSunlight(key, name: name, gameID: gameID)
                    })
                }
            }
        }
    }

    /// Stops the game: Sunlight's app is quit through Sunshine, or Sunlight stops a game started elsewhere.
    func quit(_ game: LauncherGame) {
        closePanels()
        if let sunlightApp, runningID == sunlightApp.id, isRunning(game), game.app == nil {
            onQuit?(sunlightApp)
        } else if let key = game.sunlightKey, companion.activeSession(for: key) != nil, can("stop", game) {
            perform(.stop(game.name)) {
                try await self.companion.stop(key)
            } done: {
                self.showToast(String(localized: "\(game.name) was closed on \(self.hostLabel)"))
            }
        } else if let app = game.app {
            onQuit?(app)
        }
    }

    func install(_ game: LauncherGame) {
        guard let key = game.sunlightKey else { return }
        closePanels()
        let library = hostID.flatMap { LauncherPreferences.installLibrary(hostID: $0) }
        // A folder of the game's store, still listed by Sunlight.
        let chosenLibrary = can("install_library", game) && companion.libraries.contains { $0.path == library && $0.provider == key.provider } ? library : nil
        perform(.install(game.name)) {
            try await self.companion.install(key, library: chosenLibrary)
        } done: {
            self.showToast(String(localized: "Installing \(game.name) on \(self.hostLabel)"))
        }
    }

    func cancelInstall(_ game: LauncherGame) {
        guard let key = game.sunlightKey else { return }
        Task {
            do {
                try await companion.cancelInstall(key)
            } catch {
                await MainActor.run {
                    if (error as? SunlightError)?.code == "busy" {
                        // Steam can only cancel the update of an installed game by uninstalling it.
                        self.showToast(String(localized: "Cancelling this update would uninstall \(game.name). Pause or cancel it on the PC."))
                    } else {
                        self.present(HostFailure.classify(error, action: .cancelInstall(game.name), host: self.hostLabel), retry: {
                            self.cancelInstall(game)
                        })
                    }
                }
            }
        }
    }

    /// The launch panel's Cancel: closes the stream, and drops the game queued in Sunlight.
    func cancelLaunch() {
        if let id = launch?.gameID, let key = game(id)?.sunlightKey, id == sunlightStreamGameID {
            companion.cancelLaunch(key)
        }
        onCancelLaunch?()
    }

    func pauseOrResume(_ game: LauncherGame) {
        guard let key = game.sunlightKey else { return }
        let paused = installState(of: game) == .paused
        perform(paused ? .resumeDownload(game.name) : .pauseDownload(game.name)) {
            if paused {
                try await self.companion.resume(key)
            } else {
                try await self.companion.pause(key)
            }
        }
    }

    func update(_ game: LauncherGame) {
        guard let key = game.sunlightKey else { return }
        perform(.update(game.name)) {
            try await self.companion.update(key)
        } done: {
            self.showToast(String(localized: "Updating \(game.name) on \(self.hostLabel)"))
        }
    }

    /// Asks first: the game's files are deleted on the host.
    func uninstall(_ game: LauncherGame) {
        guard let key = game.sunlightKey else { return }
        closePanels()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Uninstall \(game.name) from \(hostLabel)?")
        alert.informativeText = String(localized: "Its files are deleted from the PC. The store may ask for a confirmation on the PC.")
        alert.addButton(withTitle: String(localized: "Uninstall"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        perform(.uninstall(game.name)) {
            try await self.companion.uninstall(key)
        } done: {
            self.showToast(String(localized: "Uninstalling \(game.name) from \(self.hostLabel)"))
        }
    }

    /// Performs a Sunlight action of the user; a failure shows an alert with Sunlight's message, and Try Again.
    private func perform(_ hostAction: HostAction, _ action: @escaping () async throws -> Void, done: (() -> Void)? = nil) {
        Task {
            do {
                try await action()
                await MainActor.run { done?() }
            } catch {
                await MainActor.run {
                    self.present(HostFailure.classify(error, action: hostAction, host: self.hostLabel), retry: {
                        self.perform(hostAction, action, done: done)
                    })
                }
            }
        }
    }

    /// Pins a Sunshine app on this Mac; a Sunlight game becomes a favorite on the PC when Sunlight keeps them.
    func togglePin(_ game: LauncherGame) {
        if let app = game.app {
            onTogglePin?(app)
        } else if let key = game.sunlightKey, companion.has("marks") {
            perform(.change(game.name)) {
                try await self.companion.setMark(favorite: !game.isPinned, key)
            }
        } else {
            SunlightGameFlags.setPinned(!game.isPinned, game.activityKey)
            rebuild()
        }
    }

    func toggleHidden(_ game: LauncherGame) {
        if let app = game.app {
            onToggleHidden?(app)
            return
        }
        if let key = game.sunlightKey, companion.has("marks") {
            perform(.change(game.name)) {
                try await self.companion.setMark(hidden: !game.isHidden, key)
            }
        } else {
            SunlightGameFlags.setHidden(!game.isHidden, game.activityKey)
            rebuild()
        }
        if !game.isHidden && !showsHiddenGames {
            showToast(String(localized: "\(game.name) is hidden. Show hidden games in the launcher's Settings › Library."))
        }
    }

    func customize(_ game: LauncherGame) {
        closePanels()
        customizing = CustomizeTarget(title: game.title)
    }

    func refreshArtwork(_ game: LauncherGame) {
        closePanels()
        let title = game.title
        if game.remote?.artwork?.isEmpty == false {
            artwork.reload(game)
            if let key = game.sunlightKey {
                companion.refreshGame(key)
            }
        }
        if usesSteamGridDB {
            Task {
                await SteamGridDBService.shared.refresh(title)
            }
        }
        showToast(String(localized: "Reloading the artwork of \(game.name)"))
    }

    // MARK: Sunlight pairing

    func openPairing() {
        closePanels()
        settingsOpen = false
        pairingOpen = true
        if !companion.pairing.isActive {
            companion.startPairing()
        }
    }

    func closePairing() {
        if companion.pairing.isActive {
            companion.cancelPairing()
        }
        companion.dismissPairing()
        pairingOpen = false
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
