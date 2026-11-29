//
//  LauncherSettingsView.swift
//  Moonlight for macOS
//
//  The launcher's Settings panel, over the library. Settings that need features not available yet,
//  such as installing games on the host, are shown greyed. The streaming, controller and shortcut
//  sections, in LauncherStreamSettings.swift, replace the panes of the former Settings window.
//

import ServiceManagement
import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general, machines, streaming, controllers, shortcuts, sunshine, library, downloads, launch

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return String(localized: "General")
        case .machines: return String(localized: "Machines")
        case .streaming: return String(localized: "Streaming")
        case .controllers: return String(localized: "Controllers")
        case .shortcuts: return String(localized: "Shortcuts")
        case .sunshine: return "Sunshine"
        case .library: return String(localized: "Library")
        case .downloads: return String(localized: "Downloads")
        case .launch: return String(localized: "Launching")
        }
    }

    var hint: String {
        switch self {
        case .general: return String(localized: "Startup, notifications and language")
        case .machines: return String(localized: "The computers that run your games")
        case .streaming: return String(localized: "Video and sound of each screen, for each network")
        case .controllers: return String(localized: "Controllers, drivers and stream window, for each machine")
        case .shortcuts: return String(localized: "Keys handled while streaming")
        case .sunshine: return String(localized: "Artwork from SteamGridDB, for machines without Sunlight")
        case .library: return String(localized: "Refreshing and showing the games")
        case .downloads: return String(localized: "Where and how games are installed")
        case .launch: return String(localized: "What happens when you click Play")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .machines: return "pc"
        case .streaming: return "display"
        case .controllers: return "gamecontroller.fill"
        case .shortcuts: return "command"
        case .sunshine: return "sun.max.fill"
        case .library: return "square.grid.2x2"
        case .downloads: return "arrow.down.to.line"
        case .launch: return "play.fill"
        }
    }

    var color: Color {
        switch self {
        case .general: return Color(hex: 0x6B7280)
        case .machines: return Color(hex: 0x3B82F6)
        case .streaming: return Color(hex: 0x0EA5E9)
        case .controllers: return Color(hex: 0x22C55E)
        case .shortcuts: return Color(hex: 0x64748B)
        case .sunshine: return Color(hex: 0xEC4899)
        case .library: return Color(hex: 0x8B5CF6)
        case .downloads: return Color(hex: 0x14B8A6)
        case .launch: return Color(hex: 0xF59E0B)
        }
    }
}

struct LauncherSettingsPanel: View {
    @ObservedObject var model: GameLauncherModel
    let size: CGSize
    @SwiftUI.State private var section: SettingsSection = .general

    var body: some View {
        ZStack {
            Color(hex: 0x05050A).opacity(0.42)
                .background(.ultraThinMaterial)
                .onTapGesture {
                    model.settingsOpen = false
                }

            HStack(spacing: 0) {
                sidebar
                VStack(spacing: 0) {
                    header
                    Divider().overlay(Color.white.opacity(0.08))
                    ScrollView(.vertical) {
                        content
                            .padding(.horizontal, 28)
                            .padding(.top, 18)
                            .padding(.bottom, 28)
                    }
                }
            }
            .frame(width: min(920, size.width - 48), height: min(640, size.height - 72))
            .background(Color(red: 28 / 255, green: 28 / 255, blue: 40 / 255).opacity(0.62))
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Color.white.opacity(0.22)))
            .shadow(color: .black.opacity(0.6), radius: 60, y: 50)
            .padding(.top, 20)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Settings")
                .font(.system(size: 22, weight: .bold))
                .padding(.horizontal, 10)
                .padding(.top, 14)
                .padding(.bottom, 12)

