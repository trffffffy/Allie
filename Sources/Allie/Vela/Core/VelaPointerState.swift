import DroppyKit
//
//  ThunderstormPointerState.swift
//  Droppy
//
//  Whether the launcher's rows may show hover right now, and whether ⌘ is
//  held (rows then show their ⌘1…⌘0 slots).
//
//  A row under a pointer that has not moved did not choose to be there: the
//  list scrolled, the keyboard stepped, or the panel opened beneath it. So
//  hover starts switched off and switches on only when the pointer really
//  travels, and anything that moves the list instead of the pointer switches
//  it off again. `ThunderstormPanel.sendEvent` feeds every event in.
//
//  Rows never observe this object: a list scrolling disarms hover on its
//  first event, and every row observing it redrew on that. A row's hover
//  goes through a `ThunderstormHoverTracker`, which is told only while the
//  pointer is inside its row, and ⌘ through `command`, which only the first
//  ten rows' slots read.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class ThunderstormPointerState: ObservableObject {
    static let shared = ThunderstormPointerState()

    /// Rows light up on hover only while this is true.
    @Published private(set) var hoverArmed = false {
        didSet { if hoverArmed != oldValue { refreshTrackedHover() } }
    }
    @Published private(set) var commandHeld = false

    /// ⌘ alone, for the views that draw it.
    let command = ThunderstormCommandKeyState()

    /// The rows the pointer is inside right now, at most a couple: the only
    /// ones whose hover an arming or disarming can change.
    private let trackersUnderPointer = NSHashTable<ThunderstormHoverTracker>.weakObjects()

    /// A launcher menu is up; the panel then routes keys to it.
    var menuOpen = false

    /// How far the pointer must travel from where it rested before hover
    /// switches on, so a nudge of the desk does not count as a choice.
    private let armingDistance: CGFloat = 3
    private var restingPoint: CGPoint?

    private init() {}

    func pointerDidMove(to location: CGPoint) {
        guard !hoverArmed else { return }
        guard let restingPoint else {
            restingPoint = location
            return
        }
        let dx = location.x - restingPoint.x
        let dy = location.y - restingPoint.y
        guard dx * dx + dy * dy >= armingDistance * armingDistance else { return }
        hoverArmed = true
        log("armed")
    }

    /// Switches hover off until the pointer travels again from `location`.
    /// Without `reanchors`, the previous resting point stays the reference.
    func disarmHoverHighlight(pointerAt location: CGPoint, reason: String = "", reanchors: Bool = true) {
        if reanchors || restingPoint == nil {
            restingPoint = location
        }
        guard hoverArmed else { return }
        hoverArmed = false
        log("disarmed \(reason)")
    }

    /// A scroll moves the rows under the pointer, not the pointer over the
    /// rows. A precise (trackpad) scroll that is only settling keeps hover.
    func noteScrollWheel(_ event: NSEvent, pointerAt location: CGPoint) {
        let isMomentumTail = event.momentumPhase == .ended || event.phase == .ended || event.phase == .cancelled
        guard !isMomentumTail else { return }
        guard event.scrollingDeltaY != 0 || event.scrollingDeltaX != 0 else { return }
        disarmHoverHighlight(pointerAt: location, reason: "scroll")
    }

    func commandKeyChanged(_ held: Bool) {
        guard commandHeld != held else { return }
        commandHeld = held
        command.isHeld = held
    }

    func pointerEntered(_ tracker: ThunderstormHoverTracker) {
        trackersUnderPointer.add(tracker)
    }

    func pointerLeft(_ tracker: ThunderstormHoverTracker) {
        trackersUnderPointer.remove(tracker)
    }

    /// The launcher closed. A hidden panel sends its rows no pointer-left,
    /// so a row still marked under the pointer would light up on the next
    /// open's first move: every such row lets go now.
    func releaseRowsUnderPointer() {
        for tracker in trackersUnderPointer.allObjects {
            tracker.pointerInside(false)
        }
    }

    private func refreshTrackedHover() {
        for tracker in trackersUnderPointer.allObjects {
            tracker.refresh()
        }
    }

    private func log(_ message: String) {
        guard ThunderstormDiagnostics.enabled else { return }
        ThunderstormDiagnostics.log("pointer \(message)")
    }
}

/// Whether ⌘ is held, on its own: only the views that draw it observe it.
@MainActor
final class ThunderstormCommandKeyState: ObservableObject {
    @Published fileprivate(set) var isHeld = false
}

/// One row's hover (`thunderstormArmedHover`): whether the pointer is inside
/// the row, combined with whether hover is armed, written to the row's own
/// state. The pointer state tells it about arming only while the pointer is
/// inside, so one row redraws for it, not the list.
@MainActor
final class ThunderstormHoverTracker {
    /// The row's own hover state.
    var hovered: Binding<Bool>?
    private var isInside = false

    func pointerInside(_ inside: Bool) {
        isInside = inside
        let pointer = ThunderstormPointerState.shared
        if inside {
            pointer.pointerEntered(self)
        } else {
            pointer.pointerLeft(self)
        }
        refresh()
    }

    func refresh() {
        guard let hovered else { return }
        let shouldHover = isInside && ThunderstormPointerState.shared.hoverArmed
        if hovered.wrappedValue != shouldHover { hovered.wrappedValue = shouldHover }
    }
}
