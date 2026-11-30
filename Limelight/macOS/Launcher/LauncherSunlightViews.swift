//
//  LauncherSunlightViews.swift
//  Moonlight for macOS
//
//  The launcher's views for the host's Sunlight companion: pairing with a PIN, the install and download
//  controls of a game, the state over its cover, the games available to install, and the category filter.
//

import SwiftUI

// MARK: - Pairing

/// Shows the PIN to approve on the PC, then the result.
struct SunlightPairingPanel: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var companion: SunlightCompanion

    var body: some View {
        ZStack {
            Color(hex: 0x05050A).opacity(0.45)
                .background(.ultraThinMaterial)
                .onTapGesture {}

            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(Color(hex: 0xFCD34D))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pair with Sunlight")
                            .font(.system(size: 22, weight: .bold))
                        Text(verbatim: subtitle)
                            .font(.system(size: 13))
                            .foregroundColor(.white.opacity(0.65))
                    }
                }
                content
            }
            .padding(28)
            .frame(width: 520, alignment: .leading)
            .glass(RoundedRectangle(cornerRadius: 34, style: .continuous), fill: 0.10, border: 0.26, material: .thinMaterial)
            .shadow(color: .black.opacity(0.55), radius: 45, y: 40)
        }
    }

    private var subtitle: String {
        let name = companion.serverName ?? model.hostLabel
        if let endpoint = companion.endpoint {
            return "\(name) · \(endpoint)"
        }
        return name
    }

    @ViewBuilder
    private var content: some View {
        switch companion.pairing.phase {
        case .requesting(let pin), .waiting(let pin, _, _):
            waiting(pin: pin)
        case .failed(let failure):
            result(symbol: "exclamationmark.triangle.fill", color: .orange, title: String(localized: "Pairing Failed"), message: failure.message, retry: true)
        case .approved:
            if companion.isConnected {
                success
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Approved. Loading the library…")
                }
                .font(.system(size: 14))
            }
        case .idle, .cancelled:
            if companion.isPaired {
                success
            } else if companion.endpoint == nil {
                result(symbol: "magnifyingglass", color: .white, title: String(localized: "Sunlight Wasn't Found"),
                       message: String(localized: "Sunlight wasn't found on the network. Check that it runs on the PC, or type its address in Settings › Machines."), retry: false)
            } else {
                result(symbol: "xmark.circle", color: .white, title: String(localized: "Pairing Cancelled"), message: nil, retry: true)
            }
        }
    }

    private func waiting(pin: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("On the PC, approve this PIN in Sunlight's web page, under Devices, or with this command:")
                .font(.system(size: 14))
                .foregroundColor(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                ForEach(Array(pin.enumerated()), id: \.offset) { _, digit in
                    Text(String(digit))
                        .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                        .frame(width: 58, height: 72)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.10)))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.22)))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("PIN \(pin)"))

            Text(verbatim: "sunlight pair approve \(pin)")
                .font(.system(size: 13, design: .monospaced))
                .textSelection(.enabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.3)))

            HStack {
                ProgressView().controlSize(.small)
                if case .waiting(_, _, let expiresAt) = companion.pairing.phase {
                    TimelineView(.periodic(from: Date(), by: 1)) { context in
                        Text("Waiting for approval · \(remaining(until: expiresAt, now: context.date))")
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundColor(.white.opacity(0.7))
                    }
                } else {
                    Text("Contacting Sunlight…")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.7))
                }
                Spacer()
                GlassButton(title: String(localized: "Cancel"), height: 36) {
                    model.closePairing()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
    }

    private var success: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label {
                Text("This Mac is paired with Sunlight. Games you can install on \(model.hostLabel) now appear in the library.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundColor(LauncherPalette.running)
            }
            .font(.system(size: 14))
            HStack {
                Spacer()
                PrimaryButton(title: String(localized: "Done"), systemImage: nil, height: 36) {
                    model.closePairing()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func result(symbol: String, color: Color, title: String, message: String?, retry: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(color)
            if let message {
                Text(verbatim: message)
                    .font(.system(size: 13.5))
                    .foregroundColor(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                GlassButton(title: String(localized: "Close"), height: 36) {
                    model.closePairing()
                }
                .keyboardShortcut(.cancelAction)
                if retry {
                    PrimaryButton(title: String(localized: "Try Again"), systemImage: nil, height: 36) {
                        companion.dismissPairing()
                        companion.startPairing()
                    }
                }
            }
        }
    }

    private func remaining(until date: Date, now: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(now)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - Game actions

/// Play, Resume and Stop for an installed game; Install, the download's progress, Pause and Cancel for the others.
struct GameActionButtons: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var downloads: SunlightDownloads
    let game: LauncherGame
    var large = false

    var body: some View {
        let state = model.installState(of: game)
        let height: CGFloat = large ? 60 : 32
        VStack(alignment: .leading, spacing: large ? 16 : 12) {
            HStack(spacing: large ? 14 : 10) {
                if model.isRunning(game) {
                    RunningChip(text: String(localized: "Running on \(model.hostLabel)"), height: height)
                    PrimaryButton(title: String(localized: "Resume"), height: height) {
                        model.play(game)
                    }
                    GlassButton(title: large ? String(localized: "Stop the Game") : String(localized: "Stop"), height: height, fontSize: large ? 16 : 13) {
                        model.quit(game)
                    }
                } else if game.isInstalled && state != .uninstalling {
                    PrimaryButton(title: String(localized: "Play"), height: height) {
                        model.play(game)
                    }
                    .help(Text("Start streaming this game"))
                    if state == .updateRequired, model.companion.isConnected {
                        // Greyed when the provider updates the game itself, on the PC.
                        let reason = model.updateUnavailableReason(game)
                        GlassButton(title: String(localized: "Update"), systemImage: "arrow.triangle.2.circlepath", height: height, fontSize: large ? 16 : 13) {
                            model.update(game)
                        }
                        .disabled(reason != nil)
                        .opacity(reason == nil ? 1 : 0.5)
                        .help(reason.map { Text(verbatim: $0) } ?? Text("Update \(game.name) on \(model.hostLabel)"))
                    }
                } else if !state.isBusy {
                    PrimaryButton(title: String(localized: "Install"), systemImage: "arrow.down.to.line", height: height) {
                        model.install(game)
                    }
                    .disabled(!model.can("install", game))
                    .opacity(model.can("install", game) ? 1 : 0.5)
                    .help(model.can("install", game) ? Text("Install this game on \(model.hostLabel), without streaming") : Text("Sunlight can't install this game"))
                }
                if state.isBusy && state != .uninstalling {
                    if model.can("pause", game), state == .downloading || state == .paused {
                        GlassButton(title: state == .paused ? String(localized: "Resume Download") : String(localized: "Pause"),
                                    systemImage: state == .paused ? "play.fill" : "pause.fill", height: height, fontSize: large ? 16 : 13) {
                            model.pauseOrResume(game)
                        }
                    }
                    if model.can("cancel", game) {
                        GlassButton(title: String(localized: "Cancel Installation"), height: height, fontSize: large ? 16 : 13) {
                            model.cancelInstall(game)
                        }
                    }
                }
                if let key = game.sunlightKey {
                    GamePromptButton(prompts: model.companion.prompts, key: key, download: downloads[key], height: height, fontSize: large ? 16 : 13)
                }
                GameMoreButton(model: model, game: game, size: large ? 44 : 32, includesDetails: !large)
            }
            if state.isBusy {
                let key = game.sunlightKey ?? SunlightGameKey(provider: "", id: "")
                DownloadStatusView(state: state, download: downloads[key], dependencies: downloads.dependencies(of: key),
                                   attention: downloads.needsAttention(key), isInstalled: game.isInstalled, large: large)
            } else if state == .updateRequired {
                UpdateRequiredHint(reason: model.updateUnavailableReason(game), large: large)
            }
            if let key = game.sunlightKey {
                GamePromptLine(prompts: model.companion.prompts, key: key, download: downloads[key], large: large)
            }
        }
    }
}

/// Opens the question a provider asks about the game ("Choose Location" while an install waits on it).
struct GamePromptButton: View {
    @ObservedObject var prompts: SunlightPrompts
    let key: SunlightGameKey
    let download: SunlightDownload?
    var height: CGFloat = 32
    var fontSize: CGFloat = 13

    var body: some View {
        if let prompt = prompts.prompt(for: key, download: download) {
            let installing = download?.installState == .installRequested || download?.promptId == prompt.id
            GlassButton(title: installing ? String(localized: "Choose Location") : String(localized: "Answer"),
                        systemImage: installing ? "externaldrive" : "questionmark.circle", height: height, fontSize: fontSize,
                        tint: Color(hex: 0xFCD34D)) {
                prompts.present(prompt.id)
            }
            .help(Text(verbatim: prompt.title))
        }
    }
}

/// The question a provider waits on for the game, under its download.
struct GamePromptLine: View {
    @ObservedObject var prompts: SunlightPrompts
    let key: SunlightGameKey
    let download: SunlightDownload?
    var large = false

    var body: some View {
        if let prompt = prompts.prompt(for: key, download: download) {
            Label(prompt.title, systemImage: "questionmark.bubble")
                .font(.system(size: large ? 13 : 12))
                .foregroundColor(Color(hex: 0xFCD34D))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Update Required", and why Update is greyed when the game's store updates it on the PC.
struct UpdateRequiredHint: View {
    let reason: String?
    var large = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundColor(LauncherPalette.warning)
            Text(verbatim: SunlightFormat.state(.updateRequired))
                .fontWeight(.semibold)
                .foregroundColor(.white)
            if let reason {
                Text(verbatim: reason)
                    .foregroundColor(.white.opacity(0.7))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: large ? 14 : 12))
        // Wraps before the artwork credit at the bottom right of the hero.
        .frame(maxWidth: large ? 520 : 560, alignment: .leading)
    }
}

/// The state of a download, its progress bar, the runtimes installed first for it, and the server's hint
/// (what to do on the PC, or what the download waits on).
struct DownloadStatusView: View {
    let state: SunlightInstallState
    let download: SunlightDownload?
    /// Runtimes the store installs for this game (Steam Linux Runtime), shown here rather than as games.
    var dependencies: [SunlightDownload] = []
    /// Sunlight flagged it with `install.attention`: the store client probably shows a dialog on the PC.
    var attention = false
    /// An `uninstalling` game that isn't installed is a cancelled download being removed.
    var isInstalled = true
    var large = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                if state == .uninstalling {
                    Image(systemName: "trash")
                        .font(.system(size: large ? 13 : 11.5, weight: .semibold))
                }
                Text(verbatim: SunlightFormat.state(state, download: download, isInstalled: isInstalled))
                    .font(.system(size: large ? 14 : 12.5, weight: .semibold))
                if let fraction = download?.progress?.fraction, state == .downloading || state == .paused {
                    Text(verbatim: fraction.formatted(.percent.precision(.fractionLength(0))))
                        .font(.system(size: large ? 14 : 12.5).monospacedDigit())
                        .foregroundColor(.white.opacity(0.75))
                }
                if let text = SunlightFormat.progress(download?.progress), state == .downloading {
                    Text(verbatim: text)
                        .font(.system(size: large ? 13 : 12).monospacedDigit())
                        .foregroundColor(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
            ProgressBar(fraction: state == .downloading || state == .paused ? download?.progress?.fraction : nil)
                .frame(width: large ? 420 : 300)
            ForEach(dependencies, id: \.key) { dependency in
                DependencyLine(download: dependency)
            }
            if attention {
                // The store client doesn't react, whatever the state (an install, a cancel, an uninstall).
                AttentionCallout(title: SunlightFormat.attentionTitle(name: download?.name ?? "", state: state, short: true),
                                 hint: download?.hint?.nonEmpty, large: large)
            } else if let hint = download?.hint, !hint.isEmpty {
                // A confirmation on the PC, or what the download waits on (a runtime installed first, the
                // store client's restart to remove the game).
                let confirm = state == .installRequested
                Label(hint, systemImage: confirm ? "hand.tap" : (state == .uninstalling ? "clock" : "info.circle"))
                    .font(.system(size: large ? 13 : 12))
                    .foregroundColor(confirm ? LauncherPalette.warning : .white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: large ? 520 : 420, alignment: .leading)
            }
        }
    }
}

/// What the store client on the PC waits for (`install.attention`): a box that stands out, with the server's hint.
struct AttentionCallout: View {
    let title: String
    let hint: String?
    var large = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "hand.tap.fill")
                .foregroundColor(LauncherPalette.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.system(size: large ? 13.5 : 12.5, weight: .semibold))
                    .foregroundColor(.white)
                if let hint {
                    Text(verbatim: hint)
                        .font(.system(size: large ? 12.5 : 11.5))
                        .foregroundColor(.white.opacity(0.8))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: large ? 520 : 420, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LauncherPalette.warning.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LauncherPalette.warning.opacity(0.45), lineWidth: 1))
    }
}

/// "Installing Steam Linux Runtime… (prerequisite)" under the game it's installed for, with its progress.
private struct DependencyLine: View {
    let download: SunlightDownload

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "shippingbox")
            Text(verbatim: String(localized: "Installing \(download.name ?? download.id)… (prerequisite)"))
                .lineLimit(1)
                .truncationMode(.middle)
            if let fraction = download.progress?.fraction, download.installState == .downloading || download.installState == .paused {
                Text(verbatim: fraction.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit()
            }
        }
        .font(.system(size: 12))
        .foregroundColor(.white.opacity(0.75))
    }
}

