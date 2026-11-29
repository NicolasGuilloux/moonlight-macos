//
//  ProbeTests.swift
//  Finding a paired host's Sunlight without Bonjour: the addresses asked, which answers are accepted (the
//  certificate Moonlight pinned for Sunshine, the same Sunshine id), the fallback when nothing answers, the
//  backoff, and no probe for hosts that aren't paired. The server is faked with FakeSunlight.
//

import XCTest

final class ProbeTests: XCTestCase {
    private let pinned = "5f1d2c3b4a5968778695a4b3c2d1e0f05f1d2c3b4a5968778695a4b3c2d1e0f0"
    private let other = "0000000000000000000000000000000000000000000000000000000000000001"
    private let sunshineID = "6A7E0000-AAAA-BBBB-CCCC-444455556666"

    override func setUp() {
        super.setUp()
        FakeSunlight.reset()
    }

    private func info(fingerprint: String? = nil, sunshineID: String?? = nil, features: [String] = ["sunshine_pairing"]) -> String {
        var fields = [#""name":"Gaming PC""#, #""id":"srv-1""#, #""fingerprint":"\#(fingerprint ?? pinned)""#,
                      #""features":[\#(features.map { "\"\($0)\"" }.joined(separator: ","))]"#]
        if let id = sunshineID ?? self.sunshineID {
            fields.append(#""sunshine_id":"\#(id)""#)
        }
        return "{" + fields.joined(separator: ",") + "}"
    }

    private func decodeInfo(_ json: String) throws -> SunlightInfo {
        try SunlightJSON.decoder().decode(SunlightInfo.self, from: Data(json.utf8))
    }

    private func target(addresses: [String] = ["192.168.2.4"], fingerprint: String?? = nil, offline: Bool = false) -> SunlightProbeTarget {
        SunlightProbeTarget(uuid: sunshineID, addresses: addresses, sunshineFingerprint: fingerprint ?? pinned, isOffline: offline)
    }

    // MARK: Candidates

    func testCandidatesFromTheHostsAddresses() {
        // Active, typed, local, external and IPv6, some with Sunshine's port, some the same machine twice.
        let addresses = ["192.168.2.4:47989", "192.168.2.4", "mewenn.local", "86.12.34.56", "[2a01:e0a:1::4]:47989", "fe80::1%en0"]
        let candidates = SunlightProbe.candidates(addresses: addresses, manual: nil)
        XCTAssertEqual(candidates, [
            SunlightEndpoint(host: "192.168.2.4"),
            SunlightEndpoint(host: "mewenn.local"),
            SunlightEndpoint(host: "86.12.34.56"),
            SunlightEndpoint(host: "2a01:e0a:1::4"),
            SunlightEndpoint(host: "fe80::1%en0"),
        ])
        XCTAssertTrue(candidates.allSatisfy { $0.port == 47900 }, "Sunlight's port, never Sunshine's")
    }

    func testManualAddressComesFirstAndSetsThePort() {
        let manual = SunlightEndpoint(host: "10.0.0.9", port: 48000)
        let candidates = SunlightProbe.candidates(addresses: ["192.168.2.4"], manual: manual)
        XCTAssertEqual(candidates, [manual, SunlightEndpoint(host: "192.168.2.4", port: 48000)])
    }

    func testSavedAddressIsTriedFirst() {
        let saved = SunlightEndpoint(host: "192.168.2.4")
        let candidates = SunlightProbe.candidates(addresses: ["2a01:e0a:1::4", "192.168.2.4"], manual: nil, saved: saved)
        XCTAssertEqual(candidates, [saved, SunlightEndpoint(host: "2a01:e0a:1::4")])
    }

    func testNoCandidateWithoutAddresses() {
        XCTAssertTrue(SunlightProbe.candidates(addresses: [], manual: nil).isEmpty)
        XCTAssertTrue(SunlightProbe.candidates(addresses: ["", "   "], manual: nil).isEmpty)
    }

    // MARK: Acceptance

    func testAcceptsTheSunshineCertificate() throws {
        XCTAssertTrue(SunlightProbe.accepts(try decodeInfo(info()), sunshineFingerprint: pinned, sunshineID: sunshineID))
        // Case and separators don't matter; the Sunshine id compares without case.
        let colons = stride(from: 0, to: pinned.count, by: 2).map { i -> String in
            let start = pinned.index(pinned.startIndex, offsetBy: i)
            return String(pinned[start..<pinned.index(start, offsetBy: 2)]).uppercased()
        }.joined(separator: ":")
        XCTAssertTrue(SunlightProbe.accepts(try decodeInfo(info(sunshineID: sunshineID.lowercased())), sunshineFingerprint: colons,
                                            sunshineID: sunshineID))
    }

    func testRejectsAnotherSunshineID() throws {
        let answer = try decodeInfo(info(sunshineID: "OTHER-SUNSHINE"))
        XCTAssertFalse(SunlightProbe.accepts(answer, sunshineFingerprint: pinned, sunshineID: sunshineID))
    }

    func testAcceptsWithoutSunshineID() throws {
        // Older servers don't say: the certificate alone proves it's the same machine.
        let answer = try decodeInfo(info(sunshineID: .some(nil)))
        XCTAssertNil(answer.sunshineId)
        XCTAssertTrue(SunlightProbe.accepts(answer, sunshineFingerprint: pinned, sunshineID: sunshineID))
    }

    func testRejectsAnotherCertificate() throws {
        // A Sunlight with its own certificate, or another machine at that address.
        XCTAssertFalse(SunlightProbe.accepts(try decodeInfo(info(fingerprint: other)), sunshineFingerprint: pinned, sunshineID: sunshineID))
        let noFingerprint = try decodeInfo(#"{"id":"srv-1","sunshine_id":"\#(sunshineID)"}"#)
        XCTAssertFalse(SunlightProbe.accepts(noFingerprint, sunshineFingerprint: pinned, sunshineID: sunshineID))
    }

    // MARK: Probing

    private func probe(_ candidates: [SunlightEndpoint], fingerprint: String? = nil) async -> SunlightProbe.Result? {
        await SunlightProbe.probe(candidates, sunshineFingerprint: fingerprint ?? pinned, sunshineID: sunshineID,
                                  timeout: 2, protocolClasses: [FakeSunlight.self])
    }

    func testFindsTheCompanionOnAnyOfTheHostsAddresses() async {
        FakeSunlight.silence(host: "192.168.2.4")
        FakeSunlight.reply(host: "10.0.0.4", "GET /v1/info", 200, info())
        let result = await probe([SunlightEndpoint(host: "192.168.2.4"), SunlightEndpoint(host: "10.0.0.4")])
        XCTAssertEqual(result?.endpoint, SunlightEndpoint(host: "10.0.0.4"))
        XCTAssertEqual(result?.info.has("sunshine_pairing"), true)
        XCTAssertEqual(Set(FakeSunlight.requests.compactMap { $0.url?.host }), ["192.168.2.4", "10.0.0.4"], "asked in parallel")
        XCTAssertTrue(FakeSunlight.requests.allSatisfy { $0.url?.port == 47900 && $0.url?.path == "/v1/info" })
    }

    func testPrefersTheFirstAddressThatAnswers() async {
        FakeSunlight.reply("GET /v1/info", 200, info())
        let result = await probe([SunlightEndpoint(host: "192.168.2.4"), SunlightEndpoint(host: "10.0.0.4")])
        XCTAssertEqual(result?.endpoint, SunlightEndpoint(host: "192.168.2.4"), "the same address each time")
    }

    func testIgnoresAnotherMachineAtOneOfTheAddresses() async {
        FakeSunlight.reply(host: "192.168.2.4", "GET /v1/info", 200, info(fingerprint: other))
        FakeSunlight.reply(host: "10.0.0.4", "GET /v1/info", 200, info(sunshineID: "OTHER-SUNSHINE"))
        let result = await probe([SunlightEndpoint(host: "192.168.2.4"), SunlightEndpoint(host: "10.0.0.4")])
        XCTAssertNil(result)
    }

    func testNothingAnswersFallsBackToSunshineQuickly() async {
        FakeSunlight.reset(offline: true)
        let start = Date()
        let result = await probe([SunlightEndpoint(host: "192.168.2.4"), SunlightEndpoint(host: "2a01:e0a:1::4")])
        XCTAssertNil(result)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.5)

        // A companion nobody found isn't connecting: the library shows Sunshine's apps at once.
        let phase = SunlightLibraryPhase(isPaired: false, isConnected: false, isConnecting: false, isUnreachable: false)
        var selector = LauncherLibrarySourceSelector()
        selector.hostChanged(phase: phase, at: Date())
        XCTAssertEqual(selector.source, .sunshine)
        XCTAssertNil(selector.deadline)
    }

    func testNoProbeWithoutTheSunshineCertificate() async {
        FakeSunlight.reply("GET /v1/info", 200, info())
        let result = await probe([SunlightEndpoint(host: "192.168.2.4")], fingerprint: "")
        XCTAssertNil(result)
        XCTAssertTrue(FakeSunlight.requests.isEmpty)
    }

    // MARK: When to probe

    func testNoProbeForUnpairedHosts() async throws {
        var schedule = SunlightProbeSchedule()
        let unpaired = target(fingerprint: .some(nil))
        for trigger in [SunlightProbeTrigger.launch, .foreground, .update, .retry] {
            XCTAssertFalse(schedule.shouldProbe(unpaired, trigger: trigger, at: Date()))
        }

        FakeSunlight.reply("GET /v1/info", 200, info())
        let prober = SunlightProber(timeout: 2, protocolClasses: [FakeSunlight.self])
        await MainActor.run { prober.update([unpaired]) }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(FakeSunlight.requests.isEmpty, "no request for a host Moonlight didn't pair")
        let found = await MainActor.run { prober.found }
        XCTAssertTrue(found.isEmpty)
    }

    func testProberFindsAPairedHostsCompanion() async throws {
        FakeSunlight.reply("GET /v1/info", 200, info())
        let prober = SunlightProber(timeout: 2, protocolClasses: [FakeSunlight.self])
        await MainActor.run { prober.update([target()]) }
        var found: SunlightProbe.Result?
        for _ in 0..<40 where found == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
            found = await MainActor.run { prober.found[sunshineID] }
        }
        XCTAssertEqual(found?.endpoint, SunlightEndpoint(host: "192.168.2.4"))
        XCTAssertEqual(found?.info.sunshineId, sunshineID)
    }

    func testBacksOffWhenNothingAnswers() {
        var schedule = SunlightProbeSchedule()
        let start = Date()
        XCTAssertTrue(schedule.shouldProbe(target(), trigger: .launch, at: start))
        XCTAssertFalse(schedule.shouldProbe(target(), trigger: .launch, at: start), "one probe at a time")
        XCTAssertEqual(schedule.finished(found: false), 10)
        XCTAssertTrue(schedule.shouldProbe(target(), trigger: .retry, at: start + 10))
        XCTAssertEqual(schedule.finished(found: false), 30)
        XCTAssertTrue(schedule.shouldProbe(target(), trigger: .retry, at: start + 40))
        XCTAssertNil(schedule.finished(found: false), "3 failures: no more retries")
        XCTAssertFalse(schedule.shouldProbe(target(), trigger: .retry, at: start + 100))
        XCTAssertFalse(schedule.shouldProbe(target(), trigger: .update, at: start + 100), "nothing changed")

        // Only events now.
        XCTAssertTrue(schedule.shouldProbe(target(addresses: ["192.168.2.5"]), trigger: .update, at: start + 110), "new address")
        _ = schedule.finished(found: false)
        XCTAssertTrue(schedule.shouldProbe(target(addresses: ["192.168.2.5"]), trigger: .foreground, at: start + 200))
        _ = schedule.finished(found: true)
        XCTAssertFalse(schedule.shouldProbe(target(addresses: ["192.168.2.5"]), trigger: .foreground, at: start + 210),
                       "the foreground at most every 30 s")
    }

    func testProbesWhenTheHostComesOnline() {
        var schedule = SunlightProbeSchedule()
        XCTAssertFalse(schedule.shouldProbe(target(offline: true), trigger: .launch, at: Date()), "offline: nothing to ask")
        XCTAssertFalse(schedule.shouldProbe(target(offline: true), trigger: .update, at: Date()))
        XCTAssertTrue(schedule.shouldProbe(target(), trigger: .update, at: Date()), "back online")
        XCTAssertNil(schedule.finished(found: true))
        XCTAssertFalse(schedule.shouldProbe(target(), trigger: .update, at: Date()), "still online, same addresses")
    }
}
