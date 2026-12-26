//
//  LiveActivityMetrics.swift
//  DroppyKit
//

import SwiftUI

/// Native metrics for compact and interactive live-activity rows.
///
/// A live activity is mini-HUD chrome, not a card. These values mirror
/// Droppy's built-in Pomodoro, media, and compact status surfaces so example
/// droplets do not have to guess typography, control, or host widths.
public enum DroppyLiveActivityMetrics {
    /// Height of both the at-rest and interactive row, typical rather than
    /// exact: the tallest notch Droppy draws a row in.
    ///
    /// The row is the shell's own height, which differs per display: read
    /// ``rowHeight(on:)`` for the display in hand.
    public static let rowHeight: CGFloat = 37

    /// Height of the compact row, and of a HUD strip, on the display
    /// `geometry` describes (1.22.0): ``DropletNotchGeometry/compactRowHeight``,
    /// the height the host really draws there. The measured notch on a
    /// notched Mac (32 on a MacBook Air), 2 points taller than the camera
    /// pill on the camera island (33 on the 16-inch MacBook Pro since 1.24.0,
    /// Apple's compact activity; it was the pill's 31), the island's height with the
    /// user's offset on an island without a camera (2 points taller than its
    /// 31pt pill, 33, at the default offset since 1.24.0, the camera
    /// island's own row), the menu-bar-derived silhouette on a notch drawn
    /// without a camera.
    ///
    /// Size a compact accessory or a strip that frames itself to this, never
    /// to ``rowHeight``: 37 points of content in a 33-point capsule is cut
    /// off at both edges. Pass it as `notchHeight` to
    /// ``symmetricPadding(iconSize:notchHeight:usesNotchStyle:)``, with
    /// ``DropletCompactShell/usesNotchStyle`` of
    /// ``DropletNotchGeometry/compactShell``.
    public static func rowHeight(on geometry: DropletNotchGeometry) -> CGFloat {
        geometry.compactRowHeight
    }

    /// Standard compact status glyph size.
    public static let iconSize: CGFloat = 13

    /// Standard compact status label and value size.
    public static let labelFontSize: CGFloat = 12

    /// Progress-ring diameter for a ring that also contains a small glyph.
    public static let progressRingSize: CGFloat = 20

    /// Stroke width of the compact progress ring.
    public static let progressRingLineWidth: CGFloat = 2

    /// Glyph inside a compact progress ring.
    public static let progressRingGlyphSize: CGFloat = 8

    /// Glyph size for an inline interactive control.
    public static let controlGlyphSize: CGFloat = 10

    /// Hit and background diameter for an inline interactive control.
    public static let controlSize: CGFloat = 24

    /// Gap between compact row elements.
    public static let contentSpacing: CGFloat = 6

    /// Horizontal inset inside an island capsule: Apple's compact activity
    /// keeps its content 11.5 points from each end (Droppy's
    /// `DynamicIslandGeometry.compactEdgeInset`; it was 12).
    public static let islandContentInset: CGFloat = 11.5

    /// Width of the at-rest island live-activity row: 210 points, the camera
    /// island's row on every island display.
    ///
    /// Droppy draws the island on a display without a camera with the camera
    /// island's numbers (DroppyKit 1.24.0): a virtual cutout as wide as
    /// ``DroppyShellMetrics/cameraIslandCutoutWidth`` (70) plus two
    /// ``compactNotchWingWidth`` wings, both accessories in one centred row.
    /// It was 150 until 1.24.0.
    public static let compactIslandWidth: CGFloat = 210

    /// Width of each notch wing in the at-rest live-activity slot.
    ///
    /// The camera island takes the same wings either side of the camera
    /// (``DroppyShellMetrics/cameraIslandCutoutWidth``), so its row is the
    /// cutout plus two of these, 210 points, in a capsule 2 points taller
    /// than the pill (``rowHeight(on:)``).
    public static let compactNotchWingWidth: CGFloat = 70

    /// Width of the interactive island row: 310 points, the 70-point cutout
    /// plus two ``interactiveNotchWingWidth`` wings, on every island display
    /// (DroppyKit 1.24.0; it was 240).
    public static let interactiveIslandWidth: CGFloat = 310

    /// Width of each notch wing in the interactive row.
    public static let interactiveNotchWingWidth: CGFloat = 120