/// A determinate bar, or a sweeping light when the progress is unknown.
struct ProgressBar: View {
    let fraction: Double?

    var body: some View {
        if let fraction {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16))
                    Capsule()
                        .fill(LauncherPalette.accent)
                        .frame(width: max(6, geometry.size.width * fraction))
                }
            }
            .frame(height: 6)
            .animation(.easeOut(duration: 0.4), value: fraction)
        } else {
            SweepBar()
        }
    }
}

// MARK: - Covers

/// Over a cover: the download's progress, or an install mark when the game isn't installed.
struct CoverStateOverlay: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var downloads: SunlightDownloads
    let game: LauncherGame
    var compact = false

    var body: some View {
        let state = model.installState(of: game)
        if state.isBusy {
            let attention = game.sunlightKey.map(downloads.needsAttention) ?? false
            VStack(alignment: .leading, spacing: 5) {
                if !compact {
                    HStack(spacing: 4) {
                        if attention {
                            Image(systemName: "hand.tap.fill")
                                .foregroundColor(LauncherPalette.warning)
                        } else if state == .uninstalling {
                            Image(systemName: "trash")
                        }
                        Text(verbatim: attention ? String(localized: "To Confirm", comment: "On a cover: the store on the PC waits for a click") : label(state))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                } else if attention {
                    Image(systemName: "hand.tap.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(LauncherPalette.warning)
                }
                ProgressBar(fraction: state == .downloading || state == .paused ? downloads[game.sunlightKey!]?.progress?.fraction : nil)
                    .frame(height: 4)
            }
            .foregroundColor(.white)
            .padding(compact ? 4 : 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
        } else if state == .updateRequired {
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.2.circlepath")
                if !compact {
                    Text("Needs Update", comment: "On a cover: the game has an update to install on the PC")
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .font(.system(size: compact ? 8 : 10.5, weight: .bold))
            .foregroundColor(.white)
            .padding(compact ? 4 : 8)
            .frame(maxWidth: .infinity, alignment: compact ? .trailing : .leading)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
            .help(Text("An update is waiting for \(game.name) on \(model.hostLabel)"))
        } else if !game.isInstalled {
            Image(systemName: "arrow.down.to.line")
                .font(.system(size: compact ? 8 : 11, weight: .bold))
                .foregroundColor(.white)
                .frame(width: compact ? 16 : 24, height: compact ? 16 : 24)
                .glass(Circle(), fill: 0.2, border: 0.3)
                .padding(compact ? 3 : 7)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .help(Text("Not installed on \(model.hostLabel)"))
        }
    }

    private func label(_ state: SunlightInstallState) -> String {
        let download = downloads[game.sunlightKey!]
        if state == .downloading, let fraction = download?.progress?.fraction {
            return fraction.formatted(.percent.precision(.fractionLength(0)))
        }
        return SunlightFormat.state(state, download: download, isInstalled: game.isInstalled)
    }
}

extension View {
    /// Dims the cover of a game that isn't installed.
    func notInstalledStyle(_ game: LauncherGame) -> some View {
        saturation(game.isInstalled ? 1 : 0.25)
            .opacity(game.isInstalled ? 1 : 0.7)
    }
}

// MARK: - Available games

/// Games the host could install with Sunlight; without a paired companion, what it would take.
struct AvailableSection: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Available to Install")
                    .font(.system(size: 20, weight: .bold))
                if model.hasCompanion {
                    let count = model.availableGames.count
                    Text(count == 1 ? String(localized: "1 game in \(model.hostLabel)'s library") : String(localized: "\(count) games in \(model.hostLabel)'s library"))
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.62))
                }
            }
            if model.hasCompanion {
                if model.availableGames.isEmpty {
                    Text("Every game of the library is installed.")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.62))
                } else {
                    let columns = max(3, min(7, Int((width + 16) / (150 + 16))))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: columns), alignment: .leading, spacing: 18) {
                        ForEach(model.availableGames) { game in
                            AvailableTile(model: model, artwork: artwork, game: game)
                        }
                    }
                }
            } else {
                SunlightSetupHint(model: model, companion: model.companion)
            }
        }
    }
}

