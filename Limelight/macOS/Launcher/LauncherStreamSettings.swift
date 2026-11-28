//
//  LauncherStreamSettings.swift
//  Moonlight for macOS
//
//  The settings that used to be in the Settings window, in the launcher's Settings panel:
//  streaming (video and audio of each screen, for each network profile), controllers and other
//  settings of each machine, and the shortcuts used while streaming.
//

import SwiftUI

// MARK: - Streaming

struct StreamingSettings: View {
    @ObservedObject private var store = ScreenProfileStore.shared
    @AppStorage(StreamStatsOverlay.defaultsKey) private var showsStats = false

    var body: some View {
        SettingsGroup(title: String(localized: "Network")) {
            SettingsRow(title: String(localized: "Network profile"),
                        hint: String(localized: "Automatic picks Ethernet on a wired connection, On the Go on a personal hotspot or other metered connection, and WiFi otherwise.")) {
                MenuPicker(options: networkOptions, selection: $store.networkSelection)
            }
        }

        if let record = store.selectedRecord {
            ScreenGroup(record: record)
            VideoGroup(screen: record.screen)
            AudioGroup(screen: record.screen)
        } else {
            SettingsGroup(title: String(localized: "Screen")) {
                SettingsRow(title: String(localized: "No screen detected yet.")) {
                    EmptyView()
                }
            }
        }

        SettingsGroup(title: String(localized: "Statistics")) {
            SettingsRow(title: String(localized: "Show stream statistics"),
                        hint: String(localized: "Frame rates, losses and latencies over the stream. ⌃⌥⇧S shows or hides them during a stream.")) {
                LauncherSwitch(isOn: $showsStats)
            }
        }
        .onAppear {
            store.refreshScreens()
        }
    }

    private var networkOptions: [(id: String, title: String)] {
        let automatic = store.detectedNetwork.map { String(localized: "Automatic (\($0.title))") } ?? String(localized: "Automatic")
        return [(ScreenProfileStore.automaticNetwork, automatic)] + NetworkProfile.allCases.map { ($0.rawValue, $0.title) }
    }
}

private struct ScreenGroup: View {
    let record: ScreenRecord
    @ObservedObject private var store = ScreenProfileStore.shared

    var body: some View {
        let screen = record.screen
        let isConnected = store.connectedKeys.contains(screen.key)

        SettingsGroup(title: String(localized: "Screen")) {
            SettingsRow(title: String(localized: "Settings for"), hint: status(isConnected: isConnected)) {
                if store.sortedRecords.count > 1 {
                    MenuPicker(options: store.sortedRecords.map { ($0.id, label(for: $0)) },
                               selection: Binding(get: { record.id }, set: { store.selectedScreenKey = $0 }))
                } else {
                    ValueText(text: screen.name)
                }
            }
            RowDivider()
            SettingsRow(title: String(localized: "Native resolution")) {
                ValueText(text: "\(screen.nativeWidth)×\(screen.nativeHeight)")
            }
            if screen.hasNotch {
                RowDivider()
                SettingsRow(title: String(localized: "Below the notch")) {
                    ValueText(text: "\(screen.nativeWidth)×\(screen.heightBelowNotch)")
                }
            }
            RowDivider()
            SettingsRow(title: String(localized: "Refresh rate")) {
                ValueText(text: "\(screen.fps) Hz")
            }
            RowDivider()
            SettingsRow(title: "HDR") {
                ValueText(text: screen.hdr ? String(localized: "Supported") : String(localized: "Not Supported"))
            }
            if !isConnected {
                RowDivider()
                SettingsRow(title: String(localized: "Forget this screen"),
                            hint: String(localized: "Removes its edited settings. It comes back with default settings when reconnected.")) {
                    SmallButton(title: String(localized: "Forget")) {
                        store.forgetScreen(withKey: screen.key)
                    }
                }
            }
        }
    }

