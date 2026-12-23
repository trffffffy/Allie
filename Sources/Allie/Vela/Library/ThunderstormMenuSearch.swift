import DroppyKit
//
//  ThunderstormMenuSearch.swift
//  Droppy
//
//  The menu bar of the app Thunderstorm opened over, searchable: type
//  "export" and File › Export as PDF… is a row, with its shortcut. Root
//  search shows the best few; "Search Menu Items" lists every one, grouped
//  by menu (`ThunderstormMenuSearchScreen`).
//
//  Read through Accessibility, off the main thread, when the launcher
//  opens, and never by opening a menu: each item's title, whether it is
//  enabled and its shortcut as macOS already knows them. Separators,
//  disabled items and anything without a title are left out, and so is the
//  Apple menu unless Settings says otherwise. A read stops after about a
//  second or 3,000 items, whichever comes first. Apps on the "left out"
//  list (Settings, Thunderstorm, Window switcher and menus) are never read.
//

import AppKit
import Combine
import Foundation

/// One item of an app's menus.
struct ThunderstormMenuItemEntry: Identifiable, Hashable, Sendable {
    /// Its place in the read, which is menu order.
    let id: Int
    /// From the top-level menu to the item: ["File", "Export", "PDF…"].
    let path: [String]
    /// Child positions from the menu bar down, to press it again.
    let indexPath: [Int]
    /// Its keyboard shortcut as key caps (["⇧", "⌘", "S"]), or none.
    let shortcut: [String]
    let normalizedTitle: String
    let normalizedPath: String

    var title: String { path.last ?? "" }
    var topLevel: String { path.first ?? "" }
    /// Every menu above the item: "File › Export".
    var location: String { path.dropLast().joined(separator: " › ") }
    /// The item with every menu above it: "File › Export › PDF…".
    var fullPath: String { path.joined(separator: " › ") }
}

enum ThunderstormMenuReadOutcome: Sendable, Equatable {
    /// Every menu was read.
    case complete
    /// The time or item limit was reached first.
    case truncated
    /// The app did not answer in time.
    case timedOut
    /// The app has no menus Accessibility can read.
    case noMenus
}

struct ThunderstormMenuRead: Sendable {
    let entries: [ThunderstormMenuItemEntry]
    let outcome: ThunderstormMenuReadOutcome
}

/// How deep a read goes into the menus.
enum ThunderstormMenuReadDepth: Int, Comparable, Sendable {
    /// The menu bar, each menu, and one level of submenus: what an open
    /// reads ahead of a query, cheap enough to do on every open.
    case shallow = 2
    /// Every level the reader allows: for "Search Menu Items" and for a
    /// typed query, which may name an item anywhere.
    case deep = 6

    /// The deepest submenu level read (`ThunderstormMenuReader`).
    var levelLimit: Int { rawValue }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

// MARK: - Reading

/// Reads and presses an app's menu items through Accessibility. Blocking:
/// run it on `ThunderstormNavigationWork`.
enum ThunderstormMenuReader {
    static let timeLimit: TimeInterval = 1
    static let itemLimit = 3_000
    private static let messagingTimeout: Float = 0.25

    /// Everything an item says about itself, asked for in one call.
    private static let itemAttributes: [String] = [
        kAXRoleAttribute,
        kAXTitleAttribute,
        kAXEnabledAttribute,
        kAXChildrenAttribute,
        kAXMenuItemCmdCharAttribute,
        kAXMenuItemCmdModifiersAttribute,
        kAXMenuItemCmdGlyphAttribute,
    ]

    private struct Item {
        let role: String?
        let title: String?
        let isEnabled: Bool
        let children: [AXUIElement]
        let shortcut: [String]
    }

    /// One read's progress, so a slow app stops it on time.
    private final class Walk {
        let deadline: TimeInterval
        /// The deepest submenu level walked.
        let depthLimit: Int
        var entries: [ThunderstormMenuItemEntry] = []
        var isStopped = false
        var didTimeOut = false

        init(deadline: TimeInterval, depthLimit: Int) {
            self.deadline = deadline
            self.depthLimit = depthLimit
        }

        var isOverLimit: Bool {
            entries.count >= ThunderstormMenuReader.itemLimit
                || ProcessInfo.processInfo.systemUptime > deadline
        }
    }

