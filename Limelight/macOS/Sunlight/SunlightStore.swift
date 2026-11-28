//
//  SunlightStore.swift
//  Moonlight for macOS
//
//  What the Mac remembers about the Sunlight companion of each host: the server id, its last address,
//  the pinned certificate fingerprint and how the Mac authenticates (in the user defaults), and the token
//  of a PIN pairing (in the Keychain).
//

import Foundation
import Security

/// A companion paired with a host, or only its address typed by hand.
struct SunlightRecord: Codable, Equatable {
    var serverID: String?
    var name: String?
    var endpoint: SunlightEndpoint?
    /// Lowercase hex SHA-256 of the certificate, pinned at pairing.
    var fingerprint: String?
    /// The address was typed in Settings, rather than found with Bonjour.
    var isManual = false
    /// How the Mac authenticates; nil for records saved before Sunshine's pairing, all paired by PIN.
    var auth: SunlightAuthMode?
    /// Whether a token from a PIN pairing is in the Keychain; nil for records saved before Sunshine's pairing.
    var hasToken: Bool?
    /// The user chose Forget for the Sunshine pairing: the Mac doesn't use it until asked to again.
    var ignoresSunshinePairing: Bool?

    var isPaired: Bool {
        serverID != nil && fingerprint != nil
    }

    var authMode: SunlightAuthMode {
        auth ?? .token
    }

    var tokenSaved: Bool {
        hasToken ?? (authMode == .token)
    }

    /// Whether anything is worth keeping for a companion that isn't paired.
    fileprivate var isWorthKeeping: Bool {
        isPaired || isManual || ignoresSunshinePairing == true
    }
}

/// The bearer tokens, by Sunlight server id.
protocol SunlightTokenStore {
    func token(for serverID: String) -> String?
    func setToken(_ token: String?, for serverID: String)
}

/// Generic passwords in the login Keychain.
struct SunlightKeychain: SunlightTokenStore {
    private static let service = "com.moonshine.Sunlight"

    func token(for serverID: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: serverID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty else {
            return nil
        }
        return token
    }

    func setToken(_ token: String?, for serverID: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: serverID,
        ]
        SecItemDelete(query as CFDictionary)
        guard let token, !token.isEmpty else { return }
        var attributes = query
        attributes[kSecValueData as String] = Data(token.utf8)
        attributes[kSecAttrLabel as String] = "Sunlight (Moonshine)"
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }
}

/// Tokens in memory, for tests.
final class SunlightMemoryTokens: SunlightTokenStore {
    private var tokens: [String: String] = [:]

    init() {}

    func token(for serverID: String) -> String? {
        tokens[serverID]
    }

    func setToken(_ token: String?, for serverID: String) {
        tokens[serverID] = token
    }
}

/// The companions by host uuid (Sunshine's unique id). Sendable: the user defaults are thread-safe, and the
/// tokens and their cache are only used on `keychainQueue`.
final class SunlightStore: @unchecked Sendable {
    static let shared = SunlightStore()

    private static let key = "sunlightCompanions"
    private let defaults: UserDefaults
    private let tokens: SunlightTokenStore
    /// The Keychain can wait on a prompt for as long as the user takes, as when the item's access list doesn't
    /// name this build of the app: it's only used on this queue, never on the main thread. Being serial, the
    /// queue keeps reads after the writes before them.
    private let keychainQueue = DispatchQueue(label: "com.moonshine.Sunlight.keychain", qos: .userInitiated)
    /// Tokens read or saved, by server id, so a reconnection doesn't read the Keychain again. Only used on
    /// `keychainQueue`.
    private var cachedTokens: [String: String] = [:]

    init(defaults: UserDefaults = .standard, tokens: SunlightTokenStore = SunlightKeychain()) {
        self.defaults = defaults
        self.tokens = tokens
    }

    func record(forHost hostID: String) -> SunlightRecord? {
        guard let data = defaults.dictionary(forKey: Self.key)?[hostID] as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(SunlightRecord.self, from: data)
    }

    func save(_ record: SunlightRecord?, forHost hostID: String) {
        var all = defaults.dictionary(forKey: Self.key) ?? [:]
        if let record, let data = try? JSONEncoder().encode(record) {
            all[hostID] = data
        } else {
            all.removeValue(forKey: hostID)
        }
        defaults.set(all, forKey: Self.key)
    }

