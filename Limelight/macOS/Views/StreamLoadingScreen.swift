//
//  StreamLoadingScreen.swift
//  Moonlight for macOS
//
//  The loading screen of the stream window: the game's artwork, its name and the launch's steps, over the
//  stream that already runs underneath. It fades out once Sunlight detected the game on screen
//  (SunlightStreamReadiness), so the PC's desktop, Steam or a launcher never show. When Sunlight can't tell, it
//  offers Show Stream (or a gamepad's A); Cancel is also on B. A game that ends before it's on screen (Steam not
//  answering, a start timeout, a game that quits) closes the stream, and the launcher says why. StreamViewController
//  keeps the input from the host while it's up.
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
    /// What Steam waits for on the PC (a licence agreement...), in Sunlight's words.
    @Published fileprivate(set) var attention: String?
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
    /// The game ended before it was on screen: closes the stream window. Called once, on the main queue, before
    /// `onGameFailed`.
    @objc var onClose: (() -> Void)?
    /// Why the game ended before it was on screen, for the launcher's alert.
    var onGameFailed: ((SunlightLaunchFailure) -> Void)?
    /// Shown with Show Stream, the launch failed: a small banner to lay over the stream, which stays open.
    @objc var onShowBanner: ((NSView) -> Void)?

    private let model: StreamLoadingModel
    private var state: StreamReadiness
    private weak var companion: SunlightCompanion?
    private let key: SunlightGameKey?
    private var sessionsObserver: AnyCancellable?
    private var endedObserver: AnyCancellable?
    /// The ended sessions known when the screen opened: only the ones after are this launch's.
    private var knownEnded: Set<String>
    /// When the game's session left GET /v1/sessions without its `game.stopped`.
    private var goneAt: Date?
    /// The stream ended while waiting: until then, Sunlight may still say the game failed.
    private var terminationDeadline: Date?
    private var terminationCompletion: ((Bool) -> Void)?
    private var failed = false
    /// The launch failed after Show Stream: the alert waits for the stream window to close.
    private var pendingFailure: SunlightLaunchFailure?
    private var timer: Timer?
    private var lastPoll: Date?
    /// The game's session was seen: its end, before the game was ready, ends the wait.
    private var sawSession = false
    private var revealed = false
    /// The user showed the stream (Show Stream) before Sunlight saw the game: until it's seen, or ran long enough,
    /// a failed launch still closes the window with the reason.
    private var watchesAfterReveal = false
    /// Gamepad buttons held at the last tick, to act on their release (so the press never reaches the game).
    private var heldButtons: Set<String> = []

    /// `key`: the Sunlight game the stream waits for, nil for a stream that shows with its first frame.
    init(mode: StreamRevealMode, key: SunlightGameKey?, companion: SunlightCompanion?, game: LauncherGame?,
         artwork: LauncherArtwork, gameName: String, hostLabel: String, hostAddress: String?) {
        let now = Date()
        state = StreamReadiness(mode: mode)
        self.key = mode == .firstFrame ? nil : key
        self.companion = companion
        knownEnded = Set(companion?.endedSessions.keys.map { $0 } ?? [])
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
            // `game.stopped` says why the game ended, which GET /v1/sessions can't once it's gone.
            endedObserver = companion.$endedSessions
                .dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] ended in
                    self?.endedDidChange(ended, key: key)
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

    /// The stream window closes (the user closed it, or the stream ended): a failure kept while the user watched
    /// the stream is told now.
    @objc func streamWindowWillClose() {
        stop()
        if let failure = pendingFailure {
            pendingFailure = nil
            NSLog("Moonshine: the stream closed, telling why the game stopped")
            onGameFailed?(failure)
        }
    }

    /// Stops following the game.
    @objc func stop() {
        watchesAfterReveal = false
        timer?.invalidate()
        timer = nil
        sessionsObserver = nil
        endedObserver = nil
    }

    /// Sunshine ended the stream while the screen waited for the game, as when the game fails to start. Sunlight
    /// gets a moment to say why: `completion(true)` once the screen closed with the game's failure, `false` to
    /// close the window without a word.
    @objc func streamDidEndWhileWaiting(_ completion: @escaping (Bool) -> Void) {
        guard !revealed || watchesAfterReveal, !failed, state.waitsForGame, key != nil, let companion, companion.isConnected else {
            completion(false)
            return
        }
        NSLog("Moonshine: the stream ended while waiting for the game, waiting for Sunlight's reason")
        terminationCompletion = completion
        terminationDeadline = Date().addingTimeInterval(StreamRevealTiming.terminationGrace)
        companion.refreshSessions()
    }

    private func sessionsDidChange(_ sessions: [String: SunlightSession], key: SunlightGameKey) {
        let now = Date()
        if revealed {
            // Shown by the user: the game's progress still matters until it's seen or ran long enough.
            if let session = sessions.values.first(where: { $0.key == key && $0.isActive }) {
                sawSession = true
                goneAt = nil
                state.session(session, at: now)
                finishWatchingIfSafe(at: now)
            } else if sawSession, goneAt == nil {
                goneAt = now
            }
            return
        }
        if let session = sessions.values.first(where: { $0.key == key && $0.isActive }) {
            sawSession = true
            goneAt = nil
            update { $0.session(session, at: now) }
        } else if sawSession, goneAt == nil {
            // Its `game.stopped`, which says why, may follow: tick() waits for it a moment.
            goneAt = now
        }
    }

    private func endedDidChange(_ ended: [String: SunlightSession], key: SunlightGameKey) {
        let new = ended.filter { !knownEnded.contains($0.key) }
        knownEnded.formUnion(new.keys)
        guard let session = new.values.first(where: { $0.key == key }) else { return }
        NSLog("Moonshine: %@ ended while loading (%@, %@)", session.name ?? key.id, session.endReason ?? "?",
              session.errorCode ?? "no code")
        if revealed {
            // Shown by the user: a failed launch (nobody answered Steam, a start timeout...) or a game that closed
            // right away is still a failure; a game played and quit, or stopped, isn't.
            sawSession = false
            goneAt = nil
            state.gameEnded(session, at: Date())
            if let failure = state.failure {
                fail(failure)
            } else {
                finishWatching("the game ended (\(session.endReason ?? "?")) after it was shown")
            }
            return
        }
        // Its end is known: its disappearance from GET /v1/sessions says nothing more (a stopped game isn't a failure).
        sawSession = false
        goneAt = nil
        update { $0.gameEnded(session, at: Date()) }
    }

    private func tick() {
        let now = Date()
        if revealed {
            // Shown by the user: only the game's end and the stream's are followed, never the gamepad.
            tickAfterReveal(at: now)
            return
        }
        let goneAt = self.goneAt
        update { state in
            if let goneAt, now.timeIntervalSince(goneAt) >= StreamRevealTiming.endEventGrace {
                state.gameEnded(nil, at: now)
            }
        }
        expireTermination(at: now)
        readGamepads()
        guard !revealed, state.waitsForGame, !revealed, let companion, companion.isConnected else { return }
        if lastPoll.map({ now.timeIntervalSince($0) >= StreamRevealTiming.pollInterval }) ?? true {
            lastPoll = now
            companion.refreshSessions()
        }
    }

    private func update(_ change: (inout StreamReadiness) -> Void) {
        guard !revealed, !failed else { return }
        change(&state)
        if let failure = state.failure {
            fail(failure)
            return
        }
        let now = Date()
        let offer = state.offer(at: now)
        if model.phase != state.phase || model.offer != offer || model.detection != state.detection
            || model.readyReason != state.readyReason || model.attention != state.attention {
            if state.attention != model.attention {
                NSLog("Moonshine: Steam waits on the PC (%@): %@", state.attentionDetail ?? "?", state.attention ?? "answered")
            }
            withAnimation(.easeOut(duration: 0.2)) {
                model.phase = state.phase
                model.offer = offer
                model.detection = state.detection
                model.readyReason = state.readyReason
                model.attention = state.attention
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

    private func tickAfterReveal(at now: Date) {
        if let goneAt, now.timeIntervalSince(goneAt) >= StreamRevealTiming.endEventGrace {
            self.goneAt = nil
            state.gameEnded(nil, at: now)
            if let failure = state.failure {
                fail(failure)
            } else {
                finishWatching("the game's session is gone after it was shown")
            }
            return
        }
        finishWatchingIfSafe(at: now)
        guard watchesAfterReveal else { return }
        expireTermination(at: now)
        if let companion, companion.isConnected,
           lastPoll.map({ now.timeIntervalSince($0) >= StreamRevealTiming.shownPollInterval }) ?? true {
            lastPoll = now
            companion.refreshSessions()
        }
    }

    /// Shown by the user, and Sunlight saw the game or it ran long enough: its end is no longer a failed launch.
    private func finishWatchingIfSafe(at now: Date) {
        guard watchesAfterReveal, !state.launchMayStillFail(at: now) else { return }
        finishWatching(state.detectedAt != nil ? "Sunlight saw the game after it was shown" : "the game ran after it was shown")
    }

    /// Stops following the launch after Show Stream; a stream that ended meanwhile closes without a word.
    private func finishWatching(_ reason: String) {
        NSLog("Moonshine: launch followed until %@", reason)
        let completion = terminationCompletion
        terminationCompletion = nil
        terminationDeadline = nil
        stop()
        completion?(false)
    }

    private func expireTermination(at now: Date) {
        guard let deadline = terminationDeadline, now >= deadline, !failed else { return }
        NSLog("Moonshine: Sunlight said nothing about the game after the stream ended")
        let completion = terminationCompletion
        terminationCompletion = nil
        terminationDeadline = nil
        completion?(false)
    }

    /// The game ended before it was on screen: the window closes and the launcher shows why. Shown with Show Stream,
    /// the stream stays open with a banner, and the launcher says why once it closes.
    private func fail(_ failure: SunlightLaunchFailure) {
        failed = true
        stop()
        NSLog("Moonshine: the game didn't start (%@, %@): %@", failure.endReason ?? "gone", failure.code ?? "no code",
              failure.message ?? "no message")
        let completion = terminationCompletion
        terminationCompletion = nil
        terminationDeadline = nil
        if failure.waitsForTheStreamToClose {
            pendingFailure = failure
            onShowBanner?(StreamStoppedBanner.makeView(failure))
            // The stream already ended: it closes, and the alert follows.
            completion?(false)
            return
        }
        onClose?()
        onGameFailed?(failure)
        completion?(true)
    }

    private func reveal() {
        revealed = true
        if key != nil, state.launchMayStillFail(at: Date()) {
            // Shown by the user (a timeout, Steam waiting on the PC, no answer, an old server): the launch may
            // still fail, which the launcher must say.
            watchesAfterReveal = true
            lastPoll = nil
            NSLog("Moonshine: stream shown before the game was seen, still following the launch")
        } else {
            stop()
        }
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

// MARK: - Banner

/// Over a stream shown with Show Stream whose launch failed: says so without getting in the way (no clicks), until
/// the user closes the stream and the launcher tells why.
struct StreamStoppedBanner: View {
    let failure: SunlightLaunchFailure

    static func makeView(_ failure: SunlightLaunchFailure) -> NSView {
        let view = PassThroughHostingView(rootView: StreamStoppedBanner(failure: failure))
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(failure.isFailed ? "The game didn't start on the PC" : "The game stopped on the PC")
                    .font(.system(size: 13, weight: .semibold))
                Text("Close the stream to see why.")
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.7))
            }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Capsule().fill(Color.black.opacity(0.72)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18)))
        .fixedSize()
        .allowsHitTesting(false)
        .preferredColorScheme(.dark)
    }
}

