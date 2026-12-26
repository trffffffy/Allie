import DroppyKit
//
//  ThunderstormSnippets.swift
//  Droppy
//
//  Snippets: saved text, pasted from Thunderstorm, or typed out anywhere by
//  its keyword (`ThunderstormSnippetExpander`). Type ";addr" in any app and
//  it becomes the address. Text may carry placeholders
//  (`ThunderstormPlaceholders`): `{clipboard}`, `{date}`, `{cursor}`,
//  `{argument name="…"}`, another snippet with `{snippet name="…"}`.
//
//  Snippets live in Thunderstorm's library file, or, when the user picks a
//  folder, one Markdown file each in that folder
//  (`ThunderstormSnippetFolder`), so they can sync through iCloud Drive or
//  Git and be edited in any text editor.
//

import AppKit
import ApplicationServices
import Combine
import Foundation

struct ThunderstormSnippet: Codable, Identifiable, Hashable {
    enum Format: String, Codable, CaseIterable, Sendable {
        /// Pasted as it is.
        case plain
        /// Pasted as rich text where the app takes it, as Markdown elsewhere.
        case markdown
    }

    var id = UUID()
    var name: String
    var text: String
    /// Typed anywhere, it is replaced by the text. Empty for none.
    var keyword: String = ""
    /// Off: kept in the library, but not in search, never expanded, and its
    /// hotkey is idle.
    var isEnabled: Bool = true
    /// A keyword asks before it is replaced.
    var confirmsBeforeInserting: Bool = false
    var format: Format = .plain
    /// Pinned to the top of the snippets list, in the order pinned.
    var pinnedAt: Date?
    /// When it was made; nil for one made before this was kept.
    var created: Date?

    init(
        id: UUID = UUID(),
        name: String,
        text: String,
        keyword: String = "",
        isEnabled: Bool = true,
        confirmsBeforeInserting: Bool = false,
        format: Format = .plain,
        pinnedAt: Date? = nil,
        created: Date? = Date()
    ) {
        self.id = id
        self.name = name
        self.text = text
        self.keyword = keyword
        self.isEnabled = isEnabled
        self.confirmsBeforeInserting = confirmsBeforeInserting
        self.format = format
        self.pinnedAt = pinnedAt
        self.created = created
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, text, keyword, isEnabled, confirmsBeforeInserting, format, pinnedAt, created
    }

    /// Every field but the text is optional in the file, so a library or a
    /// backup written before a field existed still reads.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        keyword = try container.decodeIfPresent(String.self, forKey: .keyword) ?? ""
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        confirmsBeforeInserting = try container.decodeIfPresent(Bool.self, forKey: .confirmsBeforeInserting) ?? false
        format = (try? container.decodeIfPresent(Format.self, forKey: .format)) ?? .plain
        pinnedAt = try? container.decodeIfPresent(Date.self, forKey: .pinnedAt)
        created = try? container.decodeIfPresent(Date.self, forKey: .created)
    }

    var isPinned: Bool { pinnedAt != nil }

    /// The id its command, hotkey, alias and favourite are kept under.
    var commandID: String { "snippet:" + id.uuidString }

    /// The keyword as the expander matches it: case does not matter.
    var normalizedKeyword: String { keyword.lowercased() }
}

@MainActor
final class ThunderstormSnippetStore: ObservableObject {
    static let shared = ThunderstormSnippetStore()

    /// The switch as it was before expansion asked for consent. Read once
    /// (`migrateExpansionSwitch`) and never again, so a library backup that
    /// still carries it cannot turn expansion on.
    static let expansionEnabledKey = "thunderstormSnippetExpansionEnabled"
    /// Keyword expansion: off until the user turns it on.
    static let expansionOnKey = "thunderstormSnippetExpansionOn"
    private static let expansionMigratedKey = "thunderstormSnippetExpansionMigrated"
    /// Expand only once a space, Return or punctuation follows the keyword.
    static let delimiterKey = "thunderstormSnippetExpandAfterDelimiter"
    /// A keyword typed with a capital capitalises the snippet.
    static let matchCaseKey = "thunderstormSnippetMatchKeywordCase"
    /// The folder snippets are kept in, one Markdown file each; unset for
    /// the library file.
    static let folderKey = "thunderstormSnippetsFolder"

