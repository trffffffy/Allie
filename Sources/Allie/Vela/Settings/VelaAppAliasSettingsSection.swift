import DroppyKit
//
//  ThunderstormAppAliasSettingsSection.swift
//  Droppy
//
//  Thunderstorm's "Aliases and hidden items" page: the alias of every entry
//  that has one (an app, a System Settings page, a command, a droplet's
//  page), and every entry hidden from search with a switch to bring it back.
//  Both are kept by entry id in `ThunderstormEntryStore`; ⌘K in the launcher
//  sets them too.
//

import SwiftUI
import AppKit

/// Only ever a category page (`ThunderstormSettingsPages`), which is always a
/// native Form, so the body is a `Group` of Form sections.
struct ThunderstormAppAliasSettingsSection: View {
    @ObservedObject private var store = ThunderstormEntryStore.shared
    @State private var icons: [String: NSImage] = [:]
    @State private var showsEntryPicker = false
    /// Entry whose alias field should open for editing (the freshly added one).
    @State private var editingEntryID: String?
    /// The hidden entries as the page found them, plus any hidden since, so a
    /// row switched back on stays put until the page is left.
    @State private var listedHiddenIDs: [String] = []

    var body: some View {
        Group {
            aliasesSection
            hiddenSection
        }
    }

    // MARK: - Aliases

    private struct AliasRow: Identifiable {
        let entryID: String
        let alias: String
        let title: String
        var id: String { entryID + "\u{1F}" + alias }
    }

