import DroppyKit
//
//  ThunderstormActionMenu.swift
//  Droppy
//
//  The launcher's own menus: ⌘K (or a right click) on a row, and the footer
//  circle's menu. They are drawn inside the panel rather than as NSMenus so
//  the keyboard stays in the search field: the arrows move `state`, Return
//  activates, Escape closes, and ThunderstormView owns all of that. This view
//  only draws the list and reports pointer choices.
//

import Combine
import SwiftUI

struct ThunderstormMenuItem: Identifiable {
    let id: String
    let title: String
    let symbolName: String
    /// Draws a divider above this item.
    let beginsGroup: Bool
    /// The action's keyboard shortcut. The menu shows it on the right, and
    /// the launcher runs the action with it straight from the list while the
    /// row is highlighted (`ThunderstormView.runActionChord`). A row that
    /// declares none takes its id's standard one
    /// (`ThunderstormActionShortcuts`), if there is one.
    let chord: ThunderstormKeyChord?
    /// Key caps shown at the trailing edge, e.g. ["⌘", "↵"].
    let shortcut: [String]?
    let isDestructive: Bool
    let isEnabled: Bool
    let action: @MainActor () -> Void

    /// `shortcut` takes key caps (["⇧", "⌘", "F"]) and `chord` a chord;
    /// either one both shows the shortcut and makes it work.
    init(
        id: String,
        title: String,
        symbolName: String,
        startsSection: Bool = false,
        shortcut: [String]? = nil,
        chord: ThunderstormKeyChord? = nil,
        isDestructive: Bool = false,
        isEnabled: Bool = true,
        action: @escaping @MainActor () -> Void
    ) {
        let resolved = chord
            ?? shortcut.flatMap { ThunderstormKeyChord(caps: $0) }
            ?? ThunderstormActionShortcuts.standardChord(forActionID: id)
        self.id = id
        self.title = title
        self.symbolName = symbolName
        self.beginsGroup = startsSection
        self.chord = resolved
        self.shortcut = resolved?.caps ?? shortcut
        self.isDestructive = isDestructive
        self.isEnabled = isEnabled
        self.action = action
    }

    private init(copying item: ThunderstormMenuItem, beginsGroup: Bool, action: @escaping @MainActor () -> Void) {
        id = item.id
        title = item.title
        symbolName = item.symbolName
        self.beginsGroup = beginsGroup
        chord = item.chord
        shortcut = item.shortcut
        isDestructive = item.isDestructive
        isEnabled = item.isEnabled
        self.action = action
    }

    /// The same row doing something else (the launcher routes "Open"
    /// through its own path, which asks for arguments first).
    func replacingAction(_ action: @escaping @MainActor () -> Void) -> ThunderstormMenuItem {
        ThunderstormMenuItem(copying: self, beginsGroup: beginsGroup, action: action)
    }

    fileprivate func startingSection(_ starts: Bool) -> ThunderstormMenuItem {
        ThunderstormMenuItem(copying: self, beginsGroup: starts, action: action)
    }
}

/// The searchable menu's filter: the rows whose title holds what is typed,
/// in their order, each group still divided from the one before it.
enum ThunderstormMenuFilter {
    static func apply(_ items: [ThunderstormMenuItem], query: String) -> [ThunderstormMenuItem] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return items }
        var filtered: [ThunderstormMenuItem] = []
        var groupStartedSinceLastKept = false
        for (index, item) in items.enumerated() {
            if item.beginsGroup, index > 0 { groupStartedSinceLastKept = true }
            guard item.title.localizedStandardContains(needle) else { continue }
            filtered.append(item.startingSection(!filtered.isEmpty && groupStartedSinceLastKept))
            groupStartedSinceLastKept = false
        }
        return filtered
    }

    /// The first row that can run, or 0.
    static func firstEnabledIndex(in items: [ThunderstormMenuItem]) -> Int {
        items.firstIndex(where: \.isEnabled) ?? 0
    }
}

/// Which corner of the panel a menu hangs from; it grows up and inward.
enum ThunderstormMenuAttachment {
    case bottomLeading
    case bottomTrailing
    /// Under the search bar's trailing end: a command's search dropdown.
    case topTrailing

    var alignment: HorizontalAlignment {
        switch self {
        case .bottomLeading: return .leading
        case .bottomTrailing, .topTrailing: return .trailing
        }
    }
}

/// The highlighted item of the open menu, and what is typed into its filter.
/// Shared between the view (arrows, Return) and the menu (pointer, typing),
/// and reset whenever a menu opens.
@MainActor
final class ThunderstormMenuState: ObservableObject {
    @Published private(set) var selection = 0
    /// What the searchable menu's field holds. `selection` indexes the rows
    /// it leaves.
    @Published var filter = "" {
        didSet {
            guard filter != oldValue else { return }
            selectionCameFromPointer = false
            selection = 0
        }
    }
    /// The pointer chose the highlight, so the list must not scroll to it.
    private(set) var selectionCameFromPointer = false

    func select(_ index: Int, byPointer: Bool) {
        selectionCameFromPointer = byPointer
        guard selection != index else { return }
        selection = index
    }

    func reset() {
        selectionCameFromPointer = false
        selection = 0
        if !filter.isEmpty { filter = "" }
    }
}

struct ThunderstormActionMenu: View {
    var header: String? = nil
    let items: [ThunderstormMenuItem]
    @ObservedObject var state: ThunderstormMenuState
    let attachment: ThunderstormMenuAttachment
    var width: CGFloat = ThunderstormStyle.Metric.actionsMenuWidth
    /// Opens with a filter field holding the keyboard: typing narrows the
    /// rows by title, the arrows and Return still drive the list, and Escape
    /// closes the menu alone (ThunderstormView's key monitor).
    var isSearchable = false
    let onActivate: (Int) -> Void

