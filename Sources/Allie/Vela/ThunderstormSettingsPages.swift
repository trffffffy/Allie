//
//  ThunderstormSettingsPages.swift
//  Vela's settings categories and pages inside Allie's Settings navigation.
//

import SwiftUI

struct VelaSettingsCategory: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
}

@MainActor
enum ThunderstormSettingsPages {
    static let categories: [VelaSettingsCategory] = [
        // First: the one people come looking for.
        // Alpha: early, and in testing (Jordy, 2026-09-27).
        VelaSettingsCategory(id: extensions, title: "Extensions",
                 subtitle: "Install extensions from the store, or import yours from Raycast.",
                 icon: "SettingsTabIconThunderstormExtensions"),
        VelaSettingsCategory(id: "results", title: "Search results",
                 subtitle: "What a search shows, and which droplets feed it.",
                 icon: "SettingsTabIconThunderstormResults"),
        VelaSettingsCategory(id: "systemPages", title: "System Settings pages",
                 subtitle: "Which pages of System Settings a search can open.",
                 icon: "SettingsTabIconThunderstormSystemPages"),
        VelaSettingsCategory(id: "aliases", title: "Aliases and hidden items",
                 subtitle: "Other names to find things by, and what search leaves out.",
                 icon: "SettingsTabIconThunderstormAliases"),
        VelaSettingsCategory(id: fallbacks, title: "Fallbacks and web",
                 subtitle: "What a search ends with, and how web results open.",
                 icon: "SettingsTabIconThunderstormResults"),
        VelaSettingsCategory(id: files, title: "File search",
                 subtitle: "Where files are searched, and what is read or left out.",
                 icon: "SettingsTabIconThunderstormResults"),
        VelaSettingsCategory(id: "quicklinks", title: "Quicklinks",
                 subtitle: "Websites, searches and folders you open by name.",
                 icon: "SettingsTabIconThunderstormQuicklinks"),
        VelaSettingsCategory(id: "snippets", title: "Snippets",
                 subtitle: "Text you paste from Vela or expand as you type.",
                 icon: "SettingsTabIconThunderstormSnippets"),
        VelaSettingsCategory(id: "scripts", title: "Scripts and notes",
                 subtitle: "Shell commands, script commands and your notes folder.",
                 icon: "SettingsTabIconThunderstormScripts"),
        VelaSettingsCategory(id: "windows", title: "Window management",
                 subtitle: "Move windows, save layouts and keep workspaces.",
                 icon: "SettingsTabIconThunderstormWindows"),
        VelaSettingsCategory(id: navigation, title: "Window switcher and menus",
                 subtitle: "Jump to any window and search the menus of the app in front.",
                 icon: "SettingsTabIconThunderstormWindows"),
        VelaSettingsCategory(id: clipboard, title: "Clipboard",
                 subtitle: "Clipboard history in the launcher, and pasting in sequence.",
                 icon: "SettingsTabIconClipboard"),
        VelaSettingsCategory(id: ThunderstormAISettingsPage.categoryID, title: "AI",
                 subtitle: "Chat with a model on this Mac or one you add.",
                 icon: "SettingsTabIconThunderstormAI"),
        VelaSettingsCategory(id: ThunderstormQuickActionsSettingsPage.categoryID, title: "AI quick actions",
                 subtitle: "Fix, rewrite, sum up and translate the text you select.",
                 icon: "SettingsTabIconThunderstormQuickActions"),
        VelaSettingsCategory(id: meetings, title: "Meetings and camera",
                 subtitle: "Join meetings from the launcher, and a quick camera check.",
                 icon: "SettingsTabIconPermCalendars"),
        VelaSettingsCategory(id: "backup", title: "Backup",
                 subtitle: "Save your library to a file, or bring one in.",
                 icon: "SettingsTabIconThunderstormBackup"),
        VelaSettingsCategory(id: general, title: "General",
                 subtitle: "How the launcher looks, opens and answers keys.",
                 icon: "SettingsTabIconGeneral"),
    ]

    static let general = "general"

    static let extensions = "extensions"

