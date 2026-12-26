//
//  DroppyGlassControl.swift
//  DroppyKit
//
//  The one control surface Droppy draws: Liquid Glass.
//
//  Copied from Droppy's own `DroppyGlassControl` / `DroppyGlassControlChrome`
//  (Droppy/UI/DesignSystem/DroppyButtonStyle.swift) and the frost veil every
//  glass surface in the app wears (Droppy/UI/DesignSystem/LiquidGlassFrost.swift),
//  so a droplet's buttons are the same control as the File Tray's item
//  buttons, the shelf's floating close chip and every regular button in
//  Settings: interactive `.glassEffect` on macOS 26+ (pure `.regular`/`.clear`
//  for neutral `.veil`, native `.tint(...)` for `.tinted(color)` so it lights,
//  refracts and flexes under the pointer), the shared material before that,
//  the optional Theming frost veil over it, and a 0.96 press. No white slab,
//  no drop shadow, no outline.
//
//  Ink is the adaptive label colour, so it follows the surface: white on the
//  notch, dark on a light Settings page. A tinted fill tints the glass
//  natively and keeps the same ink. A solid fill is the one case with no
//  glass at all, for a classic black puck or a success flash, with contrast
//  ink picked by luminance.
//
//  Glass is for the few controls that sit over content. A list that mounts a
//  control in every row would mount a backdrop pass per row and stop
//  scrolling; inside `droppyFlatGlassControls()` the same chrome draws a flat
//  wash instead.
//

import AppKit
import Observation
import SwiftUI

/// The Liquid Glass control recipe: the fill vocabulary, the ink, and the
/// wash for one state. `DroppyGlassControlChrome` draws it; the button styles
/// in this module are built on it.
public enum DroppyGlassControl {
    /// What is painted over the glass.
    public enum Fill: Equatable, Sendable {
        /// Plain Liquid Glass. The neutral control.
        case veil
        /// The colour washed over the glass, for a confirming or accent action.
        case tinted(Color)
        /// The colour as an opaque disc or pill, no glass: a classic notch
        /// puck beside black nav capsules, a green success flash.
        case solid(Color)

        /// The destructive red washed over the glass (`destructiveTint`).
        var isDestructive: Bool {
            if case .tinted(let color) = self { return color == DroppyGlassControl.destructiveTint }
            return false
        }
    }

    /// Primary accent tint matching Droppy's brand accent under Multicolour
    /// (Light `#1219ED`, Dark `#4F56FF`) or the user's chosen macOS accent.
    static var primaryTint: Color {
        Color(nsColor: NSColor(name: "DroppyKit.primaryTint") { appearance in
            if UserDefaults.standard.object(forKey: "AppleAccentColor") == nil {
                let isDark = appearance.bestMatch(from: [
                    .darkAqua,
                    .aqua,
                    .accessibilityHighContrastDarkAqua,
                    .accessibilityHighContrastAqua,
                ]).map { $0 == .darkAqua || $0 == .accessibilityHighContrastDarkAqua } ?? false
                return isDark
                    ? NSColor(srgbRed: 79 / 255, green: 86 / 255, blue: 255 / 255, alpha: 1)
                    : NSColor(srgbRed: 18 / 255, green: 25 / 255, blue: 237 / 255, alpha: 1)
            }
            var system = NSColor.controlAccentColor
            appearance.performAsCurrentDrawingAppearance {
                system = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? system
            }
            return system
        })
    }

    /// The one red every destructive control wears.
    static let destructiveTint: Color = .red

    /// Dark ground behind destructive tinted glass so red stays calibrated in
    /// both Light and Dark mode.
    static let destructiveGround = Color(white: 0.11)

    /// Destructive label ink on neutral glass.
    static func destructiveInk(isEnabled: Bool = true) -> Color {
        destructiveTint.opacity(isEnabled ? 0.92 : 0.5)
    }

    /// Calibrated live-glass tint opacity matching Droppy's host controls.
    static func liveTintOpacity(colorScheme: ColorScheme, isEnabled: Bool) -> Double {
        colorScheme == .dark
            ? (isEnabled ? 0.52 : 0.28)
            : (isEnabled ? 0.82 : 0.42)
    }

    /// Subtle pointer hover and press wash over any glass or solid control.
    static func interactionWash(isHovering: Bool, isPressed: Bool, isEnabled: Bool = true) -> Color {
        guard isEnabled else { return AdaptiveColors.overlayAuto(0) }
        return AdaptiveColors.overlayAuto(isPressed ? 0.12 : (isHovering ? 0.06 : 0))
    }

    /// The reference ink: the adaptive label colour, dimmed when disabled.
    public static func neutralInk(isEnabled: Bool = true) -> Color {
        isEnabled
            ? AdaptiveColors.primaryTextAuto.opacity(0.92)
            : AdaptiveColors.secondaryTextAuto.opacity(0.65)
    }

