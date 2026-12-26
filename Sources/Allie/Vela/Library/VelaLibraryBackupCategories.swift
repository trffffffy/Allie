import DroppyKit
//
//  ThunderstormLibraryBackupCategories.swift
//  Droppy
//
//  What a Thunderstorm backup holds, one category each: quicklinks,
//  snippets (and the snippets folder), shell commands, script commands,
//  window layouts, workspaces, aliases and hidden items, hotkeys,
//  favourites, learned ranking, calculator and emoji history, clipboard
//  pins and, when ticked, clipboard history. Settings are their own
//  category (`ThunderstormLibraryBackupSettings.swift`).
//
//  Every import here adds to what is on this Mac: an item that is already
//  here is skipped, a taken name gets a number, a path this Mac lacks is
//  left out, and an item whose id is taken here gets a new one, noted in
//  the context so its alias, hotkey, favourite and ranking follow it.
//  Ranking by use alone replaces this Mac's.
//

import AppKit
import Foundation

extension ThunderstormLibraryBackup {
    static func registerBuiltInCategories() {
        registerQuicklinks()
        registerSnippets()
        registerShellCommands()
        registerScripts()
        registerWindowLayouts()
        registerWorkspaces()
        registerAliases()
        registerHotkeys()
        registerFavorites()
        registerLearnedRanking()
        registerCalculatorHistory()
        registerEmoji()
        registerClipboard()
    }

    // MARK: - Quicklinks

    private static func registerQuicklinks() {
        registerList(
            id: ThunderstormBackupCategoryID.quicklinks,
            order: 10,
            title: { String(localized: "Quicklinks") },
            // A new one whose page is open and holds nothing yet stays out.
            items: { ThunderstormQuicklinkStore.shared.storedQuicklinks },
            bringIn: { incoming, context in
                ThunderstormLibraryBackup.bringInQuicklinks(incoming, context: context)
            }
        )
    }

    private static func bringInQuicklinks(
        _ incoming: [ThunderstormQuicklink],
        context: ThunderstormBackupContext
    ) -> ThunderstormBackupOutcome {
        let store = ThunderstormQuicklinkStore.shared
        var outcome = ThunderstormBackupOutcome()
        var names = Set(store.quicklinks.map { $0.name.lowercased() })
        var keywords = Set(store.quicklinks.compactMap { $0.keyword.isEmpty ? nil : $0.keyword.lowercased() })
        // Added in one go at the end: one library write and one change,
        // however many the backup holds.
        var adding: [ThunderstormQuicklink] = []
        var takenIDs = Set(store.quicklinks.map(\.id))
        for var quicklink in incoming {
            let link = quicklink.link.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !link.isEmpty else {
                outcome.leftOut += 1
                continue
            }
            if let same = (store.quicklinks + adding).first(where: {
                $0.name.lowercased() == quicklink.name.lowercased()
                    && $0.link.trimmingCharacters(in: .whitespacesAndNewlines) == link
            }) {
                context.noteIDChange(from: quicklink.id, to: same.id)
                outcome.skipped += 1
                continue
            }
            if ThunderstormQuicklinkOpener.isPath(link), !pathIsHere(link) {
                outcome.missing += 1
                continue
            }
            let isRenamed = names.contains(quicklink.name.lowercased())
            if isRenamed {
                quicklink.name = numberedName(quicklink.name, taken: names)
            }
            // Two quicklinks never share a keyword: the one here keeps it.
            if !quicklink.keyword.isEmpty, keywords.contains(quicklink.keyword.lowercased()) {
                quicklink.keyword = ""
            }
            if takenIDs.contains(quicklink.id) {
                let fresh = UUID()
                context.noteIDChange(from: quicklink.id, to: fresh)
                quicklink.id = fresh
            }
            takenIDs.insert(quicklink.id)
            adding.append(quicklink)
            names.insert(quicklink.name.lowercased())
            if !quicklink.keyword.isEmpty { keywords.insert(quicklink.keyword.lowercased()) }
            if isRenamed { outcome.renamed += 1 } else { outcome.added += 1 }
        }
        store.insert(adding)
        return outcome
    }

    // MARK: - Snippets

    /// `{ "items": [snippets], "folder": "~/…" }`: the snippets wherever
    /// they live, and the snippets folder when one is in use.
    private static func registerSnippets() {
        register(ThunderstormBackupCategory(
            id: ThunderstormBackupCategoryID.snippets,
            order: 20,
            title: { String(localized: "Snippets") },
            // A new one whose page is open and holds nothing yet stays out.
            localCount: { ThunderstormSnippetStore.shared.storedSnippets.count },
            export: {
                let store = ThunderstormSnippetStore.shared
                let stored = store.storedSnippets
                guard !stored.isEmpty || store.folderURL != nil,
                      let items = ThunderstormLibraryBackup.jsonValue(stored) else { return nil }
                var part: [String: Any] = ["items": items]
                if let folder = store.folderURL {
                    part["folder"] = (folder.path as NSString).abbreviatingWithTildeInPath
                }
                return part
            },
            count: { (($0 as? [String: Any])?["items"] as? [Any])?.count ?? 0 },
            restore: { payload, context in
                await ThunderstormLibraryBackup.bringInSnippets(payload, context: context)
            }
        ))
    }

