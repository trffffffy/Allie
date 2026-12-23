import DroppyKit
//
//  ThunderstormWindowSwitcherScreen.swift
//  Droppy
//
//  "Switch Windows": every window on the Mac, the app you used last first,
//  minimized windows last. The search field filters by a window's title or
//  its app's name.
//
//  Keys: ↑ ↓ (⌃N ⌃P) move, ↵ switches to the window, ⌘M minimizes it or
//  brings it back, ⇧⌘W closes it, ⌘H hides its app, ⌃⇧Q quits its app
//  (asked first), ⌘R reads the windows again.
//
//  Its own hotkey (Settings, Shortcuts, Thunderstorm) opens it with the
//  window behind the current one highlighted, as the app switcher does, so
//  Return goes back to where you were. Pressed again while it is up, the
//  hotkey moves to the next window, and with ⇧ added to the previous one.
//  Hold the hotkey's modifiers and press its key again and again to cycle:
//  letting go switches to the highlighted window. A single press and let
//  go leaves the switcher open to search.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class ThunderstormWindowSwitcherScreen: ThunderstormScreen {
    static let screenID = "thunderstorm.windowSwitcher"

    @Published private(set) var windows: [ThunderstormSwitcherWindow] = []
    @Published private(set) var isReading = true
    @Published private(set) var needsAccessibility = false
    @Published var selectedID: String?

    /// The highlight was moved by hand (keys, the hotkey, the pointer): a
    /// read that lands later keeps it.
    private var hasMovedSelection = false
    /// Hotkey presses that arrived before the first read did.
    private var pendingSteps = 0
    /// The hotkey's modifiers were let go before the first read did.
    private var switchesWhenRead = false

    init() {
        super.init(
            id: Self.screenID,
            title: String(localized: "Switch Windows"),
            symbolName: "macwindow.on.rectangle",
            searchPlaceholder: String(localized: "Search windows…")
        )
    }

    // MARK: From the hotkey

    /// The switcher's entry ran (its hotkey, a link): pressed while it is up,
    /// the next window; otherwise the switcher opens on its own.
    static func run(entryID: String, _ run: ThunderstormEntryRun) {
        let controller = ThunderstormWindowController.shared
        let cycle = ThunderstormWindowSwitcherCycle.shared
        if controller.isVisible, !controller.isClosing,
           let screen = controller.palette.topScreen as? ThunderstormWindowSwitcherScreen {
            screen.step(by: 1, wraps: true)
            cycle.noteRepeat()
            return
        }
        controller.toggleStandaloneScreen(id: screenID)
        guard controller.isVisible, !controller.isClosing else { return }
        if !run.standalone {
            controller.palette.clearStandalone()
        }
        if let text = run.fallbackText, !text.isEmpty,
           let screen = controller.palette.topScreen as? ThunderstormWindowSwitcherScreen {
            screen.query = text
        }
        cycle.begin(hotkey: run.origin == .hotkey ? ThunderstormEntryStore.shared.hotkey(for: entryID) : nil)
    }

    // MARK: The list

    /// The windows the search field lets through, in the switcher's order.
    var items: [ThunderstormSwitcherWindow] {
        let needle = ThunderstormStringUtilities.normalized(query)
        guard !needle.isEmpty else { return windows }
        let words = needle.split(separator: " ").map(String.init)
        return windows.filter { window in
            let haystack = ThunderstormStringUtilities.normalized(window.displayTitle + " " + window.appName)
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    var current: ThunderstormSwitcherWindow? {
        let items = self.items
        return items.first { $0.id == selectedID } ?? items.first
    }

    override func didAppear() {
        reload()
    }

    override func willDisappear() {
        ThunderstormWindowSwitcherCycle.shared.cancel()
    }

    override func queryDidChange(_ query: String) {
        hasMovedSelection = false
        selectedID = startingID(in: items)
    }

    /// Reads the windows again, asking for Accessibility the first time.
    func reload() {
        guard ThunderstormNavigationAccess.request(
            because: String(localized: "Allie needs Accessibility access to list and switch windows.")
        ) else {
            needsAccessibility = true
            isReading = false
            return
        }
        needsAccessibility = false
        ThunderstormNavigationSettings.windowSwitcherWasUsed = true
        let inventory = ThunderstormWindowSwitcherInventory.shared
        // A read from the moment the launcher opened is good enough to show
        // while this one runs.
        if windows.isEmpty, let readAt = inventory.latestAt, Date().timeIntervalSince(readAt) < 2 {
            apply(inventory.latest, isFinal: false)
        }
        Task { [weak self] in
            let windows = await ThunderstormWindowSwitcherInventory.shared.refresh()
            self?.apply(windows, isFinal: true)
        }
    }

    private func apply(_ windows: [ThunderstormSwitcherWindow], isFinal: Bool) {
        self.windows = windows
        if isFinal { isReading = false }
        let items = self.items
        if hasMovedSelection, let selectedID, items.contains(where: { $0.id == selectedID }) {
            return
        }
        selectedID = startingID(in: items)
        guard !items.isEmpty else { return }
        if pendingSteps != 0 {
            let steps = pendingSteps
            pendingSteps = 0
            step(by: steps, wraps: true)
        }
        if switchesWhenRead {
            switchesWhenRead = false
            activateSelection()
        }
    }

    /// Before anything is typed the highlight starts on the window behind
    /// the one in front, as the app switcher does: Return goes back. When
    /// the first row is not the window in front (its app has none here),
    /// it starts on the first row.
    private func startingID(in items: [ThunderstormSwitcherWindow]) -> String? {
        if query.isEmpty, items.count > 1,
           let front = items.first, !front.isMinimized, !front.isOnOtherSpace,
           front.pid == ThunderstormWindowSwitcherInventory.shared.frontPID {
            return items[1].id
        }
        return items.first?.id
    }

    func step(by delta: Int, wraps: Bool) {
        let items = self.items
        guard !items.isEmpty else {
            if isReading { pendingSteps += delta }
            return
        }
        hasMovedSelection = true
        let index = current.flatMap { current in items.firstIndex { $0.id == current.id } } ?? 0
        var next = index + delta
        if wraps {
            next = ((next % items.count) + items.count) % items.count
        } else {
            next = min(max(next, 0), items.count - 1)
        }
        selectedID = items[next].id
    }

    func select(_ window: ThunderstormSwitcherWindow) {
        hasMovedSelection = true
        selectedID = window.id
    }

    // MARK: Switching

    /// Switches to the highlighted window (the hotkey's modifiers let go).
    func activateSelection() {
        guard let window = current else {
            if isReading { switchesWhenRead = true }
            return
        }
        switchTo(window)
    }

    func switchTo(_ window: ThunderstormSwitcherWindow) {
        ThunderstormWindowSwitcherCycle.shared.cancel()
        ThunderstormWindowSwitching.switchTo(window) { [weak self] switched in
            guard !switched, let self else { return }
            self.windows = ThunderstormWindowSwitcherInventory.shared.latest
            self.selectedID = self.startingID(in: self.items)
        }
    }

    /// After a change to a window (minimized, closed, hidden), read again
    /// once the app has caught up.
    private func reloadSoon() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self else { return }
            let windows = await ThunderstormWindowSwitcherInventory.shared.refresh()
            self.apply(windows, isFinal: true)
        }
    }

    // MARK: Keys

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if ThunderstormKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) {
            step(by: 1, wraps: false)
            return true
        }
        if ThunderstormKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) {
            step(by: -1, wraps: false)
            return true
        }
        if ThunderstormWindowSwitcherCycle.isReverseHotkey(event) {
            step(by: -1, wraps: true)
            ThunderstormWindowSwitcherCycle.shared.noteRepeat()
            return true
        }
        return false
    }

    // MARK: Actions

    override var actionsTitle: String? { current?.displayTitle }

    override var primaryAction: ThunderstormMenuItem? {
        if needsAccessibility {
            return ThunderstormMenuItem(
                id: "open",
                title: String(localized: "Open Accessibility Settings"),
                symbolName: "lock.shield",
                shortcut: ["↵"]
            ) {
                ThunderstormNavigationAccess.openSettings()
            }
        }
        guard let window = current else { return nil }
        return ThunderstormMenuItem(
            id: "open",
            title: String(localized: "Switch to Window"),
            symbolName: "macwindow",
            shortcut: ["↵"]
        ) { [weak self] in
            self?.switchTo(window)
        }
    }

    override var actions: [ThunderstormMenuItem] {
        guard let window = current else { return primaryAction.map { [$0] } ?? [] }
        var items: [ThunderstormMenuItem] = []
        if let primary = primaryAction { items.append(primary) }
        items.append(ThunderstormMenuItem(
            id: "windows.minimize",
            title: window.isMinimized ? String(localized: "Show Window") : String(localized: "Minimize Window"),
            symbolName: window.isMinimized ? "macwindow" : "minus.rectangle",
            startsSection: true,
            chord: ThunderstormKeyChord("m", [.command])
        ) { [weak self] in
            Task { @MainActor in
                await ThunderstormWindowSwitching.setMinimized(window, !window.isMinimized)
                self?.reloadSoon()
            }
        })
        items.append(ThunderstormMenuItem(
            id: "windows.close",
            title: String(localized: "Close Window"),
            symbolName: "xmark.rectangle",
            chord: ThunderstormKeyChord("w", [.command, .shift])
        ) { [weak self] in
            Task { @MainActor in
                if await ThunderstormWindowSwitching.close(window) {
                    self?.reloadSoon()
                } else {
                    ThunderstormStatus.neutral(String(localized: "This window has no close button."))
                }
            }
        })
        items.append(ThunderstormMenuItem(
            id: "windows.hideApp",
            title: String(localized: "Hide \(window.appName)"),
            symbolName: "eye.slash",
            chord: ThunderstormKeyChord("h", [.command])
        ) { [weak self] in
            NSRunningApplication(processIdentifier: window.pid)?.hide()
            self?.reloadSoon()
        })
        items.append(ThunderstormMenuItem(
            id: "windows.reload",
            title: String(localized: "Read Windows Again"),
            symbolName: "arrow.clockwise",
            chord: ThunderstormKeyChord("r", [.command])
        ) { [weak self] in
            self?.reload()
        })
        items.append(ThunderstormMenuItem(
            id: "quit",
            title: String(localized: "Quit \(window.appName)…"),
            symbolName: "xmark.app",
            startsSection: true,
            isDestructive: true
        ) { [weak self] in
            self?.confirmQuit(window)
        })
        return items
    }

    private func confirmQuit(_ window: ThunderstormSwitcherWindow) {
        let pid = window.pid
        ThunderstormConfirmation.ask(ThunderstormConfirmationQuestion(
            title: String(localized: "Quit \(window.appName)?"),
            message: String(localized: "The app asks about unsaved changes first."),
            actionTitle: String(localized: "Quit"),
            isDestructive: true,
            symbolName: "xmark.app"
        )) { [weak self] in
            NSRunningApplication(processIdentifier: pid)?.terminate()
            self?.reloadSoon()
        }
    }

    override func makeBody() -> AnyView {
        AnyView(ThunderstormWindowSwitcherView(screen: self))
    }
}

