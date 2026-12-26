import DroppyKit
//
//  ThunderstormMenuSearchScreen.swift
//  Droppy
//
//  "Search Menu Items": every enabled item in the menus of the app
//  Thunderstorm opened over, with its shortcut. With nothing typed, the
//  items are grouped under their top-level menu in menu order; typing
//  merges them into one ranked list, each with its path ("File › Export").
//
//  Keys: ↑ ↓ (⌃N ⌃P) move, ↵ runs the item in its app, ⇧⌘C copies its
//  path, ⌘R reads the menus again.
//

import AppKit
import Combine
import SwiftUI

/// The items under one top-level menu.
struct ThunderstormMenuGroup: Identifiable {
    /// The menu's place in the menu bar.
    let id: Int
    let title: String
    let entries: [ThunderstormMenuItemEntry]
}

@MainActor
final class ThunderstormMenuSearchScreen: ThunderstormScreen {
    static let screenID = "thunderstorm.menuSearch"

    /// What the list shows, in its order.
    @Published private(set) var rows: [ThunderstormMenuItemEntry] = []
    /// With nothing typed: `rows`, under their menus.
    @Published private(set) var groups: [ThunderstormMenuGroup] = []
    @Published var selectedID: Int?

    private var providerObserver: AnyCancellable?

    init() {
        super.init(
            id: Self.screenID,
            title: Self.title(),
            symbolName: "filemenu.and.selection",
            searchPlaceholder: String(localized: "Search menu items…")
        )
        providerObserver = ThunderstormMenuSearchProvider.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.providerChanged() }
        rebuild()
    }

    /// The app's name, which is what the screen is about.
    private static func title() -> String {
        let name = ThunderstormMenuSearchProvider.shared.appName
        return name.isEmpty ? String(localized: "Search Menu Items") : name
    }

    var isGrouped: Bool {
        query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var current: ThunderstormMenuItemEntry? {
        rows.first { $0.id == selectedID } ?? rows.first
    }

    override func didAppear() {
        if ThunderstormMenuSearchProvider.shared.state == .notAllowed {
            ThunderstormNavigationAccess.request(
                because: String(localized: "Allie needs Accessibility access to read the menus of the app in front.")
            )
        }
    }

    override func queryDidChange(_ query: String) {
        selectedID = nil
        rebuild()
    }

    private func providerChanged() {
        let title = Self.title()
        if self.title != title { self.title = title }
        rebuild()
    }

    private func rebuild() {
        let entries = ThunderstormMenuSearchProvider.shared.entries
        if isGrouped {
            rows = entries
            var built: [ThunderstormMenuGroup] = []
            var start = 0
            while start < entries.count {
                let menuIndex = entries[start].indexPath.first ?? 0
                var end = start
                while end < entries.count, (entries[end].indexPath.first ?? 0) == menuIndex {
                    end += 1
                }
                built.append(ThunderstormMenuGroup(
                    id: menuIndex,
                    title: entries[start].topLevel,
                    entries: Array(entries[start..<end])
                ))
                start = end
            }
            groups = built
        } else {
            rows = ThunderstormMenuSearchRanking.rank(entries, query: query).map(\.entry)
            groups = []
        }
        if let selectedID, rows.contains(where: { $0.id == selectedID }) { return }
        selectedID = rows.first?.id
    }

    func select(_ entry: ThunderstormMenuItemEntry) {
        selectedID = entry.id
    }

    func run(_ entry: ThunderstormMenuItemEntry) {
        ThunderstormMenuPressing.run(entry)
    }

    // MARK: Keys

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        var step = 0
        if ThunderstormKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) { step = 1 }
        if ThunderstormKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) { step = -1 }
        guard step != 0 else { return false }
        guard !rows.isEmpty else { return true }
        let index = current.flatMap { current in rows.firstIndex { $0.id == current.id } } ?? 0
        selectedID = rows[min(max(index + step, 0), rows.count - 1)].id
        return true
    }

    // MARK: Actions

    override var actionsTitle: String? { current?.title }

    override var primaryAction: ThunderstormMenuItem? {
        let provider = ThunderstormMenuSearchProvider.shared
        switch provider.state {
        case .notAllowed:
            return ThunderstormMenuItem(
                id: "open",
                title: String(localized: "Open Accessibility Settings"),
                symbolName: "lock.shield",
                shortcut: ["↵"]
            ) {
                ThunderstormNavigationAccess.openSettings()
            }
        case .excluded:
            return ThunderstormMenuItem(
                id: "open",
                title: String(localized: "Include in Menu Search"),
                symbolName: "filemenu.and.selection",
                shortcut: ["↵"]
            ) {
                ThunderstormMenuSearchProvider.shared.includeCurrentApp()
            }
        case .noApp, .reading, .read:
            guard let entry = current else { return nil }
            return ThunderstormMenuItem(
                id: "open",
                title: String(localized: "Run Menu Item"),
                symbolName: "filemenu.and.selection",
                shortcut: ["↵"]
            ) { [weak self] in
                self?.run(entry)
            }
        }
    }

    override var actions: [ThunderstormMenuItem] {
        let provider = ThunderstormMenuSearchProvider.shared
        var items: [ThunderstormMenuItem] = []
        if let primary = primaryAction { items.append(primary) }
        if let entry = current, case .read = provider.state {
            items.append(ThunderstormMenuItem(
                id: "menuSearch.copyPath",
                title: String(localized: "Copy Menu Path"),
                symbolName: "doc.on.doc",
                startsSection: true,
                chord: ThunderstormKeyChord("c", [.command, .shift])
            ) {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(entry.fullPath, forType: .string)
                ThunderstormStatus.success(String(localized: "Menu path copied"))
            })
        }
        switch provider.state {
        case .read, .reading:
            items.append(ThunderstormMenuItem(
                id: "menuSearch.reload",
                title: String(localized: "Read Menus Again"),
                symbolName: "arrow.clockwise",
                startsSection: items.count == 1,
                chord: ThunderstormKeyChord("r", [.command])
            ) {
                ThunderstormMenuSearchProvider.shared.reload()
            })
            if provider.bundleID != nil {
                items.append(ThunderstormMenuItem(
                    id: "menuSearch.leaveOut",
                    title: String(localized: "Leave Out of Menu Search"),
                    symbolName: "eye.slash"
                ) {
                    ThunderstormMenuSearchProvider.shared.leaveOutCurrentApp()
                    ThunderstormStatus.success(String(localized: "Left out of menu search"))
                })
            }
        case .noApp, .notAllowed, .excluded:
            break
        }
        return items
    }

    override func makeBody() -> AnyView {
        AnyView(ThunderstormMenuSearchView(screen: self, provider: .shared))
    }
}

