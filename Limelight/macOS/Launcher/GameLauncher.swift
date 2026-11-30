//
//  GameLauncher.swift
//  Moonlight for macOS
//
//  The launcher: the library of the current host's games, with the games of its Sunlight companion,
//  a game's page, and the panels over them. AppsViewController drives it through GameLauncherPanel.
//

import AppKit
import Combine
import SwiftUI

// MARK: - Panel (Objective-C bridge)

@objc(GameLauncherPanel)
final class GameLauncherPanel: NSObject {
    let model = GameLauncherModel()
    @objc let view: NSView

    @objc var onPlay: ((TemporaryApp) -> Void)? {
        get { model.onPlay }
        set { model.onPlay = newValue }
    }

    /// Streams Sunlight's app for the game just queued; true when the app must be restarted for it.
    @objc var onPlaySunlight: ((TemporaryApp, Bool) -> Void)? {
        get { model.onPlaySunlight }
        set { model.onPlaySunlight = newValue }
    }

    @objc var onQuit: ((TemporaryApp) -> Void)? {
        get { model.onQuit }
        set { model.onQuit = newValue }
    }

    @objc var onTogglePin: ((TemporaryApp) -> Void)? {
        get { model.onTogglePin }
        set { model.onTogglePin = newValue }
    }

    @objc var onToggleHidden: ((TemporaryApp) -> Void)? {
        get { model.onToggleHidden }
        set { model.onToggleHidden = newValue }
    }

    @objc var onSelectHost: ((TemporaryHost) -> Void)? {
        get { model.onSelectHost }
        set { model.onSelectHost = newValue }
    }

    @objc var onWakeHost: ((TemporaryHost) -> Void)? {
        get { model.onWakeHost }
        set { model.onWakeHost = newValue }
    }

    @objc var onRemoveHost: ((TemporaryHost) -> Void)? {
        get { model.onRemoveHost }
        set { model.onRemoveHost = newValue }
    }

    @objc var onAddHost: (() -> Void)? {
        get { model.onAddHost }
        set { model.onAddHost = newValue }
    }

    /// Fetches the host's games again: from the machines panel, or every few minutes.
    @objc var onRefresh: (() -> Void)? {
        get { model.onRefresh }
        set { model.onRefresh = newValue }
    }

    @objc var onShowHiddenGames: ((Bool) -> Void)? {
        get { model.onShowHiddenGames }
        set { model.onShowHiddenGames = newValue }
    }

    @objc var onStreamSettings: (() -> Void)? {
        get { model.onStreamSettings }
        set { model.onStreamSettings = newValue }
    }

    @objc var onCancelLaunch: (() -> Void)? {
        get { model.onCancelLaunch }
        set { model.onCancelLaunch = newValue }
    }

    /// After the panels over the launcher closed, so the keyboard focus can go back to the launcher.
    @objc var onPanelClosed: (() -> Void)?

    /// A game of the Sunlight companion ended (from here, another device or the PC).
    @objc var onSunlightGameEnded: (() -> Void)?

    private var observers: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []
    private var keyMonitor: Any?
    private var refreshTimer: Timer?

