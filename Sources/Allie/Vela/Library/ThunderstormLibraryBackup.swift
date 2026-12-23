import DroppyKit
//
//  ThunderstormLibraryBackup.swift
//  Droppy
//
//  Thunderstorm's backup: one readable JSON file holding the library, what
//  the launcher learned and its settings, made of categories the user ticks
//  on export and again on import.
//
//  The file:
//
//      { "format": "droppy.thunderstorm.library", "version": 2,
//        "created": "2026-10-05T09:30:00Z", "droppy": "16.1 (16010000)",
//        "categories": { "quicklinks": [ … ], "snippets": { … }, … } }
//
//  Each category writes and reads its own part. An import never replaces or
//  removes what is here, except learned ranking, which replaces this Mac's:
//  an item that is already here is skipped, one whose name is taken is added
//  under a numbered name ("GitHub 2"), and one that points at a file, folder
//  or app this Mac lacks is left out. Any Droppy reads any backup: a part a
//  newer Droppy wrote that this one does not know is listed and left alone,
//  a field it does not know is ignored, and the first version's file (every
//  part at the top level) still reads.
//
//  Never in a backup, and never brought in from one: secrets (API keys,
//  sign-in tokens, extension passwords, anything in the Keychain), extension
//  code and their settings, AI history, things that belong to this Mac (the
//  panel's position, the input source, caches), and every switch that needs
//  the user's consent (shell commands, extensions, snippet expansion, text
//  recognition, AI, meeting auto-join, the camera check). Settings travel by
//  an allowlist (`ThunderstormLibraryBackupSettings.swift`), and a deny list
//  under it refuses those switches whoever registers them.
//
//  HOW A FEATURE ADDS ITS DATA (the registry; call it from the feature's
//  own `register()` in `ThunderstormBootstrap.run()`):
//
//  - A list of `Codable` items:
//        ThunderstormLibraryBackup.registerList(
//            id: "meetingTemplates", order: 70,
//            title: { String(localized: "Meeting templates") },
//            items: { MeetingTemplateStore.shared.templates },
//            bringIn: { incoming, context in … return outcome })
//    `bringIn` is additive: skip what is already here, number a taken
//    name (`numberedName`), leave out a missing path, and call
//    `context.noteIDChange(from:to:)` for an item that got a new id, so
//    its alias, hotkey, favourite and learned ranking follow it.
//  - Anything else: `register(ThunderstormBackupCategory(…))` with an
//    export closure that returns a JSON value and a restore closure.
//  - A plain setting: `registerSetting(_:kind:)`, or with `apply:` when its
//    owner keeps it in memory and must hear about the change.
//  - A consent switch or anything that must never travel:
//    `registerNeverBackedUp(_:)`, and `registerNeverBackedUpFallbacks(_:)`
//    for a fallback whose switch needs consent.
//  - `runsCode: true` puts a category behind the warning shown before an
//    import brings in commands that run in the user's shell.
//

import AppKit
import Foundation

// MARK: - What an import did

/// What bringing one category in did.
struct ThunderstormBackupOutcome: Equatable {
    /// Added as they were.
    var added = 0
    /// Added under a numbered name: one by that name is here already.
    var renamed = 0
    /// Already here: left as it is.
    var skipped = 0
    /// They point at a file, folder or app this Mac does not have.
    var missing = 0
    /// Left out for another reason: a hotkey already in use, a clipboard
    /// entry Droppy's clipboard settings keep out.
    var leftOut = 0
    /// Settings set to the backup's value.
    var changed = 0
    /// Settings that already had the backup's value.
    var unchanged = 0
    /// Replaced what this Mac had (learned ranking).
    var replaced = false
    /// Nothing could be brought in, and why.
    var failure: String?

    var changedAnything: Bool { added > 0 || renamed > 0 || changed > 0 || replaced }

    /// "3 added, 1 added under a new name and 2 already here".
    var summary: String {
        if let failure { return failure }
        var parts: [String] = []
        if replaced { parts.append(String(localized: "Replaced what this Mac learned")) }
        if added > 0 { parts.append(String(localized: "\(added) added")) }
        if renamed > 0 { parts.append(String(localized: "\(renamed) added under a new name")) }
        if changed > 0 { parts.append(String(localized: "\(changed) changed")) }
        if unchanged > 0 { parts.append(String(localized: "\(unchanged) already the same")) }
        if skipped > 0 { parts.append(String(localized: "\(skipped) already here")) }
        if missing > 0 { parts.append(String(localized: "\(missing) not on this Mac")) }
        if leftOut > 0 { parts.append(String(localized: "\(leftOut) left out")) }
        guard !parts.isEmpty else { return String(localized: "Nothing new") }
        return ListFormatter.localizedString(byJoining: parts)
    }
}

