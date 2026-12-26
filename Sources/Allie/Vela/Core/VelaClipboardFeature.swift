import DroppyKit
//
//  ThunderstormClipboardFeature.swift
//  Droppy
//
//  Clipboard in the launcher, registered once from `ThunderstormBootstrap`:
//
//  - the Clipboard screen (`ThunderstormClipboardScreen`), by id, so a hotkey
//    or a deeplink opens it on its own, and as the Tab mode after AI chat;
//  - two commands, "Clipboard History" and "Paste One by One", which
//    search finds and the Shortcuts page lists like any other command, so
//    each can have a hotkey of its own;
//  - ⌘K actions on the clipboard rows root search finds (the other of paste
//    and copy, paste as plain text, pin, show in Clipboard History, delete);
//  - "Find clips by their text", when it is on.
//
//  And the actions the screen and those rows share: Return on an entry
//  pastes it into the app the launcher came from, or copies it when
//  "Return copies clipboard items" is on, wherever the entry is listed.
//

import AppKit
import Foundation

@MainActor
enum ThunderstormClipboardFeature {
    /// The Tab mode's place: after AI chat (10).
    static let tabModeOrder = 20

    static func register() {
        ThunderstormScreens.register(id: ThunderstormClipboardScreen.screenID) {
            ThunderstormClipboardScreen()
        }
        ThunderstormTabModes.register(ThunderstormTabMode(
            id: ThunderstormClipboardScreen.screenID,
            order: tabModeOrder,
            acceptsTypedText: false,
            isEnabled: { ClipboardManager.isFeatureEnabled },
            make: { _ in ThunderstormClipboardScreen() }
        ))

        // The command's hotkey and link open the screen the way the
        // screen's own entry does: on its own, and pressed again it closes.
        let historyEntryID = ThunderstormEntryID.command(ThunderstormClipboardCommands.historyCommandID)
        ThunderstormEntryRunner.register(entryIDPrefix: historyEntryID) { entryID, run in
            guard entryID == historyEntryID else { return false }
            return ThunderstormEntryRunner.run(
                entryID: ThunderstormHotkeysFeature.screenPrefix + ThunderstormClipboardScreen.screenID,
                run
            )
        }

        ThunderstormRowActions.register(id: "clipboard.rootPrimary", placement: .primary) { result, _ in
            guard let item = ThunderstormClipboardActions.item(for: result) else { return [] }
            return ThunderstormClipboardActions.rootPrimaryItems(item: item, isFileRow: result.url?.isFileURL == true)
        }
        ThunderstormRowActions.register(id: "clipboard.rootPin", placement: .secondary) { result, _ in
            guard let item = ThunderstormClipboardActions.item(for: result) else { return [] }
            return [ThunderstormClipboardActions.pinItem(for: [item], startsSection: true)]
        }
        ThunderstormRowActions.register(id: "clipboard.rootDelete", placement: .destructive) { result, _ in
            guard let item = ThunderstormClipboardActions.item(for: result) else { return [] }
            return [ThunderstormClipboardActions.deleteItem(
                for: [item],
                // On a file row ⌃X is Move to Trash, which acts on the file.
                chord: result.url?.isFileURL == true ? nil : ThunderstormClipboardActions.deleteChord,
                startsSection: true
            )]
        }

        ThunderstormClipboardTextIndex.shared.startIfEnabled()
    }
}

// MARK: - Commands

/// "Clipboard History" and "Paste One by One", as commands search finds
/// and the Shortcuts page lists.
@MainActor
final class ThunderstormClipboardCommands: ThunderstormLibraryProvider, ThunderstormPanelCommandProviding {
    static let shared = ThunderstormClipboardCommands()

    static let historyCommandID = "clipboard:history"
    static let pasteSequentiallyCommandID = "clipboard:pasteSequentially"

    let commandPrefix = "clipboard"

