//
//  SunshineHealthTests.swift
//  Sunlight's view of Sunshine and its restart (`sunshine_restart`): GET /v1/sunshine in each state, POST
//  /v1/sunshine/restart and its errors (409 sunshine_busy and sunshine_restarting, 501), the `sunshine.status` and
//  `sunshine.restarted` events, and when the Mac offers the restart. Payloads as the contract describes them.
//

import XCTest

final class SunshineHealthTests: XCTestCase {
    private let endpoint = SunlightEndpoint(host: "pc.test", port: 47900)

    override func setUp() {
        super.setUp()
        FakeSunlight.reset()
    }

    private func client() throws -> SunlightClient {
        try SunlightClient(endpoint: endpoint, fingerprint: nil, token: "token", protocolClasses: [FakeSunlight.self])
    }

    private func status(_ json: String) throws -> SunshineStatus {
        try SunlightJSON.decoder().decode(SunshineStatus.self, from: Data(json.utf8))
    }

    private func event(_ type: String, _ data: String) throws -> SunlightEvent.Kind {
        try XCTUnwrap(SunlightEvent(message: SSEMessage(event: type, data: #"{"id": 40, "type": "\#(type)", "data": \#(data)}"#, id: "40"))).kind
    }

    // MARK: Decoding

    func testEachState() throws {
        let ok = try status(#"{"state":"ok","reason":"Sunshine répond.","reason_code":"ok","can_restart":true}"#)
        XCTAssertEqual(ok.state, .ok)
        XCTAssertEqual(ok.canRestart, true)

        let unhealthy = try status("""
        {"state":"unhealthy","reason":"Sunshine renvoie des réponses invalides.","reason_code":"malformed_xml",
         "last_error_at":"2026-11-30T15:51:07.123456789Z","can_restart":true}
        """)
        XCTAssertEqual(unhealthy.state, .unhealthy)
        XCTAssertEqual(unhealthy.reasonCode, "malformed_xml")
        XCTAssertNotNil(unhealthy.lastErrorAt?.date)

        let busy = try status("""
        {"state":"unhealthy","reason":"x","reason_code":"malformed_xml","can_restart":false,
         "busy_reason":"Un stream est en cours depuis l'iPhone.","busy_code":"streaming"}
        """)
        XCTAssertEqual(busy.canRestart, false)
        XCTAssertEqual(busy.busyReason, "Un stream est en cours depuis l'iPhone.")
        XCTAssertEqual(busy.busyCode, "streaming")

        // As Mewenn answers (Sunlight 3ec3300).
        XCTAssertEqual(try status(#"{"state":"ok","reason":"Sunshine fonctionne.","reason_code":"ok","can_restart":true}"#),
                       SunshineStatus(state: .ok, reason: "Sunshine fonctionne.", reasonCode: "ok", canRestart: true))
        XCTAssertEqual(try status(#"{"state":"down","reason":"Sunshine ne tourne pas.","can_restart":true}"#).state, .down)
        XCTAssertEqual(try status(#"{"state":"restarting","can_restart":false}"#).state, .restarting)
        XCTAssertEqual(try status(#"{"state":"exploded"}"#).state, .unknown, "a future state")
        XCTAssertEqual(try status(#"{"state":"ok","last_error_at":"yesterday"}"#).state, .ok, "a bad date doesn't fail")
    }

    func testEvents() throws {
        guard case .sunshineStatus(let status) = try event("sunshine.status",
                                                           #"{"state":"unhealthy","reason":"Réponses invalides","reason_code":"malformed_xml","can_restart":true}"#) else {
            return XCTFail("not a status")
        }
        XCTAssertEqual(status.state, .unhealthy)
        XCTAssertEqual(status.reason, "Réponses invalides")

        guard case .sunshineRestarted(let done) = try event("sunshine.restarted", #"{"ok":true}"#) else { return XCTFail() }
        XCTAssertEqual(done, SunshineRestarted(ok: true, error: nil))
        guard case .sunshineRestarted(let failed) = try event("sunshine.restarted", #"{"ok":false,"error":"Le service n'a pas redémarré."}"#) else { return XCTFail() }
        XCTAssertEqual(failed, SunshineRestarted(ok: false, error: "Le service n'a pas redémarré."))
    }

    // MARK: State

    func testHealthFollowsStatusAndEvents() throws {
        let health = SunshineHealth()
        XCTAssertFalse(health.isUnwell)
        health.setEnabled(true)
        health.apply(try status(#"{"state":"unhealthy","reason":"x","can_restart":false,"busy_reason":"Un stream est en cours.","busy_code":"streaming"}"#))
        XCTAssertTrue(health.isUnwell)
        // The event doesn't say whether it can restart: the last answer holds.
        health.apply(SunshineStatus(state: .down, reason: "Arrêté"))
        XCTAssertEqual(health.status?.state, .down)
        XCTAssertEqual(health.status?.canRestart, false)
        XCTAssertEqual(health.status?.busyReason, "Un stream est en cours.")
        XCTAssertTrue(health.isUnwell)

        health.apply(SunshineStatus(state: .restarting))
        XCTAssertEqual(health.restart, .restarting)
        XCTAssertFalse(health.isUnwell)
        health.apply(SunshineStatus(state: .ok))
        XCTAssertEqual(health.restart, .succeeded)
        health.acknowledgeRestart()
        XCTAssertEqual(health.restart, .idle)

        health.beginRestart()
        health.apply(SunshineRestarted(ok: false, error: "Échec"))
        XCTAssertEqual(health.restart, .failed("Échec"))
        // A late status saying it's restarting doesn't undo the result.
        health.apply(SunshineStatus(state: .restarting))
        XCTAssertEqual(health.restart, .failed("Échec"))
        health.acknowledgeRestart()
        // Restarted from another device.
        health.apply(SunshineStatus(state: .restarting))
        XCTAssertEqual(health.restart, .restarting)

        health.setEnabled(false)
        XCTAssertNil(health.status)
        XCTAssertFalse(health.isUnwell)
    }

    func testAvailability() {
        func availability(_ status: SunshineStatus?, enabled: Bool = true, restart: SunshineHealth.Restart = .idle,
                          streaming: Bool = false) -> SunshineRestartAvailability {
            SunshineHealth.availability(enabled: enabled, status: status, restart: restart, isStreaming: streaming)
        }
        XCTAssertEqual(availability(SunshineStatus(state: .unhealthy, canRestart: true), enabled: false), .unsupported)
        XCTAssertFalse(SunshineRestartAvailability.unsupported.isOffered)
        XCTAssertEqual(availability(SunshineStatus(state: .unhealthy, canRestart: true)), .available)
        XCTAssertTrue(SunshineRestartAvailability.available.isEnabled)
        XCTAssertEqual(availability(nil), .available, "before GET /v1/sunshine answers, the server decides")
        // Never while this Mac streams (the server refuses too).
        XCTAssertEqual(availability(SunshineStatus(state: .unhealthy, canRestart: true), streaming: true), .streaming)
        XCTAssertNotNil(SunshineRestartAvailability.streaming.reason)
        let busy = availability(SunshineStatus(state: .ok, canRestart: false, busyReason: "Une app tourne sur le PC."))
        XCTAssertEqual(busy, .busy("Une app tourne sur le PC."))
        XCTAssertEqual(busy.reason, "Une app tourne sur le PC.")
        XCTAssertFalse(busy.isEnabled)
        XCTAssertTrue(busy.isOffered)
        XCTAssertEqual(availability(SunshineStatus(state: .restarting)), .restarting)
        XCTAssertEqual(availability(SunshineStatus(state: .ok, canRestart: true), restart: .restarting), .restarting)
    }

    // MARK: Requests

    func testStatusRequest() async throws {
        FakeSunlight.reply("GET /v1/sunshine", 200, #"{"state":"unhealthy","reason":"Réponses invalides","reason_code":"malformed_xml","can_restart":true}"#)
        let status = try await client().sunshineStatus()
        XCTAssertEqual(status.state, .unhealthy)
        let request = try XCTUnwrap(FakeSunlight.requests.last)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
    }

    func testSunshineNotFoundDisablesTheRestart() async throws {
        FakeSunlight.reply("GET /v1/sunshine", 501, #"{"error":{"code":"not_supported","message":"Sunshine est introuvable sur ce PC."}}"#)
        let health = SunshineHealth()
        health.setEnabled(true)
        do {
            _ = try await client().sunshineStatus()
            XCTFail("should throw")
        } catch {
            health.apply(.failure(error))
        }
        XCTAssertFalse(health.isEnabled)
        XCTAssertEqual(health.availability(isStreaming: false), .unsupported)
        // Another error (the network) keeps it.
        health.setEnabled(true)
        health.apply(.failure(SunlightError.transport("offline")))
        XCTAssertTrue(health.isEnabled)
    }

    func testFinalReasonAndBusyCodes() throws {
        // As Sunlight 3ec3300 sends them: the 'Property tree is empty' bug, and a busy Sunshine app.
        let bug = try status(#"{"state":"unhealthy","reason":"Sunshine plante sur les requêtes (« Property tree is empty »).","reason_code":"internal_error","can_restart":false,"busy_reason":"Une app Sunshine tourne.","busy_code":"sunshine_app"}"#)
        XCTAssertEqual(bug.reasonCode, "internal_error")
        XCTAssertEqual(bug.busyCode, "sunshine_app")
        let health = SunshineHealth()
        health.setEnabled(true)
        health.apply(bug)
        XCTAssertEqual(health.availability(isStreaming: false), .busy("Une app Sunshine tourne."))
        // sunshine.status carries the whole object: a later one that can restart replaces the busy reason.
        guard case .sunshineStatus(let event) = try event("sunshine.status", #"{"state":"unhealthy","reason":"x","reason_code":"bad_answer","can_restart":true}"#) else { return XCTFail() }
        health.apply(event)
        XCTAssertEqual(health.availability(isStreaming: false), .available)
    }

    func testBusyErrorEnvelope() async throws {
        FakeSunlight.reply("POST /v1/sunshine/restart", 409,
                           #"{"error":{"code":"sunshine_busy","message":"Un jeu tourne sur le PC.","busy_code":"game_running"}}"#)
        do {
            _ = try await client().restartSunshine()
            XCTFail("should throw")
        } catch let error as SunlightError {
            XCTAssertEqual(error, .api(status: 409, code: "sunshine_busy", message: "Un jeu tourne sur le PC."))
        }
    }

    @MainActor
    func testRestartSucceeds() async throws {
        FakeSunlight.reply("POST /v1/sunshine/restart", 202, #"{"state":"restarting"}"#)
        FakeSunlight.reply("GET /v1/sunshine", 200, #"{"state":"ok","can_restart":true}"#)
        let health = SunshineHealth()
        health.setEnabled(true)
        try await health.performRestart(with: client(), poll: 0.01, timeout: 2)
        XCTAssertEqual(health.restart, .succeeded)
        XCTAssertEqual(health.status?.state, .ok)
        XCTAssertTrue(FakeSunlight.requested("POST /v1/sunshine/restart"))
    }

    @MainActor
    func testRestartEndsWithTheEvent() async throws {
        FakeSunlight.reply("POST /v1/sunshine/restart", 202, #"{"state":"restarting"}"#)
        FakeSunlight.reply("GET /v1/sunshine", 200, #"{"state":"restarting","can_restart":false}"#)
        let health = SunshineHealth()
        health.setEnabled(true)
        let client = try client()
        let restart = Task { try await health.performRestart(with: client, poll: 0.02, timeout: 5) }
        try await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(health.restart, .restarting)
        health.apply(SunshineRestarted(ok: true, error: nil))
        try await restart.value
        XCTAssertEqual(health.restart, .succeeded)
    }

    @MainActor
    func testRestartFailureEvent() async throws {
        FakeSunlight.reply("POST /v1/sunshine/restart", 202, #"{"state":"restarting"}"#)
        FakeSunlight.reply("GET /v1/sunshine", 200, #"{"state":"restarting"}"#)
        let health = SunshineHealth()
        health.setEnabled(true)
        let client = try client()
        let restart = Task { try await health.performRestart(with: client, poll: 0.02, timeout: 5) }
        try await Task.sleep(nanoseconds: 60_000_000)
        health.apply(SunshineRestarted(ok: false, error: "Le service n'a pas redémarré."))
        do {
            try await restart.value
            XCTFail("should throw")
        } catch let error as SunlightError {
            XCTAssertEqual(error.localizedDescription, "Le service n'a pas redémarré.")
        }
    }

    @MainActor
    func testRestartTimesOut() async throws {
        FakeSunlight.reply("POST /v1/sunshine/restart", 202, #"{"state":"restarting"}"#)
        FakeSunlight.reply("GET /v1/sunshine", 200, #"{"state":"down"}"#)
        let health = SunshineHealth()
        health.setEnabled(true)
        do {
            try await health.performRestart(with: client(), poll: 0.01, timeout: 0.1)
            XCTFail("should throw")
        } catch let error as SunlightError {
            XCTAssertEqual(error.code, "timeout")
        }
        guard case .failed = health.restart else { return XCTFail("\(health.restart)") }
    }

    @MainActor
    func testRestartRefusedWhileBusy() async throws {
        FakeSunlight.reply("POST /v1/sunshine/restart", 409,
                           #"{"error":{"code":"sunshine_busy","message":"Quelqu'un streame depuis ce PC : Sunshine ne peut pas redémarrer."}}"#)
        let health = SunshineHealth()
        health.setEnabled(true)
        do {
            try await health.performRestart(with: client(), poll: 0.01, timeout: 1)
            XCTFail("should throw")
        } catch let error as SunlightError {
            XCTAssertEqual(error.code, "sunshine_busy")
            let failure = HostFailure.classify(error, action: .restartSunshine, host: "Mewenn")
            XCTAssertEqual(failure.explanation, "Quelqu'un streame depuis ce PC : Sunshine ne peut pas redémarrer.")
            XCTAssertEqual(failure.context, "Restarting Sunshine on Mewenn")
        }
        XCTAssertEqual(health.restart, .failed("Quelqu'un streame depuis ce PC : Sunshine ne peut pas redémarrer."))
        XCTAssertFalse(FakeSunlight.requested("GET /v1/sunshine"), "no wait after a refusal")
    }

    @MainActor
    func testRestartAlreadyInProgressWaits() async throws {
        FakeSunlight.reply("POST /v1/sunshine/restart", 409, #"{"error":{"code":"sunshine_restarting","message":"Déjà en cours."}}"#)
        FakeSunlight.reply("GET /v1/sunshine", 200, #"{"state":"ok","can_restart":true}"#)
        let health = SunshineHealth()
        health.setEnabled(true)
        try await health.performRestart(with: client(), poll: 0.01, timeout: 2)
        XCTAssertEqual(health.restart, .succeeded)
    }

    @MainActor
    func testRestartNotSupported() async throws {
        FakeSunlight.reply("POST /v1/sunshine/restart", 501, #"{"error":{"code":"not_supported","message":"Pas sur ce système."}}"#)
        let health = SunshineHealth()
        health.setEnabled(true)
        do {
            try await health.performRestart(with: client(), poll: 0.01, timeout: 1)
            XCTFail("should throw")
        } catch let error as SunlightError {
            XCTAssertEqual(error.code, "not_supported")
            XCTAssertEqual(error.status, 501)
        }
    }
}
