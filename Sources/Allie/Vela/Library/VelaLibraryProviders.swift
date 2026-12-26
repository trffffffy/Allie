import AllieKit
//
//  VelaLibraryProviders.swift
//  Droppy
//
//  Vela's library: the things people add to a launcher themselves
//  (quicklinks, snippets, script commands) and the things it finds for them
//  (Apple Shortcuts, open windows, the menu bar, the dictionary, notes).
//
//  Each one is a provider the command catalog asks alongside Droppy's own
//  commands: a list of commands found by name, the rows a typed query earns
//  (a quicklink with its argument filled in, a definition), and the action
//  behind each command id it owns. Everything here is Droppy's own code.
//

import AppKit
import Foundation

@MainActor
protocol VelaLibraryProvider: AnyObject {
    /// The prefix every command id of this provider starts with, followed by
    /// a colon ("quicklink:…"). How the catalog routes an id back here.
    var commandPrefix: String { get }

    /// Commands found by their name and keywords, like any other command.
    var commandDescriptors: [VelaCommandDescriptor] { get }

    /// Rows that only exist for a particular query: a quicklink whose
    /// argument is the rest of the query, a word's definition.
    func queryResults(for query: String) -> [VelaSearchResult]

    /// What pressing Return on one of this provider's commands does.
    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)?
}

extension VelaLibraryProvider {
    func queryResults(for query: String) -> [VelaSearchResult] { [] }

    func owns(_ commandID: String) -> Bool {
        commandID.hasPrefix(commandPrefix + ":")
    }

    func payload(of commandID: String) -> String {
        String(commandID.dropFirst(commandPrefix.count + 1))
    }
}

@MainActor
enum VelaLibrary {
    /// Posted whenever a provider's commands change (a quicklink added, a
    /// script folder rescanned), so the catalog rebuilds its cache.
    static let didChange = Notification.Name("VelaLibrary.didChange")

    static let providers: [VelaLibraryProvider] = [
        VelaQuicklinkProvider.shared,
        VelaSnippetProvider.shared,
        VelaScriptCommandProvider.shared,
        VelaCustomCommandProvider.shared,
        VelaAppleShortcutsProvider.shared,
        VelaQuickToggleProvider.shared,
        VelaWindowSwitcherProvider.shared,
        VelaMenuSearchProvider.shared,
        VelaDictionaryProvider.shared,
        VelaMarkdownNotesProvider.shared,
        VelaColorProvider.shared,
        VelaCalculatorHistory.shared,
        VelaQuickAddProvider.shared,
        VelaExtensionCommandProvider.shared,
        VelaWindowLayoutProvider.shared,
        VelaWorkspaceProvider.shared,
        VelaClipboardCommands.shared,
        VelaFileSearchProvider.shared,
        VelaAIChatCommands.shared,
        VelaQuickActionProvider.shared,
        VelaMeetingsProvider.shared,
        VelaInputSourceProvider.shared,
        VelaBackupCommandProvider.shared,
        VelaAllieCommandsProvider.shared,
    ]

    static func provider(for commandID: String) -> VelaLibraryProvider? {
        providers.first { $0.owns(commandID) }
    }

    static func notifyChanged() {
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// Vela's persisted data belongs to Allie. Older Vela installs used
    /// Droppy's Vela directory, so copy that data once when the new
    /// directory has not been created yet.
    nonisolated static var storageDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let fileManager = FileManager.default
        let destination = base.appendingPathComponent("Allie/Vela", isDirectory: true)
        let legacy = base.appendingPathComponent("Droppy/Vela", isDirectory: true)

        if !fileManager.fileExists(atPath: destination.path),
           fileManager.fileExists(atPath: legacy.path) {
            try? fileManager.copyItem(at: legacy, to: destination)
        }
        try? fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        return destination
    }

    /// Resolve a file under Vela's Allie-owned directory and copy an existing
    /// legacy file on first access when one is supplied.
    nonisolated static func storageFileURL(named name: String, legacyURL: URL? = nil) -> URL {
        let destination = storageDirectory.appendingPathComponent(name)
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: destination.path),
           let legacyURL,
           fileManager.fileExists(atPath: legacyURL.path) {
            try? fileManager.copyItem(at: legacyURL, to: destination)
        }
        return destination
    }
}

/// A small JSON file of `Codable` records, written atomically.
struct VelaJSONFile<Value: Codable> {
    let name: String

    var url: URL { VelaLibrary.storageDirectory.appendingPathComponent(name) }

    func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    func save(_ value: Value) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// The scoring every library provider shares with the command catalog:
/// a whole-title match beats a prefix beats a word prefix beats a substring,
/// and keywords count almost as much as the title.
enum VelaLibraryScoring {
    static func score(title: String, keywords: [String], query: String) -> Double {
        let q = VelaStringUtilities.normalized(query)
        guard !q.isEmpty else { return 0 }
        let t = VelaStringUtilities.normalized(title)
        var score = 0.0
        if t == q { score += 1900 }
        else if t.hasPrefix(q) { score += 1500 }
        else if VelaStringUtilities.containsWordPrefix(t, query: q) { score += 1150 }
        else if t.contains(q) { score += 700 }
        for keyword in keywords.map(VelaStringUtilities.normalized) where !keyword.isEmpty {
            if keyword == q { score = max(score, 1800) }
            else if keyword.hasPrefix(q) { score = max(score, 1200) }
        }
        return score
    }

    /// Splits "keyword rest of the query" into the first word and the rest.
    static func splitArgument(_ query: String) -> (head: String, rest: String)? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard let space = trimmed.firstIndex(of: " ") else { return nil }
        let head = String(trimmed[..<space])
        let rest = String(trimmed[space...]).trimmingCharacters(in: .whitespaces)
        guard !head.isEmpty, !rest.isEmpty else { return nil }
        return (head, rest)
    }
}

extension VelaSearchResult {
    /// A library command row: runs through the command catalog like any
    /// other command.
    static func libraryCommand(
        id: String,
        title: String,
        subtitle: String,
        detail: String = "",
        symbolName: String,
        score: Double
    ) -> VelaSearchResult {
        VelaSearchResult(
            kind: .command,
            title: title,
            subtitle: subtitle,
            detail: detail,
            commandID: id,
            score: score,
            isRunning: false,
            symbolName: symbolName
        )
    }
}