    private init() {}

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        [
            ThunderstormCommandDescriptor(
                id: Self.historyCommandID,
                title: String(localized: "Clipboard History"),
                subtitle: String(localized: "Clipboard"),
                detail: String(localized: "Everything you copied, with a preview."),
                symbolName: "doc.on.clipboard",
                keywords: ["clipboard", "history", "pasteboard", "copied", "paste", "clips"],
                rankingBias: 32
            ),
            ThunderstormCommandDescriptor(
                id: Self.pasteSequentiallyCommandID,
                title: String(localized: "Paste One by One"),
                subtitle: String(localized: "Clipboard"),
                detail: String(localized: "Pastes your newest clip, then an older one with every press."),
                symbolName: "list.number",
                keywords: ["paste next", "one by one", "paste stack", "sequential paste", "clipboard", "paste queue"],
                rankingBias: 22
            ),
        ]
    }

    /// From outside the launcher (a hotkey, a droplet launcher).
    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        switch commandID {
        case Self.historyCommandID:
            return { ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormClipboardScreen.screenID) }
        case Self.pasteSequentiallyCommandID:
            return { ThunderstormClipboardSequence.shared.pasteNext() }
        default:
            return nil
        }
    }

    /// Return in the launcher: the screen slides in over the search.
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        guard commandID == Self.historyCommandID else { return nil }
        return { ThunderstormWindowController.shared.push(ThunderstormClipboardScreen()) }
    }
}

// MARK: - Actions

@MainActor
enum ThunderstormClipboardActions {
    static let deleteChord = ThunderstormKeyChord("x", [.control])
    static let clearChord = ThunderstormKeyChord("x", [.control, .shift])
    static let pinChord = ThunderstormKeyChord(".", [.command])
    static let plainTextChord = ThunderstormKeyChord(.returnKey, [.command, .shift])
    static let alternateChord = ThunderstormKeyChord(.returnKey, [.command])
    static let keepOpenChord = ThunderstormKeyChord(.returnKey, [.option])

    /// "Return copies clipboard items" (Settings, Thunderstorm, Clipboard).
    nonisolated static var returnCopies: Bool {
        ThunderstormWindowMode.returnCopiesClipboardItems
    }

    static func item(withID id: UUID) -> ClipboardItem? {
        ClipboardManager.shared.history.first { $0.id == id }
    }

    /// The clipboard entry a root search row stands for.
    static func item(for result: ThunderstormSearchResult) -> ClipboardItem? {
        guard case .clipboard(let id) = result.dropletItemKind else { return nil }
        return item(withID: id)
    }

    // MARK: Return

    /// What Return does on a clipboard entry, in a word or two. Read by a
    /// result row's verb, off the main actor too.
    nonisolated static var returnVerb: String {
        returnCopies ? String(localized: "Copy to Clipboard") : String(localized: "Paste")
    }

    /// Return on a clipboard row of root search.
    static func performReturn(onItemID id: UUID) {
        guard let item = item(withID: id) else {
            ThunderstormStatus.neutral(String(localized: "This item is no longer in your clipboard history."))
            return
        }
        if returnCopies {
            copy([item], closingLauncher: true)
        } else {
            paste([item])
        }
    }

    // MARK: Paste and copy

    /// Pastes into the app the launcher came from: the launcher steps aside,
    /// that app comes forward, then Droppy's clipboard pastes.
    static func paste(_ items: [ClipboardItem], plainText: Bool = false) {
        guard !items.isEmpty else { return }
        let action: @MainActor @Sendable () -> Void = {
            ClipboardManager.shared.paste(items: items, unformatted: plainText)
        }
        let controller = ThunderstormWindowController.shared
        if controller.isVisible {
            controller.dismissForExternalAction(action)
        } else {
            action()
        }
    }

    /// Puts the entries on the clipboard, one item each, the way Droppy's
    /// clipboard copies a selection.
    static func copy(_ items: [ClipboardItem], closingLauncher: Bool) {
        guard !items.isEmpty else { return }
        ClipboardWindowItemIO.copy(items)
        if closingLauncher {
            ThunderstormWindowController.shared.close()
        }
        ThunderstormStatus.success(
            items.count == 1
                ? String(localized: "Copied to clipboard")
                : String(localized: "thunderstorm.clipboard.copied-item-count", defaultValue: "Copied \(items.count) items")
        )
    }

