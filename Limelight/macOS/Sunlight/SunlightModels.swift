//
//  SunlightModels.swift
//  Moonlight for macOS
//
//  The JSON of the Sunlight API (https://<pc>:47900/v1), the companion that runs next to Sunshine on the
//  gaming PC. Every field the launcher can live without is optional, and unknown fields are ignored, so
//  newer servers keep working. Foundation only: the unit tests compile this file on its own.
//

import Foundation

// MARK: - Decoding

enum SunlightJSON {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }
}

/// A date sent as RFC 3339 text, with or without fractional seconds (Go sends nanoseconds).
/// Text that isn't a date decodes to nil instead of failing the whole response.
struct SunlightDate: Decodable, Hashable {
    let date: Date?

    init(_ date: Date?) {
        self.date = date
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        date = (try? container.decode(String.self)).flatMap(Self.parse)
    }

    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func parse(_ text: String) -> Date? {
        // ISO8601DateFormatter only reads up to milliseconds: parse the fraction separately.
        guard let dot = text.firstIndex(of: ".") else {
            return formatter.date(from: text)
        }
        let digits = text[text.index(after: dot)...].prefix { $0.isNumber }
        let rest = text[text.index(after: dot)...].dropFirst(digits.count)
        guard let whole = formatter.date(from: String(text[..<dot]) + rest) else {
            return nil
        }
        let fraction = Double("0." + digits) ?? 0
        return whole.addingTimeInterval(fraction)
    }
}

// MARK: - Games

/// Identifies a game across providers: "steam" + "570".
struct SunlightGameKey: Hashable, Codable, CustomStringConvertible {
    let provider: String
    let id: String

    init(provider: String, id: String) {
        self.provider = provider
        self.id = id
    }

    var description: String {
        "\(provider)/\(id)"
    }
}

/// `{provider, id, name}` in events.
struct SunlightGameRef: Decodable, Hashable {
    let provider: String
    let id: String
    var name: String?
    /// A runtime the store installs for another game (Steam Linux Runtime), not a game of its own.
    var dependency: Bool?
    /// The id of the game it's installed for, when known.
    var dependencyOf: String?

    var isDependency: Bool {
        dependency == true
    }

    var key: SunlightGameKey {
        SunlightGameKey(provider: provider, id: id)
    }
}

enum SunlightInstallState: String {
    case notInstalled = "not_installed"
    case installRequested = "install_requested"
    case queued
    case downloading
    case paused
    case updateRequired = "update_required"
    case uninstalling
    case installed
    /// A state added by a newer server.
    case unknown

    init(serverValue: String?) {
        self = serverValue.flatMap(SunlightInstallState.init(rawValue:)) ?? .unknown
    }

    /// A download or an uninstall in progress, or waiting for the store client.
    var isBusy: Bool {
        switch self {
        case .installRequested, .queued, .downloading, .paused, .uninstalling: return true
        default: return false
        }
    }
}

struct SunlightArtwork: Decodable, Hashable {
    var portrait: String?
    /// The portrait without the game's logo or title, when the server has one (`portrait_clean`).
    var portraitClean: String?
    var hero: String?
    var logo: String?
    var header: String?
    var icon: String?

    var isEmpty: Bool {
        [portrait, portraitClean, hero, logo, header, icon].allSatisfy { ($0 ?? "").isEmpty }
    }
}

struct SunlightProgress: Decodable, Hashable {
    var bytesDownloaded: Int64?
    var bytesTotal: Int64?
    /// Bytes written to the library so far, of `bytesToStage` (Steam stages the files it downloads).
    var bytesStaged: Int64?
    var bytesToStage: Int64?
    var percent: Double?
    /// Bytes per second, smoothed by the server.
    var speedBps: Double?
    /// 0 or missing when unknown.
    var etaSeconds: Int64?

    /// 0...1, from the percentage or the byte counts.
    var fraction: Double? {
        if let percent {
            return min(max(percent / 100, 0), 1)
        }
        if let done = bytesDownloaded, let total = bytesTotal, total > 0 {
            return min(max(Double(done) / Double(total), 0), 1)
        }
        return nil
    }
}

struct SunlightScore: Decodable, Hashable {
    var score: Int?
    var url: String?
}

struct SunlightMedia: Decodable, Hashable {
    var thumbnail: String?
    var full: String?
}

struct SunlightMovie: Decodable, Hashable {
    var name: String?
    var thumbnail: String?
    var mp4: String?
    var webm: String?
    var hls: String?
    var youtube: String?
}

