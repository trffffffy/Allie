import DroppyKit
//
//  ThunderstormNotesWindowLibrary.swift
//  Droppy
//
//  The notes folder as Thunderstorm knows it: every Markdown note in the
//  folder the user chose, newest first, and a search through what each one
//  says. The launcher's note rows and the notes window's note switcher both
//  read it, so they always agree on what is there.
//
//  - The folder is walked off the main thread: at most every ten seconds
//    while something asks, and straight away when the folder changes or the
//    notes window makes, renames or trashes a note. A plain save by the
//    window moves that note's row in place and walks nothing, not even for
//    the folder event its own write causes.
//  - A search reads every note in full, not just its first lines, off the
//    main thread. What it read is kept for the next keystroke, keyed by the
//    note's modification date, and let go after a few quiet minutes so an
//    idle Droppy does not hold the folder in memory.
//  - Making, renaming and trashing a note live here too
//    (`ThunderstormNotesFiles`), so the launcher and the window name and move
//    files the same way. A note's file name is its title.
//

import AppKit
import Combine
import Foundation

// MARK: - A note

/// One note in the folder. The file name without its extension is the title.
struct ThunderstormNoteRecord: Sendable, Hashable, Identifiable {
    let url: URL
    let title: String
    let modified: Date
    let size: Int

    var id: String { url.path }
}

/// A note a search found, with the line it was found on.
struct ThunderstormNoteMatch: Sendable, Hashable, Identifiable {
    let record: ThunderstormNoteRecord
    /// The text around the first hit, or empty when only the title matched.
    let excerpt: String

    var id: String { record.id }
}

// MARK: - The folder

@MainActor
final class ThunderstormNotesLibrary: ObservableObject {
    static let shared = ThunderstormNotesLibrary()

    /// Every note in the folder, the most recently edited first.
    @Published private(set) var notes: [ThunderstormNoteRecord] = []

    /// What a search read, shared with the detached tasks that read it.
    let contents = ThunderstormNotesContentCache()

    /// Bumped whenever the list of notes changes, so an answer kept for a
    /// query knows it is out of date.
    private(set) var revision = 0

    private var indexedFolderPath: String?
    private var indexedAt: Date?
    private var walkTask: Task<Void, Never>?
    private var walkGeneration = 0
    private var walkCompletions: [@MainActor @Sendable () -> Void] = []
    private var folderSource: DispatchSourceFileSystemObject?
    private var folderEventTask: Task<Void, Never>?
    private var purgeTask: Task<Void, Never>?
    /// The note the window just saved, right in the folder, with its new
    /// date and the folder's: the folder event that save causes (the file
    /// is replaced, so the folder's entry changes) is Droppy's own, and
    /// walks nothing.
    private var ownSave: OwnSave?

    private struct OwnSave {
        let path: String
        let modified: Date
        let folderPath: String
        /// The folder's own date once the save was done. Any later add,
        /// removal, rename or replacement in the folder moves it.
        let folderModified: Date
        let until: Date
    }

    /// How long what a search read stays in memory after the last search.
    private static let contentLifetimeNanoseconds: UInt64 = 5 * 60 * 1_000_000_000

    private init() {}

    var folder: URL? { ThunderstormMarkdownNotesProvider.shared.folder }

    func record(for url: URL) -> ThunderstormNoteRecord? {
        let path = url.standardizedFileURL.path
        return notes.first { $0.id == path }
    }

    // MARK: Walking the folder

    /// Walks the folder again unless it did so in the last `maximumAge`
    /// seconds (or is doing so now).
    func refreshIfStale(maximumAge: TimeInterval = 10) {
        guard let folder else {
            clear()
            return
        }
        if indexedFolderPath == folder.standardizedFileURL.path {
            if walkTask != nil { return }
            if let indexedAt, Date().timeIntervalSince(indexedAt) < maximumAge { return }
        }
        refreshNow()
    }