    static let fallbacks = "fallbacks"

    static let clipboard = "clipboard"
    static let files = "files"

    static let meetings = "meetings"
    static let navigation = "navigation"

    /// Rows settings search finds on a category page, by anchor id.
    static let searchAnchorPages: [String: String] = [
        "droplet-thunderstorm-system-commands": "results",
        "droplet-thunderstorm-suggestions": "results",
        "droplet-thunderstorm-app-folders": "results",
        "droplet-thunderstorm-left-out": files,
        "droplet-thunderstorm-reset-ranking": "results",
        "droplet-thunderstorm-hidden-items": "aliases",
        "droplet-thunderstorm-interface-size": general,
        "droplet-thunderstorm-transparency": general,
        "droplet-thunderstorm-appearance": general,
        "droplet-thunderstorm-open-on": general,
        "droplet-thunderstorm-favorites-strip": general,
        "droplet-thunderstorm-escape-key": general,
        "droplet-thunderstorm-return-to-root": general,
        "droplet-thunderstorm-keyboard-while-searching": general,
        "droplet-thunderstorm-open-with": general,
        "droplet-thunderstorm-fallbacks": fallbacks,
        "droplet-thunderstorm-fallback-learning": fallbacks,
        "droplet-thunderstorm-web-return": fallbacks,
        "droplet-thunderstorm-web-answers": fallbacks,
        "droplet-thunderstorm-google-page": fallbacks,
        "droplet-thunderstorm-snippet-expansion": "snippets",
        "droplet-thunderstorm-snippet-delimiter": "snippets",
        "droplet-thunderstorm-snippets-folder": "snippets",
        "droplet-thunderstorm-shell-commands": "scripts",
        "droplet-thunderstorm-shell-setup": "scripts",
        "droplet-thunderstorm-custom-commands": "scripts",
        "droplet-thunderstorm-import-scripts": "scripts",
        "droplet-thunderstorm-inline-scripts": "scripts",
        "droplet-thunderstorm-extensions-enabled": extensions,
        "droplet-thunderstorm-extension-updates": extensions,
        "droplet-thunderstorm-extension-menu-bar": extensions,
        "droplet-thunderstorm-extension-developer": extensions,
        "droplet-thunderstorm-window-commands": "windows",
        "droplet-thunderstorm-window-repeat": "windows",
        "droplet-thunderstorm-window-gap": "windows",
        "droplet-thunderstorm-window-spaces": "windows",
        "droplet-thunderstorm-window-layouts": "windows",
        "droplet-thunderstorm-workspaces": "windows",
        "droplet-thunderstorm-return-copies": clipboard,
        "droplet-thunderstorm-clipboard-text": clipboard,
        "droplet-thunderstorm-clipboard-history": clipboard,
        "droplet-thunderstorm-searched-folders": files,
        "droplet-thunderstorm-file-contents": files,
        "droplet-thunderstorm-recognized-text": files,
        "droplet-thunderstorm-ai-enabled": ThunderstormAISettingsPage.categoryID,
        "droplet-thunderstorm-ai-models": ThunderstormAISettingsPage.categoryID,
        "droplet-thunderstorm-ai-providers": ThunderstormAISettingsPage.categoryID,
        "droplet-thunderstorm-ai-command-line": ThunderstormAISettingsPage.categoryID,
        "droplet-thunderstorm-ai-chats": ThunderstormAISettingsPage.categoryID,
        "droplet-thunderstorm-ai-instructions": ThunderstormAISettingsPage.categoryID,
        "droplet-thunderstorm-ai-web-search": ThunderstormAISettingsPage.categoryID,
        "droplet-thunderstorm-ai-mcp": ThunderstormAISettingsPage.categoryID,
        "droplet-thunderstorm-ai-quick-actions": ThunderstormQuickActionsSettingsPage.categoryID,
        "droplet-thunderstorm-ai-custom-actions": ThunderstormQuickActionsSettingsPage.categoryID,
        "droplet-thunderstorm-ai-translation": ThunderstormQuickActionsSettingsPage.categoryID,
        "droplet-thunderstorm-meetings": meetings,
        "droplet-thunderstorm-meetings-join-card": meetings,
        "droplet-thunderstorm-meetings-calendars": meetings,
        "droplet-thunderstorm-meetings-joining": meetings,
        "droplet-thunderstorm-meetings-auto-join": meetings,
        "droplet-thunderstorm-meetings-notch": meetings,
        "droplet-thunderstorm-camera-mirror": meetings,
        "droplet-thunderstorm-window-switcher": navigation,
        "droplet-thunderstorm-menu-apple": navigation,
        "droplet-thunderstorm-menu-apps": navigation,
        "droplet-thunderstorm-backup": "backup",
        "droplet-thunderstorm-raycast-import": "backup",
        "droplet-thunderstorm-backup-mirror": "backup",
    ]