    private func label(for record: ScreenRecord) -> String {
        if record.id == store.mainScreen?.key {
            return String(localized: "\(record.screen.name) (Main)")
        }
        if store.connectedKeys.contains(record.id) {
            return String(localized: "\(record.screen.name) (Connected)")
        }
        return record.screen.name
    }

    private func status(isConnected: Bool) -> String {
        if record.screen.key == store.mainScreen?.key {
            return String(localized: "Main screen: streams open on it")
        }
        if isConnected {
            return String(localized: "Connected")
        }
        let lastSeen = record.lastSeen.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "Last seen \(lastSeen)")
    }
}

private struct VideoGroup: View {
    let screen: DisplayScreenInfo
    @ObservedObject private var store = ScreenProfileStore.shared
    /// Network profile shown; nil follows the active one.
    @SwiftUI.State private var shownNetwork: NetworkProfile?

    var body: some View {
        let network = shownNetwork ?? store.activeNetwork
        let isActive = network == store.activeNetwork
        let isCustomized = store.isCustomized(screen: screen, network: network)
        let profile = Binding(
            get: { store.profile(forScreen: screen, network: network) },
            set: { store.setProfile($0, forScreen: screen, network: network) }
        )

        SettingsGroup(title: String(localized: "Video")) {
            SettingsRow(title: String(localized: "Network profile"),
                        hint: isActive
                            ? String(localized: "Used now: \(network.title) is the active network profile.")
                            : String(localized: "Used when the active network profile is \(network.title).")) {
                LauncherSegmented(options: NetworkProfile.allCases.map { item in
                    SegmentOption(id: item.rawValue, title: item == store.activeNetwork ? "\(item.title) •" : item.title)
                }, selection: Binding(get: { network.rawValue }, set: { shownNetwork = NetworkProfile(rawValue: $0) }))
            }
            RowDivider()
            VideoProfileRows(screen: screen, profile: profile)
            RowDivider()
            SettingsRow(title: String(localized: "Reset to default"),
                        hint: isCustomized ? String(localized: "Edited for this screen.") : String(localized: "Default, adapted to this screen.")) {
                SmallButton(title: String(localized: "Reset")) {
                    store.resetProfile(forScreen: screen, network: network)
                }
                .disabled(!isCustomized)
                .opacity(isCustomized ? 1 : 0.4)
            }
        }
        .onChange(of: screen.key) { _ in
            shownNetwork = nil
        }
    }
}

private struct VideoProfileRows: View {
    let screen: DisplayScreenInfo
    @Binding var profile: StreamProfile

