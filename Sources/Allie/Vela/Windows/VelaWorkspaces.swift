import DroppyKit
//
//  ThunderstormWorkspaces.swift
//  Droppy
//
//  Workspaces: a named set of windows and apps for one project, entered and
//  left in one step.
//
//  Entering one saves where every window on the Mac is, to disk, before
//  anything moves. Then it starts the workspace's apps that are not open
//  (waiting up to ten seconds for each, never holding the main thread),
//  brings the workspace's windows onto the display under the pointer and
//  arranges them (Best fit, Side by side, Main and side, Tiles, Cascade,
//  As arranged or As you left it, remembered per display), hides every other app, tucks the other windows
//  of the workspace's apps out of view behind a corner, and brings the
//  first window forward. The notch shows the workspace's name.
//
//  Nothing is ever closed, and a window in full screen is never moved.
//  Leaving puts every window back where it was and shows the apps it hid.
//  So do quitting Droppy and, after a crash, Droppy's next launch: the saved
//  positions are on disk until the windows are back.
//

import AppKit
import Combine
import Foundation

// MARK: - Model

struct ThunderstormWorkspace: Codable, Identifiable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String
    var members: [Member]
    /// The arrangement last chosen on each display, by display UUID.
    var arrangements: [String: Arrangement] = [:]
    /// Where each member's window was when the workspace was made, as a
    /// share of its display.
    var arrangedFrames: [UUID: ThunderstormUnitRect] = [:]
    /// Where each member's window was the last time the workspace was left.
    var customFrames: [UUID: ThunderstormUnitRect] = [:]

    struct Member: Codable, Identifiable, Hashable, Sendable {
        var id: UUID = UUID()
        var bundleID: String
        var appName: String
        var appPath: String?
        /// One window, by its title; nil for the app and all its windows.
        var windowTitle: String?
    }

    /// How entering lays the windows out, in the order Tab steps through:
    /// the layout picked for the number of windows first, then the tiled
    /// layouts from the simplest, the overlapping one, and the two that put
    /// windows where the workspace remembers them.
    enum Arrangement: String, Codable, CaseIterable, Identifiable, Sendable {
        /// Picked for the number of windows: one fills the display, two sit
        /// side by side, three are a main window and a side column, more
        /// are tiles.
        case bestFit
        /// Equal columns, left to right.
        case sideBySide
        /// The front window on the left two thirds, the others stacked in
        /// a column on the right.
        case mainAndSide
        /// Rows of equal tiles, the last row sharing its width.
        case tiles
        /// Overlapping, each window a step down and right of the one
        /// behind it.
        case cascade
        /// Where each window was when the workspace was made.
        case asArranged
        /// Where each window was the last time the workspace was left.
        case asLeft

        var id: String { rawValue }

        var title: String {
            switch self {
            case .bestFit: return String(localized: "Best fit")
            case .sideBySide: return String(localized: "Side by side")
            case .mainAndSide: return String(localized: "Main and side")
            case .tiles: return String(localized: "Tiles")
            case .cascade: return String(localized: "Cascade")
            case .asArranged: return String(localized: "As arranged")
            case .asLeft: return String(localized: "As you left it")
            }
        }

        /// The values earlier builds wrote in `workspaces.json` and in
        /// backups, read so a saved choice survives.
        private static let earlierValues: [String: Arrangement] = [
            "auto": .bestFit,
            "focus": .mainAndSide,
            "stack": .cascade,
            "columns": .sideBySide,
            "grid": .tiles,
            "custom": .asLeft,
        ]

        /// Reads the current values and the earlier ones. Anything else is
        /// Best fit, so one unreadable choice never costs the whole file.
        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Arrangement(rawValue: raw) ?? Self.earlierValues[raw] ?? .bestFit
        }
    }

    var commandID: String { ThunderstormWorkspaceStore.commandID(for: id) }

    func arrangement(on displayID: String) -> Arrangement {
        arrangements[displayID] ?? .bestFit
    }

    /// The arrangements Tab steps through: As you left it only once the
    /// workspace has been left.
    var availableArrangements: [Arrangement] {
        Arrangement.allCases.filter { $0 != .asLeft || !customFrames.isEmpty }
    }
}