    static func category(forSearchAnchor id: String) -> VelaSettingsCategory? {
        guard let pageID = searchAnchorPages[id] else { return nil }
        return categories.first { $0.id == pageID }
    }

    static func quicklinkPage(_ id: UUID) -> String { "quicklink:" + id.uuidString }
    static func snippetPage(_ id: UUID) -> String { "snippet:" + id.uuidString }
    static func extensionPage(_ id: String) -> String { "extension:" + id }

    /// The Extensions page searches the store from the toolbar.
    static func toolbar(id: String) -> AnyView? {
        id == extensions ? AnyView(ThunderstormExtensionStoreToolbar()) : nil
    }

    static func page(id: String) -> AnyView? {
        if let page = ThunderstormAISettingsPage.page(id: id) { return page }
        if let page = ThunderstormQuickActionsSettingsPage.page(id: id) { return page }
        if id.hasPrefix("extension:") {
            return AnyView(ThunderstormInstalledExtensionPage(extensionID: String(id.dropFirst("extension:".count))))
        }
        if let uuid = entryID(id, prefix: "quicklink:") {
            return AnyView(ThunderstormQuicklinkPage(id: uuid))
        }
        if let uuid = entryID(id, prefix: "snippet:") {
            return AnyView(ThunderstormSnippetPage(id: uuid))
        }
        if let uuid = entryID(id, prefix: ThunderstormShellCommandSettingsLink.pagePrefix) {
            return AnyView(ThunderstormShellCommandPage(id: uuid))
        }
        if id == ThunderstormBackupImportPage.pageID { return AnyView(ThunderstormBackupImportPage()) }
        switch id {
        case "results": return AnyView(ThunderstormSearchSourcesSettingsSection())
        case "systemPages": return AnyView(ThunderstormSystemSettingsPagesSection())
        case "aliases": return AnyView(ThunderstormAppAliasSettingsSection())
        case extensions: return AnyView(ThunderstormExtensionsSettingsPage())
        case "quicklinks": return AnyView(ThunderstormQuicklinksPage())
        case "snippets": return AnyView(ThunderstormSnippetsPage())
        case "scripts": return AnyView(ThunderstormFoldersPage())
        case "backup": return AnyView(ThunderstormBackupPage())
        case general: return AnyView(ThunderstormGeneralSettingsPage())
        case fallbacks: return AnyView(ThunderstormFallbacksSettingsPage())
        case "windows": return AnyView(ThunderstormWindowSettingsPage())
        case clipboard: return AnyView(ThunderstormClipboardSettingsPage())
        case files: return AnyView(ThunderstormFileSearchSettingsPage())
        case meetings: return AnyView(ThunderstormMeetingsSettingsPage())
        case navigation: return AnyView(ThunderstormNavigationSettingsPage())
        default: return nil
        }
    }

    private static func entryID(_ id: String, prefix: String) -> UUID? {
        guard id.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(id.dropFirst(prefix.count)))
    }
}

/// Settings links route into Allie's existing Vela settings navigation.
struct ThunderstormSettingsCategoryLinks: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(ThunderstormSettingsPages.categories) { category in
                Button {
                    AppDelegate.openVelaSettingsPage(pageID: category.id, title: category.title)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "slider.horizontal.3")
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(category.title)
                            Text(category.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
