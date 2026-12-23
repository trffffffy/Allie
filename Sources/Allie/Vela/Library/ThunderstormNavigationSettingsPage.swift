import DroppyKit
//
//  ThunderstormNavigationSettingsPage.swift
//  Droppy
//
//  Settings, Thunderstorm, Window switcher and menus: the window
//  switcher's hotkey (recorded on the Shortcuts page, like every other),
//  whether menu bar search reads the Apple menu, and the apps it leaves
//  alone. A category page of Thunderstorm's droplet page
//  (`ThunderstormSettingsPages`), so a native Form: a `Group` of sections.
//

import SwiftUI

struct ThunderstormNavigationSettingsPage: View {
    static let windowSwitcherAnchor = "droplet-thunderstorm-window-switcher"
    static let appleMenuAnchor = "droplet-thunderstorm-menu-apple"
    static let leftOutAppsAnchor = "droplet-thunderstorm-menu-apps"

    @AppStorage(ThunderstormNavigationSettings.includesAppleMenuKey)
    private var includesAppleMenu = false

    @ObservedObject private var exclusions = ThunderstormMenuSearchExclusions.shared

    var body: some View {
        Group {
            windowSwitcherSection
            menuSearchSection
            leftOutSection
        }
    }

    // MARK: - Window switcher

    private var windowSwitcherSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Window switcher")
                settingsSectionNote("Press the shortcut again for the next window, or hold it to cycle.")
            }
        } content: {
            DropletSettingsCard {
                ShortcutsSettingsLinkRow(
                    sectionID: ThunderstormHotkeyCatalog.sectionID,
                    entryID: ThunderstormHotkeyCatalog.anchorID(
                        forEntryID: ThunderstormEntryID.command(ThunderstormWindowSwitcherProvider.switcherCommandID)
                    )
                )
                .settingsSearchAnchor(Self.windowSwitcherAnchor)
            }
        }
    }

    // MARK: - Menu bar search

    private var menuSearchSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Menu bar search")
                settingsSectionNote("Finds the menu items of the app Vela opens over.")
            }
        } content: {
            DropletSettingsCard {
                DropletToggleRow(
                    title: String(localized: "Include the Apple menu"),
                    subtitle: String(localized: "Its items are the same in every app."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $includesAppleMenu
                )
                .settingsSearchAnchor(Self.appleMenuAnchor)
            }
        }
    }

    // MARK: - Apps left out

    private var leftOutSection: some View {
        Section {
            DropletSettingsCard {
                if exclusions.bundleIDs.isEmpty {
                    DropletControlRow(
                        title: String(localized: "No apps left out."),
                        localizesTitle: false
                    ) {
                        EmptyView()
                    }
                    .settingsSearchAnchor(Self.leftOutAppsAnchor)
                } else {
                    ForEach(Array(exclusions.bundleIDs.enumerated()), id: \.element) { index, bundleID in
                        appRow(bundleID)
                            .settingsSearchAnchorIfPresent(index == 0 ? Self.leftOutAppsAnchor : nil)
                    }
                }
            }
            .settingsSectionOwnsCard()
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Apps left out of menu search")
                settingsSectionNote("Vela never reads these apps' menus.")
            }
        } footer: {
            settingsFooterButtonBar {
                Button(String(localized: "Add app…")) {
                    if let bundleID = ThunderstormQuicklinkApps.chooseApp(inLauncher: false) {
                        exclusions.add(bundleID)
                    }
                }
            }
        }
        .onAppear {
            exclusions.reload()
        }
    }

    private func appRow(_ bundleID: String) -> some View {
        DropletControlRow(
            title: ThunderstormQuicklinkApps.name(for: bundleID),
            localizesTitle: false
        ) {
            Button(String(localized: "Remove")) {
                exclusions.remove(bundleID)
            }
        }
    }
}
