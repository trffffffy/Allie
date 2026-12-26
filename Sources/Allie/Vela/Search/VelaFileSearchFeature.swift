import DroppyKit
//
//  ThunderstormFileSearchFeature.swift
//  Droppy
//
//  File search, plugged into the launcher from `ThunderstormBootstrap`:
//
//  - the Search Files screen (`ThunderstormScreens`), opened by the
//    "Search Files" command, which hotkeys, deeplinks and aliases reach
//    like any command, and by Space on the empty root search;
//  - the "Search files" fallback, which opens the screen with what was
//    typed;
//  - the file actions every file row of root search gains
//    (`ThunderstormFileActions`);
//  - recognized text in images and PDFs, resumed when it is on
//    (`ThunderstormFileTextIndex`).
//

import AppKit
import Foundation

@MainActor
enum ThunderstormFileSearchFeature {
    /// The settings-search anchor of the File search page's first row.
    static let settingsAnchor = "droplet-thunderstorm-searched-folders"

    private static var scopesObserver: NSObjectProtocol?

    static func register() {
        ThunderstormScreens.register(id: ThunderstormFileSearchScreen.screenID) {
            ThunderstormFileSearchScreen()
        }

        ThunderstormFallbacks.register(ThunderstormFallback(
            id: "files.search",
            name: { String(localized: "Search files") },
            symbolName: { "doc.text.magnifyingglass" },
            order: 20,
            isOnByDefault: true,
            detail: { String(localized: "Opens Search Files with what you typed.") },
            run: { text in
                ThunderstormWindowController.shared.push(ThunderstormFileSearchScreen(query: text))
            }
        ))

        ThunderstormFileActions.register()

        // Recognition follows the searched folders and what is left out
        // (a change to the folders posts this too).
        if scopesObserver == nil {
            scopesObserver = NotificationCenter.default.addObserver(
                forName: ThunderstormFileExclusions.didChange,
                object: nil,
                queue: .main
            ) { _ in
                withMainThreadIsolation {
                    guard ThunderstormFileSearchSettings.shared.recognizesText else { return }
                    ThunderstormFileTextIndex.settingsChanged()
                }
            }
        }
        if ThunderstormFileSearchSettings.shared.recognizesText {
            ThunderstormFileTextIndex.settingsChanged()
        }
    }

    /// Settings, Thunderstorm, File search.
    static func openSettings() {
        ThunderstormWindowController.shared.close()
        if let category = ThunderstormSettingsPages.category(forSearchAnchor: settingsAnchor) {
            AppDelegate.openVelaSettingsPage(pageID: category.id, title: category.title)
        } else {
            AppDelegate.openVelaSettingsPage(pageID: ThunderstormSettingsPages.files, title: "File search")
        }
    }
}

// MARK: - The command

/// "Search Files" in the command list: Return opens the screen in the
/// launcher; its hotkey or deeplink opens it on its own, and pressed again
/// closes it.
@MainActor
final class ThunderstormFileSearchProvider: ThunderstormPanelCommandProviding {
    static let shared = ThunderstormFileSearchProvider()
    static let searchCommandID = "filesearch:search"

    let commandPrefix = "filesearch"

    private init() {}

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        [
            ThunderstormCommandDescriptor(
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
            ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormFileSearchScreen.screenID)
        }
    }

    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        guard commandID == Self.searchCommandID else { return nil }
        return { ThunderstormWindowController.shared.push(ThunderstormFileSearchScreen()) }
    }
}
