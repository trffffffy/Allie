import DroppyKit
//
//  ThunderstormWindowLayouts.swift
//  Droppy
//
//  Window layouts: where a set of windows goes, per display, put back with
//  one command.
//
//  "Save Window Layout" captures the windows on screen (or starts empty)
//  and opens the editor (`ThunderstormWindowLayoutEditorScreen`). Each
//  window keeps its app, its title, a region on a 3x3 grid of its display
//  with fine offsets in points, and optionally a file, folder, link or
//  quicklink to open when it is missing. One window can be brought to the
//  front. Displays are kept by their UUID, so a layout keeps its windows for
//  a display that is not connected right now.
//
//  Running a layout moves the open windows to the nearest matching slot
//  (the window's title first, then the closest of the app's windows), then
//  starts or opens what is missing and places each window as it appears,
//  waiting up to ten seconds for each, all at once and never holding the
//  main thread. Last, the chosen window comes to the front, unless the user
//  has gone to another app meanwhile. Each layout is an entry
//  (`layout:<id>`): alias, hotkey, favourite, deeplink.
//

import AppKit
import Combine
import Foundation

// MARK: - Model

struct ThunderstormWindowLayout: Codable, Identifiable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String
    var displays: [Display]
    /// The window brought to the front once the layout is in place.
    var frontSlotID: UUID?

    struct Display: Codable, Identifiable, Hashable, Sendable {
        /// The display's UUID (`ThunderstormDisplays.identifier`).
        var id: String
        var name: String
        /// Its usable area's proportions, for the editor's preview while it
        /// is not connected.
        var aspectRatio: Double
        var slots: [Slot]
    }

    struct Slot: Codable, Identifiable, Hashable, Sendable {
        var id: UUID = UUID()
        var bundleID: String
        var appName: String
        var appPath: String?
        /// The window's title, matched first; nil for any window of the app.
        var windowTitle: String?
        var cell: GridCell
        var offsets: Offsets = Offsets()
        /// Opened when the window is missing: a file or folder path, a
        /// link, or `quicklink:<id>`.
        var opens: String?
    }

    /// A region of a 3x3 grid.
    struct GridCell: Codable, Hashable, Sendable {
        let column: Int
        let row: Int
        let columnSpan: Int
        let rowSpan: Int

        init(column: Int, row: Int, columnSpan: Int, rowSpan: Int) {
            let boundedColumn = min(max(column, 0), 2)
            let boundedRow = min(max(row, 0), 2)
            self.column = boundedColumn
            self.row = boundedRow
            self.columnSpan = min(max(columnSpan, 1), 3 - boundedColumn)
            self.rowSpan = min(max(rowSpan, 1), 3 - boundedRow)
        }

        private enum CodingKeys: String, CodingKey {
            case column, row, columnSpan, rowSpan
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                column: try values.decode(Int.self, forKey: .column),
                row: try values.decode(Int.self, forKey: .row),
                columnSpan: try values.decode(Int.self, forKey: .columnSpan),
                rowSpan: try values.decode(Int.self, forKey: .rowSpan)
            )
        }

        static let full = GridCell(column: 0, row: 0, columnSpan: 3, rowSpan: 3)

        var unitRect: ThunderstormUnitRect {
            ThunderstormUnitRect(
                x: Double(column) / 3,
                y: Double(row) / 3,
                width: Double(columnSpan) / 3,
                height: Double(rowSpan) / 3
            )
        }

        func contains(column: Int, row: Int) -> Bool {
            column >= self.column && column < self.column + columnSpan
                && row >= self.row && row < self.row + rowSpan
        }

        /// The cells from one corner cell to another.
        static func spanning(from start: (column: Int, row: Int), to end: (column: Int, row: Int)) -> GridCell {
            let minColumn = min(start.column, end.column)
            let minRow = min(start.row, end.row)
            return GridCell(
                column: minColumn,
                row: minRow,
                columnSpan: abs(start.column - end.column) + 1,
                rowSpan: abs(start.row - end.row) + 1
            )
        }

        /// The cells nearest a region.
        static func nearest(to unit: ThunderstormUnitRect) -> GridCell {
            func edges(_ start: Double, _ length: Double) -> (Int, Int) {
                let first = min(max(Int((start * 3).rounded()), 0), 2)
                let last = min(max(Int(((start + length) * 3).rounded()), first + 1), 3)
                return (first, last - first)
            }
            let horizontal = edges(unit.x, unit.width)
            let vertical = edges(unit.y, unit.height)
            return GridCell(column: horizontal.0, row: vertical.0, columnSpan: horizontal.1, rowSpan: vertical.1)
        }
    }

    /// Fine adjustments of each edge, in points: positive moves the edge
    /// right or down.
    struct Offsets: Codable, Hashable, Sendable {
        var left: Double = 0
        var top: Double = 0
        var right: Double = 0
        var bottom: Double = 0
    }

    var commandID: String { ThunderstormWindowLayoutStore.commandID(for: id) }

    var windowCount: Int {
        displays.reduce(0) { $0 + $1.slots.count }
    }

    func slot(id: UUID) -> Slot? {
        for display in displays {
            if let slot = display.slots.first(where: { $0.id == id }) { return slot }
        }
        return nil
    }
}