            ForEach(SettingsSection.allCases) { item in
                let isOn = item == section
                Button {
                    section = item
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(item.color))
                        Text(verbatim: item.title)
                            .font(.system(size: 14, weight: isOn ? .semibold : .medium))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 40)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(isOn ? 0.16 : 0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Text(verbatim: footer)
                .font(.system(size: 11.5))
                .foregroundColor(.white.opacity(0.5))
                .padding(.horizontal, 10)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 18)
        .frame(width: 236)
        .background(Color.white.opacity(0.05))
        .overlay(Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1), alignment: .trailing)
    }

    private var footer: String {
        let info = Bundle.main.infoDictionary
        let name = info?["CFBundleName"] as? String ?? "Moonshine"
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        return String(localized: "\(name) \(version) · settings apply immediately")
    }

    private var header: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: section.title)
                    .font(.system(size: 20, weight: .bold))
                Text(verbatim: section.hint)
                    .font(.system(size: 12.5))
                    .foregroundColor(.white.opacity(0.62))
            }
            Spacer()
            Button {
                model.settingsOpen = false
            } label: {
                Text("Done")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(LauncherPalette.ink)
                    .padding(.horizontal, 18)
                    .frame(height: 36)
                    .background(Capsule().fill(Color.white.opacity(0.94)))
                    .contentShape(Capsule())
            }
            .buttonStyle(LauncherButtonStyle())
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 28)
        .frame(height: 76)
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .general: GeneralSettings(model: model)
        case .machines: MachineSettings(model: model, companion: model.companion)
        case .streaming: StreamingSettings()
        case .controllers: MachineStreamSettings(model: model)
        case .shortcuts: ShortcutSettings()
        case .sunshine: SunshineSettings(availability: SteamGridDBAvailability.shared)
        case .library: LibrarySettings(model: model)
        case .downloads: DownloadSettings(model: model, companion: model.companion)
        case .launch: LaunchSettings(model: model, companion: model.companion)
        }
    }
}

// MARK: - Building blocks

struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: title.uppercased())
                .font(.system(size: 11.5, weight: .semibold))
                .tracking(0.5)
                .foregroundColor(.white.opacity(0.55))
                .padding(.leading, 4)
            VStack(spacing: 0) {
                content
            }
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.1)))
        }
        .padding(.bottom, 20)
    }
}

struct RowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 1)
    }
}

struct SettingsRow<Control: View>: View {
    let title: String
    var hint: String?
    var soon = false
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(verbatim: title)
                        .font(.system(size: 14))
                    if soon {
                        SoonBadge()
                    }
                }
                if let hint {
                    Text(verbatim: hint)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.58))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control
                .disabled(soon)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 54)
        .opacity(soon ? 0.5 : 1)
    }
}

/// The design's switch: green when on.
struct LauncherSwitch: View {
    @Binding var isOn: Bool

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? LauncherPalette.switchOn : Color.white.opacity(0.18))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14)))
                Circle()
                    .fill(Color.white)
                    .frame(width: 22, height: 22)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
                    .padding(3)
            }
            .frame(width: 46, height: 28)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(Text(isOn ? "On" : "Off"))
    }
}

struct SegmentOption: Identifiable {
    let id: String
    let title: String
    var available = true
}

struct LauncherSegmented: View {
    let options: [SegmentOption]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                Button {
                    selection = option.id
                } label: {
                    Text(verbatim: option.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(option.id == selection ? 0.24 : 0)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .comingSoon(!option.available)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.22)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
    }
}

struct SmallButton: View {
    let title: String
    var height: CGFloat = 34
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .frame(height: height)
                .background(Capsule().fill(Color.white.opacity(0.12)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.22)))
                .contentShape(Capsule())
        }
        .buttonStyle(LauncherButtonStyle())
    }
}

struct FieldBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 13.5))
            .padding(.horizontal, 12)
            .frame(width: 230, height: 34)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.25)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.18)))
    }
}

struct MenuPicker: View {
    let options: [(id: String, title: String)]
    @Binding var selection: String

