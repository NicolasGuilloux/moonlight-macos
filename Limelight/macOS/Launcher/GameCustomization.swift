//
//  GameCustomization.swift
//  Moonlight for macOS
//
//  A game's custom name and artwork, chosen in the Customize sheet from the game's context menu
//  or the launcher's … menu. Stored per game name and platform, so it applies on every host.
//

import AppKit
import SwiftUI

struct GameCustomization: Codable, Equatable {
    struct Image: Codable, Equatable {
        /// The SteamGridDB game the image belongs to; it's ignored once the game matches another one.
        let gameId: Int
        /// 0 for no image of this kind.
        let imageId: Int
        let url: URL?
    }

    var displayName: String?
    /// By SteamGridDBArtKind raw value.
    var images: [String: Image] = [:]

    var isEmpty: Bool {
        displayName == nil && images.isEmpty
    }
}

enum GameCustomizationStore {
    private static let key = "gameCustomizations"

    static func customization(for title: GameTitle) -> GameCustomization {
        guard let data = UserDefaults.standard.dictionary(forKey: key)?[title.matchKey] as? Data,
              let customization = try? JSONDecoder().decode(GameCustomization.self, from: data) else {
            return GameCustomization()
        }
        return customization
    }

    static func save(_ customization: GameCustomization, for title: GameTitle) {
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        if customization.isEmpty {
            all[title.matchKey] = nil
        } else {
            all[title.matchKey] = try? JSONEncoder().encode(customization)
        }
        UserDefaults.standard.set(all, forKey: key)
    }

    /// The name chosen for the game, if any.
    static func displayName(for app: TemporaryApp) -> String? {
        guard let name = app.name else {
            return nil
        }
        return customization(for: GameTitle(name)).displayName
    }
}

// MARK: - Customize sheet

struct CustomizeTarget: Identifiable {
    let title: GameTitle

    var id: String {
        title.matchKey
    }
}

struct GameCustomizationView: View {
    private enum Match: Equatable {
        case automatic
        case hostArtwork
        case game(SteamGridDBGame)
    }

    private enum ImageChoice: Equatable {
        case automatic
        case none
        case image(SteamGridDBImage)
    }

    private enum Tab: Hashable {
        case general, cover, background, logo
    }

    let target: CustomizeTarget
    let dismiss: () -> Void

    @SwiftUI.State private var name: String
    @SwiftUI.State private var match: Match
    /// The game the artwork comes from: the automatic match or the chosen game.
    @SwiftUI.State private var game: SteamGridDBGame?
    @SwiftUI.State private var loadingGame = true
    @SwiftUI.State private var choices: [SteamGridDBArtKind: ImageChoice]
    @SwiftUI.State private var tab: Tab = .general
    /// Until the game is loaded, the choices are the saved ones, for the game they were saved for.
    @SwiftUI.State private var restoredGameId: Int?
    @SwiftUI.State private var hasLoadedGame = false
    /// Only the latest game lookup applies.
    @SwiftUI.State private var loadToken = 0

    init(target: CustomizeTarget, dismiss: @escaping () -> Void) {
        self.target = target
        self.dismiss = dismiss
        let saved = GameCustomizationStore.customization(for: target.title)
        _name = SwiftUI.State(initialValue: saved.displayName ?? "")
        // Restore the saved choices right away, so saving before the game is loaded keeps them.
        var choices: [SteamGridDBArtKind: ImageChoice] = [:]
        var gameId: Int?
        for kind in SteamGridDBArtKind.allCases {
            guard let image = saved.images[kind.rawValue] else { continue }
            gameId = image.gameId
            if image.imageId == 0 {
                choices[kind] = ImageChoice.none
            } else if let url = image.url {
                choices[kind] = .image(SteamGridDBImage(id: image.imageId, url: url, thumb: nil, width: nil, height: nil))
            }
        }
        _choices = SwiftUI.State(initialValue: choices)
        _restoredGameId = SwiftUI.State(initialValue: gameId)
        let overrideId = SteamGridDBService.shared.overrideId(for: target.title)
        _match = SwiftUI.State(initialValue: overrideId == 0 ? .hostArtwork : .automatic)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Customize “\(target.title.raw)”")
                    .font(.headline)
                Spacer()
            }

            TabView(selection: $tab) {
                general
                    .tabItem { Text("General") }
                    .tag(Tab.general)
                ArtworkGrid(kind: .grid, game: artworkGame, choice: binding(for: .grid))
                    .tabItem { Text("Cover") }
                    .tag(Tab.cover)
                ArtworkGrid(kind: .hero, game: artworkGame, choice: binding(for: .hero))
                    .tabItem { Text("Background") }
                    .tag(Tab.background)
                ArtworkGrid(kind: .logo, game: artworkGame, choice: binding(for: .logo))
                    .tabItem { Text("Logo") }
                    .tag(Tab.logo)
            }
            .frame(height: 380)

