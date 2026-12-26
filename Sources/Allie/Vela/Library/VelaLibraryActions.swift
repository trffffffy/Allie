import DroppyKit
//
//  ThunderstormLibraryActions.swift
//  Droppy
//
//  What quicklinks and snippets add to the launcher, registered once from
//  `ThunderstormBootstrap`:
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
enum ThunderstormLibraryActions {
    static func register() {
        ThunderstormScreens.register(id: ThunderstormQuicklinkBrowserScreen.screenID) {
            ThunderstormQuicklinkBrowserScreen()
        }
        ThunderstormScreens.register(id: ThunderstormSnippetBrowserScreen.screenID) {
            ThunderstormSnippetBrowserScreen()
        }
        ThunderstormRowActions.register(id: "library.saveAs", placement: .secondary) { result, model in
            Self.saveAsItems(for: result, model: model)
        }
        ThunderstormRowActions.register(id: "library.ownRow", placement: .secondary) { result, _ in
            Self.ownRowItems(for: result)
        }
        ThunderstormRowActions.register(id: "library.ownRowDelete", placement: .destructive) { result, _ in
            Self.ownRowDeleteItems(for: result)
        }
    }

    // MARK: Save as

    private static func saveAsItems(for result: ThunderstormSearchResult, model: ThunderstormSearchModel) -> [ThunderstormMenuItem] {
        var items: [ThunderstormMenuItem] = []
        if let prefill = quicklinkPrefill(for: result, typed: model.query) {
            items.append(ThunderstormMenuItem(
                id: "library.saveAsQuicklink",
                title: String(localized: "Save as Quicklink…"),
                symbolName: "link.badge.plus",
                startsSection: true
            ) {
                ThunderstormLibraryEditors.presentQuicklinkEditor(prefill)
            })
        }
        if let text = snippetText(for: result), !text.isEmpty {
            items.append(ThunderstormMenuItem(
                id: "library.saveAsSnippet",
                title: String(localized: "Save as Snippet…"),
                symbolName: "text.badge.plus",
                startsSection: items.isEmpty
            ) {
                ThunderstormLibraryEditors.presentSnippetEditor(
                    ThunderstormLibraryEditors.SnippetPrefill(text: text)
                )
            })
        }
        return items
    }