    /// Appearance-aware WCAG relative luminance (0...1 in linearized sRGB).
    private static func relativeLuminance(of color: Color, in colorScheme: ColorScheme) -> Double? {
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        let base = NSColor(color)
        var resolved: NSColor?
        if let appearance {
            appearance.performAsCurrentDrawingAppearance {
                resolved = base.usingColorSpace(.sRGB)
            }
        } else {
            resolved = base.usingColorSpace(.sRGB)
        }
        guard let rgb = resolved else { return nil }
        func linearize(_ channel: CGFloat) -> Double {
            let c = Double(max(0, min(1, channel)))
            return c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linearize(rgb.redComponent)
        let g = linearize(rgb.greenComponent)
        let b = linearize(rgb.blueComponent)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// Appearance-aware WCAG relative luminance check for opaque fills: returns
    /// `true` when `color` rendered under `colorScheme` requires dark ink
    /// instead of white (`L > 0.36`).
    public static func needsDarkInk(_ color: Color, in colorScheme: ColorScheme) -> Bool {
        guard let luminance = relativeLuminance(of: color, in: colorScheme) else { return false }
        return luminance > 0.36
    }

    /// Label colour for a control painted with `fill` under `colorScheme`.
    public static func ink(for fill: Fill, colorScheme: ColorScheme, isEnabled: Bool = true) -> Color {
        switch fill {
        case .veil:
            return neutralInk(isEnabled: isEnabled)
        case .tinted(let color):
            // Dark tinted glass (0.52-0.58 over dark surfaces) keeps orange,
            // green, teal, and mint crisp with white ink (threshold 0.58).
            // Light tinted glass (0.80-0.82 over light surfaces) switches
            // bright hues to dark ink above 0.36 while keeping red and blue white.
            let threshold: Double = colorScheme == .dark ? 0.58 : 0.36
            let darkInk = (relativeLuminance(of: color, in: colorScheme) ?? 0) > threshold
            if darkInk {
                return Color.black.opacity(isEnabled ? 0.88 : 0.60)
            }
            return Color.white.opacity(isEnabled ? 1.0 : 0.68)
        case .solid(let color):
            // Explicit ink values, not semantic colours: semantic colours carry
            // their own alpha and `.opacity()` would multiply it.
            if needsDarkInk(color, in: colorScheme) {
                return Color.black.opacity(isEnabled ? 0.88 : 0.60)
            }
            return Color.white.opacity(isEnabled ? 1.0 : 0.68)
        }
    }

    /// Label colour for a control painted with `fill`.
    public static func ink(for fill: Fill, isEnabled: Bool = true) -> Color {
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return ink(for: fill, colorScheme: isDark ? .dark : .light, isEnabled: isEnabled)
    }

    /// Neutral when `color` is nil or is the highlight the user picked in
    /// Settings, Theming (the default preset resolves to the label colour, so
    /// a "tinted" pill would wash grey over the glass); tinted otherwise.
    public static func fill(for color: Color?) -> Fill {
        guard let color, !isThemeHighlight(color) else { return .veil }
        return .tinted(color)
    }

    /// Dark ink on a light fill, resolving against the current drawing appearance.
    public static func needsDarkInk(_ color: Color) -> Bool {
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return needsDarkInk(color, in: isDark ? .dark : .light)
    }

    /// Resolves an accent tint color for glass fills: when `color` matches the
    /// monochrome default Theming highlight (`NSColor.labelColor`, white in
    /// Dark or black in Light), substitutes `Color.accentColor` so primary
    /// tinted controls never render white-on-white or black-on-black.
    static func resolvedAccentTint(_ color: Color, in colorScheme: ColorScheme) -> Color {
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        var isMonochromeTheme = false
        let check = {
            guard
                let candidate = NSColor(color).usingColorSpace(.sRGB),
                let theme = NSColor(AdaptiveColors.selectionBlueAuto).usingColorSpace(.sRGB)
            else { return }
            let tolerance: CGFloat = 0.03
            let matchesTheme = abs(candidate.redComponent - theme.redComponent) <= tolerance
                && abs(candidate.greenComponent - theme.greenComponent) <= tolerance
                && abs(candidate.blueComponent - theme.blueComponent) <= tolerance
                && abs(candidate.alphaComponent - theme.alphaComponent) <= tolerance
            guard matchesTheme else { return }
            let chroma = max(candidate.redComponent, candidate.greenComponent, candidate.blueComponent)
                - min(candidate.redComponent, candidate.greenComponent, candidate.blueComponent)
            isMonochromeTheme = chroma < 0.04
        }
        if let appearance {
            appearance.performAsCurrentDrawingAppearance(check)
        } else {
            check()
        }
        return isMonochromeTheme ? .accentColor : color
    }

    /// True when `color` is the app highlight from Settings, Theming.
    public static func isThemeHighlight(_ color: Color) -> Bool {
        guard
            let candidate = NSColor(color).usingColorSpace(.deviceRGB),
            let theme = NSColor(AdaptiveColors.selectionBlueAuto).usingColorSpace(.deviceRGB)
        else {
            return false
        }
        let tolerance: CGFloat = 0.03
        return abs(candidate.redComponent - theme.redComponent) <= tolerance
            && abs(candidate.greenComponent - theme.greenComponent) <= tolerance
            && abs(candidate.blueComponent - theme.blueComponent) <= tolerance
            && abs(candidate.alphaComponent - theme.alphaComponent) <= tolerance
    }

    /// The wash over the glass for one state under `colorScheme`: nothing at
    /// rest on the neutral control and a whisper under the pointer, calibrated
    /// high-contrast tint on a tinted one, and the colour itself on a solid one.
    public static func wash(
        for fill: Fill,
        colorScheme: ColorScheme,
        isHovering: Bool,
        isPressed: Bool,
        isEnabled: Bool
    ) -> Color {
        switch fill {
        case .veil:
            return AdaptiveColors.overlayAuto(isPressed ? 0.12 : (isHovering ? 0.06 : 0))
        case .tinted(let tint):
            if colorScheme == .dark {
                return tint.opacity(!isEnabled ? 0.34 : (isPressed ? 0.74 : (isHovering ? 0.68 : 0.58)))
            } else {
                return tint.opacity(!isEnabled ? 0.42 : (isPressed ? 0.94 : (isHovering ? 0.88 : 0.80)))
            }
        case .solid(let color):
            return color
        }
    }

    /// The wash over the glass for one state: nothing at rest on the neutral
    /// control and a whisper under the pointer, the accent on a tinted one,
    /// the colour itself on a solid one.
    public static func wash(for fill: Fill, isHovering: Bool, isPressed: Bool, isEnabled: Bool) -> Color {
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return wash(
            for: fill,
            colorScheme: isDark ? .dark : .light,
            isHovering: isHovering,
            isPressed: isPressed,
            isEnabled: isEnabled
        )
    }
}

// MARK: - Rendering mode

/// How shared DroppyKit glass controls render non-solid surfaces.
public enum DroppyGlassControlRenderingMode: Equatable, Sendable {
    /// System interactive `.glassEffect` on macOS 26+ (material before that).
    case liveGlass
    /// ABI-preserved alias retained for previously compiled droplets; routed
    /// directly to `.liveGlass` at runtime.
    case optical
    /// Single-pass flat wash for dense lists and shelf widgets.
    case flat
}

private struct DroppyGlassControlsFlatKey: EnvironmentKey {
    static let defaultValue = false
}

private struct DroppyKitGlassRenderingModeKey: EnvironmentKey {
    static let defaultValue: DroppyGlassControlRenderingMode = .liveGlass
}

extension EnvironmentValues {
    /// True inside a dense list where every shared control draws flat.
    var droppyGlassControlsFlat: Bool {
        get { self[DroppyGlassControlsFlatKey.self] }
        set { self[DroppyGlassControlsFlatKey.self] = newValue }
    }
}

public extension EnvironmentValues {
    /// How ``DroppyGlassControlChrome`` renders non-solid glass controls:
    /// `.liveGlass`, `.flat`, or the ABI-preserved `.optical` alias (routed to
    /// `.liveGlass`).
    var droppyKitGlassRenderingMode: DroppyGlassControlRenderingMode {
        get { self[DroppyKitGlassRenderingModeKey.self] }
        set { self[DroppyKitGlassRenderingModeKey.self] = newValue }
    }
}

public extension View {
    /// Every shared control in this subtree draws a flat wash instead of its
    /// own Liquid Glass layer. For lists with a control per row: each glass
    /// control is a backdrop pass, and a row per control stops scrolling.
    func droppyFlatGlassControls() -> some View {
        environment(\.droppyGlassControlsFlat, true)
    }

    /// ABI-preserved modifier retained for previously compiled droplets.
    /// `.optical` routes directly to native `.liveGlass` at runtime;
    /// ``droppyFlatGlassControls()`` still takes precedence when active.
    func droppyKitOpticalGlassControls(_ enabled: Bool = true) -> some View {
        environment(\.droppyKitGlassRenderingMode, enabled ? .optical : .liveGlass)
    }

    /// Explicitly configures how shared DroppyKit glass controls render in
    /// this subtree.
    func droppyKitGlassControlRenderingMode(_ mode: DroppyGlassControlRenderingMode) -> some View {
        environment(\.droppyKitGlassRenderingMode, mode)
    }

    /// The shared Liquid Glass control chrome. See ``DroppyGlassControlChrome``.
    func droppyGlassControlChrome(
        shape: AnyShape,
        fill: DroppyGlassControl.Fill = .veil,
        isHovering: Bool = false,
        isPressed: Bool = false
    ) -> some View {
        modifier(DroppyGlassControlChrome(shape: shape, fill: fill, isHovering: isHovering, isPressed: isPressed))
    }
}

// MARK: - The chrome

/// The Liquid Glass control as a modifier, so a style with its own sizing
/// (the pill family, the disc) and a `Menu` label (which cannot take a
/// `ButtonStyle`) draw the identical control. Apply it to the sized, inked
/// label; hover and press come from the caller.
public struct DroppyGlassControlChrome: ViewModifier {
    public let shape: AnyShape
    public var fill: DroppyGlassControl.Fill = .veil
    public var isHovering = false
    public var isPressed = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.droppyGlassControlsFlat) private var isFlat
    @Environment(\.droppyKitGlassRenderingMode) private var renderingMode
    /// The SURFACE's own scheme, so the contrast backing follows a pinned
    /// window (the notch, the dark clipboard) rather than the system.
    @Environment(\.colorScheme) private var colorScheme

    /// Creates the chrome.
    public init(
        shape: AnyShape,
        fill: DroppyGlassControl.Fill = .veil,
        isHovering: Bool = false,
        isPressed: Bool = false
    ) {
        self.shape = shape
        self.fill = fill
        self.isHovering = isHovering
        self.isPressed = isPressed
    }

    public func body(content: Content) -> some View {
        DroppyGlassControlChromeBody(
            content: content,
            shape: shape,
            fill: fill,
            isHovering: isHovering,
            isPressed: isPressed,
            isEnabled: isEnabled,
            isFlat: isFlat,
            renderingMode: renderingMode,
            colorScheme: colorScheme
        )
    }
}

/// Private body for ``DroppyGlassControlChrome`` so additional environment
/// reads (`accessibilityReduceTransparency`) live outside the public struct
/// and preserve its ABI-1 stored layout.
private struct DroppyGlassControlChromeBody<ContentView: View>: View {
    let content: ContentView
    let shape: AnyShape
    let fill: DroppyGlassControl.Fill
    let isHovering: Bool
    let isPressed: Bool
    let isEnabled: Bool
    let isFlat: Bool
    let renderingMode: DroppyGlassControlRenderingMode
    let colorScheme: ColorScheme

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var wash: Color {
        DroppyGlassControl.wash(
            for: fill,
            colorScheme: colorScheme,
            isHovering: isHovering,
            isPressed: isPressed,
            isEnabled: isEnabled
        )
    }