    var body: some View {
        SettingsRow(title: String(localized: "Resolution"),
                    hint: screen.resolutionCoversNotch(width: profile.width, height: profile.height)
                        ? String(localized: "Full screen covers the notch area at this resolution.") : nil) {
            HStack(spacing: 8) {
                DimensionField(value: positive(\.width))
                Text(verbatim: "×")
                    .foregroundColor(.white.opacity(0.6))
                DimensionField(value: positive(\.height))
                Menu {
                    ForEach(screen.resolutionPresets, id: \.label) { preset in
                        Button("\(String(localized: String.LocalizationValue(preset.label))) (\(preset.width)×\(preset.height))") {
                            profile.width = preset.width
                            profile.height = preset.height
                        }
                    }
                } label: {
                    Text("Presets")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(Color.white.opacity(0.12)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.22)))
            }
        }
        RowDivider()
        SettingsRow(title: String(localized: "Frame rate")) {
            MenuPicker(options: fpsChoices.map { (String($0), String(localized: "\($0) FPS")) },
                       selection: Binding(get: { String(profile.fps) }, set: { profile.fps = Int($0) ?? profile.fps }))
        }
        RowDivider()
        SettingsRow(title: String(localized: "Bitrate")) {
            HStack(spacing: 12) {
                Slider(value: bitrateStep, in: 0...Float(StreamProfile.bitrateStepsMbps.count - 1), step: 1)
                    .frame(width: 200)
                Text(verbatim: profile.bitrateDescription)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .frame(width: 76, alignment: .trailing)
            }
        }
        RowDivider()
        SettingsRow(title: String(localized: "Video codec"), hint: profile.hdr ? String(localized: "HDR streams use H.265.") : nil) {
            LauncherSegmented(options: [
                SegmentOption(id: "h264", title: "H.264", available: !profile.hdr),
                SegmentOption(id: "hevc", title: "H.265 (HEVC)"),
            ], selection: Binding(get: { profile.hevc ? "hevc" : "h264" }, set: { profile.hevc = $0 == "hevc" }))
        }
        RowDivider()
        SettingsRow(title: "HDR", hint: screen.hdr ? nil : String(localized: "Not supported by this screen")) {
            LauncherSwitch(isOn: Binding(get: { profile.hdr }, set: { newValue in
                profile.hdr = newValue
                // HDR streams need HEVC.
                if newValue {
                    profile.hevc = true
                }
            }))
            .disabled(!screen.hdr)
            .opacity(screen.hdr ? 1 : 0.4)
        }
    }

    private var fpsChoices: [Int] {
        Array(Set(screen.fpsChoices + [profile.fps])).sorted()
    }

    private var bitrateStep: Binding<Float> {
        Binding(
            get: {
                let mbps = Float(profile.bitrateKbps) / 1000
                let steps = StreamProfile.bitrateStepsMbps
                return Float(steps.indices.min { abs(steps[$0] - mbps) < abs(steps[$1] - mbps) } ?? 0)
            },
            set: { newValue in
                profile.bitrateKbps = Int(StreamProfile.bitrateStepsMbps[Int(newValue.rounded())] * 1000)
            }
        )
    }

    /// Clearing a field or typing zero keeps the previous value.
    private func positive(_ keyPath: WritableKeyPath<StreamProfile, Int>) -> Binding<Int> {
        Binding(
            get: { profile[keyPath: keyPath] },
            set: { newValue in
                if newValue >= 1 {
                    profile[keyPath: keyPath] = newValue
                }
            }
        )
    }
}

private struct DimensionField: View {
    @Binding var value: Int

    var body: some View {
        TextField("", value: $value, format: .number.grouping(.never))
            .textFieldStyle(.plain)
            .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
            .multilineTextAlignment(.center)
            .frame(width: 64, height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.25)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.18)))
    }
}

private struct AudioGroup: View {
    let screen: DisplayScreenInfo
    @ObservedObject private var store = ScreenProfileStore.shared

    var body: some View {
        let audio = Binding(
            get: { store.audio(forScreen: screen) },
            set: { store.setAudio($0, forScreen: screen) }
        )

        SettingsGroup(title: String(localized: "Audio")) {
            SettingsRow(title: String(localized: "Play sound on the host")) {
                LauncherSwitch(isOn: audio.playAudioOnHost)
            }
            RowDivider()
            SettingsRow(title: String(localized: "Volume"), hint: String(localized: "Shared by every network profile of this screen.")) {
                HStack(spacing: 10) {
                    Image(systemName: "speaker.fill")
                        .foregroundColor(.white.opacity(0.6))
                    Slider(value: audio.volume, in: 0...1)
                        .frame(width: 180)
                    Image(systemName: "speaker.wave.3.fill")
                        .foregroundColor(.white.opacity(0.6))
                    Text(verbatim: "\(Int((audio.wrappedValue.volume * 100).rounded())) %")
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
            }
        }
    }
}

private struct ValueText: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 13.5, weight: .medium))
            .foregroundColor(.white.opacity(0.7))
            .monospacedDigit()
    }
}

// MARK: - Controllers and other settings of each machine

struct MachineStreamSettings: View {
    @ObservedObject var model: GameLauncherModel
    @StateObject private var settings = SettingsModel()

