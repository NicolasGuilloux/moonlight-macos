//
//  HostErrors.swift
//  Shows why a request to the host failed: an alert over the launcher for an action of the user (a launch, a quit,
//  a Sunlight action), with the details and Try Again; a banner for the game list read in the background and for
//  Sunshine's health as Sunlight sees it. And Sunlight's restart of Sunshine (`sunshine_restart`).
//

import AppKit
import SwiftUI

// MARK: - Alert

enum HostAlert {
    /// The alert showing: one at a time, so a failure while one shows isn't stacked (one popup per action).
    private static weak var current: NSAlert?

    static var isShowing: Bool {
        current != nil
    }

    /// Shows the failure over `window` (a sheet), or as a modal alert without one. `restart` is offered when
    /// Sunshine misbehaves and Sunlight can restart it; disabled with Sunlight's reason when it can't now.
    static func present(_ failure: HostFailure, in window: NSWindow?, retry: (() -> Void)?,
                        restart: SunshineRestartAvailability, onRestart: (() -> Void)?) {
        guard current == nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = failure.title
        var info = "\(failure.context)\n\n\(failure.explanation)"
        let offersRestart = failure.suggestsSunshineRestart && restart.isOffered && onRestart != nil
        if offersRestart, let reason = restart.reason {
            info += "\n\n" + String(localized: "Restart Sunshine: \(reason)")
        }
        alert.informativeText = info

        var actions: [NSApplication.ModalResponse: () -> Void] = [:]
        var index = 0
        func add(_ title: String, enabled: Bool = true, _ action: (() -> Void)?) -> NSButton {
            let button = alert.addButton(withTitle: title)
            button.isEnabled = enabled
            if let action {
                actions[NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + index)] = action
            }
            index += 1
            return button
        }
        let retries = failure.canRetry && retry != nil
        if retries {
            _ = add(String(localized: "Try Again"), retry)
        }
        let ok = add(String(localized: "OK"), nil)
        if retries {
            ok.keyEquivalent = "\u{1b}"
        }
        if offersRestart {
            let button = add(String(localized: "Restart Sunshine"), enabled: restart.isEnabled, onRestart)
            button.toolTip = restart.reason
        }
        if !failure.details.isEmpty {
            alert.accessoryView = AlertDetailsView(details: failure.details, alert: alert)
        }
        current = alert
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            current = nil
            // After the sheet is gone, so a restart's confirmation can show.
            DispatchQueue.main.async {
                actions[response]?()
            }
        }
        if let window, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }

    /// Asks a question over `window`: the first button confirms.
    static func confirm(title: String, message: String, confirm: String, in window: NSWindow?, style: NSAlert.Style = .warning,
                        then perform: @escaping () -> Void) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: String(localized: "Cancel"))
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn {
                DispatchQueue.main.async(execute: perform)
            }
        }
        if let window, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }
}

/// "Details", collapsed: the request, the HTTP status, the error and the first bytes of the body, selectable.
private final class AlertDetailsView: NSView {
    private static let width: CGFloat = 380
    private static let textHeight: CGFloat = 132
    private let disclosure = NSButton()
    private let scroll = NSScrollView()
    private weak var alert: NSAlert?

    init(details: String, alert: NSAlert) {
        self.alert = alert
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 22))

        disclosure.bezelStyle = .disclosure
        disclosure.setButtonType(.pushOnPushOff)
        disclosure.title = ""
        disclosure.target = self
        disclosure.action = #selector(toggle)
        disclosure.frame = NSRect(x: 0, y: 2, width: 18, height: 18)
        addSubview(disclosure)

        let label = NSButton(title: String(localized: "Details"), target: self, action: #selector(toggleFromLabel))
        label.isBordered = false
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.alignment = .left
        label.frame = NSRect(x: 20, y: 1, width: 200, height: 20)
        label.sizeToFit()
        addSubview(label)

        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.textHeight))
        text.string = details
        text.isEditable = false
        text.isSelectable = true
        text.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        text.textContainerInset = NSSize(width: 4, height: 4)
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.frame = NSRect(x: 0, y: 28, width: Self.width, height: Self.textHeight)
        scroll.isHidden = true
        addSubview(scroll)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var isFlipped: Bool {
        true
    }

    @objc private func toggleFromLabel() {
        disclosure.state = disclosure.state == .on ? .off : .on
        toggle()
    }

    @objc private func toggle() {
        let expanded = disclosure.state == .on
        scroll.isHidden = !expanded
        setFrameSize(NSSize(width: Self.width, height: expanded ? 28 + Self.textHeight : 22))
        alert?.layout()
    }
}

