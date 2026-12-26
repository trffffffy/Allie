import DroppyKit
//
//  ThunderstormLibraryBrowsers.swift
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
final class ThunderstormQuicklinkBrowserScreen: ThunderstormScreen {
    static let screenID = "thunderstorm.quicklinks"

    @Published var selectedID: UUID?
    /// The list as shown: sorted, then filtered by the query.
    @Published private(set) var items: [ThunderstormQuicklink] = []
    private var all: [ThunderstormQuicklink] = []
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
        reload(ThunderstormQuicklinkStore.shared.quicklinks)
        // The new list arrives with the change, so the screen follows it in
        // the same turn.
        storeObserver = ThunderstormQuicklinkStore.shared.$quicklinks
            .dropFirst()
            .sink { [weak self] quicklinks in self?.reload(quicklinks) }
    }

    var selected: ThunderstormQuicklink? {
        items.first { $0.id == selectedID } ?? items.first
    }

    override func queryDidChange(_ query: String) {
        refilter()
        selectedID = items.first?.id
    }

    private func reload(_ quicklinks: [ThunderstormQuicklink]) {
        all = quicklinks.sorted(by: ThunderstormQuicklinkStore.listOrder)
        searchKeys = Dictionary(
            all.map { quicklink in
                (quicklink.id, [quicklink.name, quicklink.keyword, quicklink.link]
                    .map(ThunderstormStringUtilities.normalized)
                    .joined(separator: "\n"))
            },
            uniquingKeysWith: { first, _ in first }
        )
        refilter()
    }

    private func refilter() {
        let needle = ThunderstormStringUtilities.normalized(query)
        items = needle.isEmpty ? all : all.filter { searchKeys[$0.id]?.contains(needle) == true }
    }

    override func makeBody() -> AnyView {
        AnyView(ThunderstormQuicklinkBrowserView(screen: self, store: .shared))
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        ThunderstormLibraryBrowserKeys.handle(
            event,
            query: query,
            ids: items.map(\.id),
            selected: selected?.id,
            select: { [weak self] in self?.selectedID = $0 },
            delete: { [weak self] in
                guard let id = self?.selected?.id else { return }
                ThunderstormLibraryActions.confirmDeleteQuicklink(id)
            }
        )
    }

    override var actionsTitle: String? { selected?.name }

    override var primaryAction: ThunderstormMenuItem? {
        guard let quicklink = selected else {
            return ThunderstormMenuItem(id: "library.create", title: String(localized: "Create Quicklink"), symbolName: "plus", shortcut: ["↵"]) {
                ThunderstormLibraryEditors.presentQuicklinkEditor()
            }
        }
        return ThunderstormMenuItem(
            id: "open",
            title: String(localized: "Open Quicklink"),
            symbolName: "arrow.up.forward.square",
            shortcut: ["↵"]
        ) {
            ThunderstormLibraryActions.openQuicklink(quicklink.id)
        }
    }

    override var actions: [ThunderstormMenuItem] {
        var items: [ThunderstormMenuItem] = []
        if let quicklink = selected {
            if let primary = primaryAction { items.append(primary) }
            items.append(ThunderstormMenuItem(
                id: "library.copyLink",
                title: String(localized: "Copy Link"),
                symbolName: "doc.on.doc",
                chord: ThunderstormKeyChord("c", [.command, .shift])
            ) {
                ThunderstormLibraryActions.copyLink(of: quicklink)
            })
            if ThunderstormQuicklinkOpener.kind(of: quicklink.link) == .path,
               case .url(let url) = ThunderstormQuicklinkOpener.target(forFilledLink: quicklink.link, kind: .path) {
                items.append(ThunderstormMenuItem(
                    id: "reveal",
                    title: String(localized: "Show in Finder"),
                    symbolName: "folder",
                    chord: ThunderstormKeyChord(.returnKey, [.command])
                ) {
                    ThunderstormLibraryActions.reveal(url)
                })
            }
            items.append(ThunderstormMenuItem(
                id: "library.edit",
                title: String(localized: "Edit Quicklink…"),
                symbolName: "pencil",
                startsSection: true,
                chord: ThunderstormKeyChord("e", [.command])
            ) {
                ThunderstormLibraryEditors.editQuicklink(quicklink.id)
            })
            items.append(ThunderstormMenuItem(
                id: "library.duplicate",
                title: String(localized: "Duplicate Quicklink"),
                symbolName: "plus.square.on.square",
                chord: ThunderstormKeyChord("d", [.command])
            ) { [weak self] in
                if let copy = ThunderstormQuicklinkStore.shared.duplicate(quicklink.id) {
                    self?.selectedID = copy.id
                    ThunderstormStatus.success(String(localized: "Quicklink duplicated"))
                }
            })
            items.append(ThunderstormMenuItem(
                id: "library.pin",
                title: quicklink.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                symbolName: quicklink.isPinned ? "pin.slash" : "pin",
                chord: ThunderstormKeyChord(".", [.command])
            ) {
                ThunderstormQuicklinkStore.shared.setPinned(!quicklink.isPinned, for: quicklink.id)
                ThunderstormStatus.success(quicklink.isPinned ? String(localized: "Unpinned") : String(localized: "Pinned"))
            })
        }
        items.append(ThunderstormMenuItem(
            id: "library.create",
            title: String(localized: "Create Quicklink"),
            symbolName: "plus",
            startsSection: true,
            chord: ThunderstormKeyChord("n", [.command])
        ) {
            ThunderstormLibraryEditors.presentQuicklinkEditor()
        })
        items.append(ThunderstormMenuItem(
            id: "library.import",
            title: String(localized: "Import Quicklinks…"),
            symbolName: "square.and.arrow.down"
        ) {
            ThunderstormLibraryTransfer.importQuicklinks(inLauncher: true)
        })
        items.append(ThunderstormMenuItem(
            id: "library.export",
            title: String(localized: "Export Quicklinks…"),
            symbolName: "square.and.arrow.up",
            isEnabled: !ThunderstormQuicklinkStore.shared.quicklinks.isEmpty
        ) {
            ThunderstormLibraryTransfer.exportQuicklinks(inLauncher: true)
        })
        if let quicklink = selected {
            items.append(ThunderstormMenuItem(
                id: "library.delete",
                title: String(localized: "Delete Quicklink…"),
                symbolName: "trash",
                startsSection: true,
                shortcut: ["⌘", "⌫"],
                isDestructive: true
            ) {
                ThunderstormLibraryActions.confirmDeleteQuicklink(quicklink.id)
            })
        }
        return items
    }
}