// MARK: - Store

@MainActor
final class ThunderstormWorkspaceStore: ObservableObject {
    static let shared = ThunderstormWorkspaceStore()

    @Published private(set) var workspaces: [ThunderstormWorkspace]
    private let file = ThunderstormJSONFile<[ThunderstormWorkspace]>(name: "workspaces.json")
    /// Every write of the file, in order, off the main thread, so an older
    /// quiet write can never land after a newer save.
    private let writeQueue = DispatchQueue(label: "app.getdroppy.thunderstorm.workspaces.write", qos: .utility)
    /// The debounced quiet write (`saveQuietly`), if one is waiting.
    private var pendingQuietWrite: Task<Void, Never>?
    private var terminationObserver: NSObjectProtocol?

    /// How long after an arrangement change the file is written, so Tab
    /// pressed through the arrangements is one write.
    private static let quietWriteDelay: Duration = .milliseconds(500)

    private init() {
        workspaces = file.load() ?? []
        // A quiet write still waiting when Droppy quits is written first.
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                ThunderstormWorkspaceStore.shared.flushQuietWrite()
            }
        }
    }

    nonisolated static func commandID(for id: UUID) -> String {
        "workspace:" + id.uuidString
    }

    func workspace(id: UUID) -> ThunderstormWorkspace? {
        workspaces.first { $0.id == id }
    }

    func workspace(forCommandID commandID: String) -> ThunderstormWorkspace? {
        guard commandID.hasPrefix("workspace:"),
              let id = UUID(uuidString: String(commandID.dropFirst("workspace:".count))) else { return nil }
        return workspace(id: id)
    }

    func save(_ workspace: ThunderstormWorkspace) {
        if let index = workspaces.firstIndex(where: { $0.id == workspace.id }) {
            workspaces[index] = workspace
        } else {
            workspaces.append(workspace)
        }
        persist()
    }

    /// Removes the workspace. Its windows stay where they are.
    func delete(_ id: UUID) {
        workspaces.removeAll { $0.id == id }
        ThunderstormEntryStore.shared.forget(ThunderstormEntryID.command(Self.commandID(for: id)))
        persist()
    }

    /// Tab in the picker. Quiet: no command depends on the arrangement.
    func setArrangement(_ arrangement: ThunderstormWorkspace.Arrangement, for id: UUID, on displayID: String) {
        guard var workspace = workspace(id: id), workspace.arrangements[displayID] != arrangement else { return }
        workspace.arrangements[displayID] = arrangement
        saveQuietly(workspace)
    }

    /// Where the user left the workspace's windows, its As you left it
    /// arrangement.
    /// Quiet, like `setArrangement`.
    func setCustomFrames(_ frames: [UUID: ThunderstormUnitRect], for id: UUID) {
        guard var workspace = workspace(id: id), workspace.customFrames != frames else { return }
        workspace.customFrames = frames
        saveQuietly(workspace)
    }

    func nextName() -> String {
        var number = workspaces.count + 1
        var name = String(localized: "Workspace \(number)")
        while workspaces.contains(where: { $0.name == name }) {
            number += 1
            name = String(localized: "Workspace \(number)")
        }
        return name
    }

    /// Create, rename, delete and membership changes: written at once, and
    /// the library hears of it (the commands, their hotkeys, the backup).
    private func persist() {
        pendingQuietWrite?.cancel()
        pendingQuietWrite = nil
        enqueueQuietWrite()
        ThunderstormLibrary.notifyChanged()
    }

    /// An arrangement or the left-it frames change. The list is published at once
    /// (the picker redraws from it) and the file written a moment later, off
    /// the main thread. No library change is posted: no command, title or
    /// hotkey depends on these, so the catalog, the hotkeys and the Shortcuts
    /// page are left alone. Only the readable backup copy, which holds them,
    /// is told.
    private func saveQuietly(_ workspace: ThunderstormWorkspace) {
        guard let index = workspaces.firstIndex(where: { $0.id == workspace.id }) else { return }
        workspaces[index] = workspace
        pendingQuietWrite?.cancel()
        pendingQuietWrite = Task { @MainActor [weak self] in
            try? await Task.sleep(for: ThunderstormWorkspaceStore.quietWriteDelay)
            guard let self, !Task.isCancelled else { return }
            self.pendingQuietWrite = nil
            self.enqueueQuietWrite()
        }
        ThunderstormBackupMirror.shared.scheduleWrite()
    }

    private func enqueueQuietWrite() {
        let snapshot = workspaces
        let url = file.url
        writeQueue.async {
            ThunderstormWorkspaceStore.write(snapshot, to: url)
        }
    }

    /// Droppy is quitting: a quiet change still waiting is written at once,
    /// and one already on the queue is waited for.
    private func flushQuietWrite() {
        guard let pending = pendingQuietWrite else {
            writeQueue.sync {}
            return
        }
        pending.cancel()
        pendingQuietWrite = nil
        let snapshot = workspaces
        let url = file.url
        writeQueue.sync {
            ThunderstormWorkspaceStore.write(snapshot, to: url)
        }
    }

    /// The same file `ThunderstormJSONFile.save` writes, from any thread.
    nonisolated private static func write(_ workspaces: [ThunderstormWorkspace], to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(workspaces) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - Arranging

enum ThunderstormWorkspaceArranger {
    /// The frames for `count` windows on `area`, front window first.
    /// `memberFrames` serves As arranged and As you left it: one per window where
    /// the workspace has it.
    static func frames(
        _ arrangement: ThunderstormWorkspace.Arrangement,
        count: Int,
        area: CGRect,
        gap: CGFloat,
        memberFrames: [ThunderstormUnitRect?] = []
    ) -> [CGRect] {
        guard count > 0 else { return [] }
        func tiled(_ unit: ThunderstormUnitRect) -> CGRect {
            ThunderstormWindowGeometry.applyingGap(unit.rect(in: area), in: area, gap: gap)
        }
        switch arrangement {
        case .bestFit:
            switch count {
            case 1: return frames(.mainAndSide, count: 1, area: area, gap: gap)
            case 2: return frames(.sideBySide, count: 2, area: area, gap: gap)
            case 3: return frames(.mainAndSide, count: 3, area: area, gap: gap)
            default: return frames(.tiles, count: count, area: area, gap: gap)
            }
        case .mainAndSide:
            guard count > 1 else { return [tiled(.full)] }
            var result = [tiled(ThunderstormUnitRect(x: 0, y: 0, width: 2.0 / 3, height: 1))]
            let others = count - 1
            for index in 0..<others {
                result.append(tiled(ThunderstormUnitRect(
                    x: 2.0 / 3,
                    y: Double(index) / Double(others),
                    width: 1.0 / 3,
                    height: 1.0 / Double(others)
                )))
            }
            return result
        case .cascade:
            // A deck: each window a step down and right of the one behind
            // it, the front window last in the deck.
            let step = min(CGFloat(28), area.width / 20)
            let inset = max(gap, area.width * 0.04)
            let base = area.insetBy(dx: inset, dy: inset)
            let width = max(base.width - step * CGFloat(count - 1), base.width * 0.6)
            let height = max(base.height - step * CGFloat(count - 1), base.height * 0.6)
            return (0..<count).map { index in
                let depth = CGFloat(count - 1 - index)
                return CGRect(x: base.minX + step * depth, y: base.minY + step * depth, width: width, height: height).integral
            }
        case .sideBySide:
            return (0..<count).map { index in
                tiled(ThunderstormUnitRect(x: Double(index) / Double(count), y: 0, width: 1.0 / Double(count), height: 1))
            }
        case .tiles:
            let columns = Int(Double(count).squareRoot().rounded(.up))
            let rows = Int((Double(count) / Double(columns)).rounded(.up))
            var result: [CGRect] = []
            for index in 0..<count {
                let row = index / columns
                let isLastRow = row == rows - 1
                // The last row shares its width among the windows it has.
                let inRow = isLastRow ? count - columns * (rows - 1) : columns
                let column = index - row * columns
                result.append(tiled(ThunderstormUnitRect(
                    x: Double(column) / Double(inRow),
                    y: Double(row) / Double(rows),
                    width: 1.0 / Double(inRow),
                    height: 1.0 / Double(rows)
                )))
            }
            return result
        case .asArranged, .asLeft:
            let fallback = frames(.bestFit, count: count, area: area, gap: gap)
            return (0..<count).map { index in
                guard memberFrames.indices.contains(index), let unit = memberFrames[index] else { return fallback[index] }
                return unit.rect(in: area)
            }
        }
    }
}

// MARK: - The saved positions

/// Where every window was before a workspace moved anything, on disk until
/// the windows are back.
struct ThunderstormWorkspaceSession: Codable, Sendable {
    var workspaceID: UUID
    var workspaceName: String
    var displayID: String
    var savedAt: Date
    var windows: [SavedWindow]
    /// Apps the workspace hid, shown again on leaving.
    var hiddenApps: [HiddenApp] = []
    /// The workspace's windows as placed, member by member, for As you
    /// left it.
    var placed: [PlacedWindow] = []

    struct SavedWindow: Codable, Sendable {
        var pid: Int32
        var bundleID: String
        var title: String
        /// Its place among its app's windows when saved.
        var index: Int
        var frame: CGRect
        var wasMinimized: Bool
        var wasFullScreen: Bool
    }

    struct HiddenApp: Codable, Sendable {
        var pid: Int32
        var bundleID: String
    }

    struct PlacedWindow: Codable, Sendable {
        var memberID: UUID
        var pid: Int32
        var title: String
    }

    static var file: ThunderstormJSONFile<ThunderstormWorkspaceSession> {
        ThunderstormJSONFile(name: "workspace-session.json")
    }

    /// Awaited before anything moves, with encoding and disk I/O off main.
    func store() async throws {
        let snapshot = self
        let url = Self.file.url
        try await Task.detached(priority: .userInitiated) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: url, options: .atomic)
        }.value
    }

    static func load() -> ThunderstormWorkspaceSession? {
        file.load()
    }

    static func clear() {
        try? FileManager.default.removeItem(at: file.url)
    }
}