/// `details` of `GET /v1/games/{provider}/{id}`: the game page's metadata.
struct SunlightDetails: Decodable, Hashable {
    var shortDescription: String?
    var description: String?
    var developers: [String]?
    var publishers: [String]?
    var genres: [String]?
    var features: [String]?
    /// As displayed by the source, such as "17 Sep, 2020".
    var releaseDate: String?
    /// "2020-09-17", or "2020-09" / "2020" when partial (newer servers).
    var releaseDateIso: String?
    var releaseYear: Int?
    var website: String?
    var controllerSupport: String?
    var platforms: [String]?
    var metacritic: SunlightScore?
    /// 0-100, from IGDB.
    var rating: Int?
    var screenshots: [SunlightMedia]?
    var movies: [SunlightMovie]?
    var source: String?
    var url: String?
    var language: String?

    /// The release year from the machine-readable fields, or the last four-digit number of the display date.
    var year: Int? {
        if let releaseYear, releaseYear > 0 {
            return releaseYear
        }
        if let iso = releaseDateIso, let year = Int(iso.prefix(4)) {
            return year
        }
        guard let text = releaseDate else {
            return nil
        }
        let years = text.split { !$0.isNumber }.compactMap { Int($0) }.filter { (1950...2200).contains($0) }
        return years.last
    }
}

/// Sunlight's play history of a game, from the sessions started with `sunlight launch` (feature `activity`).
struct SunlightActivity: Decodable, Hashable {
    var lastPlayed: SunlightDate?
    var lastSessionSeconds: Int64?
    var totalSeconds: Int64?
    var sessions: Int?
}

/// Sizes for people, in decimal units (1 GB = 10^9 bytes) like the texts Sunlight writes ("6,5 To libres"), Steam
/// and the Finder: Sunlight's `*_bytes` fields and game sizes are raw bytes.
enum SunlightSize {
    static func text(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// A game in `GET /v1/games`.
struct SunlightGame: Decodable, Hashable {
    let provider: String
    let id: String
    var name: String
    var installed: Bool?
    var owned: Bool?
    var state: String?
    var running: Bool?
    var sizeOnDisk: Int64?
    var installDir: String?
    var library: String?
    /// `library` for people: an emulator folder's label ("Switch"), a Steam library's label, else its path.
    var libraryLabel: String?
    /// Estimated disk space of a game that isn't installed, in bytes; nil when unknown.
    var installSize: Int64?
    var lastPlayed: SunlightDate?
    var playtimeMinutes: Int64?
    var activity: SunlightActivity?
    /// The user's marks, shared by every client of the PC (feature `marks`).
    var favorite: Bool?
    var hidden: Bool?
    var artwork: SunlightArtwork?
    var progress: SunlightProgress?
    var steamAppid: Int64?
    var platform: String?
    /// `platform` for people: "Nintendo Switch" for `switch`.
    var platformName: String?
    var categories: [String]?
    var tags: [String]?
    var details: SunlightDetails?
    /// "game", or "shortcut" for the desktop and Steam Big Picture of the `system` provider (feature
    /// `shortcuts`). Missing means a game.
    var kind: String?

    var key: SunlightGameKey {
        SunlightGameKey(provider: provider, id: id)
    }

    /// A launchable entry that isn't a game: never shown in a game list.
    var isShortcut: Bool {
        kind == "shortcut"
    }

    var installState: SunlightInstallState {
        let state = SunlightInstallState(serverValue: state)
        if state == .unknown {
            return isInstalled ? .installed : .notInstalled
        }
        return state
    }

    var isInstalled: Bool {
        installed ?? (state == SunlightInstallState.installed.rawValue)
    }

    /// Steam knows a play time but not when: games last played before Steam kept dates.
    var hasPlayTimeWithoutDate: Bool {
        (playtimeMinutes ?? 0) > 0 && lastPlayed?.date == nil
    }

    /// Where the game is, for people: the library's label, or its path (never a bare id such as `switch`).
    var libraryText: String? {
        if let label = libraryLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            return label
        }
        guard let library = library?.trimmingCharacters(in: .whitespacesAndNewlines), library.contains("/") else { return nil }
        return library
    }

    /// Time played on the PC: the store's count, or Sunlight's history.
    var hostPlaySeconds: TimeInterval? {
        if let minutes = playtimeMinutes, minutes > 0 {
            return TimeInterval(minutes * 60)
        }
        if let seconds = activity?.totalSeconds, seconds > 0 {
            return TimeInterval(seconds)
        }
        return nil
    }
}

struct SunlightGameList: Decodable {
    var games: [SunlightGame]
}

/// `GET /v1/shortcuts` (feature `shortcuts`).
struct SunlightShortcutList: Decodable {
    var shortcuts: [SunlightGame]?
}

struct SunlightFacet: Decodable, Hashable {
    var name: String
    var count: Int?
}

struct SunlightFacets: Decodable {
    var categories: [SunlightFacet]?
    var tags: [SunlightFacet]?
}

// MARK: - Downloads and sessions

/// A download, an install request or an uninstall, in `GET /v1/downloads` and events.
struct SunlightDownload: Decodable, Hashable {
    let provider: String
    let id: String
    var name: String?
    var state: String?
    var progress: SunlightProgress?
    var requestedAt: SunlightDate?
    var updatedAt: SunlightDate?
    /// Set when the store client seems to wait for a confirmation on the PC.
    var hint: String?
    /// The open prompt the request waits on, such as where to install (feature `prompts`).
    var promptId: String?
    /// A runtime the store installs for another game (Steam Linux Runtime): never shown as a game, but
    /// under the download of the game it's for.
    var dependency: Bool?
    /// The id of that game (same provider), when known.
    var dependencyOf: String?

