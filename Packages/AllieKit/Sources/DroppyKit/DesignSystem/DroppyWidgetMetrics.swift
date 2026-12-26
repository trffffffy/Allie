//
//  DroppyWidgetMetrics.swift
//  DroppyKit
//
//  The numbers a shelf widget is laid out with: row and section spacing,
//  control sizes, the header row, the type scale, the ring and the readout.
//
//  ONE SOURCE OF TRUTH. These are Droppy's own numbers, lifted out of
//  Pomodoro (its readout, label, disc, row and section spacing per mode),
//  System Stats (its ring) and `IslandExpandedOptics.PairedRow` (the 28pt
//  control row a grouped card ends on), and Droppy reads them back from here:
//  the app links this framework, so `ShelfWidgetMetrics`, `ShelfWashSize`,
//  `NotchWingWrap`, Pomodoro and System Stats resolve to these very values.
//  Change a number here and every built-in and every droplet moves with it.
//

import SwiftUI

/// A role in a shelf widget's type scale (DroppyKit 1.23.0).
///
/// Pick the role, never a point size: the host sizes every role for the
/// mount in hand (alone on the shelf, in a row of two, in a row of three or
/// four), so a widget's type follows the built-ins beside it.
///
/// Available from DroppyKit 1.23.0.
public enum DroppyWidgetTextStyle: Sendable, Equatable, CaseIterable {
    /// The header row's title: 12pt semibold in secondary ink, beside a 12pt
    /// medium symbol.
    case header
    /// A row's title or a label beside a readout: Pomodoro's phase label.
    case title
    /// Ordinary text: a list row, a value, a line of detail.
    case body
    /// The quieter line under a title.
    case secondary
    /// The smallest legible line: a footnote, a unit, "3 more".
    case caption
    /// A number that is the widget: Pomodoro's readout, rounded semibold
    /// with monospaced digits.
    case figure
}

/// Droppy's shelf-widget metrics for one mount (DroppyKit 1.23.0).
///
/// Read them from ``ShelfWidgetLayout/metrics``, which the host resolves for
/// the mount (alone, wrapped beside the camera, in a row, in a narrow row),
/// or from the environment through ``ShelfWidgetLayout`` inside a building
/// block. Never write 34, 28, 10 or 8 in a widget: the number is wrong in
/// another placement.
///
/// | | Alone | In a row | Narrow row (3-4 across) |
/// |---|---|---|---|
/// | ``rowSpacing`` | 8 | 6 | 4 |
/// | ``sectionSpacing`` | 10 | 8 | 8 |
/// | ``controlSpacing`` | 10 | 8 | 6 |
/// | ``controlSize`` | 34 | 28 | 24 |
/// | ``headerControlSize`` | 28 | 28 | 24 |
/// | ``controlRowHeight`` | 34 | 28 | 28 |
/// | ``headerHeight`` | 34 | 28 | 24 |
/// | ``figureTextSize`` | 30 | 22 | 18 |
///
/// A header row's control is 28 alone too, wrapped beside the camera or
/// not (``DroppyWashSize/header``, Stay Awake's wrapped size): a header's
/// buttons are never bigger under a notch or on an island without a camera
/// than beside the camera (1.29.0; 34 alone before). The classic row alone
/// keeps its 34pt height, the controls centred in it, so nothing under the
/// header moves. Wrapped beside the camera the numbers are the solo ones.
///
/// Available from DroppyKit 1.23.0.
public struct DroppyWidgetMetrics: Sendable, Equatable {
    /// The density these metrics are for.
    public let density: ShelfWidgetLayout.Density
    /// Whether these are the metrics of a widget wrapped beside the camera.
    public let isWrapped: Bool

    // MARK: Spacing

    /// Between two rows of a list or a stack: Pomodoro's row spacing.
    public let rowSpacing: CGFloat
    /// Between the header row and what follows, and between two groups:
    /// Pomodoro's section spacing.
    public let sectionSpacing: CGFloat
    /// Between two controls in a row: Pomodoro's disc spacing.
    public let controlSpacing: CGFloat
    /// Between the header's symbol and its title.
    public let headerSpacing: CGFloat

    // MARK: Controls

    /// A control in the widget's body or its last row: Pomodoro's discs.
    public let controlSize: CGFloat
    /// A control in the header row: 28 wherever the row is, wrapped beside
    /// the camera or the notch or the classic row alone (``DroppyWashSize/header``),
    /// 24 in a narrow row. Since 1.29.0 it is no longer ``controlSize`` alone
    /// on the shelf (34), which made a header's buttons bigger under a notch
    /// than on the island.
    public let headerControlSize: CGFloat
    /// A control inside a list row, wherever the list is.
    public let listRowControlSize: CGFloat
    /// The height of a last row of controls. In a row of widgets it is 28
    /// even where the discs shrink, so control rows on both sides of a
    /// divider share their centre line (`IslandExpandedOptics.PairedRow`).
    public let controlRowHeight: CGFloat
    /// The classic header row's height, whether or not it carries a control,
    /// so the row never jumps: 34 alone, its 28pt controls
    /// (``headerControlSize``) centred in it; 28 in a row and 24 in a narrow
    /// row, as tall as their controls.
    public let headerHeight: CGFloat

