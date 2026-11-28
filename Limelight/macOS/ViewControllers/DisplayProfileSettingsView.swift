//
//  DisplayProfileSettingsView.swift
//  Moonlight for macOS
//
//  Settings UI for screen profiles: the host's choice in the Stream pane, and the Screens pane
//  listing every detected screen with its profile for each network profile.
//

import SwiftUI

/// Stream pane section choosing between the host's manual settings and screen profiles.
struct HostDisplaySection: View {
    @EnvironmentObject private var settingsModel: SettingsModel
    @ObservedObject private var store = ScreenProfileStore.shared
    @AppStorage("selected-settings-pane") private var selectedPane: SettingsPaneType = .stream

    var body: some View {
        let usesScreenProfiles = settingsModel.displayProfile != DisplayProfileID.manual

        FormSection(title: "Display") {
            FormCell(title: "Stream Settings", contentWidth: 160, content: {
                Picker("", selection: $settingsModel.displayProfile) {
                    Text("Screen Profiles").tag(DisplayProfileID.screens)
                    Text("Manual").tag(DisplayProfileID.manual)
                }
            })

            Text(usesScreenProfiles
                 ? "Uses the main screen's profile for the active network when the stream starts."
                 : "Uses this host's resolution, FPS, bitrate, codec and HDR settings below.")
                .font(.caption)
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            if usesScreenProfiles, let resolved = store.resolve(on: store.mainScreen) {
                Divider()
                FormCell(title: "Main Screen", contentWidth: 0, content: {
                    Text(resolved.screen.name)
                        .foregroundColor(.secondary)
                })
                Divider()
                FormCell(title: "Network", contentWidth: 0, content: {
                    Text(networkLabel(resolved.network))
                        .foregroundColor(.secondary)
                })
                Divider()
                FormCell(title: "Stream", contentWidth: 0, content: {
                    Text(resolved.summary)
                        .foregroundColor(.secondary)
                        .availableMonospacedDigit()
                })
                Divider()
                HStack {
                    Spacer()
                    Button("Edit Screen Profiles…") {
                        selectedPane = .screens
                    }
                }
            }
        }
    }

    private func networkLabel(_ network: NetworkProfile) -> String {
        store.networkSelection == ScreenProfileStore.automaticNetwork ? "\(network.title) (Detected)" : network.title
    }
}

/// Screens pane: active network profile, then every detected screen.
struct ScreensView: View {
    @ObservedObject private var store = ScreenProfileStore.shared

    var body: some View {
        ScrollView {
            VStack {
                FormSection(title: "Network Profile") {
                    FormCell(title: "Active Profile", contentWidth: 200, content: {
                        Picker("", selection: $store.networkSelection) {
                            Text(automaticLabel).tag(ScreenProfileStore.automaticNetwork)
                            Divider()
                            ForEach(NetworkProfile.allCases) { network in
                                Text(network.title).tag(network.rawValue)
                            }
                        }
                    })

                    Text("Automatic picks Ethernet on a wired connection, On the Go on a personal hotspot or other metered connection, and WiFi otherwise.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                ForEach(store.sortedRecords) { record in
                    Spacer()
                        .frame(height: 32)

                    ScreenSection(record: record)
                }
            }
            .padding()
        }
        .onAppear {
            store.refreshScreens()
        }
    }

    private var automaticLabel: String {
        if let detected = store.detectedNetwork {
            return "Automatic (\(detected.title))"
        }
        return "Automatic"
    }
}

struct ScreenSection: View {
    let record: ScreenRecord

    @ObservedObject private var store = ScreenProfileStore.shared
    /// Network profile shown in the editor; nil follows the active one.
    @SwiftUI.State private var shownNetwork: NetworkProfile?

