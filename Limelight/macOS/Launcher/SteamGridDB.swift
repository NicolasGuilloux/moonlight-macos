//
//  SteamGridDB.swift
//  Moonlight for macOS
//
//  Game artwork and metadata from SteamGridDB (https://www.steamgriddb.com/api/v2).
//  Requests need the user's own API key. Matches, artwork lists and images are cached on disk,
//  so a game is only looked up once.
//

import AppKit
import Security

extension Notification.Name {
    /// Posted on the main queue when the API key or a game's artwork match changes.
    static let steamGridDBArtworkDidChange = Notification.Name("SteamGridDBArtworkDidChange")
}

// MARK: - API key

/// The API key lives in the keychain. It is read once and kept in memory, because cell layout asks for it often.
enum SteamGridDBKey {
    private static let service = "com.moonlight-stream.SteamGridDB"
    private static let account = "api-key"
    private static var cached: String??

    static var current: String? {
        if let cached {
            return cached
        }
        let value = load()
        cached = .some(value)
        return value
    }

    static var isSet: Bool {
        current != nil
    }

    static func save(_ newValue: String?) {
        let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (trimmed?.isEmpty ?? true) ? nil : trimmed

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        if let value {
            var attributes = query
            attributes[kSecValueData as String] = Data(value.utf8)
            SecItemAdd(attributes as CFDictionary, nil)
        }

        cached = .some(value)
        NotificationCenter.default.post(name: .steamGridDBArtworkDidChange, object: nil)
    }

    private static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8),
              !key.isEmpty else {
            return nil
        }
        return key
    }
}

// MARK: - Game titles

/// A host app name split into the game's name and the platform hint that hosts often append,
/// for example "Metroid Dread (Switch)".
struct GameTitle: Hashable {
    let raw: String
    /// Name without the platform suffix, for display.
    let displayName: String
    /// Name used to search SteamGridDB, also the cache key.
    let searchName: String
    let platform: String?

    private static let platforms: [String: String] = [
        "switch": "Nintendo Switch",
        "switch 2": "Nintendo Switch 2",
        "ns": "Nintendo Switch",
        "ns2": "Nintendo Switch 2",
        "wii u": "Wii U",
        "wiiu": "Wii U",
        "wii": "Wii",
        "gamecube": "GameCube",
        "gc": "GameCube",
        "n64": "Nintendo 64",
        "snes": "Super Nintendo",
        "nes": "NES",
        "gba": "Game Boy Advance",
        "gbc": "Game Boy Color",
        "gb": "Game Boy",
        "nds": "Nintendo DS",
        "ds": "Nintendo DS",
        "3ds": "Nintendo 3DS",
        "ps1": "PlayStation",
        "psx": "PlayStation",
        "ps2": "PlayStation 2",
        "ps3": "PlayStation 3",
        "ps4": "PlayStation 4",
        "ps5": "PlayStation 5",
        "psp": "PSP",
        "vita": "PS Vita",
        "ps vita": "PS Vita",
        "xbox": "Xbox",
        "xbox 360": "Xbox 360",
        "x360": "Xbox 360",
        "xbox one": "Xbox One",
        "genesis": "Mega Drive",
        "mega drive": "Mega Drive",
        "dreamcast": "Dreamcast",
        "saturn": "Saturn",
        "steam": "Steam",
        "pc": "PC",
        "windows": "PC",
    ]

    /// Host apps that are not games, which SteamGridDB can't match.
    private static let systemApps: Set<String> = ["desktop", "low res desktop", "terminal", "virtual desktop"]

