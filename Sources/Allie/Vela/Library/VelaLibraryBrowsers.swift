import AllieKit
//
//  VelaLibraryBrowsers.swift
//  Droppy
//
//  "Search Quicklinks" and "Search Snippets": every quicklink or snippet in
//  a list on the left, the highlighted one in detail on the right. Pinned
//  ones come first in the order they were pinned, then the rest by name; the
//  search field filters by name, keyword, link or text. The filtered list
//  is worked out when the query or the library changes, from search keys
//  folded once per item, never again on each key or redraw. One click
//  selects at once; a double click opens or pastes.
//
//  Keys: ↑ ↓ (⌃N ⌃P) move, ↵ opens or pastes, ⇧⌘C copies, ⌘E edits, ⌘D
//  duplicates (without the hotkey), ⌘. pins, ⌘↵ shows the file in Finder,
//  ⌘N makes a new one, ⌘⌫ deletes (asked first, with the field empty).
//

import AppKit
import Combine
import SwiftUI

// MARK: - Quicklinks

@MainActor
final class VelaQuicklinkBrowserScreen: VelaScreen {
    static let screenID = "vela.quicklinks"

    @Published var selectedID: UUID?
    /// The list as shown: sorted, then filtered by the query.
    @Published private(set) var items: [VelaQuicklink] = []
    private var all: [VelaQuicklink] = []
    /// Each quicklink's name, keyword and link, folded for search once.
    private var searchKeys: [UUID: String] = [:]
    private var storeObserver: AnyCancellable?

    init() {
        super.init(
            id: Self.screenID,
            title: String(localized: "Quicklinks"),
            symbolName: "link",
            searchPlaceholder: String(localized: "Search quicklinks…")
        )
        reload(VelaQuicklinkStore.shared.quicklinks)
        // The new list arrives with the change, so the screen follows it in
        // the same turn.
        storeObserver = VelaQuicklinkStore.shared.$quicklinks
            .dropFirst()
            .sink { [weak self] quicklinks in self?.reload(quicklinks) }
    }

    var selected: VelaQuicklink? {
        items.first { $0.id == selectedID } ?? items.first
    }

    override func queryDidChange(_ query: String) {
        refilter()
        selectedID = items.first?.id
    }

    private func reload(_ quicklinks: [VelaQuicklink]) {
        all = quicklinks.sorted(by: VelaQuicklinkStore.listOrder)
        searchKeys = Dictionary(
            all.map { quicklink in
                (quicklink.id, [quicklink.name, quicklink.keyword, quicklink.link]
                    .map(VelaStringUtilities.normalized)
                    .joined(separator: "\n"))
            },
            uniquingKeysWith: { first, _ in first }
        )
        refilter()
    }

    private func refilter() {
        let needle = VelaStringUtilities.normalized(query)
        items = needle.isEmpty ? all : all.filter { searchKeys[$0.id]?.contains(needle) == true }
    }

    override func makeBody() -> AnyView {
        AnyView(VelaQuicklinkBrowserView(screen: self, store: .shared))
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        VelaLibraryBrowserKeys.handle(
            event,
            query: query,
            ids: items.map(\.id),
            selected: selected?.id,
            select: { [weak self] in self?.selectedID = $0 },
            delete: { [weak self] in
                guard let id = self?.selected?.id else { return }
                VelaLibraryActions.confirmDeleteQuicklink(id)
            }
        )
    }

    override var actionsTitle: String? { selected?.name }

    override var primaryAction: VelaMenuItem? {
        guard let quicklink = selected else {
            return VelaMenuItem(id: "library.create", title: String(localized: "Create Quicklink"), symbolName: "plus", shortcut: ["↵"]) {
                VelaLibraryEditors.presentQuicklinkEditor()
            }
        }
        return VelaMenuItem(
            id: "open",
            title: String(localized: "Open Quicklink"),
            symbolName: "arrow.up.forward.square",
            shortcut: ["↵"]
        ) {
            VelaLibraryActions.openQuicklink(quicklink.id)
        }
    }

