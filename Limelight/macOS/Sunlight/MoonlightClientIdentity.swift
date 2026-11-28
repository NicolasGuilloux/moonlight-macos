//
//  MoonlightClientIdentity.swift
//  Moonlight for macOS
//
//  Moonlight's client certificate (client.p12, the one paired with Sunshine), for Sunlight servers that
//  reuse Sunshine's pairing. Read once, on its own queue: never on the main thread, since importing the
//  identity can wait on a Keychain prompt.
//

import Foundation

final class MoonlightClientIdentity: SunlightIdentityProviding, @unchecked Sendable {
    static let shared = MoonlightClientIdentity()

    private let queue = DispatchQueue(label: "com.moonshine.Sunlight.identity", qos: .userInitiated)
    /// Only used on `queue`.
    private var cached: SunlightClientIdentity?

    func identity() async -> SunlightClientIdentity? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                if cached == nil, let p12 = CryptoManager.readP12FromFile() {
                    // The password Moonlight gives its PKCS #12 file (HttpManager).
                    cached = SunlightClientIdentity.importPKCS12(p12, password: "limelight")
                }
                continuation.resume(returning: cached)
            }
        }
    }
}
