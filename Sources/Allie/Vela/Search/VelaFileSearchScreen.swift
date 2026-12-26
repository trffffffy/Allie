import DroppyKit
//
//  ThunderstormFileSearchScreen.swift
//  Droppy
//
//  "Search Files": a screen of its own for files and folders, opened by its
//  command (and its hotkey), by Space on the empty root search, and by the
//  "Search files" fallback with the typed text. Results on the left, the
//  highlighted file in detail on the right (`ThunderstormFileDetailPane`).
//
//  Keys: ↑ ↓ (⌃N ⌃P) move, ↵ opens, ⌘1 to ⌘0 open the first ten rows, ⌘Y
//  Quick Look, ⌘K every action (`ThunderstormFileActions`), ⌘P the filter:
//  All, Folders, Documents, Images, Audio, Video, Archives, Code, and a
//  Finder tag. With the filter up, ↑ ↓ ← → move through it, ↵ or a digit
//  picks, ⌘P or Escape closes it (and Escape closes only it, before the
//  launcher clears the search: `dismissOverlay`). The filter starts at All
//  on every open.
//
//  Nothing typed lists the files the Mac says were opened in the last 30
//  days or changed in the last 3, newest first. The screen says why it is
//  empty: nothing searched yet, nothing found (for the kind picked),
//  no folders to search, or the system index not answering.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class ThunderstormFileSearchScreen: ThunderstormScreen {
    static let screenID = "files.search"

    enum Phase: Equatable {
        case searching
        case done
        /// The system index would not answer and nothing else did.
        case unavailable
    }

    /// One row of the filter menu: a kind, or a tag (nil: any).
    enum FilterEntry: Hashable {
        case kind(ThunderstormFileTypeFilter)
        case tag(Int?)
    }

    @Published private(set) var hits: [ThunderstormFileHit] = []
    @Published private(set) var phase: Phase = .searching
    @Published private(set) var selectedPath: String?
    @Published private(set) var typeFilter: ThunderstormFileTypeFilter = .anyKind
    /// A Finder colour picked in the filter menu.
    @Published private(set) var tagColor: Int?
    /// No folder is searched at all (File search page).
    @Published private(set) var hasNoScopes = false
    @Published private(set) var isFilterMenuOpen = false
    @Published private(set) var filterMenuIndex = 0

    /// What the rows on screen were found for.
    private(set) var listedQuery = ThunderstormFileQuery("")
    private(set) var listsRecents = true

    /// The detail pane's reader, observed by the pane alone.
    let previewLoader = ThunderstormFilePreviewLoader()

    private var searchTask: Task<Void, Never>?
    private var generation = 0
    /// Until the user moves it, the highlight stays on the first row as
    /// results arrive.
    private var selectionFollowsTop = true
    private var observers: [AnyCancellable] = []

    static let filterEntries: [FilterEntry] =
        ThunderstormFileTypeFilter.allCases.map { FilterEntry.kind($0) }
        + [FilterEntry.tag(nil)]
        + ThunderstormFileTags.colorOrder.map { FilterEntry.tag($0) }

    init(query: String = "") {
        super.init(
            id: ThunderstormFileSearchScreen.screenID,
            title: String(localized: "Search Files"),
            symbolName: "doc.text.magnifyingglass",
            searchPlaceholder: String(localized: "Search files…")
        )
        if !query.isEmpty { self.query = query }
        observeChanges()
    }

    /// The searched folders, what is left out, or a switch changed: search
    /// again with what is typed.
    private func observeChanges() {
        // The folders the system index is asked for are worked out once per
        // appearance; a change to the searched folders starts over. This
        // arrives before the exclusions' notification that searches again.
        NotificationCenter.default.publisher(for: ThunderstormFileScopes.didChange)
            .sink { _ in ThunderstormFileSearchEngine.invalidateSpotlightScopes() }
            .store(in: &observers)
        // A change to the searched folders posts this one too.
        NotificationCenter.default.publisher(for: ThunderstormFileExclusions.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.search(immediately: true) }
            .store(in: &observers)
        ThunderstormFileSearchSettings.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.search(immediately: true) }
            .store(in: &observers)
    }

    // MARK: - Searching

    override func queryDidChange(_ query: String) {
        if isFilterMenuOpen { isFilterMenuOpen = false }
        selectionFollowsTop = true
        search(immediately: false)
    }

    override func didAppear() {
        // A folder made in the home folder since the last time is searched.
        ThunderstormFileSearchEngine.invalidateSpotlightScopes()
        Task(priority: .utility) { await ThunderstormPathIndex.shared.warm() }
        ThunderstormFileTextIndex.screenOpened()
        search(immediately: true)
    }

    override func willDisappear() {
        searchTask?.cancel()
        previewLoader.cancel()
        ThunderstormQuickLook.shared.dismiss()
    }

    /// Runs the search for what is typed and the filter, a beat after the
    /// last keystroke.
    func search(immediately: Bool) {
        searchTask?.cancel()
        generation += 1
        let generation = self.generation
        let request = ThunderstormFileSearchEngine.request(for: query, typeFilter: typeFilter, tagColor: tagColor)
        if hasNoScopes != request.scopes.isEmpty { hasNoScopes = request.scopes.isEmpty }
        if phase != .searching { phase = .searching }
        searchTask = Task { [weak self] in
            if !immediately {
                try? await Task.sleep(nanoseconds: 110_000_000)
            }
            guard !Task.isCancelled else { return }
            await ThunderstormFileSearchEngine.run(request) { [weak self] stage in
                self?.apply(stage, generation: generation, request: request)
            }
        }
    }

    private func apply(_ stage: ThunderstormFileSearchEngine.Stage, generation: Int, request: ThunderstormFileSearchEngine.Request) {
        guard generation == self.generation else { return }
        listedQuery = request.query
        listsRecents = request.listsRecents
        hits = stage.hits
        let next: Phase = stage.isFinal ? (stage.isUnavailable ? .unavailable : .done) : .searching
        if phase != next { phase = next }
        if selectionFollowsTop || !stage.hits.contains(where: { $0.path == selectedPath }) {
            select(stage.hits.first?.path)
        } else {
            showSelection()
        }
    }

    // MARK: - Selection

    var selectedHit: ThunderstormFileHit? {
        guard let selectedPath else { return nil }
        return hits.first { $0.path == selectedPath }
    }

    func select(_ path: String?) {
        if selectedPath != path { selectedPath = path }
        showSelection()
    }

    /// The pane and Quick Look follow the highlight; the rows beside it are
    /// read ahead.
    private func showSelection() {
        let hit = selectedHit
        var neighbors: [ThunderstormFileHit] = []
        if let hit, let index = hits.firstIndex(of: hit) {
            if index + 1 < hits.count { neighbors.append(hits[index + 1]) }
            if index + 2 < hits.count { neighbors.append(hits[index + 2]) }
            if index > 0 { neighbors.append(hits[index - 1]) }
        }
        previewLoader.show(hit, neighbors: neighbors)
        ThunderstormQuickLook.shared.follow(hit?.url)
    }

    private func step(by offset: Int) {
        guard !hits.isEmpty else { return }
        selectionFollowsTop = false
        let current = selectedHit.flatMap { hits.firstIndex(of: $0) } ?? 0
        select(hits[min(max(current + offset, 0), hits.count - 1)].path)
    }

    /// A click on a row.
    func choose(_ hit: ThunderstormFileHit) {
        selectionFollowsTop = false
        select(hit.path)
    }

    func open(_ hit: ThunderstormFileHit) {
        ThunderstormFileOperations.open(hit, query: query)
    }

    /// After a move, a copy or the Trash: the list again, keeping the place.
    private func refresh() {
        selectionFollowsTop = false
        search(immediately: true)
    }

    // MARK: - Filter

    func toggleFilterMenu() {
        if isFilterMenuOpen {
            isFilterMenuOpen = false
            return
        }
        filterMenuIndex = Self.filterEntries.firstIndex(of: .kind(typeFilter)) ?? 0
        isFilterMenuOpen = true
    }

    func pick(_ entry: FilterEntry) {
        switch entry {
        case .kind(let filter):
            if typeFilter != filter { typeFilter = filter }
        case .tag(let color):
            if tagColor != color { tagColor = color }
        }
        isFilterMenuOpen = false
        selectionFollowsTop = true
        search(immediately: true)
    }

    private func moveFilterHighlight(by offset: Int) {
        let count = Self.filterEntries.count
        filterMenuIndex = min(max(filterMenuIndex + offset, 0), count - 1)
    }

    /// The menu's two columns: kinds, then tags.
    static var kindCount: Int { ThunderstormFileTypeFilter.allCases.count }

    // MARK: - Keys

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if ThunderstormKeyChord.dropdown.matches(event) {
            toggleFilterMenu()
            return true
        }
        if isFilterMenuOpen {
            return handleFilterMenuKey(event, modifiers: modifiers)
        }
        if ThunderstormKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) {
            step(by: 1)
            return true
        }
        if ThunderstormKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) {
            step(by: -1)
            return true
        }
        if event.keyCode == 121, modifiers.isEmpty {
            step(by: 8)
            return true
        }
        if event.keyCode == 116, modifiers.isEmpty {
            step(by: -8)
            return true
        }
        for slot in 0..<10 where ThunderstormKeyChord.quickOpen(slot: slot).matches(event) {
            if hits.indices.contains(slot) { open(hits[slot]) }
            return true
        }
        return false
    }

    private func handleFilterMenuKey(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) -> Bool {
        if ThunderstormKeyChord.nextRow.matches(event) {
            moveFilterHighlight(by: 1)
            return true
        }
        if ThunderstormKeyChord.previousRow.matches(event) {
            moveFilterHighlight(by: -1)
            return true
        }
        guard modifiers.isEmpty else { return false }
        switch event.keyCode {
        case 125:
            moveFilterHighlight(by: 1)
        case 126:
            moveFilterHighlight(by: -1)
        case 124:
            if filterMenuIndex < Self.kindCount {
                filterMenuIndex = min(filterMenuIndex + Self.kindCount, Self.filterEntries.count - 1)
            }
        case 123:
            if filterMenuIndex >= Self.kindCount {
                filterMenuIndex = min(filterMenuIndex - Self.kindCount, Self.kindCount - 1)
            }
        case 36, 76:
            pick(Self.filterEntries[filterMenuIndex])
        default:
            // 1 to 8: a kind, straight away.
            if let digit = event.charactersIgnoringModifiers.flatMap({ Int($0) }), (1...Self.kindCount).contains(digit) {
                pick(Self.filterEntries[digit - 1])
                return true
            }
            return false
        }
        return true
    }

    override func goBack() -> Bool {
        dismissOverlay()
    }

    /// Escape with the ⌘P filter up: the launcher asks this before it
    /// clears the search or closes, so Escape closes the filter and nothing
    /// else.
    @discardableResult
    override func dismissOverlay() -> Bool {
        guard isFilterMenuOpen else { return false }
        isFilterMenuOpen = false
        return true
    }

    // MARK: - Actions

    override func makeBody() -> AnyView {
        AnyView(ThunderstormFileSearchView(screen: self))
    }

    override var actionsTitle: String? { selectedHit?.name }

    override var primaryAction: ThunderstormMenuItem? {
        if hasNoScopes { return settingsItem(startsSection: false, isPrimary: true) }
        guard let hit = selectedHit else { return nil }
        return ThunderstormFileActions.openItem(hit, query: query)
    }

    override var actions: [ThunderstormMenuItem] {
        var items: [ThunderstormMenuItem] = []
        if let hit = selectedHit {
            items += ThunderstormFileActions.screenItems(for: hit, query: query) { [weak self] in
                self?.refresh()
            }
        }
        items.append(ThunderstormMenuItem(
            id: "files.filter",
            title: String(localized: "Filter…"),
            symbolName: "line.3.horizontal.decrease.circle",
            startsSection: !items.isEmpty,
            chord: ThunderstormKeyChord.dropdown
        ) { [weak self] in
            self?.toggleFilterMenu()
        })
        let searchesContents = ThunderstormFileSearchSettings.shared.searchesContents
        items.append(ThunderstormMenuItem(
            id: "files.contents",
            title: searchesContents
                ? String(localized: "Search Names Only")
                : String(localized: "Search File Contents"),
            symbolName: searchesContents ? "textformat" : "doc.text.magnifyingglass"
        ) {
            ThunderstormFileSearchSettings.shared.searchesContents.toggle()
        })
        items.append(settingsItem(startsSection: false, isPrimary: false))
        return items
    }

    private func settingsItem(startsSection: Bool, isPrimary: Bool) -> ThunderstormMenuItem {
        ThunderstormMenuItem(
            id: isPrimary ? "open" : "files.settings",
            title: String(localized: "File Search Settings…"),
            symbolName: "slider.horizontal.3",
            startsSection: startsSection,
            shortcut: isPrimary ? ["↵"] : nil
        ) {
            ThunderstormFileSearchFeature.openSettings()
        }
    }
}

