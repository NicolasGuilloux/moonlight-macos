//
//  SunshineSettingsView.swift
//  Moonlight for macOS
//
//  Sunshine pane: what the app needs when a machine only has Sunshine, the SteamGridDB API key used for game
//  artwork and its cache. Greyed out while the current machine's Sunlight serves the artwork.
//

import SwiftUI

struct SunshineSettingsView: View {
    private enum KeyStatus: Equatable {
        case notSet
        case saved
        case checking
        case refused
        case unreachable(String)
    }

    @SwiftUI.State private var key = SteamGridDBKey.current ?? ""
    @SwiftUI.State private var status: KeyStatus = SteamGridDBKey.isSet ? .saved : .notSet
    @SwiftUI.State private var cacheSize: Int64 = 0
    @ObservedObject private var availability = SteamGridDBAvailability.shared

    private static let apiKeyPage = URL(string: "https://www.steamgriddb.com/profile/preferences/api")!

    var body: some View {
        ScrollView {
            VStack(spacing: FormLayout.sectionSpacing) {
                if let host = availability.sunlightHost {
                    FormSection(title: "Sunlight") {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Sunlight already provides the artwork and metadata (SteamGridDB is handled by Sunlight).")
                                Text("\(host) has Sunlight. These settings apply to machines without it.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "sun.max.fill")
                                .foregroundColor(.yellow)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                Group {
                FormSection(title: "SteamGridDB") {
                    FormCell(title: "API Key", contentWidth: 0, content: {
                        SecureField("Paste your key", text: $key, onCommit: save)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 280)
                    })

                    Divider()

                    ValueCell(title: "Status", value: statusText)

                    Divider()

                    HStack {
                        Button("Get a Key…") {
                            NSWorkspace.shared.open(Self.apiKeyPage)
                        }
                        Spacer()
                        Button("Remove") {
                            key = ""
                            SteamGridDBKey.save(nil)
                            status = .notSet
                        }
                        .disabled(!SteamGridDBKey.isSet && key.isEmpty)
                        Button("Save", action: save)
                            .disabled(trimmedKey.isEmpty || trimmedKey == SteamGridDBKey.current || status == .checking)
                    }

                    FormCaption("The launcher shows each game's cover, hero image, logo and release year from SteamGridDB. Games are searched by name, without platform suffixes such as “(Switch)”; change it with Customize… in a game's menu. Without a key, the launcher uses the host's box art.")
                }

                FormSection(title: "Artwork Cache") {
                    ValueCell(title: "Size on Disk", value: ByteCountFormatter.string(fromByteCount: cacheSize, countStyle: .file))

                    Divider()

                    HStack {
                        FormCaption("Artwork is downloaded once and kept on this Mac.")
                        Button("Clear Cache") {
                            Task {
                                await SteamGridDBService.shared.clearCache()
                                await MainActor.run { refreshCacheSize() }
                            }
                        }
                        .disabled(cacheSize == 0)
                    }
                }
                }
                .disabled(availability.isHandledBySunlight)
                .opacity(availability.isHandledBySunlight ? 0.5 : 1)
            }
            .padding()
        }
        .onAppear(perform: refreshCacheSize)
    }

    private var trimmedKey: String {
        key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var statusText: String {
        switch status {
        case .notSet:
            return String(localized: "No key")
        case .saved:
            return String(localized: "Key saved")
        case .checking:
            return String(localized: "Checking…")
        case .refused:
            return String(localized: "SteamGridDB refused this key")
        case .unreachable(let message):
            return String(localized: "Saved, but SteamGridDB couldn't be reached: \(message)")
        }
    }

    private func save() {
        let candidate = trimmedKey
        guard !candidate.isEmpty, candidate != SteamGridDBKey.current else {
            return
        }
        status = .checking
        Task {
            let result = await SteamGridDBService.shared.validate(key: candidate)
            await MainActor.run {
                switch result {
                case .success:
                    SteamGridDBKey.save(candidate)
                    status = .saved
                case .failure(.unauthorized):
                    status = .refused
                case .failure(let error):
                    // Keep the key when offline; artwork loads once SteamGridDB is reachable.
                    SteamGridDBKey.save(candidate)
                    status = .unreachable(error.localizedDescription)
                }
            }
        }
    }

    private func refreshCacheSize() {
        cacheSize = SteamGridDBService.shared.cacheSize()
    }
}
