//
//  RootView.swift
//  Moonshine
//

import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: HostStore
    @EnvironmentObject private var router: Router

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            LibraryView()
            ForEach(Array(router.stack.enumerated()), id: \.offset) { index, route in
                screen(route)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .trailing).combined(with: .opacity)))
                    .zIndex(Double(index + 1))
            }
        }
        .overlay(alignment: .top) {
            if let toast = store.toast {
                ToastView(toast: toast)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: toast.id) {
                        try? await Task.sleep(for: .seconds(toast.isError ? 5 : 3))
                        withAnimation { if store.toast?.id == toast.id { store.toast = nil } }
                    }
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: store.pairing) { _, state in
            if state != .idle, router.top != .pairing { router.push(.pairing) }
            if state == .idle, router.top == .pairing { router.pop() }
        }
    }

    @ViewBuilder
    private func screen(_ route: Route) -> some View {
        switch route {
        case .library: LibraryView()
        case .game(let hostID, let appID): GameDetailView(hostID: hostID, appID: appID)
        case .hosts: HostsView()
        case .addHost: AddHostView()
        case .pairing: PairingView()
        case .settings: MoonshineSettingsView()
        case .artwork: ArtworkSettingsView()
        case .bitrate(let hostID, let appID): BitrateView(hostID: hostID, appID: appID)
        }
    }
}
