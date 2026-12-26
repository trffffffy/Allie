import AllieKit
//
//  VelaEntryStore.swift
//  Droppy
//
//  What the user told the launcher about each entry, kept by entry id
//  (`VelaEntryID`): its alias, whether it is hidden from search, and
//  its hotkey. One store and one migration, so every entry type has all of
//  it. Favourites keep their own order (`VelaFavoritesStore`, keyed
//  by the same ids) and learned ranking stays in `VelaUsageStore`.
//
//  Kept as one JSON file in Vela's folder, written on each change.
//  The first launch with this store reads the app aliases and the command
//  hotkeys out of their old places and leaves those places as they were,
//  so an older Droppy still finds its own.
//

import AppKit
import Combine
import Foundation

struct VelaEntryRecord: Codable, Equatable {
    /// The first is the alias the row shows. A new assignment keeps one; a
    /// migrated app that had several keeps them all.
    var aliases: [String] = []
    var isHidden = false
    var hotkey: SavedShortcut?
    /// The entry's title when it was last named here, for the settings lists
    /// when the entry itself cannot be found (an app on an unplugged disk).
    var title: String?

    init(aliases: [String] = [], isHidden: Bool = false, hotkey: SavedShortcut? = nil, title: String? = nil) {
        self.aliases = aliases
        self.isHidden = isHidden
        self.hotkey = hotkey
        self.title = title
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        aliases = try container.decodeIfPresent([String].self, forKey: .aliases) ?? []
        isHidden = try container.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
        hotkey = try container.decodeIfPresent(SavedShortcut.self, forKey: .hotkey)
        title = try container.decodeIfPresent(String.self, forKey: .title)
    }

    /// Nothing left worth keeping: the record goes.
    var isEmpty: Bool {
        aliases.isEmpty && !isHidden && hotkey == nil
    }
}

/// How a typed query meets an alias. Ordered weakest to strongest.
enum VelaAliasMatch: Int, Comparable {
    /// The query is inside the alias: ranks like any other name.
    case contains
    /// The query starts a word of the alias: ranks like any other name.
    case wordPrefix
    /// The alias starts with the query: above every other prefix.
    case prefix
    /// The query is the whole alias: that entry first, above learning.
    case exact

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

@MainActor
final class VelaEntryStore: ObservableObject {
    static let shared = VelaEntryStore()

    /// Posted after every change. The launcher re-runs what it shows.
    static let didChange = Notification.Name("VelaEntryStore.didChange")

    /// Aliases are short labels, not sentences. Longer input is cut rather
    /// than refused so the field never fights the user.
    nonisolated static let maximumAliasLength = 48

    private struct StoredFile: Codable {
        var version = 1
        var records: [String: VelaEntryRecord] = [:]
    }

    private static let file = VelaJSONFile<StoredFile>(name: "Entries.json")

    @Published private(set) var records: [String: VelaEntryRecord] = [:]

    /// Normalized alias -> the entry it belongs to. Built from `records`.
    private var aliasOwners: [String: String] = [:]
    private(set) var hiddenEntryIDs: Set<String> = []
    private var libraryObserver: NSObjectProtocol?

    private init() {
        if let stored = Self.file.load() {
            records = stored.records.filter { !$0.value.isEmpty }
        } else {
            records = Self.migratedRecords()
            persist(notifying: false)
        }
        rebuildIndexes()
        pruneRemovedLibraryEntries()

        // A deleted quicklink, snippet, script or extension takes its alias,
        // hidden state and hotkey with it.
        libraryObserver = NotificationCenter.default.addObserver(
            forName: VelaLibrary.didChange,
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                VelaEntryStore.shared.pruneRemovedLibraryEntries()
            }
        }
    }

    // MARK: - Reading

    func record(for entryID: String) -> VelaEntryRecord? {
        records[entryID]
    }

    var hasAliases: Bool { !aliasOwners.isEmpty }
    var hasHiddenEntries: Bool { !hiddenEntryIDs.isEmpty }

    /// Whether anything here can change what a search returns, so the search
    /// can skip its entry pass entirely when nothing is set.
    var affectsSearch: Bool { hasAliases || hasHiddenEntries }

    func aliases(for entryID: String) -> [String] {
        records[entryID]?.aliases ?? []
    }

    /// The alias a row shows after its title.
    func alias(for entryID: String) -> String? {
        records[entryID]?.aliases.first
    }

    func isHidden(_ entryID: String) -> Bool {
        hiddenEntryIDs.contains(entryID)
    }

    func hotkey(for entryID: String) -> SavedShortcut? {
        records[entryID]?.hotkey
    }

