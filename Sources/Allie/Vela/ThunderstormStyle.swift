import DroppyKit
//
//  ThunderstormStyle.swift
//  Droppy
//
//  The launcher's design tokens. Views ask for a token by name; the numbers
//  live only here.
//

import AppKit
import SwiftUI

enum ThunderstormStyle {
    /// The launcher size (Settings, Thunderstorm, General): 1, 1.125 or 1.25.
    /// Every length and every type size below is multiplied by it, so text
    /// and rows grow together. The window controller sets it before it
    /// builds the panel, and builds the panel again when it changes, since a
    /// hosting view does not re-read a static.
    nonisolated(unsafe) static var scale: CGFloat = 1

    /// A design length at the current launcher size, on whole half points.
    static func scaled(_ value: CGFloat) -> CGFloat {
        guard scale != 1 else { return value }
        return (value * scale * 2).rounded() / 2
    }

    enum Gap {
        static var hair: CGFloat { ThunderstormStyle.scaled(2) }
        static var tight: CGFloat { ThunderstormStyle.scaled(4) }
        static var snug: CGFloat { ThunderstormStyle.scaled(6) }
        static var standard: CGFloat { ThunderstormStyle.scaled(8) }
        static var relaxed: CGFloat { ThunderstormStyle.scaled(10) }
        static var loose: CGFloat { ThunderstormStyle.scaled(12) }
        static var wide: CGFloat { ThunderstormStyle.scaled(20) }
        static var underSectionTitle: CGFloat { tight }
        static var betweenSections: CGFloat { loose }
    }

    enum Corner {
        static var window: CGFloat { ThunderstormStyle.scaled(26) }
        static var listRow: CGFloat { ThunderstormStyle.scaled(10) }
        static var menu: CGFloat { ThunderstormStyle.scaled(16) }
        static var menuItem: CGFloat { ThunderstormStyle.scaled(10) }
        static var keycap: CGFloat { ThunderstormStyle.scaled(6) }
        static var footerButton: CGFloat { ThunderstormStyle.scaled(8) }
        static var thumbnail: CGFloat { ThunderstormStyle.scaled(6) }
    }

    enum Metric {
        static var windowWidth: CGFloat { ThunderstormStyle.scaled(750) }
        static var windowHeight: CGFloat { ThunderstormStyle.scaled(475) }

        static var searchRowHeight: CGFloat { ThunderstormStyle.scaled(44) }
        static var searchGlyphSlot: CGFloat { ThunderstormStyle.scaled(22) }
        static var searchRowInset: CGFloat { ThunderstormStyle.scaled(10) }
        static var collapsedHeight: CGFloat { searchRowHeight + searchRowInset * 2 }

        static var listIcon: CGFloat { ThunderstormStyle.scaled(24) }
        static var listRowHeight: CGFloat { listIcon + Gap.snug * 2 }
        static var keycap: CGFloat { ThunderstormStyle.scaled(18) }
        /// A hairline stays one point at every size.
        static let hairline: CGFloat = 1

        static var footerHeight: CGFloat { ThunderstormStyle.scaled(52) }
        /// The list's share of the window on a screen split into a list and
        /// a preview (Clipboard, Search Files), so the divider stays put
        /// from one to the other.
        static let splitListFraction: CGFloat = 0.44
        static var footerButtonHeight: CGFloat { ThunderstormStyle.scaled(28) }
        static var footerCircle: CGFloat { ThunderstormStyle.scaled(36) }

        static var menuGlyph: CGFloat { ThunderstormStyle.scaled(20) }
        static var menuItemHeight: CGFloat { menuGlyph + Gap.standard * 2 }
        static let menuItemGap: CGFloat = 1
        static var menuTitleHeight: CGFloat { ThunderstormStyle.scaled(16) }
        /// Room for five items and half of a sixth, so a longer menu shows
        /// that it scrolls.
        static var menuListMaxHeight: CGFloat {
            ((menuItemHeight + menuItemGap) * 5.5).rounded()
        }
        /// The filter field at the top of a searchable menu.
        static var menuFilterHeight: CGFloat { ThunderstormStyle.scaled(30) }
        static var actionsMenuWidth: CGFloat { ThunderstormStyle.scaled(320) }
        static var footerMenuWidth: CGFloat { ThunderstormStyle.scaled(276) }
        static var menuMargin: CGFloat { Gap.standard }
        static var emojiGridMargin: CGFloat { ThunderstormStyle.scaled(16) }

        /// A field of the argument bar, and its title pill.
        static var argumentFieldHeight: CGFloat { ThunderstormStyle.scaled(28) }
        static var argumentFieldMinWidth: CGFloat { ThunderstormStyle.scaled(110) }
        static var argumentFieldMaxWidth: CGFloat { ThunderstormStyle.scaled(220) }
        /// The compact bar's favourite icons.
        static var stripIcon: CGFloat { ThunderstormStyle.scaled(22) }
        /// The status pill's height.
        static var statusPillHeight: CGFloat { ThunderstormStyle.scaled(28) }
    }

