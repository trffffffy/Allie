import DroppyKit
//
//  ThunderstormHotkeysFeature.swift
//  Droppy
//
//  Hotkeys, triggers and deeplinks, as the launcher shows them: ⌘K "Set
//  Hotkey…" and "Copy Deeplink" on every row that is an entry (apps
//  included), the registered screens a hotkey or a link can open, and the
//  entry's hotkey worn on its row (`ThunderstormLauncherRow`). Registered
//  once from `ThunderstormBootstrap`.
//
//  How it fits together, for features that add entry kinds:
//  - Run any entry by id: `ThunderstormEntryRunner.run(entryID:_:)`, with a
//    `ThunderstormEntryRun` (origin, standalone, arguments, fallback text).
//  - An entry kind the resolver does not know: `ThunderstormEntryRunner
//    .register(entryIDPrefix:_:)`.
//  - List it on the Shortcuts page: commands are listed already; anything
//    else `ThunderstormHotkeyCatalog.registerSource`, and a command family
//    that wants its own group `registerCommandGroup`.
//  - Its link: `ThunderstormDeeplinks.link(forEntryID:)`.
//

import AppKit
import Foundation

@MainActor
enum ThunderstormHotkeysFeature {
    /// The prefix of a registered screen's entry id ("screen:clipboard").
    static let screenPrefix = "screen:"

    static func register() {
        ThunderstormRowActions.register(id: "hotkeys.entry", placement: .entry) { result, _ in
            guard let entryID = result.entryID else { return [] }
            let title = result.title
            let hasHotkey = ThunderstormEntryStore.shared.hotkey(for: entryID) != nil
            return [
                ThunderstormMenuItem(
                    id: "setHotkey",
                    title: hasHotkey
                        ? String(localized: "Change Hotkey…")
                        : String(localized: "Set Hotkey…"),
                    symbolName: "command"
                ) {
                    // Every hotkey is recorded on the Shortcuts page: Settings
                    // opens on this entry's row, and the launcher steps aside.
                    ThunderstormHotkeyNavigation.open(entryID: entryID, title: title)
                    ThunderstormWindowController.shared.close()
                },
                ThunderstormMenuItem(
                    id: "copyDeeplink",
                    title: String(localized: "Copy Deeplink"),
                    symbolName: "link"
                ) {
                    ThunderstormDeeplinks.copyLink(forEntryID: entryID)
                },
            ]
        }

        // A registered screen (`ThunderstormScreens`) opens on its own, the
        // way its hotkey or link asks, and its hotkey pressed again closes it.
        ThunderstormEntryRunner.register(entryIDPrefix: screenPrefix) { entryID, run in
            let screenID = String(entryID.dropFirst(screenPrefix.count))
            guard ThunderstormScreens.isRegistered(screenID) else { return false }
            let controller = ThunderstormWindowController.shared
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
