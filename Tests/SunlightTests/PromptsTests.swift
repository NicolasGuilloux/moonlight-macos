//
//  PromptsTests.swift
//  Provider prompts (feature `prompts`): a question such as where to install a Steam game. Decoding the
//  prompts and their events, showing the sheet on connect and on prompt.created, answering and cancelling,
//  closing when another device answered (or on our own 409), refusing a disabled option, and doing
//  nothing without the feature. The server is faked with FakeSunlight.
//

import XCTest

final class PromptsTests: XCTestCase {
    private let endpoint = SunlightEndpoint(host: "pc.test", port: 47900)

    override func setUp() {
        super.setUp()
        FakeSunlight.reset()
    }

    // MARK: Fixtures

    private func promptJSON(id: String = "p1", title: String = "Where to install Hades?", state: String = "open",
                            created: String = "2026-11-29T10:00:00Z") -> String {
        """
        {"id":"\(id)","provider":"steam","game_id":"1145360","game_name":"Hades","kind":"choice",
         "title":"\(title)","message":"Steam has two libraries.",
         "options":[
           {"id":"/home/steam/.local/share/Steam","label":"Internal SSD","detail":"412 GB free"},
           {"id":"/mnt/games","label":"Games","detail":"1.2 TB free","recommended":true},
           {"id":"/mnt/small","label":"Small","detail":"3 GB free","disabled":true,"disabled_reason":"Hades needs 15 GB"}
         ],
         "created_at":"\(created)","expires_at":"2026-11-29T10:10:00.123456789Z","state":"\(state)"}
        """
    }

    private func prompt(id: String = "p1", title: String = "Where to install Hades?", created: String = "2026-11-29T10:00:00Z") throws -> SunlightPrompt {
        try SunlightJSON.decoder().decode(SunlightPrompt.self, from: Data(promptJSON(id: id, title: title, created: created).utf8))
    }

    private func client() throws -> SunlightClient {
        try SunlightClient(endpoint: endpoint, fingerprint: nil, token: "token", protocolClasses: [FakeSunlight.self])
    }

    private func info(features: [String] = ["prompts"]) -> SunlightInfo {
        SunlightInfo(name: "Gaming PC", id: "srv-1", features: features)
    }

