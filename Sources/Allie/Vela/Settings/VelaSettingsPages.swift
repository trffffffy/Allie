//
//  VelaSettingsPages.swift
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
enum VelaSettingsPages {
    static let categories: [VelaSettingsCategory] = [
        // First: the one people come looking for.
        // Alpha: early, and in testing (Jordy, 2026-09-27).
        VelaSettingsCategory(id: extensions, title: "Extensions",
                 subtitle: "Install extensions from the store, or import yours from Raycast.",
                 icon: "SettingsTabIconVelaExtensions"),
        VelaSettingsCategory(id: "results", title: "Search results",
                 subtitle: "What a search shows, and which droplets feed it.",
                 icon: "SettingsTabIconVelaResults"),
        VelaSettingsCategory(id: "systemPages", title: "System Settings pages",
                 subtitle: "Which pages of System Settings a search can open.",
                 icon: "SettingsTabIconVelaSystemPages"),
        VelaSettingsCategory(id: "aliases", title: "Aliases and hidden items",
                 subtitle: "Other names to find things by, and what search leaves out.",
                 icon: "SettingsTabIconVelaAliases"),
        VelaSettingsCategory(id: fallbacks, title: "Fallbacks and web",
                 subtitle: "What a search ends with, and how web results open.",
                 icon: "SettingsTabIconVelaResults"),
        VelaSettingsCategory(id: files, title: "File search",
                 subtitle: "Where files are searched, and what is read or left out.",
                 icon: "SettingsTabIconVelaResults"),
        VelaSettingsCategory(id: "quicklinks", title: "Quicklinks",
                 subtitle: "Websites, searches and folders you open by name.",
                 icon: "SettingsTabIconVelaQuicklinks"),
        VelaSettingsCategory(id: "snippets", title: "Snippets",
                 subtitle: "Text you paste from Vela or expand as you type.",
                 icon: "SettingsTabIconVelaSnippets"),
        VelaSettingsCategory(id: "scripts", title: "Scripts and notes",
                 subtitle: "Shell commands, script commands and your notes folder.",
                 icon: "SettingsTabIconVelaScripts"),
        VelaSettingsCategory(id: "windows", title: "Window management",
                 subtitle: "Move windows, save layouts and keep workspaces.",
                 icon: "SettingsTabIconVelaWindows"),
        VelaSettingsCategory(id: navigation, title: "Window switcher and menus",
                 subtitle: "Jump to any window and search the menus of the app in front.",
                 icon: "SettingsTabIconVelaWindows"),
        VelaSettingsCategory(id: clipboard, title: "Clipboard",
                 subtitle: "Clipboard history in the launcher, and pasting in sequence.",
                 icon: "SettingsTabIconClipboard"),
        VelaSettingsCategory(id: VelaAISettingsPage.categoryID, title: "AI",
                 subtitle: "Chat with a model on this Mac or one you add.",
                 icon: "SettingsTabIconVelaAI"),
        VelaSettingsCategory(id: VelaQuickActionsSettingsPage.categoryID, title: "AI quick actions",
                 subtitle: "Fix, rewrite, sum up and translate the text you select.",
                 icon: "SettingsTabIconVelaQuickActions"),
        VelaSettingsCategory(id: meetings, title: "Meetings and camera",
                 subtitle: "Join meetings from the launcher, and a quick camera check.",
                 icon: "SettingsTabIconPermCalendars"),
        VelaSettingsCategory(id: "backup", title: "Backup",
                 subtitle: "Save your library to a file, or bring one in.",
                 icon: "SettingsTabIconVelaBackup"),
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
        "droplet-vela-system-commands": "results",
        "droplet-vela-suggestions": "results",
        "droplet-vela-app-folders": "results",
        "droplet-vela-left-out": files,
        "droplet-vela-reset-ranking": "results",
        "droplet-vela-hidden-items": "aliases",
        "droplet-vela-interface-size": general,
        "droplet-vela-transparency": general,
        "droplet-vela-appearance": general,
        "droplet-vela-open-on": general,
        "droplet-vela-favorites-strip": general,
        "droplet-vela-escape-key": general,
        "droplet-vela-return-to-root": general,
        "droplet-vela-keyboard-while-searching": general,
        "droplet-vela-open-with": general,
        "droplet-vela-fallbacks": fallbacks,
        "droplet-vela-fallback-learning": fallbacks,
        "droplet-vela-web-return": fallbacks,
        "droplet-vela-web-answers": fallbacks,
        "droplet-vela-google-page": fallbacks,
        "droplet-vela-snippet-expansion": "snippets",
        "droplet-vela-snippet-delimiter": "snippets",
        "droplet-vela-snippets-folder": "snippets",
        "droplet-vela-shell-commands": "scripts",
        "droplet-vela-shell-setup": "scripts",
        "droplet-vela-custom-commands": "scripts",
        "droplet-vela-import-scripts": "scripts",
        "droplet-vela-inline-scripts": "scripts",
        "droplet-vela-extensions-enabled": extensions,
        "droplet-vela-extension-updates": extensions,
        "droplet-vela-extension-menu-bar": extensions,
        "droplet-vela-extension-developer": extensions,
        "droplet-vela-window-commands": "windows",
        "droplet-vela-window-repeat": "windows",
        "droplet-vela-window-gap": "windows",
        "droplet-vela-window-spaces": "windows",
        "droplet-vela-window-layouts": "windows",
        "droplet-vela-workspaces": "windows",
        "droplet-vela-return-copies": clipboard,
        "droplet-vela-clipboard-text": clipboard,
        "droplet-vela-clipboard-history": clipboard,
        "droplet-vela-searched-folders": files,
        "droplet-vela-file-contents": files,
        "droplet-vela-recognized-text": files,
        "droplet-vela-ai-enabled": VelaAISettingsPage.categoryID,
        "droplet-vela-ai-models": VelaAISettingsPage.categoryID,
        "droplet-vela-ai-providers": VelaAISettingsPage.categoryID,
        "droplet-vela-ai-command-line": VelaAISettingsPage.categoryID,
        "droplet-vela-ai-chats": VelaAISettingsPage.categoryID,
        "droplet-vela-ai-instructions": VelaAISettingsPage.categoryID,
        "droplet-vela-ai-web-search": VelaAISettingsPage.categoryID,
        "droplet-vela-ai-mcp": VelaAISettingsPage.categoryID,
        "droplet-vela-ai-quick-actions": VelaQuickActionsSettingsPage.categoryID,
        "droplet-vela-ai-custom-actions": VelaQuickActionsSettingsPage.categoryID,
        "droplet-vela-ai-translation": VelaQuickActionsSettingsPage.categoryID,
        "droplet-vela-meetings": meetings,
        "droplet-vela-meetings-join-card": meetings,
        "droplet-vela-meetings-calendars": meetings,
        "droplet-vela-meetings-joining": meetings,
        "droplet-vela-meetings-auto-join": meetings,
        "droplet-vela-meetings-notch": meetings,
        "droplet-vela-camera-mirror": meetings,
        "droplet-vela-window-switcher": navigation,
        "droplet-vela-menu-apple": navigation,
        "droplet-vela-menu-apps": navigation,
        "droplet-vela-backup": "backup",
        "droplet-vela-raycast-import": "backup",
        "droplet-vela-backup-mirror": "backup",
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
        id == extensions ? AnyView(VelaExtensionStoreToolbar()) : nil
    }