// MARK: - The screen

private struct ThunderstormFileSearchView: View {
    @ObservedObject var screen: ThunderstormFileSearchScreen

    private typealias Style = ThunderstormStyle

    var body: some View {
        let hits = screen.hits
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ThunderstormFileSearchBar(screen: screen)
                if hits.isEmpty {
                    emptyState
                        .padding(.bottom, Style.Metric.footerHeight)
                } else {
                    ThunderstormFileResultList(screen: screen, hits: hits)
                }
            }
            .frame(width: hits.isEmpty ? nil : Style.Metric.windowWidth * Style.Metric.splitListFraction)
            .frame(maxWidth: hits.isEmpty ? CGFloat.infinity : nil, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .topTrailing) {
                if screen.isFilterMenuOpen {
                    ThunderstormFileFilterMenu(screen: screen)
                        .padding(.top, Style.scaled(30))
                        .padding(.trailing, Style.Gap.standard)
                        .transition(.opacity)
                }
            }
            .zIndex(1)

            if let hit = screen.selectedHit, !hits.isEmpty {
                Rectangle()
                    .fill(Style.Ink.divider)
                    .frame(width: Style.Metric.hairline)
                    .padding(.bottom, Style.Metric.footerHeight)
                ThunderstormFileDetailPane(hit: hit, loader: screen.previewLoader)
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if screen.hasNoScopes {
            ThunderstormEmptyResults(
                text: String(localized: "No folders are searched. Add one in File search settings."),
                symbolName: "folder.badge.questionmark"
            )
        } else if screen.phase == .unavailable {
            ThunderstormEmptyResults(
                text: String(localized: "File search is unavailable. Spotlight may be off for these folders."),
                symbolName: "exclamationmark.magnifyingglass"
            )
        } else if screen.phase == .searching {
            ThunderstormEmptyResults(text: String(localized: "Searching…"), isSearching: true)
        } else if screen.listsRecents {
            ThunderstormEmptyResults(
                text: String(localized: "Type to search your files."),
                symbolName: "doc.text.magnifyingglass"
            )
        } else if screen.listedQuery.tagText != nil || screen.tagColor != nil {
            ThunderstormEmptyResults(
                text: String(localized: "No files with that tag."),
                symbolName: "tag"
            )
        } else {
            ThunderstormEmptyResults(text: screen.typeFilter.emptyMessage, symbolName: screen.typeFilter.symbolName)
        }
    }
}

