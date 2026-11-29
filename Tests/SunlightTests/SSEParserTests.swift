//
//  SSEParserTests.swift
//  The text/event-stream parser and the typed Sunlight events.
//

import XCTest

final class SSEParserTests: XCTestCase {
    func testDispatchesOnBlankLineWithEventIdAndRetry() {
        var parser = SSEParser()
        let messages = parser.feed("retry: 3000\n\nid: 7\nevent: download.progress\ndata: {\"a\":1}\n\n")
        XCTAssertEqual(messages, [SSEMessage(event: "download.progress", data: "{\"a\":1}", id: "7")])
        XCTAssertEqual(parser.retry, 3000)
        XCTAssertEqual(parser.lastEventID, "7")
    }

    func testCommentsPingsAndMissingEventName() {
        var parser = SSEParser()
        let messages = parser.feed(": ping\n\ndata: hello\n\n: ping\n\n")
        XCTAssertEqual(messages, [SSEMessage(event: "message", data: "hello", id: nil)])
    }

    func testMultilineDataAndOptionalSpace() {
        var parser = SSEParser()
        let messages = parser.feed("data:first\ndata: second\ndata\n\n")
        XCTAssertEqual(messages.first?.data, "first\nsecond\n")
    }

    func testCRLFAndCRLineEndingsSplitAcrossChunks() {
        var parser = SSEParser()
        var messages: [SSEMessage] = []
        let stream = Array("event: a\r\ndata: 1\r\n\r\nevent: b\rdata: 2\r\r".utf8)
        // Feed one byte at a time, so every CR and LF lands in its own chunk.
        for byte in stream {
            messages += parser.feed([byte])
        }
        XCTAssertEqual(messages.map(\.event), ["a", "b"])
        XCTAssertEqual(messages.map(\.data), ["1", "2"])
    }

    func testEventWithoutDataIsNotDispatchedAndResets() {
        var parser = SSEParser()
        XCTAssertEqual(parser.feed("event: lonely\n\ndata: x\n\n"), [SSEMessage(event: "message", data: "x", id: nil)])
    }

    func testIncompleteEventWaitsForBlankLine() {
        var parser = SSEParser()
        XCTAssertEqual(parser.feed("event: a\ndata: 1\n"), [])
        XCTAssertEqual(parser.feed("\n").count, 1)
    }

    func testUTF8SplitAcrossChunks() {
        var parser = SSEParser()
        let bytes = Array("data: Pokémon\n\n".utf8)
        let middle = bytes.firstIndex(of: 0xC3)! + 1
        XCTAssertEqual(parser.feed(bytes[..<middle]), [])
        XCTAssertEqual(parser.feed(bytes[middle...]).first?.data, "Pokémon")
    }

    // MARK: Sunlight events