    private static func bringInSnippets(_ payload: Any, context: ThunderstormBackupContext) async -> ThunderstormBackupOutcome {
        var outcome = ThunderstormBackupOutcome()
        guard let part = payload as? [String: Any] else { return outcome }
        let store = ThunderstormSnippetStore.shared
        // The backup's snippets folder, when it is on this Mac (synced
        // through iCloud Drive, say) and no folder is in use here. What the
        // library holds moves into it, and what it holds joins the library.
        if store.folderURL == nil, let path = part["folder"] as? String, let folder = existingFolder(path) {
            await store.useFolder(folder)
        }
        // A folder in use is compared as it is on disk, not as the library
        // file last saw it.
        await store.finishFirstFolderRead()
        var names = Set(store.snippets.map { $0.name.lowercased() })
        var keywords = Set(store.snippets.compactMap { $0.keyword.isEmpty ? nil : $0.normalizedKeyword })
        // Added in one go at the end: one write and one change, however
        // many the backup holds.
        var adding: [ThunderstormSnippet] = []
        var takenIDs = Set(store.snippets.map(\.id))
        for var snippet in decodeList(ThunderstormSnippet.self, from: part["items"] ?? [Any]()) {
            guard !snippet.text.isEmpty else {
                outcome.leftOut += 1
                continue
            }
            if let same = (store.snippets + adding).first(where: {
                $0.name.lowercased() == snippet.name.lowercased() && $0.text == snippet.text
            }) {
                context.noteIDChange(from: snippet.id, to: same.id)
                outcome.skipped += 1
                continue
            }
            let isRenamed = !snippet.name.isEmpty && names.contains(snippet.name.lowercased())
            if isRenamed {
                snippet.name = numberedName(snippet.name, taken: names)
            }
            // A keyword types out one snippet only: the one here keeps it.
            if !snippet.keyword.isEmpty, keywords.contains(snippet.normalizedKeyword) {
                snippet.keyword = ""
            }
            if takenIDs.contains(snippet.id) {
                let fresh = UUID()
                context.noteIDChange(from: snippet.id, to: fresh)
                snippet.id = fresh
            }
            takenIDs.insert(snippet.id)
            adding.append(snippet)
            names.insert(snippet.name.lowercased())
            if !snippet.keyword.isEmpty { keywords.insert(snippet.normalizedKeyword) }
            if isRenamed { outcome.renamed += 1 } else { outcome.added += 1 }
        }
        store.insert(adding)
        return outcome
    }

    // MARK: - Shell commands

    private static func registerShellCommands() {
        registerList(
            id: ThunderstormBackupCategoryID.shellCommands,
            order: 30,
            title: { String(localized: "Shell commands") },
            runsCode: true,
            items: { ThunderstormCustomCommandStore.shared.commands.filter(\.isComplete) },
            bringIn: { incoming, context in
                ThunderstormLibraryBackup.bringInShellCommands(incoming, context: context)
            }
        )
    }

    /// Never touches the switch that allows shell commands: until the user
    /// turns it on here, the commands wait in Settings and run nowhere.
    private static func bringInShellCommands(
        _ incoming: [ThunderstormCustomCommand],
        context: ThunderstormBackupContext
    ) -> ThunderstormBackupOutcome {
        let store = ThunderstormCustomCommandStore.shared
        var outcome = ThunderstormBackupOutcome()
        var names = Set(store.commands.map { $0.name.lowercased() })
        for var command in incoming {
            guard command.isComplete else {
                outcome.leftOut += 1
                continue
            }
            if let same = store.commands.first(where: {
                $0.name.lowercased() == command.name.lowercased()
                    && $0.command == command.command
                    && $0.arguments.map(\.name) == command.arguments.map(\.name)
            }) {
                context.noteIDChange(from: command.id, to: same.id)
                outcome.skipped += 1
                continue
            }
            let folder = command.workingFolder.trimmingCharacters(in: .whitespaces)
            if !folder.isEmpty, existingFolder(folder) == nil {
                outcome.missing += 1
                continue
            }
            let isRenamed = names.contains(command.name.lowercased())
            if isRenamed {
                command.name = numberedName(command.name, taken: names)
            }
            if store.command(id: command.id) != nil {
                let fresh = UUID()
                context.noteIDChange(from: command.id, to: fresh)
                command.id = fresh
            }
            store.save(command)
            names.insert(command.name.lowercased())
            if isRenamed { outcome.renamed += 1 } else { outcome.added += 1 }
        }
        return outcome
    }

