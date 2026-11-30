//
//  SunlightCompanion.swift
//  Moonlight for macOS
//
//  The Sunlight companion of the launcher's host: finds it (Bonjour or an address typed in Settings),
//  pairs with it, keeps its library, downloads and sessions up to date from its event stream, and sends
//  it the install, uninstall, launch and stop requests. Without a companion it stays quiet, and the
//  launcher works as before. Published properties change on the main queue.
//

import Combine
import Foundation

/// The host whose companion is wanted.
struct SunlightHostRef: Equatable {
    /// Sunshine's unique id, also the host's uuid in Moonlight.
    let uuid: String
    let name: String
    let addresses: [String]
    /// SHA-256 of the DER of the server certificate Moonlight pinned when it paired with Sunshine; nil when
    /// the host isn't paired. Sunlight serving that same certificate can reuse Sunshine's pairing.
    var sunshineFingerprint: String?
}

/// Something to tell the user: a toast, and a notification when the window isn't in front.
enum SunlightNotice: Equatable {
    case installFinished(String)
    /// `install.attention`: an install, a cancel or an uninstall the store client doesn't react to, probably
    /// behind a dialog on the PC. The state tells which; the hint is the server's explanation.
    case needsAttention(String, state: SunlightInstallState, hint: String?)
    case installExpired(String)
    case installCancelled(String)
    case uninstallFinished(String)
    case gameStarted(String)
    case unpaired(String)
    /// A provider asks a question; the sheet shows it, so this only notifies when the app isn't in front.
    case promptCreated(SunlightPrompt)
    /// A question closed without this Mac's answer.
    case promptClosed(SunlightPromptNote)
}

final class SunlightCompanion: ObservableObject {
    enum Status: Equatable {
        /// No companion found for this host, and none paired.
        case notFound
        /// Found on the network, or its address typed, but not paired.
        case found
        case connecting
        case connected
        /// Paired, but it can't be reached right now.
        case unreachable(String)
    }

    @Published private(set) var status: Status = .notFound
    @Published private(set) var pairing = SunlightPairing()
    @Published private(set) var record: SunlightRecord?
    @Published private(set) var advertisement: SunlightAdvertisement?
    /// The companion found by asking the host's addresses directly (no Bonjour needed).
    @Published private(set) var probed: SunlightProbe.Result?
    @Published private(set) var info: SunlightInfo?
    /// The games, without the shortcuts.
    @Published private(set) var games: [SunlightGame] = []
    /// The desktop and Steam Big Picture of GET /v1/shortcuts, for the top bar buttons. Nil when the server
    /// doesn't have `shortcuts`: the buttons then use Sunshine's apps.
    @Published private(set) var shortcuts: [SunlightGame]?
    @Published private(set) var providers: [String: SunlightProvider] = [:]
    @Published private(set) var sessions: [String: SunlightSession] = [:]
    /// The sessions `game.stopped` ended, by id, with why (`end_reason`, `error`, `error_code`): GET /v1/sessions
    /// no longer lists them. The last few only.
    @Published private(set) var endedSessions: [String: SunlightSession] = [:]
    @Published private(set) var pendingLaunch: SunlightPendingLaunch?
    @Published private(set) var libraries: [SunlightLibrary] = []
    /// Disks and their space, on servers with `libraries`.
    @Published private(set) var disks: SunlightLibraries?
    /// Games with their details, loaded when their page opens.
    @Published private(set) var detailed: [SunlightGameKey: SunlightGame] = [:]
    /// Trying Sunshine's pairing with a companion that isn't paired yet.
    @Published private(set) var isTryingSunshine = false
    let downloads = SunlightDownloads()
    /// The questions providers ask, on servers with `prompts`.
    let prompts = SunlightPrompts()
    /// Sunshine's health and its restart, on servers with `sunshine_restart`.
    let sunshine = SunshineHealth()

    var onNotice: ((SunlightNotice) -> Void)?
    /// A game's artwork changed on the server.
    var onArtworkChange: ((SunlightGameKey) -> Void)?

    private(set) var client: SunlightClient?
    private var host: SunlightHostRef?
    private let store: SunlightStore
    private let identities: SunlightIdentityProviding?
    /// The address and Sunshine certificate of the last Sunshine attempt of a companion that isn't paired,
    /// so it's tried once each time either changes, and not again right after it failed.
    private var sunshineTried: String?
    private let discovery: SunlightDiscovery
    private var discoveryObserver: AnyCancellable?
    private let prober: SunlightProber
    private var proberObserver: AnyCancellable?
    private var stream: SunlightEventStream?
    private var pairingTask: Task<Void, Never>?
    /// The client of the pairing in progress, to withdraw its request.
    private var pairingClient: SunlightClient?
    /// `features` of the server being paired, read before the Mac has a token.
    private var pairingFeatures: [String] = []
    private var connectTask: Task<Void, Never>?
    private var libraryRefresh: DispatchWorkItem?
    private var retryTimer: Timer?
    /// Reads the downloads again while one waits on the PC (see `refreshDownloads`).
    private var waitingTimer: Timer?
    /// Changes when the host or the pairing changes, so late answers are dropped.
    private var generation = 0