    /// Walks the folder now; `completion` runs once the new list is in.
    func refreshNow(then completion: (@MainActor @Sendable () -> Void)? = nil) {
        guard let folder = folder?.standardizedFileURL else {
            clear()
            completion?()
            return
        }
        if let completion { walkCompletions.append(completion) }
        if indexedFolderPath != folder.path {
            indexedFolderPath = folder.path
            indexedAt = nil
            ownSave = nil
            notes = []
            contents.removeAll()
            watchFolder(folder)
        }
        walkGeneration += 1
        let generation = walkGeneration
        walkTask?.cancel()
        walkTask = Task.detached(priority: .utility) {
            let records = ThunderstormNotesFiles.walk(folder)
            await MainActor.run {
                ThunderstormNotesLibrary.shared.finishWalk(records, generation: generation)
            }
        }
    }

    private func finishWalk(_ records: [ThunderstormNoteRecord], generation: Int) {
        guard generation == walkGeneration else { return }
        walkTask = nil
        indexedAt = Date()
        if notes != records {
            notes = records
            revision += 1
            contents.prune(keeping: Set(records.map(\.id)))
        }
        let completions = walkCompletions
        walkCompletions = []
        completions.forEach { $0() }
    }

    /// Forgets the folder: no notes, nothing read, nothing watched.
    func clear() {
        walkTask?.cancel()
        walkTask = nil
        walkGeneration += 1
        folderSource?.cancel()
        folderSource = nil
        indexedFolderPath = nil
        indexedAt = nil
        ownSave = nil
        if !notes.isEmpty { notes = [] }
        revision += 1
        contents.removeAll()
        let completions = walkCompletions
        walkCompletions = []
        completions.forEach { $0() }
    }

    /// The folder changed (Settings, the window's own picker).
    func folderDidChange() {
        indexedFolderPath = nil
        refreshNow()
    }

    /// A note was made, renamed or trashed by Droppy itself, or written
    /// where the list may not know it. One walk for a burst of them.
    func noteDidChange() {
        ownSave = nil
        scheduleWalk()
    }

    /// The notes window saved the note at `url` in place: its row takes the
    /// new date and size and moves to the top, without a walk of the folder.
    func noteWasSaved(_ metadata: ThunderstormNotesSavedFile) {
        let saved = metadata.url.standardizedFileURL
        let path = saved.path
        // A walk under way read the folder before this save: let a walk
        // after it bring the new date instead.
        guard let modified = metadata.modified,
              let folderPath = indexedFolderPath, walkTask == nil,
              let index = notes.firstIndex(where: { $0.id == path }) else {
            noteDidChange()
            return
        }
        // Only the folder's own entry is watched, so only a note right in
        // it raises an event to skip; one in a subfolder raises none.
        if saved.deletingLastPathComponent().path == folderPath,
           let folderModified = metadata.folderModified {
            ownSave = OwnSave(
                path: path,
                modified: modified,
                folderPath: folderPath,
                folderModified: folderModified,
                until: Date().addingTimeInterval(2)
            )
        } else {
            ownSave = nil
        }
        let old = notes[index]
        var updated = notes
        updated.remove(at: index)
        let record = ThunderstormNoteRecord(url: old.url, title: old.title, modified: modified, size: metadata.size ?? old.size)
        let position = updated.firstIndex { $0.modified <= modified } ?? updated.endIndex
        updated.insert(record, at: position)
        notes = updated
        // What a search found in it may have changed.
        revision += 1
    }

