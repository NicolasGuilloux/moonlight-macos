//
//  GameLauncher.swift
//  Moonlight for macOS
//
//  The launcher shown above the apps shelf: the focused game's SteamGridDB hero, logo and details,
//  with buttons to play, resume or quit it. AppsViewController drives it through GameLauncherPanel.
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

    /// Decodes an image file cropped to fill `size`, like the host's box art in the shelf.
    static func aspectFill(_ file: URL, size: CGSize) -> NSImage? {
        let width = Int(size.width), height = Int(size.height)
        guard width > 0, height > 0,
              let source = load(file, maxPixels: max(width, height) * 2)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        let scale = max(size.width / CGFloat(source.width), size.height / CGFloat(source.height))
        let drawSize = CGSize(width: CGFloat(source.width) * scale, height: CGFloat(source.height) * scale)
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: (size.width - drawSize.width) / 2, y: (size.height - drawSize.height) / 2,
                                        width: drawSize.width, height: drawSize.height))
        guard let output = context.makeImage() else {
            return nil
        }
        return NSImage(cgImage: output, size: size)
    }
}

// MARK: - Model

final class GameLauncherModel: ObservableObject {
    struct Focus: Equatable {
        let app: TemporaryApp
        let title: GameTitle
        var isRunning: Bool
        var isPinned: Bool

        static func == (lhs: Focus, rhs: Focus) -> Bool {
            lhs.app === rhs.app && lhs.isRunning == rhs.isRunning && lhs.isPinned == rhs.isPinned
        }
    }

    @Published private(set) var focus: Focus?
    @Published private(set) var game: SteamGridDBGame?
    @Published private(set) var hero: NSImage?
    @Published private(set) var logo: NSImage?
    @Published private(set) var cover: NSImage?
    @Published private(set) var activity: GameActivity?
    @Published private(set) var isLoadingArtwork = false
    @Published var shelfHeight: CGFloat = 220
    @Published var choosingArtwork = false

    // Header drawn over the artwork, in place of the window toolbar.
    /// Nil before a host is chosen.
    @Published var hostName: String?
    @Published var hostStatus = ""
    @Published var hostOnline = false
    /// Shown instead of a game: no host, loading, offline, not paired or no games.
    @Published var status: LauncherStatus?
    @Published var desktopApp: TemporaryApp?
    @Published var bigPictureApp: TemporaryApp?
    @Published var runningApp: TemporaryApp?
    @Published var searchText = ""
    /// Incremented to move the keyboard focus to the search field.
    @Published var searchFocusRequest = 0

    var onPlay: ((TemporaryApp) -> Void)?
    var onQuit: ((TemporaryApp) -> Void)?
    var onTogglePin: ((TemporaryApp) -> Void)?
    /// Shows the host menu under the host button, whose frame is in the launcher view's coordinates.
    var onHostMenu: ((CGRect) -> Void)?
    var onSettings: (() -> Void)?
    var onSearch: ((String) -> Void)?
    /// Leaves the search field for the shelf.
    var onEndSearch: (() -> Void)?

    private var hostCover: NSImage?
    private var loadTask: Task<Void, Never>?

    var hasKey: Bool {
        SteamGridDBKey.isSet
    }

    func show(_ app: TemporaryApp?, isRunning: Bool, hostCover: NSImage?) {
        guard let app, let name = app.name else {
            loadTask?.cancel()
            focus = nil
            game = nil
            hero = nil
            logo = nil
            cover = nil
            return
        }

        let sameApp = focus?.app === app
        focus = Focus(app: app, title: GameTitle(name), isRunning: isRunning, isPinned: app.pinned)
        activity = GameActivityStore.shared.activity(for: app)

        if sameApp {
            // The host's box art may arrive after the first call.
            if let hostCover, self.hostCover == nil {
                self.hostCover = hostCover
                if cover == nil {
                    cover = hostCover
                }
            }
            return
        }

        self.hostCover = hostCover
        cover = hostCover
        game = nil
        hero = nil
        logo = nil
        loadArtwork()
    }

    /// Reloads the artwork of the focused game, after the key or its match changed.
    func reloadArtwork() {
        game = nil
        hero = nil
        logo = nil
        cover = hostCover
        loadArtwork()
    }

