//
//  DownloadsTests.swift
//  Steam's live download progress and the runtimes it installs for a game (`dependency`, `dependency_of`):
//  decoding with missing fields, dependency downloads kept under their game and never as a game's download,
//  their events routed there (no game refresh, no notice), and the server's hint kept.
//

import XCTest

final class DownloadsTests: XCTestCase {
    private let game = SunlightGameKey(provider: "steam", id: "1145360")
    private let runtime = SunlightGameKey(provider: "steam", id: "1391110")

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try SunlightJSON.decoder().decode(type, from: Data(json.utf8))
    }

    private func event(_ type: String, _ data: String) throws -> SunlightEvent.Kind {
        try XCTUnwrap(SunlightEvent(message: SSEMessage(event: type, data: #"{"id": 8, "type": "\#(type)", "time": "2026-11-29T21:00:00Z", "data": \#(data)}"#, id: "8"))).kind
    }

    /// GET /v1/downloads while Steam installs its runtime before Hades.
    private let fixture = """
    {"downloads":[
      {"provider":"steam","id":"1145360","name":"Hades","state":"queued",
       "hint":"Steam installe d'abord Steam Linux Runtime 2.0 (soldier)",
       "requested_at":"2026-11-29T20:59:00Z"},
      {"provider":"steam","id":"1391110","name":"Steam Linux Runtime 2.0 (soldier)","state":"downloading",
       "dependency":true,"dependency_of":"1145360",
       "progress":{"bytes_downloaded":104857600,"bytes_total":209715200,"bytes_staged":52428800,"bytes_to_stage":104857600,
                   "percent":50,"speed_bps":10485760,"eta_seconds":10}},
      {"provider":"steam","id":"1070560","name":"Steam Linux Runtime 1.0 (scout)","state":"queued","dependency":true}
    ]}
    """

    // MARK: Decoding

    func testDecodesDependenciesAndLiveProgress() throws {
        let list = try decode(SunlightDownloadList.self, fixture).downloads ?? []
        XCTAssertEqual(list.count, 3)
        let hades = list[0], soldier = list[1], scout = list[2]
        XCTAssertFalse(hades.isDependency)
        XCTAssertNil(hades.parentKey)
        XCTAssertEqual(hades.hint, "Steam installe d'abord Steam Linux Runtime 2.0 (soldier)")
        XCTAssertTrue(soldier.isDependency)
        XCTAssertEqual(soldier.parentKey, game)
        XCTAssertEqual(soldier.progress?.bytesStaged, 52_428_800)
        XCTAssertEqual(soldier.progress?.bytesToStage, 104_857_600)
        XCTAssertEqual(soldier.progress?.fraction, 0.5)
        XCTAssertEqual(soldier.progress?.etaSeconds, 10)
        XCTAssertTrue(scout.isDependency)
        XCTAssertNil(scout.parentKey, "its game isn't known")
    }

    func testToleratesMissingFields() throws {
        let bare = try decode(SunlightDownload.self, #"{"provider":"steam","id":"620"}"#)
        XCTAssertFalse(bare.isDependency)
        XCTAssertNil(bare.progress)
        XCTAssertEqual(bare.installState, .unknown)
        // Progress with only the staged bytes, or nothing at all.
        let staged = try decode(SunlightProgress.self, #"{"bytes_staged":5,"bytes_to_stage":10}"#)
        XCTAssertNil(staged.fraction)
        let bytesOnly = try decode(SunlightProgress.self, #"{"bytes_downloaded":1,"bytes_total":4}"#)
        XCTAssertEqual(bytesOnly.fraction, 0.25)
        XCTAssertNil(try decode(SunlightProgress.self, "{}").fraction)
        // A dependency flag that's false, or a dependency_of that's empty.
        let notDependency = try decode(SunlightDownload.self, #"{"provider":"steam","id":"1","dependency":false,"dependency_of":"2"}"#)
        XCTAssertFalse(notDependency.isDependency)
        XCTAssertNil(notDependency.parentKey)
        let emptyParent = try decode(SunlightDownload.self, #"{"provider":"steam","id":"1","dependency":true,"dependency_of":""}"#)
        XCTAssertNil(emptyParent.parentKey)
    }

    func testDecodesDependencyEvents() throws {
        guard case .downloadState(let ref, _, let to) = try event("download.state",
            #"{"provider":"steam","id":"1391110","name":"Steam Linux Runtime 2.0 (soldier)","from":"queued","to":"downloading","dependency":true,"dependency_of":"1145360"}"#) else {
            return XCTFail("download.state")
        }
        XCTAssertTrue(ref.isDependency)
        XCTAssertEqual(ref.dependencyOf, "1145360")
        XCTAssertEqual(to, "downloading")
        guard case .installFinished(let finished) = try event("install.finished", #"{"provider":"steam","id":"1391110","name":"SLR","dependency":true,"dependency_of":"1145360"}"#) else {
            return XCTFail("install.finished")
        }
        XCTAssertTrue(finished.isDependency)
        guard case .installFinished(let gameFinished) = try event("install.finished", #"{"provider":"steam","id":"1145360","name":"Hades"}"#) else {
            return XCTFail("install.finished of the game")
        }
        XCTAssertFalse(gameFinished.isDependency)
    }

    // MARK: Folding

    func testDependenciesAreNeverAGamesDownload() throws {
        let downloads = SunlightDownloads()
        downloads.replaceAll(try decode(SunlightDownloadList.self, fixture).downloads ?? [])
        XCTAssertEqual(downloads.items.keys.map(\.id), ["1145360"], "only the game")
        XCTAssertNil(downloads[runtime])
        XCTAssertEqual(downloads.dependencies(of: game).map(\.name), ["Steam Linux Runtime 2.0 (soldier)"])
        XCTAssertTrue(downloads.dependencies(of: runtime).isEmpty)
        XCTAssertEqual(downloads.dependencies.count, 2, "the scout one is kept, but shown under no game")
        XCTAssertEqual(downloads[game]?.hint, "Steam installe d'abord Steam Linux Runtime 2.0 (soldier)")
    }

    func testDependencyEventsStayUnderTheirGame() throws {
        let downloads = SunlightDownloads()
        downloads.replaceAll(try decode(SunlightDownloadList.self, fixture).downloads ?? [])

        // Progress of the runtime, without the flags repeated: still a dependency of Hades.
        let progress = try event("download.progress", #"{"provider":"steam","id":"1391110","name":"Steam Linux Runtime 2.0 (soldier)","state":"downloading","progress":{"percent":80}}"#)
        XCTAssertTrue(downloads.applyDependency(progress))
        XCTAssertNil(downloads[runtime])
        XCTAssertEqual(downloads.dependencies(of: game).first?.progress?.percent, 80)

        // A new runtime announced by install.requested.
        let requested = try event("install.requested", #"{"provider":"steam","id":"1628350","name":"Steam Linux Runtime 3.0 (sniper)","state":"install_requested","dependency":true,"dependency_of":"1145360"}"#)
        XCTAssertTrue(downloads.applyDependency(requested))
        XCTAssertEqual(downloads.dependencies(of: game).count, 2)

        // Finished: gone, with no game to refresh and no notice (the event is consumed).
        let finished = try event("install.finished", #"{"provider":"steam","id":"1391110","name":"Steam Linux Runtime 2.0 (soldier)","dependency":true,"dependency_of":"1145360"}"#)
        XCTAssertTrue(downloads.applyDependency(finished))
        XCTAssertEqual(downloads.dependencies(of: game).map(\.id), ["1628350"])

        // download.state to installed without the flag, for a runtime known as one.
        let installed = try event("download.state", #"{"provider":"steam","id":"1628350","from":"downloading","to":"installed"}"#)
        XCTAssertTrue(downloads.applyDependency(installed))
        XCTAssertTrue(downloads.dependencies(of: game).isEmpty)

        // The game's own events are left to the companion.
        let gameState = try event("download.state", #"{"provider":"steam","id":"1145360","from":"queued","to":"downloading"}"#)
        XCTAssertFalse(downloads.applyDependency(gameState))
        let gameFinished = try event("install.finished", #"{"provider":"steam","id":"1145360","name":"Hades"}"#)
        XCTAssertFalse(downloads.applyDependency(gameFinished))
        XCTAssertFalse(downloads.applyDependency(try event("library.changed", "null")))
    }

    func testStateChangeOfAnUnknownRuntimeIsKeptApart() throws {
        let downloads = SunlightDownloads()
        let state = try event("download.state", #"{"provider":"steam","id":"1391110","name":"SLR","from":"not_installed","to":"queued","dependency":true,"dependency_of":"1145360"}"#)
        XCTAssertTrue(downloads.applyDependency(state))
        XCTAssertTrue(downloads.items.isEmpty)
        XCTAssertEqual(downloads.dependencies(of: game).first?.installState, .queued)
        downloads.remove(runtime)
        XCTAssertTrue(downloads.dependencies.isEmpty)
    }

    func testTheGamesHintIsKeptAcrossProgress() throws {
        let downloads = SunlightDownloads()
        downloads.replaceAll(try decode(SunlightDownloadList.self, fixture).downloads ?? [])
        // A progress event of the game repeats no hint.
        downloads.update(try decode(SunlightDownload.self, #"{"provider":"steam","id":"1145360","name":"Hades","state":"queued"}"#))
        XCTAssertEqual(downloads[game]?.hint, "Steam installe d'abord Steam Linux Runtime 2.0 (soldier)")
        // A new state drops it.
        downloads.update(try decode(SunlightDownload.self, #"{"provider":"steam","id":"1145360","name":"Hades","state":"downloading","progress":{"percent":3}}"#))
        XCTAssertNil(downloads[game]?.hint)
    }
}
