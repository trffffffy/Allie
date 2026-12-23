import DroppyKit
//
//  ThunderstormWindowSwitcher.swift
//  Droppy
//
//  Every window on the Mac, for the window switcher (Switch Windows) and
//  for the rows root search finds by a window's title or its app's name.
//
//  What can be reached with public API only, through Accessibility and never
//  Screen Recording:
//
//  - every standard window of every app on the current Space, front to back
//    within its app, full-screen and hidden apps' windows included;
//  - minimized windows, listed last;
//  - windows on other Spaces once Droppy has seen them: Accessibility only
//    lists the current Space's windows, but a window it listed before stays
//    reachable after its Space is left. Once the switcher has been used,
//    each Space's windows are noted as the Space is visited. A window on a
//    Space not visited since Droppy started stays out of the list; finding
//    it without a visit would take private API.
//
//  Apps are ordered by when they were last in front (watched while Droppy
//  runs, seeded by the on-screen stacking order), so the app you were just
//  in comes first. Switching to a window un-minimizes it, unhides its app,
//  raises it and activates the app; macOS then moves to that window's
//  Space through its own setting, "When switching to an application, switch
//  to a Space with open windows for the application", which is on unless
//  someone turned it off.
//

import AppKit
import Foundation

/// One window the switcher lists.
struct ThunderstormSwitcherWindow: Identifiable, Hashable, Sendable {
    let window: WindowSnapWindow
    let appName: String
    let bundleID: String
    let appPath: String?
    let title: String
    let isMinimized: Bool
    let isFullScreen: Bool
    let isAppHidden: Bool
    /// Listed on an earlier read and still open, but not listed now: on a
    /// Space other than the current one.
    let isOnOtherSpace: Bool

    var pid: pid_t { window.pid }

    /// Stable for as long as the window is open.
    var id: String { "\(window.pid)-\(CFHash(window.element))" }

    /// The window's title, or its app's name for a window without one.
    var displayTitle: String { title.isEmpty ? appName : title }

    /// What sets the window apart, shown after its app's name.
    var stateLabel: String? {
        if isMinimized { return String(localized: "Minimized") }
        if isOnOtherSpace { return String(localized: "Other Space") }
        if isAppHidden { return String(localized: "Hidden") }
        if isFullScreen { return String(localized: "Full Screen") }
        return nil
    }
}

// MARK: - Reading the windows

@MainActor
final class ThunderstormWindowSwitcherInventory {
    static let shared = ThunderstormWindowSwitcherInventory()

    /// The last read, in the switcher's order.
    private(set) var latest: [ThunderstormSwitcherWindow] = []
    private(set) var latestAt: Date?

    /// The app that was in front last, Droppy aside: the one the launcher
    /// opened over.
    var frontPID: pid_t? { recentPIDs.first }

    /// Apps by when they were last in front, most recent first. Droppy
    /// itself is left out, so the app the launcher opened over leads.
    private var recentPIDs: [pid_t] = []
    /// Windows listed on earlier reads, with when they were last listed.
    private var seen: [WindowSnapWindow: Date] = [:]
    private var observers: [NSObjectProtocol] = []
    /// The read under way, the quality of service it runs at, and its place
    /// in start order (`readCount`).
    private var inFlight: (task: Task<[ThunderstormSwitcherWindow], Never>, qos: DispatchQoS, number: Int)?
    /// Reads started so far: each read's number.
    private var readCount = 0
    /// The newest read that has landed. A read started before it and landing
    /// after it is older and never puts its windows back.
    private var newestLandedRead = 0
    private var spaceScan: Task<Void, Never>?

    private static let recentLimit = 64
    private static let seenLimit = 400
    /// A window not listed for this long is forgotten.
    private static let seenLifetime: TimeInterval = 12 * 60 * 60

    private init() {}

