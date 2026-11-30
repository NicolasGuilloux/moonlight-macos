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

    /// Sunlight games never show on a timer: not even after an hour.
    private func assertNoTimedReveal(_ state: StreamReadiness, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(state.revealDate, file: file, line: line)
        XCTAssertFalse(state.shouldReveal(at: at(3600)), file: file, line: line)
    }

    // MARK: Mode

    func testModeFollowsTheStreamAndTheServerFeatures() {
        XCTAssertEqual(StreamReadiness.mode(sunlightGame: false, desktop: false, resume: false, serverHasGameReady: true), .firstFrame)
        XCTAssertEqual(StreamReadiness.mode(sunlightGame: true, desktop: false, resume: false, serverHasGameReady: true), .gameReady)
        XCTAssertEqual(StreamReadiness.mode(sunlightGame: true, desktop: false, resume: false, serverHasGameReady: false), .noDetection)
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

    func testDetectionReasons() {
        for reason in ["fullscreen", "window", "image", "log", "command", "immediate", "a-future-probe", nil] {
            XCTAssertTrue(StreamReadiness.isDetection(reason), "\(reason ?? "nil")")
        }
        XCTAssertFalse(StreamReadiness.isDetection("timeout"))
    }

    // MARK: First frame (Sunshine apps, the desktop, resume): unchanged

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
        XCTAssertNil(state.offer(at: at(3)))
    }

    func testFirstFrameModeIgnoresGameSignals() {
        var state = StreamReadiness(mode: .firstFrame)
        state.firstFrame(at: at(3))
        state.session(session(state: "running", ready: true, reason: "timeout"), at: at(4))
        XCTAssertEqual(state.phase, .starting)
        XCTAssertEqual(state.revealDate, at(3 + T.firstFrameGrace))
    }

    func testNothingShowsOrIsOfferedWithoutAFrame() {
        for mode in [StreamRevealMode.firstFrame, .gameReady, .noDetection] {
            var state = StreamReadiness(mode: mode)
            state.connected(at: at(1))
            state.gameReady(at: at(2), reason: "fullscreen")
            XCTAssertFalse(state.shouldReveal(at: at(600)), "\(mode)")
            XCTAssertNil(state.offer(at: at(600)), "\(mode)")
        }
    }

    // MARK: Sunlight with game_ready: a detection only

    func testDetectionReveals() {
        var state = StreamReadiness(mode: .gameReady)
        XCTAssertTrue(state.waitsForGame)
        state.connected(at: at(2))
        state.firstFrame(at: at(4))
        XCTAssertEqual(state.phase, .starting)
        state.gameStarted(at: at(6))
        XCTAssertEqual(state.phase, .finishing)
        // game.started, frames and time never reveal.
        assertNoTimedReveal(state)
        state.gameReady(at: at(41), reason: "fullscreen")
        XCTAssertTrue(state.shouldReveal(at: at(41)))
        XCTAssertEqual(state.readyReason, "fullscreen")
        XCTAssertNil(state.offer(at: at(41)))
    }

    func testCustomProbesAndUnknownReasonsReveal() {
        for reason in ["image", "log", "command", "window", "immediate", "a-future-probe"] {
            var state = StreamReadiness(mode: .gameReady)
            state.firstFrame(at: at(3))
            let detection = SunlightReadyDetection(match: "any", probes: [.init(type: "fullscreen"), .init(type: reason, matched: true)])
            state.gameReady(at: at(9), reason: reason, detection: detection)
            XCTAssertTrue(state.shouldReveal(at: at(9)), reason)
            XCTAssertEqual(state.detection?.matchedProbe(reason: reason)?.type, reason)
        }
    }

    func testDetectionBeforeTheFirstFrameWaitsForItAndTheGrace() {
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
        // The event was lost; GET /v1/sessions says ready, from a probe.
        state.session(session(state: "running", ready: true, reason: "image"), at: at(30))
        XCTAssertTrue(state.shouldReveal(at: at(30)))
    }

    func testTimeoutOffersShowStreamInsteadOfRevealing() {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(3))
        XCTAssertNil(state.offer(at: at(10)))
        state.gameReady(at: at(48), reason: "timeout", detection: SunlightReadyDetection(probes: [.init(type: "fullscreen", state: "none"), .init(type: "image", bestScore: 0.62, threshold: 0.9)]))
        assertNoTimedReveal(state)
        XCTAssertEqual(state.offer(at: at(48)), .notDetected)
        XCTAssertEqual(state.detection?.probes.compactMap(\.type), ["fullscreen", "image"])
        XCTAssertNil(state.detection?.matchedProbe(reason: "timeout"))
        state.showStream(at: at(52))
        XCTAssertTrue(state.shouldReveal(at: at(52)))
        XCTAssertEqual(state.revealDescription, "Show Stream")
    }

    func testPolledTimeoutOffersToo() {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(3))
        state.session(session(state: "running", ready: true, reason: "timeout"), at: at(50))
        assertNoTimedReveal(state)
        XCTAssertEqual(state.offer(at: at(50)), .notDetected)
    }

    func testDetectionAfterATimeoutStillReveals() {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(3))
        state.gameReady(at: at(48), reason: "timeout")
        state.gameReady(at: at(55), reason: "fullscreen")
        XCTAssertTrue(state.shouldReveal(at: at(55)))
        XCTAssertNil(state.offer(at: at(55)))
    }

    func testNoAnswerOffersShowStreamAfterALongWait() {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(3))
        XCTAssertNil(state.offer(at: at(3 + T.noAnswerOffer - 0.1)))
        XCTAssertEqual(state.offer(at: at(3 + T.noAnswerOffer)), .noAnswer)
        assertNoTimedReveal(state)
    }

    func testShowStreamOnlyWhenOffered() {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(3))
        state.showStream(at: at(10))
        XCTAssertNil(state.shownByUserAt)
        XCTAssertFalse(state.shouldReveal(at: at(10)))
    }

    func testGameStoppedOffersShowStream() {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(3))
        state.gameStarted(at: at(5))
        state.session(SunlightSession(id: "s1", provider: "steam", gameId: "570", state: "stopped"), at: at(9))
        assertNoTimedReveal(state)
        XCTAssertEqual(state.offer(at: at(9)), .gameStopped)
    }

    func testFirstReadyWins() {
        var state = StreamReadiness(mode: .gameReady)
        state.gameReady(at: at(10), reason: "fullscreen")
        state.gameReady(at: at(11), reason: "window")
        XCTAssertEqual(state.detectedAt, at(10))
        XCTAssertEqual(state.readyReason, "fullscreen")
    }

    // MARK: Sunlight without game_ready: the user shows the stream

    func testOldServerOffersShowStreamOnceFramesFlow() {
        var state = StreamReadiness(mode: .noDetection)
        state.connected(at: at(2))
        XCTAssertNil(state.offer(at: at(2)))
        state.firstFrame(at: at(3))
        XCTAssertEqual(state.offer(at: at(3)), .oldServer)
        state.gameStarted(at: at(5))
        XCTAssertEqual(state.phase, .finishing)
        // No timer: no reveal after game.started, however long.
        assertNoTimedReveal(state)
        state.showStream(at: at(30))
        XCTAssertTrue(state.shouldReveal(at: at(30)))
    }

    func testOldServerRunningSessionCountsAsStarted() {
        var state = StreamReadiness(mode: .noDetection)
        state.firstFrame(at: at(3))
        state.session(session(state: "starting"), at: at(4))
        XCTAssertEqual(state.phase, .starting)
        state.session(session(state: "running"), at: at(6))
        XCTAssertEqual(state.phase, .finishing)
        XCTAssertEqual(state.gameStartedAt, at(6))
        assertNoTimedReveal(state)
    }

    func testOldServerGameStopped() {
        var state = StreamReadiness(mode: .noDetection)
        state.firstFrame(at: at(2))
        state.gameStopped(at: at(6))
        XCTAssertEqual(state.offer(at: at(6)), .gameStopped)
        assertNoTimedReveal(state)
    }

    func testTimings() {
        XCTAssertEqual(T.firstFrameGrace, 0.3)
        XCTAssertEqual(T.noAnswerOffer, 60)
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

    // Payloads as Sunlight 2d976a2 sends them on Mewenn (README, "Game ready" > "Detection details").

    func testRealReadyFullscreen() throws {
        // Silksong, default probe: ready after 36 s.
        let ready = try XCTUnwrap(event("game.ready", #"{"id": "s7", "provider": "steam", "game_id": "1030300", "name": "Hollow Knight: Silksong", "state": "running", "started_at": "2026-11-30T09:00:00Z", "ready": true, "ready_at": "2026-11-30T09:00:36Z", "ready_reason": "fullscreen", "detection": {"match": "any", "elapsed_ms": 36001, "probes": [{"type": "fullscreen", "matched": true, "checks": 86, "state": "fullscreen"}]}, "reason": "fullscreen"}"#))
        guard case .gameReady(let session, let reason) = ready.kind else { return XCTFail() }
        XCTAssertEqual(reason, "fullscreen")
        let detection = try XCTUnwrap(session.detection)
        XCTAssertEqual(detection.match, "any")
        XCTAssertEqual(detection.elapsedMs, 36001)
        XCTAssertNil(detection.error)
        XCTAssertEqual(detection.probes, [.init(type: "fullscreen", matched: true, checks: 86, state: "fullscreen")])
        XCTAssertEqual(detection.matchedProbe(reason: reason)?.type, "fullscreen")
        XCTAssertEqual(StreamDetectionText.detected(detection, reason: reason), "Full screen window detected")

        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(4))
        state.session(session, at: at(36))
        XCTAssertTrue(state.shouldReveal(at: at(36)))
    }

    func testRealReadyImage() throws {
        // Silksong with an image probe next to the default one: reason image, score 0.987 / 0.9 after 39 s.
        let ready = try XCTUnwrap(event("game.ready", #"{"id": "s8", "provider": "steam", "game_id": "1030300", "state": "running", "ready": true, "ready_reason": "image", "detection": {"match": "any", "elapsed_ms": 39012, "probes": [{"type": "fullscreen", "matched": false, "checks": 93, "state": "shown"}, {"type": "image", "matched": true, "checks": 19, "score": 0.987, "best_score": 0.987, "threshold": 0.9}]}, "reason": "image"}"#))
        guard case .gameReady(let session, "image") = ready.kind else { return XCTFail() }
        let detection = try XCTUnwrap(session.detection)
        XCTAssertEqual(detection.probes.count, 2)
        let image = try XCTUnwrap(detection.matchedProbe(reason: "image"))
        XCTAssertEqual(image.type, "image")
        XCTAssertEqual(image.score, 0.987)
        XCTAssertEqual(image.bestScore, 0.987)
        XCTAssertEqual(image.threshold, 0.9)
        XCTAssertEqual(image.checks, 19)
        XCTAssertEqual(StreamDetectionText.detected(detection, reason: "image"), "Game screen detected")
    }

    func testRealTimeoutExplainsItself() throws {
        // Zelda OoT in a native Wayland window, invisible to X11: the default probe never sees it.
        let list = try SunlightJSON.decoder().decode(SunlightSessionList.self, from: Data("""
        {"sessions": [{"id": "s9", "provider": "custom", "game_id": "zelda-oot", "name": "The Legend of Zelda: Ocarina of Time",
          "state": "running", "ready": true, "ready_at": "2026-11-30T09:10:45Z", "ready_reason": "timeout",
          "detection": {"match": "any", "elapsed_ms": 45003, "error": "no display",
            "probes": [{"type": "fullscreen", "matched": false, "checks": 0, "state": "none", "error": "no display"},
                       {"type": "image", "matched": false, "checks": 108, "score": 0.41, "best_score": 0.62, "threshold": 0.9},
                       {"type": "window", "matched": false, "checks": 108, "state": "none"},
                       {"type": "log", "matched": false, "checks": 54, "error": "file missing"}]}}]}
        """.utf8))
        let session = try XCTUnwrap(list.sessions?.first)
        let detection = try XCTUnwrap(session.detection)
        XCTAssertEqual(detection.error, "no display")
        XCTAssertNil(detection.matchedProbe(reason: "timeout"))
        XCTAssertEqual(StreamDetectionText.explanation(detection), [
            "Full screen window: no display",
            "Image: best score \(0.62.formatted(.number)) / \(0.9.formatted(.number))",
            "Game window: no window",
            "Log: file missing",
            "no display",
        ])

        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(4))
        state.session(session, at: at(50))
        XCTAssertFalse(state.shouldReveal(at: at(3600)))
        XCTAssertEqual(state.offer(at: at(50)), .notDetected)
    }

    func testDetectionReadsLeniently() throws {
        // Unknown fields, a probe of the wrong type, odd values: what reads is kept.
        let ready = try XCTUnwrap(event("game.ready", #"{"id": "s1", "provider": "steam", "game_id": "570", "reason": "log", "detection": {"match": 3, "elapsed_ms": "soon", "future": {}, "probes": [{"type": "log", "matched": true, "checks": "many", "pattern": "Ready"}, 42, {"matched": "yes"}]}}"#))
        guard case .gameReady(let session, "log") = ready.kind else { return XCTFail() }
        let detection = try XCTUnwrap(session.detection)
        XCTAssertNil(detection.match)
        XCTAssertNil(detection.elapsedMs)
        XCTAssertEqual(detection.matchedProbe(reason: "log")?.type, "log")
        XCTAssertNil(detection.matchedProbe(reason: "log")?.checks)
        XCTAssertEqual(StreamDetectionText.detected(detection, reason: "log"), "Game signal detected in its log")

        // An unreadable detection doesn't lose the event.
        let odd = try XCTUnwrap(event("game.ready", #"{"id": "s1", "provider": "steam", "game_id": "570", "reason": "window", "detection": 42}"#))
        guard case .gameReady(let session2, "window") = odd.kind else { return XCTFail() }
        XCTAssertEqual(session2.detection?.probes, [])

        // No detection at all (game_ready without game_ready_probes): the reason still names the step.
        XCTAssertEqual(StreamDetectionText.detected(nil, reason: "window"), "Game window detected")
        XCTAssertNil(StreamDetectionText.detected(nil, reason: "immediate"))
        XCTAssertEqual(StreamDetectionText.explanation(nil), [])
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