    private func loadArtwork() {
        loadTask?.cancel()
        guard let focus, SteamGridDBKey.isSet, !focus.title.isSystemApp else {
            isLoadingArtwork = false
            return
        }
        let title = focus.title
        isLoadingArtwork = true

        loadTask = Task { [weak self] in
            // Wait a moment, so moving quickly through the shelf doesn't load every game on the way.
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }

            let artwork = await SteamGridDBService.shared.artwork(for: title, kinds: [.hero, .logo, .grid])
            let images = await Task.detached(priority: .userInitiated) { () -> (NSImage?, NSImage?, NSImage?) in
                (artwork?.hero.flatMap { LauncherImages.load($0, maxPixels: 2560) },
                 artwork?.logo.flatMap { LauncherImages.load($0, maxPixels: 1000) },
                 artwork?.grid.flatMap { LauncherImages.load($0, maxPixels: 900) })
            }.value

            await MainActor.run {
                guard let self, !Task.isCancelled, self.focus?.title == title else { return }
                withAnimation(.easeOut(duration: 0.35)) {
                    self.game = artwork?.game
                    self.hero = images.0
                    self.logo = images.1
                    if let grid = images.2 {
                        self.cover = grid
                    }
                    self.isLoadingArtwork = false
                }
            }
        }
    }
}

/// A message shown in place of the focused game, with up to two buttons.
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

// MARK: - Panel (Objective-C bridge)

@objc(GameLauncherPanel)
final class GameLauncherPanel: NSObject {
    let model = GameLauncherModel()
    @objc let view: NSView

    @objc var onPlay: ((TemporaryApp) -> Void)? {
        get { model.onPlay }
        set { model.onPlay = newValue }
    }

    @objc var onQuit: ((TemporaryApp) -> Void)? {
        get { model.onQuit }
        set { model.onQuit = newValue }
    }

    @objc var onTogglePin: ((TemporaryApp) -> Void)? {
        get { model.onTogglePin }
        set { model.onTogglePin = newValue }
    }

    /// Builds the menu shown under the host button.
    @objc var hostMenuProvider: (() -> NSMenu)?

    @objc var onSettings: (() -> Void)? {
        get { model.onSettings }
        set { model.onSettings = newValue }
    }

    @objc var onSearch: ((String) -> Void)? {
        get { model.onSearch }
        set { model.onSearch = newValue }
    }

    @objc var onEndSearch: (() -> Void)? {
        get { model.onEndSearch }
        set { model.onEndSearch = newValue }
    }

    /// Called when shelf covers should reload, after the API key or a game's match changed.
    @objc var onArtworkChanged: (() -> Void)?

    @objc func setHost(name: String?, status: String, online: Bool) {
        model.hostName = name
        model.hostStatus = status
        model.hostOnline = online
    }

