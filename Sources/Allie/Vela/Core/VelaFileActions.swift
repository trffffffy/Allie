import AllieKit
//
//  VelaFileActions.swift
//  Droppy
//
//  What the launcher can do with a file or a folder. Every file row in root
//  search gains Open With…, Get Info, Share…, Copy File, Paste File,
//  Move To… and Copy To… beside the actions it already had (Show in Finder,
//  Copy Path, Quick Look, Copy Name, Duplicate, Rename, Compress, Move to
//  Trash); the Search Files screen offers all of them.
//
//  Shortcuts, none of them used by another action on a file row: Open
//  With… ⌘O, Get Info ⌘I, Copy File ⌥⇧⌘C, Paste File ⇧⌘V, Move To… ⇧⌘M,
//  Copy To… ⌥⌘M. The standard ones keep theirs (Show in Finder ⌘↵, Copy
//  Path ⌥⌘C, Copy Name ⇧⌘C, Quick Look ⌘Y, Duplicate ⌘D, Move to Trash ⌃X).
//
//  Move to Trash asks nothing, like Finder's: the pill that confirms it
//  puts the file back. Copy Name and Copy Path leave the launcher open.
//

import AppKit
import Carbon.HIToolbox
import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum VelaFileActions {
    static func register() {
        VelaRowActions.register(id: "fileSearch.fileRow", placement: .primary) { result, _ in
            guard let target = target(of: result) else { return [] }
            return rowAdditions(for: target.url)
        }
    }

    private struct Target {
        let url: URL
        let isFolder: Bool
    }

    /// A file or folder row of root search; never an app (its own actions),
    /// a command or a droplet's item.
    private static func target(of result: VelaSearchResult) -> Target? {
        guard result.kind == .file || result.kind == .folder,
              result.dropletItemKind == nil, result.commandID == nil,
              let url = result.url, url.isFileURL else { return nil }
        let standardized = url.standardizedFileURL
        guard standardized.pathExtension.lowercased() != "app" else { return nil }
        return Target(url: standardized, isFolder: result.kind == .folder)
    }

    /// What root search's file rows lack.
    private static func rowAdditions(for url: URL) -> [VelaMenuItem] {
        [
            openWithItem(url, startsSection: true),
            getInfoItem(url),
            shareItem(url),
            copyFileItem(url, startsSection: true),
            pasteFileItem(url),
            moveToItem(url, afterChange: nil),
            copyToItem(url),
        ]
    }

    /// Every action of a Search Files row, Open first.
    static func screenItems(
        for hit: VelaFileHit,
        query: String,
        afterChange: @escaping @MainActor @Sendable () -> Void
    ) -> [VelaMenuItem] {
        let url = hit.url
        return [
            openItem(hit, query: query),
            VelaMenuItem(
                id: "reveal",
                title: String(localized: "Show in Finder"),
                symbolName: "folder",
                shortcut: ["⌘", "↵"]
            ) {
                VelaFileOperations.reveal(hit, query: query)
            },
            openWithItem(url, startsSection: false),
            VelaMenuItem(
                id: "quickLook",
                title: String(localized: "Quick Look"),
                symbolName: "eye",
                shortcut: ["⌘", "Y"]
            ) {
                VelaQuickLook.shared.toggle(url)
            },
            getInfoItem(url),
            shareItem(url),
            VelaMenuItem(
                id: "copyPath",
                title: String(localized: "Copy Path"),
                symbolName: "link",
                startsSection: true
            ) {
                VelaFileOperations.copyPath(url)
            },
            VelaMenuItem(
                id: "copyName",
                title: String(localized: "Copy Name"),
                symbolName: "character.cursor.ibeam"
            ) {
                VelaFileOperations.copyName(url)
            },
            copyFileItem(url, startsSection: false),
            pasteFileItem(url),
            VelaMenuItem(
                id: "action:\(VelaResultAction.addToShelf.rawValue)",
                title: VelaResultAction.addToShelf.menuTitle,
                symbolName: VelaResultAction.addToShelf.symbolName,
                startsSection: true
            ) {
                VelaFileOperations.addToShelf(url)
            },
            VelaMenuItem(
                id: "action:\(VelaResultAction.addToBasket.rawValue)",
                title: VelaResultAction.addToBasket.menuTitle,
                symbolName: VelaResultAction.addToBasket.symbolName
            ) {
                VelaFileOperations.addToBasket(url)
            },
            VelaMenuItem(
                id: "duplicate",
                title: String(localized: "Duplicate"),
                symbolName: "plus.square.on.square",
                startsSection: true
            ) {
                VelaFileOperations.duplicate(url, afterChange: afterChange)
            },
            moveToItem(url, afterChange: afterChange),
            copyToItem(url),
            VelaMenuItem(
                id: "trash",
                title: String(localized: "Move to Trash"),
                symbolName: "trash",
                startsSection: true,
                isDestructive: true
            ) {
                VelaFileOperations.moveToTrash(url, afterChange: afterChange)
            },
        ]
    }

    // MARK: - Items

    static func openItem(_ hit: VelaFileHit, query: String) -> VelaMenuItem {
        VelaMenuItem(
            id: "open",
            title: hit.isFolder ? String(localized: "Open Folder") : String(localized: "Open File"),
            symbolName: "list.bullet.rectangle",
            shortcut: ["↵"]
        ) {
            VelaFileOperations.open(hit, query: query)
        }
    }

    private static func openWithItem(_ url: URL, startsSection: Bool) -> VelaMenuItem {
        VelaMenuItem(
            id: "files.openWith",
            title: String(localized: "Open With…"),
            symbolName: "arrow.up.forward.app",
            startsSection: startsSection,
            chord: VelaKeyChord("o", [.command])
        ) {
            VelaWindowController.shared.push(VelaOpenWithScreen(fileURL: url))
        }
    }

    private static func getInfoItem(_ url: URL) -> VelaMenuItem {
        VelaMenuItem(
            id: "getInfo",
            title: String(localized: "Get Info"),
            symbolName: "info.circle",
            chord: VelaKeyChord("i", [.command])
        ) {
            VelaFileOperations.showInfo(url)
        }
    }

    private static func shareItem(_ url: URL) -> VelaMenuItem {
        VelaMenuItem(
            id: "share",
            title: String(localized: "Share…"),
            symbolName: "square.and.arrow.up"
        ) {
            VelaFileOperations.share(url)
        }
    }

    private static func copyFileItem(_ url: URL, startsSection: Bool) -> VelaMenuItem {
        VelaMenuItem(
            id: "files.copyFile",
            title: String(localized: "Copy File"),
            symbolName: "doc.on.doc",
            startsSection: startsSection,
            chord: VelaKeyChord("c", [.command, .option, .shift])
        ) {
            VelaFileOperations.copyFile(url)
        }
    }

    private static func pasteFileItem(_ url: URL) -> VelaMenuItem {
        VelaMenuItem(
            id: "files.pasteFile",
            title: String(localized: "Paste File"),
            symbolName: "doc.on.clipboard",
            chord: VelaKeyChord("v", [.command, .shift])
        ) {
            VelaFileOperations.pasteFile(url)
        }
    }

    private static func moveToItem(_ url: URL, afterChange: (@MainActor @Sendable () -> Void)?) -> VelaMenuItem {
        VelaMenuItem(
            id: "files.moveTo",
            title: String(localized: "Move To…"),
            symbolName: "folder.badge.gearshape",
            chord: VelaKeyChord("m", [.command, .shift])
        ) {
            VelaFileOperations.transfer(url, moving: true, afterChange: afterChange)
        }
    }

    private static func copyToItem(_ url: URL) -> VelaMenuItem {
        VelaMenuItem(
            id: "files.copyTo",
            title: String(localized: "Copy To…"),
            symbolName: "folder.badge.plus",
            chord: VelaKeyChord("m", [.command, .option])
        ) {
            VelaFileOperations.transfer(url, moving: false, afterChange: nil)
        }
    }
}

