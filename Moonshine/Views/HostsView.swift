//
//  HostsView.swift
//  Moonshine
//

import SwiftUI

struct HostsView: View {
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var router: Router

    @State private var focus = 0
    @State private var confirmRemove: String?

    /// Hosts, then the "add" row.
    private var count: Int { store.hosts.count + 1 }

    var body: some View {
        ZStack {
            Backdrop(image: nil)
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(title: "PC", subtitle: "Tes machines avec Sunshine", back: router.pop)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(Array(store.hosts.enumerated()), id: \.element.uuid) { index, host in
                                hostRow(host, focused: focus == index)
                                    .id(index)
                                    .onTapGesture { focus = index; choose(host) }
                            }
                            MenuRow(symbol: "plus.circle.fill", title: "Ajouter un PC",
                                    subtitle: "Avec son adresse IP ou son nom", focused: focus == store.hosts.count)
                                .id(store.hosts.count)
                                .onTapGesture { router.push(.addHost) }
                        }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: focus) { _, i in withAnimation { proxy.scrollTo(i, anchor: .center) } }
                }
                HStack { Spacer(); HintBar(hints: [("A", "Choisir"), ("X", "Réveiller"), ("Y", "Supprimer"), ("B", "Retour")]); Spacer() }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: 720)
        }
        .onPad(.hosts, perform: handle)
    }

    private func hostRow(_ host: TemporaryHost, focused: Bool) -> some View {
        let selected = host.uuid == store.selectedHostID
        return MenuRow(symbol: host.state == .online ? "desktopcomputer" : "moon.zzz.fill",
                       title: confirmRemove == host.uuid ? "Appuie encore sur Y pour supprimer" : host.name,
                       subtitle: status(host), focused: focused, destructive: confirmRemove == host.uuid) {
            HStack(spacing: 10) {
                if selected { Image(systemName: "checkmark").foregroundStyle(Theme.accent).font(.body.weight(.bold)) }
                Circle().fill(color(host)).frame(width: 10, height: 10)
            }
        }
    }

    private func status(_ host: TemporaryHost) -> String {
        var parts: [String] = []
        switch host.state {
        case .online: parts.append("En ligne")
        case .offline: parts.append("Hors ligne")
        default: parts.append("Connexion…")
        }
        if host.state == .online {
            parts.append(host.pairState == .paired ? "appairé" : "non appairé")
        }
        if let address = host.activeAddress { parts.append(address) }
        if let game = store.runningGame(on: host)?.name { parts.append("joue à \(game)") }
        return parts.joined(separator: " · ")
    }

    private func color(_ host: TemporaryHost) -> Color {
        switch host.state {
        case .online: return host.pairState == .paired ? Theme.online : Theme.accent
        case .offline: return Theme.offline
        default: return Theme.textDim
        }
    }

    private func choose(_ host: TemporaryHost) {
        store.select(host)
        if host.state == .online && host.pairState != .paired { return } // pairing screen opens
        router.pop()
    }

    private func handle(_ button: PadButton) {
        if button != .y { confirmRemove = nil }
        switch button {
        case .up: focus = step(focus, by: -1, count: count)
        case .down: focus = step(focus, by: 1, count: count)
        case .b: router.pop()
        case .a:
            if focus < store.hosts.count { choose(store.hosts[focus]) } else { router.push(.addHost) }
        case .x:
            if focus < store.hosts.count { store.wake(store.hosts[focus]) }
        case .y:
            guard focus < store.hosts.count else { return }
            let host = store.hosts[focus]
            if confirmRemove == host.uuid {
                confirmRemove = nil
                store.remove(host)
                focus = step(focus, by: 0, count: count)
            } else {
                confirmRemove = host.uuid
            }
        default: break
        }
    }
}

struct PairingView: View {
    @EnvironmentObject private var store: HostStore

    var body: some View {
        ZStack {
            Backdrop(image: nil)
            VStack(spacing: 22) {
                switch store.pairing {
                case .contacting(let name):
                    ProgressView().tint(Theme.accent).scaleEffect(1.5)
                    Text("Connexion à \(name)…").font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
                case .showPIN(let pin, let host):
                    Image(systemName: "link.circle.fill").font(.system(size: 52)).foregroundStyle(Theme.accent)
                    Text("Appairer \(host)").font(.system(.title, design: .rounded).weight(.bold)).foregroundStyle(Theme.text)
                    HStack(spacing: 12) {
                        ForEach(Array(pin.enumerated()), id: \.offset) { _, digit in
                            Text(String(digit))
                                .font(.system(size: 46, weight: .heavy, design: .rounded))
                                .foregroundStyle(Theme.text)
                                .frame(width: 62, height: 78)
                                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.surfaceHigh))
                        }
                    }
                    Text("Ouvre l'interface web de Sunshine sur le PC (onglet PIN, https://localhost:47990) et saisis ce code.")
                        .font(.callout).foregroundStyle(Theme.textDim).multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                case .failed(let message):
                    Image(systemName: "xmark.octagon.fill").font(.system(size: 52)).foregroundStyle(Theme.offline)
                    Text("L'appairage a échoué").font(.system(.title, design: .rounded).weight(.bold)).foregroundStyle(Theme.text)
                    Text(message).font(.callout).foregroundStyle(Theme.textDim).multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                case .idle:
                    EmptyView()
                }
                Button(action: store.cancelPairing) {
                    Text(isFailed ? "Fermer" : "Annuler")
                        .font(.headline)
                        .foregroundStyle(Theme.background)
                        .padding(.horizontal, 28).padding(.vertical, 12)
                        .background(Capsule().fill(Theme.accent))
                }
                .buttonStyle(.plain)
                HintBar(hints: [("B", isFailed ? "Fermer" : "Annuler")])
            }
            .padding(24)
        }
        .onPad(.pairing) { button in
            if button == .b || (button == .a && isFailed) { store.cancelPairing() }
        }
    }

    private var isFailed: Bool {
        if case .failed = store.pairing { return true }
        return false
    }
}
