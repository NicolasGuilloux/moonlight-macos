//
//  DisplayProfiles.swift
//  Moonlight for macOS
//
//  Display profiles decide the stream resolution, frame rate and HDR mode.
//  They are shared by every host; each host's settings pick which one to use.
//

import AppKit
import Combine

/// Identifiers of the built-in display profile choices. Saved profiles use a UUID string.
enum DisplayProfileID {
    /// Use the resolution, FPS and HDR values stored in the host's own settings.
    static let manual = "manual"
    /// Match the main screen at stream start.
    static let auto = "auto"
    /// Pick a profile from the screen that is the main screen at stream start.
    static let perScreen = "perScreen"
}

struct DisplayProfile: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var width: Int
    var height: Int
    var fps: Int
    var hdr: Bool
}

struct ScreenRule: Codable, Hashable {
    var screenName: String
    var profileID: String
}

/// What the screen can do, expressed in physical (native panel) pixels.
struct DisplayScreenInfo: Hashable {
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

    func autoResolution(avoidingNotch: Bool) -> CGSize {
        CGSize(width: nativeWidth, height: avoidingNotch ? heightBelowNotch : nativeHeight)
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

/// Stream values chosen by a display profile.
struct ResolvedDisplaySettings: Equatable {
    let width: Int
    let height: Int
    let fps: Int
    let hdr: Bool
    /// The stream should be shown over the whole panel, including the area beside the notch.
    let coversNotch: Bool
    /// Name of the profile that produced these values, for display.
    let profileName: String
}

final class DisplayProfileStore: ObservableObject {
    static let shared = DisplayProfileStore()

    private enum Keys {
        static let profiles = "displayProfiles"
        static let autoAvoidsNotch = "displayProfileAutoAvoidsNotch"
        static let screenRules = "displayProfileScreenRules"
        static let screenFallback = "displayProfileScreenFallback"
    }

    @Published var profiles: [DisplayProfile] {
        didSet { save(profiles, forKey: Keys.profiles) }
    }
    /// Auto profile: stream only the area below the camera housing on screens with a notch.
    @Published var autoAvoidsNotch: Bool {
        didSet { UserDefaults.standard.set(autoAvoidsNotch, forKey: Keys.autoAvoidsNotch) }
    }
    /// Per Screen profile: screen key to the profile used for that screen.
    @Published var screenRules: [String: ScreenRule] {
        didSet { save(screenRules, forKey: Keys.screenRules) }
    }
    /// Per Screen profile: profile used for screens without a rule.
    @Published var screenFallback: String {
        didSet { UserDefaults.standard.set(screenFallback, forKey: Keys.screenFallback) }
    }

    @Published private(set) var mainScreen: DisplayScreenInfo?
    @Published private(set) var connectedScreens: [DisplayScreenInfo] = []

    private var observers: [NSObjectProtocol] = []

    private init() {
        let defaults = UserDefaults.standard
        profiles = Self.load([DisplayProfile].self, forKey: Keys.profiles) ?? []
        autoAvoidsNotch = defaults.object(forKey: Keys.autoAvoidsNotch) as? Bool ?? true
        screenRules = Self.load([String: ScreenRule].self, forKey: Keys.screenRules) ?? [:]
        screenFallback = defaults.string(forKey: Keys.screenFallback) ?? DisplayProfileID.auto

        refreshScreens()

        let center = NotificationCenter.default
        for name in [NSApplication.didChangeScreenParametersNotification, NSWindow.didBecomeKeyNotification, NSWindow.didChangeScreenNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshScreens()
            })
        }
    }

    func refreshScreens() {
        let main = DisplayScreenInfo.main
        let connected = DisplayScreenInfo.connected
        if main != mainScreen { mainScreen = main }
        if connected != connectedScreens { connectedScreens = connected }
    }

    func profile(withID id: String) -> DisplayProfile? {
        profiles.first { $0.id == id }
    }

    /// Name shown for a profile choice, built-in or saved.
    func name(of id: String) -> String {
        switch id {
        case DisplayProfileID.manual: return "Manual"
        case DisplayProfileID.auto: return "Auto"
        case DisplayProfileID.perScreen: return "Per Screen"
        default: return profile(withID: id)?.name ?? "Missing Profile"
        }
    }

    /// Returns nil when the host's own settings apply (Manual, or a deleted profile).
    func resolve(_ selection: String?, on screen: DisplayScreenInfo?) -> ResolvedDisplaySettings? {
        var id = selection ?? DisplayProfileID.manual

        if id == DisplayProfileID.perScreen {
            id = screen.flatMap { screenRules[$0.key]?.profileID } ?? screenFallback
            if id == DisplayProfileID.perScreen {
                id = DisplayProfileID.auto
            }
        }

        switch id {
        case DisplayProfileID.manual:
            return nil

        case DisplayProfileID.auto:
            guard let screen else {
                return nil
            }
            let size = screen.autoResolution(avoidingNotch: autoAvoidsNotch)
            return ResolvedDisplaySettings(
                width: Int(size.width),
                height: Int(size.height),
                fps: screen.fps,
                hdr: screen.hdr,
                coversNotch: !autoAvoidsNotch && screen.hasNotch,
                profileName: "Auto"
            )

        default:
            guard let profile = profile(withID: id) else {
                return nil
            }
            return ResolvedDisplaySettings(
                width: profile.width,
                height: profile.height,
                fps: profile.fps,
                hdr: profile.hdr,
                coversNotch: screen?.resolutionCoversNotch(width: profile.width, height: profile.height) ?? false,
                profileName: profile.name
            )
        }
    }

    /// Saves what Auto would pick for the main screen right now as a profile that can be edited.
    @discardableResult
    func createProfileFromMainScreen() -> DisplayProfile? {
        refreshScreens()
        guard let screen = mainScreen else {
            return nil
        }
        let size = screen.autoResolution(avoidingNotch: autoAvoidsNotch)
        let profile = DisplayProfile(
            id: UUID().uuidString,
            name: "\(screen.name) \(Int(size.width))×\(Int(size.height))",
            width: Int(size.width),
            height: Int(size.height),
            fps: screen.fps,
            hdr: screen.hdr
        )
        profiles.append(profile)
        return profile
    }

    func deleteProfile(withID id: String) {
        profiles.removeAll { $0.id == id }
        screenRules = screenRules.filter { $0.value.profileID != id }
        if screenFallback == id {
            screenFallback = DisplayProfileID.auto
        }
    }

    /// nil means the screen uses `screenFallback`.
    func setRule(_ profileID: String?, for screenKey: String, screenName: String) {
        if let profileID {
            screenRules[screenKey] = ScreenRule(screenName: screenName, profileID: profileID)
        } else {
            screenRules.removeValue(forKey: screenKey)
        }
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
