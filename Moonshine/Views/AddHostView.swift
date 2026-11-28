//
//  AddHostView.swift
//  Moonshine
//
//  Add a PC by address, typed with an on-screen keyboard driven by the
//  controller (or with the system keyboard by tapping the field).
//

import SwiftUI

struct AddHostView: View {
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var router: Router

    @State private var address = ""
    @State private var row = 0
    @State private var col = 0
    @State private var searching = false
    @FocusState private var fieldFocused: Bool

    private static let keys: [[String]] = [
        ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
        ["a", "z", "e", "r", "t", "y", "u", "i", "o", "p"],
        ["q", "s", "d", "f", "g", "h", "j", "k", "l", "m"],
        ["w", "x", "c", "v", "b", "n", ".", "-", ":", "⌫"],
        ["Valider"],
    ]

    var body: some View {
        ZStack {
            Backdrop(image: nil)
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(title: "Ajouter un PC", subtitle: "Adresse IP ou nom du PC qui fait tourner Sunshine", back: router.pop)
                TextField("", text: $address, prompt: Text("192.168.1.20").foregroundStyle(Theme.textDim))
                    .font(.system(.title2, design: .monospaced).weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .autocorrectionDisabled()
                    .textFieldStyle(.plain)
                    .focused($fieldFocused)
                    .onSubmit(submit)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.accent.opacity(0.5), lineWidth: 1.5))
                if searching {
                    HStack(spacing: 10) {
                        ProgressView().tint(Theme.accent)
                        Text("Recherche du PC…").foregroundStyle(Theme.textDim)
                    }
                }
                keyboard
                Spacer(minLength: 0)
                HStack { Spacer(); HintBar(hints: [("A", "Touche"), ("X", "Effacer"), ("☰", "Valider"), ("B", "Retour")]); Spacer() }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: 720)
        }
        .onPad(.addHost, perform: handle)
    }

    private var keyboard: some View {
        VStack(spacing: 8) {
            ForEach(Array(Self.keys.enumerated()), id: \.offset) { r, keys in
                HStack(spacing: 6) {
                    ForEach(Array(keys.enumerated()), id: \.offset) { c, key in
                        let focused = r == row && c == col
                        Text(key)
                            .font(.system(size: key.count > 1 ? 17 : 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(focused ? Theme.background : Theme.text)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(focused ? Theme.accent : (key == "Valider" ? Theme.surfaceHigh : Theme.surface)))
                            .scaleEffect(focused ? 1.08 : 1)
                            .animation(Theme.focusSpring, value: focused)
                            .onTapGesture { row = r; col = c; press(key) }
                    }
                }
            }
        }
    }

    private func press(_ key: String) {
        switch key {
        case "⌫": if !address.isEmpty { address.removeLast() }
        case "Valider": submit()
        default: address.append(key)
        }
    }

    private func submit() {
        guard !address.isEmpty, !searching else { return }
        searching = true
        fieldFocused = false
        store.addHost(address: address) { ok in
            searching = false
            if ok { router.reset() }
        }
    }

    private func handle(_ button: PadButton) {
        let keys = Self.keys
        switch button {
        case .up:
            row = max(row - 1, 0)
            col = min(col, keys[row].count - 1)
        case .down:
            let wasLast = row == keys.count - 2
            row = min(row + 1, keys.count - 1)
            col = wasLast ? 0 : min(col, keys[row].count - 1)
        case .left: col = max(col - 1, 0)
        case .right: col = min(col + 1, keys[row].count - 1)
        case .a: press(keys[row][col])
        case .x: press("⌫")
        case .y: press(".")
        case .menu: submit()
        case .b: router.pop()
        default: break
        }
    }
}