    override var actions: [VelaMenuItem] {
        var items: [VelaMenuItem] = []
        if let quicklink = selected {
            if let primary = primaryAction { items.append(primary) }
            items.append(VelaMenuItem(
                id: "library.copyLink",
                title: String(localized: "Copy Link"),
                symbolName: "doc.on.doc",
                chord: VelaKeyChord("c", [.command, .shift])
            ) {
                VelaLibraryActions.copyLink(of: quicklink)
            })
            if VelaQuicklinkOpener.kind(of: quicklink.link) == .path,
               case .url(let url) = VelaQuicklinkOpener.target(forFilledLink: quicklink.link, kind: .path) {
                items.append(VelaMenuItem(
                    id: "reveal",
                    title: String(localized: "Show in Finder"),
                    symbolName: "folder",
                    chord: VelaKeyChord(.returnKey, [.command])
                ) {
                    VelaLibraryActions.reveal(url)
                })
            }
            items.append(VelaMenuItem(
                id: "library.edit",
                title: String(localized: "Edit Quicklink…"),
                symbolName: "pencil",
                startsSection: true,
                chord: VelaKeyChord("e", [.command])
            ) {
                VelaLibraryEditors.editQuicklink(quicklink.id)
            })
            items.append(VelaMenuItem(
                id: "library.duplicate",
                title: String(localized: "Duplicate Quicklink"),
                symbolName: "plus.square.on.square",
                chord: VelaKeyChord("d", [.command])
            ) { [weak self] in
                if let copy = VelaQuicklinkStore.shared.duplicate(quicklink.id) {
                    self?.selectedID = copy.id
                    VelaStatus.success(String(localized: "Quicklink duplicated"))
                }
            })
            items.append(VelaMenuItem(
                id: "library.pin",
                title: quicklink.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                symbolName: quicklink.isPinned ? "pin.slash" : "pin",
                chord: VelaKeyChord(".", [.command])
            ) {
                VelaQuicklinkStore.shared.setPinned(!quicklink.isPinned, for: quicklink.id)
                VelaStatus.success(quicklink.isPinned ? String(localized: "Unpinned") : String(localized: "Pinned"))
            })
        }
        items.append(VelaMenuItem(
            id: "library.create",
            title: String(localized: "Create Quicklink"),
            symbolName: "plus",
            startsSection: true,
            chord: VelaKeyChord("n", [.command])
        ) {
            VelaLibraryEditors.presentQuicklinkEditor()
        })
        items.append(VelaMenuItem(
            id: "library.import",
            title: String(localized: "Import Quicklinks…"),
            symbolName: "square.and.arrow.down"
        ) {
            VelaLibraryTransfer.importQuicklinks(inLauncher: true)
        })
        items.append(VelaMenuItem(
            id: "library.export",
            title: String(localized: "Export Quicklinks…"),
            symbolName: "square.and.arrow.up",
            isEnabled: !VelaQuicklinkStore.shared.quicklinks.isEmpty
        ) {
            VelaLibraryTransfer.exportQuicklinks(inLauncher: true)
        })
        if let quicklink = selected {
            items.append(VelaMenuItem(
                id: "library.delete",
                title: String(localized: "Delete Quicklink…"),
                symbolName: "trash",
                startsSection: true,
                shortcut: ["⌘", "⌫"],
                isDestructive: true
            ) {
                VelaLibraryActions.confirmDeleteQuicklink(quicklink.id)
            })
        }
        return items
    }
}

private struct VelaQuicklinkBrowserView: View {
    @ObservedObject var screen: VelaQuicklinkBrowserScreen
    @ObservedObject var store: VelaQuicklinkStore
    /// A site's icon that lands redraws the rows.
    @ObservedObject private var icons = VelaQuicklinkIcons.shared

    var body: some View {
        let items = screen.items
        // From the list just filtered, rather than filtering it again.
        let selected = items.first { $0.id == screen.selectedID } ?? items.first
        VelaLibraryBrowserLayout(
            isEmpty: items.isEmpty,
            emptyText: store.quicklinks.isEmpty
                ? String(localized: "No quicklinks yet. Press ⌘N to make one.")
                : String(localized: "No quicklinks match."),
            selectedID: selected?.id
        ) {
            ForEach(items) { quicklink in
                VelaLibraryBrowserRow(
                    title: quicklink.name,
                    symbolName: VelaQuicklinkProvider.symbol(for: quicklink),
                    icon: icons.icon(for: quicklink),
                    trailing: quicklink.keyword.isEmpty ? nil : quicklink.keyword,
                    isPinned: quicklink.isPinned,
                    isDisabled: !quicklink.isActive,
                    isSelected: quicklink.id == selected?.id
                )
                .equatable()
                .id(quicklink.id)
                // The click selects at once, alongside the double click that
                // opens: a plain tap after `count: 2` waited out the double
                // click interval before it selected.
                .onTapGesture(count: 2) { VelaLibraryActions.openQuicklink(quicklink.id) }
                .simultaneousGesture(TapGesture().onEnded { screen.selectedID = quicklink.id })
                .accessibilityAction { VelaLibraryActions.openQuicklink(quicklink.id) }
            }
        } detail: {
            if let quicklink = selected {
                VelaQuicklinkDetail(quicklink: quicklink)
            }
        }
    }
}

