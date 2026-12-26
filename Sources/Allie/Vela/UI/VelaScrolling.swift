import DroppyKit
//
//  ThunderstormScrolling.swift
//  Droppy
//
//  How the launcher's lists scroll. The header and the footer float over a
//  list that runs underneath them (the scroll view's content insets), so:
//
//  - A new list rests at its top, with the first row just under the header.
//  - A keyboard step scrolls only as far as it takes to bring the highlighted
//    row fully between the bars. A pointer selection never scrolls.
//  - Rows fade out as they pass under a bar instead of being cut off.
//  - The scroll bar is a slim overlay that shows while the list moves or the
//    pointer is over it, and hides otherwise.
//
//  All of it works on the NSScrollView behind the SwiftUI ScrollView, where
//  the content insets, the clip view and the scroller are real objects, so
//  none of it depends on how SwiftUI reports geometry under a safe area.
//

import AppKit
import Combine
import SwiftUI

// MARK: - Requests

/// What the list should do next.
enum ThunderstormScrollGoal: Equatable {
    case resetToTop
    case revealSelection
}

/// Where the launcher's scroll requests go: the launcher asks, and the list
/// on screen carries it out (`thunderstormKeepsSelectionInView`). A reference
/// the view holds, so asking re-renders nothing. Requests used to be fresh
/// UUID-stamped values among the list's equatable inputs, so every
/// keystroke's reset made the list, and its ForEach diff, run again although
/// no row had changed.
@MainActor
final class ThunderstormScrollChannel {
    /// The last request, which a list that appears later carries out.
    private(set) var lastGoal: ThunderstormScrollGoal = .resetToTop
    /// The list on screen.
    fileprivate weak var listDriver: ThunderstormScrollDriver?

    func request(_ goal: ThunderstormScrollGoal) {
        lastGoal = goal
        listDriver?.carryOut(goal)
    }

    fileprivate func attach(_ driver: ThunderstormScrollDriver) {
        listDriver = driver
    }

    fileprivate func detach(_ driver: ThunderstormScrollDriver) {
        if listDriver === driver { listDriver = nil }
    }
}

// MARK: - Driver

/// Moves one list's scroll view. The ScrollView-side modifier owns it; the
/// probes inside the content hand it the scroll view and the selected row.
@MainActor
final class ThunderstormScrollDriver {
    weak var scrollView: NSScrollView? {
        didSet { if oldValue !== scrollView, pendingReset { resetToTop() } }
    }
    weak var selectedRowView: NSView?
    /// The list's highlight as of its last update, for a reveal.
    fileprivate var selectedID: String?
    /// Whether the highlight is on the first row (a reveal goes to the very
    /// top then, so the first section's header shows too).
    fileprivate var isFirstRow = false
    /// SwiftUI's own scroll-to, for a highlight the lazy list has not built.
    fileprivate var proxy: ScrollViewProxy?

    /// A reset asked for before the scroll view was known.
    private var pendingReset = false

    /// Breathing room kept between a revealed row and the bar it came from.
    private let revealMargin: CGFloat = ThunderstormStyle.Gap.tight

