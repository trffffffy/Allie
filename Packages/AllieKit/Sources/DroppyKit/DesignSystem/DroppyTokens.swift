//
//  DroppyTokens.swift
//  DroppyKit
//
//  The design tokens Droppy's own UI is built from. Values match the host's
//  internal token tables so droplet UI lines up with core UI to the point.
//

import SwiftUI

/// Standardized spacing values on a 4pt grid.
public enum DroppySpacing {
    /// 4pt spacing.
    public static let xs: CGFloat = 4
    /// 6pt spacing, compact elements.
    public static let xsm: CGFloat = 6
    /// 8pt spacing.
    public static let sm: CGFloat = 8
    /// 10pt spacing, button padding.
    public static let smd: CGFloat = 10
    /// 12pt spacing.
    public static let md: CGFloat = 12
    /// 14pt spacing, card content.
    public static let mdl: CGFloat = 14
    /// 16pt spacing.
    public static let lg: CGFloat = 16
    /// 20pt spacing.
    public static let xl: CGFloat = 20
    /// 24pt spacing.
    public static let xxl: CGFloat = 24
    /// 32pt spacing.
    public static let xxxl: CGFloat = 32
    /// 40pt spacing, large drop zones.
    public static let huge: CGFloat = 40
}

/// Standardized corner radius values (tiered radii standard).
/// Pair every radius with `RoundedRectangle(style: .continuous)`.
public enum DroppyRadius {
    /// Micro radius (2pt), tiny indicators.
    public static let micro: CGFloat = 2
    /// Extra small radius (4pt), small badges and mini pills.
    public static let xs: CGFloat = 4
    /// Small radius (6pt), compact buttons and tags.
    public static let sm: CGFloat = 6
    /// Small radius (8pt), buttons and pills.
    public static let small: CGFloat = 8
    /// Medium-small radius (10pt), compact cards.
    public static let ms: CGFloat = 10
    /// Medium radius (12pt), cards and small panels.
    public static let medium: CGFloat = 12
    /// Medium-large radius (14pt), buttons and input fields.
    public static let ml: CGFloat = 14
    /// Large radius (16pt), panels and settings cards.
    public static let large: CGFloat = 16
    /// Large-extra radius (18pt), prominent cards.
    public static let lx: CGFloat = 18
    /// Extra large radius (20pt), major containers.
    public static let xl: CGFloat = 20
    /// Extra-extra large radius (22pt), featured panels.
    public static let xxl: CGFloat = 22
    /// Jumbo radius (28pt), hero elements.
    public static let jumbo: CGFloat = 28
    /// Giant radius (40pt), circular overlays.
    public static let giant: CGFloat = 40
    /// Effectively circular / capsule.
    public static let full: CGFloat = 9999

    /// Native macOS app-icon squircle corner ratio (about 22.37% of the side).
    public static let appIconCornerRatio: CGFloat = 0.2237

    /// Corner radius giving a `side`-point tile the native app-icon squircle.
    public static func appIcon(forSide side: CGFloat) -> CGFloat {
        side * appIconCornerRatio
    }
}

/// Standardized opacity values for consistent layering.
public enum DroppyOpacity {
    /// Barely visible (0.03), subtle backgrounds.
    public static let subtle: Double = 0.03
    /// Light overlay (0.08), dividers.
    public static let light: Double = 0.08
    /// Medium overlay (0.1), hover states.
    public static let medium: Double = 0.1
    /// Visible overlay (0.15), active states.
    public static let visible: Double = 0.15
    /// Strong overlay (0.2), emphasized elements.
    public static let strong: Double = 0.2
    /// Heavy overlay (0.4), prominent elements.
    public static let heavy: Double = 0.4
    /// Secondary text (0.6).
    public static let secondary: Double = 0.6
    /// Primary text (0.8).
    public static let primary: Double = 0.8
}
