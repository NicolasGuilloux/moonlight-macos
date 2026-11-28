//
//  DisplayProfileSettingsView.swift
//  Moonlight for macOS
//
//  Screens pane: the active network profile, then the screen chosen in the toolbar with its
//  native capabilities, its video profile for each network profile and its audio settings.
//

import SwiftUI

struct ScreensView: View {
    @ObservedObject private var store = ScreenProfileStore.shared

    var body: some View {
        ScrollView {
            VStack(spacing: FormLayout.sectionSpacing) {
                NetworkSection()

                if let record = store.selectedRecord {
                    ScreenInfoSection(record: record)
                    VideoProfileSection(screen: record.screen)
                    AudioSection(screen: record.screen)
                } else {
                    Text("No screen detected yet.")
                        .foregroundColor(.secondary)
                }
            }
            .padding()
        }
        .onAppear {
            store.refreshScreens()
        }
    }
}

/// Toolbar picker choosing the screen shown in the Screens pane.
struct ScreenPicker: View {
    @ObservedObject private var store = ScreenProfileStore.shared

    var body: some View {
        if !store.history.isEmpty {
            HStack {
                Text("Screen:")
                Picker("", selection: Binding(
                    get: { store.selectedRecord?.id ?? "" },
                    set: { store.selectedScreenKey = $0 }
                )) {
                    ForEach(store.sortedRecords) { record in
                        Text(label(for: record)).tag(record.id)
                    }
                }
            }
            .padding(.leading, 8)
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
}

private struct NetworkSection: View {
    @ObservedObject private var store = ScreenProfileStore.shared

    var body: some View {
        FormSection(title: "Network") {
            FormCell(title: "Active Network Profile", contentWidth: FormLayout.pickerWidth, content: {
                Picker("", selection: $store.networkSelection) {
                    Text(automaticLabel).tag(ScreenProfileStore.automaticNetwork)
                    Divider()
                    ForEach(NetworkProfile.allCases) { network in
                        Text(network.title).tag(network.rawValue)
                    }
                }
            })
            FormCaption("Applies to every screen. Automatic picks Ethernet on a wired connection, On the Go on a personal hotspot or other metered connection, and WiFi otherwise.")
        }
    }

    private var automaticLabel: String {
        store.detectedNetwork.map { String(localized: "Automatic (\($0.title))") } ?? String(localized: "Automatic")
    }
}

private struct ScreenInfoSection: View {
    let record: ScreenRecord

    @ObservedObject private var store = ScreenProfileStore.shared

    private static let lastSeenFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    var body: some View {
        let screen = record.screen
        let isConnected = store.connectedKeys.contains(screen.key)

        FormSection(title: screen.name) {
            ValueCell(title: "Status", value: status(isConnected: isConnected))
            Divider()
            ValueCell(title: "Native Resolution", value: "\(screen.nativeWidth)×\(screen.nativeHeight)")
            if screen.hasNotch {
                Divider()
                ValueCell(title: "Below the Notch", value: "\(screen.nativeWidth)×\(screen.heightBelowNotch)")
            }
            Divider()
            ValueCell(title: "Refresh Rate", value: "\(screen.fps) Hz")
            Divider()
            ValueCell(title: "HDR", value: screen.hdr ? String(localized: "Supported") : String(localized: "Not Supported"))

            if !isConnected {
                Divider()
                HStack {
                    FormCaption("Forgetting removes this screen's edited settings. It comes back with default settings when reconnected.")
                    Button("Forget Screen") {
                        store.forgetScreen(withKey: screen.key)
                    }
                }
            }
        }
    }

    private func status(isConnected: Bool) -> String {
        if record.screen.key == store.mainScreen?.key {
            return String(localized: "Main Screen")
        }
        if isConnected {
            return String(localized: "Connected")
        }
        let lastSeen = Self.lastSeenFormatter.string(from: record.lastSeen)
        return String(localized: "Last seen \(lastSeen)")
    }
}

private struct VideoProfileSection: View {
    let screen: DisplayScreenInfo

    @ObservedObject private var store = ScreenProfileStore.shared
    /// Network profile shown; nil follows the active one.
    @SwiftUI.State private var shownNetwork: NetworkProfile?

    var body: some View {
        let network = shownNetwork ?? store.activeNetwork
        let isCustomized = store.isCustomized(screen: screen, network: network)
        let profile = Binding(
            get: { store.profile(forScreen: screen, network: network) },
            set: { store.setProfile($0, forScreen: screen, network: network) }
        )

        FormSection(title: "Video") {
            Picker("", selection: Binding(get: { network }, set: { shownNetwork = $0 })) {
                ForEach(NetworkProfile.allCases) { network in
                    Text(network.title).tag(network)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            FormCaption(network == store.activeNetwork
                        ? String(localized: "\(network.title) is the active network profile: this profile is used now.")
                        : String(localized: "Used when the active network profile is \(network.title)."))

            Divider()

            VideoProfileEditor(screen: screen, profile: profile)

            Divider()

            HStack {
                FormCaption(isCustomized ? String(localized: "Edited for this screen.") : String(localized: "Default, adapted to this screen."))
                Button("Reset to Default") {
                    store.resetProfile(forScreen: screen, network: network)
                }
                .disabled(!isCustomized)
            }
        }
        .onChange(of: screen.key) { _ in
            shownNetwork = nil
        }
    }
}

private struct VideoProfileEditor: View {
    let screen: DisplayScreenInfo
    @Binding var profile: StreamProfile

    var body: some View {
        FormCell(title: "Resolution", contentWidth: 0, content: {
            HStack(spacing: 8) {
                DimensionsInputView(
                    widthBinding: positiveBinding(\.width),
                    heightBinding: positiveBinding(\.height),
                    placeholderDimensions: CGSize(width: profile.width, height: profile.height)
                )
                Menu("Presets") {
                    ForEach(screen.resolutionPresets, id: \.label) { preset in
                        Button("\(preset.label) (\(preset.width)×\(preset.height))") {
                            profile.width = preset.width
                            profile.height = preset.height
                        }
                    }
                }
                .fixedSize()
            }
        })

        if screen.resolutionCoversNotch(width: profile.width, height: profile.height) {
            FormCaption("Full screen covers the notch area at this resolution.")
        }

        Divider()

        FormCell(title: "Frame Rate", contentWidth: FormLayout.pickerWidth, content: {
            Picker("", selection: $profile.fps) {
                ForEach(fpsChoices, id: \.self) { fps in
                    Text("\(fps) FPS").tag(fps)
                }
            }
        })

        Divider()

        VStack(spacing: 4) {
            ValueCell(title: "Bitrate", value: profile.bitrateDescription)
            Slider(value: bitrateStepBinding, in: 0...Float(StreamProfile.bitrateStepsMbps.count - 1), step: 1)
        }

        Divider()

        FormCell(title: "Video Codec", contentWidth: FormLayout.pickerWidth, content: {
            Picker("", selection: $profile.hevc) {
                Text("H.264").tag(false)
                Text("H.265 (HEVC)").tag(true)
            }
            .disabled(profile.hdr)
        })

        Divider()

        if screen.hdr {
            ToggleCell(title: "HDR", boolBinding: Binding(
                get: { profile.hdr },
                set: { newValue in
                    profile.hdr = newValue
                    // HDR streams need HEVC.
                    if newValue { profile.hevc = true }
                }
            ))
            if profile.hdr {
                FormCaption("HDR streams use H.265.")
            }
        } else {
            ValueCell(title: "HDR", value: String(localized: "Not supported by this screen"))
        }
    }

    private var fpsChoices: [Int] {
        Array(Set(screen.fpsChoices + [profile.fps])).sorted()
    }

    private var bitrateStepBinding: Binding<Float> {
        Binding(
            get: {
                let mbps = Float(profile.bitrateKbps) / 1000
                let steps = StreamProfile.bitrateStepsMbps
                let index = steps.indices.min { abs(steps[$0] - mbps) < abs(steps[$1] - mbps) } ?? 0
                return Float(index)
            },
            set: { newValue in
                profile.bitrateKbps = Int(StreamProfile.bitrateStepsMbps[Int(newValue.rounded())] * 1000)
            }
        )
    }

    /// Clearing a field or typing zero keeps the previous value.
    private func positiveBinding(_ keyPath: WritableKeyPath<StreamProfile, Int>) -> Binding<CGFloat?> {
        Binding(
            get: { CGFloat(profile[keyPath: keyPath]) },
            set: { newValue in
                if let newValue, newValue >= 1 {
                    profile[keyPath: keyPath] = Int(newValue)
                }
            }
        )
    }
}

private struct AudioSection: View {
    let screen: DisplayScreenInfo

    @ObservedObject private var store = ScreenProfileStore.shared

    var body: some View {
        let audio = Binding(
            get: { store.audio(forScreen: screen) },
            set: { store.setAudio($0, forScreen: screen) }
        )

        FormSection(title: "Audio") {
            ToggleCell(title: "Play Sound on Host", boolBinding: audio.playAudioOnHost)

            Divider()

            VStack(spacing: 4) {
                ValueCell(title: "Volume", value: "\(Int((audio.wrappedValue.volume * 100).rounded()))%")
                HStack {
                    Image(systemName: "speaker.fill")
                        .foregroundColor(.secondary)
                    Slider(value: audio.volume, in: 0...1)
                    Image(systemName: "speaker.wave.3.fill")
                        .foregroundColor(.secondary)
                }
            }

            FormCaption("Shared by every network profile of this screen.")
        }
    }
}

extension StreamProfile {
    var bitrateDescription: String {
        let mbps = bitrateKbps % 1000 == 0 ? "\(bitrateKbps / 1000)" : String(format: "%.1f", Double(bitrateKbps) / 1000)
        return "\(mbps) Mbps"
    }
}