    /// Carries out `goal` after this update's layout, so the rows stand
    /// where they will be.
    fileprivate func carryOut(_ goal: ThunderstormScrollGoal) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch goal {
            case .resetToTop:
                self.resetToTop()
            case .revealSelection:
                guard let selectedID = self.selectedID else { return }
                if self.isFirstRow {
                    self.resetToTop()
                } else if !self.revealSelection() {
                    self.proxy?.scrollTo(selectedID)
                    DispatchQueue.main.async { [weak self] in self?.revealSelection() }
                }
            }
        }
    }

    func resetToTop() {
        guard let scrollView else {
            pendingReset = true
            return
        }
        pendingReset = false
        scroll(scrollView, toY: topmostY(in: scrollView), reason: "resetToTop")
        // Content insets can still settle on the first layout pass after a
        // list mounts; state the top again once they have.
        DispatchQueue.main.async { [weak self, weak scrollView] in
            guard let self, let scrollView else { return }
            self.scroll(scrollView, toY: self.topmostY(in: scrollView), reason: "resetToTop.settle")
        }
    }

    /// Brings the selected row between the bars. Returns false when the row
    /// is not on screen yet (a lazy list has not built it), so the caller can
    /// fall back to SwiftUI's own scroll-to.
    @discardableResult
    func revealSelection() -> Bool {
        guard let scrollView,
              let documentView = scrollView.documentView,
              let row = selectedRowView,
              row.window === scrollView.window,
              row.isDescendant(of: documentView) else { return false }

        let clip = scrollView.contentView
        let rowRect = row.convert(row.bounds, to: clip)
        let insets = scrollView.contentInsets
        let visible = clip.bounds
        let flipped = clip.isFlipped

        // The band between the bars, in the clip view's own coordinates.
        let bandTop = flipped ? visible.minY + insets.top : visible.maxY - insets.top
        let bandBottom = flipped ? visible.maxY - insets.bottom : visible.minY + insets.bottom
        let rowTop = flipped ? rowRect.minY : rowRect.maxY
        let rowBottom = flipped ? rowRect.maxY : rowRect.minY

        var delta: CGFloat = 0
        if flipped {
            if rowTop < bandTop { delta = rowTop - bandTop - revealMargin }
            else if rowBottom > bandBottom { delta = rowBottom - bandBottom + revealMargin }
        } else {
            if rowTop > bandTop { delta = rowTop - bandTop + revealMargin }
            else if rowBottom < bandBottom { delta = rowBottom - bandBottom - revealMargin }
        }
        guard delta != 0 else { return true }
        scroll(scrollView, toY: visible.origin.y + delta, reason: "revealSelection")
        return true
    }

    private func topmostY(in scrollView: NSScrollView) -> CGFloat {
        let clip = scrollView.contentView
        let far: CGFloat = clip.isFlipped ? -1_000_000 : 1_000_000
        var proposal = clip.bounds
        proposal.origin.y = far
        return clip.constrainBoundsRect(proposal).origin.y
    }

    private func scroll(_ scrollView: NSScrollView, toY y: CGFloat, reason: StaticString) {
        let clip = scrollView.contentView
        var proposal = clip.bounds
        proposal.origin.y = y
        let target = clip.constrainBoundsRect(proposal).origin
        guard abs(target.y - clip.bounds.origin.y) > 0.5 else { return }
        #if DEBUG
        ThunderstormScrollDiagnostics.shared.noteDriverScroll(
            scrollView,
            reason: "\(reason)",
            from: clip.bounds.origin.y,
            to: target.y
        )
        #endif
        clip.scroll(to: target)
        scrollView.reflectScrolledClipView(clip)
    }
}

// MARK: - Environment

private struct ThunderstormScrollDriverKey: EnvironmentKey {
    static let defaultValue: ThunderstormScrollDriver? = nil
}

private struct ThunderstormSlimScrollerKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ThunderstormDissolvesEdgesKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    fileprivate var thunderstormScrollDriver: ThunderstormScrollDriver? {
        get { self[ThunderstormScrollDriverKey.self] }
        set { self[ThunderstormScrollDriverKey.self] = newValue }
    }

    fileprivate var thunderstormSlimScroller: Bool {
        get { self[ThunderstormSlimScrollerKey.self] }
        set { self[ThunderstormSlimScrollerKey.self] = newValue }
    }

    fileprivate var thunderstormDissolvesEdges: Bool {
        get { self[ThunderstormDissolvesEdgesKey.self] }
        set { self[ThunderstormDissolvesEdgesKey.self] = newValue }
    }
}

// MARK: - Public modifiers

