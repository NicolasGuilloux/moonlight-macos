//
//  MoonshineRoot.swift
//  Moonshine
//
//  Entry point called by AppDelegateForAppKit: builds the library window.
//

import AppKit
import Combine
import SwiftUI

@objc final class MoonshineRoot: NSObject {
    private static let store = HostStore()
    private static let prefs = StreamPrefs()
    private static let router = Router()
    private static let artwork = ArtworkStore()
    private static let launcher = StreamLauncher(store: store, prefs: prefs)
    private static var started = false
    private static var subscriptions = Set<AnyCancellable>()

    /// A window controller for the library. Called again when the app is
    /// reopened after its window was closed; the engine is shared.
    @objc static func makeWindowController() -> NSWindowController {
        startIfNeeded()

        let root = RootView()
            .environmentObject(store)
            .environmentObject(prefs)
            .environmentObject(router)
            .environmentObject(artwork)
            .environment(\.launcher, launcher)
        let hosting = NSHostingController(rootView: root)

        let window = NSWindow(contentViewController: hosting)
        window.title = "Moonshine"
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = NSColor(Theme.background)
        window.appearance = NSAppearance(named: .darkAqua)
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 820, height: 560)
        window.setContentSize(NSSize(width: 1180, height: 760))
        window.center()
        window.setFrameAutosaveName("Moonshine Window")

        // The Preferences window edits the same profile.
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { _ in
            prefs.load(hostID: prefs.hostID)
        }

        Gamepad.shared.window = window
        launcher.mainWindow = window
        return NSWindowController(window: window)
    }

    private static func startIfNeeded() {
        guard !started else { return }
        started = true

        // Settings follow the selected PC.
        store.$selectedHostID
            .removeDuplicates()
            .sink { prefs.load(hostID: $0) }
            .store(in: &subscriptions)

        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-MoonshineDemo") {
            DemoData.install(in: store)
            DemoData.openRoute(from: arguments, in: router)
            return
        }
        #endif
        store.start()
    }
}

private struct LauncherKey: EnvironmentKey {
    static let defaultValue: StreamLauncher? = nil
}

extension EnvironmentValues {
    var launcher: StreamLauncher? {
        get { self[LauncherKey.self] }
        set { self[LauncherKey.self] = newValue }
    }
}
