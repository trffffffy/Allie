import DroppyKit
//
//  ThunderstormExtensionsFeature.swift
//  Droppy
//
//  Extensions, registered once from `ThunderstormBootstrap` (which also runs
//  at launch, so menu bar items and background runs come back before the
//  launcher is ever opened):
//
//  - extension links (`droppy://thunderstorm/extensions/…`, and the
//    Raycast-shaped ones an extension opens) launch through
//    `ThunderstormExtensionLauncher`, with their launch type, context and
//    fallback text;
//  - ⌘K "Extension Settings…" on an extension's command;
//  - the menu bar host, the background runs, the update check and the
//    developer folders' watcher.
//

import AppKit
import Foundation

@MainActor
enum ThunderstormExtensionsFeature {
    static func register() {
        ThunderstormExtensionDeeplinkRoute.handler = { link in
            ThunderstormExtensionLauncher.handle(link)
        }

        ThunderstormRowActions.register(id: "extensions.settings", placement: .entry) { result, _ in
            guard let commandID = result.commandID,
                  let (installedExtension, _) = ThunderstormExtensionCommandProvider.shared.resolve(commandID) else { return [] }
            return [
                ThunderstormMenuItem(
                    id: "extensionSettings",
                    title: String(localized: "Extension Settings…"),
                    symbolName: "puzzlepiece.extension"
                ) {
                    ThunderstormWindowController.shared.close()
                    ThunderstormExtensionFeedback.openPreferences(for: installedExtension)
                },
            ]
        }

        ThunderstormExtensionMenuBar.shared.start()
        ThunderstormExtensionBackground.shared.start()
        ThunderstormExtensionUpdates.shared.start()
        ThunderstormExtensionDeveloper.shared.start()
        // The commands' row icons, read ahead of the first launcher open.
        ThunderstormExtensionCommandProvider.shared.warmIcons()
    }
}
