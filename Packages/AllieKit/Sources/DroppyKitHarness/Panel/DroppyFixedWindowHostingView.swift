//
//  DroppyFixedWindowHostingView.swift
//  DroppyKit
//
//  Copied from Droppy's own `DroppyFixedWindowHostingView`. Kept byte-faithful
//  by `scripts/sync_droppykit_tokens.sh`, which fails when the two drift.
//
//  It is here because the Settings window's chrome depends on it. A plain
//  `NSHostingView` set as `contentView` participates in the window's safe-area
//  and constraint plumbing, and AppKit then lays out the theme frame - the
//  view the traffic lights live in - differently. Copying the metrics without
//  copying this reproduces the numbers and not the window.
//

import AppKit
import SwiftUI
import DroppyKit

/// Hosting view for AppKit windows whose frame is owned by the window, never
/// by SwiftUI. The window may be locked-size or user-resizable - either way the
/// hosted tree only ever fills the container the window gives it.
///
/// Disables `NSHostingView`-driven window resizing and stops the hosted SwiftUI
/// tree from publishing a larger fitting size back into AppKit's display-cycle
/// constraint pass (`_postWindowNeedsUpdateConstraints`).
public final class DroppyFixedWindowHostingView<Content: View>: NSHostingView<Content> {
    private var pinnedSafeAreaInsets: NSEdgeInsets?

    public required init(rootView: Content) {
        super.init(rootView: rootView)
        applyFixedWindowHostingPolicy()
    }

    @MainActor public required dynamic init?(coder: NSCoder) {
        super.init(coder: coder)
        applyFixedWindowHostingPolicy()
    }

    /// Re-applies the policy, for callers that rebuild the hosted tree.
    public func reassertFixedWindowSizingPolicy() {
        applyFixedWindowHostingPolicy()
    }

    private func applyFixedWindowHostingPolicy() {
        sizingOptions = []
        translatesAutoresizingMaskIntoConstraints = true
        autoresizingMask = [.width, .height]
        safeAreaRegions = []
        // Let the fixed window frame define the size - do not hug hosted
        // content back into `_NSConstraintBasedLayoutHostingView` during
        // layout.
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .vertical)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    }

    public override var safeAreaInsets: NSEdgeInsets {
        if let pinnedSafeAreaInsets {
            return pinnedSafeAreaInsets
        }
        let insets = super.safeAreaInsets
        pinnedSafeAreaInsets = insets
        return insets
    }

    // MARK: - Suppress hosting-view-driven window resizing
    //
    // The window owns the frame and the hosting view is pinned to fill its
    // container via the autoresizing mask above, so SwiftUI content never
    // drives the window size.
    //
    // On macOS 26/27, `NSHostingView` still drives an internal
    // `updateAnimatedWindowSize` from the window's display-cycle layout pass
    // even with `sizingOptions = []`. That mid-commit resize re-enters
    // `setFrameSize`, which fires KVO -> `invalidateSafeAreaInsets` ->
    // `setNeedsUpdateConstraints` -> `-[NSWindow _postWindowNeedsUpdateConstraints]`.
    // AppKit aborts there because a constraint `layoutIfNeeded` is already on
    // the stack, and the uncaught exception traps.
    //
    // `updateAnimatedWindowSize` and `invalidateSafeAreaInsets` are
    // SwiftUI-internal and not overridable, but `setFrameSize(_:)` IS `open`
    // and sits directly below the resize, so the cascade is cut here.
    public override func setFrameSize(_ newSize: NSSize) {
        // Before the view is in its container (initial `frame =` setup, when
        // `superview` is nil) honour the requested size, so the window builds
        // at its intended dimensions. Dropping a redundant same-size set is
        // what actually severs the re-entry.
        let targetSize = superview?.bounds.size ?? newSize
        guard targetSize != frame.size else { return }
        super.setFrameSize(targetSize)
    }
}

// MARK: - Window assembly

public extension DroppySettingsWindowMetrics {
    /// Builds a window with Droppy's Settings chrome around `content`.
    ///
    /// This is the host's own assembly, in the host's own order, because the
    /// order is load-bearing: the traffic lights are pinned *before*
    /// `contentView` is assigned, and the hosted tree lives inside a plain
    /// container view rather than being the content view itself. Doing either
    /// the other way round gives AppKit a different theme-frame layout and the
    /// buttons come out in a fallback style.
    ///
    /// - Parameters:
    ///   - content: The SwiftUI tree to host.
    ///   - contentSize: Initial content size.
    ///   - minContentSize: Smallest the user may make it.
    ///   - title: Window title. Hidden, but used by the Window menu.
    @MainActor
    static func makeSettingsStyleWindow(
        content: some View,
        contentSize: NSSize,
        minContentSize: NSSize,
        title: String
    ) -> NSWindow {
        let hostingView = DroppyFixedWindowHostingView(rootView: AnyView(content))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        let container = NSView(
            frame: NSRect(x: 0, y: 0, width: contentSize.width, height: contentSize.height)
        )
        hostingView.frame = container.bounds
        container.addSubview(hostingView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: contentSize.width, height: contentSize.height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentMinSize = minContentSize
        window.contentMaxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )

        window.title = title
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // macOS draws a 1pt title-bar separator below the title bar on focused
        // windows. With a transparent title bar and no toolbar background that
        // separator renders as a visible gash where the line meets the rounded
        // corner curve, and only when the window is key.
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = false
        window.level = .normal
        window.collectionBehavior = [.managed, .participatesInCycle]
        window.hidesOnDeactivate = false
        window.isExcludedFromWindowsMenu = false
        window.isRestorable = true
        window.animationBehavior = .documentWindow
        // The chrome is SwiftUI-drawn and clipped to the window's own radius,
        // so AppKit must not paint anything behind it.
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false

        // Before contentView, exactly as the host does it.
        DroppySettingsWindowChromeMetrics.pinTrafficLights(in: window)

        window.contentView = container
        return window
    }
}