    private var aliasRows: [AliasRow] {
        var rows: [AliasRow] = []
        for entryID in store.aliasedEntryIDs {
            let title = ThunderstormEntryResolver.title(for: entryID)
            for alias in store.aliases(for: entryID) {
                rows.append(AliasRow(entryID: entryID, alias: alias, title: title))
            }
        }
        return rows.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// The explanation sits under the header, always, so it never disappears
    /// once the first alias exists; each alias is a row; and the Add button
    /// sits under the card on its trailing edge, which is where System
    /// Settings puts the button that acts on a list.
    ///
    /// The lifecycle hooks ride the header: a modifier on a Section reaches
    /// its rows, and the rows can be an empty `ForEach`.
    private var aliasesSection: some View {
        Section {
            ForEach(aliasRows) { row in
                aliasRow(row)
            }
        } header: {
            settingsSectionNote("Type an alias in Vela to put its app, page or command first.")
                .task(id: Set(store.aliasedEntryIDs).union(listedHiddenIDs)) {
                    await loadIcons(for: Array(Set(store.aliasedEntryIDs).union(listedHiddenIDs)))
                }
        } footer: {
            HStack {
                Spacer()
                addButton
                    .buttonStyle(.bordered)
            }
            // The same two numbers every footer button carries: 10pt under
            // the card and flush with its trailing edge.
            .padding(.top, 10)
            .padding(.trailing, -10)
        }
    }

    /// The System Settings shape of an editable entry, the way Text
    /// Replacements pairs "Replace" with "With": the entry is the row's
    /// label, the alias is the field in the control column and the remove
    /// button follows it.
    private func aliasRow(_ row: AliasRow) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                SettingsInlineEditField(
                    value: row.alias,
                    prompt: String(localized: "Alias"),
                    width: 200,
                    accessibilityTitle: String(localized: "Alias"),
                    startsEditing: editingEntryID == row.entryID
                ) { text in
                    editingEntryID = nil
                    rename(row, to: text)
                }
                Button {
                    store.removeAlias(row.alias, from: row.entryID)
                } label: {
                    // A bordered button's bezel takes its label's height, and
                    // the minus glyph is a 2pt bar: unframed it drew a sliver.
                    Image(systemName: "minus")
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.bordered)
                .help("Remove alias")
                .accessibilityLabel(Text("Remove alias"))
            }
        } label: {
            HStack(spacing: 6) {
                entryIcon(row.entryID)
                Text(verbatim: row.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private var addButton: some View {
        Button {
            showsEntryPicker = true
        } label: {
            Text("Add alias…")
        }
        .droppyPopover(isPresented: $showsEntryPicker, arrowEdge: .bottom, usesNativeChrome: true) {
            ThunderstormEntryPickerCard(
                onPick: { entry in
                    showsEntryPicker = false
                    add(entry)
                },
                onClose: { showsEntryPicker = false }
            )
        }
    }

    /// An entry gets one alias: one that has it already opens its field; a
    /// new one starts from the entry's own name, ready to be renamed.
    private func add(_ entry: ThunderstormSearchResult) {
        guard let entryID = entry.entryID else { return }
        let title = entry.title
        if store.alias(for: entryID) == nil,
           case .conflict(let owner) = store.setAlias(title, for: entryID, title: title) {
            confirmMove(alias: title, from: owner, to: title) {
                store.setAlias(title, for: entryID, title: title, takingOver: true)
                editingEntryID = entryID
            }
            return
        }
        DispatchQueue.main.async {
            editingEntryID = entryID
        }
    }

    private func rename(_ row: AliasRow, to text: String) {
        let cleaned = ThunderstormEntryStore.sanitizedAlias(text)
        guard !cleaned.isEmpty else { return }
        guard case .conflict(let owner) = store.renameAlias(row.alias, to: cleaned, for: row.entryID) else { return }
        confirmMove(alias: cleaned, from: owner, to: row.title) {
            store.renameAlias(row.alias, to: cleaned, for: row.entryID, takingOver: true)
        }
    }

    /// Two entries never share an alias: taking one asks first.
    private func confirmMove(alias: String, from owner: String, to title: String, move: @escaping @MainActor () -> Void) {
        let ownerTitle = ThunderstormEntryResolver.title(for: owner)
        Task { @MainActor in
            let moves = await DroppyNativeAlert.confirm(
                title: String(localized: "\(ownerTitle) already uses “\(alias)”"),
                message: String(localized: "Move the alias to \(title)?"),
                actionButtonTitle: String(localized: "Move"),
                style: .informational
            )
            if moves { move() }
        }
    }

    // MARK: - Hidden

    private var hiddenSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Hidden from search")
                settingsSectionNote("Hide a row with ⇧⌘H; its favorite, alias and hotkey keep working.")
            }
            .onAppear {
                listedHiddenIDs = sortedByTitle(Array(store.hiddenEntryIDs))
            }
            .onReceive(NotificationCenter.default.publisher(for: ThunderstormEntryStore.didChange)) { _ in
                let newlyHidden = store.hiddenEntryIDs.subtracting(listedHiddenIDs)
                guard !newlyHidden.isEmpty else { return }
                listedHiddenIDs = sortedByTitle(listedHiddenIDs + Array(newlyHidden))
            }
        } content: {
            if listedHiddenIDs.isEmpty {
                DropletSettingsCard {
                    DropletControlRow(
                        title: String(localized: "Nothing is hidden"),
                        localizesTitle: false
                    ) {
                        EmptyView()
                    }
                    .settingsSearchAnchor(Self.hiddenItemsAnchor)
                }
            } else {
                DropletSettingsCard {
                    ForEach(Array(listedHiddenIDs.enumerated()), id: \.element) { index, entryID in
                        DropletToggleRow(
                            title: ThunderstormEntryResolver.title(for: entryID),
                            leadingImage: icons[entryID] ?? ThunderstormSearchSourcesSettingsSection.blankIcon,
                            localizesTitle: false,
                            isOn: Binding(
                                get: { !store.isHidden(entryID) },
                                set: { shown in
                                    store.setHidden(!shown, for: entryID, title: nil)
                                }
                            )
                        )
                        .settingsSearchAnchorIfPresent(index == 0 ? Self.hiddenItemsAnchor : nil)
                    }
                }
            }
        }
    }

    static let hiddenItemsAnchor = "droplet-thunderstorm-hidden-items"

    private func sortedByTitle(_ entryIDs: [String]) -> [String] {
        var seen = Set<String>()
        return entryIDs
            .filter { seen.insert($0).inserted }
            .sorted {
                ThunderstormEntryResolver.title(for: $0)
                    .localizedStandardCompare(ThunderstormEntryResolver.title(for: $1)) == .orderedAscending
            }
    }

    // MARK: - Icons

    @ViewBuilder
    private func entryIcon(_ entryID: String) -> some View {
        Group {
            if let image = icons[entryID] {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                Color.clear
            }
        }
        .frame(width: 20, height: 20)
    }

    /// Every icon not loaded yet, assigned once so the page re-renders one
    /// time rather than once per icon.
    private func loadIcons(for entryIDs: [String]) async {
        var loaded = icons
        for entryID in entryIDs where loaded[entryID] == nil {
            if let image = await ThunderstormEntrySettingsIcon.icon(forEntryID: entryID) {
                loaded[entryID] = image
            }
        }
        guard !Task.isCancelled, loaded.count != icons.count else { return }
        icons = loaded
    }
}

// MARK: - Icons

/// An entry's icon at settings-row size: the app's own, the page's own, or
/// the command's symbol on a tile, the way System Settings draws its rows.
@MainActor
enum ThunderstormEntrySettingsIcon {
    static let points: CGFloat = 20

    static func icon(forEntryID entryID: String) async -> NSImage? {
        guard let row = ThunderstormEntryResolver.row(for: entryID) else {
            return MacSystemSettingsPaneIcons.symbolEnclosure("questionmark.app.dashed", points: points)
        }
        return await icon(for: row)
    }

