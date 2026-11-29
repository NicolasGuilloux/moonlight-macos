//
//  SunlightDecodingTests.swift
//  Decoding of the JSON examples of Sunlight's README (section "API"), and tolerance of unknown fields.
//

import XCTest

final class SunlightDecodingTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try SunlightJSON.decoder().decode(T.self, from: Data(json.utf8))
    }

    func testGameFromReadme() throws {
        let game = try decode(SunlightGame.self, """
        {
          "provider": "steam", "id": "1145360", "name": "Hades", "steam_appid": 1145360,
          "installed": false, "owned": true, "state": "downloading", "running": false,
          "size_on_disk": 2147483648, "install_dir": "/mnt/games/SteamLibrary/steamapps/common/Hades",
          "library": "/mnt/games/SteamLibrary", "build_id": "16012345",
          "last_played": "2024-11-26T05:46:40Z", "playtime_minutes": 1234,
          "categories": ["Action", "Indie", "RPG"], "tags": ["Single-player", "Full controller support", "Favorites"],
          "artwork": {
            "portrait": "https://cdn.cloudflare.steamstatic.com/steam/apps/1145360/library_600x900.jpg",
            "hero": ".../library_hero.jpg", "logo": ".../logo.png", "header": ".../header.jpg", "icon": "..."
          },
          "progress": {"bytes_downloaded": 5617283945, "bytes_total": 11234567890, "percent": 50,
                       "speed_bps": 31457280, "eta_seconds": 178}
        }
        """)
        XCTAssertEqual(game.key, SunlightGameKey(provider: "steam", id: "1145360"))
        XCTAssertEqual(game.name, "Hades")
        XCTAssertEqual(game.steamAppid, 1145360)
        XCTAssertFalse(game.isInstalled)
        XCTAssertEqual(game.installState, .downloading)
        XCTAssertEqual(game.sizeOnDisk, 2147483648)
        XCTAssertEqual(game.installDir, "/mnt/games/SteamLibrary/steamapps/common/Hades")
        XCTAssertEqual(game.playtimeMinutes, 1234)
        XCTAssertEqual(game.lastPlayed?.date, Date(timeIntervalSince1970: 1732600000))
        XCTAssertEqual(game.categories, ["Action", "Indie", "RPG"])
        XCTAssertEqual(game.tags?.last, "Favorites")
        XCTAssertEqual(game.artwork?.portrait, "https://cdn.cloudflare.steamstatic.com/steam/apps/1145360/library_600x900.jpg")
        // Servers before `portrait_clean` don't send it.
        XCTAssertNil(game.artwork?.portraitClean)
        XCTAssertEqual(game.progress?.speedBps, 31457280)
        XCTAssertEqual(game.progress?.etaSeconds, 178)
        XCTAssertEqual(game.progress?.fraction, 0.5)
    }

    func testLogoFreePortrait() throws {
        let artwork = try decode(SunlightArtwork.self, """
        {"portrait": "/v1/games/steam/1/artwork/portrait", "portrait_clean": "https://cdn2.steamgriddb.com/grid/clean.png"}
        """)
        XCTAssertEqual(artwork.portraitClean, "https://cdn2.steamgriddb.com/grid/clean.png")
        XCTAssertFalse(artwork.isEmpty)
        XCTAssertFalse(try decode(SunlightArtwork.self, #"{"portrait_clean": "x"}"#).isEmpty)
    }

    func testMinimalGameAndUnknownFields() throws {
        let game = try decode(SunlightGame.self, """
        {"provider": "lichii", "id": "zelda", "name": "Zelda", "installed": true, "state": "teleporting",
         "artwork": {}, "future_field": {"nested": [1, 2, 3]}, "last_played": "not a date"}
        """)
        XCTAssertTrue(game.isInstalled)
        // A state from a newer server falls back to the installed flag.
        XCTAssertEqual(game.installState, .installed)
        XCTAssertNil(game.lastPlayed?.date)
        XCTAssertEqual(game.artwork?.isEmpty, true)
    }

    func testGameWithDetailsFromReadme() throws {
        let game = try decode(SunlightGame.self, """
        {"provider": "steam", "id": "1145360", "name": "Hades", "installed": true, "owned": true, "state": "installed",
         "artwork": {},
         "details": {
          "short_description": "...", "description": "plain text", "description_html": "...",
          "developers": ["Supergiant Games"], "publishers": ["Supergiant Games"],
          "genres": ["Action", "Indie", "RPG"], "features": ["Single-player", "Full controller support"],
          "release_date": "17 Sep, 2020", "website": "...", "required_age": 0, "controller_support": "full",
          "platforms": ["windows", "mac"], "metacritic": {"score": 93, "url": "..."},
          "screenshots": [{"thumbnail": "...", "full": "..."}], "movies": [{"name": "...", "thumbnail": "...", "mp4": "...", "hls": "..."}],
          "source": "steam-store", "language": "fr", "fetched_at": "2026-11-28T10:00:00Z"
        }}
        """)
        let details = try XCTUnwrap(game.details)
        XCTAssertEqual(details.description, "plain text")
        XCTAssertEqual(details.developers, ["Supergiant Games"])
        XCTAssertEqual(details.features?.first, "Single-player")
        XCTAssertEqual(details.metacritic?.score, 93)
        XCTAssertEqual(details.screenshots?.count, 1)
        XCTAssertEqual(details.movies?.first?.mp4, "...")
        XCTAssertEqual(details.year, 2020)
    }

    func testReleaseYearPrefersMachineReadableFields() throws {
        let iso = try decode(SunlightDetails.self, #"{"release_date": "Q4 2019", "release_date_iso": "2020-09-17"}"#)
        XCTAssertEqual(iso.year, 2020)
        let year = try decode(SunlightDetails.self, #"{"release_date": "17 Sep, 2020", "release_year": 2021}"#)
        XCTAssertEqual(year.year, 2021)
        let none = try decode(SunlightDetails.self, #"{"release_date": "Coming soon"}"#)
        XCTAssertNil(none.year)
    }

    func testSessionFromReadme() throws {
        let session = try decode(SunlightSession.self, """
        {"id": "40a478e645e7bc6f", "provider": "steam", "game_id": "570", "name": "Dota 2",
         "state": "running", "pid": 2037, "started_at": "2026-11-28T10:00:00.123456789Z",
         "stream": {"app_name": "Sunlight", "width": 2560, "height": 1440, "fps": 120, "hdr": true}}
        """)
        XCTAssertEqual(session.key, SunlightGameKey(provider: "steam", id: "570"))
        XCTAssertTrue(session.isActive)
        let started = try XCTUnwrap(session.startedAt?.date)
        XCTAssertEqual(started.timeIntervalSince1970, 1_795_860_000.123, accuracy: 0.001)

        let ended = try decode(SunlightSession.self, """
        {"id": "1", "provider": "steam", "game_id": "570", "state": "running", "ended_at": "2026-11-28T11:00:00Z", "end_reason": "exited"}
        """)
        XCTAssertFalse(ended.isActive)
    }

    func testInfoPairingAndLaunch() throws {
        let info = try decode(SunlightInfo.self, """
        {"name": "Gaming PC", "id": "srv-1", "version": "0.3.0", "api_version": 2, "providers": ["steam", "custom"],
         "fingerprint": "ABCDEF", "sunshine_id": "1234-5678", "paired": false}
        """)
        XCTAssertEqual(info.sunshineId, "1234-5678")
        XCTAssertEqual(info.apiVersion, 2)
        XCTAssertEqual(info.paired, false)

        let start = try decode(SunlightPairStart.self, #"{"pair_id": "p1", "expires_at": "2026-11-28T10:05:00Z", "fingerprint": "ab"}"#)
        XCTAssertEqual(start.pairId, "p1")
        XCTAssertNotNil(start.expiresAt?.date)

        let status = try decode(SunlightPairStatus.self, #"{"status": "approved", "token": "t", "client_id": "c", "server_id": "s", "fingerprint": "ab"}"#)
        XCTAssertEqual(status.token, "t")
        XCTAssertEqual(status.serverId, "s")

        let launch = try decode(SunlightLaunchResponse.self, """
        {"pending": {"provider": "steam", "game_id": "570", "name": "Dota 2", "client": "Mac",
                     "requested_at": "2026-11-28T10:00:00Z", "expires_at": "2026-11-28T10:02:00Z"}, "sunshine_app": "Sunlight"}
        """)
        XCTAssertEqual(launch.sunshineApp, "Sunlight")
        XCTAssertEqual(launch.pending?.key, SunlightGameKey(provider: "steam", id: "570"))
    }

    func testProvidersCapabilities() throws {
        let list = try decode(SunlightProviderList.self, """
        {"providers": [{"id": "steam", "name": "Steam", "capabilities": {"launch": true, "stop": true, "install": true,
          "metadata": true, "artwork": true, "edit": false, "install_library": true, "cancel": false}}]}
        """)
        let steam = try XCTUnwrap(list.providers?.first)
        XCTAssertTrue(steam.can("install"))
        XCTAssertTrue(steam.can("install_library"))
        XCTAssertFalse(steam.can("cancel"))
        XCTAssertFalse(steam.can("pause"))
        XCTAssertFalse(steam.can("edit"))
    }

    func testSystemAndDownloads() throws {
        let system = try decode(SunlightSystem.self, """
        {"name": "PC", "version": "0.3.0", "platform": "linux/amd64", "uptime_seconds": 12,
         "libraries": [{"provider": "steam", "path": "/mnt/games/SteamLibrary", "total_bytes": 1000, "free_bytes": 250, "games": 12}],
         "providers": {"steam": {"root": "/home/steam/.steam"}}}
        """)
        XCTAssertEqual(system.libraries?.first?.freeBytes, 250)

        let downloads = try decode(SunlightDownloadList.self, """
        {"downloads": [{"provider": "steam", "id": "570", "name": "Dota 2", "state": "install_requested",
          "progress": {"bytes_downloaded": 0, "bytes_total": 0, "percent": 0, "speed_bps": 0},
          "requested_at": "2026-11-28T10:00:00Z", "updated_at": "2026-11-28T10:00:30Z",
          "hint": "Steam may be waiting for a confirmation on the PC"}]}
        """)
        let download = try XCTUnwrap(downloads.downloads?.first)
        XCTAssertEqual(download.installState, .installRequested)
        XCTAssertTrue(download.installState.isBusy)
        XCTAssertNotNil(download.hint)
    }

    func testFeaturesActivityAndMarks() throws {
        let info = try decode(SunlightInfo.self, """
        {"name": "PC", "id": "srv-1", "features": ["cancel", "unpair", "release_date_iso", "activity", "libraries", "launch_options", "marks"]}
        """)
        XCTAssertTrue(info.has("marks"))
        XCTAssertTrue(info.has("launch_options"))
        XCTAssertFalse(info.has("pause"))
        // Servers from before `features` have none of them.
        XCTAssertFalse(try decode(SunlightInfo.self, #"{"id": "old"}"#).has("cancel"))

        let game = try decode(SunlightGame.self, """
        {"provider": "steam", "id": "1145360", "name": "Hades", "installed": true, "favorite": true, "playtime_minutes": 0,
         "activity": {"last_played": "2026-11-28T21:40:00Z", "last_session_seconds": 5400, "total_seconds": 72000, "sessions": 14}}
        """)
        XCTAssertEqual(game.favorite, true)
        XCTAssertNil(game.hidden)
        XCTAssertEqual(game.activity?.lastSessionSeconds, 5400)
        XCTAssertNotNil(game.activity?.lastPlayed?.date)
        // Without the store's count, the play time comes from Sunlight's history.
        XCTAssertEqual(game.hostPlaySeconds, 72000)

        let marks = try decode(SunlightMarks.self, #"{"provider": "steam", "id": "570", "name": "Dota 2", "hidden": true}"#)
        XCTAssertEqual(marks.hidden, true)
        XCTAssertNil(marks.favorite)
    }

    func testLibrariesAndLaunchOptions() throws {
        let libraries = try decode(SunlightLibraries.self, """
        {"libraries": [{"provider": "steam", "path": "/home/steamheadless/.local/share/Steam", "total_bytes": 500107862016,
                        "free_bytes": 120034123776, "used_bytes": 210453397504, "disk_id": "2049", "games": 12},
                       {"provider": "steam", "path": "/mnt/games/GameLibrary/Steam", "label": "Games", "total_bytes": 4000787030016,
                        "free_bytes": 1820000000000, "used_bytes": 1500000000000, "disk_id": "2065", "games": 48}],
         "disks": [{"id": "2049", "total_bytes": 500107862016, "free_bytes": 120034123776, "used_bytes": 210453397504,
                    "libraries": ["/home/steamheadless/.local/share/Steam"]}, {"id": "2065", "...": "..."}],
         "total_bytes": 4500894892032, "free_bytes": 1940034123776, "used_bytes": 1710453397504}
        """)
        XCTAssertEqual(libraries.libraries?.count, 2)
        XCTAssertEqual(libraries.libraries?.last?.label, "Games")
        XCTAssertEqual(libraries.libraries?.first?.diskId, "2049")
        XCTAssertEqual(libraries.libraries?.first?.usedBytes, 210453397504)
        XCTAssertEqual(libraries.disks?.first?.libraries, ["/home/steamheadless/.local/share/Steam"])
        XCTAssertEqual(libraries.freeBytes, 1940034123776)

        let launch = try decode(SunlightLaunchResponse.self, """
        {"pending": {"provider": "steam", "game_id": "570", "name": "Dota 2"}, "sunshine_app": "Sunlight",
         "running": [{"id": "s0", "provider": "steam", "game_id": "620", "name": "Portal 2", "state": "running"}]}
        """)
        XCTAssertEqual(launch.running?.first?.name, "Portal 2")

        let body = try SunlightJSON.encoder().encode(SunlightLaunchOptions(timeoutSeconds: 30))
        XCTAssertEqual(String(decoding: body, as: UTF8.self), #"{"timeout_seconds":30}"#)
    }

    func testErrorBody() throws {
        let body = try decode(SunlightErrorBody.self, #"{"error": {"code": "not_installed", "message": "game is not installed"}}"#)
        XCTAssertEqual(body.error?.code, "not_installed")
    }

    func testEndpointParsing() {
        XCTAssertEqual(SunlightEndpoint(parsing: "192.168.1.10"), SunlightEndpoint(host: "192.168.1.10", port: 47900))
        XCTAssertEqual(SunlightEndpoint(parsing: " pc.local:48000 "), SunlightEndpoint(host: "pc.local", port: 48000))
        XCTAssertEqual(SunlightEndpoint(parsing: "https://pc.local:47900/v1/info"), SunlightEndpoint(host: "pc.local", port: 47900))
        XCTAssertEqual(SunlightEndpoint(parsing: "[fe80::1%en0]:47901"), SunlightEndpoint(host: "fe80::1%en0", port: 47901))
        XCTAssertEqual(SunlightEndpoint(parsing: "fd00::2"), SunlightEndpoint(host: "fd00::2", port: 47900))
        XCTAssertNil(SunlightEndpoint(parsing: ""))
        XCTAssertNil(SunlightEndpoint(parsing: "pc.local:99999"))
        XCTAssertNil(SunlightEndpoint(parsing: "pc:abc"))
        XCTAssertEqual(SunlightEndpoint(host: "fe80::1%en0", port: 47900).baseURL?.absoluteString, "https://[fe80::1%25en0]:47900")
        XCTAssertEqual(SunlightEndpoint(host: "10.0.0.2", port: 47900).description, "10.0.0.2")
    }

    func testGamePathEscapesIDs() {
        XCTAssertEqual(SunlightClient.gamePath(SunlightGameKey(provider: "custom", id: "a b/c")), "/v1/games/custom/a%20b%2Fc")
    }
}