    /// A quicklink for a web, link or file row. A web search keeps its
    /// search: the typed words in the address become `{argument}`.
    static func quicklinkPrefill(for result: ThunderstormSearchResult, typed: String) -> ThunderstormLibraryEditors.QuicklinkPrefill? {
        guard result.commandID == nil, result.kind != .app, result.kind != .settings,
              result.dropletItemKind == nil || isLinkItem(result) else { return nil }
        if let url = result.url, url.isFileURL {
            return ThunderstormLibraryEditors.QuicklinkPrefill(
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
            return ThunderstormLibraryEditors.QuicklinkPrefill(name: name, link: link)
        }
        if case .clipboard(let id) = result.dropletItemKind,
           let item = ClipboardManager.shared.history.first(where: { $0.id == id }),
           item.type == .url, let content = item.content {
            return ThunderstormLibraryEditors.QuicklinkPrefill(name: URL(string: content)?.host ?? content, link: content)
        }
        return nil
    }

    private static func isLinkItem(_ result: ThunderstormSearchResult) -> Bool {
        if case .clipboard(let id) = result.dropletItemKind {
            return ClipboardManager.shared.history.first(where: { $0.id == id })?.type == .url
        }
        return false
    }

    /// The text a clipboard, OCR or transcript row holds.
    static func snippetText(for result: ThunderstormSearchResult) -> String? {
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

    private static func ownRowItems(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        guard let commandID = result.commandID else { return [] }
        if let quicklink = ThunderstormQuicklinkStore.shared.quicklink(forCommandID: commandID) {
            return [
                ThunderstormMenuItem(
                    id: "library.editQuicklink",
                    title: String(localized: "Edit Quicklink…"),
                    symbolName: "pencil",
                    startsSection: true,
                    chord: ThunderstormKeyChord("e", [.command])
                ) {
                    ThunderstormLibraryEditors.editQuicklink(quicklink.id)
                },
                // No chord on a root row: the copy chords there belong to
                // the entry's other actions (a deeplink, a path).
                ThunderstormMenuItem(
                    id: "library.copyLink",
                    title: String(localized: "Copy Link"),
                    symbolName: "doc.on.doc"
                ) {
                    Self.copyLink(of: quicklink)
                },
                ThunderstormMenuItem(
                    id: "library.duplicateQuicklink",
                    title: String(localized: "Duplicate Quicklink"),
                    symbolName: "plus.square.on.square",
                    chord: ThunderstormKeyChord("d", [.command])
                ) {
                    Self.duplicateQuicklink(quicklink.id)
                },
            ]
        }
        if let snippet = ThunderstormSnippetStore.shared.snippet(forCommandID: commandID) {
            return [
                ThunderstormMenuItem(
                    id: "library.editSnippet",
                    title: String(localized: "Edit Snippet…"),
                    symbolName: "pencil",
                    startsSection: true,
                    chord: ThunderstormKeyChord("e", [.command])
                ) {
                    ThunderstormLibraryEditors.editSnippet(snippet.id)
                },
                ThunderstormMenuItem(
                    id: "library.copySnippet",
                    title: String(localized: "Copy to Clipboard"),
                    symbolName: "doc.on.doc"
                ) {
                    Self.copySnippet(snippet.id)
                },
                ThunderstormMenuItem(
                    id: "library.duplicateSnippet",
                    title: String(localized: "Duplicate Snippet"),
                    symbolName: "plus.square.on.square",
                    chord: ThunderstormKeyChord("d", [.command])
                ) {
                    Self.duplicateSnippet(snippet.id)
                },
            ]
        }
        return []
    }

    private static func ownRowDeleteItems(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        guard let commandID = result.commandID else { return [] }
        if let quicklink = ThunderstormQuicklinkStore.shared.quicklink(forCommandID: commandID) {
            return [ThunderstormMenuItem(
                id: "library.deleteQuicklink",
                title: String(localized: "Delete Quicklink…"),
                symbolName: "trash",
                startsSection: true,
                chord: ThunderstormKeyChord("x", [.control]),
                isDestructive: true
            ) {
                Self.confirmDeleteQuicklink(quicklink.id)
            }]
        }
        if let snippet = ThunderstormSnippetStore.shared.snippet(forCommandID: commandID) {
            return [ThunderstormMenuItem(
                id: "library.deleteSnippet",
                title: String(localized: "Delete Snippet…"),
                symbolName: "trash",
                startsSection: true,
                chord: ThunderstormKeyChord("x", [.control]),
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
        guard let quicklink = ThunderstormQuicklinkStore.shared.quicklink(id: id) else { return }
        ThunderstormUsageStore.shared.recordSelection(for: ThunderstormSearchResult.UsageIdentifier.command(quicklink.commandID))
        if let request = ThunderstormQuicklinkProvider.shared.argumentRequest(for: quicklink.commandID) {
            ThunderstormWindowController.shared.presentArguments(request, standalone: false)
            return
        }
        ThunderstormWindowController.shared.dismissForExternalAction {
            ThunderstormQuicklinkOpener.open(quicklink, arguments: [:])
        }
    }

    /// Pastes a snippet from a list in the launcher, asking for its values
    /// first when it has any.
    static func pasteSnippet(_ id: UUID) {
        guard let snippet = ThunderstormSnippetStore.shared.snippet(id: id) else { return }
        ThunderstormUsageStore.shared.recordSelection(for: ThunderstormSearchResult.UsageIdentifier.command(snippet.commandID))
        if let request = ThunderstormSnippetProvider.shared.argumentRequest(for: snippet.commandID) {
            ThunderstormWindowController.shared.presentArguments(request, standalone: false)
            return
        }
        ThunderstormWindowController.shared.dismissForExternalAction {
            ThunderstormSnippetStore.insert(snippet)
        }
    }

    static func copySnippet(_ id: UUID) {
        guard let snippet = ThunderstormSnippetStore.shared.snippet(id: id) else { return }
        let store = ThunderstormSnippetStore.shared
        let arguments = store.arguments(of: snippet)
        if arguments.contains(where: { $0.defaultValue == nil }) {
            let request = ThunderstormArgumentRequest(
                commandID: snippet.commandID,
                title: snippet.name,
                symbolName: "doc.on.doc",
                arguments: ThunderstormPlaceholders.argumentFields(arguments),
                actionTitle: String(localized: "Copy")
            ) { values in
                ThunderstormSnippetStore.copy(snippet, arguments: ThunderstormPlaceholders.argumentValues(from: values, for: arguments))
            }
            ThunderstormWindowController.shared.presentArguments(request, standalone: false)
            return
        }
        ThunderstormSnippetStore.copy(snippet)
        ThunderstormStatus.success(String(localized: "Copied to clipboard"))
    }

    static func copyLink(of quicklink: ThunderstormQuicklink) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(quicklink.link, forType: .string)
        HapticFeedback.copy()
        ThunderstormStatus.success(String(localized: "Link copied"))
    }

    static func duplicateQuicklink(_ id: UUID) {
        guard ThunderstormQuicklinkStore.shared.duplicate(id) != nil else { return }
        ThunderstormStatus.success(String(localized: "Quicklink duplicated"))
    }

    static func duplicateSnippet(_ id: UUID) {
        guard ThunderstormSnippetStore.shared.duplicate(id) != nil else { return }
        ThunderstormStatus.success(String(localized: "Snippet duplicated"))
    }

    /// Asks in a glass dialog, then deletes. `window` is the one to centre
    /// on (the launcher, or Settings).
    static func confirmDeleteQuicklink(_ id: UUID, in window: NSWindow? = NSApp.keyWindow, then done: (@MainActor () -> Void)? = nil) {
        guard let quicklink = ThunderstormQuicklinkStore.shared.quicklink(id: id) else { return }
        confirmDelete(name: quicklink.name, in: window) {
            ThunderstormQuicklinkStore.shared.delete(id)
            ThunderstormStatus.success(String(localized: "Quicklink deleted"))
            done?()
        }
    }

    static func confirmDeleteSnippet(_ id: UUID, in window: NSWindow? = NSApp.keyWindow, then done: (@MainActor () -> Void)? = nil) {
        guard let snippet = ThunderstormSnippetStore.shared.snippet(id: id) else { return }
        confirmDelete(name: snippet.name, in: window) {
            guard ThunderstormSnippetStore.shared.delete(id) else { return }
            ThunderstormStatus.success(String(localized: "Snippet deleted"))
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
        ThunderstormWindowController.shared.dismissForExternalAction {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
