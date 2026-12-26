import DroppyKit
//
//  ThunderstormNavigationFeature.swift
//  Droppy
//
//  Getting around the Mac from the launcher: the window switcher, the menu
//  bar search, the keyboard input sources and the dictionary. Registered
//  once from `ThunderstormBootstrap`:
//
//  - three screens a hotkey or a link can open on their own: Switch Windows,
//    the menu items of the app in front, and Define Word;
//  - the commands that open them do so from their hotkeys too, and the
//    window switcher's hotkey pressed again moves to the next window;
//  - the input sources get a group of their own on the Shortcuts page;
//  - ⌘Return on a definition opens the Dictionary app.
//
//  Other apps are read through Accessibility only, asked the first time a
//  feature needs it and never at launch, and never through Screen
//  Recording. Every call that waits on another app runs on
//  `ThunderstormNavigationWork`, off the main thread.
//
//  Settings keys (for backups): `ThunderstormNavigationSettings`.
//

import AppKit
import Combine
import Foundation

@MainActor
enum ThunderstormNavigationFeature {
    static func register() {
        ThunderstormScreens.register(id: ThunderstormWindowSwitcherScreen.screenID) {
            ThunderstormWindowSwitcherScreen()
        }
        ThunderstormScreens.register(id: ThunderstormMenuSearchScreen.screenID) {
            // The screen lists every item: the menus are read to their full
            // depth now (an open reads only the first levels).
            ThunderstormMenuSearchProvider.shared.requestDeepRead()
            return ThunderstormMenuSearchScreen()
        }
        ThunderstormScreens.register(id: ThunderstormDictionaryScreen.screenID) {
            ThunderstormDictionaryScreen(word: "")
        }

        // The window switcher's hotkey opens it on its own; pressed again
        // while it is up, it moves to the next window.
        let switcherCommandID = ThunderstormWindowSwitcherProvider.switcherCommandID
        let switcherEntryID = ThunderstormEntryID.command(switcherCommandID)
        ThunderstormEntryRunner.register(entryIDPrefix: switcherEntryID) { entryID, run in
            guard entryID == switcherEntryID else { return false }
            guard allowsHotkey(run, commandID: switcherCommandID) else { return false }
            ThunderstormWindowSwitcherScreen.run(entryID: entryID, run)
            return true
        }

        registerScreenCommand(
            commandID: ThunderstormMenuSearchProvider.searchCommandID,
            screenID: ThunderstormMenuSearchScreen.screenID
        )
        registerScreenCommand(
            commandID: ThunderstormDictionaryProvider.lookupCommandID,
            screenID: ThunderstormDictionaryScreen.screenID
        )

        ThunderstormHotkeyCatalog.registerCommandGroup(
            prefix: ThunderstormInputSourceProvider.idPrefix,
            id: "inputSources",
            title: String(localized: "Input sources"),
            order: 26
        )

        ThunderstormRowActions.register(id: "navigation.dictionary", placement: .primary) { result, _ in
            ThunderstormDictionaryProvider.rowActions(for: result)
        }

        ThunderstormWindowSwitcherInventory.shared.start()
        ThunderstormInputSourceProvider.shared.start()
    }

    /// A command whose hotkey and link open its screen the way the screen's
    /// own entry does: on its own, and pressed again it closes.
    private static func registerScreenCommand(commandID: String, screenID: String) {
        let commandEntryID = ThunderstormEntryID.command(commandID)
        ThunderstormEntryRunner.register(entryIDPrefix: commandEntryID) { entryID, run in
            guard entryID == commandEntryID else { return false }
            guard allowsHotkey(run, commandID: commandID) else { return false }
            return ThunderstormEntryRunner.run(
                entryID: ThunderstormHotkeysFeature.screenPrefix + screenID,
                run
            )
        }
    }

    /// A kind of result switched off on the Search results page takes its
    /// hotkeys with it, as every other command's.
    private static func allowsHotkey(_ run: ThunderstormEntryRun, commandID: String) -> Bool {
        run.origin != .hotkey || ThunderstormSearchSources.shared.allowsHotkey(forCommandID: commandID)
    }
}

// MARK: - Settings

