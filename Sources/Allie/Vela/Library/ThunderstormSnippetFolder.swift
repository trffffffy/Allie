import DroppyKit
//
//  ThunderstormSnippetFolder.swift
//  Droppy
//
//  Snippets as one Markdown file each, in a folder the user picks, so they
//  sync through iCloud Drive or Git and open in any editor. A file reads:
//
//      ---
//      id: "1F0C…"
//      name: "Address"
//      keyword: ";addr"
//      enabled: true
//      ---
//      Droppy Lane 1
//      1234 AB Amsterdam
//
//  Everything under the front matter is the snippet's text, exactly. A file
//  without front matter is a snippet named after the file. Only `id` and
//  the fields that differ from their defaults are written, and a file Droppy
//  did not write keeps whatever else its front matter says.
//
//  Edits made outside Droppy are picked up as they land (FSEvents). Before
//  an edit made here is written, the file is read again: when it changed
//  since Droppy last read it, the write stops and the store asks what to do
//  (`ThunderstormSnippetStore.resolveConflict`) instead of overwriting.
//
//  The folder is read off the main thread (an iCloud Drive file may have to
//  download first) and the result applied on it. A read that Droppy's own
//  write overtook is thrown away and taken again, and one that finds every
//  file as Droppy last wrote it changes nothing. A file is decoded as UTF-8,
//  else by its own stated encoding, and a .txt file as Latin-1 last. One that
//  still cannot be read keeps the snippet it held when last read, read-only,
//  so a stray file never takes the whole folder down; only a folder that
//  cannot be listed is unavailable.
//

import AppKit
import CoreServices
import CryptoKit
import Foundation

@MainActor
final class ThunderstormSnippetFolder {
    enum WriteOutcome {
        case written
        /// The file changed on disk since it was last read; nil when it is
        /// gone. Nothing was written.
        case conflict(ThunderstormSnippet?)
        case failed(String)
    }

    let url: URL
    /// Called on the main thread after files in the folder change.
    var onChange: (@MainActor () -> Void)?

