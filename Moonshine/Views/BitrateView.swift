//
//  BitrateView.swift
//  Moonshine
//
//  Pick a bitrate in one press: presets named after the connection, plus a
//  fine-grained value.
//

import SwiftUI

struct BitrateView: View {
    let hostID: String?
    let appID: String?

    @EnvironmentObject private var prefs: StreamPrefs
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var router: Router

    @State private var focus = 0
    @State private var custom = 20_000

    private let minKbps = 2_000
    private let maxKbps = 150_000

    private var route: Route { .bitrate(hostID: hostID, appID: appID) }
    private var isGame: Bool { hostID != nil && appID != nil }
    private var gameName: String? {
        guard let hostID, let appID else { return nil }
        return store.game(hostID: hostID, appID: appID)?.name
    }

    private enum Row: Hashable { case followDefault, preset(BitratePreset), custom }

    private var rows: [Row] {
        (isGame ? [.followDefault] : []) + BitratePreset.all.map { .preset($0) } + [.custom]
    }

    /// The value in effect on this screen; nil when the game follows the default.
    private var current: Int? {
        if let hostID, let appID { return prefs.gameBitrate(hostID: hostID, appID: appID) }
        return prefs.bitrateKbps
    }

    /// The default bitrate this screen falls back to.
    private var defaultKbps: Int {
        if let hostID { return prefs.defaultBitrate(hostID: hostID) }
        return prefs.bitrateKbps
    }

    var body: some View {
        ZStack {
            Backdrop(image: nil)
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(title: "Débit", subtitle: gameName.map { "Pour \($0)" } ?? "Par défaut, pour tous les jeux", back: router.pop)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                                view(for: row, focused: focus == index)
                                    .id(index)
                                    .onTapGesture { focus = index; choose(row) }
                            }
                            Text("Plus le débit est haut, plus l'image est nette. Si le jeu saccade ou se fige, descends d'un cran : une connexion instable supporte mal un débit trop élevé.")
                                .font(.footnote)
                                .foregroundStyle(Theme.textDim)
                                .padding(.horizontal, 6)
                                .padding(.top, 6)
                        }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: focus) { _, i in withAnimation { proxy.scrollTo(i, anchor: .center) } }
                }
                HStack { Spacer(); HintBar(hints: [("A", "Choisir"), ("◀▶", "Ajuster"), ("L1 R1", "±10"), ("B", "Retour")]); Spacer() }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: 720)
        }
        .onAppear {
            custom = current ?? defaultKbps
            focus = rows.firstIndex { isSelected($0) } ?? 0
        }
        .onPad(route, perform: handle)
    }

    private func isSelected(_ row: Row) -> Bool {
        switch row {
        case .followDefault: return current == nil
        case .preset(let p): return current == p.kbps
        case .custom: return current != nil && BitratePreset.matching(current!) == nil
        }
    }

    @ViewBuilder
    private func view(for row: Row, focused: Bool) -> some View {
        let selected = isSelected(row)
        switch row {
        case .followDefault:
            MenuRow(symbol: "arrow.uturn.backward", title: "Par défaut",
                    subtitle: BitrateFormat.label(defaultKbps), focused: focused) { check(selected) }
        case .preset(let p):
            MenuRow(symbol: p.symbol, title: p.name, subtitle: p.detail, focused: focused) {
                HStack(spacing: 12) {
                    Text(BitrateFormat.mbps(p.kbps)).font(.callout.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(Theme.textDim)
                    check(selected)
                }
            }
        case .custom:
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "slider.horizontal.3").frame(width: 26)
                        .foregroundStyle(focused ? Theme.accent : Theme.textDim)
                    Text("Personnalisé").font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                    Spacer()
                    ValueStepper(value: BitrateFormat.mbps(custom), focused: focused)
                    check(selected)
                }
                GeometryReader { geo in
                    let fraction = CGFloat(custom - minKbps) / CGFloat(maxKbps - minKbps)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule().fill(Theme.accent).frame(width: max(10, geo.size.width * fraction))
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        let f = min(max(value.location.x / geo.size.width, 0), 1)
                        custom = (minKbps + Int(f * CGFloat(maxKbps - minKbps))) / 500 * 500
                    }.onEnded { _ in apply(custom) })
                }
                .frame(height: 10)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(focused ? Theme.surfaceHigh : Theme.surface.opacity(0.75)))
            .focusRing(focused, scale: 1.02)
        }
    }

    private func check(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(on ? Theme.accent : Theme.textDim.opacity(0.5))
    }

    private func apply(_ kbps: Int?) {
        if let hostID, let appID {
            prefs.setGameBitrate(kbps, hostID: hostID, appID: appID)
        } else if let kbps {
            prefs.bitrateKbps = kbps
            prefs.save()
        }
    }

    private func choose(_ row: Row) {
        switch row {
        case .followDefault: apply(nil); router.pop()
        case .preset(let p): apply(p.kbps); custom = p.kbps; router.pop()
        case .custom: apply(custom); router.pop()
        }
    }

    private func adjust(by kbps: Int) {
        guard case .custom = rows[focus] else { return }
        custom = min(max(custom + kbps, minKbps), maxKbps)
        apply(custom)
    }

    private func handle(_ button: PadButton) {
        switch button {
        case .up: focus = step(focus, by: -1, count: rows.count)
        case .down: focus = step(focus, by: 1, count: rows.count)
        case .left: adjust(by: -1_000)
        case .right: adjust(by: 1_000)
        case .l1: adjust(by: -10_000)
        case .r1: adjust(by: 10_000)
        case .a: choose(rows[focus])
        case .b: router.pop()
        default: break
        }
    }
}
