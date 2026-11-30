//
//  GameStreamReply.swift
//  What a GameStream request to Sunshine got back (HTTP status, transport error, body, XML status), captured by
//  HttpManager for every request, and whether a launch, resume or serverinfo reply lets the stream go on.
//  Sunshine answers an empty or truncated body when a request's handler throws: Moonlight said nothing then.
//  Foundation only, so it's unit tested with a mocked HTTP layer.
//

import Foundation

extension GameStreamReply {
    /// Reads what NSURLSession's completion handler got.
    static func capture(request: String, data: Data?, response: URLResponse?, error: Error?) -> GameStreamReply {
        var reply = GameStreamReply(request: request)
        reply.httpStatus = (response as? HTTPURLResponse)?.statusCode
        if let error = error as NSError? {
            reply.errorDomain = error.domain
            reply.errorCode = error.code
            reply.errorDescription = error.localizedDescription
            return reply
        }
        reply.body = data ?? Data()
        let xml = GameStreamXML(data ?? Data())
        reply.parsed = xml.root != nil
        reply.parseError = xml.error
        reply.statusCode = xml.statusCode
        reply.statusMessage = xml.statusMessage
        reply.tags = xml.tags
        return reply
    }

    /// The path of a request's URL, such as "/launch".
    static func path(of url: URL?) -> String {
        url?.path.isEmpty == false ? url!.path : (url?.absoluteString ?? "?")
    }

    /// Nil when the reply lets the stream go on: status 200 with each tag present and, with `zeroFails`, not "0".
    /// Else what failed: nil `missing` for a failed request, else the tags missing.
    func failure(expecting expected: [String], zeroFails: Bool = false) -> GameStreamFailure? {
        guard errorCode == nil, parsed, statusCode == 200 else {
            return GameStreamFailure(reply: self, missing: nil)
        }
        let missing = expected.filter { tag in
            guard let value = tags[tag] else { return true }
            return zeroFails && (value.isEmpty || value == "0")
        }
        return missing.isEmpty ? nil : GameStreamFailure(reply: self, missing: missing.joined(separator: ", "))
    }
}

/// A GameStream reply that stops a launch, with what it lacked.
struct GameStreamFailure: Equatable {
    var reply: GameStreamReply
    var missing: String?
    /// What the reply means beyond its content: serverinfo saying this Mac isn't paired, a quit that didn't quit.
    var kind: HostFailure.Kind?

    func hostFailure(action: HostAction, host: String) -> HostFailure {
        var failure = HostFailure.classify(reply, action: action, host: host, missing: missing)
        if let kind {
            failure.kind = kind
        }
        return failure
    }
}

/// The root element's status attributes and the text of its children, as Sunshine's replies have them.
struct GameStreamXML {
    private(set) var root: String?
    private(set) var statusCode: Int?
    private(set) var statusMessage: String?
    private(set) var tags: [String: String] = [:]
    private(set) var error: String?

    init(_ data: Data) {
        guard !data.isEmpty else {
            error = String(localized: "empty body")
            return
        }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        if parser.parse(), let root = reader.root {
            self.root = root
            statusCode = reader.attributes["status_code"].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            statusMessage = reader.attributes["status_message"]
            tags = reader.tags
        } else {
            let line = parser.lineNumber
            let detail = parser.parserError?.localizedDescription ?? String(localized: "not XML")
            error = String(localized: "\(detail) (line \(String(line)))")
        }
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var root: String?
        var attributes: [String: String] = [:]
        var tags: [String: String] = [:]
        private var depth = 0
        private var current: String?
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            depth += 1
            if depth == 1 {
                root = name
                self.attributes = attributes
            } else if depth == 2 {
                current = name
                text = ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if depth == 2 {
                text += string
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if depth == 2, let current {
                // The last one wins, as in HttpResponse.
                tags[current] = text
                self.current = nil
            }
            depth -= 1
        }
    }
}

/// The reply of an Objective-C request (HttpManager), for StreamManager and the alerts.
@objc(GameStreamDiagnosis)
final class GameStreamDiagnosis: NSObject {
    let reply: GameStreamReply
    private(set) var failure: GameStreamFailure?

    init(reply: GameStreamReply, failure: GameStreamFailure? = nil) {
        self.reply = reply
        self.failure = failure
    }

    @objc static func capture(url: URL?, data: Data?, response: URLResponse?, error: Error?) -> GameStreamDiagnosis {
        GameStreamDiagnosis(reply: .capture(request: GameStreamReply.path(of: url), data: data, response: response, error: error))
    }

    /// The failure of a reply the caller found wanting: the request failed, or its reply lacked `missing`.
    /// Never nil, so a failure always has a reason, even without a reply.
    @objc static func failure(of diagnosis: GameStreamDiagnosis?, request: String, missing: String?) -> GameStreamDiagnosis {
        let reply = diagnosis?.reply ?? GameStreamReply(request: request.isEmpty ? "?" : request)
        let failed = reply.failure(expecting: [])
        return GameStreamDiagnosis(reply: reply, failure: failed ?? GameStreamFailure(reply: reply, missing: missing))
    }

    /// The PC can't be reached: the launcher shows it offline rather than an error.
    @objc var isOffline: Bool {
        switch hostFailure(action: .connect, host: "").kind {
        case .timeout, .unreachable: return true
        default: return false
        }
    }

    /// serverinfo answered, but this Mac isn't paired.
    @objc static func notPaired(_ diagnosis: GameStreamDiagnosis?) -> GameStreamDiagnosis {
        let reply = diagnosis?.reply ?? GameStreamReply(request: "/serverinfo")
        return GameStreamDiagnosis(reply: reply, failure: GameStreamFailure(reply: reply, missing: nil, kind: .notPaired))
    }

    /// The quit request succeeded, but the game still runs.
    @objc static func quitRefused(_ diagnosis: GameStreamDiagnosis?) -> GameStreamDiagnosis {
        let reply = diagnosis?.reply ?? GameStreamReply(request: "/cancel")
        return GameStreamDiagnosis(reply: reply, failure: GameStreamFailure(reply: reply, missing: nil, kind: .quitRefused))
    }

    /// A short line for logs and the old alerts, never nil.
    @objc var summary: String {
        let failure = self.failure ?? GameStreamFailure(reply: reply, missing: nil)
        let host = String(localized: "the PC")
        let described = failure.hostFailure(action: .connect, host: host)
        return "\(described.title) — \(reply.request)"
    }

    func hostFailure(action: HostAction, host: String) -> HostFailure {
        (failure ?? GameStreamFailure(reply: reply, missing: nil)).hostFailure(action: action, host: host)
    }
}