    /// Adds, removes and renames show up in the folder's own entry. Edits
    /// inside a note do not; the next walk reads their new dates.
    private func watchFolder(_ folder: URL) {
        folderSource?.cancel()
        folderSource = nil
        let descriptor = Darwin.open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        // The main queue: the handler only schedules a walk.
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .delete, .rename, .revoke],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.folderEvent()
        }
        source.setCancelHandler {
            Darwin.close(descriptor)
        }
        source.resume()
        folderSource = source
    }

    /// Something in the folder changed. Droppy's own save, just recorded,
    /// is skipped while the folder and the note are exactly as it left
    /// them; anything another app adds, removes or renames there meanwhile
    /// moves the folder's date, and that walks.
    private func folderEvent() {
        if let own = ownSave {
            if Date() < own.until, own.folderPath == indexedFolderPath,
               Self.modificationDate(atPath: own.folderPath) == own.folderModified,
               Self.modificationDate(atPath: own.path) == own.modified {
                return
            }
            ownSave = nil
        }
        scheduleWalk()
    }

    /// A fresh URL each time: a reused one answers from its cache of old
    /// values.
    private static func modificationDate(atPath path: String) -> Date? {
        try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private func scheduleWalk() {
        folderEventTask?.cancel()
        folderEventTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self?.refreshNow()
        }
    }

    // MARK: Searching

    /// The notes whose title or text holds every word of `query`, newest
    /// first, at most `limit`. The text is read in full, off the main thread.
    func search(_ query: String, limit: Int) async -> [ThunderstormNoteMatch] {
        let tokens = ThunderstormNotesFiles.searchTokens(of: query)
        guard !tokens.isEmpty else { return [] }
        refreshIfStale()
        let records = notes
        let cache = contents
        scheduleContentPurge()
        return await withCancellableDetachedOperation(priority: .userInitiated) {
            ThunderstormNotesFiles.search(tokens: tokens, in: records, cache: cache, limit: limit)
        }
    }

    private func scheduleContentPurge() {
        purgeTask?.cancel()
        purgeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.contentLifetimeNanoseconds)
            guard !Task.isCancelled else { return }
            self?.contents.removeAll()
        }
    }
}

// MARK: - What a search read

/// The text of the notes a search read, by path, kept while the note's
/// modification date stays the same. Touched from detached search tasks,
/// so every access holds the lock.
final class ThunderstormNotesContentCache: @unchecked Sendable {
    private struct Entry {
        let modified: Date
        let text: NSString
        let bytes: Int
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var totalBytes = 0

    /// Above this, a search still reads every note but keeps no more.
    private static let byteBudget = 24 * 1024 * 1024

    func text(for record: ThunderstormNoteRecord) -> NSString? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[record.id], entry.modified == record.modified else { return nil }
        return entry.text
    }

    func store(_ text: NSString, bytes: Int, for record: ThunderstormNoteRecord) {
        lock.lock()
        defer { lock.unlock() }
        if let old = entries.removeValue(forKey: record.id) {
            totalBytes -= old.bytes
        }
        guard totalBytes + bytes <= Self.byteBudget else { return }
        entries[record.id] = Entry(modified: record.modified, text: text, bytes: bytes)
        totalBytes += bytes
    }

    func prune(keeping paths: Set<String>) {
        lock.lock()
        defer { lock.unlock() }
        for (path, entry) in entries where !paths.contains(path) {
            entries.removeValue(forKey: path)
            totalBytes -= entry.bytes
        }
    }

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        entries = [:]
        totalBytes = 0
    }
}

// MARK: - Files

/// Reading, naming, making, renaming and trashing notes. Nothing here
/// touches a file outside the notes folder.
enum ThunderstormNotesFiles {
    static let noteExtensions: Set<String> = ["md", "markdown", "txt"]
    static let maximumNotes = 5000
    /// A note bigger than this is searched by its first 4 MB.
    static let searchByteLimit = 4 * 1024 * 1024

    // MARK: Walking and reading

