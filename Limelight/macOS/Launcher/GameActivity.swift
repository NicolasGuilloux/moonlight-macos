//
//  GameActivity.swift
//  Moonlight for macOS
//
//  Local play history for each host app and Sunlight game: last played date, total streaming time and session count.
//

import Foundation

struct GameActivity: Codable, Hashable {
    var lastPlayed: Date?
    var totalSeconds: TimeInterval = 0
    var sessions: Int = 0
}

final class GameActivityStore {
    static let shared = GameActivityStore()

    private static let defaultsKey = "gameActivity"
    /// Sessions shorter than this, such as a stream that failed to start, don't count.
    private static let minimumSession: TimeInterval = 30

    private var activities: [String: GameActivity]
    private var sessionStarts: [String: Date] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let decoded = try? PropertyListDecoder().decode([String: GameActivity].self, from: data) {
            activities = decoded
        } else {
            activities = [:]
        }
    }

    static func key(for app: TemporaryApp) -> String {
        "\(app.host?.uuid ?? "")|\(app.id ?? "")"
    }

    func activity(for app: TemporaryApp) -> GameActivity? {
        activity(forKey: Self.key(for: app))
    }

    /// By key: an app's, or a Sunlight game's (see SunlightGameFlags.key).
    func activity(forKey key: String) -> GameActivity? {
        activities[key]
    }

    /// When the stream of the game started from this Mac, while it runs.
    func sessionStart(forKey key: String) -> Date? {
        sessionStarts[key]
    }

    func streamDidStart(forKey key: String) {
        sessionStarts[key] = Date()
    }

    func streamDidEnd(forKey key: String) {
        guard let start = sessionStarts.removeValue(forKey: key) else {
            return
        }
        let duration = Date().timeIntervalSince(start)
        guard duration >= Self.minimumSession else {
            return
        }
        var activity = activities[key] ?? GameActivity()
        activity.lastPlayed = Date()
        activity.totalSeconds += duration
        activity.sessions += 1
        activities[key] = activity
        save()
    }

    private func save() {
        if let data = try? PropertyListEncoder().encode(activities) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}
