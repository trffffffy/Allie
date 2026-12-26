import DroppyKit
//
//  ThunderstormSnapGuides.swift
//  Droppy
//
//  The two guide lines a dragged launcher snaps to: one down the middle of
//  the screen, one across it at the launcher's default height. Each shows
//  only while the bar sits on it, and arriving on it ticks the trackpad.
//  Plain lines in the accent colour, in windows of their own that never take
//  a click, just under the launcher.
//

import AppKit

@MainActor
final class ThunderstormSnapGuides {
    private var vertical: NSPanel?
    private var horizontal: NSPanel?
    private var lastSnap: (centre: Bool, height: Bool) = (false, false)

    /// Shows the guides `snap` sits on, on the screen with `visibleFrame`,
    /// just under `launcher`. A guide newly reached ticks once.
    func update(for snap: ThunderstormPlacement.Snap, in visibleFrame: NSRect, below launcher: NSWindow) {
        let reachedCentre = snap.centredHorizontally && !lastSnap.centre
        let reachedHeight = snap.atDefaultHeight && !lastSnap.height
        if reachedCentre || reachedHeight {
            HapticFeedback.sliderTick()
        }
        lastSnap = (snap.centredHorizontally, snap.atDefaultHeight)

        if snap.centredHorizontally {
            let frame = NSRect(x: snap.anchor.midX.rounded() - 0.5, y: visibleFrame.minY, width: 1, height: visibleFrame.height)
            show(&vertical, frame: frame, below: launcher)
        } else {
            vertical?.orderOut(nil)
        }
        if snap.atDefaultHeight {
            let frame = NSRect(x: visibleFrame.minX, y: snap.anchor.top.rounded() - 0.5, width: visibleFrame.width, height: 1)
            show(&horizontal, frame: frame, below: launcher)
        } else {
            horizontal?.orderOut(nil)
        }
    }

    /// The drag ended.
    func hide() {
        vertical?.orderOut(nil)
        horizontal?.orderOut(nil)
        lastSnap = (false, false)
    }

    private func show(_ panel: inout NSPanel?, frame: NSRect, below launcher: NSWindow) {
        let line = panel ?? Self.makeLine()
        panel = line
        line.setFrame(frame, display: false)
        line.level = launcher.level
        if !line.isVisible {
            line.order(.below, relativeTo: launcher.windowNumber)
        }
    }

    private static func makeLine() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.85)
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace, .transient, .ignoresCycle]
        panel.animationBehavior = .none
        return panel
    }
}
