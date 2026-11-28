//
//  SunlightDiscovery.swift
//  Moonlight for macOS
//
//  Finds Sunlight servers on the local network with Bonjour (`_moonshine._tcp`). Their TXT records give the
//  server id (`id`), the certificate fingerprint (`fp`) and Sunshine's unique id (`sunshine_id`), which
//  matches a companion with a paired host even when their addresses differ.
//

import Foundation
import Network

/// A Sunlight server found with Bonjour.
struct SunlightAdvertisement: Equatable, Identifiable {
    /// The Bonjour instance name: the PC's name.
    let name: String
    let txt: [String: String]
    /// Nil until the service is resolved to an address.
    var endpoint: SunlightEndpoint?

    var id: String {
        txt["id"] ?? name
    }

    var serverID: String? {
        txt["id"]
    }

    var fingerprint: String? {
        txt["fp"]?.lowercased()
    }

    var sunshineID: String? {
        txt["sunshine_id"]
    }

    var version: String? {
        txt["version"]
    }
}

final class SunlightDiscovery: ObservableObject {
    static let shared = SunlightDiscovery()
    static let serviceType = "_moonshine._tcp"

    @Published private(set) var advertisements: [SunlightAdvertisement] = []

    private var browser: NWBrowser?
    private var resolvers: [String: NWConnection] = [:]
    private var users = 0
    private let queue = DispatchQueue(label: "Sunlight discovery")

    /// Starts browsing while at least one launcher needs it.
    func retain() {
        users += 1
        if users == 1 {
            start()
        }
    }

    func release() {
        users = max(0, users - 1)
        if users == 0 {
            stop()
        }
    }

    /// The companion of a host: same Sunshine id, else the same address.
    func advertisement(sunshineID: String?, addresses: [String]) -> SunlightAdvertisement? {
        if let sunshineID, !sunshineID.isEmpty,
           let match = advertisements.first(where: { $0.sunshineID?.caseInsensitiveCompare(sunshineID) == .orderedSame }) {
            return match
        }
        let hosts = Set(addresses.map(Self.hostPart))
        return advertisements.first { advertisement in
            advertisement.endpoint.map { hosts.contains(Self.hostPart($0.host)) } ?? false
        }
    }

    func advertisement(serverID: String) -> SunlightAdvertisement? {
        advertisements.first { $0.serverID == serverID }
    }

    /// "192.168.1.10:47989" → "192.168.1.10", "[fe80::1]:47989" → "fe80::1", without an interface.
    static func hostPart(_ address: String) -> String {
        var host = address
        if host.hasPrefix("["), let close = host.firstIndex(of: "]") {
            host = String(host[host.index(after: host.startIndex)..<close])
        } else if host.filter({ $0 == ":" }).count == 1, let colon = host.firstIndex(of: ":") {
            host = String(host[..<colon])
        }
        if let percent = host.firstIndex(of: "%") {
            host = String(host[..<percent])
        }
        return host.lowercased()
    }

    // MARK: Browsing

    private func start() {
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil), using: parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.update(results)
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                // Bonjour can fail when the network changes: start over a little later.
                self?.queue.asyncAfter(deadline: .now() + 5) {
                    DispatchQueue.main.async {
                        guard let self, self.users > 0 else { return }
                        self.stop()
                        self.start()
                    }
                }
            }
        }
        self.browser = browser
        browser.start(queue: queue)
    }

    private func stop() {
        browser?.cancel()
        browser = nil
        queue.async {
            self.resolvers.values.forEach { $0.cancel() }
            self.resolvers = [:]
        }
        DispatchQueue.main.async {
            self.advertisements = []
        }
    }

    /// Called on the discovery queue.
    private func update(_ results: Set<NWBrowser.Result>) {
        var found: [(name: String, txt: [String: String], endpoint: NWEndpoint)] = []
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            var txt: [String: String] = [:]
            if case .bonjour(let record) = result.metadata {
                txt = record.dictionary
            }
            found.append((name, txt, result.endpoint))
        }
        let names = Set(found.map(\.name))
        for (name, connection) in resolvers where !names.contains(name) {
            connection.cancel()
            resolvers[name] = nil
        }
        DispatchQueue.main.async {
            let previous = Dictionary(self.advertisements.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            self.advertisements = found.map { item in
                SunlightAdvertisement(name: item.name, txt: item.txt, endpoint: previous[item.name]?.endpoint)
            }.sorted { $0.name < $1.name }
        }
        for item in found where resolvers[item.name] == nil {
            resolve(name: item.name, endpoint: item.endpoint)
        }
    }

    /// Connects to the service once to learn its address and port, preferring IPv4.
    private func resolve(name: String, endpoint: NWEndpoint, ipv4: Bool = true) {
        let parameters = NWParameters.tcp
        if ipv4, let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let connection = NWConnection(to: endpoint, using: parameters)
        resolvers[name] = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .ready:
                if case .hostPort(let host, let port)? = connection.currentPath?.remoteEndpoint {
                    let resolved = SunlightEndpoint(host: Self.text(host), port: Int(port.rawValue))
                    DispatchQueue.main.async {
                        if let index = self.advertisements.firstIndex(where: { $0.name == name }) {
                            self.advertisements[index].endpoint = resolved
                        }
                    }
                }
                connection.cancel()
            case .failed, .waiting:
                connection.cancel()
                if ipv4 {
                    self.resolve(name: name, endpoint: endpoint, ipv4: false)
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private static func text(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let address):
            return "\(address)"
        case .ipv6(let address):
            return "\(address)"
        case .name(let name, _):
            return name
        @unknown default:
            return "\(host)"
        }
    }
}