    private var isSolid: Bool {
        if case .solid = fill { return true }
        return false
    }

    private var glassScheme: ColorScheme {
        fill.isDestructive ? .dark : colorScheme
    }

    @MainActor
    private var effectiveRenderingMode: DroppyGlassControlRenderingMode {
        if isFlat || reduceTransparency { return .flat }
        if DroppyKitFlatButtonsObserver.shared.useFlatButtons { return .flat }
        // `.optical` is retained solely for ABI compatibility with previously
        // compiled droplets and routes straight to real native `.liveGlass`.
        return renderingMode == .flat ? .flat : .liveGlass
    }

    @available(macOS 26.0, *)
    private var resolvedLiveGlass: Glass {
        let baseGlass: Glass = .regular
        let styledGlass: Glass
        switch fill {
        case .veil, .solid:
            styledGlass = baseGlass
        case .tinted(let tint):
            let tintOpacity = DroppyGlassControl.liveTintOpacity(
                colorScheme: glassScheme,
                isEnabled: isEnabled
            )
            styledGlass = baseGlass.tint(tint.opacity(tintOpacity))
        }
        return isEnabled ? styledGlass.interactive() : styledGlass
    }

    var body: some View {
        styledBody
    }

    @MainActor
    @ViewBuilder
    private var styledBody: some View {
        if #available(macOS 26.0, *), !isSolid, effectiveRenderingMode == .liveGlass {
            // Apply native `.glassEffect(.regular, in: shape)` directly to `content`
            // with zero frost-veil overlay and zero competing manual press scale so
            // Apple's interactive Liquid Glass lensing and press bloom work natively.
            content
                .background {
                    shape
                        .fill(DroppyGlassControl.interactionWash(
                            isHovering: isHovering,
                            isPressed: isPressed,
                            isEnabled: isEnabled
                        ))
                        .animation(DroppyAnimation.hover, value: isHovering)
                        .animation(DroppyAnimation.hoverQuick, value: isPressed)
                }
                .glassEffect(resolvedLiveGlass, in: shape)
                .environment(\.colorScheme, glassScheme)
                .background {
                    if fill.isDestructive {
                        shape.fill(DroppyGlassControl.destructiveGround)
                    }
                }
                .animation(DroppyAnimation.state, value: fill)
                .contentShape(shape)
        } else {
            content
                .background {
                    fallbackSurface
                        .animation(DroppyAnimation.hover, value: isHovering)
                        .animation(DroppyAnimation.state, value: fill)
                }
                .scaleEffect(isPressed ? 0.96 : 1)
                .animation(DroppyAnimation.hoverQuick, value: isPressed)
                .contentShape(shape)
        }
    }

