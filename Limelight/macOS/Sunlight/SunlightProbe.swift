//
//  SunlightProbe.swift
//  Moonlight for macOS
//
//  Finds the Sunlight companion of a paired Sunshine host without Bonjour, which may not reach the Mac (an
//  mDNS responder that only answers over IPv6, say). Sunlight serves Sunshine's certificate, so asking
//  `GET /v1/info` on the addresses Moonlight already knows for the host, and comparing the fingerprint it
//  reports with the certificate Moonlight pinned when it paired, proves it's the same machine. Probes run in
//  the background, in parallel, with a short timeout, and back off when nothing answers. Bonjour stays an
//  extra source, and a manual address an override. Foundation only, so the rules are unit tested.
//

import Combine
import Foundation

/// A paired host to probe for its companion.
struct SunlightProbeTarget: Equatable {
    /// Sunshine's unique id, Moonlight's uuid for the host.
    let uuid: String
    /// Every address Moonlight knows for the host: active, local, external, IPv6 and the one typed by hand.
    /// They may carry Sunshine's port, which is ignored.
    let addresses: [String]
    /// SHA-256 of the DER of the server certificate Moonlight pinned; nil when the host isn't paired.
    let sunshineFingerprint: String?
    /// The Sunlight address typed in Settings, if any.
    var manual: SunlightEndpoint?
    /// Where the companion was last reached, tried first so a connection doesn't move between addresses.
    var saved: SunlightEndpoint?
    /// Moonlight saw the host offline: no probe until it's back.
    var isOffline = false

    /// Changes when the probe's answer could change.
    fileprivate var probeKey: String {
        ([sunshineFingerprint ?? "", manual?.description ?? ""] + addresses).joined(separator: "|")
    }
}

enum SunlightProbe {
    /// Per address. Short: a host that answers on the network answers well within it.
    static let timeout: TimeInterval = 2

    /// The companion found for a host.
    struct Result: Equatable {
        let endpoint: SunlightEndpoint
        let info: SunlightInfo
    }

    /// Where to look, in order: the manual address with its port, the address the companion was last reached
    /// at, then each address Moonlight knows on Sunlight's port (the manual address's port when one was typed,
    /// else 47900). Sunshine's port is ignored.
    static func candidates(addresses: [String], manual: SunlightEndpoint?, saved: SunlightEndpoint? = nil) -> [SunlightEndpoint] {
        var seen = Set<String>()
        var out: [SunlightEndpoint] = []
        func add(_ endpoint: SunlightEndpoint) {
            if seen.insert("\(endpoint.host.lowercased())|\(endpoint.port)").inserted {
                out.append(endpoint)
            }
        }
        if let manual {
            add(manual)
        }
        if let saved {
            add(saved)
        }
        let port = manual?.port ?? SunlightEndpoint.defaultPort
        for address in addresses {
            guard let parsed = SunlightEndpoint(parsing: address) else { continue }
            add(SunlightEndpoint(host: parsed.host, port: port))
        }
        return out
    }

    /// Whether `/v1/info` comes from the companion of this host: it serves the Sunshine certificate Moonlight
    /// pinned, and, when it says, it runs next to the same Sunshine.
    static func accepts(_ info: SunlightInfo, sunshineFingerprint: String, sunshineID: String?) -> Bool {
        guard SunlightSunshinePairing.sameFingerprint(info.fingerprint, sunshineFingerprint) else { return false }
        if let reported = info.sunshineId, !reported.isEmpty, let sunshineID, !sunshineID.isEmpty {
            return reported.caseInsensitiveCompare(sunshineID) == .orderedSame
        }
        return true
    }

    /// Asks every candidate at once. The first candidate in order that is accepted wins, as soon as every
    /// candidate before it has failed, so the same address is chosen each time; the rest are cancelled. The
    /// connection pins the Sunshine certificate, so another server fails before its answer is read.
    static func probe(_ candidates: [SunlightEndpoint], sunshineFingerprint: String, sunshineID: String?,
                      timeout: TimeInterval = SunlightProbe.timeout, protocolClasses: [AnyClass]? = nil) async -> Result? {
        guard let pinned = SunlightSunshinePairing.normalize(sunshineFingerprint), !candidates.isEmpty else { return nil }
        return await withTaskGroup(of: (Int, Result?).self) { group in
            for (index, endpoint) in candidates.enumerated() {
                group.addTask {
                    guard let client = try? SunlightClient(endpoint: endpoint, fingerprint: pinned, token: nil,
                                                           timeout: timeout, protocolClasses: protocolClasses),
                          let info = try? await client.info(),
                          accepts(info, sunshineFingerprint: pinned, sunshineID: sunshineID) else {
                        return (index, nil)
                    }
                    return (index, Result(endpoint: endpoint, info: info))
                }
            }
            var outcomes = [Result??](repeating: nil, count: candidates.count)
            for await (index, result) in group {
                outcomes[index] = .some(result)
                // The first candidate still unanswered, or accepted.
                for outcome in outcomes {
                    guard let answered = outcome else { break }
                    if let accepted = answered {
                        group.cancelAll()
                        return accepted
                    }
                }
            }
            return nil
        }
    }
}

/// What asks for a probe.
enum SunlightProbeTrigger: Equatable {
    /// The app started, or the host was seen for the first time.
    case launch
    /// The app came back to the foreground.
    case foreground
    /// The host list was refreshed: probes only when a host came online or its addresses changed.
    case update
    /// A retry after nothing answered.
    case retry
}