    var body: some View {
        Picker(selection: $selection) {
            ForEach(options, id: \.id) { option in
                Text(verbatim: option.title).tag(option.id)
            }
        } label: {
            EmptyView()
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(minWidth: 170)
        .fixedSize()
    }
}

// MARK: - Sections

private struct GeneralSettings: View {
    @ObservedObject var model: GameLauncherModel
    @AppStorage(LauncherNotifications.installFinishedKey) private var notifyInstallFinished = true
    @AppStorage(LauncherNotifications.gameStartedKey) private var notifyGameStarted = false
    @SwiftUI.State private var openAtLogin = LoginItem.isEnabled
    @SwiftUI.State private var language = AppLanguage.current
    private let initialLanguage = AppLanguage.current

    var body: some View {
        SettingsGroup(title: String(localized: "Startup")) {
            SettingsRow(title: String(localized: "Open at login"),
                        hint: LoginItem.isSupported ? nil : String(localized: "Needs macOS 13 or later"),
                        soon: !LoginItem.isSupported) {
                LauncherSwitch(isOn: Binding(get: { openAtLogin }, set: { newValue in
                    openAtLogin = LoginItem.setEnabled(newValue)
                }))
            }
            RowDivider()
            SettingsRow(title: String(localized: "Show the icon in the menu bar"),
                        hint: String(localized: "Quick access to recent games and installations"), soon: true) {
                LauncherSwitch(isOn: .constant(false))
            }
        }

        SettingsGroup(title: String(localized: "Notifications")) {
            SettingsRow(title: String(localized: "When an installation finishes"),
                        hint: String(localized: "Installations started with Sunlight on the PC, while Moonshine is open")) {
                LauncherSwitch(isOn: Binding(get: { notifyInstallFinished }, set: { newValue in
                    notifyInstallFinished = newValue
                    if newValue {
                        LauncherNotifications.requestAuthorization()
                    }
                }))
            }
            RowDivider()
            SettingsRow(title: String(localized: "When a game starts on the host"),
                        hint: String(localized: "Games started on the PC itself, as Sunlight reports them")) {
                LauncherSwitch(isOn: Binding(get: { notifyGameStarted }, set: { newValue in
                    notifyGameStarted = newValue
                    if newValue {
                        LauncherNotifications.requestAuthorization()
                    }
                }))
            }
        }

        SettingsGroup(title: String(localized: "Language")) {
            SettingsRow(title: String(localized: "Interface language"),
                        hint: language != initialLanguage ? String(localized: "Applies the next time the app opens") : nil) {
                MenuPicker(options: AppLanguage.options, selection: Binding(get: { language }, set: { newValue in
                    language = newValue
                    AppLanguage.set(newValue)
                }))
            }
        }
    }
}

private struct MachineSettings: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var companion: SunlightCompanion
    @AppStorage(LauncherPreferences.defaultHostKey) private var defaultHost = ""

    var body: some View {
        SettingsGroup(title: String(localized: "Saved Machines")) {
            ForEach(model.hosts) { host in
                SettingsRow(title: host.name, hint: host.detailText) {
                    HStack(spacing: 8) {
                        if defaultHost == host.id {
                            Text("Default")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Color(hex: 0x99F6E4))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(LauncherPalette.accent.opacity(0.18)))
                        } else {
                            SmallButton(title: String(localized: "Make Default"), height: 30) {
                                defaultHost = host.id
                            }
                        }
                        Menu {
                            Button(String(localized: "Show Its Games")) {
                                model.settingsOpen = false
                                model.onSelectHost?(host.host)
                            }
                            Button(String(localized: "Rename… (Coming Soon)")) {}
                                .disabled(true)
                            Divider()
                            Button(String(localized: "Remove…")) {
                                model.onRemoveHost?(host.host)
                            }
                        } label: {
                            Text("Edit")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22)))
                    }
                }
                RowDivider()
            }
            SettingsRow(title: String(localized: "Add a machine"),
                        hint: String(localized: "Machines on the local network are found automatically; add others by address")) {
                SmallButton(title: String(localized: "Add…")) {
                    model.onAddHost?()
                }
            }
        }

        if model.hostID != nil {
            SunlightSettings(model: model, companion: companion)
        }

        SettingsGroup(title: String(localized: "Connection")) {
            SettingsRow(title: String(localized: "Wake the machine automatically"),
                        hint: String(localized: "Sends a Wake-on-LAN packet when you play on a sleeping machine"), soon: true) {
                LauncherSwitch(isOn: .constant(true))
            }
            RowDivider()
            SettingsRow(title: String(localized: "Longest wait for waking up"), soon: true) {
                MenuPicker(options: [("30", "30 s")], selection: .constant("30"))
            }
        }
    }
}

