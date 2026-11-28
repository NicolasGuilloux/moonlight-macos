//
//  SettingsModel.swift
//  Moonlight SwiftUI
//
//  Created by Michael Kenny on 25/1/2023.
//  Copyright © 2023 Moonlight Game Streaming Project. All rights reserved.
//

import SwiftUI

struct Host: Identifiable, Hashable {
    let id: String
    let name: String
}

/// Settings edited for one host at a time: input, app and legacy options.
/// Stream video and audio settings are edited per screen in `ScreenProfileStore`.
class SettingsModel: ObservableObject {
    static var hosts: [Host?]? = {
        let dataMan = DataManager()
        if let tempHosts = dataMan.getHosts() as? [TemporaryHost] {
            let hosts = tempHosts.map { host in
                Host(id: host.uuid, name: host.name)
            }
            
            return hosts
        }
        
        
        return nil
    }()
    
    @Published var selectedHost: Host? {
        didSet {
            if selectedHost != nil {
                UserDefaults.standard.set(selectedHost?.id, forKey: "selectedSettingsProfile")
                loadSettings()
            }
        }
    }

    @Published var selectedMultiControllerMode: String {
        didSet {
            saveSettings()
        }
    }
    @Published var swapButtons: Bool {
        didSet {
            saveSettings()
        }
    }
    @Published var optimize: Bool {
        didSet {
            saveSettings()
        }
    }
    
    @Published var autoFullscreen: Bool {
        didSet {
            saveSettings()
        }
    }
    @Published var rumble: Bool {
        didSet {
            saveSettings()
        }
    }
    @Published var selectedControllerDriver: String {
        didSet {
            saveSettings()
        }
    }
    @Published var selectedMouseDriver: String {
        didSet {
            saveSettings()
        }
    }

    @Published var emulateGuide: Bool {
        didSet {
            saveSettings()
        }
    }
    @Published var appArtworkWidth: CGFloat? {
        didSet {
            saveSettings()
        }
    }
    @Published var appArtworkHeight: CGFloat? {
        didSet {
            saveSettings()
        }
    }
    @Published var dimNonHoveredArtwork: Bool {
        didSet {
            saveSettings()
        }
    }

    static var multiControllerModes: [String] = ["Single", "Auto"]

    static var controllerDrivers: [String] = ["HID", "MFi"]
    static var mouseDrivers: [String] = ["HID", "MFi"]

    static let defaultMultiControllerMode = "Auto"
    static let defaultSwapButtons = false
    static let defaultOptimize = false
    static let defaultAutoFullscreen = true
    static let defaultRumble = true
    static let defaultControllerDriver = "HID"
    static let defaultMouseDriver = "HID"
    static let defaultEmulateGuide = false
    static let defaultAppArtworkWidth: CGFloat? = nil
    static let defaultAppArtworkHeight: CGFloat? = nil
    static let defaultDimNonHoveredArtwork = true
    
    init() {
        if let hosts = Self.hosts {
            if let selectedProfile = UserDefaults.standard.string(forKey: "selectedSettingsProfile") {
                for (_, host) in hosts.enumerated() {
                    if let host {
                        if host.id == selectedProfile {
                            selectedHost = host
                        }
                    }
                }
            } else {
                if let firstHost = hosts.first {
                    selectedHost = firstHost
                }
            }
        }
        
        selectedMultiControllerMode = Self.defaultMultiControllerMode
        swapButtons = Self.defaultSwapButtons
        
        optimize = Self.defaultOptimize
        
        autoFullscreen = Self.defaultAutoFullscreen
        rumble = Self.defaultRumble
        selectedControllerDriver = Self.defaultControllerDriver
        selectedMouseDriver = Self.defaultMouseDriver
        
        emulateGuide = Self.defaultEmulateGuide
        appArtworkWidth = Self.defaultAppArtworkWidth
        appArtworkHeight = Self.defaultAppArtworkHeight
        dimNonHoveredArtwork = Self.defaultDimNonHoveredArtwork
    }
    
