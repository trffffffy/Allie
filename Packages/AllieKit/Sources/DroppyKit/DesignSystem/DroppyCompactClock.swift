//
//  DroppyCompactClock.swift
//  DroppyKit
//
//  The one clock a compact live-activity view needs, paced and paused by the
//  host the way Droppy's own compact surfaces pace theirs.
//

import SwiftUI

/// A clock for compact live-activity content that the host drives
/// (DroppyKit 1.23.0).
///
/// Available from DroppyKit 1.23.0.
///
/// Droppy's own compact rows (the meeting timer, the calendar ring, the
/// recording waveform) never run a timer of their own. Each draws from a
/// timeline that ticks only while the row is up and at rest, and holds still
/// while the host reveals it, takes it away, moves the notch for a shelf
/// spring or conceals the notch. This is that timeline, for a droplet:
///
/// ```swift
/// public func makeCompactTrailing(context: CompactLiveActivityContext) -> AnyView {
///     AnyView(
///         DroppyCompactClock { now in
///             Text(timer.remaining(at: now))
///                 .font(.system(size: DroppyLiveActivityMetrics.labelFontSize, weight: .medium))
///                 .monospacedDigit()
///         }
///     )
/// }
/// ```
///
/// Use it instead of a `Timer`, a `Timer.publish` sink, a `repeatForever`
/// animation or a `TimelineView(.animation)` in a compact view. Those keep
/// running while nobody can see the row, and the host cannot stop them; this
/// one stops on ``LiveActivityPresentationState/pausesLiveContent``, which the
/// host sets through `EnvironmentValues.dropletCompactPresentation`.
///
/// - Ticks land on whole multiples of `interval` (whole seconds by default),
///   so a clock flips its digit when the wall clock does, never up to a
///   second late.
/// - While paused, `content` keeps the date of the last tick.
/// - The shortest interval is
///   ``DroppyLiveActivityMetrics/compactClockMinimumInterval`` (30 a second),
///   and Reduce Motion holds anything faster than a second to one tick a
///   second.
/// - Outside a compact mount (a settings preview, the harness) nothing
///   pauses it, so it simply ticks.
public struct DroppyCompactClock<Content: View>: View {
    private let interval: TimeInterval
    private let content: (Date) -> Content

    @Environment(\.dropletCompactPresentation) private var presentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Creates a clock that ticks every `interval` seconds while the compact
    /// surface it is in is up and at rest.
    public init(every interval: TimeInterval = 1, @ViewBuilder content: @escaping (Date) -> Content) {
        self.interval = interval
        self.content = content
    }

    public var body: some View {
        Self.timeline(
            schedule: DroppyCompactClockSchedule(
                interval: resolvedInterval,
                isPaused: presentation.pausesLiveContent
            ),
            content: content
        )
    }

    /// The interval actually used: never shorter than the host's cap, and a
    /// second at least under Reduce Motion for anything that would tick
    /// faster than that.
    private var resolvedInterval: TimeInterval {
        let floor = DroppyLiveActivityMetrics.compactClockMinimumInterval
        let requested = interval.isFinite ? max(interval, floor) : 1
        if reduceMotion, requested < 1 { return 1 }
        return requested
    }

    /// Built outside `body`, so the timeline's content closure is not a
    /// main-actor closure handed to a nonisolated initializer.
    private nonisolated static func timeline(
        schedule: DroppyCompactClockSchedule,
        content: @escaping (Date) -> Content
    ) -> some View {
        TimelineView(schedule) { context in
            content(context.date)
        }
    }
}

/// Ticks on whole multiples of `interval`, or not at all while paused.
struct DroppyCompactClockSchedule: TimelineSchedule {
    let interval: TimeInterval
    let isPaused: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> UnfoldFirstSequence<Date> {
        let step = interval
        guard !isPaused, step > 0, step.isFinite else {
            // One entry and no next one: the timeline holds the date it was
            // paused at until the schedule changes again.
            return sequence(first: startDate) { _ in nil }
        }
        let reference = startDate.timeIntervalSinceReferenceDate
        let aligned = Date(timeIntervalSinceReferenceDate: (reference / step).rounded(.down) * step)
        return sequence(first: aligned) { $0.addingTimeInterval(step) }
    }
}