private struct ThunderstormQuicklinkBrowserView: View {
    @ObservedObject var screen: ThunderstormQuicklinkBrowserScreen
    @ObservedObject var store: ThunderstormQuicklinkStore
    /// A site's icon that lands redraws the rows.
    @ObservedObject private var icons = ThunderstormQuicklinkIcons.shared

    var body: some View {
        let items = screen.items
        // From the list just filtered, rather than filtering it again.
        let selected = items.first { $0.id == screen.selectedID } ?? items.first
        ThunderstormLibraryBrowserLayout(
            isEmpty: items.isEmpty,
            emptyText: store.quicklinks.isEmpty
                ? String(localized: "No quicklinks yet. Press ⌘N to make one.")
                : String(localized: "No quicklinks match."),
            selectedID: selected?.id
        ) {
            ForEach(items) { quicklink in
                ThunderstormLibraryBrowserRow(
                    title: quicklink.name,
                    symbolName: ThunderstormQuicklinkProvider.symbol(for: quicklink),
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
                .onTapGesture(count: 2) { ThunderstormLibraryActions.openQuicklink(quicklink.id) }
                .simultaneousGesture(TapGesture().onEnded { screen.selectedID = quicklink.id })
                .accessibilityAction { ThunderstormLibraryActions.openQuicklink(quicklink.id) }
            }
        } detail: {
            if let quicklink = selected {
                ThunderstormQuicklinkDetail(quicklink: quicklink)
            }
        }
    }
}

private struct ThunderstormQuicklinkDetail: View {
    let quicklink: ThunderstormQuicklink

