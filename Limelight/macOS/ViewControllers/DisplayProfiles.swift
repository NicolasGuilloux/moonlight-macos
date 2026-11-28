//
//  DisplayProfiles.swift
//  Moonlight for macOS
//
//  Screen profiles decide every stream video and audio setting. Every screen the Mac has
//  shown is remembered with its native capabilities. Each screen has one video profile per
//  network profile (Ethernet, WiFi, On the Go), derived from the screen's capabilities until
//  the user edits it, and one set of audio settings. Profiles are shared by every host.
//

import AppKit
import Combine
import Network
import VideoToolbox

enum NetworkProfile: String, Codable, CaseIterable, Identifiable {
    case ethernet
    case wifi
    case onTheGo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ethernet: return String(localized: "Ethernet")
        case .wifi: return String(localized: "WiFi")
        case .onTheGo: return String(localized: "On the Go")
        }
    }
}

struct StreamProfile: Codable, Hashable {
    var width: Int
    var height: Int
    var fps: Int
    var bitrateKbps: Int
    var hdr: Bool
    var hevc: Bool

    /// Used only if no screen can be read.
    static let fallback = StreamProfile(width: 1920, height: 1080, fps: 60, bitrateKbps: 20000, hdr: false, hevc: false)

    /// Bitrate choices in Mbps, shared with the host settings' bitrate slider.
    static let bitrateStepsMbps: [Float] = [
        0.5, 1, 1.5, 2, 2.5, 3, 4, 5, 6, 7, 8, 9, 10, 12, 15, 18, 20, 25,
        30, 40, 50, 60, 70, 80, 90, 100, 120, 150,
    ]

    /// Same estimate as Moonlight for PC and Android: 10 Mbps for 1080p at 30 FPS, scaled by
    /// pixel count, and by frame rate with diminishing returns above 60 FPS.
    static func suggestedBitrateKbps(width: Int, height: Int, fps: Int) -> Int {
        let table: [(pixels: Double, mbps: Double)] = [
            (640 * 360, 1), (854 * 480, 2), (1280 * 720, 5), (1920 * 1080, 10),
            (2560 * 1440, 20), (3840 * 2160, 40),
        ]
        let pixels = Double(width * height)
        var resolutionFactor = table.last!.mbps * pixels / table.last!.pixels
        for (lower, upper) in zip(table, table.dropFirst()) where pixels <= upper.pixels {
            let t = max(0, (pixels - lower.pixels) / (upper.pixels - lower.pixels))
            resolutionFactor = lower.mbps + t * (upper.mbps - lower.mbps)
            break
        }
        let fpsValue = Double(fps)
        let frameRateFactor = (fpsValue <= 60 ? fpsValue : (fpsValue / 60).squareRoot() * 60) / 30
        return Int(resolutionFactor * frameRateFactor * 1000)
    }

    /// The closest bitrate the slider offers.
    static func nearestBitrateStepKbps(_ kbps: Int) -> Int {
        let mbps = Float(kbps) / 1000
        let step = bitrateStepsMbps.min { abs($0 - mbps) < abs($1 - mbps) }!
        return Int(step * 1000)
    }
}

/// Audio settings of a screen, shared by its network profiles.
struct ScreenAudioSettings: Codable, Hashable {
    var playAudioOnHost = false
    /// Stream volume, from 0 to 1.
    var volume: Double = 1
}

/// What a screen can do, expressed in physical (native panel) pixels.
struct DisplayScreenInfo: Codable, Hashable {
    let key: String
    let name: String
    let nativeWidth: Int
    let nativeHeight: Int
    /// Native height of the area below the camera housing. Equals `nativeHeight` without a notch.
    let heightBelowNotch: Int
    let fps: Int
    let hdr: Bool

    var hasNotch: Bool { heightBelowNotch < nativeHeight }

    init?(screen: NSScreen) {
        guard let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
            return nil
        }

        key = "\(CGDisplayVendorNumber(displayID))-\(CGDisplayModelNumber(displayID))-\(CGDisplaySerialNumber(displayID))"
        name = screen.localizedName

        let nativeSize = Self.nativePixelSize(of: displayID) ?? CGSize(
            width: screen.frame.width * screen.backingScaleFactor,
            height: screen.frame.height * screen.backingScaleFactor
        )
        nativeWidth = Self.even(nativeSize.width)
        nativeHeight = Self.even(nativeSize.height)

