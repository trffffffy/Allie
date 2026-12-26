//
//  DroppyScrollEdgeFade.swift
//  Droppy
//
//  Soft alpha fade at the edges of in-notch scrolling surfaces so content
//  melts into the surface edge as it scrolls under it instead of
//  hard-clipping. One shared modifier so every notch scroller fades the
//  same way: same fade length, same activation rules, both axes.
//
//  How it works:
//  - macOS 15+: `onScrollGeometryChange` tracks whether there is actually
//    clipped content beyond each edge, so an edge only fades while rows
//    are truly disappearing under it (a list that fits entirely never
//    dims its first/last row). macOS 14 renders a constant subtle fade.
//  - macOS 26 and later hide the system's own scroll-edge effect on the
//    faded axis, so this alpha mask is the only fade, and it shows only
//    on an edge with content past it.
//
//  IMPORTANT (Liquid Glass constraint): `.mask` forces offscreen
//  rasterization and a backdrop-sampling `glassEffect` cannot be
//  rasterized: glass content renders EMPTY inside a masked ancestor.
//  Both edge-fade modifiers automatically flatten shared DroppyKit controls
//  before `.mask(...)` so buttons inside masked scroll rows stay visible.
//
//  The mask itself is deliberately a SINGLE gradient layer
//  (`DroppyEdgeFadeMask`), because that offscreen pass is paid once per
//  masked surface on every frame the shelf spring resizes a widget slot —
//  see the performance note on that type before reaching for a stack of
//  bands again.
//

import SwiftUI
import DroppyKit

private struct DroppyScrollEdgeFadeModifier: ViewModifier {
    let axis: Axis
    let fadeLength: CGFloat

    /// Whether content is currently clipped beyond the leading (top /
    /// left) or trailing (bottom / right) edge of the scroll axis.
    /// Only meaningful on macOS 15+, where scroll geometry is observable.
    @State private var startEdgeHasClippedContent = false
    @State private var endEdgeHasClippedContent = false

    private struct EdgeClipState: Equatable {
        var start: Bool
        var end: Bool
    }

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            let currentAxis = axis
            content
                .droppyKitGlassControlRenderingMode(.flat)
                .onScrollGeometryChange(for: EdgeClipState.self) { [currentAxis] geometry in
                    // Quantized to whole points: sub-point scroll offsets
                    // change every frame of a smooth scroll, and without this
                    // the comparisons below would flip the edge state (and
                    // rebuild the mask) on frames where nothing visible moved.
                    let offset: CGFloat
                    let overflow: CGFloat
                    switch currentAxis {
                    case .vertical:
                        offset = (geometry.contentOffset.y + geometry.contentInsets.top).rounded()
                        overflow = (geometry.contentSize.height
                            + geometry.contentInsets.top
                            + geometry.contentInsets.bottom
                            - geometry.containerSize.height).rounded()
                    case .horizontal:
                        offset = (geometry.contentOffset.x + geometry.contentInsets.leading).rounded()
                        overflow = (geometry.contentSize.width
                            + geometry.contentInsets.leading
                            + geometry.contentInsets.trailing
                            - geometry.containerSize.width).rounded()
                    }
                    let hasOverflow = overflow > 1
                    return EdgeClipState(
                        start: hasOverflow && offset > 1,
                        end: hasOverflow && (overflow - offset > 1)
                    )
                } action: { _, state in
                    // `EdgeClipState` is `Equatable`, but the two `@State`
                    // writes still fire a view update each, so only write
                    // when the edge state actually flipped.
                    if startEdgeHasClippedContent != state.start {
                        startEdgeHasClippedContent = state.start
                    }
                    if endEdgeHasClippedContent != state.end {
                        endEdgeHasClippedContent = state.end
                    }
                }
                .onChange(of: axis) { _, _ in
                    startEdgeHasClippedContent = false
                    endEdgeHasClippedContent = false
                }
                .mask(fadeMask(
                    startActive: startEdgeHasClippedContent,
                    endActive: endEdgeHasClippedContent
                ))
                .droppyHidesSystemScrollEdge(for: axis)
        } else {
            // No scroll-geometry observation before macOS 15: constant
            // subtle fade on both edges.
            content
                .droppyKitGlassControlRenderingMode(.flat)
                .mask(fadeMask(startActive: true, endActive: true))
        }
    }

    /// Alpha mask: opaque through the middle, ramping to transparent over
    /// `fadeLength` at each active edge. Inactive edges render opaque so
    /// fully visible first/last content never looks washed out.
    private func fadeMask(startActive: Bool, endActive: Bool) -> some View {
        DroppyEdgeFadeMask(
            axis: axis,
            fadeLength: fadeLength,
            startEdgeAlpha: startActive ? 0 : 1,
            endEdgeAlpha: endActive ? 0 : 1
        )
        .animation(.easeOut(duration: 0.18), value: startActive)
        .animation(.easeOut(duration: 0.18), value: endActive)
        .allowsHitTesting(false)
    }
}

