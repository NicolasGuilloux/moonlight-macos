//
//  HostStore.swift
//  Moonshine
//
//  The bridge to Moonlight's engine: saved PCs, discovery, pairing, the
//  game list and box art. Ported from HostsViewController and
//  AppsViewController, without UI.
//

import AppKit
import SwiftUI

enum PairingState: Equatable {
    case idle
    case contacting(String)
    case showPIN(String, host: String)
    case failed(String)
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let text: String
    var isError = false
}

final class HostStore: NSObject, ObservableObject {
    @Published private(set) var hosts: [TemporaryHost] = []
    @Published private(set) var selectedHostID: String?
    @Published private(set) var games: [TemporaryApp] = []
    @Published private(set) var isLoadingGames = false
    @Published private(set) var artVersion = 0
    @Published var pairing: PairingState = .idle
    @Published var toast: Toast?

    private var discovery: DiscoveryManager?
    private var assets: AppAssetManager?
    private var clientCert: Data?
    private let opQueue = OperationQueue()
    private var hostSet: [String: TemporaryHost] = [:]
    private var started = false
    private var pairingHost: TemporaryHost?
    private let defaults = UserDefaults.standard

    var selectedHost: TemporaryHost? {
        guard let id = selectedHostID else { return nil }
        return hosts.first { $0.uuid == id }
    }