extension View {
    /// On a ScrollView: carries out what `channel` is asked (see
    /// `ThunderstormScrollChannel`). `isFirstRow` sends a reveal of the first
    /// row back to the very top, so the section header above it shows too.
    func thunderstormKeepsSelectionInView(
        _ channel: ThunderstormScrollChannel,
        selectedID: String?,
        isFirstRow: Bool,
        proxy: ScrollViewProxy
    ) -> some View {
        modifier(ThunderstormKeepsSelectionInView(
            channel: channel,
            selectedID: selectedID,
            isFirstRow: isFirstRow,
            proxy: proxy
        ))
    }

    /// On a row: marks it as the selected one while `isSelected` holds.
    func thunderstormMeasuresSelection(_ isSelected: Bool) -> some View {
        background(ThunderstormSelectedRowProbe(isSelected: isSelected))
    }

    /// On a ScrollView: the slim overlay scroll bar instead of the system's.
    func thunderstormSlimScrollbar() -> some View {
        environment(\.thunderstormSlimScroller, true)
    }

    /// On a ScrollView: rows fade out under the floating header and footer.
    func thunderstormEdgeDissolve() -> some View {
        environment(\.thunderstormDissolvesEdges, true)
    }

    /// On a ScrollView's content: reaches the scroll view behind it, applying
    /// the scroll bar and edge settings above and handing it to the driver.
    /// Without `thunderstormSlimScrollbar()` the scroll bar is hidden.
    func thunderstormSuppressesSystemScrollers() -> some View {
        background(ThunderstormScrollViewProbe())
    }

    /// Hover that only counts once the pointer has really moved (see
    /// `ThunderstormPointerState`). `hovered` is the row's own state, so a
    /// sweep of the pointer repaints just the rows it crosses.
    func thunderstormArmedHover(_ hovered: Binding<Bool>) -> some View {
        modifier(ThunderstormArmedHover(hovered: hovered))
    }
}

// MARK: - Selection keeping

private struct ThunderstormKeepsSelectionInView: ViewModifier {
    let channel: ThunderstormScrollChannel
    let selectedID: String?
    let isFirstRow: Bool
    let proxy: ScrollViewProxy

    @State private var driver = ThunderstormScrollDriver()

    func body(content: Content) -> some View {
        // Plain reference writes: the driver reads them when a request
        // arrives, and nothing re-renders for them.
        driver.selectedID = selectedID
        driver.isFirstRow = isFirstRow
        driver.proxy = proxy
        return content
            .environment(\.thunderstormScrollDriver, driver)
            .onAppear {
                channel.attach(driver)
                driver.carryOut(channel.lastGoal)
            }
            .onDisappear { channel.detach(driver) }
    }
}

private struct ThunderstormSelectedRowProbe: NSViewRepresentable {
    let isSelected: Bool

    func makeNSView(context: Context) -> NSView {
        let view = ThunderstormPassthroughView()
        view.setFrameSize(.zero)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let driver = context.environment.thunderstormScrollDriver else { return }
        if isSelected {
            driver.selectedRowView = view
        } else if driver.selectedRowView === view {
            driver.selectedRowView = nil
        }
    }

    /// The row's own size: `revealSelection` scrolls to this view's bounds.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        DroppyPlatformViewSizing.fill(proposal)
    }
}

// MARK: - Reaching the scroll view

private struct ThunderstormScrollViewProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> ThunderstormScrollViewProbeView {
        ThunderstormScrollViewProbeView()
    }

    func updateNSView(_ view: ThunderstormScrollViewProbeView, context: Context) {
        view.configuration = .init(
            slimScroller: context.environment.thunderstormSlimScroller,
            dissolvesEdges: context.environment.thunderstormDissolvesEdges
        )
        view.driver = context.environment.thunderstormScrollDriver
        view.applyToScrollView()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ThunderstormScrollViewProbeView, context: Context) -> CGSize? {
        DroppyPlatformViewSizing.fill(proposal)
    }
}

/// Never takes a click: every probe sits behind real content.
private class ThunderstormPassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class ThunderstormScrollViewProbeView: ThunderstormPassthroughView {
    struct Configuration: Equatable {
        var slimScroller = false
        var dissolvesEdges = false
    }

