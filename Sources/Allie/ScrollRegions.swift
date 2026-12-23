import AppKit
import Observation
import SwiftUI

/// Coordinate space shared by the island root and the views that report scrollable regions in
/// panel coordinates (top-left origin), matching `IslandPanelController.pointer`.
enum IslandCoordinateSpace {
    static let name = "islandPanel"
}

enum ScrollRegionKind: Equatable {
    /// A horizontally scrolling inner area (apps grid, extensions grid, folder contents, clipboard
    /// cards/pills, widget edit shelf). Vertical mouse-wheel scrolling is mapped to horizontal.
    case horizontalScroll
    /// The timer ruler (tab or widget). Scrolling over it scrubs the picker, never switches pages.
    case timerRuler
}

struct ScrollRegion: Equatable {
    let id: String
    let kind: ScrollRegionKind
    /// Panel coordinates with a top-left origin.
    var rect: CGRect
}

/// Tracks the on-screen rects of horizontal scroll areas and timer rulers so the panel controller
/// can decide, before SwiftUI/AppKit sees the event, whether a wheel/swipe belongs to inner content.
@MainActor
@Observable
final class ScrollRegionStore {
    static let shared = ScrollRegionStore()

    private(set) var regions: [String: ScrollRegion] = [:]
    private init() {}

    func update(id: String, kind: ScrollRegionKind, rect: CGRect) {
        guard rect.width > 1, rect.height > 1, rect.minX.isFinite, rect.minY.isFinite else {
            remove(id: id)
            return
        }
        let next = ScrollRegion(id: id, kind: kind, rect: rect)
        if regions[id] != next { regions[id] = next }
    }

    func remove(id: String) {
        if regions.removeValue(forKey: id) != nil {}
    }

    func removeAll() {
        if !regions.isEmpty { regions.removeAll() }
    }

    /// The region under a panel-coordinate point. Timer rulers win over generic scroll areas, then
    /// the smallest area, so nested horizontal scroll views resolve to the innermost one.
    func region(at point: CGPoint) -> ScrollRegion? {
        let hits = regions.values.filter { $0.rect.contains(point) }
        if let ruler = hits.first(where: { $0.kind == .timerRuler }) { return ruler }
        return hits.min { lhs, rhs in
            lhs.rect.width * lhs.rect.height < rhs.rect.width * rhs.rect.height
        }
    }
}

/// Mouse-wheel steps mapped onto inner horizontal scroll areas (SwiftUI grids advance one column per
/// step). Deltas accumulate so a wheel notch produces one column move.
@MainActor
@Observable
final class WheelScrollStore {
    static let shared = WheelScrollStore()
    private(set) var steps: [String: Int] = [:]
    @ObservationIgnored private var accumulators: [String: CGFloat] = [:]

    private init() {}

    func addWheel(regionID: String, deltaY: CGFloat, inverted: Bool, threshold: CGFloat = 28) {
        guard deltaY != 0 else { return }
        let signed = (deltaY > 0) != inverted ? deltaY : -deltaY
        let total = (accumulators[regionID] ?? 0) + signed
        if abs(total) >= threshold {
            let direction = total > 0 ? -1 : 1
            accumulators[regionID] = 0
            steps[regionID, default: 0] += direction
        } else {
            accumulators[regionID] = total
        }
    }

    func reset(regionID: String) {
        accumulators[regionID] = 0
    }
}

// MARK: - Active page environment

private struct IslandPageActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False for pages parked off to the side in the swipe pager, so they don't register hit regions.
    var islandPageActive: Bool {
        get { self[IslandPageActiveKey.self] }
        set { self[IslandPageActiveKey.self] = newValue }
    }
}

// MARK: - Registration modifier

extension View {
    /// Reports this view's frame (in panel coordinates) to `ScrollRegionStore` while it is on the
    /// active page. Use on horizontal `ScrollView`s and timer rulers.
    func scrollRegion(_ id: String, kind: ScrollRegionKind, enabled: Bool = true) -> some View {
        modifier(ScrollRegionModifier(id: id, kind: kind, enabled: enabled))
    }
}