    static func copyString(_ string: String, confirmation: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
        HapticFeedback.copy()
        ThunderstormStatus.success(confirmation)
    }

    // MARK: Root rows

    /// A root clipboard row's own actions, after Open: the other of paste
    /// and copy, paste as plain text, and the entry in Clipboard History.
    static func rootPrimaryItems(item: ClipboardItem, isFileRow: Bool) -> [ThunderstormMenuItem] {
        var items: [ThunderstormMenuItem] = []
        // ⌘Return on a file row is Show in Finder.
        let alternateChord: ThunderstormKeyChord? = isFileRow ? nil : Self.alternateChord
        if returnCopies {
            items.append(ThunderstormMenuItem(
                id: "clipboard.paste",
                title: String(localized: "Paste"),
                symbolName: "doc.on.clipboard",
                startsSection: true,
                chord: alternateChord
            ) {
                paste([item])
            })
        } else {
            items.append(ThunderstormMenuItem(
                id: "clipboard.copy",
                title: String(localized: "Copy to Clipboard"),
                symbolName: "doc.on.doc",
                startsSection: true,
                chord: alternateChord
            ) {
                copy([item], closingLauncher: true)
            })
        }
        if offersPlainText([item]) {
            items.append(ThunderstormMenuItem(
                id: "clipboard.pastePlain",
                title: String(localized: "Paste as Plain Text"),
                symbolName: "textformat",
                chord: plainTextChord
            ) {
                paste([item], plainText: true)
            })
        }
        items.append(ThunderstormMenuItem(
            id: "clipboard.showInHistory",
            title: String(localized: "Show in Clipboard History"),
            symbolName: "clock.arrow.circlepath"
        ) {
            ThunderstormWindowController.shared.push(ThunderstormClipboardScreen(selecting: item.id))
        })
        return items
    }

    /// Whether pasting as plain text would differ from a paste: text with
    /// formatting, or rich content an app could take as text.
    static func offersPlainText(_ items: [ClipboardItem]) -> Bool {
        items.contains { item in
            switch item.type {
            case .text: return item.rtfData != nil || item.pasteboardData?.isEmpty == false
            case .url, .object: return item.pasteboardData?.isEmpty == false
            default: return false
            }
        }
    }

    // MARK: Pin, delete, clear

    static func pinItem(for items: [ClipboardItem], startsSection: Bool = false) -> ThunderstormMenuItem {
        let unpins = !items.isEmpty && items.allSatisfy(\.isPinned)
        return ThunderstormMenuItem(
            id: "clipboard.pin",
            title: unpins ? String(localized: "Unpin") : String(localized: "Pin"),
            symbolName: unpins ? "pin.slash" : "pin",
            startsSection: startsSection,
            chord: pinChord
        ) {
            setPinned(!unpins, items)
        }
    }

    /// Pins, or unpins back into the history as its newest entry.
    static func setPinned(_ pinned: Bool, _ items: [ClipboardItem]) {
        guard !items.isEmpty else { return }
        let manager = ClipboardManager.shared
        if pinned {
            manager.setPinned(true, ids: Set(items.map(\.id)))
            ThunderstormStatus.success(String(localized: "Pinned"))
        } else {
            for item in items { manager.unpinAsNewest(item) }
            ThunderstormStatus.success(String(localized: "Unpinned"))
        }
    }

    static func deleteItem(
        for items: [ClipboardItem],
        chord: ThunderstormKeyChord? = deleteChord,
        startsSection: Bool = false,
        then done: (@MainActor () -> Void)? = nil
    ) -> ThunderstormMenuItem {
        ThunderstormMenuItem(
            id: "clipboard.delete",
            title: items.count > 1
                ? String(localized: "clipboard.selection.delete-item-count", defaultValue: "Delete \(items.count) Items")
                : String(localized: "Delete from Clipboard History"),
            symbolName: "trash",
            startsSection: startsSection,
            chord: chord,
            isDestructive: true
        ) {
            delete(items, then: done)
        }
    }

