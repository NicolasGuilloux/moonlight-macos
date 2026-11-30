//
//  SunshineHealth.swift
//  Sunshine's health as Sunlight sees it, and Sunlight's restart of Sunshine (`sunshine_restart`): GET /v1/sunshine,
//  POST /v1/sunshine/restart, and the `sunshine.status` and `sunshine.restarted` events. Foundation only, so
//  it's unit tested.
//

import Combine
import Foundation

/// GET /v1/sunshine, and the `sunshine.status` event (without the busy fields).
struct SunshineStatus: Decodable, Equatable {
    enum State: String, Equatable {
        case ok
        /// Sunshine runs but fails requests, such as answers that aren't XML.
        case unhealthy
        case down
        case restarting
        case unknown
    }

    var state: State
    /// Why, in the language of the request's Accept-Language.
    var reason: String?
    var reasonCode: String?
    var lastErrorAt: SunlightDate?
    /// Nil in events, which don't say: the last known value then holds.
    var canRestart: Bool?
    /// Why it can't restart now, such as a stream in progress.
    var busyReason: String?
    var busyCode: String?

    init(state: State, reason: String? = nil, reasonCode: String? = nil, canRestart: Bool? = nil,
         busyReason: String? = nil, busyCode: String? = nil) {
        self.state = state
        self.reason = reason
        self.reasonCode = reasonCode
        self.canRestart = canRestart
        self.busyReason = busyReason
        self.busyCode = busyCode
    }

    private enum CodingKeys: String, CodingKey {
        case state, reason, reasonCode, lastErrorAt, canRestart, busyReason, busyCode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let state = try container.decodeIfPresent(String.self, forKey: .state) ?? ""
        self.state = State(rawValue: state) ?? .unknown
        reason = try? container.decodeIfPresent(String.self, forKey: .reason)
        reasonCode = try? container.decodeIfPresent(String.self, forKey: .reasonCode)
        lastErrorAt = try? container.decodeIfPresent(SunlightDate.self, forKey: .lastErrorAt)
        canRestart = try? container.decodeIfPresent(Bool.self, forKey: .canRestart)
        busyReason = try? container.decodeIfPresent(String.self, forKey: .busyReason)
        busyCode = try? container.decodeIfPresent(String.self, forKey: .busyCode)
    }

    /// Keeps what an event doesn't say (the busy fields) from the last full status.
    func merged(into previous: SunshineStatus?) -> SunshineStatus {
        var merged = self
        if merged.canRestart == nil {
            merged.canRestart = previous?.canRestart
            merged.busyReason = merged.busyReason ?? previous?.busyReason
            merged.busyCode = merged.busyCode ?? previous?.busyCode
        }
        return merged
    }
}

/// The `sunshine.restarted` event.
struct SunshineRestarted: Decodable, Equatable {
    var ok: Bool
    var error: String?
}

/// Whether the Mac can ask Sunlight to restart Sunshine now.
enum SunshineRestartAvailability: Equatable {
    /// The server doesn't have `sunshine_restart`, or Sunlight isn't connected.
    case unsupported
    /// This Mac streams from the PC.
    case streaming
    /// Sunlight said it can't: someone streams, or an app runs. The text is Sunlight's.
    case busy(String)
    case restarting
    case available

    var isOffered: Bool {
        self != .unsupported
    }

    var isEnabled: Bool {
        self == .available
    }

    /// Why the button is disabled.
    var reason: String? {
        switch self {
        case .streaming:
            return String(localized: "Sunshine can't restart while this Mac streams.")
        case .busy(let reason):
            return reason
        case .restarting:
            return String(localized: "Sunshine is restarting…")
        case .unsupported, .available:
            return nil
        }
    }
}

final class SunshineHealth: ObservableObject {
    static let feature = "sunshine_restart"

    enum Restart: Equatable {
        case idle
        case restarting
        case succeeded
        case failed(String)
    }

    @Published private(set) var isEnabled = false
    @Published private(set) var status: SunshineStatus?
    @Published private(set) var restart: Restart = .idle

