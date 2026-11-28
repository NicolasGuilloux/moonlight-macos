//
//  SunlightStoreTests.swift
//  The token is read and written off the main thread: the Keychain can wait on a prompt.
//

import XCTest

/// A token store that waits like a Keychain showing a prompt, and notes the threads it's used on.
private final class SlowTokens: SunlightTokenStore {
    let answer = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    private(set) var readsOnMainThread = 0
    private(set) var writesOnMainThread = 0
    private(set) var reads = 0

    func token(for serverID: String) -> String? {
        lock.withLock {
            reads += 1
            if Thread.isMainThread { readsOnMainThread += 1 }
        }
        answer.wait()
        return lock.withLock { tokens[serverID] }
    }

    func setToken(_ token: String?, for serverID: String) {
        lock.withLock {
            if Thread.isMainThread { writesOnMainThread += 1 }
            tokens[serverID] = token
        }
    }

    func storedToken(for serverID: String) -> String? {
        lock.withLock { tokens[serverID] }
    }

    func preset(_ token: String, for serverID: String) {
        lock.withLock { tokens[serverID] = token }
    }
}

final class SunlightStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "SunlightStoreTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func pairedRecord() -> SunlightRecord {
        SunlightRecord(serverID: "server", name: "PC", endpoint: SunlightEndpoint(host: "127.0.0.1", port: 47902),
                       fingerprint: "ab", isManual: false)
    }

    /// A Keychain waiting on a prompt doesn't hold the caller: the read happens on another thread.
    func testTokenIsReadOffTheCallingThread() async {
        let tokens = SlowTokens()
        tokens.preset("secret", for: "server")
        let store = SunlightStore(defaults: defaults, tokens: tokens)
        store.save(pairedRecord(), forHost: "host")

        let read = Task { await store.loadToken(forHost: "host") }
        // The read is still waiting on the "prompt", and this thread goes on.
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(tokens.reads, 1)
        tokens.answer.signal()
        let token = await read.value
        XCTAssertEqual(token, "secret")
        XCTAssertEqual(tokens.readsOnMainThread, 0)
    }

    @MainActor
    func testMainThreadIsntBlockedByAWaitingKeychain() async {
        let tokens = SlowTokens()
        tokens.preset("secret", for: "server")
        let store = SunlightStore(defaults: defaults, tokens: tokens)
        store.save(pairedRecord(), forHost: "host")

        let started = Date()
        let read = Task { await store.loadToken(forHost: "host") }
        // Back on the main actor at once, although the Keychain hasn't answered.
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.05)
        try? await Task.sleep(nanoseconds: 50_000_000)
        tokens.answer.signal()
        let token = await read.value
        XCTAssertEqual(token, "secret")
        XCTAssertEqual(tokens.readsOnMainThread, 0)
    }

    /// A token saved at pairing is read back without the Keychain, and writes run in the background, in order.
    func testSavedTokenIsCachedAndForgettingWins() async {
        let tokens = SlowTokens()
        let store = SunlightStore(defaults: defaults, tokens: tokens)
        store.savePairing(hostID: "host", serverID: "server", name: "PC", endpoint: SunlightEndpoint(host: "127.0.0.1", port: 47902),
                          fingerprint: "AB", token: "fresh", isManual: false)
        let saved = await store.loadToken(forHost: "host")
        XCTAssertEqual(saved, "fresh")
        XCTAssertEqual(tokens.reads, 0)

        store.forgetPairing(hostID: "host")
        let forgotten = await store.loadToken(forHost: "host")
        XCTAssertNil(forgotten)
        await store.waitForKeychain()
        XCTAssertNil(tokens.storedToken(for: "server"))
        XCTAssertEqual(tokens.writesOnMainThread, 0)
    }

    func testNoTokenWithoutPairing() async {
        let store = SunlightStore(defaults: defaults, tokens: SlowTokens())
        let token = await store.loadToken(forHost: "nobody")
        XCTAssertNil(token)
    }
}
