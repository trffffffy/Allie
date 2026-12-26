//
//  DroppyScrollViewChrome.swift
//  Droppy
//
//  Shared scroll-bar hiding used by Settings, Clipboard, and other
//  SwiftUI scroll surfaces. Matches the Settings panel recipe exactly.
//

import SwiftUI
import DroppyKit

/// A scroller that takes no width and draws nothing, whatever the system's
/// "Show scroll bars" setting asks for (Jordy, 2026-10-13: no scroll
/// indicators anywhere). The scroll views Droppy styles get this one in the
/// stock scroller's place, so none can show however AppKit fades its own in.
private final class DroppyHiddenScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override class func scrollerWidth(
        for controlSize: NSControl.ControlSize,
        scrollerStyle: NSScroller.Style
    ) -> CGFloat {
        0
    }

    override func draw(_ dirtyRect: NSRect) {}
    override func drawKnob() {}
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override var alphaValue: CGFloat {
        get { 0 }
        set { super.alphaValue = 0 }
    }

    override var isHidden: Bool {
        get { true }
        set { super.isHidden = true }
    }
}

@MainActor
enum DroppyScrollViewStyler {
    /// Scroll views that should not allocate a vertical scroller at all.
    static func applyStrict(to scrollView: NSScrollView) {
        if scrollView.borderType != .noBorder { scrollView.borderType = .noBorder }
        if scrollView.drawsBackground != false { scrollView.drawsBackground = false }
        if scrollView.scrollerStyle != .overlay { scrollView.scrollerStyle = .overlay }
        if scrollView.autohidesScrollers != true { scrollView.autohidesScrollers = true }
        if scrollView.hasVerticalScroller != false { scrollView.hasVerticalScroller = false }
        if scrollView.hasHorizontalScroller != false { scrollView.hasHorizontalScroller = false }
        if scrollView.verticalScrollElasticity != .none { scrollView.verticalScrollElasticity = .none }
        if scrollView.horizontalScrollElasticity != .none { scrollView.horizontalScrollElasticity = .none }
        hideScrollerViews(in: scrollView)
    }

    /// Primary recipe for SwiftUI `ScrollView` content, same as Settings.
    static func applyContent(to scrollView: NSScrollView) {
        if scrollView.borderType != .noBorder { scrollView.borderType = .noBorder }
        if scrollView.drawsBackground != false { scrollView.drawsBackground = false }
        if scrollView.scrollerStyle != .overlay { scrollView.scrollerStyle = .overlay }
        if scrollView.autohidesScrollers != true { scrollView.autohidesScrollers = true }
        if scrollView.hasVerticalScroller != true { scrollView.hasVerticalScroller = true }
        if scrollView.hasHorizontalScroller != false { scrollView.hasHorizontalScroller = false }
        if scrollView.horizontalScrollElasticity != .none { scrollView.horizontalScrollElasticity = .none }
        hideScrollerViews(in: scrollView)
    }

    /// Sidebar-style lists that still host a scroller but keep it invisible.
    static func applySidebar(to scrollView: NSScrollView) {
        if scrollView.borderType != .noBorder { scrollView.borderType = .noBorder }
        if scrollView.drawsBackground != false { scrollView.drawsBackground = false }
        if scrollView.scrollerStyle != .overlay { scrollView.scrollerStyle = .overlay }
        if scrollView.autohidesScrollers != true { scrollView.autohidesScrollers = true }
        if scrollView.hasVerticalScroller != true { scrollView.hasVerticalScroller = true }
        if scrollView.hasHorizontalScroller != false { scrollView.hasHorizontalScroller = false }
        if scrollView.horizontalScrollElasticity != .none { scrollView.horizontalScrollElasticity = .none }
        hideScrollerViews(in: scrollView)
    }

    static func applyToAllScrollViews(in root: NSView) {
        if let scrollView = root as? NSScrollView {
            if scrollView.hasHorizontalScroller && !scrollView.hasVerticalScroller {
                hideScrollerViews(in: scrollView)
            } else {
                applyContent(to: scrollView)
            }
        }
        for subview in root.subviews {
            applyToAllScrollViews(in: subview)
        }
    }

    static func hideScrollerViews(in scrollView: NSScrollView) {
        if scrollView.hasVerticalScroller, !(scrollView.verticalScroller is DroppyHiddenScroller) {
            scrollView.verticalScroller = makeHiddenScroller()
        }
        if scrollView.hasHorizontalScroller, !(scrollView.horizontalScroller is DroppyHiddenScroller) {
            scrollView.horizontalScroller = makeHiddenScroller()
        }
        if scrollView.scrollerStyle != .overlay { scrollView.scrollerStyle = .overlay }
        if scrollView.autohidesScrollers != true { scrollView.autohidesScrollers = true }
        if let verticalScroller = scrollView.verticalScroller {
            if verticalScroller.alphaValue != 0 { verticalScroller.alphaValue = 0 }
            if verticalScroller.isEnabled != false { verticalScroller.isEnabled = false }
            if verticalScroller.isHidden != true { verticalScroller.isHidden = true }
        }
        if let horizontalScroller = scrollView.horizontalScroller {
            if horizontalScroller.alphaValue != 0 { horizontalScroller.alphaValue = 0 }
            if horizontalScroller.isEnabled != false { horizontalScroller.isEnabled = false }
            if horizontalScroller.isHidden != true { horizontalScroller.isHidden = true }
        }
    }

