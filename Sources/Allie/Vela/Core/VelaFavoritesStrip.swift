import AllieKit
//
//  VelaFavoritesStrip.swift
//  Droppy
//
//  The compact bar's favourites: up to five of them as icons at the trailing
//  end of the bar, the rest behind an overflow button. ⌘1 to ⌘5 open them
//  while nothing is typed, and ↓ opens the full list under the bar.
//

import AppKit
import SwiftUI

@MainActor
enum VelaFavoritesStripLoader {
    /// How many favourites the bar shows before the overflow button.
    static let visibleCount = 5

    /// Every favourite that can be shown, in pinned order, each as the row
    /// search finds it as (`VelaEntryResolver`).
    static func load() -> [VelaSearchResult] {
        VelaFavoritesStore.shared.keys.compactMap { VelaEntryResolver.row(for: $0) }
    }
}

/// The icons themselves.
struct VelaFavoritesStrip: View {
    let favorites: [VelaSearchResult]
    let isOverflowOpen: Bool
    let onOpen: (VelaSearchResult) -> Void
    let onOverflow: () -> Void

    var body: some View {
        HStack(spacing: VelaStyle.Gap.tight) {
            ForEach(Array(favorites.prefix(VelaFavoritesStripLoader.visibleCount).enumerated()), id: \.element.id) { index, favorite in
                VelaFavoriteStripButton(result: favorite, slot: index) {
                    onOpen(favorite)
                }
            }
            if favorites.count > VelaFavoritesStripLoader.visibleCount {
                VelaStripIconButton(isSelected: isOverflowOpen, help: String(localized: "More favorites"), action: onOverflow) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: VelaStyle.scaled(12), weight: .semibold))
                        .foregroundStyle(VelaStyle.Ink.secondary)
                }
            }
        }
        .fixedSize()
    }
}

private struct VelaFavoriteStripButton: View {
    let result: VelaSearchResult
    let slot: Int
    let action: () -> Void

    /// ⌘ alone: the whole pointer state also publishes every hover arming
    /// and disarming, which these buttons never draw.
    @ObservedObject private var command = VelaPointerState.shared.command
    @State private var loadedIcon: NSImage?
    /// A script icon's dark variant follows the launcher's appearance.
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VelaStripIconButton(isSelected: false, help: result.title, action: action) {
            ZStack {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: VelaStyle.Metric.stripIcon, height: VelaStyle.Metric.stripIcon)
                    .opacity(command.isHeld ? 0.35 : 1)
                if command.isHeld {
                    Text(verbatim: String(slot + 1))
                        .font(.system(size: VelaStyle.scaled(12), weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(VelaStyle.Ink.primary)
                }
            }
        }
        .task(id: result.id + (colorScheme == .dark ? "|dark" : "|light")) {
            if loadedIcon != nil { loadedIcon = nil }
            guard VelaIconProvider.shared.iconIfAvailable(for: result) == nil,
                  let image = try? await VelaIconProvider.shared.loadIcon(for: result),
                  !Task.isCancelled else { return }
            loadedIcon = image
        }
        .accessibilityLabel(Text(verbatim: result.title))
    }

    private var icon: NSImage {
        loadedIcon
            ?? VelaIconProvider.shared.iconIfAvailable(for: result)
            ?? VelaIconProvider.shared.placeholderIcon(for: result)
    }
}

/// A square button in the bar with the rows' hover fill.
private struct VelaStripIconButton<Label: View>: View {
    let isSelected: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            label()
                .frame(width: VelaStyle.Metric.stripIcon + VelaStyle.Gap.snug * 2,
                       height: VelaStyle.Metric.stripIcon + VelaStyle.Gap.snug * 2)
                .background(
                    RoundedRectangle(cornerRadius: VelaStyle.Corner.footerButton, style: .continuous)
                        .fill(isSelected ? VelaStyle.Ink.selectedRow : hovered ? VelaStyle.Ink.hoveredRow : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(help)
    }
}
