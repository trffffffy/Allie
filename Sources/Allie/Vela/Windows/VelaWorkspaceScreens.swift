import DroppyKit
//
//  ThunderstormWorkspaceScreens.swift
//  Droppy
//
//  The workspace screens inside the launcher:
//
//  - The picker ("Enter Workspace", registered as the "workspaces"
//    screen): each workspace with a preview of its windows over the
//    display's desktop picture, blurred. ↑ ↓ choose, Tab and ⇧Tab change
//    the arrangement (remembered for this display), Return enters, ⌘⌫
//    removes the workspace (its windows stay).
//  - Create: the open windows, and the installed apps matching what is
//    typed. Return picks or leaves out the highlighted row, ⌘↵ saves and
//    enters.
//
//  The desktop picture is read from the wallpaper's own file, never by
//  capturing the screen.
//

import AppKit
import Combine
import SwiftUI

@MainActor
enum ThunderstormWorkspaceScreens {
    static func presentCreate() {
        guard ThunderstormWindowAccess.isGranted() else { return }
        let screen = ThunderstormWorkspaceCreateScreen()
        let controller = ThunderstormWindowController.shared
        guard !controller.isVisible else {
            controller.push(screen)
            return
        }
        screen.closesPanelWhenDone = true
        controller.showStandalone(key: "screen:" + screen.id) { _ in
            controller.palette.push(screen)
        }
    }

    /// Asks in the glass dialog, then removes the workspace. Its windows
    /// stay where they are.
    static func confirmRemove(id: UUID, name: String) {
        ThunderstormConfirmation.ask(ThunderstormConfirmationQuestion(
            title: String(localized: "Remove “\(name)”?"),
            message: String(localized: "Its windows stay where they are."),
            actionTitle: String(localized: "Remove"),
            isDestructive: true,
            symbolName: "trash"
        )) {
            ThunderstormWorkspaceStore.shared.delete(id)
            ThunderstormStatus.success(String(localized: "Workspace removed"))
        }
    }

    /// Enters a workspace once the launcher has stepped aside. The screens
    /// are popped after the panel is gone, never while it fades: popping
    /// first redrew root search (at its own height) during the fade.
    static func enter(_ id: UUID, arrangement: ThunderstormWorkspace.Arrangement) {
        ThunderstormWindowController.shared.dismissForExternalAction {
            ThunderstormWindowController.shared.palette.popAll()
            ThunderstormWorkspaces.shared.enter(id, arrangement: arrangement)
        }
    }
}

// MARK: - Desktop picture

private struct ThunderstormWallpaperImage: @unchecked Sendable {
    let image: CGImage
}

@MainActor
enum ThunderstormWorkspaceWallpaper {
    private static var images: [String: NSImage] = [:]

    /// The display's desktop picture at preview size, read once.
    static func image(for displayID: String) async -> NSImage? {
        if let cached = images[displayID] { return cached }
        var legacyURL: URL?
        if let screen = NSScreen.screens.first(where: { ThunderstormDisplays.identifier(of: $0) == displayID }) {
            legacyURL = NSWorkspace.shared.desktopImageURL(for: screen)
        }
        let fallback = legacyURL
        let loaded = await Task.detached(priority: .utility) { () -> ThunderstormWallpaperImage? in
            var url = ModernWallpaperStore.wallpaperURL(forDisplayUUID: displayID)
            if url == nil, let fallback, !DesktopWallpaperService.isStockSystemWallpaper(fallback) {
                url = fallback
            }
            guard let url, let image = DesktopWallpaperService.decode(url: url, maxDimension: 640) else { return nil }
            return ThunderstormWallpaperImage(image: image)
        }.value
        guard let loaded else { return nil }
        let image = NSImage(cgImage: loaded.image, size: NSSize(width: loaded.image.width, height: loaded.image.height))
        images[displayID] = image
        return image
    }
}

// MARK: - The picker

@MainActor
final class ThunderstormWorkspacePickerScreen: ThunderstormScreen {
    static let screenID = "workspaces"

    @Published var highlightedID: UUID? = nil
    @Published private(set) var wallpaper: NSImage? = nil
    /// How many windows each open app has that entering would place, for
    /// members that stand for all of an app's windows, by bundle id.
    @Published private(set) var windowCounts: [String: Int] = [:]
    /// The display the workspace will be arranged on: under the pointer.
    let display: ThunderstormDisplay?
    private var storeObserver: AnyCancellable?

