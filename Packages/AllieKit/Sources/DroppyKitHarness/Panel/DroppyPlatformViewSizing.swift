//
//  DroppyPlatformViewSizing.swift
//  Droppy
//
//  Keeps SwiftUI's measurement of an `NSViewRepresentable` out of AppKit's
//  Auto Layout engine.
//
//  When a representable does not implement `sizeThatFits`, SwiftUI measures
//  it through `AppKitPlatformViewHost.intrinsicLayoutTraits()`, which calls
//  `NSView.fittingSize`, which spins up a temporary constraint engine for the
//  whole AppKit subtree (`systemLayoutSizeFittingSize:`). That engine asserts
//  in `_nsis_frameInEngine` and aborts the process when any length in the
//  pass is non-finite, and a notch panel mid display-reconfiguration is
//  exactly where lengths go non-finite (15.0.0-beta.7, external display in
//  notch mode: SIGABRT with `AppKitPlatformViewHost.fittingSize.getter` on
//  the main thread). Same assertion family as the Meeting call HUD abort
//  fixed on 2026-08-31 and the quick-action drag abort fixed on 2026-07-17,
//  reached through a different door.
//
//  Implementing `sizeThatFits` answers SwiftUI directly, so `fittingSize` is
//  never consulted and the temporary engine is never built. The helpers below
//  reproduce what SwiftUI's default measurement would have returned for the
//  two shapes of view we host, minus the non-finite values.
//

import AppKit
import SwiftUI
import DroppyKit

enum DroppyPlatformViewSizing {
    /// A view that fills whatever geometry its SwiftUI parent hands it
    /// (overlays, catchers, resolvers, glass surfaces). A missing or infinite
    /// proposal falls back to `ideal`, the size the view was created at.
    static func fill(_ proposal: ProposedViewSize, ideal: CGSize = .zero) -> CGSize {
        CGSize(
            width: finite(proposal.width) ?? finite(ideal.width) ?? 0,
            height: finite(proposal.height) ?? finite(ideal.height) ?? 0
        )
    }

    /// A view with a real `intrinsicContentSize`. Mirrors SwiftUI's default
    /// treatment of AppKit priorities, per axis: where the view hugs its
    /// content at `.defaultHigh` or above (every NSControl's vertical axis,
    /// so a slider, a text field or a button keeps its control height) the
    /// answer is the intrinsic size and the proposal is ignored; where it
    /// hugs loosely it grows into a larger finite proposal. It never shrinks
    /// below the intrinsic size, and reports the intrinsic size as its ideal.
    ///
    /// The first version grew on every axis. In a settings VStack the
    /// proposal is the rest of the card, so the Screenshot delay slider took
    /// hundreds of points with its thumb floating mid-void (2026-09-02
    /// quick_run, the first live run after the sizeThatFits sweep).
    static func intrinsic(_ proposal: ProposedViewSize, of view: NSView) -> CGSize {
        let intrinsicSize = view.intrinsicContentSize
        return CGSize(
            width: axis(
                proposal.width,
                intrinsic: intrinsicSize.width,
                hugs: view.contentHuggingPriority(for: .horizontal) >= .defaultHigh
            ),
            height: axis(
                proposal.height,
                intrinsic: intrinsicSize.height,
                hugs: view.contentHuggingPriority(for: .vertical) >= .defaultHigh
            )
        )
    }

    private static func axis(_ proposed: CGFloat?, intrinsic: CGFloat, hugs: Bool) -> CGFloat {
        let intrinsic = intrinsic == NSView.noIntrinsicMetric ? nil : finite(intrinsic)
        guard let proposed = finite(proposed) else { return intrinsic ?? 0 }
        guard let intrinsic else { return proposed }
        return hugs ? intrinsic : max(proposed, intrinsic)
    }

    private static func finite(_ value: CGFloat?) -> CGFloat? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }
}
