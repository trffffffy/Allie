import DroppyKit
//
//  ThunderstormFavoritesStrip.swift
//  Droppy
//
//  The compact bar's favourites: up to five of them as icons at the trailing
//  end of the bar, the rest behind an overflow button. ⌘1 to ⌘5 open them
//  while nothing is typed, and ↓ opens the full list under the bar.
//

import AppKit
import SwiftUI

@MainActor
enum ThunderstormFavoritesStripLoader {
    /// How many favourites the bar shows before the overflow button.
    static let visibleCount = 5

    /// Every favourite that can be shown, in pinned order, each as the row
    /// search finds it as (`ThunderstormEntryResolver`).
    static func load() -> [ThunderstormSearchResult] {
        ThunderstormFavoritesStore.shared.keys.compactMap { ThunderstormEntryResolver.row(for: $0) }
    }
}

/// The icons themselves.
struct ThunderstormFavoritesStrip: View {
    let favorites: [ThunderstormSearchResult]
    let isOverflowOpen: Bool
    let onOpen: (ThunderstormSearchResult) -> Void
    let onOverflow: () -> Void

    var body: some View {
        HStack(spacing: ThunderstormStyle.Gap.tight) {
            ForEach(Array(favorites.prefix(ThunderstormFavoritesStripLoader.visibleCount).enumerated()), id: \.element.id) { index, favorite in
                ThunderstormFavoriteStripButton(result: favorite, slot: index) {
                    onOpen(favorite)
                }
            }
            if favorites.count > ThunderstormFavoritesStripLoader.visibleCount {
                ThunderstormStripIconButton(isSelected: isOverflowOpen, help: String(localized: "More favorites"), action: onOverflow) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: ThunderstormStyle.scaled(12), weight: .semibold))
                        .foregroundStyle(ThunderstormStyle.Ink.secondary)
                }
            }
        }
        .fixedSize()
    }
}

private struct ThunderstormFavoriteStripButton: View {
    let result: ThunderstormSearchResult
    let slot: Int
    let action: () -> Void

    /// ⌘ alone: the whole pointer state also publishes every hover arming
    /// and disarming, which these buttons never draw.
    @ObservedObject private var command = ThunderstormPointerState.shared.command
    @State private var loadedIcon: NSImage?
    /// A script icon's dark variant follows the launcher's appearance.
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ThunderstormStripIconButton(isSelected: false, help: result.title, action: action) {
            ZStack {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: ThunderstormStyle.Metric.stripIcon, height: ThunderstormStyle.Metric.stripIcon)
                    .opacity(command.isHeld ? 0.35 : 1)
                if command.isHeld {
                    Text(verbatim: String(slot + 1))
                        .font(.system(size: ThunderstormStyle.scaled(12), weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(ThunderstormStyle.Ink.primary)
                }
            }
        }
        .task(id: result.id + (colorScheme == .dark ? "|dark" : "|light")) {
            if loadedIcon != nil { loadedIcon = nil }
            guard ThunderstormIconProvider.shared.iconIfAvailable(for: result) == nil,
                  let image = try? await ThunderstormIconProvider.shared.loadIcon(for: result),
                  !Task.isCancelled else { return }
            loadedIcon = image
        }
        .accessibilityLabel(Text(verbatim: result.title))
    }

    private var icon: NSImage {
        loadedIcon
            ?? ThunderstormIconProvider.shared.iconIfAvailable(for: result)
            ?? ThunderstormIconProvider.shared.placeholderIcon(for: result)
    }
}

/// A square button in the bar with the rows' hover fill.
private struct ThunderstormStripIconButton<Label: View>: View {
    let isSelected: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            label()
                .frame(width: ThunderstormStyle.Metric.stripIcon + ThunderstormStyle.Gap.snug * 2,
                       height: ThunderstormStyle.Metric.stripIcon + ThunderstormStyle.Gap.snug * 2)
                .background(
                    RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.footerButton, style: .continuous)
                        .fill(isSelected ? ThunderstormStyle.Ink.selectedRow : hovered ? ThunderstormStyle.Ink.hoveredRow : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(help)
    }
}