    static func read(
        pid: pid_t,
        includesAppleMenu: Bool,
        depth: ThunderstormMenuReadDepth = .deep
    ) -> ThunderstormMenuRead {
        let walk = Walk(
            deadline: ProcessInfo.processInfo.systemUptime + timeLimit,
            depthLimit: depth.levelLimit
        )
        let app = WindowSnapEngine.application(pid)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &value)
        guard error == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return ThunderstormMenuRead(entries: [], outcome: error == .cannotComplete ? .timedOut : .noMenus)
        }
        let bar = unsafeDowncast(value, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(bar, messagingTimeout)

        for (index, barItem) in children(of: bar, walk: walk).enumerated() {
            // The first menu is the Apple menu, the same in every app.
            if index == 0, !includesAppleMenu { continue }
            if walk.isOverLimit {
                walk.isStopped = true
                break
            }
            guard let item = readItem(barItem, walk: walk), item.isEnabled,
                  let title = clean(item.title),
                  let menu = item.children.first else { continue }
            walkMenu(menu, path: [title], indexPath: [index, 0], depth: 1, walk: walk)
            if walk.isStopped { break }
        }

        let outcome: ThunderstormMenuReadOutcome
        if walk.entries.isEmpty {
            outcome = walk.didTimeOut || walk.isStopped ? .timedOut : .noMenus
        } else {
            outcome = walk.isStopped ? .truncated : .complete
        }
        return ThunderstormMenuRead(entries: walk.entries, outcome: outcome)
    }

    private static func walkMenu(_ menu: AXUIElement, path: [String], indexPath: [Int], depth: Int, walk: Walk) {
        AXUIElementSetMessagingTimeout(menu, messagingTimeout)
        for (index, element) in children(of: menu, walk: walk).enumerated() {
            if walk.isOverLimit {
                walk.isStopped = true
                return
            }
            guard let item = readItem(element, walk: walk),
                  item.role == (kAXMenuItemRole as String),
                  item.isEnabled,
                  let title = clean(item.title) else { continue }
            if let submenu = item.children.first {
                guard depth < walk.depthLimit else { continue }
                walkMenu(submenu, path: path + [title], indexPath: indexPath + [index, 0], depth: depth + 1, walk: walk)
                if walk.isStopped { return }
                continue
            }
            let fullPath = path + [title]
            walk.entries.append(ThunderstormMenuItemEntry(
                id: walk.entries.count,
                path: fullPath,
                indexPath: indexPath + [index],
                shortcut: item.shortcut,
                normalizedTitle: ThunderstormStringUtilities.normalized(title),
                normalizedPath: ThunderstormStringUtilities.normalized(fullPath.joined(separator: " "))
            ))
        }
    }

    private static func readItem(_ element: AXUIElement, walk: Walk) -> Item? {
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        var raw: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(element, itemAttributes as CFArray, [], &raw)
        if error == .cannotComplete { walk.didTimeOut = true }
        guard error == .success, let raw else { return nil }
        // An attribute the item lacks comes back as an error value, which
        // none of these casts accept.
        let values = (raw as NSArray).map { $0 as AnyObject }
        guard values.count == itemAttributes.count else { return nil }
        return Item(
            role: values[0] as? String,
            title: values[1] as? String,
            isEnabled: (values[2] as? NSNumber)?.boolValue ?? true,
            children: values[3] as? [AXUIElement] ?? [],
            shortcut: ThunderstormMenuShortcut.caps(
                character: values[4] as? String,
                modifiers: (values[5] as? NSNumber)?.intValue,
                glyph: (values[6] as? NSNumber)?.intValue
            )
        )
    }

    private static func children(of element: AXUIElement, walk: Walk?) -> [AXUIElement] {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
        if error == .cannotComplete { walk?.didTimeOut = true }
        guard error == .success, let children = value as? [AXUIElement] else { return [] }
        for child in children {
            AXUIElementSetMessagingTimeout(child, messagingTimeout)
        }
        return children
    }

