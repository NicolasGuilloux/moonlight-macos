//
//  ShortcutsSettingsView.swift
//  Moonlight for macOS
//
//  Shortcuts pane: the keys Moonlight handles while streaming, from StreamViewController's
//  flagsChanged: and onKeyboardEquivalent:, and the stream window's menu items.
//

import SwiftUI

struct ShortcutsSettingsView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: FormLayout.sectionSpacing) {
                FormSection(title: "Mouse and Keyboard") {
                    ShortcutRow(keys: [], label: "Click in the Stream", action: "Capture the mouse and keyboard")
                    Divider()
                    ShortcutRow(keys: ["⌃", "⌥"], action: "Release the mouse and keyboard")
                }

                FormSection(title: "Window") {
                    ShortcutRow(keys: ["⌃", "⌘", "F"], action: "Enter or exit full screen")
                    Divider()
                    ShortcutRow(keys: ["fn", "F"], action: "Enter or exit full screen")
                    Divider()
                    ShortcutRow(keys: ["⌘", "1"], action: "Resize the window to the stream's resolution")
                    Divider()
                    ShortcutRow(keys: ["⌘", "H"], action: "Hide Moonlight, when not in full screen")
                    Divider()
                    ShortcutRow(keys: ["⌘", "`"], action: "Switch windows, when not in full screen")
                }

                FormSection(title: "Ending the Stream") {
                    ShortcutRow(keys: ["⌘", "W"], action: "Choose to disconnect or to quit the game")
                    Divider()
                    ShortcutRow(keys: ["⌃", "⌥", "W"], action: "Disconnect, and leave the game running")
                    Divider()
                    ShortcutRow(keys: ["⌃", "⇧", "W"], action: "Disconnect, and quit the game")

                    FormCaption("Other keys and shortcuts are sent to the host. Release the mouse and keyboard with ⌃⌥ to use other Mac shortcuts.")
                }
            }
            .padding()
        }
    }
}

private struct ShortcutRow: View {
    let keys: [String]
    var label: LocalizedStringKey?
    let action: LocalizedStringKey

    var body: some View {
        HStack(spacing: 12) {
            Text(action)
                .layoutPriority(1)
            Spacer(minLength: 16)
            if let label {
                Text(label)
                    .foregroundColor(.secondary)
            }
            HStack(spacing: 4) {
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    KeyCap(key: key)
                }
            }
        }
        .frame(minHeight: 24)
    }
}

private struct KeyCap: View {
    let key: String

    var body: some View {
        Text(verbatim: key)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .frame(minWidth: 22, minHeight: 22)
            .padding(.horizontal, key.count > 1 ? 4 : 0)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.35))
            )
            .shadow(color: .black.opacity(0.08), radius: 0, y: 1)
    }
}
