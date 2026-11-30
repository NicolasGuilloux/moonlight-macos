//
//  SunlightStreamReadiness.swift
//  Moonlight for macOS
//
//  When the stream window's loading screen lifts off a running stream. The connection and the decoding run
//  from the start; only the reveal waits, so the PC's desktop, Steam or a launcher never show before the game.
//  A Sunlight game is revealed only when Sunlight detected it on screen (its window full screen, an image, a
//  log line, a command...), never after a fixed time: when Sunlight gave up, has no detection, or doesn't
//  answer, the loading screen offers Show Stream instead. Foundation only: unit tested by
//  Tests/run-sunlight-tests.sh.
//

import Foundation

/// The delays left of the loading screen, in one place (seconds). None of them reveals a Sunlight game.
enum StreamRevealTiming {
    /// After the first frame, for streams that don't wait for a game (Sunshine apps, the desktop, a game already
    /// running), and after a detection: lets the decoder settle so the first thing seen is a clean picture.
    static let firstFrameGrace: TimeInterval = 0.3
    /// With `game_ready`: frames flowing this long without an answer from Sunlight (connection or event stream
    /// trouble) offer Show Stream. Offered, never revealed.
    static let noAnswerOffer: TimeInterval = 60
    /// Reads of GET /v1/sessions while waiting, next to the events.
    static let pollInterval: TimeInterval = 2
    /// A session gone from GET /v1/sessions without its `game.stopped` (which says why): how long the event gets.
    static let endEventGrace: TimeInterval = 1.5
    /// The stream ended while waiting for the game: how long Sunlight gets to say the game failed.
    static let terminationGrace: TimeInterval = 4
    /// After Show Stream, a game that exits (or vanishes) within this long of running on screen didn't really
    /// start: the launcher says so. Later, it's a game the user played and quit.
    static let shortRun: TimeInterval = 60
    /// After Show Stream, reads of GET /v1/sessions while the launch may still fail.
    static let shownPollInterval: TimeInterval = 5
    /// The loading screen's fade out.
    static let fadeDuration: TimeInterval = 0.3
}

/// How a stream decides that its game is on screen.
enum StreamRevealMode: Equatable {
    /// Nothing to wait for (a Sunshine app, the desktop, a game already on screen): the first frame.
    case firstFrame
    /// Sunlight lists `game_ready`: its `game.ready` event, or a session read with `ready`, from a detection.
    case gameReady
    /// An older Sunlight, which can't tell: the user shows the stream.
    case noDetection
}

/// What the loading screen says.
enum StreamLoadingPhase: Int, Comparable {
    /// Until Moonlight's connection is up.
    case connecting
    /// Connected; the game is starting (no `game.started` yet).
    case starting
    /// The game runs; waiting for its window.
    case finishing

    static func < (lhs: StreamLoadingPhase, rhs: StreamLoadingPhase) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Why the loading screen offers Show Stream.
enum StreamRevealOffer: Equatable {
    /// Sunlight's detection gave up (`game.ready` with `timeout`).
    case notDetected
    /// No answer from Sunlight for a long while.
    case noAnswer
    /// The server has no `game_ready`.
    case oldServer
    /// The game ended before it was seen on screen.
    case gameStopped
    /// Steam waits for an answer on the PC, such as a licence agreement (`game.attention`): it can be answered
    /// through the stream. The wait for `game.ready` goes on.
    case attention
}

/// Why a game the loading screen waited for ended before it was on screen: `game.stopped` with `end_reason`
/// failed (Steam not responding, logged off, start timeout...), or a game that exited first.
struct SunlightLaunchFailure: Equatable {
    /// Sunlight's localized `error`.
    var message: String?
    /// `error_code`, such as steam_not_responding.
    var code: String?
    /// exited, stopped or failed; nil when the session vanished without its event.
    var endReason: String?
    var exitCode: Int?
    /// The user showed the stream before the end (Show Stream): the game may have been on screen briefly.
    var afterShowStream: Bool

    init(message: String? = nil, code: String? = nil, endReason: String? = nil, exitCode: Int? = nil,
         afterShowStream: Bool = false) {
        self.message = message
        self.code = code
        self.endReason = endReason
        self.exitCode = exitCode
        self.afterShowStream = afterShowStream
    }

    /// From the ended session, or nil when only its disappearance is known.
    init(_ session: SunlightSession?, afterShowStream: Bool = false) {
        let error = session?.error?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(message: error?.isEmpty == false ? error : nil, code: session?.errorCode, endReason: session?.endReason,
                  exitCode: session?.exitCode, afterShowStream: afterShowStream)
    }

    /// Sunlight says the launch failed, rather than the game exiting.
    var isFailed: Bool {
        endReason == "failed"
    }

    /// The user is watching the stream: it stays open (a banner says the game stopped), and the alert waits until
    /// the stream closes. Before Show Stream, the loading screen closes the stream and the alert shows at once.
    var waitsForTheStreamToClose: Bool {
        afterShowStream
    }
}

/// The state machine of the loading screen. Every input carries its time, so tests drive it without waiting.
struct StreamReadiness: Equatable {
    static let gameReadyFeature = "game_ready"
    /// The reason of a `game.ready` sent because Sunlight stopped waiting, not because it saw the game.
    static let timeoutReason = "timeout"