// MARK: - Model

extension GameLauncherModel {
    /// Shows a failure over the launcher. `relaunch`: what to start again once Sunlight restarted Sunshine.
    func present(_ failure: HostFailure, retry: (() -> Void)? = nil, relaunch: (() -> Void)? = nil) {
        let availability = companion.sunshine.availability(isStreaming: isStreaming)
        let game = failure.action.game
        HostAlert.present(failure, in: alertWindow?(), retry: retry, restart: availability, onRestart: { [weak self] in
            self?.confirmRestartSunshine(relaunchName: relaunch == nil ? nil : game, relaunch: relaunch)
        })
    }

    /// Whether the restart of Sunshine is offered, and can be asked now.
    var sunshineRestart: SunshineRestartAvailability {
        companion.sunshine.availability(isStreaming: isStreaming)
    }

    /// Asks first, then has Sunlight restart Sunshine. Never while this Mac streams (Sunlight refuses too).
    func confirmRestartSunshine(relaunchName: String? = nil, relaunch: (() -> Void)? = nil) {
        let availability = sunshineRestart
        guard availability.isEnabled else {
            if let reason = availability.reason {
                showToast(reason)
            }
            return
        }
        closePanels()
        HostAlert.confirm(title: String(localized: "Restart Sunshine on \(hostLabel)?"),
                          message: String(localized: "No stream is in progress. Sunshine stops for a few seconds, then starts again."),
                          confirm: String(localized: "Restart"), in: alertWindow?()) { [weak self] in
            self?.restartSunshine(relaunchName: relaunchName, relaunch: relaunch)
        }
    }

    private func restartSunshine(relaunchName: String?, relaunch: (() -> Void)?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.companion.restartSunshine()
                self.companion.sunshine.acknowledgeRestart()
                self.showToast(String(localized: "Sunshine restarted"))
                // Sunshine's app list and running app, read again.
                self.onRefresh?()
                if let relaunch, let relaunchName {
                    HostAlert.confirm(title: String(localized: "Sunshine Restarted"),
                                      message: String(localized: "Start \(relaunchName) again on \(self.hostLabel)?"),
                                      confirm: String(localized: "Relaunch \(relaunchName)"), in: self.alertWindow?(),
                                      style: .informational, then: relaunch)
                }
            } catch {
                self.companion.sunshine.acknowledgeRestart()
                self.present(HostFailure.classify(error, action: .restartSunshine, host: self.hostLabel), retry: { [weak self] in
                    self?.restartSunshine(relaunchName: relaunchName, relaunch: relaunch)
                })
            }
        }
    }
}

// MARK: - Panel

extension GameLauncherPanel {
    /// What a launch was for, kept from its start: the window's close forgets the Sunlight game it streamed.
    struct LaunchContext {
        var name: String
        var retry: () -> Void
    }

    /// Records the launch's name and how to start it again.
    func launchContext(for app: TemporaryApp) -> LaunchContext {
        let model = model
        let name = launchingGameName(for: app)
        if app === model.sunlightApp, let game = model.game(model.sunlightStreamGameID) {
            return LaunchContext(name: name) { [weak model] in model?.play(game) }
        }
        if app === model.sunlightApp, let shortcut = model.sunlightStreamShortcut {
            return LaunchContext(name: name) { [weak model] in model?.launchWithSunlight(shortcut, name: name, gameID: nil) }
        }
        return LaunchContext(name: name) { [weak self] in self?.onPlay?(app) }
    }