    var configuration = Configuration()
    weak var driver: ThunderstormScrollDriver?

    private weak var configuredScrollView: NSScrollView?
    private var observers: [NSObjectProtocol] = []
    private let edgeMask = CAGradientLayer()

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            // Leaving the window: stop listening, so nothing outlives the list.
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
            configuredScrollView = nil
            return
        }
        applyToScrollView()
    }

    func applyToScrollView() {
        guard window != nil, let scrollView = enclosingScrollView else { return }
        if configuredScrollView !== scrollView {
            configuredScrollView = scrollView
            observe(scrollView)
        }
        configureScrollers(of: scrollView)
        configureEdgeMask(of: scrollView)
        driver?.scrollView = scrollView
    }

    private func observe(_ scrollView: NSScrollView) {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        let clip = scrollView.contentView
        clip.postsFrameChangedNotifications = true
        let refresh: @Sendable (Notification) -> Void = { [weak self] _ in
            withMainThreadIsolation { self?.applyToScrollView() }
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: clip, queue: .main, using: refresh
        ))
        // Scrolling moves the clip view's bounds, and with them the layer
        // space the edge mask lives in. A mask left where it was set covers
        // the rows that were visible then: scrolled down, the rows further
        // on fall outside it and vanish (still clickable), and the fade
        // leaves the header strip, so rows show through the search bar.
        clip.postsBoundsChangedNotifications = true
        let follow: @Sendable (Notification) -> Void = { [weak self] _ in
            withMainThreadIsolation { self?.keepEdgeMaskOnVisibleRect() }
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clip, queue: .main, using: follow
        ))
        // AppKit puts the system scroller style back when the user changes
        // "Show scroll bars" in System Settings.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main, using: refresh
        ))
        #if DEBUG
        // The launcher's own lists: every live scroll, logged ([ts-scroll]).
        if scrollView.window === ThunderstormWindowController.shared.window {
            observers += ThunderstormScrollDiagnostics.shared.observeLiveScroll(of: scrollView)
        }
        #endif
    }

    private func configureScrollers(of scrollView: NSScrollView) {
        scrollView.hasHorizontalScroller = false
        if configuration.slimScroller {
            if !(scrollView.verticalScroller is ThunderstormSlimScroller) {
                scrollView.verticalScroller = ThunderstormSlimScroller()
            }
            if scrollView.scrollerStyle != .overlay { scrollView.scrollerStyle = .overlay }
            if !scrollView.hasVerticalScroller { scrollView.hasVerticalScroller = true }
            scrollView.autohidesScrollers = true
        } else if scrollView.hasVerticalScroller {
            scrollView.hasVerticalScroller = false
        }
    }

    /// Moves the edge mask with the scroll, so it always spans the rect on
    /// screen. Only the frame: the stops depend on the insets and the height,
    /// which a scroll leaves alone.
    private func keepEdgeMaskOnVisibleRect() {
        guard let clip = configuredScrollView?.contentView,
              clip.layer?.mask === edgeMask,
              edgeMask.frame != clip.bounds else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edgeMask.frame = clip.bounds
        CATransaction.commit()
    }

    /// Fades the clip view out across the strips its content insets reserve
    /// for the header and the footer.
    private func configureEdgeMask(of scrollView: NSScrollView) {
        let clip = scrollView.contentView
        guard configuration.dissolvesEdges else {
            if clip.layer?.mask === edgeMask { clip.layer?.mask = nil }
            return
        }
        let height = clip.bounds.height
        let insets = scrollView.contentInsets
        guard height > 0, insets.top > 0 || insets.bottom > 0 else {
            if clip.layer?.mask === edgeMask { clip.layer?.mask = nil }
            return
        }
        clip.wantsLayer = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edgeMask.frame = clip.bounds
        edgeMask.colors = [
            NSColor.clear.cgColor, NSColor.black.cgColor,
            NSColor.black.cgColor, NSColor.clear.cgColor,
        ]
        // Gradient space runs bottom (0) to top (1) in a layer that is not
        // flipped, top to bottom in one that is.
        let topStart = insets.top * 0.35 / height
        let topEnd = insets.top / height
        let bottomEnd = insets.bottom * 0.35 / height
        let bottomStart = insets.bottom / height
        let flipped = clip.layer?.isGeometryFlipped == true || clip.isFlipped
        if flipped {
            edgeMask.startPoint = CGPoint(x: 0.5, y: 0)
            edgeMask.endPoint = CGPoint(x: 0.5, y: 1)
        } else {
            edgeMask.startPoint = CGPoint(x: 0.5, y: 1)
            edgeMask.endPoint = CGPoint(x: 0.5, y: 0)
        }
        edgeMask.locations = [
            NSNumber(value: Double(topStart)),
            NSNumber(value: Double(topEnd)),
            NSNumber(value: Double(1 - bottomStart)),
            NSNumber(value: Double(1 - bottomEnd)),
        ]
        if clip.layer?.mask !== edgeMask { clip.layer?.mask = edgeMask }
        CATransaction.commit()
    }
}