    /// What each snippet's file held when it was last read or written.
    private var records: [UUID: Record] = [:]
    /// Counts Droppy's own writes and removals, so a read they overtook is
    /// known to be stale.
    private var revision = 0
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "Droppy.Thunderstorm.snippetsFolder")
    private let streamContext = StreamContext()

    private struct Record {
        let fileURL: URL
        let contents: String
    }

    /// One read of the folder, taken off the main thread.
    struct Scan: Sendable {
        struct File: Sendable {
            let name: String
            let fileURL: URL
            /// Nil when the file could not be read or decoded.
            let contents: String?
        }

        let files: [File]
        /// `revision` when the read started.
        fileprivate let revision: Int
    }

    /// The snippets a read found.
    struct Loaded {
        var snippets: [ThunderstormSnippet]
        /// Snippets whose file could not be read this time: kept as they
        /// were, read-only until the file reads again.
        var unreadableIDs: Set<UUID>
        /// Files that could not be read and were never read before, so it is
        /// not known which snippet each holds.
        var unknownFileNames: [String]
    }

    enum ApplyResult {
        case loaded(Loaded)
        /// Every file is as it was last read or written here: nothing to do.
        case unchanged
        /// Droppy wrote to the folder while it was being read: read again.
        case superseded
    }

    init(url: URL) {
        self.url = url.standardizedFileURL
    }

    // MARK: Reading

    /// Every snippet file's contents, read off the main thread. Nil when
    /// the folder itself cannot be listed.
    func read() async -> Scan? {
        let url = self.url
        let revision = self.revision
        let files = await Task.detached(priority: .userInitiated) {
            ThunderstormSnippetFolder.readFiles(in: url)
        }.value
        return files.map { Scan(files: $0, revision: revision) }
    }

    nonisolated private static func readFiles(in url: URL) -> [Scan.File]? {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
              let names = try? fileManager.contentsOfDirectory(atPath: url.path) else { return nil }
        return names.sorted().filter(isSnippetFile).map { name in
            let fileURL = url.appendingPathComponent(name)
            let contents = (try? Data(contentsOf: fileURL)).flatMap { decode($0, fileURL: fileURL) }
            return Scan.File(name: name, fileURL: fileURL, contents: contents)
        }
    }

    /// A file's text: UTF-8, else the encoding the file states (its byte
    /// order mark or extended attribute), and for a .txt file Windows Latin
    /// or Latin-1 last, which read any bytes at all.
    nonisolated static func decode(_ data: Data, fileURL: URL) -> String? {
        if let text = String(data: data, encoding: .utf8) { return text }
        var encoding = String.Encoding.utf8
        if let text = try? String(contentsOf: fileURL, usedEncoding: &encoding) { return text }
        guard fileURL.pathExtension.lowercased() == "txt" else { return nil }
        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    /// Turns a read into snippets, on the main thread. `dirtyIDs` are edits
    /// waiting to be written: their files keep the baseline they were edited
    /// against. `known` are the snippets from before, for an unreadable file
    /// this folder never read: none of them is let go while one such file
    /// may be holding it. `allowsUnchanged` false reads every file into
    /// snippets even when nothing changed on disk (to let go of snippets
    /// kept read-only before).
    func apply(
        _ scan: Scan,
        preservingBaselines dirtyIDs: Set<UUID> = [],
        known: [ThunderstormSnippet] = [],
        allowsUnchanged: Bool = true
    ) -> ApplyResult {
        guard scan.revision == revision else { return .superseded }
        if allowsUnchanged, isUnchanged(scan) { return .unchanged }
        var snippets: [ThunderstormSnippet] = []
        var fresh: [UUID: Record] = [:]
        var unreadableIDs: Set<UUID> = []
        var unknownFileNames: [String] = []
        for file in scan.files {
            let name = file.name
            guard let contents = file.contents else {
                // What it held when last read, as it was.
                if let lastRead = records.first(where: { $0.value.fileURL.lastPathComponent == name }),
                   fresh[lastRead.key] == nil {
                    var snippet = Self.snippet(from: lastRead.value.contents, fileName: name)
                    snippet.id = lastRead.key
                    fresh[lastRead.key] = lastRead.value
                    snippets.append(snippet)
                    unreadableIDs.insert(lastRead.key)
                } else {
                    unknownFileNames.append(name)
                }
                continue
            }
            let fileURL = file.fileURL
            var snippet = Self.snippet(from: contents, fileName: name)
            // Preserve established IDs; only a collision gets a new identity.
            // Case matters here because both files can exist on this volume.
            if fresh[snippet.id] != nil {
                snippet.id = Self.derivedID(forFileName: name)
                var collision = 0
                while fresh[snippet.id] != nil {
                    collision += 1
                    snippet.id = Self.identifier(for: "droppy-snippet-collision:\(collision):\(name)")
                }
            }
            fresh[snippet.id] = Record(fileURL: fileURL, contents: contents)
            snippets.append(snippet)
        }
        if !unknownFileNames.isEmpty {
            // Which snippet such a file holds is not known, so every one from
            // before that no readable file accounts for stays, read-only:
            // dropping one would prune its alias, hotkey and favourite.
            for snippet in known where fresh[snippet.id] == nil && !unreadableIDs.contains(snippet.id) {
                snippets.append(snippet)
                unreadableIDs.insert(snippet.id)
            }
        }
        for id in dirtyIDs {
            // The disk may change while an edit waits to save. Reading that
            // change must not silently approve overwriting it on the next write.
            // An edit with no baseline yet keeps what this read found: dropping
            // that record would send the next write to a new file, a second
            // copy of the snippet beside its own.
            if let baseline = records[id] { fresh[id] = baseline }
        }
        records = fresh
        return .loaded(Loaded(snippets: snippets, unreadableIDs: unreadableIDs, unknownFileNames: unknownFileNames))
    }

    /// Every file reads exactly as it was last read or written here, and no
    /// other file came or went: the read was Droppy's own write coming back
    /// through FSEvents.
    private func isUnchanged(_ scan: Scan) -> Bool {
        guard !records.isEmpty, scan.files.count == records.count else { return false }
        var known: [String: String] = [:]
        for record in records.values {
            known[record.fileURL.lastPathComponent] = record.contents
        }
        return scan.files.allSatisfy { file in
            guard let contents = file.contents else { return false }
            return known[file.name] == contents
        }
    }

    func fileURL(of id: UUID) -> URL? {
        records[id]?.fileURL
    }

    nonisolated private static func isSnippetFile(_ name: String) -> Bool {
        guard !name.hasPrefix("."), !name.hasPrefix("~") else { return false }
        let lowered = name.lowercased()
        return lowered.hasSuffix(".md") || lowered.hasSuffix(".markdown") || lowered.hasSuffix(".txt")
    }

    // MARK: Writing

    /// Writes `snippet` to its file (a new one for a new snippet). Without
    /// `force`, a file that changed on disk since it was last read is left
    /// alone and the conflict reported.
    func write(_ snippet: ThunderstormSnippet, force: Bool) -> WriteOutcome {
        let fileManager = FileManager.default
        var target: URL
        var renamedTarget: URL?
        if let record = records[snippet.id] {
            let current: String?
            do {
                let data = try Data(contentsOf: record.fileURL)
                guard let text = Self.decode(data, fileURL: record.fileURL) else {
                    let error = CocoaError(.fileReadInapplicableStringEncoding)
                    return .failed(String(localized: "Could not read “\(snippet.name)”: \(error.localizedDescription)"))
                }
                current = text
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                current = nil
            } catch {
                return .failed(String(localized: "Could not read “\(snippet.name)”: \(error.localizedDescription)"))
            }
            if !force, current != record.contents {
                let onDisk = current.map { Self.snippet(from: $0, fileName: record.fileURL.lastPathComponent) }
                return .conflict(onDisk.map { found in
                    var found = found
                    found.id = snippet.id
                    return found
                })
            }
            target = record.fileURL
            // Named after the snippet before it was renamed: the file
            // follows the new name, when that name is free.
            let previous = Self.snippet(from: record.contents, fileName: record.fileURL.lastPathComponent)
            if previous.name != snippet.name,
               record.fileURL.deletingPathExtension().lastPathComponent == Self.fileBaseName(for: previous.name) {
                renamedTarget = uniqueFileURL(for: snippet.name, excluding: record.fileURL)
            }
        } else {
            target = uniqueFileURL(for: snippet.name, excluding: nil)
        }

        let preserved = records[snippet.id].map { Self.frontMatter(of: $0.contents).extra } ?? []
        let contents = Self.contents(of: snippet, keeping: preserved)
        do {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            try contents.write(to: target, atomically: true, encoding: .utf8)
            if let renamedTarget,
               (try? fileManager.moveItem(at: target, to: renamedTarget)) != nil {
                target = renamedTarget
            }
            records[snippet.id] = Record(fileURL: target, contents: contents)
            revision += 1
            return .written
        } catch {
            return .failed(String(localized: "Could not save “\(snippet.name)”: \(error.localizedDescription)"))
        }
    }

    /// Moves the snippet's file to the Trash.
    func remove(_ id: UUID) throws {
        guard let record = records[id] else { return }
        try FileManager.default.trashItem(at: record.fileURL, resultingItemURL: nil)
        records[id] = nil
        revision += 1
    }

    private func uniqueFileURL(for name: String, excluding: URL?) -> URL {
        let base = Self.fileBaseName(for: name)
        var candidate = url.appendingPathComponent(base + ".md")
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path), candidate.standardizedFileURL != excluding?.standardizedFileURL {
            candidate = url.appendingPathComponent("\(base) \(number).md")
            number += 1
        }
        return candidate
    }

    /// A file name for a snippet: its name without the characters a file
    /// name cannot hold.
    static func fileBaseName(for name: String) -> String {
        var cleaned = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        if cleaned.count > 80 { cleaned = String(cleaned.prefix(80)) }
        return cleaned.isEmpty ? String(localized: "Snippet") : cleaned
    }

    // MARK: The file format

    private static let knownKeys: Set<String> = ["id", "name", "keyword", "enabled", "confirm", "format", "pinned", "created"]

    /// A snippet read from a file's contents.
    static func snippet(from contents: String, fileName: String) -> ThunderstormSnippet {
        let parsed = frontMatter(of: contents)
        let fields = parsed.fields
        let fallbackName = (fileName as NSString).deletingPathExtension
        let id = fields["id"].flatMap { UUID(uuidString: $0) } ?? derivedID(forFileName: fileName)
        return ThunderstormSnippet(
            id: id,
            name: fields["name"].flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName,
            text: parsed.body,
            keyword: fields["keyword"] ?? "",
            isEnabled: fields["enabled"].map { boolValue($0) } ?? true,
            confirmsBeforeInserting: fields["confirm"].map { boolValue($0) } ?? false,
            format: fields["format"].flatMap { ThunderstormSnippet.Format(rawValue: $0.lowercased()) } ?? .plain,
            pinnedAt: fields["pinned"].flatMap { dateValue($0) },
            created: fields["created"].flatMap { dateValue($0) }
        )
    }

    /// A file's contents for `snippet`. `extra` are front matter lines of
    /// the file's own (written by someone else) that are kept as they were.
    static func contents(of snippet: ThunderstormSnippet, keeping extra: [String] = []) -> String {
        var lines = ["---"]
        lines.append("id: " + quoted(snippet.id.uuidString))
        lines.append("name: " + quoted(snippet.name))
        if !snippet.keyword.isEmpty { lines.append("keyword: " + quoted(snippet.keyword)) }
        if !snippet.isEnabled { lines.append("enabled: false") }
        if snippet.confirmsBeforeInserting { lines.append("confirm: true") }
        if snippet.format != .plain { lines.append("format: " + snippet.format.rawValue) }
        if let pinnedAt = snippet.pinnedAt { lines.append("pinned: " + iso.string(from: pinnedAt)) }
        if let created = snippet.created { lines.append("created: " + iso.string(from: created)) }
        lines.append(contentsOf: extra)
        lines.append("---")
        return lines.joined(separator: "\n") + "\n" + snippet.text
    }

    /// The front matter's fields we know, the lines we do not (kept), and
    /// the text under it. A file with no front matter is all text.
    static func frontMatter(of contents: String) -> (fields: [String: String], extra: [String], body: String) {
        var lines = contents.components(separatedBy: "\n")
        // A file saved with Windows line ends carries "\r" on each line.
        guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---",
              let close = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines) == "---" }) else {
            return ([:], [], contents)
        }
        var fields: [String: String] = [:]
        var extra: [String] = []
        for line in lines[1..<close] {
            guard let colon = line.firstIndex(of: ":") else {
                if !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { extra.append(line) }
                continue
            }
            let key = line[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let raw = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if knownKeys.contains(key) {
                fields[key] = unquoted(raw)
            } else {
                extra.append(line)
            }
        }
        lines.removeSubrange(0...close)
        return (fields, extra, lines.joined(separator: "\n"))
    }

    /// A value as a double-quoted string (JSON's escapes, which front
    /// matter reads too), so a keyword like ";addr" or a name with a colon
    /// stays what it is.
    private static func quoted(_ value: String) -> String {
        ThunderstormPlaceholders.jsonStringLiteral(value)
    }

    private static func unquoted(_ raw: String) -> String {
        if raw.hasPrefix("\""), raw.hasSuffix("\""), raw.count >= 2,
           let data = "[\(raw)]".data(using: .utf8),
           let array = try? JSONSerialization.jsonObject(with: data) as? [String],
           let value = array.first {
            return value
        }
        if raw.hasPrefix("'"), raw.hasSuffix("'"), raw.count >= 2 {
            return String(raw.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return raw
    }

    private static func boolValue(_ raw: String) -> Bool {
        ["true", "yes", "on", "1"].contains(raw.lowercased())
    }

    private nonisolated(unsafe) static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static func dateValue(_ raw: String) -> Date? {
        iso.date(from: raw)
    }

    /// An id for a file that names none, the same every time it is read,
    /// so the snippet's hotkey and alias hold until Droppy writes the file
    /// and gives it an id of its own.
    static func derivedID(forFileName name: String) -> UUID {
        identifier(for: name.lowercased())
    }

    private static func identifier(for value: String) -> UUID {
        let digest = Array(SHA256.hash(data: Data(value.utf8)))
        return UUID(uuid: (
            digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
            digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]
        ))
    }

    // MARK: Watching

    /// What the FSEvents callback reaches: the folder, through a weak
    /// reference, so a stream that outlives it calls nothing. The stream
    /// holds it retained from `startWatching` to `stopWatching`.
    private final class StreamContext: @unchecked Sendable {
        weak var folder: ThunderstormSnippetFolder?
    }

    func startWatching() {
        guard stream == nil else { return }
        streamContext.folder = self
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passRetained(streamContext).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let box = Unmanaged<StreamContext>.fromOpaque(info).takeUnretainedValue()
            Task { @MainActor in
                guard let folder = box.folder else { return }
                folder.onChange?()
            }
        }
        // The parent too, so a folder renamed or recreated is noticed.
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.3,
            flags
        ) else {
            Unmanaged.passUnretained(streamContext).release()
            return
        }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            Unmanaged.passUnretained(streamContext).release()
            return
        }
        stream = created
    }

    /// Ends the watch. Every owner calls it before letting go of a folder
    /// it started watching (there is no deinit doing it behind its back).
    func stopWatching() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        streamContext.folder = nil
        Unmanaged.passUnretained(streamContext).release()
    }
}
