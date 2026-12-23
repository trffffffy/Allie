import DroppyKit
//
//  ThunderstormCommandHotkeys.swift
//  Droppy
//
//  A global hotkey for any launcher entry: an app, a System Settings page,
//  a Droppy or droplet command, a quicklink, snippet or script, an Apple
//  Shortcut, an extension's command, a droplet's page, and whatever entry a
//  feature adds later. The hotkey hangs off the entry's id in the entry store
//  (`ThunderstormEntryStore`), is recorded on the Shortcuts page in
//  Thunderstorm's section, and runs through `ThunderstormEntryRunner`, the one
//  path every entry kind runs by id. A hotkey can also be a modifier tapped
//  twice ("double-tap L⌘", `ModifierDoubleTapMonitor`).
//
//  Lifecycle: removing an entry removes its hotkey (the entry store prunes
//  deleted library entries); entries that are certainly gone are swept once
//  shortly after launch; hiding an entry keeps its hotkey; a kind of result
//  switched off on the Search results page disables its hotkeys (checked as
//  each one fires, so switching it back on needs nothing re-armed).
//

import AppKit
import Foundation

@MainActor
final class ThunderstormCommandHotkeys {
    static let shared = ThunderstormCommandHotkeys()
    /// Where the chords were kept before entries, by command id. Read once by
    /// the entry store's migration and left as it was.
    static let storageKey = "thunderstormCommandHotkeys"

    private var hotKeys: [String: GlobalHotKey] = [:]
    /// What is armed right now, by entry id, so a store change that touched
    /// no hotkey (an alias, a hidden entry) re-registers nothing.
    private var armed: [String: SavedShortcut]?
    private var libraryObserver: NSObjectProtocol?
    private var entryObserver: NSObjectProtocol?
    private var didScheduleOrphanSweep = false

    private init() {
        // Both on the next main-queue turn, never inline: the entry store
        // posts its change from its own first initialisation (pruning what
        // was deleted while Droppy was not running), and an inline handler
        // reading `ThunderstormEntryStore.shared` there would re-enter that
        // initialisation (the recursive-once trap).
        //
        // A deleted quicklink takes its hotkey with it, and a new one shows up
        // on the Shortcuts page ready to be given one.
        libraryObserver = NotificationCenter.default.addObserver(
            forName: ThunderstormLibrary.didChange,
            object: nil,
            queue: .main
        ) { _ in
            MainThreadDispatch.async {
                ThunderstormCommandHotkeys.shared.reloadIfChanged()
                ShortcutCatalog.notify()
            }
        }
        // A hotkey set elsewhere (a backup import, the pruning of a deleted
        // entry) arms or disarms here too. One set on the Shortcuts page is
        // already armed by the time this runs, so it changes nothing here.
        entryObserver = NotificationCenter.default.addObserver(
            forName: ThunderstormEntryStore.didChange,
            object: nil,
            queue: .main
        ) { _ in
            MainThreadDispatch.async {
                if ThunderstormCommandHotkeys.shared.reloadIfChanged() {
                    ShortcutCatalog.notify()
                }
            }
        }
    }

    // MARK: - Reading and writing

    func shortcut(forEntryID entryID: String) -> SavedShortcut? {
        ThunderstormEntryStore.shared.hotkey(for: entryID)
    }

    /// Saves `shortcut` (nil clears it) on the entry and re-arms.
    func setShortcut(_ shortcut: SavedShortcut?, forEntryID entryID: String, title: String?) {
        ThunderstormEntryStore.shared.setHotkey(shortcut, for: entryID, title: title)
        reload()
    }

    /// The command-id form the library rows used before entries.
    func shortcut(for commandID: String) -> SavedShortcut? {
        shortcut(forEntryID: ThunderstormEntryID.command(commandID))
    }

    func setShortcut(_ shortcut: SavedShortcut?, for commandID: String) {
        setShortcut(
            shortcut,
            forEntryID: ThunderstormEntryID.command(commandID),
            title: ThunderstormCommandCatalog.shared.descriptor(forCommandID: commandID)?.title
        )
    }

    // MARK: - Arming

    /// Re-arms every hotkey. Nothing is armed while Thunderstorm is off.
    /// Runs at launch, before any search model exists, so the features that
    /// register entry kinds are bootstrapped first.
    func reload() {
        ThunderstormBootstrap.run()
        isStopped = false
        arm(wanted())
        scheduleOrphanSweepIfNeeded()
    }

    /// Re-arms only when the set of hotkeys changed. True when it did.
    @discardableResult
    func reloadIfChanged() -> Bool {
        let wanted = wanted()
        guard wanted != armed else { return false }
        arm(wanted)
        return true
    }

    /// Disarms every hotkey, whatever the flags say. The off paths call it
    /// (`ThunderstormWindowController.stopEverything`), and it holds until
    /// Thunderstorm's own start reloads.
    func removeAll() {
        isStopped = true
        clearHotKeys()
        ModifierDoubleTapMonitor.shared.setTriggers([:])
        armed = [:]
    }

