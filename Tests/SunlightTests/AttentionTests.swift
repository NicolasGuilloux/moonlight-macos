//
//  AttentionTests.swift
//  `install.attention` for every download state (an install, a cancel or an uninstall the store client doesn't
//  react to), the server's hint kept while the state holds and dropped when it changes, the waiting downloads
//  worth reading again (Steam's restart to remove a game changes the hint without an event), and the download
//  the cancel and uninstall requests answer with. Payloads as Sunlight d7d4647 sends them on Mewenn.
//

import XCTest

final class AttentionTests: XCTestCase {
    private let clair = SunlightGameKey(provider: "steam", id: "1903340")
    private let endpoint = SunlightEndpoint(host: "pc.test", port: 47900)

    override func setUp() {
        super.setUp()
        FakeSunlight.reset()
    }

    private func event(_ type: String, _ data: String) throws -> SunlightEvent.Kind {
        try XCTUnwrap(SunlightEvent(message: SSEMessage(event: type, data: #"{"id": 12, "type": "\#(type)", "time": "2026-11-30T11:43:19Z", "data": \#(data)}"#, id: "12"))).kind
    }

    private func download(_ json: String) throws -> SunlightDownload {
        try SunlightJSON.decoder().decode(SunlightDownload.self, from: Data(json.utf8))
    }

    /// The cancel of Clair Obscur from the iPhone, 30 s later: Steam's uninstall dialog waits for a click on the PC.
    private let cancelAttention = """
    {"provider":"steam","id":"1903340","name":"Clair Obscur: Expedition 33","state":"uninstalling",
     "progress":{"bytes_downloaded":1073741824,"bytes_total":53687091200,"percent":2,"speed_bps":0},
     "requested_at":"2026-11-30T11:30:02Z","updated_at":"2026-11-30T11:42:49Z",
     "hint":"No reaction from Steam yet: the client may be showing a dialog that needs a click on the PC."}
    """

    /// The same cancel with `--steam-uninstall restart`: no dialog, Steam restarts once the stream ends.
    private let restartWaiting = """
    {"provider":"steam","id":"1903340","name":"Clair Obscur: Expedition 33","state":"uninstalling",
     "hint":"Steam restarts to remove the game, without its dialog, as soon as no game or stream is running (a stream is running)."}
    """

    // MARK: Decoding

    func testAttentionEventForACancel() throws {
        guard case .download(let waiting, true) = try event("install.attention", cancelAttention) else { return XCTFail("not an attention") }
        XCTAssertEqual(waiting.key, clair)
        XCTAssertEqual(waiting.installState, .uninstalling)
        XCTAssertEqual(waiting.hint, "No reaction from Steam yet: the client may be showing a dialog that needs a click on the PC.")
        XCTAssertEqual(SunlightAttentionKind(waiting.installState), .removal)
    }

    func testAttentionKinds() {
        XCTAssertEqual(SunlightAttentionKind(.installRequested), .install)
        XCTAssertEqual(SunlightAttentionKind(.uninstalling), .removal)
        for state in [SunlightInstallState.queued, .downloading, .paused, .updateRequired, .unknown] {
            XCTAssertEqual(SunlightAttentionKind(state), .other, "\(state)")
        }
    }

    // MARK: Attention

    func testAttentionInEveryState() throws {
        for state in ["install_requested", "queued", "downloading", "paused", "uninstalling"] {
            let downloads = SunlightDownloads()
            downloads.flagAttention(try download(#"{"provider":"steam","id":"1903340","name":"Clair Obscur","state":"\#(state)","hint":"Look at the PC."}"#))
            XCTAssertTrue(downloads.needsAttention(clair), state)
            XCTAssertEqual(downloads.attentionDownloads.map(\.key), [clair], state)
            XCTAssertEqual(downloads[clair]?.hint, "Look at the PC.", state)
        }
    }

    func testAttentionHoldsWhileTheStateDoes() throws {
        let downloads = SunlightDownloads()
        downloads.update(try download(#"{"provider":"steam","id":"1903340","name":"Clair Obscur","state":"downloading"}"#))
        downloads.setState("uninstalling", for: SunlightGameRef(provider: "steam", id: "1903340", name: "Clair Obscur"))
        guard case .download(let waiting, true) = try event("install.attention", cancelAttention) else { return XCTFail() }
        downloads.flagAttention(waiting)
        // A progress event in the same state, without the hint, keeps both.
        downloads.update(try download(#"{"provider":"steam","id":"1903340","state":"uninstalling","progress":{"bytes_downloaded":0}}"#))
        XCTAssertTrue(downloads.needsAttention(clair))
        XCTAssertNotNil(downloads[clair]?.hint)
        // GET /v1/downloads, still uninstalling: kept, with the server's latest hint.
        downloads.replaceAll([try download(restartWaiting)])
        XCTAssertTrue(downloads.needsAttention(clair))
        XCTAssertEqual(downloads[clair]?.hint?.hasPrefix("Steam restarts to remove the game"), true)
    }

    func testAttentionClearsWhenTheStateChanges() throws {
        let downloads = SunlightDownloads()
        downloads.flagAttention(try download(#"{"provider":"steam","id":"1903340","name":"Clair Obscur","state":"install_requested","hint":"Confirm on the PC."}"#))
        // The click on the PC: Steam queues the download.
        downloads.setState("queued", for: SunlightGameRef(provider: "steam", id: "1903340", name: nil))
        XCTAssertFalse(downloads.needsAttention(clair))
        XCTAssertNil(downloads[clair]?.hint, "the hint was about the request")
        XCTAssertTrue(downloads.attentionDownloads.isEmpty)
    }

    func testAttentionClearsWhenTheDownloadGoes() throws {
        // uninstall.finished or install.cancelled remove the download.
        let downloads = SunlightDownloads()
        downloads.flagAttention(try download(cancelAttention))
        downloads.remove(clair)
        XCTAssertFalse(downloads.needsAttention(clair))
        // Gone from GET /v1/downloads (after a reconnection).
        downloads.flagAttention(try download(cancelAttention))
        downloads.replaceAll([])
        XCTAssertFalse(downloads.needsAttention(clair))
        // In another state there.
        downloads.flagAttention(try download(cancelAttention))
        downloads.replaceAll([try download(#"{"provider":"steam","id":"1903340","state":"downloading"}"#)])
        XCTAssertFalse(downloads.needsAttention(clair))
    }

    func testRuntimesNeverNeedAttention() throws {
        let downloads = SunlightDownloads()
        downloads.flagAttention(try download(#"{"provider":"steam","id":"1628350","state":"install_requested","dependency":true,"dependency_of":"1903340","hint":"x"}"#))
        XCTAssertTrue(downloads.attention.isEmpty)
        XCTAssertNil(downloads[SunlightGameKey(provider: "steam", id: "1628350")])
    }

    // MARK: Waiting downloads

    func testWaitingDownloadsAreReadAgain() throws {
        let downloads = SunlightDownloads()
        XCTAssertFalse(downloads.hasWaitingDownloads)
        downloads.update(try download(#"{"provider":"steam","id":"620","state":"downloading"}"#))
        XCTAssertFalse(downloads.hasWaitingDownloads, "progress comes by event")
        downloads.update(try download(#"{"provider":"steam","id":"700","state":"install_requested","prompt_id":"p1"}"#))
        XCTAssertFalse(downloads.hasWaitingDownloads, "the prompt has its own events")
        downloads.update(try download(restartWaiting))
        XCTAssertTrue(downloads.hasWaitingDownloads, "the removal waits on Steam's restart")
        downloads.remove(clair)
        downloads.update(try download(#"{"provider":"steam","id":"800","state":"install_requested"}"#))
        XCTAssertTrue(downloads.hasWaitingDownloads)
        downloads.remove(SunlightGameKey(provider: "steam", id: "800"))
        downloads.flagAttention(try download(#"{"provider":"steam","id":"620","state":"downloading","hint":"x"}"#))
        XCTAssertTrue(downloads.hasWaitingDownloads)
    }

    // MARK: Requests

    private func client() throws -> SunlightClient {
        try SunlightClient(endpoint: endpoint, fingerprint: nil, token: "token", protocolClasses: [FakeSunlight.self])
    }

    func testCancelAnswersWithTheRemoval() async throws {
        FakeSunlight.reply("POST /v1/games/steam/1903340/cancel", 202, restartWaiting)
        let answer = try await client().cancelInstall(clair)
        XCTAssertEqual(answer?.installState, .uninstalling)
        XCTAssertEqual(answer?.hint?.hasPrefix("Steam restarts to remove the game"), true)
    }

    func testCancelOfARequestNotPickedUp() async throws {
        FakeSunlight.reply("POST /v1/games/steam/1903340/cancel", 202, #"{"provider":"steam","id":"1903340","state":"not_installed"}"#)
        let answer = try await client().cancelInstall(clair)
        XCTAssertEqual(answer?.installState, .notInstalled)
    }

    func testUninstallWithoutABody() async throws {
        FakeSunlight.reply("POST /v1/games/steam/1903340/uninstall", 202, "")
        let answer = try await client().uninstall(clair)
        XCTAssertNil(answer)
        XCTAssertTrue(FakeSunlight.requested("POST /v1/games/steam/1903340/uninstall"))
    }
}