/// Above the list: what it shows, and the filter.
private struct ThunderstormFileSearchBar: View {
    @ObservedObject var screen: ThunderstormFileSearchScreen

    private typealias Style = ThunderstormStyle

    var body: some View {
        HStack(spacing: Style.Gap.snug) {
            Text(verbatim: screen.listsRecents ? String(localized: "Recent files") : String(localized: "Files"))
                .font(Style.Fonts.sectionTitle)
                .foregroundStyle(Style.Ink.tertiary)
            if screen.phase == .searching, !screen.hits.isEmpty {
                ProgressView()
                    .controlSize(.mini)
            }
            Spacer(minLength: Style.Gap.standard)
            Button {
                screen.toggleFilterMenu()
            } label: {
                HStack(spacing: Style.Gap.tight) {
                    Image(systemName: screen.typeFilter.symbolName)
                        .font(.system(size: Style.scaled(10), weight: .semibold))
                    Text(verbatim: screen.typeFilter.title)
                        .font(Style.Fonts.chip)
                    if let color = screen.tagColor.flatMap(ThunderstormFileTags.color(forIndex:)) {
                        Circle().fill(color).frame(width: Style.scaled(7), height: Style.scaled(7))
                    }
                    ThunderstormKeyCaps(caps: ["⌘", "P"])
                }
                .foregroundStyle(Style.Ink.secondary)
                .padding(.leading, Style.Gap.snug)
                .padding(.trailing, Style.Gap.hair)
                .padding(.vertical, Style.Gap.hair)
                .background(
                    RoundedRectangle(cornerRadius: Style.Corner.keycap, style: .continuous)
                        .fill(screen.typeFilter == .anyKind && screen.tagColor == nil ? Color.clear : Style.Ink.controlFill)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "Filter…"))
        }
        .padding(.horizontal, Style.Gap.loose)
        .frame(height: Style.scaled(26))
    }
}