private struct AvailableTile: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var artwork: LauncherArtwork
    let game: LauncherGame

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CoverArt(game: game, artwork: artwork, cornerRadius: 18, titleSize: 18)
                .aspectRatio(2 / 3, contentMode: .fit)
                .notInstalledStyle(game)
                .overlay(alignment: .bottom) {
                    CoverStateOverlay(model: model, downloads: model.companion.downloads, game: game)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .shadow(color: .black.opacity(0.45), radius: 15, y: 14)
            Text(verbatim: game.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            InstallLine(model: model, downloads: model.companion.downloads, game: game)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.openDetail(game)
        }
        .contextMenu {
            GameMenuItems(model: model, game: game)
        }
    }
}

/// "Install" under a cover, or the download's state.
struct InstallLine: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var downloads: SunlightDownloads
    let game: LauncherGame

    var body: some View {
        let state = model.installState(of: game)
        if state.isBusy {
            let attention = game.sunlightKey.map(downloads.needsAttention) ?? false
            Text(verbatim: attention ? String(localized: "Confirm on the PC")
                 : SunlightFormat.state(state, download: game.sunlightKey.flatMap { downloads[$0] }, isInstalled: game.isInstalled))
                .font(.system(size: 12))
                .foregroundColor(attention ? LauncherPalette.warning : LauncherPalette.accent)
                .lineLimit(1)
        } else {
            Button {
                model.install(game)
            } label: {
                Label(String(localized: "Install"), systemImage: "arrow.down.to.line")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .glass(Capsule(), fill: 0.12, border: 0.2)
                    .contentShape(Capsule())
            }
            .buttonStyle(LauncherButtonStyle())
            .disabled(!model.can("install", game))
        }
    }
}