    var isDependency: Bool {
        dependency == true
    }

    /// The game this runtime is installed for, when known.
    var parentKey: SunlightGameKey? {
        guard isDependency, let parent = dependencyOf, !parent.isEmpty else { return nil }
        return SunlightGameKey(provider: provider, id: parent)
    }

    var key: SunlightGameKey {
        SunlightGameKey(provider: provider, id: id)
    }

    var installState: SunlightInstallState {
        SunlightInstallState(serverValue: state)
    }
}

struct SunlightDownloadList: Decodable {
    var downloads: [SunlightDownload]?
}

/// A game started by `sunlight launch`.
struct SunlightSession: Decodable, Hashable {
    let id: String
    let provider: String
    let gameId: String
    var name: String?
    var state: String?
    var startedAt: SunlightDate?
    var endedAt: SunlightDate?
    /// exited, stopped or failed.
    var endReason: String?
    var exitCode: Int?
    /// Why a failed game failed, in the language of the request (Sunlight cfd97cc renders it from `error_code`).
    var error: String?
    /// steam_not_responding, steam_logged_off, start_timeout... when Sunlight knows why.
    var errorCode: String?
    /// The game is on screen (feature `game_ready`): its window filled the display, or Sunlight stopped waiting.
    var ready: Bool?
    var readyAt: SunlightDate?
    /// fullscreen, window, image, log, command or immediate when a probe saw the game; timeout when Sunlight gave up.
    var readyReason: String?
    /// Which probe saw the game, and which were tried (custom probes); nil from servers that don't say.
    var detection: SunlightReadyDetection?
    /// `steam_waiting_user` while Steam waits for an answer on the PC (a licence agreement...), nil otherwise.
    var attentionCode: String?
    /// Steam's name for the step, such as ShowEula.
    var attentionDetail: String?
    /// What the PC waits for, in the language of the request: shown with Show Stream, to answer from the stream.
    var attention: String?

    var key: SunlightGameKey {
        SunlightGameKey(provider: provider, id: gameId)
    }

    /// The launch waits for an answer on the PC: the text to show, nil when it doesn't.
    var attentionText: String? {
        guard attentionCode?.isEmpty == false else { return nil }
        let text = attention?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let text, !text.isEmpty {
            return text
        }
        return String(localized: "Steam is waiting for an answer on the PC.")
    }

    /// Starting, running, stopping or orphaned, and not ended (`game.stopped` says `ended`; older servers keep the
    /// last live state there, with `ended_at`).
    var isActive: Bool {
        endedAt?.date == nil && state != "stopped" && state != "ended"
    }
}

/// How Sunlight saw (or didn't see) a game on screen (`detection` of sessions and `game.ready`, feature
/// `game_ready_probes`): `{"match", "elapsed_ms", "error", "probes": [{"type", "matched", "checks", "state",
/// "score", "best_score", "threshold", "error"}]}`. Read leniently: a field that doesn't read is left out, and
/// an unreadable detection is read as empty rather than losing its session or event.
struct SunlightReadyDetection: Decodable, Hashable {
    /// What one probe saw.
    struct Probe: Decodable, Hashable {
        /// fullscreen, window, image, log, command...
        var type: String?
        var matched = false
        /// How many times it looked.
        var checks: Int?
        /// The last state of the game's windows (fullscreen and window probes): none, shown or fullscreen.
        var state: String?
        /// The last and best image similarity (image probes), against `threshold`.
        var score: Double?
        var bestScore: Double?
        var threshold: Double?
        /// The last problem: no display, file missing, command not found...
        var error: String?

