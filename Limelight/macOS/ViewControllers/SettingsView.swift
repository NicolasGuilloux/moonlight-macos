//
//  SettingsView.swift
//  Moonlight for macOS
//
//  Created by Michael Kenny on 15/1/2024.
//  Copyright © 2024 Moonlight Game Streaming Project. All rights reserved.
//

import SwiftUI

/// Raw values are saved; they match the panes' values in earlier versions where the pane still exists.
enum SettingsPaneType: Int, CaseIterable {
    case screens = 0
    case library = 5
    case shortcuts = 6
    case input = 2
    case app = 3
    case legacy = 4

    var title: String {
        switch self {
        case .screens:
            return String(localized: "Screens")
        case .library:
            return String(localized: "Library")
        case .shortcuts:
            return String(localized: "Shortcuts")
        case .input:
            return String(localized: "Input")
        case .app:
            return String(localized: "App")
        case .legacy:
            return String(localized: "Legacy")
        }
    }

    var symbol: String {
        switch self {
        case .screens:
            return "display"
        case .library:
            return "square.grid.2x2.fill"
        case .shortcuts:
            return "command"
        case .input:
            return "keyboard.fill"
        case .app:
            return "appclip"
        case .legacy:
            return "archivebox.fill"
        }
    }

    var color: Color {
        switch self {
        case .screens:
            return .blue
        case .library:
            return .orange
        case .shortcuts:
            return .gray
        case .input:
            return .purple
        case .app:
            return .pink
        case .legacy:
            return Color(hex: 0x65B741)
        }
    }

    /// Host panes edit the host chosen in the toolbar; the Screens, Library and Shortcuts panes apply to every host.
    var isHostPane: Bool {
        self != .screens && self != .library && self != .shortcuts
    }
}

// From: https://medium.com/@jakir/use-hex-color-in-swiftui-c19e6ab79220
extension Color {
    init(hex: Int, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 08) & 0xff) / 255,
            blue: Double((hex >> 00) & 0xff) / 255,
            opacity: opacity
        )
    }
}

/// Shared measurements, so every pane lines up the same way.
enum FormLayout {
    static let sectionSpacing: CGFloat = 24
    static let pickerWidth: CGFloat = 180
}

struct SettingsView: View {
    @StateObject var settingsModel = SettingsModel()

    @AppStorage("selected-settings-pane") private var selectedPane: SettingsPaneType = .screens

    var body: some View {
        NavigationView {
            Sidebar(selectedPane: $selectedPane)
            Detail(pane: selectedPane)
                .environmentObject(settingsModel)
        }
        .frame(minWidth: 640, minHeight: 360)
    }
}

struct Sidebar: View {
    @Binding var selectedPane: SettingsPaneType

    var body: some View {
        // This "selectionBinding" is needed to make selection work with a macOS 11 Big Sur compatible List() constructor
        let selectionBinding = Binding<SettingsPaneType?>(get: {
            selectedPane
        }, set: { newValue in
            if let newPane = newValue {
                selectedPane = newPane
            }
        })

        List(selection: selectionBinding) {
            Section(header: Text("All Hosts")) {
                ForEach(SettingsPaneType.allCases.filter { !$0.isHostPane }, id: \.self) { pane in
                    PaneCellView(pane: pane)
                        .tag(pane)
                }
            }
            Section(header: Text("Per Host")) {
                ForEach(SettingsPaneType.allCases.filter(\.isHostPane), id: \.self) { pane in
                    PaneCellView(pane: pane)
                        .tag(pane)
                }
            }
        }
        .listStyle(.sidebar)
        .frame(minWidth: 170)
    }
}

struct Detail: View {
    var pane: SettingsPaneType

    @EnvironmentObject private var settingsModel: SettingsModel