// MARK: - The view

private struct ThunderstormMenuSearchView: View {
    @ObservedObject var screen: ThunderstormMenuSearchScreen
    @ObservedObject var provider: ThunderstormMenuSearchProvider

    private typealias Style = ThunderstormStyle

    var body: some View {
        switch provider.state {
        case .noApp:
            empty(String(localized: "Open Vela over an app to search its menus."))
        case .notAllowed:
            empty(String(localized: "Vela needs Accessibility to read menus."), symbolName: "lock.shield")
        case .excluded:
            empty(String(localized: "Menu search is off for \(provider.appName)."), symbolName: "eye.slash")
        case .reading:
            ThunderstormEmptyResults(text: String(localized: "Reading menus…"), isSearching: true)
                .padding(.bottom, Style.Metric.footerHeight)
        case .read(let outcome):
            if provider.entries.isEmpty {
                empty(outcome == .timedOut
                    ? String(localized: "\(provider.appName) took too long to answer.")
                    : String(localized: "\(provider.appName) has no menus Vela can read."))
            } else if screen.rows.isEmpty {
                empty(String(localized: "No menu items match."))
            } else {
                list(outcome: outcome)
            }
        }
    }

    private func empty(_ text: String, symbolName: String = "filemenu.and.selection") -> some View {
        ThunderstormEmptyResults(text: text, symbolName: symbolName)
            .padding(.bottom, Style.Metric.footerHeight)
    }

    private func list(outcome: ThunderstormMenuReadOutcome) -> some View {
        let currentID = screen.current?.id
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if screen.isGrouped {
                        ForEach(Array(screen.groups.enumerated()), id: \.element.id) { index, group in
                            ThunderstormSectionHeader(title: group.title, isFirst: index == 0)
                            ForEach(group.entries) { entry in
                                row(entry, location: entry.path.dropFirst().dropLast().joined(separator: " › "), isSelected: entry.id == currentID)
                            }
                        }
                    } else {
                        ForEach(screen.rows) { entry in
                            row(entry, location: entry.location, isSelected: entry.id == currentID)
                        }
                    }
                    if outcome == .truncated {
                        Text(verbatim: String(localized: "Showing the first \(provider.entries.count) items."))
                            .font(Style.Fonts.listAccessory)
                            .foregroundStyle(Style.Ink.tertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, Style.Gap.standard)
                    }
                }
                .padding(.horizontal, Style.Gap.standard)
                .padding(.top, Style.Gap.tight)
                .padding(.bottom, Style.Metric.footerHeight + Style.Gap.standard)
            }
            .scrollIndicators(.hidden)
            .onChange(of: screen.selectedID) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
        }
    }

    private func row(_ entry: ThunderstormMenuItemEntry, location: String, isSelected: Bool) -> some View {
        ThunderstormMenuItemRow(entry: entry, location: location, isSelected: isSelected)
            .equatable()
            .id(entry.id)
            .onTapGesture(count: 2) { screen.run(entry) }
            .simultaneousGesture(TapGesture().onEnded { screen.select(entry) })
    }
}

/// Equatable, so a selection step redraws the two rows it moves between.
private struct ThunderstormMenuItemRow: View, Equatable {
    let entry: ThunderstormMenuItemEntry
    /// The menus above the item that its group's title does not say.
    let location: String
    let isSelected: Bool

    @State private var hovered = false

    private typealias Style = ThunderstormStyle

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entry == rhs.entry && lhs.location == rhs.location && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        HStack(spacing: Style.Gap.relaxed) {
            Text(verbatim: entry.title)
                .font(Style.Fonts.listTitle)
                .foregroundStyle(Style.Ink.primary)
                .lineLimit(1)
                .layoutPriority(1)

            if !location.isEmpty {
                Text(verbatim: location)
                    .font(Style.Fonts.listTitle)
                    .foregroundStyle(Style.Ink.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            Spacer(minLength: Style.Gap.standard)

            if !entry.shortcut.isEmpty {
                ThunderstormKeyCaps(caps: entry.shortcut, style: isSelected ? .filled : .outline)
            }
        }
        .padding(.horizontal, Style.Gap.standard)
        .padding(.vertical, Style.Gap.snug)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: ThunderstormLayout.resultsRowHeight)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                .fill(isSelected ? Style.Ink.selectedRow : (hovered ? Style.Ink.hoveredRow : Color.clear))
        )
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
