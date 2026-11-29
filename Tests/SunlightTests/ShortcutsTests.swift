//
//  ShortcutsTests.swift
//  Sunlight's shortcuts (feature `shortcuts`): the top bar's Desktop and Big Picture buttons start them
//  through Sunlight when the companion lists them, fall back to Sunshine's apps without the feature, are
//  hidden when a shortcut is missing, and shortcuts never appear in a game list. The server is faked with
//  FakeSunlight.
//

import XCTest

final class ShortcutsTests: XCTestCase {
    private let endpoint = SunlightEndpoint(host: "pc.test", port: 47900)

    override func setUp() {
        super.setUp()
        FakeSunlight.reset()
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try SunlightJSON.decoder().decode(type, from: Data(json.utf8))
    }

    private let shortcutsJSON = """
    {"shortcuts":[
      {"provider":"system","id":"desktop","name":"Bureau","kind":"shortcut","installed":true},
      {"provider":"system","id":"steam-bigpicture","name":"Steam Big Picture","kind":"shortcut","installed":true,
       "artwork":{"portrait":"/v1/games/system/steam-bigpicture/artwork/portrait"}}
    ]}
    """

    private func shortcuts() throws -> [SunlightGame] {
        try decode(SunlightShortcutList.self, shortcutsJSON).shortcuts ?? []
    }

    private func info(features: [String]) -> SunlightInfo {
        SunlightInfo(name: "Gaming PC", id: "srv-1", features: features)
    }

    private func client() throws -> SunlightClient {
        try SunlightClient(endpoint: endpoint, fingerprint: nil, token: "token", protocolClasses: [FakeSunlight.self])
    }

    private func shortcutID(_ target: LauncherSystemTarget<String>?) -> String? {
        if case .sunlight(let shortcut)? = target {
            return shortcut.id
        }
        return nil
    }

    private func sunshineApp(_ target: LauncherSystemTarget<String>?) -> String? {
        if case .sunshine(let app)? = target {
            return app
        }
        return nil
    }

    // MARK: Buttons

    func testButtonsUseSunlightShortcutsWithTheFeature() throws {
        let shortcuts = try shortcuts()
        let bigPicture = LauncherSystemButtons.target(for: .bigPicture, source: .sunlight, shortcuts: shortcuts,
                                                      sunshineApp: "Steam Big Picture")
        let desktop = LauncherSystemButtons.target(for: .desktop, source: .sunlight, shortcuts: shortcuts,
                                                   sunshineApp: "Desktop")
        XCTAssertEqual(shortcutID(bigPicture), "steam-bigpicture")
        XCTAssertEqual(shortcutID(desktop), "desktop")
        XCTAssertNil(sunshineApp(desktop), "nothing from Sunshine's list while Sunlight provides the entries")
        XCTAssertEqual(LauncherSystemButton.desktop.shortcutKey, SunlightGameKey(provider: "system", id: "desktop"))
        XCTAssertEqual(LauncherSystemButton.bigPicture.shortcutKey, SunlightGameKey(provider: "system", id: "steam-bigpicture"))
    }

    func testButtonsFallBackToSunshineAppsWithoutTheFeature() {
        // An older Sunlight, connected but without `shortcuts`.
        XCTAssertEqual(sunshineApp(LauncherSystemButtons.target(for: .desktop, source: .sunlight, shortcuts: nil,
                                                                sunshineApp: "Desktop")), "Desktop")
        XCTAssertEqual(sunshineApp(LauncherSystemButtons.target(for: .bigPicture, source: .sunlight, shortcuts: nil,
                                                                sunshineApp: "Steam Big Picture")), "Steam Big Picture")
        // No Sunlight at all: Sunshine's apps as before, and none when Sunshine has none.
        XCTAssertEqual(sunshineApp(LauncherSystemButtons.target(for: .desktop, source: .sunshine, shortcuts: nil,
                                                                sunshineApp: "Desktop")), "Desktop")
        XCTAssertNil(LauncherSystemButtons.target(for: .bigPicture, source: .sunshine, shortcuts: nil, sunshineApp: String?.none))
    }

    func testSunshineSourceIgnoresShortcutsLeftFromAnEarlierConnection() throws {
        let target = LauncherSystemButtons.target(for: .desktop, source: .sunshine, shortcuts: try shortcuts(), sunshineApp: "Desktop")
        XCTAssertEqual(sunshineApp(target), "Desktop")
    }