    var body: some View {
        Group {
            switch pane {
            case .screens:
                ScreensView()
            case .library:
                LibrarySettingsView()
            case .shortcuts:
                ShortcutsSettingsView()
            case .input:
                SettingPaneLoader(settingsModel) {
                    InputView()
                }
            case .app:
                SettingPaneLoader(settingsModel) {
                    AppView()
                }
            case .legacy:
                SettingPaneLoader(settingsModel) {
                    LegacyView()
                }
            }
        }
        .environmentObject(settingsModel)
        .navigationSubtitle(pane.title)
        .toolbar {
            // Each pane shows what it edits: the screen for Screens, the host for the others.
            ToolbarItem(placement: .primaryAction) {
                if pane.isHostPane {
                    HostPicker()
                } else if pane == .screens {
                    ScreenPicker()
                } else {
                    // An empty toolbar changes the title layout; keep it the same in every pane.
                    Text("Applies to All Hosts")
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 8)
                }
            }
        }
    }
}

struct HostPicker: View {
    @EnvironmentObject private var settingsModel: SettingsModel

    var body: some View {
        if let hosts = SettingsModel.hosts {
            HStack {
                Text("Host:")

                Picker("", selection: $settingsModel.selectedHost) {
                    ForEach(hosts, id: \.self) { host in
                        if let host {
                            Text(host.name)
                        }
                    }
                }
            }
            .padding(.leading, 8)
        }
    }
}

struct SettingPaneLoader<Content: View>: View {
    let settingsModel: SettingsModel
    let content: Content

    init(_ settingsModel: SettingsModel, @ViewBuilder content: () -> Content) {
        self.settingsModel = settingsModel
        self.content = content()
    }

    var body: some View {
        content
            .onAppear {
                settingsModel.loadSettings()
            }
    }
}

struct PaneCellView: View {
    let pane: SettingsPaneType

    var body: some View {
        let iconSize = CGFloat(14)
        let containerSize = iconSize + (iconSize / 3)

        HStack(spacing: 6) {
            Image(systemName: pane.symbol)
                .adaptiveForegroundColor(.white)
                .font(.callout)
                .frame(width: containerSize, height: containerSize)
                .padding(1)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .foregroundColor(pane.color)
                )

            Text(pane.title)
        }
    }
}

struct InputView: View {
    @EnvironmentObject private var settingsModel: SettingsModel

    var body: some View {
        ScrollView {
            VStack(spacing: FormLayout.sectionSpacing) {
                FormSection(title: "Controller") {
                    FormCell(title: "Multi-Controller Mode", contentWidth: FormLayout.pickerWidth, content: {
                        Picker("", selection: $settingsModel.selectedMultiControllerMode) {
                            ForEach(SettingsModel.multiControllerModes, id: \.self) { mode in
                                Text(LocalizedStringKey(mode))
                            }
                        }
                    })

                    Divider()

                    ToggleCell(title: "Rumble Controller", boolBinding: $settingsModel.rumble)
                }

                FormSection(title: "Buttons") {
                    ToggleCell(title: "Swap A/B and X/Y Buttons", boolBinding: $settingsModel.swapButtons)

                    Divider()

                    ToggleCell(title: "Emulate Guide Button", boolBinding: $settingsModel.emulateGuide)
                }

                FormSection(title: "Drivers") {
                    FormCell(title: "Controller Driver", contentWidth: FormLayout.pickerWidth, content: {
                        Picker("", selection: $settingsModel.selectedControllerDriver) {
                            ForEach(SettingsModel.controllerDrivers, id: \.self) { mode in
                                Text(mode)
                            }
                        }
                    })

                    Divider()

                    FormCell(title: "Mouse Driver", contentWidth: FormLayout.pickerWidth, content: {
                        Picker("", selection: $settingsModel.selectedMouseDriver) {
                            ForEach(SettingsModel.mouseDrivers, id: \.self) { mode in
                                Text(mode)
                            }
                        }
                    })
                }
            }
            .padding()
        }
    }
}

struct AppView: View {
    @EnvironmentObject private var settingsModel: SettingsModel