/// Where the document being brought in came from.
enum ThunderstormBackupSource: Equatable, Sendable {
    /// A Thunderstorm backup, or a plain quicklinks or snippets file.
    case backup
    /// A Raycast export (`ThunderstormRaycastConfigImport`).
    case raycast
}

// MARK: - An import in progress

/// What one import learned along the way, handed to every category in turn:
/// the ids items were given here, so what hangs off an item (its alias,
/// hotkey, favourite, learned ranking, fallback switch) follows it.
@MainActor
final class ThunderstormBackupContext {
    let source: ThunderstormBackupSource
    /// An id in the file (a UUID string) -> the id that item has here.
    private(set) var idChanges: [String: String] = [:]
    /// A script's path in the file -> its path on this Mac.
    private(set) var pathChanges: [String: String] = [:]
    /// The categories done so far.
    fileprivate(set) var outcomes: [String: ThunderstormBackupOutcome] = [:]

    init(source: ThunderstormBackupSource) {
        self.source = source
    }

    /// The item the file calls `old` is `new` here: a new id because the
    /// old one was taken, or the item that was already here.
    func noteIDChange(from old: UUID, to new: UUID) {
        guard old != new else { return }
        idChanges[old.uuidString] = new.uuidString
    }

    func notePathChange(from old: String, to new: String) {
        guard !old.isEmpty, old != new else { return }
        pathChanges[old] = new
    }

    func outcome(of categoryID: String) -> ThunderstormBackupOutcome? {
        outcomes[categoryID]
    }

    /// An entry id, usage key, fallback id or command id from the file, as
    /// it reads on this Mac.
    func remap(_ string: String) -> String {
        guard !idChanges.isEmpty || !pathChanges.isEmpty else { return string }
        var result = string
        for (old, new) in pathChanges {
            // A script's path always follows "script:".
            if result.hasSuffix(":" + old) {
                result = String(result.dropLast(old.count)) + new
            } else if result.contains(":" + old + "|") {
                result = result.replacingOccurrences(of: ":" + old + "|", with: ":" + new + "|")
            }
        }
        for (old, new) in idChanges where result.contains(old) {
            result = result.replacingOccurrences(of: old, with: new)
        }
        return result
    }

    /// `remap` over every key and string of a JSON value.
    func remapJSON(_ value: Any) -> Any {
        if let string = value as? String { return remap(string) }
        if let array = value as? [Any] { return array.map { remapJSON($0) } }
        if let dictionary = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, item) in dictionary { result[remap(key)] = remapJSON(item) }
            return result
        }
        return value
    }
}

// MARK: - A category

/// One kind of thing a backup holds, as it shows in the export and import
/// lists. Made and used on the main actor; its closures run there.
struct ThunderstormBackupCategory {
    /// Its key in the file. Never change it once shipped.
    let id: String
    /// Where it lists, and when it is brought in: items first (so the
    /// aliases, favourites and ranking that hang off them can follow their
    /// ids), settings last.
    let order: Int
    let title: @MainActor () -> String
    /// Commands that run in the user's shell: an import asks first.
    var runsCode = false
    /// Ticked for export until the user says otherwise.
    var exportedByDefault = true
    /// Part of the readable copy kept up to date (`ThunderstormBackupMirror`).
    var isMirrored = true
    /// An import replaces this Mac's instead of adding to it.
    var replacesOnImport = false
    /// How many this Mac has, when that is cheaper than exporting them.
    var localCount: (@MainActor () -> Int)? = nil
    /// The part of the file: a JSON value, or nil when there is nothing.
    let export: @MainActor () -> Any?
    /// How many items a part holds, for the import list.
    let count: @MainActor (Any) -> Int
    /// Brings a part in.
    let restore: @MainActor (Any, ThunderstormBackupContext) async -> ThunderstormBackupOutcome
}

/// A backup read from a file or made from another launcher's export.
struct ThunderstormBackupDocument {
    var version: Int
    var created: Date?
    var droppyVersion: String?
    var sourceName: String
    var source: ThunderstormBackupSource
    /// Category id -> its part.
    var payloads: [String: Any]
    /// Lines the import page shows under the list (what could not be read).
    var notes: [String] = []
}

/// One category's line in an import's summary.
struct ThunderstormBackupSummaryLine: Identifiable {
    let id: String
    let title: String
    let outcome: ThunderstormBackupOutcome
}

