import DroppyKit
//
//  ThunderstormClipboardScreen.swift
//  Droppy
//
//  The launcher's Clipboard screen: Droppy's clipboard history in a list on
//  the left (pinned, favorites, then by day, newest first, with the newest
//  entry highlighted) and the highlighted entry in full on the right. Opened
//  by Tab from root search, by the "Clipboard History" command, or by that
//  command's hotkey, which opens it on its own.
//
//  Keys: ↑ ↓ (⌃N ⌃P) move and ⇧↑ ⇧↓ select more than one. ↵ pastes into the
//  app the launcher came from (or copies, with "Return copies clipboard
//  items" on) and ⌘↵ does the other; ⌥↵ pastes and comes back; ⇧⌘↵ pastes
//  as plain text; ⌘1 to ⌘0 paste pinned entries 1 to 10; ⌘. pins or unpins;
//  ⇧⌘F favorites; ⌘Y Quick Look; ⇧⌘T copies the text in an image; ⌘O
//  opens a file or link; ⌥⌘↵ shows a file in Finder; ⌥⌘C copies its path;
//  ⌘P and ⇧⌘P step through the type filters; ⌃X deletes; ⌃⇧X clears the
//  history (pinned, favorite and tagged entries stay). Typing "images:"
//  (or any type's name and a colon) sets that filter. Escape clears the
//  search, then a selection of several, then goes back.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class ThunderstormClipboardScreen: ThunderstormScreen {
    static let screenID = "clipboard"

    /// What the list shows.
    @Published private(set) var listing: ThunderstormClipboardListing = .empty
    /// The highlighted entry.
    @Published private(set) var selectedID: UUID?
    /// More entries selected with it (⇧↑ ⇧↓, ⌘-click, ⇧-click).
    @Published private(set) var extraSelection: Set<UUID> = []
    @Published private(set) var kindFilter: ThunderstormClipboardKind?
    @Published private(set) var tagFilter: UUID?
    /// False until the first listing is in, so the screen never says
    /// "empty" for the beat a large history takes.
    @Published private(set) var hasLoaded = false
    /// Changes when the keyboard moved the highlight, and only then: the
    /// list follows it. A click never scrolls.
    @Published private(set) var revealToken = 0

    /// The most entries one selection holds.
    static let selectionLimit = 50

    private var anchorID: UUID?
    private var pendingSelection: UUID?
    private var searchTask: Task<Void, Never>?
    private var observers: Set<AnyCancellable> = []
    private var lastSelectedIndex = 0
    /// The query the current selection was chosen for; a new query picks
    /// a new highlight, a refresh of the same one keeps it.
    private var selectionQuery: ThunderstormClipboardQuery?

    init(
        selecting itemID: UUID? = nil,
        query initialQuery: String = "",
        kind: ThunderstormClipboardKind? = nil,
        tag: UUID? = nil
    ) {
        super.init(
            id: Self.screenID,
            title: String(localized: "Clipboard History"),
            symbolName: "doc.on.clipboard",
            searchPlaceholder: String(localized: "Search clipboard…")
        )
        pendingSelection = itemID
        kindFilter = kind
        tagFilter = tag
        observe()
        if initialQuery.isEmpty {
            refresh()
        } else {
            query = initialQuery
        }
    }

    // MARK: - Observation

    private func observe() {
        let manager = ClipboardManager.shared
        // A burst of captures or a delete lands as one refresh.
        manager.$history
            .dropFirst()
            .debounce(for: .milliseconds(80), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &observers)
        manager.$tags
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &observers)
        // Text read out of files arrives in the background.
        ThunderstormClipboardTextIndex.shared.$revision
            .dropFirst()
            .debounce(for: .milliseconds(600), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.currentQuery.trimmedText.isEmpty else { return }
                self.refresh()
            }
            .store(in: &observers)
        // The filters start over each time the launcher opens again, even
        // when it opens where it was.
        ThunderstormWindowController.shared.palette.presentations
            .sink { [weak self] _ in self?.resetFilters() }
            .store(in: &observers)
    }

    // MARK: - Query

    var currentQuery: ThunderstormClipboardQuery {
        ThunderstormClipboardQuery(
            text: query,
            kind: kindFilter,
            tagID: tagFilter,
            searchesRecognizedText: ThunderstormClipboardTextIndex.isEnabled
        )
    }

    override func queryDidChange(_ query: String) {
        // "images: invoice" is the Images filter and a search for invoice.
        // A type filter replaces a tag filter, as a click on its chip does,
        // so the chip bar never shows one filter while two apply.
        if let prefix = ThunderstormClipboardKind.parsePrefix(query) {
            tagFilter = nil
            kindFilter = prefix.kind
            self.query = prefix.rest
            return
        }
        refresh()
    }

    func setKindFilter(_ kind: ThunderstormClipboardKind?) {
        tagFilter = nil
        kindFilter = kind
        refresh()
    }

    func setTagFilter(_ tagID: UUID?) {
        kindFilter = nil
        tagFilter = tagID
        refresh()
    }

    /// The filters in order: everything, each type, then each tag.
    enum Filter: Hashable {
        case all
        case kind(ThunderstormClipboardKind)
        case tag(UUID)
    }

    var activeFilter: Filter {
        if let kindFilter { return .kind(kindFilter) }
        if let tagFilter { return .tag(tagFilter) }
        return .all
    }

    var availableFilters: [Filter] {
        var filters: [Filter] = [.all] + ThunderstormClipboardKind.filterOrder.map { .kind($0) }
        if Self.tagsEnabled {
            filters += ClipboardManager.shared.tags.map { .tag($0.id) }
        }
        return filters
    }

    func apply(_ filter: Filter) {
        switch filter {
        case .all: setKindFilter(nil)
        case .kind(let kind): setKindFilter(kind)
        case .tag(let id): setTagFilter(id)
        }
    }

    /// ⌘P and ⇧⌘P.
    func stepFilter(by step: Int) {
        let filters = availableFilters
        let current = filters.firstIndex(of: activeFilter) ?? 0
        apply(filters[(current + step + filters.count) % filters.count])
    }

    private func resetFilters() {
        guard kindFilter != nil || tagFilter != nil else { return }
        kindFilter = nil
        tagFilter = nil
        refresh()
    }

    static var tagsEnabled: Bool {
        UserDefaults.standard.object(forKey: AppPreferenceKey.clipboardTagsEnabled) as? Bool
            ?? PreferenceDefault.clipboardTagsEnabled
    }

    // MARK: - Listing

    private func makeInputs() -> ThunderstormClipboardSearch.Inputs {
        let manager = ClipboardManager.shared
        let enabled = ClipboardManager.isFeatureEnabled
        if enabled { manager.bootstrapIfNeeded() }
        var tagNames: [UUID: String] = [:]
        for tag in manager.tags where tagNames[tag.id] == nil {
            tagNames[tag.id] = tag.name
        }
        return ThunderstormClipboardSearch.Inputs(
            history: enabled ? manager.history : [],
            tagNames: tagNames,
            tagsEnabled: Self.tagsEnabled,
            pinnedBeforeFavorites: ClipboardManager.pinnedBeforeFavorites,
            recognizedText: ThunderstormClipboardTextIndex.isEnabled ? ThunderstormClipboardTextIndex.shared.snapshot : [:]
        )
    }

    /// Lists the history again for what is typed and filtered. An empty
    /// search of an ordinary history lists at once; a search runs off the
    /// main thread, and a newer one cancels it.
    func refresh() {
        searchTask?.cancel()
        let query = currentQuery
        let inputs = makeInputs()
        if query.trimmedText.isEmpty, inputs.history.count <= 2_000 {
            searchTask = nil
            apply(ThunderstormClipboardSearch.listing(for: query, inputs: inputs), for: query)
            return
        }
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000)
            guard !Task.isCancelled else { return }
            let listing = await Self.computeListing(query, inputs)
            guard !Task.isCancelled, let self else { return }
            self.apply(listing, for: query)
        }
    }

    @concurrent
    private nonisolated static func computeListing(
        _ query: ThunderstormClipboardQuery,
        _ inputs: ThunderstormClipboardSearch.Inputs
    ) async -> ThunderstormClipboardListing {
        ThunderstormClipboardSearch.listing(for: query, inputs: inputs)
    }

    private func apply(_ listing: ThunderstormClipboardListing, for query: ThunderstormClipboardQuery) {
        self.listing = listing
        hasLoaded = true
        let rows = listing.rows
        let ids = Set(rows.map(\.item.id))
        extraSelection = extraSelection.filter { ids.contains($0) }

        if let pendingSelection, ids.contains(pendingSelection) {
            self.pendingSelection = nil
            select(pendingSelection, revealing: true)
        } else if selectionQuery == query, let selectedID, ids.contains(selectedID) {
            // The same search, refreshed: the highlight stays put.
        } else if selectionQuery == query, selectedID != nil, !rows.isEmpty {
            // Its entry went (deleted): the one now in its place.
            selectedID = rows[min(lastSelectedIndex, rows.count - 1)].item.id
        } else {
            // A new search starts at its best row; an empty one at the
            // newest entry.
            selectedID = query.trimmedText.isEmpty ? listing.newestRow?.item.id : rows.first?.item.id
            revealToken &+= 1
        }
        selectionQuery = query
        if let selectedID, let index = rows.firstIndex(where: { $0.item.id == selectedID }) {
            lastSelectedIndex = index
        }
        if rows.isEmpty { selectedID = nil }
    }

    // MARK: - Selection

    var selectedMatch: ThunderstormClipboardMatch? {
        guard let selectedID else { return nil }
        return listing.rows.first { $0.item.id == selectedID }
    }

    /// The highlighted entry and the others selected with it, top to bottom.
    var selectedItems: [ClipboardItem] {
        guard let selectedID else { return [] }
        if extraSelection.isEmpty {
            return selectedMatch.map { [$0.item] } ?? []
        }
        let chosen = extraSelection.union([selectedID])
        return listing.rows.map(\.item).filter { chosen.contains($0.id) }
    }

    func isSelected(_ id: UUID) -> Bool {
        id == selectedID || extraSelection.contains(id)
    }

    /// A click. ⇧ selects the run from the last plain click, ⌘ adds or
    /// removes one entry.
    func click(_ id: UUID, modifiers: NSEvent.ModifierFlags) {
        let modifiers = modifiers.intersection([.command, .shift])
        if modifiers.contains(.shift) {
            selectRange(to: id)
        } else if modifiers.contains(.command) {
            toggleInSelection(id)
        } else {
            extraSelection = []
            anchorID = id
            select(id, revealing: false)
        }
    }

    /// ↑ ↓ and, with ⇧, a run of entries.
    func move(by step: Int, extending: Bool) {
        let rows = listing.rows
        guard !rows.isEmpty else { return }
        let current = selectedID.flatMap { id in rows.firstIndex { $0.item.id == id } }
        let target = current.map { min(max($0 + step, 0), rows.count - 1) } ?? 0
        let id = rows[target].item.id
        if extending {
            if anchorID == nil { anchorID = selectedID ?? id }
            selectRange(to: id)
            revealToken &+= 1
        } else {
            extraSelection = []
            anchorID = id
            select(id, revealing: true)
        }
    }

    private func select(_ id: UUID, revealing: Bool) {
        selectedID = id
        if let index = listing.rows.firstIndex(where: { $0.item.id == id }) {
            lastSelectedIndex = index
        }
        if revealing { revealToken &+= 1 }
    }

    /// The run from the anchor to `id`, at most `selectionLimit` long. A run
    /// that would be longer is cut short at the anchor's end, so the row
    /// clicked or stepped to is always in it, with the highlight.
    private func selectRange(to id: UUID) {
        let rows = listing.rows.map(\.item.id)
        guard let target = rows.firstIndex(of: id) else { return }
        let anchor = anchorID.flatMap { rows.firstIndex(of: $0) } ?? selectedID.flatMap { rows.firstIndex(of: $0) } ?? target
        let lower: Int
        let upper: Int
        if target >= anchor {
            lower = max(anchor, target - Self.selectionLimit + 1)
            upper = target
        } else {
            lower = target
            upper = min(anchor, target + Self.selectionLimit - 1)
        }
        extraSelection = Set(rows[lower...upper]).subtracting([id])
        select(id, revealing: false)
    }

    private func toggleInSelection(_ id: UUID) {
        guard let selectedID else {
            select(id, revealing: false)
            return
        }
        if id == selectedID {
            // Taking the highlighted one out moves the highlight to another.
            guard let next = extraSelection.first else { return }
            extraSelection.remove(next)
            select(next, revealing: false)
        } else if extraSelection.contains(id) {
            extraSelection.remove(id)
        } else if extraSelection.count + 1 < Self.selectionLimit {
            extraSelection.insert(selectedID)
            extraSelection.remove(id)
            select(id, revealing: false)
        }
        anchorID = id
    }

    // MARK: - Screen

    override func makeBody() -> AnyView {
        AnyView(ThunderstormClipboardScreenView(screen: self))
    }

    override func didAppear() {
        // Reading text in copied files that stopped on battery carries on
        // here once the Mac is plugged in again: plugging in posts nothing
        // the index hears.
        ThunderstormClipboardTextIndex.shared.resumeIfPowerReturned()
    }

    override func willDisappear() {
        searchTask?.cancel()
        searchTask = nil
        ThunderstormQuickLook.shared.dismiss()
    }

    /// Escape with the search empty: a selection of several goes back to
    /// one first.
    override func goBack() -> Bool {
        guard !extraSelection.isEmpty else { return false }
        extraSelection = []
        return true
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if ThunderstormKeyChord.nextRow.matches(event) {
            move(by: 1, extending: false)
            return true
        }
        if ThunderstormKeyChord.previousRow.matches(event) {
            move(by: -1, extending: false)
            return true
        }
        switch event.keyCode {
        case 125 where modifiers.isEmpty || modifiers == [.shift]:
            move(by: 1, extending: modifiers == [.shift])
            return true
        case 126 where modifiers.isEmpty || modifiers == [.shift]:
            move(by: -1, extending: modifiers == [.shift])
            return true
        case 36 where modifiers == [.option], 76 where modifiers == [.option]:
            pasteKeepingLauncher()
            return true
        default:
            break
        }
        // ⌘1 to ⌘0: the pinned entries, in their order.
        for slot in 0..<10 where ThunderstormKeyChord.quickOpen(slot: slot).matches(event) {
            pastePinned(at: slot)
            return true
        }
        return false
    }

    // MARK: - Doing

    func pasteSelection(plainText: Bool = false) {
        ThunderstormClipboardActions.paste(selectedItems, plainText: plainText)
    }

    func copySelection() {
        ThunderstormClipboardActions.copy(selectedItems, closingLauncher: true)
    }

    /// Return, as "Return copies clipboard items" says.
    func performReturn() {
        if ThunderstormClipboardActions.returnCopies {
            copySelection()
        } else {
            pasteSelection()
        }
    }

    /// A double click on a row.
    func performReturn(on id: UUID) {
        if !isSelected(id) { click(id, modifiers: []) }
        performReturn()
    }

    func pastePinned(at slot: Int) {
        let pinned = listing.pinnedRows
        guard pinned.indices.contains(slot) else {
            let key = String(ThunderstormSearchModel.quickOpenKey(for: slot))
            ThunderstormStatus.neutral(String(localized: "Nothing pinned at ⌘\(key)"))
            return
        }
        ThunderstormClipboardActions.paste([pinned[slot].item])
    }

    /// ⌥↵: pastes, then the launcher comes back on this screen, where it
    /// was. The app being pasted into has to be in front for the paste, so
    /// the launcher steps aside for that moment.
    func pasteKeepingLauncher() {
        let items = selectedItems
        guard !items.isEmpty else { return }
        let controller = ThunderstormWindowController.shared
        let wasStandalone = controller.palette.standalone?.key == ThunderstormHotkeysFeature.screenPrefix + Self.screenID
        let text = query
        let kind = kindFilter
        let tag = tagFilter
        let selection = selectedID
        controller.dismissForExternalAction {
            ClipboardManager.shared.paste(items: items)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                withMainThreadIsolation {
                    ThunderstormClipboardScreen.reopen(query: text, kind: kind, tag: tag, selecting: selection, standalone: wasStandalone)
                }
            }
        }
    }

    private static func reopen(
        query: String,
        kind: ThunderstormClipboardKind?,
        tag: UUID?,
        selecting: UUID?,
        standalone: Bool
    ) {
        let controller = ThunderstormWindowController.shared
        // Opened for something else meanwhile: leave it be.
        guard !controller.isVisible else { return }
        let open: @MainActor (ThunderstormSearchModel) -> Void = { _ in
            // "Return to root search" may have kept the screen.
            guard !(controller.palette.topScreen is ThunderstormClipboardScreen) else { return }
            controller.palette.push(ThunderstormClipboardScreen(selecting: selecting, query: query, kind: kind, tag: tag))
        }
        if standalone {
            controller.showStandalone(key: ThunderstormHotkeysFeature.screenPrefix + screenID, open: open)
        } else {
            controller.show()
            guard !(controller.palette.topScreen is ThunderstormClipboardScreen) else { return }
            controller.palette.push(ThunderstormClipboardScreen(selecting: selecting, query: query, kind: kind, tag: tag))
        }
    }

    // MARK: - Footer and ⌘K

    override var actionsTitle: String? {
        let items = selectedItems
        if items.count > 1 {
            return String(localized: "clipboard.preview.selected-item-count", defaultValue: "\(items.count) items selected")
        }
        return selectedMatch?.title
    }

    override var primaryAction: ThunderstormMenuItem? {
        let count = selectedItems.count
        guard count > 0 else { return nil }
        if ThunderstormClipboardActions.returnCopies {
            return ThunderstormMenuItem(
                id: "clipboard.copy",
                title: count > 1
                    ? String(localized: "thunderstorm.clipboard.copy-item-count", defaultValue: "Copy \(count) Items")
                    : String(localized: "Copy to Clipboard"),
                symbolName: "doc.on.doc",
                shortcut: ["↵"]
            ) { [weak self] in
                self?.copySelection()
            }
        }
        return ThunderstormMenuItem(
            id: "clipboard.paste",
            title: count > 1
                ? String(localized: "clipboard.selection.paste-item-count", defaultValue: "Paste \(count) Items")
                : String(localized: "Paste"),
            symbolName: "doc.on.clipboard",
            shortcut: ["↵"]
        ) { [weak self] in
            self?.pasteSelection()
        }
    }

    override var actions: [ThunderstormMenuItem] {
        menuItems(for: selectedItems, isSelection: true)
    }

    /// Every action for `items`, in menu order. ⌘K asks for the selection;
    /// a right click for the one entry under the pointer.
    func menuItems(for items: [ClipboardItem], isSelection: Bool = false) -> [ThunderstormMenuItem] {
        var menu: [ThunderstormMenuItem] = []

        if !items.isEmpty {
            menu += deliveryItems(for: items, isSelection: isSelection)
        }
        if items.count == 1, let item = items.first {
            menu += entryItems(for: item)
        }
        if !items.isEmpty {
            menu.append(ThunderstormClipboardActions.pinItem(for: items, startsSection: true))
        }
        if items.count == 1, let item = items.first {
            menu += metadataItems(for: item)
        }
        menu += filterItems(for: items.count == 1 ? items.first : nil)
        menu.append(ThunderstormMenuItem(
            id: "clipboard.settings",
            title: String(localized: "Clipboard Settings…"),
            symbolName: "gearshape",
            startsSection: true
        ) {
            ThunderstormClipboardActions.openClipboardSettings()
        })
        if !items.isEmpty {
            menu.append(ThunderstormClipboardActions.deleteItem(for: items, startsSection: true) { [weak self] in
                self?.extraSelection = []
            })
        }
        menu.append(ThunderstormMenuItem(
            id: "clipboard.clear",
            title: String(localized: "Clear History…"),
            symbolName: "trash.slash",
            startsSection: items.isEmpty,
            chord: ThunderstormClipboardActions.clearChord,
            isDestructive: true
        ) {
            ThunderstormClipboardActions.confirmClearHistory()
        })
        return menu
    }

    /// Paste, copy and their variants.
    private func deliveryItems(for items: [ClipboardItem], isSelection: Bool) -> [ThunderstormMenuItem] {
        let copies = ThunderstormClipboardActions.returnCopies
        let paste = ThunderstormMenuItem(
            id: "clipboard.paste",
            title: items.count > 1
                ? String(localized: "clipboard.selection.paste-item-count", defaultValue: "Paste \(items.count) Items")
                : String(localized: "Paste"),
            symbolName: "doc.on.clipboard",
            chord: copies ? ThunderstormClipboardActions.alternateChord : ThunderstormKeyChord(.returnKey)
        ) {
            ThunderstormClipboardActions.paste(items)
        }
        let copy = ThunderstormMenuItem(
            id: "clipboard.copy",
            title: items.count > 1
                ? String(localized: "thunderstorm.clipboard.copy-item-count", defaultValue: "Copy \(items.count) Items")
                : String(localized: "Copy to Clipboard"),
            symbolName: "doc.on.doc",
            chord: copies ? ThunderstormKeyChord(.returnKey) : ThunderstormClipboardActions.alternateChord
        ) {
            ThunderstormClipboardActions.copy(items, closingLauncher: true)
        }
        var menu = copies ? [copy, paste] : [paste, copy]
        if isSelection {
            menu.append(ThunderstormMenuItem(
                id: "clipboard.pasteKeepOpen",
                title: String(localized: "Paste and Keep Open"),
                symbolName: "arrow.uturn.backward.circle",
                chord: ThunderstormClipboardActions.keepOpenChord
            ) { [weak self] in
                self?.pasteKeepingLauncher()
            })
        }
        if ThunderstormClipboardActions.offersPlainText(items) {
            menu.append(ThunderstormMenuItem(
                id: "clipboard.pastePlain",
                title: String(localized: "Paste as Plain Text"),
                symbolName: "textformat",
                chord: ThunderstormClipboardActions.plainTextChord
            ) {
                ThunderstormClipboardActions.paste(items, plainText: true)
            })
        }
        return menu
    }

    /// What an entry is, as its row worked it out when the list was built;
    /// worked out here only for an entry the list no longer shows.
    private func listedKind(of item: ClipboardItem) -> ThunderstormClipboardKind? {
        if let match = selectedMatch, match.item.id == item.id { return match.kind }
        if let match = listing.rows.first(where: { $0.item.id == item.id }) { return match.kind }
        return ThunderstormClipboardKind.kind(of: item)
    }

    /// What one entry's kind offers: open it, find it, look at it, read it.
    /// Built whenever the launcher reads `actions` (every step of the
    /// highlight), so nothing here reads a whole clip or writes a file:
    /// Quick Look makes its file only when it is chosen.
    private func entryItems(for item: ClipboardItem) -> [ThunderstormMenuItem] {
        var menu: [ThunderstormMenuItem] = []
        let kind = listedKind(of: item)
        if let url = ThunderstormClipboardActions.openableURL(of: item, kind: kind) {
            let isFile = url.isFileURL
            let isMail = url.scheme?.lowercased() == "mailto"
            menu.append(ThunderstormMenuItem(
                id: "clipboard.open",
                title: isFile ? String(localized: "Open") : (isMail ? String(localized: "Write Email") : String(localized: "Open Link")),
                symbolName: isFile ? "arrow.up.forward.app" : (isMail ? "envelope" : "safari"),
                startsSection: true,
                chord: ThunderstormKeyChord("o", [.command])
            ) {
                ThunderstormClipboardActions.open(url)
            })
            if isFile {
                menu.append(ThunderstormMenuItem(
                    id: "clipboard.reveal",
                    title: String(localized: "Show in Finder"),
                    symbolName: "folder",
                    chord: ThunderstormKeyChord(.returnKey, [.command, .option])
                ) {
                    ThunderstormClipboardActions.reveal(url)
                })
                menu.append(ThunderstormMenuItem(
                    id: "copyPath",
                    title: String(localized: "Copy Path"),
                    symbolName: "link"
                ) {
                    ThunderstormClipboardActions.copyString(url.path, confirmation: String(localized: "Path copied"))
                })
            }
        }
        if ThunderstormClipboardActions.offersQuickLook(item) {
            menu.append(ThunderstormMenuItem(
                id: "quickLook",
                title: String(localized: "Quick Look"),
                symbolName: "eye",
                startsSection: menu.isEmpty,
                chord: ThunderstormKeyChord("y", [.command])
            ) {
                // ⌘Y again closes it, without writing the clip out first.
                if ThunderstormQuickLook.shared.isVisible {
                    ThunderstormQuickLook.shared.dismiss()
                    return
                }
                guard let lookURL = ThunderstormClipboardActions.quickLookURL(of: item) else {
                    NSSound.beep()
                    return
                }
                ThunderstormQuickLook.shared.toggle(lookURL)
            })
        }
        if ThunderstormClipboardActions.canRecognizeText(in: item) {
            menu.append(ThunderstormMenuItem(
                id: "clipboard.copyText",
                title: String(localized: "Copy Text (OCR)"),
                symbolName: "text.viewfinder",
                startsSection: menu.isEmpty,
                chord: ThunderstormKeyChord("t", [.command, .shift])
            ) {
                ThunderstormClipboardActions.copyRecognizedText(from: item)
            })
        }
        if !item.isConcealed, kind == .color, let color = ThunderstormClipboardService.colorValue(of: item) {
            let notations: [(String, String)] = [
                (String(localized: "Copy HEX"), color.hex),
                (String(localized: "Copy RGB"), color.rgb),
                (String(localized: "Copy HSL"), color.hsl),
            ]
            for (offset, notation) in notations.enumerated() {
                menu.append(ThunderstormMenuItem(
                    id: "clipboard.copyColor\(offset)",
                    title: notation.0,
                    symbolName: "paintpalette",
                    startsSection: offset == 0
                ) {
                    ThunderstormClipboardActions.copyString(notation.1, confirmation: String(localized: "Copied to clipboard"))
                })
            }
        }
        if !item.isConcealed, item.type == .text || item.type == .url, let text = item.content, !text.isEmpty {
            menu.append(ThunderstormMenuItem(
                id: "library.saveAsSnippet",
                title: String(localized: "Save as Snippet…"),
                symbolName: "text.badge.plus",
                startsSection: true
            ) {
                ThunderstormLibraryEditors.presentSnippetEditor(ThunderstormLibraryEditors.SnippetPrefill(text: text))
            })
        }
        return menu
    }

    /// Favorite, name and tag.
    private func metadataItems(for item: ClipboardItem) -> [ThunderstormMenuItem] {
        var menu: [ThunderstormMenuItem] = []
        menu.append(ThunderstormMenuItem(
            id: "clipboard.favorite",
            title: item.isFavorite ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites"),
            symbolName: item.isFavorite ? "star.slash" : "star",
            chord: ThunderstormKeyChord("f", [.command, .shift])
        ) {
            ClipboardManager.shared.toggleFavorite(item)
        })
        menu.append(ThunderstormMenuItem(
            id: "clipboard.rename",
            title: String(localized: "Rename…"),
            symbolName: "pencil"
        ) {
            ThunderstormClipboardActions.presentRename(for: item)
        })
        guard Self.tagsEnabled else { return menu }
        let manager = ClipboardManager.shared
        for tag in manager.tags where tag.id != item.tagId {
            menu.append(ThunderstormMenuItem(
                id: "clipboard.tag.\(tag.id.uuidString)",
                title: String(localized: "Tag as “\(tag.name)”"),
                symbolName: "tag"
            ) {
                manager.assignTag(tag, to: item)
            })
        }
        if item.tagId != nil {
            menu.append(ThunderstormMenuItem(
                id: "clipboard.untag",
                title: String(localized: "Remove Tag"),
                symbolName: "tag.slash"
            ) {
                manager.removeTagFromItem(item)
            })
        }
        return menu
    }

    /// The type filters.
    private func filterItems(for item: ClipboardItem?) -> [ThunderstormMenuItem] {
        var menu: [ThunderstormMenuItem] = []
        menu.append(ThunderstormMenuItem(
            id: "clipboard.nextFilter",
            title: String(localized: "Next Filter"),
            symbolName: "line.3.horizontal.decrease.circle",
            startsSection: true,
            chord: ThunderstormKeyChord("p", [.command])
        ) { [weak self] in
            self?.stepFilter(by: 1)
        })
        menu.append(ThunderstormMenuItem(
            id: "clipboard.previousFilter",
            title: String(localized: "Previous Filter"),
            symbolName: "line.3.horizontal.decrease.circle",
            chord: ThunderstormKeyChord("p", [.command, .shift])
        ) { [weak self] in
            self?.stepFilter(by: -1)
        })
        if activeFilter != .all {
            menu.append(ThunderstormMenuItem(
                id: "clipboard.showAll",
                title: String(localized: "Show All Items"),
                symbolName: "tray.full"
            ) { [weak self] in
                self?.apply(.all)
            })
        } else if let item, let kind = listedKind(of: item) {
            menu.append(ThunderstormMenuItem(
                id: "clipboard.showKind",
                title: String(localized: "Show Only \(kind.title)"),
                symbolName: kind.symbolName
            ) { [weak self] in
                self?.apply(.kind(kind))
            })
        }
        return menu
    }
}
