//
//  SunlightPairing.swift
//  Moonlight for macOS
//
//  Pairing with Sunlight, as a state machine: the Mac shows a PIN and asks to pair (POST /v1/pair),
//  the PC's owner approves the PIN (`sunlight pair approve <PIN>` or Sunlight's web UI), and the Mac
//  polls GET /v1/pair/{id} until it gets its token. Foundation only, and free of I/O, so it's tested.
//

import Foundation

struct SunlightPairing: Equatable {
    enum Failure: Equatable {
        /// Not approved within the request's lifetime (5 minutes), or its token not fetched in time.
        case expired
        /// The PC's owner rejected the request.
        case denied
        /// The request is gone, and an older server doesn't say why: expired or rejected.
        case gone
        /// Five requests are already waiting on the PC.
        case tooManyRequests
        /// The certificate changed between the first contact and the approval.
        case certificateMismatch
        case server(String)
        case network(String)
    }

    enum Phase: Equatable {
        case idle
        /// Sending the request, with the PIN shown.
        case requesting(pin: String)
        /// Waiting for the PC's owner to approve the PIN.
        case waiting(pin: String, pairID: String, expiresAt: Date)
        case approved(token: String, fingerprint: String?, serverID: String?)
        case failed(Failure)
        case cancelled
    }

    /// How long a request waits for approval when the server doesn't say.
    static let defaultLifetime: TimeInterval = 5 * 60
    /// Polling errors in a row tolerated before giving up, such as Wi-Fi dropping for a moment.
    static let maxPollFailures = 5

    private(set) var phase: Phase = .idle
    private var pollFailures = 0
    /// The fingerprint the TLS layer saw, which the server's answers must match.
    private var presentedFingerprint: String?

    var pin: String? {
        switch phase {
        case .requesting(let pin), .waiting(let pin, _, _): return pin
        default: return nil
        }
    }

    var isActive: Bool {
        switch phase {
        case .requesting, .waiting: return true
        default: return false
        }
    }

    /// A random PIN of `digits` digits (Sunlight accepts 4 to 8).
    static func makePIN(digits: Int = 4) -> String {
        (0..<digits).map { _ in String(Int.random(in: 0...9)) }.joined()
    }

    mutating func start(pin: String) {
        pollFailures = 0
        presentedFingerprint = nil
        phase = .requesting(pin: pin)
    }

    /// The server accepted the request. `presentedFingerprint` is the certificate seen by the connection.
    mutating func requestAccepted(_ response: SunlightPairStart, presentedFingerprint: String?, now: Date = Date()) {
        guard case .requesting(let pin) = phase else { return }
        self.presentedFingerprint = presentedFingerprint?.lowercased()
        if let announced = response.fingerprint?.lowercased(), let presented = self.presentedFingerprint, announced != presented {
            phase = .failed(.certificateMismatch)
            return
        }
        let expiresAt = response.expiresAt?.date ?? now.addingTimeInterval(Self.defaultLifetime)
        phase = .waiting(pin: pin, pairID: response.pairId, expiresAt: expiresAt)
    }

    mutating func requestFailed(_ error: SunlightError) {
        guard case .requesting = phase else { return }
        switch error {
        case .api(let status, let code, let message):
            phase = .failed(status == 429 || code == "too_many_requests" ? .tooManyRequests : .server(message))
        case .certificateMismatch:
            phase = .failed(.certificateMismatch)
        default:
            phase = .failed(.network(error.localizedDescription))
        }
    }

    mutating func statusReceived(_ status: SunlightPairStatus) {
        guard case .waiting = phase else { return }
        pollFailures = 0
        switch status.status {
        case "approved":
            guard let token = status.token, !token.isEmpty else {
                phase = .failed(.server(String(localized: "Sunlight approved the pairing without sending a token.")))
                return
            }
            let fingerprint = status.fingerprint?.lowercased() ?? presentedFingerprint
            if let fingerprint, let presented = presentedFingerprint, fingerprint != presented {
                phase = .failed(.certificateMismatch)
                return
            }
            phase = .approved(token: token, fingerprint: fingerprint, serverID: status.serverId)
        case "pending":
            break
        case "denied":
            phase = .failed(.denied)
        case "expired":
            phase = .failed(.expired)
        default:
            // A status added later: the request is over.
            phase = .failed(.gone)
        }
    }

    mutating func pollFailed(_ error: SunlightError) {
        guard case .waiting = phase else { return }
        switch error {
        case .api(404, let code, _):
            // Newer servers say why the request is gone (feature `pair_denied`); older ones answer not_found.
            switch code {
            case "pair_denied": phase = .failed(.denied)
            case "pair_expired": phase = .failed(.expired)
            default: phase = .failed(.gone)
            }
        case .certificateMismatch:
            phase = .failed(.certificateMismatch)
        default:
            pollFailures += 1
            if pollFailures >= Self.maxPollFailures {
                phase = .failed(.network(error.localizedDescription))
            }
        }
    }

    /// Gives up once the request expired.
    mutating func tick(now: Date = Date()) {
        if case .waiting(_, _, let expiresAt) = phase, now >= expiresAt {
            phase = .failed(.expired)
        }
    }

    /// The request to withdraw on the server (DELETE /v1/pair/{id}), when one is waiting.
    var pendingPairID: String? {
        if case .waiting(_, let pairID, _) = phase {
            return pairID
        }
        return nil
    }

    mutating func cancel() {
        if isActive {
            phase = .cancelled
        }
    }

    mutating func reset() {
        phase = .idle
        pollFailures = 0
        presentedFingerprint = nil
    }
}

extension SunlightPairing.Failure {
    var message: String {
        switch self {
        case .expired:
            return String(localized: "The PIN expired before it was approved on the PC. Try again with a new PIN.")
        case .denied:
            return String(localized: "The pairing was refused on the PC.")
        case .gone:
            return String(localized: "The PIN wasn't approved in time, or it was rejected on the PC.")
        case .tooManyRequests:
            return String(localized: "Too many devices are waiting to pair. Approve or reject them on the PC, then try again.")
        case .certificateMismatch:
            return String(localized: "The PC's certificate changed during pairing. Try again.")
        case .server(let message), .network(let message):
            return message
        }
    }
}
