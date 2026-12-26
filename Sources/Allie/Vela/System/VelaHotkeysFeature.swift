import AllieKit
//
//  VelaHotkeysFeature.swift
//  Droppy
//
//  Hotkeys, triggers and deeplinks, as the launcher shows them: ⌘K "Set
//  Hotkey…" and "Copy Deeplink" on every row that is an entry (apps
//  included), the registered screens a hotkey or a link can open, and the
//  entry's hotkey worn on its row (`VelaLauncherRow`). Registered
//  once from `VelaBootstrap`.
//
//  How it fits together, for features that add entry kinds:
//  - Run any entry by id: `VelaEntryRunner.run(entryID:_:)`, with a
//    `VelaEntryRun` (origin, standalone, arguments, fallback text).
//  - An entry kind the resolver does not know: `VelaEntryRunner
//    .register(entryIDPrefix:_:)`.
//  - List it on the Shortcuts page: commands are listed already; anything
//    else `VelaHotkeyCatalog.registerSource`, and a command family
//    that wants its own group `registerCommandGroup`.
//  - Its link: `VelaDeeplinks.link(forEntryID:)`.
//

import AppKit
import Foundation

@MainActor
enum VelaHotkeysFeature {
    /// The prefix of a registered screen's entry id ("screen:clipboard").
    static let screenPrefix = "screen:"

    static func register() {
        VelaRowActions.register(id: "hotkeys.entry", placement: .entry) { result, _ in
            guard let entryID = result.entryID else { return [] }
            let title = result.title
            let hasHotkey = VelaEntryStore.shared.hotkey(for: entryID) != nil
            return [
                VelaMenuItem(
                    id: "setHotkey",
                    title: hasHotkey
                        ? String(localized: "Change Hotkey…")
                        : String(localized: "Set Hotkey…"),
                    symbolName: "command"
                ) {
                    // Every hotkey is recorded on the Shortcuts page: Settings
                    // opens on this entry's row, and the launcher steps aside.
                    VelaHotkeyNavigation.open(entryID: entryID, title: title)
                    VelaWindowController.shared.close()
                },
                VelaMenuItem(
                    id: "copyDeeplink",
                    title: String(localized: "Copy Deeplink"),
                    symbolName: "link"
                ) {
                    VelaDeeplinks.copyLink(forEntryID: entryID)
                },
            ]
        }

        // A registered screen (`VelaScreens`) opens on its own, the
        // way its hotkey or link asks, and its hotkey pressed again closes it.
        VelaEntryRunner.register(entryIDPrefix: screenPrefix) { entryID, run in
            let screenID = String(entryID.dropFirst(screenPrefix.count))
            guard VelaScreens.isRegistered(screenID) else { return false }
            let controller = VelaWindowController.shared
            controller.toggleStandaloneScreen(id: screenID)
            guard controller.isVisible, !controller.isClosing else { return true }
            if !run.standalone {
                controller.palette.clearStandalone()
            }
            if let text = run.fallbackText, !text.isEmpty,
               let screen = controller.palette.topScreen, screen.usesSearchField {
                screen.query = text
            }
            return true
        }
    }
}
