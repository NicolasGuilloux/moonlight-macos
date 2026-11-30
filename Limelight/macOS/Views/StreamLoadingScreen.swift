//
//  StreamLoadingScreen.swift
//  Moonlight for macOS
//
//  The loading screen of the stream window: the game's artwork, its name and the launch's steps, over the
//  stream that already runs underneath. It fades out once Sunlight detected the game on screen
//  (SunlightStreamReadiness), so the PC's desktop, Steam or a launcher never show. When Sunlight can't tell, it
//  offers Show Stream (or a gamepad's A); Cancel is also on B. StreamViewController keeps the input from the host
//  while it's up.
//

import AppKit
import Combine
import GameController
import SwiftUI

final class StreamLoadingModel: ObservableObject {
    @Published fileprivate(set) var phase: StreamLoadingPhase = .connecting
    /// Why Show Stream is offered, nil while it isn't.
    @Published fileprivate(set) var offer: StreamRevealOffer?
    /// The probe that saw the game, and the ones Sunlight tried.
    @Published fileprivate(set) var detection: SunlightReadyDetection?
    @Published fileprivate(set) var readyReason: String?
    /// A gamepad is connected: the buttons show its A and B.
    @Published fileprivate(set) var hasGamepad = false
    let mode: StreamRevealMode
    let game: LauncherGame?
    let artwork: LauncherArtwork
    let gameName: String
    let hostLabel: String
    let hostAddress: String?
    let started: Date
    /// The desktop or Big Picture: opened, not launched.
    let isShortcut: Bool
    fileprivate var cancel: () -> Void = {}
    fileprivate var showStream: () -> Void = {}

    /// Sunlight stopped waiting (or the game ended): nothing more will come on its own.
    var offerEndsTheWait: Bool {
        offer == .notDetected || offer == .gameStopped
    }

    init(mode: StreamRevealMode, game: LauncherGame?, artwork: LauncherArtwork, gameName: String, hostLabel: String,
         hostAddress: String?, started: Date, isShortcut: Bool) {
        self.mode = mode
        self.isShortcut = isShortcut
        self.game = game
        self.artwork = artwork
        self.gameName = gameName
        self.hostLabel = hostLabel
        self.hostAddress = hostAddress
        self.started = started
    }
}

@objc(StreamLoadingScreen)
final class StreamLoadingScreen: NSObject {
    /// Fills the stream view, above the picture. Laid out with Auto Layout by StreamViewController.
    @objc let view: NSView
    /// The stream shows: StreamViewController gives the input to the host. Called once, on the main queue.
    @objc var onReveal: (() -> Void)?
    /// Cancel: drops the game queued in Sunlight and closes the stream, like the launcher's Cancel.
    @objc var onCancel: (() -> Void)?

    private let model: StreamLoadingModel
    private var state: StreamReadiness
    private weak var companion: SunlightCompanion?
    private let key: SunlightGameKey?
    private var sessionsObserver: AnyCancellable?
    private var timer: Timer?
    private var lastPoll: Date?
    /// The game's session was seen: its end, before the game was ready, ends the wait.
    private var sawSession = false
    private var revealed = false
    /// Gamepad buttons held at the last tick, to act on their release (so the press never reaches the game).
    private var heldButtons: Set<String> = []

    /// `key`: the Sunlight game the stream waits for, nil for a stream that shows with its first frame.
    init(mode: StreamRevealMode, key: SunlightGameKey?, companion: SunlightCompanion?, game: LauncherGame?,
         artwork: LauncherArtwork, gameName: String, hostLabel: String, hostAddress: String?) {
        let now = Date()
        state = StreamReadiness(mode: mode)
        self.key = mode == .firstFrame ? nil : key
        self.companion = companion
        model = StreamLoadingModel(mode: mode, game: game, artwork: artwork, gameName: gameName, hostLabel: hostLabel,
                                   hostAddress: hostAddress, started: now, isShortcut: key?.provider == SunlightShortcuts.provider)
        let hostingView = NSHostingView(rootView: StreamLoadingView(model: model))
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        hostingView.wantsLayer = true
        view = hostingView
        super.init()
        model.cancel = { [weak self] in
            self?.onCancel?()
        }
        model.showStream = { [weak self] in
            _ = self?.showStreamIfOffered()
        }
        NSLog("Moonshine: loading screen for %@, mode %@", gameName, "\(mode)")
        if let key = self.key, let session = companion?.activeSession(for: key) {
            sawSession = true
            state.session(session, at: now)
        }
    }

    /// Whether the stream shows (or is fading in).
    @objc var isRevealed: Bool {
        revealed
    }