extension ThunderstormWindowLayout.Slot {
    /// Where this slot puts its window in `area`.
    func frame(in area: CGRect, gap: CGFloat) -> CGRect {
        ThunderstormWindowLayout.frame(cell: cell, offsets: offsets, in: area, gap: gap)
    }
}

extension ThunderstormWindowLayout {
    static func frame(cell: GridCell, offsets: Offsets, in area: CGRect, gap: CGFloat) -> CGRect {
        let grid = ThunderstormWindowGeometry.applyingGap(cell.unitRect.rect(in: area), in: area, gap: gap)
        let minX = grid.minX + CGFloat(offsets.left)
        let minY = grid.minY + CGFloat(offsets.top)
        let maxX = grid.maxX + CGFloat(offsets.right)
        let maxY = grid.maxY + CGFloat(offsets.bottom)
        return CGRect(x: minX, y: minY, width: max(maxX - minX, 120), height: max(maxY - minY, 80)).integral
    }
}

// MARK: - Store

@MainActor
final class ThunderstormWindowLayoutStore: ObservableObject {
    static let shared = ThunderstormWindowLayoutStore()

    @Published private(set) var layouts: [ThunderstormWindowLayout]
    private let file = ThunderstormJSONFile<[ThunderstormWindowLayout]>(name: "window-layouts.json")

    private init() {
        layouts = file.load() ?? []
    }

    nonisolated static func commandID(for id: UUID) -> String {
        "layout:" + id.uuidString
    }

    func layout(id: UUID) -> ThunderstormWindowLayout? {
        layouts.first { $0.id == id }
    }

    func layout(forCommandID commandID: String) -> ThunderstormWindowLayout? {
        guard commandID.hasPrefix("layout:"),
              let id = UUID(uuidString: String(commandID.dropFirst("layout:".count))) else { return nil }
        return layout(id: id)
    }

    func save(_ layout: ThunderstormWindowLayout) {
        if let index = layouts.firstIndex(where: { $0.id == layout.id }) {
            layouts[index] = layout
        } else {
            layouts.append(layout)
        }
        persist()
    }

    func delete(_ id: UUID) {
        layouts.removeAll { $0.id == id }
        // Its alias, hotkey and favourite go with it.
        ThunderstormEntryStore.shared.forget(ThunderstormEntryID.command(Self.commandID(for: id)))
        persist()
    }

    /// A copy under new ids, so nothing kept for the original (its hotkey,
    /// alias, favourite) comes along.
    @discardableResult
    func duplicate(_ id: UUID) -> ThunderstormWindowLayout? {
        guard let original = layout(id: id) else { return nil }
        var copy = original
        copy.id = UUID()
        copy.name = String(localized: "\(original.name) copy")
        var frontSlotID: UUID?
        copy.displays = original.displays.map { display in
            var display = display
            display.slots = display.slots.map { slot in
                var slot = slot
                let newID = UUID()
                if original.frontSlotID == slot.id { frontSlotID = newID }
                slot.id = newID
                return slot
            }
            return display
        }
        copy.frontSlotID = frontSlotID
        layouts.append(copy)
        persist()
        return copy
    }

    /// A name no layout has yet.
    func nextName() -> String {
        var number = layouts.count + 1
        var name = String(localized: "Window Layout \(number)")
        while layouts.contains(where: { $0.name == name }) {
            number += 1
            name = String(localized: "Window Layout \(number)")
        }
        return name
    }

    private func persist() {
        file.save(layouts)
        ThunderstormLibrary.notifyChanged()
    }
}

