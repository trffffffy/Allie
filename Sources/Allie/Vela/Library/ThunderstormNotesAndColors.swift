import DroppyKit
//
//  ThunderstormNotesAndColors.swift
//  Droppy
//
//  A folder of Markdown notes in the launcher:
//
//  - "Show Notes" brings up the floating notes window
//    (`ThunderstormNotesWindowController`), or hides it while it is in front.
//  - "New Note", and "note Groceries" for a note with that title.
//  - Every note, found by its title or by anything it says. The text is
//    read in full off the main thread (`ThunderstormNotesLibrary`); its rows
//    join the list a moment after the titles, up to 200 notes in all.
//  - ⌘K on a note: open it in its own app, show it in Finder, rename it,
//    move it to the Trash (asked first, with Undo).
//
//  Colours live in ThunderstormColors.swift.
//

import AppKit
import Foundation

// MARK: - Markdown notes

@MainActor
final class ThunderstormMarkdownNotesProvider: ThunderstormLibraryProvider {
    static let shared = ThunderstormMarkdownNotesProvider()
    let commandPrefix = "mdnote"

    static let folderKey = "thunderstormMarkdownNotesFolder"
    /// Note rows one query can return.
    static let resultLimit = 200

    /// The query the last full-text search answered, what it found, and
    /// which list of notes it searched.
    private var contentQuery = ""
    private var contentRevision = -1
    private var contentMatches: [ThunderstormNoteMatch] = []
    private var pendingContentQuery: String?
    private var contentTask: Task<Void, Never>?
    private var folderChangeID = UUID()

    private let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    /// The chosen notes folder; none until the user picks one.
    var folder: URL? {
        guard let path = UserDefaults.standard.string(forKey: Self.folderKey), !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    func setFolder(_ url: URL?, onCompletion: (() -> Void)? = nil) {
        // The open note holds typing no save could take: the folder stays
        // until the window's banner is answered, and says so.
        let request = UUID()
        folderChangeID = request
        Task { @MainActor [weak self] in
            defer { onCompletion?() }
            let session = ThunderstormNotesWindowController.shared.session
            guard await session.finishEditing() else {
                NSSound.beep()
                ThunderstormNotesWindowController.shared.show()
                return
            }
            guard let self, self.folderChangeID == request else { return }
            UserDefaults.standard.set(url?.path, forKey: Self.folderKey)
            self.resetContentSearch()
            ThunderstormNotesLibrary.shared.folderDidChange()
            session.folderDidChange()
            ThunderstormLibrary.notifyChanged()
        }
    }

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        var descriptors = [ThunderstormCommandDescriptor(
            id: "mdnote:show",
            title: String(localized: "Show Notes"),
            subtitle: String(localized: "Notes"),
            detail: String(localized: "Open the floating notes window"),
            symbolName: "note.text",
            keywords: ["notes", "notepad", "scratchpad", "markdown", "floating notes", "jot"],
            rankingBias: 32
        )]
        guard folder != nil else { return descriptors }
        descriptors.append(ThunderstormCommandDescriptor(
            id: "mdnote:new",
            title: String(localized: "New note"),
            subtitle: String(localized: "Notes folder"),
            detail: String(localized: "Make a Markdown note in your notes folder"),
            symbolName: "square.and.pencil",
            keywords: ["note", "markdown", "new note", "create note"],
            rankingBias: 30
        ))
        return descriptors
    }

    func queryResults(for query: String) -> [ThunderstormSearchResult] {
        guard let folder else { return [] }
        let library = ThunderstormNotesLibrary.shared
        library.refreshIfStale()
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        var rows: [ThunderstormSearchResult] = []

        // "note Groceries" makes (or opens) Groceries.md.
        if trimmed.lowercased().hasPrefix("note ") {
            let title = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if !title.isEmpty {
                let encoded = title.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? title
                rows.append(.libraryCommand(
                    id: "mdnote:create|\(encoded)",
                    title: String(localized: "New note: \(title)"),
                    subtitle: folder.lastPathComponent,
                    symbolName: "square.and.pencil",
                    score: 2300
                ))
            }
        }

        let key = ThunderstormStringUtilities.normalized(trimmed)
        guard key.count >= 2 else { return rows }

        // Titles, from the list in memory.
        var found: [(record: ThunderstormNoteRecord, score: Double, excerpt: String)] = []
        var seen = Set<String>()
        for record in library.notes {
            let score = ThunderstormLibraryScoring.score(title: record.title, keywords: [], query: trimmed)
            guard score > 0 else { continue }
            found.append((record, score * 0.8, ""))
            seen.insert(record.id)
        }

        // What the notes say, searched in full off the main thread: the
        // rows join this list when that search answers.
        if key == contentQuery, contentRevision == library.revision {
            for match in contentMatches where seen.insert(match.id).inserted {
                found.append((match.record, 320 + recencyBonus(match.record), match.excerpt))
            }
        } else {
            searchContents(trimmed, key: key)
        }

        found.sort { $0.score > $1.score }
        for item in found.prefix(Self.resultLimit) {
            rows.append(.libraryCommand(
                id: "mdnote:open|\(item.record.url.path)",
                title: item.record.title,
                subtitle: item.excerpt.isEmpty ? relativeFormatter.localizedString(for: item.record.modified, relativeTo: Date()) : item.excerpt,
                detail: relativePath(of: item.record.url, in: folder),
                symbolName: "doc.text",
                score: item.score
            ))
        }
        return rows
    }