    func start() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            withMainThreadIsolation {
                guard let pid else { return }
                ThunderstormWindowSwitcherInventory.shared.noteActivated(pid)
            }
        })
        observers.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            withMainThreadIsolation {
                guard let pid else { return }
                ThunderstormWindowSwitcherInventory.shared.forget(pid: pid)
            }
        })
        observers.append(center.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                ThunderstormWindowSwitcherInventory.shared.scheduleSpaceScan()
            }
        })
        if let front = NSWorkspace.shared.frontmostApplication {
            noteActivated(front.processIdentifier)
        }
    }

    /// How recent a read the launcher's rows make do with.
    private static let launcherReadFreshness: TimeInterval = 5

    /// The launcher has arrived: read the windows for root search's rows,
    /// when Accessibility is already granted (never asked here) and the
    /// library's results are on. A read under way, or one from the last
    /// few seconds, already answers; this one is nobody's wait, so it runs
    /// below what the user asks for.
    func prefetchForLauncher() {
        guard inFlight == nil else { return }
        if let latestAt, Date().timeIntervalSince(latestAt) < Self.launcherReadFreshness { return }
        guard ThunderstormSearchSources.shared.isEnabled(.library), AXIsProcessTrusted() else { return }
        Task { _ = await self.refresh(qos: .utility) }
    }

    /// Reads every window now. Callers that arrive while a read is under
    /// way share it, unless it runs below them: the switcher the user just
    /// opened never waits on a read nobody waits for (the launcher's, a
    /// Space change's), whose work runs at utility on the efficiency cores
    /// however urgently it is awaited. It starts its own read instead, and
    /// whichever started last is the one `latest` keeps.
    @discardableResult
    func refresh(qos: DispatchQoS = .userInitiated) async -> [ThunderstormSwitcherWindow] {
        if let inFlight, inFlight.qos == qos || inFlight.qos == .userInitiated {
            return await inFlight.task.value
        }
        readCount += 1
        let number = readCount
        let task = Task { await self.read(qos: qos, number: number) }
        inFlight = (task, qos, number)
        let windows = await task.value
        if inFlight?.number == number { inFlight = nil }
        return windows
    }

    func forget(pid: pid_t) {
        recentPIDs.removeAll { $0 == pid }
        seen = seen.filter { $0.key.pid != pid }
        latest.removeAll { $0.pid == pid }
    }

    func forget(_ window: WindowSnapWindow) {
        seen.removeValue(forKey: window)
        latest.removeAll { $0.window == window }
    }

    // MARK: Order

    private func noteActivated(_ pid: pid_t) {
        guard pid != ProcessInfo.processInfo.processIdentifier else { return }
        recentPIDs.removeAll { $0 == pid }
        recentPIDs.insert(pid, at: 0)
        if recentPIDs.count > Self.recentLimit {
            recentPIDs.removeLast(recentPIDs.count - Self.recentLimit)
        }
    }

    // MARK: Spaces

    /// A Space was entered: within 15 minutes of using the switcher, its
    /// windows are noted a moment later, so they can be reached from other
    /// Spaces. Past that, a Space change reads nothing.
    private func scheduleSpaceScan() {
        guard ThunderstormNavigationSettings.windowSwitcherWasUsed,
              ThunderstormWindowController.isOn,
              AXIsProcessTrusted() else { return }
        spaceScan?.cancel()
        spaceScan = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            await self.refresh(qos: .utility)
        }
    }

    // MARK: Reading

    private func read(qos: DispatchQoS, number: Int) async -> [ThunderstormSwitcherWindow] {
        guard AXIsProcessTrusted() else {
            latest = []
            latestAt = nil
            return []
        }
        let apps = ThunderstormWindowInventory.runningApps()
        let candidates = Array(seen.keys)
        let result = await ThunderstormNavigationWork.run(qos: qos) {
            ThunderstormWindowSwitcherReader.read(apps: apps, seen: candidates)
        }
        // A read started after this one has landed already: its windows are
        // the newer, so this one's are dropped.
        guard number > newestLandedRead else { return latest }
        newestLandedRead = number

        var rank: [pid_t: Int] = [:]
        for (index, pid) in recentPIDs.enumerated() where rank[pid] == nil {
            rank[pid] = index
        }
        for (index, pid) in result.onScreenOrder.enumerated() where rank[pid] == nil {
            rank[pid] = 1_000 + index
        }
        var appsByPID: [pid_t: (app: ThunderstormRunningApp, launchRank: Int)] = [:]
        for (index, app) in apps.enumerated() where appsByPID[app.pid] == nil {
            appsByPID[app.pid] = (app, 10_000 + index)
        }

        var ordered: [(item: ThunderstormSwitcherWindow, rank: Int, z: Int)] = []
        for found in result.windows {
            guard let entry = appsByPID[found.info.window.pid] else { continue }
            let app = entry.app
            let item = ThunderstormSwitcherWindow(
                window: found.info.window,
                appName: app.name,
                bundleID: app.bundleID,
                appPath: app.path,
                title: found.info.title,
                isMinimized: found.info.isMinimized,
                isFullScreen: found.info.isFullScreen,
                isAppHidden: app.isHidden,
                isOnOtherSpace: found.isElsewhere
            )
            ordered.append((item, rank[app.pid] ?? entry.launchRank, found.z))
        }
        // Minimized windows last; otherwise the most recent app first, its
        // windows here before its windows on other Spaces, front to back.
        ordered.sort { lhs, rhs in
            if lhs.item.isMinimized != rhs.item.isMinimized { return !lhs.item.isMinimized }
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.item.isOnOtherSpace != rhs.item.isOnOtherSpace { return !lhs.item.isOnOtherSpace }
            return lhs.z < rhs.z
        }

        let now = Date()
        for found in result.windows {
            seen[found.info.window] = now
        }
        for window in result.gone {
            seen.removeValue(forKey: window)
        }
        pruneSeen(now: now, running: Set(apps.map(\.pid)))

        let windows = ordered.map(\.item)
        // Window rows that landed after a query ran join the launcher's
        // list, but only when the rows that query finds are different. The
        // same windows in a new order (an app came to the front since) find
        // the same rows, and searching again for them would re-run every
        // stage of the search for nothing.
        let lateRowsQuery = ThunderstormMenuSearchProvider.launcherQueryForLateRows
        let rowsBefore = lateRowsQuery.map { ThunderstormWindowSwitcherProvider.shared.queryResults(for: $0) }
        latest = windows
        latestAt = now
        if let lateRowsQuery, let rowsBefore,
           Set(ThunderstormWindowSwitcherProvider.shared.queryResults(for: lateRowsQuery)) != Set(rowsBefore) {
            ThunderstormMenuSearchProvider.requeryLauncherForLateRows()
        }
        return windows
    }

    private func pruneSeen(now: Date, running: Set<pid_t>) {
        seen = seen.filter { running.contains($0.key.pid) && now.timeIntervalSince($0.value) < Self.seenLifetime }
        guard seen.count > Self.seenLimit else { return }
        let kept = seen.sorted { $0.value > $1.value }.prefix(Self.seenLimit)
        seen = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }
}