    /// Wing-corner compensation: how far a concave notch shoulder carves into
    /// the drawable area at the shell's outer edges.
    ///
    /// An island is convex and needs none of it. Both notch-styled shells need
    /// all of it, cutout or no cutout, because the shell DRAWS the same curve
    /// either way. The camera island's wings are an island's, convex, so
    /// they take none of it either.
    public static let wingCornerCompensation: CGFloat = 10

    /// The one padding every compact surface uses, all four edges
    /// (DroppyKit 1.1.0).
    ///
    /// This is the host's own formula, not an approximation: a symmetric gap
    /// derived from how much taller the surface is than the content in it,
    /// floored at 6, plus the shoulder compensation on a notch-styled shell.
    /// For a 13pt status glyph on a 37pt notch it resolves to 22 against 12 on
    /// an island, a 10pt difference at the very edge of a 70pt wing, which is
    /// most of the reason a compact surface laid out against one number looks
    /// wrong in the other mode.
    ///
    /// Pass the LARGEST thing in the row, not the average: the padding exists
    /// to centre content vertically, and the tallest item is what decides
    /// whether the row is centred.
    ///
    /// On an island, the floating capsule and the camera island alike, this
    /// is the vertical gap only (pass `notchHeight: rowHeight(on: geometry)`
    /// and `usesNotchStyle: false`, 10 points for a 13pt glyph in the 33pt
    /// row). The host pads the row's outer ends there with
    /// ``islandContentInset``, Apple's 11.5 points, whatever the glyph's
    /// height. A ring or dot at an outer end sits in the round end instead
    /// (``CompactLiveActivityContext/roundEndShift(diameter:)``).
    public static func symmetricPadding(
        iconSize: CGFloat,
        notchHeight: CGFloat = rowHeight,
        usesNotchStyle: Bool
    ) -> CGFloat {
        let verticalGap = max((notchHeight - iconSize) / 2, 6)
        guard usesNotchStyle else { return verticalGap }
        return verticalGap + wingCornerCompensation
    }

    /// Content height of a standard card, a HUD's, or an expanded live
    /// activity's, before the host adds the cutout above and its 16pt inset
    /// below (the one inset every expanded surface keeps, island and notch
    /// alike). Droppy's own battery and AirPods cards are this tall.
    public static let cardContentHeight: CGFloat = 59

    /// The step a ``CompactLiveActivityPresentationMetadata/preferredWidth``
    /// is rounded up to, so a width that follows its text by a point or two
    /// lands on the same wing (DroppyKit 1.23.0).
    ///
    /// Available from DroppyKit 1.23.0.
    public static let preferredWidthStep: CGFloat = 4

    /// Least wing width honoured when a droplet supplies
    /// ``CompactLiveActivityPresentationMetadata/preferredWidth``:
    /// Apple's compact end inset (11.5), a standard compact glyph (13), and
    /// the camera-side reserve (2), stepped to ``preferredWidthStep`` (28).
    private static let minimumPreferredWingWidth: CGFloat = 28

    /// Each wing's width for `state`, as Droppy lays the row out
    /// (DroppyKit 1.23.0): the state's
    /// ``CompactLiveActivityPresentationMetadata/preferredWidth`` rounded up
    /// to ``preferredWidthStep`` and held to 28 through
    /// ``interactiveNotchWingWidth``, or, with no preferred width,
    /// ``interactiveNotchWingWidth`` for an interactive row and
    /// ``compactNotchWingWidth`` otherwise.
    ///
    /// Available from DroppyKit 1.23.0.
    ///
    /// The host's own rule, not a copy: Droppy and the harness both call it.
    /// The host also never narrows a wing while the activity stays published.
    public static func wingWidth(for state: LiveActivityState) -> CGFloat {
        guard let preferred = state.compactPresentation?.preferredWidth,
              preferred.isFinite, preferred > 0 else {
            return state.isInteractive ? interactiveNotchWingWidth : compactNotchWingWidth
        }
        let stepped = (preferred / preferredWidthStep).rounded(.up) * preferredWidthStep
        return min(max(stepped, minimumPreferredWingWidth), interactiveNotchWingWidth)
    }