    var body: some View {
        ThunderstormLibraryDetailPane(title: quicklink.name, symbolName: ThunderstormQuicklinkProvider.symbol(for: quicklink)) {
            Text(verbatim: quicklink.link)
                .font(.system(size: ThunderstormStyle.scaled(12), design: .monospaced))
                .foregroundStyle(ThunderstormStyle.Ink.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        } fields: {
            ThunderstormLibraryDetailField(
                title: String(localized: "Opens with"),
                value: quicklink.preferredAppBundleID.map { ThunderstormQuicklinkEditorScreen.appName(for: $0) }
                    ?? String(localized: "Default app")
            )
            if !quicklink.keyword.isEmpty {
                ThunderstormLibraryDetailField(title: String(localized: "Keyword"), value: quicklink.keyword)
            }
            ThunderstormLibraryDetailField(
                title: String(localized: "Hotkey"),
                value: ThunderstormLibraryBrowserKeys.hotkey(forCommandID: quicklink.commandID)
            )
            if let created = quicklink.created {
                ThunderstormLibraryDetailField(
                    title: String(localized: "Created"),
                    value: created.formatted(date: .abbreviated, time: .shortened)
                )
            }
            if !quicklink.isActive {
                ThunderstormLibraryDetailField(title: String(localized: "Status"), value: String(localized: "Off"))
            }
        }
    }
}

// MARK: - Snippets

@MainActor
final class ThunderstormSnippetBrowserScreen: ThunderstormScreen {
    static let screenID = "thunderstorm.snippets"

    @Published var selectedID: UUID?
    /// The list as shown: sorted, then filtered by the query.
    @Published private(set) var items: [ThunderstormSnippet] = []
    private var all: [ThunderstormSnippet] = []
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
        reload(ThunderstormSnippetStore.shared.snippets)
        // The new list arrives with the change, so the screen follows it in
        // the same turn.
        storeObserver = ThunderstormSnippetStore.shared.$snippets
            .dropFirst()
            .sink { [weak self] snippets in self?.reload(snippets) }
    }

    var selected: ThunderstormSnippet? {
        items.first { $0.id == selectedID } ?? items.first
    }

    override func queryDidChange(_ query: String) {
        refilter()
        selectedID = items.first?.id
    }

    private func reload(_ snippets: [ThunderstormSnippet]) {
        all = snippets.sorted(by: ThunderstormSnippetStore.listOrder)
        searchKeys = Dictionary(
            all.map { snippet in
                (snippet.id, [snippet.name, snippet.keyword, snippet.text]
                    .map(ThunderstormStringUtilities.normalized)
                    .joined(separator: "\n"))
            },
            uniquingKeysWith: { first, _ in first }
        )
        refilter()
    }

    private func refilter() {
        let needle = ThunderstormStringUtilities.normalized(query)
        items = needle.isEmpty ? all : all.filter { searchKeys[$0.id]?.contains(needle) == true }
    }

    override func makeBody() -> AnyView {
        AnyView(ThunderstormSnippetBrowserView(screen: self, store: .shared))
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        ThunderstormLibraryBrowserKeys.handle(
            event,
            query: query,
            ids: items.map(\.id),
            selected: selected?.id,
            select: { [weak self] in self?.selectedID = $0 },
            delete: { [weak self] in
                guard let id = self?.selected?.id else { return }
                ThunderstormLibraryActions.confirmDeleteSnippet(id)
            }
        )
    }

    override var actionsTitle: String? { selected?.name }

    override var primaryAction: ThunderstormMenuItem? {
        guard let snippet = selected else {
            return ThunderstormMenuItem(id: "library.create", title: String(localized: "Create Snippet"), symbolName: "plus", shortcut: ["↵"]) {
                ThunderstormLibraryEditors.presentSnippetEditor()
            }
        }
        return ThunderstormMenuItem(
            id: "open",
            title: String(localized: "Paste Snippet"),
            symbolName: "doc.on.clipboard",
            shortcut: ["↵"]
        ) {
            ThunderstormLibraryActions.pasteSnippet(snippet.id)
        }
    }

