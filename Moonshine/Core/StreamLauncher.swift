//
//  StreamLauncher.swift
//  Moonshine
//
//  Starts a stream in Moonlight's stream window and gives the controllers
//  back to the menus when it closes.
//

import AppKit

final class StreamLauncher: NSObject {
    let store: HostStore
    let prefs: StreamPrefs

    /// The library window, brought back to the front after a stream.
    weak var mainWindow: NSWindow?

    private var streamWindow: NSWindow?
    private var closeObserver: NSObjectProtocol?

    var isStreaming: Bool { streamWindow != nil }

    init(store: HostStore, prefs: StreamPrefs) {
        self.store = store
        self.prefs = prefs
    }

    func launch(_ app: TemporaryApp, bitrateKbps: Int? = nil) {
        guard streamWindow == nil, let host = app.host, let appID = app.id else { return }
        if let running = store.runningGame(on: host), running.id != appID {
            store.show("\(running.name ?? "Un jeu") tourne déjà sur \(host.name) : quitte-le d'abord.", error: true)
            return
        }

        // The stream reads its settings from the PC's profile.
        prefs.ensureProfile(for: host.uuid)
        SettingsClass.loadMoonlightSettings(for: host.uuid)
        let kbps = bitrateKbps ?? prefs.effectiveBitrate(hostID: host.uuid, appID: appID)

        let storyboard = NSStoryboard(name: "Main", bundle: nil)
        guard let controller = storyboard.instantiateController(withIdentifier: "streamVC") as? StreamViewController else { return }
        controller.app = app
        controller.delegate = self
        controller.bitrateOverrideKbps = kbps

        store.markPlayed(app)
        store.streamWillStart()
        Gamepad.shared.suspend()

        let window = NSWindow(contentViewController: controller)
        window.title = app.name ?? "Moonshine"
        window.isReleasedWhenClosed = false
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                               object: window, queue: .main) { [weak self] _ in
            self?.streamWindowWillClose()
        }
        streamWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    private func streamWindowWillClose() {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        // The stream view controller stops the stream a moment after its
        // window closes, so keep it alive until then.
        let window = streamWindow
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { _ = window }
        streamWindow = nil

        Gamepad.shared.resume()
        store.streamDidEnd()
        mainWindow?.makeKeyAndOrderFront(nil)
    }
}

extension StreamLauncher: AppsViewControllerDelegate {
    func open(_ app: TemporaryApp!) {}

    /// "Close and Quit App" in the stream window.
    func quitApp(_ app: TemporaryApp!, completion: ((Bool) -> Void)!) {
        guard let app else { completion?(false); return }
        store.quit(app) { ok in
            completion?(ok)
            if ok { self.streamWindow?.close() }
        }
    }

    func appDidQuit(_ app: TemporaryApp!) {}

    func didOpenContextMenu(_ menu: NSMenu!, for app: TemporaryApp!) {}

    func didHover(_ hovered: Bool, for app: TemporaryApp!) {}
}