    /// A little lift for the notes edited lately, never enough to pass a
    /// title match.
    private func recencyBonus(_ record: ThunderstormNoteRecord) -> Double {
        let days = Date().timeIntervalSince(record.modified) / 86_400
        return max(0, 30 - days)
    }

    private func relativePath(of url: URL, in folder: URL) -> String {
        let base = folder.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : url.lastPathComponent
    }

    private func searchContents(_ query: String, key: String) {
        guard pendingContentQuery != key else { return }
        pendingContentQuery = key
        contentTask?.cancel()
        contentTask = Task { @MainActor [weak self] in
            let library = ThunderstormNotesLibrary.shared
            let revision = library.revision
            let matches = await library.search(query, limit: Self.resultLimit)
            guard !Task.isCancelled, let self, self.pendingContentQuery == key else { return }
            self.pendingContentQuery = nil
            self.contentQuery = key
            self.contentRevision = revision
            self.contentMatches = matches
            // Run the query again only when the text found a note its
            // title did not.
            let titleMatches = Set(library.notes.lazy
                .filter { ThunderstormLibraryScoring.score(title: $0.title, keywords: [], query: query) > 0 }
                .map(\.id))
            if matches.contains(where: { !titleMatches.contains($0.id) }) {
                Self.requeryLauncher(ifShowing: key)
            }
        }
    }

    func resetContentSearch() {
        contentTask?.cancel()
        contentTask = nil
        pendingContentQuery = nil
        contentQuery = ""
        contentRevision = -1
        contentMatches = []
    }

    /// Runs the launcher's query again (for rows that changed after it ran),
    /// when it is still `key`, or any query when `key` is nil.
    static func requeryLauncher(ifShowing key: String? = nil) {
        guard let model = ThunderstormWindowController.shared.rootSearchModel else { return }
        let showing = ThunderstormStringUtilities.normalized(model.query.trimmingCharacters(in: .whitespaces))
        guard !showing.isEmpty else { return }
        if let key, showing != key { return }
        model.refreshForLateLibraryResults()
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        let payload = self.payload(of: commandID)
        switch payload {
        case "show":
            return { ThunderstormNotesWindowController.shared.toggle() }
        case "new":
            return { ThunderstormNotesWindowController.shared.newNote() }
        default:
            break
        }
        let parts = payload.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "open":
            let url = URL(fileURLWithPath: parts[1])
            return { ThunderstormNotesWindowController.shared.open(url) }
        case "create":
            let title = parts[1].removingPercentEncoding ?? parts[1]
            return { ThunderstormNotesWindowController.shared.newNote(title: title) }
        default:
            return nil
        }
    }
}

// MARK: - ⌘K on a note

@MainActor
enum ThunderstormNotesFeature {
    static func register() {
        ThunderstormRowActions.register(id: "notes.ownRow", placement: .primary) { result, _ in
            Self.noteRowItems(for: result)
        }
        ThunderstormRowActions.register(id: "notes.ownRowTrash", placement: .destructive) { result, _ in
            Self.trashItems(for: result)
        }
    }

    private static let openPrefix = "mdnote:open|"

    /// The note behind a launcher row, when the row is one.
    static func noteURL(for result: ThunderstormSearchResult) -> URL? {
        guard let commandID = result.commandID, commandID.hasPrefix(openPrefix) else { return nil }
        let path = String(commandID.dropFirst(openPrefix.count))
        return path.isEmpty ? nil : URL(fileURLWithPath: path)
    }