    init(store: SunlightStore = .shared, discovery: SunlightDiscovery = .shared, prober: SunlightProber = .shared,
         identities: SunlightIdentityProviding? = MoonlightClientIdentity.shared) {
        self.store = store
        self.discovery = discovery
        self.prober = prober
        self.identities = identities
        prompts.onNote = { [weak self] note in
            self?.onNotice?(.promptClosed(note))
        }
        prompts.onCreated = { [weak self] prompt in
            self?.onNotice?(.promptCreated(prompt))
        }
    }

    deinit {
        stream?.stop()
        pairingTask?.cancel()
        connectTask?.cancel()
        retryTimer?.invalidate()
        if discoveryObserver != nil {
            discovery.release()
        }
    }

    var isPaired: Bool {
        record?.isPaired == true
    }

    var isConnected: Bool {
        status == .connected
    }

    /// Whether the companion can replace Sunshine's app list: connected, on its way, or absent.
    var libraryPhase: SunlightLibraryPhase {
        var isUnreachable = false
        if case .unreachable = status {
            isUnreachable = true
        }
        return SunlightLibraryPhase(isPaired: isPaired, isConnected: isConnected, isConnecting: status == .connecting,
                                    isUnreachable: isUnreachable)
    }

    /// Paired through Sunshine's pairing: no PIN and no token, and unpairing is done in Sunshine.
    var usesSunshinePairing: Bool {
        isPaired && record?.authMode == .sunshine
    }

    /// The user chose Forget for the Sunshine pairing, which could be used again.
    var canUseSunshinePairing: Bool {
        !isPaired && record?.ignoresSunshinePairing == true && host?.sunshineFingerprint != nil
    }

    /// The address to use: the typed one, else Bonjour's, else the one found by probing the host's
    /// addresses, else the saved one.
    var endpoint: SunlightEndpoint? {
        if record?.isManual == true, let endpoint = record?.endpoint {
            return endpoint
        }
        return advertisement?.endpoint ?? probed?.endpoint ?? record?.endpoint
    }

    var serverName: String? {
        info?.name ?? record?.name ?? advertisement?.name ?? probed?.info.name
    }

    func provider(_ id: String) -> SunlightProvider? {
        providers[id]
    }

    /// Whether the server has an addition listed in `features` of /v1/info.
    func has(_ feature: String) -> Bool {
        info?.has(feature) ?? false
    }

    /// Free and total space of the disks holding the libraries, each disk counted once.
    var diskSpace: (free: Int64, total: Int64)? {
        if let disks, let total = disks.totalBytes, total > 0 {
            return (disks.freeBytes ?? 0, total)
        }
        // Without /v1/libraries, libraries on the same disk report the same numbers.
        var seen = Set<[Int64]>()
        var free: Int64 = 0
        var total: Int64 = 0
        for library in libraries {
            guard let size = library.totalBytes, size > 0 else { continue }
            let disk = [size, library.freeBytes ?? 0]
            if seen.insert(disk).inserted {
                free += library.freeBytes ?? 0
                total += size
            }
        }
        return total > 0 ? (free, total) : nil
    }

    func can(_ capability: String, _ key: SunlightGameKey) -> Bool {
        providers[key.provider]?.can(capability) ?? false
    }

    /// The game started by `sunlight launch`, if any is running.
    var activeSession: SunlightSession? {
        sessions.values.filter(\.isActive).max { ($0.startedAt?.date ?? .distantPast) < ($1.startedAt?.date ?? .distantPast) }
    }

    func activeSession(for key: SunlightGameKey) -> SunlightSession? {
        sessions.values.first { $0.key == key && $0.isActive }
    }

    // MARK: Host

