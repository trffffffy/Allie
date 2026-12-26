//
//  AdaptiveColors.swift
//  DroppyKit
//
//  Semantic color palette that adapts to the active macOS appearance.
//
//  Honest note: this standalone build resolves the tokens from the system
//  semantic colors. Inside Droppy the same token names resolve through the
//  host's theme engine, which folds in the user's chosen highlight color and
//  window tint. Code written against these tokens picks the themed values up
//  automatically when running inside Droppy; never hardcode colors instead.
//

import SwiftUI
import AppKit

/// Host-installed theme hooks.
///
/// ``AdaptiveColors/selectionBlueAuto`` promised "inside Droppy this is the
/// user's chosen highlight color" from day one, but nothing delivered it: the
/// token always read the system accent, so a droplet's selected segment
/// rendered accent-blue beside native rows using the host's neutral default
/// highlight. This bridge is the delivery mechanism.
///
/// Same shape and same reasoning as ``DroppyKitHostBridge``: droplets run
/// in-process, so the provider has no public setter and the first
/// installation wins: a droplet loaded after launch cannot repoint the
/// host's theme. Reads are lock-guarded, not `@MainActor`, because color
/// tokens are read from off-main layout code too (mirrors the host's own
/// `ThemeSelectionCache`).
public enum DroppyKitThemeResolution: Sendable {
    /// Standalone previews and harnesses intentionally use the system accent.
    /// This is a distinct runtime mode, not a missing-host substitution.
    case standalone
    /// Droppy installed a provider before any external product activated.
    case hosted
}

public enum DroppyKitThemeBridge {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var highlightProviderStorage: (@Sendable () -> NSColor)?
    nonisolated(unsafe) private static var resolutionStorage: DroppyKitThemeResolution = .standalone

    /// Installs the host's highlight-color provider. **Host processes only.**
    ///
    /// The provider is called on every themed color read and must be cheap
    /// and thread-safe. The first call wins and later calls are ignored.
    ///
    /// - Returns: `true` when this call installed the provider, `false` when
    ///   one was already installed and nothing changed.
    @discardableResult
    public static func installHighlightColorProvider(
        _ provider: @escaping @Sendable () -> NSColor
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard highlightProviderStorage == nil else { return false }
        highlightProviderStorage = provider
        resolutionStorage = .hosted
        return true
    }

    /// Whether a host installed a highlight provider. `false` is the normal
    /// state outside Droppy (previews, the harness), where the tokens fall
    /// back to the system accent.
    public static var isHighlightColorProviderInstalled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return highlightProviderStorage != nil
    }

    /// Whether tokens are resolving in the explicit standalone or hosted mode.
    public static var resolution: DroppyKitThemeResolution {
        lock.lock()
        defer { lock.unlock() }
        return resolutionStorage
    }

    /// Resolves the highlight from the current explicit runtime mode.
    ///
    /// A hosted mode without a provider is an integration defect, not a reason
    /// to silently render a system-accent substitute beside the host UI.
    static var resolvedHighlightColor: NSColor {
        lock.lock()
        let resolution = resolutionStorage
        let provider = highlightProviderStorage
        lock.unlock()

        switch resolution {
        case .standalone:
            return .controlAccentColor
        case .hosted:
            guard let provider else {
                preconditionFailure("DroppyKit hosted theme resolution requires a highlight provider")
            }
            return provider()
        }
    }
}

/// Semantic color palette for droplet UI.
///
/// Droppy's control family is quiet and strokeless: fills and opacity ladders,
/// never outline rings, never gradients. These tokens are the ladder.
public enum AdaptiveColors {
    /// Base contrast tint used for overlays (white in dark mode, black in
    /// light mode).
    public static var contrastTintAuto: Color { Color(nsColor: .labelColor) }

    /// Default button and control background overlay.
    public static var buttonBackgroundAuto: Color { contrastTintAuto.opacity(0.10) }

    /// Hover and active overlay.
    public static var hoverBackgroundAuto: Color { contrastTintAuto.opacity(0.16) }

    /// Overlay helper for one-off opacities on the contrast tint.
    public static func overlayAuto(_ opacity: Double) -> Color {
        contrastTintAuto.opacity(opacity)
    }

    /// Subtle divider color for cards and containers.
    public static var subtleBorderAuto: Color { Color(nsColor: .separatorColor).opacity(0.75) }

    /// Opaque panel and window background.
    public static var panelBackgroundAuto: Color { Color(nsColor: .windowBackgroundColor) }

