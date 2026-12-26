import AllieKit
//
//  VelaGeneralSettingsPage.swift
//  Droppy
//
//  Settings, Vela, General: how the launcher looks, where it opens,
//  and how its keys and clicks behave. A category page of Vela's
//  droplet page (`VelaSettingsPages`), so always a native Form: a
//  `Group` of sections.
//

import SwiftUI

struct VelaGeneralSettingsPage: View {
    @AppStorage(VelaPaletteSettings.launcherSizeKey)
    private var launcherSizeRaw = VelaPaletteSettings.LauncherSize.regular.rawValue
    @AppStorage(VelaPaletteSettings.velaLookKey)
    private var velaLookRaw = VelaPaletteSettings.VelaLook.spotlight.rawValue
    @AppStorage(VelaPaletteSettings.transparencyKey)
    private var transparency = VelaPaletteSettings.defaultTransparency
    @AppStorage(VelaPaletteSettings.appearanceKey)
    private var appearanceRaw = VelaPaletteSettings.Appearance.system.rawValue
    @AppStorage(VelaPaletteSettings.openOnKey)
    private var openOnRaw = VelaPaletteSettings.OpenOn.pointerScreen.rawValue
    @AppStorage(VelaPaletteSettings.favoritesStripKey)
    private var showsFavoritesStrip = true
    @AppStorage(VelaPaletteSettings.escapeKey)
    private var escapeRaw = VelaPaletteSettings.EscapeBehavior.goBack.rawValue
    @AppStorage(VelaPaletteSettings.returnToRootKey)
    private var returnToRootDelay = 0
    @AppStorage(VelaPaletteSettings.inputSourceKey)
    private var inputSourceID = ""
    @AppStorage(VelaPaletteSettings.openWithKey)
    private var openWithRaw = VelaPaletteSettings.OpenWith.singleClick.rawValue

    @State private var inputSources: [VelaInputSourceSwitcher.Source] = []

    var body: some View {
        Group {
            appearanceSection
            windowSection
            keyboardSection
        }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        Section {
            DropletSettingsCard {
                settingsUnifiedPickerRow(
                    title: String(localized: "Vela look"),
                    subtitle: String(localized: "Choose the classic floating Spotlight layout or the top Island layout."),
                    options: VelaPaletteSettings.VelaLook.allCases,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .top,
                    isSelected: { $0.rawValue == velaLookRaw },
                    action: { velaLookRaw = $0.rawValue },
                    content: { look, _, _ in
                        SettingsPickerLabel(title: look.title, localizesTitle: false)
                    }
                )
                .settingsSearchAnchor("droplet-vela-look")

                settingsUnifiedPickerRow(
                    title: String(localized: "Launcher size"),
                    subtitle: String(localized: "How big the launcher's text and rows are."),
                    options: VelaPaletteSettings.LauncherSize.allCases,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .middle,
                    isSelected: { $0 == (VelaPaletteSettings.LauncherSize(storedValue: launcherSizeRaw) ?? .regular) },
                    action: { launcherSizeRaw = $0.rawValue },
                    content: { size, _, _ in
                        SettingsPickerLabel(title: size.title, localizesTitle: false)
                    }
                )
                .settingsSearchAnchor("droplet-vela-interface-size")

                DropletSliderRow(
                    title: String(localized: "Background clarity"),
                    localizesTitle: false,
                    value: "\(Int((Self.normalizedTransparency(transparency) * 100).rounded())) %",
                    binding: Binding(
                        get: { Self.normalizedTransparency(transparency) },
                        set: { transparency = Self.normalizedTransparency($0) }
                    ),
                    range: 0...1,
                    step: 0.05,
                    stacksSlider: true,
                    minimumLabel: String(localized: "Solid"),
                    maximumLabel: String(localized: "Clear"),
                    showsValue: false
                )
                .settingsSearchAnchor("droplet-vela-transparency")

                settingsUnifiedPickerRow(
                    title: String(localized: "Appearance"),
                    subtitle: String(localized: "Light or dark for the launcher only."),
                    options: VelaPaletteSettings.Appearance.allCases,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .bottom,
                    isSelected: { $0.rawValue == appearanceRaw },
                    action: { appearanceRaw = $0.rawValue },
                    content: { appearance, _, _ in
                        SettingsPickerLabel(title: appearance.title, localizesTitle: false)
                    }
                )
                .settingsSearchAnchor("droplet-vela-appearance")
            }
            .settingsSectionOwnsCard()
        } header: {
            settingsSectionHeader("Appearance")
        } footer: {
            settingsFooterButtonBar {
                Button(String(localized: "Reset transparency")) {
                    transparency = VelaPaletteSettings.defaultTransparency
                }
                .disabled(transparency.isFinite
                    && abs(Self.normalizedTransparency(transparency) - VelaPaletteSettings.defaultTransparency) < 0.001)
            }
        }
    }