// MARK: - Commands

@MainActor
final class ThunderstormWindowLayoutProvider: ThunderstormPanelCommandProviding {
    static let shared = ThunderstormWindowLayoutProvider()
    static let saveCommandID = "layout:save"

    let commandPrefix = "layout"
    private var store: ThunderstormWindowLayoutStore { .shared }

    private init() {}

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        var descriptors = [ThunderstormCommandDescriptor(
            id: Self.saveCommandID,
            title: String(localized: "Save Window Layout"),
            subtitle: String(localized: "Window layouts"),
            detail: String(localized: "Keep where your windows are, to put them back with one command"),
            symbolName: "rectangle.3.group",
            keywords: ["window layout", "layout", "save layout", "arrange windows", "window"],
            rankingBias: 14
        )]
        for layout in store.layouts {
            descriptors.append(ThunderstormCommandDescriptor(
                id: layout.commandID,
                title: layout.name,
                subtitle: String(localized: "Window layout"),
                detail: String(localized: "\(layout.windowCount) windows"),
                symbolName: "rectangle.3.group.fill",
                keywords: ["window layout", "layout", "arrange"],
                rankingBias: 18
            ))
        }
        return descriptors
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        if commandID == Self.saveCommandID {
            return { ThunderstormWindowLayoutEditing.captureAndEdit() }
        }
        guard let layout = store.layout(forCommandID: commandID) else { return nil }
        let id = layout.id
        return { ThunderstormWindowLayoutRunner.run(id) }
    }

    /// "Save Window Layout" opens its editor with the launcher up.
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        guard commandID == Self.saveCommandID else { return nil }
        return { ThunderstormWindowLayoutEditing.captureAndEdit() }
    }

    /// ⌘K on a layout's row.
    static func rowActions(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        guard let commandID = result.commandID,
              let layout = ThunderstormWindowLayoutStore.shared.layout(forCommandID: commandID) else { return [] }
        let id = layout.id
        return [
            ThunderstormMenuItem(
                id: "windowLayout.edit",
                title: String(localized: "Edit Layout…"),
                symbolName: "pencil",
                startsSection: true,
                chord: ThunderstormKeyChord("e", [.command])
            ) {
                ThunderstormWindowLayoutEditing.edit(id)
            },
            ThunderstormMenuItem(
                id: "windowLayout.duplicate",
                title: String(localized: "Duplicate Layout"),
                symbolName: "plus.square.on.square",
                chord: ThunderstormKeyChord("d", [.command])
            ) {
                ThunderstormWindowLayoutStore.shared.duplicate(id)
                ThunderstormStatus.success(String(localized: "Layout duplicated"))
            },
        ]
    }

    static func deleteActions(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        guard let commandID = result.commandID,
              let layout = ThunderstormWindowLayoutStore.shared.layout(forCommandID: commandID) else { return [] }
        let id = layout.id
        let name = layout.name
        return [ThunderstormMenuItem(
            id: "windowLayout.delete",
            title: String(localized: "Delete Layout…"),
            symbolName: "trash",
            startsSection: true,
            chord: ThunderstormKeyChord("x", [.control]),
            isDestructive: true
        ) {
            ThunderstormConfirmation.ask(ThunderstormConfirmationQuestion(
                title: String(localized: "Delete “\(name)”?"),
                message: String(localized: "Your windows stay where they are."),
                actionTitle: String(localized: "Delete"),
                isDestructive: true,
                symbolName: "trash"
            )) {
                ThunderstormWindowLayoutStore.shared.delete(id)
                ThunderstormStatus.success(String(localized: "Layout deleted"))
            }
        }]
    }
}

// MARK: - Capturing