    /// Primary text color.
    public static var primaryTextAuto: Color { Color(nsColor: .labelColor) }

    /// Secondary text color.
    public static var secondaryTextAuto: Color { Color(nsColor: .secondaryLabelColor) }

    /// Unified primary action accent. Hosted Droppy resolves the user's chosen
    /// highlight through ``DroppyKitThemeBridge``; standalone previews and
    /// harnesses explicitly resolve the system accent.
    ///
    /// Was hardcoded to the system accent before the bridge existed, which
    /// rendered a droplet's selected picker segment accent-blue while the
    /// host's own pickers used the theme highlight (neutral `labelColor` by
    /// default).
    public static var selectionBlueAuto: Color {
        Color(nsColor: DroppyKitThemeBridge.resolvedHighlightColor)
    }

    /// Best-contrast text color to draw on top of ``selectionBlueAuto``.
    /// The highlight can be light or dark, so a fixed white label would
    /// vanish on light highlights; pick black or white by luminance. Same
    /// branch constants as the host's `ThemeSelectionCache`.
    ///
    /// Read per drawing appearance, like the host's own token: the default
    /// highlight is `labelColor`, near-white in Dark and near-black in Light,
    /// so one reading taken when the body ran drew white ink on a white disc
    /// on the always-dark shell while the app was Light, and kept the old
    /// ink after a Light/Dark switch.
    public static var selectionForegroundAuto: Color {
        let accent = DroppyKitThemeBridge.resolvedHighlightColor
        selectionForegroundLock.lock()
        defer { selectionForegroundLock.unlock() }
        // One dynamic ink per highlight colour, so an unchanged highlight
        // hands SwiftUI the same `Color` on every body pass.
        if let cached = selectionForegroundCache, cached.accent === accent {
            return cached.ink
        }
        let ink = Color(nsColor: NSColor(name: nil) { appearance in
            var resolved: NSColor?
            appearance.performAsCurrentDrawingAppearance {
                resolved = accent.usingColorSpace(.deviceRGB)
            }
            guard let rgb = resolved else { return .white }
            let luminance = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent
            return luminance > 0.62 ? NSColor.black.withAlphaComponent(0.85) : .white
        })
        selectionForegroundCache = (accent, ink)
        return ink
    }

    private static let selectionForegroundLock = NSLock()
    nonisolated(unsafe) private static var selectionForegroundCache: (accent: NSColor, ink: Color)?

    /// Dynamic Island pill background: always pure black, so the island
    /// matches the physical notch independent of system appearance.
    public static var dynamicIslandBackgroundAuto: Color { .black }

    // MARK: - Notch-surface foregrounds (DroppyKit 0.4.2)
    //
    // Every shell is pinned Dark by its host: a physical camera notch's, an
    // island's and a notchless display's alike. Resolve per drawing
    // appearance anyway, so a mount on a light host surface keeps its ink.
    private static let notchSurfaceInk = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .white : .black
    })

    /// Primary foreground on notch/island/HUD chrome: white in Dark and
    /// black in Light, following the host view's appearance.
    public static var notchSurfacePrimaryText: Color { notchSurfaceInk }

    /// Secondary foreground on notch/island/HUD chrome (0.82 opacity).
    public static var notchSurfaceSecondaryText: Color { notchSurfaceInk.opacity(0.82) }

    /// Tertiary foreground on notch/island/HUD chrome (0.60 opacity).
    public static var notchSurfaceTertiaryText: Color { notchSurfaceInk.opacity(0.60) }

    // MARK: - Shelf card (DroppyKit 1.1.0)

    /// The fill of a raised surface inside a widget: a tile, a chip, a row
    /// that has to stand off the shell.
    ///
    /// White in Dark and black in Light, resolved against the host view's
    /// appearance like the foregrounds above.
    ///
    /// Not a card around the widget. Droppy draws no frame behind a widget,
    /// its own or a droplet's: almost every Droppy widget sits directly on
    /// the shell, which supplies the background. Wrapping a whole
    /// widget in this fill, or in any border, is the one thing that makes a
    /// droplet look foreign on the shelf. See <doc:DesignGuidelines>.
    public static var notchSurfaceCardFill: Color { notchSurfaceInk.opacity(0.10) }

    /// The same card under the pointer (0.15 opacity).
    public static var notchSurfaceCardHoverFill: Color { notchSurfaceInk.opacity(0.15) }
}
