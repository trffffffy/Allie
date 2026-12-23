import DroppyKit
//
//  ThunderstormHotkeyCatalog.swift
//  Droppy
//
//  Every launcher entry a hotkey can be given, in groups, for Thunderstorm's
//  section on the Shortcuts page (the only place a hotkey is recorded): your
//  library, Droppy's and the Mac's commands, Apple Shortcuts, extensions,
//  System Settings pages, droplet pages and applications.
//
//  Built from the same sources the launcher searches, so an entry a feature
//  adds as a command (a library provider's command, a droplet's) is listed
//  the day it lands. An entry kind that is not a command registers a source
//  (`registerSource`), and a family of commands that wants its own group
//  registers a prefix (`registerCommandGroup`). An entry that has a hotkey
//  but is not available right now (its droplet off, its app on an unplugged
//  disk) is still listed, under its last known name, so its hotkey can be
//  seen and cleared. ⌘K "Set Hotkey…" adds the entry it was chosen on, in
//  case no list holds it.
//

import AppKit
import Foundation

/// One entry a hotkey can be given.
struct ThunderstormHotkeyEntry {
    let entryID: String
    let title: String
    var subtitle: String?
}

/// A titled group of them, one folding group on the Shortcuts page.
struct ThunderstormHotkeyGroup {
    let id: String
    let title: String
    var entries: [ThunderstormHotkeyEntry]
}

@MainActor
enum ThunderstormHotkeyCatalog {
    /// The Shortcuts page section the rows live in.
    static let sectionID = "shortcuts-thunderstorm"

    private struct Source {
        let id: String
        let title: String
        let order: Int
        let entries: @MainActor () -> [ThunderstormHotkeyEntry]
    }

    private struct CommandGroup {
        let prefix: String
        let id: String
        let title: String
        let order: Int
    }

    private static var sources: [Source] = []
    private static var commandGroups: [CommandGroup] = []
    /// Entries ⌘K "Set Hotkey…" was chosen on this session, by id, with the
    /// name to list them under.
    private static var requested: [String: String] = [:]

    // MARK: - Registration

    /// A group of entries that are not commands in the command catalog (a
    /// registered screen, a window layout kept elsewhere). `order` places it
    /// among the built-in groups (library 10, commands 20, Apple Shortcuts
    /// 30, extensions 40, System Settings 50, Allie settings 55, droplets
    /// 60, applications 70).
    static func registerSource(
        id: String,
        title: String,
        order: Int,
        entries: @escaping @MainActor () -> [ThunderstormHotkeyEntry]
    ) {
        sources.removeAll { $0.id == id }
        sources.append(Source(id: id, title: title, order: order, entries: entries))
    }

    /// Commands whose id starts with `prefix` ("layout:", "ai:") get a group
    /// of their own instead of joining Commands.
    static func registerCommandGroup(prefix: String, id: String, title: String, order: Int) {
        commandGroups.removeAll { $0.prefix == prefix }
        commandGroups.append(CommandGroup(prefix: prefix, id: id, title: title, order: order))
    }

    /// Lists `entryID` from now on, under `title`, whether or not a source
    /// holds it (⌘K "Set Hotkey…").
    static func noteRequested(entryID: String, title: String) {
        requested[entryID] = title
    }

    // MARK: - Ids

    /// The row's id on the Shortcuts page, which is also its search anchor.
    /// A command keeps the id its row had before entries
    /// ("shortcuts-thunderstorm-quicklink:…").
    static func anchorID(forEntryID entryID: String) -> String {
        let suffix = ThunderstormEntryID.commandID(of: entryID) ?? entryID
        return "\(sectionID)-\(suffix)"
    }

    // MARK: - Groups