        init(type: String?, matched: Bool = false, checks: Int? = nil, state: String? = nil, score: Double? = nil,
             bestScore: Double? = nil, threshold: Double? = nil, error: String? = nil) {
            self.type = type
            self.matched = matched
            self.checks = checks
            self.state = state
            self.score = score
            self.bestScore = bestScore
            self.threshold = threshold
            self.error = error
        }

        private enum CodingKeys: String, CodingKey {
            case type, matched, checks, state, score, bestScore, threshold, error
        }

        init(from decoder: Decoder) throws {
            guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { return }
            type = try? container.decodeIfPresent(String.self, forKey: .type)
            matched = (try? container.decodeIfPresent(Bool.self, forKey: .matched)) ?? false
            checks = try? container.decodeIfPresent(Int.self, forKey: .checks)
            state = try? container.decodeIfPresent(String.self, forKey: .state)
            score = try? container.decodeIfPresent(Double.self, forKey: .score)
            bestScore = try? container.decodeIfPresent(Double.self, forKey: .bestScore)
            threshold = try? container.decodeIfPresent(Double.self, forKey: .threshold)
            error = (try? container.decodeIfPresent(String.self, forKey: .error)).flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    /// any, all or immediate.
    var match: String?
    var elapsedMs: Int?
    /// A problem common to the probes (no display to inspect).
    var error: String?
    /// The configured probes, in order.
    var probes: [Probe] = []

    init(match: String? = nil, elapsedMs: Int? = nil, error: String? = nil, probes: [Probe] = []) {
        self.match = match
        self.elapsedMs = elapsedMs
        self.error = error
        self.probes = probes
    }

    private enum CodingKeys: String, CodingKey {
        case match, elapsedMs, error, probes
    }

    /// One element of `probes` that doesn't read is skipped, not the whole list.
    private struct LossyProbe: Decodable {
        var probe: Probe?
        init(from decoder: Decoder) throws {
            probe = try? Probe(from: decoder)
        }
    }

    init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        match = try? container.decodeIfPresent(String.self, forKey: .match)
        elapsedMs = try? container.decodeIfPresent(Int.self, forKey: .elapsedMs)
        error = (try? container.decodeIfPresent(String.self, forKey: .error)).flatMap { $0.isEmpty ? nil : $0 }
        probes = ((try? container.decodeIfPresent([LossyProbe].self, forKey: .probes)) ?? nil)?.compactMap(\.probe) ?? []
    }

    /// The probe that saw the game: the matched one of the ready reason's type, else any matched one.
    func matchedProbe(reason: String?) -> Probe? {
        probes.first { $0.matched && $0.type != nil && $0.type == reason } ?? probes.first { $0.matched }
    }
}

/// A game queued for the generic Sunshine app.
struct SunlightPendingLaunch: Decodable, Hashable {
    let provider: String
    let gameId: String
    var name: String?
    var expiresAt: SunlightDate?

    var key: SunlightGameKey {
        SunlightGameKey(provider: provider, id: gameId)
    }
}

struct SunlightSessionList: Decodable {
    var sessions: [SunlightSession]?
    var pending: SunlightPendingLaunch?
}

/// `POST /v1/games/{provider}/{id}/launch`.
struct SunlightLaunchResponse: Decodable {
    var pending: SunlightPendingLaunch?
    /// The Sunshine app to stream, "Sunlight" by default.
    var sunshineApp: String?
    /// Other games running (feature `launch_options`).
    var running: [SunlightSession]?
}

struct SunlightLaunchOptions: Encodable {
    var timeoutSeconds: Int?
}

/// `{provider, id, name, favorite, hidden}` of the marks endpoints.
struct SunlightMarks: Decodable, Hashable {
    let provider: String
    let id: String
    var name: String?
    var favorite: Bool?
    var hidden: Bool?
}

// MARK: - Server

/// `GET /v1/info`, without authentication.
struct SunlightInfo: Decodable, Equatable {
    var name: String?
    var id: String
    var version: String?
    var apiVersion: Int?
    var providers: [String]?
    /// Additions this server has: cancel, unpair, release_date_iso, activity, libraries, launch_options, marks...
    var features: [String]?
    /// Lowercase hex SHA-256 of the certificate.
    var fingerprint: String?
    /// Sunshine's unique id, to match the companion with a paired host.
    var sunshineId: String?
    /// Whether the token sent is valid.
    var paired: Bool?
    /// "sunshine" when Sunlight serves Sunshine's certificate, else "sunlight".
    var tlsSource: String?