    @MainActor
    @ViewBuilder
    private var fallbackSurface: some View {
        if isSolid {
            shape
                .fill(wash)
                .overlay(shape.fill(DroppyGlassControl.interactionWash(
                    isHovering: isHovering,
                    isPressed: isPressed,
                    isEnabled: isEnabled
                )))
        } else {
            switch effectiveRenderingMode {
            case .flat:
                DroppyKitFlatControlSurface(
                    shape: shape,
                    fill: fill,
                    isHovering: isHovering,
                    isPressed: isPressed,
                    isEnabled: isEnabled,
                    colorScheme: colorScheme
                )
            case .liveGlass, .optical:
                // Pre-macOS 26 material fallback.
                shape
                    .fill(.ultraThinMaterial)
                    .overlay { LiquidGlassFrostVeil(shape: shape) }
                    .overlay { shape.fill(Color.white).opacity(colorScheme == .dark ? 0 : 0.55) }
                    .overlay(shape.fill(wash))
            }
        }
    }
}

// MARK: - Global Flat buttons observer and surface (internal, ABI-1 safe)

/// Single shared observer for Droppy's global "Flat buttons" preference
/// (`useFlatButtons`) so external droplets switch between Liquid Glass and
/// crisp flat controls live with zero per-button observers and zero rebuilds.
@MainActor
@Observable
final class DroppyKitFlatButtonsObserver {
    static let shared = DroppyKitFlatButtonsObserver()

    private static let defaultsKey = "useFlatButtons"

    private(set) var useFlatButtons: Bool

    @ObservationIgnored private var defaultsObserver: FlatButtonsDefaultsObserver?

    private init() {
        useFlatButtons = UserDefaults.standard.bool(forKey: Self.defaultsKey)
        defaultsObserver = FlatButtonsDefaultsObserver(key: Self.defaultsKey) {
            Task { @MainActor in
                DroppyKitFlatButtonsObserver.shared.refresh()
            }
        }
    }

    func refresh() {
        let next = UserDefaults.standard.bool(forKey: Self.defaultsKey)
        if next != useFlatButtons {
            useFlatButtons = next
        }
    }
}

/// Nonisolated KVO observer on `UserDefaults.standard` for a single key, so
/// raw KVO callouts carry no `@MainActor` executor check.
private final class FlatButtonsDefaultsObserver: NSObject, @unchecked Sendable {
    private let key: String
    private let onChange: @Sendable () -> Void

    init(key: String, onChange: @escaping @Sendable () -> Void) {
        self.key = key
        self.onChange = onChange
        super.init()
        UserDefaults.standard.addObserver(self, forKeyPath: key, options: [.new], context: nil)
    }

    deinit {
        UserDefaults.standard.removeObserver(self, forKeyPath: key)
    }

    override func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        onChange()
    }
}

/// Clean flat button surface mirroring Droppy's `DroppyFlatControlSurface` so
/// external droplets match the host app identically when Flat buttons is on.
private struct DroppyKitFlatControlSurface: View {
    let shape: AnyShape
    let fill: DroppyGlassControl.Fill
    let isHovering: Bool
    let isPressed: Bool
    let isEnabled: Bool
    let colorScheme: ColorScheme

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var isDark: Bool {
        colorScheme == .dark
    }

