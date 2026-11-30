//
//  HostFailureTests.swift
//  The classification of failed requests to the host: Sunshine's empty or malformed answers (its C++ exceptions
//  on launch, resume or cancel, while serverinfo still works), status codes, network and certificate errors,
//  and Sunlight's errors; and a launch through a mocked HTTP layer, which must always end with an error to show.
//

import XCTest

/// Answers GameStream requests (/serverinfo, /launch…) as a broken or working Sunshine would.
final class FakeSunshine: URLProtocol {
    enum Answer {
        case body(Int, String)
        case fail(URLError.Code)
    }

    private static let lock = NSLock()
    private static var answers: [String: Answer] = [:]

    static func reset() {
        lock.withLock { answers = [:] }
    }

    static func answer(_ path: String, _ answer: Answer) {
        lock.withLock { answers[path] = answer }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        let answer = Self.lock.withLock { Self.answers[path] } ?? .body(404, "")
        switch answer {
        case .fail(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .body(let status, let body):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/xml"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

final class HostFailureTests: XCTestCase {
    private let host = "Mewenn"
    private let launch = HostAction.launch("Hades")

    override func setUp() {
        super.setUp()
        FakeSunshine.reset()
    }

    private func reply(_ body: String, status: Int = 200, request: String = "/launch") -> GameStreamReply {
        let url = URL(string: "https://pc.test:47984\(request)")!
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
        return .capture(request: request, data: Data(body.utf8), response: response, error: nil)
    }

    private func kind(_ reply: GameStreamReply, missing: String? = nil) -> HostFailure.Kind {
        HostFailure.classify(reply, action: launch, host: host, missing: missing).kind
    }

    // MARK: Invalid XML

    func testEmptyBody() {
        let empty = reply("")
        XCTAssertFalse(empty.parsed)
        XCTAssertEqual(kind(empty), .invalidResponse(.empty))
        XCTAssertEqual(kind(reply("  \n")), .invalidResponse(.empty))
        let failure = HostFailure.classify(empty, action: launch, host: host)
        XCTAssertEqual(failure.title, "Sunshine Sent an Invalid Response")
        XCTAssertEqual(failure.explanation, "This is a bug in Sunshine on the PC: restart Sunshine (or the PC), then try again.")
        XCTAssertEqual(failure.context, "Launching Hades on Mewenn")
        XCTAssertTrue(failure.canRetry)
        XCTAssertTrue(failure.suggestsSunshineRestart)
        XCTAssertTrue(failure.details.contains("Request: /launch"))
        XCTAssertTrue(failure.details.contains("HTTP status: 200"))
        XCTAssertTrue(failure.details.contains("Body: empty"), failure.details)
    }

    func testTruncatedXML() {
        let truncated = reply(#"<?xml version="1.0" encoding="utf-8"?><root status_code="200"><sessionUrl0>rtsp://"#)
        XCTAssertFalse(truncated.parsed)
        XCTAssertNotNil(truncated.parseError)
        XCTAssertEqual(kind(truncated), .invalidResponse(.malformed))
        let details = HostFailure.classify(truncated, action: launch, host: host).details
        XCTAssertTrue(details.contains("XML error:"), details)
        XCTAssertTrue(details.contains(#"bytes): <?xml version="1.0""#), details)
    }

    func testHTMLErrorPage() {
        let html = reply("<!DOCTYPE html>\n<html><body><h1>500 Internal Server Error</h1></body></html>")
        XCTAssertEqual(kind(html), .invalidResponse(.html))
        // Without XML, a failed HTTP status says it.
        XCTAssertEqual(kind(reply("<html><body>Bad gateway</body></html>", status: 502)), .httpStatus(502))
    }

    func testGarbage() {
        XCTAssertEqual(kind(reply("terminate called after throwing an instance of 'std::runtime_error'")), .invalidResponse(.malformed))
    }

    func testXMLWithoutStatus() {
        let noStatus = reply("<root><gamesession>1</gamesession></root>")
        XCTAssertTrue(noStatus.parsed)
        XCTAssertNil(noStatus.statusCode)
        XCTAssertEqual(kind(noStatus), .invalidResponse(.noStatus))
    }

    func testBodyPreviewEscapesAndTruncates() {
        let preview = HostFailure.bodyPreview(Data("a\nb\u{1}".utf8) + Data(repeating: 0x41, count: 400))
        XCTAssertTrue(preview.hasPrefix(#"Body (404 bytes): a\nb\x01AAA"#), preview)
        XCTAssertTrue(preview.hasSuffix("…"))
    }

    // MARK: Status codes

    func testStatusCodeError() {
        let refused = reply(#"<root status_code="503" status_message="The host's encoder is busy"/>"#)
        XCTAssertEqual(refused.statusCode, 503)
        XCTAssertEqual(kind(refused), .sunshineStatus(code: 503, message: "The host's encoder is busy"))
        let failure = HostFailure.classify(refused, action: launch, host: host)
        XCTAssertEqual(failure.title, "Sunshine Refused the Request")
        XCTAssertEqual(failure.explanation, "Sunshine answered: “The host's encoder is busy” (code 503).")
        XCTAssertTrue(failure.details.contains("status_code: 503, status_message: The host's encoder is busy"), failure.details)
        XCTAssertTrue(failure.suggestsSunshineRestart)
        XCTAssertFalse(HostFailure.classify(reply(#"<root status_code="400" status_message="Bad"/>"#), action: launch, host: host).suggestsSunshineRestart)
    }

    func testStatusCodeWithoutMessage() {
        let failure = HostFailure.classify(reply(#"<root status_code="500"/>"#), action: launch, host: host)
        XCTAssertEqual(failure.kind, .sunshineStatus(code: 500, message: nil))
        XCTAssertEqual(failure.explanation, "Sunshine answered with error 500.")
    }

    func testUnauthorizedIsAPairingProblem() {
        XCTAssertEqual(kind(reply(#"<root status_code="401" status_message="The client is not authorized"/>"#, status: 401)), .notPaired)
        XCTAssertEqual(kind(reply("", status: 401)), .notPaired)
        XCTAssertFalse(HostFailure.classify(reply("", status: 401), action: launch, host: host).canRetry)
    }

    func testSuccessWithoutWhatIsNeeded() {
        let noSession = reply(#"<root status_code="200"><gamesession>0</gamesession></root>"#)
        XCTAssertEqual(kind(noSession, missing: "gamesession"), .incomplete("gamesession"))
        XCTAssertTrue(HostFailure.classify(noSession, action: launch, host: host, missing: "gamesession").details.contains("Missing: gamesession"))
    }

    // MARK: Network

    func testNetworkErrors() {
        func transport(_ code: Int) -> HostFailure.Kind {
            kind(GameStreamReply(request: "/launch", errorDomain: NSURLErrorDomain, errorCode: code, errorDescription: "x"))
        }
        XCTAssertEqual(transport(NSURLErrorTimedOut), .timeout)
        XCTAssertEqual(transport(NSURLErrorCannotConnectToHost), .unreachable)
        XCTAssertEqual(transport(NSURLErrorCannotFindHost), .unreachable)
        XCTAssertEqual(transport(NSURLErrorNotConnectedToInternet), .unreachable)
        XCTAssertEqual(transport(NSURLErrorServerCertificateUntrusted), .certificate)
        XCTAssertEqual(transport(NSURLErrorSecureConnectionFailed), .certificate)
        // Sunshine's handler crashed and closed the connection.
        XCTAssertEqual(transport(NSURLErrorNetworkConnectionLost), .invalidResponse(.dropped))
        XCTAssertEqual(transport(NSURLErrorCannotParseResponse), .invalidResponse(.malformed))

        let timeout = HostFailure.classify(GameStreamReply(request: "/launch", errorDomain: NSURLErrorDomain, errorCode: NSURLErrorTimedOut,
                                                           errorDescription: "The request timed out."), action: launch, host: host)
        XCTAssertEqual(timeout.title, "The PC Isn't Responding")
        XCTAssertTrue(timeout.explanation.hasPrefix("Mewenn didn't answer in time."))
        XCTAssertTrue(timeout.details.contains("Network error: NSURLErrorDomain -1001 — The request timed out."), timeout.details)
        XCTAssertFalse(timeout.details.contains("Body"), "no body without an answer")

        let certificate = HostFailure.classify(GameStreamReply(request: "/applist", errorDomain: NSURLErrorDomain,
                                                               errorCode: NSURLErrorServerCertificateUntrusted), action: .gameList, host: host)
        XCTAssertEqual(certificate.title, "Pairing Problem")
        XCTAssertFalse(certificate.canRetry)
        XCTAssertEqual(certificate.context, "Game list on Mewenn")
    }

    // MARK: Sunlight

    func testSunlightErrors() {
        let busy = HostFailure.classify(SunlightError.api(status: 409, code: "sunshine_busy", message: "Quelqu'un streame depuis ce PC."),
                                        action: .restartSunshine, host: host)
        XCTAssertEqual(busy.kind, .sunlight(status: 409, code: "sunshine_busy", message: "Quelqu'un streame depuis ce PC."))
        XCTAssertEqual(busy.title, "Sunlight Refused the Action")
        XCTAssertEqual(busy.explanation, "Quelqu'un streame depuis ce PC.", "Sunlight's localized message")
        XCTAssertEqual(busy.details, "HTTP status: 409\nSunlight code: sunshine_busy")
        XCTAssertTrue(busy.canRetry)

        let notInstalled = HostFailure.classify(SunlightError.api(status: 404, code: "not_installed", message: "Pas installé"),
                                                action: .launch("Hades"), host: host)
        XCTAssertFalse(notInstalled.canRetry)

        let unpaired = HostFailure.classify(SunlightError.unauthorized, action: .install("Hades"), host: host)
        XCTAssertEqual(unpaired.title, "Pairing Problem with Sunlight")
        XCTAssertFalse(unpaired.canRetry)

        let offline = HostFailure.classify(SunlightError.transport("Could not connect to the server."), action: .stop("Hades"), host: host)
        XCTAssertEqual(offline.kind, .sunlightUnreachable("Could not connect to the server."))
        XCTAssertEqual(offline.explanation, "Can't reach Sunlight on Mewenn: Could not connect to the server.")
        XCTAssertTrue(offline.canRetry)

        XCTAssertEqual(HostFailure.classify(SunlightError.decoding("x"), action: .update("Hades"), host: host).kind, .sunlightUnreadable)
        XCTAssertEqual(HostFailure.classify(SunlightError.certificateMismatch, action: .install("Hades"), host: host).kind,
                       .sunlightUnpaired(SunlightError.certificateMismatch.localizedDescription))
    }

    func testStreamStage() {
        let failure = HostFailure.streamStage("RTSP handshake", code: -1, action: .stream("Hades"), host: host)
        XCTAssertEqual(failure.title, "The Stream Couldn't Connect")
        XCTAssertEqual(failure.explanation, "The “RTSP handshake” step failed (error -1). Check the network and the PC's firewall, then try again.")
    }

    // MARK: Launch through a mocked HTTP layer

    private let goodServerInfo = """
    <?xml version="1.0" encoding="utf-8"?>
    <root status_code="200"><hostname>Mewenn</hostname><appversion>7.1.431.-1</appversion>\
    <PairStatus>1</PairStatus><state>SUNSHINE_SERVER_FREE</state></root>
    """

    /// Sends the request as HttpManager does, and captures the reply the same way.
    private func send(_ path: String) async -> GameStreamReply {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeSunshine.self]
        let session = URLSession(configuration: configuration)
        let url = URL(string: "https://pc.test:47984\(path)?uniqueid=0123456789ABCDEF")!
        do {
            let (data, response) = try await session.data(from: url)
            return .capture(request: GameStreamReply.path(of: url), data: data, response: response, error: nil)
        } catch {
            return .capture(request: GameStreamReply.path(of: url), data: nil, response: nil, error: error)
        }
    }

    /// StreamManager's steps: serverinfo (paired, with a state), then launch (a game session).
    private func launchHades() async -> HostFailure? {
        let serverInfo = await send("/serverinfo")
        if let failure = serverInfo.failure(expecting: ["PairStatus", "appversion", "state"]) {
            return failure.hostFailure(action: .connect, host: host)
        }
        if serverInfo.tags["PairStatus"] != "1" {
            return GameStreamFailure(reply: serverInfo, missing: nil, kind: .notPaired).hostFailure(action: .connect, host: host)
        }
        let reply = await send("/launch")
        return reply.failure(expecting: ["gamesession"], zeroFails: true)?.hostFailure(action: launch, host: host)
    }

    func testLaunchSucceeds() async {
        FakeSunshine.answer("/serverinfo", .body(200, goodServerInfo))
        FakeSunshine.answer("/launch", .body(200, #"<root status_code="200"><gamesession>1</gamesession><sessionUrl0>rtsp://pc.test:48010</sessionUrl0></root>"#))
        let failure = await launchHades()
        XCTAssertNil(failure)
    }

    func testLaunchWithEmptyBodySurfacesAnError() async throws {
        // The reported bug: serverinfo works, /launch throws in Sunshine and answers nothing.
        FakeSunshine.answer("/serverinfo", .body(200, goodServerInfo))
        FakeSunshine.answer("/launch", .body(200, ""))
        let failure = try XCTUnwrapAsync(await launchHades())
        XCTAssertEqual(failure.kind, .invalidResponse(.empty))
        XCTAssertEqual(failure.context, "Launching Hades on Mewenn")
        XCTAssertFalse(failure.title.isEmpty)
        XCTAssertFalse(failure.explanation.isEmpty)
    }

    func testEveryBrokenLaunchSurfacesAnError() async throws {
        FakeSunshine.answer("/serverinfo", .body(200, goodServerInfo))
        let cases: [(FakeSunshine.Answer, HostFailure.Kind)] = [
            (.body(200, #"<root status_code="200"><gamesess"#), .invalidResponse(.malformed)),
            (.body(500, "<html><body>Internal Server Error</body></html>"), .httpStatus(500)),
            (.body(200, #"<root status_code="400" status_message="Failed to start the specified application"/>"#),
             .sunshineStatus(code: 400, message: "Failed to start the specified application")),
            (.body(200, #"<root status_code="200"><gamesession>0</gamesession></root>"#), .incomplete("gamesession")),
            (.fail(.timedOut), .timeout),
            (.fail(.cannotConnectToHost), .unreachable),
            (.fail(.serverCertificateUntrusted), .certificate),
            (.fail(.networkConnectionLost), .invalidResponse(.dropped)),
        ]
        for (answer, expected) in cases {
            FakeSunshine.answer("/launch", answer)
            let failure = try XCTUnwrapAsync(await launchHades(), "\(answer)")
            XCTAssertEqual(failure.kind, expected, "\(answer)")
            XCTAssertFalse(failure.title.isEmpty)
            XCTAssertFalse(failure.explanation.isEmpty)
            XCTAssertTrue(failure.details.contains("Request: /launch"), failure.details)
        }
    }

    func testServerInfoFailures() async throws {
        FakeSunshine.answer("/serverinfo", .body(200, ""))
        let empty = try XCTUnwrapAsync(await launchHades())
        XCTAssertEqual(empty.kind, .invalidResponse(.empty))
        XCTAssertEqual(empty.context, "Connecting to the PC on Mewenn")

        FakeSunshine.answer("/serverinfo", .body(200, goodServerInfo.replacingOccurrences(of: "<PairStatus>1", with: "<PairStatus>0")))
        let unpaired = try XCTUnwrapAsync(await launchHades())
        XCTAssertEqual(unpaired.kind, .notPaired)
    }

    func testObjectiveCBridge() {
        let url = URL(string: "https://pc.test:47984/resume?uniqueid=x")!
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        let empty = GameStreamDiagnosis.capture(url: url, data: Data(), response: response, error: nil)
        let failure = GameStreamDiagnosis.failure(of: empty, request: "", missing: nil)
        XCTAssertEqual(failure.hostFailure(action: .resume("Hades"), host: host).kind, .invalidResponse(.empty))
        XCTAssertEqual(failure.reply.request, "/resume")
        XCTAssertFalse(failure.summary.isEmpty)
        XCTAssertFalse(failure.isOffline)
        // No reply at all (nil) still has a reason.
        XCTAssertFalse(GameStreamDiagnosis.failure(of: nil, request: "/launch", missing: nil).hostFailure(action: launch, host: host).title.isEmpty)
        // A 200 the caller found wanting.
        let zero = GameStreamDiagnosis.capture(url: url, data: Data(#"<root status_code="200"><resume>0</resume></root>"#.utf8), response: response, error: nil)
        XCTAssertEqual(GameStreamDiagnosis.failure(of: zero, request: "", missing: "resume").hostFailure(action: launch, host: host).kind, .incomplete("resume"))
        XCTAssertEqual(GameStreamDiagnosis.quitRefused(zero).hostFailure(action: .quit("Hades"), host: host).kind, .quitRefused)
        XCTAssertEqual(GameStreamDiagnosis.notPaired(zero).hostFailure(action: launch, host: host).kind, .notPaired)
        let offline = GameStreamDiagnosis.capture(url: url, data: nil, response: nil, error: URLError(.cannotConnectToHost))
        XCTAssertTrue(GameStreamDiagnosis.failure(of: offline, request: "", missing: nil).isOffline)
    }
}

/// XCTUnwrap for an async expression's value.
func XCTUnwrapAsync<T>(_ value: T?, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) throws -> T {
    try XCTUnwrap(value, message, file: file, line: line)
}
