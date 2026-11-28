//
//  LibraryView.swift
//  Moonshine
//
//  The game library: a grid of covers for the selected PC.
//

import SwiftUI

private enum LibraryFocus: Hashable {
    case header(Int)   // 0 PC, 1 bitrate, 2 settings
    case grid(Int)
    case action
}

struct LibraryView: View {
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var prefs: StreamPrefs
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var artwork: ArtworkStore
    @Environment(\.launcher) private var launcher

    @State private var focus: LibraryFocus = .grid(0)
    @State private var columns = 3

    private var games: [TemporaryApp] { store.games }

    private var focusedGame: TemporaryApp? {
        if case .grid(let i) = focus, games.indices.contains(i) { return games[i] }
        return nil
    }

    var body: some View {
        GeometryReader { geo in
            let cols = columnCount(for: geo.size)
            ZStack {
                Backdrop(image: store.backdrop(for: focusedGame, artwork: artwork))
                VStack(spacing: 0) {
                    header
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                    content(columns: cols, width: geo.size.width)
                    HintBar(hints: hints)
                        .padding(.bottom, 8)
                }
            }
            .onAppear { columns = cols }
            .onChange(of: cols) { _, new in columns = new }
        }
        .onPad(.library, perform: handle)
        .onAppear { if store.games.isEmpty { focus = .action } }
        .onChange(of: store.games.count) { _, count in
            if case .grid(let i) = focus, i >= count { focus = count > 0 ? .grid(count - 1) : .action }
            if focus == .action, count > 0 { focus = .grid(0) }
        }
        .onChange(of: store.selectedHostID) { _, _ in focus = store.games.isEmpty ? .action : .grid(0) }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Button { router.push(.hosts) } label: {
                HeaderChip(symbol: hostSymbol, text: store.selectedHost?.name ?? "Aucun PC",
                           focused: focus == .header(0))
                    .layoutPriority(1)
            }
            Button { router.push(.bitrate(hostID: nil, appID: nil)) } label: {
                HeaderChip(symbol: "speedometer", text: BitrateFormat.mbps(prefs.bitrateKbps),
                           focused: focus == .header(1))
                    .fixedSize()
            }
            Spacer(minLength: 0)
            Button { router.push(.settings) } label: {
                Image(systemName: "gearshape.fill")
                    .font(.headline)
                    .foregroundStyle(focus == .header(2) ? Theme.background : Theme.text)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(focus == .header(2) ? Theme.accent : Color.white.opacity(0.1)))
                    .scaleEffect(focus == .header(2) ? 1.08 : 1)
                    .animation(Theme.focusSpring, value: focus)
            }
        }
        .buttonStyle(.plain)
    }

    private var hostSymbol: String {
        guard let host = store.selectedHost else { return "desktopcomputer" }
        return host.state == .online ? "desktopcomputer" : "moon.zzz.fill"
    }

    // MARK: Content

    @ViewBuilder
    private func content(columns cols: Int, width: CGFloat) -> some View {
        if games.isEmpty {
            emptyState
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let spacing: CGFloat = 16
            let cardWidth = (width - 40 - spacing * CGFloat(cols - 1)) / CGFloat(cols)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let game = focusedGame {
                            titleBlock(game).padding(.horizontal, 20)
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(cardWidth), spacing: spacing), count: cols),
                                  spacing: spacing + 6) {
                            ForEach(Array(games.enumerated()), id: \.element.id) { index, app in
                                GameCard(app: app, running: store.isRunning(app), focused: focus == .grid(index))
                                    .frame(width: cardWidth)
                                    .id(index)
                                    .onTapGesture {
                                        focus = .grid(index)
                                        open(app)
                                    }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 14)
                        .padding(.bottom, 12)
                    }
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .onChange(of: focus) { _, new in
                    if case .grid(let i) = new {
                        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(i, anchor: .center) }
                    }
                }
            }
        }
    }

    private func titleBlock(_ game: TemporaryApp) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(game.name ?? "")
                .font(.system(.title2, design: .rounded).weight(.bold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            HStack(spacing: 8) {
                if store.isRunning(game) {
                    Label("En cours", systemImage: "play.circle.fill").foregroundStyle(Theme.online)
                }
                Text(lastPlayedText(game))
                if let host = game.host, let appID = game.id, let kbps = prefs.gameBitrate(hostID: host.uuid, appID: appID) {
                    Label(BitrateFormat.mbps(kbps), systemImage: "speedometer")
                }
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(Theme.textDim)
        }
        .animation(nil, value: focus)
    }

    private func lastPlayedText(_ game: TemporaryApp) -> String {
        let t = store.lastPlayed(game)
        guard t > 0 else { return "Jamais lancé" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "fr_FR")
        return "Joué " + f.localizedString(for: Date(timeIntervalSince1970: t), relativeTo: Date())
    }

    @ViewBuilder
    private var emptyState: some View {
        let (symbol, title, detail, action) = emptyContent
        VStack(spacing: 16) {
            if store.isLoadingGames {
                ProgressView().tint(Theme.accent).scaleEffect(1.4)
            } else {
                Image(systemName: symbol).font(.system(size: 54)).foregroundStyle(Theme.accent)
            }
            Text(title).font(.system(.title2, design: .rounded).weight(.bold)).foregroundStyle(Theme.text)
            Text(detail).font(.callout).foregroundStyle(Theme.textDim).multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            if let action, !store.isLoadingGames {
                Button(action: runEmptyAction) {
                    Text(action)
                        .font(.headline)
                        .foregroundStyle(focus == .action ? Theme.background : Theme.text)
                        .padding(.horizontal, 26)
                        .padding(.vertical, 13)
                        .background(Capsule().fill(focus == .action ? Theme.accent : Color.white.opacity(0.12)))
                        .scaleEffect(focus == .action ? 1.06 : 1)
                        .animation(Theme.focusSpring, value: focus)
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
    }

    private var emptyContent: (String, String, String, String?) {
        guard let host = store.selectedHost else {
            return ("wifi", "Recherche de PC…",
                    "Lance Sunshine sur ton PC, sur le même réseau. S'il n'apparaît pas, ajoute-le avec son adresse IP.",
                    "Ajouter un PC")
        }
        if store.isLoadingGames {
            return ("", "Chargement des jeux…", host.name, nil)
        }
        switch host.state {
        case .offline:
            return ("moon.zzz.fill", "\(host.name) est hors ligne",
                    "Allume le PC, ou réveille-le à distance s'il a le Wake-on-LAN.", "Réveiller le PC")
        case .unknown:
            return ("antenna.radiowaves.left.and.right", "Connexion à \(host.name)…", "", nil)
        default:
            if host.pairState != .paired {
                return ("link", "Appaire \(host.name)",
                        "Un code PIN va s'afficher : saisis-le dans l'interface web de Sunshine.", "Appairer")
            }
            return ("square.grid.2x2", "Aucun jeu", "Ajoute des applications dans Sunshine.", "Actualiser")
        }
    }

    private func runEmptyAction() {
        guard let host = store.selectedHost else { router.push(.addHost); return }
        switch host.state {
        case .offline: store.wake(host)
        default:
            if host.pairState != .paired { store.startPairing(host) } else { store.refresh(host, userInitiated: true) }
        }
    }

    // MARK: Controller

    private var hints: [(String, String)] {
        switch focus {
        case .grid where !games.isEmpty: return [("A", "Ouvrir"), ("X", "Jouer"), ("Y", "PC"), ("☰", "Réglages")]
        default: return [("A", "Valider"), ("Y", "PC"), ("☰", "Réglages")]
        }
    }

    private func columnCount(for size: CGSize) -> Int {
        // Cards stay narrow enough for about two rows to show.
        let byHeight = (size.height * 0.42) * 3 / 4
        let target = min(size.width > size.height ? 200 : 140, max(byHeight, 110))
        return max(3, Int((size.width - 40) / (target + 16)))
    }

    private func open(_ app: TemporaryApp) {
        guard let host = app.host, let id = app.id else { return }
        router.push(.game(hostID: host.uuid, appID: id))
    }

    private func handle(_ button: PadButton) {
        switch button {
        case .menu: router.push(.settings); return
        case .y: router.push(.hosts); return
        case .l1: store.cycleHost(by: -1); return
        case .r1: store.cycleHost(by: 1); return
        case .options: router.push(.bitrate(hostID: nil, appID: nil)); return
        default: break
        }
        switch focus {
        case .header(let i):
            switch button {
            case .left: focus = .header(max(i - 1, 0))
            case .right: focus = .header(min(i + 1, 2))
            case .down: focus = games.isEmpty ? .action : .grid(min(i, games.count - 1))
            case .a:
                switch i {
                case 0: router.push(.hosts)
                case 1: router.push(.bitrate(hostID: nil, appID: nil))
                default: router.push(.settings)
                }
            default: break
            }
        case .action:
            switch button {
            case .up: focus = .header(0)
            case .a: runEmptyAction()
            default: break
            }
        case .grid(let i):
            let count = games.count
            guard count > 0 else { focus = .action; return }
            switch button {
            case .left: focus = .grid(max(i - 1, 0))
            case .right: focus = .grid(min(i + 1, count - 1))
            case .up: focus = i - columns >= 0 ? .grid(i - columns) : .header(0)
            case .down: if i + columns < count { focus = .grid(i + columns) } else if i / columns < (count - 1) / columns { focus = .grid(count - 1) }
            case .a: open(games[i])
            case .x: launcher?.launch(games[i])
            default: break
            }
        }
    }
}

struct GameCard: View {
    let app: TemporaryApp
    let running: Bool
    let focused: Bool

    var body: some View {
        CoverArt(app: app)
            .aspectRatio(3 / 4, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if running {
                    Image(systemName: "play.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.background)
                        .padding(7)
                        .background(Circle().fill(Theme.online))
                        .padding(8)
                }
            }
            .focusRing(focused, scale: 1.08)
            .zIndex(focused ? 1 : 0)
    }
}
