//
//  DisplayProfileSettingsView.swift
//  Moonlight for macOS
//
//  Settings UI for choosing, creating and editing display profiles.
//

import SwiftUI

struct DisplayProfileSection: View {
    @EnvironmentObject private var settingsModel: SettingsModel
    @ObservedObject private var store = DisplayProfileStore.shared

    var body: some View {
        let selection = settingsModel.displayProfile

        FormSection(title: "Display Profile") {
            FormCell(title: "Profile", contentWidth: 220, content: {
                DisplayProfilePicker(selection: $settingsModel.displayProfile, choices: .hostChoices)
            })

            Text(caption(for: selection))
                .font(.caption)
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            switch selection {
            case DisplayProfileID.manual:
                EmptyView()
            case DisplayProfileID.auto:
                Divider()
                ToggleCell(title: "Stream Below the Notch", boolBinding: $store.autoAvoidsNotch)
            case DisplayProfileID.perScreen:
                ScreenRulesView()
            default:
                if let profile = profileBinding(for: selection) {
                    Divider()
                    DisplayProfileEditor(profile: profile) {
                        settingsModel.displayProfile = DisplayProfileID.manual
                        store.deleteProfile(withID: selection)
                    }
                }
            }

            if let screen = store.mainScreen, let resolved = store.resolve(selection, on: screen) {
                Divider()
                FormCell(title: "Main Screen", contentWidth: 0, content: {
                    Text(screen.name)
                        .foregroundColor(.secondary)
                })
                if selection == DisplayProfileID.perScreen {
                    Divider()
                    FormCell(title: "Profile Used", contentWidth: 0, content: {
                        Text(resolved.profileName)
                            .foregroundColor(.secondary)
                    })
                }
                Divider()
                FormCell(title: "Stream", contentWidth: 0, content: {
                    Text(summary(of: resolved))
                        .foregroundColor(.secondary)
                        .availableMonospacedDigit()
                })
            }

            Divider()

            HStack {
                Spacer()
                Button("New Profile from Main Screen") {
                    if let profile = store.createProfileFromMainScreen() {
                        settingsModel.displayProfile = profile.id
                    }
                }
                .disabled(store.mainScreen == nil)
            }
        }
    }

    private func caption(for selection: String) -> String {
        switch selection {
        case DisplayProfileID.manual:
            return "Uses this host's resolution, FPS and HDR settings below."
        case DisplayProfileID.auto:
            return "Matches the main screen's native resolution, refresh rate and HDR support when the stream starts."
        case DisplayProfileID.perScreen:
            return "Uses the profile chosen for the main screen when the stream starts."
        default:
            return "Saved profile, shared by all hosts."
        }
    }

    private func summary(of resolved: ResolvedDisplaySettings) -> String {
        var parts = ["\(resolved.width)×\(resolved.height)", "\(resolved.fps) FPS"]
        if resolved.hdr {
            parts.append("HDR")
        }
        if resolved.coversNotch {
            parts.append("Notch Area Included")
        }
        return parts.joined(separator: " · ")
    }

    /// Looks the profile up by ID on every access, so a deleted profile never leaves a stale index behind.
    private func profileBinding(for id: String) -> Binding<DisplayProfile>? {
        guard let initial = store.profile(withID: id) else {
            return nil
        }
        return Binding(
            get: { store.profile(withID: id) ?? initial },
            set: { newValue in
                if let index = store.profiles.firstIndex(where: { $0.id == id }) {
                    store.profiles[index] = newValue
                }
            }
        )
    }
}

struct DisplayProfilePicker: View {
    enum Choices {
        /// Everything a host can use.
        case hostChoices
        /// Choices for a screen in the Per Screen profile, with an entry to use the Other Screens profile.
        case screenRule
        /// Choices for the Other Screens entry of the Per Screen profile.
        case screenFallback
    }

    /// Tag of the screenRule entry that defers to the Other Screens profile.
    static let useFallbackTag = ""