    /// Set by `removeAll`, cleared by the next `reload` (Thunderstorm's own
    /// start): a library or entry change in between re-arms nothing, for the
    /// same reason `removeAll` ignores the flags.
    private var isStopped = false

    private func wanted() -> [String: SavedShortcut] {
        guard !isStopped, ThunderstormWindowController.isOn else { return [:] }
        return ThunderstormEntryStore.shared.hotkeys
    }

    private func arm(_ wanted: [String: SavedShortcut]) {
        // Every old registration goes before the new ones, so a chord moved
        // from one entry to another never meets itself.
        clearHotKeys()
        var doubleTaps: [Int: @MainActor () -> Void] = [:]
        for (entryID, chord) in wanted {
            if let modifierKeyCode = chord.doubleTapModifierKeyCode {
                doubleTaps[modifierKeyCode] = {
                    ThunderstormCommandHotkeys.shared.fire(entryID)
                }
                continue
            }
            // Modifiers alone would fire on every bare press of them.
            guard !KeyCodeHelper.isModifierKey(code: UInt16(chord.hotKeyChord.keyCode)) else { continue }
            hotKeys[entryID] = GlobalHotKey(
                keyCode: chord.keyCode,
                modifiers: chord.modifiers,
                enableIOHIDFallback: false
            ) { [weak self] in
                self?.fire(entryID)
            }
        }
        ModifierDoubleTapMonitor.shared.setTriggers(doubleTaps)
        armed = wanted
    }

    private func clearHotKeys() {
        for hotKey in hotKeys.values { hotKey.invalidate() }
        hotKeys.removeAll()
    }

    private func fire(_ entryID: String) {
        // A chord that outlived Thunderstorm being turned off does nothing.
        guard ThunderstormWindowController.isOn else { return }
        ThunderstormEntryRunner.runFromHotkey(entryID)
    }

    // MARK: - Orphans

    /// Once per launch, a few seconds in: hotkeys of entries that are
    /// certainly gone (an uninstalled app, a System Settings page macOS
    /// dropped) go. Library entries are pruned by the entry store itself.
    private func scheduleOrphanSweepIfNeeded() {
        guard !didScheduleOrphanSweep, ThunderstormWindowController.isOn else { return }
        didScheduleOrphanSweep = true
        MainThreadDispatch.asyncAfter(.now() + 8) {
            ThunderstormCommandHotkeys.shared.sweepOrphans()
        }
    }

    func sweepOrphans() {
        let store = ThunderstormEntryStore.shared
        store.pruneRemovedLibraryEntries()
        for entryID in store.hotkeys.keys.sorted() where Self.isCertainlyGone(entryID) {
            store.setHotkey(nil, for: entryID)
        }
    }

    /// Only what is known for certain. A droplet switched off, a script
    /// folder on an unplugged disk or an extension mid-update proves nothing,
    /// and an app on a disk that is not mounted keeps its hotkey too.
    static func isCertainlyGone(_ entryID: String) -> Bool {
        switch ThunderstormEntryID.kind(of: entryID) {
        case .app:
            if let path = ThunderstormEntryID.appPath(of: entryID) {
                return isOnMountedVolume(path) && !FileManager.default.fileExists(atPath: path)
            }
            if let bundleIdentifier = ThunderstormEntryID.bundleIdentifier(of: entryID) {
                return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) == nil
            }
            return false
        case .setting:
            guard let id = ThunderstormEntryID.settingID(of: entryID) else { return false }
            return MacSystemSettingsCatalog.entry(id: id) == nil
                && ThunderstormSettingsPages.category(forSearchAnchor: id) == nil
        case .command, .integration, .unknown:
            return false
        }
    }

    private static func isOnMountedVolume(_ path: String) -> Bool {
        let components = URL(fileURLWithPath: path).pathComponents
        guard components.count > 2, components[1] == "Volumes" else { return true }
        return FileManager.default.fileExists(atPath: "/Volumes/" + components[2])
    }

    // MARK: - Argument prefill

    /// What to type into the launcher for a quicklink or script that needs
    /// an argument (its keyword and a space), or nil for one that does not.
    /// A pinned one opened from the idle listing waits the same way.
    func argumentPrefill(for commandID: String) -> String? {
        if let quicklink = ThunderstormQuicklinkStore.shared.quicklinks.first(where: {
            "quicklink:\($0.id.uuidString)" == commandID
        }), quicklink.takesArgument {
            return (quicklink.keyword.isEmpty ? quicklink.name : quicklink.keyword) + " "
        }
        // A script read from its file when the first read of the scripts
        // folder has not landed yet, as its hotkey does.
        let scripts = ThunderstormScriptCommandProvider.shared
        if scripts.owns(commandID), !commandID.contains("|"),
           let script = scripts.runnableScript(atPath: scripts.payload(of: commandID)),
           !script.argumentPlaceholders.isEmpty {
            return script.title + " "
        }
        return nil
    }
}