    /// The island row's width for a wing width (DroppyKit 1.23.0): both
    /// accessories share one centred row there, as wide as the camera
    /// island's row for the same wings,
    /// ``DroppyShellMetrics/cameraIslandCutoutWidth`` plus twice a wing, held
    /// to 126 through ``interactiveIslandWidth`` (210...310 for default
    /// through interactive wings).
    ///
    /// Available from DroppyKit 1.23.0. Until 1.24.0 it was twice a wing,
    /// 150...240. Since then Droppy draws the island with the camera
    /// island's widths on every display, and a droplet reads this from the
    /// framework the host embeds, whatever it was built against.
    public static func islandRowWidth(forWingWidth wingWidth: CGFloat) -> CGFloat {
        let minimumIslandWidth = DroppyShellMetrics.cameraIslandCutoutWidth + minimumPreferredWingWidth * 2
        return min(
            max(DroppyShellMetrics.cameraIslandCutoutWidth + wingWidth * 2, minimumIslandWidth),
            interactiveIslandWidth
        )
    }

    /// How long an activity may say the same thing before it stands down,
    /// 30 minutes (DroppyKit 1.23.0).
    ///
    /// Available from DroppyKit 1.23.0.
    ///
    /// It binds a droplet that declares DroppyKit 1.23.0 or later
    /// (`kit.minAPI`), and only while its activity is in the
    /// ``DropletLiveActivityPriority/progress``,
    /// ``DropletLiveActivityPriority/countdown`` or
    /// ``DropletLiveActivityPriority/attention`` band: rows about something
    /// that moves. ``DropletLiveActivityPriority/ambient`` and
    /// ``DropletLiveActivityPriority/status`` rows are static by nature and
    /// stay as long as they are published, and so does every activity of a
    /// droplet built against an older DroppyKit.
    ///
    /// The clock restarts whenever you publish a state that differs from
    /// the last one, and whenever ``LiveActivityState/accessibilityValue``
    /// reads differently when the host checks. A countdown, a build or a
    /// score that moves stays up on its own. A progress or attention row that
    /// has read the same for half an hour ("needs attention" that nobody
    /// attends to) yields, seat ``DropletLiveActivitySeat/none(_:)`` with
    /// ``DropletLiveActivityYieldReason/stale``, until it changes again; a
    /// stale row's value is read again once a minute.
    public static let staleInterval: TimeInterval = 30 * 60

    /// The shortest tick ``DroppyCompactClock`` runs at, 30 a second, the rate
    /// Droppy's own compact surfaces cap their timelines at (DroppyKit
    /// 1.23.0). Reduce Motion holds any faster clock to one tick a second.
    ///
    /// Available from DroppyKit 1.23.0.
    public static let compactClockMinimumInterval: TimeInterval = 1.0 / 30.0
}

/// Visual prominence for an inline live-activity control.
public enum DroppyLiveActivityControlProminence: Sendable {
    /// Filled accent control for the primary action.
    case accent
    /// Quiet control for a secondary action.
    case quiet
}

/// A 24pt circular control matching Droppy's collapsed media interaction.
///
/// Droppy mounts a droplet's compact row without hit testing, the way it
/// mounts its own activities' rows: a click anywhere on the row opens the
/// shelf, so a button drawn here never fires there. Use it for the look of a
/// control in a picture of the row (a settings preview), and put the control
/// a user presses in the droplet's shelf widget.
public struct DroppyLiveActivityControlStyle: ButtonStyle {
    private let prominence: DroppyLiveActivityControlProminence

    /// Creates an inline live-activity control style.
    public init(prominence: DroppyLiveActivityControlProminence = .quiet) {
        self.prominence = prominence
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: DroppyLiveActivityMetrics.controlGlyphSize, weight: .semibold))
            .foregroundStyle(foreground)
            .frame(
                width: DroppyLiveActivityMetrics.controlSize,
                height: DroppyLiveActivityMetrics.controlSize
            )
            .background(Circle().fill(background(configuration: configuration)))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(DroppyAnimation.press, value: configuration.isPressed)
    }

    private var foreground: Color {
        switch prominence {
        case .accent: AdaptiveColors.selectionForegroundAuto
        case .quiet: AdaptiveColors.primaryTextAuto.opacity(0.9)
        }
    }

    private func background(configuration: Configuration) -> Color {
        switch prominence {
        case .accent:
            AdaptiveColors.selectionBlueAuto.opacity(configuration.isPressed ? 0.75 : 1)
        case .quiet:
            AdaptiveColors.overlayAuto(configuration.isPressed ? 0.16 : 0.08)
        }
    }
}
