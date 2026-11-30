//
//  LauncherPanels.swift
//  Moonlight for macOS
//
//  Panels over the launcher: the machines, the game search, status messages and toasts.
//

import SwiftUI

// MARK: - Machines

struct MachinesPanel: View {
    @ObservedObject var model: GameLauncherModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeading(text: String(localized: "Machines"))
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            if model.hosts.isEmpty {
                Text("No host found yet. Moonshine looks for hosts on your network; you can also add one by its address.")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.68))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }

            ForEach(model.hosts) { host in
                HostRow(model: model, host: host)
            }

            Button {
                model.closePanels()
                model.onAddHost?()
            } label: {
                Label(String(localized: "Add a Machine…"), systemImage: "plus")
                    .font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let current = model.hosts.first(where: \.isCurrent) {
                Divider()
                    .overlay(Color.white.opacity(0.12))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                CurrentHostDetails(model: model, companion: model.companion, host: current)
            }
        }
        .padding(8)
        .frame(width: 380)
        .glassPanel(cornerRadius: 26)
    }
}

private struct HostRow: View {
    @ObservedObject var model: GameLauncherModel
    let host: LauncherHost
    @SwiftUI.State private var hovered = false

    var body: some View {
        HStack(spacing: 12) {
            if host.status == .online {
                RunningDot(size: 9)
            } else {
                Circle()
                    .fill(host.status == .unpaired ? Color.orange : Color.white.opacity(0.35))
                    .frame(width: 9, height: 9)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: host.name)
                    .font(.system(size: 14, weight: .semibold))
                Text(verbatim: host.detailText)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundColor(.white.opacity(0.68))
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            if host.isCurrent {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(LauncherPalette.accent)
                    .accessibilityLabel(Text("Selected"))
            }
            if host.status == .offline, host.canWake {
                smallButton(String(localized: "Wake")) {
                    model.onWakeHost?(host.host)
                    model.showToast(String(localized: "Wake-on-LAN packet sent to \(host.name)"))
                }
            } else if host.status == .unpaired {
                smallButton(String(localized: "Pair")) {
                    model.closePanels()
                    model.onSelectHost?(host.host)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(host.isCurrent ? 0.10 : (hovered ? 0.06 : 0)))
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture {
            model.closePanels()
            if !host.isCurrent {
                model.onSelectHost?(host.host)
            }
        }
        .contextMenu {
            Button(String(localized: "Show Its Games")) {
                model.closePanels()
                model.onSelectHost?(host.host)
            }
            Button(String(localized: "Wake")) {
                model.onWakeHost?(host.host)
            }
            .disabled(!host.canWake || host.status == .online)
            Divider()
            Button(String(localized: "Remove…")) {
                model.closePanels()
                model.onRemoveHost?(host.host)
            }
        }
    }

    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(Color.white.opacity(0.12)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.22)))
                .contentShape(Capsule())
        }
        .buttonStyle(LauncherButtonStyle())
    }
}

/// The current host's wake-up, Sunlight, games, disk space and last refresh.
private struct CurrentHostDetails: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var companion: SunlightCompanion
    let host: LauncherHost

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            PanelHeading(text: host.name)
                .padding(.top, 6)

            row(String(localized: "Wake-on-LAN"), host.canWake ? String(localized: "Ready") : String(localized: "MAC address unknown"))
            HStack {
                Text(verbatim: "Sunlight")
                    .foregroundColor(.white.opacity(0.68))
                Spacer()
                if companion.status == .found && !companion.pairing.isActive {
                    Button(String(localized: "Pair…")) {
                        model.closePanels()
                        model.openPairing()
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(LauncherPalette.accent)
                } else {
                    Text(verbatim: SunlightStatusText.text(companion))
                        .lineLimit(1)
                }
            }
            SunshineHealthRow(model: model, health: companion.sunshine)
            row(String(localized: "Games"), gamesText)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Disk Space")
                        .foregroundColor(.white.opacity(0.68))
                    Spacer()
                    if let space = companion.diskSpace {
                        Text("\(SunlightFormat.bytes(space.free)) free of \(SunlightFormat.bytes(space.total))")
                            .monospacedDigit()
                    }
                }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.15))
                        if let space = companion.diskSpace {
                            let used = Double(space.total - space.free) / Double(space.total)
                            Capsule()
                                .fill(used > 0.9 ? Color.orange : LauncherPalette.accent)
                                .frame(width: max(6, geometry.size.width * min(1, max(0, used))))
                        }
                    }
                }
                .frame(height: 6)
            }
            .opacity(companion.diskSpace == nil ? 0.4 : 1)
            .help(companion.diskSpace == nil ? Text("Shown when Sunlight runs on the PC") : Text(verbatim: diskHelp))

            HStack {
                TimelineView(.periodic(from: Date(), by: 30)) { _ in
                    Text(verbatim: syncText)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.62))
                }
                Spacer()
                Button {
                    model.onRefresh?()
                } label: {
                    Text("Refresh")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22)))
                        .contentShape(Capsule())
                }
                .buttonStyle(LauncherButtonStyle())
                .disabled(host.status != .online)
            }
            .padding(.top, 2)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    /// "12 installed · 30 available"
    private var gamesText: String {
        let installed = model.games.filter(\.isInstalled).count
        let available = model.games.count - installed
        let text = installed == 1 ? String(localized: "1 installed") : String(localized: "\(installed) installed")
        switch available {
        case 0: return text
        case 1: return String(localized: "\(text) · 1 available")
        default: return String(localized: "\(text) · \(available) available")
        }
    }

    /// Each library folder and its free space.
    private var diskHelp: String {
        companion.libraries.map { library in
            if let free = library.freeBytes {
                return String(localized: "\(library.path): \(SunlightFormat.bytes(free)) free")
            }
            return library.path
        }.joined(separator: "\n")
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(verbatim: title)
                .foregroundColor(.white.opacity(0.68))
            Spacer()
            Text(verbatim: value)
        }
    }

    private var syncText: String {
        guard let date = model.syncDate else {
            return String(localized: "Game list not loaded yet")
        }
        if Date().timeIntervalSince(date) < 60 {
            return String(localized: "Game list updated just now")
        }
        return String(localized: "Game list updated \(LauncherFormat.relativeDate(date))")
    }
}

