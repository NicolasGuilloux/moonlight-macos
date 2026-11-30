//
//  LauncherSunlight.swift
//  Moonlight for macOS
//
//  What the launcher adds on top of the Sunlight client: pins and hidden flags of games that only
//  Sunlight knows, the disk cache of its artwork, notifications, and text for install states.
//

import AppKit
import CryptoKit
import UserNotifications

// MARK: - Pins and hidden games

/// Pinned and hidden flags of games that have no Sunshine app, by host and game.
enum SunlightGameFlags {
    private static let pinnedKey = "sunlightPinnedGames"
    private static let hiddenKey = "sunlightHiddenGames"

    static func key(hostID: String, game: SunlightGameKey) -> String {
        "\(hostID)|sunlight:\(game)"
    }

    static func isPinned(_ key: String) -> Bool {
        set(pinnedKey).contains(key)
    }

    static func isHidden(_ key: String) -> Bool {
        set(hiddenKey).contains(key)
    }

    static func setPinned(_ pinned: Bool, _ key: String) {
        update(pinnedKey, key, pinned)
    }

    static func setHidden(_ hidden: Bool, _ key: String) {
        update(hiddenKey, key, hidden)
    }

    private static func set(_ defaultsKey: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: defaultsKey) ?? [])
    }

    private static func update(_ defaultsKey: String, _ key: String, _ on: Bool) {
        var values = set(defaultsKey)
        if on {
            values.insert(key)
        } else {
            values.remove(key)
        }
        UserDefaults.standard.set(values.sorted(), forKey: defaultsKey)
    }
}

// MARK: - Artwork cache

/// Sunlight's artwork, downloaded once and kept on disk by URL.
actor SunlightImageCache {
    static let shared = SunlightImageCache()

    private let directory: URL
    private var loading: [String: Task<URL?, Never>] = [:]

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        directory = caches.appendingPathComponent("Sunlight", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func file(for url: String) -> URL {
        let name = SHA256.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name)
    }

    /// The image file for the URL, downloaded with `load` when it isn't on disk yet.
    func file(for url: String, load: @escaping (String) async throws -> Data) async -> URL? {
        let file = file(for: url)
        if FileManager.default.fileExists(atPath: file.path) {
            return file
        }
        if let task = loading[url] {
            return await task.value
        }
        let task = Task<URL?, Never> {
            guard let data = try? await load(url), !data.isEmpty else { return nil }
            do {
                try data.write(to: file, options: .atomic)
                return file
            } catch {
                return nil
            }
        }
        loading[url] = task
        let result = await task.value
        loading[url] = nil
        return result
    }

    /// Forgets images that changed on the server under the same URL, such as a custom game's cover.
    func remove(_ urls: [String]) {
        for url in urls {
            try? FileManager.default.removeItem(at: file(for: url))
        }
    }

    nonisolated func size() -> Int64 {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sunlight", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: caches, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    func clear() {
        loading.values.forEach { $0.cancel() }
        loading = [:]
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}

extension String {
    /// Nil for an empty string.
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}

// MARK: - Notifications

/// Notifications of the launcher's General settings, sent from Sunlight's events while the app runs.
enum LauncherNotifications {
    static let installFinishedKey = "notifyInstallFinished"
    static let gameStartedKey = "notifyGameStarted"

    static var notifiesInstallFinished: Bool {
        UserDefaults.standard.object(forKey: installFinishedKey) as? Bool ?? true
    }

    static var notifiesGameStarted: Bool {
        UserDefaults.standard.bool(forKey: gameStartedKey)
    }

    /// Asks once for the permission, when a notification setting is turned on.
    static func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted {
                        post(title: title, body: body)
                    }
                }
            default:
                break
            }
        }
    }
}

// MARK: - Text

enum SunlightFormat {
    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    /// "1.2 GB of 4.5 GB · 32 MB/s · 3 min left"
    static func progress(_ progress: SunlightProgress?) -> String? {
        guard let progress else { return nil }
        var parts: [String] = []
        if let done = progress.bytesDownloaded, let total = progress.bytesTotal, total > 0 {
            parts.append(String(localized: "\(bytes(done)) of \(bytes(total))"))
        }
        if let speed = progress.speedBps, speed > 0 {
            parts.append(String(localized: "\(bytes(Int64(speed)))/s"))
        }
        if let eta = progress.etaSeconds, eta > 0 {
            parts.append(String(localized: "\(remaining(eta)) left"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static let remainingFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .short
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.maximumUnitCount = 2
        return formatter
    }()

    static func remaining(_ seconds: Int64) -> String {
        remainingFormatter.string(from: TimeInterval(seconds)) ?? ""
    }

    /// What a download's state shows: an install request waits on the user's answer to a prompt, on a
    /// confirmation on the PC (a hint), or on the store.
    static func state(_ state: SunlightInstallState, download: SunlightDownload?) -> String {
        if state == .installRequested, download?.promptId?.isEmpty == false {
            return String(localized: "Waiting for Your Choice")
        }
        return self.state(state, attention: download?.hint != nil)
    }

    /// What a download flagged with `install.attention` asks of the user, in a line.
    static func attentionTitle(name: String, state: SunlightInstallState, short: Bool = false) -> String {
        if short {
            // Under the game's name.
            switch SunlightAttentionKind(state) {
            case .install: return String(localized: "Confirm the installation on the PC")
            case .removal: return String(localized: "Confirm the removal on the PC")
            case .other: return String(localized: "The store on the PC needs a click")
            }
        }
        switch SunlightAttentionKind(state) {
        case .install: return String(localized: "Confirm the installation of \(name) on the PC")
        case .removal: return String(localized: "Confirm the removal of \(name) on the PC")
        case .other: return String(localized: "\(name) needs a click on the PC")
        }
    }

    /// The same, when the server gave no hint.
    static func attentionDetail(name: String, state: SunlightInstallState, host: String) -> String {
        switch SunlightAttentionKind(state) {
        case .install: return String(localized: "The store on \(host) is waiting for a confirmation to install \(name).")
        case .removal: return String(localized: "The store on \(host) is waiting for a confirmation to remove \(name).")
        case .other: return String(localized: "The store on \(host) doesn't react: it may be showing a dialog for \(name).")
        }
    }

    /// What a download's state shows on a cover, a button or its status: an `uninstalling` game that isn't
    /// installed is a cancelled download being removed.
    static func state(_ state: SunlightInstallState, download: SunlightDownload?, isInstalled: Bool) -> String {
        if state == .uninstalling && !isInstalled {
            return String(localized: "Cancelling")
        }
        return self.state(state, download: download)
    }

    /// What an install state shows on a cover or a button.
    static func state(_ state: SunlightInstallState, attention: Bool = false) -> String {
        switch state {
        case .notInstalled: return String(localized: "Not Installed")
        case .installRequested: return attention ? String(localized: "Confirm on the PC") : String(localized: "Waiting for the Store")
        case .queued: return String(localized: "Queued")
        case .downloading: return String(localized: "Downloading")
        case .paused: return String(localized: "Paused")
        case .updateRequired: return String(localized: "Update Required")
        case .uninstalling: return String(localized: "Uninstalling")
        case .installed, .unknown: return String(localized: "Installed.state", defaultValue: "Installed")
        }
    }
}
