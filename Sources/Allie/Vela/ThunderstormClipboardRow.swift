import DroppyKit
//
//  ThunderstormClipboardRow.swift
//  Droppy
//
//  One entry in the Clipboard screen's list: its icon (the picture itself, a
//  file's icon, a colour's swatch), its name, and a line saying what it is,
//  where it came from and when. A favorite wears a star and a tagged entry
//  its tag's colour. While ⌘ is held, the first ten pinned entries show the
//  number that pastes them.
//

import SwiftUI

/// Equatable on what it draws, so a selection step redraws the two rows it
/// moves between, not every row on screen.
struct ThunderstormClipboardRow: View, Equatable {
    let match: ThunderstormClipboardMatch
    /// Highlighted, or selected along with the highlight.
    let isSelected: Bool
    /// The highlight itself, when several are selected.
    var isHighlighted = false
    /// 0 to 9 for the first ten pinned entries (⌘1 to ⌘0).
    var pinnedSlot: Int?

    @AppStorage(AppPreferenceKey.clipboardTagsEnabled) private var tagsEnabled = PreferenceDefault.clipboardTagsEnabled
    @State private var loadedIcon: ThunderstormLoadedIcon?
    /// Hover lives on the row, so a pointer sweep repaints only the rows
    /// entering and leaving, and only while the pointer moves.
    @State private var hovered = false

    private typealias Style = ThunderstormStyle

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.match == rhs.match
            && lhs.isSelected == rhs.isSelected
            && lhs.isHighlighted == rhs.isHighlighted
            && lhs.pinnedSlot == rhs.pinnedSlot
    }

    var body: some View {
        HStack(spacing: Style.Gap.relaxed) {
            Image(nsImage: resolvedIcon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: Style.scaled(26), height: Style.scaled(26))
                .clipShape(RoundedRectangle(cornerRadius: Style.Corner.thumbnail, style: .continuous))

            VStack(alignment: .leading, spacing: Style.scaled(1)) {
                Text(verbatim: match.title)
                    .font(Style.Fonts.listTitle)
                    .foregroundStyle(Style.Ink.primary)
                    .lineLimit(1)
                Text(verbatim: match.subtitle)
                    .font(.system(size: Style.scaled(11)))
                    .foregroundStyle(Style.Ink.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: Style.Gap.standard)

            if tagsEnabled, let tag = ClipboardManager.shared.getTag(by: match.item.tagId) {
                Circle()
                    .fill(tag.color)
                    .frame(width: Style.scaled(7), height: Style.scaled(7))
                    .accessibilityLabel(Text(verbatim: tag.name))
            }

            if match.item.isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: Style.scaled(9), weight: .semibold))
                    .foregroundStyle(Style.Ink.tertiary)
                    .accessibilityLabel(Text("Favorite"))
            }

            if let pinnedSlot {
                ThunderstormClipboardSlotCaps(slot: pinnedSlot)
            }
        }
        .padding(.horizontal, Style.Gap.standard)
        .padding(.vertical, Style.Gap.snug)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                .fill(backgroundFill)
        )
        .thunderstormArmedHover($hovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .task(id: match.id) {
            let identity = match.id
            let capturedMatch = match
            // A cached icon already drew on the first frame (`resolvedIcon`);
            // only a genuine miss loads, and only then does the row redraw.
            guard ThunderstormIconProvider.shared.iconIfAvailable(for: capturedMatch) == nil else { return }
            guard let image = try? await ThunderstormIconProvider.shared.loadIcon(for: capturedMatch) else {
                return
            }
            guard !Task.isCancelled, match.id == identity else { return }
            loadedIcon = ThunderstormLoadedIcon(identity: identity, image: image)
        }
    }

    private var backgroundFill: Color {
        if isSelected {
            // Several selected: the highlight a touch firmer than the rest.
            return isHighlighted ? Style.Ink.selectedRow : Style.Ink.selectedRow.opacity(0.7)
        }
        return hovered ? Style.Ink.hoveredRow : .clear
    }

    private var resolvedIcon: NSImage {
        if match.item.isConcealed {
            return ThunderstormIconProvider.shared.placeholderIcon(for: match)
        }
        if let loadedIcon, loadedIcon.identity == match.id {
            return loadedIcon.image
        }
        return ThunderstormIconProvider.shared.iconIfAvailable(for: match)
            ?? ThunderstormIconProvider.shared.placeholderIcon(for: match)
    }
}

/// A pinned entry's ⌘1…⌘0 while ⌘ is held. Only these observe the key
/// (and nothing else of the pointer), so pressing it redraws them, not
/// every row.
private struct ThunderstormClipboardSlotCaps: View {
    let slot: Int

    @ObservedObject private var command = ThunderstormPointerState.shared.command

    var body: some View {
        if command.isHeld {
            ThunderstormKeyCaps(
                caps: ["⌘", String(ThunderstormSearchModel.quickOpenKey(for: slot))],
                style: .filled
            )
        }
    }
}