    init(_ raw: String) {
        self.raw = raw

        var name = raw
        for mark in ["™", "®", "©"] {
            name = name.replacingOccurrences(of: mark, with: "")
        }

        var platform: String?
        // Suffixes that aren't platforms, such as "(Remastered)": shown, but not searched.
        var keptSuffixes: [String] = []
        // Strip trailing "(...)" and "[...]" groups, keeping the last platform found.
        let suffix = try! NSRegularExpression(pattern: #"\s*([\(\[])([^\)\]]*)[\)\]]\s*$"#)
        while let match = suffix.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
              let groupRange = Range(match.range(at: 2), in: name),
              let fullRange = Range(match.range, in: name) {
            let group = name[groupRange].trimmingCharacters(in: .whitespaces)
            if let known = Self.platforms[group.lowercased()] {
                platform = platform ?? known
            } else if !group.isEmpty {
                keptSuffixes.insert("(\(group))", at: 0)
            }
            name.removeSubrange(fullRange)
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            name = raw
        }

        self.platform = platform
        self.searchName = name
        self.displayName = ([name] + keptSuffixes).joined(separator: " ")
    }

    var isSystemApp: Bool {
        Self.systemApps.contains(searchName.lowercased())
    }
}

// MARK: - API models

struct SteamGridDBGame: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let types: [String]?
    let verified: Bool?
    let releaseDate: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, types, verified
        case releaseDate = "release_date"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        types = try? container.decodeIfPresent([String].self, forKey: .types)
        verified = try? container.decodeIfPresent(Bool.self, forKey: .verified)
        // The date is a Unix timestamp; tolerate a missing, null or floating value.
        if let value = try? container.decodeIfPresent(Int.self, forKey: .releaseDate) {
            releaseDate = value
        } else if let value = try? container.decodeIfPresent(Double.self, forKey: .releaseDate) {
            releaseDate = Int(value)
        } else {
            releaseDate = nil
        }
    }

    var releaseYear: Int? {
        guard let releaseDate, releaseDate > 0 else {
            return nil
        }
        return Calendar(identifier: .gregorian).component(.year, from: Date(timeIntervalSince1970: TimeInterval(releaseDate)))
    }

    /// Store names for the platforms SteamGridDB lists the game on.
    var storeNames: [String] {
        let names: [String: String] = [
            "steam": "Steam", "origin": "EA", "egs": "Epic Games Store", "bnet": "Battle.net",
            "uplay": "Ubisoft Connect", "gog": "GOG", "eshop": "Nintendo eShop", "flashpoint": "Flashpoint",
        ]
        return (types ?? []).compactMap { names[$0] }
    }
}

private struct SteamGridDBImage: Decodable {
    let id: Int
    let url: URL
    let thumb: URL?
    let width: Int?
    let height: Int?
}

private struct SteamGridDBResponse<T: Decodable>: Decodable {
    let success: Bool
    let data: T?
    let errors: [String]?
}

enum SteamGridDBError: LocalizedError {
    case noKey
    case unauthorized
    case server(String)

    var errorDescription: String? {
        switch self {
        case .noKey:
            return "No SteamGridDB API key."
        case .unauthorized:
            return "SteamGridDB refused the API key."
        case .server(let message):
            return message
        }
    }
}

enum SteamGridDBArtKind: String, CaseIterable {
    case grid, hero, logo
}

/// Artwork files on disk for one SteamGridDB game.
struct SteamGridDBArtwork {
    let game: SteamGridDBGame
    var grid: URL?
    var hero: URL?
    var logo: URL?
}

// MARK: - Service