// MARK: - Entering and leaving

@MainActor
final class ThunderstormWorkspaces: ObservableObject {
    static let shared = ThunderstormWorkspaces()

    /// The workspace the Mac is in, if any.
    @Published private(set) var activeSession: ThunderstormWorkspaceSession? = nil {
        didSet {
            // "Leave Workspace" is listed only while in one.
            if (oldValue == nil) != (activeSession == nil) {
                ThunderstormLibrary.notifyChanged()
            }
        }
    }
    @Published private(set) var isBusy = false

    /// The live windows behind the saved ones, by their place in
    /// `activeSession.windows`, so leaving puts back exactly those windows.
    private var liveWindows: [Int: WindowSnapWindow] = [:]
    /// The workspace's windows as placed.
    private var placedWindows: [(memberID: UUID, window: WindowSnapWindow)] = []
    private var terminationObserver: NSObjectProtocol?
    private var didStart = false

    private init() {}

    var activeWorkspaceID: UUID? { activeSession?.workspaceID }

    /// Once, from the bootstrap: windows a crash left in a workspace go
    /// back, and quitting Droppy puts them back too.
    func start() {
        guard !didStart else { return }
        didStart = true
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                ThunderstormWorkspaces.shared.restoreForQuit()
            }
        }
        recoverAfterCrash()
    }

    // MARK: Entering

    func enter(_ workspaceID: UUID, arrangement: ThunderstormWorkspace.Arrangement? = nil) {
        guard ThunderstormWindowAccess.isGranted() else { return }
        guard !isBusy else { return }
        // A workspace's hotkey pressed while in it leaves it.
        if activeSession?.workspaceID == workspaceID, arrangement == nil {
            leave()
            return
        }
        isBusy = true
        Task { @MainActor in
            await self.performEnter(workspaceID, arrangement: arrangement)
        }
    }

    private func performEnter(_ workspaceID: UUID, arrangement chosen: ThunderstormWorkspace.Arrangement?) async {
        defer { isBusy = false }

        if activeSession != nil {
            await performLeave(recordsCustom: true, announces: false)
        }
        guard let workspace = ThunderstormWorkspaceStore.shared.workspace(id: workspaceID) else { return }

        let displays = ThunderstormDisplays.current()
        guard let display = ThunderstormDisplays.underPointer(in: displays) else { return }
        let arrangement = chosen ?? workspace.arrangement(on: display.id)
        let gap = ThunderstormWindowSettings.gap
        let ownPID = ProcessInfo.processInfo.processIdentifier

        // 1. Where everything is, on disk, before anything moves.
        let apps = ThunderstormWindowInventory.runningApps()
        let snapshot = await ThunderstormWindowWork.run { ThunderstormWindowInventory.windows(of: apps) }
        var session = ThunderstormWorkspaceSession(
            workspaceID: workspace.id,
            workspaceName: workspace.name,
            displayID: display.id,
            savedAt: Date(),
            windows: snapshot.map { item in
                ThunderstormWorkspaceSession.SavedWindow(
                    pid: item.app.pid,
                    bundleID: item.app.bundleID,
                    title: item.info.title,
                    index: item.index,
                    frame: item.info.frame,
                    wasMinimized: item.info.isMinimized,
                    wasFullScreen: item.info.isFullScreen
                )
            }
        )
        do {
            try await session.store()
        } catch {
            ThunderstormStatus.failure(String(localized: "Could not save window positions: \(error.localizedDescription)"))
            return
        }
        var live: [Int: WindowSnapWindow] = [:]
        for (index, item) in snapshot.enumerated() {
            live[index] = item.info.window
        }
        liveWindows = live
        activeSession = session

        // 2. The workspace's apps that are not open.
        let memberBundles = Set(workspace.members.map(\.bundleID))
        var launches: [Task<Void, Never>] = []
        for bundleID in memberBundles where ThunderstormWindowInventory.runningPID(bundleID: bundleID) == nil {
            let path = workspace.members.first { $0.bundleID == bundleID }?.appPath
            launches.append(Task { @MainActor in
                _ = await ThunderstormWindowInventory.waitForWindow(
                    bundleID: bundleID,
                    path: path,
                    launchIfNeeded: true,
                    isTaken: { _ in false }
                )
            })
        }
        for launch in launches { await launch.value }

        // 3. The workspace's windows, member by member.
        let memberApps = ThunderstormWindowInventory.runningApps().filter { memberBundles.contains($0.bundleID) }
        let memberWindows = await ThunderstormWindowWork.run {
            ThunderstormWindowInventory.windows(of: memberApps).filter { !$0.info.isFullScreen }
        }
        var chosen: [(memberID: UUID, snapshot: ThunderstormWindowSnapshot)] = []
        var used = Set<WindowSnapWindow>()
        for member in workspace.members {
            let candidates = memberWindows.filter { $0.app.bundleID == member.bundleID && !used.contains($0.info.window) }
            if let title = member.windowTitle, !title.isEmpty {
                let match = candidates.first { $0.info.title == title }
                    ?? candidates.first { !$0.info.title.isEmpty && ($0.info.title.contains(title) || title.contains($0.info.title)) }
                if let match {
                    chosen.append((member.id, match))
                    used.insert(match.info.window)
                }
            } else {
                for candidate in candidates {
                    chosen.append((member.id, candidate))
                    used.insert(candidate.info.window)
                }
            }
        }
        guard !chosen.isEmpty else {
            await performLeave(recordsCustom: false, announces: false)
            ThunderstormStatus.neutral(String(localized: "None of the workspace's windows are open"))
            return
        }

        // 4. Where each goes.
        let area = display.visibleFrame
        // A member that stands for all of its app's windows has one saved
        // frame (As arranged and As you left it keep one per member): its first
        // window takes it and the others are tiled, rather than every one
        // of them landing on the same frame.
        var framedMembers = Set<UUID>()
        var memberFrames: [ThunderstormUnitRect?] = []
        for entry in chosen {
            guard framedMembers.insert(entry.memberID).inserted else {
                memberFrames.append(nil)
                continue
            }
            switch arrangement {
            case .asLeft: memberFrames.append(workspace.customFrames[entry.memberID])
            case .asArranged: memberFrames.append(workspace.arrangedFrames[entry.memberID])
            default: memberFrames.append(nil)
            }
        }
        let targets = ThunderstormWorkspaceArranger.frames(arrangement, count: chosen.count, area: area, gap: gap, memberFrames: memberFrames)
        let strays = memberWindows.filter { !used.contains($0.info.window) && !$0.info.isMinimized }
        let hidingSpots: [(window: WindowSnapWindow, origin: CGPoint)] = strays.map { stray in
            let home = ThunderstormWindowGeometry.display(containing: stray.info.frame, in: displays) ?? display
            return (stray.info.window, ThunderstormWindowGeometry.hidingOrigin(for: stray.info.frame.size, on: home, among: displays))
        }

        // 5. The other apps, recorded before they are hidden.
        let others = ThunderstormWindowInventory.runningApps().filter {
            !memberBundles.contains($0.bundleID) && !$0.isHidden && $0.pid != ownPID
        }
        session.hiddenApps = others.map { ThunderstormWorkspaceSession.HiddenApp(pid: $0.pid, bundleID: $0.bundleID) }
        session.placed = chosen.map { entry in
            ThunderstormWorkspaceSession.PlacedWindow(memberID: entry.memberID, pid: entry.snapshot.app.pid, title: entry.snapshot.info.title)
        }
        do {
            try await session.store()
        } catch {
            // Keep the original recovery snapshot active. Nothing has moved
            // or been hidden, and Leave can still restore that snapshot.
            ThunderstormStatus.failure(String(localized: "Could not save window positions: \(error.localizedDescription)"))
            return
        }
        activeSession = session
        placedWindows = chosen.map { ($0.memberID, $0.snapshot.info.window) }

        // 6. Move.
        let infos: [WindowSnapWindowInfo] = chosen.map { $0.snapshot.info }
        let placements: [(info: WindowSnapWindowInfo, frame: CGRect)] = zip(infos, targets).map { ($0, $1) }
        await ThunderstormWindowWork.run {
            for placement in placements {
                if placement.info.isMinimized {
                    WindowSnapEngine.setMinimized(placement.info.window, false)
                }
                WindowSnapEngine.setFrame(placement.frame, of: placement.info.window)
            }
            for spot in hidingSpots {
                WindowSnapEngine.setPosition(spot.origin, of: spot.window)
            }
            // Back to front, so the first window ends on top.
            for placement in placements.reversed() {
                WindowSnapEngine.raise(placement.info.window)
            }
        }
        for app in others {
            _ = NSRunningApplication(processIdentifier: app.pid)?.hide()
        }
        if let first = placements.first {
            _ = NSRunningApplication(processIdentifier: first.info.window.pid)?.activate()
        }

        ThunderstormStatus.show(ThunderstormStatusMessage(
            kind: .success,
            title: workspace.name,
            customSymbolName: "square.stack.3d.up.fill"
        ))
    }

    // MARK: Leaving

    func leave() {
        guard activeSession != nil, !isBusy else {
            if activeSession == nil {
                ThunderstormStatus.neutral(String(localized: "Not in a workspace"))
            }
            return
        }
        isBusy = true
        Task { @MainActor in
            defer { self.isBusy = false }
            await self.performLeave(recordsCustom: true, announces: true)
        }
    }

    private func performLeave(recordsCustom: Bool, announces: Bool) async {
        guard let session = activeSession else { return }
        let displays = ThunderstormDisplays.current()

        // Where the user left the workspace's windows: its As you left it
        // arrangement from now on.
        if recordsCustom,
           let display = displays.first(where: { $0.id == session.displayID }),
           let workspace = ThunderstormWorkspaceStore.shared.workspace(id: session.workspaceID) {
            let placed = placedWindows
            let frames = await ThunderstormWindowWork.run { () -> [(UUID, CGRect)] in
                var result: [(UUID, CGRect)] = []
                for entry in placed {
                    guard !WindowSnapEngine.isMinimized(entry.window),
                          let frame = WindowSnapEngine.frame(of: entry.window.element) else { continue }
                    result.append((entry.memberID, frame))
                }
                return result
            }
            var custom: [UUID: ThunderstormUnitRect] = [:]
            for (memberID, frame) in frames where custom[memberID] == nil {
                custom[memberID] = ThunderstormUnitRect(frame, in: display.visibleFrame)
            }
            if !custom.isEmpty {
                ThunderstormWorkspaceStore.shared.setCustomFrames(custom, for: workspace.id)
            }
        }

        let plan = Self.restorePlan(for: session, live: liveWindows)
        await ThunderstormWindowWork.run {
            ThunderstormWorkspaces.apply(plan)
        }
        Self.unhide(session.hiddenApps)
        finish()
        if announces {
            ThunderstormStatus.success(String(localized: "Windows put back"))
        }
    }

    private func finish() {
        ThunderstormWorkspaceSession.clear()
        activeSession = nil
        liveWindows = [:]
        placedWindows = []
    }

    /// Quitting Droppy: back at once, before the process goes.
    private func restoreForQuit() {
        guard let session = activeSession else { return }
        let plan = Self.restorePlan(for: session, live: liveWindows)
        ThunderstormWindowWork.runAndWait {
            ThunderstormWorkspaces.apply(plan)
        }
        Self.unhide(session.hiddenApps)
        finish()
    }

    /// The last run ended without leaving (a crash): its windows go back,
    /// unless the saved positions are more than a day old.
    private func recoverAfterCrash() {
        guard activeSession == nil, let session = ThunderstormWorkspaceSession.load() else { return }
        guard Date().timeIntervalSince(session.savedAt) < 24 * 60 * 60 else {
            ThunderstormWorkspaceSession.clear()
            return
        }
        guard AXIsProcessTrusted() else { return }
        Task { @MainActor in
            // Off the launch path: the apps settle first.
            try? await Task.sleep(for: .seconds(3))
            guard self.activeSession == nil, !self.isBusy else { return }
            self.isBusy = true
            let plan = Self.restorePlan(for: session, live: [:])
            await ThunderstormWindowWork.run {
                ThunderstormWorkspaces.apply(plan)
            }
            Self.unhide(session.hiddenApps)
            ThunderstormWorkspaceSession.clear()
            self.isBusy = false
        }
    }

    // MARK: Putting back

    private struct RestorePlan: Sendable {
        let windows: [ThunderstormWorkspaceSession.SavedWindow]
        let live: [Int: WindowSnapWindow]
        let runningBundles: [pid_t: String]
    }

    private static func restorePlan(for session: ThunderstormWorkspaceSession, live: [Int: WindowSnapWindow]) -> RestorePlan {
        var running: [pid_t: String] = [:]
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            if let bundleID = app.bundleIdentifier {
                running[app.processIdentifier] = bundleID
            }
        }
        return RestorePlan(windows: session.windows, live: live, runningBundles: running)
    }

    /// Every saved window back where it was, found by the element kept
    /// for it or, after a relaunch, by its app, title and place. A window
    /// in full screen now, or whose app has quit, is left alone. Runs on
    /// the window queue.
    nonisolated private static func apply(_ plan: RestorePlan) {
        var windowsByPID: [pid_t: [WindowSnapWindow]] = [:]
        var titlesByPID: [pid_t: [String]] = [:]
        for (index, saved) in plan.windows.enumerated() {
            guard plan.runningBundles[saved.pid] == saved.bundleID, !saved.wasFullScreen else { continue }
            var window = plan.live[index]
            if window == nil {
                if windowsByPID[saved.pid] == nil {
                    let windows = WindowSnapEngine.windows(of: saved.pid)
                    windowsByPID[saved.pid] = windows
                    titlesByPID[saved.pid] = windows.map { WindowSnapEngine.string($0.element, kAXTitleAttribute) ?? "" }
                }
                let windows = windowsByPID[saved.pid] ?? []
                let titles = titlesByPID[saved.pid] ?? []
                if !saved.title.isEmpty, let position = titles.firstIndex(of: saved.title) {
                    window = windows[position]
                } else if windows.indices.contains(saved.index) {
                    window = windows[saved.index]
                }
            }
            guard let window, !WindowSnapEngine.isFullScreen(window.element) else { continue }
            if saved.wasMinimized {
                WindowSnapEngine.setMinimized(window, true)
            } else {
                if WindowSnapEngine.isMinimized(window) {
                    WindowSnapEngine.setMinimized(window, false)
                }
                WindowSnapEngine.setFrame(saved.frame, of: window)
            }
        }
    }

    private static func unhide(_ apps: [ThunderstormWorkspaceSession.HiddenApp]) {
        for hidden in apps {
            guard let app = NSRunningApplication(processIdentifier: hidden.pid),
                  app.bundleIdentifier == hidden.bundleID, app.isHidden else { continue }
            _ = app.unhide()
        }
    }
}

