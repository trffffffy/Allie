import DroppyKit
//
//  ThunderstormExtension.swift
//  Droppy
//
//  Self-contained definition for Thunderstorm extension
//

import SwiftUI

struct ThunderstormExtension: ExtensionDefinition {
    static let id = "thunderstorm"
    static let title = "Vela"
    static let subtitle = String(localized: "A full Spotlight replacement")
    static let category: ExtensionGroup = .productivity
    /// The new icon's colour (the amber bolt): the page accent, header and glows.
    static let categoryColor = Color(red: 0.94, green: 0.73, blue: 0.3)

    static let description = String(localized: "A full Spotlight replacement and keyboard launcher for your Mac. One shortcut opens a single panel for your apps, files, settings, clipboard history, emoji, calculations, conversions and the web. Where Spotlight only finds things, Vela acts on them: rename and reveal files, quit or uninstall apps, eject disks, restart or sleep your Mac, and open your droplets, all without touching the mouse.")

    static let features: [(icon: String, text: String)] = [
        ("keyboard", String(localized: "Opens with ⌥Space, or any shortcut you pick")),
        ("sparkle.magnifyingglass", String(localized: "Universal search across apps, settings, and files")),
        ("folder", String(localized: "Rename, duplicate, and reveal files in Finder")),
        ("power", String(localized: "Quit or uninstall apps, eject disks, sleep or restart")),
        ("doc.on.clipboard", String(localized: "Clipboard history, emoji, calculator and unit conversions")),
        ("globe", String(localized: "Web search and your droplets in the same panel"))
    ]

    static var iconURL: URL? {
        BundledExtensionMedia.url(named: "thunderstorm.png")
    }

    static let iconPlaceholder = "sparkle.magnifyingglass"
    static let iconPlaceholderColor = categoryColor

    static func cleanup() {
        Task { @MainActor in
            ThunderstormWindowController.shared.stopEverything()
        }
    }
}
