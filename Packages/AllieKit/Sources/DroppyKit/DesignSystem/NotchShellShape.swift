//
//  NotchShellShape.swift
//  DroppyKit
//
//  Droppy's own notch silhouette, so a preview of a surface is a preview of
//  the shape it will actually be drawn in.
//
//  Mirrored BY HAND from the app's `NotchShape` (`Droppy/App/Notch/NotchShellShapes.swift`).
//  `scripts/sync_droppykit.sh` does not cover this file, so a change to the
//  app's silhouette has to be brought here deliberately. It is not a rounded
//  rectangle and the difference is the whole character of the surface: the top
//  edge is the width of the closed notch, and the two upper corners curve
//  OUTWARD into the screen edge, the "wings", before the sides drop to a
//  large bottom radius. A preview drawn as a plain rounded rectangle gets the
//  bottom right and the top wrong, which is exactly the half of the silhouette
//  a widget's own top row sits against.
//

import SwiftUI

/// The U-shaped shell Droppy's notch surface is drawn in.
///
/// `topCornerRadius` is the outward wing at the top; `bottomRadius` is the
/// inward corner at the bottom. Both are clamped so the path cannot self-cross
/// at small frames, which fills as a bow-tie rather than failing.
public struct DroppyNotchShellShape: InsettableShape {
    public var topCornerRadius: CGFloat
    public var bottomRadius: CGFloat
    public var insetAmount: CGFloat

    public init(topCornerRadius: CGFloat = 10, bottomRadius: CGFloat = 16, insetAmount: CGFloat = 0) {
        self.topCornerRadius = topCornerRadius
        self.bottomRadius = bottomRadius
        self.insetAmount = insetAmount
    }

    public var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(topCornerRadius, bottomRadius), insetAmount) }
        set {
            topCornerRadius = newValue.first.first
            bottomRadius = newValue.first.second
            insetAmount = newValue.second
        }
    }

    public func inset(by amount: CGFloat) -> DroppyNotchShellShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    /// Scales a radius pair down so the silhouette cannot self-cross inside
    /// `box`. Above the threshold the bottom edge's start overshoots its end
    /// and the quad curves cross, which fills as a bow-tie: a misshapen slab
    /// whose bottom corners read as square. Scaling BOTH by one factor keeps
    /// their ratio, so the silhouette's character survives the clamp.
    @inline(__always)
    static func clampedRadii(
        topCornerRadius: CGFloat,
        bottomRadius: CGFloat,
        in box: CGSize
    ) -> (topCornerRadius: CGFloat, bottomRadius: CGFloat) {
        let top = max(0, topCornerRadius.isFinite ? topCornerRadius : 0)
        let bottom = max(0, bottomRadius.isFinite ? bottomRadius : 0)
        let sum = top + bottom
        guard sum > 0 else { return (0, 0) }

        let width = max(0, box.width.isFinite ? box.width : 0)
        let height = max(0, box.height.isFinite ? box.height : 0)
        let scale = min(1, min(width / (2 * sum), height / sum))
        guard scale.isFinite, scale < 1 else { return (top, bottom) }
        return (top * max(0, scale), bottom * max(0, scale))
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let minX = rect.minX + insetAmount
        let maxX = rect.maxX - insetAmount
        let minY = rect.minY + insetAmount
        let maxY = rect.maxY - insetAmount
        guard maxX > minX, maxY > minY else { return path }

        let clamped = Self.clampedRadii(
            topCornerRadius: max(0, topCornerRadius - insetAmount),
            bottomRadius: max(0, bottomRadius - insetAmount),
            in: CGSize(width: maxX - minX, height: maxY - minY)
        )
        let top = clamped.topCornerRadius
        let bottom = clamped.bottomRadius

        // Top-left wing: curves inward from the screen edge to the body.
        path.move(to: CGPoint(x: minX, y: minY))
        path.addQuadCurve(
            to: CGPoint(x: minX + top, y: minY + top),
            control: CGPoint(x: minX + top, y: minY)
        )
        path.addLine(to: CGPoint(x: minX + top, y: maxY - bottom))
        path.addQuadCurve(
            to: CGPoint(x: minX + top + bottom, y: maxY),
            control: CGPoint(x: minX + top, y: maxY)
        )
        path.addLine(to: CGPoint(x: maxX - top - bottom, y: maxY))
        path.addQuadCurve(
            to: CGPoint(x: maxX - top, y: maxY - bottom),
            control: CGPoint(x: maxX - top, y: maxY)
        )
        path.addLine(to: CGPoint(x: maxX - top, y: minY + top))
        // Top-right wing: curves outward from the body to the screen edge.
        path.addQuadCurve(
            to: CGPoint(x: maxX, y: minY),
            control: CGPoint(x: maxX - top, y: minY)
        )
        path.addLine(to: CGPoint(x: minX, y: minY))
        path.closeSubpath()
        return path
    }
}