// MARK: - The registry and the engine

@MainActor
enum ThunderstormLibraryBackup {
    static let format = "droppy.thunderstorm.library"
    /// 1: every part at the top level. 2: parts under "categories".
    static let currentVersion = 2
    /// Which categories the user ticked for export, by id: device-local,
    /// never in a backup.
    static let exportChoicesKey = "thunderstormBackupExportChoices"

    private(set) static var categories: [ThunderstormBackupCategory] = []

    /// Adds a category; the same id again replaces it.
    static func register(_ category: ThunderstormBackupCategory) {
        categories.removeAll { $0.id == category.id }
        categories.append(category)
        categories.sort { lhs, rhs in
            lhs.order != rhs.order ? lhs.order < rhs.order : lhs.id < rhs.id
        }
    }

    /// A category that is a list of `Codable` items, read item by item so
    /// one an older or newer Droppy wrote differently never costs the rest.
    static func registerList<Item: Codable>(
        id: String,
        order: Int,
        title: @escaping @MainActor () -> String,
        runsCode: Bool = false,
        exportedByDefault: Bool = true,
        isMirrored: Bool = true,
        items: @escaping @MainActor () -> [Item],
        bringIn: @escaping @MainActor ([Item], ThunderstormBackupContext) async -> ThunderstormBackupOutcome
    ) {
        register(ThunderstormBackupCategory(
            id: id,
            order: order,
            title: title,
            runsCode: runsCode,
            exportedByDefault: exportedByDefault,
            isMirrored: isMirrored,
            localCount: { items().count },
            export: {
                let list = items()
                return list.isEmpty ? nil : ThunderstormLibraryBackup.jsonValue(list)
            },
            count: { ($0 as? [Any])?.count ?? 0 },
            restore: { payload, context in
                await bringIn(ThunderstormLibraryBackup.decodeList(Item.self, from: payload), context)
            }
        ))
    }

    /// Every category, features registered.
    static var allCategories: [ThunderstormBackupCategory] {
        // Settings can ask before the launcher ever opened.
        ThunderstormBootstrap.run()
        return categories
    }

    static func category(_ id: String) -> ThunderstormBackupCategory? {
        allCategories.first { $0.id == id }
    }

    /// How many items a category has on this Mac.
    static func localCount(of category: ThunderstormBackupCategory) -> Int {
        if let localCount = category.localCount { return localCount() }
        guard let payload = category.export() else { return 0 }
        return category.count(payload)
    }

    // MARK: Export choices

    static func isChosenForExport(_ category: ThunderstormBackupCategory) -> Bool {
        let choices = UserDefaults.standard.dictionary(forKey: exportChoicesKey) as? [String: Bool] ?? [:]
        return choices[category.id] ?? category.exportedByDefault
    }

    static func setChosenForExport(_ chosen: Bool, categoryID: String) {
        var choices = UserDefaults.standard.dictionary(forKey: exportChoicesKey) as? [String: Bool] ?? [:]
        choices[categoryID] = chosen
        UserDefaults.standard.set(choices, forKey: exportChoicesKey)
    }

    static var chosenForExport: Set<String> {
        Set(allCategories.filter { isChosenForExport($0) }.map { $0.id })
    }

    // MARK: Writing

    /// The file's contents for the categories in `ids`. The readable copy
    /// leaves the date out, so it is only rewritten when something changed.
    static func makeFile(categories ids: Set<String>, includesDate: Bool = true) -> Data? {
        var payloads: [String: Any] = [:]
        for category in allCategories where ids.contains(category.id) {
            // A part that is not plain JSON (a stray date) is left out
            // rather than taking the whole file down.
            guard let payload = category.export(), JSONSerialization.isValidJSONObject([payload]) else { continue }
            payloads[category.id] = payload
        }
        var root: [String: Any] = [
            "format": format,
            "version": currentVersion,
            "droppy": droppyVersion,
            "categories": payloads,
        ]
        if includesDate {
            root["created"] = ISO8601DateFormatter().string(from: Date())
        }
        guard JSONSerialization.isValidJSONObject(root) else { return nil }
        return try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    static var droppyVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    // MARK: Reading

    /// A backup in `data`, of any version, or a plain array of quicklinks or
    /// snippets (Thunderstorm's own export, or another launcher's). Nil when
    /// the file is neither.
    static func document(from data: Data, sourceName: String) -> ThunderstormBackupDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return nil }