    private static func noteRowItems(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        guard let url = noteURL(for: result) else { return [] }
        let appName = NSWorkspace.shared.urlForApplication(toOpen: url).map {
            FileManager.default.displayName(atPath: $0.path)
        }
        return [
            ThunderstormMenuItem(
                id: "notes.openInApp",
                title: appName.map { String(localized: "Open in \($0)") } ?? String(localized: "Open in Default App"),
                symbolName: "arrow.up.forward.app",
                startsSection: true,
                chord: ThunderstormKeyChord("o", [.command])
            ) {
                ThunderstormWindowController.shared.dismissForExternalAction {
                    NSWorkspace.shared.open(url)
                }
            },
            ThunderstormMenuItem(
                id: "notes.reveal",
                title: String(localized: "Show in Finder"),
                symbolName: "folder",
                chord: ThunderstormKeyChord(.returnKey, [.command])
            ) {
                ThunderstormLibraryActions.reveal(url)
            },
            ThunderstormMenuItem(
                id: "notes.rename",
                title: String(localized: "Rename Note…"),
                symbolName: "pencil",
                chord: ThunderstormKeyChord("r", [.command, .shift])
            ) {
                Self.presentRename(url)
            },
        ]
    }

    private static func trashItems(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        guard let url = noteURL(for: result) else { return [] }
        return [ThunderstormMenuItem(
            id: "notes.trash",
            title: String(localized: "Move to Trash…"),
            symbolName: "trash",
            startsSection: true,
            chord: ThunderstormKeyChord("x", [.control]),
            isDestructive: true
        ) {
            Self.confirmMoveToTrash(url)
        }]
    }

    // MARK: Rename

    /// The new name in the launcher's own argument bar, the old one filled in.
    static func presentRename(_ url: URL) {
        let request = ThunderstormArgumentRequest(
            commandID: "mdnote:rename",
            title: String(localized: "Rename Note"),
            symbolName: "pencil",
            arguments: [ThunderstormArgument(
                id: "name",
                placeholder: String(localized: "Name"),
                defaultValue: url.deletingPathExtension().lastPathComponent
            )],
            actionTitle: String(localized: "Rename"),
            completion: .keepsPanelOpen
        ) { values in
            ThunderstormNotesFeature.rename(url, to: values["name"])
        }
        ThunderstormWindowController.shared.presentArguments(request, standalone: false)
    }

    static func rename(_ url: URL, to newTitle: String) {
        let current = url.deletingPathExtension().lastPathComponent
        let wanted = ThunderstormNotesFiles.safeTitle(newTitle)
        guard !wanted.isEmpty, wanted != current else { return }
        // The window may hold typing for this note that is not on disk yet.
        let session = ThunderstormNotesWindowController.shared.session
        Task { @MainActor in
            guard await session.renameNote(url, to: wanted) != nil else {
                ThunderstormStatus.failure(String(localized: "Could not rename the note"))
                return
            }
            ThunderstormStatus.success(String(localized: "Note renamed"))
            refreshAfterChange()
        }
    }

    // MARK: Trash

    /// Asks in a glass dialog, then moves the note to the Trash, with Undo.
    static func confirmMoveToTrash(_ url: URL, in window: NSWindow? = NSApp.keyWindow) {
        let name = url.deletingPathExtension().lastPathComponent
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Move “\(name)” to the Trash?")
        alert.informativeText = String(localized: "You can put it back from the Trash.")
        alert.droppySymbol = "trash"
        alert.addButton(withTitle: String(localized: "Move to Trash")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        DroppyNativeAlert.present(alert, for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            ThunderstormNotesFeature.moveToTrash(url)
        }
    }

    private static func moveToTrash(_ url: URL) {
        let session = ThunderstormNotesWindowController.shared.session
        Task { @MainActor in
            guard let trashed = await session.trashNote(url) else {
                ThunderstormStatus.failure(String(localized: "Could not move the note to the Trash"))
                return
            }
            session.noteWasTrashed(url)
            refreshAfterChange()
            let name = url.deletingPathExtension().lastPathComponent
            ThunderstormStatus.success(
                String(localized: "\(name) moved to the Trash"),
                actionTitle: String(localized: "Undo")
            ) {
                Task { @MainActor in
                    guard await ThunderstormNotesDisk.run({ ThunderstormNotesFiles.restore(trashed, to: url) }) else {
                        ThunderstormStatus.failure(String(localized: "Could not put the note back"))
                        return
                    }
                    ThunderstormNotesFeature.refreshAfterChange()
                }
            }
        }
    }

    /// The folder changed under the launcher: walk it, then show it.
    static func refreshAfterChange() {
        ThunderstormMarkdownNotesProvider.shared.resetContentSearch()
        ThunderstormNotesLibrary.shared.refreshNow {
            ThunderstormMarkdownNotesProvider.requeryLauncher()
        }
    }
}