    private static let lastSeenFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    var body: some View {
        let screen = record.screen
        let network = shownNetwork ?? store.activeNetwork
        let isConnected = store.connectedKeys.contains(screen.key)

        FormSection(title: screen.name) {
            FormCell(title: "Status", contentWidth: 0, content: {
                Text(status(isConnected: isConnected))
                    .foregroundColor(.secondary)
            })
            Divider()
            FormCell(title: "Native Resolution", contentWidth: 0, content: {
                Text(verbatim: "\(screen.nativeWidth)×\(screen.nativeHeight)")
                    .foregroundColor(.secondary)
                    .availableMonospacedDigit()
            })
            if screen.hasNotch {
                Divider()
                FormCell(title: "Below the Notch", contentWidth: 0, content: {
                    Text(verbatim: "\(screen.nativeWidth)×\(screen.heightBelowNotch)")
                        .foregroundColor(.secondary)
                        .availableMonospacedDigit()
                })
            }
            Divider()
            FormCell(title: "Refresh Rate", contentWidth: 0, content: {
                Text("\(screen.fps) Hz")
                    .foregroundColor(.secondary)
            })
            Divider()
            FormCell(title: "HDR", contentWidth: 0, content: {
                Text(screen.hdr ? "Supported" : "Not Supported")
                    .foregroundColor(.secondary)
            })

            Divider()

            Picker("", selection: Binding(get: { network }, set: { shownNetwork = $0 })) {
                ForEach(NetworkProfile.allCases) { network in
                    Text(network.title).tag(network)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.vertical, 4)

            ScreenProfileEditor(
                screen: screen,
                profile: Binding(
                    get: { store.profile(forScreen: screen, network: network) },
                    set: { store.setProfile($0, forScreen: screen, network: network) }
                ),
                isCustomized: store.isCustomized(screen: screen, network: network),
                isActive: network == store.activeNetwork,
                onReset: { store.resetProfile(forScreen: screen, network: network) }
            )

            if !isConnected {
                Divider()
                HStack {
                    Spacer()
                    Button("Forget Screen") {
                        store.forgetScreen(withKey: screen.key)
                    }
                }
            }
        }
    }

    private func status(isConnected: Bool) -> String {
        if record.screen.key == store.mainScreen?.key {
            return "Main Screen"
        }
        if isConnected {
            return "Connected"
        }
        return "Last seen \(Self.lastSeenFormatter.string(from: record.lastSeen))"
    }
}

struct ScreenProfileEditor: View {
    let screen: DisplayScreenInfo
    @Binding var profile: StreamProfile
    let isCustomized: Bool
    /// The profile is the one in use for the active network profile.
    let isActive: Bool
    let onReset: () -> Void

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
                        Button("\(preset.label) — \(preset.width)×\(preset.height)") {
                            profile.width = preset.width
                            profile.height = preset.height
                        }
                    }
                }
                .fixedSize()
            }
        })

        if screen.resolutionCoversNotch(width: profile.width, height: profile.height) {
            Text("Full screen covers the notch area at this resolution.")
                .font(.caption)
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        Divider()

        FormCell(title: "FPS", contentWidth: 100, content: {
            Picker("", selection: $profile.fps) {
                ForEach(fpsChoices, id: \.self) { fps in
                    Text("\(fps)").tag(fps)
                }
            }
        })

        Divider()

        VStack(alignment: .leading) {
            Text("Bitrate: \(profile.bitrateDescription)")
                .availableMonospacedDigit()
            Slider(value: bitrateStepBinding, in: 0...Float(StreamProfile.bitrateStepsMbps.count - 1), step: 1)
        }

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
        } else {
            FormCell(title: "HDR", contentWidth: 0, content: {
                Text("Not supported by this screen")
                    .foregroundColor(.secondary)
            })
        }

        Divider()

        FormCell(title: "Video Codec", contentWidth: 100, content: {
            Picker("", selection: $profile.hevc) {
                Text("H.264").tag(false)
                Text("H.265").tag(true)
            }
            .disabled(profile.hdr)
        })

        Divider()

        HStack {
            Text(captionText)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            Button("Reset to Default", action: onReset)
                .disabled(!isCustomized)
        }
    }

    private var captionText: String {
        let state = isCustomized ? "Edited" : "Default for this screen"
        return isActive ? "\(state) · In use" : state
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

extension StreamProfile {
    var bitrateDescription: String {
        let mbps = bitrateKbps % 1000 == 0 ? "\(bitrateKbps / 1000)" : String(format: "%.1f", Double(bitrateKbps) / 1000)
        return "\(mbps) Mbps"
    }
}

extension ResolvedDisplaySettings {
    /// One-line description, for example "3024×1900 · 120 FPS · 80 Mbps · H.265 · HDR".
    var summary: String {
        var parts = [
            "\(profile.width)×\(profile.height)",
            "\(profile.fps) FPS",
            profile.bitrateDescription,
            profile.hevc || profile.hdr ? "H.265" : "H.264",
        ]
        if profile.hdr {
            parts.append("HDR")
        }
        if coversNotch {
            parts.append("Notch Area Included")
        }
        return parts.joined(separator: " · ")
    }
}