    private func event(_ type: String, _ data: String) -> SunlightEvent? {
        SunlightEvent(message: SSEMessage(event: type, data: #"{"id": 3, "type": "\#(type)", "time": "2026-11-28T10:00:00Z", "data": \#(data)}"#, id: "3"))
    }

    func testSnapshot() throws {
        let kind = try XCTUnwrap(event("snapshot", """
        {"downloads": [{"provider": "steam", "id": "570", "state": "downloading", "progress": {"percent": 12}}],
         "sessions": [{"id": "s", "provider": "steam", "game_id": "10", "state": "running", "started_at": "2026-11-28T10:00:00Z"}]}
        """)).kind
        guard case .snapshot(let downloads, let sessions, _) = kind else {
            return XCTFail("\(kind)")
        }
        XCTAssertEqual(downloads.first?.progress?.percent, 12)
        XCTAssertEqual(sessions.first?.key, SunlightGameKey(provider: "steam", id: "10"))
    }

    func testDownloadEvents() throws {
        let progress = try XCTUnwrap(event("download.progress", #"{"provider": "steam", "id": "570", "name": "Dota 2", "state": "downloading", "progress": {"bytes_downloaded": 5, "bytes_total": 10, "speed_bps": 2, "eta_seconds": 3}}"#))
        guard case .download(let download, let attention) = progress.kind else { return XCTFail() }
        XCTAssertFalse(attention)
        XCTAssertEqual(download.progress?.fraction, 0.5)
        XCTAssertEqual(progress.id, 3)

        let hint = try XCTUnwrap(event("install.attention", #"{"provider": "steam", "id": "570", "state": "install_requested", "progress": {}, "hint": "confirm on the PC"}"#))
        guard case .download(let waiting, true) = hint.kind else { return XCTFail() }
        XCTAssertEqual(waiting.hint, "confirm on the PC")

        let state = try XCTUnwrap(event("download.state", #"{"provider": "steam", "id": "570", "name": "Dota 2", "from": "queued", "to": "downloading"}"#))
        guard case .downloadState(let ref, "queued", "downloading") = state.kind else { return XCTFail() }
        XCTAssertEqual(ref.key, SunlightGameKey(provider: "steam", id: "570"))
    }

    func testGameRefEvents() throws {
        let finished = try XCTUnwrap(event("install.finished", #"{"provider": "steam", "id": "570", "name": "Dota 2"}"#))
        guard case .installFinished(let ref) = finished.kind else { return XCTFail() }
        XCTAssertEqual(ref.name, "Dota 2")

        guard case .installCancelled = try XCTUnwrap(event("install.cancelled", #"{"provider": "steam", "id": "570"}"#)).kind else { return XCTFail() }
        guard case .uninstallFinished = try XCTUnwrap(event("uninstall.finished", #"{"provider": "steam", "id": "570"}"#)).kind else { return XCTFail() }
        guard case .metadataUpdated = try XCTUnwrap(event("metadata.updated", #"{"provider": "steam", "id": "570"}"#)).kind else { return XCTFail() }

        let artwork = try XCTUnwrap(event("artwork.updated", #"{"provider": "custom", "id": "celeste", "name": "Celeste", "artwork": {"portrait": "/v1/games/custom/celeste/artwork/portrait"}}"#))
        guard case .artworkUpdated(_, let art) = artwork.kind else { return XCTFail() }
        XCTAssertEqual(art?.portrait, "/v1/games/custom/celeste/artwork/portrait")
    }

    func testLibraryChangedWithoutData() throws {
        let message = SSEMessage(event: "library.changed", data: #"{"id": 9, "type": "library.changed", "time": "2026-11-28T10:00:00Z"}"#, id: "9")
        guard case .libraryChanged(nil) = try XCTUnwrap(SunlightEvent(message: message)).kind else { return XCTFail() }
    }

    func testSessionAndLaunchEvents() throws {
        let started = try XCTUnwrap(event("game.started", #"{"id": "s1", "provider": "steam", "game_id": "570", "name": "Dota 2", "state": "running", "started_at": "2026-11-28T10:00:00Z", "stream": {}}"#))
        guard case .sessionChanged("game.started", let session) = started.kind else { return XCTFail() }
        XCTAssertEqual(session.name, "Dota 2")

        let pending = try XCTUnwrap(event("game.launch_requested", #"{"provider": "steam", "game_id": "570", "name": "Dota 2", "requested_at": "2026-11-28T10:00:00Z", "expires_at": "2026-11-28T10:02:00Z"}"#))
        guard case .launchRequested(let launch) = pending.kind else { return XCTFail() }
        XCTAssertEqual(launch.key.id, "570")
    }

    func testFeatureEvents() throws {
        let cancelled = try XCTUnwrap(event("game.launch_cancelled", #"{"provider": "steam", "game_id": "570", "name": "Dota 2", "requested_at": "2026-11-28T10:00:00Z", "expires_at": "2026-11-28T10:02:00Z"}"#))
        guard case .launchCancelled(let pending) = cancelled.kind else { return XCTFail() }
        XCTAssertEqual(pending?.key, SunlightGameKey(provider: "steam", id: "570"))

        // Marks are omitted when false.
        let marks = try XCTUnwrap(event("marks.updated", #"{"provider": "steam", "id": "570", "name": "Dota 2", "favorite": true}"#))
        guard case .marksUpdated(let mark) = marks.kind else { return XCTFail() }
        XCTAssertEqual(mark.favorite, true)
        XCTAssertNil(mark.hidden)

        let activity = try XCTUnwrap(event("activity.updated", """
        {"provider": "steam", "id": "570", "name": "Dota 2",
         "activity": {"last_played": "2026-11-28T21:40:00Z", "last_session_seconds": 5400, "total_seconds": 72000, "sessions": 14},
         "session": {"session_id": "40a478e645e7bc6f", "seconds": 5400, "end_reason": "exited"}}
        """))
        guard case .activityUpdated(let ref, let summary) = activity.kind else { return XCTFail() }
        XCTAssertEqual(ref.key.id, "570")
        XCTAssertEqual(summary?.totalSeconds, 72000)
        XCTAssertEqual(summary?.sessions, 14)
    }

    func testUnknownEventKeepsItsGame() throws {
        let unknown = try XCTUnwrap(event("game.teleported", #"{"provider": "steam", "id": "570", "planet": "Mars"}"#))
        guard case .other(let ref) = unknown.kind else { return XCTFail() }
        XCTAssertEqual(ref?.key, SunlightGameKey(provider: "steam", id: "570"))
    }

    func testEventTypeFromJSONWhenSSEHasNoName() throws {
        let message = SSEMessage(event: "message", data: #"{"type": "library.changed", "data": null}"#, id: nil)
        XCTAssertEqual(SunlightEvent(message: message)?.type, "library.changed")
        XCTAssertNil(SunlightEvent(message: SSEMessage(event: "x", data: "not json", id: nil)))
    }
}
