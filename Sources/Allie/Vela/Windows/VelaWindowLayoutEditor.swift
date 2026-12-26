import DroppyKit
//
//  ThunderstormWindowLayoutEditor.swift
//  Droppy
//
//  The window layout editor, a screen inside the launcher. A tab per
//  display (a display that is not connected keeps its tab), a live preview
//  of the display with every window's region, the windows in a list, and
//  for the chosen one: its region on a 3x3 grid (click a cell, Shift-click
//  to span to another), fine offsets per edge, the window title it matches,
//  what it opens when it is missing, and whether it comes to the front.
//  Changing a region shows it on the real display for a moment.
//
//  Keys: ↑ ↓ choose a window, Tab and ⇧Tab change display, ⌘⌫ removes the
//  window, ⌘T tries the layout without saving, ⌘↵ or ⌘S saves.
//

import AppKit
import Combine
import SwiftUI

@MainActor
enum ThunderstormWindowLayoutEditing {
    /// "Save Window Layout": the windows on screen now, in the editor.
    static func captureAndEdit() {
        guard ThunderstormWindowAccess.isGranted() else { return }
        Task { @MainActor in
            let layout = await ThunderstormWindowLayoutCapture.capture()
            present(ThunderstormWindowLayoutEditorScreen(draft: layout, isNew: true))
        }
    }

    static func edit(_ id: UUID) {
        guard let layout = ThunderstormWindowLayoutStore.shared.layout(id: id) else { return }
        present(ThunderstormWindowLayoutEditorScreen(draft: layout, isNew: false))
    }

    private static func present(_ screen: ThunderstormWindowLayoutEditorScreen) {
        let controller = ThunderstormWindowController.shared
        guard !controller.isVisible else {
            controller.push(screen)
            return
        }
        // Opened from outside the launcher (Settings, a hotkey): the panel
        // opens on the editor alone, and Save closes it again.
        screen.closesPanelWhenDone = true
        controller.showStandalone(key: "screen:" + screen.id) { _ in
            controller.palette.push(screen)
        }
    }
}

@MainActor
final class ThunderstormWindowLayoutEditorScreen: ThunderstormScreen {
    @Published var draft: ThunderstormWindowLayout
    @Published var displayID: String
    @Published var selectedSlotID: UUID?
    @Published var problem: String? = nil
    /// The window whose "Opens" names something that cannot be found, as the
    /// last Save found it; its field says so until it changes.
    @Published private(set) var opensProblemSlotID: UUID? = nil
    @Published private(set) var runningApps: [ThunderstormRunningApp] = []
    /// The displays connected while the editor is open.
    let connectedDisplays: [ThunderstormDisplay]
    let isNew: Bool
    var closesPanelWhenDone = false
    /// Where Shift-click on the grid spans from.
    private var anchorCell: (column: Int, row: Int)?