    func testButtonIsHiddenWhenItsShortcutIsMissing() throws {
        // No Steam on the PC: Sunlight lists the desktop only.
        let desktopOnly = try shortcuts().filter { $0.id == "desktop" }
        XCTAssertNil(LauncherSystemButtons.target(for: .bigPicture, source: .sunlight, shortcuts: desktopOnly,
                                                  sunshineApp: "Steam Big Picture"),
                     "not Sunshine's Big Picture either")
        XCTAssertEqual(shortcutID(LauncherSystemButtons.target(for: .desktop, source: .sunlight, shortcuts: desktopOnly,
                                                               sunshineApp: "Desktop")), "desktop")
        // An empty list hides both.
        XCTAssertNil(LauncherSystemButtons.target(for: .desktop, source: .sunlight, shortcuts: [], sunshineApp: "Desktop"))
    }

    func testButtonsAreHiddenWhileWaitingForSunlight() throws {
        for button in LauncherSystemButton.allCases {
            XCTAssertNil(LauncherSystemButtons.target(for: button, source: .waiting, shortcuts: try shortcuts(), sunshineApp: "App"))
        }
    }

    // MARK: Lists

    func testShortcutsAreExcludedFromEveryList() throws {
        let games = try decode(SunlightGameList.self, """
        {"games":[
          {"provider":"steam","id":"570","name":"Dota 2","kind":"game","installed":true},
          {"provider":"steam","id":"620","name":"Portal 2","installed":true},
          {"provider":"system","id":"desktop","name":"Desktop","kind":"shortcut","installed":true},
          {"provider":"system","id":"steam-bigpicture","name":"Steam Big Picture","kind":"shortcut","installed":true}
        ]}
        """).games
        XCTAssertEqual(games.filter(\.isShortcut).map(\.id), ["desktop", "steam-bigpicture"])
        XCTAssertFalse(games[1].isShortcut, "a missing kind is a game")

        // The library, and so Home's shelves and every game list built from it.
        let content = LauncherLibraryContent.select(source: .sunlight, sunshineApps: [String](), sunlightGames: games)
        XCTAssertEqual(content.games.map(\.name), ["Dota 2", "Portal 2"])
    }

    // MARK: Client

    func testClientReadsShortcuts() async throws {
        FakeSunlight.reply("GET /v1/shortcuts", 200, shortcutsJSON)
        let list = try await client().shortcuts()
        XCTAssertEqual(list.map(\.id), ["desktop", "steam-bigpicture"])
        XCTAssertEqual(list.first?.name, "Bureau")
        XCTAssertTrue(list.allSatisfy(\.isShortcut))
        XCTAssertEqual(list.last?.artwork?.portrait, "/v1/games/system/steam-bigpicture/artwork/portrait")
    }

    func testShortcutsAreLoadedOnlyWithTheFeature() async throws {
        FakeSunlight.reply("GET /v1/shortcuts", 200, shortcutsJSON)
        let client = try client()

        let older = await SunlightShortcuts.load(from: client, info: info(features: ["activity", "marks"]))
        XCTAssertNil(older, "an older server: Sunshine's apps")
        XCTAssertFalse(FakeSunlight.requested("GET /v1/shortcuts"))

        let newer = await SunlightShortcuts.load(from: client, info: info(features: ["activity", "shortcuts"]))
        XCTAssertEqual(newer?.map(\.id), ["desktop", "steam-bigpicture"])
    }

    func testUnreadableShortcutsFallBackToSunshine() async throws {
        FakeSunlight.reply("GET /v1/shortcuts", 500, #"{"error":{"code":"internal","message":"boom"}}"#)
        let shortcuts = await SunlightShortcuts.load(from: try client(), info: info(features: ["shortcuts"]))
        XCTAssertNil(shortcuts)
        XCTAssertEqual(sunshineApp(LauncherSystemButtons.target(for: .desktop, source: .sunlight, shortcuts: shortcuts,
                                                                sunshineApp: "Desktop")), "Desktop")
    }

    func testShortcutLaunchUsesTheStandardEndpoint() async throws {
        FakeSunlight.reply("POST /v1/games/system/steam-bigpicture/launch", 202, """
        {"pending":{"provider":"system","game_id":"steam-bigpicture","name":"Steam Big Picture"},"sunshine_app":"Sunlight"}
        """)
        FakeSunlight.reply("POST /v1/games/system/steam-bigpicture/stop", 200, "{}")
        let client = try client()
        let response = try await client.launch(LauncherSystemButton.bigPicture.shortcutKey)
        XCTAssertEqual(response.sunshineApp, "Sunlight")
        XCTAssertEqual(response.pending?.key, LauncherSystemButton.bigPicture.shortcutKey)
        try await client.stop(LauncherSystemButton.bigPicture.shortcutKey)
        XCTAssertTrue(FakeSunlight.requested("POST /v1/games/system/steam-bigpicture/stop"))
    }
}