    // MARK: - Script commands

    /// One script file, by its place in the scripts folder.
    private struct ScriptFile: Codable {
        var path: String
        var text: String
        var executable: Bool?
    }

    /// A script larger than this, or past this much in all, stays out: a
    /// backup is for the library, not for whatever else a folder holds.
    private static let scriptSizeLimit = 256 * 1024
    private static let scriptsTotalLimit = 8 * 1024 * 1024

    /// `{ "root": "/…/Scripts", "customFolder": "~/…", "files": [ … ] }`:
    /// every script command in the scripts folder, as text, and the folder
    /// itself when the user picked one.
    private static func registerScripts() {
        register(ThunderstormBackupCategory(
            id: ThunderstormBackupCategoryID.scripts,
            order: 40,
            title: { String(localized: "Script commands") },
            runsCode: true,
            isMirrored: false,
            localCount: {
                // Read on the spot only when no read has landed yet: an
                // empty folder is not read again on every count.
                let provider = ThunderstormScriptCommandProvider.shared
                if !provider.hasScanned { provider.rescan(waiting: true) }
                return provider.scripts.count
            },
            export: { ThunderstormLibraryBackup.exportScripts() },
            count: { (($0 as? [String: Any])?["files"] as? [Any])?.count ?? 0 },
            restore: { payload, context in
                await ThunderstormLibraryBackup.bringInScripts(payload, context: context)
            }
        ))
    }

    private static func exportScripts() -> Any? {
        let provider = ThunderstormScriptCommandProvider.shared
        if !provider.hasScanned { provider.rescan(waiting: true) }
        let root = provider.folder
        let fileManager = FileManager.default
        var files: [ScriptFile] = []
        var total = 0
        for script in provider.scripts {
            let path = script.url.path
            guard path.hasPrefix(root.path + "/"),
                  let data = try? Data(contentsOf: script.url),
                  data.count <= scriptSizeLimit, total + data.count <= scriptsTotalLimit,
                  let text = String(data: data, encoding: .utf8) else { continue }
            total += data.count
            files.append(ScriptFile(
                path: String(path.dropFirst(root.path.count + 1)),
                text: text,
                executable: fileManager.isExecutableFile(atPath: path) ? true : nil
            ))
        }
        var part: [String: Any] = ["root": root.path]
        if let custom = UserDefaults.standard.string(forKey: ThunderstormScriptCommandProvider.folderKey), !custom.isEmpty {
            part["customFolder"] = (custom as NSString).abbreviatingWithTildeInPath
        }
        guard !files.isEmpty || part["customFolder"] != nil else { return nil }
        part["files"] = jsonValue(files) ?? [Any]()
        return part
    }