    /// Follows the launcher's host. Nil stops everything.
    func setHost(_ host: SunlightHostRef?) {
        if host?.uuid == self.host?.uuid {
            self.host = host
            matchAdvertisement()
            return
        }
        // Leaving a host withdraws a PIN still waiting on its PC.
        cancelPairing()
        disconnect()
        generation += 1
        self.host = host
        shortcuts = nil
        pairing.reset()
        record = host.flatMap { store.record(forHost: $0.uuid) }
        advertisement = nil
        probed = nil
        guard host != nil else {
            if discoveryObserver != nil {
                discoveryObserver = nil
                discovery.release()
            }
            proberObserver = nil
            updateStatus()
            return
        }
        if discoveryObserver == nil {
            discovery.retain()
            discoveryObserver = discovery.$advertisements
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.matchAdvertisement() }
        }
        if proberObserver == nil {
            proberObserver = prober.$found
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.matchAdvertisement() }
        }
        sunshineTried = nil
        matchAdvertisement()
        if isPaired {
            connect()
        }
    }

    func stop() {
        setHost(nil)
    }

    private func matchAdvertisement() {
        guard let host else { return }
        let found: SunlightAdvertisement?
        if let serverID = record?.serverID, let paired = discovery.advertisement(serverID: serverID) {
            found = paired
        } else {
            found = discovery.advertisement(sunshineID: host.uuid, addresses: host.addresses)
        }
        // Only for the certificate Moonlight pins for the host now.
        let probe = prober.found[host.uuid].flatMap { result in
            SunlightSunshinePairing.sameFingerprint(result.info.fingerprint, host.sunshineFingerprint) ? result : nil
        }
        if found != advertisement || probe != probed {
            let previousEndpoint = endpoint
            advertisement = found
            probed = probe
            let discovered = found?.endpoint ?? probe?.endpoint
            if isPaired, record?.isManual != true, let endpoint = discovered, endpoint != record?.endpoint {
                store.updateEndpoint(endpoint, forHost: host.uuid)
                record = store.record(forHost: host.uuid)
            }
            // A paired companion that couldn't be reached was found, maybe at a new address.
            if isPaired, endpoint != nil, endpoint != previousEndpoint || isUnreachable {
                connect()
            }
        }
        updateStatus()
        trySunshinePairing()
    }

    /// Connects through Sunshine's pairing a companion found for a host Moonlight paired, once for each
    /// address and certificate. Older servers and other cases fall back to PIN pairing.
    private func trySunshinePairing() {
        guard let host, let fingerprint = host.sunshineFingerprint, !isPaired, !isTryingSunshine, !pairing.isActive,
              record?.ignoresSunshinePairing != true, let endpoint else { return }
        guard sunshineAttemptKey(endpoint, fingerprint) != sunshineTried else { return }
        if let probed, probed.endpoint == endpoint, !probed.info.has(SunlightSunshinePairing.feature) {
            // Found by probing, but too old to reuse Sunshine's pairing: PIN pairing is offered.
            return
        }
        connect()
    }

    private func sunshineAttemptKey(_ endpoint: SunlightEndpoint, _ fingerprint: String) -> String {
        "\(endpoint)|\(fingerprint)"
    }

    private var isUnreachable: Bool {
        if case .unreachable = status { return true }
        return false
    }

    private func updateStatus() {
        guard !isPaired else { return }
        let newStatus: Status = isTryingSunshine ? .connecting : host != nil && endpoint != nil ? .found : .notFound
        if status != newStatus {
            status = newStatus
        }
    }

    // MARK: Connection

    /// Connects to the companion: through Sunshine's pairing when the server serves the Sunshine certificate
    /// Moonlight pinned and accepts its client certificate, else with the token of a PIN pairing. Then loads
    /// the library and opens the event stream. Moonlight's identity and the token are read in the background:
    /// the Keychain may wait on a prompt, shown as connecting meanwhile.
    func connect() {
        guard let host else { return }
        let record = self.record
        let isPaired = record?.isPaired == true
        let sunshineFingerprint = host.sunshineFingerprint
        var advertised = advertisement?.endpoint != nil && advertisement?.endpoint == endpoint ? advertisement?.fingerprint : nil
        if advertised == nil, let probed, probed.endpoint == endpoint {
            advertised = probed.info.fingerprint
        }
        let precheck = SunlightSunshinePairing.precheck(sunshineFingerprint: sunshineFingerprint,
                                                        optedOut: record?.ignoresSunshinePairing == true,
                                                        advertisedFingerprint: advertised)
        guard isPaired || precheck == nil else { return }
        guard let endpoint else {
            status = .unreachable(String(localized: "Sunlight wasn't found on the network."))
            scheduleRetry()
            return
        }
        disconnect()
        if !isPaired, let sunshineFingerprint {
            isTryingSunshine = true
            sunshineTried = sunshineAttemptKey(endpoint, sunshineFingerprint)
        }
        status = .connecting
        let generation = generation
        let store = store
        let identities = identities
        connectTask = Task { [weak self] in
            let sunshine: (client: SunlightClient, info: SunlightInfo)?
            let next: SunlightAuthPolicy.Next
            /// The certificate to pin with the token.
            var tokenPin = record?.fingerprint
            if let precheck {
                (sunshine, next) = (nil, SunlightAuthPolicy.next(after: precheck, record: record))
            } else if let sunshineFingerprint {
                let identity = await identities?.identity()
                switch await SunlightSunshinePairing.attempt(endpoint: endpoint, sunshineFingerprint: sunshineFingerprint, identity: identity) {
                case .connected(let client, let info, _):
                    (sunshine, next) = ((client, info), .token)
                case .fallback(let fallback):
                    (sunshine, next) = (nil, SunlightAuthPolicy.next(after: fallback, record: record))
                    tokenPin = SunlightAuthPolicy.tokenPin(record: record, after: fallback, sunshineFingerprint: sunshineFingerprint)
                }
            } else {
                (sunshine, next) = (nil, .token)
            }
            let pin = tokenPin
            let token = sunshine == nil && next == .token ? await store.loadToken(forHost: host.uuid) : nil
            let client: SunlightClient? = await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, self.generation == generation else { return nil }
                self.isTryingSunshine = false
                if let sunshine, let sunshineFingerprint {
                    store.saveSunshinePairing(hostID: host.uuid, serverID: sunshine.info.id, name: sunshine.info.name,
                                              endpoint: endpoint, fingerprint: sunshineFingerprint)
                    self.record = store.record(forHost: host.uuid)
                    sunshine.client.language = Self.language
                    self.client = sunshine.client
                    return sunshine.client
                }
                switch next {
                case .retry(let error):
                    self.handle(error, retry: true)
                    return nil
                case .pin:
                    if isPaired {
                        // Paired through Sunshine, which no longer accepts this Mac, or a server that changed.
                        self.forgetLocally(notice: .unpaired(Self.sunshineRefusedMessage))
                    } else {
                        self.status = .notFound
                        self.updateStatus()
                    }
                    return nil
                case .token:
                    guard isPaired, let record, let token else {
                        // Paired but the token is gone from the Keychain.
                        self.forgetLocally(notice: nil)
                        return nil
                    }
                    if let pin, pin != record.fingerprint {
                        // The server now serves the Sunshine certificate Moonlight trusts for this host.
                        store.updateFingerprint(pin, forHost: host.uuid)
                        self.record = store.record(forHost: host.uuid)
                    }
                    do {
                        let client = try SunlightClient(endpoint: endpoint, fingerprint: pin ?? record.fingerprint, token: token)
                        client.language = Self.language
                        self.client = client
                        return client
                    } catch {
                        self.status = .unreachable(error.localizedDescription)
                        return nil
                    }
                }
            }
            guard let client else { return }
            do {
                let info: SunlightInfo
                if let known = sunshine?.info {
                    info = known
                } else {
                    info = try await client.info()
                    guard info.paired != false else {
                        throw SunlightError.unauthorized
                    }
                }
                async let providers = client.providers()
                async let games = client.games()
                async let downloads = client.downloads()
                async let sessions = client.sessions()
                let loaded = try await (providers, games, downloads, sessions)
                let system = try? await client.system()
                let disks = info.has("libraries") ? try? await client.libraries() : nil
                let shortcuts = await SunlightShortcuts.load(from: client, info: info)
                await MainActor.run { [weak self] in
                    guard let self, self.generation == generation else { return }
                    self.info = info
                    self.disks = disks
                    self.providers = Dictionary(loaded.0.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    self.games = loaded.1.filter { !$0.isShortcut }
                    self.shortcuts = shortcuts
                    self.downloads.replaceAll(loaded.2)
                    self.applySessions(loaded.3)
                    self.libraries = system?.libraries ?? []
                    self.status = .connected
                    self.retryTimer?.invalidate()
                    self.watchWaitingDownloads()
                    self.prompts.attach(client, info: info)
                    self.refreshSunshine()
                    self.openEventStream(client)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.generation == generation else { return }
                    self.handle(error, retry: true)
                }
            }
        }
    }

    private static var sunshineRefusedMessage: String {
        String(localized: "Sunshine no longer accepts this Mac's pairing with Sunlight. Pair with Sunlight using a PIN.")
    }

    private func disconnect() {
        connectTask?.cancel()
        connectTask = nil
        stream?.stop()
        stream = nil
        libraryRefresh?.cancel()
        retryTimer?.invalidate()
        retryTimer = nil
        waitingTimer?.invalidate()
        waitingTimer = nil
        client = nil
        prompts.detach()
        sunshine.setEnabled(false)
        isTryingSunshine = false
    }

    private func openEventStream(_ client: SunlightClient) {
        stream?.stop()
        let generation = generation
        var hasOpened = false
        let stream = SunlightEventStream(client: client, onEvent: { [weak self] event in
            guard let self, self.generation == generation else { return }
            self.handle(event)
        }, onStatus: { [weak self] status in
            guard let self, self.generation == generation, self.client === client else { return }
            switch status {
            case .open:
                if hasOpened || self.status != .connected {
                    // Back after a drop: what changed meanwhile isn't in the stream, and the server may have
                    // restarted as another version.
                    self.status = .connected
                    self.refreshLibrary()
                    self.refreshInfo(client)
                } else {
                    // A prompt created between GET /v1/prompts and the stream's start isn't in it: read them
                    // again (nothing without `prompts`).
                    self.prompts.reload()
                }
                hasOpened = true
            case .waiting:
                self.status = .unreachable(String(localized: "Reconnecting to Sunlight…"))
            case .unauthorized:
                self.forgetLocally(notice: .unpaired(self.unpairedMessage(SunlightError.unauthorized)))
            case .certificateChanged:
                // Connecting again tries Sunshine's pairing first: the server may now serve Sunshine's
                // certificate. Otherwise the changed certificate unpairs, for safety.
                self.connect()
            case .connecting, .stopped:
                break
            }
        })
        self.stream = stream
        stream.start()
    }

    /// Reads /v1/info again after the event stream reconnects: a server that restarted as another version
    /// gains or loses features, such as `prompts`.
    private func refreshInfo(_ client: SunlightClient) {
        let generation = generation
        Task { [weak self] in
            guard let info = try? await client.info() else { return }
            await MainActor.run { [weak self] in
                guard let self, self.generation == generation, self.client === client else { return }
                if info != self.info {
                    self.info = info
                }
                self.refreshSunshine()
                if info.has(SunlightPrompts.feature) != self.prompts.isEnabled {
                    self.prompts.attach(client, info: info)
                } else {
                    self.prompts.reload()
                }
            }
        }
    }

    private func scheduleRetry() {
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            guard let self, self.isPaired, !self.isConnected else { return }
            self.connect()
        }
    }

    /// 401: the server forgot this Mac, or Sunshine unpaired it. A changed certificate is treated the same way,
    /// for safety. Either way the companion is shown as not paired, with PIN pairing offered.
    private func handle(_ error: Error, retry: Bool = false) {
        switch SunlightAuthPolicy.reaction(to: error, retrying: retry) {
        case .unpair:
            forgetLocally(notice: .unpaired(unpairedMessage(error)))
        case .retry:
            status = .unreachable(error.localizedDescription)
            scheduleRetry()
        case .ignore:
            break
        }
    }

    private func unpairedMessage(_ error: Error) -> String {
        if usesSunshinePairing, (error as? SunlightError) == .unauthorized {
            return Self.sunshineRefusedMessage
        }
        return error.localizedDescription
    }

    private static var language: String? {
        Bundle.main.preferredLocalizations.first.map { String($0.prefix(2)) }
    }

    // MARK: Pairing

    /// Shows a PIN and asks Sunlight to pair; the PC's owner approves it.
    func startPairing() {
        guard let host, let endpoint, !pairing.isActive else { return }
        let client: SunlightClient
        do {
            // Pin the certificate announced with Bonjour, if any; otherwise trust the first answer.
            let fingerprint = advertisement?.endpoint == endpoint ? advertisement?.fingerprint : nil
            client = try SunlightClient(endpoint: endpoint, fingerprint: fingerprint, token: nil)
        } catch {
            pairing.start(pin: "")
            pairing.requestFailed(.invalidAddress)
            return
        }
        let pin = SunlightPairing.makePIN()
        // The loop of a pairing that ended may still be asleep: it must not touch this one.
        pairingTask?.cancel()
        pairing.start(pin: pin)
        pairingClient = client
        let generation = generation
        let isManual = record?.isManual == true
        pairingTask = Task { [weak self] in
            do {
                let info = try await client.info()
                await MainActor.run { [weak self] in
                    self?.pairingFeatures = info.features ?? []
                }
                let start = try await client.startPairing(name: Self.deviceName, pin: pin)
                let presented = client.trust.presentedFingerprint
                await self?.updatePairing(generation) { $0.requestAccepted(start, presentedFingerprint: presented) }
                let pairID = start.pairId
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard let self, await self.pairingIsWaiting(generation, pairID: pairID) else { return }
                    await self.updatePairing(generation, pairID: pairID) { $0.tick() }
                    do {
                        let status = try await client.pairingStatus(pairID)
                        await self.updatePairing(generation, pairID: pairID) { $0.statusReceived(status) }
                    } catch let error as SunlightError {
                        await self.updatePairing(generation, pairID: pairID) { $0.pollFailed(error) }
                    }
                    if !Task.isCancelled, case .approved(let token, let fingerprint, let serverID) = await self.pairingPhase(generation) {
                        await MainActor.run {
                            guard self.generation == generation, let fingerprint = fingerprint ?? presented else { return }
                            self.store.savePairing(hostID: host.uuid, serverID: serverID ?? info.id, name: info.name,
                                                   endpoint: endpoint, fingerprint: fingerprint, token: token, isManual: isManual)
                            self.record = self.store.record(forHost: host.uuid)
                            self.connect()
                        }
                        return
                    }
                }
            } catch {
                let failure = error as? SunlightError ?? .transport(error.localizedDescription)
                await self?.updatePairing(generation) { $0.requestFailed(failure) }
            }
        }
    }

    /// Stops waiting for approval, and withdraws the PIN on the PC when the server can.
    func cancelPairing() {
        pairingTask?.cancel()
        pairingTask = nil
        if let pairID = pairing.pendingPairID, let client = pairingClient, pairingFeatures.contains("pair_cancel") {
            Task {
                // 404 pair_not_found: already settled. Older servers without the endpoint answer 404 or 405.
                try? await client.cancelPairing(pairID)
            }
        }
        pairingClient = nil
        pairing.cancel()
    }

    /// Hides the result of a pairing that ended.
    func dismissPairing() {
        if !pairing.isActive {
            pairing.reset()
        }
    }

    private func updatePairing(_ generation: Int, _ change: @escaping (inout SunlightPairing) -> Void) async {
        await MainActor.run {
            guard self.generation == generation else { return }
            change(&self.pairing)
        }
    }

    /// Changes the pairing only while it's still the request `pairID`.
    private func updatePairing(_ generation: Int, pairID: String, _ change: @escaping (inout SunlightPairing) -> Void) async {
        await MainActor.run {
            guard self.generation == generation, self.pairing.pendingPairID == pairID else { return }
            change(&self.pairing)
        }
    }

    private func pairingIsWaiting(_ generation: Int, pairID: String) async -> Bool {
        await MainActor.run {
            self.generation == generation && self.pairing.pendingPairID == pairID
        }
    }

    private func pairingPhase(_ generation: Int) async -> SunlightPairing.Phase? {
        await MainActor.run {
            self.generation == generation ? self.pairing.phase : nil
        }
    }

    private static var deviceName: String {
        Foundation.Host.current().localizedName ?? "Mac"
    }

    /// Forgets the pairing on this Mac, and on the server when it supports it. A companion reached through
    /// Sunshine's pairing is only no longer used: the Mac is unpaired in Sunshine, not in Sunlight.
    func forget() {
        let plan = SunlightAuthPolicy.forget(record)
        if plan.revokesOnServer, let client, !client.usesClientIdentity {
            Task {
                // Older servers don't have DELETE /v1/pair: the device stays listed there until revoked.
                try? await client.unpair()
            }
        }
        if plan.ignoresSunshinePairing {
            forgetLocally(notice: .unpaired(Self.sunshineForgottenMessage), ignoringSunshine: true)
        } else {
            forgetLocally(notice: nil)
        }
    }

    static var sunshineForgottenMessage: String {
        String(localized: "This Mac no longer uses Sunlight. To unpair it, remove it from the paired clients in Sunshine.")
    }

    /// Uses Sunshine's pairing again after a Forget.
    func useSunshinePairing() {
        guard let host, record?.ignoresSunshinePairing == true else { return }
        store.useSunshinePairing(forHost: host.uuid)
        record = store.record(forHost: host.uuid)
        sunshineTried = nil
        trySunshinePairing()
    }

    private func forgetLocally(notice: SunlightNotice?, ignoringSunshine: Bool = false) {
        guard let host else { return }
        disconnect()
        generation += 1
        store.forgetPairing(hostID: host.uuid, ignoringSunshine: ignoringSunshine)
        record = store.record(forHost: host.uuid)
        // Not tried again at once: only when the address or the certificate changes, or the host is chosen again.
        if let endpoint, let fingerprint = host.sunshineFingerprint {
            sunshineTried = sunshineAttemptKey(endpoint, fingerprint)
        }
        info = nil
        games = []
        shortcuts = nil
        providers = [:]
        sessions = [:]
        pendingLaunch = nil
        libraries = []
        disks = nil
        detailed = [:]
        downloads.replaceAll([])
        status = .notFound
        updateStatus()
        if let notice {
            onNotice?(notice)
        }
    }

    /// An address typed in Settings ("pc.local", "192.168.1.10:47900"), or nil to rely on Bonjour.
    @discardableResult
    func setManualAddress(_ text: String?) -> Bool {
        guard let host else { return false }
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            store.setManualEndpoint(nil, forHost: host.uuid)
        } else {
            guard let endpoint = SunlightEndpoint(parsing: trimmed) else { return false }
            store.setManualEndpoint(endpoint, forHost: host.uuid)
        }
        record = store.record(forHost: host.uuid)
        if isPaired {
            connect()
        } else {
            updateStatus()
            trySunshinePairing()
        }
        return true
    }

    // MARK: Library

    func refreshLibrary(rescan: Bool = false) {
        guard let client else { return }
        let generation = generation
        let usesLibraries = has("libraries")
        let info = info
        Task { [weak self] in
            do {
                let games = try await client.games(refresh: rescan).filter { !$0.isShortcut }
                let downloads = try? await client.downloads()
                let sessions = try? await client.sessions()
                let system = try? await client.system()
                let disks = usesLibraries ? try? await client.libraries() : nil
                let shortcuts = await SunlightShortcuts.load(from: client, info: info)
                await MainActor.run { [weak self] in
                    guard let self, self.generation == generation else { return }
                    if let disks, disks != self.disks {
                        self.disks = disks
                    }
                    if games != self.games {
                        self.games = games
                    }
                    if shortcuts != self.shortcuts {
                        self.shortcuts = shortcuts
                    }
                    if let downloads {
                        self.downloads.replaceAll(downloads)
                    }
                    if let sessions {
                        self.applySessions(sessions)
                    }
                    if let libraries = system?.libraries, libraries != self.libraries {
                        self.libraries = libraries
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.generation == generation else { return }
                    self.handle(error)
                }
            }
        }
    }

    /// Coalesces bursts of library.changed.
    private func scheduleLibraryRefresh() {
        libraryRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.refreshLibrary()
        }
        libraryRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    /// Fetches one game again, after it changed.
    func refreshGame(_ key: SunlightGameKey) {
        guard let client else { return }
        let generation = generation
        let withDetails = detailed[key] != nil
        Task { [weak self] in
            do {
                let game = try await client.game(key, details: withDetails)
                await MainActor.run { [weak self] in
                    guard let self, self.generation == generation else { return }
                    self.replace(game)
                    if withDetails {
                        self.detailed[key] = game
                    }
                }
            } catch SunlightError.api(404, _, _) {
                await MainActor.run { [weak self] in
                    guard let self, self.generation == generation else { return }
                    self.games.removeAll { $0.key == key }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.generation == generation else { return }
                    self.handle(error)
                }
            }
        }
    }

    /// Loads a game's description, screenshots and artwork for its page.
    func loadDetails(_ key: SunlightGameKey) {
        guard let client, detailed[key] == nil else { return }
        let generation = generation
        Task { [weak self] in
            guard let game = try? await client.game(key) else { return }
            await MainActor.run { [weak self] in
                guard let self, self.generation == generation else { return }
                self.detailed[key] = game
                self.replace(game)
            }
        }
    }

    private func replace(_ game: SunlightGame) {
        var game = game
        // Keep the list free of details, which are large.
        game.details = nil
        if game.isShortcut || game.provider == SunlightShortcuts.provider {
            // A shortcut changed (its artwork, say): never added to the games.
            if let index = shortcuts?.firstIndex(where: { $0.key == game.key }) {
                shortcuts?[index] = game
            }
            return
        }
        if let index = games.firstIndex(where: { $0.key == game.key }) {
            if games[index] != game {
                let artworkChanged = games[index].artwork != game.artwork
                games[index] = game
                if artworkChanged {
                    onArtworkChange?(game.key)
                }
            }
        } else {
            games.append(game)
            games.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    private func applySessions(_ list: SunlightSessionList) {
        let sessions = Dictionary((list.sessions ?? []).filter(\.isActive).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        if sessions != self.sessions {
            self.sessions = sessions
        }
        pendingLaunch = list.pending
    }

    /// Reads the sessions again (GET /v1/sessions), in case an event was lost: the stream window does it while
    /// its loading screen waits for the game.
    func refreshSessions() {
        guard let client, isConnected else { return }
        let generation = self.generation
        Task { @MainActor [weak self] in
            guard let list = try? await client.sessions(), let self, self.generation == generation else { return }
            self.applySessions(list)
        }
    }

    // MARK: Actions

    private func requireClient() throws -> SunlightClient {
        guard let client, isConnected else {
            throw SunlightError.transport(String(localized: "Sunlight isn't connected."))
        }
        return client
    }

    /// Runs a request, and handles a lost pairing.
    private func perform<T>(_ request: @escaping (SunlightClient) async throws -> T) async throws -> T {
        let client = try await MainActor.run { try self.requireClient() }
        do {
            return try await request(client)
        } catch {
            await MainActor.run { self.handle(error) }
            throw error
        }
    }

    func install(_ key: SunlightGameKey, library: String? = nil) async throws {
        let download = try await perform { try await $0.install(key, library: library) }
        await MainActor.run {
            if let download {
                self.downloads.update(download)
            } else if let game = self.games.first(where: { $0.key == key }) {
                self.downloads.update(SunlightDownload(provider: key.provider, id: key.id, name: game.name, state: SunlightInstallState.installRequested.rawValue))
            }
        }
    }

    func uninstall(_ key: SunlightGameKey) async throws {
        let download = try await perform { try await $0.uninstall(key) }
        await MainActor.run {
            if let download, download.installState == .uninstalling {
                self.downloads.update(download)
            } else {
                let name = self.games.first { $0.key == key }?.name
                self.downloads.setState(SunlightInstallState.uninstalling.rawValue, for: SunlightGameRef(provider: key.provider, id: key.id, name: name))
            }
        }
    }

    func cancelInstall(_ key: SunlightGameKey) async throws {
        let download = try await perform { try await $0.cancelInstall(key) }
        await MainActor.run {
            guard let download else { return }
            if download.installState.isBusy {
                // Removing the partial download, with the server's hint while it waits.
                self.downloads.update(download)
            } else if download.installState == .notInstalled {
                self.downloads.remove(key)
            }
        }
    }

    /// Reads the downloads every few seconds while one waits on the PC.
    private func watchWaitingDownloads() {
        waitingTimer?.invalidate()
        waitingTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            guard let self, self.downloads.hasWaitingDownloads else { return }
            self.refreshDownloads()
        }
    }

    /// Reads the downloads again: the hint of one waiting on the PC or on the store client's restart changes
    /// without an event.
    func refreshDownloads() {
        guard let client, isConnected else { return }
        let generation = generation
        Task { @MainActor [weak self] in
            guard let list = try? await client.downloads(), let self, self.generation == generation else { return }
            self.downloads.replaceAll(list)
        }
    }

    func pause(_ key: SunlightGameKey) async throws {
        try await perform { try await $0.pause(key) }
    }

    func resume(_ key: SunlightGameKey) async throws {
        try await perform { try await $0.resume(key) }
    }

    func update(_ key: SunlightGameKey) async throws {
        try await perform { try await $0.update(key) }
    }

    /// Queues the game; returns the Sunshine app to stream. `timeout`: how long Sunlight waits for the
    /// stream, on servers with `launch_options` (2 minutes otherwise).
    func launch(_ key: SunlightGameKey, timeout: Int?) async throws -> String {
        let timeout = has("launch_options") ? timeout : nil
        let response = try await perform { try await $0.launch(key, timeout: timeout) }
        await MainActor.run {
            self.pendingLaunch = response.pending
        }
        return response.sunshineApp ?? "Sunlight"
    }

    /// Drops the game queued for Sunlight's app, when the user gives up before the stream starts.
    func cancelLaunch(_ key: SunlightGameKey) {
        guard has("launch_options"), pendingLaunch?.key == key, let client else { return }
        pendingLaunch = nil
        Task {
            try? await client.cancelLaunch(key)
        }
    }

    /// Favorite and hidden marks, shared by every client of the PC (servers with `marks`).
    func setMark(favorite: Bool? = nil, hidden: Bool? = nil, _ key: SunlightGameKey) async throws {
        let marks: SunlightMarks
        if let favorite {
            marks = try await perform { try await $0.setFavorite(favorite, key) }
        } else if let hidden {
            marks = try await perform { try await $0.setHidden(hidden, key) }
        } else {
            return
        }
        await MainActor.run {
            if let index = self.games.firstIndex(where: { $0.key == key }) {
                self.games[index].favorite = marks.favorite ?? false
                self.games[index].hidden = marks.hidden ?? false
            }
        }
    }

    func stop(_ key: SunlightGameKey) async throws {
        try await perform { try await $0.stop(key) }
    }

    /// An image of the library: from the server (with the token) or a CDN.
    func imageData(_ text: String) async throws -> Data {
        guard let client, let url = client.resolve(text) else {
            throw SunlightError.invalidAddress
        }
        return try await client.data(from: url)
    }

    // MARK: Events

    private func name(of ref: SunlightGameRef) -> String {
        ref.name ?? games.first { $0.key == ref.key }?.name ?? ref.id
    }

    private func handle(_ event: SunlightEvent) {
        // A runtime the store installs for a game (Steam Linux Runtime): under that game's download only.
        if downloads.applyDependency(event.kind) {
            return
        }
        switch event.kind {
        case .snapshot(let downloads, let sessions, let prompts):
            if let prompts {
                self.prompts.replaceAll(prompts)
            }
            self.downloads.replaceAll(downloads)
            applySessions(SunlightSessionList(sessions: sessions, pending: pendingLaunch))
        case .download(let download, let attention):
            if attention {
                downloads.flagAttention(download)
                let name = download.name ?? name(of: SunlightGameRef(provider: download.provider, id: download.id))
                onNotice?(.needsAttention(name, state: downloads[download.key]?.installState ?? download.installState, hint: download.hint))
            } else {
                downloads.update(download)
            }
        case .downloadState(let ref, _, let to):
            if let to, to != SunlightInstallState.installed.rawValue, to != SunlightInstallState.notInstalled.rawValue {
                downloads.setState(to, for: ref)
            } else {
                downloads.remove(ref.key)
            }
            refreshGame(ref.key)
        case .installFinished(let ref):
            downloads.remove(ref.key)
            refreshGame(ref.key)
            onNotice?(.installFinished(name(of: ref)))
        case .installExpired(let ref):
            downloads.remove(ref.key)
            refreshGame(ref.key)
            onNotice?(.installExpired(name(of: ref)))
        case .installCancelled(let ref):
            downloads.remove(ref.key)
            refreshGame(ref.key)
            onNotice?(.installCancelled(name(of: ref)))
        case .uninstallRequested(let ref):
            downloads.setState(SunlightInstallState.uninstalling.rawValue, for: ref)
        case .uninstallFinished(let ref):
            downloads.remove(ref.key)
            refreshGame(ref.key)
            onNotice?(.uninstallFinished(name(of: ref)))
        case .libraryChanged:
            scheduleLibraryRefresh()
        case .artworkUpdated(let ref, let artwork):
            if let artwork, let index = games.firstIndex(where: { $0.key == ref.key }) {
                games[index].artwork = artwork
                if detailed[ref.key] != nil {
                    detailed[ref.key]?.artwork = artwork
                }
                onArtworkChange?(ref.key)
            } else {
                refreshGame(ref.key)
            }
        case .metadataUpdated(let ref):
            refreshGame(ref.key)
        case .launchRequested(let pending):
            pendingLaunch = pending
        case .launchCancelled(let pending):
            if pending == nil || pending?.key == pendingLaunch?.key {
                pendingLaunch = nil
            }
        case .sessionChanged(let type, let session):
            if type == "game.stopped" || !session.isActive {
                sessions[session.id] = nil
                recordEnd(session)
            } else {
                sessions[session.id] = session
            }
            if pendingLaunch?.key == session.key {
                pendingLaunch = nil
            }
            // The desktop and Big Picture aren't games: no "game started" notice.
            if type == "game.started", session.provider != SunlightShortcuts.provider {
                onNotice?(.gameStarted(session.name ?? name(of: SunlightGameRef(provider: session.provider, id: session.gameId))))
            }
        case .gameReady(let session, _):
            // Keeps what an earlier event knew of the session; the stream window reads `ready` from here.
            if session.isActive {
                var merged = sessions[session.id] ?? session
                merged.ready = true
                merged.readyAt = session.readyAt ?? merged.readyAt
                merged.readyReason = session.readyReason
                merged.detection = session.detection ?? merged.detection
                merged.state = session.state ?? merged.state
                sessions[session.id] = merged
            }
        case .pairingRequested:
            break
        case .promptCreated(let prompt):
            prompts.received(prompt)
        case .promptClosed(let closure):
            prompts.closed(closure)
        case .marksUpdated(let marks):
            let key = SunlightGameKey(provider: marks.provider, id: marks.id)
            if let index = games.firstIndex(where: { $0.key == key }) {
                // Omitted when false.
                games[index].favorite = marks.favorite ?? false
                games[index].hidden = marks.hidden ?? false
            }
        case .activityUpdated(let ref, let activity):
            if let activity, let index = games.firstIndex(where: { $0.key == ref.key }) {
                games[index].activity = activity
                if let last = activity.lastPlayed, (games[index].lastPlayed?.date ?? .distantPast) < (last.date ?? .distantPast) {
                    games[index].lastPlayed = last
                }
            } else {
                refreshGame(ref.key)
            }
        case .sunshineStatus(let status):
            sunshine.apply(status)
        case .sunshineRestarted(let restarted):
            sunshine.apply(restarted)
        case .other(let ref):
            if let ref {
                refreshGame(ref.key)
            }
        }
    }

    private func recordEnd(_ session: SunlightSession) {
        var ended = endedSessions
        if ended.count >= 20, let oldest = ended.values.min(by: { ($0.endedAt?.date ?? .distantPast) < ($1.endedAt?.date ?? .distantPast) }) {
            ended[oldest.id] = nil
        }
        ended[session.id] = session
        endedSessions = ended
    }

    // MARK: Sunshine

    /// Reads Sunshine's health, on servers with `sunshine_restart`.
    func refreshSunshine() {
        guard let client, has(SunshineHealth.feature) else {
            sunshine.setEnabled(false)
            return
        }
        sunshine.setEnabled(true)
        let generation = generation
        Task { [weak self] in
            let result: Result<SunshineStatus, Error>
            do {
                result = .success(try await client.sunshineStatus())
            } catch {
                result = .failure(error)
            }
            await MainActor.run { [weak self] in
                guard let self, self.generation == generation, self.client === client else { return }
                self.sunshine.apply(result)
            }
        }
    }

    /// Asks Sunlight to restart Sunshine and waits until it's back.
    @MainActor
    func restartSunshine() async throws {
        guard let client, has(SunshineHealth.feature) else {
            throw SunlightError.api(status: 501, code: "not_supported", message: String(localized: "This version of Sunlight can't restart Sunshine."))
        }
        try await sunshine.performRestart(with: client)
    }
}