// MARK: - Operations

@MainActor
enum VelaFileOperations {
    /// Opens it in its app, with the launcher out of the way, and teaches
    /// the ranking what was opened for what was typed.
    static func open(_ hit: VelaFileHit, query: String) {
        record(hit, query: query)
        let url = hit.url
        VelaWindowController.shared.dismissForExternalAction {
            VelaSearchModel.openExternalURL(url, isApplication: false, addsToRecentDocuments: true)
        }
    }

    static func reveal(_ hit: VelaFileHit, query: String) {
        record(hit, query: query)
        let url = hit.url
        VelaWindowController.shared.dismissForExternalAction {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    private static func record(_ hit: VelaFileHit, query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        VelaUsageStore.shared.recordSelection(
            for: hit.searchResult.id,
            query: trimmed.isEmpty ? nil : trimmed
        )
    }

    static func open(_ url: URL, withApplicationAt app: URL) {
        VelaWindowController.shared.dismissForExternalAction {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration, completionHandler: nil)
        }
    }

    static func copyPath(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.path, forType: .string)
        HapticFeedback.copy()
        VelaStatus.success(String(localized: "Path copied"))
    }

    static func copyName(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.lastPathComponent, forType: .string)
        HapticFeedback.copy()
        VelaStatus.success(String(localized: "Name copied"))
    }

    /// The file itself on the clipboard, the way Finder's Copy puts it
    /// there: paste it in Finder, Mail or a chat and the file arrives.
    static func copyFile(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        HapticFeedback.copy()
        VelaStatus.success(String(localized: "File copied"))
    }

    /// Copies the file and pastes it into the app behind the launcher.
    /// Without Accessibility the paste cannot be pressed for the user: the
    /// file stays on the clipboard and the pill says why.
    static func pasteFile(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        guard AXIsProcessTrusted() else {
            let asked = PermissionManager.shared.requestAccessibility(context: .userInitiated)
            if !asked {
                VelaStatus.failure(String(localized: "Allie needs Accessibility to paste. The file is on the clipboard.")) {
                    PermissionManager.shared.openAccessibilitySettings()
                }
            }
            return
        }
        VelaWindowController.shared.dismissForExternalAction {
            pressPaste()
        }
    }

    /// ⌘V, on the key that types V in the current layout.
    private static func pressPaste() {
        let keyCode = KeyboardLayoutPasteShortcutResolver.currentPasteKeyCode() ?? CGKeyCode(kVK_ANSI_V)
        GlobalHotKey.suppressTriggers(keyCode: Int(keyCode), modifiers: NSEvent.ModifierFlags.command.rawValue)
        let source = CGEventSource(stateID: .hidSystemState)
        let strokes: [(CGKeyCode, Bool, CGEventFlags)] = [
            (CGKeyCode(kVK_Command), true, .maskCommand),
            (keyCode, true, .maskCommand),
            (keyCode, false, .maskCommand),
            (CGKeyCode(kVK_Command), false, []),
        ]
        for (code, isDown, flags) in strokes {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown) else { continue }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: VelaTextInsertion.syntheticEventMarker)
            event.post(tap: .cghidEventTap)
        }
    }

    static func showInfo(_ url: URL) {
        VelaConfirmation.closeLauncher {
            Task { @MainActor in
                let outcome = await VelaSystemActions.showInfoInFinder(for: url)
                guard !outcome.succeeded else { return }
                VelaSystemActions.reportFailure(
                    outcome,
                    controlling: "Finder",
                    otherwise: String(localized: "Get Info could not open.")
                )
            }
        }
    }

    /// The Mac's share menu for the file, under the launcher's search bar.
    static func share(_ url: URL) {
        guard let window = VelaWindowController.shared.window,
              let contentView = window.contentView else { return }
        let picker = NSSharingServicePicker(items: [url])
        let anchorInWindow = NSPoint(
            x: window.frame.width / 2,
            y: window.frame.height - VelaStyle.Metric.collapsedHeight
        )
        let anchor = contentView.convert(anchorInWindow, from: nil)
        picker.show(
            relativeTo: NSRect(x: anchor.x, y: anchor.y, width: 1, height: 1),
            of: contentView,
            preferredEdge: contentView.isFlipped ? .maxY : .minY
        )
    }

    static func addToShelf(_ url: URL) {
        DroppyState.shared.addItems(from: [url])
        VelaWindowController.shared.close()
    }

    static func addToBasket(_ url: URL) {
        _ = FloatingBasketWindowController.addItemsFromExternalSource([url])
        VelaWindowController.shared.close()
    }

    static func duplicate(_ url: URL, afterChange: @escaping @MainActor @Sendable () -> Void) {
        let source = url
        Task.detached(priority: .userInitiated) {
            let copied = (try? FileManager.default.copyItemToUniqueDestination(at: source, to: source)) != nil
            await MainActor.run {
                if copied {
                    HapticFeedback.copy()
                    VelaStatus.success(String(localized: "Duplicated"))
                    afterChange()
                } else {
                    VelaStatus.failure(String(localized: "Could not duplicate it."))
                }
            }
        }
    }

    // MARK: Move To and Copy To

    /// Asks for a folder, then moves or copies the file there, beside
    /// anything of the same name rather than over it. A move can be undone
    /// from the pill.
    static func transfer(_ url: URL, moving: Bool, afterChange: (@MainActor @Sendable () -> Void)?) {
        let name = url.lastPathComponent
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = url.deletingLastPathComponent()
        panel.prompt = moving ? String(localized: "Move") : String(localized: "Copy")
        panel.message = moving
            ? String(localized: "Choose where to move “\(name)”.")
            : String(localized: "Choose where to copy “\(name)”.")
        let response = VelaWindowController.shared.withLauncherBelowModalLevel { panel.runModal() }
        guard response == .OK, let folder = panel.url?.standardizedFileURL else { return }
        let source = url.standardizedFileURL
        let proposed = folder.appendingPathComponent(name)
        if moving, proposed.standardizedFileURL == source {
            VelaStatus.neutral(String(localized: "It is already in that folder."))
            return
        }
        let folderName = FileManager.default.displayName(atPath: folder.path)
        Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            var destination: URL?
            if moving {
                let target = fileManager.uniqueDestinationURL(for: proposed)
                if (try? fileManager.moveItem(at: source, to: target)) != nil { destination = target }
            } else {
                destination = try? fileManager.copyItemToUniqueDestination(at: source, to: proposed)
            }
            let landed = destination
            await MainActor.run {
                guard let landed else {
                    VelaStatus.failure(moving
                        ? String(localized: "Could not move it.")
                        : String(localized: "Could not copy it."))
                    return
                }
                afterChange?()
                if moving {
                    VelaStatus.success(
                        String(localized: "Moved to “\(folderName)”"),
                        actionTitle: String(localized: "Undo")
                    ) {
                        putBack(landed, to: source, afterPutBack: afterChange)
                    }
                } else {
                    VelaStatus.success(
                        String(localized: "Copied to “\(folderName)”"),
                        actionTitle: String(localized: "Show in Finder")
                    ) {
                        NSWorkspace.shared.activateFileViewerSelecting([landed])
                    }
                }
            }
        }
    }

    // MARK: Trash

    /// To the Trash at once, like Finder's ⌘⌫; the pill puts it back.
    static func moveToTrash(_ url: URL, afterChange: @escaping @MainActor @Sendable () -> Void) {
        let source = url.standardizedFileURL
        Task.detached(priority: .userInitiated) {
            var trashed: NSURL?
            let succeeded = (try? FileManager.default.trashItem(at: source, resultingItemURL: &trashed)) != nil
            let trashedURL = trashed as URL?
            await MainActor.run {
                guard succeeded else {
                    VelaStatus.failure(String(localized: "Could not move it to the Trash."))
                    return
                }
                afterChange()
                offerUndo(trashed: trashedURL, original: source, afterPutBack: afterChange)
            }
        }
    }

    /// The pill after a file went to the Trash, with Undo when the Mac said
    /// where it went.
    static func offerUndo(trashed: URL?, original: URL, afterPutBack: (@MainActor @Sendable () -> Void)?) {
        guard let trashed else {
            VelaStatus.success(String(localized: "Moved to Trash"))
            return
        }
        VelaStatus.success(String(localized: "Moved to Trash"), actionTitle: String(localized: "Undo")) {
            putBack(trashed, to: original, afterPutBack: afterPutBack)
        }
    }

    /// Moves `current` back to `original`, beside anything that took its
    /// name in the meantime.
    private static func putBack(_ current: URL, to original: URL, afterPutBack: (@MainActor @Sendable () -> Void)?) {
        Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            let target = fileManager.uniqueDestinationURL(for: original)
            let succeeded = (try? fileManager.moveItem(at: current, to: target)) != nil
            await MainActor.run {
                if succeeded {
                    VelaStatus.success(String(localized: "Put back"))
                    afterPutBack?()
                } else {
                    VelaStatus.failure(String(localized: "Could not put it back."))
                }
            }
        }
    }
}

