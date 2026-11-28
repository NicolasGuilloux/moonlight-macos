//
//  SunlightEventStream.swift
//  Moonlight for macOS
//
//  Server-Sent Events: a parser for the text/event-stream format, and the connection to
//  `GET /v1/events`, reopened with a growing delay when it drops. Foundation only.
//

import Foundation

/// One dispatched event of a text/event-stream.
struct SSEMessage: Equatable {
    var event: String
    var data: String
    var id: String?
}

/// Parses a text/event-stream, as specified by the WHATWG HTML standard: fields `event`, `data`
/// (several lines joined with newlines), `id` and `retry`; comments start with a colon; an empty
/// line dispatches. Lines end with LF, CR or CRLF, even split across chunks.
struct SSEParser {
    private var line: [UInt8] = []
    private var lastWasCR = false
    private var event = ""
    private var data: [String] = []
    private var hasData = false
    /// The last event id seen, sent back as Last-Event-ID when reconnecting.
    private(set) var lastEventID: String?
    /// The reconnection delay the server asked for, in milliseconds.
    private(set) var retry: Int?

    mutating func feed<S: Sequence>(_ bytes: S) -> [SSEMessage] where S.Element == UInt8 {
        var messages: [SSEMessage] = []
        for byte in bytes {
            if let message = feed(byte) {
                messages.append(message)
            }
        }
        return messages
    }

    mutating func feed(_ text: String) -> [SSEMessage] {
        feed(Array(text.utf8))
    }

    mutating func feed(_ byte: UInt8) -> SSEMessage? {
        switch byte {
        case 0x0A where lastWasCR:
            // The LF of a CRLF: the line already ended at the CR.
            lastWasCR = false
            return nil
        case 0x0A, 0x0D:
            lastWasCR = byte == 0x0D
            let finished = line
            line.removeAll(keepingCapacity: true)
            return process(line: finished)
        default:
            lastWasCR = false
            line.append(byte)
            return nil
        }
    }

    private mutating func process(line bytes: [UInt8]) -> SSEMessage? {
        if bytes.isEmpty {
            return dispatch()
        }
        let text = String(decoding: bytes, as: UTF8.self)
        if text.hasPrefix(":") {
            return nil
        }
        var field = text
        var value = ""
        if let colon = text.firstIndex(of: ":") {
            field = String(text[..<colon])
            value = String(text[text.index(after: colon)...])
            if value.hasPrefix(" ") {
                value.removeFirst()
            }
        }
        switch field {
        case "event":
            event = value
        case "data":
            data.append(value)
            hasData = true
        case "id":
            if !value.contains("\0") {
                lastEventID = value
            }
        case "retry":
            if let milliseconds = Int(value), value.allSatisfy(\.isNumber) {
                retry = milliseconds
            }
        default:
            break
        }
        return nil
    }

    private mutating func dispatch() -> SSEMessage? {
        defer {
            event = ""
            data = []
            hasData = false
        }
        guard hasData else {
            return nil
        }
        return SSEMessage(event: event.isEmpty ? "message" : event, data: data.joined(separator: "\n"), id: lastEventID)
    }
}

/// Keeps `GET /v1/events` open and hands each event to `onEvent`, on the main queue. Reconnects after
/// 3 s (or the server's `retry`), doubling up to 30 s while it keeps failing. Stops for good on 401, and when
/// the server presents another certificate than the pinned one: retrying the same pin would never work.
final class SunlightEventStream {
    enum Status: Equatable {
        case connecting
        case open
        case waiting(retryIn: TimeInterval)
        case unauthorized
        /// The server presents another certificate, as when it starts serving Sunshine's.
        case certificateChanged
        case stopped
    }

    private let client: SunlightClient
    private let onEvent: (SunlightEvent) -> Void
    private let onStatus: (Status) -> Void
    private var task: Task<Void, Never>?

    init(client: SunlightClient, onEvent: @escaping (SunlightEvent) -> Void, onStatus: @escaping (Status) -> Void) {
        self.client = client
        self.onEvent = onEvent
        self.onStatus = onStatus
    }

    deinit {
        task?.cancel()
    }

    func start() {
        guard task == nil else { return }
        task = Task { [client, onEvent, onStatus] in
            var parser = SSEParser()
            var failures = 0
            var lastImmediateRetry = Date.distantPast
            while !Task.isCancelled {
                Self.report(.connecting, to: onStatus)
                var closedByServer = false
                do {
                    let bytes = try await client.openEvents(lastEventID: parser.lastEventID)
                    Self.report(.open, to: onStatus)
                    failures = 0
                    var buffer: [UInt8] = []
                    for try await byte in bytes {
                        buffer.append(byte)
                        // Hand over whole lines only: a line ends with LF or CR.
                        guard byte == 0x0A || byte == 0x0D else { continue }
                        let messages = parser.feed(buffer)
                        buffer.removeAll(keepingCapacity: true)
                        for message in messages {
                            if let event = SunlightEvent(message: message) {
                                DispatchQueue.main.async { onEvent(event) }
                            }
                        }
                    }
                    closedByServer = true
                } catch SunlightError.unauthorized {
                    Self.report(.unauthorized, to: onStatus)
                    return
                } catch SunlightError.certificateMismatch {
                    Self.report(.certificateChanged, to: onStatus)
                    return
                } catch {
                    if Task.isCancelled { break }
                }
                failures += 1
                // The server ended an open stream, as it does when this device is revoked: reconnect at once,
                // so a 401 unpairs without waiting. At most every 30 s, so a server that keeps closing streams
                // gets the usual delay.
                if closedByServer, Date().timeIntervalSince(lastImmediateRetry) > 30 {
                    lastImmediateRetry = Date()
                    continue
                }
                let base = Double(parser.retry ?? 3000) / 1000
                let delay = min(30, base * pow(2, Double(max(0, failures - 1))))
                Self.report(.waiting(retryIn: delay), to: onStatus)
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            Self.report(.stopped, to: onStatus)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private static func report(_ status: Status, to onStatus: @escaping (Status) -> Void) {
        DispatchQueue.main.async { onStatus(status) }
    }
}
