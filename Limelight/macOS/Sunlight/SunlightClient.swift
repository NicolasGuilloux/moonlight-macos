//
//  SunlightClient.swift
//  Moonlight for macOS
//
//  HTTPS client of the Sunlight API. The server's certificate is self-signed: it's pinned by the
//  SHA-256 fingerprint of its DER, learned from Bonjour or the first contact and saved at pairing.
//  Every call but /v1/info and the pairing ones sends the bearer token, or, through Sunshine's pairing,
//  the connection answers with Moonlight's client certificate. Foundation only.
//

import CryptoKit
import Foundation
import Security

/// Where a Sunlight server listens: a host name or IP address, and a port (47900 by default).
struct SunlightEndpoint: Hashable, Codable, CustomStringConvertible {
    static let defaultPort = 47900

    let host: String
    let port: Int

    init(host: String, port: Int = SunlightEndpoint.defaultPort) {
        self.host = host
        self.port = port
    }

    /// Reads "192.168.1.10", "pc.local:47900", "[fe80::1%en0]:47900" or a bare IPv6 address.
    init?(parsing text: String) {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = value.range(of: "://") {
            value = String(value[scheme.upperBound...])
        }
        if let slash = value.firstIndex(of: "/") {
            value = String(value[..<slash])
        }
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("["), let close = value.firstIndex(of: "]") {
            let host = String(value[value.index(after: value.startIndex)..<close])
            let rest = value[value.index(after: close)...]
            var port = Self.defaultPort
            if rest.hasPrefix(":") {
                guard let parsed = Int(rest.dropFirst()), (1...65535).contains(parsed) else { return nil }
                port = parsed
            } else if !rest.isEmpty {
                return nil
            }
            guard !host.isEmpty else { return nil }
            self.init(host: host, port: port)
            return
        }
        let colons = value.filter { $0 == ":" }.count
        if colons == 1, let colon = value.firstIndex(of: ":") {
            let host = String(value[..<colon])
            guard !host.isEmpty, let port = Int(value[value.index(after: colon)...]), (1...65535).contains(port) else {
                return nil
            }
            self.init(host: host, port: port)
        } else {
            // A host name, an IPv4 address, or an IPv6 address without brackets (and so without a port).
            guard !value.contains(" ") else { return nil }
            self.init(host: value)
        }
    }

    /// "https://192.168.1.10:47900", with IPv6 addresses in brackets.
    var baseURL: URL? {
        var host = self.host
        if host.contains(":") {
            host = "[\(host.replacingOccurrences(of: "%", with: "%25"))]"
        }
        return URL(string: "https://\(host):\(port)")
    }

    var description: String {
        let host = self.host.contains(":") ? "[\(self.host)]" : self.host
        return port == Self.defaultPort ? host : "\(host):\(port)"
    }
}

enum SunlightError: Error, Equatable, LocalizedError {
    /// The token is missing, wrong or revoked: the Mac must pair again.
    case unauthorized
    /// The server presented another certificate than the pinned one.
    case certificateMismatch
    case api(status: Int, code: String, message: String)
    case transport(String)
    case decoding(String)
    case invalidAddress

    var errorDescription: String? {
        switch self {
        case .unauthorized:
            return String(localized: "Sunlight doesn't recognize this Mac any more. Pair again.")
        case .certificateMismatch:
            return String(localized: "The PC's certificate changed. For safety, Sunlight must be paired again.")
        case .api(_, _, let message):
            return message
        case .transport(let message):
            return message
        case .decoding:
            return String(localized: "Sunlight sent an answer this version can't read.")
        case .invalidAddress:
            return String(localized: "This address isn't valid.")
        }
    }

    /// The error code of the API, such as "not_installed".
    var code: String? {
        if case .api(_, let code, _) = self {
            return code
        }
        return nil
    }

    var status: Int? {
        if case .api(let status, _, _) = self {
            return status
        }
        return nil
    }
}