    @Binding var selection: String
    let choices: Choices

    @ObservedObject private var store = DisplayProfileStore.shared

    var body: some View {
        Picker("", selection: $selection) {
            if choices == .screenRule {
                Text("Same as Other Screens").tag(Self.useFallbackTag)
                Divider()
            }
            Text("Manual").tag(DisplayProfileID.manual)
            Text("Auto (Match Main Screen)").tag(DisplayProfileID.auto)
            if choices == .hostChoices {
                Text("Per Screen").tag(DisplayProfileID.perScreen)
            }
            if !store.profiles.isEmpty {
                Divider()
            }
            ForEach(store.profiles) { profile in
                Text(profile.name).tag(profile.id)
            }
            if isMissingProfile {
                Text("Missing Profile").tag(selection)
            }
        }
    }

    private var isMissingProfile: Bool {
        ![Self.useFallbackTag, DisplayProfileID.manual, DisplayProfileID.auto, DisplayProfileID.perScreen].contains(selection)
            && store.profile(withID: selection) == nil
    }
}

struct ScreenRulesView: View {
    @ObservedObject private var store = DisplayProfileStore.shared

    var body: some View {
        let connectedKeys = Set(store.connectedScreens.map(\.key))
        let disconnectedRules = store.screenRules
            .filter { !connectedKeys.contains($0.key) }
            .sorted { $0.value.screenName < $1.value.screenName }

        ForEach(store.connectedScreens, id: \.key) { screen in
            Divider()
            FormCell(title: screen.key == store.mainScreen?.key ? "\(screen.name) (Main)" : screen.name, contentWidth: 220, content: {
                DisplayProfilePicker(selection: ruleBinding(screenKey: screen.key, screenName: screen.name), choices: .screenRule)
            })
        }

        ForEach(disconnectedRules, id: \.key) { key, rule in
            Divider()
            FormCell(title: "\(rule.screenName) (Disconnected)", contentWidth: 220, content: {
                DisplayProfilePicker(selection: ruleBinding(screenKey: key, screenName: rule.screenName), choices: .screenRule)
            })
        }

        Divider()

        FormCell(title: "Other Screens", contentWidth: 220, content: {
            DisplayProfilePicker(selection: $store.screenFallback, choices: .screenFallback)
        })
    }

    private func ruleBinding(screenKey: String, screenName: String) -> Binding<String> {
        Binding(
            get: { store.screenRules[screenKey]?.profileID ?? DisplayProfilePicker.useFallbackTag },
            set: { newValue in
                let profileID = newValue == DisplayProfilePicker.useFallbackTag ? nil : newValue
                store.setRule(profileID, for: screenKey, screenName: screenName)
            }
        )
    }
}

struct DisplayProfileEditor: View {
    @Binding var profile: DisplayProfile
    let onDelete: () -> Void

    var body: some View {
        FormCell(title: "Name", contentWidth: 220, content: {
            TextField("Profile Name", text: $profile.name)
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.plain)
        })

        Divider()

        FormCell(title: "Resolution", contentWidth: 0, content: {
            DimensionsInputView(
                widthBinding: positiveBinding(\.width),
                heightBinding: positiveBinding(\.height),
                placeholderDimensions: CGSize(width: profile.width, height: profile.height)
            )
        })

        Divider()

        FormCell(title: "FPS", contentWidth: 0, content: {
            TextField("\(profile.fps)", value: positiveBinding(\.fps), formatter: NumberOnlyFormatter())
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.plain)
                .fixedSize()
        })

        Divider()

        ToggleCell(title: "HDR", boolBinding: $profile.hdr)

        Divider()

        HStack {
            Spacer()
            Button("Delete Profile", action: onDelete)
        }
    }

    /// Clearing a field or typing zero keeps the previous value.
    private func positiveBinding(_ keyPath: WritableKeyPath<DisplayProfile, Int>) -> Binding<CGFloat?> {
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