/// The current host's Sunlight companion: pairing and address.
private struct SunlightSettings: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var companion: SunlightCompanion
    @SwiftUI.State private var address = ""
    @SwiftUI.State private var invalidAddress = false

    var body: some View {
        SettingsGroup(title: String(localized: "Sunlight on \(model.hostLabel)")) {
            SettingsRow(title: String(localized: "Companion"), hint: statusHint) {
                HStack(spacing: 8) {
                    if companion.isPaired {
                        if case .unreachable = companion.status {
                            SmallButton(title: String(localized: "Try Again"), height: 30) {
                                companion.connect()
                            }
                        }
                        SmallButton(title: String(localized: "Forget"), height: 30) {
                            companion.forget()
                        }
                        .help(companion.usesSunshinePairing
                              ? Text("Stop using Sunlight on this Mac. Unpairing is done in Sunshine.")
                              : Text("Forget the pairing on this Mac and on the PC"))
                    } else {
                        if companion.canUseSunshinePairing {
                            SmallButton(title: String(localized: "Use Sunshine Pairing"), height: 30) {
                                companion.useSunshinePairing()
                            }
                            .help(Text("Connect with the pairing this Mac already has with Sunshine, without a PIN"))
                            .disabled(companion.status != .found)
                        }
                        SmallButton(title: String(localized: "Pair…"), height: 30) {
                            model.settingsOpen = false
                            model.openPairing()
                        }
                        .disabled(companion.status != .found)
                    }
                }
            }
            RowDivider()
            SettingsRow(title: String(localized: "Address"),
                        hint: invalidAddress ? String(localized: "Type an address such as 192.168.1.10 or pc.local:47900")
                            : String(localized: "Found automatically on the local network; type one for a PC on another network")) {
                HStack(spacing: 8) {
                    TextField(companion.advertisement?.endpoint?.description ?? String(localized: "Automatic"), text: $address, onCommit: save)
                        .modifier(FieldBackground())
                    SmallButton(title: address.isEmpty && companion.record?.isManual == true ? String(localized: "Use Automatic") : String(localized: "Save"), height: 30, action: save)
                        .disabled(address.isEmpty && companion.record?.isManual != true)
                }
            }
        }
        .onAppear {
            address = companion.record?.isManual == true ? companion.record?.endpoint?.description ?? "" : ""
        }
    }

    private var statusHint: String {
        var text = SunlightStatusText.text(companion)
        if let name = companion.serverName, companion.isPaired {
            text = "\(name) · \(text)"
        }
        if companion.usesSunshinePairing, companion.isConnected, let version = companion.info?.version {
            text += " · " + String(localized: "version \(version)")
        }
        if case .unreachable(let reason) = companion.status, !reason.isEmpty {
            text += " (\(reason))"
        }
        if companion.status == .notFound {
            text += " · " + String(localized: "Install Sunlight on the PC to install games and see their details from this Mac")
        }
        return text
    }

    private func save() {
        invalidAddress = !companion.setManualAddress(address)
    }
}

/// What the app needs when a machine only has Sunshine: SteamGridDB's artwork. Greyed out while the current
/// machine's Sunlight serves the artwork and metadata; the key stays stored for machines without Sunlight.
private struct SunshineSettings: View {
    @ObservedObject var availability: SteamGridDBAvailability

