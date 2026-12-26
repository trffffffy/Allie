import AllieKit
//
//  VelaLibraryActions.swift
//  Droppy
//
//  What quicklinks and snippets add to the launcher, registered once from
//  `VelaBootstrap`:
//
//  - the "Search Quicklinks" and "Search Snippets" screens, by id, so a
//    hotkey or a deeplink can open them;
//  - ⌘K "Save as Quicklink" on web, link and file rows, and "Save as
//    Snippet" on clipboard and other text rows, both opening the editor
//    prefilled;
//  - ⌘K Edit, Duplicate, Copy and Delete on a quicklink's or a snippet's
//    own row.
//
//  And the actions the browse screens and those menus share.
//

import AppKit
import Foundation

@MainActor
enum VelaLibraryActions {
    static func register() {
        VelaScreens.register(id: VelaQuicklinkBrowserScreen.screenID) {
            VelaQuicklinkBrowserScreen()
        }
        VelaScreens.register(id: VelaSnippetBrowserScreen.screenID) {
            VelaSnippetBrowserScreen()
        }
        VelaRowActions.register(id: "library.saveAs", placement: .secondary) { result, model in
            Self.saveAsItems(for: result, model: model)
        }
        VelaRowActions.register(id: "library.ownRow", placement: .secondary) { result, _ in
            Self.ownRowItems(for: result)
        }
        VelaRowActions.register(id: "library.ownRowDelete", placement: .destructive) { result, _ in
            Self.ownRowDeleteItems(for: result)
        }
    }

    // MARK: Save as

    private static func saveAsItems(for result: VelaSearchResult, model: VelaSearchModel) -> [VelaMenuItem] {
        var items: [VelaMenuItem] = []
        if let prefill = quicklinkPrefill(for: result, typed: model.query) {
            items.append(VelaMenuItem(
                id: "library.saveAsQuicklink",
                title: String(localized: "Save as Quicklink…"),
                symbolName: "link.badge.plus",
                startsSection: true
            ) {
                VelaLibraryEditors.presentQuicklinkEditor(prefill)
            })
        }
        if let text = snippetText(for: result), !text.isEmpty {
            items.append(VelaMenuItem(
                id: "library.saveAsSnippet",
                title: String(localized: "Save as Snippet…"),
                symbolName: "text.badge.plus",
                startsSection: items.isEmpty
            ) {
                VelaLibraryEditors.presentSnippetEditor(
                    VelaLibraryEditors.SnippetPrefill(text: text)
                )
            })
        }
        return items
    }