    /// Shows a message instead of a game. An empty symbol shows a spinner.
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
        if model.status != status {
            model.status = status
        }
    }

    @objc func clearStatus() {
        if model.status != nil {
            model.status = nil
        }
    }

    /// The desktop and Steam Big Picture apps, shown as header buttons, and the running app.
    @objc func setSystemApps(desktop: TemporaryApp?, bigPicture: TemporaryApp?, running: TemporaryApp?) {
        model.desktopApp = desktop
        model.bigPictureApp = bigPicture
        model.runningApp = running
    }

    @objc func focusSearch() {
        model.searchFocusRequest += 1
    }

    @objc func clearSearch() {
        model.searchText = ""
    }

    @objc var shelfHeight: CGFloat {
        get { model.shelfHeight }
        set { model.shelfHeight = newValue }
    }

    private var observer: NSObjectProtocol?

    override init() {
        let hostingView = NSHostingView(rootView: GameLauncherView(model: model))
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        view = hostingView
        super.init()

        model.onHostMenu = { [weak self, weak hostingView] frame in
            guard let self, let hostingView, let menu = self.hostMenuProvider?() else { return }
            // The hosting view is flipped, like SwiftUI's coordinates.
            menu.popUp(positioning: nil, at: NSPoint(x: frame.minX, y: frame.maxY + 6), in: hostingView)
        }

        observer = NotificationCenter.default.addObserver(forName: .steamGridDBArtworkDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.model.reloadArtwork()
            self?.onArtworkChanged?()
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    @objc func show(_ app: TemporaryApp?, running: Bool, hostCover: NSImage?) {
        model.show(app, isRunning: running, hostCover: hostCover)
    }

    /// The game's SteamGridDB cover cropped to `size`, or nil when there's none. Completes on the main queue.
    @objc static func loadCover(for app: TemporaryApp, size: CGSize, completion: @escaping (NSImage?) -> Void) {
        guard SteamGridDBKey.isSet, let name = app.name else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        let title = GameTitle(name)
        Task {
            let artwork = await SteamGridDBService.shared.artwork(for: title, kinds: [.grid])
            let image = await Task.detached(priority: .utility) {
                artwork?.grid.flatMap { LauncherImages.aspectFill($0, size: size) }
            }.value
            await MainActor.run { completion(image) }
        }
    }

    /// Whether covers come from SteamGridDB, which uses a 2:3 aspect ratio.
    @objc static var usesSteamGridDBCovers: Bool {
        SteamGridDBKey.isSet
    }

    /// The host's desktop app, shown as a toolbar button instead of on the shelf. Prefers the one named "Desktop".
    @objc static func desktopApp(in apps: [TemporaryApp]) -> TemporaryApp? {
        let names = apps.map { ($0, SteamGridDBService.normalize($0.name ?? "")) }
        return names.first { $0.1 == "desktop" }?.0 ?? names.first { $0.1.hasSuffix("desktop") }?.0
    }

    /// The host's Steam Big Picture app, shown as a toolbar button instead of on the shelf.
    @objc static func bigPictureApp(in apps: [TemporaryApp]) -> TemporaryApp? {
        apps.first { SteamGridDBService.normalize($0.name ?? "").contains("big picture") }
    }

    @objc static func streamDidStart(for app: TemporaryApp) {
        GameActivityStore.shared.streamDidStart(for: app)
    }

    @objc static func streamDidEnd(for app: TemporaryApp) {
        GameActivityStore.shared.streamDidEnd(for: app)
    }
}

// MARK: - Views

struct GameLauncherView: View {
    @ObservedObject var model: GameLauncherModel

    /// Height of the header drawn over the artwork, where the window toolbar would be.
    private let toolbarHeight: CGFloat = LauncherHeader.height

    var body: some View {
        GeometryReader { geometry in
            let artHeight = max(geometry.size.height - model.shelfHeight, 0)
            let detailsHeight = artHeight - toolbarHeight

            ZStack(alignment: .topLeading) {
                LauncherBackdrop(model: model, artHeight: artHeight)
                    .frame(width: geometry.size.width, height: geometry.size.height)

                if let status = model.status {
                    LauncherStatusView(status: status)
                        .frame(maxWidth: min(geometry.size.width - 80, 520))
                        .frame(width: geometry.size.width, height: max(artHeight + model.shelfHeight * 0.5, 0))
                        .padding(.top, toolbarHeight / 2)
                        .transition(.opacity)
                } else if let focus = model.focus, detailsHeight > 70 {
                    GameDetailsView(model: model, focus: focus, availableHeight: detailsHeight - 32)
                        .id(ObjectIdentifier(focus.app))
                        .transition(.opacity)
                        .frame(maxWidth: min(geometry.size.width - 80, 720), alignment: .leading)
                        .padding(.horizontal, 40)
                        .frame(height: detailsHeight, alignment: .bottomLeading)
                        .padding(.top, toolbarHeight)
                        .padding(.bottom, 8)
                }
            }
            .animation(.easeOut(duration: 0.25), value: model.focus.map { ObjectIdentifier($0.app) })
            .animation(.easeOut(duration: 0.25), value: model.status?.title)
            .overlay(LauncherHeader(model: model), alignment: .top)
        }
        .coordinateSpace(name: LauncherHeader.coordinateSpace)
        .ignoresSafeArea()
        .sheet(isPresented: $model.choosingArtwork) {
            if let focus = model.focus {
                ArtworkMatchView(title: focus.title, current: model.game) {
                    model.choosingArtwork = false
                }
            }
        }
    }
}

private struct LauncherBackdrop: View {
    @ObservedObject var model: GameLauncherModel
    let artHeight: CGFloat

    private let background = Color(nsColor: .windowBackgroundColor)

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                art
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()

                // Keeps the details readable over any artwork.
                LinearGradient(colors: [.black.opacity(0.75), .black.opacity(0.35), .clear],
                               startPoint: .leading, endPoint: UnitPoint(x: 0.75, y: 0.5))
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .clear, location: 0.45),
                    .init(color: background.opacity(0.7), location: 0.85),
                    .init(color: background, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .frame(height: artHeight)

            background
        }
    }

    @ViewBuilder
    private var art: some View {
        if let hero = model.hero {
            Image(nsImage: hero)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .transition(.opacity)
        } else if let cover = model.cover {
            // Without a hero, a blurred cover gives the game's colors.
            Image(nsImage: cover)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .blur(radius: 50, opaque: true)
                .saturation(1.3)
                .overlay(Color.black.opacity(0.25))
                .transition(.opacity)
        } else {
            LinearGradient(colors: [Color(hex: 0x1E2A44), Color(hex: 0x3A1F4D)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

/// Back button, host name, search and the Desktop, Big Picture and Settings buttons, over the artwork.
private struct LauncherHeader: View {
    static let height: CGFloat = 52
    static let coordinateSpace = "launcher"
    /// Room for the window's close, minimize and zoom buttons.
    private static let windowButtonsWidth: CGFloat = 88

    @ObservedObject var model: GameLauncherModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            HostMenuButton(model: model)

            Spacer(minLength: 16)

            searchField

            if let desktop = model.desktopApp {
                systemAppButton(desktop, title: "Desktop", symbol: "desktopcomputer", runningSymbol: "desktopcomputer")
            }
            if let bigPicture = model.bigPictureApp {
                systemAppButton(bigPicture, title: "Big Picture", symbol: "gamecontroller", runningSymbol: "gamecontroller.fill")
            }

            HeaderButton(symbol: "gearshape", help: "Settings") {
                model.onSettings?()
            }
        }
        .padding(.leading, Self.windowButtonsWidth)
        .padding(.trailing, 14)
        .frame(height: Self.height)
        .background(
            ZStack {
                // Keeps the header readable over bright artwork.
                LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.height * 2.2)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
                WindowDragArea()
            }
        )
        .onChange(of: model.searchFocusRequest) { _ in
            searchFocused = true
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(.white.opacity(0.7))
            TextField("Search Games", text: Binding(
                get: { model.searchText },
                set: { newValue in
                    model.searchText = newValue
                    model.onSearch?(newValue)
                }
            ))
            .textFieldStyle(.plain)
            .foregroundColor(.white)
            .focused($searchFocused)
            .onSubmit {
                searchFocused = false
                model.onEndSearch?()
            }
            .onExitCommand {
                model.searchText = ""
                model.onSearch?("")
                searchFocused = false
                model.onEndSearch?()
            }
            if !model.searchText.isEmpty {
                Button {
                    model.searchText = ""
                    model.onSearch?("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("Clear Search")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(width: 220, height: 30)
        .background(Capsule().fill(Color.black.opacity(searchFocused ? 0.45 : 0.3)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(searchFocused ? 0.45 : 0.18)))
    }

    /// Click to open or resume; right-click for a menu that can also quit. Green while running.
    private func systemAppButton(_ app: TemporaryApp, title: String, symbol: String, runningSymbol: String) -> some View {
        let running = model.runningApp === app
        return HeaderButton(symbol: running ? runningSymbol : symbol,
                            tint: running ? .green : .white,
                            help: running ? "\(title) is running. Click to resume, or right-click to quit." : "Open \(title)") {
            model.onPlay?(app)
        }
        .contextMenu {
            Button(running ? "Resume \(title)" : "Open \(title)") {
                model.onPlay?(app)
            }
            Button("Quit \(title)") {
                model.onQuit?(app)
            }
            .disabled(!running)
        }
    }
}

/// The current host's name and status; click for the menu that switches or adds hosts.
private struct HostMenuButton: View {
    @ObservedObject var model: GameLauncherModel
    @SwiftUI.State private var frame: CGRect = .zero

    var body: some View {
        Button {
            model.onHostMenu?(frame)
        } label: {
            HStack(spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 14, weight: .semibold))
                    if model.hostName != nil {
                        Circle()
                            .fill(model.hostOnline ? Color.green : Color.gray)
                            .frame(width: 7, height: 7)
                            .overlay(Circle().strokeBorder(Color.black.opacity(0.5), lineWidth: 1))
                            .offset(x: 3, y: 2)
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    if let name = model.hostName {
                        Text(verbatim: name)
                            .font(.system(size: 13, weight: .semibold))
                        Text(verbatim: model.hostStatus)
                            .font(.system(size: 11))
                            .opacity(0.7)
                    } else {
                        Text("Choose a Host")
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .opacity(0.7)
            }
            .foregroundColor(.white)
            .padding(.leading, 12)
            .padding(.trailing, 12)
            .frame(height: 36)
            .background(Capsule().fill(Color.black.opacity(0.3)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18)))
            .contentShape(Capsule())
        }
        .buttonStyle(LauncherButtonStyle())
        .help(Text("Switch or add hosts"))
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { frame = proxy.frame(in: .named(LauncherHeader.coordinateSpace)) }
                .onChange(of: proxy.frame(in: .named(LauncherHeader.coordinateSpace))) { frame = $0 }
        })
    }
}

/// A message in place of the focused game: no host, loading, offline, not paired or no games.
private struct LauncherStatusView: View {
    let status: LauncherStatus

    var body: some View {
        VStack(spacing: 14) {
            if status.symbol.isEmpty {
                ProgressView()
                    .controlSize(.large)
            } else {
                Image(systemName: status.symbol)
                    .font(.system(size: 40, weight: .light))
                    .foregroundColor(.white.opacity(0.85))
            }
            Text(verbatim: status.title)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
            if let message = status.message {
                Text(verbatim: message)
                    .font(.callout)
                    .foregroundColor(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !status.actions.isEmpty {
                HStack(spacing: 10) {
                    ForEach(status.actions, id: \.title) { action in
                        Button(action: action.perform) {
                            Text(verbatim: action.title)
                                .font(.system(size: 14, weight: .semibold))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 8)
                                .foregroundColor(action.isPrimary ? .black : .white)
                                .background(Capsule().fill(action.isPrimary ? Color.white : Color.white.opacity(0.18)))
                        }
                        .buttonStyle(LauncherButtonStyle())
                    }
                }
                .padding(.top, 4)
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
    }
}

private struct HeaderButton: View {
    let symbol: String
    var tint: Color = .white
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 34, height: 30)
                .background(Capsule().fill(Color.black.opacity(0.3)))
                .overlay(Capsule().strokeBorder(tint == .white ? Color.white.opacity(0.18) : tint.opacity(0.7)))
                .contentShape(Capsule())
        }
        .buttonStyle(LauncherButtonStyle())
        .help(help)
    }
}

/// Empty header space that moves the window when dragged and zooms it when double-clicked, like a title bar.
private struct WindowDragArea: NSViewRepresentable {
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

private struct GameDetailsView: View {
    @ObservedObject var model: GameLauncherModel
    let focus: GameLauncherModel.Focus
    let availableHeight: CGFloat

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    private static let durationFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = [.hour, .minute]
        return formatter
    }()

    var body: some View {
        let compact = availableHeight < 230

        VStack(alignment: .leading, spacing: compact ? 10 : 16) {
            title(maxHeight: min(compact ? 64 : 130, availableHeight * 0.4))

            if !badges.isEmpty {
                HStack(spacing: 8) {
                    ForEach(badges, id: \.self) { badge in
                        Badge(text: badge.text, symbol: badge.symbol, tint: badge.tint)
                    }
                }
            }

            if !compact, let stats = statsLine {
                Text(stats)
                    .font(.callout)
                    .foregroundColor(.white.opacity(0.8))
            }

            actions

            if !compact && !model.hasKey && !focus.title.isSystemApp {
                Text("Add a SteamGridDB API key in Settings › Library to show game artwork.")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.6))
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
    }

    @ViewBuilder
    private func title(maxHeight: CGFloat) -> some View {
        if let logo = model.logo {
            Image(nsImage: logo)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: 440, maxHeight: maxHeight, alignment: .leading)
                .accessibilityLabel(displayName)
        } else {
            Text(displayName)
                .font(.system(size: maxHeight > 100 ? 40 : 28, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var displayName: String {
        guard let name = model.game?.name else {
            return focus.title.displayName
        }
        // SteamGridDB tells same-name games apart with the year, which the badges already show.
        return name.replacingOccurrences(of: #"\s*\((19|20)\d{2}\)$"#, with: "", options: .regularExpression)
    }

    private struct BadgeInfo: Hashable {
        let text: String
        let symbol: String?
        let tint: Color?
    }

    private var badges: [BadgeInfo] {
        var badges: [BadgeInfo] = []
        if focus.isRunning {
            badges.append(BadgeInfo(text: "Running", symbol: "play.circle.fill", tint: .green))
        }
        if let year = model.game?.releaseYear {
            badges.append(BadgeInfo(text: String(year), symbol: nil, tint: nil))
        }
        if let platform = focus.title.platform {
            badges.append(BadgeInfo(text: platform, symbol: "gamecontroller.fill", tint: nil))
        } else if focus.title.isSystemApp {
            badges.append(BadgeInfo(text: "Desktop", symbol: "desktopcomputer", tint: nil))
        }
        if focus.app.hdrSupported {
            badges.append(BadgeInfo(text: "HDR", symbol: nil, tint: nil))
        }
        if focus.isPinned {
            badges.append(BadgeInfo(text: "Pinned", symbol: "pin.fill", tint: nil))
        }
        return badges
    }

    private var statsLine: String? {
        guard let activity = model.activity, activity.sessions > 0 else {
            return "Not played from this Mac yet"
        }
        var parts: [String] = []
        if let lastPlayed = activity.lastPlayed {
            parts.append("Last played \(Self.relativeFormatter.localizedString(for: lastPlayed, relativeTo: Date()))")
        }
        if let duration = Self.durationFormatter.string(from: max(activity.totalSeconds, 60)) {
            parts.append("\(duration) played")
        }
        parts.append(activity.sessions == 1 ? "1 session" : "\(activity.sessions) sessions")
        return parts.joined(separator: " · ")
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                model.onPlay?(focus.app)
            } label: {
                Label(focus.isRunning ? "Resume" : "Play", systemImage: "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 9)
                    .foregroundColor(.black)
                    .background(Capsule().fill(Color.white))
            }
            .buttonStyle(LauncherButtonStyle())
            .help(focus.isRunning ? "Resume the stream" : "Start streaming this game")

            if focus.isRunning {
                Button {
                    model.onQuit?(focus.app)
                } label: {
                    Label("Quit", systemImage: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .foregroundColor(.white)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                }
                .buttonStyle(LauncherButtonStyle())
                .help("Quit the game on the host")
            }

            Menu {
                Button(focus.isPinned ? "Unpin" : "Pin to Front") {
                    model.onTogglePin?(focus.app)
                }
                Divider()
                Button("Choose Artwork…") {
                    model.choosingArtwork = true
                }
                .disabled(!model.hasKey || focus.title.isSystemApp)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .bold))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 36, height: 36)
            .background(Circle().fill(Color.white.opacity(0.18)))
            .help("More")
        }
    }
}

private struct LauncherButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct Badge: View {
    let text: String
    let symbol: String?
    let tint: Color?

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .foregroundColor(tint ?? .white)
            }
            Text(text)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundColor(.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.white.opacity(0.16)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18)))
    }
}