    static func icon(for row: ThunderstormSearchResult) async -> NSImage? {
        if let pageID = row.systemSettingsPageID, let entry = MacSystemSettingsCatalog.entry(id: pageID) {
            return await MacSystemSettingsPaneIcons.shared.icon(for: entry, points: points)
        }
        if let commandID = row.commandID, commandID.hasPrefix("extension:"),
           let image = await ThunderstormExtensionCommandProvider.shared.loadIcon(forCommandID: commandID) {
            return MacSystemSettingsPaneIcons.rowImage(image, points: points)
        }
        if row.kind != .app, let symbolName = row.symbolName {
            return MacSystemSettingsPaneIcons.symbolEnclosure(symbolName, points: points)
        }
        guard let image = try? await ThunderstormIconProvider.shared.loadIcon(for: row) else { return nil }
        return MacSystemSettingsPaneIcons.rowImage(image, points: points)
    }
}

// MARK: - Entry picker popover

private enum EntryPickerMetrics {
    static let cardWidth: CGFloat = 380
    static let cardHeight: CGFloat = 460
    static let headerHeight: CGFloat = 52
}

/// Searchable chooser of every entry an alias can be given: applications,
/// System Settings pages, commands and droplet pages. Hosted by the Add
/// alias button's popover.
struct ThunderstormEntryPickerCard: View {
    let onPick: (ThunderstormSearchResult) -> Void
    let onClose: () -> Void

    @State private var entries: [ThunderstormSearchResult] = []
    @State private var isLoading = true
    @State private var query = ""
    // The popover retains resolved icons across searches without observing
    // each completion. The requesting row owns its image and hover state.
    @State private var iconCache = ThunderstormEntryPickerIconCache()

    private var filteredEntries: [ThunderstormSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }
        return entries.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            DroppySearchField(text: $query, prompt: String(localized: "Search"))
                .controlSize(.large)
                .accessibilityLabel(Text("Search"))
                .padding(.horizontal, 16)
                .padding(.bottom, 12)

            Divider().opacity(0.35)

            list
        }
        .frame(width: EntryPickerMetrics.cardWidth, height: EntryPickerMetrics.cardHeight)
        .task {
            await loadEntries()
        }
        .onExitCommand(perform: onClose)
    }

    private var header: some View {
        ZStack {
            Text("Choose what to name")
                .font(.system(size: 14, weight: .semibold))

            HStack {
                Spacer()
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: EntryPickerMetrics.headerHeight)
    }

    @ViewBuilder
    private var list: some View {
        let visible = filteredEntries
        if isLoading {
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visible.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "questionmark.app.dashed")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.tertiary)
                Text("No matches found.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(visible, id: \.id) { entry in
                        ThunderstormEntryPickerRow(entry: entry, iconCache: iconCache, onPick: onPick)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
        }
    }

    /// Applications from the same walk the launcher's index makes (off the
    /// main thread), then every page, command and droplet page available now.
    private func loadEntries() async {
        let apps = await Task.detached(priority: .userInitiated) {
            ThunderstormAppIndex.installedApplications()
        }.value
        guard !Task.isCancelled else { return }

        var rows: [ThunderstormSearchResult] = apps.map { app in
            ThunderstormEntryResolver.appRow(path: app.path, title: app.title, isRunning: false)
        }
        rows += MacSystemSettingsCatalog.allEntries.map { ThunderstormEntryResolver.settingsRow($0) }
        rows += ThunderstormCommandCatalog.shared.launcherDescriptors.map { ThunderstormEntryResolver.commandRow($0) }
        rows += ThunderstormIntegrationCatalog.shared.launcherDescriptors.map { ThunderstormEntryResolver.integrationRow($0) }

        var seen = Set<String>()
        entries = rows
            .filter { row in
                guard let entryID = row.entryID else { return false }
                return seen.insert(entryID).inserted
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        isLoading = false
    }
}

/// A presentation-local cache, intentionally unobserved. Icon arrivals must
/// not re-filter every entry or rebuild the picker.
@MainActor
private final class ThunderstormEntryPickerIconCache {
    var images: [String: NSImage] = [:]
}

private struct ThunderstormEntryPickerRow: View {
    let entry: ThunderstormSearchResult
    let iconCache: ThunderstormEntryPickerIconCache
    let onPick: (ThunderstormSearchResult) -> Void

    @State private var image: NSImage?
    @State private var isHovering = false

    var body: some View {
        Button {
            onPick(entry)
        } label: {
            HStack(spacing: 10) {
                Group {
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 22, height: 22)
                .task(id: entry.id) {
                    await loadIconIfNeeded()
                }

                Text(verbatim: entry.title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 8)

                Text(verbatim: entry.trailingLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                if isHovering {
                    RoundedRectangle(cornerRadius: DroppyRadius.small, style: .continuous)
                        .fill(AdaptiveColors.hoverBackgroundAuto)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
    }

    private func loadIconIfNeeded() async {
        guard image == nil else { return }
        if let cached = iconCache.images[entry.id] {
            image = cached
            return
        }
        guard let resolved = await ThunderstormEntrySettingsIcon.icon(for: entry), !Task.isCancelled else { return }
        iconCache.images[entry.id] = resolved
        image = resolved
    }
}