    /// Every entry with a hotkey.
    var hotkeys: [String: SavedShortcut] {
        var result: [String: SavedShortcut] = [:]
        for (entryID, record) in records {
            if let hotkey = record.hotkey { result[entryID] = hotkey }
        }
        return result
    }

    /// Every entry with an alias, by entry id, aliases in their stored order.
    var aliasedEntryIDs: [String] {
        records.compactMap { $0.value.aliases.isEmpty ? nil : $0.key }.sorted()
    }

    /// The entry a whole alias belongs to.
    func entryID(forAlias alias: String) -> String? {
        let normalized = VelaStringUtilities.normalized(alias)
        guard !normalized.isEmpty else { return nil }
        return aliasOwners[normalized]
    }

    /// Path-free alias map for the app index: app entry id -> aliases.
    func appAliasMap() -> [String: [String]] {
        var map: [String: [String]] = [:]
        for (entryID, record) in records where !record.aliases.isEmpty && VelaEntryID.kind(of: entryID) == .app {
            map[entryID] = record.aliases
        }
        return map
    }

    /// The best way each aliased entry meets `normalizedQuery`. Scattered
    /// letters never match an alias.
    func aliasMatches(forNormalizedQuery normalizedQuery: String) -> [String: VelaAliasMatch] {
        guard !normalizedQuery.isEmpty, !aliasOwners.isEmpty else { return [:] }
        var matches: [String: VelaAliasMatch] = [:]
        for (alias, entryID) in aliasOwners {
            let match: VelaAliasMatch
            if alias == normalizedQuery {
                match = .exact
            } else if alias.hasPrefix(normalizedQuery) {
                match = .prefix
            } else if VelaStringUtilities.containsWordPrefix(alias, query: normalizedQuery) {
                match = .wordPrefix
            } else if alias.contains(normalizedQuery) {
                match = .contains
            } else {
                continue
            }
            if let existing = matches[entryID], existing >= match { continue }
            matches[entryID] = match
        }
        return matches
    }

    /// "alias rest": the entry a query opens with by its whole alias and a
    /// space, and what was typed after it. The longest alias wins, so an
    /// alias with a space in it is found too.
    func aliasArgument(in query: String) -> (entryID: String, alias: String, remainder: String)? {
        guard !aliasOwners.isEmpty else { return nil }
        let trimmedLeading = String(query.drop(while: { $0.isWhitespace }))
        var best: (entryID: String, alias: String, remainder: String)?
        var index = trimmedLeading.startIndex
        while index < trimmedLeading.endIndex {
            if trimmedLeading[index].isWhitespace {
                let head = String(trimmedLeading[..<index])
                if let owner = aliasOwners[VelaStringUtilities.normalized(head)] {
                    let remainder = String(trimmedLeading[index...]).trimmingCharacters(in: .whitespaces)
                    best = (owner, head, remainder)
                }
            }
            index = trimmedLeading.index(after: index)
        }
        return best
    }

    // MARK: - Aliases

    enum AliasAssignment: Equatable {
        case assigned
        case removed
        case unchanged
        /// Another entry has this alias; nothing was changed.
        case conflict(ownerEntryID: String)
    }

    /// Gives `entryID` this one alias, replacing whatever it had. Empty
    /// removes it. Refuses an alias another entry has unless `takingOver`,
    /// which moves it here.
    @discardableResult
    func setAlias(_ alias: String, for entryID: String, title: String?, takingOver: Bool = false) -> AliasAssignment {
        let cleaned = Self.sanitizedAlias(alias)
        var record = records[entryID] ?? VelaEntryRecord()
        if cleaned.isEmpty {
            guard !record.aliases.isEmpty else { return .unchanged }
            record.aliases = []
            store(record, for: entryID)
            return .removed
        }
        if record.aliases == [cleaned] { return .unchanged }

        let normalized = VelaStringUtilities.normalized(cleaned)
        if let owner = aliasOwners[normalized], owner != entryID {
            guard takingOver else { return .conflict(ownerEntryID: owner) }
            if var ownerRecord = records[owner] {
                ownerRecord.aliases.removeAll { VelaStringUtilities.normalized($0) == normalized }
                records[owner] = ownerRecord.isEmpty ? nil : ownerRecord
            }
        }
        record.aliases = [cleaned]
        if let title, !title.isEmpty { record.title = title }
        store(record, for: entryID)
        return .assigned
    }