    private func http(for host: TemporaryHost) -> HttpManager {
        HttpManager(host: host.activeAddress, uniqueId: IdManager.getUniqueId(), serverCert: host.serverCert)
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        CryptoManager.generateKeyPairUsingSSL()
        _ = IdManager.getUniqueId()
        clientCert = CryptoManager.readCertFromFile()
        assets = AppAssetManager(callback: self)

        for case let host as TemporaryHost in DataManager().getHosts() {
            if host.activeAddress == nil {
                host.activeAddress = host.localAddress ?? host.externalAddress ?? host.address ?? host.ipv6Address
            }
            hostSet[host.uuid] = host
        }
        publishHosts()
        discovery = DiscoveryManager(hosts: Array(hostSet.values), andCallback: self)
        selectedHostID = defaults.string(forKey: "ms.selectedHost")
        if selectedHostID == nil || selectedHost == nil { selectedHostID = hosts.first?.uuid }
        if let host = selectedHost { loadCachedGames(for: host) }
        discovery?.startDiscovery()
        if let host = selectedHost { refresh(host, userInitiated: false) }

        NotificationCenter.default.addObserver(self, selector: #selector(becameActive),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    private var isStreaming = false

    @objc private func becameActive() {
        guard started, !isStreaming else { return }
        if let host = selectedHost, host.pairState == .paired { refresh(host, userInitiated: false) }
    }

    func streamWillStart() {
        isStreaming = true
        assets?.stopRetrieving()
        discovery?.stopDiscovery()
    }

    func streamDidEnd() {
        isStreaming = false
        discovery?.startDiscovery()
        // Server info tells which game is still running.
        if let host = selectedHost { refresh(host, userInitiated: false) }
    }

    // MARK: Hosts

    private func publishHosts() {
        hosts = hostSet.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func select(_ host: TemporaryHost) {
        selectedHostID = host.uuid
        defaults.set(host.uuid, forKey: "ms.selectedHost")
        loadCachedGames(for: host)
        refresh(host, userInitiated: true)
    }

    func cycleHost(by step: Int) {
        guard hosts.count > 1 else { return }
        let index = hosts.firstIndex { $0.uuid == selectedHostID } ?? 0
        select(hosts[(index + step + hosts.count) % hosts.count])
    }

    func addHost(address: String, completion: @escaping (Bool) -> Void) {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, let discovery else { completion(false); return }
        DispatchQueue.global(qos: .userInitiated).async {
            discovery.discoverHost(address) { host, error in
                DispatchQueue.main.async {
                    if let host {
                        self.hostSet[host.uuid] = host
                        self.publishHosts()
                        self.select(host)
                        completion(true)
                    } else {
                        self.show(error ?? "PC introuvable à cette adresse.", error: true)
                        completion(false)
                    }
                }
            }
        }
    }

    func remove(_ host: TemporaryHost) {
        discovery?.removeHost(fromDiscovery: host)
        DataManager().remove(host)
        hostSet[host.uuid] = nil
        publishHosts()
        if selectedHostID == host.uuid {
            selectedHostID = hosts.first?.uuid
            games = []
            if let next = selectedHost { select(next) }
        }
    }

    func wake(_ host: TemporaryHost) {
        DispatchQueue.global(qos: .userInitiated).async { WakeOnLanManager.wake(host) }
        show("Signal de réveil envoyé à \(host.name)")
    }

    // MARK: Server info, pairing, game list

    /// Port of openHost: fetch server info, then pair or load the games.
    func refresh(_ host: TemporaryHost, userInitiated: Bool) {
        if host.state == .online, host.pairState == .paired, !host.appList.isEmpty, userInitiated {
            fetchGames(for: host)
            return
        }
        if userInitiated { isLoadingGames = true }
        DispatchQueue.global(qos: .userInitiated).async {
            var waited = 0
            while host.state == .unknown && waited < 8 {
                sleep(1)
                waited += 1
            }
            guard host.state == .online else {
                DispatchQueue.main.async {
                    self.isLoadingGames = false
                    self.objectWillChange.send()
                }
                return
            }
            let http = self.http(for: host)
            let info = ServerInfoResponse()
            self.discovery?.pauseDiscovery(for: host)
            http.executeRequestSynchronously(HttpRequest(for: info, with: http.newServerInfoRequest(false),
                                                         fallbackError: 401, fallbackRequest: http.newHttpServerInfoRequest()))
            self.discovery?.resumeDiscovery(for: host)
            guard info.isStatusOk() else {
                DispatchQueue.main.async {
                    self.isLoadingGames = false
                    host.state = .offline
                    self.objectWillChange.send()
                    if userInitiated { self.show(info.statusMessage ?? "Connexion impossible", error: true) }
                }
                return
            }
            info.populateHost(host)
            if host.pairState == .paired {
                self.fetchGames(for: host)
            } else if userInitiated {
                self.pair(host, http: http)
            } else {
                DispatchQueue.main.async {
                    self.isLoadingGames = false
                    self.objectWillChange.send()
                }
            }
        }
    }

    private func pair(_ host: TemporaryHost, http: HttpManager) {
        DispatchQueue.main.async {
            self.isLoadingGames = false
            self.pairingHost = host
            self.pairing = .contacting(host.name)
        }
        discovery?.stopDiscoveryBlocking()
        opQueue.addOperation(PairManager(manager: http, clientCert: clientCert, callback: self))
    }

    func startPairing(_ host: TemporaryHost) {
        refresh(host, userInitiated: true)
    }

    func cancelPairing() {
        pairing = .idle
        pairingHost = nil
        opQueue.cancelAllOperations()
        discovery?.startDiscovery()
    }

    private func loadCachedGames(for host: TemporaryHost) {
        games = sortedGames(host)
    }

    private func fetchGames(for host: TemporaryHost) {
        DispatchQueue.main.async {
            if host.uuid == self.selectedHostID {
                self.loadCachedGames(for: host)
                self.isLoadingGames = self.games.isEmpty
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            self.discovery?.pauseDiscovery(for: host)
            let response = ConnectionHelper.getAppListForHost(withHostIP: host.activeAddress,
                                                              serverCert: host.serverCert,
                                                              uniqueID: IdManager.getUniqueId())
            self.discovery?.resumeDiscovery(for: host)
            DispatchQueue.main.async {
                self.isLoadingGames = false
                guard let response, response.isStatusOk(), let list = response.getAppList() else {
                    self.show(response?.statusMessage ?? "Impossible de récupérer la liste des jeux", error: true)
                    return
                }
                self.merge(list, into: host)
                if host.uuid == self.selectedHostID {
                    self.loadCachedGames(for: host)
                    self.assets?.stopRetrieving()
                    self.assets?.retrieveAssets(from: host)
                }
            }
        }
    }

    /// Port of updateApplist:forHost:.
    private func merge(_ newList: Set<AnyHashable>, into host: TemporaryHost) {
        let database = DataManager()
        let incoming = newList.compactMap { $0 as? TemporaryApp }
        var current = host.appList.compactMap { $0 as? TemporaryApp }
        for app in incoming {
            if let saved = current.first(where: { $0.id == app.id }) {
                saved.name = app.name
                saved.hdrSupported = app.hdrSupported
            } else {
                app.host = host
                current.append(app)
            }
        }
        let incomingIDs = Set(incoming.compactMap { $0.id })
        for app in current where !incomingIDs.contains(app.id ?? "") {
            database.remove(app)
        }
        current.removeAll { !incomingIDs.contains($0.id ?? "") }
        host.appList = Set(current)
        database.updateApps(forExisting: host)
    }

    private func sortedGames(_ host: TemporaryHost) -> [TemporaryApp] {
        let apps = host.appList.compactMap { $0 as? TemporaryApp }.filter { !$0.hidden }
        return apps.sorted { a, b in
            let pa = lastPlayed(a), pb = lastPlayed(b)
            if pa != pb { return pa > pb }
            return (a.name ?? "").localizedCaseInsensitiveCompare(b.name ?? "") == .orderedAscending
        }
    }

    func setHidden(_ app: TemporaryApp, hidden: Bool) {
        guard let host = app.host else { return }
        app.hidden = hidden
        DataManager().updateApps(forExisting: host)
        if host.uuid == selectedHostID { loadCachedGames(for: host) }
    }

    // MARK: Games

    func game(hostID: String, appID: String) -> TemporaryApp? {
        hosts.first { $0.uuid == hostID }?.appList.compactMap { $0 as? TemporaryApp }.first { $0.id == appID }
    }

    func runningGame(on host: TemporaryHost) -> TemporaryApp? {
        host.appList.compactMap { $0 as? TemporaryApp }.first { $0.id == host.currentGame }
    }

    func isRunning(_ app: TemporaryApp) -> Bool {
        guard let host = app.host, let id = app.id else { return false }
        return host.currentGame == id
    }

    func lastPlayed(_ app: TemporaryApp) -> Double {
        defaults.double(forKey: "ms.played.\(app.host?.uuid ?? "").\(app.id ?? "")")
    }

    func markPlayed(_ app: TemporaryApp) {
        defaults.set(Date().timeIntervalSince1970, forKey: "ms.played.\(app.host?.uuid ?? "").\(app.id ?? "")")
    }

    func boxArt(for app: TemporaryApp) -> PlatformImage? {
        BoxArtCache.shared.image(for: app)
    }

    /// Port of the quit action. Calls back on the main thread.
    func quit(_ app: TemporaryApp, completion: @escaping (Bool) -> Void) {
        guard let host = app.host else { completion(false); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let http = self.http(for: host)
            let quit = HttpResponse()
            self.discovery?.pauseDiscovery(for: host)
            http.executeRequestSynchronously(HttpRequest(for: quit, with: http.newQuitAppRequest()))
            var ok = quit.statusCode == 200
            if ok {
                let info = ServerInfoResponse()
                http.executeRequestSynchronously(HttpRequest(for: info, with: http.newServerInfoRequest(false),
                                                             fallbackError: 401, fallbackRequest: http.newHttpServerInfoRequest()))
                if !info.isStatusOk() || (info.getStringTag("state") ?? "").hasSuffix("_SERVER_BUSY") {
                    ok = false
                } else {
                    info.populateHost(host)
                }
            }
            self.discovery?.resumeDiscovery(for: host)
            DispatchQueue.main.async {
                if ok {
                    host.currentGame = "0"
                    self.objectWillChange.send()
                } else {
                    self.show("Impossible de quitter le jeu. S'il a été lancé depuis un autre appareil, quitte-le depuis celui-ci.", error: true)
                }
                completion(ok)
            }
        }
    }

    #if DEBUG
    /// Screenshots and UI work without a PC (launch argument -MoonshineDemo).
    func installDemo(_ demoHosts: [TemporaryHost], selected: TemporaryHost) {
        started = true
        hostSet = Dictionary(demoHosts.map { ($0.uuid, $0) }, uniquingKeysWith: { a, _ in a })
        publishHosts()
        selectedHostID = selected.uuid
        loadCachedGames(for: selected)
    }
    #endif

    func show(_ text: String, error: Bool = false) {
        withAnimation { toast = Toast(text: text, isError: error) }
    }
}

// MARK: - Moonlight callbacks

extension HostStore: DiscoveryCallback {
    func updateAllHosts(_ hosts: [Any]!) {
        let list = (hosts ?? []).compactMap { $0 as? TemporaryHost }
        DispatchQueue.main.async {
            let wasEmpty = self.selectedHost == nil
            self.hostSet = Dictionary(list.map { ($0.uuid, $0) }, uniquingKeysWith: { a, _ in a })
            self.publishHosts()
            if wasEmpty, let first = self.hosts.first {
                self.select(first)
            } else if let host = self.selectedHost, host.state == .online, host.pairState == .paired,
                      self.games.isEmpty, !self.isLoadingGames, self.pairing == .idle {
                self.fetchGames(for: host)
            }
        }
    }
}

extension HostStore: PairCallback {
    func startPairing(_ PIN: String!) {
        // Must be synchronous: a failure callback can follow right away.
        DispatchQueue.main.sync {
            self.pairing = .showPIN(PIN ?? "", host: self.pairingHost?.name ?? "")
        }
    }

    func pairSuccessful(_ serverCert: Data!) {
        DispatchQueue.main.async {
            guard let host = self.pairingHost else { return }
            host.serverCert = serverCert
            host.pairState = .paired
            DataManager().update(host)
            self.pairing = .idle
            self.pairingHost = nil
            self.discovery?.startDiscovery()
            self.show("\(host.name) est appairé")
            self.fetchGames(for: host)
        }
    }

    func pairFailed(_ message: String!) {
        DispatchQueue.main.async {
            self.pairing = .failed(message ?? "L'appairage a échoué")
            self.pairingHost = nil
            self.discovery?.startDiscovery()
        }
    }

    func alreadyPaired() {
        DispatchQueue.main.async {
            guard let host = self.pairingHost else { return }
            self.pairing = .idle
            self.pairingHost = nil
            self.discovery?.startDiscovery()
            self.fetchGames(for: host)
        }
    }
}

extension HostStore: AppAssetCallback {
    func receivedAsset(for app: TemporaryApp!) {
        if let app { BoxArtCache.shared.invalidate(app) }
        DispatchQueue.main.async { self.artVersion += 1 }
    }
}

/// Decoded box art, read from the files AppAssetManager saves.
final class BoxArtCache {
    static let shared = BoxArtCache()
    private let cache = NSCache<NSString, PlatformImage>()
    private var missing = Set<String>()
    private let lock = NSLock()

    func image(for app: TemporaryApp) -> PlatformImage? {
        guard let path = AppAssetManager.boxArtPath(for: app) else { return nil }
        if let image = cache.object(forKey: path as NSString) { return image }
        lock.lock(); defer { lock.unlock() }
        if missing.contains(path) { return nil }
        guard let image = PlatformImage(contentsOfFile: path) else {
            missing.insert(path)
            return nil
        }
        cache.setObject(image, forKey: path as NSString)
        return image
    }

    func invalidate(_ app: TemporaryApp) {
        guard let path = AppAssetManager.boxArtPath(for: app) else { return }
        lock.lock(); missing.remove(path); lock.unlock()
        cache.removeObject(forKey: path as NSString)
    }
}