    func loadDefaultSettings() {
        selectedMultiControllerMode = Self.defaultMultiControllerMode
        swapButtons = Self.defaultSwapButtons
        
        optimize = Self.defaultOptimize
        
        autoFullscreen = Self.defaultAutoFullscreen
        rumble = Self.defaultRumble
        selectedControllerDriver = Self.defaultControllerDriver
        selectedMouseDriver = Self.defaultMouseDriver
        
        emulateGuide = Self.defaultEmulateGuide
        appArtworkWidth = Self.defaultAppArtworkWidth
        appArtworkHeight = Self.defaultAppArtworkHeight
        dimNonHoveredArtwork = Self.defaultDimNonHoveredArtwork
    }
    
    func loadAndSaveDefaultSettings() {
        loadDefaultSettings()
        saveSettings()
    }
    
    func loadSettings() {
        guard let selectedHost, let settings = Settings.getSettings(for: selectedHost.id) else {
            loadAndSaveDefaultSettings()
            return
        }

        selectedMultiControllerMode = Self.getString(from: settings.multiController, in: Self.multiControllerModes)
        swapButtons = settings.swapABXYButtons
        
        optimize = settings.optimize
        
        autoFullscreen = settings.autoFullscreen
        rumble = settings.rumble
        selectedControllerDriver = Self.getString(from: settings.controllerDriver, in: Self.controllerDrivers)
        selectedMouseDriver = Self.getString(from: settings.mouseDriver, in: Self.mouseDrivers)
        
        emulateGuide = settings.emulateGuide
        
        let appArtworkDimensions = Self.nonZeroDimensions(settings.appArtworkDimensions)
        appArtworkWidth = appArtworkDimensions?.width
        appArtworkHeight = appArtworkDimensions?.height

        dimNonHoveredArtwork = settings.dimNonHoveredArtwork
    }
    
    func saveSettings() {
        var appArtworkDimensions: CGSize? = nil
        if let appArtworkWidth, let appArtworkHeight {
            appArtworkDimensions = Self.nonZeroDimensions(CGSizeMake(appArtworkWidth, appArtworkHeight))
        }

        let settings = Settings(
            multiController: Self.getBool(from: selectedMultiControllerMode, in: Self.multiControllerModes),
            swapABXYButtons: swapButtons,
            optimize: optimize,
            autoFullscreen: autoFullscreen,
            rumble: rumble,
            controllerDriver: Self.getInt(from: selectedControllerDriver, in: Self.controllerDrivers),
            mouseDriver: Self.getInt(from: selectedMouseDriver, in: Self.mouseDrivers),
            emulateGuide: emulateGuide,
            appArtworkDimensions: appArtworkDimensions,
            dimNonHoveredArtwork: dimNonHoveredArtwork
        )
        
        if let data = try? PropertyListEncoder().encode(settings) {
            if let selectedHost {
                UserDefaults.standard.set(data, forKey: SettingsClass.profileKey(for: selectedHost.id))
            }
        }
    }

    private static func nonZeroDimensions(_ dimensions: CGSize?) -> CGSize? {
        guard let dimensions, dimensions.width != .zero, dimensions.height != .zero else {
            return nil
        }
        return dimensions
    }
    
    static func getInt(from selectedSetting: String, in settingsArray: [String]) -> Int {
        for (index, setting) in settingsArray.enumerated() {
            if setting == selectedSetting {
                return index
            }
        }
        
        return 0
    }

    static func getString(from settingInt: Int, in settingsArray: [String]) -> String {
        var settingString = settingsArray.first!
        for (index, setting) in settingsArray.enumerated() {
            if index == settingInt {
                settingString = setting
            }
        }
        
        return settingString
    }

    static func getBool(from settingInt: Int, in settingsArray: [String]) -> Bool {
        guard settingsArray.count == 2 || settingInt <= 1 else {
            return false
        }
        
        var settingBool = false
        for (index, _) in settingsArray.enumerated() {
            if index == settingInt {
                settingBool = index == 1
            }
        }
        
        return settingBool
    }

    static func getBool(from selectedSetting: String, in settingsArray: [String]) -> Bool {
        selectedSetting == settingsArray.last
    }
    
    static func getString(from settingBool: Bool, in settingsArray: [String]) -> String {
        var settingString = settingsArray.first!
        for (index, setting) in settingsArray.enumerated() {
            let indexBool = index == 1
            if indexBool == settingBool {
                settingString = setting
            }
        }
        
        return settingString
    }
}