    var body: some View {
        ZStack {
            baseFill
            if colorSchemeContrast == .increased {
                // 2pt stroke clipped by `shape` draws an exact 1pt inner hairline.
                shape.stroke(
                    isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.20),
                    lineWidth: 2
                )
            }
        }
        .clipShape(shape)
    }

    @ViewBuilder
    private var baseFill: some View {
        switch fill {
        case .veil:
            if isDark {
                shape.fill(Color.white.opacity(!isEnabled ? 0.07 : (isPressed ? 0.24 : (isHovering ? 0.19 : 0.14))))
            } else {
                shape.fill(Color.black.opacity(!isEnabled ? 0.04 : (isPressed ? 0.16 : (isHovering ? 0.12 : 0.08))))
            }
        case .tinted(let tint):
            if isDark {
                shape.fill(tint.opacity(!isEnabled ? 0.34 : (isPressed ? 0.74 : (isHovering ? 0.68 : 0.58))))
            } else {
                shape.fill(tint.opacity(!isEnabled ? 0.42 : (isPressed ? 0.94 : (isHovering ? 0.88 : 0.80))))
            }
        case .solid(let tint):
            shape.fill(tint)
        }
    }
}

// MARK: - ABI-preserved native Liquid Glass surfaces

/// ABI-preserved native Liquid Glass surface wrapper. Renders
/// `DroppyKitFlatControlSurface` when inside a flat-controls subtree or when
/// the global Flat buttons preference (`useFlatButtons`) is enabled; otherwise
/// renders real native `.glassEffect(.regular, ...)` on macOS 26+ (and
/// `.ultraThinMaterial` before macOS 26) so previously compiled Store droplets
/// match Droppy's current control appearance with zero ABI change.
public struct DroppyOpticalGlassChrome<S: InsettableShape>: View {
    public let shape: S
    public var fill: DroppyGlassControl.Fill
    public var isHovering: Bool
    public var isPressed: Bool
    public var isEnabled: Bool
    public var colorSchemeOverride: ColorScheme?

    @Environment(\.colorScheme) private var environmentColorScheme

    public init(
        shape: S,
        fill: DroppyGlassControl.Fill = .veil,
        isHovering: Bool = false,
        isPressed: Bool = false,
        isEnabled: Bool = true,
        colorScheme: ColorScheme? = nil
    ) {
        self.shape = shape
        self.fill = fill
        self.isHovering = isHovering
        self.isPressed = isPressed
        self.isEnabled = isEnabled
        self.colorSchemeOverride = colorScheme
    }

    public var body: some View {
        DroppyKitOpticalGlassBody(
            shape: shape,
            fill: fill,
            isHovering: isHovering,
            isPressed: isPressed,
            isEnabled: isEnabled,
            colorScheme: colorSchemeOverride ?? environmentColorScheme
        )
    }
}

/// Type-erased `AnyShape` ABI-preserved native Liquid Glass surface wrapper.
/// Renders `DroppyKitFlatControlSurface` when inside a flat-controls subtree
/// or when the global Flat buttons preference (`useFlatButtons`) is enabled;
/// otherwise renders real native `.glassEffect(.regular, ...)` on macOS 26+
/// (and `.ultraThinMaterial` before macOS 26).
public struct DroppyKitOpticalGlassSurface: View {
    public let shape: AnyShape
    public var fill: DroppyGlassControl.Fill
    public var isHovering: Bool
    public var isPressed: Bool
    public var isEnabled: Bool
    public var colorSchemeOverride: ColorScheme?

    @Environment(\.colorScheme) private var environmentColorScheme

    public init(
        shape: AnyShape,
        fill: DroppyGlassControl.Fill = .veil,
        isHovering: Bool = false,
        isPressed: Bool = false,
        isEnabled: Bool = true,
        colorScheme: ColorScheme? = nil
    ) {
        self.shape = shape
        self.fill = fill
        self.isHovering = isHovering
        self.isPressed = isPressed
        self.isEnabled = isEnabled
        self.colorSchemeOverride = colorScheme
    }

    public var body: some View {
        DroppyKitOpticalGlassBody(
            shape: shape,
            fill: fill,
            isHovering: isHovering,
            isPressed: isPressed,
            isEnabled: isEnabled,
            colorScheme: colorSchemeOverride ?? environmentColorScheme
        )
    }
}

/// Shared private body for `DroppyOpticalGlassChrome` and
/// `DroppyKitOpticalGlassSurface` so environment checks live outside both
/// public structs (preserving identical stored layout and ABI).
private struct DroppyKitOpticalGlassBody<S: Shape>: View {
    let shape: S
    let fill: DroppyGlassControl.Fill
    let isHovering: Bool
    let isPressed: Bool
    let isEnabled: Bool
    let colorScheme: ColorScheme

    @Environment(\.droppyGlassControlsFlat) private var isFlat
    @Environment(\.droppyKitGlassRenderingMode) private var renderingMode
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @MainActor
    private var prefersFlat: Bool {
        isFlat || reduceTransparency || renderingMode == .flat || DroppyKitFlatButtonsObserver.shared.useFlatButtons
    }

    var body: some View {
        styledBody
    }