@MainActor
enum ThunderstormWindowLayoutCapture {
    /// The windows on screen now, as a new layout: each on the grid cells
    /// nearest it, with the offsets that put it back exactly where it is.
    static func capture() async -> ThunderstormWindowLayout {
        let displays = ThunderstormDisplays.current()
        let gap = ThunderstormWindowSettings.gap
        let apps = ThunderstormWindowInventory.runningApps().filter { !$0.isHidden }
        let frontPID = WindowSnapManager.shared.engineTargetPID
        let found = await ThunderstormWindowWork.run { () -> (windows: [ThunderstormWindowSnapshot], front: WindowSnapWindow?) in
            let windows = ThunderstormWindowInventory.windows(of: apps)
            let front = frontPID.flatMap { WindowSnapEngine.focusedWindow(of: $0) }
            return (windows, front)
        }

        var slotsByDisplay: [String: [ThunderstormWindowLayout.Slot]] = [:]
        var frontSlotID: UUID?
        for snapshot in found.windows where !snapshot.info.isMinimized && !snapshot.info.isFullScreen {
            let frame = snapshot.info.frame
            guard let display = ThunderstormWindowGeometry.display(containing: frame, in: displays) else { continue }
            let area = display.visibleFrame
            let cell = ThunderstormWindowLayout.GridCell.nearest(to: ThunderstormUnitRect(frame, in: area))
            let grid = ThunderstormWindowGeometry.applyingGap(cell.unitRect.rect(in: area), in: area, gap: gap)
            let offsets = ThunderstormWindowLayout.Offsets(
                left: Double(frame.minX - grid.minX),
                top: Double(frame.minY - grid.minY),
                right: Double(frame.maxX - grid.maxX),
                bottom: Double(frame.maxY - grid.maxY)
            )
            let title = snapshot.info.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let slot = ThunderstormWindowLayout.Slot(
                bundleID: snapshot.app.bundleID,
                appName: snapshot.app.name,
                appPath: snapshot.app.path,
                windowTitle: title.isEmpty ? nil : title,
                cell: cell,
                offsets: offsets
            )
            if let front = found.front, front == snapshot.info.window { frontSlotID = slot.id }
            slotsByDisplay[display.id, default: []].append(slot)
        }

        return ThunderstormWindowLayout(
            name: ThunderstormWindowLayoutStore.shared.nextName(),
            displays: displays.map { display in
                ThunderstormWindowLayout.Display(
                    id: display.id,
                    name: display.name,
                    aspectRatio: Double(display.visibleFrame.width / max(display.visibleFrame.height, 1)),
                    slots: slotsByDisplay[display.id] ?? []
                )
            },
            frontSlotID: frontSlotID
        )
    }
}

// MARK: - Running

@MainActor
enum ThunderstormWindowLayoutRunner {
    private static var isRunning = false
    /// Windows already given a slot in the run under way.
    private static var claimed: Set<WindowSnapWindow> = []

    static func run(_ layoutID: UUID) {
        guard let layout = ThunderstormWindowLayoutStore.shared.layout(id: layoutID) else { return }
        run(layout)
    }

    /// Puts `layout` in place. Also runs a layout being edited, unsaved.
    static func run(_ layout: ThunderstormWindowLayout) {
        guard ThunderstormWindowAccess.isGranted() else { return }
        guard !isRunning else {
            ThunderstormStatus.neutral(String(localized: "A layout is already being put in place"))
            return
        }
        isRunning = true
        Task { @MainActor in
            await perform(layout)
        }
    }

    private struct Placement {
        let slot: ThunderstormWindowLayout.Slot
        let frame: CGRect
    }