/// Without a paired companion: pair with the one found, or what Sunlight is.
struct SunlightSetupHint: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var companion: SunlightCompanion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: message)
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 620, alignment: .leading)
            if companion.status == .found {
                PrimaryButton(title: String(localized: "Pair with Sunlight…"), systemImage: "link") {
                    model.openPairing()
                }
            } else if companion.isPaired, case .unreachable = companion.status {
                GlassButton(title: String(localized: "Try Again")) {
                    companion.connect()
                }
            } else {
                HStack(spacing: 16) {
                    ForEach(0..<3) { _ in
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.04)))
                            .frame(height: 124)
                            .overlay(alignment: .bottomTrailing) {
                                Label(String(localized: "Install"), systemImage: "arrow.down.to.line")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .padding(.horizontal, 11)
                                    .frame(height: 30)
                                    .glass(Capsule(), fill: 0.12, border: 0.2)
                                    .padding(8)
                            }
                    }
                }
                .opacity(0.4)
            }
        }
    }

    private var message: String {
        switch companion.status {
        case .found:
            return String(localized: "Sunlight runs on \(model.hostLabel). Pair with it to see the games you own, install them in the background and follow their downloads.")
        case .connecting:
            return String(localized: "Connecting to Sunlight…")
        case .unreachable(let reason):
            return String(localized: "Sunlight can't be reached: \(reason)")
        case .connected:
            return String(localized: "Loading Sunlight's library…")
        case .notFound:
            return String(localized: "Install Sunlight next to Sunshine on \(model.hostLabel) to see the games you own there and install them in the background.")
        }
    }
}