    func has(_ feature: String) -> Bool {
        features?.contains(feature) ?? false
    }
}

struct SunlightProvider: Decodable, Hashable {
    var id: String
    var name: String?
    /// launch, stop, install, metadata, artwork, edit, cancel, pause, update, install_library...
    var capabilities: [String: Bool]?

    func can(_ capability: String) -> Bool {
        // The snake case key strategy also converts dictionary keys: "install_library" arrives as "installLibrary".
        let wanted = Self.normalized(capability)
        return capabilities?.contains { Self.normalized($0.key) == wanted && $0.value } ?? false
    }

    private static func normalized(_ key: String) -> String {
        key.replacingOccurrences(of: "_", with: "").lowercased()
    }
}

struct SunlightProviderList: Decodable {
    var providers: [SunlightProvider]?
}

/// A game library folder on the PC, with its disk space.
struct SunlightLibrary: Decodable, Hashable {
    var provider: String?
    var path: String
    var label: String?
    var totalBytes: Int64?
    var freeBytes: Int64?
    /// Space taken by its installed games (feature `libraries`).
    var usedBytes: Int64?
    var diskId: String?
    var games: Int?
    var error: String?
}

/// A disk holding libraries, counted once (feature `libraries`).
struct SunlightDisk: Decodable, Hashable {
    var id: String?
    var totalBytes: Int64?
    var freeBytes: Int64?
    var usedBytes: Int64?
    var libraries: [String]?
}

/// `GET /v1/libraries`.
struct SunlightLibraries: Decodable, Hashable {
    var libraries: [SunlightLibrary]?
    var disks: [SunlightDisk]?
    var totalBytes: Int64?
    var freeBytes: Int64?
    var usedBytes: Int64?
}

/// `GET /v1/system`.
struct SunlightSystem: Decodable {
    var name: String?
    var version: String?
    var platform: String?
    var libraries: [SunlightLibrary]?
}

// MARK: - Pairing

struct SunlightPairRequest: Encodable {
    let name: String
    let pin: String
}

/// `POST /v1/pair` (202).
struct SunlightPairStart: Decodable, Equatable {
    var pairId: String
    var expiresAt: SunlightDate?
    var fingerprint: String?
}

/// `GET /v1/pair/{id}`: pending, or approved with the token, returned once.
struct SunlightPairStatus: Decodable, Equatable {
    var status: String
    var token: String?
    var clientId: String?
    var serverId: String?
    var fingerprint: String?
}

// MARK: - Prompts

/// A choice of a prompt (feature `prompts`).
struct SunlightPromptOption: Decodable, Hashable, Identifiable {
    let id: String
    var label: String
    var detail: String?
    var recommended: Bool?
    var disabled: Bool?
    var disabledReason: String?

    var isRecommended: Bool { recommended == true }
    var isDisabled: Bool { disabled == true }
}

/// A question a provider asks during an operation, such as where to install a game (feature `prompts`).
/// The first device to answer wins; an unanswered prompt expires, which aborts its operation.
struct SunlightPrompt: Decodable, Hashable, Identifiable {
    enum Kind: String {
        case choice
        /// Options "ok" and "cancel".
        case confirm
        case unknown
    }

    let id: String
    var provider: String
    var gameId: String?
    var gameName: String?
    var kind: String?
    var title: String
    var message: String?
    var options: [SunlightPromptOption]
    var createdAt: SunlightDate?
    var expiresAt: SunlightDate?
    /// open, answered, cancelled or expired.
    var state: String?
    var answer: String?

    var promptKind: Kind {
        Kind(rawValue: kind ?? "") ?? .unknown
    }

    var isOpen: Bool {
        (state ?? "open") == "open"
    }