    private func event(_ type: String, _ data: String) -> SunlightEvent? {
        SunlightEvent(message: SSEMessage(event: type, data: #"{"id": 5, "type": "\#(type)", "time": "2026-11-29T10:00:00Z", "data": \#(data)}"#, id: "5"))
    }

    /// Prompts attached to the fake server, with the notes they give.
    private final class Harness {
        let prompts = SunlightPrompts()
        var notes: [SunlightPromptNote] = []
        var created: [String] = []

        init() {
            prompts.onNote = { [unowned self] in self.notes.append($0) }
            prompts.onCreated = { [unowned self] in self.created.append($0.id) }
        }
    }

    private func attached(features: [String] = ["prompts"], open: [String] = []) async throws -> Harness {
        FakeSunlight.reply("GET /v1/prompts", 200, #"{"prompts":[\#(open.joined(separator: ","))]}"#)
        let harness = await MainActor.run { Harness() }
        let client = try client()
        let info = info(features: features)
        await MainActor.run { harness.prompts.attach(client, info: info) }
        if features.contains("prompts") {
            await harness.prompts.reloadNow()
        }
        return harness
    }

    private func onMain<T>(_ body: @escaping @Sendable () -> T) async -> T {
        await MainActor.run(body: body)
    }

    private func body(of route: String) -> String? {
        guard let request = FakeSunlight.requests.last(where: { "\($0.httpMethod ?? "GET") \($0.url?.path ?? "")" == route }) else {
            return nil
        }
        if let data = request.httpBody {
            return String(decoding: data, as: UTF8.self)
        }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Decoding

    func testDecodesAPrompt() throws {
        let prompt = try prompt()
        XCTAssertEqual(prompt.id, "p1")
        XCTAssertEqual(prompt.promptKind, .choice)
        XCTAssertEqual(prompt.gameKey, SunlightGameKey(provider: "steam", id: "1145360"))
        XCTAssertEqual(prompt.gameName, "Hades")
        XCTAssertEqual(prompt.message, "Steam has two libraries.")
        XCTAssertTrue(prompt.isOpen)
        XCTAssertEqual(prompt.options.map(\.label), ["Internal SSD", "Games", "Small"], "the server's order is kept")
        XCTAssertEqual(prompt.options[0].detail, "412 GB free")
        XCTAssertTrue(prompt.options[1].isRecommended)
        XCTAssertTrue(prompt.options[2].isDisabled)
        XCTAssertEqual(prompt.options[2].disabledReason, "Hades needs 15 GB")
        XCTAssertNotNil(prompt.createdAt?.date)
        XCTAssertNotNil(prompt.expiresAt?.date, "Go's nanoseconds")
        XCTAssertEqual(prompt.defaultOption?.id, "/mnt/games", "the recommended option is chosen first")
    }

    func testDefaultOptionIsNeverDisabled() throws {
        let json = """
        {"id":"c1","provider":"custom","kind":"confirm","title":"Delete the save?","options":[
          {"id":"ok","label":"OK","recommended":true,"disabled":true},{"id":"cancel","label":"Cancel"}]}
        """
        let prompt = try SunlightJSON.decoder().decode(SunlightPrompt.self, from: Data(json.utf8))
        XCTAssertEqual(prompt.promptKind, .confirm)
        XCTAssertNil(prompt.gameKey)
        XCTAssertTrue(prompt.isOpen, "no state is open")
        XCTAssertEqual(prompt.defaultOption?.id, "cancel")
        // An unknown kind and missing optional fields still decode.
        let other = try SunlightJSON.decoder().decode(SunlightPrompt.self, from: Data(#"{"id":"x","provider":"p","kind":"slider","title":"T","options":[]}"#.utf8))
        XCTAssertEqual(other.promptKind, .unknown)
        XCTAssertNil(other.defaultOption)
    }

    func testDecodesPromptEvents() throws {
        guard case .promptCreated(let created)? = event("prompt.created", #"{"prompt": \#(promptJSON())}"#)?.kind else {
            return XCTFail("prompt.created")
        }
        XCTAssertEqual(created.id, "p1")
        XCTAssertEqual(created.options.count, 3)

        guard case .promptClosed(let closed)? = event("prompt.closed", #"{"id":"p1","state":"answered","answer":"/mnt/games"}"#)?.kind else {
            return XCTFail("prompt.closed")
        }
        XCTAssertEqual(closed, SunlightPromptClosure(id: "p1", state: "answered", answer: "/mnt/games"))

        guard case .promptClosed(let expired)? = event("prompt.closed", #"{"id":"p2","state":"expired"}"#)?.kind else {
            return XCTFail("prompt.closed without answer")
        }
        XCTAssertNil(expired.answer)
    }

    func testSnapshotCarriesTheOpenPrompts() async throws {
        guard case .snapshot(_, _, let prompts)? = event("snapshot", #"{"downloads":[],"sessions":[],"prompts":[\#(promptJSON())]}"#)?.kind else {
            return XCTFail("snapshot")
        }
        XCTAssertEqual(prompts?.map(\.id), ["p1"])
        guard case .snapshot(_, _, let older)? = event("snapshot", #"{"downloads":[],"sessions":[]}"#)?.kind else {
            return XCTFail("older snapshot")
        }
        XCTAssertNil(older, "a server without the feature")

        // Applied like GET /v1/prompts, and ignored without the feature.
        let harness = try await attached()
        let list = try XCTUnwrap(prompts)
        let without = try await attached(features: [])
        await onMain {
            harness.prompts.replaceAll(list)
            without.prompts.replaceAll(list)
        }
        let (shown, ignored) = await onMain { (harness.prompts.presentedID, without.prompts.open) }
        XCTAssertEqual(shown, "p1")
        XCTAssertTrue(ignored.isEmpty)
    }

    func testDownloadNamesItsPrompt() throws {
        let download = try SunlightJSON.decoder().decode(SunlightDownload.self, from: Data(#"{"provider":"steam","id":"1145360","name":"Hades","state":"install_requested","prompt_id":"p1"}"#.utf8))
        XCTAssertEqual(download.installState, .installRequested)
        XCTAssertEqual(download.promptId, "p1")
        let older = try SunlightJSON.decoder().decode(SunlightDownload.self, from: Data(#"{"provider":"steam","id":"1","state":"downloading"}"#.utf8))
        XCTAssertNil(older.promptId)
    }

    func testClientPaths() async throws {
        FakeSunlight.reply("GET /v1/prompts/p 1", 200, promptJSON(id: "p 1"))
        FakeSunlight.reply("POST /v1/prompts/p1/answer", 200, promptJSON(state: "answered"))
        FakeSunlight.reply("POST /v1/prompts/p1/cancel", 200, promptJSON(state: "cancelled"))
        let client = try client()
        let fetched = try await client.prompt("p 1")
        XCTAssertEqual(fetched.id, "p 1")
        let answered = try await client.answerPrompt("p1", option: "/mnt/games")
        XCTAssertEqual(answered?.state, "answered")
        XCTAssertEqual(body(of: "POST /v1/prompts/p1/answer"), #"{"option":"\/mnt\/games"}"#)
        try await client.cancelPrompt("p1")
        XCTAssertTrue(FakeSunlight.requested("POST /v1/prompts/p1/cancel"))
        XCTAssertEqual(FakeSunlight.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer token")
    }

    // MARK: Showing

    func testSheetShowsTheOpenPromptsOnConnect() async throws {
        let harness = try await attached(open: [promptJSON(id: "late", created: "2026-11-29T10:05:00Z"),
                                                promptJSON(id: "early", created: "2026-11-29T10:00:00Z")])
        XCTAssertTrue(FakeSunlight.requested("GET /v1/prompts"))
        let (ids, presented, enabled) = await onMain { (harness.prompts.open.map(\.id), harness.prompts.presentedID, harness.prompts.isEnabled) }
        XCTAssertTrue(enabled)
        XCTAssertEqual(ids, ["early", "late"], "oldest first")
        XCTAssertEqual(presented, "early")
        XCTAssertTrue(harness.created.isEmpty, "only events notify")
    }

    func testSheetShowsOnPromptCreated() async throws {
        let harness = try await attached()
        let first = try prompt(id: "p1")
        let second = try prompt(id: "p2", title: "Where to install Celeste?")
        await onMain {
            XCTAssertNil(harness.prompts.presented)
            harness.prompts.received(first)
            XCTAssertEqual(harness.prompts.presented?.id, "p1")
            // A second one waits for the first.
            harness.prompts.received(second)
            XCTAssertEqual(harness.prompts.presentedID, "p1")
            // The same prompt again (stream and GET racing) isn't added twice.
            harness.prompts.received(first)
            XCTAssertEqual(harness.prompts.open.map(\.id), ["p1", "p2"])
        }
        XCTAssertEqual(harness.created, ["p1", "p2"])
        // A prompt that arrives already closed isn't shown.
        var expired = try prompt(id: "p3")
        expired.state = "expired"
        let closed = expired
        await onMain { harness.prompts.received(closed) }
        let count = await onMain { harness.prompts.open.count }
        XCTAssertEqual(count, 2)
    }

    func testPromptsOfAGameAndItsDownload() async throws {
        let harness = try await attached(open: [promptJSON()])
        let key = SunlightGameKey(provider: "steam", id: "1145360")
        let download = SunlightDownload(provider: "steam", id: "1145360", name: "Hades", state: "install_requested", promptId: "p1")
        await onMain {
            XCTAssertEqual(harness.prompts.prompt(for: key)?.id, "p1")
            XCTAssertEqual(harness.prompts.prompt(for: SunlightGameKey(provider: "other", id: "9"), download: download)?.id, "p1",
                           "the download's prompt_id")
            XCTAssertNil(harness.prompts.prompt(for: SunlightGameKey(provider: "steam", id: "620")))
        }
    }

    func testLaterHidesThePromptUntilItIsOpenedAgain() async throws {
        let harness = try await attached(open: [promptJSON(id: "p1", created: "2026-11-29T10:00:00Z"),
                                                promptJSON(id: "p2", created: "2026-11-29T10:01:00Z")])
        await onMain {
            harness.prompts.later()
            XCTAssertEqual(harness.prompts.presentedID, "p2", "the next one")
            harness.prompts.later()
            XCTAssertNil(harness.prompts.presentedID)
            XCTAssertEqual(harness.prompts.open.count, 2, "still waiting on the PC")
            // From the game's page.
            harness.prompts.present("p1")
            XCTAssertEqual(harness.prompts.presentedID, "p1")
        }
        XCTAssertFalse(FakeSunlight.requested("POST /v1/prompts/p1/cancel"))
    }

    // MARK: Answering

    func testAnswerSendsTheOptionAndCloses() async throws {
        FakeSunlight.reply("POST /v1/prompts/p1/answer", 200, promptJSON(state: "answered"))
        let harness = try await attached(open: [promptJSON()])
        let outcome = await harness.prompts.answer("p1", option: "/mnt/games")
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(body(of: "POST /v1/prompts/p1/answer"), #"{"option":"\/mnt\/games"}"#)
        // Our own answer's prompt.closed follows: no note.
        await onMain { harness.prompts.closed(SunlightPromptClosure(id: "p1", state: "answered", answer: "/mnt/games")) }
        let (open, presented, busy) = await onMain { (harness.prompts.open, harness.prompts.presentedID, harness.prompts.busyID) }
        XCTAssertTrue(open.isEmpty)
        XCTAssertNil(presented)
        XCTAssertNil(busy)
        XCTAssertTrue(harness.notes.isEmpty)
    }

    func testCancelAbortsTheOperation() async throws {
        FakeSunlight.reply("POST /v1/prompts/p1/cancel", 200, promptJSON(state: "cancelled"))
        let harness = try await attached(open: [promptJSON()])
        let outcome = await harness.prompts.cancel("p1")
        XCTAssertEqual(outcome, .done)
        XCTAssertTrue(FakeSunlight.requested("POST /v1/prompts/p1/cancel"))
        XCTAssertFalse(FakeSunlight.requested("POST /v1/prompts/p1/answer"))
        let open = await onMain { harness.prompts.open }
        XCTAssertTrue(open.isEmpty)
        XCTAssertTrue(harness.notes.isEmpty)
    }

    func testFailedAnswerKeepsThePromptWithTheError() async throws {
        FakeSunlight.reply("POST /v1/prompts/p1/answer", 500, #"{"error":{"code":"internal","message":"Steam isn't running"}}"#)
        let harness = try await attached(open: [promptJSON()])
        let outcome = await harness.prompts.answer("p1", option: "/mnt/games")
        XCTAssertEqual(outcome, .failed("Steam isn't running"))
        let (presented, error, busy) = await onMain { (harness.prompts.presentedID, harness.prompts.errors["p1"], harness.prompts.busyID) }
        XCTAssertEqual(presented, "p1")
        XCTAssertEqual(error, "Steam isn't running")
        XCTAssertNil(busy)
    }

    // MARK: Closed elsewhere

    func testAnsweredElsewhereClosesWithANote() async throws {
        let harness = try await attached(open: [promptJSON()])
        await onMain { harness.prompts.closed(SunlightPromptClosure(id: "p1", state: "answered", answer: "/mnt/games")) }
        let presented = await onMain { harness.prompts.presentedID }
        XCTAssertNil(presented)
        XCTAssertEqual(harness.notes, [.answeredElsewhere("Where to install Hades?")])
    }

    func testExpiredAndCancelledElsewhereClose() async throws {
        let harness = try await attached(open: [promptJSON(id: "p1"), promptJSON(id: "p2", title: "Where to install Celeste?")])
        await onMain {
            harness.prompts.closed(SunlightPromptClosure(id: "p1", state: "expired"))
            XCTAssertEqual(harness.prompts.presentedID, "p2", "the next one shows")
            harness.prompts.closed(SunlightPromptClosure(id: "p2", state: "cancelled"))
            // Unknown prompts are ignored.
            harness.prompts.closed(SunlightPromptClosure(id: "zzz", state: "answered"))
        }
        XCTAssertEqual(harness.notes, [.expired("Where to install Hades?"), .cancelledElsewhere("Where to install Celeste?")])
    }

    func testConflictMeansAnsweredElsewhere() async throws {
        FakeSunlight.reply("POST /v1/prompts/p1/answer", 409, #"{"error":{"code":"prompt_closed","message":"This prompt is closed"}}"#)
        FakeSunlight.reply("GET /v1/prompts/p1", 200, promptJSON(state: "answered"))
        let harness = try await attached(open: [promptJSON()])
        let outcome = await harness.prompts.answer("p1", option: "/mnt/games")
        XCTAssertEqual(outcome, .closed)
        let (open, busy, errors) = await onMain { (harness.prompts.open, harness.prompts.busyID, harness.prompts.errors) }
        XCTAssertTrue(open.isEmpty, "closed gracefully, no error left in a sheet")
        XCTAssertNil(busy)
        XCTAssertTrue(errors.isEmpty)
        XCTAssertEqual(harness.notes, [.answeredElsewhere("Where to install Hades?")])
    }

    func testConflictOnCancelAndAPromptTheServerForgot() async throws {
        FakeSunlight.reply("POST /v1/prompts/p1/cancel", 409, #"{"error":{"code":"prompt_closed","message":"closed"}}"#)
        FakeSunlight.reply("GET /v1/prompts/p1", 200, promptJSON(state: "expired"))
        FakeSunlight.reply("POST /v1/prompts/p2/answer", 404, #"{"error":{"code":"prompt_not_found","message":"gone"}}"#)
        let harness = try await attached(open: [promptJSON(id: "p1"), promptJSON(id: "p2", title: "Where to install Celeste?")])
        let cancelled = await harness.prompts.cancel("p1")
        let answered = await harness.prompts.answer("p2", option: "/mnt/games")
        XCTAssertEqual(cancelled, .closed)
        XCTAssertEqual(answered, .closed)
        XCTAssertEqual(harness.notes, [.expired("Where to install Hades?"), .closed("Where to install Celeste?")])
    }

    // MARK: Disabled options

    func testDisabledOptionCannotBeChosen() async throws {
        let harness = try await attached(open: [promptJSON()])
        let disabled = await harness.prompts.answer("p1", option: "/mnt/small")
        let unknown = await harness.prompts.answer("p1", option: "/nowhere")
        XCTAssertEqual(disabled, .invalidOption)
        XCTAssertEqual(unknown, .invalidOption)
        XCTAssertFalse(FakeSunlight.requested("POST /v1/prompts/p1/answer"), "never sent")
        let presented = await onMain { harness.prompts.presentedID }
        XCTAssertEqual(presented, "p1")
    }

    func testOptionRefusedByTheServerRefreshesThePrompt() async throws {
        FakeSunlight.reply("POST /v1/prompts/p1/answer", 400, #"{"error":{"code":"invalid_option","message":"Not enough space on Games"}}"#)
        // Meanwhile the disk filled up: the server now disables it.
        FakeSunlight.reply("GET /v1/prompts/p1", 200, promptJSON().replacingOccurrences(of: #""recommended":true"#, with: #""disabled":true,"disabled_reason":"Full""#))
        let harness = try await attached(open: [promptJSON()])
        let outcome = await harness.prompts.answer("p1", option: "/mnt/games")
        XCTAssertEqual(outcome, .invalidOption)
        let (prompt, error) = await onMain { (harness.prompts.presented, harness.prompts.errors["p1"]) }
        XCTAssertEqual(error, "Not enough space on Games")
        XCTAssertEqual(prompt?.option("/mnt/games")?.isDisabled, true)
        XCTAssertEqual(prompt?.defaultOption?.id, "/home/steam/.local/share/Steam")
        XCTAssertTrue(harness.notes.isEmpty)
    }

    // MARK: Without the feature

    func testNothingChangesWithoutTheFeature() async throws {
        let harness = try await attached(features: ["activity", "shortcuts"], open: [promptJSON()])
        let first = try prompt()
        await onMain {
            harness.prompts.received(first)
            harness.prompts.closed(SunlightPromptClosure(id: "p1", state: "answered"))
            harness.prompts.reload()
        }
        let outcome = await harness.prompts.answer("p1", option: "/mnt/games")
        let cancel = await harness.prompts.cancel("p1")
        XCTAssertEqual(outcome, .unavailable)
        XCTAssertEqual(cancel, .unavailable)
        try await Task.sleep(nanoseconds: 100_000_000)
        let (enabled, open, presented) = await onMain { (harness.prompts.isEnabled, harness.prompts.open, harness.prompts.presentedID) }
        XCTAssertFalse(enabled)
        XCTAssertTrue(open.isEmpty)
        XCTAssertNil(presented)
        XCTAssertTrue(FakeSunlight.requests.isEmpty, "not even GET /v1/prompts")
        XCTAssertTrue(harness.notes.isEmpty)
        XCTAssertTrue(harness.created.isEmpty)
    }

    func testDisconnectForgetsThePrompts() async throws {
        let harness = try await attached(open: [promptJSON()])
        await onMain {
            harness.prompts.detach()
            XCTAssertFalse(harness.prompts.isEnabled)
            XCTAssertTrue(harness.prompts.open.isEmpty)
            XCTAssertNil(harness.prompts.presentedID)
        }
    }
}