// MARK: - Category filter

/// Narrows the library to one of Sunlight's categories or tags.
struct LabelFilterMenu: View {
    @ObservedObject var model: GameLauncherModel

    var body: some View {
        let labels = model.labels
        Menu {
            Button(String(localized: "All Categories")) {
                model.labelFilter = nil
            }
            Divider()
            ForEach(labels.prefix(40), id: \.self) { label in
                Button {
                    model.labelFilter = label
                } label: {
                    if model.labelFilter == label {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(verbatim: label)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease")
                Text(verbatim: model.labelFilter ?? String(localized: "Categories"))
                    .lineLimit(1)
            }
            .font(.system(size: 12.5, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.horizontal, 12)
        .frame(height: 28)
        .glass(Capsule(), fill: model.labelFilter == nil ? 0.10 : 0.24)
        .help(Text("Show only the games of a category or with a tag, from Sunlight"))
    }
}

// MARK: - Companion status

/// The companion's state in a line, for the machines panel and Settings.
enum SunlightStatusText {
    static func text(_ companion: SunlightCompanion) -> String {
        if companion.pairing.isActive {
            return String(localized: "Pairing…")
        }
        switch companion.status {
        case .notFound: return String(localized: "Not found")
        case .found: return String(localized: "Found, not paired")
        case .connecting: return String(localized: "Connecting…")
        case .connected:
            if companion.usesSunshinePairing {
                return String(localized: "Connected through Sunshine pairing")
            }
            if let version = companion.info?.version {
                return String(localized: "Connected · version \(version)")
            }
            return String(localized: "Connected")
        case .unreachable: return String(localized: "Paired, can't be reached")
        }
    }
}

// MARK: - Prompts

/// Shows the provider prompt to answer (feature `prompts`) in a sheet over the launcher.
struct SunlightPromptPresenter: ViewModifier {
    @ObservedObject var prompts: SunlightPrompts
    let hostLabel: String

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { prompts.presented }, set: { _ in
            // The sheet only closes through its buttons, or when the prompt closes.
        })) { prompt in
            SunlightPromptSheet(prompts: prompts, promptID: prompt.id, hostLabel: hostLabel)
        }
    }
}

/// A provider's question, such as which library a game is installed into: its options with their details,
/// the recommended one chosen first, disabled ones greyed with their reason, and Cancel, which aborts the
/// operation that asked. Later puts the question off; the game's page opens it again.
struct SunlightPromptSheet: View {
    @ObservedObject var prompts: SunlightPrompts
    let promptID: String
    let hostLabel: String
    @State private var selection: String?