    init(draft: ThunderstormWindowLayout, isNew: Bool) {
        let displays = ThunderstormDisplays.current()
        var layout = draft
        // A tab for every connected display, kept or new.
        for display in displays where !layout.displays.contains(where: { $0.id == display.id }) {
            layout.displays.append(ThunderstormWindowLayout.Display(
                id: display.id,
                name: display.name,
                aspectRatio: Double(display.visibleFrame.width / max(display.visibleFrame.height, 1)),
                slots: []
            ))
        }
        let firstDisplay = layout.displays.first(where: { !$0.slots.isEmpty }) ?? layout.displays.first
        self.draft = layout
        displayID = firstDisplay?.id ?? ""
        selectedSlotID = firstDisplay?.slots.first?.id
        connectedDisplays = displays
        self.isNew = isNew
        super.init(
            id: "thunderstorm.windowLayoutEditor",
            title: isNew ? String(localized: "Save Window Layout") : String(localized: "Edit Window Layout"),
            symbolName: "rectangle.3.group"
        )
        var seen = Set<String>()
        var apps: [ThunderstormRunningApp] = []
        for app in ThunderstormWindowInventory.runningApps() where seen.insert(app.bundleID).inserted {
            apps.append(app)
        }
        runningApps = apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    override var usesSearchField: Bool { false }

    override func makeBody() -> AnyView {
        AnyView(ThunderstormWindowLayoutEditorView(screen: self))
    }

    override var actionsTitle: String? { draft.name.isEmpty ? nil : draft.name }

    override func willDisappear() {
        SnapPreviewWindow.shared.hidePreview()
    }

    // MARK: Reading

    var currentDisplay: ThunderstormWindowLayout.Display? {
        draft.displays.first { $0.id == displayID }
    }

    var currentSlots: [ThunderstormWindowLayout.Slot] {
        currentDisplay?.slots ?? []
    }

    var selectedSlot: ThunderstormWindowLayout.Slot? {
        guard let selectedSlotID else { return nil }
        return currentSlots.first { $0.id == selectedSlotID }
    }

    func connected(_ id: String) -> ThunderstormDisplay? {
        connectedDisplays.first { $0.id == id }
    }

    func tabTitle(_ display: ThunderstormWindowLayout.Display) -> String {
        connected(display.id) == nil
            ? String(localized: "\(display.name) (not connected)")
            : display.name
    }

    /// Where a slot puts its window on the current display, in its own
    /// coordinates, or nil while that display is not connected.
    func frame(of slot: ThunderstormWindowLayout.Slot) -> CGRect? {
        guard let display = connected(displayID) else { return nil }
        return slot.frame(in: display.visibleFrame, gap: ThunderstormWindowSettings.gap)
    }

    // MARK: Changing

    func select(_ slotID: UUID) {
        selectedSlotID = slotID
        anchorCell = nil
        previewSelectedOnScreen()
    }

    func moveSelection(by step: Int) {
        let slots = currentSlots
        guard !slots.isEmpty else { return }
        let current = slots.firstIndex { $0.id == selectedSlotID } ?? (step > 0 ? -1 : slots.count)
        select(slots[min(max(current + step, 0), slots.count - 1)].id)
    }

    func switchDisplay(by step: Int) {
        let displays = draft.displays
        guard displays.count > 1, let index = displays.firstIndex(where: { $0.id == displayID }) else { return }
        displayID = displays[(index + step + displays.count) % displays.count].id
        selectedSlotID = currentSlots.first?.id
        anchorCell = nil
    }

    func updateSelected(_ change: (inout ThunderstormWindowLayout.Slot) -> Void) {
        guard let selectedSlotID,
              let displayIndex = draft.displays.firstIndex(where: { $0.id == displayID }),
              let slotIndex = draft.displays[displayIndex].slots.firstIndex(where: { $0.id == selectedSlotID }) else { return }
        change(&draft.displays[displayIndex].slots[slotIndex])
    }

    /// A click on the grid: one cell, or with Shift, every cell from the
    /// last one clicked.
    func pickCell(column: Int, row: Int, extending: Bool) {
        let cell: ThunderstormWindowLayout.GridCell
        if extending, let anchorCell {
            cell = .spanning(from: anchorCell, to: (column: column, row: row))
        } else {
            cell = ThunderstormWindowLayout.GridCell(column: column, row: row, columnSpan: 1, rowSpan: 1)
            anchorCell = (column: column, row: row)
        }
        updateSelected {
            $0.cell = cell
            $0.offsets = ThunderstormWindowLayout.Offsets()
        }
        previewSelectedOnScreen()
    }

    func setOffsets(_ offsets: ThunderstormWindowLayout.Offsets) {
        updateSelected { $0.offsets = offsets }
        previewSelectedOnScreen()
    }

    func addWindow(bundleID: String, name: String, path: String?) {
        guard let displayIndex = draft.displays.firstIndex(where: { $0.id == displayID }) else { return }
        let slot = ThunderstormWindowLayout.Slot(
            bundleID: bundleID,
            appName: name,
            appPath: path,
            windowTitle: nil,
            cell: .full
        )
        draft.displays[displayIndex].slots.append(slot)
        select(slot.id)
    }

    /// Any app on the Mac, from an open panel.
    func addOtherApp() {
        guard let bundleID = ThunderstormQuicklinkApps.chooseApp(inLauncher: true) else { return }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        addWindow(bundleID: bundleID, name: ThunderstormQuicklinkApps.name(for: bundleID), path: url?.path)
    }

    func removeSelected() {
        guard let selectedSlotID,
              let displayIndex = draft.displays.firstIndex(where: { $0.id == displayID }) else { return }
        let slots = draft.displays[displayIndex].slots
        guard let index = slots.firstIndex(where: { $0.id == selectedSlotID }) else { return }
        draft.displays[displayIndex].slots.remove(at: index)
        if draft.frontSlotID == selectedSlotID { draft.frontSlotID = nil }
        let remaining = draft.displays[displayIndex].slots
        self.selectedSlotID = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id
        SnapPreviewWindow.shared.hidePreview()
    }

    /// Every window out, on every display.
    func startEmpty() {
        for index in draft.displays.indices {
            draft.displays[index].slots = []
        }
        draft.frontSlotID = nil
        selectedSlotID = nil
        SnapPreviewWindow.shared.hidePreview()
    }

    /// What the chosen window opens when it is missing: a quicklink's id, a
    /// link, a path, or nothing (Save trims it). Clears the "can't be found"
    /// problem Save reported for this window.
    func setOpens(_ value: String?) {
        updateSelected { $0.opens = value }
        if opensProblemSlotID != nil, opensProblemSlotID == selectedSlotID {
            opensProblemSlotID = nil
            problem = nil
        }
    }

    func toggleFront() {
        guard let selectedSlotID else { return }
        draft.frontSlotID = draft.frontSlotID == selectedSlotID ? nil : selectedSlotID
    }

    /// A file or folder for the chosen window to open.
    func chooseFileOrFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        let response = ThunderstormWindowController.shared.withLauncherBelowModalLevel { panel.runModal() }
        guard response == .OK, let url = panel.url else { return }
        let path = (url.path as NSString).abbreviatingWithTildeInPath
        setOpens(path)
    }