    @MainActor
    @ViewBuilder
    private var styledBody: some View {
        switch fill {
        case .solid(let color):
            shape.fill(color)
        case .veil:
            if prefersFlat {
                DroppyKitFlatControlSurface(
                    shape: (shape as? AnyShape) ?? AnyShape(shape),
                    fill: .veil,
                    isHovering: isHovering,
                    isPressed: isPressed,
                    isEnabled: isEnabled,
                    colorScheme: colorScheme
                )
            } else if #available(macOS 26.0, *) {
                Color.clear
                    .glassEffect(.regular, in: shape)
            } else {
                shape
                    .fill(.ultraThinMaterial)
                    .overlay { shape.fill(Color.white).opacity(colorScheme == .dark ? 0 : 0.55) }
                    .overlay {
                        shape.fill(DroppyGlassControl.wash(
                            for: .veil,
                            colorScheme: colorScheme,
                            isHovering: isHovering,
                            isPressed: isPressed,
                            isEnabled: isEnabled
                        ))
                    }
            }
        case .tinted(let tint):
            if prefersFlat {
                DroppyKitFlatControlSurface(
                    shape: (shape as? AnyShape) ?? AnyShape(shape),
                    fill: .tinted(tint),
                    isHovering: isHovering,
                    isPressed: isPressed,
                    isEnabled: isEnabled,
                    colorScheme: colorScheme
                )
            } else if #available(macOS 26.0, *) {
                let tintOpacity = DroppyGlassControl.liveTintOpacity(
                    colorScheme: colorScheme,
                    isEnabled: isEnabled
                )
                Color.clear
                    .glassEffect(.regular.tint(tint.opacity(tintOpacity)), in: shape)
            } else {
                shape
                    .fill(.ultraThinMaterial)
                    .overlay { shape.fill(Color.white).opacity(colorScheme == .dark ? 0 : 0.55) }
                    .overlay {
                        shape.fill(DroppyGlassControl.wash(
                            for: .tinted(tint),
                            colorScheme: colorScheme,
                            isHovering: isHovering,
                            isPressed: isPressed,
                            isEnabled: isEnabled
                        ))
                    }
            }
        }
    }
}

// MARK: - The glass button style

/// The glass control as a button style for labels that size themselves:
/// `shape` and `fill` in, the ink from the fill unless the label sets its own
/// (an accent glyph, red for a destructive action).
///
/// ``DroppyQuietButtonStyle``, ``DroppyAccentButtonStyle`` and
/// ``DroppyCircleButtonStyle`` are this control with Droppy's own sizing;
/// reach for this one when a label brings its own.
public struct DroppyGlassButtonStyle: ButtonStyle {
    public var shape: AnyShape
    public var fill: DroppyGlassControl.Fill

    /// Creates the style.
    /// - Parameters:
    ///   - shape: The control's silhouette. Defaults to a capsule.
    ///   - fill: What is painted over the glass. Defaults to plain glass.
    public init(shape: AnyShape = AnyShape(Capsule(style: .continuous)), fill: DroppyGlassControl.Fill = .veil) {
        self.shape = shape
        self.fill = fill
    }

    public func makeBody(configuration: Configuration) -> some View {
        DroppyGlassButtonContent(configuration: configuration, shape: shape, fill: fill)
    }
}

private struct DroppyGlassButtonContent: View {
    let configuration: ButtonStyleConfiguration
    let shape: AnyShape
    let fill: DroppyGlassControl.Fill
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        configuration.label
            .foregroundStyle(DroppyGlassControl.ink(for: fill, colorScheme: colorScheme, isEnabled: isEnabled))
            .droppyGlassControlChrome(shape: shape, fill: fill, isHovering: isHovering, isPressed: configuration.isPressed)
            .onHover { isHovering = $0 }
    }
}

// MARK: - The frost veil

/// The frosted-material veil every Liquid Glass surface in Droppy wears.
///
/// One 0 through 1 frost level, the slider in Settings, Theming, shared by
/// every glass surface in the app: 0 is the clear macOS 26 look, 1 is the
/// classic frosted material. The key is Droppy's own, so inside Droppy or the
/// Playground a droplet's controls follow the user's slider live; in the
/// harness the level is the harness's own defaults, 0 unless set.
///
/// The frost is a real `NSVisualEffectView` (`.popover`, behind-window, kept
/// active so it renders in the notch's non-activating panel) crossfaded over
/// the glass at opacity == level. Nothing mounts at 0.
struct LiquidGlassFrostVeil: View {
    @AppStorage("liquidGlassFrostLevel") private var frostLevel = 0.0

    var shape: AnyShape

    var body: some View {
        let level = min(1, max(0, frostLevel))
        if level > 0.01 {
            DroppyPassiveGlassMaterial(material: .popover, blendingMode: .behindWindow)
                .clipShape(shape)
                .opacity(level)
                .allowsHitTesting(false)
        }
    }
}

/// `NSVisualEffectView` kept active so the material renders whether or not
/// the window is key, and out of the way of every click.
private final class DroppyPassiveGlassMaterialView: NSVisualEffectView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct DroppyPassiveGlassMaterial: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        // Direct init(frame:), never a bare init() (macOS 27 executor check).
        let view = DroppyPassiveGlassMaterialView(frame: .zero)
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSVisualEffectView, context: Context) -> CGSize? {
        CGSize(
            width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 0,
            height: proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? 0
        )
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != material {
            nsView.material = material
        }
        if nsView.blendingMode != blendingMode {
            nsView.blendingMode = blendingMode
        }
    }
}

// MARK: - Liquid Glass Text Fields

/// Adaptive flat recessed-well palette matching Droppy's `DroppyNativePopupPalette`
/// for text field fallbacks (Flat buttons, Reduce Transparency, shelf surfaces,
/// and pre-macOS 26).
private enum DropletGlassTextFieldPalette {
    static let wellBorderWidth: CGFloat = 1

    static let wellFill: Color = adaptiveInk(
        dark: 0.055,
        light: 0.04,
        increasedDark: 0.10,
        increasedLight: 0.08
    )

    static let wellBorder: Color = adaptiveInk(
        dark: 0.09,
        light: 0.08,
        increasedDark: 0.24,
        increasedLight: 0.22
    )

