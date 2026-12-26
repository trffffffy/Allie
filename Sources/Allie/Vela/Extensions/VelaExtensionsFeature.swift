import AllieKit
//
//  VelaExtensionsFeature.swift
//  Droppy
//
//  Extensions, registered once from `VelaBootstrap` (which also runs
//  at launch, so menu bar items and background runs come back before the
//  launcher is ever opened):
//
//  - extension links (`droppy://vela/extensions/…`, and the
//    Raycast-shaped ones an extension opens) launch through
//    `VelaExtensionLauncher`, with their launch type, context and
//    fallback text;
//  - ⌘K "Extension Settings…" on an extension's command;
//  - the menu bar host, the background runs, the update check and the
//    developer folders' watcher.
//

import AppKit
import Foundation

@MainActor
enum VelaExtensionsFeature {
    static func register() {
        VelaExtensionDeeplinkRoute.handler = { link in
            VelaExtensionLauncher.handle(link)
        }

        VelaRowActions.register(id: "extensions.settings", placement: .entry) { result, _ in
            guard let commandID = result.commandID,
                  let (installedExtension, _) = VelaExtensionCommandProvider.shared.resolve(commandID) else { return [] }
            return [
                VelaMenuItem(
                    id: "extensionSettings",
                    title: String(localized: "Extension Settings…"),
                    symbolName: "puzzlepiece.extension"
                ) {
                    VelaWindowController.shared.close()
                    VelaExtensionFeedback.openPreferences(for: installedExtension)
                },
            ]
        }

        VelaExtensionMenuBar.shared.start()
        VelaExtensionBackground.shared.start()
        VelaExtensionUpdates.shared.start()
        VelaExtensionDeveloper.shared.start()
        // The commands' row icons, read ahead of the first launcher open.
        VelaExtensionCommandProvider.shared.warmIcons()
    }
}