    override var actions: [ThunderstormMenuItem] {
        var items: [ThunderstormMenuItem] = []
        if let snippet = selected {
            if let primary = primaryAction { items.append(primary) }
            items.append(ThunderstormMenuItem(
                id: "library.copySnippet",
                title: String(localized: "Copy to Clipboard"),
                symbolName: "doc.on.doc",
                chord: ThunderstormKeyChord("c", [.command, .shift])
            ) {
                ThunderstormLibraryActions.copySnippet(snippet.id)
            })
            if let file = ThunderstormSnippetStore.shared.fileURL(of: snippet.id) {
                items.append(ThunderstormMenuItem(
                    id: "reveal",
                    title: String(localized: "Show in Finder"),
                    symbolName: "folder",
                    chord: ThunderstormKeyChord(.returnKey, [.command])
                ) {
                    ThunderstormLibraryActions.reveal(file)
                })
            }
            items.append(ThunderstormMenuItem(
                id: "library.edit",
                title: String(localized: "Edit Snippet…"),
                symbolName: "pencil",
                startsSection: true,
                chord: ThunderstormKeyChord("e", [.command])
            ) {
                ThunderstormLibraryEditors.editSnippet(snippet.id)
            })
            items.append(ThunderstormMenuItem(
                id: "library.duplicate",
                title: String(localized: "Duplicate Snippet"),
                symbolName: "plus.square.on.square",
                chord: ThunderstormKeyChord("d", [.command])
            ) { [weak self] in
                if let copy = ThunderstormSnippetStore.shared.duplicate(snippet.id) {
                    self?.selectedID = copy.id
                    ThunderstormStatus.success(String(localized: "Snippet duplicated"))
                }
            })
            items.append(ThunderstormMenuItem(
                id: "library.pin",
                title: snippet.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                symbolName: snippet.isPinned ? "pin.slash" : "pin",
                chord: ThunderstormKeyChord(".", [.command])
            ) {
                ThunderstormSnippetStore.shared.setPinned(!snippet.isPinned, for: snippet.id)
                ThunderstormStatus.success(snippet.isPinned ? String(localized: "Unpinned") : String(localized: "Pinned"))
            })
        }
        items.append(ThunderstormMenuItem(
            id: "library.create",
            title: String(localized: "Create Snippet"),
            symbolName: "plus",
            startsSection: true,
            chord: ThunderstormKeyChord("n", [.command])
        ) {
            ThunderstormLibraryEditors.presentSnippetEditor()
        })
        items.append(ThunderstormMenuItem(
            id: "library.import",
            title: String(localized: "Import Snippets…"),
            symbolName: "square.and.arrow.down"
        ) {
            ThunderstormLibraryTransfer.importSnippets(inLauncher: true)
        })
        items.append(ThunderstormMenuItem(
            id: "library.export",
            title: String(localized: "Export Snippets…"),
            symbolName: "square.and.arrow.up",
            isEnabled: !ThunderstormSnippetStore.shared.snippets.isEmpty
        ) {
            ThunderstormLibraryTransfer.exportSnippets(inLauncher: true)
        })
        if let snippet = selected {
            items.append(ThunderstormMenuItem(
                id: "library.delete",
                title: String(localized: "Delete Snippet…"),
                symbolName: "trash",
                startsSection: true,
                shortcut: ["⌘", "⌫"],
                isDestructive: true
            ) {
                ThunderstormLibraryActions.confirmDeleteSnippet(snippet.id)
            })
        }
        return items
    }
}

private struct ThunderstormSnippetBrowserView: View {
    @ObservedObject var screen: ThunderstormSnippetBrowserScreen
    @ObservedObject var store: ThunderstormSnippetStore

    var body: some View {
        let items = screen.items
        // From the list just filtered, rather than filtering it again.
        let selected = items.first { $0.id == screen.selectedID } ?? items.first
        ThunderstormLibraryBrowserLayout(
            isEmpty: items.isEmpty,
            emptyText: store.snippets.isEmpty
                ? String(localized: "No snippets yet. Press ⌘N to make one.")
                : String(localized: "No snippets match."),
            selectedID: selected?.id
        ) {
            ForEach(items) { snippet in
                ThunderstormLibraryBrowserRow(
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
                .onTapGesture(count: 2) { ThunderstormLibraryActions.pasteSnippet(snippet.id) }
                .simultaneousGesture(TapGesture().onEnded { screen.selectedID = snippet.id })
                .accessibilityAction { ThunderstormLibraryActions.pasteSnippet(snippet.id) }
            }
        } detail: {
            if let snippet = selected {
                ThunderstormSnippetDetail(snippet: snippet, fileURL: store.fileURL(of: snippet.id))
            }
        }
    }
}

private struct ThunderstormSnippetDetail: View {
    let snippet: ThunderstormSnippet
    let fileURL: URL?