    private static func clean(_ title: String?) -> String? {
        guard let title else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: Pressing

    /// Presses the item: found by its place, checked by its name, and found
    /// by its names when the menus moved since they were read. True when it
    /// ran (an item that opens a dialog may answer late; it still ran).
    static func press(pid: pid_t, indexPath: [Int], path: [String]) -> Bool {
        guard let element = find(pid: pid, indexPath: indexPath, path: path) else { return false }
        let error = AXUIElementPerformAction(element, kAXPressAction as CFString)
        return error == .success || error == .cannotComplete
    }

    private static func find(pid: pid_t, indexPath: [Int], path: [String]) -> AXUIElement? {
        let app = WindowSnapEngine.application(pid)
        guard let bar = WindowSnapEngine.element(app, kAXMenuBarAttribute) else { return nil }

        var element: AXUIElement? = bar
        for index in indexPath {
            guard let parent = element else { break }
            let items = children(of: parent, walk: nil)
            element = index < items.count ? items[index] : nil
        }
        if let element {
            let title = clean(WindowSnapEngine.string(element, kAXTitleAttribute))
            if path.isEmpty || title == path.last { return element }
        }

        guard !path.isEmpty else { return nil }
        var container: AXUIElement = bar
        for (depth, name) in path.enumerated() {
            guard let match = children(of: container, walk: nil).first(where: {
                clean(WindowSnapEngine.string($0, kAXTitleAttribute)) == name
            }) else { return nil }
            if depth == path.count - 1 { return match }
            guard let menu = children(of: match, walk: nil).first else { return nil }
            container = menu
        }
        return nil
    }
}

// MARK: - Shortcuts

/// An item's shortcut as key caps, from what Accessibility reports: the
/// key (a character, or a glyph for keys that type none) and the modifiers
/// (⌘ unless said otherwise, as the menu draws them).
enum ThunderstormMenuShortcut {
    static func caps(character: String?, modifiers: Int?, glyph: Int?) -> [String] {
        var key: String?
        if let glyph, glyph > 0 { key = glyphName(glyph) }
        if key == nil, let character, !character.isEmpty { key = characterName(character) }
        guard let key else { return [] }
        // The bits of AXMenuItemCmdModifiers: 1 ⇧, 2 ⌥, 4 ⌃, 8 no ⌘.
        let bits = modifiers ?? 0
        var caps: [String] = []
        if bits & 4 != 0 { caps.append("⌃") }
        if bits & 2 != 0 { caps.append("⌥") }
        if bits & 1 != 0 { caps.append("⇧") }
        if bits & 8 == 0 { caps.append("⌘") }
        caps.append(key)
        return caps
    }

    /// The menu glyphs macOS draws for keys that type no character.
    private static func glyphName(_ glyph: Int) -> String? {
        switch glyph {
        case 0x02: return "⇥"
        case 0x03: return "⇤"
        case 0x04: return "⌤"
        case 0x09: return String(localized: "Space")
        case 0x0A: return "⌦"
        case 0x0B, 0x0C, 0x0D: return "↩"
        case 0x10: return "⇣"
        case 0x17: return "⌫"
        case 0x18: return "⇠"
        case 0x19: return "⇡"
        case 0x1A: return "⇢"
        case 0x1B: return "⎋"
        case 0x1C: return "⌧"
        case 0x62: return "⇞"
        case 0x63: return "⇪"
        case 0x64: return "←"
        case 0x65: return "→"
        case 0x66: return "↖"
        case 0x68: return "↑"
        case 0x69: return "↘"
        case 0x6A: return "↓"
        case 0x6B: return "⇟"
        case 0x6F...0x7A: return "F\(glyph - 0x6F + 1)"
        case 0x87...0x89: return "F\(glyph - 0x87 + 13)"
        case 0x8C: return "⏏"
        case 0x8F...0x92: return "F\(glyph - 0x8F + 16)"
        default: return nil
        }
    }

