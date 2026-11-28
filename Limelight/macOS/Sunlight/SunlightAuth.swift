//
//  SunlightAuth.swift
//  Moonlight for macOS
//
//  Reusing Sunshine's pairing (feature `sunshine_pairing`): Sunlight serves Sunshine's own certificate and
//  accepts the client certificates paired in Sunshine. A Mac paired with that Sunshine host answers the TLS
//  request with Moonlight's client identity and needs no PIN and no token. PIN pairing and bearer tokens stay
//  the fallback. Foundation and Security only.
//

import CryptoKit
import Foundation
import Security

/// How the Mac proves who it is to a companion.
enum SunlightAuthMode: String, Codable, Equatable {
    /// Moonlight's client certificate, paired in Sunshine.
    case sunshine
    /// The bearer token given at PIN pairing.
    case token
}

/// The client certificate Moonlight uses with Sunshine, as the answer to Sunlight's TLS request.
struct SunlightClientIdentity {
    let credential: URLCredential

    init(credential: URLCredential) {
        self.credential = credential
    }

    init(identity: SecIdentity) {
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity, &certificate)
        credential = URLCredential(identity: identity, certificates: certificate.map { [$0] }, persistence: .forSession)
    }

    /// Reads a PKCS #12 file, such as Moonlight's client.p12. From macOS 15 the identity stays in memory: it
    /// isn't added to the login Keychain, whose access list could ask the user. It may still wait, so this is
    /// never called on the main thread.
    static func importPKCS12(_ data: Data, password: String) -> SunlightClientIdentity? {
        var options: [String: Any] = [kSecImportExportPassphrase as String: password]
        if #available(macOS 15.0, *) {
            options[kSecImportToMemoryOnly as String] = true
        }
        var items: CFArray?
        guard SecPKCS12Import(data as CFData, options as CFDictionary, &items) == errSecSuccess,
              let first = (items as? [[String: Any]])?.first,
              let value = first[kSecImportItemIdentity as String],
              CFGetTypeID(value as CFTypeRef) == SecIdentityGetTypeID() else {
            return nil
        }
        return SunlightClientIdentity(identity: value as! SecIdentity)
    }
}

/// Gives Moonlight's client identity, loaded off the main thread.
protocol SunlightIdentityProviding: AnyObject {
    /// Nil when Moonlight has no identity, or it can't be read.
    func identity() async -> SunlightClientIdentity?
}

/// Who the server takes this Mac for: GET /v1/me.
struct SunlightMe: Decodable, Equatable {
    struct Device: Decodable, Equatable {
        var id: String
        var name: String?
    }

    var device: Device?
    /// "sunshine" or "token".
    var auth: String?

    var isSunshine: Bool {
        auth == SunlightAuthMode.sunshine.rawValue
    }
}

enum SunlightSunshinePairing {
    static let feature = "sunshine_pairing"

    /// Lowercase hex without separators, so "AB:CD" and "abcd" compare equal. Nil when empty.
    static func normalize(_ fingerprint: String?) -> String? {
        guard let fingerprint else { return nil }
        let hex = fingerprint.lowercased().filter { $0.isHexDigit }
        return hex.isEmpty ? nil : hex
    }

    static func sameFingerprint(_ a: String?, _ b: String?) -> Bool {
        guard let a = normalize(a), let b = normalize(b) else { return false }
        return a == b
    }