        if let object = root as? [String: Any], (object["format"] as? String) == format {
            var payloads = object["categories"] as? [String: Any] ?? [:]
            // Version 1 kept every part at the top level.
            if payloads["quicklinks"] == nil, let quicklinks = object["quicklinks"] as? [Any] {
                payloads["quicklinks"] = quicklinks
            }
            if payloads["snippets"] == nil, let snippets = object["snippets"] as? [Any] {
                payloads["snippets"] = ["items": snippets]
            }
            if payloads["calculatorHistory"] == nil, let history = object["calculatorHistory"] as? [Any] {
                payloads["calculatorHistory"] = history
            }
            var legacySettings: [String: Any] = [:]
            for (key, value) in object["settings"] as? [String: Any] ?? [:] { legacySettings[key] = value }
            for (key, value) in object["strings"] as? [String: Any] ?? [:] {
                // The scripts folder belongs to the scripts part now.
                if key == ThunderstormScriptCommandProvider.folderKey {
                    if payloads["scripts"] == nil, let path = value as? String {
                        payloads["scripts"] = ["customFolder": path]
                    }
                } else {
                    legacySettings[key] = value
                }
            }
            // Version 1's "flags" held only the old snippet expansion
            // switch, which a backup never turns on: not read.
            if payloads["settings"] == nil, !legacySettings.isEmpty {
                payloads["settings"] = legacySettings
            }
            let created = (object["created"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
            return ThunderstormBackupDocument(
                version: object["version"] as? Int ?? 1,
                created: created,
                droppyVersion: object["droppy"] as? String,
                sourceName: sourceName,
                source: .backup,
                payloads: payloads
            )
        }

        // A plain array of quicklinks or snippets.
        var payloads: [String: Any] = [:]
        if let quicklinks = ThunderstormLibraryTransfer.quicklinks(from: data), !quicklinks.isEmpty,
           let value = jsonValue(quicklinks) {
            payloads["quicklinks"] = value
        }
        if let snippets = ThunderstormLibraryTransfer.snippets(from: data), !snippets.isEmpty,
           let value = jsonValue(snippets) {
            payloads["snippets"] = ["items": value]
        }
        guard !payloads.isEmpty else { return nil }
        return ThunderstormBackupDocument(
            version: 0,
            created: nil,
            droppyVersion: nil,
            sourceName: sourceName,
            source: .backup,
            payloads: payloads
        )
    }

    /// Ids in the document this Droppy has no category for.
    static func unknownCategories(in document: ThunderstormBackupDocument) -> [String] {
        let known = Set(allCategories.map { $0.id })
        return document.payloads.keys.filter { !known.contains($0) }.sorted()
    }

    // MARK: Bringing in

    /// Brings in the categories in `ids`, in category order, and says what
    /// each did.
    static func restore(
        _ document: ThunderstormBackupDocument,
        categories ids: Set<String>
    ) async -> [ThunderstormBackupSummaryLine] {
        let context = ThunderstormBackupContext(source: document.source)
        var lines: [ThunderstormBackupSummaryLine] = []
        for category in allCategories where ids.contains(category.id) {
            guard !Task.isCancelled else { break }
            guard let payload = document.payloads[category.id] else { continue }
            let outcome = await category.restore(payload, context)
            context.outcomes[category.id] = outcome
            lines.append(ThunderstormBackupSummaryLine(id: category.id, title: category.title(), outcome: outcome))
        }
        // A quicklink brought in works at once: quicklinks show in search.
        // Nothing here ever turns snippet expansion, shell commands or
        // extensions on.
        if let quicklinks = context.outcome(of: ThunderstormBackupCategoryID.quicklinks), quicklinks.changedAnything {
            ThunderstormSearchSources.shared.setEnabled(true, for: .library)
        }
        ThunderstormLibrary.notifyChanged()
        return lines
    }

    // MARK: Helpers for categories

    /// "Name 2", "Name 3" and on: the first not in `taken` (lowercased).
    static func numberedName(_ name: String, taken: Set<String>) -> String {
        var number = 2
        var candidate = "\(name) \(number)"
        while taken.contains(candidate.lowercased()) {
            number += 1
            candidate = "\(name) \(number)"
        }
        return candidate
    }

    /// Whether a link or path that is a plain path (no placeholder in it)
    /// points at something on this Mac. Anything else counts as here.
    static func pathIsHere(_ link: String) -> Bool {
        var path = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty, !path.contains("{") else { return true }
        if path.lowercased().hasPrefix("file://") {
            path = URL(string: path)?.path ?? path
        }
        path = (path as NSString).expandingTildeInPath
        return FileManager.default.fileExists(atPath: path)
    }

    /// Whether the entry an id names exists on this Mac: an installed app,
    /// a library item that is here, an installed extension's command.
    /// Droppy's own commands, settings pages and droplets always are.
    static func entryIsHere(_ entryID: String) -> Bool {
        switch ThunderstormEntryID.kind(of: entryID) {
        case .app:
            if let bundleID = ThunderstormEntryID.bundleIdentifier(of: entryID) {
                return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
            }
            if let path = ThunderstormEntryID.appPath(of: entryID) {
                return FileManager.default.fileExists(atPath: path)
            }
            return false
        case .command:
            guard let commandID = ThunderstormEntryID.commandID(of: entryID) else { return false }
            return commandIsHere(ThunderstormEntryID.baseCommandID(commandID))
        case .setting, .integration, .unknown:
            return true
        }
    }

    private static func commandIsHere(_ commandID: String) -> Bool {
        func uuid(after prefix: String) -> UUID? {
            guard commandID.hasPrefix(prefix) else { return nil }
            return UUID(uuidString: String(commandID.dropFirst(prefix.count)))
        }
        if let id = uuid(after: "quicklink:") { return ThunderstormQuicklinkStore.shared.quicklink(id: id) != nil }
        if let id = uuid(after: "snippet:") { return ThunderstormSnippetStore.shared.snippet(id: id) != nil }
        if let id = uuid(after: "shell:") { return ThunderstormCustomCommandStore.shared.command(id: id) != nil }
        if let id = uuid(after: "layout:") { return ThunderstormWindowLayoutStore.shared.layout(id: id) != nil }
        if let id = uuid(after: "workspace:") { return ThunderstormWorkspaceStore.shared.workspace(id: id) != nil }
        if commandID.hasPrefix("script:") {
            let path = String(commandID.dropFirst("script:".count))
            return FileManager.default.fileExists(atPath: path)
        }
        if commandID.hasPrefix("extension:"),
           commandID != ThunderstormExtensionCommandProvider.storeCommandID,
           commandID != ThunderstormExtensionCommandProvider.importCommandID {
            return ThunderstormExtensionCommandProvider.shared.resolve(commandID) != nil
        }
        return true
    }

    // MARK: JSON

    nonisolated static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    nonisolated static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// A `Codable` value as a JSON value (dictionary, array, string, number).
    nonisolated static func jsonValue<Value: Encodable>(_ value: Value) -> Any? {
        guard let data = try? makeEncoder().encode(value) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    nonisolated static func decode<Value: Decodable>(_ type: Value.Type, from object: Any) -> Value? {
        guard let data = jsonData(object) else { return nil }
        return try? makeDecoder().decode(type, from: data)
    }

    /// Every item of a JSON array that decodes; the rest are skipped.
    nonisolated static func decodeList<Value: Decodable>(_ type: Value.Type, from object: Any) -> [Value] {
        guard let array = object as? [Any] else { return [] }
        return array.compactMap { decode(type, from: $0) }
    }

    /// A JSON value's bytes. Checked first: handing `JSONSerialization` a
    /// value it cannot write raises an exception, not an error.
    nonisolated static func jsonData(_ object: Any) -> Data? {
        if object is [Any] || object is [String: Any] {
            guard JSONSerialization.isValidJSONObject(object) else { return nil }
            return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        }
        guard object is String || object is NSNumber || object is NSNull else { return nil }
        return try? JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed])
    }
}

/// The built-in categories' ids: their keys in the file, never renamed.
enum ThunderstormBackupCategoryID {
    static let quicklinks = "quicklinks"
    static let snippets = "snippets"
    static let shellCommands = "shellCommands"
    static let scripts = "scripts"
    static let windowLayouts = "windowLayouts"
    static let workspaces = "workspaces"
    static let aliases = "aliases"
    static let hotkeys = "hotkeys"
    static let favorites = "favorites"
    static let learnedRanking = "learnedRanking"
    static let calculatorHistory = "calculatorHistory"
    static let emoji = "emoji"
    static let clipboardPins = "clipboardPins"
    static let clipboardHistory = "clipboardHistory"
    static let settings = "settings"
}

// MARK: - Registration

/// Backup, import and sync, registered from `ThunderstormBootstrap.run()`.
@MainActor
enum ThunderstormBackupFeature {
    static func register() {
        ThunderstormLibraryBackup.registerBuiltInCategories()
        ThunderstormLibraryBackup.registerBuiltInSettings()
        ThunderstormBackupMirror.shared.start()
    }
}