    private static func characterName(_ character: String) -> String? {
        guard let scalar = character.unicodeScalars.first else { return nil }
        switch scalar.value {
        case 0x03, 0x0D: return "↩"
        case 0x08, 0x7F: return "⌫"
        case 0x09: return "⇥"
        case 0x1B: return "⎋"
        case 0x20: return String(localized: "Space")
        case 0xF700: return "↑"
        case 0xF701: return "↓"
        case 0xF702: return "←"
        case 0xF703: return "→"
        case 0xF704...0xF726: return "F\(scalar.value - 0xF704 + 1)"
        case 0xF728: return "⌦"
        case 0xF729: return "↖"
        case 0xF72B: return "↘"
        case 0xF72C: return "⇞"
        case 0xF72D: return "⇟"
        default:
            guard scalar.value >= 0x20, !(0xF700...0xF8FF).contains(scalar.value) else { return nil }
            return character.uppercased()
        }
    }
}

// MARK: - Ranking

/// One ranked list for a typed search: a title that is the query beats one
/// that starts with it, beats a word that starts with it, beats initials,
/// beats a title that contains it; several words may also match across the
/// menus above the item ("file export"). Shallower, shorter items first
/// among equals, then menu order.
enum ThunderstormMenuSearchRanking {
    struct Match {
        let entry: ThunderstormMenuItemEntry
        let score: Double
    }

    static func rank(_ entries: [ThunderstormMenuItemEntry], query: String) -> [Match] {
        let normalizedQuery = ThunderstormStringUtilities.normalized(query)
        guard !normalizedQuery.isEmpty else { return entries.map { Match(entry: $0, score: 0) } }
        let words = normalizedQuery.split(separator: " ").map(String.init)
        var matches: [Match] = []
        for entry in entries {
            let value = Self.score(entry, query: normalizedQuery, words: words)
            guard value > 0 else { continue }
            matches.append(Match(entry: entry, score: value))
        }
        return matches.sorted { lhs, rhs in
            lhs.score != rhs.score ? lhs.score > rhs.score : lhs.entry.id < rhs.entry.id
        }
    }

    private static func score(_ entry: ThunderstormMenuItemEntry, query: String, words: [String]) -> Double {
        let title = entry.normalizedTitle
        let base: Double
        if title == query {
            base = 1900
        } else if title.hasPrefix(query) {
            base = 1500
        } else if ThunderstormStringUtilities.containsWordPrefix(title, query: query) {
            base = 1150
        } else if ThunderstormStringUtilities.initialsMatch(title, query: query) {
            base = 1000
        } else if title.contains(query) {
            base = 700
        } else if words.count > 1,
                  words.allSatisfy({ ThunderstormStringUtilities.containsWordPrefix(entry.normalizedPath, query: $0) }) {
            base = 900
        } else if words.count > 1, words.allSatisfy({ entry.normalizedPath.contains($0) }) {
            base = 450
        } else {
            return 0
        }
        return base - Double(entry.path.count) * 4 - Double(min(title.count, 60)) * 0.5
    }
}

// MARK: - The provider

/// "Search Menu Items" as a command, the app's menu items as rows of root
/// search, and the read the screen shows.
@MainActor
final class ThunderstormMenuSearchProvider: ObservableObject, ThunderstormLibraryProvider, ThunderstormPanelCommandProviding {
    static let shared = ThunderstormMenuSearchProvider()

    static let searchCommandID = "menu:search"
    /// An item's row in root search: `menu:item|<pid>|<index path>`.
    private static let rowPrefix = "menu:item|"
    /// Root search shows this many items at most; the screen shows them all.
    private static let rootLimit = 10
    /// A read this recent is shown again for the same app.
    private static let cacheLifetime: TimeInterval = 20

    enum State: Equatable {
        /// The launcher opened over no app (or over Droppy).
        case noApp
        /// Accessibility is not granted yet.
        case notAllowed
        /// The app is on the "left out" list.
        case excluded
        case reading
        case read(ThunderstormMenuReadOutcome)
    }

    let commandPrefix = "menu"

    @Published private(set) var state: State = .noApp
    @Published private(set) var entries: [ThunderstormMenuItemEntry] = []
    private(set) var pid: pid_t?
    private(set) var appName = ""
    private(set) var bundleID: String?

    /// The app the launcher opened over (`noteTarget`), read when asked.
    private var target: NSRunningApplication?
    /// How deep the entries on hand go.
    private var entriesDepth: ThunderstormMenuReadDepth?
    /// The read under way, if any.
    private var inFlight: (pid: pid_t, depth: ThunderstormMenuReadDepth, includesAppleMenu: Bool)?
    private var generation = 0
    private var cache: [pid_t: (read: ThunderstormMenuRead, includesAppleMenu: Bool, depth: ThunderstormMenuReadDepth, at: Date)] = [:]