    /// Sunlight connected with `sunshine_restart`, or not.
    func setEnabled(_ enabled: Bool) {
        if isEnabled != enabled {
            isEnabled = enabled
        }
        if !enabled {
            status = nil
            restart = .idle
        }
    }

    func apply(_ status: SunshineStatus) {
        let merged = status.merged(into: self.status)
        if merged != self.status {
            self.status = merged
        }
        if merged.state == .restarting, restart == .idle {
            // Restarted from another device. A late status doesn't undo the end of this Mac's restart.
            restart = .restarting
        } else if merged.state == .ok, restart == .restarting {
            restart = .succeeded
        }
    }

    /// GET /v1/sunshine's answer: 501 when Sunlight doesn't find Sunshine, which leaves the restart unavailable.
    func apply(_ result: Result<SunshineStatus, Error>) {
        switch result {
        case .success(let status):
            apply(status)
        case .failure(let error):
            if (error as? SunlightError)?.status == 501 {
                setEnabled(false)
            }
        }
    }

    func apply(_ restarted: SunshineRestarted) {
        restart = restarted.ok ? .succeeded : .failed(restarted.error ?? String(localized: "Sunshine didn't restart."))
        if restarted.ok, var status {
            status.state = .ok
            self.status = status
        }
    }

    func beginRestart() {
        restart = .restarting
        if var status {
            status.state = .restarting
            self.status = status
        }
    }

    func failRestart(_ message: String) {
        restart = .failed(message)
    }

    /// Back to idle once the result was shown.
    func acknowledgeRestart() {
        if restart != .restarting {
            restart = .idle
        }
    }

    /// Sunshine runs but misbehaves, or is down: worth a banner.
    var isUnwell: Bool {
        guard isEnabled, let state = status?.state else { return false }
        return state == .unhealthy || state == .down
    }

    func availability(isStreaming: Bool) -> SunshineRestartAvailability {
        Self.availability(enabled: isEnabled, status: status, restart: restart, isStreaming: isStreaming)
    }

    static func availability(enabled: Bool, status: SunshineStatus?, restart: Restart, isStreaming: Bool) -> SunshineRestartAvailability {
        guard enabled else { return .unsupported }
        if restart == .restarting || status?.state == .restarting {
            return .restarting
        }
        if isStreaming {
            return .streaming
        }
        if status?.canRestart == false {
            return .busy(status?.busyReason ?? String(localized: "Sunlight can't restart Sunshine right now."))
        }
        return .available
    }

    // MARK: Restarting

    /// Asks Sunlight to restart Sunshine, then waits until Sunshine is back (`sunshine.restarted`, or GET
    /// /v1/sunshine saying `ok`). Throws Sunlight's error (409 `sunshine_busy`…), or when Sunshine isn't back
    /// in time.
    @MainActor
    func performRestart(with client: SunlightClient, poll: TimeInterval = 2, timeout: TimeInterval = 90) async throws {
        beginRestart()
        do {
            let answer = try await client.restartSunshine()
            apply(answer)
            if restart != .restarting {
                beginRestart()
            }
        } catch let error as SunlightError where error.code == "sunshine_restarting" {
            // Already restarting, from another device: wait for it.
        } catch {
            failRestart(error.localizedDescription)
            throw error
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: UInt64(poll * 1_000_000_000))
            switch restart {
            case .succeeded:
                return
            case .failed(let message):
                throw SunlightError.api(status: 500, code: "sunshine_restart_failed", message: message)
            case .idle, .restarting:
                break
            }
            if let status = try? await client.sunshineStatus() {
                // `sunshine.restarted` may have come while the request waited.
                switch restart {
                case .succeeded:
                    return
                case .failed(let message):
                    throw SunlightError.api(status: 500, code: "sunshine_restart_failed", message: message)
                case .idle, .restarting:
                    break
                }
                apply(status)
                if status.state == .ok {
                    restart = .succeeded
                    return
                }
            }
        }
        let message = String(localized: "Sunshine isn't back after the restart. Check the PC.")
        failRestart(message)
        throw SunlightError.api(status: 504, code: "timeout", message: message)
    }
}