// MARK: - Holding the hotkey

/// Hold the switcher hotkey's modifiers and press its key again to cycle,
/// let go to switch, like the app switcher. Hears the modifiers with a
/// flagsChanged monitor only while a cycle is held, local for Droppy's own
/// panel and global for the moment before Droppy is in front (macOS hands
/// that one over only with Accessibility, which the switcher has).
@MainActor
final class ThunderstormWindowSwitcherCycle {
    static let shared = ThunderstormWindowSwitcherCycle()

    private static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    private var held: NSEvent.ModifierFlags = []
    private var hasCycled = false
    private var globalMonitor: Any?
    private var localMonitor: Any?

    private init() {}

    /// The switcher just opened from `hotkey`. Starts listening when its
    /// modifiers are still down.
    func begin(hotkey: SavedShortcut?) {
        cancel()
        guard let hotkey, !hotkey.isDoubleTap, hotkey.mouseButton == nil else { return }
        let required = NSEvent.ModifierFlags(rawValue: hotkey.modifiers).intersection(Self.relevantModifiers)
        guard !required.isEmpty, NSEvent.modifierFlags.intersection(required) == required else { return }
        held = required
        hasCycled = false
        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: .flagsChanged,
            handler: NotchWindowController.makeMainThreadEventMonitorHandler { event in
                ThunderstormWindowSwitcherCycle.shared.modifiersChanged(event.modifierFlags)
            }
        )
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: .flagsChanged,
            handler: NotchWindowController.makeMainThreadLocalEventMonitorHandler { event in
                ThunderstormWindowSwitcherCycle.shared.modifiersChanged(event.modifierFlags)
                return event
            }
        )
    }

    /// The hotkey was pressed again while the switcher is up.
    func noteRepeat() {
        guard !held.isEmpty else { return }
        hasCycled = true
    }

    func cancel() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        held = []
        hasCycled = false
    }

    private func modifiersChanged(_ flags: NSEvent.ModifierFlags) {
        guard !held.isEmpty, !flags.contains(held) else { return }
        let switches = hasCycled
        cancel()
        guard switches else { return }
        let controller = ThunderstormWindowController.shared
        guard controller.isVisible, !controller.isClosing,
              let screen = controller.palette.topScreen as? ThunderstormWindowSwitcherScreen else { return }
        screen.activateSelection()
    }

    /// The switcher's hotkey with ⇧ added, which goes back a window. Only
    /// for a hotkey that has no ⇧ of its own.
    static func isReverseHotkey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let entryID = ThunderstormEntryID.command(ThunderstormWindowSwitcherProvider.switcherCommandID)
        guard let hotkey = ThunderstormEntryStore.shared.hotkey(for: entryID),
              !hotkey.isDoubleTap, hotkey.mouseButton == nil,
              Int(event.keyCode) == hotkey.keyCode else { return false }
        let base = NSEvent.ModifierFlags(rawValue: hotkey.modifiers).intersection(relevantModifiers)
        guard !base.contains(.shift) else { return false }
        return event.modifierFlags.intersection(relevantModifiers) == base.union(.shift)
    }
}