    init() {
        display = ThunderstormDisplays.underPointer(in: ThunderstormDisplays.current())
        super.init(
            id: Self.screenID,
            title: String(localized: "Workspaces"),
            symbolName: "square.stack.3d.up",
            searchPlaceholder: String(localized: "Search workspaces…")
        )
        storeObserver = ThunderstormWorkspaceStore.shared.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        highlightedID = ThunderstormWorkspaces.shared.activeWorkspaceID ?? visible.first?.id
    }

    override func makeBody() -> AnyView {
        AnyView(ThunderstormWorkspacePickerView(screen: self))
    }

    override func didAppear() {
        loadWindowCounts()
        guard wallpaper == nil, let displayID = display?.id else { return }
        Task { @MainActor [weak self] in
            let image = await ThunderstormWorkspaceWallpaper.image(for: displayID)
            self?.wallpaper = image
        }
    }

    /// Counts, off the main thread, the windows entering would place for
    /// every member that stands for all of its app's windows: the same
    /// windows `ThunderstormWorkspaces` picks (full-screen ones left out).
    private func loadWindowCounts() {
        var bundleIDs = Set<String>()
        for workspace in ThunderstormWorkspaceStore.shared.workspaces {
            for member in workspace.members where member.windowTitle?.isEmpty ?? true {
                bundleIDs.insert(member.bundleID)
            }
        }
        guard !bundleIDs.isEmpty else { return }
        var pids: [(bundleID: String, pid: pid_t)] = []
        for bundleID in bundleIDs {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) where !app.isTerminated {
                pids.append((bundleID, app.processIdentifier))
            }
        }
        guard !pids.isEmpty else { return }
        let targets = pids
        Task { @MainActor [weak self] in
            let counts = await ThunderstormWindowWork.run { () -> [String: Int] in
                var counts: [String: Int] = [:]
                for target in targets {
                    var count = 0
                    for window in WindowSnapEngine.windows(of: target.pid) where !WindowSnapEngine.isFullScreen(window.element) {
                        count += 1
                    }
                    counts[target.bundleID, default: 0] += count
                }
                return counts
            }
            guard let self, counts != self.windowCounts else { return }
            self.windowCounts = counts
        }
    }

    var visible: [ThunderstormWorkspace] {
        let all = ThunderstormWorkspaceStore.shared.workspaces
        let typed = query.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(typed) }
    }

    var highlighted: ThunderstormWorkspace? {
        guard let highlightedID else { return nil }
        return ThunderstormWorkspaceStore.shared.workspace(id: highlightedID)
    }

    func arrangement(of workspace: ThunderstormWorkspace) -> ThunderstormWorkspace.Arrangement {
        let arrangement = workspace.arrangement(on: display?.id ?? "")
        return workspace.availableArrangements.contains(arrangement) ? arrangement : .bestFit
    }

    override func queryDidChange(_ query: String) {
        let rows = visible
        if let highlightedID, rows.contains(where: { $0.id == highlightedID }) { return }
        highlightedID = rows.first?.id
    }

    func moveHighlight(by step: Int) {
        let rows = visible
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == highlightedID } ?? (step > 0 ? -1 : rows.count)
        highlightedID = rows[min(max(current + step, 0), rows.count - 1)].id
    }

    /// Tab and ⇧Tab: the next arrangement, kept for this display.
    func cycleArrangement(backward: Bool) {
        guard let workspace = highlighted else { return }
        let options = workspace.availableArrangements
        guard let index = options.firstIndex(of: arrangement(of: workspace)) else { return }
        let next = options[(index + (backward ? -1 : 1) + options.count) % options.count]
        ThunderstormWorkspaceStore.shared.setArrangement(next, for: workspace.id, on: display?.id ?? "")
    }

    func enterHighlighted() {
        guard let workspace = highlighted else { return }
        guard !workspace.members.isEmpty else {
            ThunderstormStatus.neutral(String(localized: "This workspace has no windows"))
            return
        }
        ThunderstormWorkspaceScreens.enter(workspace.id, arrangement: arrangement(of: workspace))
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if ThunderstormKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) {
            moveHighlight(by: 1)
            return true
        }
        if ThunderstormKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) {
            moveHighlight(by: -1)
            return true
        }
        if event.keyCode == 48, modifiers.isEmpty || modifiers == [.shift] {
            cycleArrangement(backward: modifiers.contains(.shift))
            return true
        }
        // ⌘⌫ removes the workspace while nothing is typed; with a filter it
        // edits the filter, as in any field.
        if modifiers == [.command], event.keyCode == 51, query.isEmpty, let workspace = highlighted {
            ThunderstormWorkspaceScreens.confirmRemove(id: workspace.id, name: workspace.name)
            return true
        }
        return false
    }

    override var primaryAction: ThunderstormMenuItem? {
        guard highlighted != nil else { return nil }
        return ThunderstormMenuItem(
            id: "workspace.enter",
            title: String(localized: "Enter Workspace"),
            symbolName: "square.stack.3d.up"
        ) { [weak self] in
            self?.enterHighlighted()
        }
    }

    override var actionsTitle: String? { highlighted?.name }

    override var actions: [ThunderstormMenuItem] {
        var items: [ThunderstormMenuItem] = []
        if let primary = primaryAction {
            items.append(ThunderstormMenuItem(
                id: primary.id,
                title: primary.title,
                symbolName: primary.symbolName,
                chord: ThunderstormKeyChord(.returnKey),
                action: primary.action
            ))
        }
        if highlighted != nil {
            items.append(ThunderstormMenuItem(
                id: "workspace.arrangement",
                title: String(localized: "Next Arrangement"),
                symbolName: "rectangle.3.group",
                shortcut: ["⇥"]
            ) { [weak self] in
                self?.cycleArrangement(backward: false)
            })
        }
        items.append(ThunderstormMenuItem(
            id: "workspace.create",
            title: String(localized: "Create Workspace"),
            symbolName: "plus",
            startsSection: true,
            chord: ThunderstormKeyChord("n", [.command])
        ) {
            ThunderstormWindowController.shared.push(ThunderstormWorkspaceCreateScreen())
        })
        if ThunderstormWorkspaces.shared.activeSession != nil {
            items.append(ThunderstormMenuItem(
                id: "workspace.leave",
                title: String(localized: "Leave Workspace"),
                symbolName: "arrow.uturn.backward.square"
            ) {
                ThunderstormWindowController.shared.dismissForExternalAction {
                    ThunderstormWorkspaces.shared.leave()
                }
            })
        }
        if let workspace = highlighted {
            let id = workspace.id
            let name = workspace.name
            items.append(ThunderstormMenuItem(
                id: "workspace.remove",
                title: String(localized: "Remove Workspace…"),
                symbolName: "trash",
                startsSection: true,
                chord: ThunderstormKeyChord(.delete, [.command]),
                isDestructive: true
            ) {
                ThunderstormWorkspaceScreens.confirmRemove(id: id, name: name)
            })
        }
        return items
    }
}

