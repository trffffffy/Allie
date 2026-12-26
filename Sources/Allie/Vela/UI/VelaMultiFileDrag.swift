import DroppyKit
//
//  ThunderstormMultiFileDrag.swift
//  Droppy
//
//  Dragging several selected clipboard entries at once. SwiftUI's `onDrag`
//  hands over one item provider, so the multi-selection drag is an AppKit
//  dragging session laid over the selected rows. Each entry leaves as a copy,
//  as its own item: text as text and a file, a picture as a file, a file as
//  itself (`ClipboardSelectionPayload`, the same writers Droppy's clipboard
//  drags out with). The files are written only when a drag actually starts.
//
//  The overlay sits above the row, so a press that never becomes a drag is
//  handed back as a click (`onClick`), with its click count and modifiers.
//

import AppKit
import SwiftUI

/// One entry ready to leave: what it writes, and the picture under the
/// pointer while it travels.
struct ThunderstormDragWriter {
    let writer: NSPasteboardWriting
    let icon: NSImage
}

final class MultiFileDragView: NSView, NSDraggingSource {
    var writersProvider: () -> [ThunderstormDragWriter] = { [] }
    var onClick: (_ clickCount: Int, _ modifiers: NSEvent.ModifierFlags) -> Void = { _, _ in }

    /// Travel before a press becomes a drag, the same slop AppKit uses.
    private let dragThreshold: CGFloat = 3
    private var pressEvent: NSEvent?
    private var isDragging = false

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        // Always a copy: the history keeps its entries.
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDragging = false
        DragMonitor.shared.forceSetDragging(false, location: screenPoint)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressEvent = event
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isDragging, let pressEvent else { return }
        let start = pressEvent.locationInWindow
        let now = event.locationInWindow
        guard hypot(now.x - start.x, now.y - start.y) >= dragThreshold else { return }

        let writers = writersProvider()
        guard !writers.isEmpty else { return }
        isDragging = true

        let origin = convert(start, from: nil)
        let items = writers.enumerated().map { offset, entry -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: entry.writer)
            let side: CGFloat = 32
            // Fan the icons a little so the count reads at a glance.
            let shift = CGFloat(min(offset, 4)) * 4
            item.setDraggingFrame(
                NSRect(x: origin.x - side / 2 + shift, y: origin.y - side / 2 - shift, width: side, height: side),
                contents: entry.icon
            )
            return item
        }
        DragMonitor.shared.forceSetDragging(true, location: NSEvent.mouseLocation)
        let session = beginDraggingSession(with: items, event: pressEvent, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .pile
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressEvent = nil }
        // A press that never became a drag is a click on the row beneath.
        guard !isDragging, let pressEvent else { return }
        onClick(pressEvent.clickCount, pressEvent.modifierFlags)
    }
}

struct MultiFileDragOverlay: NSViewRepresentable {
    let writersProvider: () -> [ThunderstormDragWriter]
    let onClick: (_ clickCount: Int, _ modifiers: NSEvent.ModifierFlags) -> Void

    func makeNSView(context: Context) -> MultiFileDragView {
        let view = MultiFileDragView(frame: .zero)
        view.writersProvider = writersProvider
        view.onClick = onClick
        return view
    }

    func updateNSView(_ nsView: MultiFileDragView, context: Context) {
        nsView.writersProvider = writersProvider
        nsView.onClick = onClick
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MultiFileDragView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}