    /// Starts following the game, once the view is on screen.
    @objc func start() {
        guard timer == nil, !revealed else { return }
        if let companion, let key {
            // `game.started`, `game.ready` and the sessions read again all land in the companion's sessions,
            // which keeps the active ones only.
            sessionsObserver = companion.$sessions
                .dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] sessions in
                    self?.sessionsDidChange(sessions, key: key)
                }
        }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Moonlight's connection is up; the first frame follows.
    @objc func streamDidConnect() {
        update { $0.connected(at: Date()) }
    }

    /// The decoder showed the stream's first frame.
    @objc func firstFrameDidArrive() {
        update { $0.firstFrame(at: Date()) }
    }

    /// Show Stream, from its button, a gamepad's A or Return. False when it isn't offered.
    @objc func showStreamIfOffered() -> Bool {
        guard !revealed, state.offer(at: Date()) != nil else { return false }
        update { $0.showStream(at: Date()) }
        return true
    }

    /// The stream window closes.
    @objc func stop() {
        timer?.invalidate()
        timer = nil
        sessionsObserver = nil
    }

    private func sessionsDidChange(_ sessions: [String: SunlightSession], key: SunlightGameKey) {
        let now = Date()
        if let session = sessions.values.first(where: { $0.key == key && $0.isActive }) {
            sawSession = true
            update { $0.session(session, at: now) }
        } else if sawSession {
            update { $0.gameStopped(at: now) }
        }
    }

    private func tick() {
        let now = Date()
        update { _ in }
        readGamepads()
        guard !revealed, state.waitsForGame, !revealed, let companion, companion.isConnected else { return }
        if lastPoll.map({ now.timeIntervalSince($0) >= StreamRevealTiming.pollInterval }) ?? true {
            lastPoll = now
            companion.refreshSessions()
        }
    }

    private func update(_ change: (inout StreamReadiness) -> Void) {
        guard !revealed else { return }
        change(&state)
        let now = Date()
        let offer = state.offer(at: now)
        if model.phase != state.phase || model.offer != offer || model.detection != state.detection || model.readyReason != state.readyReason {
            withAnimation(.easeOut(duration: 0.2)) {
                model.phase = state.phase
                model.offer = offer
                model.detection = state.detection
                model.readyReason = state.readyReason
            }
        }
        if state.shouldReveal(at: now) {
            NSLog("Moonshine: stream shown %.1f s after its first frame, %.1f s after the launch (%@)",
                  now.timeIntervalSince(state.firstFrameAt ?? now), now.timeIntervalSince(model.started), state.revealDescription)
            reveal()
        }
    }

    /// A gamepad's B cancels and its A shows the stream when offered, on release. Polled, so the controller
    /// driver keeps its own handlers.
    private func readGamepads() {
        let pads = GCController.controllers().compactMap(\.extendedGamepad)
        if model.hasGamepad != !pads.isEmpty {
            model.hasGamepad = !pads.isEmpty
        }
        var held: Set<String> = []
        for pad in pads {
            if pad.buttonA.isPressed { held.insert("A") }
            if pad.buttonB.isPressed { held.insert("B") }
        }
        let released = heldButtons.subtracting(held)
        heldButtons = held
        if released.contains("B") {
            NSLog("Moonshine: loading screen cancelled from a gamepad")
            onCancel?()
        } else if released.contains("A") {
            _ = showStreamIfOffered()
        }
    }

    private func reveal() {
        revealed = true
        stop()
        onReveal?()
        let view = self.view
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = StreamRevealTiming.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            view.animator().alphaValue = 0
        }, completionHandler: {
            view.removeFromSuperview()
        })
    }
}

// MARK: - View

struct StreamLoadingView: View {
    @ObservedObject var model: StreamLoadingModel

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let compact = size.width < 560 || size.height < 380

            ZStack {
                Color.black
                HeroArt(game: model.game, artwork: model.artwork)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .blur(radius: 24, opaque: true)
                Color(hex: 0x05050A).opacity(0.62)
                LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)