private struct VelaQuicklinkDetail: View {
    let quicklink: VelaQuicklink

    var body: some View {
        VelaLibraryDetailPane(title: quicklink.name, symbolName: VelaQuicklinkProvider.symbol(for: quicklink)) {
            Text(verbatim: quicklink.link)
                .font(.system(size: VelaStyle.scaled(12), design: .monospaced))
                .foregroundStyle(VelaStyle.Ink.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        } fields: {
            VelaLibraryDetailField(
                title: String(localized: "Opens with"),
                value: quicklink.preferredAppBundleID.map { VelaQuicklinkEditorScreen.appName(for: $0) }
                    ?? String(localized: "Default app")
            )
            if !quicklink.keyword.isEmpty {
                VelaLibraryDetailField(title: String(localized: "Keyword"), value: quicklink.keyword)
            }
            VelaLibraryDetailField(
                title: String(localized: "Hotkey"),
                value: VelaLibraryBrowserKeys.hotkey(forCommandID: quicklink.commandID)
            )
            if let created = quicklink.created {
                VelaLibraryDetailField(
                    title: String(localized: "Created"),
                    value: created.formatted(date: .abbreviated, time: .shortened)
                )
            }
            if !quicklink.isActive {
                VelaLibraryDetailField(title: String(localized: "Status"), value: String(localized: "Off"))
            }
        }
    }
}

// MARK: - Snippets

@MainActor
final class VelaSnippetBrowserScreen: VelaScreen {
    static let screenID = "vela.snippets"

    @Published var selectedID: UUID?
    /// The list as shown: sorted, then filtered by the query.
    @Published private(set) var items: [VelaSnippet] = []
    private var all: [VelaSnippet] = []
    /// Each snippet's name, keyword and text, folded for search once.
    private var searchKeys: [UUID: String] = [:]
    private var storeObserver: AnyCancellable?

    init() {
        super.init(
            id: Self.screenID,
            title: String(localized: "Snippets"),
            symbolName: "text.quote",
            searchPlaceholder: String(localized: "Search snippets…")
        )
        reload(VelaSnippetStore.shared.snippets)
        // The new list arrives with the change, so the screen follows it in
        // the same turn.
        storeObserver = VelaSnippetStore.shared.$snippets
            .dropFirst()
            .sink { [weak self] snippets in self?.reload(snippets) }
    }

    var selected: VelaSnippet? {
        items.first { $0.id == selectedID } ?? items.first
    }

    override func queryDidChange(_ query: String) {
        refilter()
        selectedID = items.first?.id
    }

    private func reload(_ snippets: [VelaSnippet]) {
        all = snippets.sorted(by: VelaSnippetStore.listOrder)
        searchKeys = Dictionary(
            all.map { snippet in
                (snippet.id, [snippet.name, snippet.keyword, snippet.text]
                    .map(VelaStringUtilities.normalized)
                    .joined(separator: "\n"))
            },
            uniquingKeysWith: { first, _ in first }
        )
        refilter()
    }

    private func refilter() {
        let needle = VelaStringUtilities.normalized(query)
        items = needle.isEmpty ? all : all.filter { searchKeys[$0.id]?.contains(needle) == true }
    }

    override func makeBody() -> AnyView {
        AnyView(VelaSnippetBrowserView(screen: self, store: .shared))
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        VelaLibraryBrowserKeys.handle(
            event,
            query: query,
            ids: items.map(\.id),
            selected: selected?.id,
            select: { [weak self] in self?.selectedID = $0 },
            delete: { [weak self] in
                guard let id = self?.selected?.id else { return }
                VelaLibraryActions.confirmDeleteSnippet(id)
            }
        )
    }