    // MARK: Type

    /// ``DroppyWidgetTextStyle/header``'s point size.
    public let headerTextSize: CGFloat
    /// ``DroppyWidgetTextStyle/title``'s point size.
    public let titleTextSize: CGFloat
    /// ``DroppyWidgetTextStyle/body``'s point size.
    public let bodyTextSize: CGFloat
    /// ``DroppyWidgetTextStyle/secondary``'s point size.
    public let secondaryTextSize: CGFloat
    /// ``DroppyWidgetTextStyle/caption``'s point size.
    public let captionTextSize: CGFloat
    /// ``DroppyWidgetTextStyle/figure``'s point size: Pomodoro's readout.
    public let figureTextSize: CGFloat

    // MARK: Pieces

    /// A ring's outer diameter: System Stats' ring.
    public let ringDiameter: CGFloat
    /// A ring's stroke.
    public let ringLineWidth: CGFloat
    /// The symbol inside a ring.
    public let ringGlyphSize: CGFloat
    /// How far a readout's last digit is pulled past its frame in a row, so
    /// its ink, not its advance, ends on the card's edge (Pomodoro's 1.3pt
    /// at 22pt). Zero alone on the shelf.
    public let readoutTrailingBearing: CGFloat
    /// The symbol of an empty state.
    public let emptyStateGlyphSize: CGFloat

    // MARK: The four sets

    /// Alone on the shelf: the header's controls at 28, centred in its 34pt
    /// row.
    public static let single = DroppyWidgetMetrics(
        density: .regular, isWrapped: false,
        rowSpacing: 8, sectionSpacing: 10, controlSpacing: 10, headerSpacing: DroppySpacing.xsm,
        controlSize: DroppyWashSize.solo, headerControlSize: DroppyWashSize.header,
        listRowControlSize: DroppyWashSize.row, controlRowHeight: DroppyWashSize.solo,
        headerHeight: DroppyWashSize.solo,
        headerTextSize: 12, titleTextSize: 13, bodyTextSize: 13,
        secondaryTextSize: 11, captionTextSize: 10, figureTextSize: 30,
        ringDiameter: 60, ringLineWidth: 6.5, ringGlyphSize: 19,
        readoutTrailingBearing: 0, emptyStateGlyphSize: 24
    )

    /// Alone on the shelf with the header row wrapped beside the camera: the
    /// solo numbers, the header's control at Stay Awake's wrapped 28pt, the
    /// size it has in the classic row too.
    public static let singleWrapped = DroppyWidgetMetrics(
        density: .regular, isWrapped: true,
        rowSpacing: 8, sectionSpacing: wrapSectionSpacing, controlSpacing: 10, headerSpacing: DroppySpacing.xsm,
        controlSize: DroppyWashSize.solo, headerControlSize: DroppyWashSize.header,
        listRowControlSize: DroppyWashSize.row, controlRowHeight: DroppyWashSize.solo,
        headerHeight: DroppyWashSize.solo,
        headerTextSize: 12, titleTextSize: 13, bodyTextSize: 13,
        secondaryTextSize: 11, captionTextSize: 10, figureTextSize: 30,
        ringDiameter: 60, ringLineWidth: 6.5, ringGlyphSize: 19,
        readoutTrailingBearing: 0, emptyStateGlyphSize: 24
    )

    /// In a row of two to four widgets.
    public static let split = DroppyWidgetMetrics(
        density: .compact, isWrapped: false,
        rowSpacing: 6, sectionSpacing: 8, controlSpacing: 8, headerSpacing: DroppySpacing.xsm,
        controlSize: DroppyWashSize.paired, headerControlSize: DroppyWashSize.header,
        listRowControlSize: DroppyWashSize.row, controlRowHeight: DroppyWashSize.paired,
        headerHeight: DroppyWashSize.paired,
        headerTextSize: 12, titleTextSize: 12, bodyTextSize: 12,
        secondaryTextSize: 10.5, captionTextSize: 10, figureTextSize: 22,
        ringDiameter: 42, ringLineWidth: 4.75, ringGlyphSize: 14,
        readoutTrailingBearing: 1.3, emptyStateGlyphSize: 20
    )

    /// In a row so full the card is narrower than ``tightCardWidth``:
    /// Pomodoro's ultra-narrow tier.
    public static let splitTight = DroppyWidgetMetrics(
        density: .tight, isWrapped: false,
        rowSpacing: 4, sectionSpacing: 8, controlSpacing: 6, headerSpacing: DroppySpacing.xs,
        controlSize: DroppyWashSize.row, headerControlSize: DroppyWashSize.row,
        listRowControlSize: DroppyWashSize.row, controlRowHeight: DroppyWashSize.paired,
        headerHeight: DroppyWashSize.row,
        headerTextSize: 11, titleTextSize: 12, bodyTextSize: 11,
        secondaryTextSize: 10, captionTextSize: 10, figureTextSize: 18,
        ringDiameter: 42, ringLineWidth: 4.75, ringGlyphSize: 14,
        readoutTrailingBearing: 1.1, emptyStateGlyphSize: 18
    )

