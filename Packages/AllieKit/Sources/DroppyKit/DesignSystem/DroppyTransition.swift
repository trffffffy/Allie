//
//  DroppyTransition.swift
//  DroppyKit
//
//  How content arrives on the notch and leaves it, exactly as Droppy's own
//  HUDs and live activities do it. The endpoints, blur budgets and curves are
//  the host's, mirrored the way `DroppyAnimation` mirrors its springs.
//

import SwiftUI
import AppKit

/// The content transitions Droppy's own notch surfaces use (DroppyKit 1.8.0).
///
/// ## What the host already animates
///
/// You never animate the entrance of a view you hand the host. A live activity
/// row and a HUD are mounted exactly like Droppy's own and appear, grow and
/// close on Droppy's own code, so the root of `makeCompactLeading()`,
/// `makeCompactTrailing()` and a ``DropletHUDRequest``'s content takes no
/// transition of its own. Add one and the entrance plays twice.
///
/// ## What these are for
///
/// Content you swap yourself while the surface is already up: a glyph that
/// changes in a wing, a status line replaced by a result inside a card, a
/// control that appears. Give each branch the same transition and let the
/// branch change insert and remove it:
///
/// ```swift
/// Image(systemName: isCleaning ? "stop.fill" : "keyboard")
///     .id(isCleaning)
///     .transition(DroppyTransition.compactContent)
/// ```
///
/// Every transition carries its own curve, so it animates the same whether or
/// not the state change is wrapped in `withAnimation`. The blur follows the
/// host's budget (half on a 60Hz panel, a third in Low Power Mode) and Reduce
/// Motion drops the blur and the fold, leaving the fade.
public enum DroppyTransition {
    /// Compact content unfolding out of the notch edge: a blur, a fade and a
    /// slight top-hinged fold, on ``DroppyAnimation/notchOpen``. It leaves on
    /// a short blur and fade.
    ///
    /// The motion the host plays on a live activity's accessories and a HUD
    /// strip. Use it for content you swap inside a wing or a strip.
    public static var compactContent: AnyTransition {
        let blur = DroppyAnimation.transitionBlurRadius(base: 12)
        let unfold: Double = prefersReducedMotion ? 0 : -12
        return .asymmetric(
            insertion: .modifier(
                active: CompactUnfoldModifier(blur: blur, opacity: 0, unfoldDegrees: unfold),
                identity: CompactUnfoldModifier(blur: 0, opacity: 1, unfoldDegrees: 0)
            )
            .animation(DroppyAnimation.notchOpen),
            removal: .modifier(
                active: CompactUnfoldModifier(blur: blur, opacity: 0, unfoldDegrees: 0),
                identity: CompactUnfoldModifier(blur: 0, opacity: 1, unfoldDegrees: 0)
            )
            .animation(.easeIn(duration: 0.10))
        )
    }

    /// Leading-wing content collapsing horizontally toward the notch and
    /// growing back out of it, with a blur, on ``DroppyAnimation/notchOpen``.
    ///
    /// Anchored at the wing's inner (trailing) edge, the way the Dynamic
    /// Island folds a side of its content into the cutout.
    public static var compactLeading: AnyTransition {
        compactSide(anchor: .trailing)
    }

    /// Trailing-wing content collapsing horizontally toward the notch and
    /// growing back out of it, anchored at the wing's inner (leading) edge.
    public static var compactTrailing: AnyTransition {
        compactSide(anchor: .leading)
    }

    /// One element appearing or leaving inside a card or a row: a blur, a
    /// fade, a horizontal scale from 0.8 and a slight fold, on
    /// ``DroppyAnimation/notchOpen``.
    ///
    /// Droppy's own buttons and floating controls use this. Use it for a
    /// control, a label or a status line you swap while a card is up.
    public static var element: AnyTransition {
        let blur = DroppyAnimation.transitionBlurRadius(base: 14)
        let unfold: Double = prefersReducedMotion ? 0 : -12
        return AnyTransition
            .modifier(
                active: ElementModifier(blur: blur, scaleX: 0.8, opacity: 0, unfoldDegrees: unfold),
                identity: ElementModifier(blur: 0, scaleX: 1, opacity: 1, unfoldDegrees: 0)
            )
            .animation(DroppyAnimation.notchOpen)
    }

    /// A whole card growing out of the notch and folding back up into it: a
    /// deep top-anchored scale from 0.4 by 0.2, a blur that clears before the
    /// card lands, a dim that follows the blur, and a slight fold. It opens on
    /// ``DroppyAnimation/notchOpen`` and closes on
    /// ``DroppyAnimation/notchClose``.
    ///
    /// This is precisely what the host plays on your card, published so the
    /// motion is not a guess. Put it on a view only when you swap one whole
    /// card layout for another inside a card that is already up; a single
    /// control inside a card takes ``element``.
    public static var expandedContent: AnyTransition {
        let blur = DroppyAnimation.transitionBlurRadius(base: 9)
        let fold: Double = prefersReducedMotion ? 0 : -6
        let hidden = ExpandedRevealModifier(progress: 0, maxBlur: blur, maxFoldDegrees: fold)
        let shown = ExpandedRevealModifier(progress: 1, maxBlur: blur, maxFoldDegrees: fold)
        return .asymmetric(
            insertion: AnyTransition
                .modifier(active: hidden, identity: shown)
                .animation(DroppyAnimation.notchOpen),
            removal: AnyTransition
                .modifier(active: hidden, identity: shown)
                .animation(DroppyAnimation.notchClose)
        )
    }