    override init() {
        SteamGridDBKey.preload()
        let hostingView = NSHostingView(rootView: GameLauncherView(model: model))
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        view = hostingView
        super.init()
        model.alertWindow = { [weak hostingView] in hostingView?.window }

        observers.append(NotificationCenter.default.addObserver(forName: .steamGridDBArtworkDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.model.artwork.reload()
            // A custom name changes the order.
            self?.model.resort()
        })
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRefresh()
        })
        // Back in the foreground: the companions may have come up meanwhile (rate limited by the prober).
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            SunlightProber.shared.probeAll(trigger: .foreground)
        })

        Publishers.CombineLatest3(model.$popover, model.$settingsOpen, model.$customizing.map { $0 != nil })
            .dropFirst()
            .sink { [weak self] popover, settingsOpen, customizing in
                guard popover == nil, !settingsOpen, !customizing else { return }
                DispatchQueue.main.async {
                    self?.onPanelClosed?()
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(model.$pairingOpen, model.$launch.map { $0 != nil })
            .dropFirst()
            .sink { [weak self] pairingOpen, launching in
                guard !pairingOpen, !launching else { return }
                DispatchQueue.main.async {
                    self?.onPanelClosed?()
                }
            }
            .store(in: &cancellables)

        model.companion.onNotice = { [weak self] notice in
            self?.show(notice)
        }

        // A Sunlight game that ends also ends Sunlight's app in Sunshine, which the launcher otherwise reads
        // again only when its window becomes key: after a stream, that's before the app exits.
        model.companion.$sessions
            .map { Set($0.filter { $0.value.isActive }.keys) }
            .removeDuplicates()
            .scan((Set<String>(), Set<String>())) { ($0.1, $1) }
            .filter { !$0.0.subtracting($0.1).isEmpty }
            .sink { [weak self] _ in self?.onSunlightGameEnded?() }
            .store(in: &cancellables)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event) ?? event
        }
        scheduleRefresh()
        Self.active = self
    }

    /// The launcher showing, which opens Settings… (⌘,).
    private static weak var active: GameLauncherPanel?

    /// Opens the Settings panel over the launcher. Returns false without a launcher, when no host is shown.
    @objc static func openSettings() -> Bool {
        guard let panel = active, let window = panel.view.window else {
            return false
        }
        window.makeKeyAndOrderFront(nil)
        panel.model.popover = nil
        panel.model.settingsOpen = true
        return true
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        refreshTimer?.invalidate()
    }

    /// Stops the timers and the keyboard handling, before the launcher is replaced by another host's.
    @objc func tearDown() {
        if Self.active === self {
            Self.active = nil
        }
        refreshTimer?.invalidate()
        refreshTimer = nil
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        model.companion.stop()
    }

    // MARK: Keyboard

    /// Arrows move along the shelf, Escape closes panels. Return goes through the Open menu item.
    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard let window = view.window, event.window === window, window.attachedSheet == nil,
              !(window.firstResponder is NSText), model.customizing == nil else {
            return event
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // ⌘F, whatever has the focus: the Find menu item goes up the responder chain and can miss the launcher.
        if modifiers == .command, event.charactersIgnoringModifiers == "f" {
            if model.launch == nil {
                focusSearch()
            }
            return nil
        }
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
            return event
        }
        let browsing = !model.settingsOpen && !model.pairingOpen && model.launch == nil && model.lightbox == nil && model.status == nil
            && model.screen == .library && model.runningGame == nil
        switch event.keyCode {
        case 123 where browsing:
            model.moveSelection(by: -1)
            return nil
        case 124 where browsing:
            model.moveSelection(by: 1)
            return nil
        case 53:
            return model.cancel() ? nil : event
        case 36, 76 where canPerformDefaultAction:
            performDefaultAction()
            return nil
        default:
            return event
        }
    }

    /// Whether Return plays the selected game: not while typing or with a panel open.
    @objc var canPerformDefaultAction: Bool {
        guard let window = view.window, !(window.firstResponder is NSText) else {
            return false
        }
        return !model.settingsOpen && !model.pairingOpen && model.popover == nil && model.launch == nil && model.lightbox == nil && model.status == nil
            && model.customizing == nil && (model.detailGame ?? model.selectedGame) != nil
    }

    @objc func performDefaultAction() {
        if canPerformDefaultAction {
            model.performDefaultAction()
        }
    }

    // MARK: Refreshing

    private var refreshMinutes = -1

    private func scheduleRefresh() {
        let minutes = LauncherPreferences.refreshMinutes
        guard minutes != refreshMinutes else { return }
        refreshMinutes = minutes
        refreshTimer?.invalidate()
        refreshTimer = nil
        guard minutes > 0 else { return }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(minutes * 60), repeats: true) { [weak self] _ in
            guard let self, self.model.launch == nil, self.model.hostOnline else { return }
            self.onRefresh?()
        }
    }

    // MARK: Content

    @objc func setGames(_ apps: [TemporaryApp]) {
        model.setGames(apps)
    }

    @objc func setRunningApp(_ app: TemporaryApp?) {
        let id = app?.id
        if model.runningID != id {
            withAnimation(.easeOut(duration: 0.3)) {
                model.runningID = id
            }
        }
        if app == nil || app !== model.sunlightApp {
            model.sunlightStreamGameID = nil
            model.sunlightStreamShortcut = nil
        }
    }

    @objc func setHostCover(_ image: NSImage?, forApp app: TemporaryApp) {
        guard let id = app.id else { return }
        model.artwork.setHostCover(image, for: id)
    }

    @objc func gameListDidLoad() {
        model.syncDate = Date()
    }

    /// The game list was fetched again by hand: Sunlight rescans its library too.
    @objc func refreshCompanion() {
        if model.companion.isConnected {
            model.companion.refreshLibrary(rescan: true)
        } else if model.companion.isPaired {
            model.companion.connect()
        }
    }

    /// The current host, and every host for the machines panel.
    @objc func setHost(_ host: TemporaryHost?, hosts: [TemporaryHost]) {
        model.hostName = host?.name
        let isNewHost = model.hostID != host?.uuid
        if isNewHost {
            model.hostID = host?.uuid
        }
        // Every paired host's companion is looked for on its addresses, without waiting for Bonjour.
        SunlightProber.shared.update(hosts.map(Self.probeTarget))
        model.companion.setHost(host.map { host in
            SunlightHostRef(uuid: host.uuid, name: host.name, addresses: Self.addresses(of: host),
                            sunshineFingerprint: Self.sunshineFingerprint(of: host))
        })
        if isNewHost {
            // The new host's companion picks the library's source, after a short wait if it's connecting.
            model.hostDidChange()
        }
        model.hostAddress = host.map { LauncherHost(host: $0, isCurrent: true) }?.address
        model.hostOnline = host?.state == .online
        model.showsHiddenGames = host?.showHiddenApps ?? false
        let entries = hosts.map { LauncherHost(host: $0, isCurrent: $0 === host) }
        if entries != model.hosts {
            model.hosts = entries
        }
    }

    /// Every address Moonlight knows for the host: active, the one typed or found, local, external and IPv6.
    private static func addresses(of host: TemporaryHost) -> [String] {
        [host.activeAddress, host.address, host.localAddress, host.externalAddress, host.ipv6Address].compactMap { $0 }
    }

    /// Moonlight pins Sunshine's certificate as DER once paired; nil for a host that isn't.
    private static func sunshineFingerprint(of host: TemporaryHost) -> String? {
        host.pairState == .paired ? host.serverCert.map { SunlightSunshinePairing.fingerprint(ofDER: $0) } : nil
    }

    private static func probeTarget(_ host: TemporaryHost) -> SunlightProbeTarget {
        let record = SunlightStore.shared.record(forHost: host.uuid)
        return SunlightProbeTarget(uuid: host.uuid, addresses: addresses(of: host), sunshineFingerprint: sunshineFingerprint(of: host),
                                   manual: record?.isManual == true ? record?.endpoint : nil, saved: record?.endpoint,
                                   isOffline: host.state == .offline)
    }

    /// Shows a message instead of the library. An empty symbol shows a spinner.
    @objc func showStatus(symbol: String, title: String, message: String?,
                          primaryTitle: String?, primary: (() -> Void)?,
                          secondaryTitle: String?, secondary: (() -> Void)?) {
        var actions: [LauncherStatus.Action] = []
        if let primaryTitle, let primary {
            actions.append(.init(title: primaryTitle, isPrimary: true, perform: primary))
        }
        if let secondaryTitle, let secondary {
            actions.append(.init(title: secondaryTitle, isPrimary: false, perform: secondary))
        }
        let status = LauncherStatus(symbol: symbol, title: title, message: message, actions: actions)
        if model.hostStatus != status {
            model.hostStatus = status
        }
    }

    @objc func clearStatus() {
        if model.hostStatus != nil {
            model.hostStatus = nil
        }
    }

    /// The desktop and Steam Big Picture apps, shown as top bar buttons instead of games (unless Sunlight
    /// offers its own shortcuts), and Sunlight's generic app, which starts the game queued in Sunlight.
    @objc func setSystemApps(desktop: TemporaryApp?, bigPicture: TemporaryApp?, sunlight: TemporaryApp?) {
        model.desktopApp = desktop
        model.bigPictureApp = bigPicture
        if model.sunlightApp !== sunlight {
            model.sunlightApp = sunlight
            model.rebuild()
        }
    }

    /// Opens the Customize sheet for a game.
    @objc func customize(_ app: TemporaryApp) {
        guard let name = app.name else { return }
        model.customizing = CustomizeTarget(title: GameTitle(name))
    }

    /// The name of the game running on the host, which may have been started by Sunlight's app.
    @objc func runningGameName(for app: TemporaryApp) -> String {
        if app === model.sunlightApp, let game = model.runningGame {
            return game.name
        }
        if app === model.sunlightApp, let name = model.sunlightShortcutName {
            return name
        }
        return Self.displayName(for: app)
    }

    /// The name of the game about to start, which may be the game queued in Sunlight.
    @objc func launchingGameName(for app: TemporaryApp) -> String {
        if app === model.sunlightApp, let game = model.game(model.sunlightStreamGameID) {
            return game.name
        }
        if app === model.sunlightApp, model.sunlightStreamShortcut != nil, let name = model.sunlightShortcutName {
            return name
        }
        return Self.displayName(for: app)
    }

    /// The game's custom name, or the host's.
    @objc static func displayName(for app: TemporaryApp) -> String {
        GameCustomizationStore.displayName(for: app) ?? app.name ?? ""
    }

    /// Edit › Find.
    @objc func focusSearch() {
        guard model.hostName != nil, !model.settingsOpen else { return }
        model.openSearch()
    }

    @objc func showToast(_ message: String) {
        model.showToast(message)
    }

    // MARK: Launching

    /// The game a stream of the app is for: Sunlight's app streams the game queued in Sunlight.
    private func gameID(for app: TemporaryApp) -> String? {
        if app === model.sunlightApp {
            return model.sunlightStreamGameID ?? model.runningGameID
        }
        return app.id
    }

    @objc func launchDidStart(for app: TemporaryApp) {
        lastLaunch = launchContext(for: app)
        guard let id = gameID(for: app), model.game(id) != nil else { return }
        model.closePanels()
        withAnimation(.easeOut(duration: 0.2)) {
            model.launch = LaunchProgress(gameID: id, started: Date(), step: .connecting)
        }
    }

    /// A connection stage started, such as "RTSP handshake" or "video stream establishment".
    @objc func launchDidReachStage(_ name: String) {
        guard var launch = model.launch else { return }
        let lowercased = name.lowercased()
        let step: LaunchProgress.Step = lowercased.contains("establishment") || lowercased.contains("input stream") ? .waitingForVideo : .starting
        if step > launch.step {
            launch.step = step
            model.launch = launch
        }
    }

    @objc func launchDidConnect() {
        guard let launch = model.launch else { return }
        let name = model.game(launch.gameID)?.name
        withAnimation(.easeOut(duration: 0.25)) {
            model.launch = nil
        }
        if let name {
            model.showToast(String(localized: "\(name) is running on \(model.hostLabel)"))
        }
    }

    /// The loading screen of a stream window, which shows the stream once its game is on screen. Sunlight's games
    /// (and Big Picture) wait for Sunlight to say so; Sunshine's apps and the desktop show with their first frame.
    @objc func loadingScreen(for app: TemporaryApp) -> StreamLoadingScreen {
        let companion = model.companion
        var key: SunlightGameKey?
        var game: LauncherGame?
        if app === model.sunlightApp {
            if let shortcut = model.sunlightStreamShortcut {
                key = shortcut
            } else if let found = model.game(gameID(for: app)) {
                game = found
                key = found.sunlightKey
            }
        } else if let id = app.id {
            game = model.game(id)
        }
        let hasGameReady = companion.isConnected && companion.has(StreamReadiness.gameReadyFeature)
        let resume = StreamReadiness.isResume(key.flatMap(companion.activeSession(for:)), serverHasGameReady: hasGameReady)
        // Without the companion nothing would tell when the game is on screen: the fallback's delays apply.
        let mode = StreamReadiness.mode(sunlightGame: key != nil, desktop: key == LauncherSystemButton.desktop.shortcutKey,
                                        resume: resume, serverHasGameReady: hasGameReady)
        let screen = StreamLoadingScreen(mode: mode, key: key, companion: companion, game: game,
                                         artwork: model.artwork, gameName: launchingGameName(for: app),
                                         hostLabel: model.hostLabel, hostAddress: model.hostAddress)
        screen.onGameFailed = { [weak self] failure in
            // After the window's close, which ends the launch.
            DispatchQueue.main.async {
                self?.gameDidNotStart(failure, app: app)
            }
        }
        screen.onCancel = { [weak self] in
            if let key {
                companion.cancelLaunch(key)
            }
            self?.onCancelLaunch?()
        }
        return screen
    }

    @objc func launchDidEnd() {
        if model.launch != nil {
            withAnimation(.easeOut(duration: 0.2)) {
                model.launch = nil
            }
        }
    }

    // MARK: Helpers for AppsViewController

    /// The host's desktop app, shown as a top bar button instead of a game. Prefers the one named "Desktop".
    @objc static func desktopApp(in apps: [TemporaryApp]) -> TemporaryApp? {
        let names = apps.map { ($0, SteamGridDBService.normalize($0.name ?? "")) }
        return names.first { $0.1 == "desktop" }?.0 ?? names.first { $0.1.hasSuffix("desktop") }?.0
    }

    /// The host's Steam Big Picture app, shown as a top bar button instead of a game.
    @objc static func bigPictureApp(in apps: [TemporaryApp]) -> TemporaryApp? {
        apps.first { SteamGridDBService.normalize($0.name ?? "").contains("big picture") }
    }

    /// Sunlight's generic app (`sunlight launch`), named "Sunlight" by default.
    @objc static func sunlightApp(in apps: [TemporaryApp]) -> TemporaryApp? {
        apps.first { SteamGridDBService.normalize($0.name ?? "") == "sunlight" }
    }

    /// Where the play time of a stream is counted: the Sunlight game it's for, or the app.
    private func activityKey(for app: TemporaryApp) -> String {
        if app === model.sunlightApp, let game = model.game(gameID(for: app)) {
            return game.activityKey
        }
        if app === model.sunlightApp, let shortcut = model.sunlightStreamShortcut, let hostID = model.hostID {
            return SunlightGameFlags.key(hostID: hostID, game: shortcut)
        }
        return GameActivityStore.key(for: app)
    }

    private var streamActivityKey: String?
    /// The launch in progress, to say which failed and start it again.
    var lastLaunch: LaunchContext?

    @objc func streamDidStart(for app: TemporaryApp) {
        let key = activityKey(for: app)
        streamActivityKey = key
        GameActivityStore.shared.streamDidStart(forKey: key)
        model.isStreaming = true
    }

    @objc func streamDidEnd(for app: TemporaryApp) {
        GameActivityStore.shared.streamDidEnd(forKey: streamActivityKey ?? activityKey(for: app))
        streamActivityKey = nil
        model.isStreaming = false
        if app === model.sunlightApp {
            model.rebuild()
        }
    }

    // MARK: Sunlight notices

    private func show(_ notice: SunlightNotice) {
        let host = model.hostLabel
        let message: String
        var notification: (title: String, body: String)?
        switch notice {
        case .installFinished(let name):
            message = String(localized: "\(name) is installed on \(host)")
            if LauncherNotifications.notifiesInstallFinished {
                notification = (String(localized: "Installation Finished"), message)
            }
        case .needsAttention(let name, let state, let hint):
            message = SunlightFormat.attentionTitle(name: name, state: state)
            if LauncherNotifications.notifiesInstallFinished {
                notification = (String(localized: "Confirm on the PC"), hint ?? SunlightFormat.attentionDetail(name: name, state: state, host: host))
            }
        case .installExpired(let name):
            message = String(localized: "The installation of \(name) didn't start on \(host)")
        case .installCancelled(let name):
            message = String(localized: "The installation of \(name) was cancelled")
        case .uninstallFinished(let name):
            message = String(localized: "\(name) was uninstalled from \(host)")
        case .gameStarted(let name):
            // Not for the game this Mac just started.
            if model.launch != nil || model.game(model.sunlightStreamGameID)?.name == name {
                return
            }
            message = String(localized: "\(name) started on \(host)")
            if LauncherNotifications.notifiesGameStarted {
                notification = (String(localized: "Game Started"), message)
            }
        case .unpaired(let reason):
            message = reason
        case .promptCreated(let prompt):
            // The sheet shows it (the sheet window then takes the key): a notification only when the app isn't in front.
            if !NSApp.isActive {
                LauncherNotifications.post(title: String(localized: "Sunlight Asks"), body: prompt.title)
            }
            return
        case .promptClosed(let note):
            switch note {
            case .answeredElsewhere(let title):
                message = String(localized: "Answered on another device: \(title)")
            case .cancelledElsewhere(let title):
                message = String(localized: "Cancelled on another device: \(title)")
            case .expired(let title):
                message = String(localized: "No answer in time: \(title)")
            case .closed(let title):
                message = String(localized: "This question was closed: \(title)")
            }
        }
        model.showToast(message)
        if let notification, !(NSApp.isActive && view.window?.isKeyWindow == true) {
            LauncherNotifications.post(title: notification.title, body: notification.body)
        }
    }

    /// Whether the user chose to quit the running game without being asked, before starting another.
    @objc static var quitsRunningGameWithoutAsking: Bool {
        UserDefaults.standard.bool(forKey: LauncherPreferences.quitRunningGameKey)
    }
}

