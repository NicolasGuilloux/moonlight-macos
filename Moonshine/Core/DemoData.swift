//
//  DemoData.swift
//  Moonshine
//

#if DEBUG
import Foundation

enum DemoData {
    static func install(in store: HostStore) {
        let pc = host("Tour Gaming", uuid: "demo-1", online: true, paired: true)
        let laptop = host("Portable salon", uuid: "demo-2", online: false, paired: true)
        let titles = ["Hades II", "Elden Ring", "Celeste", "Forza Horizon 5", "Baldur's Gate 3",
                      "Hollow Knight", "Stardew Valley", "Cyberpunk 2077", "Rocket League",
                      "It Takes Two", "Steam Big Picture", "Bureau"]
        pc.appList = Set(titles.enumerated().map { index, title in
            let app = TemporaryApp()
            app.id = "\(index + 1)"
            app.name = title
            app.host = pc
            app.hdrSupported = index % 3 == 0
            return app
        })
        pc.currentGame = "2"
        laptop.appList = []
        let defaults = UserDefaults.standard
        defaults.set(Date().addingTimeInterval(-3600).timeIntervalSince1970, forKey: "ms.played.demo-1.2")
        defaults.set(Date().addingTimeInterval(-86400 * 2).timeIntervalSince1970, forKey: "ms.played.demo-1.1")
        store.installDemo([pc, laptop], selected: pc)
    }

    /// -MoonshineRoute game|hosts|addHost|settings|bitrate|pairing opens a screen.
    static func openRoute(from arguments: [String], in router: Router) {
        guard let i = arguments.firstIndex(of: "-MoonshineRoute"), i + 1 < arguments.count else { return }
        switch arguments[i + 1] {
        case "game": router.push(.game(hostID: "demo-1", appID: "2"))
        case "hosts": router.push(.hosts)
        case "addHost": router.push(.addHost)
        case "settings": router.push(.settings)
        case "artwork": router.push(.artwork)
        case "bitrate": router.push(.bitrate(hostID: nil, appID: nil))
        default: break
        }
    }

    private static func host(_ name: String, uuid: String, online: Bool, paired: Bool) -> TemporaryHost {
        let host = TemporaryHost()
        host.name = name
        host.uuid = uuid
        host.state = online ? .online : .offline
        host.pairState = paired ? .paired : .unpaired
        host.activeAddress = online ? "192.168.1.20" : "192.168.1.31"
        return host
    }
}
#endif