/// Lets every click through to the stream below.
private final class PassThroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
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

            if let attention = model.attention {
                attentionNote(attention)
                    .transition(.opacity)
            } else if let offer = model.offer {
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

    /// What saw the game: the matched probe, else the ready reason.
    private var detectedText: String? {
        StreamDetectionText.detected(model.detection, reason: model.readyReason)
    }

    /// Steam waits for an answer on the PC: said prominently, with Show Stream to answer it from here.
    @ViewBuilder
    private func attentionNote(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.bubble.fill")
                .font(.system(size: 18))
                .foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: text)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                Text(model.offer == .attention ? "Show the stream to answer with the mouse, keyboard or a controller."
                                               : "Answer it on the PC, or show the stream once it starts.")
                    .font(.system(size: 12.5))
                    .foregroundColor(.white.opacity(0.65))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.16)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.orange.opacity(0.45), lineWidth: 1))
        .padding(.top, 4)
    }

    @ViewBuilder
    private func offerNote(_ offer: StreamRevealOffer) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: offerText(offer))
                .font(.system(size: 13.5, weight: .medium))
                .foregroundColor(.white.opacity(0.92))
            if offer == .notDetected {
                ForEach(StreamDetectionText.explanation(model.detection), id: \.self) { line in
                    Text(verbatim: line)
                        .font(.system(size: 12.5))
                        .foregroundColor(.white.opacity(0.6))
                        .lineLimit(2)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 4)
    }

    private func offerText(_ offer: StreamRevealOffer) -> String {
        switch offer {
        case .notDetected:
            // Only the default probe: full screen. Custom probes (image, log...) look for more than that.
            let types = Set((model.detection?.probes ?? []).compactMap(\.type))
            if types.isEmpty || types == ["fullscreen"] {
                return String(localized: "The game wasn't detected in full screen.")
            }
            return String(localized: "The game wasn't detected on screen.")
        case .noAnswer:
            return String(localized: "Sunlight hasn't said the game is ready yet.")
        case .oldServer:
            return String(localized: "This Sunlight can't tell when the game is on screen. Update Sunlight on the PC to show it automatically.")
        case .gameStopped:
            return String(localized: "The game stopped on the PC.")
        case .attention:
            return model.attention ?? String(localized: "Steam is waiting for an answer on the PC.")
        }
    }

    /// The active step, in a word (the same as the iOS app).
    private var headline: String {
        switch model.phase {
        case .connecting:
            return String(localized: "Connecting…")
        case .starting where model.attention != nil:
            return String(localized: "Waiting for an answer on the PC")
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