    /// Deletes entries from the history, asking first while the launcher's
    /// "warn before deleting" is on (it offers to stop asking).
    static func delete(_ items: [ClipboardItem], then done: (@MainActor () -> Void)? = nil) {
        guard !items.isEmpty else { return }
        let asks = UserDefaults.standard.preference(
            AppPreferenceKey.thunderstormClipboardDeleteWarningEnabled,
            default: PreferenceDefault.thunderstormClipboardDeleteWarningEnabled
        )
        let perform: @MainActor () -> Void = {
            ClipboardManager.shared.delete(ids: Set(items.map(\.id)))
            ThunderstormStatus.success(
                items.count == 1
                    ? String(localized: "Item deleted")
                    : String(localized: "thunderstorm.clipboard.deleted-item-count", defaultValue: "Deleted \(items.count) items")
            )
            done?()
        }
        guard asks else {
            perform()
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = items.count == 1
            ? String(localized: "Delete clipboard entry?")
            : String(localized: "thunderstorm.clipboard.delete-confirm-count", defaultValue: "Delete \(items.count) clipboard items?")
        alert.informativeText = items.count == 1
            ? ThunderstormClipboardSearch.title(for: items[0])
            : String(localized: "They are removed from your clipboard history.")
        alert.droppySymbol = "trash"
        alert.addButton(withTitle: String(localized: "Delete")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = String(localized: "Don't show this warning again")
        DroppyNativeAlert.present(alert, for: launcherWindow) { response in
            guard response == .alertFirstButtonReturn else { return }
            if alert.suppressionButton?.state == .on {
                UserDefaults.standard.set(false, forKey: AppPreferenceKey.thunderstormClipboardDeleteWarningEnabled)
            }
            perform()
        }
    }

    /// Clears the history, asking first. Pinned, favorite and tagged
    /// entries stay.
    static func confirmClearHistory() {
        let manager = ClipboardManager.shared
        let count = manager.unkeptHistoryCount
        guard count > 0 else {
            ThunderstormStatus.neutral(String(localized: "Nothing to clear"))
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Clear clipboard history?")
        alert.informativeText = String(
            localized: "thunderstorm.clipboard.clear-item-count",
            defaultValue: "Deletes \(count) items. Pinned, favorite and tagged items stay."
        )
        alert.droppySymbol = "trash"
        alert.addButton(withTitle: String(localized: "Clear History")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        DroppyNativeAlert.present(alert, for: launcherWindow) { response in
            guard response == .alertFirstButtonReturn else { return }
            ClipboardManager.shared.clearHistoryExceptKept()
            ThunderstormStatus.success(String(localized: "Clipboard history cleared"))
        }
    }

    // MARK: Entry

    /// A name of the user's own for an entry; empty brings its own back.
    static func presentRename(for item: ClipboardItem) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Rename clipboard entry")
        alert.informativeText = String(localized: "Save this entry under a custom name so it's easier to find later. Leave blank to revert to the auto-detected title.")
        alert.alertStyle = .informational
        alert.droppySymbol = "pencil"
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.last?.keyEquivalent = "\u{1b}"

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = item.customTitle ?? ThunderstormClipboardSearch.title(for: item)
        field.placeholderString = ThunderstormClipboardSearch.title(for: item)
        field.lineBreakMode = .byTruncatingTail
        alert.accessoryView = field

        DroppyNativeAlert.present(alert, for: launcherWindow) { response in
            guard response == .alertFirstButtonReturn else { return }
            let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            ClipboardManager.shared.rename(item: item, to: trimmed)
        }
    }

    // MARK: Files and links

    /// The file a file entry points at, while it is there.
    static func fileURL(of item: ClipboardItem) -> URL? {
        guard item.type == .file, let path = item.content, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// What Open opens: the file, the link, or a new email, for an entry
    /// whose kind the listing already worked out
    /// (`ThunderstormClipboardMatch.kind`). Only a link or an address is
    /// trimmed, and both are short by then.
    static func openableURL(of item: ClipboardItem, kind: ThunderstormClipboardKind?) -> URL? {
        guard !item.isConcealed else { return nil }
        if let file = fileURL(of: item) { return file }
        switch kind {
        case .link:
            let text = item.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return URL(string: text)
        case .email:
            let text = item.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.lowercased().hasPrefix("mailto:") ? URL(string: text) : URL(string: "mailto:" + text)
        default:
            return nil
        }
    }

    static func open(_ url: URL) {
        ThunderstormWindowController.shared.dismissForExternalAction {
            NSWorkspace.shared.open(url)
        }
    }

    static func reveal(_ url: URL) {
        ThunderstormWindowController.shared.dismissForExternalAction {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    /// Whether Quick Look has something to show for the entry, without
    /// making it: a text or a picture becomes a file only when Quick Look
    /// is actually asked for (`quickLookURL`).
    static func offersQuickLook(_ item: ClipboardItem) -> Bool {
        guard !item.isConcealed else { return false }
        switch item.type {
        case .text, .image:
            return true
        case .file:
            return !(item.content ?? "").isEmpty
        case .url, .color, .object:
            return false
        }
    }

    /// What Quick Look shows: the file, the picture, or the text as a file.
    /// A text or a picture without a file of its own is written to a
    /// temporary file here, so call it only when Quick Look is asked for.
    static func quickLookURL(of item: ClipboardItem) -> URL? {
        guard !item.isConcealed else { return nil }
        switch item.type {
        case .file:
            return fileURL(of: item)
        case .image:
            return item.getImageFileURL() ?? ThunderstormClipboardService.temporaryFileURLs(for: [item]).first
        case .text:
            return ThunderstormClipboardService.temporaryFileURLs(for: [item]).first
        case .url, .color, .object:
            return nil
        }
    }

    // MARK: Recognized text

    /// Whether ⇧⌘T can read text out of the entry: a picture, or a copied
    /// image or PDF file.
    static func canRecognizeText(in item: ClipboardItem) -> Bool {
        guard !item.isConcealed else { return false }
        if item.type == .image { return true }
        guard let url = fileURL(of: item) else { return false }
        let ext = url.pathExtension.lowercased()
        return ext == "pdf" || ["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp"].contains(ext)
    }

    /// The latest ⇧⌘T. A reading that finishes after a newer one started
    /// writes nothing and says nothing.
    private static var recognitionGeneration = 0

    /// Copies the text Droppy's OCR reads in the entry.
    static func copyRecognizedText(from item: ClipboardItem) {
        recognitionGeneration &+= 1
        let generation = recognitionGeneration
        if item.type == .image, let known = item.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !known.isEmpty {
            copyString(known, confirmation: String(localized: "Text copied"))
            return
        }
        ThunderstormStatus.neutral(String(localized: "Reading text…"))
        let fileURL = fileURL(of: item)
        Task { @MainActor in
            do {
                let extraction: OCRExtraction
                if item.type == .image {
                    extraction = try await ThunderstormClipboardService().performOCRResult(on: item)
                } else if let fileURL {
                    extraction = try await OCRService.shared.extractResult(from: fileURL, options: .userPreferred)
                } else {
                    return
                }
                guard generation == recognitionGeneration else { return }
                guard !extraction.plainText.isEmpty else {
                    ThunderstormStatus.neutral(String(localized: "No text found"))
                    return
                }
                OCRHistoryStore.shared.record(extraction, source: .thunderstorm, sourceName: ThunderstormClipboardSearch.title(for: item))
                copyString(extraction.plainText, confirmation: String(localized: "Text copied"))
            } catch is CancellationError {
                // Nothing to say: the request was dropped.
            } catch {
                guard generation == recognitionGeneration else { return }
                ThunderstormStatus.failure(String(localized: "Couldn't Extract Text"))
            }
        }
    }

    // MARK: Settings

    /// Droppy's own clipboard settings: how long entries are kept, the apps
    /// left out, password managers.
    static func openClipboardSettings() {
        ThunderstormWindowController.shared.close()
        AppDelegate.openVelaSettingsPage(pageID: ThunderstormSettingsPages.clipboard, title: "Clipboard")
    }

    static var launcherWindow: NSWindow? {
        ThunderstormWindowController.shared.window ?? NSApp.keyWindow
    }
}