/// The rows, kept scrolled to the highlight.
private struct ThunderstormFileResultList: View {
    @ObservedObject var screen: ThunderstormFileSearchScreen
    let hits: [ThunderstormFileHit]

    private typealias Style = ThunderstormStyle

    var body: some View {
        let selectedPath = screen.selectedPath
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(hits.enumerated()), id: \.element.id) { index, hit in
                        ThunderstormFileRow(
                            hit: hit,
                            isSelected: hit.path == selectedPath,
                            slotKey: index < 10 ? (index == 9 ? "0" : String(index + 1)) : nil,
                            showsDate: screen.listsRecents
                        )
                        .equatable()
                        .id(hit.path)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(hit.path == selectedPath ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { screen.choose(hit) }
                        .accessibilityAction(named: Text("Open")) { screen.open(hit) }
                        .onTapGesture(count: 2) { screen.open(hit) }
                        // Selects on the first mouse-up rather than after the
                        // double-click interval, as the Clipboard screen does.
                        .simultaneousGesture(TapGesture().onEnded { screen.choose(hit) })
                        .onDrag { NSItemProvider(object: hit.url as NSURL) }
                    }
                }
                .padding(.horizontal, Style.Gap.standard)
                .padding(.bottom, Style.Metric.footerHeight + Style.Gap.standard)
            }
            .scrollIndicators(.hidden)
            .onChange(of: selectedPath) { _, path in
                guard let path else { return }
                proxy.scrollTo(path)
            }
        }
    }
}