extension View {
    /// Hides the system's scroll-edge effect on the faded axis, so the
    /// scroll-position-aware mask is the only fade. No-op before macOS 26.
    @ViewBuilder
    func droppyHidesSystemScrollEdge(for axis: Axis) -> some View {
        if #available(macOS 26.0, *) {
            self.scrollEdgeEffectHidden(true, for: axis == .vertical ? .vertical : .horizontal)
        } else {
            self
        }
    }
}

extension View {
    /// Fades an in-notch scrolling surface into the surface edge instead
    /// of hard-clipping it. Apply directly to the `ScrollView`. Pass
    /// `axis: .horizontal` for horizontal strips (fades leading/trailing
    /// instead of top/bottom).
    ///
    /// Do NOT use on scroll content that contains a `glassEffect` /
    /// `NSGlassEffectView` descendant — see the header comment.
    func droppyScrollEdgeFade(
        axis: Axis = .vertical,
        fadeLength: CGFloat = 14
    ) -> some View {
        modifier(DroppyScrollEdgeFadeModifier(axis: axis, fadeLength: fadeLength))
    }

    /// Constant-both-edges twin of `droppyScrollEdgeFade`, using the exact
    /// same soft alpha-gradient recipe and fade length. Meant for surfaces
    /// that scroll on their own without user-driven scroll geometry (the
    /// onboarding droplets marquee), and for scrollers whose content is
    /// clipped beyond both edges at all times by construction (the looping
    /// License card carousel), so both edges always melt into the surface
    /// instead of ever hard-clipping a card. Same mask/gradient as the
    /// scroll-edge helper, so every in-notch strip fades identically.
    ///
    /// First-frame guarantee: this modifier is stateless — no `@State`, no
    /// `onScrollGeometryChange`, no mask animation — so the fade is present
    /// on the very first rendered frame instead of popping in after the
    /// first scroll-geometry callback like the observing variant.
    func droppyConstantEdgeFade(
        axis: Axis = .horizontal,
        fadeLength: CGFloat = 32
    ) -> some View {
        modifier(DroppyConstantEdgeFadeModifier(axis: axis, fadeLength: fadeLength))
    }
}

/// Always-on both-edge fade, wearing the very same `DroppyEdgeFadeMask` as
/// `DroppyScrollEdgeFadeModifier` (never a second bespoke gradient). Used by
/// auto-scrolling marquees where there is no scroll geometry to observe.
private struct DroppyConstantEdgeFadeModifier: ViewModifier {
    let axis: Axis
    let fadeLength: CGFloat

    func body(content: Content) -> some View {
        content
            .droppyKitGlassControlRenderingMode(.flat)
            .mask(mask)
            .allowsHitTesting(true)
            .droppyHidesSystemScrollEdge(for: axis)
    }

    private var mask: some View {
        DroppyEdgeFadeMask(
            axis: axis,
            fadeLength: fadeLength,
            startEdgeAlpha: 0,
            endEdgeAlpha: 0
        )
    }
}