    static func groups() -> [ThunderstormHotkeyGroup] {
        ThunderstormBootstrap.run()
        var ordered: [(order: Int, group: ThunderstormHotkeyGroup)] = []
        var listed: Set<String> = []

        func add(_ id: String, _ title: String, order: Int, _ entries: [ThunderstormHotkeyEntry]) {
            var kept: [ThunderstormHotkeyEntry] = []
            for entry in entries where listed.insert(entry.entryID).inserted {
                kept.append(entry)
            }
            if let index = ordered.firstIndex(where: { $0.group.id == id }) {
                ordered[index].group.entries += kept
            } else {
                ordered.append((order: order, group: ThunderstormHotkeyGroup(id: id, title: title, entries: kept)))
            }
        }

        // Commands, split into the library, Apple Shortcuts, extensions,
        // registered families and everything else.
        var library: [ThunderstormHotkeyEntry] = []
        var shortcuts: [ThunderstormHotkeyEntry] = []
        var extensions: [ThunderstormHotkeyEntry] = []
        var commands: [ThunderstormHotkeyEntry] = []
        var families: [String: [ThunderstormHotkeyEntry]] = [:]
        for descriptor in ThunderstormCommandCatalog.shared.launcherDescriptors {
            let entry = ThunderstormHotkeyEntry(
                entryID: ThunderstormEntryID.command(descriptor.id),
                title: descriptor.title,
                subtitle: descriptor.subtitle.isEmpty ? nil : descriptor.subtitle
            )
            if let family = commandGroups.first(where: { descriptor.id.hasPrefix($0.prefix) }) {
                families[family.id, default: []].append(entry)
            } else if Self.isLibraryCommand(descriptor.id) {
                library.append(entry)
            } else if descriptor.id.hasPrefix("shortcut:") {
                shortcuts.append(entry)
            } else if descriptor.id.hasPrefix("extension:") {
                extensions.append(entry)
            } else {
                commands.append(entry)
            }
        }
        add("library", String(localized: "Your library"), order: 10, library)
        add("commands", String(localized: "Commands"), order: 20, commands)
        add("appleShortcuts", String(localized: "Apple Shortcuts"), order: 30, shortcuts)
        add("extensions", String(localized: "Extensions"), order: 40, extensions)
        for family in commandGroups {
            add(family.id, family.title, order: family.order, families[family.id] ?? [])
        }

        add("systemSettings", String(localized: "System Settings"), order: 50, MacSystemSettingsCatalog.allEntries.map { page in
            ThunderstormHotkeyEntry(
                entryID: ThunderstormEntryID.setting(page.id),
                title: page.title,
                subtitle: page.subtitle.isEmpty ? nil : page.subtitle
            )
        })

        add("droplets", String(localized: "Droplets"), order: 60, ThunderstormIntegrationCatalog.shared.launcherDescriptors.map { descriptor in
            ThunderstormHotkeyEntry(
                entryID: ThunderstormEntryID.integration(descriptor.id),
                title: descriptor.title,
                subtitle: descriptor.subtitle.isEmpty ? nil : descriptor.subtitle
            )
        })

        add("applications", String(localized: "Applications"), order: 70, ThunderstormHotkeyApplications.shared.entries())

        for source in sources {
            add(source.id, source.title, order: source.order, source.entries())
        }

        // Entries with a hotkey, or asked for from ⌘K, that no list above
        // holds right now: under their kind's group, with their last name.
        let store = ThunderstormEntryStore.shared
        var stragglers = Set(store.hotkeys.keys)
        stragglers.formUnion(requested.keys)
        for entryID in stragglers.sorted() where !listed.contains(entryID) {
            let title = requested[entryID] ?? ThunderstormEntryResolver.title(for: entryID)
            let available = isAvailable(entryID)
            let entry = ThunderstormHotkeyEntry(
                entryID: entryID,
                title: title,
                subtitle: available ? nil : String(localized: "Not available right now.")
            )
            let group = fallbackGroup(for: entryID)
            add(group.id, group.title, order: group.order, [entry])
        }

        return ordered
            .sorted { $0.order < $1.order }
            .map(\.group)
            .filter { !$0.entries.isEmpty }
    }

    // MARK: - Helpers

    private static func isLibraryCommand(_ commandID: String) -> Bool {
        commandID.hasPrefix("quicklink:") || commandID.hasPrefix("snippet:") || commandID.hasPrefix("script:")
    }

    private static func isAvailable(_ entryID: String) -> Bool {
        if ThunderstormEntryResolver.row(for: entryID) != nil { return true }
        if let id = ThunderstormEntryID.settingID(of: entryID) {
            return ThunderstormSettingsPages.category(forSearchAnchor: id) != nil
        }
        return false
    }

    private static func fallbackGroup(for entryID: String) -> (id: String, title: String, order: Int) {
        switch ThunderstormEntryID.kind(of: entryID) {
        case .app:
            return ("applications", String(localized: "Applications"), 70)
        case .setting:
            if let id = ThunderstormEntryID.settingID(of: entryID), MacSystemSettingsCatalog.entry(id: id) != nil {
                return ("systemSettings", String(localized: "System Settings"), 50)
            }
            return ("droppySettings", String(localized: "Allie settings"), 55)
        case .integration:
            return ("droplets", String(localized: "Droplets"), 60)
        case .command:
            let commandID = ThunderstormEntryID.commandID(of: entryID) ?? ""
            if let family = commandGroups.first(where: { commandID.hasPrefix($0.prefix) }) {
                return (family.id, family.title, family.order)
            }
            if isLibraryCommand(commandID) { return ("library", String(localized: "Your library"), 10) }
            if commandID.hasPrefix("shortcut:") { return ("appleShortcuts", String(localized: "Apple Shortcuts"), 30) }
            if commandID.hasPrefix("extension:") { return ("extensions", String(localized: "Extensions"), 40) }
            return ("commands", String(localized: "Commands"), 20)
        case .unknown:
            for source in sources where source.entries().contains(where: { $0.entryID == entryID }) {
                return (source.id, source.title, source.order)
            }
            return ("other", String(localized: "Other"), 90)
        }
    }
}

/// The installed applications, read once off the main thread (the same walk
/// the launcher's index makes) and kept for the session. Until the walk
/// lands the Applications group lists the apps that have a hotkey; when it
/// lands the Shortcuts page rebuilds.
@MainActor
final class ThunderstormHotkeyApplications {
    static let shared = ThunderstormHotkeyApplications()

    private var loaded: [ThunderstormHotkeyEntry]?
    private var isLoading = false

    private init() {}

    func entries() -> [ThunderstormHotkeyEntry] {
        if let loaded { return loaded }
        load()
        return []
    }

    private func load() {
        guard !isLoading else { return }
        isLoading = true
        Task.detached(priority: .utility) {
            let items = ThunderstormAppIndex.installedApplications()
            let found: [(entryID: String, title: String)] = items.map { item in
                (
                    entryID: item.entryID ?? ThunderstormEntryID.app(path: item.path, bundleIdentifier: item.bundleIdentifier),
                    title: item.title
                )
            }
            await MainActor.run {
                let applications = ThunderstormHotkeyApplications.shared
                applications.loaded = found.map { ThunderstormHotkeyEntry(entryID: $0.entryID, title: $0.title) }
                applications.isLoading = false
                ShortcutCatalog.notify()
            }
        }
    }
}