private struct ScrollRegionModifier: ViewModifier {
    let id: String
    let kind: ScrollRegionKind
    let enabled: Bool
    @Environment(\.islandPageActive) private var pageActive

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { geo in
                let active = enabled && pageActive
                let frame = geo.frame(in: .named(IslandCoordinateSpace.name))
                Color.clear
                    .onAppear { update(active: active, frame: frame) }
                    .onChange(of: frame) { _, newFrame in update(active: active, frame: newFrame) }
                    .onChange(of: active) { _, newActive in
                        update(active: newActive, frame: geo.frame(in: .named(IslandCoordinateSpace.name)))
                    }
                    .onDisappear { ScrollRegionStore.shared.remove(id: id) }
            }
        }
    }

    private func update(active: Bool, frame: CGRect) {
        let snapped = CGRect(
            x: frame.origin.x.rounded(),
            y: frame.origin.y.rounded(),
            width: frame.size.width.rounded(),
            height: frame.size.height.rounded()
        )
        if active {
            ScrollRegionStore.shared.update(id: id, kind: kind, rect: snapped)
        } else {
            ScrollRegionStore.shared.remove(id: id)
        }
    }
}


// MARK: - Wheel-steppable horizontal scroller

/// A horizontal item row that consumes trackpad scrolling natively and mouse-wheel steps coming
/// from `WheelScrollStore`. Used for clipboard cards/pills and the Home edit shelf / editors so a
/// wheel over any inner horizontal area always scrolls that area (and never switches pages).
@MainActor
struct WheelStepScrollView<ID: Hashable, Content: View>: View {
    let ids: [ID]
    let regionID: String
    var spacing: CGFloat = 8
    var edgeInsets = EdgeInsets()
    var anchor: UnitPoint = .leading
    var selectedID: ID? = nil
    var trailingContentMargin: CGFloat = 0
    var fadesTrailingEdge = false
    /// Whether the row should stretch to the scroll view's proposed cross-axis size.
    /// Clipboard rows use a fixed content height; stretching them made a flexible header consume
    /// the whole page and pushed its cards below a large blank region.
    var fillsCrossAxis = true
    @ViewBuilder let content: (ID) -> Content
    @State private var anchorIndex: Int = 0

    init(ids: [ID], regionID: String, spacing: CGFloat = 8, edgeInsets: EdgeInsets = EdgeInsets(),
         anchor: UnitPoint = .leading, selectedID: ID? = nil, trailingContentMargin: CGFloat = 0,
         fadesTrailingEdge: Bool = false, fillsCrossAxis: Bool = true,
         @ViewBuilder content: @escaping (ID) -> Content) {
        self.ids = ids
        self.regionID = regionID
        self.spacing = spacing
        self.edgeInsets = edgeInsets
        self.anchor = anchor
        self.selectedID = selectedID
        self.trailingContentMargin = trailingContentMargin
        self.fadesTrailingEdge = fadesTrailingEdge
        self.fillsCrossAxis = fillsCrossAxis
        self.content = content
    }

    var body: some View {
        let step = WheelScrollStore.shared.steps[regionID] ?? 0
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: spacing) {
                    ForEach(ids, id: \.self) { id in
                        content(id)
                            .id(id)
                    }
                    if trailingContentMargin > 0 {
                        Color.clear.frame(width: trailingContentMargin).accessibilityHidden(true)
                    }
                }
                // Most shelves intentionally fill their available row height. Content-hugging
                // rows, such as Clipboard's tabs and cards, keep their intrinsic height instead.
                .frame(maxHeight: fillsCrossAxis ? .infinity : nil, alignment: .top)
                .padding(edgeInsets)
            }
            .scrollIndicators(.hidden)
            .scrollRegion(regionID, kind: .horizontalScroll)
            .overlay(alignment: .trailing) {
                if fadesTrailingEdge {
                    LinearGradient(colors: [.clear, .black.opacity(0.32)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 22)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onAppear {
                if let selectedID, ids.contains(selectedID) {
                    anchorIndex = ids.firstIndex(of: selectedID) ?? 0
                    proxy.scrollTo(selectedID, anchor: anchor)
                }
            }
            .onChange(of: selectedID) { _, next in
                guard let next, ids.contains(next) else { return }
                anchorIndex = ids.firstIndex(of: next) ?? anchorIndex
                withIslandAnimation(Motion.open) { proxy.scrollTo(next, anchor: anchor) }
            }
            .onChange(of: step) { old, new in
                let delta = new - old
                guard delta != 0, !ids.isEmpty else { return }
                let next = min(max(anchorIndex + delta, 0), ids.count - 1)
                guard next != anchorIndex else { return }
                anchorIndex = next
                let targetID = ids[next]
                withIslandAnimation(Motion.open) {
                    proxy.scrollTo(targetID, anchor: anchor)
                }
            }
        }
    }
}
