//
//  SettingsSidebarItem.swift
//  Droppy
//
//  Professional macOS System Settings-inspired sidebar components
//

import SwiftUI
import DroppyKit

// MARK: - Sidebar Item

enum SettingsSidebarMetrics {
    /// Row metrics mirror `ClipboardWindowSidebarRow` exactly: 28pt rows,
    /// 7pt continuous radius, macOS-style squircle badge in a 20pt slot.
    static let rowCornerRadius: CGFloat = 7
    static let rowHeight: CGFloat = 28
    static let iconSlotWidth: CGFloat = 20
    static let rowHorizontalPadding: CGFloat = 8
    /// macOS System Settings sidebar squircle — the 20pt slot now holds a
    /// bare glyph, the way Droppy Code's sidebar draws it, with no tile
    /// behind it.
    static let iconSize: CGFloat = 20
    static let iconCornerRadius: CGFloat = 5
    static let symbolSize: CGFloat = 14
    /// Squircle fill — slightly lighter than the sidebar in dark mode.
    static var iconBackgroundAuto: Color { AdaptiveColors.overlayAuto(0.12) }
    /// Monochrome glyph on the squircle tile.
    static var iconGlyphAuto: Color { AdaptiveColors.primaryTextAuto }
    /// Leading inset for section header text (e.g. "Workspace", "System") so
    /// it aligns with the left edge of the icons in the rows below. Equals
    /// `rowHorizontalPadding` — the same internal inset each
    /// `SettingsSidebarItem` applies before its icon.
    static let sectionHeaderLeadingInset: CGFloat = rowHorizontalPadding
    /// Visual-only gap between sidebar groups (General/Store · Workspace ·
    /// System/About · active droplets). Matches the License → Agents spacing.
    static let groupGap: CGFloat = 10
}

/// Shared icon tile for Settings pages and their sidebar entries.
struct SettingsSidebarIconBadge: View {
    let symbol: String
    let symbolSize: CGFloat
    /// Per-symbol optical-centering nudge. Defaults to zero for plain
    /// `Image(systemName:)` callers that don't need fine tuning; sidebar
    /// callers pass `SettingsTab.iconOpticalOffset` so each tab's icon lands
    /// on its visual centroid instead of its bounding-box geometric center.
    var opticalOffset: CGSize = .zero
    /// Per-symbol size multiplier. Glyphs with lots of internal negative space
    /// (e.g. `gear`) read visually smaller than solid glyphs at the same
    /// point size — `> 1.0` here gives them more presence in the badge.
    var opticalScale: CGFloat = 1.0
    /// When true a static-surface tile renders a stronger sheen + rim so the
    /// selected state reads as active. Sidebar tiles are flat and ignore this.
    var isEmphasized: Bool = false
    /// Tile side + corner radius default to the sidebar metrics. Other
    /// surfaces (the notch license gate's method tiles) rescale the same
    /// glass recipe through these instead of forking their own copy.
    var tileSize: CGFloat = SettingsSidebarMetrics.iconSize
    var cornerRadius: CGFloat = SettingsSidebarMetrics.iconCornerRadius
    /// Live `.glassEffect` re-resolves while its hosting surface animates,
    /// which flickers inside the notch's open/close springs (the same failure
    /// the floating close button and terminal chips hit). Notch-hosted
    /// callers set this to render the stable flat-tint chip instead.
    var usesStaticSurface: Bool = false
    /// When set, the glyph sits on the per-section gradient tile (macOS
    /// System Settings style: the hue swept lighter-to-darker top to bottom
    /// under a white glyph). Page openers pass this: the Store hero, the
    /// Shortcuts and HyperKey cards, the extra-seats sheet, and sidebar rows.
    var gradientTint: Color? = nil

    private var tileShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            if let gradientTint {
                SettingsSidebarGradientTile(shape: tileShape, tint: gradientTint)
            }

            Image(systemName: symbol)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: symbolSize * opticalScale, height: symbolSize * opticalScale)
                .offset(x: opticalOffset.width, y: opticalOffset.height)
                .foregroundStyle(
                    gradientTint == nil ? AdaptiveColors.primaryTextAuto.opacity(0.85) : .white
                )
                .symbolRenderingMode(.monochrome)
        }
        .frame(width: tileSize, height: tileSize)
    }
}

