//
//  SunlightLibrarySource.swift
//  Moonlight for macOS
//
//  Where the launcher's games come from for the current host. A usable Sunlight companion replaces
//  Sunshine's app list: the library shows only Sunlight's games, and Sunlight serves their artwork, so the
//  app's own SteamGridDB lookups are off. Without one, Sunshine's app list is shown as before Sunlight.
//  Foundation only, so the rule is unit tested.
//

import Foundation

/// What the library shows.
enum LauncherLibrarySource: Equatable {
    /// Only the games of the Sunlight companion.
    case sunlight
    /// Sunshine's app list, as before Sunlight existed.
    case sunshine
    /// The companion is still connecting: a short loading state rather than Sunshine's apps flashing first.
    case waiting
}

/// The companion as far as the library is concerned.
enum SunlightLibraryPhase: Equatable {
    /// Connected and authenticated, with its library loaded.
    case connected
    /// Connecting, or reconnecting after it was reachable.
    case pending
    /// None found, not paired, or no longer accepted (401).
    case absent

    /// `isConnected`: the companion status is connected (set once its library is loaded). `isConnecting`:
    /// connecting or trying Sunshine's pairing. `isUnreachable`: paired but can't be reached right now.
    init(isPaired: Bool, isConnected: Bool, isConnecting: Bool, isUnreachable: Bool) {
        if isPaired && isConnected {
            self = .connected
        } else if isConnecting || (isPaired && isUnreachable) {
            self = .pending
        } else {
            self = .absent
        }
    }
}

/// Picks the library's source from the companion's phase over time. A companion that is connecting keeps
/// the current source (the loading state, or Sunlight's games during a reconnection) for `grace` seconds;
/// then Sunshine's app list is shown. Connected means Sunlight; absent or refused means Sunshine at once.
struct LauncherLibrarySourceSelector {
    static let defaultGrace: TimeInterval = 4

    let grace: TimeInterval
    private(set) var source: LauncherLibrarySource = .sunshine
    /// When the companion started connecting, while it is.
    private(set) var pendingSince: Date?

    init(grace: TimeInterval = LauncherLibrarySourceSelector.defaultGrace) {
        self.grace = grace
    }

    /// Another host was chosen: wait for its companion only when one is on its way.
    mutating func hostChanged(phase: SunlightLibraryPhase, at now: Date) {
        pendingSince = nil
        switch phase {
        case .connected:
            source = .sunlight
        case .pending:
            source = .waiting
            pendingSince = now
        case .absent:
            source = .sunshine
        }
    }

    /// The companion changed, or the deadline passed.
    @discardableResult
    mutating func update(phase: SunlightLibraryPhase, at now: Date) -> LauncherLibrarySource {
        switch phase {
        case .connected:
            source = .sunlight
            pendingSince = nil
        case .absent:
            source = .sunshine
            pendingSince = nil
        case .pending:
            let since = pendingSince ?? now
            pendingSince = since
            if source != .sunshine, now.timeIntervalSince(since) >= grace {
                source = .sunshine
            }
        }
        return source
    }

    /// When to look again: the end of the grace period of a companion still connecting.
    var deadline: Date? {
        guard source != .sunshine, let pendingSince else { return nil }
        return pendingSince.addingTimeInterval(grace)
    }
}

/// What each source puts in the library.
enum LauncherLibraryContent {
    /// Sunlight's games replace Sunshine's apps entirely: no merge, and no desktop, Big Picture or Sunlight
    /// app. Tools, games owned elsewhere and Sunlight's shortcuts (the desktop and Big Picture, top bar
    /// buttons) aren't listed. Sunshine's apps are shown as they are.
    static func select<App>(source: LauncherLibrarySource, sunshineApps: [App],
                            sunlightGames: [SunlightGame]) -> (apps: [App], games: [SunlightGame]) {
        switch source {
        case .sunlight:
            return ([], sunlightGames.filter { !$0.isShortcut && ($0.isInstalled || $0.owned != false) })
        case .sunshine:
            return (sunshineApps, [])
        case .waiting:
            return ([], [])
        }
    }

    /// Every Sunshine app belongs to Sunshine's list only (the top bar buttons: see LauncherSystemButtons).
    static func showsSunshineApps(_ source: LauncherLibrarySource) -> Bool {
        source == .sunshine
    }
}

/// The app's own SteamGridDB lookups, for hosts without Sunlight.
enum SteamGridDBPolicy {
    /// Sunlight serves the artwork and metadata of its games (SteamGridDB is handled by Sunlight).
    static func isHandledBySunlight(_ source: LauncherLibrarySource) -> Bool {
        source == .sunlight
    }

    static func isEnabled(hasKey: Bool, source: LauncherLibrarySource) -> Bool {
        hasKey && !isHandledBySunlight(source)
    }
}
