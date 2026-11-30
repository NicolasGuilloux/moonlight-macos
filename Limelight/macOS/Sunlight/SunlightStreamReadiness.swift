//
//  SunlightStreamReadiness.swift
//  Moonlight for macOS
//
//  When the stream window's loading screen lifts off a running stream. The connection and the decoding run
//  from the start; only the reveal waits, so the PC's desktop, Steam or a launcher never show before the
//  game. Same policy and timings as the iOS app (StreamReveal.swift). Foundation only: unit tested by
//  Tests/run-sunlight-tests.sh.
//

import Foundation

/// Every delay of the loading screen, in one place (seconds).
enum StreamRevealTiming {
    /// After the first frame, for streams that don't wait for a game (Sunshine apps, the desktop, a game already
    /// running): lets the decoder settle so the first thing seen is a clean picture. Also the earliest reveal.
    static let firstFrameGrace: TimeInterval = 0.3
    /// Without `game_ready`: after `game.started`, room for the game's window to open and go full screen.
    /// Conservative: Sunlight reports a process, not a window; live, an emulator took ~17 s from its
    /// `game.started` to full screen.
    static let settleAfterStart: TimeInterval = 18
    /// Without `game_ready`: shown anyway this long after the first frame, so a game that never reports
    /// doesn't keep the loading screen up.
    static let fallbackCap: TimeInterval = 25
    /// With `game_ready`: Sunlight sends `game.ready` with `timeout` after its own 45 s; this is the backstop
    /// if the event never comes. Counted from the first frame.
    static let readyCap: TimeInterval = 50
    /// Reads of GET /v1/sessions while waiting, next to the events.
    static let pollInterval: TimeInterval = 2
    /// The loading screen's fade out.
    static let fadeDuration: TimeInterval = 0.3
}

/// How a stream decides that its game is on screen.
enum StreamRevealMode: Equatable {
    /// Nothing to wait for (a Sunshine app, the desktop, a game already on screen): the first frame.
    case firstFrame
    /// Sunlight lists `game_ready`: its `game.ready` event, or a session read with `ready`.
    case gameReady
    /// An older Sunlight: a while after `game.started`.
    case afterStart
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

/// The state machine of the loading screen. Every input carries its time, so tests drive it without waiting.
struct StreamReadiness: Equatable {
    static let gameReadyFeature = "game_ready"

    let mode: StreamRevealMode
    private(set) var connectedAt: Date?
    private(set) var firstFrameAt: Date?
    private(set) var gameStartedAt: Date?
    private(set) var readyAt: Date?
    /// fullscreen, window, timeout or immediate (any other reason also means ready).
    private(set) var readyReason: String?
    /// The game ended before it was ready: nothing left to wait for.
    private(set) var gameStoppedAt: Date?

    init(mode: StreamRevealMode) {
        self.mode = mode
    }

    /// Which wait a stream gets. `sunlightGame`: a game (or shortcut) queued in Sunlight; `desktop`: Sunlight's
    /// desktop shortcut; `resume`: the game already runs on the PC.
    static func mode(sunlightGame: Bool, desktop: Bool, resume: Bool, serverHasGameReady: Bool) -> StreamRevealMode {
        guard sunlightGame, !desktop, !resume else { return .firstFrame }
        return serverHasGameReady ? .gameReady : .afterStart
    }

    /// Whether the game's session, found when the stream starts, means the game is already on screen.
    static func isResume(_ session: SunlightSession?, serverHasGameReady: Bool) -> Bool {
        guard let session, session.isActive else { return false }
        return serverHasGameReady ? session.ready == true : session.state == "running"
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

    mutating func gameReady(at date: Date, reason: String?) {
        gameStarted(at: date)
        if readyAt == nil {
            readyAt = date
            readyReason = reason
        }
    }

    mutating func gameStopped(at date: Date) {
        if gameStoppedAt == nil {
            gameStoppedAt = date
        }
    }

    /// A session of the stream's game, from an event or from GET /v1/sessions.
    mutating func session(_ session: SunlightSession, at date: Date) {
        if !session.isActive {
            gameStopped(at: date)
        } else if session.ready == true {
            gameReady(at: date, reason: session.readyReason)
        } else if session.state == "running" {
            gameStarted(at: date)
        }
    }

    /// Whether Sunlight's signals matter (and its sessions are worth reading again).
    var waitsForGame: Bool {
        mode != .firstFrame
    }

    /// When the stream is shown, as far as known now; nil until a first frame (there is nothing to show before,
    /// and a connection that fails says so in an alert).
    var revealDate: Date? {
        guard let frame = firstFrameAt else { return nil }
        let earliest = frame.addingTimeInterval(StreamRevealTiming.firstFrameGrace)
        switch mode {
        case .firstFrame:
            return earliest
        case .gameReady:
            if let ready = readyAt ?? gameStoppedAt {
                return max(earliest, ready)
            }
            return frame.addingTimeInterval(StreamRevealTiming.readyCap)
        case .afterStart:
            if let stopped = gameStoppedAt {
                return max(earliest, stopped)
            }
            let cap = frame.addingTimeInterval(StreamRevealTiming.fallbackCap)
            guard let started = gameStartedAt else { return cap }
            // The window opens after the process, and only frames of it count.
            let settled = max(started, frame).addingTimeInterval(StreamRevealTiming.settleAfterStart)
            return min(max(earliest, settled), cap)
        }
    }

    func shouldReveal(at date: Date) -> Bool {
        guard let reveal = revealDate else { return false }
        return date >= reveal
    }

    var phase: StreamLoadingPhase {
        guard connectedAt != nil else { return .connecting }
        switch mode {
        case .firstFrame:
            return .starting
        case .gameReady, .afterStart:
            return gameStartedAt == nil ? .starting : .finishing
        }
    }

    /// Why the stream shows, for the log.
    var revealDescription: String {
        switch mode {
        case .firstFrame:
            return "first frame"
        case .gameReady:
            if let readyReason { return "game.ready (\(readyReason))" }
            if readyAt != nil { return "ready" }
            return gameStoppedAt != nil ? "game stopped" : "cap"
        case .afterStart:
            if gameStoppedAt != nil { return "game stopped" }
            return gameStartedAt != nil ? "settled after game.started (or cap)" : "cap"
        }
    }
}