/// Equatable on what it draws, so a selection step redraws the two rows it
/// moves between, not every row on screen.
private struct ThunderstormFileRow: View, Equatable {
    let hit: ThunderstormFileHit
    let isSelected: Bool
    let slotKey: String?
    let showsDate: Bool

    @State private var hovered = false
    @State private var icon: NSImage?

    private typealias Style = ThunderstormStyle

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hit == rhs.hit
            && lhs.isSelected == rhs.isSelected
            && lhs.slotKey == rhs.slotKey
            && lhs.showsDate == rhs.showsDate
    }

    /// The icon as soon as the cache has it, so a row scrolled back into
    /// view draws it on its first frame.
    private var shownIcon: NSImage? {
        icon ?? ThunderstormIconProvider.shared.iconIfAvailable(for: hit.searchResult)
    }

    var body: some View {
        HStack(spacing: Style.Gap.relaxed) {
            Group {
                if let icon = shownIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: hit.isFolder ? "folder.fill" : "doc.fill")
                        .font(.system(size: Style.scaled(15), weight: .regular))
                        .foregroundStyle(Style.Ink.tertiary)
                }
            }
            .frame(width: Style.Metric.listIcon, height: Style.Metric.listIcon)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Style.Gap.snug) {
                    Text(verbatim: hit.name)
                        .font(Style.Fonts.listTitle)
                        .foregroundStyle(Style.Ink.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !hit.tags.isEmpty {
                        ThunderstormFileTagDots(tags: hit.tags)
                    }
                }
                Text(verbatim: hit.location)
                    .font(.system(size: Style.scaled(10)))
                    .foregroundStyle(Style.Ink.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .layoutPriority(1)

            Spacer(minLength: Style.Gap.tight)

            if slotKey != nil || accessory != nil {
                ThunderstormFileRowTrailing(slotKey: slotKey, accessory: accessory)
            }
        }
        .padding(.horizontal, Style.Gap.standard)
        .padding(.vertical, Style.Gap.tight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                .fill(isSelected ? Style.Ink.selectedRow : (hovered ? Style.Ink.hoveredRow : Color.clear))
        )
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
        .task(id: hit.path) {
            let result = hit.searchResult
            guard ThunderstormIconProvider.shared.iconIfAvailable(for: result) == nil else { return }
            icon = try? await ThunderstormIconProvider.shared.loadIcon(for: result)
        }
    }

    /// Why it is here when that is not its name, or when it was used.
    private var accessory: String? {
        switch hit.match {
        case .contents:
            return String(localized: "In contents")
        case .recognizedText:
            return String(localized: "Text in image")
        case .recent:
            guard showsDate, let date = hit.latestDate else { return nil }
            return date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
        case .name:
            return nil
        }
    }
}

/// A row's ⌘1…⌘0 while ⌘ is held, else why it is listed. Only this
/// observes the key (and nothing else of the pointer), so pressing it
/// redraws these, not every row.
private struct ThunderstormFileRowTrailing: View {
    let slotKey: String?
    let accessory: String?

    @ObservedObject private var command = ThunderstormPointerState.shared.command

