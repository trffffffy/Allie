import Foundation
import Observation
import SwiftUI

/// A live activity shown in the closed notch, or as a detached minimal bubble beside it.
struct NotchLiveActivity: Identifiable, Equatable {
    let id: String
    var title: String
    var subtitle: String = ""
    var symbol: String = "bolt.fill"
    var tint: Color = .white
    /// Optional determinate progress (0...1) shown as a thin bar under the title.
    var progress: Double?
    /// Higher wins the main capsule; the rest become minimal bubbles.
    var priority: Int = 100
    var supportsMinimal: Bool = true
    var updatedAt: Date = Date()

    init(id: String, title: String, subtitle: String = "", symbol: String = "bolt.fill",
         tint: Color = .white, progress: Double? = nil, priority: Int = 100,
         supportsMinimal: Bool = true, updatedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tint = tint
        self.progress = progress
        self.priority = priority
        self.supportsMinimal = supportsMinimal
        self.updatedAt = updatedAt
    }
}

enum LiveActivityPriority {
    static let lockScreen = 1000
    static let alert = 900
    static let voiceMemo = 550
    static let converter = 500
    static let timer = 400
    static let media = 300
    static let agent = 250
    static let extensionActivity = 200
    static let background = 100
}

/// Well-known IDs for built-in ongoing activities synced into `LiveActivityCenter`.
enum BuiltInActivityID {
    static let voiceMemo = "builtin.voiceMemo"
    static let timer = "builtin.timer"
    static let music = "builtin.music"
    static let agent = "builtin.agent"
    static let ext = "builtin.extension"
}

enum LiveActivityBubbleSide: Equatable {
    case leading
    case trailing
}

/// Pure, deterministic slot resolver for the main island plus at most two sticky side bubbles:
/// highest priority in `main`, second on `right` (trailing), third on `left` (leading).
/// Existing bubbles keep their side until they end or move into `main`.
struct LiveActivitySlotLayout: Equatable {
    var main: NotchLiveActivity?
    var right: NotchLiveActivity?
    var left: NotchLiveActivity?

    static let empty = LiveActivitySlotLayout()

    static func resolve(
        activities: [NotchLiveActivity],
        focusedID: String? = nil,
        previousRightID: String? = nil,
        previousLeftID: String? = nil,
        showsBubbles: Bool = true
    ) -> LiveActivitySlotLayout {
        let sorted = activities.sorted {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.id < $1.id
        }
        guard !sorted.isEmpty else { return .empty }

        let main: NotchLiveActivity
        if let focusedID, let focused = sorted.first(where: { $0.id == focusedID }) {
            main = focused
        } else {
            main = sorted[0]
        }

        guard showsBubbles else {
            return LiveActivitySlotLayout(main: main, right: nil, left: nil)
        }

        let candidates = sorted.filter { $0.id != main.id && $0.supportsMinimal }
        var right: NotchLiveActivity?
        var left: NotchLiveActivity?

        // Sticky assignment: keep surviving bubbles on the same side so they never reshuffle.
        if let previousRightID, let keep = candidates.first(where: { $0.id == previousRightID }) {
            right = keep
        }
        if let previousLeftID, previousLeftID != right?.id,
           let keep = candidates.first(where: { $0.id == previousLeftID }) {
            left = keep
        }

        // Fill any free slot with the highest-priority remaining waiting activity (right first, then left).
        for candidate in candidates {
            if right != nil && left != nil { break }
            if candidate.id == right?.id || candidate.id == left?.id { continue }
            if right == nil {
                right = candidate
            } else if left == nil {
                left = candidate
            }
        }

        return LiveActivitySlotLayout(main: main, right: right, left: left)
    }

    var rightBubble: NotchLiveActivity? { right }
    var leftBubble: NotchLiveActivity? { left }
}

/// Registry for live activities. Allie's features (converter, etc.), extensions and demos publish
/// through it; each attached notch mirrors the same list, while focus/dismissal stays per display.
@MainActor
final class LiveActivityCenter {
    static let shared = LiveActivityCenter()

    private final class WeakModel {
        weak var value: IslandModel?
        init(_ value: IslandModel) { self.value = value }
    }

    private var models: [WeakModel] = []
    private(set) var activities: [NotchLiveActivity] = []
    private(set) var dismissedIDs: Set<String> = []
    private(set) var temporary: NotchLiveActivity?
    private var temporaryTask: Task<Void, Never>?

    func attach(_ model: IslandModel) {
        models.removeAll { $0.value == nil }
        if !models.contains(where: { $0.value === model }) {
            models.append(WeakModel(model))
        }
        sync()
    }