    /// The game the prompt is about, if any.
    var gameKey: SunlightGameKey? {
        gameId.flatMap { $0.isEmpty ? nil : SunlightGameKey(provider: provider, id: $0) }
    }

    func option(_ id: String) -> SunlightPromptOption? {
        options.first { $0.id == id }
    }

    /// The option chosen until the user picks another: the recommended one, else the first that can be chosen.
    var defaultOption: SunlightPromptOption? {
        options.first { $0.isRecommended && !$0.isDisabled } ?? options.first { !$0.isDisabled }
    }
}

/// `GET /v1/prompts`: the open prompts.
struct SunlightPromptList: Decodable {
    var prompts: [SunlightPrompt]?
}

/// `prompt.closed`: answered (here or on another device), cancelled or expired.
struct SunlightPromptClosure: Decodable, Hashable {
    let id: String
    var state: String?
    var answer: String?
}

/// `POST /v1/prompts/{id}/answer`.
struct SunlightPromptAnswer: Encodable {
    var option: String
}

/// `{"error": {"code", "message"}}`.
struct SunlightErrorBody: Decodable {
    struct Detail: Decodable {
        var code: String?
        var message: String?
    }

    var error: Detail?
}

// MARK: - Events

/// An event of `GET /v1/events`: `{"id", "type", "time", "data"}`.
struct SunlightEvent {
    let type: String
    let id: UInt64?
    /// The whole JSON object, for decoding `data` as the type requires.
    let json: Data

    private struct Envelope: Decodable {
        var id: UInt64?
        var type: String?
    }

    private struct Payload<T: Decodable>: Decodable {
        var data: T
    }

    /// Reads the JSON of an SSE message. The `event:` field wins over the JSON `type`.
    init?(message: SSEMessage) {
        let json = Data(message.data.utf8)
        guard let envelope = try? SunlightJSON.decoder().decode(Envelope.self, from: json) else {
            return nil
        }
        let type = message.event != "message" ? message.event : (envelope.type ?? message.event)
        self.init(type: type, id: envelope.id, json: json)
    }

    init(type: String, id: UInt64?, json: Data) {
        self.type = type
        self.id = id
        self.json = json
    }

    func data<T: Decodable>(_ type: T.Type) -> T? {
        try? SunlightJSON.decoder().decode(Payload<T>.self, from: json).data
    }

    enum Kind {
        /// `prompts`: the open prompts, nil from servers without the feature.
        case snapshot(downloads: [SunlightDownload], sessions: [SunlightSession], prompts: [SunlightPrompt]?)
        /// install.requested, download.progress and install.attention (with `attention`).
        case download(SunlightDownload, attention: Bool)
        case downloadState(SunlightGameRef, from: String?, to: String?)
        case installFinished(SunlightGameRef)
        case installExpired(SunlightGameRef)
        case installCancelled(SunlightGameRef)
        case uninstallRequested(SunlightGameRef)
        case uninstallFinished(SunlightGameRef)
        case libraryChanged(SunlightGameRef?)
        case artworkUpdated(SunlightGameRef, SunlightArtwork?)
        case metadataUpdated(SunlightGameRef)
        case launchRequested(SunlightPendingLaunch)
        case launchCancelled(SunlightPendingLaunch?)
        case sessionChanged(String, SunlightSession)
        /// `game.ready` (`game_ready`): the game is on screen; `reason` is fullscreen, window, timeout or immediate.
        case gameReady(SunlightSession, reason: String)
        /// A client marked or unmarked a favorite, or hid or showed a game.
        case marksUpdated(SunlightMarks)
        /// A session was added to the game's play history; `activity` is its new summary.
        case activityUpdated(SunlightGameRef, SunlightActivity?)
        case pairingRequested
        /// A provider asks a question (`prompts`).
        case promptCreated(SunlightPrompt)
        /// A prompt was answered, cancelled or expired, on this device or another.
        case promptClosed(SunlightPromptClosure)
        /// Sunshine's health changed (`sunshine_restart`).
        case sunshineStatus(SunshineStatus)
        /// Sunlight's restart of Sunshine ended.
        case sunshineRestarted(SunshineRestarted)
        /// An event this version doesn't know, with its game when it has one.
        case other(SunlightGameRef?)
    }

    private struct StateChange: Decodable {
        let provider: String
        let id: String
        var name: String?
        var from: String?
        var to: String?
        var dependency: Bool?
        var dependencyOf: String?
    }