                HStack(alignment: .center, spacing: compact ? 18 : 30) {
                    if let game = model.game, !compact {
                        CoverArt(game: game, artwork: model.artwork, cornerRadius: 20, titleSize: 18, logoFree: true)
                            .frame(width: 160, height: 240)
                            .shadow(color: .black.opacity(0.55), radius: 24, y: 18)
                    }
                    details(compact: compact)
                }
                .padding(compact ? 20 : 32)
                .frame(maxWidth: max(0, min(640, size.width - 32)))
            }
            .frame(width: size.width, height: size.height)
            // Clicks stay on the loading screen: the stream gets none until it shows.
            .contentShape(Rectangle())
            .onTapGesture {}
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func details(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 14) {
            VStack(alignment: .leading, spacing: 4) {
                TimelineView(.periodic(from: model.started, by: 1)) { context in
                    Text("Launching on \(model.hostLabel) · \(elapsed(at: context.date))")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundColor(.white.opacity(0.7))
                }
                Text(verbatim: model.gameName)
                    .font(.system(size: compact ? 20 : 28, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.5), radius: 10, y: 3)
                Text(verbatim: headline)
                    .font(.system(size: compact ? 15 : 17, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                    .id(headline)
                    .transition(.opacity)
            }

            VStack(alignment: .leading, spacing: 11) {
                step(.connecting, text: connectingText)
                step(.starting, text: String(localized: "Launching \(model.gameName)"))
                if model.mode != .firstFrame {
                    finishingStep
                }
            }

            if !model.offerEndsTheWait {
                SweepBar()
                    .frame(maxWidth: 360)
                    .padding(.top, 4)
            }

            if let offer = model.offer {
                offerNote(offer)
                    .transition(.opacity)
            }

            HStack(spacing: 10) {
                Spacer(minLength: 12)
                if model.offer != nil {
                    GlassButton(title: String(localized: "Show Stream"), systemImage: model.hasGamepad ? "a.circle" : "play.rectangle",
                                height: 36) {
                        model.showStream()
                    }
                    .transition(.opacity)
                }
                GlassButton(title: String(localized: "Cancel"), systemImage: model.hasGamepad ? "b.circle" : nil, height: 36) {
                    model.cancel()
                }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Waiting for the game's window, or what Sunlight detected, or that it gave up.
    @ViewBuilder
    private var finishingStep: some View {
        let waiting = model.isShortcut ? String(localized: "Opening the screen") : String(localized: "Waiting for the game's window")
        if model.readyReason != nil, StreamReadiness.isDetection(model.readyReason) {
            stepRow(icon: .done, text: detectedText ?? waiting)
        } else if model.offerEndsTheWait {
            stepRow(icon: .warning, text: waiting)
        } else {
            step(.finishing, text: waiting)
        }
    }

    /// What saw the game: the detection's probe, else the ready reason.
    private var detectedText: String? {
        guard let kind = model.detection?.matched ?? model.readyReason else { return nil }
        switch kind {
        case "fullscreen": return String(localized: "Full screen window detected")
        case "window": return String(localized: "Game window detected")
        case "image": return String(localized: "Game screen detected")
        case "log": return String(localized: "Game signal detected in its log")
        case "command": return String(localized: "Game signal detected")
        case "immediate", "ready": return nil
        default: return model.detection?.label ?? String(localized: "Game detected")
        }
    }

    @ViewBuilder
    private func offerNote(_ offer: StreamRevealOffer) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: offerText(offer))
                .font(.system(size: 13.5, weight: .medium))
                .foregroundColor(.white.opacity(0.92))
            if offer == .notDetected, let tried = triedText {
                Text(verbatim: tried)
                    .font(.system(size: 12.5))
                    .foregroundColor(.white.opacity(0.6))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 4)
    }

    private func offerText(_ offer: StreamRevealOffer) -> String {
        switch offer {
        case .notDetected:
            return String(localized: "The game wasn't detected in full screen.")
        case .noAnswer:
            return String(localized: "Sunlight hasn't said the game is ready yet.")
        case .oldServer:
            return String(localized: "This Sunlight can't tell when the game is on screen. Update Sunlight on the PC to show it automatically.")
        case .gameStopped:
            return String(localized: "The game stopped on the PC.")
        }
    }

    /// The probes Sunlight tried, when it says.
    private var triedText: String? {
        let names = (model.detection?.tried ?? []).map { kind -> String in
            switch kind {
            case "fullscreen": return String(localized: "full screen")
            case "window": return String(localized: "window")
            case "image": return String(localized: "image")
            case "log": return String(localized: "log")
            case "command": return String(localized: "command")
            default: return kind
            }
        }
        guard !names.isEmpty, let list = ListFormatter.localizedString(byJoining: names).nonEmpty else { return nil }
        return String(localized: "Tried: \(list)")
    }

    /// The active step, in a word (the same as the iOS app).
    private var headline: String {
        switch model.phase {
        case .connecting:
            return String(localized: "Connecting…")
        case .starting:
            return model.isShortcut ? String(localized: "Opening…") : String(localized: "Starting the game…")
        case .finishing:
            if model.offer == .notDetected {
                return String(localized: "Game not detected")
            }
            if model.offer == .gameStopped {
                return String(localized: "Game stopped")
            }
            return String(localized: "Almost ready…")
        }
    }

    private var connectingText: String {
        if let address = model.hostAddress {
            return String(localized: "Connecting to \(model.hostLabel) (\(address))")
        }
        return String(localized: "Connecting to \(model.hostLabel)")
    }

    private func elapsed(at date: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(model.started)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private enum StepIcon {
        case done, active, pending, warning
    }

    @ViewBuilder
    private func step(_ step: StreamLoadingPhase, text: String) -> some View {
        stepRow(icon: model.phase > step ? .done : (model.phase == step ? .active : .pending), text: text)
    }

    @ViewBuilder
    private func stepRow(icon: StepIcon, text: String) -> some View {
        HStack(spacing: 10) {
            Group {
                switch icon {
                case .done:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundColor(LauncherPalette.running)
                case .active:
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.8)
                case .pending:
                    Circle()
                        .strokeBorder(Color.white.opacity(0.3), lineWidth: 2)
                case .warning:
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundColor(.orange)
                }
            }
            .frame(width: 18, height: 18)
            Text(verbatim: text)
                .lineLimit(1)
        }
        .font(.system(size: 14))
        .foregroundColor(icon == .done ? .white.opacity(0.7) : (icon == .pending ? .white.opacity(0.5) : .white))
    }
}
