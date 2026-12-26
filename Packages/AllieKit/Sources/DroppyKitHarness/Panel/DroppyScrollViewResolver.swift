//
//  DroppyScrollViewResolver.swift
//  Droppy
//
//  Hands a SwiftUI scroll surface the `NSScrollView` AppKit created for it.
//
//  Extracted from `DroppyScrollViewChrome.swift` so it can be compiled on its
//  own by `scripts/tests/ScrollViewResolverPaneIdentityOracle.swift`. That
//  oracle exists because this lookup used to return ANOTHER PANE's scroll view
//  and cache it forever, which is a defect no styling test could see.
//

import SwiftUI
import DroppyKit

enum DroppyScrollViewResolverPlacement: Equatable {
    /// Beside the target scroll view, including when nested in another page.
    case background
    /// Inside the target scroll view's document, including zero-height probes.
    case scrollContent
}

struct DroppyScrollViewResolver: NSViewRepresentable {
    var placement: DroppyScrollViewResolverPlacement = .background
    let onResolve: (NSScrollView) -> Void

    func makeNSView(context: Context) -> DroppyScrollViewResolverView {
        // Direct init(frame:) — bare init() round-trips through the @objc
        // initWithFrame: thunk whose executor check faults inside re-entrant
        // AttributeGraph updates on macOS 27. See
        // EmbeddedMediaTrackSwipeInteractionReporter.makeNSView (MediaPlayerView).
        let view = DroppyScrollViewResolverView(frame: .zero)
        view.updateResolveHandler(onResolve, placement: placement)
        return view
    }

    func updateNSView(_ nsView: DroppyScrollViewResolverView, context: Context) {
        // `updateNSView` runs on every layout of the zero-height host. The
        // view itself only re-resolves when the NSScrollView identity
        // changed, so passing the handler here is enough.
        nsView.updateResolveHandler(onResolve, placement: placement)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DroppyScrollViewResolverView, context: Context) -> CGSize? {
        DroppyPlatformViewSizing.fill(proposal)
    }
}

final class DroppyScrollViewResolverView: NSView {
    private weak var resolvedScrollView: NSScrollView?
    private var onResolve: ((NSScrollView) -> Void)?
    private var placement: DroppyScrollViewResolverPlacement = .background

    func updateResolveHandler(
        _ handler: @escaping (NSScrollView) -> Void,
        placement: DroppyScrollViewResolverPlacement = .background,
        reapplyResolvedHandler: Bool = false
    ) {
        if self.placement != placement {
            resolvedScrollView = nil
            self.placement = placement
        }
        onResolve = handler
        if reapplyResolvedHandler, let resolvedScrollView,
           let window, resolvedScrollView.window === window {
            handler(resolvedScrollView)
        } else {
            resolveIfNeeded()
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        resolvedScrollView = nil
        resolveIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        resolvedScrollView = nil
        resolveIfNeeded()
    }

    /// Resolution legitimately fails on the first attempt: a `.background(...)`
    /// resolver is attached before the ScrollView it belongs to. Layout runs
    /// once the hierarchy is complete, so retrying here is what lets the strict
    /// search below succeed without ever guessing. The old code compensated for
    /// the same timing problem by guessing, and guessed wrong.
    override func layout() {
        super.layout()
        resolveIfNeeded()
    }

    private func resolveIfNeeded() {
        if let resolved = resolvedScrollView, resolved.window != nil { return }
        guard let scrollView = resolvedCandidateScrollView() else { return }
        guard resolvedScrollView !== scrollView else { return }
        resolvedScrollView = scrollView
        DispatchQueue.main.async { [weak self, weak scrollView] in
            guard let self, let scrollView else { return }
            guard self.resolvedScrollView === scrollView,
                  let window = self.window, scrollView.window === window else { return }
            self.onResolve?(scrollView)
        }
    }

    /// Placement determines ownership. Inside scroll content, the enclosing
    /// scroll view owns the resolver. In a background, only a unique viewport
    /// match can identify the sibling scroll view.
    private func resolvedCandidateScrollView() -> NSScrollView? {
        if placement == .scrollContent {
            return enclosingScrollView
        }

        // A background beside a nested widget still has an enclosing scroll
        // view: the OUTER page. Binding a preview widget's permanent transition
        // lock to that page restores every scroll immediately, freezing Shelf
        // settings. Never use an ancestor for a background placement.
        //
        // SwiftUI gives the background its host's bounds. Match that viewport
        // in window coordinates, including transforms used by scaled previews.
        // Wait for layout when no unique match exists.
        guard let window, let root = window.contentView else { return nil }
        let mine = convert(bounds, to: nil)
        guard mine.width > 1, mine.height > 1 else { return nil }

        var matches: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scrollView = view as? NSScrollView,
               !isDescendant(of: scrollView),
               isSameViewport(scrollView.convert(scrollView.bounds, to: nil), mine) {
                matches.append(scrollView)
                // A second match already means "no unique viewport", which is
                // the same answer as three, so there is nothing left to find.
                if matches.count > 1 { return }
            }
            // SwiftUI wrappers can have zero bounds or overflowing children.
            // Only compare actual scroll view bounds; pruning by a wrapper's
            // rectangle can hide the target or a second, ambiguous match.
            for subview in view.subviews {
                walk(subview)
                if matches.count > 1 { return }
            }
        }
        walk(root)
        return matches.count == 1 ? matches[0] : nil
    }

    /// Same viewport in window coordinates, within the point of slack the
    /// original comparison allowed.
    private func isSameViewport(_ theirs: NSRect, _ mine: NSRect) -> Bool {
        abs(theirs.minX - mine.minX) < 1
            && abs(theirs.minY - mine.minY) < 1
            && abs(theirs.width - mine.width) < 1
            && abs(theirs.height - mine.height) < 1
    }

}
