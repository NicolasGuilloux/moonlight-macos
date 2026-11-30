//
//  ShowStreamFailureTests.swift
//  The launch after Show Stream (a detection timeout, Steam waiting on the PC, no answer from Sunlight, an old
//  server): a failed launch, or a game that closes right away, still ends with the launcher's alert, once the user
//  closes the stream (it stays open meanwhile); a game the user played and quit, or stopped, doesn't.
//

import XCTest

final class ShowStreamFailureTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: TimeInterval) -> Date {
        t0.addingTimeInterval(seconds)
    }

    private static let waitingUser = "Steam n'a pas lancé le jeu : il attendait une réponse sur le PC (contrat de licence). Réessayez et répondez depuis le stream."

    private func session(_ type: String, _ data: String) throws -> SunlightSession {
        let message = SSEMessage(event: type, data: #"{"id": 90, "type": "\#(type)", "time": "2026-11-30T21:10:00Z", "data": \#(data)}"#, id: "90")
        guard case .sessionChanged(_, let session) = try XCTUnwrap(SunlightEvent(message: message)).kind else {
            XCTFail("not a session event")
            throw XCTSkip()
        }
        return session
    }

    /// `game.stopped` as Sunlight 16f8149 sends it: `state` is `ended`.
    private func stopped(_ endReason: String, error: String? = nil, code: String? = nil, exitCode: Int? = nil) throws -> SunlightSession {
        var fields = [#""end_reason": "\#(endReason)""#]
        if let error { fields.append(#""error": "\#(error)""#) }
        if let code { fields.append(#""error_code": "\#(code)""#) }
        if let exitCode { fields.append(#""exit_code": \#(exitCode)"#) }
        return try session("game.stopped", #"{"id": "c7d8", "provider": "steam", "game_id": "480", "name": "Spacewar", "state": "ended", "started_at": "2026-11-30T21:05:00Z", "ended_at": "2026-11-30T21:10:00Z", \#(fields.joined(separator: ", ")), "stream": {"app_name": "Sunlight"}, "ready": false}"#)
    }

    private func live(_ state: String, attention: Bool = false) throws -> SunlightSession {
        let extra = attention ? #", "attention_code": "steam_waiting_user", "attention_detail": "ShowEula", "attention": "Steam attend l'acceptation du contrat de licence du jeu sur le PC : affichez le stream pour répondre.""# : ""
        return try session(attention ? "game.attention" : "game.started", #"{"id": "c7d8", "provider": "steam", "game_id": "480", "name": "Spacewar", "state": "\#(state)", "pid": 4100, "started_at": "2026-11-30T21:05:00Z"\#(extra), "stream": {}, "ready": false}"#)
    }

    /// Detection gave up at 2 min while the game ran (`game.ready` with `timeout`); the user showed the stream.
    private func shownAfterTimeout() throws -> StreamReadiness {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(2))
        state.session(try live("starting"), at: at(3))
        state.session(try live("running"), at: at(20))
        state.gameReady(at: at(140), reason: "timeout")
        XCTAssertEqual(state.offer(at: at(140)), .notDetected)
        state.showStream(at: at(141))
        XCTAssertTrue(state.shouldReveal(at: at(141)))
        return state
    }

    /// Steam waits on the PC (EULA): the user showed the stream to answer it.
    private func shownForAttention() throws -> StreamReadiness {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(2))
        state.session(try live("starting", attention: true), at: at(6))
        state.showStream(at: at(8))
        XCTAssertTrue(state.shouldReveal(at: at(8)))
        return state
    }

    // MARK: Failures after Show Stream

    func testShownForAttentionThenNobodyAnswered() throws {
        var state = try shownForAttention()
        XCTAssertTrue(state.launchMayStillFail(at: at(60)))
        state.gameEnded(try stopped("failed", error: Self.waitingUser, code: "steam_waiting_user"), at: at(188))
        let failure = try XCTUnwrap(state.failure)
        XCTAssertEqual(failure.code, "steam_waiting_user")
        XCTAssertEqual(failure.message, Self.waitingUser)
        XCTAssertTrue(failure.afterShowStream)
        // The user watches the stream: it stays open, and the alert waits for it to close.
        XCTAssertTrue(failure.waitsForTheStreamToClose)
        let alert = HostFailure.gameDidNotStart(failure, action: .launch("Spacewar"), host: "Mewenn")
        XCTAssertEqual(alert.title, "The Game Didn't Start")
        XCTAssertEqual(alert.explanation, Self.waitingUser)
        XCTAssertTrue(alert.details.contains("Sunlight code: steam_waiting_user"), alert.details)
        XCTAssertTrue(alert.details.contains("The stream was shown with Show Stream before the end."), alert.details)
        XCTAssertTrue(alert.canRetry)
    }

    /// A failed launch is one however long it waited (a start timeout after 3 min).
    func testShownAfterNoAnswerThenStartTimeout() throws {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(2))
        state.session(try live("starting"), at: at(3))
        XCTAssertEqual(state.offer(at: at(62)), .noAnswer)
        state.showStream(at: at(62))
        state.gameEnded(try stopped("failed", error: "Le jeu n'a pas démarré à temps.", code: "start_timeout"), at: at(183))
        XCTAssertEqual(state.failure?.code, "start_timeout")
        XCTAssertEqual(state.failure?.afterShowStream, true)
    }

    func testShownThenExitedQuickly() throws {
        var state = try shownForAttention()
        // Answered: the game runs, then crashes 5 s later, before Sunlight saw it.
        state.session(try live("running"), at: at(30))
        XCTAssertTrue(state.launchMayStillFail(at: at(31)))
        state.gameEnded(try stopped("exited", exitCode: 139), at: at(35))
        let failure = try XCTUnwrap(state.failure)
        XCTAssertEqual(failure.endReason, "exited")
        XCTAssertEqual(failure.exitCode, 139)
        XCTAssertTrue(failure.waitsForTheStreamToClose)
        let alert = HostFailure.gameDidNotStart(failure, action: .launch("Spacewar"), host: "Mewenn")
        XCTAssertEqual(alert.title, "The Game Closed")
        XCTAssertEqual(alert.explanation, "The game closed on Mewenn right after it started.")
        XCTAssertTrue(alert.details.contains("Exit code: 139"), alert.details)
    }

    /// An old server (no `game_ready`): the session vanished without its event, 10 s after the stream was shown.
    func testOldServerShownThenVanished() throws {
        var state = StreamReadiness(mode: .noDetection)
        state.firstFrame(at: at(2))
        state.session(try live("running"), at: at(4))
        XCTAssertEqual(state.offer(at: at(4)), .oldServer)
        state.showStream(at: at(5))
        state.gameEnded(nil, at: at(15))
        XCTAssertEqual(state.failure, SunlightLaunchFailure(afterShowStream: true))
        XCTAssertEqual(state.failure?.waitsForTheStreamToClose, true)
    }

    /// Declined the EULA: the game exits before it ever ran.
    func testShownForAttentionThenExitedBeforeRunning() throws {
        var state = try shownForAttention()
        state.gameEnded(try stopped("exited", exitCode: 0), at: at(20))
        XCTAssertNotNil(state.failure)
    }

    // MARK: Not failures

    func testShownThenPlayedThenQuit() throws {
        var state = try shownAfterTimeout()
        // Played 20 minutes after Show Stream, then quit from the game.
        XCTAssertTrue(state.launchMayStillFail(at: at(150)))
        XCTAssertFalse(state.launchMayStillFail(at: at(141 + 60)))
        state.gameEnded(try stopped("exited", exitCode: 0), at: at(141 + 1200))
        XCTAssertNil(state.failure)
    }

    /// The game ran 2 min before the timeout, unseen: the run counts from Show Stream, when it was both running and
    /// on screen. Ending 30 s later is still a short run; after a minute, the user played it.
    func testShownLongAfterItRanThenQuitSoon() throws {
        var state = try shownAfterTimeout()
        state.gameEnded(try stopped("exited"), at: at(171))
        XCTAssertNotNil(state.failure, "30 s after it was both running and shown: still a short run")
        var played = try shownAfterTimeout()
        played.gameEnded(try stopped("exited"), at: at(141 + 61))
        XCTAssertNil(played.failure)
    }

    func testShownThenStopped() throws {
        var state = try shownForAttention()
        state.gameEnded(try stopped("stopped"), at: at(12))
        XCTAssertNil(state.failure)
        XCTAssertFalse(state.launchMayStillFail(at: at(12)))
    }

    func testShownThenDetectedThenEnded() throws {
        var state = try shownForAttention()
        state.session(try live("running"), at: at(30))
        state.gameReady(at: at(34), reason: "fullscreen")
        XCTAssertFalse(state.launchMayStillFail(at: at(34)))
        state.gameEnded(try stopped("exited", exitCode: 1), at: at(36))
        XCTAssertNil(state.failure)
    }

    /// Streams that show with their first frame never follow a game.
    func testFirstFrameModeNeverFollows() throws {
        var state = StreamReadiness(mode: .firstFrame)
        state.firstFrame(at: at(1))
        XCTAssertFalse(state.launchMayStillFail(at: at(2)))
        state.gameEnded(try stopped("failed", code: "start_timeout"), at: at(3))
        XCTAssertNil(state.failure)
    }

    func testNotShownByTheUserIsNotFollowedAfterward() throws {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(2))
        state.gameReady(at: at(10), reason: "fullscreen")
        XCTAssertFalse(state.launchMayStillFail(at: at(11)))
    }

    func testTimings() {
        XCTAssertEqual(StreamRevealTiming.shortRun, 60)
        XCTAssertEqual(StreamRevealTiming.shownPollInterval, 5)
    }
}