        // The notch strip is given in points of the current mode; convert it to a share of the panel.
        let notchPoints = screen.safeAreaInsets.top
        if notchPoints > 0, screen.frame.height > 0 {
            heightBelowNotch = Self.even(nativeSize.height * (screen.frame.height - notchPoints) / screen.frame.height)
        } else {
            heightBelowNotch = nativeHeight
        }

        if screen.maximumFramesPerSecond > 0 {
            fps = screen.maximumFramesPerSecond
        } else if let mode = CGDisplayCopyDisplayMode(displayID), mode.refreshRate > 0 {
            fps = Int(mode.refreshRate.rounded())
        } else {
            fps = 60
        }

        // Screens without extended dynamic range report exactly 1.0.
        hdr = screen.maximumPotentialExtendedDynamicRangeColorComponentValue > 1.0
    }

    /// The screen showing the key window, which is where a new stream window opens.
    static var main: DisplayScreenInfo? {
        (NSScreen.main ?? NSScreen.screens.first).flatMap(DisplayScreenInfo.init(screen:))
    }

    static var connected: [DisplayScreenInfo] {
        NSScreen.screens.compactMap(DisplayScreenInfo.init(screen:))
    }

    /// Largest resolution that native full screen shows without black bars.
    var fullScreenResolution: (width: Int, height: Int) {
        (nativeWidth, heightBelowNotch)
    }

    /// Resolutions offered in the profile editor, largest first.
    var resolutionPresets: [(label: String, width: Int, height: Int)] {
        var presets = [(label: "Native", width: nativeWidth, height: nativeHeight)]
        if hasNotch {
            presets.append((label: "Below the Notch", width: nativeWidth, height: heightBelowNotch))
        }
        let base = fullScreenResolution
        for percent in [75, 50] {
            let size = scaled(base, by: Double(percent) / 100)
            presets.append((label: "\(percent)%", width: size.width, height: size.height))
        }
        return presets
    }

    /// Frame rates offered in the profile editor.
    var fpsChoices: [Int] {
        Array(Set([30, 60, 90, 120, 144].filter { $0 <= max(fps, 60) } + [fps])).sorted()
    }

    /// Profile used until the user edits it: the screen's capabilities, adapted to the network.
    func defaultProfile(for network: NetworkProfile) -> StreamProfile {
        let hevcSupported = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
        let base = fullScreenResolution
        let size: (width: Int, height: Int)
        let frameRate: Int
        let useHdr: Bool
        let bitrateShare: Double

        switch network {
        case .ethernet:
            size = base
            frameRate = fps
            useHdr = hdr
            bitrateShare = 1
        case .wifi:
            size = base
            frameRate = min(fps, 60)
            useHdr = hdr
            bitrateShare = 0.6
        case .onTheGo:
            size = base.height > 1440 ? scaled(base, by: 0.5) : base
            frameRate = min(fps, 60)
            useHdr = false
            bitrateShare = 0.5
        }

        let bitrate = Double(StreamProfile.suggestedBitrateKbps(width: size.width, height: size.height, fps: frameRate)) * bitrateShare
        return StreamProfile(
            width: size.width,
            height: size.height,
            fps: frameRate,
            bitrateKbps: StreamProfile.nearestBitrateStepKbps(Int(bitrate)),
            hdr: useHdr && hevcSupported,
            hevc: hevcSupported
        )
    }

    /// True when a stream of this size fits the whole panel better than the area below the notch.
    func resolutionCoversNotch(width: Int, height: Int) -> Bool {
        guard hasNotch, width > 0, height > 0 else {
            return false
        }
        let aspect = Double(width) / Double(height)
        let fullAspect = Double(nativeWidth) / Double(nativeHeight)
        let belowNotchAspect = Double(nativeWidth) / Double(heightBelowNotch)
        return abs(aspect - fullAspect) < abs(aspect - belowNotchAspect)
    }

    private func scaled(_ size: (width: Int, height: Int), by factor: Double) -> (width: Int, height: Int) {
        (Self.even(CGFloat(Double(size.width) * factor)), Self.even(CGFloat(Double(size.height) * factor)))
    }

    /// Largest mode flagged as native by the display, which is the physical panel size.
    /// The current mode can be larger than the panel when macOS uses a scaled "More Space" mode.
    private static func nativePixelSize(of displayID: CGDirectDisplayID) -> CGSize? {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode], !modes.isEmpty else {
            return nil
        }
        let kDisplayModeNativeFlag: UInt32 = 0x02000000
        let nativeModes = modes.filter { $0.ioFlags & kDisplayModeNativeFlag != 0 }
        let candidates = nativeModes.isEmpty ? modes : nativeModes
        guard let largest = candidates.max(by: { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }) else {
            return nil
        }
        return CGSize(width: largest.pixelWidth, height: largest.pixelHeight)
    }

    private static func even(_ value: CGFloat) -> Int {
        Int((value / 2).rounded()) * 2
    }
}