    private static func perform(_ layout: ThunderstormWindowLayout) async {
        claimed = []
        defer {
            isRunning = false
            claimed = []
        }

        let displays = ThunderstormDisplays.current()
        let gap = ThunderstormWindowSettings.gap
        let startingApp = NSWorkspace.shared.frontmostApplication?.processIdentifier

        var placements: [Placement] = []
        var leftOut = 0
        for layoutDisplay in layout.displays {
            // A layout made on one display runs on the main display when
            // that one is not connected.
            let target = displays.first { $0.id == layoutDisplay.id }
                ?? (layout.displays.count == 1 ? displays.first(where: \.isMain) : nil)
            guard let target else {
                leftOut += layoutDisplay.slots.count
                continue
            }
            for slot in layoutDisplay.slots {
                placements.append(Placement(slot: slot, frame: slot.frame(in: target.visibleFrame, gap: gap)))
            }
        }
        guard !placements.isEmpty else {
            ThunderstormStatus.neutral(String(localized: "This layout has no windows for these displays"))
            return
        }

        // The open windows of the layout's apps.
        let bundleIDs = Set(placements.map(\.slot.bundleID))
        let apps = ThunderstormWindowInventory.runningApps().filter { bundleIDs.contains($0.bundleID) }
        let open = await ThunderstormWindowWork.run {
            ThunderstormWindowInventory.windows(of: apps).filter { !$0.info.isMinimized && !$0.info.isFullScreen }
        }

        let assigned = assign(placements, to: open)
        claimed = Set(assigned.values)
        let moves = placements.compactMap { placement in
            assigned[placement.slot.id].map { (window: $0, frame: placement.frame) }
        }
        await ThunderstormWindowWork.run {
            for move in moves {
                WindowSnapEngine.setFrame(move.frame, of: move.window)
            }
        }

        // What is missing: started, opened, and placed as it appears, all
        // at once, each waiting up to ten seconds.
        let missing = placements.filter { assigned[$0.slot.id] == nil }
        let waits = missing.map { placement in
            Task { @MainActor () -> (UUID, WindowSnapWindow?) in
                (placement.slot.id, await bring(placement))
            }
        }
        var placed = assigned
        var timedOut = 0
        for wait in waits {
            let (slotID, window) = await wait.value
            if let window {
                placed[slotID] = window
            } else {
                timedOut += 1
            }
        }

        // The chosen window to the front, unless the user went elsewhere.
        if let frontSlotID = layout.frontSlotID, let window = placed[frontSlotID] {
            let now = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let ownPID = ProcessInfo.processInfo.processIdentifier
            if now == startingApp || now == ownPID {
                await ThunderstormWindowWork.run { WindowSnapEngine.raise(window) }
                NSRunningApplication(processIdentifier: window.pid)?.activate()
            }
        }

        if timedOut > 0 || leftOut > 0 {
            ThunderstormStatus.neutral(String(localized: "“\(layout.name)” is in place, but some windows did not appear"))
        } else {
            ThunderstormStatus.success(String(localized: "“\(layout.name)” is in place"))
        }
    }

    /// Open windows to slots: the window with the slot's title first, then
    /// the closest of the app's windows that are left.
    private static func assign(_ placements: [Placement], to open: [ThunderstormWindowSnapshot]) -> [UUID: WindowSnapWindow] {
        var assigned: [UUID: WindowSnapWindow] = [:]
        var used = Set<WindowSnapWindow>()

        for placement in placements {
            guard let title = placement.slot.windowTitle, !title.isEmpty else { continue }
            let candidates = open.filter { $0.app.bundleID == placement.slot.bundleID && !used.contains($0.info.window) }
            let match = candidates.first { $0.info.title == title }
                ?? candidates.first { !$0.info.title.isEmpty && ($0.info.title.contains(title) || title.contains($0.info.title)) }
            if let match {
                assigned[placement.slot.id] = match.info.window
                used.insert(match.info.window)
            }
        }

        var pairs: [(slotID: UUID, window: WindowSnapWindow, distance: CGFloat)] = []
        for placement in placements where assigned[placement.slot.id] == nil {
            for snapshot in open where snapshot.app.bundleID == placement.slot.bundleID && !used.contains(snapshot.info.window) {
                let dx = snapshot.info.frame.midX - placement.frame.midX
                let dy = snapshot.info.frame.midY - placement.frame.midY
                pairs.append((placement.slot.id, snapshot.info.window, dx * dx + dy * dy))
            }
        }
        for pair in pairs.sorted(by: { $0.distance < $1.distance }) {
            guard assigned[pair.slotID] == nil, !used.contains(pair.window) else { continue }
            assigned[pair.slotID] = pair.window
            used.insert(pair.window)
        }
        return assigned
    }

    /// Starts or opens what a slot needs and places its window once it
    /// appears.
    private static func bring(_ placement: Placement) async -> WindowSnapWindow? {
        let slot = placement.slot
        let isOpen = ThunderstormWindowInventory.runningPID(bundleID: slot.bundleID) != nil
        if let opens = slot.opens, !opens.isEmpty {
            ThunderstormWindowInventory.open(opens, bundleID: slot.bundleID, path: slot.appPath)
        } else if isOpen, let url = ThunderstormWindowInventory.applicationURL(bundleID: slot.bundleID, path: slot.appPath) {
            // Open with no free window: asked to open again, which gives
            // most apps a new window.
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: nil)
        }
        let window = await ThunderstormWindowInventory.waitForWindow(
            bundleID: slot.bundleID,
            path: slot.appPath,
            launchIfNeeded: !isOpen && (slot.opens ?? "").isEmpty,
            isTaken: { claimed.contains($0) }
        )
        guard let window else { return nil }
        claimed.insert(window)
        let frame = placement.frame
        await ThunderstormWindowWork.run { WindowSnapEngine.setFrame(frame, of: window) }
        return window
    }
}