    /// The chosen window's region on the real display, for a moment.
    func previewSelectedOnScreen() {
        guard let slot = selectedSlot, let frame = frame(of: slot) else { return }
        SnapPreviewWindow.shared.showPreview(at: frame, duration: 1.2)
    }

    /// Puts the layout in place as it stands, without saving it.
    func tryLayout() {
        SnapPreviewWindow.shared.hidePreview()
        ThunderstormWindowLayoutRunner.run(cleaned())
    }

    // MARK: Saving

    private func cleaned() -> ThunderstormWindowLayout {
        var layout = draft
        layout.name = layout.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if layout.name.isEmpty { layout.name = ThunderstormWindowLayoutStore.shared.nextName() }
        // An empty tab for a display is not kept.
        layout.displays = layout.displays.filter { !$0.slots.isEmpty }
        for displayIndex in layout.displays.indices {
            for slotIndex in layout.displays[displayIndex].slots.indices {
                let opens = layout.displays[displayIndex].slots[slotIndex].opens?.trimmingCharacters(in: .whitespacesAndNewlines)
                layout.displays[displayIndex].slots[slotIndex].opens = (opens?.isEmpty ?? true) ? nil : opens
                let title = layout.displays[displayIndex].slots[slotIndex].windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
                layout.displays[displayIndex].slots[slotIndex].windowTitle = (title?.isEmpty ?? true) ? nil : title
            }
        }
        return layout
    }

    func save() {
        let layout = cleaned()
        guard layout.windowCount > 0 else {
            problem = String(localized: "Add a window to the layout.")
            return
        }
        // A window that opens something missing would do nothing when the
        // layout runs, without a word: the window is shown, with the reason.
        for display in layout.displays {
            for slot in display.slots {
                guard let opens = slot.opens, !ThunderstormWindowInventory.canOpen(opens) else { continue }
                displayID = display.id
                selectedSlotID = slot.id
                anchorCell = nil
                opensProblemSlotID = slot.id
                problem = String(localized: "\(slot.appName) opens something that can't be found.")
                return
            }
        }
        problem = nil
        opensProblemSlotID = nil
        ThunderstormWindowLayoutStore.shared.save(layout)
        SnapPreviewWindow.shared.hidePreview()
        ThunderstormStatus.success(isNew ? String(localized: "Layout saved") : String(localized: "Layout updated"))
        let controller = ThunderstormWindowController.shared
        if closesPanelWhenDone, controller.palette.screens.count <= 1 {
            controller.palette.pop()
            controller.close()
        } else {
            controller.palette.pop()
        }
    }