    var body: some View {
        let rendering = ThunderstormPlaceholders.preview(snippet.text)
        ThunderstormLibraryDetailPane(
            title: snippet.name,
            symbolName: snippet.format == .markdown ? "doc.richtext" : "text.quote"
        ) {
            ThunderstormPlaceholderPreview(rendering: rendering, lineLimit: 12)
        } fields: {
            if !snippet.keyword.isEmpty {
                ThunderstormLibraryDetailField(title: String(localized: "Keyword"), value: snippet.keyword)
            }
            ThunderstormLibraryDetailField(
                title: String(localized: "Hotkey"),
                value: ThunderstormLibraryBrowserKeys.hotkey(forCommandID: snippet.commandID)
            )
            ThunderstormLibraryDetailField(
                title: String(localized: "Characters"),
                value: rendering.text.count.formatted()
            )
            ThunderstormLibraryDetailField(
                title: String(localized: "Format"),
                value: snippet.format == .markdown ? String(localized: "Markdown") : String(localized: "Plain text")
            )
            if let fileURL {
                ThunderstormLibraryDetailField(title: String(localized: "File"), value: fileURL.lastPathComponent)
            }
            if let created = snippet.created {
                ThunderstormLibraryDetailField(
                    title: String(localized: "Created"),
                    value: created.formatted(date: .abbreviated, time: .shortened)
                )
            }
            if !snippet.isEnabled {
                ThunderstormLibraryDetailField(title: String(localized: "Status"), value: String(localized: "Off"))
            }
        }
    }
}

// MARK: - Shared pieces

@MainActor
enum ThunderstormLibraryBrowserKeys {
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
        if ThunderstormKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) { step = 1 }
        if ThunderstormKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) { step = -1 }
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
        ThunderstormEntryStore.shared.hotkey(for: ThunderstormEntryID.command(commandID))?.description
            ?? String(localized: "None")
    }
}

/// The list on the left, the detail on the right.
private struct ThunderstormLibraryBrowserLayout<Rows: View, Detail: View>: View {
    let isEmpty: Bool
    let emptyText: String
    let selectedID: UUID?
    @ViewBuilder let rows: Rows
    @ViewBuilder let detail: Detail

    private typealias Style = ThunderstormStyle

    var body: some View {
        if isEmpty {
            ThunderstormEmptyResults(text: emptyText, symbolName: "tray")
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
private struct ThunderstormLibraryBrowserRow: View, Equatable {
    let title: String
    let symbolName: String
    let icon: NSImage?
    let trailing: String?
    let isPinned: Bool
    let isDisabled: Bool
    let isSelected: Bool

    @State private var hovered = false

    private typealias Style = ThunderstormStyle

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
        .thunderstormArmedHover($hovered)
        // One element for VoiceOver: its name, pin and keyword, as a button
        // that says when it is the selected one.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The right-hand pane: the item's name, its body, then its fields.
private struct ThunderstormLibraryDetailPane<Content: View, Fields: View>: View {
    let title: String
    let symbolName: String
    @ViewBuilder let content: Content
    @ViewBuilder let fields: Fields

    private typealias Style = ThunderstormStyle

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

private struct ThunderstormLibraryDetailField: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: ThunderstormStyle.Gap.standard) {
            Text(verbatim: title)
                .font(ThunderstormStyle.Fonts.listAccessory)
                .foregroundStyle(ThunderstormStyle.Ink.tertiary)
                .frame(width: ThunderstormStyle.scaled(90), alignment: .leading)
            Text(verbatim: value)
                .font(ThunderstormStyle.Fonts.listAccessory)
                .foregroundStyle(ThunderstormStyle.Ink.primary)
                .lineLimit(2)
                .textSelection(.enabled)
        }
    }
}
