//
//  ArtworkStore.swift
//  Moonshine
//
//  Covers, heroes and logos from SteamGridDB (https://www.steamgriddb.com),
//  found by game name and cached on disk. Needs a free API key, set in the
//  settings. Without one, or when nothing matches, Sunshine's box art stays.
//

import CryptoKit
import SwiftUI

struct GameArtwork: Codable, Equatable {
    var gameID: Int?
    var grid: String?    // 600x900 cover
    var hero: String?    // wide background
    var logo: String?    // transparent title logo
}

final class ArtworkStore: ObservableObject {
    static let keyDefaultsKey = "ms.steamgriddb.key"

    @Published private(set) var version = 0
    @Published var apiKey: String {
        didSet {
            UserDefaults.standard.set(apiKey, forKey: Self.keyDefaultsKey)
            if apiKey != oldValue { resetLookups() }
        }
    }

    var isEnabled: Bool { !apiKey.isEmpty }

    private let api = URL(string: "https://www.steamgriddb.com/api/v2")!
    private let session: URLSession
    private let directory: URL
    private var index: [String: GameArtwork] = [:]
    private var inFlight = Set<String>()
    private var failed = Set<String>()   // lookups that failed on the network, this session
    private var images = NSCache<NSString, PlatformImage>()
    private let queue = DispatchQueue(label: "moonshine.artwork")

    init() {
        apiKey = UserDefaults.standard.string(forKey: Self.keyDefaultsKey) ?? ""
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        session = URLSession(configuration: config)
        directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("moonshine-art", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL),
           let saved = try? JSONDecoder().decode([String: GameArtwork].self, from: data) {
            index = saved
        }
    }

    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    // MARK: Public

    enum Kind { case grid, hero, logo }

    /// The image if it is cached; otherwise starts fetching it and returns nil.
    func image(_ kind: Kind, for name: String) -> PlatformImage? {
        guard isEnabled, !name.isEmpty else { return nil }
        let key = Self.normalize(name)
        guard let art = queue.sync(execute: { index[key] }) else {
            if !queue.sync(execute: { failed.contains(key) }) { lookup(name: name, key: key) }
            return nil
        }
        let url: String?
        switch kind {
        case .grid: url = art.grid
        case .hero: url = art.hero
        case .logo: url = art.logo
        }
        guard let url else { return nil }
        if let cached = images.object(forKey: url as NSString) { return cached }
        let file = fileURL(for: url)
        if let image = PlatformImage(contentsOfFile: file.path) {
            images.setObject(image, forKey: url as NSString)
            return image
        }
        download(url, to: file)
        return nil
    }

    /// Checks a key against the API. Calls back on the main thread.
    func test(key: String, completion: @escaping (Bool) -> Void) {
        var request = URLRequest(url: api.appendingPathComponent("search/autocomplete/celeste"))
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        session.dataTask(with: request) { _, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { completion(ok) }
        }.resume()
    }

    // MARK: Lookup

    /// Names that are not games: no lookup.
    private static let skipped: Set<String> = ["desktop", "bureau", "steam big picture", "big picture", "playnite", "launchbox"]

    static func normalize(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: "™", with: "")
            .replacingOccurrences(of: "®", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func lookup(name: String, key: String) {
        let start: Bool = queue.sync {
            guard !inFlight.contains(key) else { return false }
            inFlight.insert(key)
            return true
        }
        guard start else { return }
        if Self.skipped.contains(key) {
            store(GameArtwork(), for: key)
            return
        }
        get("search/autocomplete/\(name)") { [weak self] (result: SGDBList<SGDBGame>?) in
            guard let self else { return }
            guard let game = result?.data.first else {
                // Not found (or no network): remember for this session only.
                if result != nil { self.store(GameArtwork(), for: key) }
                else { self.queue.sync { self.inFlight.remove(key); self.failed.insert(key) } }
                return
            }
            var art = GameArtwork(gameID: game.id)
            let group = DispatchGroup()
            group.enter()
            self.get("grids/game/\(game.id)?dimensions=600x900&types=static&nsfw=false") { (grids: SGDBList<SGDBImage>?) in
                art.grid = grids?.data.first?.url
                group.leave()
            }
            group.enter()
            self.get("heroes/game/\(game.id)?types=static&nsfw=false") { (heroes: SGDBList<SGDBImage>?) in
                art.hero = heroes?.data.first?.url
                group.leave()
            }
            group.enter()
            self.get("logos/game/\(game.id)?types=static&nsfw=false") { (logos: SGDBList<SGDBImage>?) in
                art.logo = logos?.data.first?.url
                group.leave()
            }
            group.notify(queue: self.queue) { self.store(art, for: key, onQueue: true) }
        }
    }

    private func store(_ art: GameArtwork, for key: String, onQueue: Bool = false) {
        let work = {
            self.index[key] = art
            self.inFlight.remove(key)
            if let data = try? JSONEncoder().encode(self.index) { try? data.write(to: self.indexURL) }
        }
        if onQueue { work() } else { queue.sync(execute: work) }
        DispatchQueue.main.async { self.version += 1 }
    }

    private func resetLookups() {
        queue.sync {
            index.removeAll()
            inFlight.removeAll()
            failed.removeAll()
            try? FileManager.default.removeItem(at: indexURL)
        }
        images.removeAllObjects()
        version += 1
    }

    // MARK: Network

    private func get<T: Decodable>(_ path: String, completion: @escaping (T?) -> Void) {
        guard let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.union(["?", "=", "&"])),
              let url = URL(string: api.absoluteString + "/" + encoded) else {
            completion(nil)
            return
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        session.dataTask(with: request) { data, response, _ in
            guard (response as? HTTPURLResponse)?.statusCode == 200, let data,
                  let value = try? JSONDecoder().decode(T.self, from: data) else {
                completion(nil)
                return
            }
            completion(value)
        }.resume()
    }

    private func fileURL(for url: String) -> URL {
        let hash = SHA256.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(String(hash.prefix(32)))
    }

    private func download(_ url: String, to file: URL) {
        let started: Bool = queue.sync {
            guard !inFlight.contains(url) else { return false }
            inFlight.insert(url)
            return true
        }
        guard started, let remote = URL(string: url) else { return }
        session.downloadTask(with: remote) { [weak self] location, response, _ in
            guard let self else { return }
            if let location, (response as? HTTPURLResponse)?.statusCode == 200 {
                try? FileManager.default.removeItem(at: file)
                try? FileManager.default.moveItem(at: location, to: file)
            }
            self.queue.sync { _ = self.inFlight.remove(url) }
            DispatchQueue.main.async { self.version += 1 }
        }.resume()
    }
}

private struct SGDBList<T: Decodable>: Decodable {
    let data: [T]
}

private struct SGDBGame: Decodable {
    let id: Int
    let name: String
}

private struct SGDBImage: Decodable {
    let url: String
}
