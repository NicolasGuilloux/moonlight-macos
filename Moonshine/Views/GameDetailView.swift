//
//  GameDetailView.swift
//  Moonshine
//

import SwiftUI

private enum GameAction: Hashable {
    case play, quit, bitrate, hide
}

struct GameDetailView: View {
    let hostID: String
    let appID: String

    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var prefs: StreamPrefs
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var artwork: ArtworkStore
    @Environment(\.launcher) private var launcher

    @State private var focus = 0
    @State private var confirmQuit = false
    @State private var busy = false

    private var route: Route { .game(hostID: hostID, appID: appID) }
    private var app: TemporaryApp? { store.game(hostID: hostID, appID: appID) }

    private var actions: [GameAction] {
        guard let app else { return [] }
        var list: [GameAction] = [.play]
        if store.isRunning(app) { list.append(.quit) }
        list += [.bitrate, .hide]
        return list
    }

    /// nil means "follow the default".
    private var bitrateChoices: [Int?] { [nil] + BitratePreset.all.map { $0.kbps } }

    var body: some View {
        GeometryReader { geo in
            let portrait = geo.size.height > geo.size.width
            ZStack {
                Backdrop(image: store.backdrop(for: app, artwork: artwork))
                if let app {
                    VStack(alignment: .leading, spacing: 0) {
                        ScreenHeader(title: "", back: router.pop)
                            .padding(.horizontal, 20)
                            .padding(.top, 8)
                        if portrait {
                            ScrollView {
                                VStack(spacing: 22) {
                                    cover(app).frame(width: min(geo.size.width * 0.55, 260))
                                    info(app, centered: true)
                                    actionList(app)
                                }
                                .padding(.horizontal, 20)
                                .padding(.bottom, 30)
                            }
                            .scrollIndicators(.hidden)
                        } else {
                            HStack(alignment: .center, spacing: 36) {
                                cover(app).frame(height: geo.size.height * 0.62)
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 18) {
                                        info(app, centered: false)
                                        actionList(app)
                                    }
                                    .padding(.vertical, 14)
                                    .padding(.horizontal, 14)
                                }
                                .scrollIndicators(.hidden)
                                .frame(maxWidth: 480)
                            }
                            .padding(.horizontal, 32)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        HStack { Spacer(); HintBar(hints: [("A", "Valider"), ("◀▶", "Débit"), ("B", "Retour")]); Spacer() }
                            .padding(.bottom, 8)
                    }
                }
            }
        }
        .onPad(route, perform: handle)
        .onChange(of: actions.count) { _, count in focus = min(focus, max(count - 1, 0)) }
    }

    private func cover(_ app: TemporaryApp) -> some View {
        CoverArt(app: app)
            .aspectRatio(3 / 4, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
    }

    private func info(_ app: TemporaryApp, centered: Bool) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: 6) {
            if let logo = artwork.image(.logo, for: app.name ?? "") {
                Image(platformImage: logo)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 320, maxHeight: 110, alignment: centered ? .center : .leading)
                    .shadow(color: .black.opacity(0.6), radius: 12)
                    .accessibilityLabel(app.name ?? "")
            } else {
                Text(app.name ?? "")
                    .font(.system(.largeTitle, design: .rounded).weight(.heavy))
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(centered ? .center : .leading)
            }
            HStack(spacing: 10) {
                Label(app.host?.name ?? "", systemImage: "desktopcomputer")
                if app.hdrSupported { Text("HDR").font(.caption.weight(.heavy)).padding(.horizontal, 6).padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.textDim)) }
                if store.isRunning(app) { Label("En cours", systemImage: "play.circle.fill").foregroundStyle(Theme.online) }
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }

    private func actionList(_ app: TemporaryApp) -> some View {
        VStack(spacing: 12) {
            ForEach(Array(actions.enumerated()), id: \.element) { index, action in
                row(action, app: app, focused: focus == index)
                    .onTapGesture {
                        focus = index
                        activate(action, app: app)
                    }
            }
        }
    }

    @ViewBuilder
    private func row(_ action: GameAction, app: TemporaryApp, focused: Bool) -> some View {
        switch action {
        case .play:
            HStack(spacing: 12) {
                if busy { ProgressView().tint(Theme.background) } else { Image(systemName: "play.fill") }
                Text(store.isRunning(app) ? "Reprendre" : "Jouer")
            }
            .font(.title3.weight(.bold))
            .foregroundStyle(focused ? Theme.background : Theme.text)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(focused ? Theme.accent : Theme.surfaceHigh))
            .focusRing(focused, scale: 1.03)
        case .quit:
            MenuRow(symbol: "xmark.circle.fill",
                    title: confirmQuit ? "Appuie encore pour quitter" : "Quitter le jeu",
                    subtitle: "Ferme le jeu sur le PC", focused: focused, destructive: true)
        case .bitrate:
            let kbps = prefs.gameBitrate(hostID: hostID, appID: appID)
            MenuRow(symbol: "speedometer", title: "Débit pour ce jeu",
                    subtitle: kbps == nil ? "Par défaut : \(BitrateFormat.label(prefs.defaultBitrate(hostID: hostID)))" : nil,
                    focused: focused) {
                ValueStepper(value: kbps.map { BitrateFormat.mbps($0) } ?? "Défaut", focused: focused)
            }
        case .hide:
            MenuRow(symbol: "eye.slash", title: "Masquer de la bibliothèque", focused: focused)
        }
    }

    private func activate(_ action: GameAction, app: TemporaryApp) {
        switch action {
        case .play:
            launcher?.launch(app)
        case .quit:
            if confirmQuit {
                confirmQuit = false
                busy = true
                store.quit(app) { _ in busy = false }
            } else {
                confirmQuit = true
            }
        case .bitrate:
            router.push(.bitrate(hostID: hostID, appID: appID))
        case .hide:
            store.setHidden(app, hidden: true)
            router.pop()
        }
    }

    private func cycleBitrate(by delta: Int) {
        let current = prefs.gameBitrate(hostID: hostID, appID: appID)
        let index = bitrateChoices.firstIndex(of: current) ?? 0
        let next = bitrateChoices[min(max(index + delta, 0), bitrateChoices.count - 1)]
        prefs.setGameBitrate(next, hostID: hostID, appID: appID)
    }

    private func handle(_ button: PadButton) {
        guard let app else { if button == .b { router.pop() }; return }
        let list = actions
        if button != .a { confirmQuit = false }
        switch button {
        case .up: focus = step(focus, by: -1, count: list.count)
        case .down: focus = step(focus, by: 1, count: list.count)
        case .left where list[focus] == .bitrate: cycleBitrate(by: -1)
        case .right where list[focus] == .bitrate: cycleBitrate(by: 1)
        case .a: activate(list[focus], app: app)
        case .x: launcher?.launch(app)
        case .b: router.pop()
        default: break
        }
    }
}