    private typealias Style = ThunderstormStyle

    var body: some View {
        if let slotKey, command.isHeld {
            ThunderstormKeyCaps(caps: ["⌘", slotKey], style: .filled)
        } else if let accessory {
            Text(verbatim: accessory)
                .font(.system(size: Style.scaled(10)))
                .foregroundStyle(Style.Ink.tertiary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// ⌘P: the kinds on the left, the tags on the right.
private struct ThunderstormFileFilterMenu: View {
    @ObservedObject var screen: ThunderstormFileSearchScreen

    private typealias Style = ThunderstormStyle

    var body: some View {
        let entries = ThunderstormFileSearchScreen.filterEntries
        let kindCount = ThunderstormFileSearchScreen.kindCount
        HStack(alignment: .top, spacing: Style.Gap.tight) {
            column(title: String(localized: "Kind"), range: 0..<kindCount, entries: entries)
            column(title: String(localized: "Tags"), range: kindCount..<entries.count, entries: entries)
        }
        .padding(Style.Gap.tight)
        .frame(width: Style.scaled(340))
        .thunderstormMenuSurface(in: RoundedRectangle(cornerRadius: Style.Corner.menu, style: .continuous))
    }

    private func column(title: String, range: Range<Int>, entries: [ThunderstormFileSearchScreen.FilterEntry]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title)
                .font(Style.Fonts.sectionTitle)
                .foregroundStyle(Style.Ink.tertiary)
                .padding(.horizontal, Style.Gap.standard)
                .padding(.vertical, Style.Gap.hair)
            ForEach(Array(range), id: \.self) { index in
                ThunderstormFileFilterRow(
                    entry: entries[index],
                    number: index < ThunderstormFileSearchScreen.kindCount ? index + 1 : nil,
                    isChosen: isChosen(entries[index]),
                    isHighlighted: screen.filterMenuIndex == index
                ) {
                    screen.pick(entries[index])
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func isChosen(_ entry: ThunderstormFileSearchScreen.FilterEntry) -> Bool {
        switch entry {
        case .kind(let filter): return filter == screen.typeFilter
        case .tag(let color): return color == screen.tagColor
        }
    }
}

private struct ThunderstormFileFilterRow: View {
    let entry: ThunderstormFileSearchScreen.FilterEntry
    let number: Int?
    let isChosen: Bool
    let isHighlighted: Bool
    let onPick: () -> Void

    @State private var hovered = false

    private typealias Style = ThunderstormStyle

    var body: some View {
        HStack(spacing: Style.Gap.snug) {
            Group {
                switch entry {
                case .kind(let filter):
                    Image(systemName: filter.symbolName)
                        .font(.system(size: Style.scaled(11), weight: .medium))
                        .foregroundStyle(Style.Ink.menuGlyph)
                case .tag(let color?):
                    Circle()
                        .fill(ThunderstormFileTags.color(forIndex: color) ?? Style.Ink.secondary)
                        .frame(width: Style.scaled(9), height: Style.scaled(9))
                case .tag(nil):
                    Image(systemName: "tag")
                        .font(.system(size: Style.scaled(11), weight: .medium))
                        .foregroundStyle(Style.Ink.menuGlyph)
                }
            }
            .frame(width: Style.scaled(16))

            Text(verbatim: title)
                .font(Style.Fonts.menuItem)
                .foregroundStyle(Style.Ink.primary)
                .lineLimit(1)

            Spacer(minLength: Style.Gap.tight)

            if isChosen {
                Image(systemName: "checkmark")
                    .font(.system(size: Style.scaled(10), weight: .bold))
                    .foregroundStyle(Style.Ink.secondary)
            } else if let number {
                Text(verbatim: "\(number)")
                    .font(Style.Fonts.keycap)
                    .foregroundStyle(Style.Ink.tertiary)
            }
        }
        .padding(.horizontal, Style.Gap.standard)
        .frame(height: Style.scaled(26))
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.menuItem, style: .continuous)
                .fill(isHighlighted || hovered ? Style.Ink.hoveredMenuItem : Color.clear)
        )
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
        .onTapGesture(perform: onPick)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isHighlighted ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onPick() }
    }

    private var title: String {
        switch entry {
        case .kind(let filter): return filter.title
        case .tag(let color?): return ThunderstormFileTags.colorTitle(forIndex: color)
        case .tag(nil): return String(localized: "Any tag")
        }
    }
}