    var body: some View {
        if let host = availability.sunlightHost {
            SunlightProvidesArtworkNotice(host: host)
        }
        ArtworkSettings()
            .disabled(availability.isHandledBySunlight)
            .opacity(availability.isHandledBySunlight ? 0.45 : 1)
    }
}

struct SunlightProvidesArtworkNotice: View {
    let host: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "sun.max.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Color(hex: 0xFACC15))
            VStack(alignment: .leading, spacing: 3) {
                Text("Sunlight already provides the artwork and metadata (SteamGridDB is handled by Sunlight).")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("\(host) has Sunlight. These settings apply to machines without it.")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.62))
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
        .padding(.bottom, 18)
    }
}

private struct ArtworkSettings: View {
    private enum KeyStatus: Equatable {
        case notSet, saved, checking, valid, refused
        case unreachable(String)
    }

    @SwiftUI.State private var key = SteamGridDBKey.current ?? ""
    @SwiftUI.State private var status: KeyStatus = SteamGridDBKey.isSet ? .saved : .notSet
    @SwiftUI.State private var cacheSize: Int64 = 0
    @AppStorage(SteamGridDBFilters.showsSensitiveKey) private var showsSensitive = false
    @AppStorage(SteamGridDBFilters.showsHumorKey) private var showsHumor = false

    private static let apiKeyPage = URL(string: "https://www.steamgriddb.com/profile/preferences/api")!

    var body: some View {
        SettingsGroup(title: "SteamGridDB") {
            SettingsRow(title: String(localized: "API key"), hint: statusText) {
                HStack(spacing: 8) {
                    SecureField(String(localized: "Paste your key"), text: $key, onCommit: save)
                        .modifier(FieldBackground())
                    SmallButton(title: trimmedKey == (SteamGridDBKey.current ?? "") && !trimmedKey.isEmpty ? String(localized: "Test") : String(localized: "Save")) {
                        save(force: true)
                    }
                    .disabled(trimmedKey.isEmpty || status == .checking)
                }
            }
            RowDivider()
            SettingsRow(title: String(localized: "Get a key"), hint: String(localized: "Free, from your SteamGridDB profile")) {
                HStack(spacing: 8) {
                    if SteamGridDBKey.isSet {
                        SmallButton(title: String(localized: "Remove")) {
                            key = ""
                            SteamGridDBKey.save(nil)
                            status = .notSet
                        }
                    }
                    SmallButton(title: String(localized: "Open SteamGridDB…")) {
                        NSWorkspace.shared.open(Self.apiKeyPage)
                    }
                }
            }
            RowDivider()
            SettingsRow(title: String(localized: "Cover style"), soon: true) {
                LauncherSegmented(options: [
                    SegmentOption(id: "official", title: String(localized: "Official")),
                    SegmentOption(id: "alternate", title: String(localized: "Alternate")),
                    SegmentOption(id: "minimal", title: String(localized: "Minimal")),
                ], selection: .constant("official"))
            }
            RowDivider()
            SettingsRow(title: String(localized: "Prefer animated artwork"), hint: String(localized: "Heavier to load"), soon: true) {
                LauncherSwitch(isOn: .constant(false))
            }
        }

        SettingsGroup(title: String(localized: "Filters")) {
            SettingsRow(title: String(localized: "Hide sensitive content")) {
                LauncherSwitch(isOn: Binding(get: { !showsSensitive }, set: { hide in
                    showsSensitive = !hide
                    reloadArtwork()
                }))
            }
            RowDivider()
            SettingsRow(title: String(localized: "Hide humorous artwork")) {
                LauncherSwitch(isOn: Binding(get: { !showsHumor }, set: { hide in
                    showsHumor = !hide
                    reloadArtwork()
                }))
            }
        }

        SettingsGroup(title: String(localized: "Cache")) {
            SettingsRow(title: String(localized: "SteamGridDB cache"),
                        hint: String(localized: "\(ByteCountFormatter.string(fromByteCount: cacheSize, countStyle: .file)) used")) {
                SmallButton(title: String(localized: "Clear")) {
                    reloadArtwork()
                }
                .disabled(cacheSize == 0)
            }
        }
        .onAppear(perform: refreshCacheSize)
    }