/// The Accessibility half of a read, off the main thread: each app's
/// windows at once (a slow app holds up only its own), then the windows
/// seen before that were not listed this time.
enum ThunderstormWindowSwitcherReader {
    struct Found: Sendable {
        let info: WindowSnapWindowInfo
        /// Its place among its app's windows, front to back.
        let z: Int
        /// Not listed now, but still open: on another Space.
        let isElsewhere: Bool
    }

    struct Result: Sendable {
        let windows: [Found]
        /// Seen before and closed since.
        let gone: [WindowSnapWindow]
        /// Apps by their front window in the on-screen stacking order.
        let onScreenOrder: [pid_t]
    }

    /// How many apps are asked at once. Each Accessibility call wakes the
    /// app it asks; asking every app at once burst across every core and
    /// woke them all together. A few lanes keep one slow app from holding up
    /// the rest without that burst.
    private static let lanes = 3

    static func read(apps: [ThunderstormRunningApp], seen: [WindowSnapWindow]) -> Result {
        let slots = ThunderstormWindowSwitcherSlots(count: apps.count)
        let lanes = min(Self.lanes, apps.count)
        if lanes > 0 {
            // Inherits the caller's quality of service (`ThunderstormNavigationWork.run(qos:)`).
            DispatchQueue.concurrentPerform(iterations: lanes) { lane in
                for index in stride(from: lane, to: apps.count, by: lanes) {
                    var found: [Found] = []
                    for (z, window) in WindowSnapEngine.windows(of: apps[index].pid).enumerated() {
                        guard let info = WindowSnapEngine.info(window) else { continue }
                        found.append(Found(info: info, z: z, isElsewhere: false))
                    }
                    slots.set(found, at: index)
                }
            }
        }
        var windows = slots.all.flatMap { $0 }

        let listed = Set(windows.map(\.info.window))
        let running = Set(apps.map(\.pid))
        var gone: [WindowSnapWindow] = []
        var elsewhereOrder = 0
        for window in seen where !listed.contains(window) {
            guard running.contains(window.pid),
                  WindowSnapEngine.isStandard(window),
                  let info = WindowSnapEngine.info(window) else {
                gone.append(window)
                continue
            }
            windows.append(Found(info: info, z: elsewhereOrder, isElsewhere: true))
            elsewhereOrder += 1
        }
        return Result(windows: windows, gone: gone, onScreenOrder: onScreenAppOrder())
    }