    /// Renames one of an entry's aliases in place (the settings field), with
    /// the same refusal `setAlias` makes.
    @discardableResult
    func renameAlias(_ old: String, to new: String, for entryID: String, takingOver: Bool = false) -> AliasAssignment {
        guard var record = records[entryID], let index = record.aliases.firstIndex(of: old) else {
            return setAlias(new, for: entryID, title: nil, takingOver: takingOver)
        }
        let cleaned = Self.sanitizedAlias(new)
        guard !cleaned.isEmpty else { return .unchanged }
        guard cleaned != old else { return .unchanged }
        let normalized = VelaStringUtilities.normalized(cleaned)
        if let owner = aliasOwners[normalized], owner != entryID {
            guard takingOver else { return .conflict(ownerEntryID: owner) }
            if var ownerRecord = records[owner] {
                ownerRecord.aliases.removeAll { VelaStringUtilities.normalized($0) == normalized }
                records[owner] = ownerRecord.isEmpty ? nil : ownerRecord
            }
        }
        record.aliases[index] = cleaned
        // Two spellings of one alias on one entry say the same thing once.
        var seen = Set<String>()
        record.aliases = record.aliases.filter { seen.insert(VelaStringUtilities.normalized($0)).inserted }
        store(record, for: entryID)
        return .assigned
    }

    func removeAlias(_ alias: String, from entryID: String) {
        guard var record = records[entryID] else { return }
        let before = record.aliases.count
        record.aliases.removeAll { $0 == alias }
        guard record.aliases.count != before else { return }
        store(record, for: entryID)
    }

    /// Trims, collapses whitespace runs and caps the length. Static so a
    /// field can show exactly what will be stored.
    nonisolated static func sanitizedAlias(_ raw: String) -> String {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard collapsed.count > maximumAliasLength else { return collapsed }
        return String(collapsed.prefix(maximumAliasLength))
    }

    // MARK: - Hidden

    func setHidden(_ hidden: Bool, for entryID: String, title: String?) {
        var record = records[entryID] ?? VelaEntryRecord()
        guard record.isHidden != hidden else { return }
        record.isHidden = hidden
        if hidden, let title, !title.isEmpty { record.title = title }
        store(record, for: entryID)
    }

    // MARK: - Hotkeys

    /// The hotkey hangs off the entry like everything else here; the
    /// Shortcuts page records it (`VelaCommandHotkeys`).
    func setHotkey(_ hotkey: SavedShortcut?, for entryID: String, title: String? = nil) {
        var record = records[entryID] ?? VelaEntryRecord()
        guard record.hotkey != hotkey else { return }
        record.hotkey = hotkey
        if let title, !title.isEmpty { record.title = title }
        store(record, for: entryID)
    }

    // MARK: - Forgetting

    /// The entry itself is gone (deleted, uninstalled): everything kept for
    /// it goes too, its favourite included.
    func forget(_ entryID: String) {
        VelaFavoritesStore.shared.forget(entryID)
        guard records[entryID] != nil else { return }
        records[entryID] = nil
        rebuildIndexes()
        persist()
    }

    /// Library entries whose quicklink, snippet, script or extension is gone.
    /// Only sources that know for certain: a script folder on an unplugged
    /// disk proves nothing, and an Apple Shortcut list that failed to load
    /// proves nothing either, so those keep their data.
    func pruneRemovedLibraryEntries() {
        var removed: [String] = []
        for entryID in records.keys {
            guard let commandID = VelaEntryID.commandID(of: entryID),
                  Self.isRemovedLibraryCommand(commandID) else { continue }
            removed.append(entryID)
        }
        let favorites = VelaFavoritesStore.shared
        for key in favorites.keys {
            guard let commandID = VelaEntryID.commandID(of: key),
                  Self.isRemovedLibraryCommand(commandID) else { continue }
            favorites.forget(key)
        }
        guard !removed.isEmpty else { return }
        for entryID in removed { records[entryID] = nil }
        rebuildIndexes()
        persist()
    }

    /// The id prefix of an extension linked in developer mode
    /// (`VelaExtensionDeveloper.linkedExtensions`).
    private static let developmentExtensionIDPrefix = "dev."

    private static func isRemovedLibraryCommand(_ commandID: String) -> Bool {
        if commandID.hasPrefix("quicklink:") {
            let payload = String(commandID.dropFirst("quicklink:".count))
            guard let id = UUID(uuidString: payload) else { return false }
            return !VelaQuicklinkStore.shared.quicklinks.contains { $0.id == id }
        }
        if commandID.hasPrefix("snippet:") {
            let payload = String(commandID.dropFirst("snippet:".count))
            guard let id = UUID(uuidString: payload) else { return false }
            return !VelaSnippetStore.shared.snippets.contains { $0.id == id }
        }
        if commandID.hasPrefix("script:") {
            let path = String(commandID.dropFirst("script:".count))
            let folder = URL(fileURLWithPath: path).deletingLastPathComponent().path
            let fileManager = FileManager.default
            return fileManager.fileExists(atPath: folder) && !fileManager.fileExists(atPath: path)
        }
        if commandID.hasPrefix("extension:"),
           commandID != VelaExtensionCommandProvider.storeCommandID,
           commandID != VelaExtensionCommandProvider.importCommandID {
            // A folder added in developer mode is listed only while developer
            // mode is on and its folder reads: switched off, or on a disk that
            // is not mounted, its commands are not gone. Unlinking it forgets
            // them itself (`VelaExtensionStore.uninstall`).
            if commandID.dropFirst("extension:".count).hasPrefix(Self.developmentExtensionIDPrefix) {
                return false
            }
            return VelaExtensionCommandProvider.shared.resolve(commandID) == nil
        }
        return false
    }

