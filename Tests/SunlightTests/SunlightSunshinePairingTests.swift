//
//  SunlightSunshinePairingTests.swift
//  Reusing Sunshine's pairing (`sunshine_pairing`): the fingerprint check, the choice of authentication and
//  its fallbacks, 401s and Forget. The server is faked with a URLProtocol; the identity is a throwaway test
//  certificate, not Moonlight's.
//

import XCTest

/// A fake Sunlight server: answers by "METHOD /path", and notes the requests.
final class FakeSunlight: URLProtocol {
    struct Reply {
        var status: Int
        var body: String
        var contentType = "application/json"
    }

    private static let lock = NSLock()
    private static var replies: [String: Reply] = [:]
    /// By "host METHOD /path", before `replies`.
    private static var hostReplies: [String: Reply] = [:]
    /// Hosts that don't answer at all.
    private static var silentHosts: Set<String> = []
    private static var seen: [URLRequest] = []
    /// Fails every request as if the PC were off.
    private static var offline = false

    static func reset(offline: Bool = false) {
        lock.withLock {
            replies = [:]
            hostReplies = [:]
            silentHosts = []
            seen = []
            self.offline = offline
        }
    }

    static func reply(_ route: String, _ status: Int, _ body: String, contentType: String = "application/json") {
        lock.withLock { replies[route] = Reply(status: status, body: body, contentType: contentType) }
    }

    /// Answers this route only for requests to `host`.
    static func reply(host: String, _ route: String, _ status: Int, _ body: String) {
        lock.withLock { hostReplies["\(host) \(route)"] = Reply(status: status, body: body) }
    }

    /// Fails every request to `host`, as if nothing listened there.
    static func silence(host: String) {
        lock.withLock { _ = silentHosts.insert(host) }
    }

    static var requests: [URLRequest] {
        lock.withLock { seen }
    }