    private static func normalizedTransparency(_ value: Double) -> Double {
        guard value.isFinite else { return VelaPaletteSettings.defaultTransparency }
        return min(max(value, 0), 1)
    }

    // MARK: - Window

    private var windowSection: some View {
        DropletSettingsSection {
            settingsSectionHeader("Window")
        } content: {
            DropletSettingsCard {
                settingsUnifiedPickerRow(
                    title: String(localized: "Open on"),
                    subtitle: String(localized: "The display the launcher opens on."),
                    options: VelaPaletteSettings.OpenOn.allCases,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .top,
                    isSelected: { $0.rawValue == openOnRaw },
                    action: { openOnRaw = $0.rawValue },
                    content: { option, _, _ in
                        SettingsPickerLabel(title: option.title, localizesTitle: false)
                    }
                )
                .settingsSearchAnchor("droplet-vela-open-on")

                DropletToggleRow(
                    title: String(localized: "Favorites in the compact bar"),
                    subtitle: String(localized: "Up to five favorites at the end of the compact bar."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $showsFavoritesStrip
                )
                .settingsSearchAnchor("droplet-vela-favorites-strip")
            }
        }
    }

    // MARK: - Keyboard and mouse

    private var keyboardSection: some View {
        DropletSettingsSection {
            settingsSectionHeader("Keyboard and mouse")
        } content: {
            DropletSettingsCard {
                settingsUnifiedPickerRow(
                    title: String(localized: "Escape key"),
                    subtitle: String(localized: "What Escape does in the launcher."),
                    options: VelaPaletteSettings.EscapeBehavior.allCases,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .top,
                    isSelected: { $0.rawValue == escapeRaw },
                    action: { escapeRaw = $0.rawValue },
                    content: { option, _, _ in
                        SettingsPickerLabel(title: option.title, localizesTitle: false)
                    }
                )
                .settingsSearchAnchor("droplet-vela-escape-key")

                settingsUnifiedPickerRow(
                    title: String(localized: "Return to root search"),
                    subtitle: String(localized: "How long the launcher keeps its place after closing."),
                    options: VelaPaletteSettings.returnToRootChoices,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .middle,
                    isSelected: { $0 == returnToRootDelay },
                    action: { returnToRootDelay = $0 },
                    content: { seconds, _, _ in
                        SettingsPickerLabel(title: VelaPaletteSettings.returnToRootTitle(seconds), localizesTitle: false)
                    }
                )
                .settingsSearchAnchor("droplet-vela-return-to-root")

                settingsUnifiedPickerRow(
                    title: String(localized: "Keyboard while searching"),
                    subtitle: String(localized: "The input source the launcher switches to."),
                    options: inputSourceOptions,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .middle,
                    isSelected: { $0 == inputSourceID },
                    action: { inputSourceID = $0 },
                    content: { id, _, _ in
                        SettingsPickerLabel(title: inputSourceTitle(id), localizesTitle: false)
                    }
                )
                .settingsSearchAnchor("droplet-vela-keyboard-while-searching")
                .onAppear {
                    inputSources = VelaInputSourceSwitcher.availableSources()
                }

                settingsUnifiedPickerRow(
                    title: String(localized: "Open with"),
                    subtitle: String(localized: "What opens a row in the list."),
                    options: VelaPaletteSettings.OpenWith.allCases,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .bottom,
                    isSelected: { $0.rawValue == openWithRaw },
                    action: { openWithRaw = $0.rawValue },
                    content: { option, _, _ in
                        SettingsPickerLabel(title: option.title, localizesTitle: false)
                    }
                )
                .settingsSearchAnchor("droplet-vela-open-with")
            }
        }
    }

    /// "None", every input source the Mac has, and a chosen one that is no
    /// longer installed (so the picker still shows what is set).
    private var inputSourceOptions: [String] {
        var options = [""] + inputSources.map(\.id)
        if !inputSourceID.isEmpty, !options.contains(inputSourceID) {
            options.append(inputSourceID)
        }
        return options
    }

    private func inputSourceTitle(_ id: String) -> String {
        if id.isEmpty { return String(localized: "None") }
        return inputSources.first { $0.id == id }?.name ?? id
    }
}