/// The geometry Droppy draws its surfaces at.
///
/// Mirrored by hand from the app (`NotchLayoutConstants`, `NotchShelfView`,
/// `HUDLayoutCalculator`); `scripts/sync_droppykit.sh` does not cover it. A
/// droplet rarely needs these directly, the host owns the outer shape, but a
/// preview does, and so does any content that has to keep clear of a corner.
///
/// The one thing to take from this type if you take nothing else: **the shell
/// is not one shape**. Its top shoulders more than triple when it opens, its
/// bottom corners more than double, and the content insets differ by mode by
/// more than the width of most controls. Laying a surface out against one set
/// of numbers and shipping it is how a widget ends up under a camera housing.
/// The camera island is a third shape (1.22.0): the island's walls and
/// corners, with a camera pill at its top centre to clear, see
/// ``cameraIslandWidth`` and the `cameraIslandHeight:` insets.
public enum DroppyShellMetrics {
    // MARK: - The display

    /// Height of a MacBook's physical notch, and the height a notch-styled
    /// shell draws at when there is no physical cutout to match.
    ///
    /// The host measures the real cutout per display and this is its fallback,
    /// so treat it as typical rather than exact. Every derived radius below
    /// takes a height for that reason. The camera island is not a notch: its
    /// pill is ``cameraIslandHeight`` tall, ``cameraIslandTopInset`` below
    /// the edge.
    public static let physicalNotchHeight: CGFloat = 37

    /// Gap the island keeps below the screen's top edge, at rest: 8.5
    /// points, the camera island's own gap (``cameraIslandTopInset``).
    ///
    /// Not the menu bar's height. The island is a floating pill tucked right
    /// under the edge, and a preview that drops it a menu bar's worth reads
    /// as a widget parked in the middle of the desktop. Since 1.24.0 Droppy
    /// draws the island on a display without a camera with the camera
    /// island's numbers, its 58 x 31 pill at this gap included (it was 4,
    /// under a 35pt island); a compact row grows 2 points up from the same
    /// floor and an expanded island starts 2.5 points above it, as on the
    /// camera island. The user's Island position offset moves it.
    ///
    /// On the camera island the island sits on the camera pill instead, so
    /// its gap is the pill's: ``cameraIslandTopInset``, or
    /// ``DropletNotchGeometry/cutoutTopInset`` on the display in hand.
    public static let islandTopMargin: CGFloat = 8.5

    // MARK: - The camera island (1.22.0)
    //
    // The MacBook Pro with an OLED display has a camera pill a few points
    // below the screen's top edge instead of a notch. Droppy is always the
    // island there, and the island is laid out around the pill: at rest it IS
    // the pill, a compact row or a HUD strip is a capsule 2 points taller
    // than the pill (it grows upward, same floor) with its content in wings
    // either side of it, and every expanded surface starts 2.5 points above
    // the pill's top and keeps it at its top centre (Apple's own island,
    // measured on the 16-inch on 2026-11-12, DroppyKit 1.24.0). Mirrored from
    // Droppy's `CameraIslandGeometry`; the host measures the pill on each
    // display and reports it in ``DropletNotchGeometry``, so these are the
    // 16-inch's numbers, typical rather than exact, for a preview.

    /// Width of the camera island's pill on the 16-inch MacBook Pro, as macOS
    /// draws it: half a point inside each end of the 59pt slot it keeps out
    /// of the menu bar for it.
    ///
    /// Added in 1.22.0; a droplet that reads it declares `minAPI` 1.22.0.
    public static let cameraIslandWidth: CGFloat = 58

    /// Height of the camera island's pill on the 16-inch MacBook Pro. It is
    /// a capsule, so its corner radius is half this. The compact row and a
    /// HUD strip on that display are 2 points taller (33), read through
    /// ``DroppyLiveActivityMetrics/rowHeight(on:)``.
    ///
    /// Added in 1.22.0; a droplet that reads it declares `minAPI` 1.22.0.
    public static let cameraIslandHeight: CGFloat = 31