    // MARK: Keys

    /// A field of the editor holds the keyboard (not the launcher's own
    /// search field, which steps aside on this screen).
    private var isEditingText: Bool {
        guard let window = NSApp.keyWindow, window.firstResponder is NSText else { return false }
        return (window as? ThunderstormPanel)?.isSearchFieldEditing != true
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == [.command], event.keyCode == 36 || event.keyCode == 76 {
            save()
            return true
        }
        if ThunderstormKeyChord("s", [.command])?.matches(event) == true {
            save()
            return true
        }
        if event.keyCode == 48, modifiers.isEmpty || modifiers == [.shift] {
            if isEditingText {
                // Tab leaves the field; the next one changes display.
                NSApp.keyWindow?.makeFirstResponder(nil)
            } else {
                switchDisplay(by: modifiers.contains(.shift) ? -1 : 1)
            }
            return true
        }
        guard !isEditingText else { return false }
        if ThunderstormKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) {
            moveSelection(by: 1)
            return true
        }
        if ThunderstormKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) {
            moveSelection(by: -1)
            return true
        }
        if modifiers == [.command], event.keyCode == 51 || event.keyCode == 117 {
            removeSelected()
            return true
        }
        return false
    }

    override var primaryAction: ThunderstormMenuItem? {
        ThunderstormMenuItem(
            id: "windowLayout.save",
            title: String(localized: "Save"),
            symbolName: "checkmark.circle",
            shortcut: ["⌘", "↵"]
        ) { [weak self] in
            self?.save()
        }
    }

    override var actions: [ThunderstormMenuItem] {
        var items: [ThunderstormMenuItem] = []
        if let primary = primaryAction { items.append(primary) }
        items.append(ThunderstormMenuItem(
            id: "windowLayout.try",
            title: String(localized: "Try Layout"),
            symbolName: "play.rectangle",
            chord: ThunderstormKeyChord("t", [.command])
        ) { [weak self] in
            self?.tryLayout()
        })
        if selectedSlot != nil {
            let isFront = draft.frontSlotID == selectedSlotID
            items.append(ThunderstormMenuItem(
                id: "windowLayout.front",
                title: isFront ? String(localized: "Do Not Bring to Front") : String(localized: "Bring to Front"),
                symbolName: "square.stack.3d.up",
                startsSection: true
            ) { [weak self] in
                self?.toggleFront()
            })
            items.append(ThunderstormMenuItem(
                id: "windowLayout.remove",
                title: String(localized: "Remove Window"),
                symbolName: "minus.circle",
                chord: ThunderstormKeyChord(.delete, [.command]),
                isDestructive: true
            ) { [weak self] in
                self?.removeSelected()
            })
        }
        items.append(ThunderstormMenuItem(
            id: "windowLayout.empty",
            title: String(localized: "Start Empty"),
            symbolName: "rectangle.dashed",
            startsSection: true,
            isDestructive: true
        ) { [weak self] in
            self?.startEmpty()
        })
        return items
    }
}

// MARK: - Views

private struct ThunderstormWindowLayoutEditorView: View {
    @ObservedObject var screen: ThunderstormWindowLayoutEditorScreen