    /// The apps that own on-screen windows, front to back. Window owners
    /// and layers need no permission; only titles would.
    private static func onScreenAppOrder() -> [pid_t] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        var order: [pid_t] = []
        var listedPIDs: Set<pid_t> = []
        for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  listedPIDs.insert(pid).inserted else { continue }
            order.append(pid)
        }
        return order
    }
}

/// Each app's windows, filled in from several threads at once.
private final class ThunderstormWindowSwitcherSlots: @unchecked Sendable {
    private let lock = NSLock()
    private var slots: [[ThunderstormWindowSwitcherReader.Found]]

    init(count: Int) {
        slots = Array(repeating: [], count: count)
    }

    func set(_ found: [ThunderstormWindowSwitcherReader.Found], at index: Int) {
        lock.lock()
        slots[index] = found
        lock.unlock()
    }

    var all: [[ThunderstormWindowSwitcherReader.Found]] {
        lock.lock()
        defer { lock.unlock() }
        return slots
    }
}

// MARK: - Switching

@MainActor
enum ThunderstormWindowSwitching {
    /// Brings `item` to the front: un-minimized, its app unhidden and
    /// active, macOS moving to its Space. With the launcher up, the
    /// launcher steps aside once the app is in front, so the foreground
    /// goes to that window rather than back to the app the launcher opened
    /// over. A pill says so when the app has quit or the window has closed;
    /// `completion` hears whether it switched.
    static func switchTo(
        _ item: ThunderstormSwitcherWindow,
        completion: (@MainActor (Bool) -> Void)? = nil
    ) {
        guard let app = NSRunningApplication(processIdentifier: item.pid), !app.isTerminated else {
            ThunderstormWindowSwitcherInventory.shared.forget(pid: item.pid)
            ThunderstormStatus.failure(String(localized: "\(item.appName) has quit."))
            completion?(false)
            return
        }
        let window = item.window
        Task { @MainActor in
            let isOpen = await ThunderstormNavigationWork.run { () -> Bool in
                guard WindowSnapEngine.info(window) != nil else { return false }
                if WindowSnapEngine.isMinimized(window) {
                    WindowSnapEngine.setMinimized(window, false)
                }
                WindowSnapEngine.raise(window)
                return true
            }
            guard isOpen else {
                ThunderstormWindowSwitcherInventory.shared.forget(window)
                ThunderstormStatus.failure(String(localized: "That window was closed."))
                completion?(false)
                return
            }
            if app.isHidden {
                app.unhide()
            }
            activate(app)
            completion?(true)
        }
    }

    /// Minimizes the window, or brings a minimized one back.
    static func setMinimized(_ item: ThunderstormSwitcherWindow, _ minimized: Bool) async {
        let window = item.window
        await ThunderstormNavigationWork.run {
            WindowSnapEngine.setMinimized(window, minimized)
        }
    }

    /// Presses the window's close button, as a click on it would: the app
    /// asks about unsaved changes itself. False when it has none.
    static func close(_ item: ThunderstormSwitcherWindow) async -> Bool {
        let window = item.window
        return await ThunderstormNavigationWork.run { () -> Bool in
            guard let button = WindowSnapEngine.element(window.element, kAXCloseButtonAttribute) else { return false }
            let error = AXUIElementPerformAction(button, kAXPressAction as CFString)
            return error == .success || error == .cannotComplete
        }
    }

    private static func activate(_ app: NSRunningApplication) {
        let controller = ThunderstormWindowController.shared
        guard controller.isVisible, !controller.isClosing else {
            app.activate()
            return
        }
        ThunderstormActivationWait.shared.wait(for: app.processIdentifier, timeout: 0.6) {
            ThunderstormWindowController.shared.close(resetting: true)
        }
        NSApp.yieldActivation(to: app)
        app.activate()
    }
}