/// Navigation's stored settings, by key.
///
/// - `thunderstormMenuSearchIncludesAppleMenu` (Bool, default false): menu
///   bar search reads the Apple menu too.
/// - `thunderstormMenuSearchExcludedApps` ([String] of bundle identifiers,
///   default empty): apps whose menus are never read.
/// - `thunderstormWindowSwitcherUsed` (Bool, internal, no longer written):
///   once set forever the first time the window switcher opened, which made
///   every Space change read every window of every app from then on. Kept
///   in the backup and settings-catalog deny lists for older Macs.
///
/// The window switcher's last use is kept in memory instead
/// (`windowSwitcherWasUsed`): the windows of each Space are noted as it is
/// visited only within 15 minutes of using the switcher, so they stay
/// reachable from the others while it is in use and cost nothing otherwise.
enum ThunderstormNavigationSettings {
    static let includesAppleMenuKey = "thunderstormMenuSearchIncludesAppleMenu"
    static let excludedMenuAppsKey = "thunderstormMenuSearchExcludedApps"
    static let windowSwitcherUsedKey = "thunderstormWindowSwitcherUsed"
    /// How long after the window switcher was last used Space changes keep
    /// noting windows.
    static let windowSwitcherRecentUse: TimeInterval = 15 * 60

    static var menuSearchIncludesAppleMenu: Bool {
        UserDefaults.standard.bool(forKey: includesAppleMenuKey)
    }

    @MainActor private static var windowSwitcherLastUsedAt: Date?

    /// True within `windowSwitcherRecentUse` of the switcher's last use.
    /// Setting it true stamps that use now.
    @MainActor
    static var windowSwitcherWasUsed: Bool {
        get {
            guard let windowSwitcherLastUsedAt else { return false }
            return Date().timeIntervalSince(windowSwitcherLastUsedAt) < windowSwitcherRecentUse
        }
        set {
            windowSwitcherLastUsedAt = newValue ? Date() : nil
        }
    }
}

/// The apps menu bar search leaves alone, by bundle identifier. Read from
/// the stored list every time, so a list brought in from a backup counts at
/// once.
@MainActor
final class ThunderstormMenuSearchExclusions: ObservableObject {
    static let shared = ThunderstormMenuSearchExclusions()

    @Published private(set) var bundleIDs: [String]

    private init() {
        bundleIDs = Self.stored()
    }

    func contains(_ bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        return Self.stored().contains(bundleID)
    }

    func add(_ bundleID: String) {
        var ids = Self.stored()
        guard !bundleID.isEmpty, !ids.contains(bundleID) else { return }
        ids.append(bundleID)
        save(ids)
    }

    func remove(_ bundleID: String) {
        var ids = Self.stored()
        guard let index = ids.firstIndex(of: bundleID) else { return }
        ids.remove(at: index)
        save(ids)
    }

    /// Picks up a list written elsewhere (a backup import).
    func reload() {
        let ids = Self.stored()
        if ids != bundleIDs { bundleIDs = ids }
    }

    private func save(_ ids: [String]) {
        UserDefaults.standard.set(ids, forKey: ThunderstormNavigationSettings.excludedMenuAppsKey)
        bundleIDs = ids
    }

    private static func stored() -> [String] {
        UserDefaults.standard.stringArray(forKey: ThunderstormNavigationSettings.excludedMenuAppsKey) ?? []
    }
}

// MARK: - Accessibility

/// The one permission navigation needs, asked the first time a feature
/// needs it.
@MainActor
enum ThunderstormNavigationAccess {
    /// True when Droppy may read other apps. Otherwise asks macOS once, or,
    /// once macOS has asked, says why in the pill with the way to System
    /// Settings.
    @discardableResult
    static func request(because reason: String) -> Bool {
        guard !AXIsProcessTrusted() else { return true }
        let asked = PermissionManager.shared.requestAccessibility(context: .userInitiated)
        if !asked {
            ThunderstormStatus.failure(reason) {
                PermissionManager.shared.openAccessibilitySettings()
            }
        }
        return false
    }

    static func openSettings() {
        PermissionManager.shared.openAccessibilitySettings()
    }
}

// MARK: - Work off the main thread

/// Where navigation's Accessibility calls run: never on the main thread,
/// never on the cooperative pool. Each call can wait on another app (a
/// quarter of a second at most, `WindowSnapEngine.messagingTimeout`), and a
/// menu read can take a second. Concurrent, so reading one app's menus never
/// holds up the windows of another.
enum ThunderstormNavigationWork {
    private static let queue = DispatchQueue(
        label: "app.getdroppy.thunderstorm.navigation",
        qos: .userInitiated,
        attributes: .concurrent
    )

    /// `qos` lowers work nobody waits on (a read ahead of a query, a Space
    /// change) below what the user asked for; the queue's own is for the
    /// latter.
    @discardableResult
    static func run<T: Sendable>(
        qos: DispatchQoS = .userInitiated,
        _ body: @escaping @Sendable () -> T
    ) async -> T {
        let flags: DispatchWorkItemFlags = qos == .userInitiated ? [] : .enforceQoS
        return await withOneShotContinuation { continuation in
            queue.async(qos: qos, flags: flags) {
                continuation.resume(returning: body())
            }
        }
    }
}