// MARK: - Open With

/// The apps that can open a file, its default first; Return opens it with
/// the highlighted one.
@MainActor
final class VelaOpenWithScreen: VelaScreen {
    struct App: Identifiable {
        let url: URL
        let name: String
        let isDefault: Bool
        var id: String { url.path }
    }

    let fileURL: URL
    let apps: [App]
    @Published var selectedID: String?

    init(fileURL: URL) {
        self.fileURL = fileURL
        self.apps = VelaOpenWithScreen.applications(for: fileURL)
        super.init(
            id: "files.openWith",
            title: String(localized: "Open With…"),
            symbolName: "arrow.up.forward.app",
            searchPlaceholder: String(localized: "Search apps…")
        )
        selectedID = apps.first?.id
    }

    private static func applications(for url: URL) -> [App] {
        let workspace = NSWorkspace.shared
        let defaultApp = workspace.urlForApplication(toOpen: url)?.standardizedFileURL
        var seen = Set<String>()
        var apps: [App] = []
        for candidate in [defaultApp].compactMap({ $0 }) + workspace.urlsForApplications(toOpen: url) {
            let appURL = candidate.standardizedFileURL
            guard seen.insert(appURL.path).inserted else { continue }
            let name = (FileManager.default.displayName(atPath: appURL.path) as NSString).deletingPathExtension
            apps.append(App(url: appURL, name: name, isDefault: appURL == defaultApp))
        }
        return apps.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    var visibleApps: [App] {
        let needle = VelaStringUtilities.normalized(query)
        guard !needle.isEmpty else { return apps }
        return apps.filter { VelaStringUtilities.normalized($0.name).contains(needle) }
    }

    var selected: App? {
        let visible = visibleApps
        return visible.first { $0.id == selectedID } ?? visible.first
    }

    override func queryDidChange(_ query: String) {
        selectedID = visibleApps.first?.id
    }

    override func makeBody() -> AnyView {
        AnyView(VelaOpenWithView(screen: self))
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        var step = 0
        if VelaKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) { step = 1 }
        if VelaKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) { step = -1 }
        guard step != 0 else { return false }
        let ids = visibleApps.map(\.id)
        guard !ids.isEmpty else { return true }
        let current = selected.flatMap { ids.firstIndex(of: $0.id) } ?? 0
        selectedID = ids[min(max(current + step, 0), ids.count - 1)]
        return true
    }

    override var actionsTitle: String? { fileURL.lastPathComponent }

    override var primaryAction: VelaMenuItem? {
        guard let app = selected else { return nil }
        let fileURL = self.fileURL
        return VelaMenuItem(
            id: "open",
            title: String(localized: "Open With \(app.name)"),
            symbolName: "arrow.up.forward.app",
            shortcut: ["↵"]
        ) {
            VelaFileOperations.open(fileURL, withApplicationAt: app.url)
        }
    }

    override var actions: [VelaMenuItem] {
        var items: [VelaMenuItem] = []
        if let primary = primaryAction { items.append(primary) }
        let fileURL = self.fileURL
        items.append(VelaMenuItem(
            id: "files.chooseApp",
            title: String(localized: "Choose Another App…"),
            symbolName: "app.badge",
            startsSection: !items.isEmpty
        ) {
            Self.chooseOtherApp(for: fileURL)
        })
        return items
    }

    private static func chooseOtherApp(for fileURL: URL) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let response = VelaWindowController.shared.withLauncherBelowModalLevel { panel.runModal() }
        guard response == .OK, let app = panel.url else { return }
        VelaFileOperations.open(fileURL, withApplicationAt: app)
    }
}