    @Published private(set) var snippets: [ThunderstormSnippet]
    /// The snippets folder in use, nil for the library file.
    @Published private(set) var folderURL: URL?
    /// The folder is set but cannot be read (an unplugged disk): the last
    /// snippets read from it stay, and nothing is written.
    @Published private(set) var isFolderUnavailable = false
    /// Snippets whose file in the snippets folder could not be read: kept as
    /// they were last read, and read-only until the file reads again.
    @Published private(set) var unreadableIDs: Set<UUID> = []

    private let file = ThunderstormJSONFile<[ThunderstormSnippet]>(name: "snippets.json")
    private var folder: ThunderstormSnippetFolder?
    /// Folder writes wait a moment, so typing in the editor is one write.
    private var pendingWrites: [UUID: Task<Void, Never>] = [:]
    private struct DirtyEdit {
        let generation = UUID()
        let snippet: ThunderstormSnippet
    }
    private var dirtyEdits: [UUID: DirtyEdit] = [:]
    private var conflictDialogs: [UUID: UUID] = [:]
    /// The folder has been read since it was attached. Until then nothing
    /// is written to it (a write needs to know each snippet's file), and the
    /// snippets it held are read-only (`isReadOnly`): the copy in memory is
    /// the library file's, which the files may have moved past since.
    /// Published, so a page waiting on it opens up when the read lands.
    @Published private(set) var isFolderLoaded = false
    /// Deleted before the folder's first read landed: their files go to the
    /// Trash once it is known which files they are.
    private var pendingFolderDeletes: Set<UUID> = []
    private var folderReload: Task<Void, Never>?
    private var folderReloadAgain = false
    /// New snippets nothing has been typed into yet: kept for their page,
    /// but never written (no file in the snippets folder, no library write)
    /// until they hold a name or text.
    private var unsavedBlankIDs: Set<UUID> = []

    private init() {
        snippets = file.load() ?? []
        Self.migrateExpansionSwitch(hasKeywords: snippets.contains { $0.keyword.count >= 2 })
        if let path = UserDefaults.standard.string(forKey: Self.folderKey), !path.isEmpty {
            attachFolder(ThunderstormSnippetFolder(url: URL(fileURLWithPath: path, isDirectory: true)), loaded: nil)
        }
    }

    // MARK: Settings