    /// The SHA-256 of a certificate's DER, as Moonlight pins Sunshine's certificate.
    static func fingerprint(ofDER der: Data) -> String {
        SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    /// Why Sunshine's pairing isn't used.
    enum Fallback: Equatable {
        /// The host isn't paired with Moonlight, so there's no Sunshine certificate to compare.
        case noSunshineCertificate
        /// The user chose Forget for the Sunshine pairing.
        case optedOut
        /// Moonlight's client identity can't be read.
        case noIdentity
        /// An older server, or Sunlight can't read Sunshine's certificate or paired devices.
        case featureMissing
        /// Sunlight serves another certificate than the Sunshine one Moonlight pinned.
        case fingerprintMismatch
        /// /v1/me refused this Mac: not paired in Sunshine, or unpaired there.
        case refused
        /// The server couldn't be reached.
        case unreachable(SunlightError)
    }

    /// Whether /v1/info allows the Sunshine pairing: nil when it does, else why not.
    static func check(info: SunlightInfo, sunshineFingerprint: String?) -> Fallback? {
        guard info.has(feature) else { return .featureMissing }
        guard sameFingerprint(info.fingerprint, sunshineFingerprint) else { return .fingerprintMismatch }
        return nil
    }

    /// What can be told before any request: nil when the attempt is worth making. A fingerprint announced
    /// with Bonjour that isn't Sunshine's means the server doesn't serve Sunshine's certificate.
    static func precheck(sunshineFingerprint: String?, optedOut: Bool, advertisedFingerprint: String?) -> Fallback? {
        guard normalize(sunshineFingerprint) != nil else { return .noSunshineCertificate }
        guard !optedOut else { return .optedOut }
        if advertisedFingerprint != nil, !sameFingerprint(advertisedFingerprint, sunshineFingerprint) {
            return .fingerprintMismatch
        }
        return nil
    }

    enum Outcome {
        case connected(SunlightClient, SunlightInfo, SunlightMe)
        case fallback(Fallback)
    }

    /// Connects with Moonlight's identity and no token: the server must present Sunshine's certificate,
    /// list `sunshine_pairing`, and answer /v1/me with auth "sunshine".
    static func attempt(endpoint: SunlightEndpoint, sunshineFingerprint: String, identity: SunlightClientIdentity?,
                        protocolClasses: [AnyClass]? = nil) async -> Outcome {
        guard let identity else { return .fallback(.noIdentity) }
        guard let pinned = normalize(sunshineFingerprint) else { return .fallback(.noSunshineCertificate) }
        let client: SunlightClient
        do {
            client = try SunlightClient(endpoint: endpoint, fingerprint: pinned, token: nil, identity: identity,
                                        protocolClasses: protocolClasses)
        } catch {
            return .fallback(.unreachable(error as? SunlightError ?? .invalidAddress))
        }
        do {
            let info = try await client.info()
            if let fallback = check(info: info, sunshineFingerprint: pinned) {
                return .fallback(fallback)
            }
            let me = try await client.me()
            guard me.isSunshine else { return .fallback(.refused) }
            return .connected(client, info, me)
        } catch let error as SunlightError {
            switch error {
            case .certificateMismatch:
                return .fallback(.fingerprintMismatch)
            case .unauthorized:
                return .fallback(.refused)
            case .api(let status, _, _) where status == 404 || status == 403:
                // A server without /v1/me, or one that doesn't take this certificate.
                return .fallback(status == 404 ? .featureMissing : .refused)
            default:
                return .fallback(.unreachable(error))
            }
        } catch {
            return .fallback(.unreachable(.transport(error.localizedDescription)))
        }
    }
}

/// The decisions of the companion about authentication.
enum SunlightAuthPolicy {
    /// How to reach a companion after a Sunshine attempt that didn't connect.
    enum Next: Equatable {
        /// Use the bearer token of a PIN pairing.
        case token
        /// Show the companion as not paired, and offer PIN pairing.
        case pin
        /// Paired through Sunshine but unreachable: try again later.
        case retry(SunlightError)
    }

    /// `record`: what the Mac remembers of this companion.
    static func next(after fallback: SunlightSunshinePairing.Fallback, record: SunlightRecord?) -> Next {
        let isPaired = record?.isPaired == true
        if case .unreachable(let error) = fallback, isPaired, record?.authMode == .sunshine {
            return .retry(error)
        }
        // A token paired by PIN still works; without one, only a PIN remains.
        if isPaired, record?.tokenSaved == true {
            return .token
        }
        return .pin
    }

    /// The certificate to pin with the token after a Sunshine attempt that didn't connect. An attempt that
    /// reached the server through the Sunshine certificate Moonlight pinned for the host (refused, or without
    /// the feature) proves the server presents it: the token is used with it, so a server that switched from
    /// its own certificate to Sunshine's keeps its PIN pairings. Otherwise the pin saved at pairing.
    static func tokenPin(record: SunlightRecord?, after fallback: SunlightSunshinePairing.Fallback, sunshineFingerprint: String?) -> String? {
        switch fallback {
        case .refused, .featureMissing:
            return SunlightSunshinePairing.normalize(sunshineFingerprint) ?? record?.fingerprint
        default:
            return record?.fingerprint
        }
    }

    /// What follows an error of a connected companion.
    enum Reaction: Equatable {
        /// 401 or a changed certificate: back to not paired, PIN pairing offered.
        case unpair
        case retry
        case ignore
    }

    static func reaction(to error: Error, retrying: Bool) -> Reaction {
        switch error as? SunlightError {
        case .unauthorized?, .certificateMismatch?:
            return .unpair
        default:
            return retrying ? .retry : .ignore
        }
    }

    /// What Forget does.
    struct Forget: Equatable {
        /// Calls DELETE /v1/pair to revoke the token on the server.
        var revokesOnServer: Bool
        /// Stops using the Sunshine pairing on this Mac: unpairing is done in Sunshine.
        var ignoresSunshinePairing: Bool
    }

    static func forget(_ record: SunlightRecord?) -> Forget {
        if record?.authMode == .sunshine {
            return Forget(revokesOnServer: false, ignoresSunshinePairing: true)
        }
        return Forget(revokesOnServer: record?.isPaired == true, ignoresSunshinePairing: false)
    }

    /// Whether DELETE /v1/pair failing with this error means the device is paired in Sunshine instead.
    static func isSunshinePaired(_ error: Error) -> Bool {
        (error as? SunlightError)?.code == "sunshine_paired"
    }
}