private struct VelaOpenWithView: View {
    @ObservedObject var screen: VelaOpenWithScreen

    private typealias Style = VelaStyle

    var body: some View {
        let apps = screen.visibleApps
        let selectedID = screen.selected?.id
        if apps.isEmpty {
            VelaEmptyResults(
                text: screen.apps.isEmpty
                    ? String(localized: "No app on this Mac opens this file.")
                    : String(localized: "No apps match."),
                symbolName: "app.dashed"
            )
            .padding(.bottom, Style.Metric.footerHeight)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(apps) { app in
                            VelaOpenWithRow(app: app, isSelected: app.id == selectedID)
                                .id(app.id)
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(app.id == selectedID ? [.isButton, .isSelected] : .isButton)
                                .accessibilityAction { screen.selectedID = app.id }
                                .accessibilityAction(named: Text("Open")) {
                                    VelaFileOperations.open(screen.fileURL, withApplicationAt: app.url)
                                }
                                .onTapGesture(count: 2) {
                                    VelaFileOperations.open(screen.fileURL, withApplicationAt: app.url)
                                }
                                // Selects on the first mouse-up, not after the
                                // double-click interval.
                                .simultaneousGesture(TapGesture().onEnded { screen.selectedID = app.id })
                        }
                    }
                    .padding(.horizontal, Style.Gap.standard)
                    .padding(.top, Style.Gap.tight)
                    .padding(.bottom, Style.Metric.footerHeight + Style.Gap.standard)
                }
                .scrollIndicators(.hidden)
                .onChange(of: selectedID) { _, id in
                    guard let id else { return }
                    proxy.scrollTo(id)
                }
            }
        }
    }
}