private struct ThunderstormWorkspacePickerView: View {
    @ObservedObject var screen: ThunderstormWorkspacePickerScreen
    @ObservedObject private var workspaces = ThunderstormWorkspaces.shared

    private typealias Style = ThunderstormStyle

    var body: some View {
        let rows = screen.visible
        Group {
            if ThunderstormWorkspaceStore.shared.workspaces.isEmpty {
                ThunderstormEmptyResults(text: String(localized: "No workspaces yet. Create one with ⌘N."), symbolName: "square.stack.3d.up")
            } else if rows.isEmpty {
                ThunderstormEmptyResults(text: String(localized: "No workspaces match"), symbolName: "square.stack.3d.up")
            } else {
                HStack(alignment: .top, spacing: Style.Gap.loose) {
                    list(rows)
                        .frame(width: Style.scaled(230))
                    if let workspace = screen.highlighted {
                        preview(workspace)
                    }
                }
                .padding(.horizontal, Style.Gap.standard)
                .padding(.top, Style.Gap.tight)
                .padding(.bottom, Style.Metric.footerHeight)
            }
        }
    }

    private func list(_ rows: [ThunderstormWorkspace]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { workspace in
                        ThunderstormWorkspaceRow(
                            workspace: workspace,
                            isHighlighted: workspace.id == screen.highlightedID,
                            isActive: workspace.id == workspaces.activeWorkspaceID
                        )
                        .frame(height: ThunderstormLayout.resultsRowHeight)
                        .id(workspace.id)
                        .onTapGesture {
                            if screen.highlightedID == workspace.id {
                                screen.enterHighlighted()
                            } else {
                                screen.highlightedID = workspace.id
                            }
                        }
                    }
                }
                .thunderstormSuppressesSystemScrollers()
            }
            .thunderstormEdgeDissolve()
            .thunderstormSlimScrollbar()
            .onChange(of: screen.highlightedID) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
        }
    }

    private func preview(_ workspace: ThunderstormWorkspace) -> some View {
        let arrangement = screen.arrangement(of: workspace)
        return VStack(alignment: .leading, spacing: Style.Gap.standard) {
            HStack(spacing: Style.Gap.snug) {
                Text(verbatim: arrangement.title)
                    .font(Style.Fonts.chip)
                    .foregroundStyle(Style.Ink.primary)
                    .padding(.horizontal, Style.Gap.standard)
                    .padding(.vertical, Style.Gap.hair)
                    .background(Capsule().fill(Style.Ink.controlFill))
                Text("Tab changes the arrangement")
                    .font(Style.Fonts.listAccessory)
                    .foregroundStyle(Style.Ink.tertiary)
            }
            ThunderstormWorkspacePreview(
                workspace: workspace,
                arrangement: arrangement,
                display: screen.display,
                wallpaper: screen.wallpaper,
                windowCounts: screen.windowCounts
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ThunderstormWorkspaceRow: View {
    let workspace: ThunderstormWorkspace
    let isHighlighted: Bool
    let isActive: Bool

    @State private var hovered = false

    private typealias Style = ThunderstormStyle

    var body: some View {
        HStack(spacing: Style.Gap.relaxed) {
            Image(systemName: isActive ? "square.stack.3d.up.fill" : "square.stack.3d.up")
                .font(.system(size: Style.scaled(15), weight: .medium))
                .foregroundStyle(isActive ? Color.accentColor : Style.Ink.secondary)
                .frame(width: Style.Metric.listIcon)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: workspace.name)
                    .font(Style.Fonts.listTitle)
                    .foregroundStyle(Style.Ink.primary)
                    .lineLimit(1)
                Text(verbatim: isActive
                    ? String(localized: "You are here")
                    : String(localized: "\(workspace.members.count) windows and apps"))
                    .font(Style.Fonts.listAccessory)
                    .foregroundStyle(Style.Ink.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Style.Gap.standard)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                .fill(isHighlighted ? Style.Ink.selectedRow : (hovered ? Style.Ink.hoveredRow : .clear))
        )
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// The workspace's windows as an arrangement places them, over the
/// display's desktop picture.
private struct ThunderstormWorkspacePreview: View {
    let workspace: ThunderstormWorkspace
    let arrangement: ThunderstormWorkspace.Arrangement
    let display: ThunderstormDisplay?
    let wallpaper: NSImage?
    let windowCounts: [String: Int]

    /// One tile per window entering places: a member that stands for all
    /// of its app's windows has a tile for each open one (one when the app
    /// is not open yet), in the order entering places them.
    private struct Tile: Identifiable {
        let id: String
        let member: ThunderstormWorkspace.Member
        /// The member's first window, the only one its saved frame places.
        let isFirst: Bool
    }

    private var tiles: [Tile] {
        var tiles: [Tile] = []
        for member in workspace.members {
            let isWholeApp = member.windowTitle?.isEmpty ?? true
            let count = isWholeApp ? max(windowCounts[member.bundleID] ?? 1, 1) : 1
            for index in 0..<count {
                tiles.append(Tile(id: "\(member.id.uuidString)-\(index)", member: member, isFirst: index == 0))
            }
        }
        return tiles
    }

    private typealias Style = ThunderstormStyle

    private var width: CGFloat { Style.scaled(360) }

    private var height: CGFloat {
        guard let display else { return width / 1.6 }
        let aspect = display.frame.width / max(display.frame.height, 1)
        return min(width / max(aspect, 0.3), Style.scaled(300))
    }

    var body: some View {
        let box = CGRect(x: 0, y: 0, width: width, height: height)
        let placed = tiles
        let rects = frames(for: placed, in: box)
        ZStack(alignment: .topLeading) {
            backdrop
            ForEach(Array(placed.prefix(rects.count).enumerated()), id: \.element.id) { index, tile in
                let rect = rects[index]
                let member = tile.member
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(.regularMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Style.Ink.outline, lineWidth: 1)
                    )
                    .overlay(
                        VStack(spacing: 2) {
                            Image(nsImage: ThunderstormWindowAppIcons.icon(bundleID: member.bundleID, path: member.appPath))
                                .resizable()
                                .frame(width: 22, height: 22)
                            if rect.height > 46 {
                                Text(verbatim: member.windowTitle ?? member.appName)
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(Style.Ink.secondary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 4)
                            }
                        }
                        .opacity(rect.width > 28 && rect.height > 28 ? 1 : 0)
                    )
                    .frame(width: max(rect.width, 4), height: max(rect.height, 4))
                    .offset(x: rect.minX, y: rect.minY)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: Style.Corner.thumbnail, style: .continuous))
    }

    @ViewBuilder
    private var backdrop: some View {
        if let wallpaper {
            Image(nsImage: wallpaper)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: width, height: height)
                .blur(radius: 14)
                .clipped()
        } else {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.35), Color.accentColor.opacity(0.12)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    /// The arrangement on the preview: the display's usable area scaled
    /// into the box, the gap scaled with it.
    private func frames(for tiles: [Tile], in box: CGRect) -> [CGRect] {
        let count = tiles.count
        guard let display, display.frame.width > 0 else {
            return ThunderstormWorkspaceArranger.frames(arrangement, count: count, area: box.insetBy(dx: 6, dy: 6), gap: 3)
        }
        let scale = box.width / display.frame.width
        let visible = display.visibleFrame
        let area = CGRect(
            x: (visible.minX - display.frame.minX) * scale,
            y: (visible.minY - display.frame.minY) * scale,
            width: visible.width * scale,
            height: visible.height * scale
        )
        // As entering places them: a member's saved frame for its first
        // window only, the rest tiled.
        let memberFrames: [ThunderstormUnitRect?] = tiles.map { tile in
            guard tile.isFirst else { return nil }
            switch arrangement {
            case .asLeft: return workspace.customFrames[tile.member.id]
            case .asArranged: return workspace.arrangedFrames[tile.member.id]
            default: return nil
            }
        }
        return ThunderstormWorkspaceArranger.frames(
            arrangement,
            count: count,
            area: area,
            gap: ThunderstormWindowSettings.gap * scale,
            memberFrames: memberFrames
        )
    }
}

// MARK: - Create

@MainActor
final class ThunderstormWorkspaceCreateScreen: ThunderstormScreen {
    /// A row: an open window, or an installed app that is not open.
    struct Candidate: Identifiable {
        let id: String
        let bundleID: String
        let appName: String
        let appPath: String?
        let windowTitle: String?
        /// Where the window is, for the As arranged arrangement.
        let frame: CGRect?
        let isOpen: Bool
    }

    @Published var name: String
    @Published private(set) var windows: [Candidate] = []
    @Published private(set) var installed: [Candidate] = []
    @Published private(set) var picked: [String] = []
    @Published var highlightedID: String? = nil
    @Published private(set) var isLoading = true
    @Published var problem: String? = nil
    var closesPanelWhenDone = false

    init() {
        name = ThunderstormWorkspaceStore.shared.nextName()
        super.init(
            id: "thunderstorm.workspaceCreate",
            title: String(localized: "Create Workspace"),
            symbolName: "square.stack.3d.up.badge.automatic",
            searchPlaceholder: String(localized: "Search windows, or type an app's name…")
        )
    }

    override func makeBody() -> AnyView {
        AnyView(ThunderstormWorkspaceCreateView(screen: self))
    }

    override func didAppear() {
        guard isLoading else { return }
        Task { @MainActor [weak self] in
            await self?.load()
        }
    }

    private func load() async {
        let apps = ThunderstormWindowInventory.runningApps().filter { !$0.isHidden }
        let snapshot = await ThunderstormWindowWork.run {
            ThunderstormWindowInventory.windows(of: apps).filter { !$0.info.isMinimized && !$0.info.isFullScreen }
        }
        windows = snapshot.enumerated().map { index, item in
            let title = item.info.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return Candidate(
                id: "window:\(index)",
                bundleID: item.app.bundleID,
                appName: item.app.name,
                appPath: item.app.path,
                windowTitle: title.isEmpty ? nil : title,
                frame: item.info.frame,
                isOpen: true
            )
        }
        highlightedID = visibleRows.first?.id
        isLoading = false

        let items = await Task.detached(priority: .utility) {
            ThunderstormAppIndex.installedApplications()
        }.value
        let openBundles = Set(apps.map(\.bundleID))
        var seen = Set<String>()
        var candidates: [Candidate] = []
        for item in items {
            guard let bundleID = item.bundleIdentifier, !openBundles.contains(bundleID),
                  seen.insert(bundleID).inserted else { continue }
            candidates.append(Candidate(
                id: "app:\(bundleID)",
                bundleID: bundleID,
                appName: item.title,
                appPath: item.path,
                windowTitle: nil,
                frame: nil,
                isOpen: false
            ))
        }
        installed = candidates
    }

    /// The open windows matching what is typed, then the apps that are not
    /// open: the ones picked, and with something typed, the ones matching it.
    var visibleRows: [Candidate] {
        let typed = query.trimmingCharacters(in: .whitespaces)
        let openRows = typed.isEmpty ? windows : windows.filter {
            $0.appName.localizedCaseInsensitiveContains(typed)
                || ($0.windowTitle?.localizedCaseInsensitiveContains(typed) ?? false)
        }
        let pickedApps = installed.filter { picked.contains($0.id) }
        let matchingApps = typed.isEmpty ? [] : installed.filter {
            !picked.contains($0.id) && $0.appName.localizedCaseInsensitiveContains(typed)
        }
        return openRows + pickedApps + matchingApps.prefix(8)
    }

    override func queryDidChange(_ query: String) {
        let rows = visibleRows
        if let highlightedID, rows.contains(where: { $0.id == highlightedID }) { return }
        highlightedID = rows.first?.id
    }

    func moveHighlight(by step: Int) {
        let rows = visibleRows
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == highlightedID } ?? (step > 0 ? -1 : rows.count)
        highlightedID = rows[min(max(current + step, 0), rows.count - 1)].id
    }

    func toggle(_ id: String) {
        if let index = picked.firstIndex(of: id) {
            picked.remove(at: index)
        } else {
            picked.append(id)
        }
        problem = nil
    }

    /// ⌘↵: saves the workspace and enters it.
    func saveAndEnter() {
        let all = windows + installed
        let chosen = picked.compactMap { id in all.first { $0.id == id } }
        guard !chosen.isEmpty else {
            problem = String(localized: "Pick at least one window or app.")
            return
        }
        let displays = ThunderstormDisplays.current()
        var workspace = ThunderstormWorkspace(name: "", members: [])
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        workspace.name = trimmed.isEmpty ? ThunderstormWorkspaceStore.shared.nextName() : trimmed
        for candidate in chosen {
            let member = ThunderstormWorkspace.Member(
                bundleID: candidate.bundleID,
                appName: candidate.appName,
                appPath: candidate.appPath,
                windowTitle: candidate.windowTitle
            )
            workspace.members.append(member)
            if let frame = candidate.frame,
               let display = ThunderstormWindowGeometry.display(containing: frame, in: displays) {
                workspace.arrangedFrames[member.id] = ThunderstormUnitRect(frame, in: display.visibleFrame)
            }
        }
        ThunderstormWorkspaceStore.shared.save(workspace)
        ThunderstormWorkspaceScreens.enter(workspace.id, arrangement: .bestFit)
    }

    private var isEditingName: Bool {
        guard let window = NSApp.keyWindow, window.firstResponder is NSText else { return false }
        return (window as? ThunderstormPanel)?.isSearchFieldEditing != true
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == [.command], event.keyCode == 36 || event.keyCode == 76 {
            saveAndEnter()
            return true
        }
        guard !isEditingName else { return false }
        if ThunderstormKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) {
            moveHighlight(by: 1)
            return true
        }
        if ThunderstormKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) {
            moveHighlight(by: -1)
            return true
        }
        if (event.keyCode == 36 || event.keyCode == 76), modifiers.isEmpty, let id = highlightedID {
            toggle(id)
            return true
        }
        return false
    }

    override var primaryAction: ThunderstormMenuItem? {
        ThunderstormMenuItem(
            id: "workspace.save",
            title: String(localized: "Save and Enter"),
            symbolName: "checkmark.circle",
            shortcut: ["⌘", "↵"]
        ) { [weak self] in
            self?.saveAndEnter()
        }
    }

    override var actionsTitle: String? { name.isEmpty ? nil : name }

    override var actions: [ThunderstormMenuItem] {
        var items: [ThunderstormMenuItem] = []
        if let primary = primaryAction { items.append(primary) }
        if let id = highlightedID {
            let isPicked = picked.contains(id)
            items.append(ThunderstormMenuItem(
                id: "workspace.toggle",
                title: isPicked ? String(localized: "Leave Out") : String(localized: "Include"),
                symbolName: isPicked ? "circle" : "checkmark.circle",
                shortcut: ["↵"]
            ) { [weak self] in
                self?.toggle(id)
            })
        }
        return items
    }
}

