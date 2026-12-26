import AllieKit
//
//  VelaFileSearchFeature.swift
//  Droppy
//
//  File search, plugged into the launcher from `VelaBootstrap`:
//
//  - the Search Files screen (`VelaScreens`), opened by the
//    "Search Files" command, which hotkeys, deeplinks and aliases reach
//    like any command, and by Space on the empty root search;
//  - the "Search files" fallback, which opens the screen with what was
//    typed;
//  - the file actions every file row of root search gains
//    (`VelaFileActions`);
//  - recognized text in images and PDFs, resumed when it is on
//    (`VelaFileTextIndex`).
//

import AppKit
import Foundation

@MainActor
enum VelaFileSearchFeature {
    /// The settings-search anchor of the File search page's first row.
    static let settingsAnchor = "droplet-vela-searched-folders"

    private static var scopesObserver: NSObjectProtocol?

    static func register() {
        VelaScreens.register(id: VelaFileSearchScreen.screenID) {
            VelaFileSearchScreen()
        }

        VelaFallbacks.register(VelaFallback(
            id: "files.search",
            name: { String(localized: "Search files") },
            symbolName: { "doc.text.magnifyingglass" },
            order: 20,
            isOnByDefault: true,
            detail: { String(localized: "Opens Search Files with what you typed.") },
            run: { text in
                VelaWindowController.shared.push(VelaFileSearchScreen(query: text))
            }
        ))

        VelaFileActions.register()

        // Recognition follows the searched folders and what is left out
        // (a change to the folders posts this too).
        if scopesObserver == nil {
            scopesObserver = NotificationCenter.default.addObserver(
                forName: VelaFileExclusions.didChange,
                object: nil,
                queue: .main
            ) { _ in
                withMainThreadIsolation {
                    guard VelaFileSearchSettings.shared.recognizesText else { return }
                    VelaFileTextIndex.settingsChanged()
                }
            }
        }
        if VelaFileSearchSettings.shared.recognizesText {
            VelaFileTextIndex.settingsChanged()
        }
    }

    /// Settings, Vela, File search.
    static func openSettings() {
        VelaWindowController.shared.close()
        if let category = VelaSettingsPages.category(forSearchAnchor: settingsAnchor) {
            AppDelegate.openVelaSettingsPage(pageID: category.id, title: category.title)
        } else {
            AppDelegate.openVelaSettingsPage(pageID: VelaSettingsPages.files, title: "File search")
        }
    }
}

// MARK: - The command

/// "Search Files" in the command list: Return opens the screen in the
/// launcher; its hotkey or deeplink opens it on its own, and pressed again
/// closes it.
@MainActor
final class VelaFileSearchProvider: VelaPanelCommandProviding {
    static let shared = VelaFileSearchProvider()
    static let searchCommandID = "filesearch:search"

    let commandPrefix = "filesearch"

    private init() {}

    var commandDescriptors: [VelaCommandDescriptor] {
        [
            VelaCommandDescriptor(
                id: Self.searchCommandID,
                title: String(localized: "Search Files"),
                subtitle: String(localized: "Files"),
                detail: String(localized: "Find files and folders by name, kind or tag."),
                symbolName: "doc.text.magnifyingglass",
                keywords: ["files", "find file", "file search", "documents", "folders", "recent files", "spotlight"],
                rankingBias: 30
            ),
        ]
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        guard commandID == Self.searchCommandID else { return nil }
        return {
            VelaWindowController.shared.toggleStandaloneScreen(id: VelaFileSearchScreen.screenID)
        }
    }

    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        guard commandID == Self.searchCommandID else { return nil }
        return { VelaWindowController.shared.push(VelaFileSearchScreen()) }
    }
}