            HStack {
                Button("Reset All") {
                    name = ""
                    choices = [:]
                    restoredGameId = nil
                    if match != .automatic || game != nil {
                        match = .automatic
                        game = nil
                        hasLoadedGame = true
                        loadGame()
                    }
                }
                .help(Text("Use the host's name and the automatic artwork"))
                Spacer()
                Button("Cancel", action: dismiss)
                    .keyboardShortcut(.cancelAction)
                Button("Done", action: save)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640)
        .onAppear(perform: loadGame)
    }

    // MARK: General

    private var general: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Name")
                    .font(.subheadline.weight(.semibold))
                TextField(target.title.displayName, text: $name)
                    .textFieldStyle(.roundedBorder)
                Text("Shown on the shelf and, without a logo, in the launcher. Leave empty to use the host's name.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("SteamGridDB Game")
                    .font(.subheadline.weight(.semibold))
                if SteamGridDBAvailability.isSuspended {
                    Text("Sunlight already provides the artwork and metadata (SteamGridDB is handled by Sunlight).")
                        .foregroundColor(.secondary)
                } else if !SteamGridDBKey.isSet {
                    Text("Add a SteamGridDB API key in Settings › Sunshine to choose artwork.")
                        .foregroundColor(.secondary)
                } else {
                    HStack {
                        Text(verbatim: matchDescription)
                            .lineLimit(1)
                        if loadingGame {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Spacer()
                        Picker("", selection: matchKindBinding) {
                            Text("Automatic").tag(0)
                            Text("Chosen Game").tag(1)
                                .disabled(true)
                            Text("Host Artwork").tag(2)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    MatchSearch(initialQuery: target.title.searchName, current: game) { chosen in
                        // Choosing the current game again keeps its artwork choices.
                        if chosen.id != game?.id {
                            choices = [:]
                        }
                        match = .game(chosen)
                        game = chosen
                        restoredGameId = nil
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var matchDescription: String {
        switch match {
        case .hostArtwork:
            return String(localized: "The host's box art")
        case .automatic, .game:
            guard let game else {
                return loadingGame ? "" : String(localized: "No match found")
            }
            if let year = game.releaseYear {
                return "\(game.name) (\(year))"
            }
            return game.name
        }
    }

    private var matchKindBinding: Binding<Int> {
        Binding(get: {
            switch match {
            case .automatic: return 0
            case .game: return 1
            case .hostArtwork: return 2
            }
        }, set: { value in
            switch value {
            case 0:
                match = .automatic
                game = nil
                choices = [:]
                restoredGameId = nil
                loadGame()
            case 2:
                match = .hostArtwork
                game = nil
                choices = [:]
                restoredGameId = nil
            default:
                break
            }
        })
    }

    /// Nil when the artwork comes from the host.
    private var artworkGame: SteamGridDBGame? {
        match == .hostArtwork ? nil : game
    }

    private func binding(for kind: SteamGridDBArtKind) -> Binding<ImageChoice> {
        Binding(get: { choices[kind] ?? .automatic }, set: { choices[kind] = $0 })
    }

    private func loadGame() {
        guard SteamGridDBKey.isSet, !SteamGridDBAvailability.isSuspended, match != .hostArtwork else {
            loadingGame = false
            return
        }
        loadingGame = true
        loadToken += 1
        let token = loadToken
        let title = target.title
        let isInitialLoad = !hasLoadedGame
        // The first time, show the current match, chosen or automatic; afterwards, what "Automatic" picks.
        let overrideId = SteamGridDBService.shared.overrideId(for: title)
        let initialOverride = isInitialLoad && overrideId != nil && overrideId != 0
        Task {
            let found = await SteamGridDBService.shared.game(for: title, usingOverride: initialOverride)
            await MainActor.run {
                guard token == loadToken else { return }
                loadingGame = false
                hasLoadedGame = true
                guard match != .hostArtwork else { return }
                game = found
                if initialOverride, let found {
                    match = .game(found)
                }
                if isInitialLoad, let restored = restoredGameId, found?.id != restored {
                    // The saved choices belong to a game that no longer matches.
                    choices = [:]
                }
                restoredGameId = nil
            }
        }
    }

    private func save() {
        let title = target.title
        var customization = GameCustomization()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != title.raw {
            customization.displayName = trimmed
        }
        // While the game is still loading, the choices are the saved ones, for the game they were saved for.
        let gameId = artworkGame?.id ?? (match == .hostArtwork ? nil : restoredGameId)
        if let gameId {
            for (kind, choice) in choices {
                switch choice {
                case .automatic:
                    break
                case .none:
                    customization.images[kind.rawValue] = .init(gameId: gameId, imageId: 0, url: nil)
                case .image(let image):
                    customization.images[kind.rawValue] = .init(gameId: gameId, imageId: image.id, url: image.url)
                }
            }
        }
        GameCustomizationStore.save(customization, for: title)

        let newOverride: Int?
        switch match {
        case .automatic: newOverride = nil
        case .hostArtwork: newOverride = 0
        case .game(let game): newOverride = game.id
        }
        if newOverride != SteamGridDBService.shared.overrideId(for: title) {
            Task {
                await SteamGridDBService.shared.setOverride(newOverride, for: title)
            }
        } else {
            NotificationCenter.default.post(name: .steamGridDBArtworkDidChange, object: nil)
        }
        dismiss()
    }

    // MARK: Artwork

    private struct ArtworkGrid: View {
        let kind: SteamGridDBArtKind
        let game: SteamGridDBGame?
        @Binding var choice: ImageChoice

        @SwiftUI.State private var images: [SteamGridDBImage] = []
        @SwiftUI.State private var loading = false
        @SwiftUI.State private var error: String?

        private var tileSize: CGSize {
            switch kind {
            case .grid: return CGSize(width: 92, height: 138)
            case .hero: return CGSize(width: 268, height: 87)
            case .logo: return CGSize(width: 176, height: 88)
            }
        }

        var body: some View {
            Group {
                if game == nil {
                    message(SteamGridDBAvailability.isSuspended
                            ? String(localized: "Sunlight already provides the artwork and metadata (SteamGridDB is handled by Sunlight).")
                            : SteamGridDBKey.isSet
                            ? String(localized: "Choose a SteamGridDB game in General to pick its artwork.")
                            : String(localized: "Add a SteamGridDB API key in Settings › Sunshine to choose artwork."))
                } else if let error {
                    message(error)
                } else if loading && images.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: tileSize.width, maximum: tileSize.width + 20), spacing: 12)], spacing: 12) {
                            tile(selected: choice == .automatic, label: Text("Automatic")) {
                                choice = .automatic
                            } content: {
                                if let first = images.first {
                                    thumbnail(first)
                                } else {
                                    placeholder(symbol: "wand.and.stars")
                                }
                            }
                            tile(selected: choice == .none, label: Text(kind == .grid ? String(localized: "Host Box Art") : String(localized: "None"))) {
                                choice = .none
                            } content: {
                                placeholder(symbol: kind == .grid ? "desktopcomputer" : "nosign")
                            }
                            ForEach(images) { image in
                                tile(selected: isSelected(image), label: nil) {
                                    choice = .image(image)
                                } content: {
                                    thumbnail(image)
                                }
                            }
                        }
                        .padding(12)
                    }
                }
            }
            .onAppear(perform: load)
            .onChange(of: game?.id) { _ in
                images = []
                load()
            }
        }

        private func isSelected(_ image: SteamGridDBImage) -> Bool {
            if case .image(let chosen) = choice {
                return chosen.id == image.id
            }
            return false
        }

        private func message(_ text: String) -> some View {
            Text(verbatim: text)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
        }

        private func tile<Content: View>(selected: Bool, label: Text?, action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
            Button(action: action) {
                VStack(spacing: 4) {
                    content()
                        .frame(width: tileSize.width, height: tileSize.height)
                        .background(kind == .logo ? Color(hex: 0x2A2A30) : Color.secondary.opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 3)
                        )
                    if let label {
                        label
                            .font(.caption)
                            .foregroundColor(selected ? .accentColor : .secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }

        private func thumbnail(_ image: SteamGridDBImage) -> some View {
            AsyncImage(url: image.thumb ?? image.url) { phase in
                if let loaded = phase.image {
                    loaded
                        .resizable()
                        .aspectRatio(contentMode: kind == .logo ? .fit : .fill)
                        .padding(kind == .logo ? 8 : 0)
                } else if phase.error != nil {
                    placeholder(symbol: "exclamationmark.triangle")
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(width: tileSize.width, height: tileSize.height)
            .clipped()
        }

        private func placeholder(symbol: String) -> some View {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }

        private func load() {
            guard let game, images.isEmpty, !loading else {
                return
            }
            loading = true
            error = nil
            let gameId = game.id
            Task {
                do {
                    let found = try await SteamGridDBService.shared.images(for: gameId, kind: kind)
                    await MainActor.run {
                        guard self.game?.id == gameId else { return }
                        images = found
                        loading = false
                    }
                } catch {
                    await MainActor.run {
                        self.error = error.localizedDescription
                        loading = false
                    }
                }
            }
        }
    }

    // MARK: Match search

    private struct MatchSearch: View {
        let current: SteamGridDBGame?
        let choose: (SteamGridDBGame) -> Void

        @SwiftUI.State private var query: String
        @SwiftUI.State private var results: [SteamGridDBGame] = []
        @SwiftUI.State private var error: String?
        @SwiftUI.State private var searching = false

        init(initialQuery: String, current: SteamGridDBGame?, choose: @escaping (SteamGridDBGame) -> Void) {
            self.current = current
            self.choose = choose
            _query = SwiftUI.State(initialValue: initialQuery)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("Search SteamGridDB", text: $query, onCommit: search)
                        .textFieldStyle(.roundedBorder)
                    Button("Search", action: search)
                }
                Group {
                    if let error {
                        Text(verbatim: error)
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
                                choose(game)
                            } label: {
                                HStack {
                                    Text(verbatim: game.name)
                                    if let year = game.releaseYear {
                                        Text(verbatim: String(year))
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
                .frame(minHeight: 120, maxHeight: .infinity)
            }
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
    }
}