/// When to probe one host: on events (launch, foreground, back online, new address), plus a few retries
/// after a failure, then nothing more until the next event. Never in a loop.
struct SunlightProbeSchedule {
    static let maxFailures = 3
    /// Delay before each retry, after the first and second failures.
    static let retryDelays: [TimeInterval] = [10, 30]
    /// The foreground is frequent: at most one probe in this interval.
    static let foregroundInterval: TimeInterval = 30

    private(set) var failures = 0
    private(set) var inFlight = false
    private var lastKey: String?
    private var wasOffline = false
    private var lastProbe: Date?

    /// Whether to probe now; marks the probe as started when it returns true.
    mutating func shouldProbe(_ target: SunlightProbeTarget, trigger: SunlightProbeTrigger, at now: Date) -> Bool {
        let changed = lastKey != target.probeKey
        let cameOnline = wasOffline && !target.isOffline
        lastKey = target.probeKey
        wasOffline = target.isOffline
        guard target.sunshineFingerprint != nil, !target.isOffline, !inFlight else { return false }
        let go: Bool
        switch trigger {
        case .launch:
            go = true
        case .foreground:
            go = lastProbe.map { now.timeIntervalSince($0) >= Self.foregroundInterval } ?? true
        case .update:
            go = changed || cameOnline
        case .retry:
            go = failures > 0 && failures < Self.maxFailures
        }
        guard go else { return false }
        if trigger != .retry {
            // An event: a fresh round of retries.
            failures = 0
        }
        inFlight = true
        lastProbe = now
        return true
    }

    /// Records the probe's outcome; returns the delay before a retry, or nil.
    mutating func finished(found: Bool) -> TimeInterval? {
        inFlight = false
        if found {
            failures = 0
            return nil
        }
        failures += 1
        return failures < Self.maxFailures ? Self.retryDelays[min(failures - 1, Self.retryDelays.count - 1)] : nil
    }
}

/// Probes every paired host and keeps the companions found, by host uuid. Results are published on the
/// main thread; the probes themselves never run on it.
final class SunlightProber: ObservableObject {
    static let shared = SunlightProber()

    @Published private(set) var found: [String: SunlightProbe.Result] = [:]

    private var targets: [String: SunlightProbeTarget] = [:]
    private var schedules: [String: SunlightProbeSchedule] = [:]
    private var retries: [String: DispatchWorkItem] = [:]
    private let protocolClasses: [AnyClass]?
    private let timeout: TimeInterval

    init(timeout: TimeInterval = SunlightProbe.timeout, protocolClasses: [AnyClass]? = nil) {
        self.timeout = timeout
        self.protocolClasses = protocolClasses
    }

    /// The hosts Moonlight knows, after a refresh. New hosts are probed (`.launch`), others when they came
    /// online or their addresses changed. Call on the main thread.
    func update(_ list: [SunlightProbeTarget]) {
        let uuids = Set(list.map(\.uuid))
        for uuid in targets.keys where !uuids.contains(uuid) {
            targets[uuid] = nil
            schedules[uuid] = nil
            retries.removeValue(forKey: uuid)?.cancel()
            found[uuid] = nil
        }
        for target in list {
            let isNew = targets[target.uuid] == nil
            targets[target.uuid] = target
            if target.sunshineFingerprint == nil, found[target.uuid] != nil {
                // Unpaired from Sunshine since.
                found[target.uuid] = nil
            }
            probe(target.uuid, trigger: isNew ? .launch : .update)
        }
    }

    /// Every host again, such as when the app comes back to the foreground.
    func probeAll(trigger: SunlightProbeTrigger) {
        for uuid in targets.keys {
            probe(uuid, trigger: trigger)
        }
    }

    private func probe(_ uuid: String, trigger: SunlightProbeTrigger) {
        guard let target = targets[uuid] else { return }
        var schedule = schedules[uuid] ?? SunlightProbeSchedule()
        let go = schedule.shouldProbe(target, trigger: trigger, at: Date())
        schedules[uuid] = schedule
        guard go, let fingerprint = target.sunshineFingerprint else { return }
        retries.removeValue(forKey: uuid)?.cancel()
        let candidates = SunlightProbe.candidates(addresses: target.addresses, manual: target.manual, saved: target.saved)
        let timeout = timeout
        let protocolClasses = protocolClasses
        Task.detached(priority: .utility) { [weak self] in
            let result = await SunlightProbe.probe(candidates, sunshineFingerprint: fingerprint, sunshineID: target.uuid,
                                                   timeout: timeout, protocolClasses: protocolClasses)
            await MainActor.run { [weak self] in
                self?.finish(uuid, target: target, result: result)
            }
        }
    }

    private func finish(_ uuid: String, target: SunlightProbeTarget, result: SunlightProbe.Result?) {
        guard var schedule = schedules[uuid] else { return }
        let retry = schedule.finished(found: result != nil)
        schedules[uuid] = schedule
        // The host's addresses or certificate changed meanwhile: this answer is stale, ask again.
        guard targets[uuid]?.probeKey == target.probeKey else {
            if targets[uuid] != nil {
                probe(uuid, trigger: .launch)
            }
            return
        }
        if found[uuid] != result {
            found[uuid] = result
        }
        if let retry {
            let work = DispatchWorkItem { [weak self] in self?.probe(uuid, trigger: .retry) }
            retries[uuid] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + retry, execute: work)
        }
    }
}