    private typealias Style = ThunderstormStyle

    private static var listPadding: CGFloat { Style.Gap.tight }
    private static var dividerSpace: CGFloat { Style.Metric.hairline + Style.Gap.tight * 2 }

    /// The rows on screen: every row, or the ones the filter leaves.
    private var visibleItems: [ThunderstormMenuItem] {
        isSearchable ? ThunderstormMenuFilter.apply(items, query: state.filter) : items
    }

    var body: some View {
        let items = visibleItems
        VStack(alignment: .leading, spacing: 0) {
            if let header, !header.isEmpty {
                Text(verbatim: header)
                    .font(Style.Fonts.sectionTitle)
                    .foregroundStyle(Style.Ink.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(height: Style.Metric.menuTitleHeight)
                    .padding(.horizontal, Style.Gap.loose)
                    .padding(.top, Style.Gap.relaxed)
                    .padding(.bottom, Style.Gap.hair)
            }

            if isSearchable {
                filterField
            }

            if isSearchable, items.isEmpty {
                Text(verbatim: String(localized: "No matching actions"))
                    .font(Style.Fonts.menuItem)
                    .foregroundStyle(Style.Ink.tertiary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: Style.Metric.menuItemHeight)
                    .padding(.horizontal, Style.Gap.loose)
                    .padding(.vertical, Self.listPadding)
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: Style.Metric.menuItemGap) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if item.beginsGroup, index > 0 {
                                Rectangle()
                                    .fill(Style.Ink.divider)
                                    .frame(height: Style.Metric.hairline)
                                    .padding(.vertical, Style.Gap.tight)
                                    .padding(.horizontal, Style.Gap.standard)
                            }
                            ThunderstormMenuEntry(
                                item: item,
                                selected: state.selection == index,
                                onHighlight: { state.select(index, byPointer: true) },
                                onActivate: { onActivate(index) }
                            )
                            .id(index)
                        }
                    }
                    .padding(Self.listPadding)
                }
                .frame(height: listHeight(for: items))
                .onChange(of: state.selection) { _, selection in
                    guard !state.selectionCameFromPointer else { return }
                    proxy.scrollTo(selection)
                }
            }
        }
        .frame(width: width)
        .thunderstormMenuSurface(in: RoundedRectangle(cornerRadius: Style.Corner.menu, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: header ?? ""))
    }

    /// The field typing goes to while the menu is up. It sits in the menu's
    /// own glass, where a menu's search sits on macOS: the system's search
    /// field, with its own magnifier, clear button and focus ring.
    private var filterField: some View {
        ThunderstormInlineField(
            text: $state.filter,
            placeholder: String(localized: "Search actions…"),
            role: .menuFilter,
            isFocused: true
        )
        .frame(height: Style.Metric.menuFilterHeight)
        .padding(.horizontal, Self.listPadding)
        .padding(.top, header == nil ? Self.listPadding : Style.Gap.hair)
    }

    /// The list's natural height, up to the scrolling limit.
    private func listHeight(for items: [ThunderstormMenuItem]) -> CGFloat {
        guard !items.isEmpty else { return 0 }
        let rows = CGFloat(items.count) * Style.Metric.menuItemHeight
        let gaps = CGFloat(max(items.count - 1, 0)) * Style.Metric.menuItemGap
        let dividers = CGFloat(items.dropFirst().filter(\.beginsGroup).count) * (Self.dividerSpace + Style.Metric.menuItemGap)
        let natural = rows + gaps + dividers + Self.listPadding * 2
        return min(natural, Style.Metric.menuListMaxHeight + Self.listPadding * 2)
    }
}

private struct ThunderstormMenuEntry: View {
    let item: ThunderstormMenuItem
    let selected: Bool
    let onHighlight: () -> Void
    let onActivate: () -> Void

    @State private var hovered = false

    private typealias Style = ThunderstormStyle

    var body: some View {
        HStack(spacing: Style.Gap.standard) {
            // No symbol keeps the title column: a dropdown's unchosen rows.
            Group {
                if item.symbolName.isEmpty {
                    Color.clear
                } else {
                    Image(systemName: item.symbolName)
                        .font(.system(size: Style.Fonts.menuGlyphPointSize, weight: Style.Fonts.menuGlyphWeight))
                        .foregroundStyle(item.isDestructive ? Style.Ink.destructive : Style.Ink.menuGlyph)
                }
            }
            .frame(width: Style.Metric.menuGlyph, height: Style.Metric.menuGlyph)

            Text(verbatim: item.title)
                .font(Style.Fonts.menuItem)
                .foregroundStyle(item.isDestructive ? Style.Ink.destructive : Style.Ink.primary)
                .lineLimit(1)

            Spacer(minLength: Style.Gap.standard)

            if let shortcut = item.shortcut, !shortcut.isEmpty {
                ThunderstormKeyCaps(caps: shortcut)
            }
        }
        .padding(.horizontal, Style.Gap.standard)
        .frame(height: Style.Metric.menuItemHeight)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.menuItem, style: .continuous)
                .fill(selected && item.isEnabled ? Style.Ink.hoveredMenuItem : Color.clear)
        )
        .opacity(item.isEnabled ? 1 : 0.4)
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
        .onChange(of: hovered) { _, isHovered in
            if isHovered, item.isEnabled { onHighlight() }
        }
        .onTapGesture {
            guard item.isEnabled else { return }
            onActivate()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
