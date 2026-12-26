//
//  DroppyAnimation.swift
//  DroppyKit
//
//  Named motion presets matching Droppy's internal animation system. Use
//  these instead of ad hoc springs so droplet motion settles on the same
//  clocks as the notch shell.
//
//  Display tuning, exactly like the host. Droppy stretches every duration
//  and spring response by a per-display factor so frame stepping stays
//  invisible on lower-refresh panels: x1.0 at 100Hz and up, x1.1 from 75 to
//  99Hz, x1.18 at 60Hz, resolved from the built-in (notch-owning) screen and
//  cached for two seconds. These presets apply the same factor; before 0.4.2
//  they published the bare reference-display values, so droplet motion
//  visibly outran every native surface on a 60Hz panel.
//
//  Reduce Motion, precisely. Every preset that carries bounce or a long
//  settle reads the setting and collapses to a short ease. The pointer-tracking
//  presets (`press`, `drag`) and `hoverQuick` deliberately do not: they follow
//  an input the user is driving, or are already inside a single frame budget,
//  and shortening them further only makes them feel broken. So do not add your
//  own Reduce Motion check on top of a preset; you will double-shorten the ones
//  that branch, and the ones that do not branch are that way on purpose.
//
//  Hosted versus standalone. Inside Droppy the `state`, `notchOpen` and
//  `notchClose` presets resolve through ``DroppyKitMotionBridge``, which the
//  host installs before any droplet loads. They use the host's current
//  curves: shelf size, animation speed, display tuning and
//  accessibility are all folded in at read time. With no provider installed
//  (external developer previews, the harness) each falls back to the
//  standalone formula below, which reproduces the reference (Regular) shelf
//  values. The remaining presets are standalone-only.
//

import SwiftUI
import AppKit

/// Host-installed motion hooks.
///
/// Supplies the host's current state, opening and closing animations, including
/// its shelf size, speed and accessibility preferences.
///
/// Like ``DroppyKitThemeBridge``, the first installation wins. The lock
/// protects provider registration; preset reads retain the animation API's
/// UI-thread requirement and invoke the provider on the caller's thread.
public enum DroppyKitMotionBridge {
    /// The presets the host can supply.
    public enum Preset: Sendable {
        case state
        case notchOpen
        case notchClose
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var providerStorage: (@Sendable (Preset) -> Animation)?

    /// Installs the host's motion provider. **Host processes only.**
    ///
    /// The provider is called on every bridged preset read and must resolve
    /// the host's current animation fresh each time. Caching a value here
    /// would freeze a curve the user can still change. The first call wins and
    /// later calls are ignored.
    ///
    /// - Returns: `true` when this call installed the provider, `false` when
    ///   one was already installed and nothing changed.
    @discardableResult
    public static func installProvider(
        _ provider: @escaping @Sendable (Preset) -> Animation
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard providerStorage == nil else { return false }
        providerStorage = provider
        return true
    }

    /// Whether a host installed a motion provider. `false` is the normal state
    /// outside Droppy (previews, the harness), where the bridged presets use
    /// their standalone formulas.
    public static var isProviderInstalled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return providerStorage != nil
    }

    /// Resolves one preset from the installed provider, if any.
    ///
    /// The lock only guards the copy of the provider reference; it is released
    /// before the provider runs, so host code is never called with the lock
    /// held.
    static func animation(for preset: Preset) -> Animation? {
        lock.lock()
        let provider = providerStorage
        lock.unlock()
        return provider?(preset)
    }
}

/// Droppy's named animation presets. Read these on the UI thread.
public enum DroppyAnimation {
    private static var prefersReducedMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    // MARK: - Display tuning

    /// Cached no-screen refresh rate, refreshed at most every two seconds,
    /// mirroring the host's cache so per-frame animation creation stays
    /// cheap. Main-thread-only access, like every animation call site.
    private nonisolated(unsafe) static var cachedDefaultRefreshRate: Int = 0
    private nonisolated(unsafe) static var cachedDefaultRefreshRateTimestamp: CFTimeInterval = 0

