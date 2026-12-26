//
//  ThunderstormExtensionSettingsLinks.swift
//  Droppy
//
//  The DroppyKit pieces of Thunderstorm's extension settings, apart from the
//  pages themselves, where importing DroppyKit would make Droppy's own
//  `settingsSectionHeader` ambiguous: the links to an installed extension's
//  page and to its commands' pages (with the extension's own icon, or its
//  custom one, as their tile), a plain button that opens one of these pages,
//  and the Store search in the Settings toolbar.
//

import AppKit
import DroppyKit
import SwiftUI

/// An installed extension's row on the Extensions page, opening its page.
struct ThunderstormInstalledExtensionLink: View {
    let installedExtension: ThunderstormInstalledExtension
    @ObservedObject private var configuration = ThunderstormExtensionConfiguration.shared

    var body: some View {
        DropletSettingsPageLink(
            installedExtension.title,
            subtitle: subtitle,
            page: ThunderstormSettingsPages.extensionPage(installedExtension.id)
        ) {
            ThunderstormExtensionTile(installedExtension: installedExtension)
        }
    }

    private var subtitle: String {
        let count = installedExtension.launchableCommands.count
        let commands = count == 1 ? String(localized: "1 command") : String(localized: "\(count) commands")
        return installedExtension.isDevelopment ? commands + " · " + String(localized: "Developer folder") : commands
    }
}

/// One command's row on its extension's page, opening the command's page.
struct ThunderstormExtensionCommandLink: View {
    let installedExtension: ThunderstormInstalledExtension
    let command: ThunderstormExtensionManifest.Command
    @ObservedObject private var configuration = ThunderstormExtensionConfiguration.shared

    var body: some View {
        DropletSettingsPageLink(
            command.title,
            subtitle: subtitle,
            page: ThunderstormExtensionPages.commandPage(installedExtension.id, command.name)
        ) {
            // The custom icon set on the extension's page shows here too,
            // as it does in the launcher.
            ThunderstormExtensionTile(installedExtension: installedExtension, iconName: command.icon)
        }
    }

    private var subtitle: String {
        if !configuration.isCommandEnabled(installedExtension, command) {
            return String(localized: "Turned off")
        }
        switch command.mode ?? "view" {
        case "menu-bar":
            return configuration.showsInMenuBar(installedExtension.id, command.name)
                ? String(localized: "In the Command Center")
                : String(localized: "Menu bar command")
        case "no-view":
            if command.intervalSeconds != nil, configuration.runsInBackground(installedExtension.id, command.name) {
                return String(localized: "Runs in the background")
            }
            return command.description ?? ""
        default:
            return command.description ?? ""
        }
    }
}

/// A plain button that opens one of the pages under "extension:". VoiceOver
/// reads it as one button: `title`, then `accessibilityValue` (a listing's
/// maker and installs).
struct ThunderstormExtensionPageOpener<Label: View>: View {
    let page: String
    let title: String
    var accessibilityValue: String? = nil
    @ViewBuilder let label: () -> Label
    @Environment(\.dropletSettingsPageOpener) private var opener

    var body: some View {
        Button {
            opener?(page: page, title: title)
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: accessibilityValue ?? ""))
        .accessibilityAddTraits(.isButton)
    }
}

/// An extension's icon at a settings tile's size: its custom tile, else the
/// command's or the extension's own icon, else a puzzle piece. The icon is
/// found and decoded off the main thread at the size it is drawn
/// (`ThunderstormExtensionCommandProvider.extensionImage`); the body never
/// reads a file.
struct ThunderstormExtensionTile: View {
    let installedExtension: ThunderstormInstalledExtension
    /// A command's own icon, drawn in place of the extension's.
    var iconName: String? = nil
    /// The edge it is drawn at: a page link's tile unless told otherwise.
    var side: CGFloat = 28
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let image = ThunderstormExtensionCommandProvider.extensionImage(
            installedExtension,
            iconName: iconName,
            side: side,
            dark: colorScheme == .dark
        ) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
        } else {
            Image(systemName: "puzzlepiece.extension.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.secondary)
                .padding(4)
        }
    }
}

/// The Store search, at the right of the Settings toolbar while the
/// Extensions page is open: Droppy's native toolbar search.
struct ThunderstormExtensionStoreToolbar: View {
    @ObservedObject var browser = ThunderstormExtensionStoreBrowser.shared

    var body: some View {
        DropletSettingsToolbarSearchField(
            text: $browser.query,
            prompt: String(localized: "Search extensions")
        )
    }
}
