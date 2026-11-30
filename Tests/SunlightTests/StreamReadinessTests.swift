//
//  StreamReadinessTests.swift
//  When the stream window reveals the stream under its loading screen (SunlightStreamReadiness), and the
//  parsing of Sunlight's `game.ready` and of the sessions' ready fields.
//

import XCTest

final class StreamReadinessTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: TimeInterval) -> Date {
        t0.addingTimeInterval(seconds)
    }

    private func session(state: String, ready: Bool? = nil, reason: String? = nil) -> SunlightSession {
        SunlightSession(id: "s1", provider: "steam", gameId: "570", name: "Dota 2", state: state, ready: ready, readyReason: reason)
    }

    private typealias T = StreamRevealTiming

    // MARK: Mode

    func testModeFollowsTheStreamAndTheServerFeatures() {
        XCTAssertEqual(StreamReadiness.mode(sunlightGame: false, desktop: false, resume: false, serverHasGameReady: true), .firstFrame)
        XCTAssertEqual(StreamReadiness.mode(sunlightGame: true, desktop: false, resume: false, serverHasGameReady: true), .gameReady)
        XCTAssertEqual(StreamReadiness.mode(sunlightGame: true, desktop: false, resume: false, serverHasGameReady: false), .afterStart)
        // The desktop shows at once, and a game already on screen too.
        XCTAssertEqual(StreamReadiness.mode(sunlightGame: true, desktop: true, resume: false, serverHasGameReady: true), .firstFrame)
        XCTAssertEqual(StreamReadiness.mode(sunlightGame: true, desktop: false, resume: true, serverHasGameReady: false), .firstFrame)
    }

    func testResumeNeedsAGameAlreadyOnScreen() {
        XCTAssertFalse(StreamReadiness.isResume(nil, serverHasGameReady: true))
        XCTAssertTrue(StreamReadiness.isResume(session(state: "running", ready: true, reason: "fullscreen"), serverHasGameReady: true))
        // Running but not ready yet (game_ready): still waits for game.ready.
        XCTAssertFalse(StreamReadiness.isResume(session(state: "running", ready: false), serverHasGameReady: true))
        XCTAssertTrue(StreamReadiness.isResume(session(state: "running"), serverHasGameReady: false))
        XCTAssertFalse(StreamReadiness.isResume(session(state: "starting"), serverHasGameReady: false))
    }

    // MARK: First frame (Sunshine apps, the desktop, resume)

    func testFirstFrameModeRevealsAfterTheGrace() {
        var state = StreamReadiness(mode: .firstFrame)
        XCTAssertEqual(state.phase, .connecting)
        XCTAssertFalse(state.waitsForGame)
        state.connected(at: at(2))
        XCTAssertEqual(state.phase, .starting)
        XCTAssertNil(state.revealDate)
        XCTAssertFalse(state.shouldReveal(at: at(100)))
        state.firstFrame(at: at(3))
        XCTAssertEqual(state.revealDate, at(3 + T.firstFrameGrace))
        XCTAssertFalse(state.shouldReveal(at: at(3.1)))
        XCTAssertTrue(state.shouldReveal(at: at(3 + T.firstFrameGrace)))
    }

    func testFirstFrameModeIgnoresGameSignals() {
        var state = StreamReadiness(mode: .firstFrame)
        state.firstFrame(at: at(3))
        state.session(session(state: "running"), at: at(4))
        XCTAssertEqual(state.phase, .starting)
        XCTAssertEqual(state.revealDate, at(3 + T.firstFrameGrace))
    }

    func testNothingShowsWithoutAFrame() {
        for mode in [StreamRevealMode.firstFrame, .gameReady, .afterStart] {
            var state = StreamReadiness(mode: mode)
            state.connected(at: at(1))
            state.gameReady(at: at(2), reason: "fullscreen")
            XCTAssertFalse(state.shouldReveal(at: at(600)), "\(mode)")
        }
    }

    // MARK: Sunlight with game_ready

    func testReadyEventReveals() {
        var state = StreamReadiness(mode: .gameReady)
        XCTAssertTrue(state.waitsForGame)
        state.connected(at: at(2))
        state.firstFrame(at: at(4))
        XCTAssertEqual(state.phase, .starting)
        state.gameStarted(at: at(6))
        XCTAssertEqual(state.phase, .finishing)
        // game.started alone never reveals with game_ready: only the cap would.
        XCTAssertEqual(state.revealDate, at(4 + T.readyCap))
        XCTAssertFalse(state.shouldReveal(at: at(40)))
        state.gameReady(at: at(41), reason: "fullscreen")
        XCTAssertTrue(state.shouldReveal(at: at(41)))
        XCTAssertEqual(state.readyReason, "fullscreen")
    }

    func testReadyBeforeTheFirstFrameWaitsForItAndTheGrace() {
        var state = StreamReadiness(mode: .gameReady)
        state.gameReady(at: at(2), reason: "window")
        XCTAssertNil(state.revealDate)
        state.firstFrame(at: at(3))
        XCTAssertEqual(state.revealDate, at(3 + T.firstFrameGrace))
    }

    func testPolledSessionIsTheBackstop() {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(3))
        state.session(session(state: "running", ready: false), at: at(8))
        XCTAssertEqual(state.phase, .finishing)
        XCTAssertFalse(state.shouldReveal(at: at(8)))
        // The event was lost; GET /v1/sessions says ready.
        state.session(session(state: "running", ready: true, reason: "timeout"), at: at(50))
        XCTAssertTrue(state.shouldReveal(at: at(50)))
        XCTAssertEqual(state.readyReason, "timeout")
    }

    func testUnknownReasonStillReveals() {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(3))
        state.session(session(state: "running", ready: true, reason: "teleported"), at: at(9))
        XCTAssertTrue(state.shouldReveal(at: at(9)))
    }

    func testReadyCap() {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(3))
        XCTAssertFalse(state.shouldReveal(at: at(3 + T.readyCap - 0.1)))
        XCTAssertTrue(state.shouldReveal(at: at(3 + T.readyCap)))
    }

    func testGameStoppedBeforeReadyEndsTheWait() {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(3))
        state.gameStarted(at: at(5))
        state.session(SunlightSession(id: "s1", provider: "steam", gameId: "570", state: "stopped"), at: at(9))
        XCTAssertTrue(state.shouldReveal(at: at(9)))
    }

    func testFirstReadyWins() {
        var state = StreamReadiness(mode: .gameReady)
        state.gameReady(at: at(10), reason: "fullscreen")
        state.gameReady(at: at(11), reason: "timeout")
        XCTAssertEqual(state.readyAt, at(10))
        XCTAssertEqual(state.readyReason, "fullscreen")
    }

    // MARK: Sunlight without game_ready

    func testAfterStartSettles() {
        var state = StreamReadiness(mode: .afterStart)
        state.firstFrame(at: at(3))
        XCTAssertEqual(state.phase, .starting)
        state.gameStarted(at: at(5))
        XCTAssertEqual(state.phase, .finishing)
        // Settles 18 s after game.started, unless the cap (25 s after the first frame) comes first.
        XCTAssertEqual(state.revealDate, at(min(5 + T.settleAfterStart, 3 + T.fallbackCap)))
        XCTAssertFalse(state.shouldReveal(at: at(5 + T.settleAfterStart - 0.1)))
        XCTAssertTrue(state.shouldReveal(at: at(5 + T.settleAfterStart)))
    }

    func testAfterStartCountsFromTheFirstFrame() {
        var state = StreamReadiness(mode: .afterStart)
        state.gameStarted(at: at(1))
        XCTAssertNil(state.revealDate)
        state.firstFrame(at: at(4))
        // Only frames of the game count: the settle starts with the first frame.
        XCTAssertEqual(state.revealDate, at(4 + T.settleAfterStart))
    }

    func testAfterStartRunningSessionCountsAsStarted() {
        var state = StreamReadiness(mode: .afterStart)
        state.firstFrame(at: at(3))
        state.session(session(state: "starting"), at: at(4))
        XCTAssertEqual(state.phase, .starting)
        state.session(session(state: "running"), at: at(6))
        XCTAssertEqual(state.phase, .finishing)
        XCTAssertEqual(state.gameStartedAt, at(6))
    }

    func testAfterStartCapWithoutGameStarted() {
        var state = StreamReadiness(mode: .afterStart)
        state.firstFrame(at: at(2))
        XCTAssertEqual(state.revealDate, at(2 + T.fallbackCap))
    }

    func testAfterStartCapWinsOverALateStart() {
        var state = StreamReadiness(mode: .afterStart)
        state.firstFrame(at: at(2))
        state.gameStarted(at: at(20))
        XCTAssertEqual(state.revealDate, at(2 + T.fallbackCap))
    }

    func testAfterStartGameStopped() {
        var state = StreamReadiness(mode: .afterStart)
        state.firstFrame(at: at(2))
        state.gameStopped(at: at(6))
        XCTAssertTrue(state.shouldReveal(at: at(6)))
    }

    func testTimingsMatchTheIOSApp() {
        XCTAssertEqual(T.firstFrameGrace, 0.3)
        XCTAssertEqual(T.settleAfterStart, 18)
        XCTAssertEqual(T.fallbackCap, 25)
        // Sunlight reports `timeout` after its own 45 s: the client backstop comes after it.
        XCTAssertEqual(T.readyCap, 50)
        XCTAssertEqual(T.pollInterval, 2)
        XCTAssertEqual(T.fadeDuration, 0.3)
    }

    // MARK: Parsing

    private func event(_ type: String, _ data: String) -> SunlightEvent? {
        SunlightEvent(message: SSEMessage(event: type, data: #"{"id": 3, "type": "\#(type)", "time": "2026-11-28T10:00:00Z", "data": \#(data)}"#, id: "3"))
    }

    func testGameReadyEvent() throws {
        let ready = try XCTUnwrap(event("game.ready", #"{"id": "s1", "provider": "steam", "game_id": "570", "name": "Dota 2", "state": "running", "started_at": "2026-11-28T10:00:00Z", "ready": true, "ready_at": "2026-11-28T10:00:12Z", "ready_reason": "fullscreen", "reason": "fullscreen"}"#))
        guard case .gameReady(let session, let reason) = ready.kind else { return XCTFail() }
        XCTAssertEqual(reason, "fullscreen")
        XCTAssertEqual(session.key, SunlightGameKey(provider: "steam", id: "570"))
        XCTAssertEqual(session.ready, true)
        XCTAssertEqual(session.readyReason, "fullscreen")
        XCTAssertEqual(session.readyAt?.date, Date(timeIntervalSince1970: 1_795_860_012))
    }

    func testGameReadyEventWithOnlyTheReason() throws {
        // The payload as game.started, plus `reason`; an unknown reason still means ready.
        let ready = try XCTUnwrap(event("game.ready", #"{"id": "s2", "provider": "system", "game_id": "desktop", "state": "running", "reason": "teleported"}"#))
        guard case .gameReady(let session, let reason) = ready.kind else { return XCTFail() }
        XCTAssertEqual(reason, "teleported")
        XCTAssertEqual(session.ready, true)
        XCTAssertEqual(session.readyReason, "teleported")
    }

    func testSessionsReadyFields() throws {
        let list = try SunlightJSON.decoder().decode(SunlightSessionList.self, from: Data("""
        {"sessions": [
          {"id": "s1", "provider": "steam", "game_id": "570", "state": "running", "ready": true, "ready_at": "2026-11-28T10:00:12Z", "ready_reason": "window"},
          {"id": "s2", "provider": "steam", "game_id": "620", "state": "starting", "ready": false},
          {"id": "s3", "provider": "steam", "game_id": "730", "state": "running"}
        ]}
        """.utf8))
        let sessions = try XCTUnwrap(list.sessions)
        XCTAssertEqual(sessions[0].ready, true)
        XCTAssertEqual(sessions[0].readyReason, "window")
        XCTAssertEqual(sessions[1].ready, false)
        XCTAssertNil(sessions[1].readyAt)
        // Older servers: no ready fields.
        XCTAssertNil(sessions[2].ready)
    }
}