    private var trimmedKey: String {
        key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var statusText: String {
        switch status {
        case .notSet: return String(localized: "Without a key, the launcher shows the host's box art")
        case .saved: return String(localized: "Key saved")
        case .checking: return String(localized: "Checking…")
        case .valid: return String(localized: "SteamGridDB accepted this key")
        case .refused: return String(localized: "SteamGridDB refused this key")
        case .unreachable(let message): return String(localized: "Saved, but SteamGridDB couldn't be reached: \(message)")
        }
    }

    private func save() {
        save(force: false)
    }

    private func save(force: Bool) {
        let candidate = trimmedKey
        guard !candidate.isEmpty, force || candidate != SteamGridDBKey.current else {
            return
        }
        status = .checking
        Task {
            let result = await SteamGridDBService.shared.validate(key: candidate)
            await MainActor.run {
                switch result {
                case .success:
                    if candidate != SteamGridDBKey.current {
                        SteamGridDBKey.save(candidate)
                    }
                    status = .valid
                case .failure(.unauthorized):
                    status = .refused
                case .failure(let error):
                    // Keep the key when offline; artwork loads once SteamGridDB is reachable.
                    if candidate != SteamGridDBKey.current {
                        SteamGridDBKey.save(candidate)
                    }
                    status = .unreachable(error.localizedDescription)
                }
            }
        }
    }

    /// Clears the cache, so artwork is downloaded again with the current filters.
    private func reloadArtwork() {
        Task {
            await SteamGridDBService.shared.clearCache()
            await MainActor.run { refreshCacheSize() }
        }
    }

    private func refreshCacheSize() {
        cacheSize = SteamGridDBService.shared.cacheSize()
    }
}

private struct LibrarySettings: View {
    @ObservedObject var model: GameLauncherModel
    @AppStorage(LauncherPreferences.refreshMinutesKey) private var refreshMinutes = 5
    @AppStorage(LauncherPreferences.sortKey) private var sort = LauncherPreferences.Sort.recent.rawValue
    @AppStorage(LauncherPreferences.showsAvailableKey) private var showsAvailable = true
    @SwiftUI.State private var sunlightCacheSize: Int64 = 0

    var body: some View {
        SettingsGroup(title: String(localized: "Refreshing")) {
            SettingsRow(title: String(localized: "Refresh the game list")) {
                MenuPicker(options: [
                    ("1", String(localized: "Every minute")),
                    ("5", String(localized: "Every 5 minutes")),
                    ("15", String(localized: "Every 15 minutes")),
                    ("0", String(localized: "Manually")),
                ], selection: Binding(get: { String(refreshMinutes) }, set: { refreshMinutes = Int($0) ?? 5 }))
            }
        }

        SettingsGroup(title: String(localized: "Display")) {
            SettingsRow(title: String(localized: "Show games available to install"),
                        hint: String(localized: "In All, the games Sunlight can install on the PC")) {
                LauncherSwitch(isOn: Binding(get: { showsAvailable }, set: { newValue in
                    showsAvailable = newValue
                    model.resort()
                }))
            }
            RowDivider()
            SettingsRow(title: String(localized: "Sort games")) {
                LauncherSegmented(options: [
                    SegmentOption(id: LauncherPreferences.Sort.recent.rawValue, title: String(localized: "Recent")),
                    SegmentOption(id: LauncherPreferences.Sort.name.rawValue, title: String(localized: "A–Z")),
                    SegmentOption(id: LauncherPreferences.Sort.size.rawValue, title: String(localized: "Size"),
                                  available: model.companion.isConnected || sort == LauncherPreferences.Sort.size.rawValue),
                ], selection: Binding(get: { sort }, set: { newValue in
                    sort = newValue
                    model.resort()
                }))
            }
            RowDivider()
            SettingsRow(title: String(localized: "Show hidden games"),
                        hint: String(localized: "Hide a game from its menu; hidden games are shown dimmed")) {
                LauncherSwitch(isOn: Binding(get: { model.showsHiddenGames }, set: { newValue in
                    model.onShowHiddenGames?(newValue)
                }))
            }
            .comingSoon(model.hostName == nil)
        }

        SettingsGroup(title: String(localized: "Cache")) {
            SettingsRow(title: String(localized: "Sunlight artwork cache"),
                        hint: String(localized: "\(ByteCountFormatter.string(fromByteCount: sunlightCacheSize, countStyle: .file)) used")) {
                SmallButton(title: String(localized: "Clear")) {
                    Task {
                        await SunlightImageCache.shared.clear()
                        await MainActor.run {
                            sunlightCacheSize = SunlightImageCache.shared.size()
                            model.artwork.reload()
                        }
                    }
                }
                .disabled(sunlightCacheSize == 0)
            }
        }
        .onAppear {
            sunlightCacheSize = SunlightImageCache.shared.size()
        }
    }
}

private struct DownloadSettings: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var companion: SunlightCompanion
    @SwiftUI.State private var library = ""