    var body: some View {
        if let prompt = prompts.prompt(promptID) {
            content(prompt)
                .padding(22)
                .frame(width: 480, alignment: .leading)
                .onAppear { selection = prompt.defaultOption?.id }
                .onChange(of: prompt) { prompt in
                    // Read again after a refusal: an option may have been disabled meanwhile.
                    if selection.flatMap(prompt.option)?.isDisabled != false {
                        selection = prompt.defaultOption?.id
                    }
                }
        }
    }

    private var isBusy: Bool {
        prompts.busyID == promptID
    }

    private func content(_ prompt: SunlightPrompt) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: prompt.promptKind == .confirm ? "questionmark.circle.fill" : "externaldrive.fill.badge.questionmark")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(Color(hex: 0xFCD34D))
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: prompt.title)
                        .font(.system(size: 16, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let message = prompt.message, !message.isEmpty {
                        Text(verbatim: message)
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(verbatim: [prompt.gameName, hostLabel].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
            }

            if prompt.promptKind != .confirm {
                VStack(spacing: 6) {
                    ForEach(prompt.options) { option in
                        PromptOptionRow(option: option, selected: selection == option.id) {
                            selection = option.id
                        }
                        .disabled(isBusy)
                    }
                }
            }

            if let error = prompts.errors[promptID] {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let expires = prompt.expiresAt?.date {
                Text("Without an answer, Sunlight cancels at \(expires.formatted(date: .omitted, time: .shortened)).")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }

            buttons(prompt)
        }
    }

    @ViewBuilder
    private func buttons(_ prompt: SunlightPrompt) -> some View {
        HStack(spacing: 10) {
            Button(String(localized: "Later")) {
                prompts.later()
            }
            .help(Text("Keep the question for later: open it again from the game's page"))
            Spacer()
            if isBusy {
                ProgressView().controlSize(.small)
            }
            if prompt.promptKind == .confirm {
                // The prompt's own options: "cancel" is an answer here.
                let cancel = prompt.option("cancel")
                let others = prompt.options.filter { $0.id != "cancel" }
                if let cancel {
                    Button(cancel.label) { answer(cancel.id) }
                        .keyboardShortcut(.cancelAction)
                        .disabled(isBusy || cancel.isDisabled)
                } else {
                    cancelButton
                }
                ForEach(others) { option in
                    let button = Button(option.label) { answer(option.id) }
                        .disabled(isBusy || option.isDisabled)
                        .help(option.disabledReason.map { Text(verbatim: $0) } ?? Text(verbatim: option.detail ?? ""))
                    if option.id == prompt.defaultOption?.id {
                        button.keyboardShortcut(.defaultAction)
                    } else {
                        button
                    }
                }
            } else {
                cancelButton
                let chosen = selection.flatMap(prompt.option)
                Button(String(localized: "Choose")) {
                    if let chosen {
                        answer(chosen.id)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isBusy || chosen == nil || chosen?.isDisabled == true)
            }
        }
    }

    private var cancelButton: some View {
        Button(String(localized: "Cancel")) {
            Task { await prompts.cancel(promptID) }
        }
        .keyboardShortcut(.cancelAction)
        .disabled(isBusy)
        .help(Text("Cancel the operation that asked"))
    }

    private func answer(_ option: String) {
        Task { await prompts.answer(promptID, option: option) }
    }
}

/// An option of a choice prompt: a radio row with its detail, and why it can't be chosen.
private struct PromptOptionRow: View {
    let option: SunlightPromptOption
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 15))
                    .foregroundColor(selected ? .accentColor : .secondary)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: option.label)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if option.isRecommended {
                            Text("Recommended")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.accentColor))
                        }
                    }
                    if let detail = option.detail, !detail.isEmpty {
                        Text(verbatim: detail)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    if option.isDisabled, let reason = option.disabledReason, !reason.isEmpty {
                        Text(verbatim: reason)
                            .font(.system(size: 12))
                            .foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(selected ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.1)))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(option.isDisabled)
        .opacity(option.isDisabled ? 0.55 : 1)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Attention