actor SteamGridDBService {
    static let shared = SteamGridDBService()

    private static let baseURL = URL(string: "https://www.steamgriddb.com/api/v2")!
    /// Lookups that found nothing are retried after this delay.
    private static let missRetryInterval: TimeInterval = 7 * 24 * 3600

    private struct MatchRecord: Codable {
        let game: SteamGridDBGame?
        let date: Date
    }

    private struct ArtRecord: Codable {
        /// Remote URL per kind; a missing kind was looked up and not found.
        var urls: [String: URL]
        var lookedUp: Set<String>
        var date: Date
    }

    private let session: URLSession
    private let cacheDirectory: URL
    private var matches: [String: MatchRecord] = [:]
    private var artRecords: [Int: ArtRecord] = [:]
    private var inFlight: [String: Task<Any?, Never>] = [:]
    private var loaded = false

    /// User-chosen matches, by search name. A value of 0 means "use the host's artwork".
    private static let overridesKey = "steamGridDBOverrides"

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.httpMaximumConnectionsPerHost = 4
        session = URLSession(configuration: configuration)

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        cacheDirectory = caches.appendingPathComponent("SteamGridDB", isDirectory: true)
    }

    // MARK: Public

    /// The matched game, without downloading artwork. Nil without a key, for system apps,
    /// when nothing matches or when the user chose the host's artwork.
    func game(for title: GameTitle) async -> SteamGridDBGame? {
        guard SteamGridDBKey.isSet, !title.isSystemApp else {
            return nil
        }
        loadIfNeeded()

        if let overrideId = Self.overrides[title.searchName] {
            if overrideId == 0 {
                return nil
            }
            if let record = matches["#\(overrideId)"], let game = record.game {
                return game
            }
            let game: SteamGridDBGame? = await deduplicated("game#\(overrideId)") {
                try? await self.request(SteamGridDBGame.self, path: "games/id/\(overrideId)")
            }
            if let game {
                matches["#\(overrideId)"] = MatchRecord(game: game, date: Date())
                saveMatches()
            }
            return game
        }

        if let record = matches[title.searchName],
           record.game != nil || Date().timeIntervalSince(record.date) < Self.missRetryInterval {
            return record.game
        }

        // Network or key errors give nil and aren't cached, so the lookup runs again next time.
        let found: [SteamGridDBGame]? = await deduplicated("search:\(title.searchName)") {
            try? await self.search(title.searchName)
        }
        guard let results = found else {
            return nil
        }
        let game = Self.bestMatch(for: title.searchName, in: results)
        matches[title.searchName] = MatchRecord(game: game, date: Date())
        saveMatches()
        return game
    }

    /// The game and the requested artwork files, downloading what's missing.
    func artwork(for title: GameTitle, kinds: [SteamGridDBArtKind]) async -> SteamGridDBArtwork? {
        guard let game = await game(for: title) else {
            return nil
        }
        var artwork = SteamGridDBArtwork(game: game)
        for kind in kinds {
            let file = await imageFile(for: game.id, kind: kind)
            switch kind {
            case .grid: artwork.grid = file
            case .hero: artwork.hero = file
            case .logo: artwork.logo = file
            }
        }
        return artwork
    }

    /// Search results for choosing a match by hand. Throws so the UI can show key errors.
    func search(_ query: String) async throws -> [SteamGridDBGame] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            return []
        }
        let escaped = query.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? query
        return try await request([SteamGridDBGame].self, path: "search/autocomplete/\(escaped)")
    }

    /// Checks the key with a known search.
    func validate(key: String) async -> Result<Void, SteamGridDBError> {
        var request = URLRequest(url: Self.baseURL.appendingPathComponent("search/autocomplete/portal"))
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        do {
            let (_, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 {
                return .success(())
            }
            if status == 401 || status == 403 {
                return .failure(.unauthorized)
            }
            return .failure(.server("SteamGridDB returned an error (\(status))."))
        } catch {
            return .failure(.server(error.localizedDescription))
        }
    }

    func setOverride(_ gameId: Int?, for title: GameTitle) {
        var overrides = Self.overrides
        overrides[title.searchName] = gameId
        UserDefaults.standard.set(overrides.mapValues { $0 }, forKey: Self.overridesKey)
        Task { @MainActor in
            NotificationCenter.default.post(name: .steamGridDBArtworkDidChange, object: nil)
        }
    }

    nonisolated func hasOverride(for title: GameTitle) -> Bool {
        Self.overrides[title.searchName] != nil
    }

    nonisolated func usesHostArtwork(for title: GameTitle) -> Bool {
        Self.overrides[title.searchName] == 0
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: cacheDirectory)
        matches = [:]
        artRecords = [:]
        Task { @MainActor in
            NotificationCenter.default.post(name: .steamGridDBArtworkDidChange, object: nil)
        }
    }

    nonisolated func cacheSize() -> Int64 {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SteamGridDB", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(at: caches, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    // MARK: Matching

    private static var overrides: [String: Int] {
        (UserDefaults.standard.dictionary(forKey: overridesKey) as? [String: Int]) ?? [:]
    }

    /// Prefers an exact name match, then a verified game, then SteamGridDB's own order.
    private static func bestMatch(for name: String, in results: [SteamGridDBGame]) -> SteamGridDBGame? {
        let normalized = normalize(name)
        if let exact = results.first(where: { normalize($0.name) == normalized }) {
            return exact
        }
        return results.first
    }

    private static func normalize(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: Artwork

    private func imageFile(for gameId: Int, kind: SteamGridDBArtKind) async -> URL? {
        let directory = cacheDirectory.appendingPathComponent("images", isDirectory: true)
        let base = directory.appendingPathComponent("\(gameId)-\(kind.rawValue)")
        for ext in ["png", "jpg", "webp"] {
            let candidate = base.appendingPathExtension(ext)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        guard let remote = await remoteURL(for: gameId, kind: kind) else {
            return nil
        }

        return await deduplicated("image:\(gameId)-\(kind.rawValue)") {
            do {
                let (data, response) = try await self.session.data(from: remote)
                guard (response as? HTTPURLResponse)?.statusCode == 200, NSImage(data: data) != nil else {
                    return nil
                }
                let ext = ["png", "jpg", "jpeg", "webp"].contains(remote.pathExtension.lowercased()) ? remote.pathExtension.lowercased() : "png"
                let file = base.appendingPathExtension(ext == "jpeg" ? "jpg" : ext)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
                return file
            } catch {
                return nil
            }
        }
    }

    private func remoteURL(for gameId: Int, kind: SteamGridDBArtKind) async -> URL? {
        if let record = artRecords[gameId], record.lookedUp.contains(kind.rawValue),
           record.urls[kind.rawValue] != nil || Date().timeIntervalSince(record.date) < Self.missRetryInterval {
            return record.urls[kind.rawValue]
        }

        let images: [SteamGridDBImage]? = await deduplicated("list:\(gameId)-\(kind.rawValue)") {
            try? await self.imageList(for: gameId, kind: kind)
        }
        guard let list = images else {
            return nil
        }

        var record = artRecords[gameId] ?? ArtRecord(urls: [:], lookedUp: [], date: Date())
        record.urls[kind.rawValue] = list.first?.url
        record.lookedUp.insert(kind.rawValue)
        record.date = Date()
        artRecords[gameId] = record
        saveArtRecords()
        return list.first?.url
    }

    private func imageList(for gameId: Int, kind: SteamGridDBArtKind) async throws -> [SteamGridDBImage] {
        let filters = [
            URLQueryItem(name: "types", value: "static"),
            URLQueryItem(name: "nsfw", value: "false"),
            URLQueryItem(name: "humor", value: "false"),
        ]
        switch kind {
        case .grid:
            // Portrait covers first; any grid otherwise.
            let portrait = try await request([SteamGridDBImage].self, path: "grids/game/\(gameId)",
                                             query: filters + [URLQueryItem(name: "dimensions", value: "600x900,342x482,660x930")])
            if !portrait.isEmpty {
                return portrait
            }
            return try await request([SteamGridDBImage].self, path: "grids/game/\(gameId)", query: filters)
        case .hero:
            return try await request([SteamGridDBImage].self, path: "heroes/game/\(gameId)", query: filters)
        case .logo:
            return try await request([SteamGridDBImage].self, path: "logos/game/\(gameId)", query: filters)
        }
    }

    // MARK: Requests

    private func request<T: Decodable>(_ type: T.Type, path: String, query: [URLQueryItem] = []) async throws -> T {
        guard let key = SteamGridDBKey.current else {
            throw SteamGridDBError.noKey
        }
        var components = URLComponents(url: Self.baseURL, resolvingAgainstBaseURL: false)!
        components.percentEncodedPath += "/" + path
        if !query.isEmpty {
            components.queryItems = query
        }
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 {
            throw SteamGridDBError.unauthorized
        }
        let decoded = try? JSONDecoder().decode(SteamGridDBResponse<T>.self, from: data)
        if status == 404, let empty = [] as? T {
            // No artwork of this kind.
            return empty
        }
        guard status == 200, let decoded, decoded.success, let value = decoded.data else {
            throw SteamGridDBError.server(decoded?.errors?.first ?? "SteamGridDB returned an error (\(status)).")
        }
        return value
    }

    /// Runs one task per key at a time, so cells and the details panel share lookups.
    private func deduplicated<T>(_ key: String, _ operation: @escaping @Sendable () async -> T?) async -> T? {
        if let existing = inFlight[key] {
            return await existing.value as? T
        }
        let task = Task<Any?, Never> { await operation() }
        inFlight[key] = task
        let value = await task.value
        inFlight[key] = nil
        return value as? T
    }

    // MARK: Persistence

    private var matchesFile: URL { cacheDirectory.appendingPathComponent("matches.json") }
    private var artFile: URL { cacheDirectory.appendingPathComponent("artwork.json") }

    private func loadIfNeeded() {
        guard !loaded else {
            return
        }
        loaded = true
        if let data = try? Data(contentsOf: matchesFile),
           let decoded = try? JSONDecoder().decode([String: MatchRecord].self, from: data) {
            matches = decoded
        }
        if let data = try? Data(contentsOf: artFile),
           let decoded = try? JSONDecoder().decode([Int: ArtRecord].self, from: data) {
            artRecords = decoded
        }
    }

    private func saveMatches() {
        write(matches, to: matchesFile)
    }

    private func saveArtRecords() {
        write(artRecords, to: artFile)
    }

    private func write<T: Encodable>(_ value: T, to file: URL) {
        do {
            try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: file, options: .atomic)
        } catch {
            // The cache is only an optimization.
        }
    }
}