    private typealias Style = ThunderstormStyle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Style.Gap.relaxed) {
                if let problem = screen.problem {
                    Label {
                        Text(verbatim: problem)
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill")
                    }
                    .font(.system(size: Style.scaled(12), weight: .medium))
                    .foregroundStyle(.red)
                }
                ThunderstormEditorRow(title: String(localized: "Name")) {
                    TextField(String(), text: $screen.draft.name)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { screen.save() }
                }
                if screen.draft.displays.count > 1 {
                    ThunderstormEditorRow(title: String(localized: "Display")) {
                        Picker("", selection: $screen.displayID) {
                            ForEach(screen.draft.displays) { display in
                                Text(verbatim: screen.tabTitle(display)).tag(display.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }
                }
                ThunderstormEditorRow(title: String(localized: "Windows")) {
                    HStack(alignment: .top, spacing: Style.Gap.loose) {
                        ThunderstormWindowLayoutPreview(screen: screen)
                        windowList
                    }
                }
                if let slot = screen.selectedSlot {
                    ThunderstormWindowSlotEditor(screen: screen, slot: slot)
                }
            }
            .frame(maxWidth: ThunderstormEditorRow<EmptyView>.labelWidth + Style.scaled(500))
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Style.Gap.wide)
            .padding(.top, Style.Gap.loose)
            .padding(.bottom, Style.Metric.footerHeight + Style.Gap.standard)
        }
        .scrollIndicators(.hidden)
    }

    private var windowList: some View {
        VStack(alignment: .leading, spacing: Style.Gap.hair) {
            if screen.currentSlots.isEmpty {
                Text("No windows on this display yet.")
                    .font(.system(size: Style.scaled(12)))
                    .foregroundStyle(Style.Ink.tertiary)
                    .padding(.vertical, Style.Gap.snug)
            }
            ForEach(screen.currentSlots) { slot in
                ThunderstormWindowSlotRow(
                    slot: slot,
                    isSelected: slot.id == screen.selectedSlotID,
                    isFront: slot.id == screen.draft.frontSlotID
                )
                .onTapGesture { screen.select(slot.id) }
                .accessibilityAction { screen.select(slot.id) }
            }
            Menu {
                ForEach(screen.runningApps, id: \.bundleID) { app in
                    Button(app.name) {
                        screen.addWindow(bundleID: app.bundleID, name: app.name, path: app.path)
                    }
                }
                Divider()
                Button(String(localized: "Other…")) {
                    screen.addOtherApp()
                }
            } label: {
                Label(String(localized: "Add Window"), systemImage: "plus")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.top, Style.Gap.tight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The current display with every window's region, the chosen one lit.
private struct ThunderstormWindowLayoutPreview: View {
    @ObservedObject var screen: ThunderstormWindowLayoutEditorScreen

    private typealias Style = ThunderstormStyle

    private var width: CGFloat { Style.scaled(220) }

    private var height: CGFloat {
        let aspect = CGFloat(screen.currentDisplay?.aspectRatio ?? 1.6)
        return min(max(width / max(aspect, 0.3), Style.scaled(90)), Style.scaled(220))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Style.Corner.thumbnail, style: .continuous)
                .fill(Style.Ink.controlFill)
            ForEach(screen.currentSlots) { slot in
                let rect = previewRect(slot)
                let isSelected = slot.id == screen.selectedSlotID
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.35) : Style.Ink.selectedRow)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(isSelected ? Color.accentColor : Style.Ink.outline, lineWidth: 1)
                    )
                    .overlay(
                        Image(nsImage: ThunderstormWindowAppIcons.icon(bundleID: slot.bundleID, path: slot.appPath))
                            .resizable()
                            .frame(width: max(min(18, rect.width - 4), 0), height: max(min(18, rect.height - 4), 0))
                            .opacity(rect.width > 10 && rect.height > 10 ? 1 : 0)
                    )
                    .frame(width: max(rect.width, 2), height: max(rect.height, 2))
                    .offset(x: rect.minX, y: rect.minY)
                    .onTapGesture { screen.select(slot.id) }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: Style.Corner.thumbnail, style: .continuous))
        // A picture of the list beside it, which names and selects every
        // window: VoiceOver reads the list, not the picture twice.
        .accessibilityHidden(true)
    }

    /// The slot's region in the preview: its real frame, scaled, while the
    /// display is connected; its grid cells otherwise.
    private func previewRect(_ slot: ThunderstormWindowLayout.Slot) -> CGRect {
        let box = CGRect(x: 0, y: 0, width: width, height: height)
        if let display = screen.connected(screen.displayID), let frame = screen.frame(of: slot) {
            let area = display.visibleFrame
            let unit = ThunderstormUnitRect(frame, in: area)
            return unit.rect(in: box).insetBy(dx: 1, dy: 1)
        }
        return slot.cell.unitRect.rect(in: box).insetBy(dx: 1.5, dy: 1.5)
    }
}