    static func page(id: String) -> AnyView? {
        if let page = VelaAISettingsPage.page(id: id) { return page }
        if let page = VelaQuickActionsSettingsPage.page(id: id) { return page }
        if id.hasPrefix("extension:") {
            return AnyView(VelaInstalledExtensionPage(extensionID: String(id.dropFirst("extension:".count))))
        }
        if let uuid = entryID(id, prefix: "quicklink:") {
            return AnyView(VelaQuicklinkPage(id: uuid))
        }
        if let uuid = entryID(id, prefix: "snippet:") {
            return AnyView(VelaSnippetPage(id: uuid))
        }
        if let uuid = entryID(id, prefix: VelaShellCommandSettingsLink.pagePrefix) {
            return AnyView(VelaShellCommandPage(id: uuid))
        }
        if id == VelaBackupImportPage.pageID { return AnyView(VelaBackupImportPage()) }
        switch id {
        case "results": return AnyView(VelaSearchSourcesSettingsSection())
        case "systemPages": return AnyView(VelaSystemSettingsPagesSection())
        case "aliases": return AnyView(VelaAppAliasSettingsSection())
        case extensions: return AnyView(VelaExtensionsSettingsPage())
        case "quicklinks": return AnyView(VelaQuicklinksPage())
        case "snippets": return AnyView(VelaSnippetsPage())
        case "scripts": return AnyView(VelaFoldersPage())
        case "backup": return AnyView(VelaBackupPage())
        case general: return AnyView(VelaGeneralSettingsPage())
        case fallbacks: return AnyView(VelaFallbacksSettingsPage())
        case "windows": return AnyView(VelaWindowSettingsPage())
        case clipboard: return AnyView(VelaClipboardSettingsPage())
        case files: return AnyView(VelaFileSearchSettingsPage())
        case meetings: return AnyView(VelaMeetingsSettingsPage())
        case navigation: return AnyView(VelaNavigationSettingsPage())
        default: return nil
        }
    }

    private static func entryID(_ id: String, prefix: String) -> UUID? {
        guard id.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(id.dropFirst(prefix.count)))
    }
}

/// Settings links route into Allie's existing Vela settings navigation.
struct VelaSettingsCategoryLinks: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(VelaSettingsPages.categories) { category in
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
