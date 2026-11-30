//
//  HostFailure.swift
//  Why a request to the host failed, said for the user: Sunshine's GameStream requests (serverinfo, applist,
//  launch, resume, cancel, pairing) and Sunlight's API. The popups and banners show its title and explanation,
//  the action and the host, and the technical details. Foundation only, so it's unit tested.
//

import Foundation

/// What the user (or the launcher) was doing when the request failed.
enum HostAction: Equatable {
    case launch(String)
    case resume(String)
    case quit(String)
    case gameList
    case connect
    case pair
    /// The stream's connection, after Sunshine started the game.
    case stream(String)
    case install(String)
    case uninstall(String)
    case cancelInstall(String)
    case pauseDownload(String)
    case resumeDownload(String)
    case update(String)
    case stop(String)
    case change(String)
    case restartSunshine

    var label: String {
        switch self {
        case .launch(let game): return String(localized: "Launching \(game)")
        case .resume(let game): return String(localized: "Resuming \(game)")
        case .quit(let game): return String(localized: "Quitting \(game)")
        case .gameList: return String(localized: "Game list")
        case .connect: return String(localized: "Connecting to the PC")
        case .pair: return String(localized: "Pairing")
        case .stream(let game): return String(localized: "Streaming \(game)")
        case .install(let game): return String(localized: "Installing \(game)")
        case .uninstall(let game): return String(localized: "Uninstalling \(game)")
        case .cancelInstall(let game): return String(localized: "Cancelling the download of \(game)")
        case .pauseDownload(let game): return String(localized: "Pausing the download of \(game)")
        case .resumeDownload(let game): return String(localized: "Resuming the download of \(game)")
        case .update(let game): return String(localized: "Updating \(game)")
        case .stop(let game): return String(localized: "Stopping \(game)")
        case .change(let game): return String(localized: "Changing \(game)")
        case .restartSunshine: return String(localized: "Restarting Sunshine")
        }
    }

    /// The game the action is about, to start it again.
    var game: String? {
        switch self {
        case .launch(let game), .resume(let game), .stream(let game): return game
        default: return nil
        }
    }
}

/// What a GameStream request got back, as HttpManager saw it.
struct GameStreamReply: Equatable {
    /// The request's path, such as "/launch".
    var request: String
    /// The HTTP status; nil when no HTTP answer came.
    var httpStatus: Int?
    /// The transport error (NSURLErrorDomain…), when the request didn't complete.
    var errorDomain: String?
    var errorCode: Int?
    var errorDescription: String?
    var body: Data?
    /// The XML had a root element.
    var parsed: Bool
    /// The root's `status_code`; nil when it has none.
    var statusCode: Int?
    var statusMessage: String?
    /// The parser's message when the body isn't XML.
    var parseError: String?
    /// The text of the root's children, such as `gamesession`.
    var tags: [String: String] = [:]

    init(request: String, httpStatus: Int? = nil, errorDomain: String? = nil, errorCode: Int? = nil,
         errorDescription: String? = nil, body: Data? = nil, parsed: Bool = false, statusCode: Int? = nil,
         statusMessage: String? = nil, parseError: String? = nil) {
        self.request = request
        self.httpStatus = httpStatus
        self.errorDomain = errorDomain
        self.errorCode = errorCode
        self.errorDescription = errorDescription
        self.body = body
        self.parsed = parsed
        self.statusCode = statusCode
        self.statusMessage = statusMessage
        self.parseError = parseError
    }
}

struct HostFailure: Equatable {
    enum InvalidReason: Equatable {
        case empty
        case malformed
        /// An HTML page instead of XML, such as a proxy's or a web server's error page.
        case html
        /// The XML has no `status_code`.
        case noStatus
        /// Sunshine closed the connection without answering.
        case dropped
    }