    var isExpansionEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.expansionOnKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.expansionOnKey)
            objectWillChange.send()
            // Turning it on is the first use: macOS asks for Input
            // Monitoring now, never before.
            if newValue, PermissionManager.shared.isInputMonitoringUndetermined {
                _ = PermissionManager.shared.requestInputMonitoring()
            }
            ThunderstormSnippetExpander.shared.reload()
        }
    }

    var expandsAfterDelimiter: Bool {
        get { UserDefaults.standard.bool(forKey: Self.delimiterKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.delimiterKey)
            objectWillChange.send()
            ThunderstormSnippetExpander.shared.reload()
        }
    }

    var matchesKeywordCase: Bool {
        get { UserDefaults.standard.bool(forKey: Self.matchCaseKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.matchCaseKey)
            objectWillChange.send()
            ThunderstormSnippetExpander.shared.reload()
        }
    }

    /// Expansion used to be on unless switched off. Where it already worked
    /// (Input Monitoring granted, a snippet with a keyword) it stays on, so
    /// an update breaks nobody's typing; everywhere else it starts off and
    /// asks for the permission only when it is turned on.
    private static func migrateExpansionSwitch(hasKeywords: Bool) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: expansionMigratedKey) else { return }
        defaults.set(true, forKey: expansionMigratedKey)
        guard defaults.object(forKey: expansionOnKey) == nil else { return }
        let wasOn = defaults.object(forKey: expansionEnabledKey) as? Bool ?? true
        defaults.set(wasOn && hasKeywords && CGPreflightListenEventAccess(), forKey: expansionOnKey)
    }

    // MARK: Reading

    func snippet(id: UUID) -> ThunderstormSnippet? {
        snippets.first { $0.id == id }
    }

    func snippet(forCommandID commandID: String) -> ThunderstormSnippet? {
        let base = ThunderstormEntryID.baseCommandID(commandID)
        guard base.hasPrefix("snippet:"), let id = UUID(uuidString: String(base.dropFirst("snippet:".count))) else {
            return nil
        }
        return snippet(id: id)
    }

    /// Pinned first, in the order they were pinned, then by name.
    var sorted: [ThunderstormSnippet] {
        snippets.sorted(by: Self.listOrder)
    }

    nonisolated static func listOrder(_ lhs: ThunderstormSnippet, _ rhs: ThunderstormSnippet) -> Bool {
        switch (lhs.pinnedAt, rhs.pinnedAt) {
        case let (left?, right?): return left < right
        case (.some, nil): return true
        case (nil, .some): return false
        case (nil, nil): return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// A snippet's text by its name, else by its keyword, for
    /// `{snippet name="…"}`. Case does not matter.
    func placeholderText(named name: String) -> String? {
        let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { return nil }
        if let byName = snippets.first(where: { $0.name.lowercased() == wanted }) { return byName.text }
        return snippets.first { !$0.keyword.isEmpty && $0.normalizedKeyword == wanted }?.text
    }

    /// The arguments a snippet asks for, nested snippets included.
    func arguments(of snippet: ThunderstormSnippet) -> [ThunderstormPlaceholderArgument] {
        ThunderstormPlaceholders.arguments(in: snippet.text) { [weak self] in self?.placeholderText(named: $0) }
    }

    // MARK: Changing

    /// Whether changes to it cannot be saved now: its file in the snippets
    /// folder could not be read, or the folder has not been read since it
    /// was attached and this copy may be behind its file. A snippet made
    /// here meanwhile (new, imported, duplicated) is on no disk yet, so it
    /// can be edited.
    func isReadOnly(_ id: UUID) -> Bool {
        guard folder != nil else { return false }
        if unreadableIDs.contains(id) { return true }
        return !isFolderLoaded && dirtyEdits[id] == nil && !unsavedBlankIDs.contains(id)
    }

    /// Whether its file in the snippets folder could not be read.
    func isUnreadable(_ id: UUID) -> Bool {
        folder != nil && unreadableIDs.contains(id)
    }

    /// Returns once the snippets folder's first read since it was attached
    /// has landed: at once when no folder is in use or it already has.
    func finishFirstFolderRead() async {
        guard folder != nil, !isFolderLoaded, let reading = folderReload else { return }
        await reading.value
    }

    private static func isBlank(_ snippet: ThunderstormSnippet) -> Bool {
        snippet.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && snippet.text.isEmpty
    }

    /// Keeps `snippet`. False, with the reason in the status, when it is
    /// read-only (`isReadOnly`): an edit made to a copy the file may have
    /// moved past would overwrite that file without asking.
    @discardableResult
    func save(_ snippet: ThunderstormSnippet) -> Bool {
        let isNew: Bool
        if let index = snippets.firstIndex(where: { $0.id == snippet.id }) {
            guard snippets[index] != snippet else { return true }
            guard !isReadOnly(snippet.id) else {
                ThunderstormStatus.failure(unreadableIDs.contains(snippet.id)
                    ? String(localized: "“\(snippet.name)” was not saved: its file could not be read.")
                    : String(localized: "The snippets folder is still being read. Try again in a moment."))
                return false
            }
            snippets[index] = snippet
            isNew = false
        } else {
            snippets.append(snippet)
            isNew = true
        }
        // A new snippet with nothing in it yet (Add snippet…) is kept for
        // its page only: written, it would leave an empty file behind in a
        // synced folder, and in the Trash once it is dropped.
        if Self.isBlank(snippet), isNew || unsavedBlankIDs.contains(snippet.id) {
            unsavedBlankIDs.insert(snippet.id)
            return true
        }
        unsavedBlankIDs.remove(snippet.id)
        if folder != nil {
            dirtyEdits[snippet.id] = DirtyEdit(snippet: snippet)
            scheduleFolderWrite(of: snippet.id)
            didChange()
        } else {
            persist()
        }
        return true
    }

    /// Adds every one of `incoming` at once: one write of the library (or
    /// one scheduled file write each in the snippets folder) and one change
    /// announced, however many there are. Imports and backups use it; one
    /// save each rewrote the whole library file per snippet.
    func insert(_ incoming: [ThunderstormSnippet]) {
        guard !incoming.isEmpty else { return }
        var taken = Set(snippets.map(\.id))
        var added: [ThunderstormSnippet] = []
        for var snippet in incoming {
            if taken.contains(snippet.id) { snippet.id = UUID() }
            taken.insert(snippet.id)
            added.append(snippet)
        }
        snippets.append(contentsOf: added)
        if folder != nil {
            for snippet in added {
                dirtyEdits[snippet.id] = DirtyEdit(snippet: snippet)
                scheduleFolderWrite(of: snippet.id)
            }
            didChange()
        } else {
            persist()
        }
    }

    /// Deletes it (a file in the snippets folder goes to the Trash). Its
    /// alias, hidden state, hotkey and favourite go with it.
    @discardableResult
    func delete(_ id: UUID) -> Bool {
        if unsavedBlankIDs.remove(id) != nil {
            // Never written anywhere: only the page's copy goes.
            snippets.removeAll { $0.id == id }
            return true
        }
        if let folder {
            guard !isFolderUnavailable else {
                ThunderstormStatus.failure(String(localized: "The snippets folder is unavailable. Nothing was deleted."))
                return false
            }
            if isFolderLoaded {
                do {
                    try folder.remove(id)
                } catch {
                    ThunderstormStatus.failure(String(localized: "Could not delete the snippet: \(error.localizedDescription)"))
                    return false
                }
            } else {
                pendingFolderDeletes.insert(id)
            }
        }
        pendingWrites[id]?.cancel()
        pendingWrites[id] = nil
        dirtyEdits[id] = nil
        conflictDialogs[id] = nil
        snippets.removeAll { $0.id == id }
        if folder != nil {
            didChange()
        } else {
            persist()
        }
        return true
    }

    /// A copy under a new id, so nothing kept for the original (its hotkey,
    /// alias, keyword, pin) comes along.
    @discardableResult
    func duplicate(_ id: UUID) -> ThunderstormSnippet? {
        guard let original = snippet(id: id) else { return nil }
        var copy = original
        copy.id = UUID()
        copy.name = ThunderstormQuicklinkStore.copyName(original.name, existing: Set(snippets.map(\.name)))
        copy.keyword = ""
        copy.pinnedAt = nil
        copy.created = Date()
        save(copy)
        return copy
    }

    func setPinned(_ pinned: Bool, for id: UUID) {
        guard var snippet = snippet(id: id) else { return }
        snippet.pinnedAt = pinned ? Date() : nil
        save(snippet)
    }

    /// Whether it shows up in the launcher's own search (the entry is not
    /// hidden). Its hotkey, keyword, alias and favourite work either way.
    func isShownInSearch(_ id: UUID) -> Bool {
        !ThunderstormEntryStore.shared.isHidden(ThunderstormEntryID.command("snippet:" + id.uuidString))
    }

    func setShownInSearch(_ shown: Bool, for id: UUID) {
        ThunderstormEntryStore.shared.setHidden(
            !shown,
            for: ThunderstormEntryID.command("snippet:" + id.uuidString),
            title: snippet(id: id)?.name
        )
        objectWillChange.send()
    }

    /// An import: adds what is new, skips one with a name or text already
    /// here (or twice in the file), and says how many of each.
    func add(importing incoming: [ThunderstormSnippet]) -> (added: Int, skipped: Int) {
        var names = Set(snippets.map { $0.name.lowercased() })
        var texts = Set(snippets.map(\.text))
        var fresh: [ThunderstormSnippet] = []
        var skipped = 0
        for snippet in incoming {
            let name = snippet.name.lowercased()
            guard !snippet.text.isEmpty, !names.contains(name), !texts.contains(snippet.text) else {
                skipped += 1
                continue
            }
            fresh.append(snippet)
            names.insert(name)
            texts.insert(snippet.text)
        }
        insert(fresh)
        return (fresh.count, skipped)
    }

    /// What the library file, a moved folder, a backup and the readable copy
    /// hold: every snippet but the new ones nothing has been typed into yet.
    var storedSnippets: [ThunderstormSnippet] {
        unsavedBlankIDs.isEmpty ? snippets : snippets.filter { !unsavedBlankIDs.contains($0.id) }
    }

    private func persist() {
        file.save(storedSnippets)
        didChange()
    }

    private func didChange() {
        ThunderstormLibrary.notifyChanged()
        ThunderstormSnippetExpander.shared.reload()
    }

    // MARK: The snippets folder

    /// Keeps snippets as Markdown files in `url` from now on. What the
    /// library holds is written into the folder (a snippet already there,
    /// by id or by name and text, is left as it is), and what the folder
    /// already holds joins the library. Nil goes back to the library file,
    /// taking the folder's snippets along; the files stay where they are.
    /// The folder is read off the main thread. Returns a line saying what
    /// moved.
    @discardableResult
    func useFolder(_ url: URL?) async -> String {
        // The folder in use may still be on its first read, before which
        // none of its edits can be written.
        await finishFirstFolderRead()
        flushFolderWrites()
        guard dirtyEdits.isEmpty else {
            return String(localized: "Save or resolve the pending snippet edits before changing folders.")
        }
        if let url {
            let target = ThunderstormSnippetFolder(url: url)
            guard case .loaded(let onDisk) = await Self.read(target), onDisk.unknownFileNames.isEmpty else {
                return String(localized: "The selected snippets folder could not be read. Your current folder was kept.")
            }
            // Edits made while the folder was read are part of the move.
            flushFolderWrites()
            guard dirtyEdits.isEmpty else {
                return String(localized: "Save or resolve the pending snippet edits before changing folders.")
            }
            let moving = storedSnippets
            var written = 0
            var copied: [ThunderstormSnippet] = []
            for snippet in moving where !onDisk.snippets.contains(where: {
                $0.id == snippet.id || ($0.name == snippet.name && $0.text == snippet.text)
            }) {
                switch target.write(snippet, force: false) {
                case .written:
                    written += 1
                    copied.append(snippet)
                case .failed(let message):
                    return message
                case .conflict:
                    return String(localized: "The selected snippets folder changed during the move. Your current folder was kept.")
                }
            }
            guard case .loaded(let verified) = await Self.read(target), copied.allSatisfy({ copy in
                verified.snippets.contains { $0.id == copy.id && $0.name == copy.name && $0.text == copy.text }
            }) else {
                return String(localized: "The copied snippets could not be verified. Your current folder was kept.")
            }
            // The library file keeps its copy, a fallback should the folder
            // ever be lost.
            let stored = storedSnippets
            file.save(stored)
            guard file.load() == stored else {
                return String(localized: "The snippet library could not be saved. Your current folder was kept.")
            }
            detachFolder()
            UserDefaults.standard.set(url.path, forKey: Self.folderKey)
            attachFolder(target, loaded: verified)
            didChange()
            return String(localized: "Moved \(written) snippets into \(url.lastPathComponent).")
        }
        let stored = storedSnippets
        file.save(stored)
        guard file.load() == stored else {
            return String(localized: "The snippet library could not be saved. Your current folder was kept.")
        }
        detachFolder()
        folderURL = nil
        isFolderUnavailable = false
        if !unreadableIDs.isEmpty { unreadableIDs = [] }
        UserDefaults.standard.removeObject(forKey: Self.folderKey)
        didChange()
        return String(localized: "Your snippets are back in Vela's library.")
    }

    /// The snippet's file in the snippets folder, if it has one.
    func fileURL(of id: UUID) -> URL? {
        folder?.fileURL(of: id)
    }

    /// Starts using `folder`: with what a read of it found, or read now,
    /// off the main thread. Until that read lands the snippets in memory
    /// stay (the library file's copy at launch), so nothing that hangs off a
    /// snippet is pruned, and nothing is written to the folder.
    private func attachFolder(_ folder: ThunderstormSnippetFolder, loaded: ThunderstormSnippetFolder.Loaded?) {
        self.folder = folder
        folderURL = folder.url
        if isFolderLoaded { isFolderLoaded = false }
        folder.onChange = { [weak self, weak folder] in
            guard let self, let folder, self.folder === folder else { return }
            self.reloadFromFolder()
        }
        folder.startWatching()
        if let loaded {
            adopt(loaded, from: folder)
        } else {
            reloadFromFolder()
        }
    }

    private func detachFolder() {
        folder?.stopWatching()
        folder = nil
        if isFolderLoaded { isFolderLoaded = false }
        pendingFolderDeletes = []
        folderReload?.cancel()
        folderReload = nil
        folderReloadAgain = false
    }

    private enum FolderRead {
        case loaded(ThunderstormSnippetFolder.Loaded)
        case unchanged
        case unavailable
        /// Droppy kept writing while the folder was read.
        case busy
    }

    /// Reads `folder` off the main thread and applies what it found. A read
    /// that one of Droppy's own writes overtook is taken again.
    private static func read(
        _ folder: ThunderstormSnippetFolder,
        preservingBaselines dirtyIDs: @MainActor () -> Set<UUID> = { [] },
        known: @MainActor () -> [ThunderstormSnippet] = { [] },
        allowsUnchanged: Bool = false
    ) async -> FolderRead {
        for _ in 0..<3 {
            guard let scan = await folder.read() else { return .unavailable }
            switch folder.apply(scan, preservingBaselines: dirtyIDs(), known: known(), allowsUnchanged: allowsUnchanged) {
            case .loaded(let loaded): return .loaded(loaded)
            case .unchanged: return .unchanged
            case .superseded: continue
            }
        }
        return .busy
    }

    /// The folder changed on disk (an editor, a sync): read it again, off
    /// the main thread, keeping any edit made here that has not been written
    /// yet. One read at a time; changes during it ask for one more.
    private func reloadFromFolder() {
        guard let folder else { return }
        guard folderReload == nil else {
            folderReloadAgain = true
            return
        }
        folderReload = Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await Self.read(
                folder,
                preservingBaselines: { Set(self.dirtyEdits.keys) },
                known: { self.snippetsFromBefore },
                allowsUnchanged: self.isFolderLoaded && self.unreadableIDs.isEmpty
            )
            guard !Task.isCancelled, self.folder === folder else { return }
            self.folderReload = nil
            switch result {
            case .loaded(let loaded):
                self.adopt(loaded, from: folder)
            case .unchanged:
                if self.isFolderUnavailable { self.isFolderUnavailable = false }
            case .unavailable:
                if !self.isFolderUnavailable { self.isFolderUnavailable = true }
            case .busy:
                // Droppy's own writes keep landing; their FSEvents bring
                // another read.
                break
            }
            if self.folderReloadAgain {
                self.folderReloadAgain = false
                self.reloadFromFolder()
            }
        }
    }

    /// The snippets an unreadable file the folder never read may hold: the
    /// ones in memory, but not an edit still waiting to be written or a new
    /// one nothing has been typed into (those stay on their own).
    private var snippetsFromBefore: [ThunderstormSnippet] {
        snippets.filter { dirtyEdits[$0.id] == nil && !unsavedBlankIDs.contains($0.id) }
    }

    /// Takes in what a read of the folder found.
    private func adopt(_ loaded: ThunderstormSnippetFolder.Loaded, from folder: ThunderstormSnippetFolder) {
        let isFirstRead = !isFolderLoaded
        // Published once, on the first read: the snippets it held stop being
        // read-only, even when the read changed none of them.
        if isFirstRead { isFolderLoaded = true }
        if isFolderUnavailable { isFolderUnavailable = false }
        if unreadableIDs != loaded.unreadableIDs { unreadableIDs = loaded.unreadableIDs }
        var disk = loaded.snippets
        if isFirstRead {
            // Deleted before the read landed: now their files are known.
            for id in pendingFolderDeletes {
                do {
                    try folder.remove(id)
                } catch {
                    ThunderstormStatus.failure(String(localized: "Could not delete the snippet: \(error.localizedDescription)"))
                }
            }
            disk.removeAll { pendingFolderDeletes.contains($0.id) }
            pendingFolderDeletes = []
            // Edits made before the read landed were held back: write them.
            for id in dirtyEdits.keys where pendingWrites[id] == nil {
                scheduleFolderWrite(of: id)
            }
        }
        let merged = preservingDirtyEdits(in: disk)
        guard merged != snippets else { return }
        snippets = merged
        didChange()
    }

    private func preservingDirtyEdits(in disk: [ThunderstormSnippet]) -> [ThunderstormSnippet] {
        var loaded = disk
        for (id, edit) in dirtyEdits {
            let mine = edit.snippet
            if let index = loaded.firstIndex(where: { $0.id == id }) {
                loaded[index] = mine
            } else {
                loaded.append(mine)
            }
        }
        // A new snippet with nothing in it yet is on no disk: its page keeps it.
        for snippet in snippets where unsavedBlankIDs.contains(snippet.id) && !loaded.contains(where: { $0.id == snippet.id }) {
            loaded.append(snippet)
        }
        return loaded
    }

    private func scheduleFolderWrite(of id: UUID) {
        pendingWrites[id]?.cancel()
        pendingWrites[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, let self else { return }
            self.pendingWrites[id] = nil
            self.writeToFolder(id, force: false)
        }
    }

    /// Writes every edit still waiting, at once.
    func flushFolderWrites() {
        let ids = Array(dirtyEdits.keys)
        for id in ids {
            pendingWrites[id]?.cancel()
            pendingWrites[id] = nil
            writeToFolder(id, force: false)
        }
    }

    private func writeToFolder(_ id: UUID, force: Bool) {
        // Before the first read nothing is known of the files, so a write
        // would make a second file beside the snippet's own: it waits, and
        // the read writes it once it lands.
        guard let folder, isFolderLoaded, !isFolderUnavailable, let edit = dirtyEdits[id] else { return }
        guard !unreadableIDs.contains(id) else {
            // Its file could not be read: writing would overwrite or
            // duplicate what it holds. The edit waits until it reads again.
            ThunderstormStatus.failure(String(localized: "“\(edit.snippet.name)” was not saved: its file could not be read."))
            return
        }
        switch folder.write(edit.snippet, force: force) {
        case .written:
            dirtyEdits[id] = nil
        case .failed(let message):
            ThunderstormStatus.failure(message)
        case .conflict(let onDisk):
            resolveConflict(edit, onDisk: onDisk, folder: folder)
        }
    }

    /// The file changed on disk after it was last read here, and this edit
    /// would overwrite that. Asked in a glass dialog; keeping both is the
    /// answer that loses nothing, so it is the default.
    private func resolveConflict(_ edit: DirtyEdit, onDisk: ThunderstormSnippet?, folder: ThunderstormSnippetFolder) {
        let mine = edit.snippet
        guard conflictDialogs[mine.id] == nil else { return }
        conflictDialogs[mine.id] = edit.generation
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "“\(mine.name)” changed on disk")
        alert.informativeText = onDisk == nil
            ? String(localized: "Its file was moved or deleted outside Allie after you opened it.")
            : String(localized: "Its file was edited outside Allie after you opened it.")
        alert.addButton(withTitle: String(localized: "Keep both"))
        alert.addButton(withTitle: String(localized: "Use the file’s version"))
        alert.addButton(withTitle: String(localized: "Replace the file")).hasDestructiveAction = true
        DroppyNativeAlert.present(alert, for: NSApp.keyWindow) { [weak self] response in
            guard let self else { return }
            if self.conflictDialogs[mine.id] == edit.generation { self.conflictDialogs[mine.id] = nil }
            guard self.folder === folder else { return }
            guard self.dirtyEdits[mine.id]?.generation == edit.generation else {
                if self.dirtyEdits[mine.id] != nil { self.scheduleFolderWrite(of: mine.id) }
                return
            }
            switch response {
            case .alertFirstButtonReturn:
                // Mine becomes a new snippet; the file keeps its own.
                var copy = mine
                copy.id = UUID()
                copy.name = ThunderstormQuicklinkStore.copyName(mine.name, existing: Set(self.snippets.map(\.name)))
                copy.keyword = ""
                switch folder.write(copy, force: false) {
                case .written: break
                case .failed(let message):
                    ThunderstormStatus.failure(message)
                    return
                case .conflict: return
                }
                self.useDiskVersion(of: mine.id, in: folder)
            case .alertSecondButtonReturn:
                self.useDiskVersion(of: mine.id, in: folder)
            case .alertThirdButtonReturn:
                self.writeToFolder(mine.id, force: true)
            default:
                break
            }
        }
    }

    /// The file's version wins: read off the main thread, then the edit made
    /// here is dropped.
    private func useDiskVersion(of id: UUID, in folder: ThunderstormSnippetFolder) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await Self.read(
                folder,
                preservingBaselines: { Set(self.dirtyEdits.keys).subtracting([id]) },
                known: { self.snippetsFromBefore }
            )
            guard self.folder === folder else { return }
            guard case .loaded(let loaded) = result else {
                ThunderstormStatus.failure(String(localized: "The snippets folder could not be read. Your pending edit was kept."))
                return
            }
            self.dirtyEdits[id] = nil
            self.pendingWrites[id]?.cancel()
            self.pendingWrites[id] = nil
            self.adopt(loaded, from: folder)
        }
    }

    // MARK: Inserting

    /// Fills the snippet's placeholders and puts the text where the caret
    /// is (typed when short, pasted otherwise).
    static func insert(_ snippet: ThunderstormSnippet, arguments: [String: String] = [:]) {
        let rendering = render(snippet, arguments: arguments)
        ThunderstormTextInsertion.insert(
            rendering.text,
            cursorOffsetFromEnd: rendering.cursorOffsetFromEnd,
            markdown: snippet.format == .markdown
        )
    }

    static func render(_ snippet: ThunderstormSnippet, arguments: [String: String] = [:]) -> ThunderstormPlaceholderRendering {
        var context = ThunderstormPlaceholderContext(target: .text)
        context.arguments = arguments
        return ThunderstormPlaceholders.render(snippet.text, context: context)
    }

    /// Puts the filled-in text on the clipboard.
    static func copy(_ snippet: ThunderstormSnippet, arguments: [String: String] = [:]) {
        let text = render(snippet, arguments: arguments).text
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        HapticFeedback.copy()
    }
}

