//
//  LibrarySourceTests.swift
//  Which list the launcher shows for a host: Sunlight's games when its companion is connected, Sunshine's
//  app list otherwise, and SteamGridDB off while Sunlight serves the artwork.
//

import XCTest

final class LibrarySourceTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)

    private func at(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    private func games(_ json: String) throws -> [SunlightGame] {
        try SunlightJSON.decoder().decode([SunlightGame].self, from: Data(json.utf8))
    }

    // MARK: Phase of the companion

    func testPhaseFromCompanionState() {
        XCTAssertEqual(SunlightLibraryPhase(isPaired: true, isConnected: true, isConnecting: false, isUnreachable: false), .connected)
        XCTAssertEqual(SunlightLibraryPhase(isPaired: true, isConnected: false, isConnecting: true, isUnreachable: false), .pending)
        // Trying Sunshine's pairing before any record exists.
        XCTAssertEqual(SunlightLibraryPhase(isPaired: false, isConnected: false, isConnecting: true, isUnreachable: false), .pending)
        XCTAssertEqual(SunlightLibraryPhase(isPaired: true, isConnected: false, isConnecting: false, isUnreachable: true), .pending)
        // Not found, found but not paired, or forgotten after a 401.
        XCTAssertEqual(SunlightLibraryPhase(isPaired: false, isConnected: false, isConnecting: false, isUnreachable: false), .absent)
    }

    // MARK: Source selection

    func testSunlightConnectedShowsSunlightOnly() throws {
        var selector = LauncherLibrarySourceSelector()
        selector.hostChanged(phase: .connected, at: at(0))
        XCTAssertEqual(selector.source, .sunlight)

        let sunlight = try games("""
        [{"provider":"steam","id":"1","name":"Hades","installed":true},
         {"provider":"steam","id":"2","name":"Celeste","installed":false,"owned":true},
         {"provider":"steam","id":"3","name":"Owned elsewhere","installed":false,"owned":false}]
        """)
        let content = LauncherLibraryContent.select(source: selector.source,
                                                    sunshineApps: ["Desktop", "Steam Big Picture", "Sunlight", "Hades"],
                                                    sunlightGames: sunlight)
        XCTAssertTrue(content.apps.isEmpty, "no Sunshine app, merged or not")
        XCTAssertEqual(content.games.map(\.name), ["Hades", "Celeste"])
        XCTAssertFalse(LauncherLibraryContent.showsSunshineApps(selector.source))
    }

    func testAbsentCompanionShowsSunshine() throws {
        var selector = LauncherLibrarySourceSelector()
        selector.hostChanged(phase: .absent, at: at(0))
        XCTAssertEqual(selector.source, .sunshine)
        XCTAssertNil(selector.deadline)

        let content = LauncherLibraryContent.select(source: selector.source, sunshineApps: ["Desktop", "Sunlight", "Hades"],
                                                    sunlightGames: try games(#"[{"provider":"steam","id":"1","name":"Hades","installed":true}]"#))
        XCTAssertEqual(content.apps, ["Desktop", "Sunlight", "Hades"], "exactly Sunshine's list")
        XCTAssertTrue(content.games.isEmpty)
        XCTAssertTrue(LauncherLibraryContent.showsSunshineApps(selector.source))
    }

    /// A 401 forgets the pairing: Sunshine's list comes back at once.
    func testUnauthorizedFallsBackToSunshineAtOnce() {
        var selector = LauncherLibrarySourceSelector()
        selector.hostChanged(phase: .connected, at: at(0))
        XCTAssertEqual(selector.update(phase: .absent, at: at(10)), .sunshine)
        XCTAssertNil(selector.deadline)
    }

    func testConnectingWaitsThenTimesOutToSunshine() {
        var selector = LauncherLibrarySourceSelector(grace: 4)
        selector.hostChanged(phase: .pending, at: at(0))
        XCTAssertEqual(selector.source, .waiting)
        XCTAssertEqual(selector.deadline, at(4))
        XCTAssertEqual(selector.update(phase: .pending, at: at(3.9)), .waiting)
        XCTAssertEqual(selector.update(phase: .pending, at: at(4)), .sunshine)
        XCTAssertNil(selector.deadline)
        // Still connecting later on: Sunshine's list stays.
        XCTAssertEqual(selector.update(phase: .pending, at: at(20)), .sunshine)
        // Connected in the end: Sunlight replaces it.
        XCTAssertEqual(selector.update(phase: .connected, at: at(25)), .sunlight)
    }

    func testConnectingThenConnectedInTimeNeverShowsSunshine() {
        var selector = LauncherLibrarySourceSelector(grace: 4)
        selector.hostChanged(phase: .pending, at: at(0))
        XCTAssertEqual(selector.update(phase: .connected, at: at(1)), .sunlight)
    }

    func testConnectingThenAbsentShowsSunshineWithoutWaiting() {
        var selector = LauncherLibrarySourceSelector(grace: 4)
        selector.hostChanged(phase: .pending, at: at(0))
        // An older server, or an unknown certificate: back to Sunshine before the deadline.
        XCTAssertEqual(selector.update(phase: .absent, at: at(1)), .sunshine)
    }

    /// A reconnection keeps Sunlight's games for the grace period, then falls back to Sunshine.
    func testUnreachableAfterConnectedFallsBackAfterTheGrace() {
        var selector = LauncherLibrarySourceSelector(grace: 4)
        selector.hostChanged(phase: .connected, at: at(0))
        XCTAssertEqual(selector.update(phase: .pending, at: at(10)), .sunlight)
        XCTAssertEqual(selector.deadline, at(14))
        XCTAssertEqual(selector.update(phase: .connected, at: at(12)), .sunlight, "back in time")
        XCTAssertEqual(selector.update(phase: .pending, at: at(20)), .sunlight)
        XCTAssertEqual(selector.update(phase: .pending, at: at(24)), .sunshine, "unreachable for good")
    }

    func testWaitingShowsNothing() {
        let content = LauncherLibraryContent.select(source: .waiting, sunshineApps: ["Desktop", "Hades"], sunlightGames: [])
        XCTAssertTrue(content.apps.isEmpty && content.games.isEmpty)
        XCTAssertFalse(LauncherLibraryContent.showsSunshineApps(.waiting))
    }

    // MARK: SteamGridDB

    func testSteamGridDBIsDisabledWhenSunlightIsPresent() {
        XCTAssertTrue(SteamGridDBPolicy.isHandledBySunlight(.sunlight))
        XCTAssertFalse(SteamGridDBPolicy.isEnabled(hasKey: true, source: .sunlight))
    }

    func testSteamGridDBWorksWithoutSunlight() {
        XCTAssertTrue(SteamGridDBPolicy.isEnabled(hasKey: true, source: .sunshine))
        XCTAssertFalse(SteamGridDBPolicy.isHandledBySunlight(.sunshine))
        XCTAssertFalse(SteamGridDBPolicy.isEnabled(hasKey: false, source: .sunshine), "still needs a key")
        XCTAssertFalse(SteamGridDBPolicy.isHandledBySunlight(.waiting))
    }

    func testSteamGridDBFollowsTheSourceOverTime() {
        var selector = LauncherLibrarySourceSelector(grace: 4)
        selector.hostChanged(phase: .pending, at: at(0))
        selector.update(phase: .connected, at: at(1))
        XCTAssertFalse(SteamGridDBPolicy.isEnabled(hasKey: true, source: selector.source))
        selector.update(phase: .absent, at: at(30))
        XCTAssertTrue(SteamGridDBPolicy.isEnabled(hasKey: true, source: selector.source))
    }
}