    var body: some View {
        SettingsGroup(title: String(localized: "Machine")) {
            SettingsRow(title: String(localized: "Settings for"),
                        hint: String(localized: "These settings are saved for each machine.")) {
                if model.hosts.isEmpty {
                    ValueText(text: String(localized: "No machine yet"))
                } else {
                    MenuPicker(options: model.hosts.map { ($0.id, $0.name) },
                               selection: Binding(get: { settings.selectedHost?.id ?? "" }, set: { id in
                                   if let host = model.hosts.first(where: { $0.id == id }) {
                                       settings.selectedHost = Host(id: host.id, name: host.name)
                                   }
                               }))
                }
            }
        }

        if settings.selectedHost != nil {
            SettingsGroup(title: String(localized: "Controllers")) {
                SettingsRow(title: String(localized: "Several controllers"),
                            hint: String(localized: "Auto gives each connected controller its own player.")) {
                    LauncherSegmented(options: SettingsModel.multiControllerModes.map {
                        SegmentOption(id: $0, title: String(localized: String.LocalizationValue($0)))
                    }, selection: $settings.selectedMultiControllerMode)
                }
                RowDivider()
                SettingsRow(title: String(localized: "Rumble")) {
                    LauncherSwitch(isOn: $settings.rumble)
                }
                RowDivider()
                SettingsRow(title: String(localized: "Swap A/B and X/Y buttons")) {
                    LauncherSwitch(isOn: $settings.swapButtons)
                }
                RowDivider()
                SettingsRow(title: String(localized: "Emulate the Guide button"),
                            hint: String(localized: "For controllers without one")) {
                    LauncherSwitch(isOn: $settings.emulateGuide)
                }
            }

            SettingsGroup(title: String(localized: "Drivers")) {
                SettingsRow(title: String(localized: "Controller driver")) {
                    LauncherSegmented(options: SettingsModel.controllerDrivers.map { SegmentOption(id: $0, title: $0) },
                                      selection: $settings.selectedControllerDriver)
                }
                RowDivider()
                SettingsRow(title: String(localized: "Mouse driver")) {
                    LauncherSegmented(options: SettingsModel.mouseDrivers.map { SegmentOption(id: $0, title: $0) },
                                      selection: $settings.selectedMouseDriver)
                }
            }

            SettingsGroup(title: String(localized: "Stream Window")) {
                SettingsRow(title: String(localized: "Open the stream in full screen")) {
                    LauncherSwitch(isOn: $settings.autoFullscreen)
                }
            }

            SettingsGroup(title: "GeForce Experience") {
                SettingsRow(title: String(localized: "Optimize game settings"),
                            hint: String(localized: "Lets GeForce Experience adjust the game's settings to the stream")) {
                    LauncherSwitch(isOn: $settings.optimize)
                }
            }
        }

        Color.clear
            .frame(height: 0)
            .onAppear(perform: selectCurrentHost)
    }

    /// Shows the machine whose games are shown, unless another one was chosen before.
    private func selectCurrentHost() {
        let saved = UserDefaults.standard.string(forKey: "selectedSettingsProfile")
        let host = model.hosts.first(where: { $0.id == saved }) ?? model.hosts.first(where: \.isCurrent) ?? model.hosts.first
        if let host {
            // Setting the host loads its settings.
            settings.selectedHost = Host(id: host.id, name: host.name)
        }
    }
}

// MARK: - Shortcuts

struct ShortcutSettings: View {
    /// Read by HIDSupport for every key typed in the stream.
    @AppStorage("keyboardUsesMacLayout") private var keyboardUsesMacLayout = false