    private init() {}

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        [
            ThunderstormCommandDescriptor(
                id: Self.searchCommandID,
                title: String(localized: "Search Menu Items"),
                subtitle: String(localized: "Menu bar"),
                detail: String(localized: "Every menu item of the app in front, with its shortcut."),
                symbolName: "filemenu.and.selection",
                keywords: ["menu", "menus", "menu bar", "menu items", "search menus", "app commands"],
                rankingBias: 26
            ),
        ]
    }

    // MARK: Reading

    /// The launcher is opening over `app`. Nothing is read here, on the
    /// open's critical path: this only notes the app, so rows of the app the
    /// launcher last opened over can never answer a query typed over this
    /// one, and puts back a read of this app still in the cache.
    func noteTarget(_ app: NSRunningApplication?) {
        target = app
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let targetPID = app.flatMap { !$0.isTerminated && $0.processIdentifier != ownPID ? $0.processIdentifier : nil }
        guard targetPID != pid else { return }
        // A read of the previous app still under way no longer lands.
        generation += 1
        inFlight = nil
        pid = targetPID
        appName = app.map { $0.localizedName ?? $0.bundleIdentifier ?? "" } ?? ""
        bundleID = app?.bundleIdentifier
        guard let targetPID else {
            entriesDepth = nil
            if !entries.isEmpty { entries = [] }
            if state != .noApp { state = .noApp }
            return
        }
        if let cached = freshCache(for: targetPID, depth: .shallow) {
            entries = cached.read.entries
            entriesDepth = cached.depth
            state = .read(cached.read.outcome)
        } else {
            entriesDepth = nil
            if !entries.isEmpty { entries = [] }
            if state != .reading { state = .reading }
        }
    }

    /// Once the launcher has arrived: the first levels of the noted app's
    /// menus are read off the main thread, and the window switcher reads
    /// the windows, both for root search's rows (they answer queries of two
    /// characters or more).
    func prefetch() {
        ThunderstormWindowSwitcherInventory.shared.prefetchForLauncher()
        load(target, force: false, depth: .shallow)
    }

    /// Every level of the noted app's menus, for "Search Menu Items" or a
    /// typed query. The first levels stay on screen while it reads.
    func requestDeepRead() {
        load(target, force: false, depth: .deep)
    }

    /// Reads the same app's menus again, now, to their full depth.
    func reload() {
        load(pid.flatMap { NSRunningApplication(processIdentifier: $0) }, force: true, depth: .deep)
    }

    private func freshCache(
        for pid: pid_t,
        depth: ThunderstormMenuReadDepth
    ) -> (read: ThunderstormMenuRead, includesAppleMenu: Bool, depth: ThunderstormMenuReadDepth, at: Date)? {
        guard let cached = cache[pid],
              cached.includesAppleMenu == ThunderstormNavigationSettings.menuSearchIncludesAppleMenu,
              cached.depth >= depth,
              Date().timeIntervalSince(cached.at) < Self.cacheLifetime else { return nil }
        return cached
    }