    enum Kind: Equatable {
        /// An empty or malformed answer: Sunshine's C++ exceptions answer this way.
        case invalidResponse(InvalidReason)
        /// The XML's `status_code` isn't 200.
        case sunshineStatus(code: Int, message: String?)
        /// An HTTP error without XML.
        case httpStatus(Int)
        case timeout
        case unreachable
        /// The certificate doesn't match, or Sunshine doesn't accept this Mac's.
        case certificate
        case notPaired
        /// A 200 without what the request needs, such as a game session of 0.
        case incomplete(String)
        /// The quit request succeeded but the game still runs: started by another device.
        case quitRefused
        /// A connection stage of the stream failed, with its error code.
        case streamStage(String, Int)
        /// The game ended before it was on screen: Sunlight's localized error (Steam not responding...), if any.
        case gameDidNotStart(SunlightLaunchFailure)
        case sunlight(status: Int, code: String, message: String)
        case sunlightUnpaired(String)
        case sunlightUnreachable(String)
        case sunlightUnreadable
        /// A message without more to classify.
        case other(String)
    }

    var action: HostAction
    var host: String
    var kind: Kind
    /// The technical details: the request, the HTTP status, the error, the first bytes of the body.
    var details: String

    // MARK: Texts

    var title: String {
        switch kind {
        case .invalidResponse: return String(localized: "Sunshine Sent an Invalid Response")
        case .sunshineStatus: return String(localized: "Sunshine Refused the Request")
        case .httpStatus: return String(localized: "Sunshine Returned an Error")
        case .timeout: return String(localized: "The PC Isn't Responding")
        case .unreachable: return String(localized: "Can't Reach the PC")
        case .certificate, .notPaired: return String(localized: "Pairing Problem")
        case .incomplete: return String(localized: "Incomplete Response from Sunshine")
        case .quitRefused: return String(localized: "The Game Is Still Running")
        case .streamStage: return String(localized: "The Stream Couldn't Connect")
        case .gameDidNotStart(let failure):
            // A launch that failed didn't start; a game that exited or vanished closed.
            return failure.isFailed ? String(localized: "The Game Didn't Start") : String(localized: "The Game Closed")
        case .sunlight: return String(localized: "Sunlight Refused the Action")
        case .sunlightUnpaired: return String(localized: "Pairing Problem with Sunlight")
        case .sunlightUnreachable: return String(localized: "Can't Reach Sunlight")
        case .sunlightUnreadable: return String(localized: "Unreadable Response from Sunlight")
        case .other: return String(localized: "Something Went Wrong")
        }
    }

    var explanation: String {
        switch kind {
        case .invalidResponse:
            return String(localized: "This is a bug in Sunshine on the PC: restart Sunshine (or the PC), then try again.")
        case .sunshineStatus(let code, let message):
            if let message, !message.isEmpty {
                return String(localized: "Sunshine answered: “\(message)” (code \(String(code))).")
            }
            return String(localized: "Sunshine answered with error \(String(code)).")
        case .httpStatus(let status):
            let reason = HTTPURLResponse.localizedString(forStatusCode: status)
            return String(localized: "HTTP error \(String(status)) (\(reason)). If it persists, restart Sunshine on the PC.")
        case .timeout:
            return String(localized: "\(host) didn't answer in time. Check that it's on and that Sunshine runs, then try again.")
        case .unreachable:
            return String(localized: "Can't connect to \(host). Check that it's on, on the same network, and that Sunshine runs.")
        case .certificate:
            return String(localized: "\(host)'s certificate changed, or Sunshine no longer accepts this Mac. Remove the PC, then pair it again.")
        case .notPaired:
            return String(localized: "This Mac isn't paired with \(host). Pair it, then try again.")
        case .incomplete:
            return String(localized: "Sunshine answered without what's needed to go on. Try again; if it persists, restart Sunshine on the PC.")
        case .quitRefused:
            return String(localized: "If this game was started from another device, quit it from that device.")
        case .streamStage(let stage, let code):
            return String(localized: "The “\(stage)” step failed (error \(String(code))). Check the network and the PC's firewall, then try again.")
        case .gameDidNotStart(let failure):
            if let message = failure.message {
                return message
            }
            if failure.isFailed {
                return String(localized: "Sunlight couldn't start the game on \(host). Try again.")
            }
            return failure.afterShowStream ? String(localized: "The game closed on \(host) right after it started.")
                                           : String(localized: "The game closed on \(host) before it appeared on screen.")
        case .sunlight(_, _, let message):
            return message
        case .sunlightUnpaired(let message):
            return message
        case .sunlightUnreachable(let message):
            return String(localized: "Can't reach Sunlight on \(host): \(message)")
        case .sunlightUnreadable:
            return String(localized: "Sunlight sent an answer this version can't read. Update Moonshine or Sunlight.")
        case .other(let message):
            return message
        }
    }