/// Under the top bar, on every screen: the downloads Sunlight flagged with `install.attention` (an install, a
/// cancel or an uninstall the store client doesn't react to, probably behind a dialog on the PC) and the
/// questions a provider waits on that aren't shown in their sheet. Each goes when its download changes state
/// or its question closes; Hide puts one away until then.
struct SunlightAttentionBanner: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var downloads: SunlightDownloads
    @ObservedObject var prompts: SunlightPrompts
    @State private var hidden: Set<String> = []

    var body: some View {
        let waiting = downloads.attentionDownloads.filter { !hidden.contains(Self.id($0)) }
        let questions = prompts.open.filter { $0.id != prompts.presentedID && !hidden.contains($0.id) }
        if !waiting.isEmpty || !questions.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(waiting, id: \.key) { download in
                    row(symbol: "hand.tap.fill",
                        title: SunlightFormat.attentionTitle(name: name(of: download), state: download.installState),
                        detail: download.hint?.nonEmpty ?? SunlightFormat.attentionDetail(name: name(of: download), state: download.installState, host: model.hostLabel),
                        action: game(download.key).flatMap { game in
                            model.detailGame?.id == game.id ? nil : (String(localized: "Show"), { model.openDetail(game) })
                        },
                        hide: Self.id(download))
                }
                ForEach(questions) { prompt in
                    row(symbol: "questionmark.bubble.fill", title: prompt.title,
                        detail: prompt.gameName ?? String(localized: "Sunlight asks"),
                        action: (String(localized: "Answer"), { prompts.present(prompt.id) }),
                        hide: prompt.id)
                }
            }
            .padding(14)
            .frame(width: 560, alignment: .leading)
            .glassPanel(cornerRadius: 18)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(LauncherPalette.warning.opacity(0.5), lineWidth: 1))
            .transition(.opacity.combined(with: .offset(y: -6)))
        }
    }

    private func row(symbol: String, title: String, detail: String, action: (String, () -> Void)?, hide: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .foregroundColor(LauncherPalette.warning)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(.white)
                Text(verbatim: detail)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.78))
                    .lineLimit(3)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let action {
                GlassButton(title: action.0, height: 28, fontSize: 12.5, tint: LauncherPalette.warning, action: action.1)
            }
            Button {
                hidden.insert(hide)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Text("Hide until it changes"))
        }
    }

    /// Hidden until the download changes state.
    private static func id(_ download: SunlightDownload) -> String {
        "\(download.provider)/\(download.id)/\(download.state ?? "")"
    }

    private func game(_ key: SunlightGameKey) -> LauncherGame? {
        model.games.first { $0.sunlightKey == key }
    }

    private func name(of download: SunlightDownload) -> String {
        download.name ?? game(download.key)?.name ?? download.id
    }
}