struct ScreenRecord: Codable, Hashable, Identifiable {
    var screen: DisplayScreenInfo
    var firstSeen: Date
    var lastSeen: Date

    var id: String { screen.key }
}

/// Stream values for the main screen and the active network profile.
struct ResolvedDisplaySettings: Equatable {
    let screen: DisplayScreenInfo
    let network: NetworkProfile
    let profile: StreamProfile
    let audio: ScreenAudioSettings
    /// The stream should be shown over the whole panel, including the area beside the notch.
    var coversNotch: Bool { screen.resolutionCoversNotch(width: profile.width, height: profile.height) }
}

final class ScreenProfileStore: ObservableObject {
    static let shared = ScreenProfileStore()

    /// `networkSelection` value that follows the detected connection.
    static let automaticNetwork = "automatic"

    private enum Keys {
        static let history = "screenProfileHistory"
        static let profiles = "screenProfileCustomProfiles"
        static let networkSelection = "screenProfileNetworkSelection"
        static let audio = "screenProfileAudio"
    }

    /// Every screen seen so far, by screen key.
    @Published private(set) var history: [String: ScreenRecord] {
        didSet { save(history, forKey: Keys.history) }
    }
    /// Edited profiles: screen key, then network profile raw value. Missing entries use the default profile.
    @Published private(set) var customProfiles: [String: [String: StreamProfile]] {
        didSet { save(customProfiles, forKey: Keys.profiles) }
    }
    /// Edited audio settings by screen key. Missing entries use `ScreenAudioSettings()`.
    @Published private(set) var audioSettings: [String: ScreenAudioSettings] {
        didSet { save(audioSettings, forKey: Keys.audio) }
    }
    /// `automaticNetwork` or a `NetworkProfile` raw value.
    @Published var networkSelection: String {
        didSet { UserDefaults.standard.set(networkSelection, forKey: Keys.networkSelection) }
    }

    /// Screen shown in the Screens pane; nil shows the main screen.
    @Published var selectedScreenKey: String?

    @Published private(set) var detectedNetwork: NetworkProfile?
    @Published private(set) var mainScreen: DisplayScreenInfo?
    @Published private(set) var connectedKeys: Set<String> = []

    private var observers: [NSObjectProtocol] = []
    private let pathMonitor = NWPathMonitor()