    /// The action and the host, such as "Starting Hades on Mewenn".
    var context: String {
        String(localized: "\(action.label) on \(host)")
    }

    /// Trying again may help.
    var canRetry: Bool {
        switch kind {
        case .certificate, .notPaired, .quitRefused, .sunlightUnpaired, .sunlightUnreadable:
            return false
        case .sunlight(let status, let code, _):
            return status >= 500 || status == 409 || code == "timeout"
        default:
            return true
        }
    }

    /// Sunshine itself misbehaves, so restarting it may help (offered when Sunlight can).
    var suggestsSunshineRestart: Bool {
        switch kind {
        case .invalidResponse, .incomplete, .timeout:
            return true
        case .httpStatus(let status):
            return status >= 500
        case .sunshineStatus(let code, _):
            return code >= 500
        default:
            return false
        }
    }

    // MARK: Classification

    /// Classifies a GameStream reply that failed. `missing`: what a reply with status 200 lacked.
    static func classify(_ reply: GameStreamReply, action: HostAction, host: String, missing: String? = nil) -> HostFailure {
        HostFailure(action: action, host: host, kind: kind(of: reply, missing: missing), details: details(of: reply, missing: missing))
    }

    static func kind(of reply: GameStreamReply, missing: String?) -> Kind {
        if let code = reply.errorCode, reply.errorDomain == NSURLErrorDomain {
            return transportKind(code)
        }
        if let code = reply.errorCode, reply.errorDomain != nil {
            // A POSIX or other error: no answer.
            return code == Int(ETIMEDOUT) ? .timeout : .unreachable
        }
        if reply.parsed, let code = reply.statusCode {
            if code == 401 {
                return .notPaired
            }
            if code != 200 {
                return .sunshineStatus(code: code, message: reply.statusMessage)
            }
            if let missing {
                return .incomplete(missing)
            }
            return .invalidResponse(.malformed)
        }
        if let status = reply.httpStatus, !(200..<300).contains(status) {
            return status == 401 || status == 403 ? .notPaired : .httpStatus(status)
        }
        let reason = invalidReason(of: reply.body)
        if reply.parsed {
            // An HTML page can be well-formed XML.
            return .invalidResponse(reason == .html ? .html : .noStatus)
        }
        return .invalidResponse(reason)
    }

    static func invalidReason(of body: Data?) -> InvalidReason {
        guard let body, let text = String(data: body, encoding: .utf8) ?? String(data: body, encoding: .isoLatin1) else {
            return .empty
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return .empty
        }
        let lowered = trimmed.prefix(64).lowercased()
        if lowered.hasPrefix("<!doctype html") || lowered.hasPrefix("<html") {
            return .html
        }
        return .malformed
    }

    /// NSURLError codes.
    static func transportKind(_ code: Int) -> Kind {
        switch code {
        case NSURLErrorTimedOut:
            return .timeout
        case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot,
             NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected, NSURLErrorClientCertificateRequired,
             NSURLErrorSecureConnectionFailed:
            return .certificate
        case NSURLErrorNetworkConnectionLost:
            // Sunshine closed the connection: a crash of the request's handler.
            return .invalidResponse(.dropped)
        case NSURLErrorBadServerResponse, NSURLErrorCannotParseResponse, NSURLErrorZeroByteResource,
             NSURLErrorCannotDecodeContentData, NSURLErrorCannotDecodeRawData:
            return .invalidResponse(.malformed)
        default:
            return .unreachable
        }
    }