    private static var prefersReducedMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private static func compactSide(anchor: UnitPoint) -> AnyTransition {
        let blur = DroppyAnimation.transitionBlurRadius(base: 10)
        return AnyTransition
            .modifier(
                active: CompactSideModifier(blur: blur, scaleX: 0, opacity: 0, anchor: anchor),
                identity: CompactSideModifier(blur: 0, scaleX: 1, opacity: 1, anchor: anchor)
            )
            .animation(DroppyAnimation.notchOpen)
    }
}

// MARK: - Modifiers

/// Blur, fade and a top-hinged fold: the island unfold.
private struct CompactUnfoldModifier: ViewModifier {
    let blur: CGFloat
    let opacity: Double
    let unfoldDegrees: Double

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(
                .degrees(unfoldDegrees),
                axis: (x: 1, y: 0, z: 0),
                anchor: .top,
                perspective: 0.35
            )
            .blur(radius: blur)
            .opacity(opacity)
    }
}

/// Horizontal scale toward the notch-side edge, with blur and fade.
private struct CompactSideModifier: ViewModifier {
    let blur: CGFloat
    let scaleX: CGFloat
    let opacity: Double
    let anchor: UnitPoint

    func body(content: Content) -> some View {
        content
            .scaleEffect(x: scaleX, y: 1, anchor: anchor)
            .blur(radius: blur)
            .opacity(opacity)
    }
}

/// Centre-anchored horizontal scale with a top fold, blur and fade.
private struct ElementModifier: ViewModifier {
    let blur: CGFloat
    let scaleX: CGFloat
    let opacity: Double
    let unfoldDegrees: Double

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(
                .degrees(unfoldDegrees),
                axis: (x: 1, y: 0, z: 0),
                anchor: .top,
                perspective: 0.35
            )
            .scaleEffect(x: scaleX, y: 1, anchor: .center)
            .blur(radius: blur)
            .opacity(opacity)
    }
}

/// The host's expanded reveal, driven by one animatable progress (0 hidden,
/// 1 shown) so every channel stays on the same spring.
///
/// Scale follows the spring unclamped, so an overshoot stretches the content
/// with the shell. The wash channels are clamped and shaped: opacity dims
/// with the blur (`p^1.45`), the blur holds off for the first stretch of a
/// close and clears completely before the card lands, and the fold decays out
/// by mid-flight. The blur is applied every frame, even at radius 0: branching
/// the view on an animated value swaps its compositing mid-flight, and text
/// flashes for a frame when it does.
private struct ExpandedRevealModifier: ViewModifier, Animatable {
    var progress: CGFloat
    let maxBlur: CGFloat
    let maxFoldDegrees: Double

    private static let activeScaleX: CGFloat = 0.4
    private static let activeScaleY: CGFloat = 0.2
    private static let contentDimExponent: CGFloat = 1.45
    private static let blurEaseSharpness: CGFloat = 1.5
    private static let blurOnsetDelay: CGFloat = 0.12
    private static let blurPhaseEnd: CGFloat = 0.97

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        // A non-finite scale traps inside SwiftUI's scale effect, and
        // `max(.nan, 0)` is NaN, so sanitize before anything else.
        let safeProgress = progress.isFinite ? progress : 0
        let pRaw = max(safeProgress, 0)
        let p = min(pRaw, 1)
        let scaleX = Self.activeScaleX + (1 - Self.activeScaleX) * pRaw
        let scaleY = Self.activeScaleY + (1 - Self.activeScaleY) * pRaw
        let opacity = Double(pow(p, Self.contentDimExponent))
        let rawWash = max(0, 1 - (p / Self.blurPhaseEnd))
        let wash = max(0, (rawWash - Self.blurOnsetDelay) / (1 - Self.blurOnsetDelay))
        let a = Self.blurEaseSharpness
        let blur = wash <= 0 ? 0 : maxBlur * wash * (a + 1) / (wash * a + 1)
        let fold = maxFoldDegrees * pow(Double(min(1, max(0, 1 - p))), 1.6)
        return content
            .scaleEffect(x: scaleX, y: scaleY, anchor: .top)
            .blur(radius: blur * min(scaleX, scaleY))
            .rotation3DEffect(
                .degrees(fold),
                axis: (x: 1, y: 0, z: 0),
                anchor: .top,
                perspective: 0.3
            )
            .opacity(opacity)
    }
}