// MARK: - The view

private struct ThunderstormWindowSwitcherView: View {
    @ObservedObject var screen: ThunderstormWindowSwitcherScreen

    private typealias Style = ThunderstormStyle

    var body: some View {
        let items = screen.items
        let current = screen.current
        if screen.needsAccessibility {
            ThunderstormEmptyResults(
                text: String(localized: "Vela needs Accessibility to see your windows."),
                symbolName: "lock.shield"
            )
            .padding(.bottom, Style.Metric.footerHeight)
        } else if items.isEmpty {
            ThunderstormEmptyResults(
                text: emptyText,
                isSearching: screen.isReading && screen.windows.isEmpty,
                symbolName: "macwindow"
            )
            .padding(.bottom, Style.Metric.footerHeight)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { window in
                            ThunderstormWindowSwitcherRow(window: window, isSelected: window.id == current?.id)
                                .equatable()
                                .id(window.id)
                                .onTapGesture(count: 2) { screen.switchTo(window) }
                                .simultaneousGesture(TapGesture().onEnded { screen.select(window) })
                        }
                    }
                    .padding(.horizontal, Style.Gap.standard)
                    .padding(.top, Style.Gap.tight)
                    .padding(.bottom, Style.Metric.footerHeight + Style.Gap.standard)
                }
                .scrollIndicators(.hidden)
                .onChange(of: screen.selectedID) { _, id in
                    guard let id else { return }
                    proxy.scrollTo(id)
                }
            }
        }
    }

    private var emptyText: String {
        if screen.isReading { return String(localized: "Reading windows…") }
        if screen.windows.isEmpty { return String(localized: "No open windows.") }
        return String(localized: "No windows match.")
    }
}