private struct ThunderstormWindowSlotRow: View {
    let slot: ThunderstormWindowLayout.Slot
    let isSelected: Bool
    let isFront: Bool

    @State private var hovered = false

    private typealias Style = ThunderstormStyle

    var body: some View {
        HStack(spacing: Style.Gap.standard) {
            Image(nsImage: ThunderstormWindowAppIcons.icon(bundleID: slot.bundleID, path: slot.appPath))
                .resizable()
                .frame(width: Style.scaled(18), height: Style.scaled(18))
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: slot.appName)
                    .font(.system(size: Style.scaled(12), weight: .medium))
                    .foregroundStyle(Style.Ink.primary)
                    .lineLimit(1)
                Text(verbatim: slot.windowTitle ?? String(localized: "Any window"))
                    .font(.system(size: Style.scaled(11)))
                    .foregroundStyle(Style.Ink.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Style.Gap.tight)
            if isFront {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: Style.scaled(10), weight: .semibold))
                    .foregroundStyle(Style.Ink.secondary)
                    .help(String(localized: "Comes to the front"))
                    .accessibilityLabel(Text("Comes to the front"))
            }
        }
        .padding(.horizontal, Style.Gap.snug)
        .padding(.vertical, Style.Gap.tight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.thumbnail, style: .continuous)
                .fill(isSelected ? Style.Ink.selectedRow : (hovered ? Style.Ink.hoveredRow : .clear))
        )
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }
}

/// The chosen window's region, offsets, title, what it opens, and whether
/// it comes to the front.
private struct ThunderstormWindowSlotEditor: View {
    @ObservedObject var screen: ThunderstormWindowLayoutEditorScreen
    let slot: ThunderstormWindowLayout.Slot

    @ObservedObject private var quicklinks = ThunderstormQuicklinkStore.shared

    private typealias Style = ThunderstormStyle