    // MARK: - Backup

    /// Every record, for a backup. Hotkeys are device-specific chords but
    /// travel with the rest; the backup decides what it keeps.
    func exportRecords() -> [String: VelaEntryRecord] {
        records
    }

    /// Adds records from a backup without replacing anything set here: an
    /// alias another entry already has is skipped, hidden states and
    /// hotkeys only fill what is empty.
    func importRecords(_ incoming: [String: VelaEntryRecord]) {
        var changed = false
        for (entryID, record) in incoming {
            var current = records[entryID] ?? VelaEntryRecord()
            for alias in record.aliases {
                let normalized = VelaStringUtilities.normalized(Self.sanitizedAlias(alias))
                guard !normalized.isEmpty, aliasOwners[normalized] == nil,
                      !current.aliases.contains(where: { VelaStringUtilities.normalized($0) == normalized }) else { continue }
                current.aliases.append(Self.sanitizedAlias(alias))
                aliasOwners[normalized] = entryID
                changed = true
            }
            if record.isHidden, !current.isHidden {
                current.isHidden = true
                changed = true
            }
            if current.hotkey == nil, let hotkey = record.hotkey {
                current.hotkey = hotkey
                changed = true
            }
            if current.title == nil { current.title = record.title }
            records[entryID] = current.isEmpty ? nil : current
        }
        guard changed else { return }
        rebuildIndexes()
        persist()
    }

    // MARK: - Storage

    private func store(_ record: VelaEntryRecord, for entryID: String) {
        records[entryID] = record.isEmpty ? nil : record
        rebuildIndexes()
        persist()
    }

    private func rebuildIndexes() {
        var owners: [String: String] = [:]
        var hidden: Set<String> = []
        // Sorted so two entries that share an alias from before aliases were
        // unique resolve the same way on every launch.
        for entryID in records.keys.sorted() {
            guard let record = records[entryID] else { continue }
            for alias in record.aliases {
                let normalized = VelaStringUtilities.normalized(alias)
                guard !normalized.isEmpty, owners[normalized] == nil else { continue }
                owners[normalized] = entryID
            }
            if record.isHidden { hidden.insert(entryID) }
        }
        aliasOwners = owners
        hiddenEntryIDs = hidden
    }

    private func persist(notifying: Bool = true) {
        Self.file.save(StoredFile(records: records))
        guard notifying else { return }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    // MARK: - Migration

    /// The app aliases (by bundle path) and the command hotkeys (by command
    /// id) from before this store, moved onto entry ids.
    private static func migratedRecords() -> [String: VelaEntryRecord] {
        var records: [String: VelaEntryRecord] = [:]
        let defaults = UserDefaults.standard

        if let data = defaults.data(forKey: AppPreferenceKey.velaAppAliases),
           let aliases = try? JSONDecoder().decode([VelaAppAlias].self, from: data) {
            for entry in aliases {
                let path = entry.path.trimmingCharacters(in: .whitespacesAndNewlines)
                let alias = sanitizedAlias(entry.alias)
                guard !path.isEmpty, !alias.isEmpty else { continue }
                let entryID = VelaEntryID.app(path: path)
                var record = records[entryID] ?? VelaEntryRecord()
                guard !record.aliases.contains(where: { $0.caseInsensitiveCompare(alias) == .orderedSame }) else { continue }
                record.aliases.append(alias)
                record.title = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                records[entryID] = record
            }
        }

        if let data = defaults.data(forKey: VelaCommandHotkeys.storageKey),
           let hotkeys = try? JSONDecoder().decode([String: SavedShortcut].self, from: data) {
            for (commandID, hotkey) in hotkeys {
                let entryID = VelaEntryID.command(commandID)
                var record = records[entryID] ?? VelaEntryRecord()
                record.hotkey = hotkey
                records[entryID] = record
            }
        }
        return records
    }
}

/// What the launcher says after an entry changed: "Hidden from search", with
/// an Undo while it shows (`VelaSearchModel.entryFeedback`). The view
/// draws it as the status pill.
struct VelaEntryFeedback: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let symbolName: String
    /// Nil when there is nothing to undo.
    let undoTitle: String?
}
