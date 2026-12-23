import DroppyKit
//
//  ThunderstormWindowsFeature.swift
//  Droppy
//
//  Window management, layouts and workspaces, registered once from
//  `ThunderstormBootstrap`: their groups on the Shortcuts page, the
//  workspace picker as a screen a hotkey or a link can open, the "Window
//  layouts" and "Workspaces" list sections, ⌘K actions on layout and
//  workspace rows, and the workspace safety net (windows go back on quit,
//  and on the next launch after a crash).
//
//  The window commands themselves join the command catalog
//  (`ThunderstormWindowCommands.descriptors()`), and layouts and workspaces
//  are library providers (`ThunderstormLibrary.providers`).
//

import AppKit
import Foundation

@MainActor
enum ThunderstormWindowsFeature {
    private static var observers: [NSObjectProtocol] = []
    /// Set once the Window management search switch has taken over from
    /// the Window Snap droplet's.
    private static let searchSwitchMigratedKey = "thunderstormWindowsSearchSwitchMigrated"

    /// Whether `commandID` is a window command, a layout or a workspace:
    /// the entries the "Window management" switch on the Search results
    /// page answers for.
    nonisolated static func ownsCommand(_ commandID: String) -> Bool {
        commandID.hasPrefix(ThunderstormWindowCommand.idPrefix)
            || commandID.hasPrefix("layout:")
            || commandID.hasPrefix("workspace:")
    }

    static func register() {
        migrateSearchSwitch()
        ThunderstormHotkeyCatalog.registerCommandGroup(
            prefix: ThunderstormWindowCommand.idPrefix,
            id: "windowManagement",
            title: String(localized: "Window management"),
            order: 22
        )
        ThunderstormHotkeyCatalog.registerCommandGroup(
            prefix: "layout:",
            id: "windowLayouts",
            title: String(localized: "Window layouts"),
            order: 23
        )
        ThunderstormHotkeyCatalog.registerCommandGroup(
            prefix: "workspace:",
            id: "workspaces",
            title: String(localized: "Workspaces"),
            order: 24
        )

        ThunderstormScreens.register(id: ThunderstormWorkspacePickerScreen.screenID) {
            ThunderstormWorkspacePickerScreen()
        }

        ThunderstormEntrySections.register(ThunderstormEntrySection(
            id: "windowLayouts",
            title: { String(localized: "Window layouts") },
            englishNames: ["Window layouts", "Layouts"],
            owner: .category(.windows),
            isOfferedInIdleList: true,
            rows: { _ in rows(withPrefix: "layout:") }
        ))
        ThunderstormEntrySections.register(ThunderstormEntrySection(
            id: "workspaces",
            title: { String(localized: "Workspaces") },
            englishNames: ["Workspaces"],
            owner: .category(.windows),
            isOfferedInIdleList: true,
            rows: { _ in rows(withPrefix: "workspace:") }
        ))

        ThunderstormRowActions.register(id: "windows.layoutRow", placement: .secondary) { result, _ in
            ThunderstormWindowLayoutProvider.rowActions(for: result)
        }
        ThunderstormRowActions.register(id: "windows.layoutDelete", placement: .destructive) { result, _ in
            ThunderstormWindowLayoutProvider.deleteActions(for: result)
        }
        ThunderstormRowActions.register(id: "windows.workspaceDelete", placement: .destructive) { result, _ in
            ThunderstormWorkspaceProvider.deleteActions(for: result)
        }

        // Window Snap's own shortcuts show on the commands' rows; a new one
        // is picked up at once.
        if observers.isEmpty {
            observers.append(NotificationCenter.default.addObserver(
                forName: .windowSnapShortcutChanged,
                object: nil,
                queue: .main
            ) { _ in
                withMainThreadIsolation {
                    ThunderstormLibrary.notifyChanged()
                }
            })
        }

        ThunderstormWorkspaces.shared.start()
    }

    /// Window commands used to answer to the Window Snap droplet's switch
    /// on the Search results page. They have their own now, which starts
    /// off for anyone who had switched that droplet's results off.
    private static func migrateSearchSwitch() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: searchSwitchMigratedKey) else { return }
        defaults.set(true, forKey: searchSwitchMigratedKey)
        let sources = ThunderstormSearchSources.shared
        if !sources.isDropletEnabled(ExtensionType.windowSnap.rawValue) {
            sources.setEnabled(false, for: .windows)
        }
    }

    private static func rows(withPrefix prefix: String) -> [ThunderstormSearchResult] {
        ThunderstormCommandCatalog.shared.descriptors(withIDPrefix: prefix)
            .filter { $0.id != ThunderstormWindowLayoutProvider.saveCommandID }
            .filter {
                $0.id != ThunderstormWorkspaceProvider.createCommandID
                    && $0.id != ThunderstormWorkspaceProvider.enterCommandID
                    && $0.id != ThunderstormWorkspaceProvider.leaveCommandID
            }
            .map { ThunderstormEntryResolver.commandRow($0) }
    }
}