    static func walk(_ folder: URL) -> [ThunderstormNoteRecord] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        let keySet = Set(keys)
        var records: [ThunderstormNoteRecord] = []
        while let url = enumerator.nextObject() as? URL {
            if Task.isCancelled { break }
            guard noteExtensions.contains(url.pathExtension.lowercased()) else { continue }
            let values = try? url.resourceValues(forKeys: keySet)
            guard values?.isRegularFile == true else { continue }
            records.append(ThunderstormNoteRecord(
                url: url.standardizedFileURL,
                title: url.deletingPathExtension().lastPathComponent,
                modified: values?.contentModificationDate ?? .distantPast,
                size: values?.fileSize ?? 0
            ))
            if records.count >= maximumNotes { break }
        }
        return records.sorted { $0.modified > $1.modified }
    }

    /// The note as text for a search: UTF-8, or the closest reading of it.
    static func searchText(of record: ThunderstormNoteRecord) -> (text: NSString, bytes: Int)? {
        guard let handle = try? FileHandle(forReadingFrom: record.url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: searchByteLimit) else { return ("", 0) }
        if let text = NSString(data: data, encoding: String.Encoding.utf8.rawValue) {
            return (text, data.count)
        }
        return (NSString(string: String(decoding: data, as: UTF8.self)), data.count)
    }

    /// A note's text for the editor, or nil when it is not UTF-8 (the
    /// window then shows it read-only and never writes it back).
    static func readText(at url: URL) -> (text: String, isUTF8: Bool)? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let text = String(data: data, encoding: .utf8) { return (text, true) }
        return (String(decoding: data, as: UTF8.self), false)
    }

    // MARK: Searching

    /// The words of a query, each matched on its own.
    static func searchTokens(of query: String) -> [String] {
        query
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    static func search(
        tokens: [String],
        in records: [ThunderstormNoteRecord],
        cache: ThunderstormNotesContentCache,
        limit: Int
    ) -> [ThunderstormNoteMatch] {
        let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var matches: [ThunderstormNoteMatch] = []
        for record in records {
            if Task.isCancelled || matches.count >= limit { break }
            let title = record.title as NSString
            var firstHit: NSRange?
            var text: NSString?
            var everyWord = true
            for token in tokens {
                if title.range(of: token, options: options).location != NSNotFound { continue }
                if text == nil {
                    if let cached = cache.text(for: record) {
                        text = cached
                    } else if let read = searchText(of: record) {
                        cache.store(read.text, bytes: read.bytes, for: record)
                        text = read.text
                    }
                }
                guard let body = text else {
                    everyWord = false
                    break
                }
                let hit = body.range(of: token, options: options)
                guard hit.location != NSNotFound else {
                    everyWord = false
                    break
                }
                if firstHit == nil { firstHit = hit }
            }
            guard everyWord else { continue }
            var hitLine = ""
            if let firstHit, let text {
                hitLine = Self.excerpt(of: text, around: firstHit)
            }
            matches.append(ThunderstormNoteMatch(record: record, excerpt: hitLine))
        }
        return matches
    }

    /// The line around a hit, trimmed to a row's width.
    static func excerpt(of text: NSString, around hit: NSRange) -> String {
        let line = text.lineRange(for: NSRange(location: hit.location, length: 0))
        let lineEnd = NSMaxRange(line)
        let start = max(line.location, hit.location - 32)
        let end = min(lineEnd, start + 120)
        guard end > start else { return "" }
        let window = text.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
        var snippet = text.substring(with: window)
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if window.location == line.location {
            snippet = strippingLineMarkers(snippet)
        }
        let leading = window.location > line.location ? "…" : ""
        var trailing = ""
        if NSMaxRange(window) < lineEnd {
            let rest = text.substring(with: NSRange(location: NSMaxRange(window), length: lineEnd - NSMaxRange(window)))
            if !rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { trailing = "…" }
        }
        return leading + snippet + trailing
    }

    /// A line without the Markdown that starts it: a heading's hashes, a
    /// list's dash or number, a task's box, a quote's bar.
    static func strippingLineMarkers(_ line: String) -> String {
        var rest = Substring(line)
        while rest.first == " " { rest = rest.dropFirst() }
        for marker in ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] ", "- ", "* ", "> "] where rest.hasPrefix(marker) {
            return String(rest.dropFirst(marker.count))
        }
        let hashes = rest.prefix { $0 == "#" }
        if !hashes.isEmpty, hashes.count <= 6, rest.dropFirst(hashes.count).first == " " {
            return String(rest.dropFirst(hashes.count + 1))
        }
        let digits = rest.prefix { $0.isNumber }
        if !digits.isEmpty, rest.dropFirst(digits.count).hasPrefix(". ") {
            return String(rest.dropFirst(digits.count + 2))
        }
        return String(rest)
    }

    // MARK: Names

    /// A title made safe as a file name: no slashes or colons, no leading
    /// dot, not empty, not longer than a file name should be.
    static func safeTitle(_ raw: String) -> String {
        var title = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while title.hasPrefix(".") { title.removeFirst() }
        if title.count > 120 { title = String(title.prefix(120)).trimmingCharacters(in: .whitespaces) }
        return title
    }

    /// The default title of a note made without one.
    static var untitledTitle: String { String(localized: "Untitled") }

    /// Whether `title` is the default title, or one of its numbered copies.
    static func isUntitled(_ title: String) -> Bool {
        let base = untitledTitle
        guard title.hasPrefix(base) else { return false }
        let rest = title.dropFirst(base.count).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty || Int(rest) != nil
    }

    /// A file name in `folder` for `title` that nothing uses yet ("Title",
    /// "Title 2"…), keeping `ext`. `ignoring` is the note being renamed, so a
    /// change of case alone keeps its name. Nil when the numbered names are
    /// exhausted, never an occupied candidate.
    static func availableURL(for title: String, in folder: URL, ext: String = "md", ignoring current: URL? = nil) -> URL? {
        let manager = FileManager.default
        var candidate = folder.appendingPathComponent(title).appendingPathExtension(ext)
        var counter = 2
        while manager.fileExists(atPath: candidate.path),
              candidate.standardizedFileURL.path.lowercased() != current?.standardizedFileURL.path.lowercased() {
            guard counter < 1000 else { return nil }
            candidate = folder.appendingPathComponent("\(title) \(counter)").appendingPathExtension(ext)
            counter += 1
        }
        return candidate
    }

    /// The first line of a note as a title, without its Markdown.
    static func title(fromFirstLineOf text: String) -> String? {
        guard let line = text.split(separator: "\n", omittingEmptySubsequences: true)
            .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        var title = strippingLineMarkers(String(line))
        for marker in ["**", "__", "~~", "==", "`", "*"] {
            title = title.replacingOccurrences(of: marker, with: "")
        }
        title = safeTitle(title)
        if title.count > 60 {
            title = String(title.prefix(60)).trimmingCharacters(in: .whitespaces)
        }
        return title.isEmpty ? nil : title
    }

    // MARK: Changing files

    /// Renames a note within its folder; returns where it went, or nil when
    /// the name was empty, unchanged or the move failed.
    @discardableResult
    static func rename(_ url: URL, to rawTitle: String) -> URL? {
        let title = safeTitle(rawTitle)
        guard !title.isEmpty else { return nil }
        let current = url.deletingPathExtension().lastPathComponent
        guard title != current else { return nil }
        let ext = url.pathExtension.isEmpty ? "md" : url.pathExtension
        guard let destination = availableURL(for: title, in: url.deletingLastPathComponent(), ext: ext, ignoring: url) else { return nil }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            return destination.standardizedFileURL
        } catch {
            return nil
        }
    }

    /// Moves a note to the Trash; returns where it went there, for Undo.
    static func moveToTrash(_ url: URL) -> URL? {
        var resulting: NSURL?
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
            return resulting.map { $0 as URL } ?? url
        } catch {
            return nil
        }
    }

    /// Puts a trashed note back where it was, if that name is still free.
    static func restore(_ trashed: URL, to original: URL) -> Bool {
        guard !FileManager.default.fileExists(atPath: original.path) else { return false }
        do {
            try FileManager.default.moveItem(at: trashed, to: original)
            return true
        } catch {
            return false
        }
    }
}