    static func requested(_ route: String) -> Bool {
        requests.contains { "\($0.httpMethod ?? "GET") \($0.url?.path ?? "")" == route }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let route = "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")"
        let host = request.url?.host ?? ""
        let (reply, offline) = Self.lock.withLock { () -> (Reply?, Bool) in
            Self.seen.append(request)
            return (Self.hostReplies["\(host) \(route)"] ?? Self.replies[route], Self.offline || Self.silentHosts.contains(host))
        }
        if offline {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let answer = reply ?? Reply(status: 404, body: #"{"error":{"code":"not_found","message":"Not found"}}"#)
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": answer.contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Answers nothing to a challenge: the tests only look at the completion handler.
private final class ChallengeSender: NSObject, URLAuthenticationChallengeSender {
    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
    func cancel(_ challenge: URLAuthenticationChallenge) {}
}

final class SunlightSunshinePairingTests: XCTestCase {
    /// A throwaway client certificate and key (P-256, password "test"), made for these tests only.
    static let testP12 = Data(base64Encoded: [
        "MIIDggIBAzCCA0AGCSqGSIb3DQEHAaCCAzEEggMtMIIDKTCCAh8GCSqGSIb3DQEHBqCCAhAwggIMAgEAMIICBQYJKoZIhvcNAQcB",
        "MBwGCiqGSIb3DQEMAQYwDgQIyLbPQsYhI/oCAggAgIIB2Pp5S9wvV/2XRTpHlGVOauZYXuZiU0ge7Efo9zExKWPRWPfVZwiKHWZy",
        "+Gtv9JAYykuHMdJWeIHT9H2IXsMrQ4SHpQMM2jhVDZF6/+Lt9pMePUgLvQ8ZRy3Fn0i3lrVW2+6k8kAK8qtjp+c4FdNuvwfio1NM",
        "+ANF6lPFv1X8v+QhJdjMlhqKUVHoW8Ty90jSeHy5LyMcVzOV/KQwpO2/JQc8OWYY+seuuzF8GBYcLEWU/60DLH19IGiilBCn6g0D",
        "QTmoR8MXHBTVvbeIHd8ZU3YpOgT0i5m9TmJ4A2zEIP2uf3OA5/id8Q5Sc9qQKASz7T/hffmyLYnzm2P9cAS6XWQmLR3/nhauSj38",
        "8ZJsA3iIlbke2NOqy6K8oAOW1uz8u61Jy+OmPgfrJ8UKq8H8GmRwT9dQd2Xh/b6P2Mn1Z9WPmwfIatktDS2KaJP2hH0FFnzYCeJT",
        "wuwEBKeS8sL1ISDLwsPRkM+Vu4b61ij/6TG1eNGrMwAS6JTZWPc5ushC89ELobIVH17t6CxvagK/gMd833kH8MB3fxfjnU3RgxRs",
        "Pl6xQVnl/IBdnzg8htkS+mZPxlo0v9RXE0pk4Iw+6/VqP6rbw5wH9pr8yj4xQOMsHz5ogy1RwTswggECBgkqhkiG9w0BBwGggfQE",
        "gfEwge4wgesGCyqGSIb3DQEMCgECoIG0MIGxMBwGCiqGSIb3DQEMAQMwDgQIS3XwgCza7bECAggABIGQlmxRDLaYfhYnNJxbPsuE",
        "FMu2gg0K/4LdaT6yR2uSV+WwJwIaW1v4gSTPwKxMCcaHMsMSydqtpfDB3mmeyog73D6Qi/ik7VaYkl3qxgl06gzSkWLbIpdufekd",
        "RNHZ2uXfdkBsPU/UzV9ngNWFafecHAupbvkJ3+aaf6Z2vgzNxqlcy7tmURI8w5iZggAgrIVoMSUwIwYJKoZIhvcNAQkVMRYEFGMd",
        "PWEjOLFcISSWrWMx1UAYJ0pxMDkwITAJBgUrDgMCGgUABBSJvi6AJs9fNJvONWkJUIrQE2xrxAQQCydBawoW2T6ZXNeQMss8OgIC",
        "CAA=",
    ].joined())!

    /// The DER of the test certificate, and its SHA-256.
    static let testCertificate = Data(base64Encoded: [
        "MIIBdDCCARqgAwIBAgIUeUdMxsFMUMF+/nfXUiGbOYn7PcMwCgYIKoZIzj0EAwIwHzEdMBsGA1UEAwwUU3VubGlnaHQgVGVzdCBD",
        "bGllbnQwIBcNMjYxMTI4MjAxMjQ5WhgPMjEyNjExMDQyMDEyNDlaMB8xHTAbBgNVBAMMFFN1bmxpZ2h0IFRlc3QgQ2xpZW50MFkw",
        "EwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEnP7U3toSr9xwrRvIZ+AALXszmlAiwbhXsb18qoZTctH9QoGnq8/FiB0NpdBIjuut8fOR",
        "IYorLjG/HOhQHO8MuqMyMDAwHQYDVR0OBBYEFOQPr5Zp/cRM/M9Nl9irLem5CUtgMA8GA1UdEwEB/wQFMAMBAf8wCgYIKoZIzj0E",
        "AwIDSAAwRQIgEfw1sHqvZJ5R9HHIJ3NT0phQxm8EDTWDn4k+DqLP/o8CIQC5C3PW9qWC8FaZApcSjub+BAMeI2oYqijgkTxJzr+Z",
        "aA==",
    ].joined())!
    static let testFingerprint = "b55716181634d0624c693a78881fbeb20c495d401edfd1a9e068dfdc97a9a74e"

    /// What Moonlight pinned for the Sunshine host, in the test.
    let sunshineFingerprint = "5f1d2c3b4a5968778695a4b3c2d1e0f05f1d2c3b4a5968778695a4b3c2d1e0f0"
    let endpoint = SunlightEndpoint(host: "pc.test", port: 47900)
    /// Stands in for Moonlight's identity: the trust only hands the credential over.
    let identity = SunlightClientIdentity(credential: URLCredential(user: "client-certificate", password: "", persistence: .none))

    private var defaults: UserDefaults!
    private let suite = "SunlightSunshinePairingTests"

    override func setUp() {
        super.setUp()
        FakeSunlight.reset()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func info(features: [String] = ["sunshine_pairing", "unpair"], fingerprint: String? = nil) -> String {
        let list = features.map { "\"\($0)\"" }.joined(separator: ",")
        return """
        {"name":"Gaming PC","id":"srv-1","api_version":1,"features":[\(list)],
         "fingerprint":"\(fingerprint ?? sunshineFingerprint)","tls_source":"sunshine","paired":false}
        """
    }

    private let meSunshine = #"{"device":{"id":"sunshine:0123-abcd","name":"Mac"},"auth":"sunshine"}"#

    private func attempt(identity: SunlightClientIdentity?? = nil) async -> SunlightSunshinePairing.Outcome {
        await SunlightSunshinePairing.attempt(endpoint: endpoint, sunshineFingerprint: sunshineFingerprint,
                                              identity: identity ?? self.identity, protocolClasses: [FakeSunlight.self])
    }

    private func fallback(of outcome: SunlightSunshinePairing.Outcome) -> SunlightSunshinePairing.Fallback? {
        if case .fallback(let fallback) = outcome {
            return fallback
        }
        return nil
    }

    // MARK: Fingerprint match

    func testFingerprintsMatchWhateverTheirCaseAndSeparators() {
        let upper = sunshineFingerprint.uppercased()
        let colons = stride(from: 0, to: upper.count, by: 2).map { offset -> String in
            let start = upper.index(upper.startIndex, offsetBy: offset)
            return String(upper[start..<upper.index(start, offsetBy: 2)])
        }.joined(separator: ":")
        XCTAssertTrue(SunlightSunshinePairing.sameFingerprint(colons, sunshineFingerprint))
        XCTAssertTrue(SunlightSunshinePairing.sameFingerprint(upper, sunshineFingerprint))
        XCTAssertFalse(SunlightSunshinePairing.sameFingerprint(Self.testFingerprint, sunshineFingerprint))
        XCTAssertFalse(SunlightSunshinePairing.sameFingerprint(nil, sunshineFingerprint))
        XCTAssertFalse(SunlightSunshinePairing.sameFingerprint("", ""))
    }

    /// Moonlight's pinned DER gives the same fingerprint as the certificate the server presents.
    func testFingerprintOfThePinnedDERIsTheOneTheServerPresents() throws {
        let certificate = try XCTUnwrap(SecCertificateCreateWithData(nil, Self.testCertificate as CFData))
        XCTAssertEqual(SunlightSunshinePairing.fingerprint(ofDER: Self.testCertificate), Self.testFingerprint)
        XCTAssertEqual(SunlightTrust.fingerprint(of: certificate), Self.testFingerprint)
    }

    func testInfoAllowsSunshinePairingOnlyWithTheFeatureAndTheSameCertificate() throws {
        let decoder = SunlightJSON.decoder()
        let good = try decoder.decode(SunlightInfo.self, from: Data(info().utf8))
        XCTAssertEqual(good.tlsSource, "sunshine")
        XCTAssertNil(SunlightSunshinePairing.check(info: good, sunshineFingerprint: sunshineFingerprint.uppercased()))

        let older = try decoder.decode(SunlightInfo.self, from: Data(info(features: ["unpair"]).utf8))
        XCTAssertEqual(SunlightSunshinePairing.check(info: older, sunshineFingerprint: sunshineFingerprint), .featureMissing)

        let other = try decoder.decode(SunlightInfo.self, from: Data(info(fingerprint: Self.testFingerprint).utf8))
        XCTAssertEqual(SunlightSunshinePairing.check(info: other, sunshineFingerprint: sunshineFingerprint), .fingerprintMismatch)
        XCTAssertEqual(SunlightSunshinePairing.check(info: good, sunshineFingerprint: nil), .fingerprintMismatch)
    }

    func testPrecheckSkipsHostsWithoutSunshineCertificateOptedOutOrAnnouncingAnotherCertificate() {
        XCTAssertEqual(SunlightSunshinePairing.precheck(sunshineFingerprint: nil, optedOut: false, advertisedFingerprint: nil),
                       .noSunshineCertificate)
        XCTAssertEqual(SunlightSunshinePairing.precheck(sunshineFingerprint: sunshineFingerprint, optedOut: true, advertisedFingerprint: nil),
                       .optedOut)
        XCTAssertEqual(SunlightSunshinePairing.precheck(sunshineFingerprint: sunshineFingerprint, optedOut: false,
                                                        advertisedFingerprint: Self.testFingerprint), .fingerprintMismatch)
        // Not announced (an address typed by hand), or announced the same: worth trying.
        XCTAssertNil(SunlightSunshinePairing.precheck(sunshineFingerprint: sunshineFingerprint, optedOut: false, advertisedFingerprint: nil))
        XCTAssertNil(SunlightSunshinePairing.precheck(sunshineFingerprint: sunshineFingerprint, optedOut: false,
                                                      advertisedFingerprint: sunshineFingerprint.uppercased()))
    }

    // MARK: Choosing the authentication

    func testConnectsThroughSunshinePairingWithoutToken() async throws {
        FakeSunlight.reply("GET /v1/info", 200, info())
        FakeSunlight.reply("GET /v1/me", 200, meSunshine)
        let outcome = await attempt()
        guard case .connected(let client, let info, let me) = outcome else {
            return XCTFail("not connected")
        }
        XCTAssertEqual(info.id, "srv-1")
        XCTAssertEqual(me.device?.id, "sunshine:0123-abcd")
        XCTAssertTrue(client.usesClientIdentity)
        XCTAssertNil(client.token)
        XCTAssertEqual(client.trust.pinnedFingerprint, sunshineFingerprint)
        XCTAssertEqual(FakeSunlight.requests.count, 2)
        XCTAssertTrue(FakeSunlight.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    func testOlderServerFallsBackWithoutAskingWhoTheMacIs() async {
        FakeSunlight.reply("GET /v1/info", 200, info(features: ["unpair", "libraries"]))
        FakeSunlight.reply("GET /v1/me", 200, meSunshine)
        let outcome = await attempt()
        XCTAssertEqual(fallback(of: outcome), .featureMissing)
        XCTAssertFalse(FakeSunlight.requested("GET /v1/me"))
    }

    func testAnotherCertificateFallsBack() async {
        FakeSunlight.reply("GET /v1/info", 200, info(fingerprint: Self.testFingerprint))
        FakeSunlight.reply("GET /v1/me", 200, meSunshine)
        let outcome = await attempt()
        XCTAssertEqual(fallback(of: outcome), .fingerprintMismatch)
        XCTAssertFalse(FakeSunlight.requested("GET /v1/me"))
    }

    func testMeRefusingTheMacFallsBack() async {
        FakeSunlight.reply("GET /v1/info", 200, info())
        FakeSunlight.reply("GET /v1/me", 401, #"{"error":{"code":"unauthorized","message":"Not paired"}}"#)
        let outcome = await attempt()
        XCTAssertEqual(fallback(of: outcome), .refused)
    }

    func testMeAnsweringATokenDeviceIsNotSunshinePairing() async {
        FakeSunlight.reply("GET /v1/info", 200, info())
        FakeSunlight.reply("GET /v1/me", 200, #"{"device":{"id":"dev-1","name":"Mac"},"auth":"token"}"#)
        let outcome = await attempt()
        XCTAssertEqual(fallback(of: outcome), .refused)
    }

    func testWithoutIdentityNothingIsSent() async {
        FakeSunlight.reply("GET /v1/info", 200, info())
        let outcome = await attempt(identity: .some(nil))
        XCTAssertEqual(fallback(of: outcome), .noIdentity)
        XCTAssertTrue(FakeSunlight.requests.isEmpty)
    }

    func testUnreachableServerIsReportedAsSuch() async {
        FakeSunlight.reset(offline: true)
        let outcome = await attempt()
        guard case .unreachable? = fallback(of: outcome) else {
            return XCTFail("expected unreachable")
        }
    }

    /// Without Sunshine's pairing: a token from a PIN pairing if there's one, else the PIN.
    func testFallbackUsesTheTokenWhenThereIsOneElseThePIN() {
        let token = SunlightRecord(serverID: "srv-1", name: "PC", endpoint: endpoint, fingerprint: "ab", isManual: false)
        var sunshineOnly = token
        sunshineOnly.auth = .sunshine
        sunshineOnly.hasToken = false
        var sunshineWithToken = sunshineOnly
        sunshineWithToken.hasToken = true
        let unreachable = SunlightSunshinePairing.Fallback.unreachable(.transport("down"))

        for fallback in [SunlightSunshinePairing.Fallback.featureMissing, .fingerprintMismatch, .refused, .noIdentity, .optedOut] {
            XCTAssertEqual(SunlightAuthPolicy.next(after: fallback, record: nil), .pin, "\(fallback)")
            // A record saved before Sunshine's pairing has a token.
            XCTAssertEqual(SunlightAuthPolicy.next(after: fallback, record: token), .token, "\(fallback)")
            XCTAssertEqual(SunlightAuthPolicy.next(after: fallback, record: sunshineWithToken), .token, "\(fallback)")
            XCTAssertEqual(SunlightAuthPolicy.next(after: fallback, record: sunshineOnly), .pin, "\(fallback)")
        }
        XCTAssertEqual(SunlightAuthPolicy.next(after: unreachable, record: nil), .pin)
        XCTAssertEqual(SunlightAuthPolicy.next(after: unreachable, record: token), .token)
        XCTAssertEqual(SunlightAuthPolicy.next(after: unreachable, record: sunshineOnly), .retry(.transport("down")))
    }

    /// A server that switched from its own certificate to Sunshine's keeps its PIN pairings: once an attempt
    /// reached it through Sunshine's certificate, the token is used with that certificate.
    func testTokenIsPinnedToSunshineCertificateOnceTheServerProvedIt() {
        let token = SunlightRecord(serverID: "srv-1", name: "PC", endpoint: endpoint, fingerprint: "ab", isManual: false)
        XCTAssertEqual(SunlightAuthPolicy.tokenPin(record: token, after: .refused, sunshineFingerprint: sunshineFingerprint.uppercased()),
                       sunshineFingerprint)
        XCTAssertEqual(SunlightAuthPolicy.tokenPin(record: token, after: .featureMissing, sunshineFingerprint: sunshineFingerprint),
                       sunshineFingerprint)
        // Another certificate, or no answer: the pin saved at pairing.
        for fallback in [SunlightSunshinePairing.Fallback.fingerprintMismatch, .noIdentity, .optedOut, .noSunshineCertificate,
                         .unreachable(.transport("down"))] {
            XCTAssertEqual(SunlightAuthPolicy.tokenPin(record: token, after: fallback, sunshineFingerprint: sunshineFingerprint), "ab",
                           "\(fallback)")
        }
    }

    func testUpdatingTheFingerprintKeepsTheToken() async {
        let store = SunlightStore(defaults: defaults, tokens: SunlightMemoryTokens())
        store.savePairing(hostID: "host", serverID: "srv-1", name: "PC", endpoint: endpoint, fingerprint: "ab", token: "secret", isManual: false)
        store.updateFingerprint(sunshineFingerprint.uppercased(), forHost: "host")
        XCTAssertEqual(store.record(forHost: "host")?.fingerprint, sunshineFingerprint)
        XCTAssertEqual(store.record(forHost: "host")?.authMode, .token)
        let token = await store.loadToken(forHost: "host")
        XCTAssertEqual(token, "secret")
    }

    // MARK: Client certificate

    func testTrustAnswersTheCertificateRequestWithTheIdentity() {
        let space = URLProtectionSpace(host: "pc.test", port: 47900, protocol: NSURLProtectionSpaceHTTPS, realm: nil,
                                       authenticationMethod: NSURLAuthenticationMethodClientCertificate)
        let challenge = URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil, previousFailureCount: 0,
                                                   failureResponse: nil, error: nil, sender: ChallengeSender())
        var answer: (URLSession.AuthChallengeDisposition, URLCredential?)?
        SunlightTrust(pinnedFingerprint: sunshineFingerprint, clientIdentity: identity).handle(challenge) { answer = ($0, $1) }
        XCTAssertEqual(answer?.0, .useCredential)
        XCTAssertTrue(answer?.1 === identity.credential)

        // A token client sends no certificate.
        answer = nil
        SunlightTrust(pinnedFingerprint: "ab").handle(challenge) { answer = ($0, $1) }
        XCTAssertEqual(answer?.0, .performDefaultHandling)
        XCTAssertNil(answer?.1)
    }

    func testIdentityIsReadFromPKCS12() throws {
        let identity = try XCTUnwrap(SunlightClientIdentity.importPKCS12(Self.testP12, password: "test"))
        let secIdentity = try XCTUnwrap(identity.credential.identity)
        var certificate: SecCertificate?
        XCTAssertEqual(SecIdentityCopyCertificate(secIdentity, &certificate), errSecSuccess)
        XCTAssertEqual(SunlightTrust.fingerprint(of: try XCTUnwrap(certificate)), Self.testFingerprint)
        XCTAssertNil(SunlightClientIdentity.importPKCS12(Self.testP12, password: "wrong"))
    }

    /// The event stream goes through the same identity, and sends no token either.
    func testEventStreamUsesTheIdentityAndNoToken() async throws {
        FakeSunlight.reply("GET /v1/events", 200, ": hello\n\n", contentType: "text/event-stream")
        let client = try SunlightClient(endpoint: endpoint, fingerprint: sunshineFingerprint, token: nil, identity: identity,
                                        protocolClasses: [FakeSunlight.self])
        _ = try await client.openEvents(lastEventID: nil)
        let request = try XCTUnwrap(FakeSunlight.requests.first { $0.url?.path == "/v1/events" })
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertTrue(client.usesClientIdentity)
    }

    // MARK: 401 later on

    /// A 401 after connecting (unpaired in Sunshine) takes the companion back to not paired, PIN offered.
    func testLaterUnauthorizedUnpairs() async throws {
        FakeSunlight.reply("GET /v1/games", 401, #"{"error":{"code":"unauthorized","message":"Unpaired"}}"#)
        let client = try SunlightClient(endpoint: endpoint, fingerprint: sunshineFingerprint, token: nil, identity: identity,
                                        protocolClasses: [FakeSunlight.self])
        do {
            _ = try await client.games()
            XCTFail("expected 401")
        } catch {
            XCTAssertEqual(error as? SunlightError, .unauthorized)
            XCTAssertEqual(SunlightAuthPolicy.reaction(to: error, retrying: true), .unpair)
        }
        XCTAssertEqual(SunlightAuthPolicy.reaction(to: SunlightError.certificateMismatch, retrying: false), .unpair)
        XCTAssertEqual(SunlightAuthPolicy.reaction(to: SunlightError.transport("down"), retrying: true), .retry)
        XCTAssertEqual(SunlightAuthPolicy.reaction(to: SunlightError.transport("down"), retrying: false), .ignore)
    }

    // MARK: Records and Forget

    func testSunshinePairingIsSavedWithoutToken() async {
        let tokens = SunlightMemoryTokens()
        let store = SunlightStore(defaults: defaults, tokens: tokens)
        store.saveSunshinePairing(hostID: "host", serverID: "srv-1", name: "PC", endpoint: endpoint, fingerprint: sunshineFingerprint.uppercased())
        let record = store.record(forHost: "host")
        XCTAssertEqual(record?.isPaired, true)
        XCTAssertEqual(record?.authMode, .sunshine)
        XCTAssertEqual(record?.fingerprint, sunshineFingerprint)
        let token = await store.loadToken(forHost: "host")
        XCTAssertNil(token)
    }

    /// A token from an earlier PIN pairing with the same server stays as the fallback.
    func testSunshinePairingKeepsAnEarlierToken() async {
        let store = SunlightStore(defaults: defaults, tokens: SunlightMemoryTokens())
        store.savePairing(hostID: "host", serverID: "srv-1", name: "PC", endpoint: endpoint, fingerprint: "ab", token: "secret", isManual: false)
        store.saveSunshinePairing(hostID: "host", serverID: "srv-1", name: "PC", endpoint: endpoint, fingerprint: sunshineFingerprint)
        XCTAssertEqual(store.record(forHost: "host")?.tokenSaved, true)
        let token = await store.loadToken(forHost: "host")
        XCTAssertEqual(token, "secret")
    }

    func testForgettingSunshinePairingDoesntRevokeOnTheServerAndIsRemembered() async {
        let tokens = SunlightMemoryTokens()
        let store = SunlightStore(defaults: defaults, tokens: tokens)
        store.setManualEndpoint(endpoint, forHost: "host")
        store.saveSunshinePairing(hostID: "host", serverID: "srv-1", name: "PC", endpoint: endpoint, fingerprint: sunshineFingerprint)

        let plan = SunlightAuthPolicy.forget(store.record(forHost: "host"))
        XCTAssertEqual(plan, SunlightAuthPolicy.Forget(revokesOnServer: false, ignoresSunshinePairing: true))

        store.forgetPairing(hostID: "host", ignoringSunshine: plan.ignoresSunshinePairing)
        let record = store.record(forHost: "host")
        XCTAssertEqual(record?.isPaired, false)
        XCTAssertEqual(record?.ignoresSunshinePairing, true)
        XCTAssertEqual(record?.isManual, true)
        XCTAssertEqual(record?.endpoint, endpoint)
        XCTAssertEqual(SunlightSunshinePairing.precheck(sunshineFingerprint: sunshineFingerprint,
                                                        optedOut: record?.ignoresSunshinePairing == true, advertisedFingerprint: nil), .optedOut)

        // A later PIN pairing keeps the choice; asking for Sunshine's pairing again clears it.
        store.savePairing(hostID: "host", serverID: "srv-1", name: "PC", endpoint: endpoint, fingerprint: "ab", token: "t", isManual: true)
        XCTAssertEqual(store.record(forHost: "host")?.ignoresSunshinePairing, true)
        store.forgetPairing(hostID: "host")
        store.useSunshinePairing(forHost: "host")
        XCTAssertNil(store.record(forHost: "host")?.ignoresSunshinePairing)
        XCTAssertEqual(store.record(forHost: "host")?.endpoint, endpoint)
    }

    func testForgettingATokenPairingRevokesItOnTheServer() {
        let token = SunlightRecord(serverID: "srv-1", name: "PC", endpoint: endpoint, fingerprint: "ab", isManual: false)
        XCTAssertEqual(SunlightAuthPolicy.forget(token), SunlightAuthPolicy.Forget(revokesOnServer: true, ignoresSunshinePairing: false))
        XCTAssertEqual(SunlightAuthPolicy.forget(nil), SunlightAuthPolicy.Forget(revokesOnServer: false, ignoresSunshinePairing: false))
    }

    func testOptingOutWithoutRecordIsKept() {
        let store = SunlightStore(defaults: defaults, tokens: SunlightMemoryTokens())
        store.forgetPairing(hostID: "host", ignoringSunshine: true)
        XCTAssertEqual(store.record(forHost: "host")?.ignoresSunshinePairing, true)
        store.useSunshinePairing(forHost: "host")
        XCTAssertNil(store.record(forHost: "host"))
    }

    /// Records saved before Sunshine's pairing were all paired by PIN, with a token.
    func testOlderRecordsAreTokenPairings() throws {
        let json = #"{"serverID":"srv-1","name":"PC","endpoint":{"host":"pc.test","port":47900},"fingerprint":"ab","isManual":false}"#
        let record = try JSONDecoder().decode(SunlightRecord.self, from: Data(json.utf8))
        XCTAssertEqual(record.authMode, .token)
        XCTAssertTrue(record.tokenSaved)
        XCTAssertNil(record.ignoresSunshinePairing)
    }
}