    override var actionsTitle: String? { selected?.name }

    override var primaryAction: VelaMenuItem? {
        guard let snippet = selected else {
            return VelaMenuItem(id: "library.create", title: String(localized: "Create Snippet"), symbolName: "plus", shortcut: ["↵"]) {
                VelaLibraryEditors.presentSnippetEditor()
            }
        }
        return VelaMenuItem(
            id: "open",
            title: String(localized: "Paste Snippet"),
            symbolName: "doc.on.clipboard",
            shortcut: ["↵"]
        ) {
            VelaLibraryActions.pasteSnippet(snippet.id)
        }
    }

    override var actions: [VelaMenuItem] {
        var items: [VelaMenuItem] = []
        if let snippet = selected {
            if let primary = primaryAction { items.append(primary) }
            items.append(VelaMenuItem(
                id: "library.copySnippet",
                title: String(localized: "Copy to Clipboard"),
                symbolName: "doc.on.doc",
                chord: VelaKeyChord("c", [.command, .shift])
            ) {
                VelaLibraryActions.copySnippet(snippet.id)
            })
            if let file = VelaSnippetStore.shared.fileURL(of: snippet.id) {
                items.append(VelaMenuItem(
                    id: "reveal",
                    title: String(localized: "Show in Finder"),
                    symbolName: "folder",
                    chord: VelaKeyChord(.returnKey, [.command])
                ) {
                    VelaLibraryActions.reveal(file)
                })
            }
            items.append(VelaMenuItem(
                id: "library.edit",
                title: String(localized: "Edit Snippet…"),
                symbolName: "pencil",
                startsSection: true,
                chord: VelaKeyChord("e", [.command])
            ) {
                VelaLibraryEditors.editSnippet(snippet.id)
            })
            items.append(VelaMenuItem(
                id: "library.duplicate",
                title: String(localized: "Duplicate Snippet"),
                symbolName: "plus.square.on.square",
                chord: VelaKeyChord("d", [.command])
            ) { [weak self] in
                if let copy = VelaSnippetStore.shared.duplicate(snippet.id) {
                    self?.selectedID = copy.id
                    VelaStatus.success(String(localized: "Snippet duplicated"))
                }
            })
            items.append(VelaMenuItem(
                id: "library.pin",
                title: snippet.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                symbolName: snippet.isPinned ? "pin.slash" : "pin",
                chord: VelaKeyChord(".", [.command])
            ) {
                VelaSnippetStore.shared.setPinned(!snippet.isPinned, for: snippet.id)
                VelaStatus.success(snippet.isPinned ? String(localized: "Unpinned") : String(localized: "Pinned"))
            })
        }
        items.append(VelaMenuItem(
            id: "library.create",
            title: String(localized: "Create Snippet"),
            symbolName: "plus",
            startsSection: true,
            chord: VelaKeyChord("n", [.command])
        ) {
            VelaLibraryEditors.presentSnippetEditor()
        })
        items.append(VelaMenuItem(
            id: "library.import",
            title: String(localized: "Import Snippets…"),
            symbolName: "square.and.arrow.down"
        ) {
            VelaLibraryTransfer.importSnippets(inLauncher: true)
        })
        items.append(VelaMenuItem(
            id: "library.export",
            title: String(localized: "Export Snippets…"),
            symbolName: "square.and.arrow.up",
            isEnabled: !VelaSnippetStore.shared.snippets.isEmpty
        ) {
            VelaLibraryTransfer.exportSnippets(inLauncher: true)
        })
        if let snippet = selected {
            items.append(VelaMenuItem(
                id: "library.delete",
                title: String(localized: "Delete Snippet…"),
                symbolName: "trash",
                startsSection: true,
                shortcut: ["⌘", "⌫"],
                isDestructive: true
            ) {
                VelaLibraryActions.confirmDeleteSnippet(snippet.id)
            })
        }
        return items
    }
}

private struct VelaSnippetBrowserView: View {
    @ObservedObject var screen: VelaSnippetBrowserScreen
    @ObservedObject var store: VelaSnippetStore

