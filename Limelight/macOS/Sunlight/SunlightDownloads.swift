//
//  SunlightDownloads.swift
//  Moonlight for macOS
//
//  The downloads of the host's Sunlight companion, by game. Runtimes the store installs for a game (Steam
//  Linux Runtime, flagged `dependency` with `dependency_of`) are never a download, card or game of their own:
//  they're kept apart and shown under the game they're for. Foundation only, so it's unit tested; changes on
//  the main queue.
//

import Combine
import Foundation

/// Downloads by game, apart from the library because their progress changes every second. Runtimes the
/// store installs for a game (`dependency`) are kept apart: never a game's download of their own, they show
/// under the game they're for.
final class SunlightDownloads: ObservableObject {
    @Published private(set) var items: [SunlightGameKey: SunlightDownload] = [:]
    /// Dependency downloads, by their own key.
    @Published private(set) var dependencies: [SunlightGameKey: SunlightDownload] = [:]
    /// Downloads Sunlight flagged with `install.attention`, in any state (an install, a cancel or an uninstall
    /// the store client doesn't react to, probably behind a dialog on the PC), with the state they had then.
    /// Cleared when the download changes state or goes.
    @Published private(set) var attention: [SunlightGameKey: SunlightInstallState] = [:]

    subscript(key: SunlightGameKey) -> SunlightDownload? {
        items[key]
    }

    /// The runtimes being installed for a game. Those whose game isn't known are never shown.
    func dependencies(of key: SunlightGameKey) -> [SunlightDownload] {
        dependencies.values.filter { $0.parentKey == key }.sorted { ($0.name ?? $0.id) < ($1.name ?? $1.id) }
    }

    /// Whether the game's download waits on someone at the PC (`install.attention`).
    func needsAttention(_ key: SunlightGameKey) -> Bool {
        attention[key] != nil
    }

    /// The downloads waiting on someone at the PC, by name.
    var attentionDownloads: [SunlightDownload] {
        attention.keys.compactMap { items[$0] }.sorted { ($0.name ?? $0.id).localizedStandardCompare($1.name ?? $1.id) == .orderedAscending }
    }

    /// Whether a download waits on something Sunlight announces by no event, such as a confirmation on the
    /// PC or the store client's restart, whose hint changes as it waits: worth reading the downloads again.
    var hasWaitingDownloads: Bool {
        !attention.isEmpty || items.values.contains { download in
            download.installState == .uninstalling || (download.installState == .installRequested && download.promptId?.isEmpty != false)
        }
    }

    /// `install.attention`: the download, flagged until its state changes.
    func flagAttention(_ download: SunlightDownload) {
        update(download)
        guard !download.isDependency, let state = items[download.key]?.installState, attention[download.key] != state else { return }
        attention[download.key] = state
    }

    func replaceAll(_ downloads: [SunlightDownload]) {
        let items = Dictionary(downloads.filter { !$0.isDependency }.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        let dependencies = Dictionary(downloads.filter(\.isDependency).map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        if items != self.items {
            self.items = items
        }
        if dependencies != self.dependencies {
            self.dependencies = dependencies
        }
        pruneAttention()
    }

    func update(_ download: SunlightDownload) {
        var download = download
        if download.isDependency {
            if download.dependencyOf == nil {
                download.dependencyOf = dependencies[download.key]?.dependencyOf
            }
            if dependencies[download.key] != download {
                dependencies[download.key] = download
            }
            return
        }
        // Progress events don't repeat the hint of the attention event.
        if download.hint == nil, let previous = items[download.key], previous.installState == download.installState {
            download.hint = previous.hint
        }
        if items[download.key] != download {
            items[download.key] = download
        }
        pruneAttention()
    }

    func setState(_ state: String, for ref: SunlightGameRef) {
        if ref.isDependency || dependencies[ref.key] != nil {
            var download = dependencies[ref.key] ?? SunlightDownload(provider: ref.provider, id: ref.id, name: ref.name, dependency: true)
            download.state = state
            if download.dependencyOf == nil {
                download.dependencyOf = ref.dependencyOf
            }
            update(download)
            return
        }
        var download = items[ref.key] ?? SunlightDownload(provider: ref.provider, id: ref.id, name: ref.name)
        if download.state != state {
            // The hint was about the former state.
            download.hint = nil
        }
        download.state = state
        update(download)
    }

    func remove(_ key: SunlightGameKey) {
        if items[key] != nil {
            items[key] = nil
        }
        if dependencies[key] != nil {
            dependencies[key] = nil
        }
        pruneAttention()
    }

    /// Drops the attention of downloads gone or in another state.
    private func pruneAttention() {
        for (key, state) in attention where items[key]?.installState != state {
            attention[key] = nil
        }
    }

    /// Whether a download or event is about a runtime installed for a game rather than a game.
    func isDependency(_ ref: SunlightGameRef) -> Bool {
        ref.isDependency || dependencies[ref.key] != nil
    }

    /// Applies an event about a runtime installed for a game: kept under that game's download, with no game
    /// to refresh and no notice. Returns false for every other event, which the companion handles.
    func applyDependency(_ kind: SunlightEvent.Kind) -> Bool {
        switch kind {
        case .download(var download, _):
            guard download.isDependency || dependencies[download.key] != nil else { return false }
            download.dependency = true
            update(download)
        case .downloadState(let ref, _, let to):
            guard isDependency(ref) else { return false }
            if let to, to != SunlightInstallState.installed.rawValue, to != SunlightInstallState.notInstalled.rawValue {
                setState(to, for: ref)
            } else {
                remove(ref.key)
            }
        case .installFinished(let ref), .installExpired(let ref), .installCancelled(let ref),
             .uninstallRequested(let ref), .uninstallFinished(let ref):
            guard isDependency(ref) else { return false }
            remove(ref.key)
        default:
            return false
        }
        return true
    }
}

/// What a download flagged with `install.attention` waits on, from its state.
enum SunlightAttentionKind: Equatable {
    /// An install request the store client doesn't pick up (`install_requested`): its install dialog.
    case install
    /// An uninstall or a cancel (`uninstalling`): its confirmation dialog, or the client's restart.
    case removal
    /// A download in another state (queued, downloading, paused...).
    case other

    init(_ state: SunlightInstallState) {
        switch state {
        case .installRequested: self = .install
        case .uninstalling: self = .removal
        default: self = .other
        }
    }
}