    /// The gap between the screen's top edge and the camera island's pill
    /// on the 16-inch MacBook Pro. A compact row starts 2 points above it
    /// and an expanded island 2.5 points above it (6.0).
    ///
    /// Added in 1.22.0; a droplet that reads it declares `minAPI` 1.22.0.
    public static let cameraIslandTopInset: CGFloat = 8.5

    /// How far an expanded camera island's top stands above the pill's top:
    /// 2.5, so the pill's floor is this plus the pill's height under the
    /// expanded top (33.5 on the 16-inch). Droppy's
    /// `DynamicIslandGeometry.expandedRiseAbovePill`.
    private static let cameraIslandExpandedRise: CGFloat = 2.5

    /// Room Droppy keeps between its content and the camera island's pill
    /// on each side, so nothing is ever drawn against the camera.
    ///
    /// Added in 1.22.0; a droplet that reads it declares `minAPI` 1.22.0.
    public static let cameraIslandContentClearance: CGFloat = 6

    /// The width compact content leaves free around the camera island: the
    /// pill plus ``cameraIslandContentClearance`` on each side, 70 points.
    /// Droppy's compact wings straddle it exactly as they straddle a notch,
    /// so a compact row is this plus two wings
    /// (``DroppyLiveActivityMetrics/compactNotchWingWidth``) wide.
    ///
    /// Added in 1.22.0; a droplet that reads it declares `minAPI` 1.22.0.
    public static let cameraIslandCutoutWidth: CGFloat = cameraIslandWidth + 2 * cameraIslandContentClearance

    // MARK: - Closed notch

    /// Outward wing radius at the top of the CLOSED notch shell.
    ///
    /// Derived from the cutout's height, clamped to 8...10, because the shell
    /// traces hardware and hardware differs: a 13.6" Air's notch is shorter
    /// than a 16" Pro's, and a fixed radius reads as a mismatch on one of them.
    public static func closedNotchTopRadius(height: CGFloat = physicalNotchHeight) -> CGFloat {
        min(max((height * 0.24).rounded(), 8), 10)
    }

    /// Inward bottom radius of the CLOSED notch, derived the same way and
    /// deliberately a little larger than the shoulder.
    public static func closedNotchBottomRadius(height: CGFloat = physicalNotchHeight) -> CGFloat {
        min(max((height * 0.32).rounded(), 11), 13)
    }

    /// Corner radius of the at-rest Dynamic Island pill: a capsule at the
    /// pill's 31 point height, 15.5.
    ///
    /// Every island display idles at the camera island's pill since 1.24.0
    /// (58 x 31; it was 17.5 for a 35pt island in 1.23.0, 18 before). A
    /// compact row is a capsule 2 points taller, so its radius is half of
    /// ``DroppyLiveActivityMetrics/rowHeight(on:)``.
    public static let closedIslandCornerRadius: CGFloat = 15.5

    // MARK: - Expanded shell

    /// Outward wing radius at the top of ANY expanded notch shell, the shelf,
    /// an expanded HUD, a takeover.
    ///
    /// Three times the closed radius, and the single biggest reason an
    /// expanded preview drawn with the closed number looks wrong. The host
    /// interpolates between the two as the shelf opens.
    public static let expandedNotchTopRadius: CGFloat = 32

    /// Bottom radius of the EXPANDED shelf on a notch-styled surface.
    public static let expandedShelfCornerRadius: CGFloat = 40

    /// Bottom radius of an expanded HUD's card under a notch: the expanded
    /// island's 32, so every expanded card has one curve (it was 28).
    public static let expandedHUDBottomRadius: CGFloat = 32

    /// Corner radius of the expanded Dynamic Island: a continuous corner of
    /// 32, Apple's own island's on the MacBook Pro, measured on the real
    /// island in 1.24.0 (30 from its renders in 1.23.0, 44 before). The user
    /// can pick Droppy's rounder 44 in Theming; the host reports the live
    /// radius as ``DropletNotchGeometry/cornerRadius``.
    public static let expandedIslandCornerRadius: CGFloat = 32

    /// The one inset every expanded surface keeps from its walls and floor,
    /// island and notch alike: Apple's 16 (Droppy's
    /// `DynamicIslandGeometry.sharedContentInset`). An expanded HUD's card
    /// keeps it whole; the widget row keeps it less the 1.5pt slot inset,
    /// 14.5 (Droppy's `IslandExpandedOptics.edgeInset` and
    /// `notchEdgeInset`). They were 15.5 and 14 on the island.
    private static let sharedContentInset: CGFloat = 16
    private static let islandShelfInset: CGFloat = sharedContentInset - shelfWidgetSlotInset
    private static let islandHUDInset: CGFloat = sharedContentInset