    /// A GameStream request of the launch failed (Sunshine's empty reply, a status code, the network…): the stream
    /// window closed, and the launcher says why.
    @objc func launchDidFail(_ diagnosis: GameStreamDiagnosis, app: TemporaryApp) {
        launchDidEnd()
        let context = lastLaunch ?? launchContext(for: app)
        let action: HostAction = diagnosis.reply.request == "/resume" ? .resume(context.name) : .launch(context.name)
        let failure = diagnosis.hostFailure(action: action, host: model.hostLabel)
        model.present(failure, retry: context.retry, relaunch: context.retry)
    }

    /// The game ended before it was on screen (Steam not answering, a start timeout, a game that quit): the
    /// loading screen closed the stream window, and the launcher says why.
    func gameDidNotStart(_ failure: SunlightLaunchFailure, app: TemporaryApp) {
        launchDidEnd()
        let context = lastLaunch ?? launchContext(for: app)
        let failure = HostFailure.gameDidNotStart(failure, action: .launch(context.name), host: model.hostLabel)
        model.present(failure, retry: context.retry)
    }

    /// A connection stage of the stream failed, such as the RTSP handshake.
    @objc func streamStageDidFail(_ stage: String, code: Int32, app: TemporaryApp) {
        launchDidEnd()
        let context = lastLaunch ?? launchContext(for: app)
        let failure = HostFailure.streamStage(stage, code: Int(code), action: .stream(context.name), host: model.hostLabel)
        model.present(failure, retry: context.retry)
    }

    /// Sunshine's quit failed, or the game still runs.
    @objc func quitDidFail(_ diagnosis: GameStreamDiagnosis, app: TemporaryApp, retry: @escaping () -> Void) {
        let failure = diagnosis.hostFailure(action: .quit(runningGameName(for: app)), host: model.hostLabel)
        model.present(failure, retry: retry)
    }

    /// The game list couldn't be read, though the PC answers (nil: it was read). Shown as a banner over the
    /// games already known, or instead of the library without any.
    @objc func setGameListFailure(_ diagnosis: GameStreamDiagnosis?, retry: (() -> Void)?) {
        let failure = diagnosis?.hostFailure(action: .gameList, host: model.hostLabel)
        if model.hostIssue != failure {
            model.hostIssue = failure
        }
        model.hostIssueRetry = retry
    }

    /// The game list's failure instead of the library, when no game is known.
    @objc func showGameListFailureStatus() {
        guard let failure = model.hostIssue else { return }
        let model = model
        showStatus(symbol: "exclamationmark.triangle", title: String(localized: "Couldn't Load the Games"),
                   message: "\(failure.title). \(failure.explanation)",
                   primaryTitle: failure.canRetry ? String(localized: "Try Again") : nil, primary: model.hostIssueRetry,
                   secondaryTitle: String(localized: "Details…"), secondary: { [weak model] in model?.presentHostIssue() })
    }
}

extension GameLauncherModel {
    /// The game list's failure, as an alert with its details.
    func presentHostIssue() {
        guard let hostIssue else { return }
        present(hostIssue, retry: hostIssueRetry)
    }
}

// MARK: - Banner