    var body: some View {
        let items = screen.items
        // From the list just filtered, rather than filtering it again.
        let selected = items.first { $0.id == screen.selectedID } ?? items.first
        VelaLibraryBrowserLayout(
            isEmpty: items.isEmpty,
            emptyText: store.snippets.isEmpty
                ? String(localized: "No snippets yet. Press ⌘N to make one.")
                : String(localized: "No snippets match."),
            selectedID: selected?.id
        ) {
            ForEach(items) { snippet in
                VelaLibraryBrowserRow(
                    title: snippet.name,
                    symbolName: snippet.format == .markdown ? "doc.richtext" : "text.quote",
                    icon: nil,
                    trailing: snippet.keyword.isEmpty ? nil : snippet.keyword,
                    isPinned: snippet.isPinned,
                    isDisabled: !snippet.isEnabled,
                    isSelected: snippet.id == selected?.id
                )
                .equatable()
                .id(snippet.id)
                // The click selects at once, alongside the double click that
                // pastes.
                .onTapGesture(count: 2) { VelaLibraryActions.pasteSnippet(snippet.id) }
                .simultaneousGesture(TapGesture().onEnded { screen.selectedID = snippet.id })
                .accessibilityAction { VelaLibraryActions.pasteSnippet(snippet.id) }
            }
        } detail: {
            if let snippet = selected {
                VelaSnippetDetail(snippet: snippet, fileURL: store.fileURL(of: snippet.id))
            }
        }
    }
}

private struct VelaSnippetDetail: View {
    let snippet: VelaSnippet
    let fileURL: URL?

    var body: some View {
        let rendering = VelaPlaceholders.preview(snippet.text)
        VelaLibraryDetailPane(
            title: snippet.name,
            symbolName: snippet.format == .markdown ? "doc.richtext" : "text.quote"
        ) {
            VelaPlaceholderPreview(rendering: rendering, lineLimit: 12)
        } fields: {
            if !snippet.keyword.isEmpty {
                VelaLibraryDetailField(title: String(localized: "Keyword"), value: snippet.keyword)
            }
            VelaLibraryDetailField(
                title: String(localized: "Hotkey"),
                value: VelaLibraryBrowserKeys.hotkey(forCommandID: snippet.commandID)
            )
            VelaLibraryDetailField(
                title: String(localized: "Characters"),
                value: rendering.text.count.formatted()
            )
            VelaLibraryDetailField(
                title: String(localized: "Format"),
                value: snippet.format == .markdown ? String(localized: "Markdown") : String(localized: "Plain text")
            )
            if let fileURL {
                VelaLibraryDetailField(title: String(localized: "File"), value: fileURL.lastPathComponent)
            }
            if let created = snippet.created {
                VelaLibraryDetailField(
                    title: String(localized: "Created"),
                    value: created.formatted(date: .abbreviated, time: .shortened)
                )
            }
            if !snippet.isEnabled {
                VelaLibraryDetailField(title: String(localized: "Status"), value: String(localized: "Off"))
            }
        }
    }
}

// MARK: - Shared pieces

@MainActor
enum VelaLibraryBrowserKeys {
    /// ↑ ↓ and ⌃N ⌃P move the highlight; ⌘⌫ deletes while the field is
    /// empty (with text in it, ⌘⌫ is the field's own).
    static func handle(
        _ event: NSEvent,
        query: String,
        ids: [UUID],
        selected: UUID?,
        select: (UUID) -> Void,
        delete: () -> Void
    ) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        var step = 0
        if VelaKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) { step = 1 }
        if VelaKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) { step = -1 }
        if step != 0 {
            guard !ids.isEmpty else { return true }
            let current = selected.flatMap(ids.firstIndex(of:)) ?? 0
            select(ids[min(max(current + step, 0), ids.count - 1)])
            return true
        }
        if event.keyCode == 51, modifiers == [.command], query.isEmpty, selected != nil {
            delete()
            return true
        }
        return false
    }

    /// The command's global hotkey as its keys, or "None".
    static func hotkey(forCommandID commandID: String) -> String {
        VelaEntryStore.shared.hotkey(for: VelaEntryID.command(commandID))?.description
            ?? String(localized: "None")
    }
}

/// The list on the left, the detail on the right.
private struct VelaLibraryBrowserLayout<Rows: View, Detail: View>: View {
    let isEmpty: Bool
    let emptyText: String
    let selectedID: UUID?
    @ViewBuilder let rows: Rows
    @ViewBuilder let detail: Detail

    private typealias Style = VelaStyle

