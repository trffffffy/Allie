import DroppyKit
//
//  ThunderstormClipboardScreenView.swift
//  Droppy
//
//  The Clipboard screen's body: the type filters across the top, the list on
//  the left, the highlighted entry on the right. The screen
//  (`ThunderstormClipboardScreen`) holds the state; this only draws it.
//  Hover lives on each row, so moving the pointer repaints the rows it
//  crosses and nothing else.
//

import AppKit
import SwiftUI

struct ThunderstormClipboardScreenView: View {
    @ObservedObject var screen: ThunderstormClipboardScreen
    @ObservedObject private var textIndex = ThunderstormClipboardTextIndex.shared

    private typealias Style = ThunderstormStyle

    var body: some View {
        VStack(spacing: 0) {
            ThunderstormClipboardFilterBar(screen: screen)
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        let listing = screen.listing
        if !screen.hasLoaded {
            ThunderstormEmptyResults(text: "", isSearching: true)
                .padding(.bottom, Style.Metric.footerHeight)
        } else if listing.rows.isEmpty {
            ThunderstormEmptyResults(text: emptyText(for: listing), symbolName: "doc.on.clipboard")
                .padding(.bottom, Style.Metric.footerHeight)
        } else {
            HStack(spacing: 0) {
                list(listing)
                    .frame(width: Style.Metric.windowWidth * Style.Metric.splitListFraction)

                Rectangle()
                    .fill(Style.Ink.divider)
                    .frame(width: Style.Metric.hairline)
                    .padding(.bottom, Style.Metric.footerHeight)

                preview
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    private func emptyText(for listing: ThunderstormClipboardListing) -> String {
        if !ClipboardManager.isFeatureEnabled {
            return String(localized: "Clipboard history is off. Turn it on in Settings, Clipboard.")
        }
        if listing.historyCount == 0 {
            return String(localized: "Nothing copied yet.")
        }
        if !screen.currentQuery.trimmedText.isEmpty {
            return String(localized: "No clipboard matches.")
        }
        if screen.tagFilter != nil {
            return String(localized: "No items with this tag.")
        }
        return String(localized: "No items of this kind.")
    }

    // MARK: - List

    private func list(_ listing: ThunderstormClipboardListing) -> some View {
        let pinnedSlots = Dictionary(
            listing.pinnedRows.prefix(10).enumerated().map { ($0.element.item.id, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        let selection = screen.selectedItems
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(listing.sections.enumerated()), id: \.element.id) { offset, section in
                        ThunderstormSectionHeader(title: section.title, isFirst: offset == 0)
                        ForEach(section.matches) { match in
                            row(match, pinnedSlot: section.kind == .pinned ? pinnedSlots[match.item.id] : nil, selection: selection)
                                .id(match.item.id)
                        }
                    }
                }
                .padding(.horizontal, Style.Gap.standard)
                .padding(.top, Style.Gap.tight)
                .padding(.bottom, Style.Metric.footerHeight + Style.Gap.standard)
            }
            .scrollIndicators(.hidden)
            .onChange(of: screen.revealToken) { _, _ in
                guard let id = screen.selectedID else { return }
                proxy.scrollTo(id)
            }
            .onAppear {
                guard let id = screen.selectedID else { return }
                proxy.scrollTo(id, anchor: .center)
            }
        }
    }

    @ViewBuilder
    private func row(
        _ match: ThunderstormClipboardMatch,
        pinnedSlot: Int?,
        selection: [ClipboardItem]
    ) -> some View {
        let id = match.item.id
        let isSelected = screen.isSelected(id)
        let base = ThunderstormClipboardRow(
            match: match,
            isSelected: isSelected,
            isHighlighted: id == screen.selectedID,
            pinnedSlot: pinnedSlot
        )
        .equatable()
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            screen.performReturn(on: id)
        }
        .simultaneousGesture(TapGesture().onEnded {
            screen.click(id, modifiers: NSEvent.modifierFlags)
        })
        .contextMenu {
            // The entry's actions are built when the menu draws, not on every
            // redraw of the list.
            ThunderstormClipboardContextMenu(screen: screen, item: match.item)
        }

        if selection.count > 1, isSelected {
            // Several entries leave together: an AppKit dragging session,
            // since SwiftUI's drag carries one item. Files are written only
            // once a drag starts.
            base.overlay {
                MultiFileDragOverlay(
                    writersProvider: { ThunderstormClipboardService.dragWriters(for: selection) },
                    onClick: { clickCount, modifiers in
                        if clickCount >= 2 {
                            screen.performReturn(on: id)
                        } else {
                            screen.click(id, modifiers: modifiers)
                        }
                    }
                )
            }
        } else if !match.item.isConcealed, ThunderstormClipboardService.canDrag(match.item) {
            // A password manager's entry never leaves as a file.
            base.onDrag {
                screen.click(id, modifiers: [])
                // The drag's file types reach the pasteboard only at the
                // drop, so Droppy's own drag watcher is told up front (the
                // shelf and basket open for it).
                DragMonitor.shared.forceSetDragging(true, location: NSEvent.mouseLocation)
                guard let provider = ThunderstormClipboardService.dragItemProvider(for: match.item) else {
                    DragMonitor.shared.forceSetDragging(false, location: NSEvent.mouseLocation)
                    return NSItemProvider()
                }
                return provider
            }
        } else {
            base
        }
    }

    // MARK: - Preview

    @ViewBuilder
    private var preview: some View {
        let items = screen.selectedItems
        if items.count > 1 {
            ThunderstormClipboardSelectionSummary(items: items)
        } else if let match = screen.selectedMatch {
            ThunderstormClipboardPreview(
                item: match.item,
                title: match.title,
                kind: match.kind,
                recognizedText: textIndex.text(for: match.item.id)
            )
            .id(match.item.id)
        }
    }
}

// MARK: - Filter bar

/// All, each type, and each of Droppy's tags, as one row of chips. ⌘P and
/// ⇧⌘P step through them; a click picks one.
private struct ThunderstormClipboardFilterBar: View {
    @ObservedObject var screen: ThunderstormClipboardScreen
    @ObservedObject private var manager = ClipboardManager.shared

    private typealias Style = ThunderstormStyle

    var body: some View {
        let active = screen.activeFilter
        HStack(spacing: Style.Gap.snug) {
            ScrollView(.horizontal) {
                HStack(spacing: Style.Gap.tight) {
                    ForEach(screen.availableFilters, id: \.self) { filter in
                        chip(for: filter, isActive: filter == active)
                    }
                }
                .padding(.horizontal, Style.Gap.loose)
            }
            .scrollIndicators(.hidden)

            ThunderstormKeyCaps(caps: ["⌘", "P"])
                .padding(.trailing, Style.Gap.loose)
                .help(String(localized: "Next Filter"))
        }
        .frame(height: Style.scaled(30))
        .padding(.bottom, Style.Gap.tight)
    }

    private func chip(for filter: ThunderstormClipboardScreen.Filter, isActive: Bool) -> some View {
        Button {
            screen.apply(filter)
        } label: {
            HStack(spacing: Style.Gap.tight) {
                switch filter {
                case .all:
                    Image(systemName: "tray.full")
                case .kind(let kind):
                    Image(systemName: kind.symbolName)
                case .tag(let id):
                    Circle()
                        .fill(manager.getTag(by: id)?.color ?? .gray)
                        .frame(width: Style.scaled(7), height: Style.scaled(7))
                }
                Text(verbatim: title(of: filter))
                    .lineLimit(1)
            }
            .font(Style.Fonts.chip)
            .foregroundStyle(isActive ? Style.Ink.primary : Style.Ink.secondary)
            .padding(.horizontal, Style.Gap.standard)
            .frame(height: Style.scaled(22))
            .background(
                Capsule(style: .continuous)
                    .fill(isActive ? Style.Ink.selectedRow : Style.Ink.controlFill.opacity(0.6))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func title(of filter: ThunderstormClipboardScreen.Filter) -> String {
        switch filter {
        case .all: return String(localized: "All")
        case .kind(let kind): return kind.title
        case .tag(let id): return manager.getTag(by: id)?.name ?? String(localized: "Tag")
        }
    }
}

// MARK: - Context menu

/// The ⌘K actions for one entry, as the native menu a right click opens.
private struct ThunderstormClipboardContextMenu: View {
    let screen: ThunderstormClipboardScreen
    let item: ClipboardItem

    var body: some View {
        let items = screen.menuItems(for: [item])
        ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
            if item.beginsGroup, offset > 0 {
                Divider()
            }
            Button(role: item.isDestructive ? .destructive : nil) {
                item.action()
            } label: {
                Label {
                    Text(verbatim: item.title)
                } icon: {
                    Image(systemName: item.symbolName)
                }
            }
            .disabled(!item.isEnabled)
        }
    }
}

// MARK: - Several selected

/// The right-hand pane while several entries are selected: how many, and
/// their names.
private struct ThunderstormClipboardSelectionSummary: View {
    let items: [ClipboardItem]

    private typealias Style = ThunderstormStyle

    var body: some View {
        VStack(alignment: .leading, spacing: Style.Gap.loose) {
            HStack(spacing: Style.Gap.standard) {
                Image(systemName: "square.stack")
                    .font(.system(size: Style.scaled(14), weight: .medium))
                    .foregroundStyle(Style.Ink.secondary)
                Text(verbatim: String(localized: "clipboard.preview.selected-item-count", defaultValue: "\(items.count) items selected"))
                    .font(.system(size: Style.scaled(15), weight: .semibold))
                    .foregroundStyle(Style.Ink.primary)
            }
            VStack(alignment: .leading, spacing: Style.Gap.snug) {
                ForEach(items.prefix(12), id: \.id) { item in
                    Text(verbatim: ThunderstormClipboardSearch.title(for: item))
                        .font(Style.Fonts.listAccessory)
                        .foregroundStyle(Style.Ink.secondary)
                        .lineLimit(1)
                }
                if items.count > 12 {
                    Text(verbatim: String(localized: "thunderstorm.clipboard.more-item-count", defaultValue: "and \(items.count - 12) more"))
                        .font(Style.Fonts.listAccessory)
                        .foregroundStyle(Style.Ink.tertiary)
                }
            }
            Text(verbatim: String(localized: "Return pastes them in this order. Drag them out to make copies."))
                .font(Style.Fonts.listAccessory)
                .foregroundStyle(Style.Ink.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(Style.Gap.loose)
        .padding(.bottom, Style.Metric.footerHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
