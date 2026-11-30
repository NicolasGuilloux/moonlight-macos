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

    /// Show Stream: only once it's offered.
    mutating func showStream(at date: Date) {
        if offer(at: date) != nil, shownByUserAt == nil {
            shownByUserAt = date
        }
    }

    /// A session of the stream's game, from an event or from GET /v1/sessions.
    mutating func session(_ session: SunlightSession, at date: Date) {
        if !session.isActive {
            gameStopped(at: date)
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
            return "game.ready (\(readyReason ?? "ready"))" + (detection?.matched.map { ", \($0)" } ?? "")
        case .noDetection:
            return "?"
        }
    }
}