/// The tinted tile behind a page opener's glyph. Only rendered when a caller
/// passes `gradientTint`.
private struct SettingsSidebarGradientTile: View {
    let shape: RoundedRectangle
    let tint: Color

    var body: some View {
        shape.fill(
            LinearGradient(
                colors: [tint.lightened(by: 0.14), tint.darkened(by: 0.12)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay {
            // Soft sheen keeps the tile reading as a raised chip rather
            // than a flat colour swatch.
            shape.fill(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.22),
                        Color.white.opacity(0)
                    ],
                    startPoint: .top,
                    endPoint: UnitPoint(x: 0.5, y: 0.62)
                )
            )
            .blendMode(.softLight)
        }
        .clipShape(shape)
    }
}

/// A single sidebar item — macOS System Settings-style squircle badge + title
/// row (overlay selection pill, hover wash).
struct SettingsSidebarItem: View {
    // Derived from the host. Change
    // Droppy/App/Settings/SettingsSidebarItem.swift and re-run
    // scripts/sync_droppykit.sh.
    //
    // Droppy's row reads four values off a `SettingsTab`; a harness row
    // is not one of the app's tabs, so it carries those four directly.
    // `iconTint` is accepted for the harness's call sites and
    // deliberately not drawn: the host's sidebar rows are monochrome.
    // From `rowFill` down this is the host's body, unchanged.
    let title: String
    let icon: String
    let iconTint: Color
    let iconOpticalOffset: CGSize
    let iconOpticalScale: CGFloat
    let isSelected: Bool
    let action: () -> Void

    init(
        title: String,
        icon: String,
        iconTint: Color,
        iconOpticalOffset: CGSize = .zero,
        iconOpticalScale: CGFloat = 1.0,
        isSelected: Bool,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.iconTint = iconTint
        self.iconOpticalOffset = iconOpticalOffset
        self.iconOpticalScale = iconOpticalScale
        self.isSelected = isSelected
        self.action = action
    }

    @State private var isHovering = false

    private var rowFill: Color {
        if isSelected {
            return AdaptiveColors.overlayAuto(0.12)
        }
        if isHovering {
            return AdaptiveColors.overlayAuto(0.06)
        }
        return .clear
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                SettingsSidebarIconBadge(
                    symbol: icon,
                    symbolSize: SettingsSidebarMetrics.symbolSize,
                    opticalOffset: iconOpticalOffset,
                    opticalScale: iconOpticalScale,
                    isEmphasized: isSelected,
                    gradientTint: iconTint
                )
                .frame(width: SettingsSidebarMetrics.iconSlotWidth, alignment: .center)

                Text(verbatim: title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto.opacity(isSelected ? 1 : 0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)
            }
            .padding(.horizontal, SettingsSidebarMetrics.rowHorizontalPadding)
            .frame(height: SettingsSidebarMetrics.rowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: SettingsSidebarMetrics.rowCornerRadius, style: .continuous)
                    .fill(rowFill)
            }
            .contentShape(RoundedRectangle(cornerRadius: SettingsSidebarMetrics.rowCornerRadius, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .onHover { hovering in
            withAnimation(DroppyAnimation.hoverQuick) {
                isHovering = hovering
            }
        }
        .animation(DroppyAnimation.hoverQuick, value: isSelected)
    }
}

/// The sidebar's scrolling list. Rows only: the update affordance now lives in
/// the detail pane's sticky chrome as a circular glass button left of the
/// back/forward/sidebar capsule, so this list has nothing pinned below it and
/// runs edge-to-edge as always.
///
/// Rows only: the update affordance now lives in the detail pane's sticky
/// chrome as a circular glass button left of the back/forward/sidebar capsule,
/// so this list has nothing pinned below it and runs edge-to-edge as always.
struct SettingsSidebarScrollingList<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            sidebarListScrollView()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private func sidebarListScrollView() -> some View {
        let scroll = ScrollView(.vertical, showsIndicators: false) {
            content
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .scrollIndicators(.never)
        .background(
            SettingsScrollViewResolver { scrollView in
                SettingsSidebarScrollViewStyler.apply(to: scrollView)
            }
        )
        scroll
    }
}