    var body: some View {
        ScrollView {
            VStack(spacing: FormLayout.sectionSpacing) {
                FormSection(title: "Behaviour") {
                    ToggleCell(title: "Automatically Fullscreen Stream Window", boolBinding: $settingsModel.autoFullscreen)
                }

                FormSection(title: "Visuals") {
                    ToggleCell(title: "Dim Non-Hovered Apps", boolBinding: $settingsModel.dimNonHoveredArtwork)

                    Divider()

                    FormCell(title: "Custom Artwork Dimensions", contentWidth: 0, content: {
                        DimensionsInputView(widthBinding: $settingsModel.appArtworkWidth, heightBinding: $settingsModel.appArtworkHeight, placeholderDimensions: SettingsClass.defaultAppArtworkDimensions)
                    })
                }
            }
            .padding()
        }
    }
}

struct LegacyView: View {
    @EnvironmentObject private var settingsModel: SettingsModel

    var body: some View {
        ScrollView {
            VStack(spacing: FormLayout.sectionSpacing) {
                FormSection(title: "GeForce Experience") {
                    ToggleCell(title: "Optimize Game Settings", boolBinding: $settingsModel.optimize)
                }
            }
            .padding()
        }
    }
}

struct ToggleCell: View {
    let title: String
    @Binding var boolBinding: Bool

    var body: some View {
        FormCell(title: title, contentWidth: 0, content: {
            Toggle("", isOn: $boolBinding)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        })
    }
}

/// A read-only value, shown in secondary color on the trailing side.
struct ValueCell: View {
    let title: String
    let value: String

    var body: some View {
        FormCell(title: title, contentWidth: 0, content: {
            Text(verbatim: value)
                .foregroundColor(.secondary)
                .availableMonospacedDigit()
                .multilineTextAlignment(.trailing)
        })
    }
}

/// Explanatory text under a row, aligned with the row titles.
struct FormCaption: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        // Titles are passed as String; look them up so they're translated.
        Text(LocalizedStringKey(text))
            .font(.caption)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DimensionsInputView: View {
    @Binding var widthBinding: CGFloat?
    @Binding var heightBinding: CGFloat?
    let placeholderDimensions: CGSize

    var body: some View {
        HStack(spacing: 4) {
            TextField(formatDimension(placeholderDimensions.width), value: $widthBinding, formatter: NumberOnlyFormatter())
                .multilineTextAlignment(.trailing)
                .frame(width: 56)

            Text("×")
                .foregroundColor(.secondary)

            TextField(formatDimension(placeholderDimensions.height), value: $heightBinding, formatter: NumberOnlyFormatter())
                .multilineTextAlignment(.trailing)
                .frame(width: 56)
        }
        .textFieldStyle(.roundedBorder)
        .fixedSize()
    }

    func formatDimension(_ dimension: CGFloat) -> String {
        return "\(Int(dimension))"
    }
}

struct FormSection<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        GroupBox(content: {
            VStack(spacing: 8) {
                content
            }
            .padding(6)
        }, label: {
            Text(LocalizedStringKey(title))
                .font(
                    .system(.body, design: .rounded)
                    .weight(.semibold)
                )
                .padding(.bottom, 6)
        })
    }
}

struct FormCell<Content: View>: View {
    let title: String
    let contentWidth: CGFloat
    let content: Content

    init(title: String, contentWidth: CGFloat, @ViewBuilder content: () -> Content) {
        self.title = title
        self.contentWidth = contentWidth
        self.content = content()
    }

    var body: some View {
        HStack {
            Text(LocalizedStringKey(title))
                .layoutPriority(1)

            Spacer(minLength: 16)

            content
                .labelsHidden()
                .if(contentWidth != 0, transform: { view in
                    // Pop-up buttons size to their content; keep their trailing edge aligned with other values.
                    view
                        .frame(width: contentWidth, alignment: .trailing)
                })
        }
        .frame(minHeight: 22)
    }
}

extension CGSize: @retroactive Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(width)
        hasher.combine(height)
    }
}

#Preview {
    if #available(macOS 13.0, *) {
        return SettingsView()
    } else {
        return Text("Not supported")
    }
}
