//
//  ArtworkSettingsView.swift
//  Moonshine
//
//  Enter the SteamGridDB API key: paste it (copied from the SteamGridDB
//  site on the phone), or type it with a hexadecimal keypad.
//

import SwiftUI

struct ArtworkSettingsView: View {
    @EnvironmentObject private var artwork: ArtworkStore
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var router: Router

    @State private var key = ""
    @State private var row = 0
    @State private var col = 0
    @State private var checking = false
    @State private var result: Bool?

    private static let keys: [[String]] = [
        ["0", "1", "2", "3", "4", "5", "6", "7"],
        ["8", "9", "a", "b", "c", "d", "e", "f"],
        ["Coller", "⌫", "Effacer tout"],
        ["Enregistrer"],
    ]

    var body: some View {
        ZStack {
            Backdrop(image: nil)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ScreenHeader(title: "Jaquettes", subtitle: "SteamGridDB", back: router.pop)
                    Text("Moonshine peut afficher les jaquettes, fonds et logos de SteamGridDB. Crée un compte gratuit sur steamgriddb.com, puis copie ta clé d'API depuis Préférences › API, et colle-la ici.")
                        .font(.callout)
                        .foregroundStyle(Theme.textDim)
                    TextField("", text: $key, prompt: Text("Aucune clé").foregroundStyle(Theme.textDim))
                        .textFieldStyle(.plain)
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                        .foregroundStyle(Theme.text)
                        .autocorrectionDisabled()
                        .onSubmit(save)
                        .onChange(of: key) { _, value in
                            let cleaned = String(value.lowercased().filter { $0.isHexDigit }.prefix(64))
                            if cleaned != value { key = cleaned }
                            result = nil
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
                        .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(borderColor, lineWidth: 1.5))
                    status
                    keypad
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .safeAreaInset(edge: .bottom) {
                HStack { Spacer(); HintBar(hints: [("A", "Touche"), ("Y", "Coller"), ("☰", "Enregistrer"), ("B", "Retour")]); Spacer() }
                    .padding(.bottom, 8)
            }
        }
        .onAppear { key = artwork.apiKey }
        .onPad(.artwork, perform: handle)
    }

    private var borderColor: Color {
        switch result {
        case .some(true): return Theme.online
        case .some(false): return Theme.offline
        case .none: return Theme.accent.opacity(0.5)
        }
    }

    @ViewBuilder
    private var status: some View {
        if checking {
            HStack(spacing: 10) { ProgressView().tint(Theme.accent); Text("Vérification de la clé…").foregroundStyle(Theme.textDim) }
        } else if result == true {
            Label("Clé valide, les jaquettes arrivent", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.online)
        } else if result == false {
            Label("Clé refusée par SteamGridDB", systemImage: "xmark.octagon.fill").foregroundStyle(Theme.offline)
        }
    }

    private var keypad: some View {
        VStack(spacing: 8) {
            ForEach(Array(Self.keys.enumerated()), id: \.offset) { r, keys in
                HStack(spacing: 6) {
                    ForEach(Array(keys.enumerated()), id: \.offset) { c, label in
                        let focused = r == row && c == col
                        Text(label)
                            .font(.system(size: label.count > 1 ? 16 : 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(focused ? Theme.background : Theme.text)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(focused ? Theme.accent : (label.count > 1 ? Theme.surfaceHigh : Theme.surface)))
                            .scaleEffect(focused ? 1.06 : 1)
                            .animation(Theme.focusSpring, value: focused)
                            .onTapGesture { row = r; col = c; press(label) }
                    }
                }
            }
        }
    }

    private func press(_ label: String) {
        result = nil
        switch label {
        case "Coller": paste()
        case "⌫": if !key.isEmpty { key.removeLast() }
        case "Effacer tout": key = ""
        case "Enregistrer": save()
        default: if key.count < 64 { key.append(label) }
        }
    }

    private func paste() {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        let cleaned = text.lowercased().filter { $0.isHexDigit }
        if cleaned.isEmpty {
            store.show("Le presse-papiers ne contient pas de clé", error: true)
        } else {
            key = String(cleaned.prefix(64))
        }
    }

    private func save() {
        guard !checking else { return }
        if key.isEmpty {
            artwork.apiKey = ""
            store.show("Jaquettes SteamGridDB désactivées")
            router.pop()
            return
        }
        checking = true
        artwork.test(key: key) { ok in
            checking = false
            result = ok
            if ok {
                artwork.apiKey = key
                store.show("Jaquettes SteamGridDB activées")
            }
        }
    }

    private func handle(_ button: PadButton) {
        let keys = Self.keys
        switch button {
        case .up:
            row = max(row - 1, 0)
            col = min(col, keys[row].count - 1)
        case .down:
            row = min(row + 1, keys.count - 1)
            col = min(col, keys[row].count - 1)
        case .left: col = max(col - 1, 0)
        case .right: col = min(col + 1, keys[row].count - 1)
        case .a: press(keys[row][col])
        case .x: press("⌫")
        case .y: press("Coller")
        case .menu: save()
        case .b: router.pop()
        default: break
        }
    }
}