// MARK: - Slim scroller

/// A thin rounded thumb with no track, shown while the list scrolls or the
/// pointer rests on it, then faded away.
final class ThunderstormSlimScroller: NSScroller {
    private static let restingWidth: CGFloat = 5
    private static let hoverWidth: CGFloat = 8
    private static let edgeGap: CGFloat = 3
    private static let lingerAfterScroll: TimeInterval = 0.9

    private var isPointerInside = false
    private var isDraggingKnob = false
    private var hideTask: DispatchWorkItem?
    private var trackingArea: NSTrackingArea?

    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat {
        hoverWidth + edgeGap * 2
    }

    override var doubleValue: Double {
        didSet { if doubleValue != oldValue { reveal() } }
    }

    override var knobProportion: CGFloat {
        didSet { if knobProportion != oldValue { needsDisplay = true } }
    }

    override func draw(_ dirtyRect: NSRect) {
        drawKnob()
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func drawKnob() {
        guard knobProportion > 0, knobProportion < 1 else { return }
        let slot = rect(for: .knob)
        guard slot.height > 0 else { return }
        let width = isPointerInside || isDraggingKnob ? Self.hoverWidth : Self.restingWidth
        let thumb = NSRect(
            x: bounds.maxX - Self.edgeGap - width,
            y: slot.minY + Self.edgeGap,
            width: width,
            height: max(slot.height - Self.edgeGap * 2, width)
        )
        let alpha: CGFloat = isPointerInside || isDraggingKnob ? 0.5 : 0.35
        NSColor.labelColor.withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: thumb, xRadius: width / 2, yRadius: width / 2).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        reveal()
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        needsDisplay = true
        scheduleHide()
    }

    override func trackKnob(with event: NSEvent) {
        isDraggingKnob = true
        reveal()
        super.trackKnob(with: event)
        isDraggingKnob = false
        needsDisplay = true
        scheduleHide()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        wantsLayer = true
        alphaValue = 0
    }

    private func reveal() {
        if alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.08
                animator().alphaValue = 1
            }
        }
        needsDisplay = true
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard !isPointerInside, !isDraggingKnob else { return }
        let task = DispatchWorkItem { [weak self] in
            withMainThreadIsolation { self?.fadeOut() }
        }
        hideTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lingerAfterScroll, execute: task)
    }

    private func fadeOut() {
        guard !isPointerInside, !isDraggingKnob else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            animator().alphaValue = 0
        }
    }
}

// MARK: - Armed hover

/// Observes nothing: the row's tracker hears about arming only while the
/// pointer is inside the row (`ThunderstormHoverTracker`), so a scroll that
/// disarms hover redraws at most the row under the pointer.
private struct ThunderstormArmedHover: ViewModifier {
    @Binding var hovered: Bool
    @State private var tracker = ThunderstormHoverTracker()