    let mode: StreamRevealMode
    private(set) var connectedAt: Date?
    private(set) var firstFrameAt: Date?
    private(set) var gameStartedAt: Date?
    /// When Sunlight saw the game on screen (any reason but `timeout`).
    private(set) var detectedAt: Date?
    /// When Sunlight gave up detecting it (`timeout`).
    private(set) var notDetectedAt: Date?
    private(set) var readyReason: String?
    private(set) var detection: SunlightReadyDetection?
    /// The game ended before it was seen on screen.
    private(set) var gameStoppedAt: Date?
    /// The user chose Show Stream.
    private(set) var shownByUserAt: Date?
    /// Why the game ended before it was on screen: the loading screen closes with an error.
    private(set) var failure: SunlightLaunchFailure?
    /// What Steam waits for on the PC (`game.attention`), in Sunlight's words; nil once answered.
    private(set) var attention: String?
    /// Steam's name for that step, such as ShowEula.
    private(set) var attentionDetail: String?

    init(mode: StreamRevealMode) {
        self.mode = mode
    }

    /// Which wait a stream gets. `sunlightGame`: a game (or shortcut) queued in Sunlight; `desktop`: Sunlight's
    /// desktop shortcut; `resume`: the game already runs on the PC.
    static func mode(sunlightGame: Bool, desktop: Bool, resume: Bool, serverHasGameReady: Bool) -> StreamRevealMode {
        guard sunlightGame, !desktop, !resume else { return .firstFrame }
        return serverHasGameReady ? .gameReady : .noDetection
    }

    /// Whether the game's session, found when the stream starts, means the game is already on screen.
    static func isResume(_ session: SunlightSession?, serverHasGameReady: Bool) -> Bool {
        guard let session, session.isActive else { return false }
        return serverHasGameReady ? session.ready == true : session.state == "running"
    }

    /// Whether a ready reason comes from a probe that saw the game. Unknown reasons do (newer probes).
    static func isDetection(_ reason: String?) -> Bool {
        reason != timeoutReason
    }

    mutating func connected(at date: Date) {
        if connectedAt == nil {
            connectedAt = date
        }
    }

    mutating func firstFrame(at date: Date) {
        connected(at: date)
        if firstFrameAt == nil {
            firstFrameAt = date
        }
    }

    mutating func gameStarted(at date: Date) {
        if gameStartedAt == nil {
            gameStartedAt = date
        }
    }

    /// `game.ready`, or a session read with `ready`.
    mutating func gameReady(at date: Date, reason: String?, detection: SunlightReadyDetection? = nil) {
        gameStarted(at: date)
        if let detection {
            self.detection = detection
        }
        if Self.isDetection(reason) {
            if detectedAt == nil {
                detectedAt = date
                readyReason = reason
            }
        } else if notDetectedAt == nil, detectedAt == nil {
            notDetectedAt = date
            readyReason = reason
        }
    }

    mutating func gameStopped(at date: Date) {
        if gameStoppedAt == nil {
            gameStoppedAt = date
        }
    }

    /// The game's session ended (`game.stopped`, or gone from GET /v1/sessions: nil). Before the game was on screen
    /// and while the stream waits for it, the launch failed: Steam not answering, a start timeout, a game that quit.
    /// A game someone stopped (`stopped`, as Cancel does) isn't a failure: Show Stream is offered as before.
    ///
    /// After Show Stream (a timeout, a Steam attention, no answer, an old server), the launch can still fail: a
    /// `failed` end always is one, and a game that exits or vanishes before Sunlight saw it is one when it ran on
    /// screen less than `shortRun` (else the user played it). A game someone stopped never is.
    mutating func gameEnded(_ session: SunlightSession?, at date: Date) {
        attention = nil
        attentionDetail = nil
        gameStopped(at: date)
        guard waitsForGame, detectedAt == nil, failure == nil, session?.endReason != "stopped" else { return }
        if shownByUserAt != nil {
            guard session?.endReason == "failed" || !playedLongEnough(at: date) else { return }
            failure = SunlightLaunchFailure(session, afterShowStream: true)
        } else {
            failure = SunlightLaunchFailure(session)
        }
    }

    /// Shown by the user, the game ran on screen at least `shortRun`: its end is the user quitting, not a failed
    /// launch. Counted from when it was both running and shown.
    func playedLongEnough(at date: Date) -> Bool {
        guard let shown = shownByUserAt, let started = gameStartedAt else { return false }
        return date.timeIntervalSince(max(shown, started)) >= StreamRevealTiming.shortRun
    }

    /// After Show Stream: whether the launch may still fail, so its end is worth following. Over once Sunlight saw
    /// the game, or once it ran on screen long enough.
    func launchMayStillFail(at date: Date) -> Bool {
        waitsForGame && shownByUserAt != nil && detectedAt == nil && failure == nil && gameStoppedAt == nil
            && !playedLongEnough(at: date)
    }