    var body: some View {
        VStack(alignment: .leading, spacing: Style.Gap.relaxed) {
            ThunderstormEditorRow(title: String(localized: "Region")) {
                VStack(alignment: .leading, spacing: Style.Gap.snug) {
                    grid
                    Text("Click a cell, or Shift-click to span to another.")
                        .font(.system(size: Style.scaled(11)))
                        .foregroundStyle(Style.Ink.tertiary)
                }
            }
            ThunderstormEditorRow(title: String(localized: "Fine offsets")) {
                HStack(spacing: Style.Gap.standard) {
                    offsetField(String(localized: "Left"), \.left)
                    offsetField(String(localized: "Top"), \.top)
                    offsetField(String(localized: "Right"), \.right)
                    offsetField(String(localized: "Bottom"), \.bottom)
                }
            }
            ThunderstormEditorRow(title: String(localized: "Window title")) {
                TextField(String(), text: titleBinding, prompt: Text("Any window"))
                    .textFieldStyle(.roundedBorder)
            }
            ThunderstormEditorRow(title: String(localized: "Opens")) {
                VStack(alignment: .leading, spacing: Style.Gap.hair) {
                    HStack(spacing: Style.Gap.snug) {
                        if let opens = slot.opens, opens.hasPrefix("quicklink:") {
                            quicklinkToken(opens)
                        } else {
                            TextField(String(), text: opensBinding, prompt: Text("A file, folder or link, when missing"))
                                .textFieldStyle(.roundedBorder)
                        }
                        Menu {
                            Button(String(localized: "File or Folder…")) {
                                screen.chooseFileOrFolder()
                            }
                            if !quicklinks.quicklinks.isEmpty {
                                Divider()
                                ForEach(quicklinks.quicklinks) { quicklink in
                                    Button(quicklink.name) {
                                        screen.setOpens(quicklink.commandID)
                                    }
                                }
                            }
                        } label: {
                            Text("Choose…")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                    if screen.opensProblemSlotID == slot.id {
                        Label {
                            Text("Not found")
                        } icon: {
                            Image(systemName: "exclamationmark.circle.fill")
                        }
                        .font(.system(size: Style.scaled(11), weight: .medium))
                        .foregroundStyle(.red)
                    }
                }
            }
            ThunderstormEditorRow(title: "") {
                Toggle(String(localized: "Bring to front"), isOn: frontBinding)
                    .toggleStyle(.checkbox)
            }
        }
    }

    private var grid: some View {
        VStack(spacing: Style.Gap.hair) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: Style.Gap.hair) {
                    ForEach(0..<3, id: \.self) { column in
                        let isOn = slot.cell.contains(column: column, row: row)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(isOn ? Color.accentColor.opacity(0.75) : Style.Ink.controlFill)
                            .frame(width: Style.scaled(34), height: Style.scaled(22))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                screen.pickCell(
                                    column: column,
                                    row: row,
                                    extending: NSEvent.modifierFlags.contains(.shift)
                                )
                            }
                            // A button per cell for VoiceOver, with the
                            // Shift-click span as a named action.
                            .accessibilityElement()
                            .accessibilityLabel(Text("Column \(column + 1), row \(row + 1)"))
                            .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : [.isButton])
                            .accessibilityAction {
                                screen.pickCell(column: column, row: row, extending: false)
                            }
                            .accessibilityAction(named: Text("Extend selection")) {
                                screen.pickCell(column: column, row: row, extending: true)
                            }
                    }
                }
            }
        }
    }

    private func offsetField(_ title: String, _ edge: WritableKeyPath<ThunderstormWindowLayout.Offsets, Double>) -> some View {
        let binding = Binding<Double>(
            get: { slot.offsets[keyPath: edge] },
            set: { value in
                var offsets = slot.offsets
                offsets[keyPath: edge] = min(max(value.rounded(), -2000), 2000)
                screen.setOffsets(offsets)
            }
        )
        return VStack(alignment: .leading, spacing: Style.Gap.hair) {
            Text(verbatim: title)
                .font(.system(size: Style.scaled(10)))
                .foregroundStyle(Style.Ink.tertiary)
            HStack(spacing: 2) {
                TextField(String(), value: binding, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: Style.scaled(52))
                Stepper(String(), value: binding, step: 4)
                    .labelsHidden()
            }
        }
    }

    private var titleBinding: Binding<String> {
        Binding(
            get: { slot.windowTitle ?? "" },
            set: { value in screen.updateSelected { $0.windowTitle = value.isEmpty ? nil : value } }
        )
    }

    /// A path or link as typed. A quicklink is never shown here: it is a
    /// token (`quicklinkToken`), so a key typed over its name cannot turn it
    /// into dead text.
    private var opensBinding: Binding<String> {
        Binding(
            get: { slot.opens ?? "" },
            set: { value in screen.setOpens(value.isEmpty ? nil : value) }
        )
    }

    /// A chosen quicklink, as a token: its name, and a button that clears it
    /// so a path or link can be typed instead.
    private func quicklinkToken(_ opens: String) -> some View {
        let name = ThunderstormQuicklinkStore.shared.quicklink(forCommandID: opens)?.name
        return HStack(spacing: Style.Gap.hair) {
            Image(systemName: "link")
                .font(.system(size: Style.scaled(10), weight: .semibold))
                .foregroundStyle(Style.Ink.secondary)
            Text(verbatim: name ?? String(localized: "Not found"))
                .font(Style.Fonts.chip)
                .foregroundStyle(name == nil ? Style.Ink.tertiary : Style.Ink.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Button {
                screen.setOpens(nil)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: Style.scaled(11)))
                    .foregroundStyle(Style.Ink.tertiary)
            }
            .buttonStyle(.plain)
            .help(String(localized: "Clear"))
            .accessibilityLabel(Text("Clear"))
        }
        .padding(.leading, Style.Gap.snug)
        .padding(.trailing, Style.Gap.hair)
        .padding(.vertical, Style.Gap.hair)
        .background(Capsule().fill(Style.Ink.controlFill))
        .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: name ?? String(localized: "Not found")))
    }

    private var frontBinding: Binding<Bool> {
        Binding(
            get: { screen.draft.frontSlotID == slot.id },
            set: { on in
                if on {
                    screen.draft.frontSlotID = slot.id
                } else if screen.draft.frontSlotID == slot.id {
                    screen.draft.frontSlotID = nil
                }
            }
        )
    }
}