    /// A quicklink for a web, link or file row. A web search keeps its
    /// search: the typed words in the address become `{argument}`.
    static func quicklinkPrefill(for result: VelaSearchResult, typed: String) -> VelaLibraryEditors.QuicklinkPrefill? {
        guard result.commandID == nil, result.kind != .app, result.kind != .settings,
              result.dropletItemKind == nil || isLinkItem(result) else { return nil }
        if let url = result.url, url.isFileURL {
            return VelaLibraryEditors.QuicklinkPrefill(
                name: url.lastPathComponent,
                link: (url.path as NSString).abbreviatingWithTildeInPath
            )
        }
        if let url = result.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            let query = typed.trimmingCharacters(in: .whitespaces)
            var link = url.absoluteString
            var name = result.title
            if result.kind == .web, !query.isEmpty,
               var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let items = components.queryItems,
               let index = items.firstIndex(where: { $0.value?.caseInsensitiveCompare(query) == .orderedSame }) {
                var templated = items
                templated[index].value = "ARGUMENTPLACEHOLDER"
                components.queryItems = templated
                if let built = components.string {
                    link = built.replacingOccurrences(of: "ARGUMENTPLACEHOLDER", with: "{argument}")
                    name = url.host.map { host in
                        let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                        return String(localized: "Search \(site)")
                    } ?? result.title
                }
            }
            return VelaLibraryEditors.QuicklinkPrefill(name: name, link: link)
        }
        if case .clipboard(let id) = result.dropletItemKind,
           let item = ClipboardManager.shared.history.first(where: { $0.id == id }),
           item.type == .url, let content = item.content {
            return VelaLibraryEditors.QuicklinkPrefill(name: URL(string: content)?.host ?? content, link: content)
        }
        return nil
    }

    private static func isLinkItem(_ result: VelaSearchResult) -> Bool {
        if case .clipboard(let id) = result.dropletItemKind {
            return ClipboardManager.shared.history.first(where: { $0.id == id })?.type == .url
        }
        return false
    }

    /// The text a clipboard, OCR or transcript row holds.
    static func snippetText(for result: VelaSearchResult) -> String? {
        switch result.dropletItemKind {
        case .clipboard(let id):
            guard let item = ClipboardManager.shared.history.first(where: { $0.id == id }),
                  item.type == .text || item.type == .url, !item.isConcealed else { return nil }
            return item.content
        case .ocr(let id):
            return OCRHistoryStore.shared.items.first(where: { $0.id == id })?.plainText
        case .voiceTranscript(let text):
            return text
        default:
            return nil
        }
    }

    // MARK: A quicklink's or snippet's own row

    private static func ownRowItems(for result: VelaSearchResult) -> [VelaMenuItem] {
        guard let commandID = result.commandID else { return [] }
        if let quicklink = VelaQuicklinkStore.shared.quicklink(forCommandID: commandID) {
            return [
                VelaMenuItem(
                    id: "library.editQuicklink",
                    title: String(localized: "Edit Quicklink…"),
                    symbolName: "pencil",
                    startsSection: true,
                    chord: VelaKeyChord("e", [.command])
                ) {
                    VelaLibraryEditors.editQuicklink(quicklink.id)
                },
                // No chord on a root row: the copy chords there belong to
                // the entry's other actions (a deeplink, a path).
                VelaMenuItem(
                    id: "library.copyLink",
                    title: String(localized: "Copy Link"),
                    symbolName: "doc.on.doc"
                ) {
                    Self.copyLink(of: quicklink)
                },
                VelaMenuItem(
                    id: "library.duplicateQuicklink",
                    title: String(localized: "Duplicate Quicklink"),
                    symbolName: "plus.square.on.square",
                    chord: VelaKeyChord("d", [.command])
                ) {
                    Self.duplicateQuicklink(quicklink.id)
                },
            ]
        }
        if let snippet = VelaSnippetStore.shared.snippet(forCommandID: commandID) {
            return [
                VelaMenuItem(
                    id: "library.editSnippet",
                    title: String(localized: "Edit Snippet…"),
                    symbolName: "pencil",
                    startsSection: true,
                    chord: VelaKeyChord("e", [.command])
                ) {
                    VelaLibraryEditors.editSnippet(snippet.id)
                },
                VelaMenuItem(
                    id: "library.copySnippet",
                    title: String(localized: "Copy to Clipboard"),
                    symbolName: "doc.on.doc"
                ) {
                    Self.copySnippet(snippet.id)
                },
                VelaMenuItem(
                    id: "library.duplicateSnippet",
                    title: String(localized: "Duplicate Snippet"),
                    symbolName: "plus.square.on.square",
                    chord: VelaKeyChord("d", [.command])
                ) {
                    Self.duplicateSnippet(snippet.id)
                },
            ]
        }
        return []
    }

    private static func ownRowDeleteItems(for result: VelaSearchResult) -> [VelaMenuItem] {
        guard let commandID = result.commandID else { return [] }
        if let quicklink = VelaQuicklinkStore.shared.quicklink(forCommandID: commandID) {
            return [VelaMenuItem(
                id: "library.deleteQuicklink",
                title: String(localized: "Delete Quicklink…"),
                symbolName: "trash",
                startsSection: true,
                chord: VelaKeyChord("x", [.control]),
                isDestructive: true
            ) {
                Self.confirmDeleteQuicklink(quicklink.id)
            }]
        }
        if let snippet = VelaSnippetStore.shared.snippet(forCommandID: commandID) {
            return [VelaMenuItem(
                id: "library.deleteSnippet",
                title: String(localized: "Delete Snippet…"),
                symbolName: "trash",
                startsSection: true,
                chord: VelaKeyChord("x", [.control]),
                isDestructive: true
            ) {
                Self.confirmDeleteSnippet(snippet.id)
            }]
        }
        return []
    }

    // MARK: Shared actions

    /// Opens a quicklink from a list in the launcher: one that takes values
    /// asks for them in the argument bar, any other closes the panel and
    /// opens.
    static func openQuicklink(_ id: UUID) {
        guard let quicklink = VelaQuicklinkStore.shared.quicklink(id: id) else { return }
        VelaUsageStore.shared.recordSelection(for: VelaSearchResult.UsageIdentifier.command(quicklink.commandID))
        if let request = VelaQuicklinkProvider.shared.argumentRequest(for: quicklink.commandID) {
            VelaWindowController.shared.presentArguments(request, standalone: false)
            return
        }
        VelaWindowController.shared.dismissForExternalAction {
            VelaQuicklinkOpener.open(quicklink, arguments: [:])
        }
    }

    /// Pastes a snippet from a list in the launcher, asking for its values
    /// first when it has any.
    static func pasteSnippet(_ id: UUID) {
        guard let snippet = VelaSnippetStore.shared.snippet(id: id) else { return }
        VelaUsageStore.shared.recordSelection(for: VelaSearchResult.UsageIdentifier.command(snippet.commandID))
        if let request = VelaSnippetProvider.shared.argumentRequest(for: snippet.commandID) {
            VelaWindowController.shared.presentArguments(request, standalone: false)
            return
        }
        VelaWindowController.shared.dismissForExternalAction {
            VelaSnippetStore.insert(snippet)
        }
    }

    static func copySnippet(_ id: UUID) {
        guard let snippet = VelaSnippetStore.shared.snippet(id: id) else { return }
        let store = VelaSnippetStore.shared
        let arguments = store.arguments(of: snippet)
        if arguments.contains(where: { $0.defaultValue == nil }) {
            let request = VelaArgumentRequest(
                commandID: snippet.commandID,
                title: snippet.name,
                symbolName: "doc.on.doc",
                arguments: VelaPlaceholders.argumentFields(arguments),
                actionTitle: String(localized: "Copy")
            ) { values in
                VelaSnippetStore.copy(snippet, arguments: VelaPlaceholders.argumentValues(from: values, for: arguments))
            }
            VelaWindowController.shared.presentArguments(request, standalone: false)
            return
        }
        VelaSnippetStore.copy(snippet)
        VelaStatus.success(String(localized: "Copied to clipboard"))
    }

    static func copyLink(of quicklink: VelaQuicklink) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(quicklink.link, forType: .string)
        HapticFeedback.copy()
        VelaStatus.success(String(localized: "Link copied"))
    }

    static func duplicateQuicklink(_ id: UUID) {
        guard VelaQuicklinkStore.shared.duplicate(id) != nil else { return }
        VelaStatus.success(String(localized: "Quicklink duplicated"))
    }

    static func duplicateSnippet(_ id: UUID) {
        guard VelaSnippetStore.shared.duplicate(id) != nil else { return }
        VelaStatus.success(String(localized: "Snippet duplicated"))
    }

    /// Asks in a glass dialog, then deletes. `window` is the one to centre
    /// on (the launcher, or Settings).
    static func confirmDeleteQuicklink(_ id: UUID, in window: NSWindow? = NSApp.keyWindow, then done: (@MainActor () -> Void)? = nil) {
        guard let quicklink = VelaQuicklinkStore.shared.quicklink(id: id) else { return }
        confirmDelete(name: quicklink.name, in: window) {
            VelaQuicklinkStore.shared.delete(id)
            VelaStatus.success(String(localized: "Quicklink deleted"))
            done?()
        }
    }

    static func confirmDeleteSnippet(_ id: UUID, in window: NSWindow? = NSApp.keyWindow, then done: (@MainActor () -> Void)? = nil) {
        guard let snippet = VelaSnippetStore.shared.snippet(id: id) else { return }
        confirmDelete(name: snippet.name, in: window) {
            guard VelaSnippetStore.shared.delete(id) else { return }
            VelaStatus.success(String(localized: "Snippet deleted"))
            done?()
        }
    }

    private static func confirmDelete(name: String, in window: NSWindow?, delete: @escaping @MainActor () -> Void) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Delete “\(name)”?")
        alert.informativeText = String(localized: "Its hotkey, alias and favorite go with it.")
        alert.droppySymbol = "trash"
        alert.addButton(withTitle: String(localized: "Delete")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        DroppyNativeAlert.present(alert, for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            delete()
        }
    }

    /// Shows a file in Finder and closes the launcher.
    static func reveal(_ url: URL) {
        VelaWindowController.shared.dismissForExternalAction {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