    static func details(of reply: GameStreamReply, missing: String?) -> String {
        var lines = [String(localized: "Request: \(reply.request)")]
        if let status = reply.httpStatus {
            lines.append(String(localized: "HTTP status: \(String(status))"))
        }
        if let code = reply.errorCode {
            lines.append(String(localized: "Network error: \(reply.errorDomain ?? "") \(String(code)) — \(reply.errorDescription ?? "")"))
        }
        if reply.parsed {
            let code = reply.statusCode.map { String($0) } ?? "—"
            lines.append("status_code: \(code)" + (reply.statusMessage.map { ", status_message: \($0)" } ?? ""))
        } else if reply.errorCode == nil {
            lines.append(String(localized: "XML error: \(reply.parseError ?? String(localized: "the body isn't XML"))"))
        }
        if let missing {
            lines.append(String(localized: "Missing: \(missing)"))
        }
        if reply.errorCode == nil {
            lines.append(bodyPreview(reply.body))
        }
        return lines.joined(separator: "\n")
    }

    /// The size of the body and its first bytes, control characters escaped.
    static func bodyPreview(_ body: Data?, limit: Int = 300) -> String {
        guard let body, !body.isEmpty else {
            return String(localized: "Body: empty")
        }
        let head = body.prefix(limit)
        let text = String(decoding: head, as: UTF8.self)
        let escaped = text.unicodeScalars.map { scalar -> String in
            switch scalar {
            case "\n": return "\\n"
            case "\r": return "\\r"
            case "\t": return "\\t"
            default: return scalar.value < 0x20 || scalar.value == 0x7F ? String(format: "\\x%02X", scalar.value) : String(scalar)
            }
        }.joined()
        let more = body.count > limit ? "…" : ""
        return String(localized: "Body (\(String(body.count)) bytes): \(escaped)\(more)")
    }

    // MARK: Sunlight

    static func classify(_ error: Error, action: HostAction, host: String) -> HostFailure {
        guard let error = error as? SunlightError else {
            return HostFailure(action: action, host: host, kind: .other(error.localizedDescription),
                               details: String(describing: error))
        }
        let kind: Kind
        var details: [String] = []
        switch error {
        case .api(let status, let code, let message):
            kind = .sunlight(status: status, code: code, message: message)
            details.append(String(localized: "HTTP status: \(String(status))"))
            details.append(String(localized: "Sunlight code: \(code)"))
        case .unauthorized:
            kind = .sunlightUnpaired(error.localizedDescription)
            details.append(String(localized: "HTTP status: 401"))
        case .certificateMismatch:
            kind = .sunlightUnpaired(error.localizedDescription)
            details.append(String(localized: "The certificate doesn't match the pinned one."))
        case .transport(let message):
            kind = .sunlightUnreachable(message)
            details.append(String(localized: "Network error: \(message)"))
        case .decoding(let message):
            kind = .sunlightUnreadable
            details.append(String(localized: "Decoding error: \(message)"))
        case .invalidAddress:
            kind = .sunlightUnreachable(error.localizedDescription)
        }
        return HostFailure(action: action, host: host, kind: kind, details: details.joined(separator: "\n"))
    }

    /// A game that ended before it was on screen, while the loading screen waited for it.
    static func gameDidNotStart(_ failure: SunlightLaunchFailure, action: HostAction, host: String) -> HostFailure {
        var details: [String] = []
        if let code = failure.code {
            details.append(String(localized: "Sunlight code: \(code)"))
        }
        details.append(String(localized: "End: \(failure.endReason ?? String(localized: "session gone without game.stopped"))"))
        if failure.afterShowStream {
            details.append(String(localized: "The stream was shown with Show Stream before the end."))
        }
        if let exitCode = failure.exitCode {
            details.append(String(localized: "Exit code: \(String(exitCode))"))
        }
        return HostFailure(action: action, host: host, kind: .gameDidNotStart(failure), details: details.joined(separator: "\n"))
    }

    /// A connection stage of the stream that failed.
    static func streamStage(_ stage: String, code: Int, action: HostAction, host: String) -> HostFailure {
        HostFailure(action: action, host: host, kind: .streamStage(stage, code),
                    details: String(localized: "Stage: \(stage)\nError: \(String(code))"))
    }
}