/// Waits until an app has come to the front (or a moment has passed), then
/// runs what was waiting on it. One wait at a time; a new one runs the
/// previous one's work first.
@MainActor
final class ThunderstormActivationWait {
    static let shared = ThunderstormActivationWait()

    private var observer: NSObjectProtocol?
    private var pendingPID: pid_t?
    private var pendingWork: (@MainActor () -> Void)?
    private var generation = 0

    private init() {}

    func wait(for pid: pid_t, timeout: TimeInterval, then work: @escaping @MainActor () -> Void) {
        finish()
        generation += 1
        let token = generation
        pendingPID = pid
        pendingWork = work
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { note in
            let activated = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            withMainThreadIsolation {
                guard let activated else { return }
                ThunderstormActivationWait.shared.appActivated(activated)
            }
        }
        MainThreadDispatch.asyncAfter(.now() + timeout) {
            let wait = ThunderstormActivationWait.shared
            guard wait.generation == token else { return }
            wait.finish()
        }
    }

    private func appActivated(_ pid: pid_t) {
        guard pid == pendingPID else { return }
        finish()
    }

    private func finish() {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observer = nil
        pendingPID = nil
        let work = pendingWork
        pendingWork = nil
        work?()
    }
}

// MARK: - Root search

/// Switch Windows as a command, and open windows as rows of root search,
/// found by their title or their app's name.
@MainActor
final class ThunderstormWindowSwitcherProvider: ThunderstormLibraryProvider, ThunderstormPanelCommandProviding {
    static let shared = ThunderstormWindowSwitcherProvider()

    static let switcherCommandID = "window:switcher"
    /// A window's row in root search: `window:item|<window id>`.
    private static let rowPrefix = "window:item|"
    /// Root search shows this many windows at most; Switch Windows shows
    /// every one.
    private static let rootLimit = 6

    let commandPrefix = "window"

    private init() {}

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        [
            ThunderstormCommandDescriptor(
                id: Self.switcherCommandID,
                title: String(localized: "Switch Windows"),
                subtitle: String(localized: "Windows"),
                detail: String(localized: "Every open window, the app you used last first."),
                symbolName: "macwindow.on.rectangle",
                keywords: ["window switcher", "switch window", "windows", "open windows", "focus window", "minimized windows"],
                rankingBias: 30
            ),
        ]
    }

    func queryResults(for query: String) -> [ThunderstormSearchResult] {
        guard ThunderstormStringUtilities.normalized(query).count >= 2 else { return [] }
        let windows = ThunderstormWindowSwitcherInventory.shared.latest
        guard !windows.isEmpty else { return [] }
        var rows: [ThunderstormSearchResult] = []
        for window in windows {
            let score = ThunderstormLibraryScoring.score(
                title: window.displayTitle,
                keywords: [window.appName],
                query: query
            ) * 0.5
            guard score > 0 else { continue }
            rows.append(.libraryCommand(
                id: Self.rowPrefix + window.id,
                title: window.displayTitle,
                subtitle: [window.appName, window.stateLabel].compactMap { $0 }.joined(separator: " · "),
                symbolName: "macwindow",
                score: score
            ))
        }
        return Array(rows.sorted { $0.score > $1.score }.prefix(Self.rootLimit))
    }

    /// From outside the launcher (a hotkey, a droplet launcher).
    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        if commandID == Self.switcherCommandID {
            return {
                ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormWindowSwitcherScreen.screenID)
            }
        }
        guard let item = window(forCommandID: commandID) else { return nil }
        return { ThunderstormWindowSwitching.switchTo(item) }
    }

    /// Return in the launcher: the switcher slides in, or the window comes
    /// forward with the launcher up until its app is in front.
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        if commandID == Self.switcherCommandID {
            return { ThunderstormWindowController.shared.push(ThunderstormWindowSwitcherScreen()) }
        }
        guard let item = window(forCommandID: commandID) else { return nil }
        return { ThunderstormWindowSwitching.switchTo(item) }
    }

    private func window(forCommandID commandID: String) -> ThunderstormSwitcherWindow? {
        guard commandID.hasPrefix(Self.rowPrefix) else { return nil }
        let id = String(commandID.dropFirst(Self.rowPrefix.count))
        return ThunderstormWindowSwitcherInventory.shared.latest.first { $0.id == id }
    }
}