/// The one alpha mask both edge-fade modifiers wear: opaque through the
/// middle, ramping to `startEdgeAlpha` / `endEdgeAlpha` over `fadeLength`
/// points at each edge of `axis`.
///
/// PERFORMANCE — why this is ONE gradient and not a stack of bands.
/// The obvious spelling is a `VStack`/`HStack` of two fixed-length
/// `LinearGradient` bands around a flexible `Color.black`. That is four
/// layout nodes and three layers, and it is the shape of the mask that
/// makes the shelf open/close spring cost scale with the number of visible
/// widgets:
///
/// - The stack has to re-run its flexible-space distribution on every
///   changed proposal, i.e. on every frame the spring resizes the widget
///   slot, once per masked surface. A shelf showing the file tray plus
///   four widgets pays that five times per frame.
/// - Worse, CoreAnimation cannot apply a multi-layer mask directly: a mask
///   built from a container plus three sublayers is composited into its own
///   buffer first, and that buffer is invalidated by the same per-frame
///   resize — an extra full-surface rasterization stacked on top of the
///   offscreen pass `.mask` already forces on the content.
///
/// A single `LinearGradient` collapses both. `GeometryReader` is a
/// pass-through container (it accepts the proposal and hands it unchanged
/// to one child, so there is no flexibility probing and no space to
/// distribute), and its one child renders as a single gradient layer, which
/// CoreAnimation masks with directly. A resize then moves four stop
/// locations and one layer bounds — geometry only, with no mask subtree to
/// re-composite.
///
/// The stops are placed so the ramps stay `fadeLength` POINTS long at any
/// size (`fadeLength / span`), never a fixed fraction of the surface, so
/// the fade does not breathe while the slot animates.
private struct DroppyEdgeFadeMask: View {
    let axis: Axis
    let fadeLength: CGFloat
    /// Alpha at the very start (top / leading) edge. `0` fades out, `1`
    /// leaves the edge opaque so fully visible content is never washed out.
    let startEdgeAlpha: Double
    /// Alpha at the very end (bottom / trailing) edge.
    let endEdgeAlpha: Double

    var body: some View {
        GeometryReader { proxy in
            let ramp = Ramp(
                span: axis == .vertical ? proxy.size.height : proxy.size.width,
                fadeLength: fadeLength,
                startEdgeAlpha: startEdgeAlpha,
                endEdgeAlpha: endEdgeAlpha
            )
            LinearGradient(
                stops: [
                    Gradient.Stop(color: .black.opacity(ramp.startAlpha), location: 0),
                    Gradient.Stop(color: .black, location: ramp.inset),
                    Gradient.Stop(color: .black, location: 1 - ramp.inset),
                    Gradient.Stop(color: .black.opacity(ramp.endAlpha), location: 1)
                ],
                startPoint: axis == .vertical ? .top : .leading,
                endPoint: axis == .vertical ? .bottom : .trailing
            )
        }
    }

    /// Stop placement for one axis, in unit coordinates.
    private struct Ramp {
        /// Where the ramp reaches full opacity, as a fraction of the span.
        let inset: CGFloat
        let startAlpha: Double
        let endAlpha: Double

        init(span: CGFloat, fadeLength: CGFloat, startEdgeAlpha: Double, endEdgeAlpha: Double) {
            guard fadeLength > 0, span > 0 else {
                inset = 0
                startAlpha = startEdgeAlpha
                endAlpha = endEdgeAlpha
                return
            }
            guard span < fadeLength * 2 else {
                inset = fadeLength / span
                startAlpha = startEdgeAlpha
                endAlpha = endEdgeAlpha
                return
            }
            // Surface shorter than both ramps together — the frames right at
            // the start of a shelf open. The band stack was rigid, so its
            // 2 x fadeLength of gradient overflowed a shorter mask and sat
            // centred in it: each edge already showed the band
            // `fadeLength - span / 2` into its ramp, and the opaque middle
            // collapsed to nothing. Reproduce that exactly rather than
            // clamping to a symmetric V, which would fade those frames
            // harder than they used to fade.
            let consumed = Double(1 - (span / 2) / fadeLength)
            inset = 0.5
            startAlpha = startEdgeAlpha + (1 - startEdgeAlpha) * consumed
            endAlpha = endEdgeAlpha + (1 - endEdgeAlpha) * consumed
        }
    }
}