/// Equatable, so a selection step redraws the two rows it moves between.
private struct ThunderstormWindowSwitcherRow: View, Equatable {
    let window: ThunderstormSwitcherWindow
    let isSelected: Bool

    @State private var hovered = false

    private typealias Style = ThunderstormStyle

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.window == rhs.window && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        HStack(spacing: Style.Gap.relaxed) {
            Image(nsImage: ThunderstormWindowAppIcons.icon(bundleID: window.bundleID, path: window.appPath))
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: Style.Metric.listIcon, height: Style.Metric.listIcon)
                .opacity(window.isMinimized || window.isAppHidden ? 0.55 : 1)

            Text(verbatim: window.displayTitle)
                .font(Style.Fonts.listTitle)
                .foregroundStyle(Style.Ink.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)

            if !window.title.isEmpty {
                Text(verbatim: window.appName)
                    .font(Style.Fonts.listTitle)
                    .foregroundStyle(Style.Ink.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: Style.Gap.standard)

            if let label = window.stateLabel {
                Text(verbatim: label)
                    .font(Style.Fonts.listAccessory)
                    .foregroundStyle(Style.Ink.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, Style.Gap.standard)
        .padding(.vertical, Style.Gap.snug)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: ThunderstormLayout.resultsRowHeight)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                .fill(isSelected ? Style.Ink.selectedRow : (hovered ? Style.Ink.hoveredRow : Color.clear))
        )
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