    private static func adaptiveInk(
        dark: CGFloat,
        light: CGFloat,
        increasedDark: CGFloat,
        increasedLight: CGFloat
    ) -> Color {
        let color = NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [
                .darkAqua,
                .aqua,
                .accessibilityHighContrastDarkAqua,
                .accessibilityHighContrastAqua,
            ]) {
            case .accessibilityHighContrastDarkAqua:
                return NSColor(srgbRed: 1, green: 1, blue: 1, alpha: increasedDark)
            case .accessibilityHighContrastAqua:
                return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: increasedLight)
            case .darkAqua:
                return NSColor(srgbRed: 1, green: 1, blue: 1, alpha: dark)
            default:
                return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: light)
            }
        }
        return Color(nsColor: color)
    }
}

/// Single-line Liquid Glass capsule chrome for droplet Settings, popups, and
/// panel text fields. Automatically falls back to the flat recessed well when
/// Flat buttons, Reduce Transparency, a flat subtree (`droppyFlatGlassControls()`),
/// or `usesFlatChrome` is active.
private struct DropletGlassTextFieldModifier: ViewModifier {
    let height: CGFloat
    let leadingInset: CGFloat
    let trailingInset: CGFloat
    let usesFlatChrome: Bool

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.droppyGlassControlsFlat) private var prefersFlat

    @MainActor
    private var shouldUseFlat: Bool {
        usesFlatChrome
            || reduceTransparency
            || prefersFlat
            || DroppyKitFlatButtonsObserver.shared.useFlatButtons
    }

    func body(content: Content) -> some View {
        styledBody(content: content)
    }

    @MainActor
    private func styledBody(content: Content) -> some View {
        let shape = Capsule(style: .continuous)
        let padded = content
            .textFieldStyle(.plain)
            .multilineTextAlignment(.leading)
            .lineLimit(1)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, leadingInset)
            .padding(.trailing, trailingInset)
            .frame(height: height, alignment: .center)

        return Group {
            if #available(macOS 26.0, *), !shouldUseFlat {
                padded
                    .background {
                        if isEnabled, isHovering {
                            shape.fill((colorScheme == .dark ? Color.white : Color.black).opacity(0.06))
                        }
                    }
                    .glassEffect(.regular.interactive(isEnabled), in: shape)
                    .overlay {
                        if colorSchemeContrast == .increased {
                            shape
                                .stroke(
                                    colorScheme == .dark ? Color.white.opacity(0.28) : Color.black.opacity(0.22),
                                    lineWidth: 2
                                )
                                .clipShape(shape)
                                .allowsHitTesting(false)
                        }
                    }
            } else {
                padded
                    .background {
                        ZStack {
                            shape.fill(DropletGlassTextFieldPalette.wellFill)
                            if isEnabled, isHovering {
                                shape.fill((colorScheme == .dark ? Color.white : Color.black).opacity(0.05))
                            }
                        }
                    }
                    .overlay {
                        shape
                            .strokeBorder(
                                DropletGlassTextFieldPalette.wellBorder,
                                lineWidth: DropletGlassTextFieldPalette.wellBorderWidth
                            )
                            .allowsHitTesting(false)
                    }
            }
        }
        .contentShape(shape)
        .onHover { hovering in
            isHovering = isEnabled ? hovering : false
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { isHovering = false }
        }
    }
}

/// Multiline Liquid Glass rounded-rectangle chrome for growing text fields.
private struct DropletGlassMultilineTextFieldModifier: ViewModifier {
    let cornerRadius: CGFloat
    let usesFlatChrome: Bool

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.droppyGlassControlsFlat) private var prefersFlat

    @MainActor
    private var shouldUseFlat: Bool {
        usesFlatChrome
            || reduceTransparency
            || prefersFlat
            || DroppyKitFlatButtonsObserver.shared.useFlatButtons
    }

    func body(content: Content) -> some View {
        styledBody(content: content)
    }

    @MainActor
    private func styledBody(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let padded = content
            .textFieldStyle(.plain)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

        return Group {
            if #available(macOS 26.0, *), !shouldUseFlat {
                padded
                    .background {
                        if isEnabled, isHovering {
                            shape.fill((colorScheme == .dark ? Color.white : Color.black).opacity(0.06))
                        }
                    }
                    .glassEffect(.regular.interactive(isEnabled), in: shape)
                    .overlay {
                        if colorSchemeContrast == .increased {
                            shape
                                .stroke(
                                    colorScheme == .dark ? Color.white.opacity(0.28) : Color.black.opacity(0.22),
                                    lineWidth: 2
                                )
                                .clipShape(shape)
                                .allowsHitTesting(false)
                        }
                    }
            } else {
                padded
                    .background {
                        ZStack {
                            shape.fill(DropletGlassTextFieldPalette.wellFill)
                            if isEnabled, isHovering {
                                shape.fill((colorScheme == .dark ? Color.white : Color.black).opacity(0.05))
                            }
                        }
                    }
                    .overlay {
                        shape
                            .strokeBorder(
                                DropletGlassTextFieldPalette.wellBorder,
                                lineWidth: DropletGlassTextFieldPalette.wellBorderWidth
                            )
                            .allowsHitTesting(false)
                    }
            }
        }
        .contentShape(shape)
        .onHover { hovering in
            isHovering = isEnabled ? hovering : false
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { isHovering = false }
        }
    }
}

public extension View {
    /// Applies single-line Liquid Glass capsule chrome to a text field or secure field.
    func dropletGlassTextField(
        height: CGFloat = 28,
        leadingInset: CGFloat = 12,
        trailingInset: CGFloat = 12,
        usesFlatChrome: Bool = false
    ) -> some View {
        modifier(DropletGlassTextFieldModifier(
            height: height,
            leadingInset: leadingInset,
            trailingInset: trailingInset,
            usesFlatChrome: usesFlatChrome
        ))
    }