    /// The token of a paired companion, read off the calling thread.
    func loadToken(forHost hostID: String) async -> String? {
        guard let record = record(forHost: hostID), record.isPaired, record.tokenSaved, let serverID = record.serverID else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            keychainQueue.async { [self] in
                if let token = cachedTokens[serverID] {
                    continuation.resume(returning: token)
                    return
                }
                let token = tokens.token(for: serverID)
                cachedTokens[serverID] = token
                continuation.resume(returning: token)
            }
        }
    }

    /// Waits for the Keychain reads and writes started before.
    func waitForKeychain() async {
        await withCheckedContinuation { continuation in
            keychainQueue.async { continuation.resume() }
        }
    }

    private func writeToken(_ token: String?, for serverID: String) {
        keychainQueue.async { [self] in
            cachedTokens[serverID] = token
            tokens.setToken(token, for: serverID)
        }
    }

    /// Saves a successful PIN pairing. The token is written in the background.
    func savePairing(hostID: String, serverID: String, name: String?, endpoint: SunlightEndpoint, fingerprint: String, token: String, isManual: Bool) {
        writeToken(token, for: serverID)
        var record = SunlightRecord(serverID: serverID, name: name, endpoint: endpoint, fingerprint: fingerprint.lowercased(), isManual: isManual)
        record.auth = .token
        record.hasToken = true
        record.ignoresSunshinePairing = self.record(forHost: hostID)?.ignoresSunshinePairing
        save(record, forHost: hostID)
    }

    /// Saves a companion reached through Sunshine's pairing: pinned to Sunshine's certificate, with no token.
    /// A token from an earlier PIN pairing with the same server stays, as the fallback.
    func saveSunshinePairing(hostID: String, serverID: String, name: String?, endpoint: SunlightEndpoint, fingerprint: String) {
        let previous = record(forHost: hostID)
        let isManual = previous?.isManual == true
        var record = SunlightRecord(serverID: serverID, name: name, endpoint: isManual ? previous?.endpoint ?? endpoint : endpoint,
                                    fingerprint: SunlightSunshinePairing.normalize(fingerprint) ?? fingerprint.lowercased(), isManual: isManual)
        record.auth = .sunshine
        let keepsToken = previous?.isPaired == true && previous?.serverID == serverID && previous?.tokenSaved == true
        if previous?.isPaired == true, !keepsToken, let oldServer = previous?.serverID, previous?.tokenSaved == true {
            writeToken(nil, for: oldServer)
        }
        record.hasToken = keepsToken
        save(record, forHost: hostID)
    }

    /// Forgets the token (in the background) and the pinned certificate; keeps an address typed by hand.
    /// `ignoringSunshine`: the Mac stops using Sunshine's pairing with this companion until asked again.
    func forgetPairing(hostID: String, ignoringSunshine: Bool = false) {
        guard let previous = record(forHost: hostID) else {
            if ignoringSunshine {
                var record = SunlightRecord()
                record.ignoresSunshinePairing = true
                save(record, forHost: hostID)
            }
            return
        }
        if let serverID = previous.serverID, previous.tokenSaved {
            writeToken(nil, for: serverID)
        }
        var record = SunlightRecord()
        if previous.isManual, let endpoint = previous.endpoint {
            record.endpoint = endpoint
            record.isManual = true
        }
        if ignoringSunshine || previous.ignoresSunshinePairing == true {
            record.ignoresSunshinePairing = true
        }
        save(record.isWorthKeeping ? record : nil, forHost: hostID)
    }

    /// Uses Sunshine's pairing again after a Forget.
    func useSunshinePairing(forHost hostID: String) {
        guard var record = record(forHost: hostID), record.ignoresSunshinePairing == true else { return }
        record.ignoresSunshinePairing = nil
        save(record.isWorthKeeping ? record : nil, forHost: hostID)
    }

    /// Remembers the address of a paired companion found at a new place.
    func updateEndpoint(_ endpoint: SunlightEndpoint, forHost hostID: String) {
        guard var record = record(forHost: hostID), record.endpoint != endpoint else { return }
        record.endpoint = endpoint
        save(record, forHost: hostID)
    }

    /// Pins another certificate for a paired companion.
    func updateFingerprint(_ fingerprint: String, forHost hostID: String) {
        guard var record = record(forHost: hostID), record.isPaired else { return }
        record.fingerprint = SunlightSunshinePairing.normalize(fingerprint) ?? fingerprint.lowercased()
        save(record, forHost: hostID)
    }

    /// An address typed in Settings, or nil to use Bonjour again.
    func setManualEndpoint(_ endpoint: SunlightEndpoint?, forHost hostID: String) {
        var record = self.record(forHost: hostID) ?? SunlightRecord()
        record.endpoint = endpoint ?? (record.isPaired ? record.endpoint : nil)
        record.isManual = endpoint != nil
        save(record.isWorthKeeping ? record : nil, forHost: hostID)
    }
}