// MARK: - Commands

@MainActor
final class ThunderstormWorkspaceProvider: ThunderstormPanelCommandProviding {
    static let shared = ThunderstormWorkspaceProvider()
    static let createCommandID = "workspace:create"
    static let enterCommandID = "workspace:enter"
    static let leaveCommandID = "workspace:leave"

    let commandPrefix = "workspace"

    private init() {}

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        let keywords = ["workspace", "project", "focus", "windows"]
        var descriptors = [
            ThunderstormCommandDescriptor(
                id: Self.createCommandID,
                title: String(localized: "Create Workspace"),
                subtitle: String(localized: "Workspaces"),
                detail: String(localized: "Pick the windows and apps of a project"),
                symbolName: "square.stack.3d.up.badge.automatic",
                keywords: keywords + ["new workspace"],
                rankingBias: 14
            ),
        ]
        let store = ThunderstormWorkspaceStore.shared
        if !store.workspaces.isEmpty {
            descriptors.append(ThunderstormCommandDescriptor(
                id: Self.enterCommandID,
                title: String(localized: "Enter Workspace"),
                subtitle: String(localized: "Workspaces"),
                detail: String(localized: "Choose a workspace and how its windows are arranged"),
                symbolName: "square.stack.3d.up",
                keywords: keywords + ["switch workspace", "open workspace"],
                rankingBias: 16
            ))
        }
        if ThunderstormWorkspaces.shared.activeSession != nil {
            descriptors.append(ThunderstormCommandDescriptor(
                id: Self.leaveCommandID,
                title: String(localized: "Leave Workspace"),
                subtitle: String(localized: "Workspaces"),
                detail: String(localized: "Put every window back where it was"),
                symbolName: "arrow.uturn.backward.square",
                keywords: keywords + ["exit workspace", "restore windows"],
                rankingBias: 20
            ))
        }
        for workspace in store.workspaces {
            descriptors.append(ThunderstormCommandDescriptor(
                id: workspace.commandID,
                title: workspace.name,
                subtitle: String(localized: "Workspace"),
                detail: String(localized: "Enter this workspace"),
                symbolName: "square.stack.3d.up.fill",
                keywords: keywords,
                rankingBias: 18
            ))
        }
        return descriptors
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        switch commandID {
        case Self.createCommandID:
            return { ThunderstormWorkspaceScreens.presentCreate() }
        case Self.enterCommandID:
            return { ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormWorkspacePickerScreen.screenID) }
        case Self.leaveCommandID:
            return { ThunderstormWorkspaces.shared.leave() }
        default:
            guard let workspace = ThunderstormWorkspaceStore.shared.workspace(forCommandID: commandID) else { return nil }
            let id = workspace.id
            return { ThunderstormWorkspaces.shared.enter(id) }
        }
    }

    /// Create and Enter open their screens with the launcher up.
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        switch commandID {
        case Self.createCommandID:
            return { ThunderstormWorkspaceScreens.presentCreate() }
        case Self.enterCommandID:
            return { ThunderstormWindowController.shared.push(ThunderstormWorkspacePickerScreen()) }
        default:
            return nil
        }
    }

    /// ⌘K on a workspace's row.
    static func deleteActions(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        guard let commandID = result.commandID,
              let workspace = ThunderstormWorkspaceStore.shared.workspace(forCommandID: commandID) else { return [] }
        let id = workspace.id
        let name = workspace.name
        return [ThunderstormMenuItem(
            id: "workspace.delete",
            title: String(localized: "Remove Workspace…"),
            symbolName: "trash",
            startsSection: true,
            chord: ThunderstormKeyChord("x", [.control]),
            isDestructive: true
        ) {
            ThunderstormWorkspaceScreens.confirmRemove(id: id, name: name)
        }]
    }
}