// MARK: - The launcher's commands

@MainActor
final class ThunderstormSnippetProvider: ThunderstormLibraryProvider {
    static let shared = ThunderstormSnippetProvider()
    let commandPrefix = "snippet"

    /// Opens the list of every snippet.
    static let searchCommandID = "snippet:search"
    /// Opens the snippet editor.
    static let createCommandID = "snippet:create"

    private var store: ThunderstormSnippetStore { .shared }

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        var descriptors = [
            ThunderstormCommandDescriptor(
                id: Self.searchCommandID,
                title: String(localized: "Search Snippets"),
                subtitle: String(localized: "Snippets"),
                detail: String(localized: "Every snippet, with its text and keyword."),
                symbolName: "text.quote",
                keywords: ["snippets", "text", "templates", "browse snippets", "manage snippets"],
                rankingBias: 30
            ),
            ThunderstormCommandDescriptor(
                id: Self.createCommandID,
                title: String(localized: "Create Snippet"),
                subtitle: String(localized: "Snippets"),
                detail: String(localized: "Text you paste from Vela or expand by keyword."),
                symbolName: "plus.bubble",
                keywords: ["new snippet", "add snippet", "snippet", "template"],
                rankingBias: 30
            ),
        ]
        for snippet in store.snippets where snippet.isEnabled && !snippet.name.isEmpty {
            descriptors.append(ThunderstormCommandDescriptor(
                id: snippet.commandID,
                title: snippet.name,
                subtitle: snippet.keyword.isEmpty
                    ? String(localized: "Snippet")
                    : "\(String(localized: "Snippet")) · \(snippet.keyword)",
                detail: String(snippet.text.prefix(120)),
                symbolName: snippet.format == .markdown ? "doc.richtext" : "text.quote",
                keywords: [snippet.keyword] + snippet.text.split(separator: " ").prefix(8).map(String.init),
                rankingBias: 40
            ))
        }
        return descriptors
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        if commandID == Self.searchCommandID {
            return { ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormSnippetBrowserScreen.screenID) }
        }
        if commandID == Self.createCommandID {
            return { ThunderstormLibraryEditors.presentSnippetEditor() }
        }
        guard let snippet = store.snippet(forCommandID: commandID), snippet.isEnabled else { return nil }
        if store.arguments(of: snippet).contains(where: { $0.defaultValue == nil }),
           let request = argumentRequest(for: commandID) {
            // Run with nothing typed (a hotkey, a droplet launcher): ask.
            return { ThunderstormWindowController.shared.presentArguments(request, standalone: true) }
        }
        return { ThunderstormSnippetStore.insert(snippet) }
    }
}

