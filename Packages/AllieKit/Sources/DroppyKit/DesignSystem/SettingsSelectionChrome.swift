//
//  SettingsSelectionChrome.swift
//  DroppyKit
//
//  The tokens behind "this is the option you picked".
//
//  The control that uses them is `SegmentedPicker.swift`, which is copied from
//  Droppy's own settings picker: a quiet filled segment carrying the user's
//  Theming highlight at `restAccentTint`, with the label staying in the
//  primary ink. That is what every picker in Droppy's Settings looks like.
//
//  This file used to describe a different language, a solid emphasis capsule
//  with inverted ink, and claimed to mirror an app file and a parity test that
//  do not exist. The capsule tokens below are kept because they shipped in a
//  public release and a droplet may name them, but nothing in the kit draws
//  with them any more. `selectedBaseFill`, `disabledSelectedFill`,
//  `emphasizedPrimaryText`, `labelColor`, `segmentFont`, `segmentGlyphFont`,
//  `trackInset` and `pillShape` are that leftover set.
//

import AppKit
import SwiftUI

/// Builds a `Color` that resolves per appearance, so a token can be written as
/// a `(ColorScheme) -> Color` function and still be read at a call site with no
/// `ColorScheme` in scope. Mirror of the host's `SettingsAdaptiveColor`.
///
/// `performAsCurrentDrawingAppearance` is load-bearing: a light arm spelled
/// `Color.primary` is itself dynamic, and converting it to `NSColor` outside an
/// explicit appearance snapshots whatever appearance happened to be current.
public enum SettingsAdaptiveColor {
    public static func resolving(_ resolve: @escaping (ColorScheme) -> Color) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let scheme: ColorScheme =
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
            var resolved = NSColor.clear
            appearance.performAsCurrentDrawingAppearance {
                resolved = NSColor(resolve(scheme))
            }
            return resolved
        })
    }
}

/// One rule for "this is the option you picked", across every selectable
/// control DroppyKit publishes.
public enum SettingsSelectionChrome {
    // MARK: - Tint

    /// Accent fraction composited over the emphasis fill on a selected object
    /// at rest.
    public static let restAccentTint: Double = 0.18
    /// Same, while the pointer is over the selected object.
    public static let hoverAccentTint: Double = 0.22

    public static func accentTintOpacity(isSelected: Bool, isEnabled: Bool, isHovering: Bool) -> Double {
        guard isSelected, isEnabled else { return 0 }
        return isHovering ? hoverAccentTint : restAccentTint
    }

    // MARK: - Fills

    /// THE rule: attention is a solid opaque capsule at the far end of the
    /// contrast range from its surface. White on a dark canvas, near-black on a
    /// light one. The same idea spelled with the other extreme, never the same
    /// white dimmed.
    public static func selectedBaseFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white : Color.black.opacity(0.88)
    }
    public static let selectedBaseFill = SettingsAdaptiveColor.resolving(selectedBaseFill)

    public static let disabledSelectedOpacity: Double = 0.45
    /// A selected object whose control is disabled: still the emphasis
    /// material, dimmed, never the unselected fill, or a disabled picker stops
    /// saying which option is active.
    public static func disabledSelectedFill(_ scheme: ColorScheme) -> Color {
        selectedBaseFill(scheme).opacity(disabledSelectedOpacity)
    }
    public static let disabledSelectedFill = selectedBaseFill.opacity(disabledSelectedOpacity)

    /// The quiet track a segmented row rests in.
    public static func trackFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.05)
    }
    public static let trackFill = SettingsAdaptiveColor.resolving(trackFill)

    /// Hover lift on an UNSELECTED segment.
    public static func raisedFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.07)
    }
    public static let raisedFill = SettingsAdaptiveColor.resolving(raisedFill)

    /// Press fill on an UNSELECTED segment.
    public static func pressedFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10)
    }
    public static let pressedFill = SettingsAdaptiveColor.resolving(pressedFill)

    public static func unselectedFill(
        isEnabled: Bool,
        isHovering: Bool,
        isPressed: Bool = false
    ) -> Color {
        guard isEnabled else { return .clear }
        if isPressed { return pressedFill }
        return isHovering ? raisedFill : .clear
    }

    // MARK: - Labels

    /// Text inside an emphasized surface, inverted against its fill.
    public static func emphasizedPrimaryText(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black.opacity(0.92) : Color.white.opacity(0.95)
    }
    public static let emphasizedPrimaryText = SettingsAdaptiveColor.resolving(emphasizedPrimaryText)

    public static func primaryText(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.96) : Color.primary
    }
    public static let primaryText = SettingsAdaptiveColor.resolving(primaryText)

    /// Label / glyph colour for one option. Selected inverts against its own
    /// pill; unselected recedes to 0.62, because with a solid pill marking the
    /// choice an almost-full-strength unselected segment competes with it.
    public static func labelColor(isSelected: Bool, isEnabled: Bool) -> Color {
        if isSelected {
            return emphasizedPrimaryText.opacity(isEnabled ? 1 : 0.55)
        }
        return primaryText.opacity(isEnabled ? 0.62 : 0.28)
    }

    /// Label colour for text that NAMES a selected object without sitting on
    /// it, such as a caption under a tile. It must never invert: it is printed on the
    /// card, not on the pill.
    public static func onSurfaceLabelColor(isSelected: Bool, isEnabled: Bool) -> Color {
        primaryText.opacity(isEnabled ? (isSelected ? 1 : 0.62) : 0.28)
    }

    // MARK: - Typography

    public static func segmentFont(isSelected: Bool) -> Font {
        .system(size: 12, weight: isSelected ? .semibold : .medium)
    }

    public static let segmentGlyphFont = Font.system(size: 12, weight: .medium)

    // MARK: - Geometry

    /// Inset between a segmented track's outer edge and its selection pill, as
    /// a RATIO of the track height (10%, from the host's 3pt inset on its 30pt
    /// card-row control tier). Taking the ratio rather than the number is what
    /// keeps the pill reading as the same object on the 34pt full-width track.
    public static let trackInsetRatio: CGFloat = 3.0 / 30.0

    public static func trackInset(forTrackHeight trackHeight: CGFloat) -> CGFloat {
        trackHeight * trackInsetRatio
    }

    /// The selection pill's shape. A capsule, always.
    public static func pillShape() -> Capsule {
        Capsule(style: .continuous)
    }

    /// True when a selection pill of `trackHeight`, inset by
    /// `trackInset(forTrackHeight:)`, is fully inside a track corner of
    /// `cornerRadius`. The pill's corner arc is centred at (h/2, h/2) and the
    /// track's at (R, R), so containment is
    /// `|h/2 - R| * sqrt(2) <= R - (h/2 - inset)`.
    public static func pillFits(trackHeight: CGFloat, cornerRadius: CGFloat) -> Bool {
        guard cornerRadius > 0 else { return true }
        let inset = trackInset(forTrackHeight: trackHeight)
        let pillRadius = trackHeight / 2 - inset
        let centreOffset = abs(trackHeight / 2 - cornerRadius) * (2.0).squareRoot()
        return centreOffset <= cornerRadius - pillRadius + 0.0001
    }
}