private struct VelaOpenWithRow: View {
    let app: VelaOpenWithScreen.App
    let isSelected: Bool

    @State private var hovered = false
    @State private var icon: NSImage?

    private typealias Style = VelaStyle

    var body: some View {
        HStack(spacing: Style.Gap.relaxed) {
            Group {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "app")
                        .font(.system(size: Style.scaled(16), weight: .regular))
                        .foregroundStyle(Style.Ink.tertiary)
                }
            }
            .frame(width: Style.Metric.listIcon, height: Style.Metric.listIcon)

            Text(verbatim: app.name)
                .font(Style.Fonts.listTitle)
                .foregroundStyle(Style.Ink.primary)
                .lineLimit(1)

            Spacer(minLength: Style.Gap.standard)

            if app.isDefault {
                Text("Default")
                    .font(Style.Fonts.listAccessory)
                    .foregroundStyle(Style.Ink.secondary)
            }
        }
        .padding(.horizontal, Style.Gap.standard)
        .padding(.vertical, Style.Gap.snug)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                .fill(isSelected ? Style.Ink.selectedRow : (hovered ? Style.Ink.hoveredRow : Color.clear))
        )
        .contentShape(Rectangle())
        .velaArmedHover($hovered)
        .task(id: app.id) {
            let result = VelaSearchResult(
                kind: .app,
                title: app.name,
                subtitle: "",
                detail: app.url.path,
                url: app.url,
                score: 0,
                isRunning: false
            )
            icon = try? await VelaIconProvider.shared.loadIcon(for: result)
        }
    }
}