/// Accepts the server's certificate when its fingerprint is the pinned one. Without a pin (first contact
/// before pairing), any certificate is accepted and its fingerprint recorded, so it can be pinned.
/// With a client identity (Sunshine's pairing), answers the server's request for a client certificate.
final class SunlightTrust: NSObject, URLSessionDataDelegate {
    let pinnedFingerprint: String?
    let clientIdentity: SunlightClientIdentity?
    private let lock = NSLock()
    private var seen: String?

    init(pinnedFingerprint: String?, clientIdentity: SunlightClientIdentity? = nil) {
        self.pinnedFingerprint = pinnedFingerprint?.lowercased()
        self.clientIdentity = clientIdentity
    }

    /// The fingerprint of the certificate the server last presented.
    var presentedFingerprint: String? {
        lock.lock()
        defer { lock.unlock() }
        return seen
    }

    static func fingerprint(of certificate: SecCertificate) -> String {
        let der = SecCertificateCopyData(certificate) as Data
        return SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        handle(challenge, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        handle(challenge, completionHandler: completionHandler)
    }

    func handle(_ challenge: URLAuthenticationChallenge,
                completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodClientCertificate {
            // Without an identity, the request goes on without a certificate, to the bearer token.
            if let clientIdentity {
                completionHandler(.useCredential, clientIdentity.credential)
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
            return
        }
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        guard let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let fingerprint = Self.fingerprint(of: leaf)
        lock.lock()
        seen = fingerprint
        lock.unlock()
        if pinnedFingerprint == nil || pinnedFingerprint == fingerprint {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

/// Calls the API of one Sunlight server.
final class SunlightClient {
    let endpoint: SunlightEndpoint
    let baseURL: URL
    let token: String?
    let trust: SunlightTrust
    /// The language of game descriptions, such as "fr".
    var language: String?

    private let session: URLSession
    private let eventSession: URLSession

    /// `identity`: Moonlight's client certificate, for a server reached through Sunshine's pairing; then
    /// `token` is nil. `timeout`: of each request (a probe uses a short one). `protocolClasses`: a fake server,
    /// for tests.
    init(endpoint: SunlightEndpoint, fingerprint: String?, token: String?, identity: SunlightClientIdentity? = nil,
         timeout: TimeInterval = 15, protocolClasses: [AnyClass]? = nil) throws {
        guard let baseURL = endpoint.baseURL else {
            throw SunlightError.invalidAddress
        }
        self.endpoint = endpoint
        self.baseURL = baseURL
        self.token = token
        trust = SunlightTrust(pinnedFingerprint: fingerprint, clientIdentity: identity)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        if let protocolClasses {
            configuration.protocolClasses = protocolClasses
        }
        session = URLSession(configuration: configuration, delegate: trust, delegateQueue: nil)

        let streaming = URLSessionConfiguration.ephemeral
        if let protocolClasses {
            streaming.protocolClasses = protocolClasses
        }
        // The server sends a comment every 15 s; a minute of silence means the connection is gone.
        streaming.timeoutIntervalForRequest = 60
        streaming.timeoutIntervalForResource = .greatestFiniteMagnitude
        eventSession = URLSession(configuration: streaming, delegate: trust, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
        eventSession.invalidateAndCancel()
    }

    // MARK: Public endpoints

    func info() async throws -> SunlightInfo {
        try await send("GET", "/v1/info")
    }

    /// The device the server takes this Mac for, and how it authenticated it (feature `sunshine_pairing`).
    func me() async throws -> SunlightMe {
        try await send("GET", "/v1/me")
    }

    /// Whether this client answers with Moonlight's client certificate instead of a token.
    var usesClientIdentity: Bool {
        trust.clientIdentity != nil
    }

    func startPairing(name: String, pin: String) async throws -> SunlightPairStart {
        try await send("POST", "/v1/pair", body: SunlightPairRequest(name: name, pin: pin))
    }

    func pairingStatus(_ pairID: String) async throws -> SunlightPairStatus {
        try await send("GET", "/v1/pair/\(Self.escape(pairID))")
    }

    /// Withdraws a pending pairing request, so its PIN leaves the PC's list (feature `pair_cancel`).
    func cancelPairing(_ pairID: String) async throws {
        let _: Empty = try await send("DELETE", "/v1/pair/\(Self.escape(pairID))")
    }

    /// Revokes this device's token on the server (newer servers; older ones answer 404 or 405).
    func unpair() async throws {
        let _: Empty = try await send("DELETE", "/v1/pair")
    }

    // MARK: Library

    func providers() async throws -> [SunlightProvider] {
        let list: SunlightProviderList = try await send("GET", "/v1/providers")
        return list.providers ?? []
    }

    func games(refresh: Bool = false) async throws -> [SunlightGame] {
        let query = refresh ? [URLQueryItem(name: "refresh", value: "true")] : []
        let list: SunlightGameList = try await send("GET", "/v1/games", query: query)
        return list.games
    }

    /// The desktop and Steam Big Picture, which /v1/games leaves out (`shortcuts`).
    func shortcuts() async throws -> [SunlightGame] {
        let list: SunlightShortcutList = try await send("GET", "/v1/shortcuts")
        return list.shortcuts ?? []
    }

    func game(_ key: SunlightGameKey, details: Bool = true) async throws -> SunlightGame {
        var query: [URLQueryItem] = []
        if !details {
            query.append(URLQueryItem(name: "details", value: "false"))
        } else if let language {
            query.append(URLQueryItem(name: "lang", value: language))
        }
        return try await send("GET", Self.gamePath(key), query: query)
    }

    func downloads() async throws -> [SunlightDownload] {
        let list: SunlightDownloadList = try await send("GET", "/v1/downloads")
        return list.downloads ?? []
    }

    func sessions() async throws -> SunlightSessionList {
        try await send("GET", "/v1/sessions")
    }

    func system() async throws -> SunlightSystem {
        try await send("GET", "/v1/system")
    }

    /// Libraries and disks with their space (`libraries`).
    func libraries() async throws -> SunlightLibraries {
        try await send("GET", "/v1/libraries")
    }

    // MARK: Actions

    struct InstallOptions: Encodable {
        var library: String?
    }

    @discardableResult
    func install(_ key: SunlightGameKey, library: String? = nil) async throws -> SunlightDownload? {
        let body = library.map { InstallOptions(library: $0) }
        return try await sendAllowingEmpty("POST", Self.gamePath(key) + "/install", body: body)
    }

    /// The download as it is after the request (`uninstalling`, with a hint while it waits), when the server says.
    @discardableResult
    func uninstall(_ key: SunlightGameKey) async throws -> SunlightDownload? {
        try await sendAllowingEmpty("POST", Self.gamePath(key) + "/uninstall")
    }

    /// The download as it is after the cancel: `not_installed` when the request was dropped, `uninstalling`
    /// (with a hint while it waits) while the store client removes the partial download.
    @discardableResult
    func cancelInstall(_ key: SunlightGameKey) async throws -> SunlightDownload? {
        try await sendAllowingEmpty("POST", Self.gamePath(key) + "/cancel")
    }

    func pause(_ key: SunlightGameKey) async throws {
        let _: Empty = try await send("POST", Self.gamePath(key) + "/pause")
    }

    func resume(_ key: SunlightGameKey) async throws {
        let _: Empty = try await send("POST", Self.gamePath(key) + "/resume")
    }

    func update(_ key: SunlightGameKey) async throws {
        let _: Empty = try await send("POST", Self.gamePath(key) + "/update")
    }

    /// Queues the game for the generic Sunshine app; then stream that app. `timeout`: how long the request
    /// waits for the stream, on servers with `launch_options`.
    func launch(_ key: SunlightGameKey, timeout: Int? = nil) async throws -> SunlightLaunchResponse {
        try await send("POST", Self.gamePath(key) + "/launch", body: timeout.map { SunlightLaunchOptions(timeoutSeconds: $0) })
    }

    /// Drops the queued launch, so a later stream of Sunlight's app doesn't start it (`launch_options`).
    func cancelLaunch(_ key: SunlightGameKey) async throws {
        let _: Empty = try await send("DELETE", Self.gamePath(key) + "/launch")
    }

    /// Marks or unmarks a favorite, for every client of the PC (`marks`).
    func setFavorite(_ favorite: Bool, _ key: SunlightGameKey) async throws -> SunlightMarks {
        try await send(favorite ? "POST" : "DELETE", Self.gamePath(key) + "/favorite")
    }

    /// Hides or shows a game, for every client of the PC (`marks`).
    func setHidden(_ hidden: Bool, _ key: SunlightGameKey) async throws -> SunlightMarks {
        try await send(hidden ? "POST" : "DELETE", Self.gamePath(key) + "/hidden")
    }

    func stop(_ key: SunlightGameKey) async throws {
        let _: Empty = try await send("POST", Self.gamePath(key) + "/stop")
    }

    // MARK: Sunshine (`sunshine_restart`)

    /// Sunshine's health, and whether Sunlight can restart it now.
    func sunshineStatus() async throws -> SunshineStatus {
        try await send("GET", "/v1/sunshine")
    }

    /// Restarts Sunshine: 202 `{"state": "restarting"}`; 409 `sunshine_busy` or `sunshine_restarting`; 501.
    func restartSunshine() async throws -> SunshineStatus {
        try await send("POST", "/v1/sunshine/restart")
    }

    // MARK: Prompts

    /// The open prompts (`prompts`).
    func prompts() async throws -> [SunlightPrompt] {
        let list: SunlightPromptList = try await send("GET", "/v1/prompts")
        return list.prompts ?? []
    }

    func prompt(_ id: String) async throws -> SunlightPrompt {
        try await send("GET", "/v1/prompts/\(Self.escape(id))")
    }

    /// 400 `invalid_option` for an unknown or disabled option, 404 `prompt_not_found`, 409 `prompt_closed`
    /// when another device answered first or the prompt expired.
    @discardableResult
    func answerPrompt(_ id: String, option: String) async throws -> SunlightPrompt? {
        try await sendAllowingEmpty("POST", "/v1/prompts/\(Self.escape(id))/answer", body: SunlightPromptAnswer(option: option))
    }

    /// Aborts the operation that asked, such as an install request.
    func cancelPrompt(_ id: String) async throws {
        let _: Empty = try await send("POST", "/v1/prompts/\(Self.escape(id))/cancel")
    }

    // MARK: Images and events

    /// Resolves a URL the API gave: absolute, or relative to the server such as `/v1/games/custom/x/artwork/portrait`.
    func resolve(_ text: String) -> URL? {
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("/") {
            return URL(string: text, relativeTo: baseURL)?.absoluteURL
        }
        return URL(string: text)
    }

    /// Whether the URL is on this server, and so needs the token and the pinned certificate.
    func isOwnURL(_ url: URL) -> Bool {
        url.host == baseURL.host && (url.port ?? 443) == endpoint.port
    }

    /// Downloads an image from the server (with the token) or from a CDN.
    func data(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        if isOwnURL(url) {
            authorize(&request)
            let (data, response) = try await perform(request, on: session)
            try check(response, data: data)
            return data
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw SunlightError.api(status: http.statusCode, code: "http_\(http.statusCode)", message: HTTPURLResponse.localizedString(forStatusCode: http.statusCode))
        }
        return data
    }

    func openEvents(lastEventID: String?) async throws -> URLSession.AsyncBytes {
        guard let url = URL(string: "/v1/events", relativeTo: baseURL) else {
            throw SunlightError.invalidAddress
        }
        var request = URLRequest(url: url)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let lastEventID {
            request.setValue(lastEventID, forHTTPHeaderField: "Last-Event-ID")
        }
        authorize(&request)
        do {
            let (bytes, response) = try await eventSession.bytes(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                var data = Data()
                for try await byte in bytes.prefix(4096) {
                    data.append(byte)
                }
                try check(response, data: data)
            }
            return bytes
        } catch let error as SunlightError {
            throw error
        } catch {
            throw mapTransport(error)
        }
    }

    // MARK: Requests

    private struct Empty: Decodable {}

    private static func escape(_ component: String) -> String {
        component.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? component
    }

    static func gamePath(_ key: SunlightGameKey) -> String {
        "/v1/games/\(escape(key.provider))/\(escape(key.id))"
    }

    private func authorize(_ request: inout URLRequest) {
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let language {
            request.setValue(language, forHTTPHeaderField: "Accept-Language")
        }
    }

    private func makeRequest(_ method: String, _ path: String, query: [URLQueryItem], body: Data?) throws -> URLRequest {
        guard var components = URLComponents(url: baseURL.appendingPathComponent(""), resolvingAgainstBaseURL: false) else {
            throw SunlightError.invalidAddress
        }
        components.percentEncodedPath = path
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else {
            throw SunlightError.invalidAddress
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        authorize(&request)
        return request
    }

    private func send<T: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [], body: (any Encodable)? = nil) async throws -> T {
        let data = try await raw(method, path, query: query, body: body)
        if T.self == Empty.self, let empty = Empty() as? T {
            return empty
        }
        do {
            return try SunlightJSON.decoder().decode(T.self, from: data)
        } catch {
            throw SunlightError.decoding(String(describing: error))
        }
    }

    /// Like `send`, but an empty or unreadable body gives nil instead of an error.
    private func sendAllowingEmpty<T: Decodable>(_ method: String, _ path: String, body: (any Encodable)? = nil) async throws -> T? {
        let data = try await raw(method, path, query: [], body: body)
        return try? SunlightJSON.decoder().decode(T.self, from: data)
    }

    private func raw(_ method: String, _ path: String, query: [URLQueryItem], body: (any Encodable)?) async throws -> Data {
        let encoded = try body.map { try SunlightJSON.encoder().encode(AnyEncodable($0)) }
        let request = try makeRequest(method, path, query: query, body: encoded)
        let (data, response) = try await perform(request, on: session)
        try check(response, data: data)
        return data
    }

    private func perform(_ request: URLRequest, on session: URLSession) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw mapTransport(error)
        }
    }

    private func mapTransport(_ error: Error) -> SunlightError {
        if let pinned = trust.pinnedFingerprint, let presented = trust.presentedFingerprint, pinned != presented {
            return .certificateMismatch
        }
        return .transport(error.localizedDescription)
    }

    private func check(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw SunlightError.transport(String(localized: "No answer from Sunlight."))
        }
        if let error = Self.error(status: http.statusCode, body: data) {
            throw error
        }
    }

    /// The error of an answer, with the code of its `{"error": {"code", "message"}}` body; nil for a success.
    static func error(status: Int, body: Data) -> SunlightError? {
        guard !(200..<300).contains(status) else {
            return nil
        }
        if status == 401 {
            return .unauthorized
        }
        let detail = (try? SunlightJSON.decoder().decode(SunlightErrorBody.self, from: body))?.error
        return .api(status: status,
                    code: detail?.code ?? "http_\(status)",
                    message: detail?.message ?? HTTPURLResponse.localizedString(forStatusCode: status))
    }
}

/// Lets a request body be any Encodable value.
private struct AnyEncodable: Encodable {
    let value: any Encodable

    init(_ value: any Encodable) {
        self.value = value
    }

    func encode(to encoder: Encoder) throws {
        try value.encode(to: encoder)
    }
}