    /// Show Stream: only once it's offered.
    mutating func showStream(at date: Date) {
        if offer(at: date) != nil, shownByUserAt == nil {
            shownByUserAt = date
        }
    }

    /// A session of the stream's game, from an event or from GET /v1/sessions.
    mutating func session(_ session: SunlightSession, at date: Date) {
        if session.isActive {
            attention = session.attentionText
            attentionDetail = attention == nil ? nil : session.attentionDetail
        }
        if !session.isActive {
            gameEnded(session, at: date)
        } else if session.ready == true {
            gameReady(at: date, reason: session.readyReason, detection: session.detection)
        } else if session.state == "running" {
            gameStarted(at: date)
        }
    }

    /// Whether Sunlight's signals matter (and its sessions are worth reading again).
    var waitsForGame: Bool {
        mode != .firstFrame
    }

    /// When the stream is revealed on its own, as far as known now; nil until a first frame (there is nothing to
    /// show before, and a connection that fails says so in an alert) and, for a Sunlight game, until a detection.
    var revealDate: Date? {
        guard let frame = firstFrameAt else { return nil }
        let earliest = frame.addingTimeInterval(StreamRevealTiming.firstFrameGrace)
        if let shownByUserAt {
            return shownByUserAt
        }
        switch mode {
        case .firstFrame:
            return earliest
        case .gameReady:
            return detectedAt.map { max(earliest, $0) }
        case .noDetection:
            return nil
        }
    }

    func shouldReveal(at date: Date) -> Bool {
        guard let reveal = revealDate else { return false }
        return date >= reveal
    }

    /// Why Show Stream is offered now, nil while it isn't: only with frames to show, and never in place of a
    /// detection.
    func offer(at date: Date) -> StreamRevealOffer? {
        guard let frame = firstFrameAt, detectedAt == nil else { return nil }
        if attention != nil, mode != .firstFrame, gameStoppedAt == nil {
            // At once: the dialog is on the streamed display.
            return .attention
        }
        switch mode {
        case .firstFrame:
            return nil
        case .noDetection:
            return gameStoppedAt != nil ? .gameStopped : .oldServer
        case .gameReady:
            if notDetectedAt != nil {
                return .notDetected
            }
            if gameStoppedAt != nil {
                return .gameStopped
            }
            return date.timeIntervalSince(frame) >= StreamRevealTiming.noAnswerOffer ? .noAnswer : nil
        }
    }

    var phase: StreamLoadingPhase {
        guard connectedAt != nil else { return .connecting }
        switch mode {
        case .firstFrame:
            return .starting
        case .gameReady, .noDetection:
            return gameStartedAt == nil ? .starting : .finishing
        }
    }

    /// Why the stream shows, for the log.
    var revealDescription: String {
        if shownByUserAt != nil {
            return "Show Stream"
        }
        switch mode {
        case .firstFrame:
            return "first frame"
        case .gameReady:
            return "game.ready (\(readyReason ?? "ready"))" + (detection?.matchedProbe(reason: readyReason)?.type.map { ", \($0)" } ?? "")
        case .noDetection:
            return "?"
        }
    }
}

/// What the loading screen says of Sunlight's detection.
enum StreamDetectionText {
    /// The step once the game is seen: the matched probe's kind, else the ready reason's. Nil for `immediate`.
    static func detected(_ detection: SunlightReadyDetection?, reason: String?) -> String? {
        guard let kind = detection?.matchedProbe(reason: reason)?.type ?? reason else { return nil }
        switch kind {
        case "fullscreen": return String(localized: "Full screen window detected")
        case "window": return String(localized: "Game window detected")
        case "image": return String(localized: "Game screen detected")
        case "log": return String(localized: "Game signal detected in its log")
        case "command": return String(localized: "Game signal detected")
        case "immediate", "ready": return nil
        default: return String(localized: "Game detected")
        }
    }

    /// Why a `timeout`: one line per probe tried (its error, best image score, or windows' state), and the
    /// detection's own error.
    static func explanation(_ detection: SunlightReadyDetection?) -> [String] {
        guard let detection else { return [] }
        var lines = detection.probes.compactMap { probe -> String? in
            guard let type = probe.type else { return nil }
            let name = probeName(type)
            if let error = probe.error {
                return String(localized: "\(name): \(error)")
            }
            if let best = probe.bestScore ?? probe.score {
                let threshold = probe.threshold.map(number) ?? "?"
                return String(localized: "\(name): best score \(number(best)) / \(threshold)")
            }
            switch probe.state {
            case "none": return String(localized: "\(name): no window")
            case "shown" where type == "fullscreen": return String(localized: "\(name): window not in full screen")
            default: return String(localized: "\(name): not seen")
            }
        }
        if let error = detection.error {
            lines.append(error)
        }
        return lines
    }

    static func probeName(_ type: String) -> String {
        switch type {
        case "fullscreen": return String(localized: "Full screen window")
        case "window": return String(localized: "Game window")
        case "image": return String(localized: "Image")
        case "log": return String(localized: "Log")
        case "command": return String(localized: "Command")
        default: return type
        }
    }

    private static func number(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 3
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