extension ThunderstormSnippetProvider: ThunderstormArgumentProviding {
    /// A snippet with `{argument}` asks for its values in the bar, then
    /// pastes. Before, `{argument}` was always empty.
    func argumentRequest(for commandID: String) -> ThunderstormArgumentRequest? {
        guard !commandID.contains("|"),
              let snippet = store.snippet(forCommandID: commandID), snippet.isEnabled else { return nil }
        let arguments = store.arguments(of: snippet)
        guard !arguments.isEmpty else { return nil }
        return ThunderstormArgumentRequest(
            commandID: snippet.commandID,
            title: snippet.name,
            symbolName: "text.quote",
            arguments: ThunderstormPlaceholders.argumentFields(arguments),
            actionTitle: String(localized: "Paste")
        ) { values in
            ThunderstormSnippetStore.insert(
                snippet,
                arguments: ThunderstormPlaceholders.argumentValues(from: values, for: arguments)
            )
        }
    }

    func argumentCommandID(forKeyword keyword: String) -> String? {
        let typed = keyword.lowercased()
        guard !typed.isEmpty,
              let snippet = store.snippets.first(where: { $0.isEnabled && !$0.keyword.isEmpty && $0.normalizedKeyword == typed }),
              !store.arguments(of: snippet).isEmpty else { return nil }
        return snippet.commandID
    }
}

extension ThunderstormSnippetProvider: ThunderstormPanelCommandProviding {
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        switch commandID {
        case Self.searchCommandID:
            return { ThunderstormWindowController.shared.push(ThunderstormSnippetBrowserScreen()) }
        case Self.createCommandID:
            return { ThunderstormLibraryEditors.presentSnippetEditor() }
        default:
            return nil
        }
    }
}
