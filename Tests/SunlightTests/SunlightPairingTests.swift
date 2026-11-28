//
//  SunlightPairingTests.swift
//  The pairing state machine, and what the store remembers.
//

import XCTest

final class SunlightPairingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func waitingPairing(fingerprint: String? = "aa") -> SunlightPairing {
        var pairing = SunlightPairing()
        pairing.start(pin: "1234")
        pairing.requestAccepted(SunlightPairStart(pairId: "p1", expiresAt: SunlightDate(now.addingTimeInterval(300)), fingerprint: fingerprint),
                                presentedFingerprint: fingerprint, now: now)
        return pairing
    }

    func testPIN() {
        let pin = SunlightPairing.makePIN()
        XCTAssertEqual(pin.count, 4)
        XCTAssertTrue(pin.allSatisfy(\.isNumber))
        XCTAssertEqual(SunlightPairing.makePIN(digits: 8).count, 8)
    }

    func testHappyPath() {
        var pairing = waitingPairing()
        XCTAssertEqual(pairing.phase, .waiting(pin: "1234", pairID: "p1", expiresAt: now.addingTimeInterval(300)))
        XCTAssertEqual(pairing.pin, "1234")
        XCTAssertTrue(pairing.isActive)

        pairing.statusReceived(SunlightPairStatus(status: "pending"))
        XCTAssertTrue(pairing.isActive)

        pairing.statusReceived(SunlightPairStatus(status: "approved", token: "secret", clientId: "c", serverId: "srv", fingerprint: "AA"))
        XCTAssertEqual(pairing.phase, .approved(token: "secret", fingerprint: "aa", serverID: "srv"))
        XCTAssertFalse(pairing.isActive)
    }

    func testDefaultLifetimeWhenServerSendsNoExpiry() {
        var pairing = SunlightPairing()
        pairing.start(pin: "1234")
        pairing.requestAccepted(SunlightPairStart(pairId: "p", expiresAt: nil, fingerprint: nil), presentedFingerprint: nil, now: now)
        XCTAssertEqual(pairing.phase, .waiting(pin: "1234", pairID: "p", expiresAt: now.addingTimeInterval(300)))
    }

    func testExpiry() {
        var pairing = waitingPairing()
        pairing.tick(now: now.addingTimeInterval(299))
        XCTAssertTrue(pairing.isActive)
        pairing.tick(now: now.addingTimeInterval(300))
        XCTAssertEqual(pairing.phase, .failed(.expired))
    }

    func testRejectedOrExpiredOnOlderServer() {
        // Before `pair_denied`, a 404 doesn't say why the request is gone.
        var notFound = waitingPairing()
        notFound.pollFailed(.api(status: 404, code: "not_found", message: "unknown or expired pairing request"))
        XCTAssertEqual(notFound.phase, .failed(.gone))

        var denied = waitingPairing()
        denied.statusReceived(SunlightPairStatus(status: "denied"))
        XCTAssertEqual(denied.phase, .failed(.denied))

        var expired = waitingPairing()
        expired.statusReceived(SunlightPairStatus(status: "expired"))
        XCTAssertEqual(expired.phase, .failed(.expired))

        var future = waitingPairing()
        future.statusReceived(SunlightPairStatus(status: "teleported"))
        XCTAssertEqual(future.phase, .failed(.gone))
    }

    func testErrorCodesSayWhyTheRequestIsGone() throws {
        func error(_ code: String) -> SunlightError {
            SunlightClient.error(status: 404, body: Data(#"{"error": {"code": "\#(code)", "message": "m"}}"#.utf8))!
        }
        XCTAssertEqual(error("pair_denied"), .api(status: 404, code: "pair_denied", message: "m"))

        var denied = waitingPairing()
        denied.pollFailed(error("pair_denied"))
        XCTAssertEqual(denied.phase, .failed(.denied))

        var expired = waitingPairing()
        expired.pollFailed(error("pair_expired"))
        XCTAssertEqual(expired.phase, .failed(.expired))

        var unknown = waitingPairing()
        unknown.pollFailed(error("pair_not_found"))
        XCTAssertEqual(unknown.phase, .failed(.gone))

        // Each reason has its own message.
        let messages = Set([SunlightPairing.Failure.denied, .expired, .gone].map(\.message))
        XCTAssertEqual(messages.count, 3)
    }

    func testErrorMapping() {
        XCTAssertNil(SunlightClient.error(status: 204, body: Data()))
        XCTAssertEqual(SunlightClient.error(status: 401, body: Data()), .unauthorized)
        // A body that isn't Sunlight's keeps the status.
        XCTAssertEqual(SunlightClient.error(status: 405, body: Data("Method Not Allowed".utf8))?.code, "http_405")
    }

    func testCancelWithdrawsOnlyAWaitingRequest() {
        var requesting = SunlightPairing()
        requesting.start(pin: "1234")
        XCTAssertNil(requesting.pendingPairID)

        var waiting = waitingPairing()
        XCTAssertEqual(waiting.pendingPairID, "p1")
        waiting.cancel()
        XCTAssertEqual(waiting.phase, .cancelled)
        XCTAssertNil(waiting.pendingPairID)

        var approved = waitingPairing()
        approved.statusReceived(SunlightPairStatus(status: "approved", token: "t"))
        XCTAssertNil(approved.pendingPairID)
        approved.cancel()
        XCTAssertEqual(approved.phase, .approved(token: "t", fingerprint: "aa", serverID: nil))
    }

    func testTransientPollErrorsAreTolerated() {
        var pairing = waitingPairing()
        for _ in 0..<(SunlightPairing.maxPollFailures - 1) {
            pairing.pollFailed(.transport("offline"))
        }
        XCTAssertTrue(pairing.isActive)
        // A good answer resets the count.
        pairing.statusReceived(SunlightPairStatus(status: "pending"))
        for _ in 0..<(SunlightPairing.maxPollFailures - 1) {
            pairing.pollFailed(.transport("offline"))
        }
        XCTAssertTrue(pairing.isActive)
        pairing.pollFailed(.transport("offline"))
        XCTAssertEqual(pairing.phase, .failed(.network("offline")))
    }

    func testRequestErrors() {
        var tooMany = SunlightPairing()
        tooMany.start(pin: "1111")
        tooMany.requestFailed(.api(status: 429, code: "too_many_requests", message: "too many pending"))
        XCTAssertEqual(tooMany.phase, .failed(.tooManyRequests))

        var bad = SunlightPairing()
        bad.start(pin: "1")
        bad.requestFailed(.api(status: 400, code: "bad_request", message: "PIN must have 4 to 8 digits"))
        XCTAssertEqual(bad.phase, .failed(.server("PIN must have 4 to 8 digits")))
    }

    func testCertificateMismatch() {
        var pairing = SunlightPairing()
        pairing.start(pin: "1234")
        pairing.requestAccepted(SunlightPairStart(pairId: "p", expiresAt: nil, fingerprint: "bb"), presentedFingerprint: "aa", now: now)
        XCTAssertEqual(pairing.phase, .failed(.certificateMismatch))

        var late = waitingPairing(fingerprint: "aa")
        late.statusReceived(SunlightPairStatus(status: "approved", token: "t", fingerprint: "cc"))
        XCTAssertEqual(late.phase, .failed(.certificateMismatch))
    }

    func testApprovalWithoutTokenFails() {
        var pairing = waitingPairing()
        pairing.statusReceived(SunlightPairStatus(status: "approved"))
        guard case .failed(.server) = pairing.phase else {
            return XCTFail("\(pairing.phase)")
        }
    }

    func testCancelAndIgnoredLateAnswers() {
        var pairing = waitingPairing()
        pairing.cancel()
        XCTAssertEqual(pairing.phase, .cancelled)
        pairing.statusReceived(SunlightPairStatus(status: "approved", token: "t"))
        XCTAssertEqual(pairing.phase, .cancelled)
        pairing.reset()
        XCTAssertEqual(pairing.phase, .idle)
    }

    // MARK: Store

    func testStoreRemembersPairingAndForgetsIt() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SunlightPairingTests-\(UUID().uuidString)"))
        let tokens = SunlightMemoryTokens()
        let store = SunlightStore(defaults: defaults, tokens: tokens)
        XCTAssertNil(store.record(forHost: "host"))

        store.savePairing(hostID: "host", serverID: "srv", name: "PC", endpoint: SunlightEndpoint(host: "10.0.0.2"), fingerprint: "AB", token: "tok", isManual: false)
        XCTAssertEqual(store.record(forHost: "host")?.fingerprint, "ab")
        let token = await store.loadToken(forHost: "host")
        XCTAssertEqual(token, "tok")

        store.updateEndpoint(SunlightEndpoint(host: "10.0.0.3"), forHost: "host")
        XCTAssertEqual(store.record(forHost: "host")?.endpoint?.host, "10.0.0.3")

        store.forgetPairing(hostID: "host")
        XCTAssertNil(store.record(forHost: "host"))
        await store.waitForKeychain()
        XCTAssertNil(tokens.token(for: "srv"))
    }

    func testStoreKeepsManualAddressAfterForgetting() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SunlightPairingTests-\(UUID().uuidString)"))
        let store = SunlightStore(defaults: defaults, tokens: SunlightMemoryTokens())
        store.setManualEndpoint(SunlightEndpoint(host: "pc.local", port: 48000), forHost: "host")
        XCTAssertEqual(store.record(forHost: "host")?.isManual, true)
        let token = await store.loadToken(forHost: "host")
        XCTAssertNil(token)

        store.savePairing(hostID: "host", serverID: "srv", name: nil, endpoint: SunlightEndpoint(host: "pc.local", port: 48000), fingerprint: "ab", token: "t", isManual: true)
        store.forgetPairing(hostID: "host")
        XCTAssertEqual(store.record(forHost: "host"), SunlightRecord(endpoint: SunlightEndpoint(host: "pc.local", port: 48000), isManual: true))

        store.setManualEndpoint(nil, forHost: "host")
        XCTAssertNil(store.record(forHost: "host"))
    }
}
