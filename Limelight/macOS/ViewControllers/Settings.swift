//
//  Settings.swift
//  Moonlight for macOS
//
//  Created by Michael Kenny on 16/1/2024.
//  Copyright © 2024 Moonlight Game Streaming Project. All rights reserved.
//

import SwiftUI

/// Settings saved for each host. Stream video and audio settings live in screen profiles instead.
/// Keys saved by older versions (resolution, bitrate, codec, HDR, audio...) are ignored when decoding.
struct Settings: Encodable, Decodable {
    let multiController: Bool
    let swapABXYButtons: Bool
    let optimize: Bool
    
    let autoFullscreen: Bool
    let rumble: Bool
    let controllerDriver: Int
    let mouseDriver: Int
    
    let emulateGuide: Bool
    let appArtworkDimensions: CGSize?
    let dimNonHoveredArtwork: Bool
    
    static func getSettings(for key: String) -> Self? {
        if let data = UserDefaults.standard.data(forKey: SettingsClass.profileKey(for: key) ) {
            if let settings = (try? PropertyListDecoder().decode(Settings.self, from: data)) ?? nil {
                return settings
            }
        }
        
        return nil
    }
}

class SettingsClass: NSObject {
    static func profileKey(for hostId: String) -> String {
        let profileKey = "\(hostId)-moonlightSettings"
        
        return profileKey
    }

    @objc static func getSettings(for key: String) -> [String: Any]? {
        if let data = UserDefaults.standard.data(forKey: SettingsClass.profileKey(for: key)) {
            if let settings = (try? PropertyListDecoder().decode(Settings.self, from: data)) ?? nil {
                let objcSettings: [String: Any?] = [
                    "multiController": settings.multiController,
                    "swapABXYButtons": settings.swapABXYButtons,
                    "optimize": settings.optimize,
                    "autoFullscreen": settings.autoFullscreen,
                    "rumble": settings.rumble,
                    "controllerDriver": settings.controllerDriver,
                    "mouseDriver": settings.mouseDriver,
                    "emulateGuide": settings.emulateGuide,
                    "appArtworkDimensions": settings.appArtworkDimensions,
                    "dimNonHoveredArtwork": settings.dimNonHoveredArtwork
                ]
                
                return objcSettings
            }
        }
        
        return nil
    }
    
    /// Writes the stream settings used for the next stream: the main screen's profile for the active
    /// network, its audio settings, and the host's own settings.
    @objc static func loadMoonlightSettings(for key: String) {
        let settings = Settings.getSettings(for: key)
        let resolved = ScreenProfileStore.shared.resolveForMainScreen()
        let profile = resolved?.profile ?? StreamProfile.fallback
        let audio = resolved?.audio ?? ScreenAudioSettings()

        DataManager().saveSettings(
            withBitrate: profile.bitrateKbps,
            framerate: profile.fps,
            height: profile.height,
            width: profile.width,
            onscreenControls: 0,
            remote: false,
            optimizeGames: settings?.optimize ?? SettingsModel.defaultOptimize,
            multiController: settings?.multiController ?? SettingsModel.getBool(from: SettingsModel.defaultMultiControllerMode, in: SettingsModel.multiControllerModes),
            audioOnPC: audio.playAudioOnHost,
            // HDR streams need HEVC.
            useHevc: profile.hevc || profile.hdr,
            enableHdr: profile.hdr,
            btMouseSupport: false
        )
    }

    @objc static func startScreenProfileDetection() {
        ScreenProfileStore.shared.refreshScreens()
    }

    /// Whether full screen should cover the notch area for a stream on the current main screen.
    @objc static func coversNotch(for key: String) -> Bool {
        ScreenProfileStore.shared.resolveForMainScreen()?.coversNotch ?? false
    }
    
    @objc static func getHostUUID(from address: String) -> String? {
        if let hosts = DataManager().getHosts() as? [TemporaryHost] {
            if let matchingHost = hosts.first(where: { host in
                if let potentialAddress = host.localAddress {
                    return potentialAddress == address
                } else {
                    return false
                }
            }) {
                return matchingHost.uuid
            }
        }
        
        return nil
    }
    
    @objc static func autoFullscreen(for key: String) -> Bool {
        if let settings = Settings.getSettings(for: key) {
            return settings.autoFullscreen
        }
        
        return SettingsModel.defaultAutoFullscreen
    }
    
    @objc static func rumble(for key: String) -> Bool {
        if let settings = Settings.getSettings(for: key) {
            return settings.rumble
        }
        
        return SettingsModel.defaultRumble
    }
    
    @objc static func controllerDriver(for key: String) -> Int {
        if let settings = Settings.getSettings(for: key) {
            return settings.controllerDriver
        }
        
        return SettingsModel.getInt(from: SettingsModel.defaultControllerDriver, in: SettingsModel.controllerDrivers)
    }
    
    @objc static func mouseDriver(for key: String) -> Int {
        if let settings = Settings.getSettings(for: key) {
            return settings.mouseDriver
        }
        
        return SettingsModel.getInt(from: SettingsModel.defaultMouseDriver, in: SettingsModel.mouseDrivers)
    }
    
    @objc static func appArtworkDimensions(for key: String) -> CGSize {
        if let settings = Settings.getSettings(for: key) {
            if let dimensions = settings.appArtworkDimensions {
                return dimensions
            }
        }
        
        return defaultAppArtworkDimensions
    }

    /// SteamGridDB covers are 2:3; the host's box art is 3:4.
    static var defaultAppArtworkDimensions: CGSize {
        GameLauncherPanel.usesSteamGridDBCovers ? CGSize(width: 300, height: 450) : CGSize(width: 300, height: 400)
    }
    
    @objc static func dimNonHoveredArtwork(for key: String) -> Bool {
        if let settings = Settings.getSettings(for: key) {
            return settings.dimNonHoveredArtwork
        }
        
        return SettingsModel.defaultDimNonHoveredArtwork
    }
    
    /// Stream volume, from the main screen's audio settings. The host key is kept for the Objective-C callers.
    @objc static func volumeLevel(for key: String) -> CGFloat {
        let store = ScreenProfileStore.shared
        guard let screen = store.mainScreen else {
            return ScreenAudioSettings().volume
        }
        return store.audio(forScreen: screen).volume
    }
}