    /// Best available refresh rate. Prefers the built-in (notch-owning)
    /// screen (the surfaces this module tunes render there while the mouse
    /// can rest on a different-Hz panel), then falls back through the screen
    /// under the mouse, the main screen, and any screen, floored at 60.
    private static func refreshRate(for screen: NSScreen?) -> Int {
        if let screen {
            return max(screen.maximumFramesPerSecond, 60)
        }

        let now = CACurrentMediaTime()
        if cachedDefaultRefreshRate > 0, (now - cachedDefaultRefreshRateTimestamp) < 2.0 {
            return cachedDefaultRefreshRate
        }

        let rate: Int = {
            if let builtIn = NSScreen.screens.first(where: { CGDisplayIsBuiltin($0.droppyKitDisplayID) != 0 }) {
                return max(builtIn.maximumFramesPerSecond, 60)
            }
            let mouse = NSEvent.mouseLocation
            if let underMouse = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
                return max(underMouse.maximumFramesPerSecond, 60)
            }
            if let main = NSScreen.main {
                return max(main.maximumFramesPerSecond, 60)
            }
            if let first = NSScreen.screens.first {
                return max(first.maximumFramesPerSecond, 60)
            }
            return 60
        }()
        cachedDefaultRefreshRate = rate
        cachedDefaultRefreshRateTimestamp = now
        return rate
    }

    /// The host's per-display duration multiplier: slightly lengthen motion
    /// on lower-refresh displays so frame stepping is less visible.
    private static func motionScale(for screen: NSScreen?) -> Double {
        let fps = refreshRate(for: screen)
        if fps >= 100 { return 1.0 }   // ProMotion / high-refresh
        if fps >= 75 { return 1.1 }    // 75-99Hz panels
        return 1.18                    // 60Hz panels
    }

    /// A duration or spring response stretched by the display's motion scale.
    private static func tuned(_ base: Double, for screen: NSScreen? = nil) -> Double {
        base * motionScale(for: screen)
    }

    // MARK: - Hover

    /// Standard hover animation. Every hover-driven change (buttons, cards,
    /// list items) settles on this snappy clock.
    public static var hover: Animation {
        if prefersReducedMotion { return .easeOut(duration: tuned(0.14)) }
        return .snappy(duration: tuned(0.4))
    }

    /// Quick hover animation: instant feedback, no bounce. For small
    /// indicators and icons. Also the clock every native button animates its
    /// pressed state on.
    public static var hoverQuick: Animation {
        .easeOut(duration: tuned(0.1))
    }

    /// Buttery hover scale. For "ready to expand" preview feedback.
    public static var hoverScale: Animation {
        if prefersReducedMotion { return .easeOut(duration: tuned(0.12)) }
        return .spring(response: tuned(0.36), dampingFraction: 0.9, blendDuration: 0)
    }

    /// Small hover scale for cards, the host's `scaleHover`.
    public static var scaleHover: Animation {
        .spring(response: tuned(0.24), dampingFraction: 0.8)
    }

    // MARK: - State

    /// Standard state change: toggles, selection changes, mode switches,
    /// structural reveals.
    ///
    /// Uses the host's current `state` through ``DroppyKitMotionBridge``.
    /// Standalone previews use the reference smooth 0.27-second cross-fade,
    /// adjusted for the display. Like the host, it carries no bounce.
    public static var state: Animation {
        DroppyKitMotionBridge.animation(for: .state) ?? .smooth(duration: tuned(0.27))
    }

    /// Subtle grouped-button selection transition for settings tiles and
    /// segmented rows.
    public static var segmentedSelection: Animation {
        if prefersReducedMotion { return .easeOut(duration: tuned(0.16)) }
        return .spring(response: tuned(0.22), dampingFraction: 0.9, blendDuration: 0)
    }

    /// Emphasized state change: favorites, flags, important switches.
    public static var stateEmphasis: Animation {
        if prefersReducedMotion { return .easeOut(duration: tuned(0.2)) }
        return .spring(response: tuned(0.28), dampingFraction: 0.72)
    }

    /// Icon bounce: playful success feedback.
    public static var bounce: Animation {
        if prefersReducedMotion { return .easeOut(duration: tuned(0.2)) }
        return .spring(response: tuned(0.18), dampingFraction: 0.56)
    }

    // MARK: - Layout

    /// List reordering, filtering, insertion, and removal.
    public static var listChange: Animation { state }

    /// View entrance and exit: sheets, popovers, panels.
    public static var transition: Animation { state }

    // MARK: - Interactive

    /// Press feedback, immediate response.
    public static var press: Animation {
        .interactiveSpring(response: tuned(0.14), dampingFraction: 0.82)
    }

    /// Release feedback, natural bounce back.
    public static var release: Animation {
        .spring(response: tuned(0.24), dampingFraction: 0.74)
    }

    /// Drag tracking, follows the pointer precisely.
    public static var drag: Animation {
        .interactiveSpring(response: tuned(0.1), dampingFraction: 0.9)
    }

    /// Two-phase press, phase 1: quick snap on press down.
    public static var pressSnap: Animation {
        .spring(response: tuned(0.18), dampingFraction: 0.62)
    }

    /// Two-phase press, phase 2: slower settle on release.
    public static var pressSettle: Animation {
        .spring(response: tuned(0.24), dampingFraction: 0.78)
    }

    // MARK: - Notch press (the unified hover/press contract's clocks)

    /// The spring the host drives the collapsed notch's press-down grow on
    /// (DroppyKit 0.4.2). Pair with ``notchPressRelease(for:)``, resolving
    /// the direction at change time: the host picks the down spring while
    /// the press is held and the release spring on let-go, so each direction
    /// gets its own curve. Slow enough that the growth visibly travels,
    /// instant enough to feel 1:1 with the pointer.
    public static func notchPressDown(for screen: NSScreen? = nil) -> Animation {
        if prefersReducedMotion { return .easeOut(duration: tuned(0.16, for: screen)) }
        return .spring(response: tuned(0.24, for: screen), dampingFraction: 0.82, blendDuration: 0)
    }

    /// The settle-back spring on release or press-cancel (DroppyKit 0.4.2).
    /// Softer damping than the press so the surface relaxes back with a hint
    /// of elasticity instead of snapping.
    public static func notchPressRelease(for screen: NSScreen? = nil) -> Animation {
        if prefersReducedMotion { return .easeOut(duration: tuned(0.18, for: screen)) }
        return .spring(response: tuned(0.34, for: screen), dampingFraction: 0.68, blendDuration: 0)
    }

    // MARK: - Notch surface

    /// The spring Droppy opens a notch surface on: the shelf, a HUD strip
    /// growing into its card, and compact content unfolding back out of the
    /// notch (DroppyKit 1.8.0).
    ///
    /// Hosted, this is the host's current `shelfSurfaceOpen` read through
    /// ``DroppyKitMotionBridge``. Standalone it uses the host's values at the
    /// Regular shelf size (response 0.47, damping 0.76), display-tuned like
    /// every preset here; Reduce Motion settles critically damped on a short
    /// response, as the host does. ``DroppyTransition`` rides it; reach for it
    /// directly only when your own content has to land on the shell's clock.
    public static var notchOpen: Animation {
        DroppyKitMotionBridge.animation(for: .notchOpen)
            ?? notchSurfaceSpring(response: 0.47, dampingFraction: 0.76)
    }

    /// The spring Droppy closes a notch surface on (DroppyKit 1.8.0): the
    /// shelf, and a card folding back up into the notch.
    ///
    /// Hosted, this is the host's current `shelfSurfaceClose` read through
    /// ``DroppyKitMotionBridge``. Standalone it uses the host's Regular-shelf
    /// values: response 0.54, damping 0.90, so the surface does not bounce
    /// away from a dismissal.
    public static var notchClose: Animation {
        DroppyKitMotionBridge.animation(for: .notchClose)
            ?? notchSurfaceSpring(response: 0.54, dampingFraction: 0.90)
    }

    private static func notchSurfaceSpring(response: Double, dampingFraction: Double) -> Animation {
        let reduced = prefersReducedMotion
        let tunedResponse = tuned(reduced ? 0.30 : response)
        return .interpolatingSpring(
            mass: 1,
            stiffness: pow(2 * .pi / tunedResponse, 2),
            damping: 4 * .pi * (reduced ? 1.0 : dampingFraction) / tunedResponse,
            initialVelocity: 0
        )
    }

    /// The host's blur budget for a notch content transition: the full radius
    /// on a high-refresh panel, half on 60Hz, a third in Low Power Mode, and
    /// none under Reduce Motion, so a droplet's wash costs what Droppy's does.
    static func transitionBlurRadius(base: CGFloat) -> CGFloat {
        guard base > 0, !prefersReducedMotion else { return 0 }
        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            return max(1, base * 0.33)
        }
        if refreshRate(for: nil) <= 60 {
            return max(1.5, base * 0.5)
        }
        return base
    }

    // MARK: - Morphs

    /// In-place control width and shape morphs (search field expand and
    /// similar).
    public static var controlMorph: Animation {
        if prefersReducedMotion { return .easeOut(duration: tuned(0.18)) }
        return .spring(response: tuned(0.42), dampingFraction: 0.9, blendDuration: 0)
    }

    /// Panel slide inside a window (sidebar collapse and expand).
    public static var panelSlide: Animation {
        if prefersReducedMotion { return .easeOut(duration: tuned(0.18)) }
        return .spring(response: tuned(0.32), dampingFraction: 0.9, blendDuration: 0)
    }

    /// Tab and segment selection slide.
    public static var tabSelect: Animation {
        if prefersReducedMotion { return .easeOut(duration: tuned(0.16)) }
        return .spring(response: tuned(0.34), dampingFraction: 0.82, blendDuration: 0)
    }
}

private extension NSScreen {
    /// CGDirectDisplayID for built-in detection, mirroring the host's check.
    var droppyKitDisplayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