    /// Applies multiline Liquid Glass rounded-rectangle chrome to a growing text field.
    func dropletGlassMultilineTextField(
        cornerRadius: CGFloat = 12,
        usesFlatChrome: Bool = false
    ) -> some View {
        modifier(DropletGlassMultilineTextFieldModifier(
            cornerRadius: cornerRadius,
            usesFlatChrome: usesFlatChrome
        ))
    }
}

/// Liquid Glass capsule text field with an embedded trailing accessory (for
/// example a visibility toggle, clear control, or concentric submit pill)
/// seated inside the field's trailing inset without stacking nested glass.
public struct DropletGlassTextFieldWithTrailing<Field: View, Trailing: View>: View {
    private let height: CGFloat
    private let trailingInset: CGFloat
    private let trailingPadding: CGFloat
    private let usesFlatChrome: Bool
    private let field: Field
    private let trailing: Trailing

    public init(
        height: CGFloat = 32,
        trailingInset: CGFloat = 46,
        trailingPadding: CGFloat = 4,
        usesFlatChrome: Bool = false,
        @ViewBuilder field: () -> Field,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.height = height
        self.trailingInset = trailingInset
        self.trailingPadding = trailingPadding
        self.usesFlatChrome = usesFlatChrome
        self.field = field()
        self.trailing = trailing()
    }

    public var body: some View {
        ZStack(alignment: .trailing) {
            field
                .dropletGlassTextField(
                    height: height,
                    trailingInset: trailingInset,
                    usesFlatChrome: usesFlatChrome
                )

            trailing
                .padding(.trailing, trailingPadding)
        }
    }
}

/// Single-line Liquid Glass capsule text field with an embedded trailing flat
/// capsule action button (32pt capsule, 34x24 pill inset 4pt concentrically on
/// top, bottom, and trailing edges, mini spinner while busy, never stacking
/// `.glassEffect` on the embedded pill).
public struct DropletActionTextField: View {
    private let placeholder: String
    @Binding private var text: String
    private let actionIcon: String
    private let actionHelp: String?
    private let isSecure: Bool
    private let isBusy: Bool
    private let isEnabled: Bool
    private let canSubmit: Bool?
    private let height: CGFloat
    private let usesFlatChrome: Bool
    private let onSubmit: @MainActor () -> Void

    @State private var isActionHovering = false
    @Environment(\.isEnabled) private var environmentEnabled
    @Environment(\.colorScheme) private var colorScheme

    public init(
        _ placeholder: String,
        text: Binding<String>,
        actionIcon: String = "checkmark",
        actionHelp: String? = nil,
        isSecure: Bool = false,
        isBusy: Bool = false,
        isEnabled: Bool = true,
        canSubmit: Bool? = nil,
        height: CGFloat = 32,
        usesFlatChrome: Bool = false,
        onSubmit: @escaping @MainActor () -> Void
    ) {
        self.placeholder = placeholder
        self._text = text
        self.actionIcon = actionIcon
        self.actionHelp = actionHelp
        self.isSecure = isSecure
        self.isBusy = isBusy
        self.isEnabled = isEnabled
        self.canSubmit = canSubmit
        self.height = height
        self.usesFlatChrome = usesFlatChrome
        self.onSubmit = onSubmit
    }

    private var effectiveEnabled: Bool {
        isEnabled && environmentEnabled
    }

    private var effectiveCanSubmit: Bool {
        guard !isBusy, effectiveEnabled else { return false }
        if let canSubmit {
            return canSubmit
        }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var buttonHeight: CGFloat {
        max(18, min(24, height - 8))
    }

    private var buttonInset: CGFloat {
        max(3, (height - buttonHeight) / 2)
    }

    private var resolvedTrailingInset: CGFloat {
        34 + buttonInset + 8
    }

    public var body: some View {
        DropletGlassTextFieldWithTrailing(
            height: height,
            trailingInset: resolvedTrailingInset,
            trailingPadding: buttonInset,
            usesFlatChrome: usesFlatChrome
        ) {
            Group {
                if isSecure {
                    SecureField("", text: $text, prompt: Text(verbatim: placeholder))
                } else {
                    TextField("", text: $text, prompt: Text(verbatim: placeholder))
                }
            }
            .labelsHidden()
            .disabled(!effectiveEnabled || isBusy)
            .onSubmit {
                if effectiveCanSubmit {
                    onSubmit()
                }
            }
        } trailing: {
            actionButton
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        let primaryTint = DroppyGlassControl.primaryTint
        let activeInk = DroppyGlassControl.ink(
            for: .solid(primaryTint),
            colorScheme: colorScheme,
            isEnabled: true
        )
        let labelText = (actionHelp?.isEmpty == false ? actionHelp! : DropletStrings.localized("Submit"))
        let button = Button {
            if effectiveCanSubmit {
                onSubmit()
            }
        } label: {
            Group {
                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: actionIcon)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(
                            effectiveCanSubmit
                                ? activeInk
                                : AdaptiveColors.secondaryTextAuto.opacity(0.6)
                        )
                }
            }
            .frame(width: 34, height: buttonHeight)
            .background {
                Capsule(style: .continuous)
                    .fill(effectiveCanSubmit ? primaryTint : AdaptiveColors.overlayAuto(0.08))
                    .overlay {
                        if effectiveCanSubmit, isActionHovering {
                            Capsule(style: .continuous)
                                .fill(AdaptiveColors.overlayAuto(0.10))
                        }
                    }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!effectiveCanSubmit)
        .onHover { hovering in
            isActionHovering = effectiveCanSubmit ? hovering : false
        }
        .onChange(of: effectiveCanSubmit) { _, allowed in
            if !allowed { isActionHovering = false }
        }
        .accessibilityLabel(Text(verbatim: labelText))

        if let actionHelp, !actionHelp.isEmpty {
            button.help(actionHelp)
        } else {
            button
        }
    }
}
