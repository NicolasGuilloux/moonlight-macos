//
//  LaunchFailureTests.swift
//  A game that ends before it's on screen, while the loading screen waits for it: Sunlight's `game.stopped`
//  with `end_reason` failed (Steam not responding, logged off, start timeout), a game that exits first, and the
//  launcher's alert for it.
//

import XCTest

final class LaunchFailureTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: TimeInterval) -> Date {
        t0.addingTimeInterval(seconds)
    }

    private static let notResponding = "Steam n'a pas lancé le jeu : le client Steam ne répond plus aux commandes. Redémarrez Steam sur le PC, puis réessayez."
    private static let loggedOff = "Steam n'a pas lancé le jeu : le client Steam est déconnecté de son compte. Redémarrez Steam sur le PC (ou reconnectez-vous), puis réessayez."

    /// `game.stopped` as Sunlight cfd97cc sends it (session.Manager.end): the state stays the one the game had,
    /// `ended_at` says it ended, and `error` is rendered in the client's language from `error_code`.
    private func stoppedEvent(endReason: String, error: String? = nil, errorCode: String? = nil, exitCode: Int? = nil) throws -> SunlightSession {
        var fields = [#""end_reason": "\#(endReason)""#]
        if let error {
            fields.append(#""error": "\#(error)""#)
        }
        if let errorCode {
            fields.append(#""error_code": "\#(errorCode)""#)
        }
        if let exitCode {
            fields.append(#""exit_code": \#(exitCode)"#)
        }
        let data = #"{"id": "a1b2c3d4", "provider": "steam", "game_id": "1030300", "name": "Hollow Knight: Silksong", "state": "starting", "pid": 4242, "started_at": "2026-11-30T15:41:02.118Z", "ended_at": "2026-11-30T15:41:27.301Z", \#(fields.joined(separator: ", ")), "stream": {"app_id": "881448767", "app_name": "Sunlight", "width": 2560, "height": 1440, "fps": 120}, "ready": false}"#
        let message = SSEMessage(event: "game.stopped", data: #"{"id": 41, "type": "game.stopped", "time": "2026-11-30T15:41:27.301Z", "data": \#(data)}"#, id: "41")
        let event = try XCTUnwrap(SunlightEvent(message: message))
        guard case .sessionChanged(let type, let session) = event.kind else {
            XCTFail("\(event.kind)")
            throw XCTSkip()
        }
        XCTAssertEqual(type, "game.stopped")
        return session
    }

    /// A launch waiting for Sunlight to see the game, with the stream's first frames already there.
    private func waiting(_ mode: StreamRevealMode = .gameReady) -> StreamReadiness {
        var state = StreamReadiness(mode: mode)
        state.firstFrame(at: at(3))
        state.session(SunlightSession(id: "a1b2c3d4", provider: "steam", gameId: "1030300", state: "starting"), at: at(4))
        return state
    }

    // MARK: Parsing

    func testSteamNotRespondingEvent() throws {
        let session = try stoppedEvent(endReason: "failed", error: Self.notResponding, errorCode: "steam_not_responding")
        XCTAssertEqual(session.key, SunlightGameKey(provider: "steam", id: "1030300"))
        XCTAssertFalse(session.isActive)
        XCTAssertEqual(session.endReason, "failed")
        XCTAssertEqual(session.errorCode, "steam_not_responding")
        XCTAssertEqual(session.error, Self.notResponding)
        XCTAssertNil(session.exitCode)
        XCTAssertEqual(session.endedAt?.date, ISO8601DateFormatter().date(from: "2026-11-30T15:41:27Z")?.addingTimeInterval(0.301))
    }

    // MARK: The loading screen's state

    func testSteamNotRespondingFailsTheLaunch() throws {
        var state = waiting()
        state.session(try stoppedEvent(endReason: "failed", error: Self.notResponding, errorCode: "steam_not_responding"), at: at(28))
        let failure = try XCTUnwrap(state.failure)
        XCTAssertEqual(failure.message, Self.notResponding)
        XCTAssertEqual(failure.code, "steam_not_responding")
        XCTAssertTrue(failure.isFailed)
        // The loading screen is up: the stream closes and the alert shows at once.
        XCTAssertFalse(failure.waitsForTheStreamToClose)
        // Never the stream instead.
        XCTAssertFalse(state.shouldReveal(at: at(3600)))
    }

    func testSteamLoggedOffFailsTheLaunch() throws {
        var state = waiting()
        state.gameEnded(try stoppedEvent(endReason: "failed", error: Self.loggedOff, errorCode: "steam_logged_off"), at: at(28))
        XCTAssertEqual(state.failure, SunlightLaunchFailure(message: Self.loggedOff, code: "steam_logged_off", endReason: "failed"))
    }

    func testStartTimeoutFailsTheLaunch() throws {
        var state = waiting()
        state.gameEnded(try stoppedEvent(endReason: "failed", error: "Le jeu n'a pas démarré à temps.", errorCode: "start_timeout"), at: at(120))
        XCTAssertEqual(state.failure?.message, "Le jeu n'a pas démarré à temps.")
        XCTAssertEqual(state.failure?.code, "start_timeout")
    }

    /// Older Sunlights: a failure with only its English error, no code.
    func testFailedWithoutCode() throws {
        var state = waiting()
        state.gameEnded(try stoppedEvent(endReason: "failed", error: "the game did not start in time"), at: at(120))
        XCTAssertEqual(state.failure, SunlightLaunchFailure(message: "the game did not start in time", endReason: "failed"))
    }

    func testGameThatExitsBeforeItIsReady() throws {
        var state = waiting()
        state.gameEnded(try stoppedEvent(endReason: "exited", exitCode: 3221225477), at: at(12))
        let failure = try XCTUnwrap(state.failure)
        XCTAssertNil(failure.message)
        XCTAssertFalse(failure.isFailed)
        XCTAssertEqual(failure.exitCode, 3221225477)
    }

    /// Gone from GET /v1/sessions without its `game.stopped`.
    func testSessionGoneWithoutItsEvent() {
        var state = waiting()
        state.gameEnded(nil, at: at(12))
        XCTAssertEqual(state.failure, SunlightLaunchFailure())
    }

    func testBlankErrorIsNoMessage() throws {
        var state = waiting()
        state.gameEnded(try stoppedEvent(endReason: "failed", error: "  "), at: at(12))
        XCTAssertNil(state.failure?.message)
    }

    /// Without the first frame too: Sunshine may end the stream before any.
    func testFailsBeforeTheFirstFrame() throws {
        var state = StreamReadiness(mode: .gameReady)
        state.gameEnded(try stoppedEvent(endReason: "failed", error: Self.notResponding, errorCode: "steam_not_responding"), at: at(26))
        XCTAssertEqual(state.failure?.code, "steam_not_responding")
    }

    func testFailsWithoutGameReadyToo() throws {
        var state = waiting(.noDetection)
        state.gameEnded(try stoppedEvent(endReason: "failed", error: Self.notResponding, errorCode: "steam_not_responding"), at: at(26))
        XCTAssertEqual(state.failure?.code, "steam_not_responding")
    }

    // MARK: Not a failed launch

    func testGameOnScreenThenEndedIsNoFailure() throws {
        var state = waiting()
        state.gameReady(at: at(10), reason: "fullscreen")
        state.gameEnded(try stoppedEvent(endReason: "exited"), at: at(11))
        XCTAssertNil(state.failure)
    }

    /// Shown with Show Stream, then failed: still a failure (ShowStreamFailureTests has the details).
    func testShownByTheUserThenFailedIsAFailure() throws {
        var state = waiting()
        state.gameReady(at: at(30), reason: "timeout")
        state.showStream(at: at(31))
        state.gameEnded(try stoppedEvent(endReason: "failed", error: "x"), at: at(40))
        XCTAssertEqual(state.failure, SunlightLaunchFailure(message: "x", endReason: "failed", afterShowStream: true))
    }

    /// Stopped by someone (Cancel, another device): Show Stream, as before.
    func testStoppedIsNoFailure() throws {
        var state = waiting()
        state.session(try stoppedEvent(endReason: "stopped"), at: at(12))
        XCTAssertNil(state.failure)
        XCTAssertEqual(state.offer(at: at(12)), .gameStopped)
    }

    func testFirstFrameModeNeverFails() throws {
        var state = StreamReadiness(mode: .firstFrame)
        state.firstFrame(at: at(1))
        state.gameEnded(try stoppedEvent(endReason: "failed", error: Self.notResponding, errorCode: "steam_not_responding"), at: at(2))
        XCTAssertNil(state.failure)
    }

    func testFirstFailureWins() throws {
        var state = waiting()
        state.gameEnded(try stoppedEvent(endReason: "failed", error: Self.notResponding, errorCode: "steam_not_responding"), at: at(26))
        state.gameEnded(nil, at: at(27))
        XCTAssertEqual(state.failure?.code, "steam_not_responding")
    }

    func testTimings() {
        XCTAssertEqual(StreamRevealTiming.endEventGrace, 1.5)
        XCTAssertEqual(StreamRevealTiming.terminationGrace, 4)
    }

    // MARK: The alert

    func testAlertShowsSunlightsError() throws {
        var state = waiting()
        state.gameEnded(try stoppedEvent(endReason: "failed", error: Self.notResponding, errorCode: "steam_not_responding"), at: at(26))
        let failure = HostFailure.gameDidNotStart(try XCTUnwrap(state.failure), action: .launch("Hollow Knight: Silksong"), host: "Mewenn")
        XCTAssertEqual(failure.title, "The Game Didn't Start")
        XCTAssertEqual(failure.explanation, Self.notResponding)
        XCTAssertTrue(failure.details.contains("Sunlight code: steam_not_responding"), failure.details)
        XCTAssertTrue(failure.details.contains("End: failed"), failure.details)
        XCTAssertTrue(failure.canRetry)
        XCTAssertFalse(failure.suggestsSunshineRestart)
    }

    func testAlertWithoutSunlightsError() {
        let failed = HostFailure.gameDidNotStart(SunlightLaunchFailure(endReason: "failed"), action: .launch("Hades"), host: "Mewenn")
        XCTAssertEqual(failed.explanation, "Sunlight couldn't start the game on Mewenn. Try again.")
        XCTAssertFalse(failed.details.contains("Sunlight code"))

        let exited = HostFailure.gameDidNotStart(SunlightLaunchFailure(endReason: "exited", exitCode: 1), action: .launch("Hades"), host: "Mewenn")
        XCTAssertEqual(exited.explanation, "The game closed on Mewenn before it appeared on screen.")
        XCTAssertTrue(exited.details.contains("Exit code: 1"), exited.details)

        let gone = HostFailure.gameDidNotStart(SunlightLaunchFailure(), action: .launch("Hades"), host: "Mewenn")
        XCTAssertEqual(gone.explanation, "The game closed on Mewenn before it appeared on screen.")
        XCTAssertTrue(gone.details.contains("End: session gone without game.stopped"), gone.details)
    }
}