    func body(content: Content) -> some View {
        // A plain reference write: the tracker writes through the row's own
        // binding, which stays the same storage from pass to pass.
        tracker.hovered = $hovered
        return content
            .onHover { inside in tracker.pointerInside(inside) }
            .onDisappear { tracker.pointerInside(false) }
    }
}

// MARK: - Diagnostics

#if DEBUG
/// What the launcher's list did while someone scrolled it, for
/// thunderstorm-diagnostics.log. Every line starts with "[ts-scroll]" (or
/// "[ts-open]" for how long an open took to put rows on screen), so one grep
/// answers whether a gesture reached the list, whether the list could move,
/// and what moved it back.
///
/// For each live scroll (AppKit's will-start, did, and did-end notifications
/// of the list's own NSScrollView, the did one at most ten times a second):
/// the clip's y, the y `constrainBoundsRect` clamps it to, the top and the
/// bottom of the scroll range, the document and clip heights, the content
/// insets, how many rows the model holds, whether the surface has arrived,
/// and the time since the open. Every scroll the launcher makes itself
/// (`ThunderstormScrollDriver`) is logged with its reason, flagged when it
/// lands inside a live scroll. The first two seconds after an open also log
/// any main-thread turn longer than 50 ms.
@MainActor
final class ThunderstormScrollDiagnostics {
    static let shared = ThunderstormScrollDiagnostics()

    /// When the launcher last opened (`show()`), in `CACurrentMediaTime`.
    private var openedAt: CFTimeInterval?
    /// The launcher's list scroll views now in a live scroll.
    private var liveScrolling: Set<ObjectIdentifier> = []
    private var lastDidLiveScrollLog: CFTimeInterval = 0
    /// The launcher's list as last seen, for the open measurement.
    private weak var launcherScrollView: NSScrollView?
    private var stallObserver: CFRunLoopObserver?
    private var stallObserverExpiry: DispatchWorkItem?
    private var firstFrameProbe: ThunderstormFirstFrameProbe?
    /// Time from `show()` to the first frame with the panel visible and its
    /// rows laid out, for the last opens; summarised every 20.
    private var firstFrameSamples: [Double] = []

    private static let liveScrollLogInterval: CFTimeInterval = 0.1
    private static let stallThresholdMilliseconds: Double = 50
    private static let stallWatchSeconds: TimeInterval = 2
    private static let firstFrameSummaryCount = 20

    private init() {}

    func log(_ message: String) {
        ThunderstormDiagnostics.log("[ts-scroll] " + message)
    }

    /// Milliseconds since the launcher opened, or "-" before the first open.
    var sinceOpen: String {
        guard let openedAt else { return "-" }
        return "\(Int(((CACurrentMediaTime() - openedAt) * 1000).rounded()))ms"
    }

    /// The model's side: how many rows it holds and whether the surface has
    /// arrived.
    func modelState() -> String {
        guard let model = ThunderstormWindowController.shared.rootSearchModel else { return "rows=- arrived=-" }
        return "rows=\(model.results.count) idle=\(model.isShowingIdleListing) arrived=\(model.isSurfaceShown)"
    }

    /// The list's geometry: where it is, where `constrainBoundsRect` puts
    /// it, and the range it can move in.
    func geometry(of scrollView: NSScrollView) -> String {
        let clip = scrollView.contentView
        let bounds = clip.bounds
        let insets = scrollView.contentInsets
        var top = bounds
        top.origin.y = clip.isFlipped ? -1_000_000 : 1_000_000
        var bottom = bounds
        bottom.origin.y = clip.isFlipped ? 1_000_000 : -1_000_000
        let topY = clip.constrainBoundsRect(top).origin.y
        let bottomY = clip.constrainBoundsRect(bottom).origin.y
        let clampedY = clip.constrainBoundsRect(bounds).origin.y
        let documentHeight = scrollView.documentView?.frame.height ?? -1
        return "y=\(Self.format(bounds.origin.y)) clamp=\(Self.format(clampedY)) "
            + "range=\(Self.format(topY))...\(Self.format(bottomY)) "
            + "doc=\(Self.format(documentHeight)) clip=\(Self.format(bounds.height)) "
            + "insets=\(Self.format(insets.top)),\(Self.format(insets.bottom))"
    }

