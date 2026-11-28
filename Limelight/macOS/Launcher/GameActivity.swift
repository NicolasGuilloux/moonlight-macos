//
//  GameActivity.swift
//  Moonlight for macOS
//
//  Local play history for each host app: last played date, total streaming time and session count.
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
        activities[Self.key(for: app)]
    }

    /// When the stream of the app started from this Mac, while it runs.
    func sessionStart(for app: TemporaryApp) -> Date? {
        sessionStarts[Self.key(for: app)]
    }

    func streamDidStart(for app: TemporaryApp) {
        sessionStarts[Self.key(for: app)] = Date()
    }

    func streamDidEnd(for app: TemporaryApp) {
        let key = Self.key(for: app)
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