// MARK: - Root view

private struct SearchButtonAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>?

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

extension View {
    /// Marks the top bar's search button, so the search panel opens under it.
    func searchButtonAnchor() -> some View {
        anchorPreference(key: SearchButtonAnchorKey.self, value: .bounds) { $0 }
    }
}

struct GameLauncherView: View {
    @ObservedObject var model: GameLauncherModel

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size

            ZStack(alignment: .topLeading) {
                LauncherPalette.background

                screen(size: size)
                    .frame(width: size.width, height: size.height)

                LauncherTopBar(model: model, width: size.width)
                    .frame(width: size.width)

                if model.status == nil, !model.settingsOpen, !model.pairingOpen, model.launch == nil {
                    VStack(spacing: 10) {
                        HostHealthBanner(model: model, health: model.companion.sunshine)
                        SunlightAttentionBanner(model: model, downloads: model.companion.downloads, prompts: model.companion.prompts)
                    }
                    .padding(.top, LauncherTopBar.height + 10)
                    .frame(width: size.width, alignment: .top)
                }

                if model.popover != nil {
                    // Clicking outside a panel closes it.
                    Color.black.opacity(0.001)
                        .onTapGesture { model.closePanels() }
                }

                if model.popover == .machines {
                    MachinesPanel(model: model)
                        .padding(.leading, 82)
                        .padding(.top, LauncherTopBar.height + 4)
                        .transition(.opacity.combined(with: .offset(y: -6)))
                }

                if model.settingsOpen {
                    LauncherSettingsPanel(model: model, size: size)
                        .frame(width: size.width, height: size.height)
                        .transition(.opacity)
                }

                if model.pairingOpen {
                    SunlightPairingPanel(model: model, companion: model.companion)
                        .frame(width: size.width, height: size.height)
                        .transition(.opacity)
                }

                if let launch = model.launch {
                    LaunchOverlay(model: model, artwork: model.artwork, launch: launch, size: size)
                        .frame(width: size.width, height: size.height)
                        .transition(.opacity)
                }

                if let toast = model.toast {
                    ToastView(text: toast)
                        .frame(width: size.width, height: size.height - 28, alignment: .bottom)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .offset(y: 10)))
                }
            }
            .modifier(SunlightPromptPresenter(prompts: model.companion.prompts, hostLabel: model.hostLabel))
            .overlayPreferenceValue(SearchButtonAnchorKey.self) { anchor in
                GeometryReader { proxy in
                    if model.popover == .search, let anchor {
                        let button = proxy[anchor]
                        SearchPanel(model: model, artwork: model.artwork)
                            .padding(.trailing, max(12, proxy.size.width - button.maxX))
                            .padding(.top, button.maxY + 10)
                            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topTrailing)
                            .transition(.opacity.combined(with: .offset(y: -6)))
                    }
                }
            }
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.18), value: model.popover)
        .animation(.easeOut(duration: 0.2), value: model.settingsOpen)
        .animation(.easeOut(duration: 0.2), value: model.pairingOpen)
        .animation(.easeOut(duration: 0.3), value: model.runningID)
        .sheet(item: $model.customizing) { target in
            GameCustomizationView(target: target) {
                model.customizing = nil
            }
        }
    }

    @ViewBuilder
    private func screen(size: CGSize) -> some View {
        if let status = model.status {
            ZStack {
                LauncherPalette.placeholder.opacity(0.55)
                LinearGradient(colors: [.clear, LauncherPalette.background], startPoint: .top, endPoint: .bottom)
                LauncherStatusView(status: status)
                    .frame(maxWidth: min(size.width - 80, 520))
                    .padding(.top, LauncherTopBar.height)
            }
            .transition(.opacity)
        } else if let game = model.detailGame {
            GameDetailScreen(model: model, artwork: model.artwork, companion: model.companion, game: game, size: size)
                .id(game.id)
                .transition(.opacity)
        } else if let running = model.runningGame {
            LibraryPlayingScreen(model: model, artwork: model.artwork, running: running, size: size)
                .transition(.opacity)
        } else if model.filter == .available {
            ScrollView(.vertical) {
                AvailableSection(model: model, artwork: model.artwork, width: size.width - 80)
                    .padding(.top, 80)
                    .padding(.horizontal, 40)
                    .padding(.bottom, 40)
            }
        } else {
            LibraryHeroScreen(model: model, artwork: model.artwork, size: size)
                .transition(.opacity)
        }
    }
}