/// Over the library: the game list that couldn't be read, Sunshine unwell as Sunlight sees it, or its restart.
struct HostHealthBanner: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var health: SunshineHealth
    /// Hidden until the issue changes.
    @State private var hidden: String?

    var body: some View {
        if let row = self.row, row.id != hidden {
            HStack(alignment: .center, spacing: 12) {
                if row.isProgress {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 24)
                } else {
                    Image(systemName: row.symbol)
                        .font(.system(size: 18))
                        .foregroundColor(LauncherPalette.warning)
                        .frame(width: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: row.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                    Text(verbatim: row.detail)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.78))
                        .lineLimit(3)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                ForEach(row.actions.indices, id: \.self) { index in
                    let action = row.actions[index]
                    GlassButton(title: action.title, height: 28, fontSize: 12.5, tint: LauncherPalette.warning, action: action.perform)
                        .disabled(!action.isEnabled)
                        .opacity(action.isEnabled ? 1 : 0.5)
                        .help(action.help.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
                }
                if !row.isProgress {
                    Button {
                        hidden = row.id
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
            .padding(14)
            .frame(width: 560, alignment: .leading)
            .glassPanel(cornerRadius: 18)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(LauncherPalette.warning.opacity(0.5), lineWidth: 1))
            .transition(.opacity.combined(with: .offset(y: -6)))
        }
    }

    private struct Action {
        var title: String
        var isEnabled = true
        var help: String?
        var perform: () -> Void
    }

    private struct Row {
        var id: String
        var symbol = "exclamationmark.triangle.fill"
        var title: String
        var detail: String
        var isProgress = false
        var actions: [Action] = []
    }

    private var restartAction: Action? {
        let availability = model.sunshineRestart
        guard availability.isOffered else { return nil }
        return Action(title: String(localized: "Restart Sunshine"), isEnabled: availability.isEnabled, help: availability.reason) {
            model.confirmRestartSunshine()
        }
    }

    private var row: Row? {
        if health.isEnabled, health.restart == .restarting || health.status?.state == .restarting {
            return Row(id: "restarting", title: String(localized: "Restarting Sunshine…"),
                       detail: String(localized: "Sunlight restarts Sunshine on \(model.hostLabel). Games can start again once it's back."),
                       isProgress: true)
        }
        if let issue = model.hostIssue {
            var actions = [Action(title: String(localized: "Details…")) { model.presentHostIssue() }]
            if issue.canRetry, let retry = model.hostIssueRetry {
                actions.append(Action(title: String(localized: "Try Again"), perform: retry))
            }
            if issue.suggestsSunshineRestart, let restart = restartAction {
                actions.append(restart)
            }
            return Row(id: "games/\(issue.title)/\(issue.details)", title: String(localized: "Couldn't Load the Games"),
                       detail: "\(issue.title). \(issue.explanation)", actions: actions)
        }
        if health.isUnwell, let status = health.status {
            let title = status.state == .down ? String(localized: "Sunshine Isn't Running") : String(localized: "Sunshine Isn't Responding Properly")
            let detail = status.reason?.nonEmpty ?? String(localized: "Games may not start on \(model.hostLabel) until Sunshine is restarted.")
            return Row(id: "health/\(status.state.rawValue)/\(status.reasonCode ?? "")", title: title, detail: detail,
                       actions: restartAction.map { [$0] } ?? [])
        }
        return nil
    }
}

/// Sunshine's state in the host's details, with its restart (`sunshine_restart`).
struct SunshineHealthRow: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var health: SunshineHealth

    var body: some View {
        if health.isEnabled {
            HStack(spacing: 8) {
                Text(verbatim: "Sunshine")
                    .foregroundColor(.white.opacity(0.68))
                Spacer()
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                Text(verbatim: stateText)
                    .lineLimit(1)
                    .help(health.status?.reason.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
                let availability = model.sunshineRestart
                Button(String(localized: "Restart…")) {
                    model.confirmRestartSunshine()
                }
                .buttonStyle(.plain)
                .foregroundColor(availability.isEnabled ? LauncherPalette.accent : .white.opacity(0.35))
                .disabled(!availability.isEnabled)
                .help(availability.reason.map { Text(verbatim: $0) } ?? Text("Restart Sunshine on the PC"))
            }
        }
    }

    private var stateText: String {
        switch health.status?.state {
        case .ok: return String(localized: "Working")
        case .unhealthy: return String(localized: "Not responding properly")
        case .down: return String(localized: "Stopped")
        case .restarting: return String(localized: "Restarting…")
        case .unknown, nil: return String(localized: "Unknown")
        }
    }

    private var color: Color {
        switch health.status?.state {
        case .ok: return .green
        case .unhealthy: return LauncherPalette.warning
        case .down: return .red
        case .restarting: return LauncherPalette.accent
        case .unknown, nil: return .gray
        }
    }
}