    func detach(_ model: IslandModel) {
        models.removeAll { $0.value == nil || $0.value === model }
    }

    /// Starts (or restarts) an activity. A dismissed activity with the same id comes back.
    func start(_ activity: NotchLiveActivity) {
        dismissedIDs.remove(activity.id)
        var activity = activity
        activity.updatedAt = Date()
        if let index = activities.firstIndex(where: { $0.id == activity.id }) {
            activities[index] = activity
        } else {
            activities.append(activity)
        }
        sync()
    }

    func update(id: String, _ change: (inout NotchLiveActivity) -> Void) {
        guard let index = activities.firstIndex(where: { $0.id == id }) else { return }
        var copy = activities[index]
        change(&copy)
        copy.updatedAt = Date()
        activities[index] = copy
        sync()
    }

    func end(id: String) {
        activities.removeAll { $0.id == id }
        dismissedIDs.remove(id)
        sync()
    }

    func dismiss(id: String) {
        dismissedIDs.insert(id)
        activities.removeAll { $0.id == id }
        sync()
    }

    /// Shows a transient activity in the main capsule for a moment (e.g. "Success"/"Failed").
    func showTemporary(_ activity: NotchLiveActivity, duration: TimeInterval = 3) {
        temporaryTask?.cancel()
        var activity = activity
        activity.updatedAt = Date()
        temporary = activity
        sync()
        temporaryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(duration, 0.4) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.clearTemporary() }
        }
    }

    func clearTemporary() {
        temporaryTask?.cancel()
        temporaryTask = nil
        guard temporary != nil else { return }
        temporary = nil
        sync()
    }

    func endAll() {
        activities.removeAll()
        temporaryTask?.cancel()
        temporaryTask = nil
        temporary = nil
        sync()
    }

    private func sync() {
        models.removeAll { $0.value == nil }
        for box in models {
            guard let model = box.value else { continue }
            model.liveActivities = activities
            model.dismissedLiveActivityIDs = dismissedIDs
            model.temporaryLiveActivity = temporary
            if let focused = model.focusedLiveActivityID, !activities.contains(where: { $0.id == focused }) {
                model.focusedLiveActivityID = nil
            }
        }
    }
}

extension IslandModel {
    /// Live activities that haven't been dismissed, highest priority first.
    var visibleLiveActivities: [NotchLiveActivity] {
        liveActivities
            .filter { !dismissedLiveActivityIDs.contains($0.id) }
            .sorted {
                if $0.priority != $1.priority { return $0.priority > $1.priority }
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.id < $1.id
            }
    }

    /// Sticky slot layout for the main capsule and at most two side bubbles (right, then left).
    var liveActivitySlots: LiveActivitySlotLayout {
        LiveActivitySlotLayout.resolve(
            activities: visibleLiveActivities,
            focusedID: focusedLiveActivityID,
            previousRightID: lastRightBubbleID,
            previousLeftID: lastLeftBubbleID,
            showsBubbles: AppSettings.shared.liveActivitySettings.showsMinimalBubbles
        )
    }

    /// What the main capsule shows: a temporary result, the focused bubble, or the top activity.
    var primaryLiveActivity: NotchLiveActivity? {
        if let temporary = temporaryLiveActivity { return temporary }
        return liveActivitySlots.main
    }

    /// Secondary activities drawn as detached minimal bubbles beside the notch (right, then left).
    var minimalLiveActivities: [NotchLiveActivity] {
        let slots = liveActivitySlots
        return [slots.right, slots.left].compactMap { $0 }
    }

    var hasLiveActivityPresentation: Bool {
        primaryLiveActivity != nil
    }

    /// Persists the sticky bubble sides after layout updates so bubbles never reshuffle needlessly.
    func commitBubbleSlots(_ slots: LiveActivitySlotLayout) {
        if lastRightBubbleID != slots.right?.id { lastRightBubbleID = slots.right?.id }
        if lastLeftBubbleID != slots.left?.id { lastLeftBubbleID = slots.left?.id }
    }

    /// Moves a side bubble's activity into the main compact island without forcing it open.
    func focusLiveActivity(_ id: String) {
        let slots = liveActivitySlots
        let previousMainID = slots.main?.id
        if lastRightBubbleID == id {
            lastRightBubbleID = previousMainID
        } else if lastLeftBubbleID == id {
            lastLeftBubbleID = previousMainID
        }
        focusedLiveActivityID = id
        bubbleDragOffset = 0
        bubbleMergeProgress = 0
    }

    func finishBubbleDrag() {
        bubbleDragOffset = 0
        bubbleMergeProgress = 0
    }
}