    private func load(_ app: NSRunningApplication?, force: Bool, depth: ThunderstormMenuReadDepth) {
        guard let app, !app.isTerminated,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            generation += 1
            inFlight = nil
            pid = nil
            appName = ""
            bundleID = nil
            entriesDepth = nil
            if !entries.isEmpty { entries = [] }
            if state != .noApp { state = .noApp }
            return
        }
        let targetPID = app.processIdentifier
        if pid != targetPID {
            pid = targetPID
            appName = app.localizedName ?? app.bundleIdentifier ?? ""
            bundleID = app.bundleIdentifier
            entriesDepth = nil
            if !entries.isEmpty { entries = [] }
        }
        if ThunderstormMenuSearchExclusions.shared.contains(app.bundleIdentifier) {
            generation += 1
            inFlight = nil
            entriesDepth = nil
            if !entries.isEmpty { entries = [] }
            state = .excluded
            return
        }
        guard AXIsProcessTrusted() else {
            generation += 1
            inFlight = nil
            entriesDepth = nil
            if !entries.isEmpty { entries = [] }
            state = .notAllowed
            return
        }
        let includesAppleMenu = ThunderstormNavigationSettings.menuSearchIncludesAppleMenu
        if !force {
            // What is on hand already goes deep enough.
            if let entriesDepth, entriesDepth >= depth, case .read = state,
               freshCache(for: targetPID, depth: depth) != nil {
                return
            }
            if let cached = freshCache(for: targetPID, depth: depth) {
                entries = cached.read.entries
                entriesDepth = cached.depth
                state = .read(cached.read.outcome)
                return
            }
            // A read at least this deep is already under way and answers.
            if let inFlight, inFlight.pid == targetPID, inFlight.depth >= depth,
               inFlight.includesAppleMenu == includesAppleMenu {
                return
            }
        }
        generation += 1
        let token = generation
        inFlight = (targetPID, depth, includesAppleMenu)
        // A deeper read keeps the first levels on screen until it lands.
        let keepsEntriesOnScreen: Bool
        if case .read = state, entriesDepth != nil { keepsEntriesOnScreen = true } else { keepsEntriesOnScreen = false }
        if !keepsEntriesOnScreen {
            if !entries.isEmpty { entries = [] }
            state = .reading
        }
        // Ahead of a query nobody is waiting; the screen and a typed query
        // are what the user asked for.
        let qos: DispatchQoS = depth == .shallow ? .utility : .userInitiated
        Task { [weak self] in
            let read = await ThunderstormNavigationWork.run(qos: qos) {
                ThunderstormMenuReader.read(pid: targetPID, includesAppleMenu: includesAppleMenu, depth: depth)
            }
            guard let self, self.generation == token else { return }
            self.inFlight = nil
            let changed = read.entries != self.entries
            self.entries = read.entries
            self.entriesDepth = depth
            self.state = .read(read.outcome)
            self.remember(read, pid: targetPID, includesAppleMenu: includesAppleMenu, depth: depth)
            if changed {
                Self.requeryLauncherForLateRows()
            }
        }
    }

    private func remember(_ read: ThunderstormMenuRead, pid: pid_t, includesAppleMenu: Bool, depth: ThunderstormMenuReadDepth) {
        cache[pid] = (read, includesAppleMenu, depth, Date())
        cache = cache.filter { NSRunningApplication(processIdentifier: $0.key)?.isTerminated == false }
        if cache.count > 6, let oldest = cache.min(by: { $0.value.at < $1.value.at })?.key {
            cache.removeValue(forKey: oldest)
        }
    }

    /// The root query rows that land late (a read of the menus or of the
    /// windows) could still answer: the launcher is up with its own list on
    /// screen (no screen pushed over it, no argument bar, no command
    /// running in it), library results are on, and the query is long
    /// enough for such rows. Nil otherwise: then nothing searches again for
    /// them, least of all a full search behind a screen nobody sees.
    static var launcherQueryForLateRows: String? {
        let controller = ThunderstormWindowController.shared
        guard controller.isVisible, !controller.isClosing,
              controller.palette.topScreen == nil, controller.palette.argumentBar == nil,
              let model = controller.rootSearchModel, model.extensionSession == nil,
              ThunderstormSearchSources.shared.isEnabled(.library),
              ThunderstormStringUtilities.normalized(model.query).count >= 2 else { return nil }
        return model.query
    }

    /// Rows that landed after the query ran join the launcher's list: the
    /// query runs again, with the highlight kept where it is, whenever such
    /// rows could answer it (`launcherQueryForLateRows`).
    static func requeryLauncherForLateRows() {
        guard launcherQueryForLateRows != nil,
              let model = ThunderstormWindowController.shared.rootSearchModel else { return }
        model.refreshForLateLibraryResults()
    }

    // MARK: Leaving apps out

    func leaveOutCurrentApp() {
        guard let bundleID else { return }
        ThunderstormMenuSearchExclusions.shared.add(bundleID)
        if let pid { cache.removeValue(forKey: pid) }
        reload()
    }

    func includeCurrentApp() {
        guard let bundleID else { return }
        ThunderstormMenuSearchExclusions.shared.remove(bundleID)
        reload()
    }

    // MARK: Root search

    func queryResults(for query: String) -> [ThunderstormSearchResult] {
        guard pid != nil, ThunderstormStringUtilities.normalized(query).count >= 2 else { return [] }
        // A typed query may name an item at any depth: read the rest of the
        // menus, after this keystroke. Its rows join the list when they land
        // (`requeryLauncherForLateRows`).
        if entriesDepth != .deep, inFlight?.depth != .deep, isReadable {
            Task { @MainActor [weak self] in self?.requestDeepRead() }
        }
        guard let pid, case .read = state, !entries.isEmpty else { return [] }
        let appName = self.appName
        return ThunderstormMenuSearchRanking.rank(entries, query: query)
            .prefix(Self.rootLimit)
            .map { match -> ThunderstormSearchResult in
                let entry = match.entry
                var subtitle = ([appName] + entry.path.dropLast()).joined(separator: " › ")
                if !entry.shortcut.isEmpty {
                    subtitle += "  " + entry.shortcut.joined()
                }
                return .libraryCommand(
                    id: Self.rowPrefix + "\(pid)|" + entry.indexPath.map(String.init).joined(separator: "."),
                    title: entry.title,
                    subtitle: subtitle,
                    symbolName: "filemenu.and.selection",
                    score: match.score * 0.55
                )
            }
    }

    /// From outside the launcher, and Return on an item's row (after the
    /// launcher hands the foreground back to the app).
    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        if commandID == Self.searchCommandID {
            return {
                ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormMenuSearchScreen.screenID)
            }
        }
        guard commandID.hasPrefix(Self.rowPrefix) else { return nil }
        let parts = commandID.dropFirst(Self.rowPrefix.count).split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let itemPID = pid_t(parts[0]) else { return nil }
        let indexPath = parts[1].split(separator: ".").compactMap { Int($0) }
        let path = itemPID == pid ? (entries.first { $0.indexPath == indexPath }?.path ?? []) : []
        let appName = self.appName
        return {
            ThunderstormMenuPressing.press(pid: itemPID, indexPath: indexPath, path: path, appName: appName)
        }
    }

    /// Return on "Search Menu Items" with the launcher up: the screen
    /// slides in. Items close the launcher first, like any command.
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        guard commandID == Self.searchCommandID else { return nil }
        return {
            ThunderstormMenuSearchProvider.shared.requestDeepRead()
            ThunderstormWindowController.shared.push(ThunderstormMenuSearchScreen())
        }
    }

    /// The noted app's menus can be read: not left out, and nothing about
    /// the last attempt says otherwise. The Accessibility check itself waits
    /// for the read (`load`).
    private var isReadable: Bool {
        switch state {
        case .excluded, .notAllowed, .noApp: return false
        case .reading, .read: return true
        }
    }
}

