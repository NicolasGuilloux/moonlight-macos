//
//  StreamPrefs.swift
//  Moonshine
//
//  Stream settings, plus bitrate presets and per-game bitrates. On macOS,
//  Moonlight keeps one settings profile per PC (the `Settings` struct in
//  UserDefaults, shared with the Preferences window), so these settings
//  follow the selected PC.
//

import AppKit
import SwiftUI

struct BitratePreset: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String
    let symbol: String
    let kbps: Int

    static let all: [BitratePreset] = [
        BitratePreset(id: "ethernet", name: "Câble", detail: "Qualité maximale", symbol: "cable.connector", kbps: 80_000),
        BitratePreset(id: "wifi6", name: "Wi-Fi rapide", detail: "Wi-Fi 6, près de la box", symbol: "wifi", kbps: 50_000),
        BitratePreset(id: "wifi", name: "Wi-Fi", detail: "Le bon compromis", symbol: "wifi", kbps: 30_000),
        BitratePreset(id: "weak", name: "Wi-Fi faible", detail: "Loin de la box, autre pièce", symbol: "wifi.exclamationmark", kbps: 15_000),
        BitratePreset(id: "mobile", name: "Mobile", detail: "4G, 5G, partage de connexion", symbol: "antenna.radiowaves.left.and.right", kbps: 8_000),
    ]

    static func matching(_ kbps: Int) -> BitratePreset? {
        all.first { $0.kbps == kbps }
    }
}

enum BitrateFormat {
    static func mbps(_ kbps: Int) -> String {
        let value = Double(kbps) / 1000
        return value.rounded() == value ? "\(Int(value)) Mb/s" : String(format: "%.1f Mb/s", value)
    }

    static func label(_ kbps: Int) -> String {
        if let preset = BitratePreset.matching(kbps) { return "\(preset.name) · \(mbps(kbps))" }
        return "Personnalisé · \(mbps(kbps))"
    }
}

/// Named so it does not clash with the `Resolution` struct of StreamViewController.h.
struct StreamResolution: Hashable {
    let width: Int
    let height: Int
    let label: String

    static let all: [StreamResolution] = [
        StreamResolution(width: 1280, height: 720, label: "720p"),
        StreamResolution(width: 1920, height: 1080, label: "1080p"),
        StreamResolution(width: 2560, height: 1440, label: "1440p"),
        StreamResolution(width: 3840, height: 2160, label: "4K"),
    ]

    /// The main screen, in pixels.
    static var native: StreamResolution {
        let screen = NSScreen.main
        let scale = screen?.backingScaleFactor ?? 2
        let size = screen?.frame.size ?? CGSize(width: 1920, height: 1080)
        let w = Int(size.width * scale) & ~1, h = Int(size.height * scale) & ~1
        return StreamResolution(width: w, height: h, label: "Écran (\(w)×\(h))")
    }

    static var choices: [StreamResolution] {
        let native = native
        return all.contains { $0.width == native.width && $0.height == native.height } ? all : all + [native]
    }
}

final class StreamPrefs: ObservableObject {
    @Published var bitrateKbps = 10_000
    @Published var framerate = 60
    @Published var width = 1920
    @Published var height = 1080
    @Published var codec = 0               // 0 H.264, 1 HEVC (SettingsModel.videoCodecs)
    @Published var hdr = false
    @Published var framePacing = true      // smoothest video
    @Published var multiController = true
    @Published var swapABXY = false
    @Published var audioOnPC = false
    @Published var optimizeGames = false
    @Published var autoFullscreen = true
    @Published var rumble = true

    /// The PC whose profile is shown, nil before the first PC is known.
    @Published private(set) var hostID: String?

    /// The stored profile, for the fields Moonshine does not show
    /// (volume, drivers, artwork size).
    private var base = StreamPrefs.defaultSettings
    private let defaults = UserDefaults.standard

    static let framerates = SettingsModel.fpss.filter { $0 > 0 }

    /// Loads the profile of a PC, saving the default one if it has none
    /// (the stream reads the profile through SettingsClass).
    func load(hostID: String?) {
        self.hostID = hostID
        guard let hostID else { apply(Self.defaultSettings); return }
        if let settings = Settings.getSettings(for: hostID) {
            apply(settings)
        } else {
            apply(Self.defaultSettings)
            save()
        }
    }

    func ensureProfile(for hostID: String) {
        if Settings.getSettings(for: hostID) == nil {
            let current = self.hostID
            load(hostID: hostID)
            if current != hostID { load(hostID: current) }
        }
    }