private struct ThunderstormWorkspaceCreateView: View {
    @ObservedObject var screen: ThunderstormWorkspaceCreateScreen

    private typealias Style = ThunderstormStyle

    var body: some View {
        let rows = screen.visibleRows
        VStack(alignment: .leading, spacing: Style.Gap.snug) {
            HStack(spacing: Style.Gap.standard) {
                Text("Name")
                    .font(.system(size: Style.scaled(13)))
                    .foregroundStyle(Style.Ink.secondary)
                TextField(String(), text: $screen.name)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: Style.scaled(260))
                Spacer(minLength: 0)
                Text(verbatim: String(localized: "\(screen.picked.count) picked"))
                    .font(Style.Fonts.listAccessory)
                    .foregroundStyle(Style.Ink.tertiary)
                    .monospacedDigit()
            }
            .padding(.horizontal, Style.Gap.loose)
            .padding(.top, Style.Gap.tight)
            if let problem = screen.problem {
                Text(verbatim: problem)
                    .font(.system(size: Style.scaled(12), weight: .medium))
                    .foregroundStyle(.red)
                    .padding(.horizontal, Style.Gap.loose)
            }
            if screen.isLoading {
                ThunderstormEmptyResults(text: String(localized: "Looking for windows…"), isSearching: true)
            } else if rows.isEmpty {
                ThunderstormEmptyResults(text: String(localized: "No windows or apps match"), symbolName: "macwindow")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { candidate in
                                ThunderstormWorkspaceCandidateRow(
                                    candidate: candidate,
                                    isPicked: screen.picked.contains(candidate.id),
                                    isHighlighted: candidate.id == screen.highlightedID
                                )
                                .frame(height: ThunderstormLayout.resultsRowHeight)
                                .id(candidate.id)
                                .onTapGesture {
                                    screen.highlightedID = candidate.id
                                    screen.toggle(candidate.id)
                                }
                            }
                        }
                        .padding(.horizontal, Style.Gap.standard)
                        .padding(.bottom, Style.Metric.footerHeight)
                        .thunderstormSuppressesSystemScrollers()
                    }
                    .thunderstormEdgeDissolve()
                    .thunderstormSlimScrollbar()
                    .onChange(of: screen.highlightedID) { _, id in
                        guard let id else { return }
                        proxy.scrollTo(id)
                    }
                }
            }
        }
    }
}

