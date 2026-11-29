//
//  SunlightShortcuts.swift
//  Moonlight for macOS
//
//  Sunlight's shortcuts (feature `shortcuts`): the desktop and Steam Big Picture, launchable entries of the
//  built-in `system` provider that aren't games. With a connected Sunlight that lists them, the top bar's
//  Desktop and Big Picture buttons start them through Sunlight, since Sunshine's app list isn't shown; with
//  an older Sunlight, or none, they open Sunshine's own apps as before. Shortcuts never appear in a game
//  list. Foundation only, so the rule is unit tested.
//

import Foundation

enum SunlightShortcuts {
    static let feature = "shortcuts"
    static let provider = "system"
    static let kind = "shortcut"

    /// GET /v1/shortcuts, when the server lists the feature. Nil when the server is older or the list
    /// can't be read: the buttons then use Sunshine's apps.
    static func load(from client: SunlightClient, info: SunlightInfo?) async -> [SunlightGame]? {
        guard info?.has(feature) == true else { return nil }
        return try? await client.shortcuts()
    }
}

/// A top bar button that opens something other than a game.
enum LauncherSystemButton: CaseIterable {
    case bigPicture
    case desktop

    /// The id of the matching shortcut of Sunlight's `system` provider.
    var shortcutID: String {
        switch self {
        case .bigPicture: return "steam-bigpicture"
        case .desktop: return "desktop"
        }
    }

    var shortcutKey: SunlightGameKey {
        SunlightGameKey(provider: SunlightShortcuts.provider, id: shortcutID)
    }
}

/// What a top bar button starts.
enum LauncherSystemTarget<App> {
    /// Sunshine's own app, streamed directly.
    case sunshine(App)
    /// Sunlight's shortcut: launched through Sunlight, then the Sunshine app it names is streamed.
    case sunlight(SunlightGame)
}

enum LauncherSystemButtons {
    /// What the button starts, or nil to hide it.
    /// - `shortcuts`: Sunlight's shortcuts, nil when its server doesn't have the feature or isn't connected.
    /// - `sunshineApp`: Sunshine's matching app, if its list has one.
    static func target<App>(for button: LauncherSystemButton, source: LauncherLibrarySource,
                            shortcuts: [SunlightGame]?, sunshineApp: App?) -> LauncherSystemTarget<App>? {
        switch source {
        case .waiting:
            // Neither Sunshine's apps nor Sunlight's yet.
            return nil
        case .sunlight:
            if let shortcuts {
                // Sunlight replaces Sunshine's list: no shortcut, no button (no Steam, no Big Picture).
                return shortcuts.first { $0.key == button.shortcutKey }.map { .sunlight($0) }
            }
            // An older Sunlight without shortcuts: Sunshine's apps, as before.
            return sunshineApp.map { .sunshine($0) }
        case .sunshine:
            return sunshineApp.map { .sunshine($0) }
        }
    }
}