    private init() {
        history = Self.load([String: ScreenRecord].self, forKey: Keys.history) ?? [:]
        customProfiles = Self.load([String: [String: StreamProfile]].self, forKey: Keys.profiles) ?? [:]
        audioSettings = Self.load([String: ScreenAudioSettings].self, forKey: Keys.audio) ?? [:]
        networkSelection = UserDefaults.standard.string(forKey: Keys.networkSelection) ?? Self.automaticNetwork

        refreshScreens()

        let center = NotificationCenter.default
        for name in [NSApplication.didChangeScreenParametersNotification, NSWindow.didBecomeKeyNotification, NSWindow.didChangeScreenNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshScreens()
            })
        }

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let network = Self.networkProfile(for: path)
            DispatchQueue.main.async {
                if self?.detectedNetwork != network {
                    self?.detectedNetwork = network
                }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "Moonlight network profile detection"))
    }

    /// Network profile in use: the one the user picked, or the detected one.
    var activeNetwork: NetworkProfile {
        NetworkProfile(rawValue: networkSelection) ?? detectedNetwork ?? .wifi
    }

    /// Screens to list in settings: main screen first, then other connected screens, then most recently seen.
    var sortedRecords: [ScreenRecord] {
        history.values.sorted { lhs, rhs in
            func rank(_ record: ScreenRecord) -> Int {
                record.screen.key == mainScreen?.key ? 0 : (connectedKeys.contains(record.screen.key) ? 1 : 2)
            }
            if rank(lhs) != rank(rhs) {
                return rank(lhs) < rank(rhs)
            }
            return lhs.lastSeen > rhs.lastSeen
        }
    }

    var selectedRecord: ScreenRecord? {
        selectedScreenKey.flatMap { history[$0] }
            ?? mainScreen.flatMap { history[$0.key] }
            ?? sortedRecords.first
    }

    /// Records connected screens in the history and notes which one is the main screen.
    func refreshScreens() {
        let connected = DisplayScreenInfo.connected
        let now = Date()
        var updatedHistory = history
        var historyChanged = false

        for screen in connected {
            if var record = updatedHistory[screen.key] {
                // Limit writes: the key window changes often.
                if record.screen != screen || now.timeIntervalSince(record.lastSeen) > 60 {
                    record.screen = screen
                    record.lastSeen = now
                    updatedHistory[screen.key] = record
                    historyChanged = true
                }
            } else {
                updatedHistory[screen.key] = ScreenRecord(screen: screen, firstSeen: now, lastSeen: now)
                historyChanged = true
            }
        }

        if historyChanged { history = updatedHistory }

        let keys = Set(connected.map(\.key))
        if keys != connectedKeys { connectedKeys = keys }

        let main = DisplayScreenInfo.main
        if main != mainScreen { mainScreen = main }
    }

    func profile(forScreen screen: DisplayScreenInfo, network: NetworkProfile) -> StreamProfile {
        customProfiles[screen.key]?[network.rawValue] ?? screen.defaultProfile(for: network)
    }

    func isCustomized(screen: DisplayScreenInfo, network: NetworkProfile) -> Bool {
        customProfiles[screen.key]?[network.rawValue] != nil
    }

    /// Saving the default profile removes the customization, so the profile keeps following the defaults.
    func setProfile(_ profile: StreamProfile, forScreen screen: DisplayScreenInfo, network: NetworkProfile) {
        var screenProfiles = customProfiles[screen.key] ?? [:]
        screenProfiles[network.rawValue] = profile == screen.defaultProfile(for: network) ? nil : profile
        customProfiles[screen.key] = screenProfiles.isEmpty ? nil : screenProfiles
    }

    func resetProfile(forScreen screen: DisplayScreenInfo, network: NetworkProfile) {
        var screenProfiles = customProfiles[screen.key] ?? [:]
        screenProfiles.removeValue(forKey: network.rawValue)
        customProfiles[screen.key] = screenProfiles.isEmpty ? nil : screenProfiles
    }

    func audio(forScreen screen: DisplayScreenInfo) -> ScreenAudioSettings {
        audioSettings[screen.key] ?? ScreenAudioSettings()
    }

    func setAudio(_ audio: ScreenAudioSettings, forScreen screen: DisplayScreenInfo) {
        let volumeChanged = audio.volume != self.audio(forScreen: screen).volume
        audioSettings[screen.key] = audio == ScreenAudioSettings() ? nil : audio
        if volumeChanged {
            // A running stream applies the new volume right away.
            NotificationCenter.default.post(name: Notification.Name("volumeSettingChanged"), object: nil)
        }
    }

    /// Removes a disconnected screen and its edited settings. It comes back with defaults when reconnected.
    func forgetScreen(withKey key: String) {
        if selectedScreenKey == key {
            selectedScreenKey = nil
        }
        history.removeValue(forKey: key)
        customProfiles.removeValue(forKey: key)
        audioSettings.removeValue(forKey: key)
    }

    /// Settings for a screen and the active network profile, without refreshing anything. Safe in view bodies.
    func resolve(on screen: DisplayScreenInfo?) -> ResolvedDisplaySettings? {
        guard let screen else {
            return nil
        }
        let network = activeNetwork
        return ResolvedDisplaySettings(
            screen: screen,
            network: network,
            profile: profile(forScreen: screen, network: network),
            audio: audio(forScreen: screen)
        )
    }

    /// Settings for the screen that is the main screen right now.
    func resolveForMainScreen() -> ResolvedDisplaySettings? {
        refreshScreens()
        return resolve(on: mainScreen)
    }

    /// Wired: Ethernet. Personal hotspot, cellular or other metered connection: On the Go. Otherwise WiFi.
    private static func networkProfile(for path: NWPath) -> NetworkProfile? {
        guard path.status == .satisfied else {
            return nil
        }
        if path.isExpensive || path.usesInterfaceType(.cellular) {
            return .onTheGo
        }
        if path.usesInterfaceType(.wiredEthernet) {
            return .ethernet
        }
        if path.usesInterfaceType(.wifi) {
            return .wifi
        }
        // A VPN hides the physical interface; look at what is available underneath.
        return path.availableInterfaces.contains { $0.type == .wiredEthernet } ? .ethernet : .wifi
    }

    private func save<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? PropertyListEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func load<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else {
            return nil
        }
        return try? PropertyListDecoder().decode(type, from: data)
    }
}