    /// Folders Sunlight can install into, for stores that let the Mac choose.
    private var choices: [SunlightLibrary] {
        companion.libraries.filter { library in
            library.error == nil && library.provider.map { companion.provider($0)?.can("install_library") ?? false } ?? false
        }
    }

    var body: some View {
        SettingsGroup(title: String(localized: "Installation")) {
            SettingsRow(title: String(localized: "Installation folder"), hint: folderHint, soon: choices.isEmpty) {
                MenuPicker(options: [("", String(localized: "The store's default"))] + choices.map { ($0.path, $0.label?.nonEmpty ?? $0.path) },
                           selection: Binding(get: { library }, set: { newValue in
                               library = newValue
                               if let hostID = model.hostID {
                                   UserDefaults.standard.set(newValue.nonEmpty, forKey: LauncherPreferences.installLibraryKey(hostID: hostID))
                               }
                           }))
            }
            RowDivider()
            SettingsRow(title: String(localized: "Simultaneous installations"), soon: true) {
                HStack(spacing: 0) {
                    Text(verbatim: "−").frame(width: 36)
                    Text(verbatim: "1").fontWeight(.semibold).frame(width: 28)
                    Text(verbatim: "+").frame(width: 36)
                }
                .font(.system(size: 16))
                .frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.22)))
            }
            RowDivider()
            SettingsRow(title: String(localized: "Download speed limit"), hint: String(localized: "0 = unlimited"), soon: true) {
                HStack(spacing: 12) {
                    Slider(value: .constant(0), in: 0...100)
                        .frame(width: 200)
                    Text("Unlimited")
                        .font(.system(size: 13))
                        .frame(width: 72, alignment: .trailing)
                }
            }
        }
        .onAppear {
            library = model.hostID.flatMap { LauncherPreferences.installLibrary(hostID: $0) } ?? ""
        }

        SettingsGroup(title: String(localized: "Updates")) {
            SettingsRow(title: String(localized: "Update games automatically"), hint: String(localized: "When no game is running"), soon: true) {
                LauncherSwitch(isOn: .constant(true))
            }
        }

        if !companion.libraries.isEmpty {
            SettingsGroup(title: String(localized: "Libraries on \(model.hostLabel)")) {
                ForEach(Array(companion.libraries.enumerated()), id: \.offset) { index, library in
                    if index > 0 {
                        RowDivider()
                    }
                    SettingsRow(title: library.label?.nonEmpty ?? library.path, hint: libraryHint(library)) {
                        if let total = library.totalBytes, total > 0 {
                            ProgressBar(fraction: Double(total - (library.freeBytes ?? 0)) / Double(total))
                                .frame(width: 140)
                        }
                    }
                }
            }
        }
    }

    private var folderHint: String {
        if !companion.isConnected {
            return String(localized: "Needs Sunlight on the PC")
        }
        if choices.isEmpty {
            return String(localized: "The PC's stores don't let Sunlight choose the folder yet")
        }
        return String(localized: "For games installed from this Mac")
    }

    private func libraryHint(_ library: SunlightLibrary) -> String {
        var parts: [String] = []
        if library.label?.nonEmpty != nil {
            parts.append(library.path)
        }
        if let provider = library.provider {
            parts.append(companion.provider(provider)?.name?.nonEmpty ?? provider.capitalized)
        }
        if let games = library.games {
            parts.append(games == 1 ? String(localized: "1 game") : String(localized: "\(games) games"))
        }
        if let used = library.usedBytes, used > 0 {
            parts.append(String(localized: "\(SunlightFormat.bytes(used)) used by games"))
        }
        if let free = library.freeBytes, let total = library.totalBytes, total > 0 {
            parts.append(String(localized: "\(SunlightFormat.bytes(free)) free of \(SunlightFormat.bytes(total))"))
        }
        if let error = library.error {
            parts.append(error)
        }
        return parts.joined(separator: " · ")
    }
}