// MARK: - Search

struct SearchPanel: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .opacity(0.75)
                TextField(String(localized: "Search for a game on \(model.hostLabel)…"), text: $model.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($focused)
                    .onSubmit {
                        if let first = results.first {
                            open(first)
                        }
                    }
                    .onExitCommand {
                        model.closePanels()
                    }
                if !model.searchText.isEmpty {
                    Button {
                        model.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .help(Text("Clear Search"))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.08)))

            VStack(alignment: .leading, spacing: 2) {
                ForEach(results) { game in
                    SearchResultRow(model: model, artwork: artwork, game: game) {
                        open(game)
                    }
                }
                if results.isEmpty {
                    Text("No game matches on \(model.hostLabel).")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.65))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
            }
        }
        .padding(10)
        .frame(width: 400)
        .glassPanel(cornerRadius: 26)
        .onAppear {
            focused = true
        }
        .onChange(of: model.searchFocusRequest) { _ in
            focused = true
        }
    }

    private var results: [LauncherGame] {
        let query = model.searchText.trimmingCharacters(in: .whitespaces)
        let matches = query.isEmpty ? model.games : model.games.filter {
            $0.name.localizedCaseInsensitiveContains(query) || ($0.app?.name ?? $0.remote?.name ?? "").localizedCaseInsensitiveContains(query)
        }
        return Array(matches.prefix(6))
    }

    private func open(_ game: LauncherGame) {
        model.searchText = ""
        model.openDetail(game)
    }
}

private struct SearchResultRow: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let game: LauncherGame
    let action: () -> Void
    @SwiftUI.State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                CoverArt(game: game, artwork: artwork, cornerRadius: 7, titleSize: 6)
                    .frame(width: 32, height: 48)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: game.name)
                        .font(.system(size: 14, weight: .semibold))
                    Text(verbatim: LauncherFormat.activityLine(game.activity))
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.65))
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                badge
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(hovered ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }

    private var badge: some View {
        let running = model.isRunning(game)
        let state = model.installState(of: game)
        let installed = state == .installed || state == .unknown
        return Text(running ? String(localized: "Running") : SunlightFormat.state(state, download: nil, isInstalled: game.isInstalled))
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundColor(running ? Color(hex: 0x04120C) : (installed ? Color(hex: 0xA7F3D0) : .white.opacity(0.75)))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(running ? Color(hex: 0x10B981).opacity(0.85) : (installed ? Color(hex: 0x34D399).opacity(0.2) : Color.white.opacity(0.12))))
    }
}

// MARK: - Status and toast

/// A message in place of the library: no host, loading, offline, not paired or no games.
struct LauncherStatusView: View {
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
                .font(.system(size: 22, weight: .bold))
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
                        if action.isPrimary {
                            PrimaryButton(title: action.title, systemImage: nil, action: action.perform)
                        } else {
                            GlassButton(title: action.title, action: action.perform)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
    }
}

struct ToastView: View {
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(LauncherPalette.accent)
                .frame(width: 8, height: 8)
            Text(verbatim: text)
                .lineLimit(1)
        }
        .font(.system(size: 14, weight: .medium))
        .foregroundColor(.white)
        .padding(.horizontal, 20)
        .frame(height: 46)
        .glassPanel(cornerRadius: 23)
    }
}