    var body: some View {
        SettingsGroup(title: String(localized: "Mouse and Keyboard")) {
            ShortcutLine(keys: [], label: String(localized: "Click in the Stream"), action: String(localized: "Capture the mouse and keyboard"))
            RowDivider()
            ShortcutLine(keys: ["⌃", "⌥"], action: String(localized: "Release the mouse and keyboard"))
            RowDivider()
            ShortcutLine(keys: ["⌃", "⌥", "⇧", "Z"], action: String(localized: "Capture or release the mouse and keyboard"))
            RowDivider()
            ShortcutLine(keys: ["⌃", "⌥", "⇧", "M"], action: String(localized: "Switch between the game and remote desktop mouse modes"))
            RowDivider()
            ShortcutLine(keys: ["⌃", "⌥", "⇧", "C"], action: String(localized: "Show or hide the pointer, in remote desktop mouse mode"))
            RowDivider()
            ShortcutLine(keys: ["⌃", "⌥", "⇧", "V"], action: String(localized: "Type the clipboard's text on the host"))
        }

        SettingsGroup(title: String(localized: "Window")) {
            ShortcutLine(keys: ["⌃", "⌥", "⇧", "X"], action: String(localized: "Enter or exit full screen"))
            RowDivider()
            ShortcutLine(keys: ["⌃", "⌘", "F"], action: String(localized: "Enter or exit full screen"))
            RowDivider()
            ShortcutLine(keys: ["⌃", "⌥", "⇧", "D"], action: String(localized: "Minimize the window"))
            RowDivider()
            ShortcutLine(keys: ["⌃", "⌥", "⇧", "S"], action: String(localized: "Show or hide the stream statistics"))
            RowDivider()
            ShortcutLine(keys: ["⌘", "1"], action: String(localized: "Resize the window to the stream's resolution"))
            RowDivider()
            ShortcutLine(keys: ["⌘", "H"], action: String(localized: "Hide Moonlight, when not in full screen"))
        }

        SettingsGroup(title: String(localized: "Ending the Stream")) {
            ShortcutLine(keys: ["⌃", "⌥", "⇧", "Q"], action: String(localized: "Disconnect, and leave the game running"))
            RowDivider()
            ShortcutLine(keys: ["⌃", "⌥", "W"], action: String(localized: "Disconnect, and leave the game running"))
            RowDivider()
            ShortcutLine(keys: ["⌃", "⇧", "W"], action: String(localized: "Disconnect, and quit the game"))
            RowDivider()
            ShortcutLine(keys: ["⌘", "W"], action: String(localized: "Choose to disconnect or to quit the game"))
            RowDivider()
            ShortcutLine(keys: ["⌃", "⌥", "⇧", "E"], action: String(localized: "Disconnect, and quit Moonlight"))
        }

        SettingsGroup(title: String(localized: "Keyboard Layout")) {
            SettingsRow(title: String(localized: "Type with This Mac's Layout"),
                        hint: String(localized: "Off, each key is sent by its position and the host's layout chooses the character, as in other Moonlight apps: set the host to your layout. On, letters, digits and punctuation are sent as this Mac types them, for a host left in US QWERTY; games then see the keys by letter, not by position.")) {
                LauncherSwitch(isOn: $keyboardUsesMacLayout)
            }
        }

        Text("The ⌃⌥⇧ shortcuts are the same as in Moonlight for Windows and Linux. Other keys and shortcuts are sent to the host. Release the mouse and keyboard with ⌃⌥ to use other Mac shortcuts.")
            .font(.system(size: 12))
            .foregroundColor(.white.opacity(0.55))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

private struct ShortcutLine: View {
    let keys: [String]
    var label: String?
    let action: String

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: action)
                .font(.system(size: 14))
            Spacer(minLength: 12)
            if let label {
                Text(verbatim: label)
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.6))
            }
            HStack(spacing: 4) {
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    Text(verbatim: key)
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .frame(minWidth: 24, minHeight: 24)
                        .padding(.horizontal, key.count > 1 ? 5 : 0)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.12)))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.2)))
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 46)
    }
}