    /// The system's text styles at their macOS sizes (body 13, callout 12,
    /// subheadline 11, caption 10), times the launcher size.
    enum Fonts {
        static var queryPointSize: CGFloat { ThunderstormStyle.scaled(20) }
        static var query: Font { .system(size: queryPointSize, weight: .regular) }
        static var searchGlyph: Font { .system(size: ThunderstormStyle.scaled(18), weight: .medium) }
        static var listTitle: Font { .system(size: ThunderstormStyle.scaled(13)) }
        static var listAccessory: Font { .system(size: ThunderstormStyle.scaled(12)) }
        static var sectionTitle: Font { .system(size: ThunderstormStyle.scaled(11), weight: .medium) }
        static var keycap: Font { .system(size: ThunderstormStyle.scaled(10)) }
        static var footer: Font { .system(size: ThunderstormStyle.scaled(12), weight: .medium) }
        static var menuItem: Font { .system(size: ThunderstormStyle.scaled(13)) }
        static var menuGlyphPointSize: CGFloat { ThunderstormStyle.scaled(14) }
        static let menuGlyphWeight = Font.Weight.medium
        /// The small chips in the search bar (a mode, a scope, a command).
        static var chip: Font { .system(size: ThunderstormStyle.scaled(11), weight: .semibold) }
        static var chipGlyph: Font { .system(size: ThunderstormStyle.scaled(10), weight: .bold) }
        /// AppKit's font for the inline fields (argument bar, menu filter).
        static var inlineFieldPointSize: CGFloat { ThunderstormStyle.scaled(13) }
    }

    enum Motion {
        static let hoverFade: TimeInterval = 0.12
        static let menuIn: TimeInterval = 0.10
        static let menuOut: TimeInterval = 0.18
    }

    /// Text and fills are one ink (white in dark mode, black in light) at
    /// different alphas, resolved per appearance at draw time.
    enum Ink {
        static let selectedRow = ink(dark: 0.10, light: 0.09)
        static let hoveredRow = ink(dark: 0.05, light: 0.045)
        static let hoveredMenuItem = ink(dark: 0.10, light: 0.09)
        static let divider = ink(dark: 0.10, light: 0.12)
        static let controlFill = ink(dark: 0.10, light: 0.08)
        static let outline = ink(dark: 0.20, light: 0.18)
        static let primary = ink(dark: 1.0, light: 1.0)
        static let secondary = ink(dark: 0.60, light: 0.60)
        static let tertiary = ink(dark: 0.40, light: 0.42)
        static let menuGlyph = ink(dark: 0.70, light: 0.70)
        static let iconBackdrop = ink(dark: 0.06, light: 0.06)
        /// The tint that lifts a glass control: white in both appearances.
        static let frost = Color(nsColor: Palette.adaptive(
            dark: Palette.white(0.05),
            light: Palette.white(0.25)
        ))
        /// The fallback fill of a control where Liquid Glass is unavailable.
        static let matteControl = ink(dark: 0.12, light: 0.10)
        /// The fallback menu fill: close to opaque, since rows pass under it.
        static let matteMenu = Color(nsColor: Palette.adaptive(
            dark: NSColor(srgbRed: 0.13, green: 0.13, blue: 0.14, alpha: 0.97),
            light: NSColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 0.97)
        ))
        static let destructive = Color.red

        private static func ink(dark: CGFloat, light: CGFloat) -> Color {
            Color(nsColor: Palette.adaptive(dark: Palette.white(dark), light: Palette.black(light)))
        }
    }

    private enum Palette {
        static func white(_ alpha: CGFloat) -> NSColor { NSColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha) }
        static func black(_ alpha: CGFloat) -> NSColor { NSColor(srgbRed: 0, green: 0, blue: 0, alpha: alpha) }

        static func adaptive(dark: NSColor, light: NSColor) -> NSColor {
            NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            }
        }
    }

    /// Offscreen render harnesses switch this off: Liquid Glass in a window
    /// that never reaches the screen paints an opaque sheet.
    nonisolated(unsafe) static var drawsLiquidGlass = true
}

extension View {
    /// Glass for a floating control, tinted a little brighter than plain
    /// glass; a matte fill with an outline before macOS 26.
    @ViewBuilder
    func thunderstormFrostedGlass(in shape: some Shape) -> some View {
        if #available(macOS 26.0, *), ThunderstormStyle.drawsLiquidGlass {
            glassEffect(Glass.regular.interactive().tint(ThunderstormStyle.Ink.frost), in: shape)
                .tint(.clear)
        } else {
            background(shape.fill(ThunderstormStyle.Ink.matteControl))
                .overlay(shape.stroke(ThunderstormStyle.Ink.outline, lineWidth: ThunderstormStyle.Metric.hairline))
        }
    }

    /// Glass under a menu; a near-opaque matte fill before macOS 26.
    @ViewBuilder
    func thunderstormMenuSurface(in shape: some Shape) -> some View {
        if #available(macOS 26.0, *), ThunderstormStyle.drawsLiquidGlass {
            glassEffect(Glass.regular, in: shape)
        } else {
            background(shape.fill(ThunderstormStyle.Ink.matteMenu))
                .overlay(shape.stroke(ThunderstormStyle.Ink.outline, lineWidth: ThunderstormStyle.Metric.hairline))
        }
    }
}