    private struct ArtworkChange: Decodable {
        let provider: String
        let id: String
        var name: String?
        var artwork: SunlightArtwork?
    }

    private struct ActivityChange: Decodable {
        let provider: String
        let id: String
        var name: String?
        var activity: SunlightActivity?
    }

    /// `prompt.created` sends `{"prompt": {...}}`.
    private struct PromptCreated: Decodable {
        var prompt: SunlightPrompt
    }

    /// `game.ready` sends the session, as `game.started` does, plus `reason`.
    private struct ReadyChange: Decodable {
        var reason: String?
        var detection: SunlightReadyDetection?
    }

    private struct Snapshot: Decodable {
        var downloads: [SunlightDownload]?
        var sessions: [SunlightSession]?
        var prompts: [SunlightPrompt]?
    }

    var kind: Kind {
        switch type {
        case "snapshot":
            let snapshot = data(Snapshot.self)
            return .snapshot(downloads: snapshot?.downloads ?? [], sessions: snapshot?.sessions ?? [], prompts: snapshot?.prompts)
        case "install.requested", "download.progress", "install.attention":
            guard let download = data(SunlightDownload.self) else { return .other(nil) }
            return .download(download, attention: type == "install.attention")
        case "download.state":
            guard let change = data(StateChange.self) else { return .other(nil) }
            let ref = SunlightGameRef(provider: change.provider, id: change.id, name: change.name, dependency: change.dependency,
                                      dependencyOf: change.dependencyOf)
            return .downloadState(ref, from: change.from, to: change.to)
        case "install.finished":
            return data(SunlightGameRef.self).map(Kind.installFinished) ?? .other(nil)
        case "install.expired":
            return data(SunlightGameRef.self).map(Kind.installExpired) ?? .other(nil)
        case "install.cancelled":
            return data(SunlightGameRef.self).map(Kind.installCancelled) ?? .other(nil)
        case "uninstall.requested":
            return data(SunlightGameRef.self).map(Kind.uninstallRequested) ?? .other(nil)
        case "uninstall.finished":
            return data(SunlightGameRef.self).map(Kind.uninstallFinished) ?? .other(nil)
        case "library.changed":
            return .libraryChanged(data(SunlightGameRef.self))
        case "artwork.updated":
            guard let change = data(ArtworkChange.self) else { return .other(nil) }
            return .artworkUpdated(SunlightGameRef(provider: change.provider, id: change.id, name: change.name), change.artwork)
        case "metadata.updated":
            return data(SunlightGameRef.self).map(Kind.metadataUpdated) ?? .other(nil)
        case "game.launch_requested":
            return data(SunlightPendingLaunch.self).map(Kind.launchRequested) ?? .other(nil)
        case "game.launch_cancelled":
            return .launchCancelled(data(SunlightPendingLaunch.self))
        case "game.starting", "game.started", "game.stopping", "game.stopped", "game.attention":
            guard let session = data(SunlightSession.self) else { return .other(nil) }
            return .sessionChanged(type, session)
        case "game.ready":
            guard var session = data(SunlightSession.self) else { return .other(nil) }
            let change = data(ReadyChange.self)
            let reason = change?.reason ?? session.readyReason ?? "ready"
            session.ready = true
            session.readyReason = session.readyReason ?? reason
            session.detection = session.detection ?? change?.detection
            return .gameReady(session, reason: reason)
        case "marks.updated":
            return data(SunlightMarks.self).map(Kind.marksUpdated) ?? .other(nil)
        case "activity.updated":
            guard let change = data(ActivityChange.self) else { return .other(nil) }
            return .activityUpdated(SunlightGameRef(provider: change.provider, id: change.id, name: change.name), change.activity)
        case "pairing.requested":
            return .pairingRequested
        case "prompt.created":
            // The prompt itself is also accepted, in case a server sends it bare.
            guard let prompt = data(PromptCreated.self)?.prompt ?? data(SunlightPrompt.self) else { return .other(nil) }
            return .promptCreated(prompt)
        case "prompt.closed":
            return data(SunlightPromptClosure.self).map(Kind.promptClosed) ?? .other(nil)
        case "sunshine.status":
            return data(SunshineStatus.self).map(Kind.sunshineStatus) ?? .other(nil)
        case "sunshine.restarted":
            return data(SunshineRestarted.self).map(Kind.sunshineRestarted) ?? .other(nil)
        default:
            return .other(data(SunlightGameRef.self))
        }
    }
}