    var body: some View {
        if isEmpty {
            VelaEmptyResults(text: emptyText, symbolName: "tray")
                .padding(.bottom, Style.Metric.footerHeight)
        } else {
            HStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            rows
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
                .frame(width: Style.Metric.windowWidth * 0.42)

                Rectangle()
                    .fill(Style.Ink.divider)
                    .frame(width: Style.Metric.hairline)
                    .padding(.bottom, Style.Metric.footerHeight)

                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}

/// Equatable on what it draws, so a selection step redraws the two rows it
/// moves between, not the whole list.
private struct VelaLibraryBrowserRow: View, Equatable {
    let title: String
    let symbolName: String
    let icon: NSImage?
    let trailing: String?
    let isPinned: Bool
    let isDisabled: Bool
    let isSelected: Bool

    @State private var hovered = false

    private typealias Style = VelaStyle

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.title == rhs.title
            && lhs.symbolName == rhs.symbolName
            && lhs.icon === rhs.icon
            && lhs.trailing == rhs.trailing
            && lhs.isPinned == rhs.isPinned
            && lhs.isDisabled == rhs.isDisabled
            && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        HStack(spacing: Style.Gap.relaxed) {
            Group {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: symbolName)
                        .font(.system(size: Style.scaled(14), weight: .medium))
                        .foregroundStyle(Style.Ink.secondary)
                }
            }
            .frame(width: Style.Metric.listIcon * 0.8, height: Style.Metric.listIcon * 0.8)

            Text(verbatim: title)
                .font(Style.Fonts.listTitle)
                .foregroundStyle(Style.Ink.primary)
                .lineLimit(1)

            if isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: Style.scaled(9), weight: .semibold))
                    .foregroundStyle(Style.Ink.tertiary)
                    .accessibilityLabel(Text("Pinned"))
            }

            Spacer(minLength: Style.Gap.standard)

            if let trailing {
                Text(verbatim: trailing)
                    .font(Style.Fonts.chip)
                    .foregroundStyle(Style.Ink.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, Style.Gap.snug)
                    .padding(.vertical, Style.Gap.hair)
                    .background(
                        RoundedRectangle(cornerRadius: Style.Corner.keycap, style: .continuous)
                            .fill(Style.Ink.controlFill)
                    )
                    .fixedSize()
            }
        }
        .padding(.horizontal, Style.Gap.standard)
        .padding(.vertical, Style.Gap.snug)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                .fill(isSelected ? Style.Ink.selectedRow : (hovered ? Style.Ink.hoveredRow : Color.clear))
        )
        .opacity(isDisabled ? 0.5 : 1)
        .contentShape(Rectangle())
        .velaArmedHover($hovered)
        // One element for VoiceOver: its name, pin and keyword, as a button
        // that says when it is the selected one.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The right-hand pane: the item's name, its body, then its fields.
private struct VelaLibraryDetailPane<Content: View, Fields: View>: View {
    let title: String
    let symbolName: String
    @ViewBuilder let content: Content
    @ViewBuilder let fields: Fields

    private typealias Style = VelaStyle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Style.Gap.loose) {
                HStack(spacing: Style.Gap.standard) {
                    Image(systemName: symbolName)
                        .font(.system(size: Style.scaled(14), weight: .medium))
                        .foregroundStyle(Style.Ink.secondary)
                    Text(verbatim: title)
                        .font(.system(size: Style.scaled(15), weight: .semibold))
                        .foregroundStyle(Style.Ink.primary)
                        .lineLimit(2)
                }
                content
                Rectangle()
                    .fill(Style.Ink.divider)
                    .frame(height: Style.Metric.hairline)
                VStack(alignment: .leading, spacing: Style.Gap.snug) {
                    fields
                }
            }
            .padding(Style.Gap.loose)
            .padding(.bottom, Style.Metric.footerHeight)
        }
        .scrollIndicators(.hidden)
    }
}

private struct VelaLibraryDetailField: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: VelaStyle.Gap.standard) {
            Text(verbatim: title)
                .font(VelaStyle.Fonts.listAccessory)
                .foregroundStyle(VelaStyle.Ink.tertiary)
                .frame(width: VelaStyle.scaled(90), alignment: .leading)
            Text(verbatim: value)
                .font(VelaStyle.Fonts.listAccessory)
                .foregroundStyle(VelaStyle.Ink.primary)
                .lineLimit(2)
                .textSelection(.enabled)
        }
    }
}