    // MARK: - Content insets

    /// Insets between the expanded SHELF's edge and the widget row inside it.
    ///
    /// The two modes share one inset, 14.5 to the row (16 to the card inside
    /// it), and differ only where the notch has something to clear: under the
    /// physical cutout at the top and past the opened 32pt shoulders at the
    /// sides. The island keeps a uniform 14.5. (Until 1.24.0 the notch kept
    /// 10 under the cutout, 48 at the sides and 16 at the floor, and the
    /// island 14.)
    public static func shelfContentInsets(
        usesNotchStyle: Bool,
        notchHeight: CGFloat = physicalNotchHeight
    ) -> EdgeInsets {
        guard usesNotchStyle else {
            return EdgeInsets(top: islandShelfInset, leading: islandShelfInset, bottom: islandShelfInset, trailing: islandShelfInset)
        }
        let side = expandedNotchTopRadius + islandShelfInset
        return EdgeInsets(
            top: notchHeight + islandShelfInset,
            leading: side,
            bottom: islandShelfInset,
            trailing: side
        )
    }

    /// Insets between the expanded SHELF's edge and the widget row inside it
    /// on the camera island (1.22.0).
    ///
    /// The island's walls and floor, 14.5 on three edges, with the top
    /// clearing the camera pill at the shell's top centre (the expanded shell
    /// starts 2.5 above it) plus the same 14.5: 48 for
    /// ``cameraIslandHeight``. Pass the pill's height,
    /// ``DropletNotchGeometry/closedHeight`` on the display in hand. A solo
    /// widget wrapped around the camera starts its row beside the pill
    /// instead (``ShelfWidgetContext/notchWrap``).
    public static func shelfContentInsets(cameraIslandHeight: CGFloat) -> EdgeInsets {
        EdgeInsets(
            top: max(islandShelfInset, cameraIslandExpandedRise + cameraIslandHeight + islandShelfInset),
            leading: islandShelfInset,
            bottom: islandShelfInset,
            trailing: islandShelfInset
        )
    }

    /// Insets between an expanded HUD's shell and its card.
    ///
    /// The one 16pt inset at the floor, past the opened shoulders at the
    /// sides under a notch (48) and on every edge of the island; the top
    /// clears the cutout exactly, and the card keeps its own 16 under it.
    public static func expandedHUDContentInsets(
        usesNotchStyle: Bool,
        notchHeight: CGFloat = physicalNotchHeight
    ) -> EdgeInsets {
        guard usesNotchStyle else {
            return EdgeInsets(top: islandHUDInset, leading: islandHUDInset, bottom: islandHUDInset, trailing: islandHUDInset)
        }
        return EdgeInsets(
            top: notchHeight,
            leading: expandedShoulderInset,
            bottom: 16,
            trailing: expandedShoulderInset
        )
    }

    /// Insets between an expanded HUD's shell and its card on the camera
    /// island (1.22.0): the camera pill's floor at the top, exactly (the
    /// expanded shell starts 2.5 above the pill, so 33.5 for
    /// ``cameraIslandHeight``; it was the pill's height until 1.24.0), and
    /// the island's 16 on the other three edges. The card is that plus its
    /// content plus 16, and as wide as ``cameraIslandCutoutWidth`` plus two
    /// interactive wings
    /// (``DroppyLiveActivityMetrics/interactiveNotchWingWidth``).
    public static func expandedHUDContentInsets(cameraIslandHeight: CGFloat) -> EdgeInsets {
        EdgeInsets(
            top: cameraIslandExpandedRise + cameraIslandHeight,
            leading: islandHUDInset,
            bottom: islandHUDInset,
            trailing: islandHUDInset
        )
    }

    /// Leading and trailing inset every expanded notch HUD keeps, so content
    /// clears the 32pt shoulder the shell opens to: the shoulder plus the one
    /// 16pt inset, which is how the host derives it.
    public static let expandedShoulderInset: CGFloat = 48

    // MARK: - Cards inside the shell