    private static func format(_ value: CGFloat) -> String {
        String(format: "%.1f", Double(value))
    }

    // MARK: Live scrolls

    /// Watches one of the launcher's list scroll views. The tokens belong
    /// to the caller, which removes them when the list leaves the window.
    func observeLiveScroll(of scrollView: NSScrollView) -> [NSObjectProtocol] {
        launcherScrollView = scrollView
        let center = NotificationCenter.default
        let names: [(Notification.Name, String)] = [
            (NSScrollView.willStartLiveScrollNotification, "willStartLiveScroll"),
            (NSScrollView.didLiveScrollNotification, "didLiveScroll"),
            (NSScrollView.didEndLiveScrollNotification, "didEndLiveScroll"),
        ]
        return names.map { name, label in
            center.addObserver(forName: name, object: scrollView, queue: .main) { [weak scrollView] _ in
                withMainThreadIsolation {
                    guard let scrollView else { return }
                    ThunderstormScrollDiagnostics.shared.liveScrollEvent(label, scrollView: scrollView)
                }
            }
        }
    }

    private func liveScrollEvent(_ label: String, scrollView: NSScrollView) {
        let id = ObjectIdentifier(scrollView)
        switch label {
        case "willStartLiveScroll":
            liveScrolling.insert(id)
        case "didEndLiveScroll":
            liveScrolling.remove(id)
        default:
            let now = CACurrentMediaTime()
            guard now - lastDidLiveScrollLog >= Self.liveScrollLogInterval else { return }
            lastDidLiveScrollLog = now
        }
        launcherScrollView = scrollView
        log("\(label) \(geometry(of: scrollView)) \(modelState()) since=\(sinceOpen)")
    }

    func isLiveScrolling(_ scrollView: NSScrollView) -> Bool {
        liveScrolling.contains(ObjectIdentifier(scrollView))
    }

    /// A scroll the launcher made itself.
    func noteDriverScroll(_ scrollView: NSScrollView, reason: String, from: CGFloat, to: CGFloat) {
        guard scrollView.window === ThunderstormWindowController.shared.window else { return }
        let live = isLiveScrolling(scrollView)
        log(
            "driver \(reason) y=\(Self.format(from))->\(Self.format(to))"
                + (live ? " INSIDE LIVE SCROLL" : "")
                + " \(modelState()) since=\(sinceOpen)"
        )
    }

    // MARK: Opens

    /// The launcher is opening: the clock starts, main-thread stalls are
    /// watched for two seconds, and the first visible frame with rows is
    /// timed.
    func noteOpen(window: NSWindow) {
        let startedAt = CACurrentMediaTime()
        openedAt = startedAt
        watchForStalls(since: startedAt)
        firstFrameProbe?.cancel()
        let probe = ThunderstormFirstFrameProbe(window: window, startedAt: startedAt) { [weak self] elapsed in
            self?.recordFirstFrame(elapsed)
        }
        firstFrameProbe = probe
        probe.start()
    }

    /// True once the list the model's rows go in has been laid out (or
    /// there are no rows to lay out).
    func rowsAreLaidOut() -> Bool {
        guard let model = ThunderstormWindowController.shared.rootSearchModel,
              !model.results.isEmpty else { return true }
        guard let scrollView = launcherScrollView,
              scrollView.window === ThunderstormWindowController.shared.window else { return false }
        return (scrollView.documentView?.frame.height ?? 0) > 0
    }

