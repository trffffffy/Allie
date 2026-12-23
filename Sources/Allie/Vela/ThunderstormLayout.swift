import DroppyKit
import CoreGraphics

/// Geometry of the launcher surface. The visual tokens live in
/// `ThunderstormStyle`; this is the arithmetic the model, the view and the
/// window controller share so a height computed on one side always matches
/// the surface drawn on the other.
enum ThunderstormLayout {
    static var width: CGFloat { ThunderstormStyle.Metric.windowWidth }
    static let animationOverflowHorizontalPadding = DroppyFloatingSurfaceStyle.shadowInset
    static let animationOverflowVerticalPadding = DroppyFloatingSurfaceStyle.shadowInset
    static let animationMaskBleed: CGFloat = 40
    /// The header row plus its symmetric slack: the compact bar and the top
    /// of every expanded surface.
    static var headerExtent: CGFloat { ThunderstormStyle.Metric.searchRowHeight + ThunderstormStyle.Metric.searchRowInset }
    static var collapsedHeight: CGFloat { ThunderstormStyle.Metric.collapsedHeight }
    /// The launcher's expanded panel. Fixed: a list that does not fit scrolls
    /// under the floating bars instead of growing the panel.
    static var expandedHeight: CGFloat { ThunderstormStyle.Metric.windowHeight }
    static var bottomBarHeight: CGFloat { ThunderstormStyle.Metric.footerHeight }
    static var resultsRowHeight: CGFloat { ThunderstormStyle.Metric.listRowHeight }
    /// A droplet library row: title, subtitle and an install control need the
    /// taller two-line row, not the launcher's single-line one.
    static var libraryRowHeight: CGFloat { ThunderstormStyle.scaled(58) }
    /// Vertical inset of a list's scroll content inside the panel.
    static var resultsSurfaceVerticalPadding: CGFloat { ThunderstormStyle.Gap.standard }
    /// A droplet's page inside the launcher is the Settings window's droplet
    /// page, one to one: the same content column, the same 16pt column
    /// padding (`SettingsContentColumn.horizontalPadding`), the same centered
    /// hero. Widgets and the in-panel settings browser take the same inset
    /// so every sub-screen's content sits on one edge.
    static let integrationContentInset: CGFloat = SettingsContentColumn.horizontalPadding
    /// The Settings pane's own rule (`resolvedDetailContentMaxWidth`) applied
    /// to the panel: the width left once the column padding comes off both
    /// sides, well under the readable ceiling.
    static var integrationSettingsContentWidth: CGFloat {
        min(width - integrationContentInset * 2, SettingsContentColumn.readableMaxWidth)
    }
    /// A web result sits inside the launcher's own `md` inset, so its header
    /// only adds the other half of that edge.
    static var integrationHeaderHorizontalPadding: CGFloat { ThunderstormStyle.Gap.standard }
    static let integrationHeaderTopPadding: CGFloat = 4
    /// The room a fixed-body surface (an integration, a web result, the
    /// clipboard preview) has between the header and the bottom bar.
    static var clipboardPreviewBodyHeight: CGFloat { ThunderstormStyle.scaled(574) }
    static var webResultBodyHeight: CGFloat { ThunderstormStyle.scaled(452) }
    static var emojiGridWidth: CGFloat { width - (ThunderstormStyle.Metric.emojiGridMargin * 2) }
    static var windowWidth: CGFloat { width + (animationOverflowHorizontalPadding * 2) }

    static func windowHeight(for surfaceHeight: CGFloat) -> CGFloat {
        surfaceHeight + (animationOverflowVerticalPadding * 2)
    }

    /// The surface for a fixed-height body: header, the body, the bottom bar.
    static func fixedBodySurfaceHeight(_ bodyHeight: CGFloat) -> CGFloat {
        headerExtent + bodyHeight + bottomBarHeight
    }

    /// Tallest surface any presentation can request (the clipboard preview
    /// body is the largest fixed mode).
    static var maxSurfaceHeight: CGFloat {
        max(expandedHeight, fixedBodySurfaceHeight(clipboardPreviewBodyHeight))
    }

    /// The launcher window for a surface resting at `anchor` (see
    /// `ThunderstormPlacement`). The window is sized ONCE for the tallest
    /// possible surface and never resizes while typing: the surface hangs
    /// from its top and grows and shrinks INSIDE it on SwiftUI springs
    /// instead of per-frame NSWindow setFrame churn. That tallest surface is
    /// capped to the room below the anchor, so it never runs off the bottom
    /// of the screen; the transparent shadow margins may.
    static func windowFrame(for anchor: ThunderstormPlacement.Anchor, in visibleFrame: CGRect) -> CGRect {
        let roomBelow = anchor.top - visibleFrame.minY - ThunderstormPlacement.screenEdgeMargin
        let cappedSurface = min(maxSurfaceHeight, max(collapsedHeight, roomBelow))
        let height = windowHeight(for: cappedSurface)
        return CGRect(
            x: anchor.midX - windowWidth / 2,
            y: anchor.top + animationOverflowVerticalPadding - height,
            width: windowWidth,
            height: height
        )
    }

    /// Where the surface rests for a launcher window's frame: the inverse of
    /// `windowFrame(for:in:)`.
    static func surfaceAnchor(ofWindowFrame frame: CGRect) -> ThunderstormPlacement.Anchor {
        ThunderstormPlacement.Anchor(midX: frame.midX, top: frame.maxY - animationOverflowVerticalPadding)
    }
}