private struct LaunchSettings: View {
    @ObservedObject var model: GameLauncherModel
    @ObservedObject var companion: SunlightCompanion
    @AppStorage(LauncherPreferences.quitRunningGameKey) private var quitRunningGame = false
    @AppStorage(LauncherPreferences.launchTimeoutKey) private var launchTimeout = 120

    var body: some View {
        SettingsGroup(title: String(localized: "Launching")) {
            SettingsRow(title: String(localized: "Quit the running game before starting another"),
                        hint: String(localized: "Otherwise, Moonshine asks first")) {
                LauncherSwitch(isOn: $quitRunningGame)
            }
            RowDivider()
            SettingsRow(title: String(localized: "Bring the game to the front on the machine"), soon: true) {
                LauncherSwitch(isOn: .constant(true))
            }
            RowDivider()
            SettingsRow(title: String(localized: "Give up launching after"),
                        hint: companion.has("launch_options") ? String(localized: "For games started through Sunlight, when the stream doesn't open")
                            : String(localized: "Needs a newer Sunlight on the PC"),
                        soon: !companion.has("launch_options")) {
                MenuPicker(options: [
                    ("30", "30 s"),
                    ("60", "1 min"),
                    ("120", "2 min"),
                    ("300", "5 min"),
                    ("600", "10 min"),
                ], selection: Binding(get: { String(launchTimeout) }, set: { launchTimeout = Int($0) ?? 120 }))
            }
        }
    }
}

// MARK: - System settings

/// Opening the app at login, with ServiceManagement on macOS 13 and later.
enum LoginItem {
    static var isSupported: Bool {
        if #available(macOS 13.0, *) {
            return true
        }
        return false
    }

    static var isEnabled: Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return false
    }

    /// Returns whether it's enabled afterwards.
    static func setEnabled(_ enabled: Bool) -> Bool {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                NSLog("Couldn't change the login item: \(error.localizedDescription)")
            }
        }
        return isEnabled
    }
}

/// The interface language, through the app's AppleLanguages default.
enum AppLanguage {
    static let options: [(id: String, title: String)] = [
        ("system", String(localized: "Same as the System")),
        ("fr", "Français"),
        ("en", "English"),
    ]

    static var current: String {
        let domain = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
        guard let languages = domain?["AppleLanguages"] as? [String], let first = languages.first else {
            return "system"
        }
        return first.hasPrefix("fr") ? "fr" : (first.hasPrefix("en") ? "en" : "system")
    }

    static func set(_ id: String) {
        if id == "system" {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.set([id], forKey: "AppleLanguages")
        }
    }
}
