//
//  SunlightStore.swift
//  Moonlight for macOS
//
//  What the Mac remembers about the Sunlight companion of each host: the server id, its last address,
//  the pinned certificate fingerprint (in the user defaults), and the token (in the Keychain).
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

    var isPaired: Bool {
        serverID != nil && fingerprint != nil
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
        guard let record = record(forHost: hostID), record.isPaired, let serverID = record.serverID else {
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

    /// Saves a successful pairing. The token is written in the background.
    func savePairing(hostID: String, serverID: String, name: String?, endpoint: SunlightEndpoint, fingerprint: String, token: String, isManual: Bool) {
        writeToken(token, for: serverID)
        save(SunlightRecord(serverID: serverID, name: name, endpoint: endpoint, fingerprint: fingerprint.lowercased(), isManual: isManual), forHost: hostID)
    }

    /// Forgets the token (in the background) and the pinned certificate; keeps an address typed by hand.
    func forgetPairing(hostID: String) {
        guard let record = record(forHost: hostID) else { return }
        if let serverID = record.serverID {
            writeToken(nil, for: serverID)
        }
        if record.isManual, let endpoint = record.endpoint {
            save(SunlightRecord(endpoint: endpoint, isManual: true), forHost: hostID)
        } else {
            save(nil, forHost: hostID)
        }
    }

    /// Remembers the address of a paired companion found at a new place.
    func updateEndpoint(_ endpoint: SunlightEndpoint, forHost hostID: String) {
        guard var record = record(forHost: hostID), record.endpoint != endpoint else { return }
        record.endpoint = endpoint
        save(record, forHost: hostID)
    }

    /// An address typed in Settings, or nil to use Bonjour again.
    func setManualEndpoint(_ endpoint: SunlightEndpoint?, forHost hostID: String) {
        var record = self.record(forHost: hostID) ?? SunlightRecord()
        record.endpoint = endpoint ?? (record.isPaired ? record.endpoint : nil)
        record.isManual = endpoint != nil
        save(record.isPaired || record.isManual ? record : nil, forHost: hostID)
    }
}
