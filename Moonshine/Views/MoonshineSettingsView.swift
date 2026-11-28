//
//  MoonshineSettingsView.swift
//  Moonshine
//
//  Stream settings of the selected PC (Moonlight macOS keeps one profile
//  per PC, shared with the Preferences window).
//

import AppKit
import SwiftUI

private enum Setting: CaseIterable {
    case bitrate, artwork, resolution, framerate, codec, hdr, fullscreen, audioOnPC, optimize, multiController, swapAB, rumble, framePacing, advanced, about
}

struct MoonshineSettingsView: View {
    @EnvironmentObject private var prefs: StreamPrefs
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var artwork: ArtworkStore

    @State private var focus = 0

    private let rows = Setting.allCases
    private let framerates = StreamPrefs.framerates
    private let codecs: [(Int, String)] = [(0, "H.264"), (1, "HEVC")]

    private var screenMaxFps: Int { NSScreen.main?.maximumFramesPerSecond ?? 60 }

    var body: some View {
        ZStack {
            Backdrop(image: nil)
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(title: "Réglages", subtitle: subtitle, back: router.pop)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { index, setting in
                                row(setting, focused: focus == index)
                                    .id(index)
                                    .onTapGesture { focus = index; activate(setting) }
                            }
                        }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: focus) { _, i in withAnimation { proxy.scrollTo(i, anchor: .center) } }
                }
                HStack { Spacer(); HintBar(hints: [("◀▶", "Changer"), ("A", "Valider"), ("B", "Retour")]); Spacer() }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: 720)
        }
        .onPad(.settings, perform: handle)
    }

    private var subtitle: String {
        if let name = store.selectedHost?.name { return "Qualité du stream · pour \(name)" }
        return "Qualité du stream"
    }

    @ViewBuilder
    private func row(_ setting: Setting, focused: Bool) -> some View {
        switch setting {
        case .bitrate:
            MenuRow(symbol: "speedometer", title: "Débit par défaut", subtitle: BitrateFormat.label(prefs.bitrateKbps), focused: focused) {
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim)
            }
        case .artwork:
            MenuRow(symbol: "photo.stack.fill", title: "Jaquettes SteamGridDB",
                    subtitle: artwork.isEnabled ? "Activées" : "Ajoute une clé d'API gratuite", focused: focused) {
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim)
            }
        case .resolution:
            MenuRow(symbol: "rectangle.on.rectangle", title: "Résolution", focused: focused) {
                ValueStepper(value: prefs.resolutionLabel, focused: focused)
            }
        case .framerate:
            MenuRow(symbol: "film.stack", title: "Images par seconde",
                    subtitle: prefs.framerate > screenMaxFps ? "Cet écran affiche au plus \(screenMaxFps) images par seconde" : nil,
                    focused: focused) {
                ValueStepper(value: "\(prefs.framerate)", focused: focused)
            }
        case .codec:
            MenuRow(symbol: "cpu", title: "Codec vidéo", subtitle: "HEVC : meilleure image à débit égal", focused: focused) {
                ValueStepper(value: codecs.first { $0.0 == prefs.codec }?.1 ?? "H.264", focused: focused)
            }
        case .hdr:
            toggleRow("sun.max.fill", "HDR", "Avec HEVC, si l'écran et le jeu le gèrent", prefs.hdr, focused)
        case .fullscreen:
            toggleRow("arrow.up.left.and.arrow.down.right", "Plein écran au lancement", "Sinon, le jeu s'ouvre dans une fenêtre", prefs.autoFullscreen, focused)
        case .audioOnPC:
            toggleRow("hifispeaker.fill", "Garder le son sur le PC", nil, prefs.audioOnPC, focused)
        case .optimize:
            toggleRow("wand.and.stars", "Optimiser les réglages des jeux", "Adapte la résolution du jeu au stream", prefs.optimizeGames, focused)
        case .multiController:
            toggleRow("gamecontroller.fill", "Plusieurs manettes", "Sinon, une seule manette est transmise", prefs.multiController, focused)
        case .swapAB:
            toggleRow("arrow.left.arrow.right", "Inverser A/B et X/Y", "Pour les manettes Nintendo", prefs.swapABXY, focused)
        case .rumble:
            toggleRow("waveform.path", "Vibrations", "Retour de force des manettes", prefs.rumble, focused)
        case .framePacing:
            toggleRow("metronome.fill", "Fluidité (frame pacing)", "Plus régulier, un peu plus de latence", prefs.framePacing, focused)
        case .advanced:
            MenuRow(symbol: "slider.horizontal.3", title: "Réglages avancés",
                    subtitle: "Pilotes manette et souris, volume… (fenêtre Réglages de Moonlight)", focused: focused) {
                Image(systemName: "arrow.up.forward.square").foregroundStyle(Theme.textDim)
            }
        case .about:
            MenuRow(symbol: "moon.stars.fill", title: "Moonshine",
                    subtitle: "Basé sur Moonlight (GPLv3). Compatible Sunshine.", focused: focused)
        }
    }

    private func toggleRow(_ symbol: String, _ title: String, _ subtitle: String?, _ on: Bool, _ focused: Bool) -> some View {
        MenuRow(symbol: symbol, title: title, subtitle: subtitle, focused: focused) { ToggleBadge(on: on) }
    }

    private func activate(_ setting: Setting) {
        switch setting {
        case .bitrate: router.push(.bitrate(hostID: nil, appID: nil))
        case .artwork: router.push(.artwork)
        case .advanced: NSApp.sendAction(Selector(("showPreferences:")), to: nil, from: nil)
        default: change(setting, by: 1, wrap: true)
        }
    }

    private func cycle<T: Equatable>(_ list: [T], _ current: T, by delta: Int, wrap: Bool) -> T {
        let index = list.firstIndex(of: current) ?? 0
        var next = index + delta
        if wrap { next = (next + list.count) % list.count } else { next = min(max(next, 0), list.count - 1) }
        return list[next]
    }

    private func change(_ setting: Setting, by delta: Int, wrap: Bool = false) {
        switch setting {
        case .resolution:
            let list = StreamResolution.choices.map { [$0.width, $0.height] }
            let next = cycle(list, [prefs.width, prefs.height], by: delta, wrap: wrap)
            prefs.width = next[0]; prefs.height = next[1]
        case .framerate: prefs.framerate = cycle(framerates, prefs.framerate, by: delta, wrap: wrap)
        case .codec:
            prefs.codec = cycle(codecs.map(\.0), prefs.codec, by: delta, wrap: wrap)
            if prefs.codec == 0 { prefs.hdr = false }
        case .hdr:
            prefs.hdr.toggle()
            if prefs.hdr { prefs.codec = 1 }
        case .fullscreen: prefs.autoFullscreen.toggle()
        case .audioOnPC: prefs.audioOnPC.toggle()
        case .optimize: prefs.optimizeGames.toggle()
        case .multiController: prefs.multiController.toggle()
        case .swapAB: prefs.swapABXY.toggle()
        case .rumble: prefs.rumble.toggle()
        case .framePacing: prefs.framePacing.toggle()
        case .bitrate, .artwork, .advanced, .about: return
        }
        prefs.save()
    }

    private func handle(_ button: PadButton) {
        switch button {
        case .up: focus = step(focus, by: -1, count: rows.count)
        case .down: focus = step(focus, by: 1, count: rows.count)
        case .left: change(rows[focus], by: -1)
        case .right: change(rows[focus], by: 1)
        case .a: activate(rows[focus])
        case .b, .menu: router.pop()
        default: break
        }
    }
}