private struct ThunderstormWorkspaceCandidateRow: View {
    let candidate: ThunderstormWorkspaceCreateScreen.Candidate
    let isPicked: Bool
    let isHighlighted: Bool

    @State private var hovered = false

    private typealias Style = ThunderstormStyle

    var body: some View {
        HStack(spacing: Style.Gap.relaxed) {
            Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                .font(.system(size: Style.scaled(15), weight: .medium))
                .foregroundStyle(isPicked ? Color.accentColor : Style.Ink.tertiary)
                .frame(width: Style.scaled(18))
            Image(nsImage: ThunderstormWindowAppIcons.icon(bundleID: candidate.bundleID, path: candidate.appPath))
                .resizable()
                .frame(width: Style.Metric.listIcon, height: Style.Metric.listIcon)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: candidate.windowTitle ?? candidate.appName)
                    .font(Style.Fonts.listTitle)
                    .foregroundStyle(Style.Ink.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: candidate.isOpen ? candidate.appName : String(localized: "Not open: starts when you enter"))
                    .font(Style.Fonts.listAccessory)
                    .foregroundStyle(Style.Ink.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Style.Gap.standard)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                .fill(isHighlighted ? Style.Ink.selectedRow : (hovered ? Style.Ink.hoveredRow : .clear))
        )
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(Text(verbatim: isPicked ? String(localized: "Included") : String(localized: "Left out")))
    }
}