    private func apply(_ s: Settings) {
        base = s
        let size = s.resolution == .zero ? (s.customResolution ?? SettingsModel.defaultResolution) : s.resolution
        width = Int(size.width)
        height = Int(size.height)
        framerate = s.fps == 0 ? Int(s.customFps ?? CGFloat(SettingsModel.defaultFps)) : s.fps
        bitrateKbps = s.bitrate
        codec = s.codec
        hdr = s.hdr
        framePacing = s.framePacing == 1
        audioOnPC = s.audioOnPC
        multiController = s.multiController
        swapABXY = s.swapABXYButtons
        optimizeGames = s.optimize
        autoFullscreen = s.autoFullscreen
        rumble = s.rumble
    }

    func save() {
        guard let hostID else { return }
        let size = CGSize(width: width, height: height)
        let standardSize = SettingsModel.resolutions.contains(size) && size != .zero
        let standardFps = SettingsModel.fpss.contains(framerate) && framerate != 0
        let settings = Settings(
            resolution: standardSize ? size : .zero,
            customResolution: standardSize ? nil : size,
            fps: standardFps ? framerate : 0,
            customFps: standardFps ? nil : CGFloat(framerate),
            bitrate: bitrateKbps,
            codec: codec,
            hdr: hdr,
            framePacing: framePacing ? 1 : 0,
            audioOnPC: audioOnPC,
            volumeLevel: base.volumeLevel,
            multiController: multiController,
            swapABXYButtons: swapABXY,
            optimize: optimizeGames,
            autoFullscreen: autoFullscreen,
            rumble: rumble,
            controllerDriver: base.controllerDriver,
            mouseDriver: base.mouseDriver,
            emulateGuide: base.emulateGuide,
            appArtworkDimensions: base.appArtworkDimensions,
            dimNonHoveredArtwork: base.dimNonHoveredArtwork
        )
        base = settings
        if let data = try? PropertyListEncoder().encode(settings) {
            defaults.set(data, forKey: SettingsClass.profileKey(for: hostID))
        }
    }

    var resolutionLabel: String {
        StreamResolution.choices.first { $0.width == width && $0.height == height }?.label ?? "\(width)×\(height)"
    }

    /// Moonlight's defaults (SettingsModel), as a profile.
    static var defaultSettings: Settings {
        Settings(
            resolution: SettingsModel.defaultResolution,
            customResolution: nil,
            fps: SettingsModel.defaultFps,
            customFps: nil,
            bitrate: Int(SettingsModel.bitrateSteps[Int(SettingsModel.defaultBitrateSliderValue)] * 1000),
            codec: SettingsModel.getInt(from: SettingsModel.defaultVideoCodec, in: SettingsModel.videoCodecs),
            hdr: SettingsModel.defaultHdr,
            framePacing: SettingsModel.getInt(from: SettingsModel.defaultPacingOptions, in: SettingsModel.pacingOptions),
            audioOnPC: SettingsModel.defaultAudioOnPC,
            volumeLevel: SettingsModel.defaultVolumeLevel,
            multiController: SettingsModel.getBool(from: SettingsModel.defaultMultiControllerMode, in: SettingsModel.multiControllerModes),
            swapABXYButtons: SettingsModel.defaultSwapButtons,
            optimize: SettingsModel.defaultOptimize,
            autoFullscreen: SettingsModel.defaultAutoFullscreen,
            rumble: SettingsModel.defaultRumble,
            controllerDriver: SettingsModel.getInt(from: SettingsModel.defaultControllerDriver, in: SettingsModel.controllerDrivers),
            mouseDriver: SettingsModel.getInt(from: SettingsModel.defaultMouseDriver, in: SettingsModel.mouseDrivers),
            emulateGuide: SettingsModel.defaultEmulateGuide,
            appArtworkDimensions: nil,
            dimNonHoveredArtwork: SettingsModel.defaultDimNonHoveredArtwork
        )
    }

    // MARK: Per-game bitrate

    private func key(_ hostID: String, _ appID: String) -> String { "ms.bitrate.\(hostID).\(appID)" }

    /// The bitrate chosen for this game, or nil to follow the default.
    func gameBitrate(hostID: String, appID: String) -> Int? {
        let v = defaults.integer(forKey: key(hostID, appID))
        return v > 0 ? v : nil
    }

    func setGameBitrate(_ kbps: Int?, hostID: String, appID: String) {
        objectWillChange.send()
        if let kbps { defaults.set(kbps, forKey: key(hostID, appID)) }
        else { defaults.removeObject(forKey: key(hostID, appID)) }
    }

    /// The default bitrate of a PC's profile (the shown one if it is that PC).
    func defaultBitrate(hostID: String) -> Int {
        if hostID == self.hostID { return bitrateKbps }
        return Settings.getSettings(for: hostID)?.bitrate ?? Self.defaultSettings.bitrate
    }

    func effectiveBitrate(hostID: String, appID: String) -> Int {
        gameBitrate(hostID: hostID, appID: appID) ?? defaultBitrate(hostID: hostID)
    }
}
