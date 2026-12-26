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
    static let converter = 500
    static let timer = 400
    static let media = 300
    static let extensionActivity = 200
    static let background = 100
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
                return $0.updatedAt > $1.updatedAt
            }
    }

    /// What the main capsule shows: a temporary result, the focused bubble, or the top activity.
    var primaryLiveActivity: NotchLiveActivity? {
        if let temporary = temporaryLiveActivity { return temporary }
        let visible = visibleLiveActivities
        if let focused = focusedLiveActivityID,
           let match = visible.first(where: { $0.id == focused }) {
            return match
        }
        return visible.first
    }

    /// Secondary activities drawn as detached minimal bubbles trailing the notch.
    var minimalLiveActivities: [NotchLiveActivity] {
        guard AppSettings.shared.liveActivitySettings.showsMinimalBubbles else { return [] }
        let visible = visibleLiveActivities
        guard let primary = primaryLiveActivity else { return visible }
        return visible.filter { $0.id != primary.id && $0.supportsMinimal }
    }

    var hasLiveActivityPresentation: Bool {
        primaryLiveActivity != nil
    }

    /// Selects an activity into the main capsule (a bubble tapping/merging) and cleans up the
    /// drag/bridge state.
    func focusLiveActivity(_ id: String) {
        focusedLiveActivityID = id
        bubbleDragOffset = 0
        bubbleMergeProgress = 0
        onRequestExpand?(id)
    }

    func finishBubbleDrag() {
        bubbleDragOffset = 0
        bubbleMergeProgress = 0
    }
}