/// Runs a menu item in its app.
@MainActor
enum ThunderstormMenuPressing {
    /// The app comes to the front (the launcher has already handed the
    /// foreground back to it when it closed), then the item is pressed off
    /// the main thread. A pill says so when the app has quit or the item is
    /// gone.
    static func press(pid: pid_t, indexPath: [Int], path: [String], appName: String) {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            ThunderstormStatus.failure(String(localized: "\(appName) has quit."))
            return
        }
        let isInFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        if !isInFront {
            app.activate()
        }
        Task { @MainActor in
            if !isInFront {
                try? await Task.sleep(for: .milliseconds(150))
            }
            let pressed = await ThunderstormNavigationWork.run {
                ThunderstormMenuReader.press(pid: pid, indexPath: indexPath, path: path)
            }
            if !pressed {
                ThunderstormStatus.failure(String(localized: "That menu item is no longer available."))
            }
        }
    }

    /// Runs `entry` from the screen: the launcher steps aside, the app
    /// comes back to the front, and the item is pressed.
    static func run(_ entry: ThunderstormMenuItemEntry) {
        let provider = ThunderstormMenuSearchProvider.shared
        guard let pid = provider.pid else { return }
        let appName = provider.appName
        let indexPath = entry.indexPath
        let path = entry.path
        ThunderstormWindowController.shared.dismissForExternalAction {
            press(pid: pid, indexPath: indexPath, path: path, appName: appName)
        }
    }
}