    private static func bringInScripts(_ payload: Any, context: ThunderstormBackupContext) async -> ThunderstormBackupOutcome {
        var outcome = ThunderstormBackupOutcome()
        guard let part = payload as? [String: Any] else { return outcome }
        let provider = ThunderstormScriptCommandProvider.shared
        // The backup's own scripts folder, when it is on this Mac and this
        // Mac uses the default one.
        if let custom = part["customFolder"] as? String,
           (UserDefaults.standard.string(forKey: ThunderstormScriptCommandProvider.folderKey) ?? "").isEmpty,
           let folder = existingFolder(custom) {
            provider.setFolder(folder)
        }
        let root = provider.folder
        let oldRoot = part["root"] as? String ?? ""
        let fileManager = FileManager.default
        for file in decodeList(ScriptFile.self, from: part["files"] ?? [Any]()) {
            // Only a plain path inside the folder: never "..", never absolute.
            guard let relative = safeRelativePath(file.path) else {
                outcome.leftOut += 1
                continue
            }
            var destination = root.appendingPathComponent(relative)
            let data = Data(file.text.utf8)
            var isRenamed = false
            if fileManager.fileExists(atPath: destination.path) {
                if (try? Data(contentsOf: destination)) == data {
                    if !oldRoot.isEmpty { context.notePathChange(from: oldRoot + "/" + relative, to: destination.path) }
                    outcome.skipped += 1
                    continue
                }
                // Never overwritten: the one from the backup gets a number.
                destination = numberedFile(destination)
                isRenamed = true
            }
            do {
                try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: destination, options: .atomic)
                if file.executable == true {
                    try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
                }
                if !oldRoot.isEmpty { context.notePathChange(from: oldRoot + "/" + relative, to: destination.path) }
                if isRenamed { outcome.renamed += 1 } else { outcome.added += 1 }
            } catch {
                outcome.leftOut += 1
            }
        }
        // Read now, off the main thread, so the aliases and hotkeys that
        // follow find the scripts.
        await provider.rescanNow()
        return outcome
    }

    /// "a/b.sh" from a path in a file; nil for an absolute one or one that
    /// climbs out with "..".
    nonisolated static func safeRelativePath(_ path: String) -> String? {
        guard !path.hasPrefix("/"), !path.hasPrefix("~") else { return nil }
        let components = path.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
        guard !components.isEmpty, !components.contains("..") else { return nil }
        return components.joined(separator: "/")
    }

    /// "name 2.sh", then "name 3.sh" and on: the first that is free.
    nonisolated static func numberedFile(_ url: URL) -> URL {
        let folder = url.deletingLastPathComponent()
        let pathExtension = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        var number = 2
        while true {
            let name = pathExtension.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(pathExtension)"
            let candidate = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            number += 1
        }
    }

    // MARK: - Window layouts and workspaces

    private static func registerWindowLayouts() {
        registerList(
            id: ThunderstormBackupCategoryID.windowLayouts,
            order: 50,
            title: { String(localized: "Window layouts") },
            items: { ThunderstormWindowLayoutStore.shared.layouts },
            bringIn: { incoming, context in
                ThunderstormLibraryBackup.bringInWindowLayouts(incoming, context: context)
            }
        )
    }

    private static func bringInWindowLayouts(
        _ incoming: [ThunderstormWindowLayout],
        context: ThunderstormBackupContext
    ) -> ThunderstormBackupOutcome {
        let store = ThunderstormWindowLayoutStore.shared
        var outcome = ThunderstormBackupOutcome()
        var names = Set(store.layouts.map { $0.name.lowercased() })
        for var layout in incoming {
            if let same = store.layouts.first(where: {
                $0.name.lowercased() == layout.name.lowercased() && layoutSignature($0) == layoutSignature(layout)
            }) {
                context.noteIDChange(from: layout.id, to: same.id)
                outcome.skipped += 1
                continue
            }
            // What a missing window opens follows a quicklink brought in
            // with a new id; a file or folder this Mac lacks is dropped, and
            // the window is still placed when it is open.
            layout.displays = layout.displays.map { display in
                var display = display
                display.slots = display.slots.map { slot in
                    var slot = slot
                    if let opens = slot.opens {
                        let remapped = context.remap(opens)
                        slot.opens = ThunderstormQuicklinkOpener.isPath(remapped) && !ThunderstormLibraryBackup.pathIsHere(remapped)
                            ? nil
                            : remapped
                    }
                    return slot
                }
                return display
            }
            let isRenamed = names.contains(layout.name.lowercased())
            if isRenamed {
                layout.name = numberedName(layout.name, taken: names)
            }
            if store.layout(id: layout.id) != nil {
                let fresh = UUID()
                context.noteIDChange(from: layout.id, to: fresh)
                layout.id = fresh
            }
            store.save(layout)
            names.insert(layout.name.lowercased())
            if isRenamed { outcome.renamed += 1 } else { outcome.added += 1 }
        }
        return outcome
    }

    /// The windows a layout places and where, without its ids.
    private static func layoutSignature(_ layout: ThunderstormWindowLayout) -> String {
        layout.displays.map { display in
            display.id + ":" + display.slots.map { slot in
                let cell = slot.cell
                return "\(slot.bundleID)|\(slot.windowTitle ?? "")|\(cell.column),\(cell.row),\(cell.columnSpan),\(cell.rowSpan)"
            }.joined(separator: ";")
        }.joined(separator: "/")
    }

    private static func registerWorkspaces() {
        registerList(
            id: ThunderstormBackupCategoryID.workspaces,
            order: 60,
            title: { String(localized: "Workspaces") },
            items: { ThunderstormWorkspaceStore.shared.workspaces },
            bringIn: { incoming, context in
                ThunderstormLibraryBackup.bringInWorkspaces(incoming, context: context)
            }
        )
    }

    private static func bringInWorkspaces(
        _ incoming: [ThunderstormWorkspace],
        context: ThunderstormBackupContext
    ) -> ThunderstormBackupOutcome {
        let store = ThunderstormWorkspaceStore.shared
        var outcome = ThunderstormBackupOutcome()
        var names = Set(store.workspaces.map { $0.name.lowercased() })
        func signature(_ workspace: ThunderstormWorkspace) -> String {
            workspace.members.map { "\($0.bundleID)|\($0.windowTitle ?? "")" }.joined(separator: ";")
        }
        for var workspace in incoming {
            if let same = store.workspaces.first(where: {
                $0.name.lowercased() == workspace.name.lowercased() && signature($0) == signature(workspace)
            }) {
                context.noteIDChange(from: workspace.id, to: same.id)
                outcome.skipped += 1
                continue
            }
            let isRenamed = names.contains(workspace.name.lowercased())
            if isRenamed {
                workspace.name = numberedName(workspace.name, taken: names)
            }
            if store.workspace(id: workspace.id) != nil {
                let fresh = UUID()
                context.noteIDChange(from: workspace.id, to: fresh)
                workspace.id = fresh
            }
            store.save(workspace)
            names.insert(workspace.name.lowercased())
            if isRenamed { outcome.renamed += 1 } else { outcome.added += 1 }
        }
        return outcome
    }

    // MARK: - Aliases and hidden items

    /// Entry id -> its aliases and whether it is hidden, hotkeys apart.
    private static func registerAliases() {
        register(ThunderstormBackupCategory(
            id: ThunderstormBackupCategoryID.aliases,
            order: 100,
            title: { String(localized: "Aliases and hidden items") },
            localCount: { ThunderstormLibraryBackup.aliasRecords().count },
            export: {
                let records = ThunderstormLibraryBackup.aliasRecords()
                return records.isEmpty ? nil : ThunderstormLibraryBackup.jsonValue(records)
            },
            count: { ($0 as? [String: Any])?.count ?? 0 },
            restore: { payload, context in
                ThunderstormLibraryBackup.bringInAliases(payload, context: context)
            }
        ))
    }

    private static func aliasRecords() -> [String: ThunderstormEntryRecord] {
        var records: [String: ThunderstormEntryRecord] = [:]
        for (entryID, record) in ThunderstormEntryStore.shared.exportRecords() where !record.aliases.isEmpty || record.isHidden {
            var copy = record
            copy.hotkey = nil
            records[entryID] = copy
        }
        return records
    }

    /// Adds aliases and hides entries; an alias another entry has here
    /// stays with it.
    private static func bringInAliases(_ payload: Any, context: ThunderstormBackupContext) -> ThunderstormBackupOutcome {
        var outcome = ThunderstormBackupOutcome()
        guard let raw = payload as? [String: Any] else { return outcome }
        let store = ThunderstormEntryStore.shared
        var incoming: [String: ThunderstormEntryRecord] = [:]
        for (rawID, value) in raw {
            guard var record = decode(ThunderstormEntryRecord.self, from: value) else { continue }
            let entryID = context.remap(rawID)
            guard entryIsHere(entryID) else {
                outcome.missing += 1
                continue
            }
            record.hotkey = nil
            incoming[entryID] = record
        }
        let before = store.exportRecords()
        store.importRecords(incoming)
        let after = store.exportRecords()
        for (entryID, record) in incoming {
            let old = before[entryID]
            let new = after[entryID]
            let gainedAlias = (new?.aliases.count ?? 0) > (old?.aliases.count ?? 0)
            let gainedHidden = (new?.isHidden ?? false) && !(old?.isHidden ?? false)
            if gainedAlias || gainedHidden {
                outcome.added += 1
                continue
            }
            let have = Set((new?.aliases ?? []).map { $0.lowercased() })
            let wanted = Set(record.aliases.map { ThunderstormEntryStore.sanitizedAlias($0).lowercased() })
            if wanted.isSubset(of: have) {
                outcome.skipped += 1
            } else {
                // Its alias belongs to another entry here.
                outcome.leftOut += 1
            }
        }
        return outcome
    }

    // MARK: - Hotkeys

    private static func registerHotkeys() {
        register(ThunderstormBackupCategory(
            id: ThunderstormBackupCategoryID.hotkeys,
            order: 105,
            title: { String(localized: "Hotkeys") },
            localCount: { ThunderstormEntryStore.shared.hotkeys.count },
            export: {
                var records: [String: ThunderstormBackupHotkeyRecord] = [:]
                let store = ThunderstormEntryStore.shared
                for (entryID, hotkey) in store.hotkeys {
                    records[entryID] = ThunderstormBackupHotkeyRecord(hotkey: hotkey, title: store.record(for: entryID)?.title)
                }
                return records.isEmpty ? nil : ThunderstormLibraryBackup.jsonValue(records)
            },
            count: { ($0 as? [String: Any])?.count ?? 0 },
            restore: { payload, context in
                ThunderstormLibraryBackup.bringInHotkeys(payload, context: context)
            }
        ))
    }

    /// Gives an entry its hotkey when it has none here and the chord is not
    /// taken (by another entry or by the launcher itself).
    private static func bringInHotkeys(_ payload: Any, context: ThunderstormBackupContext) -> ThunderstormBackupOutcome {
        var outcome = ThunderstormBackupOutcome()
        guard let raw = payload as? [String: Any] else { return outcome }
        let store = ThunderstormEntryStore.shared
        var taken = Array(store.hotkeys.values)
        if let data = UserDefaults.standard.data(forKey: AppPreferenceKey.thunderstormShortcut),
           let launcher = try? JSONDecoder().decode(SavedShortcut.self, from: data) {
            taken.append(launcher)
        }
        for rawID in raw.keys.sorted() {
            guard let value = raw[rawID], let record = decode(ThunderstormBackupHotkeyRecord.self, from: value) else { continue }
            let entryID = context.remap(rawID)
            guard entryIsHere(entryID) else {
                outcome.missing += 1
                continue
            }
            let current = store.hotkey(for: entryID)
            if current == record.hotkey {
                outcome.skipped += 1
                continue
            }
            guard current == nil, !taken.contains(where: { $0.matches(record.hotkey) }) else {
                outcome.leftOut += 1
                continue
            }
            store.setHotkey(record.hotkey, for: entryID, title: record.title)
            taken.append(record.hotkey)
            outcome.added += 1
        }
        return outcome
    }

    // MARK: - Favourites

    /// Library data a mirrored category keeps in the defaults rather than in
    /// a library file, so no `ThunderstormLibrary.didChange` follows a change
    /// to it: the readable copy watches these keys beside the settings
    /// (`ThunderstormBackupMirror`). A category that keeps its data in the
    /// defaults adds its key here.
    static var mirroredDefaultsKeys: [String] {
        [ThunderstormFavoritesStore.storageKey]
    }

    private static func registerFavorites() {
        registerList(
            id: ThunderstormBackupCategoryID.favorites,
            order: 110,
            title: { String(localized: "Favorites") },
            items: { ThunderstormFavoritesStore.shared.keys },
            bringIn: { (incoming: [String], context: ThunderstormBackupContext) -> ThunderstormBackupOutcome in
                var outcome = ThunderstormBackupOutcome()
                var wanted: [String] = []
                for rawID in incoming {
                    let entryID = context.remap(rawID)
                    guard ThunderstormLibraryBackup.entryIsHere(entryID) else {
                        outcome.missing += 1
                        continue
                    }
                    wanted.append(entryID)
                }
                let added = ThunderstormFavoritesStore.shared.add(entryIDs: wanted)
                outcome.added = added
                outcome.skipped = wanted.count - added
                return outcome
            }
        )
    }

    // MARK: - Ranking by use

    /// `{ "records": …, "picks": …, "fallbackPicks": … }`: what was opened
    /// how often and when, what each query was answered with, and which
    /// fallback each kind of search picked. Replaces this Mac's on import.
    private static func registerLearnedRanking() {
        register(ThunderstormBackupCategory(
            id: ThunderstormBackupCategoryID.learnedRanking,
            order: 120,
            title: { String(localized: "Ranking by use") },
            isMirrored: false,
            replacesOnImport: true,
            localCount: { ThunderstormUsageStore.shared.learnedRankingForBackup().records.count },
            export: {
                let learned = ThunderstormUsageStore.shared.learnedRankingForBackup()
                var part: [String: Any] = [:]
                if !learned.records.isEmpty, let records = ThunderstormLibraryBackup.jsonValue(learned.records) {
                    part["records"] = records
                }
                if !learned.picks.isEmpty, let picks = ThunderstormLibraryBackup.jsonValue(learned.picks) {
                    part["picks"] = picks
                }
                if let data = ThunderstormFallbackLearning.shared.backupData(),
                   let picks = try? JSONSerialization.jsonObject(with: data) {
                    part["fallbackPicks"] = picks
                }
                return part.isEmpty ? nil : part
            },
            count: { (($0 as? [String: Any])?["records"] as? [String: Any])?.count ?? 0 },
            restore: { payload, context in
                ThunderstormLibraryBackup.bringInLearnedRanking(payload, context: context)
            }
        ))
    }

    private static func bringInLearnedRanking(_ payload: Any, context: ThunderstormBackupContext) -> ThunderstormBackupOutcome {
        var outcome = ThunderstormBackupOutcome()
        guard let original = payload as? [String: Any] else { return outcome }
        // Keys name items by id and scripts by path: as they read here.
        let part = context.remapJSON(original) as? [String: Any] ?? original
        var records: [String: ThunderstormUsageRecord] = [:]
        for (key, value) in part["records"] as? [String: Any] ?? [:] {
            if let record = decode(ThunderstormUsageRecord.self, from: value) { records[key] = record }
        }
        var picks: [String: [String: ThunderstormQueryPick]] = [:]
        for (query, value) in part["picks"] as? [String: Any] ?? [:] {
            if let answers = decode([String: ThunderstormQueryPick].self, from: value), !answers.isEmpty { picks[query] = answers }
        }
        ThunderstormUsageStore.shared.replaceLearnedRanking(records: records, picks: picks)
        if let fallbackPicks = part["fallbackPicks"], let data = jsonData(fallbackPicks) {
            ThunderstormFallbackLearning.shared.replace(withBackupData: data)
        }
        outcome.replaced = true
        return outcome
    }

    // MARK: - Calculator history

    private static func registerCalculatorHistory() {
        registerList(
            id: ThunderstormBackupCategoryID.calculatorHistory,
            order: 130,
            title: { String(localized: "Calculator history") },
            isMirrored: false,
            items: { ThunderstormCalculatorHistory.shared.entries },
            bringIn: { (incoming: [ThunderstormCalculation], _: ThunderstormBackupContext) -> ThunderstormBackupOutcome in
                let history = ThunderstormCalculatorHistory.shared
                var merged = history.entries
                var outcome = ThunderstormBackupOutcome()
                for entry in incoming {
                    if merged.contains(where: { $0.expression == entry.expression && $0.answer == entry.answer }) {
                        outcome.skipped += 1
                    } else {
                        merged.append(entry)
                        outcome.added += 1
                    }
                }
                if outcome.added > 0 {
                    history.replace(with: merged.sorted { $0.date > $1.date })
                }
                return outcome
            }
        )
    }

    // MARK: - Emoji

    private struct EmojiPart: Codable {
        var recents: [String]?
        var counts: [String: Int]?
        var tags: [String: [String]]?
    }

    private static let emojiRecentsKey = "thunderstormEmojiRecents"
    private static let emojiCountsKey = "thunderstormEmojiCounts"
    private static let emojiRecentsLimit = 64

    /// The emoji picked lately and how often, and the words added to find
    /// them by.
    private static func registerEmoji() {
        register(ThunderstormBackupCategory(
            id: ThunderstormBackupCategoryID.emoji,
            order: 140,
            title: { String(localized: "Emoji history") },
            isMirrored: false,
            localCount: { (UserDefaults.standard.dictionary(forKey: ThunderstormLibraryBackup.emojiCountsKey) ?? [:]).count },
            export: {
                let defaults = UserDefaults.standard
                let part = EmojiPart(
                    recents: defaults.stringArray(forKey: ThunderstormLibraryBackup.emojiRecentsKey),
                    counts: defaults.dictionary(forKey: ThunderstormLibraryBackup.emojiCountsKey) as? [String: Int],
                    tags: ThunderstormEmojiCustomTags.allTags()
                )
                let isEmpty = (part.recents ?? []).isEmpty && (part.counts ?? [:]).isEmpty && (part.tags ?? [:]).isEmpty
                return isEmpty ? nil : ThunderstormLibraryBackup.jsonValue(part)
            },
            count: { payload in
                guard let part = payload as? [String: Any] else { return 0 }
                return max((part["counts"] as? [String: Any])?.count ?? 0, (part["recents"] as? [Any])?.count ?? 0)
            },
            restore: { payload, _ in
                ThunderstormLibraryBackup.bringInEmoji(payload)
            }
        ))
    }

    private static func bringInEmoji(_ payload: Any) -> ThunderstormBackupOutcome {
        var outcome = ThunderstormBackupOutcome()
        guard let part = decode(EmojiPart.self, from: payload) else { return outcome }
        let defaults = UserDefaults.standard
        // Recent: this Mac's first, then the backup's it does not have.
        var recents = defaults.stringArray(forKey: emojiRecentsKey) ?? []
        for emoji in part.recents ?? [] where !recents.contains(emoji) {
            recents.append(emoji)
            outcome.added += 1
        }
        defaults.set(Array(recents.prefix(emojiRecentsLimit)), forKey: emojiRecentsKey)
        // How often: the larger count of the two, so importing twice never
        // doubles it.
        var counts = defaults.dictionary(forKey: emojiCountsKey) as? [String: Int] ?? [:]
        for (emoji, count) in part.counts ?? [:] where count > (counts[emoji] ?? 0) {
            counts[emoji] = count
        }
        defaults.set(counts, forKey: emojiCountsKey)
        for (emoji, tags) in part.tags ?? [:] {
            for tag in tags {
                if ThunderstormEmojiCustomTags.add(tag, for: emoji) { outcome.added += 1 } else { outcome.skipped += 1 }
            }
        }
        return outcome
    }

    // MARK: - Clipboard

    /// One clipboard entry: text, a link or a colour. Images, files and app
    /// objects stay on this Mac, and so does anything Droppy keeps
    /// concealed (a password).
    private struct ClipRecord: Codable {
        var type: String
        var content: String
        var date: Date
        var title: String?
        var sourceApp: String?
        var sourceAppBundleID: String?
        var isPinned: Bool?
        var isFavorite: Bool?
    }

    private static let clipboardHistoryLimit = 10_000
    private static let clipboardEntrySizeLimit = 1024 * 1024

    private static func registerClipboard() {
        register(ThunderstormBackupCategory(
            id: ThunderstormBackupCategoryID.clipboardPins,
            order: 150,
            title: { String(localized: "Pinned clipboard items") },
            isMirrored: false,
            localCount: { ThunderstormLibraryBackup.clipRecords(pinned: true).count },
            export: {
                let records = ThunderstormLibraryBackup.clipRecords(pinned: true)
                return records.isEmpty ? nil : ThunderstormLibraryBackup.jsonValue(records)
            },
            count: { ($0 as? [Any])?.count ?? 0 },
            restore: { payload, _ in
                await ThunderstormLibraryBackup.bringInClips(ThunderstormLibraryBackup.decodeList(ClipRecord.self, from: payload))
            }
        ))
        // Off for export until ticked: a history holds whatever was copied.
        register(ThunderstormBackupCategory(
            id: ThunderstormBackupCategoryID.clipboardHistory,
            order: 160,
            title: { String(localized: "Clipboard history") },
            exportedByDefault: false,
            isMirrored: false,
            localCount: { ThunderstormLibraryBackup.clipRecords(pinned: false).count },
            export: {
                let records = ThunderstormLibraryBackup.clipRecords(pinned: false)
                return records.isEmpty ? nil : ThunderstormLibraryBackup.jsonValue(records)
            },
            count: { ($0 as? [Any])?.count ?? 0 },
            restore: { payload, _ in
                await ThunderstormLibraryBackup.bringInClips(ThunderstormLibraryBackup.decodeList(ClipRecord.self, from: payload))
            }
        ))
    }

    /// The pinned and favourite entries, or every other one, newest first.
    private static func clipRecords(pinned: Bool) -> [ClipRecord] {
        var records: [ClipRecord] = []
        for item in ClipboardManager.shared.history where records.count < clipboardHistoryLimit {
            guard !item.isConcealed,
                  item.type == .text || item.type == .url || item.type == .color,
                  let content = item.content, !content.isEmpty,
                  content.utf8.count <= clipboardEntrySizeLimit,
                  (item.isPinned || item.isFavorite) == pinned else { continue }
            records.append(ClipRecord(
                type: item.type.rawValue,
                content: content,
                date: item.date,
                title: item.customTitle,
                sourceApp: item.sourceApp,
                sourceAppBundleID: item.sourceAppBundleID,
                isPinned: item.isPinned ? true : nil,
                isFavorite: item.isFavorite ? true : nil
            ))
        }
        return records
    }

    /// Through the clipboard's own import: its privacy rules, excluded
    /// apps and history limits apply, and duplicates are skipped.
    private static func bringInClips(_ records: [ClipRecord]) async -> ThunderstormBackupOutcome {
        let manager = ClipboardManager.shared
        await manager.awaitPersistedHistoryRestoredForSync()
        guard manager.isSafeToExportForSync else {
            return ThunderstormBackupOutcome(failure: String(localized: "Clipboard history is still loading. Try again in a moment."))
        }
        var batch = ClipboardImportReader.Batch()
        for record in records {
            guard let type = ClipboardType(rawValue: record.type),
                  type == .text || type == .url || type == .color,
                  !record.content.isEmpty else {
                batch.unsupported += 1
                continue
            }
            batch.items.append(ClipboardItem(
                type: type,
                content: record.content,
                date: record.date,
                sourceApp: record.sourceApp,
                sourceAppBundleID: record.sourceAppBundleID,
                isFavorite: record.isFavorite ?? false,
                isPinned: record.isPinned ?? false,
                customTitle: record.title
            ))
        }
        return clipboardOutcome(manager.importHistory(batch))
    }

    /// The clipboard import's counts as an outcome.
    static func clipboardOutcome(_ summary: ClipboardManager.ImportSummary) -> ThunderstormBackupOutcome {
        var outcome = ThunderstormBackupOutcome()
        outcome.added = summary.imported
        outcome.skipped = summary.duplicates
        outcome.leftOut = summary.privacy + summary.limited + summary.unsupported
        return outcome
    }

    /// Clipboard history from another app's export, as a backup part.
    static func clipboardHistoryPart(from items: [ClipboardItem]) -> Any? {
        let records = items.compactMap { item -> ClipRecord? in
            guard let content = item.content, !content.isEmpty else { return nil }
            return ClipRecord(
                type: item.type.rawValue,
                content: content,
                date: item.date,
                title: item.customTitle,
                sourceApp: item.sourceApp,
                sourceAppBundleID: item.sourceAppBundleID,
                isPinned: item.isPinned ? true : nil,
                isFavorite: item.isFavorite ? true : nil
            )
        }
        return records.isEmpty ? nil : jsonValue(records)
    }
}

/// One entry's hotkey in a backup, with the entry's name for the Shortcuts
/// page while the entry itself is not here.
struct ThunderstormBackupHotkeyRecord: Codable, Sendable {
    var hotkey: SavedShortcut
    var title: String?
}