    private static func makeHiddenScroller() -> NSScroller {
        // `init(frame:)`, never a bare `init()`: this runs inside SwiftUI
        // updates, where the @objc `initWithFrame:` thunk's executor check
        // faults on macOS 27 (`DroppyScrollViewResolver.makeNSView`).
        let scroller = DroppyHiddenScroller(frame: .zero)
        scroller.scrollerStyle = .overlay
        scroller.isEnabled = false
        return scroller
    }
}

/// Styles the `NSScrollView` of the SwiftUI `Form` or `List` it is the
/// `.background` of, including when that scroll view extends under a unified
/// toolbar or a sidebar's safe area.
///
/// Inside scroll content it styles the enclosing scroll view. As a
/// background it sits beside its scroll view, never inside it, so it styles
/// the outermost scroll views whose frame contains its own: the one it is
/// the background of, which can be taller (it runs under the toolbar) but
/// never smaller. A smaller one beside it (a pinned stage's strip, an
/// editor's canvas) is someone else's and is left alone.
struct DroppyEnclosingScrollViewStyler: NSViewRepresentable {
    var apply: @MainActor (NSScrollView) -> Void = { DroppyScrollViewStyler.applyContent(to: $0) }

    func makeNSView(context: Context) -> DroppyEnclosingScrollViewStylerView {
        let view = DroppyEnclosingScrollViewStylerView(frame: .zero)
        view.styler = apply
        return view
    }

    func updateNSView(_ nsView: DroppyEnclosingScrollViewStylerView, context: Context) {
        nsView.styler = apply
        nsView.applyIfNeeded()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DroppyEnclosingScrollViewStylerView, context: Context) -> CGSize? {
        DroppyPlatformViewSizing.fill(proposal)
    }
}

final class DroppyEnclosingScrollViewStylerView: NSView {
    var styler: (@MainActor (NSScrollView) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyIfNeeded()
    }

    /// Also the retry: a background is attached before the scroll view it
    /// belongs to, and layout runs once the hierarchy is complete.
    override func layout() {
        super.layout()
        applyIfNeeded()
    }

    @MainActor
    func applyIfNeeded() {
        guard let window, let styler else { return }
        if let scrollView = enclosingScrollView {
            styler(scrollView)
            return
        }
        guard let root = window.contentView else { return }
        let mine = convert(bounds, to: nil).insetBy(dx: 1, dy: 1)
        guard mine.width > 0, mine.height > 0 else { return }
        styleContainingScrollViews(in: root, around: mine, using: styler)
    }

    @MainActor
    private func styleContainingScrollViews(
        in view: NSView,
        around rect: NSRect,
        using styler: @MainActor (NSScrollView) -> Void
    ) {
        if let scrollView = view as? NSScrollView {
            if scrollView.convert(scrollView.bounds, to: nil).contains(rect) {
                styler(scrollView)
            }
            return
        }
        for subview in view.subviews where subview !== self {
            styleContainingScrollViews(in: subview, around: rect, using: styler)
        }
    }
}

extension View {
    /// Hides scroll indicators using the same modifiers + AppKit pass Settings uses.
    func droppyHideScrollIndicators(
        // @MainActor on the parameter: a default argument is evaluated in a
        // nonisolated context, and the styler it names is main-actor bound.
        // The only edit this copied file needs.
        apply styler: @escaping @MainActor (NSScrollView) -> Void = { DroppyScrollViewStyler.applyContent(to: $0) }
    ) -> some View {
        scrollContentBackground(.hidden)
            .scrollIndicators(.never)
            .background(
                DroppyScrollViewResolver { scrollView in
                    styler(scrollView)
                }
            )
    }

    func settingsForceHideScrollIndicators() -> some View {
        droppyHideScrollIndicators(apply: DroppyScrollViewStyler.applyStrict(to:))
    }
}

// Settings-local names kept as aliases so existing call sites stay readable.
typealias SettingsScrollViewResolver = DroppyScrollViewResolver

@MainActor
enum SettingsSidebarScrollViewStyler {
    static func apply(to scrollView: NSScrollView) {
        DroppyScrollViewStyler.applySidebar(to: scrollView)
    }
}

@MainActor
enum SettingsContentScrollViewStyler {
    static func apply(to scrollView: NSScrollView) {
        DroppyScrollViewStyler.applyContent(to: scrollView)
    }
}