    private func recordFirstFrame(_ elapsed: CFTimeInterval) {
        firstFrameProbe = nil
        let milliseconds = elapsed * 1000
        ThunderstormDiagnostics.log("[ts-open] first visible frame with rows after \(Int(milliseconds.rounded()))ms")
        firstFrameSamples.append(milliseconds)
        guard firstFrameSamples.count >= Self.firstFrameSummaryCount else { return }
        let sorted = firstFrameSamples.sorted()
        let median = sorted[sorted.count / 2]
        let maximum = sorted.last ?? median
        ThunderstormDiagnostics.log(
            "[ts-open] last \(sorted.count) opens: median \(Int(median.rounded()))ms max \(Int(maximum.rounded()))ms"
        )
        firstFrameSamples.removeAll(keepingCapacity: true)
    }

    /// Logs every main-thread run-loop turn over 50 ms for the next two
    /// seconds.
    private func watchForStalls(since startedAt: CFTimeInterval) {
        stopWatchingForStalls()
        guard let observer = Self.makeStallObserver(
            since: startedAt,
            thresholdMilliseconds: Self.stallThresholdMilliseconds
        ) else { return }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        stallObserver = observer
        let expiry = DispatchWorkItem { [weak self] in
            withMainThreadIsolation { self?.stopWatchingForStalls() }
        }
        stallObserverExpiry = expiry
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stallWatchSeconds, execute: expiry)
    }

    /// The observer's block is formed here, outside the main actor, so it
    /// carries no executor check into the run loop's raw callout. It only
    /// reads the clock and appends to the log.
    nonisolated private static func makeStallObserver(
        since startedAt: CFTimeInterval,
        thresholdMilliseconds threshold: Double
    ) -> CFRunLoopObserver? {
        let clock = ThunderstormStallClock()
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let handler: (CFRunLoopObserver?, CFRunLoopActivity) -> Void = { _, activity in
            let now = CACurrentMediaTime()
            if activity == .afterWaiting {
                clock.turnStartedAt = now
                return
            }
            let busy = (now - clock.turnStartedAt) * 1000
            clock.turnStartedAt = now
            guard busy > threshold else { return }
            let since = Int(((now - startedAt) * 1000).rounded())
            ThunderstormDiagnostics.log("[ts-scroll] main-thread stall \(Int(busy.rounded()))ms at since=\(since)ms")
        }
        return CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activities, true, 0, handler)
    }

    private func stopWatchingForStalls() {
        stallObserverExpiry?.cancel()
        stallObserverExpiry = nil
        guard let stallObserver else { return }
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), stallObserver, .commonModes)
        CFRunLoopObserverInvalidate(stallObserver)
        self.stallObserver = nil
    }
}

/// The start of the main run loop's current turn, for the stall watch. Only
/// ever touched on the main thread, by the run-loop observer.
private final class ThunderstormStallClock {
    var turnStartedAt = CACurrentMediaTime()
}

/// Times one open: from `show()` to the first display frame where the panel
/// is no longer transparent and the list's rows are laid out.
@MainActor
private final class ThunderstormFirstFrameProbe: NSObject {
    private weak var window: NSWindow?
    private let startedAt: CFTimeInterval
    private let onFirstFrame: @MainActor (CFTimeInterval) -> Void
    private var link: CADisplayLink?

    /// An open that never shows a frame (closed at once) stops timing here.
    private static let timeout: CFTimeInterval = 1.5

    init(window: NSWindow, startedAt: CFTimeInterval, onFirstFrame: @escaping @MainActor (CFTimeInterval) -> Void) {
        self.window = window
        self.startedAt = startedAt
        self.onFirstFrame = onFirstFrame
    }

    func start() {
        guard let view = window?.contentView else { return }
        let link = view.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func cancel() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        let elapsed = CACurrentMediaTime() - startedAt
        guard let window, window.isVisible, elapsed < Self.timeout else {
            cancel()
            return
        }
        guard window.alphaValue > 0, ThunderstormScrollDiagnostics.shared.rowsAreLaidOut() else { return }
        cancel()
        onFirstFrame(elapsed)
    }
}
#endif