    /// Corner radius of a shelf widget's card, inside the shell.
    ///
    /// Deliberately much tighter than the shell's own 40pt: the card is a
    /// rectangle in a grid, and matching the shell's curve at this size eats
    /// the card's corners rather than echoing them.
    ///
    /// A solo card under a notch takes
    /// ``shelfSoloNotchCardCornerRadius`` from 1.26.0, and
    /// ``ShelfWidgetContext/contentInsets`` (8 on every edge) is the
    /// clearance for that corner.
    public static let shelfWidgetCornerRadius: CGFloat = 18

    /// Corner radius of a widget's card alone under a notch (1.26.0): 24,
    /// concentric with the notch shell's 40pt floor curve at the shell's one
    /// 16pt inset, the corner Droppy's own solo notch cards take. A droplet's
    /// solo notch card takes it too; its 8pt
    /// ``ShelfWidgetContext/contentInsets`` clear it. Grouped cards keep
    /// ``shelfWidgetCornerRadius``.
    ///
    /// Read at run time from the host's DroppyKit. Optional API: guard with
    /// `#_hasSymbol(DropletCutoutWrap.self)`; a host before 1.26.0 drew that
    /// card at ``shelfWidgetCornerRadius``.
    public static let shelfSoloNotchCardCornerRadius: CGFloat = 24

    /// Corner radius of a card that bleeds to the shell's edge, where it DOES
    /// have to answer the shell's curve: concentric with the expanded island
    /// at the distance a solo card sits from its edge (the island's 14.5pt
    /// inset plus the 1.5pt slot inset), so its corners keep the gap its
    /// sides keep. 16 (32 - 16) since 1.24.0; 14.5 (30 - 15.5) in 1.23.0,
    /// 26.5 from 1.20.1, and 34 before that.
    ///
    /// It is the radius for a fill you draw flush to a solo island card, not a
    /// clip: the island shell clips that card, so
    /// ``ShelfWidgetContext/contentInsets`` is zero there.
    public static let shelfFullBleedCornerRadius: CGFloat =
        expandedIslandCornerRadius - islandShelfInset - shelfWidgetSlotInset

    // MARK: - Shelf widget slots

    /// Inset the shelf keeps between a widget's slot and the card inside it,
    /// on every edge.
    ///
    /// Every number a widget declares in ``ShelfWidgetLayoutTraits`` is the
    /// widget's rectangle, in points at the Regular shelf size; these metrics
    /// call that rectangle the card, though nothing is drawn around it. The
    /// slot around it is this much larger on each edge, and a solo shell is
    /// the rectangle plus twice this plus
    /// ``shelfContentInsets(usesNotchStyle:notchHeight:)``.
    public static let shelfWidgetSlotInset: CGFloat = 1.5

    /// Height of a widget's card when it declares
    /// ``ShelfWidgetContentHeight/standard``, at the Regular shelf size.
    ///
    /// The host's uniform widget canvas is 96pt; the slot inset above and
    /// below takes 1.5 each, and this is what is left for the card.
    public static let shelfWidgetStandardContentHeight: CGFloat = 93

    /// What ``ShelfWidgetContentHeight/fixed(_:)`` is clamped to, in points
    /// at the Regular shelf size. Below the floor a card cannot hold one row
    /// of text; above the ceiling the shelf would cover most of a 13-inch
    /// screen.
    public static let shelfWidgetFixedContentHeightRange: ClosedRange<CGFloat> = 48...480

    /// The visible gap between two cards in a grouped row: the shelf's 14pt
    /// slot spacing plus the 2pt inset each inner slot edge keeps.
    public static let shelfGroupedCardSpacing: CGFloat = 18

    /// The narrowest shell the expanded shelf opens to with one widget on it.
    ///
    /// The island's 405 plus, on a notch, the 46pt the opened 32pt shoulders
    /// add over the closed 9pt ones. The shell never shrinks below this
    /// around a narrow card; the card is stretched to fill the slot instead.
    /// The camera island's shell is the island: pass `false` there.
    public static func shelfMinimumWidth(usesNotchStyle: Bool) -> CGFloat {
        usesNotchStyle ? 451 : 405
    }

    /// The narrowest card a solo widget is ever handed: the minimum shell
    /// minus this mode's side insets and the slot inset on both sides. A
    /// widget that declares a narrower solo width gets this much, because the
    /// shell does not shrink around it.
    public static func shelfMinimumSoloCardWidth(usesNotchStyle: Bool) -> CGFloat {
        let insets = shelfContentInsets(usesNotchStyle: usesNotchStyle)
        return shelfMinimumWidth(usesNotchStyle: usesNotchStyle)
            - insets.leading - insets.trailing - shelfWidgetSlotInset * 2
    }
}