    // MARK: Constants the host lays out with

    /// A card in a row narrower than this takes ``splitTight``: Pomodoro's
    /// ultra-narrow threshold, where three fixed-size controls stop leaving
    /// room. The host decides it from the settled slot width, so a widget
    /// never compares a width itself.
    public static let tightCardWidth: CGFloat = 175

    /// The narrowest band beside the camera a header row wraps into:
    /// Droppy's `NotchWingWrap.minimumBandWidth`.
    public static let wrapMinimumBandWidth: CGFloat = 64

    /// Between a wrapped header row and what follows it: the solo timers'
    /// section spacing, Droppy's `NotchWingWrap.sectionSpacing`.
    public static let wrapSectionSpacing: CGFloat = 10

    /// The range a content height declared with ``ShelfWidgetModeSize`` is
    /// clamped to: ``DroppyShellMetrics/shelfWidgetFixedContentHeightRange``
    /// less the 16pt of insets the host adds alone under a notch, so a card
    /// never leaves that range.
    public static let contentHeightRange: ClosedRange<CGFloat> = 32...464

    /// The metrics for a mount.
    /// - Parameters:
    ///   - isSplit: The widget shares its row.
    ///   - isWrapped: The widget's header row is wrapped beside the camera.
    ///   - cardWidth: The settled slot width, or `nil` when unknown.
    public static func resolve(isSplit: Bool, isWrapped: Bool, cardWidth: CGFloat?) -> DroppyWidgetMetrics {
        metrics(for: ShelfWidgetLayout.density(isSplit: isSplit, cardWidth: cardWidth), isWrapped: isWrapped && !isSplit)
    }

    /// The metrics for a density.
    public static func metrics(for density: ShelfWidgetLayout.Density, isWrapped: Bool = false) -> DroppyWidgetMetrics {
        switch density {
        case .regular: return isWrapped ? singleWrapped : single
        case .compact: return split
        case .tight: return splitTight
        }
    }

    // MARK: Type scale

    /// The point size of a role.
    public func pointSize(_ style: DroppyWidgetTextStyle) -> CGFloat {
        switch style {
        case .header: return headerTextSize
        case .title: return titleTextSize
        case .body: return bodyTextSize
        case .secondary: return secondaryTextSize
        case .caption: return captionTextSize
        case .figure: return figureTextSize
        }
    }

    /// The font of a role at this mount's size.
    public func font(_ style: DroppyWidgetTextStyle) -> Font {
        let size = pointSize(style)
        switch style {
        case .header, .title: return .system(size: size, weight: .semibold)
        case .body: return .system(size: size, weight: .regular)
        case .secondary, .caption: return .system(size: size, weight: .medium)
        case .figure: return .system(size: size, weight: .semibold, design: .rounded)
        }
    }

    /// The header row's symbol: the header's size, medium.
    public var headerSymbolFont: Font { .system(size: headerTextSize, weight: .medium) }
}

// MARK: - Text in the widget's type scale

public extension View {
    /// Sets the font and the ink of one role of the widget's type scale, for
    /// the mount in hand (DroppyKit 1.23.0): `.header` and `.secondary` take
    /// the secondary ink, `.caption` the tertiary, the rest the primary, and
    /// `.figure` monospaced digits. The ink follows the user's Widget Text
    /// colour and the host's adaptive foregrounds.
    ///
    /// ```swift
    /// Text(city).droppyWidgetText(.title)
    /// Text(time).droppyWidgetText(.figure)
    /// ```
    ///
    /// Available from DroppyKit 1.23.0.
    func droppyWidgetText(_ style: DroppyWidgetTextStyle) -> some View {
        modifier(DroppyWidgetTextModifier(style: style))
    }
}

private struct DroppyWidgetTextModifier: ViewModifier {
    let style: DroppyWidgetTextStyle
    @Environment(\.dropletWidgetLayout) private var layout
    @Environment(\.dropletShelfWidgetTextColor) private var textColor

    func body(content: Content) -> some View {
        let resolved = layout ?? .standalone
        let ink = DroppyWidgetInk(layout: resolved, override: textColor)
        content
            .font(resolved.metrics.font(style))
            .monospacedDigit(style == .figure)
            .foregroundStyle(ink.color(for: style))
    }
}

/// The three inks of a widget: the user's Widget Text colour when it is set,
/// the host's adaptive label colour where it asks for one, white on the
/// notch otherwise.
struct DroppyWidgetInk {
    let primary: Color

    init(layout: ShelfWidgetLayout, override: Color?) {
        primary = override ?? layout.foreground
    }

    var secondary: Color { primary.opacity(0.82) }
    var tertiary: Color { primary.opacity(0.60) }

    func color(for style: DroppyWidgetTextStyle) -> Color {
        switch style {
        case .header, .secondary: return secondary
        case .caption: return tertiary
        case .title, .body, .figure: return primary
        }
    }
}

private extension View {
    @ViewBuilder
    func monospacedDigit(_ isOn: Bool) -> some View {
        if isOn { monospacedDigit() } else { self }
    }
}