// MARK: - Choosing a match

private struct ArtworkMatchView: View {
    let title: GameTitle
    let current: SteamGridDBGame?
    let dismiss: () -> Void

    @SwiftUI.State private var query: String
    @SwiftUI.State private var results: [SteamGridDBGame] = []
    @SwiftUI.State private var error: String?
    @SwiftUI.State private var searching = false

    init(title: GameTitle, current: SteamGridDBGame?, dismiss: @escaping () -> Void) {
        self.title = title
        self.current = current
        self.dismiss = dismiss
        _query = SwiftUI.State(initialValue: title.searchName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Artwork for “\(title.raw)”")
                .font(.headline)

            HStack {
                TextField("Game name", text: $query, onCommit: search)
                    .textFieldStyle(.roundedBorder)
                Button("Search", action: search)
            }

            Group {
                if let error {
                    Text(error)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if searching {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if results.isEmpty {
                    Text("No games found.")
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(results) { game in
                        Button {
                            choose(game.id)
                        } label: {
                            HStack {
                                Text(game.name)
                                if let year = game.releaseYear {
                                    Text(String(year))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if game.id == current?.id {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.bordered(alternatesRowBackgrounds: true))
                }
            }
            .frame(height: 240)

            HStack {
                Button("Use Host Artwork") {
                    choose(0)
                }
                Button("Automatic") {
                    choose(nil)
                }
                .help("Use the best match found by name")
                Spacer()
                Button("Cancel", action: dismiss)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear(perform: search)
    }

    private func search() {
        let query = self.query
        searching = true
        error = nil
        Task {
            do {
                let found = try await SteamGridDBService.shared.search(query)
                await MainActor.run {
                    results = found
                    searching = false
                }
            } catch {
                await MainActor.run {
                    self.error = error.localizedDescription
                    searching = false
                }
            }
        }
    }

    private func choose(_ gameId: Int?) {
        Task {
            await SteamGridDBService.shared.setOverride(gameId, for: title)
        }
        dismiss()
    }
}
