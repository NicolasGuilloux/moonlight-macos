//
//  SteamWaitingUserTests.swift
//  Sunlight 16f8149: Steam waiting for an answer on the PC during a launch (`game.attention`, a game's licence
//  agreement), `game.stopped` with `state: "ended"`, the games' `library_label`, `platform_name` and
//  `install_size`, a play time without a date, and sizes in decimal units.
//

import XCTest

final class SteamWaitingUserTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: TimeInterval) -> Date {
        t0.addingTimeInterval(seconds)
    }

    private static let eula = "Steam attend l'acceptation du contrat de licence du jeu sur le PC : affichez le stream pour répondre."

    private func event(_ type: String, _ data: String) throws -> SunlightEvent.Kind {
        let message = SSEMessage(event: type, data: #"{"id": 77, "type": "\#(type)", "time": "2026-11-30T19:40:03Z", "data": \#(data)}"#, id: "77")
        return try XCTUnwrap(SunlightEvent(message: message)).kind
    }

    private func session(_ type: String, _ data: String) throws -> SunlightSession {
        guard case .sessionChanged(let kind, let session) = try event(type, data) else {
            XCTFail("not a session event")
            throw XCTSkip()
        }
        XCTAssertEqual(kind, type)
        return session
    }

    /// `game.attention` as Sunlight 16f8149 sends it for Spacewar's EULA (session.Manager, Steam console log).
    private func attentionSession() throws -> SunlightSession {
        try session("game.attention", #"{"id": "e5f6", "provider": "steam", "game_id": "480", "name": "Spacewar", "state": "starting", "pid": 5120, "started_at": "2026-11-30T19:39:58Z", "attention_code": "steam_waiting_user", "attention_detail": "ShowEula", "attention": "\#(Self.eula)", "stream": {"app_id": "881448767", "app_name": "Sunlight"}, "ready": false}"#)
    }

    /// The same session once the dialog was answered: the attention fields are gone.
    private func answeredSession(state: String = "starting") throws -> SunlightSession {
        try session("game.attention", #"{"id": "e5f6", "provider": "steam", "game_id": "480", "name": "Spacewar", "state": "\#(state)", "pid": 5120, "started_at": "2026-11-30T19:39:58Z", "stream": {}, "ready": false}"#)
    }

    private func waiting() -> StreamReadiness {
        var state = StreamReadiness(mode: .gameReady)
        state.firstFrame(at: at(2))
        state.session(SunlightSession(id: "e5f6", provider: "steam", gameId: "480", state: "starting"), at: at(3))
        return state
    }

    // MARK: Parsing

    func testAttentionEvent() throws {
        let session = try attentionSession()
        XCTAssertTrue(session.isActive)
        XCTAssertEqual(session.attentionCode, "steam_waiting_user")
        XCTAssertEqual(session.attentionDetail, "ShowEula")
        XCTAssertEqual(session.attention, Self.eula)
        XCTAssertEqual(session.attentionText, Self.eula)
        XCTAssertNil(try answeredSession().attentionText)
    }

    func testAttentionWithoutTextStillSaysSo() {
        var session = SunlightSession(id: "s", provider: "steam", gameId: "480", state: "starting")
        session.attentionCode = "steam_waiting_user"
        session.attention = " "
        XCTAssertEqual(session.attentionText, "Steam is waiting for an answer on the PC.")
    }

    /// Sunlight 16f8149: the ended session says `ended`, and keeps `attention_detail`.
    func testStoppedSessionSaysEnded() throws {
        let ended = try session("game.stopped", #"{"id": "e5f6", "provider": "steam", "game_id": "480", "name": "Spacewar", "state": "ended", "started_at": "2026-11-30T19:39:58Z", "ended_at": "2026-11-30T19:42:58Z", "end_reason": "failed", "error_code": "steam_waiting_user", "error": "Steam n'a pas lancé le jeu : il attendait une réponse sur le PC.", "attention_detail": "ShowEula", "stream": {}, "ready": false}"#)
        XCTAssertFalse(ended.isActive)
        XCTAssertNil(ended.attentionText)
        XCTAssertEqual(ended.attentionDetail, "ShowEula")
        // Without ended_at too: the state alone ends it.
        XCTAssertFalse(SunlightSession(id: "x", provider: "steam", gameId: "1", state: "ended").isActive)
    }

    // MARK: The loading screen's state

    func testAttentionOffersShowStreamAtOnce() throws {
        var state = waiting()
        XCTAssertNil(state.offer(at: at(4)))
        state.session(try attentionSession(), at: at(5))
        XCTAssertEqual(state.attention, Self.eula)
        XCTAssertEqual(state.attentionDetail, "ShowEula")
        XCTAssertEqual(state.offer(at: at(5)), .attention)
        // Never shown on its own: the user answers through the stream.
        XCTAssertFalse(state.shouldReveal(at: at(3600)))
        XCTAssertEqual(state.phase, .starting)
    }

    func testShowStreamDuringAttention() throws {
        var state = waiting()
        state.session(try attentionSession(), at: at(5))
        state.showStream(at: at(6))
        XCTAssertEqual(state.shownByUserAt, at(6))
        XCTAssertTrue(state.shouldReveal(at: at(6)))
    }

    /// Before the first frame there's nothing to show yet: the text alone.
    func testAttentionBeforeTheFirstFrame() throws {
        var state = StreamReadiness(mode: .gameReady)
        state.session(try attentionSession(), at: at(1))
        XCTAssertEqual(state.attention, Self.eula)
        XCTAssertNil(state.offer(at: at(1)))
        state.firstFrame(at: at(2))
        XCTAssertEqual(state.offer(at: at(2)), .attention)
    }

    /// Answered on the PC: the wait for game.ready goes on, and the stream shows once the game is seen.
    func testAnsweredOnThePCKeepsWaiting() throws {
        var state = waiting()
        state.session(try attentionSession(), at: at(5))
        state.session(try answeredSession(), at: at(20))
        XCTAssertNil(state.attention)
        XCTAssertNil(state.offer(at: at(20)))
        state.session(try answeredSession(state: "running"), at: at(25))
        XCTAssertEqual(state.phase, .finishing)
        state.gameReady(at: at(30), reason: "fullscreen")
        XCTAssertTrue(state.shouldReveal(at: at(30.3)))
    }

    func testAttentionWithoutGameReady() throws {
        var state = StreamReadiness(mode: .noDetection)
        state.firstFrame(at: at(2))
        state.session(try attentionSession(), at: at(5))
        XCTAssertEqual(state.offer(at: at(5)), .attention)
    }

    func testFirstFrameModeIgnoresAttention() throws {
        var state = StreamReadiness(mode: .firstFrame)
        state.firstFrame(at: at(1))
        state.session(try attentionSession(), at: at(2))
        XCTAssertNotEqual(state.offer(at: at(2)), .attention)
    }

    /// Nobody answered: the usual failure, with Sunlight's text and code.
    func testNobodyAnsweredFails() throws {
        var state = waiting()
        state.session(try attentionSession(), at: at(5))
        let ended = try session("game.stopped", #"{"id": "e5f6", "provider": "steam", "game_id": "480", "name": "Spacewar", "state": "ended", "started_at": "2026-11-30T19:39:58Z", "ended_at": "2026-11-30T19:42:58Z", "end_reason": "failed", "error_code": "steam_waiting_user", "error": "Steam n'a pas lancé le jeu : il attendait une réponse sur le PC.", "attention_detail": "ShowEula", "ready": false}"#)
        state.gameEnded(ended, at: at(180))
        XCTAssertNil(state.attention)
        XCTAssertEqual(state.failure?.code, "steam_waiting_user")
        XCTAssertEqual(state.failure?.message, "Steam n'a pas lancé le jeu : il attendait une réponse sur le PC.")
        let alert = HostFailure.gameDidNotStart(try XCTUnwrap(state.failure), action: .launch("Spacewar"), host: "Mewenn")
        XCTAssertTrue(alert.details.contains("Sunlight code: steam_waiting_user"), alert.details)
        XCTAssertTrue(alert.canRetry)
    }

    func testSessionEndedThroughSessionAlsoClearsAttention() throws {
        var state = waiting()
        state.session(try attentionSession(), at: at(5))
        var ended = try answeredSession(state: "ended")
        ended.endReason = "failed"
        state.session(ended, at: at(180))
        XCTAssertNil(state.attention)
        XCTAssertNotNil(state.failure)
    }

    // MARK: Games

    func testNewGameFields() throws {
        let data = Data(#"""
        {"games": [
          {"provider": "steam", "id": "1145360", "name": "Hades", "kind": "game", "installed": false, "owned": true,
           "state": "not_installed", "library": "/mnt/games/SteamLibrary", "library_label": "Games",
           "install_size": 11234567890, "playtime_minutes": 1234, "categories": []},
          {"provider": "custom", "id": "zelda-totk", "name": "Zelda: Tears of the Kingdom", "installed": true,
           "library": "switch", "library_label": "Switch", "platform": "switch", "platform_name": "Nintendo Switch",
           "size_on_disk": 16300000000}
        ]}
        """#.utf8)
        let games = try SunlightJSON.decoder().decode(SunlightGameList.self, from: data).games
        XCTAssertEqual(games[0].libraryLabel, "Games")
        XCTAssertEqual(games[0].libraryText, "Games")
        XCTAssertEqual(games[0].installSize, 11_234_567_890)
        XCTAssertNil(games[0].platformName)
        XCTAssertTrue(games[0].hasPlayTimeWithoutDate)
        XCTAssertEqual(games[1].platformName, "Nintendo Switch")
        XCTAssertEqual(games[1].libraryText, "Switch")
        XCTAssertNil(games[1].installSize)
    }

    /// Older servers: no label. A path is shown, never a bare id such as `switch`.
    func testLibraryWithoutLabel() {
        var game = SunlightGame(provider: "custom", id: "a", name: "A")
        game.library = "switch"
        XCTAssertNil(game.libraryText)
        game.library = "/mnt/games/SteamLibrary"
        XCTAssertEqual(game.libraryText, "/mnt/games/SteamLibrary")
        game.libraryLabel = "  "
        XCTAssertEqual(game.libraryText, "/mnt/games/SteamLibrary")
    }

    func testPlayTimeWithoutDate() {
        var game = SunlightGame(provider: "steam", id: "70", name: "Half-Life")
        XCTAssertFalse(game.hasPlayTimeWithoutDate)
        game.playtimeMinutes = 0
        XCTAssertFalse(game.hasPlayTimeWithoutDate)
        game.playtimeMinutes = 312
        XCTAssertTrue(game.hasPlayTimeWithoutDate)
        game.lastPlayed = try? SunlightJSON.decoder().decode(SunlightDate.self, from: Data(#""2024-11-26T05:46:40Z""#.utf8))
        XCTAssertNotNil(game.lastPlayed?.date)
        XCTAssertFalse(game.hasPlayTimeWithoutDate)
    }

    // MARK: Sizes

    /// Decimal units, as Sunlight's texts: 6.5 TB (binary units would say 5.9).
    func testSizesAreDecimal() {
        let text = SunlightSize.text(6_500_000_000_000)
        XCTAssertTrue(text.hasPrefix("6.5") || text.hasPrefix("6,5"), text)
        let gigabytes = SunlightSize.text(11_234_567_890)
        XCTAssertTrue(gigabytes.hasPrefix("11.2") || gigabytes.hasPrefix("11,2"), gigabytes)
    }
}
