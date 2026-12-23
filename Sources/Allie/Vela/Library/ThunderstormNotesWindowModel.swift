import DroppyKit
//
//  ThunderstormNotesWindowModel.swift
//  Droppy
//
//  The notes window's document: which note is open, its text, and keeping
//  that text and the file on disk the same.
//
//  - Typing saves about 300 ms after the last key, and on leaving a note,
//    hiding the window or quitting. Hiding never waits on a save: a save
//    that is blocked or failed keeps the typing here, with its banner, for
//    the next time the window shows. Only what would replace the note (open
//    another, ⌘N, another folder, the Trash) waits, and it says so.
//  - A failed save offers Try Again, Save a Copy… and Discard Changes.
//  - Quitting with typing nothing could save writes it to a copy, "<title>
//    (unsaved)", beside the note or in Application Support, Droppy, Notes
//    Recovery; the window points to it the next time it shows. A quit is
//    never held up for it.
//  - A change made elsewhere (another editor, a sync) is picked up: with
//    nothing unsaved here the note simply reloads; with unsaved typing here
//    the window asks which version to keep. It never writes over a change
//    it has not seen, and it never re-encodes a note that is not UTF-8 (that
//    one opens read-only).
//  - A note renamed in Finder stays open under its new name; one deleted
//    elsewhere says so and offers to save it again.
//  - ⌘N starts a note that exists on disk from its first character on, so
//    an abandoned new note leaves nothing behind. One started without a
//    title is named after its first line when you leave it.
//  - ⌘P is the note switcher: recent notes first, then a search through
//    titles and everything the notes say.
//

import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

/// Which document the editor shows. A new value makes the editor load the
/// text afresh: another note, or this note after it changed on disk. A
/// rename keeps it, so undo survives a rename.
struct ThunderstormNoteEditorIdentity: Hashable {
    let document: UUID
    let revision: Int
}

/// Serializes this window's reads and writes without making AppKit wait for
/// a notes folder on a slow disk. Only termination drains it synchronously.
nonisolated enum ThunderstormNotesDisk {
    private static let queue = DispatchQueue(label: "app.droppy.thunderstorm.notes-document", qos: .userInitiated)

    static func run<T: Sendable>(_ operation: @escaping @Sendable () -> T) async -> T {
        await withOneShotContinuation { continuation in
            queue.async { continuation.resume(returning: operation()) }
        }
    }

    static func finishForQuit<T: Sendable>(_ operation: @Sendable () -> T) -> T {
        queue.sync(execute: operation)
    }
}

nonisolated struct ThunderstormNotesSavedFile: Sendable {
    let url: URL
    let modified: Date?
    let size: Int?
    let folderModified: Date?

    init(_ url: URL) {
        self.url = url
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        modified = values?.contentModificationDate
        size = values?.fileSize
        folderModified = try? URL(fileURLWithPath: url.deletingLastPathComponent().path)
            .resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}

/// The open note's text: what changes with every keystroke. Only the editor
/// observes it, so typing never redraws the header, the formatting bar, the
/// banner or the window around them.
@MainActor
final class ThunderstormNotesDocument: ObservableObject {
    @Published var text = "" {
        didSet { onTextChange?(oldValue) }
    }

    /// The session's save scheduling, told of every change.
    var onTextChange: ((String) -> Void)?
}

/// The styles at the caret, which light the formatting bar. Kept apart from
/// the text, so the bar redraws when the caret enters or leaves a style and
/// never for a keystroke that keeps them.
@MainActor
final class ThunderstormNotesCaretStyles: ObservableObject {
    @Published private(set) var styles: Set<ThunderstormNotesStyle> = []

    func update(_ new: Set<ThunderstormNotesStyle>) {
        if styles != new { styles = new }
    }
}

@MainActor
final class ThunderstormNotesSession: ObservableObject {
    enum Banner: Equatable {
        /// Changed elsewhere while this window had unsaved typing.
        case changedOnDisk
        /// Deleted or moved out of the folder elsewhere.
        case missing
        /// Not UTF-8 text: shown, never written back.
        case readOnly
        case saveFailed
        /// Just moved to the Trash from here, with Undo.
        case trashed(title: String, trashedURL: URL, originalURL: URL)
        /// Droppy quit with typing it could not save; it was kept here.
        case recovered(URL)

        /// Stays on screen when another note opens under it.
        var outlivesNote: Bool {
            switch self {
            case .trashed, .recovered: return true
            case .changedOnDisk, .missing, .readOnly, .saveFailed: return false
            }
        }
    }

    // MARK: Preference keys

    static let lastNoteKey = "thunderstormNotesLastNote"
    static let recentNotesKey = "thunderstormNotesRecentNotes"
    static let showsFormattingBarKey = "thunderstormNotesShowsFormattingBar"
    static let revealsSyntaxKey = "thunderstormNotesRevealsSyntax"
    /// Where the last quit kept typing it could not save, until the window
    /// has said so.
    static let recoveredCopyKey = "thunderstormNotesRecoveredCopy"

    private static let recentLimit = 40
    private static let switcherLimit = 60

    // MARK: Published state

    /// The text, apart from everything else here so a keystroke publishes
    /// only to the editor.
    let document = ThunderstormNotesDocument()
    /// The styles at the caret, for the formatting bar alone.
    let caretStyles = ThunderstormNotesCaretStyles()

    var text: String {
        get { document.text }
        set { document.text = newValue }
    }

    @Published private(set) var noteURL: URL?
    @Published private(set) var editorIdentity = ThunderstormNoteEditorIdentity(document: UUID(), revision: 0)
    @Published var titleDraft = ""
    @Published private(set) var banner: Banner?
    @Published private(set) var isEditable = true
    @Published private(set) var hasFolder = false
    @Published var showsFormattingBar: Bool {
        didSet { UserDefaults.standard.set(showsFormattingBar, forKey: Self.showsFormattingBarKey) }
    }
    @Published var revealsSyntax: Bool {
        didSet {
            UserDefaults.standard.set(revealsSyntax, forKey: Self.revealsSyntaxKey)
            augmenter.revealsSyntax = revealsSyntax
        }
    }

    @Published private(set) var isSwitcherShown = false
    @Published var switcherQuery = "" {
        didSet {
            guard switcherQuery != oldValue else { return }
            refreshSwitcher()
        }
    }
    @Published private(set) var switcherRows: [ThunderstormNoteMatch] = []
    @Published private(set) var switcherSelection = 0
    /// Bumped by the arrow keys only, so the list scrolls to follow them.
    @Published private(set) var switcherNavigationTick = 0

    let commands = MarkdownEditorCommands()
    let augmenter = ThunderstormNotesEditorAugmenter()

    /// Where the caret goes when the editor (re)loads.
    private(set) var restoreCaret: Int?

    private var isLoading = false
    private var isDirty = false
    /// The file's text as this window last read or wrote it.
    private var lastDiskText: String?
    /// A note started here that is not on disk yet.
    private var pendingCreation = false
    /// Started here without a title: named after its first line on leaving.
    private var startedUntitled = false
    private var saveTask: Task<Void, Never>?
    private var savingTask: Task<Void, Never>?
    private var savingID: UUID?
    private var pendingDiskSave: PendingDiskSave?
    private var navigationID = UUID()
    private var textRevision = 0
    private var fileSource: DispatchSourceFileSystemObject?
    private var watchID = UUID()
    private var watchedDescriptor: Int32 = -1
    private var fileEventTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?
    private var switcherTask: Task<Void, Never>?
    private var caretByPath: [String: Int] = [:]
    private var libraryObserver: AnyCancellable?
    private var terminationObserver: NSObjectProtocol?

    init() {
        let defaults = UserDefaults.standard
        showsFormattingBar = defaults.object(forKey: Self.showsFormattingBarKey) as? Bool ?? true
        revealsSyntax = defaults.object(forKey: Self.revealsSyntaxKey) as? Bool ?? true
        hasFolder = ThunderstormMarkdownNotesProvider.shared.folder != nil
        augmenter.revealsSyntax = revealsSyntax
        document.onTextChange = { [weak self] oldValue in
            self?.textDidChange(from: oldValue)
        }
        augmenter.onStylesChange = { [weak self] styles in
            self?.caretStyles.update(styles)
        }
        libraryObserver = ThunderstormNotesLibrary.shared.$notes
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.libraryDidChange()
            }
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            withMainThreadIsolation {
                self?.preserveTypingForQuit()
            }
        }
    }

    // MARK: The open note

    var hasNote: Bool { noteURL != nil }

    var title: String {
        noteURL.map(Self.title(of:)) ?? ""
    }

    static func title(of url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }

    private var folder: URL? {
        ThunderstormMarkdownNotesProvider.shared.folder?.standardizedFileURL
    }

    private func isInFolder(_ url: URL) -> Bool {
        guard let folder else { return false }
        return url.standardizedFileURL.path.hasPrefix(folder.path + "/")
    }

    /// The note the window opens on: the last one, else the newest, else a
    /// new one.
    func openInitialNoteIfNeeded() {
        refreshFolderState()
        guard hasFolder, noteURL == nil else { return }
        if let path = UserDefaults.standard.string(forKey: Self.lastNoteKey) {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: path), isInFolder(url) {
                open(url)
                return
            }
        }
        let library = ThunderstormNotesLibrary.shared
        if let newest = library.notes.first {
            open(newest.url)
            return
        }
        library.refreshNow { [weak self] in
            guard let self, self.noteURL == nil, self.hasFolder else { return }
            if let newest = ThunderstormNotesLibrary.shared.notes.first {
                self.open(newest.url)
            } else {
                self.startNewNote()
            }
        }
    }

    /// Opens a note in the editor.
    func open(_ rawURL: URL, clearingRecoveryBanner: Bool = false) {
        let url = rawURL.standardizedFileURL
        let request = UUID()
        navigationID = request
        if url == noteURL, banner != .missing {
            if clearingRecoveryBanner, case .recovered = banner { banner = nil }
            return
        }
        Task { @MainActor [weak self] in
            let read = await ThunderstormNotesDisk.run { ThunderstormNotesFiles.readText(at: url) }
            guard let self, self.navigationID == request else { return }
            guard let read else {
                NSSound.beep()
                ThunderstormNotesLibrary.shared.noteDidChange()
                return
            }
            guard await self.finishEditing() else {
                if self.navigationID == request { self.refuseLeavingUnsavedNote() }
                return
            }
            guard self.navigationID == request else { return }
            self.load(read.text, isUTF8: read.isUTF8, from: url, freshDocument: true)
            self.pendingCreation = false
            self.startedUntitled = false
            self.rememberRecent(url)
            self.watch(url)
            if clearingRecoveryBanner, case .recovered = self.banner { self.banner = nil }
        }
    }

    /// Starts a note. With a title it is made on disk at once (the launcher
    /// and Finder see it); without one it is made by the first character
    /// typed into it.
    func startNewNote(title rawTitle: String? = nil) {
        refreshFolderState()
        guard let folder else { return }
        let title = ThunderstormNotesFiles.safeTitle(rawTitle ?? "")
        let name = title.isEmpty ? ThunderstormNotesFiles.untitledTitle : title
        let request = UUID()
        navigationID = request
        Task { @MainActor [weak self] in
            let url = await ThunderstormNotesDisk.run {
                ThunderstormNotesFiles.availableURL(for: name, in: folder)?.standardizedFileURL
            }
            guard let self, self.navigationID == request else { return }
            guard let url else {
                ThunderstormStatus.failure(String(localized: "Could not create the note"))
                return
            }
            guard await self.finishEditing() else {
                if self.navigationID == request { self.refuseLeavingUnsavedNote() }
                return
            }
            guard self.navigationID == request else { return }
            self.stopWatching()
            self.load("", isUTF8: true, from: url, freshDocument: true)
            self.startedUntitled = title.isEmpty
            self.pendingCreation = true
            if !title.isEmpty {
                self.isDirty = true
                await self.saveOnce(allowsEmptyCreation: true)
            }
        }
    }

    private func load(_ contents: String, isUTF8: Bool, from url: URL, freshDocument: Bool) {
        isLoading = true
        textRevision &+= 1
        restoreCaret = caretByPath[url.path]
        text = contents
        noteURL = url
        titleDraft = Self.title(of: url)
        lastDiskText = contents
        isDirty = false
        isEditable = isUTF8
        if banner?.outlivesNote == true {
            // Undo, or where the last quit kept typing, stays on screen
            // over the next note.
        } else {
            banner = isUTF8 ? nil : .readOnly
        }
        editorIdentity = freshDocument
            ? ThunderstormNoteEditorIdentity(document: UUID(), revision: 0)
            : ThunderstormNoteEditorIdentity(document: editorIdentity.document, revision: editorIdentity.revision + 1)
        isLoading = false
        UserDefaults.standard.set(url.path, forKey: Self.lastNoteKey)
    }

    private func textDidChange(from oldValue: String) {
        guard !isLoading, text != oldValue else { return }
        textRevision &+= 1
        isDirty = true
        scheduleSave()
    }

    func caretMoved(to location: Int) {
        guard let path = noteURL?.path else { return }
        caretByPath[path] = location
    }

    /// Saves, and names a note started without a title after its first
    /// line. Runs before another note opens and when the window hides.
    /// False while typing could not be saved: whatever would replace the
    /// note waits (`refuseLeavingUnsavedNote`); hiding never does.
    @discardableResult
    func finishEditing() async -> Bool {
        // Nothing open, nothing to keep.
        guard noteURL != nil else { return true }
        let documentID = editorIdentity.document
        guard await savePendingChanges(), editorIdentity.document == documentID, let url = noteURL else { return false }
        guard startedUntitled, !pendingCreation, !isDirty, !isBlockedByBanner,
              ThunderstormNotesFiles.isUntitled(Self.title(of: url)),
              let firstLine = ThunderstormNotesFiles.title(fromFirstLineOf: text) else { return true }
        _ = await renameNote(url, to: firstLine)
        guard editorIdentity.document == documentID else { return false }
        return await savePendingChanges()
    }

    /// A failed save keeps this document open. An empty draft that never
    /// reached disk can be left without creating a blank file.
    func savePendingChanges() async -> Bool {
        saveTask?.cancel()
        saveTask = nil
        let documentID = editorIdentity.document
        while editorIdentity.document == documentID {
            await waitForSave()
            guard editorIdentity.document == documentID else { return false }
            if !isDirty || (pendingCreation && text.isEmpty) { return true }
            guard noteURL != nil, isEditable, !isBlockedByBanner else { return false }
            await saveOnce()
        }
        return false
    }

    /// A banner that is waiting on the user (or explains why nothing is
    /// written), as opposed to the Trash's Undo or a recovered copy.
    private var isBlockedByBanner: Bool {
        switch banner {
        case .changedOnDisk, .missing, .readOnly, .saveFailed: return true
        case .trashed, .recovered, .none: return false
        }
    }

    /// Something that would replace the open note waited, because its
    /// typing could not be saved: a beep, and the window in front with the
    /// banner that says why and what to do.
    private func refuseLeavingUnsavedNote() {
        NSSound.beep()
        let controller = ThunderstormNotesWindowController.shared
        if controller.window?.isKeyWindow != true {
            controller.show()
        }
    }

    // MARK: Saving

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            self.saveTask = nil
            _ = await self.savePendingChanges()
        }
    }

    /// Requests the same serialized save used when leaving a note.
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        Task { @MainActor [weak self] in _ = await self?.savePendingChanges() }
    }

    private nonisolated struct SaveSnapshot: Sendable {
        let documentID: UUID
        let url: URL
        let text: String
        let previousText: String?
        let createsFile: Bool
        var overwritesFile = false
    }

    private nonisolated enum SaveResult: Sendable {
        case saved(ThunderstormNotesSavedFile)
        case changedOnDisk
        case missing
        case failed
    }

    /// The quit callback can consume a completed disk result even when its
    /// main-actor continuation has not run yet. The worker never waits on UI.
    private nonisolated final class PendingDiskSave: @unchecked Sendable {
        let snapshot: SaveSnapshot
        private let lock = NSLock()
        private var result: SaveResult?

        init(_ snapshot: SaveSnapshot) { self.snapshot = snapshot }

        func finish(_ result: SaveResult) {
            lock.lock()
            self.result = result
            lock.unlock()
        }

        func completedResult() -> SaveResult? {
            lock.lock()
            defer { lock.unlock() }
            return result
        }
    }

    private func waitForSave() async {
        guard let task = savingTask else { return }
        let id = savingID
        await task.value
        if savingID == id {
            savingID = nil
            savingTask = nil
        }
    }

    /// Keeps a path change and its UI adoption inside the same save gate.
    /// Autosave cannot write the old path while a rename or Trash is in flight.
    private func runFileOperation(
        when isCurrent: @MainActor () -> Bool,
        _ operation: @escaping @Sendable () -> URL?,
        applying apply: @escaping @MainActor (URL?) -> Void
    ) async -> URL? {
        while savingTask != nil { await waitForSave() }
        guard isCurrent() else { return nil }
        let id = UUID()
        let diskTask = Task { await ThunderstormNotesDisk.run(operation) }
        let task = Task { @MainActor in apply(await diskTask.value) }
        savingID = id
        savingTask = task
        await task.value
        if savingID == id {
            savingID = nil
            savingTask = nil
        }
        return await diskTask.value
    }

    private func saveOnce(allowsEmptyCreation: Bool = false, overwritesFile: Bool = false) async {
        if savingTask != nil {
            await waitForSave()
            return
        }
        guard isDirty, isEditable, let url = noteURL,
              banner != .changedOnDisk, banner != .missing,
              allowsEmptyCreation || !pendingCreation || !text.isEmpty else { return }
        var snapshot = SaveSnapshot(
            documentID: editorIdentity.document,
            url: url,
            text: text,
            previousText: lastDiskText,
            createsFile: pendingCreation
        )
        snapshot.overwritesFile = overwritesFile
        let operation = PendingDiskSave(snapshot)
        pendingDiskSave = operation
        let id = UUID()
        savingID = id
        let task = Task { @MainActor [weak self] in
            let result = await ThunderstormNotesDisk.run {
                let result = Self.save(operation.snapshot)
                operation.finish(result)
                return result
            }
            guard let self, self.editorIdentity.document == operation.snapshot.documentID,
                  self.noteURL == operation.snapshot.url else { return }
            self.apply(result, saved: operation.snapshot)
        }
        savingTask = task
        await task.value
        if savingID == id {
            savingID = nil
            savingTask = nil
        }
        if pendingDiskSave === operation { pendingDiskSave = nil }
    }

    private func apply(_ result: SaveResult, saved snapshot: SaveSnapshot) {
        switch result {
        case .saved(let saved):
            let target = saved.url
            pendingCreation = false
            lastDiskText = snapshot.text
            // Typing that arrived while the disk worked is still unsaved.
            isDirty = text != snapshot.text
            if target != snapshot.url {
                noteURL = target
                titleDraft = Self.title(of: target)
                UserDefaults.standard.set(target.path, forKey: Self.lastNoteKey)
            }
            if banner == .saveFailed { banner = nil }
            if snapshot.createsFile { rememberRecent(target) }
            watch(target)
            if snapshot.createsFile {
                ThunderstormNotesLibrary.shared.noteDidChange()
            } else {
                ThunderstormNotesLibrary.shared.noteWasSaved(saved)
            }
        case .changedOnDisk:
            banner = .changedOnDisk
        case .missing:
            banner = .missing
            stopWatching()
        case .failed:
            showBanner(.saveFailed)
        }
    }

    /// The conflict check and the replacement share one disk transaction.
    private nonisolated static func save(_ snapshot: SaveSnapshot) -> SaveResult {
        var target = snapshot.url
        if snapshot.createsFile {
            if FileManager.default.fileExists(atPath: target.path) {
                guard let available = ThunderstormNotesFiles.availableURL(
                    for: target.deletingPathExtension().lastPathComponent,
                    in: target.deletingLastPathComponent(),
                    ext: target.pathExtension.isEmpty ? "md" : target.pathExtension
                ) else { return .failed }
                target = available.standardizedFileURL
            }
        } else if !snapshot.overwritesFile {
            guard let disk = ThunderstormNotesFiles.readText(at: target) else { return .missing }
            if disk.text == snapshot.text { return .saved(ThunderstormNotesSavedFile(target)) }
            guard disk.text == snapshot.previousText else { return .changedOnDisk }
        }
        return write(snapshot.text, to: target) ? .saved(ThunderstormNotesSavedFile(target)) : .failed
    }

    /// Preserves Finder metadata when replacing an existing note.
    private nonisolated static func write(_ contents: String, to url: URL) -> Bool {
        let data = Data(contents.utf8)
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path) else {
            return (try? data.write(to: url, options: .atomic)) != nil
        }
        do {
            let scratch = try manager.url(
                for: .itemReplacementDirectory,
                in: .userDomainMask,
                appropriateFor: url,
                create: true
            )
            defer { try? manager.removeItem(at: scratch) }
            let staged = scratch.appendingPathComponent(url.lastPathComponent)
            try data.write(to: staged)
            _ = try manager.replaceItemAt(url, withItemAt: staged)
            return true
        } catch {
            return (try? data.write(to: url, options: .atomic)) != nil
        }
    }

    // MARK: Changes made elsewhere

    private func watch(_ url: URL) {
        stopWatching()
        let id = watchID
        Task { @MainActor [weak self] in
            let descriptor = await ThunderstormNotesDisk.run { Darwin.open(url.path, O_EVTONLY) }
            guard descriptor >= 0 else { return }
            guard let self, self.watchID == id, self.noteURL == url else {
                DispatchQueue.global(qos: .utility).async { Darwin.close(descriptor) }
                return
            }
            self.installWatch(descriptor, for: url)
        }
    }

    private func installWatch(_ descriptor: Int32, for url: URL) {
        // The main queue: the handler only schedules a look at the file.
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .delete, .rename, .revoke],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.fileChanged()
        }
        source.setCancelHandler {
            DispatchQueue.global(qos: .utility).async { Darwin.close(descriptor) }
        }
        source.resume()
        fileSource = source
        watchedDescriptor = descriptor
    }

    private func stopWatching() {
        watchID = UUID()
        fileEventTask?.cancel()
        fileEventTask = nil
        fileSource?.cancel()
        fileSource = nil
        watchedDescriptor = -1
    }

    private func fileChanged() {
        // A path read now still names the file it was watching, even after
        // a rename.
        let movedPath = watchedFilePath()
        fileEventTask?.cancel()
        fileEventTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            await self?.reconcileWithDisk(movedPath: movedPath)
        }
    }

    /// Where the watched file is now: Finder renames keep the descriptor.
    private func watchedFilePath() -> String? {
        guard watchedDescriptor >= 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(watchedDescriptor, F_GETPATH, &buffer) != -1 else { return nil }
        return buffer.withUnsafeBufferPointer { pointer in
            pointer.baseAddress.map { String(cString: $0) }
        }
    }

    private func reconcileWithDisk(movedPath: String?) async {
        await waitForSave()
        guard let url = noteURL, !pendingCreation else { return }
        let documentID = editorIdentity.document
        let baseline = lastDiskText
        let result = await ThunderstormNotesDisk.run { () -> (exists: Bool, moved: URL?, text: String?, utf8: Bool) in
            let manager = FileManager.default
            guard manager.fileExists(atPath: url.path) else {
                let moved = movedPath.flatMap { manager.fileExists(atPath: $0) ? URL(fileURLWithPath: $0).standardizedFileURL : nil }
                return (false, moved, nil, false)
            }
            let disk = ThunderstormNotesFiles.readText(at: url)
            return (true, nil, disk?.text, disk?.isUTF8 ?? false)
        }
        guard editorIdentity.document == documentID, noteURL == url,
              lastDiskText == baseline, savingTask == nil else { return }
        if !result.exists {
            // Renamed or moved within the folder: follow it. Into the
            // Trash, or out of the folder: say so.
            if let moved = result.moved, moved != url {
                if isInFolder(moved), !moved.path.contains("/.Trash/") {
                    adopt(moved, replacing: url)
                    return
                }
            }
            banner = .missing
            stopWatching()
            return
        }
        guard let diskText = result.text else { return }
        // An editor that saves by replacing the file leaves this window
        // watching the old one.
        watch(url)
        if diskText == lastDiskText { return }
        if diskText == text {
            lastDiskText = diskText
            isDirty = false
            return
        }
        if isDirty {
            banner = .changedOnDisk
            return
        }
        load(diskText, isUTF8: result.utf8, from: url, freshDocument: false)
        ThunderstormNotesLibrary.shared.noteDidChange()
    }

    /// The note now lives at `url` (renamed here or elsewhere).
    private func adopt(_ url: URL, replacing old: URL) {
        let url = url.standardizedFileURL
        if let caret = caretByPath.removeValue(forKey: old.path) {
            caretByPath[url.path] = caret
        }
        noteURL = url
        titleDraft = Self.title(of: url)
        UserDefaults.standard.set(url.path, forKey: Self.lastNoteKey)
        replaceRecent(old, with: url)
        watch(url)
        ThunderstormNotesLibrary.shared.noteDidChange()
    }

    // MARK: Banner answers

    /// Throws away the typing here and shows the file as it is now.
    func useVersionOnDisk() {
        guard let url = noteURL else { return }
        let documentID = editorIdentity.document
        let revision = textRevision
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.waitForSave()
            let disk = await ThunderstormNotesDisk.run { ThunderstormNotesFiles.readText(at: url) }
            guard self.editorIdentity.document == documentID, self.noteURL == url,
                  self.textRevision == revision, let disk else { return }
            self.banner = nil
            self.load(disk.text, isUTF8: disk.isUTF8, from: url, freshDocument: false)
            self.watch(url)
        }
    }

    /// Writes the typing here over the change made elsewhere.
    func keepThisVersion() {
        guard let url = noteURL else { return }
        let documentID = editorIdentity.document
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.waitForSave()
            let disk = await ThunderstormNotesDisk.run { ThunderstormNotesFiles.readText(at: url) }
            guard self.editorIdentity.document == documentID, self.noteURL == url else { return }
            self.lastDiskText = disk?.text
            self.banner = nil
            self.isDirty = true
            _ = await self.savePendingChanges()
        }
    }

    /// Writes the note again after it was deleted elsewhere.
    func saveAgain() {
        guard let url = noteURL else { return }
        let documentID = editorIdentity.document
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.waitForSave()
            guard self.editorIdentity.document == documentID, self.noteURL == url else { return }
            self.banner = nil
            self.isDirty = true
            await self.saveOnce(overwritesFile: true)
            guard self.editorIdentity.document == documentID, self.noteURL == url else { return }
            _ = await self.savePendingChanges()
        }
    }

    func retrySave() {
        if banner == .saveFailed { banner = nil }
        isDirty = true
        saveNow()
    }

    func dismissBanner() {
        bannerTask?.cancel()
        bannerTask = nil
        if banner == .readOnly || banner == .saveFailed { return }
        if banner?.outlivesNote == true { banner = nil }
    }

    /// Closes a note that is gone, onto the next one.
    func closeMissingNote() {
        guard let url = noteURL else { return }
        stopWatching()
        isDirty = false
        noteURL = nil
        banner = nil
        forget(url)
        openNext(excluding: url)
    }

    // MARK: A save that failed

    /// Save a Copy…: the typing goes to a file the user picks. A copy
    /// inside the notes folder becomes the open note; one anywhere else
    /// holds the typing, and the note goes back to its file.
    func saveCopy() {
        guard let url = noteURL else { return }
        let documentID = editorIdentity.document
        let ext = url.pathExtension.isEmpty ? "md" : url.pathExtension
        // The notes folder, unless it is what refused the save: then
        // Documents, where a copy can land.
        var directory = folder ?? url.deletingLastPathComponent()
        if !FileManager.default.isWritableFile(atPath: directory.path),
           let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            directory = documents
        }
        // "<title> copy", never a name that would replace the note or
        // another file there.
        let copyTitle = ThunderstormNotesFiles.safeTitle(String(localized: "\(Self.title(of: url)) copy"))
        let suggested = ThunderstormNotesFiles.availableURL(for: copyTitle, in: directory, ext: ext)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggested?.lastPathComponent ?? "\(copyTitle).\(ext)"
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .plainText]
        panel.canCreateDirectories = true
        panel.directoryURL = directory
        // The notes window floats; a save panel at the default level would
        // open behind it.
        panel.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            Task { @MainActor [weak self] in
                guard response == .OK, let destination = panel.url else { return }
                await self?.finishSavingCopy(to: destination, documentID: documentID)
            }
        }
    }

    private func finishSavingCopy(to rawDestination: URL, documentID: UUID) async {
        // Another note opened meanwhile (the copy panel does not hold the
        // window): this typing is not on screen any more.
        guard editorIdentity.document == documentID, let url = noteURL else { return }
        await waitForSave()
        guard editorIdentity.document == documentID, noteURL == url else { return }
        let destination = rawDestination.standardizedFileURL
        let contents = text
        let revision = textRevision
        let error = await ThunderstormNotesDisk.run { () -> String? in
            do {
                try Data(contents.utf8).write(to: destination, options: .atomic)
                return nil
            } catch { return error.localizedDescription }
        }
        guard editorIdentity.document == documentID, noteURL == url else { return }
        if let error {
            // The typing stays, and so does the banner, for another try.
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Couldn’t save a copy")
            alert.informativeText = error
            alert.droppySymbol = "exclamationmark.triangle"
            alert.addButton(withTitle: String(localized: "OK"))
            DroppyNativeAlert.present(alert, for: ThunderstormNotesWindowController.shared.window) { _ in }
            return
        }
        // The saved copy contains the captured revision. Never replace newer
        // typing with that older revision when the save panel stayed open.
        guard textRevision == revision else { return }
        saveTask?.cancel()
        saveTask = nil
        if isInFolder(destination) {
            // The copy is the note now; the one that would not save stays
            // as it was on disk. The caret stays where it was.
            if let caret = caretByPath[url.path] {
                caretByPath[destination.path] = caret
            }
            stopWatching()
            isDirty = false
            pendingCreation = false
            startedUntitled = false
            if banner == .saveFailed { banner = nil }
            load(contents, isUTF8: true, from: destination, freshDocument: false)
            rememberRecent(destination)
            watch(destination)
            ThunderstormNotesLibrary.shared.noteDidChange()
        } else if destination != url {
            revertToDisk()
            // The typing left the window: say where it went.
            ThunderstormStatus.success(String(localized: "Saved a copy as “\(destination.lastPathComponent)”"))
        }
    }

    /// Discard Changes: asks in a glass dialog, then the note goes back to
    /// its last saved version (a note never saved goes away).
    func confirmDiscardChanges(in window: NSWindow?) {
        guard let url = noteURL else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Discard your changes to “\(Self.title(of: url))”?")
        alert.informativeText = pendingCreation
            ? String(localized: "This note was never saved, so it goes away.")
            : String(localized: "The note goes back to its last saved version.")
        alert.droppySymbol = "arrow.uturn.backward"
        alert.addButton(withTitle: String(localized: "Discard Changes")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        let documentID = editorIdentity.document
        DroppyNativeAlert.present(alert, for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn,
                  let self, self.editorIdentity.document == documentID else { return }
            self.revertToDisk()
        }
    }

    /// Drops the typing here: the note as it is on disk, or, for one never
    /// written or gone since, the next note.
    private func revertToDisk() {
        guard let url = noteURL else { return }
        saveTask?.cancel()
        saveTask = nil
        let documentID = editorIdentity.document
        let revision = textRevision
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.waitForSave()
            guard self.editorIdentity.document == documentID, self.noteURL == url,
                  self.textRevision == revision else { return }
            if self.pendingCreation {
                self.isLoading = true
                self.text = ""
                self.isLoading = false
                self.isDirty = false
                self.pendingCreation = false
                self.startedUntitled = false
                if self.banner == .saveFailed { self.banner = nil }
                self.noteURL = nil
                self.openNext(excluding: url)
                return
            }
            let disk = await ThunderstormNotesDisk.run { ThunderstormNotesFiles.readText(at: url) }
            guard self.editorIdentity.document == documentID, self.noteURL == url,
                  self.textRevision == revision else { return }
            guard let disk else { self.closeMissingNote(); return }
            if self.banner == .saveFailed { self.banner = nil }
            self.load(disk.text, isUTF8: disk.isUTF8, from: url, freshDocument: false)
            self.watch(url)
        }
    }

    // MARK: Quitting

    /// Droppy is quitting: typing still unsaved is saved now, and what no
    /// save can take is written to a copy, "<title> (unsaved)", beside the
    /// note, in the notes folder, or in Application Support, Droppy, Notes
    /// Recovery, the first that takes it. Never holds up the quit.
    private func preserveTypingForQuit() {
        saveTask?.cancel()
        saveTask = nil
        // File work is independent of the main actor, so this drain cannot
        // wait for the continuation that is currently blocked by termination.
        ThunderstormNotesDisk.finishForQuit {}
        if let pending = pendingDiskSave, let result = pending.completedResult(),
           pending.snapshot.documentID == editorIdentity.document, pending.snapshot.url == noteURL {
            apply(result, saved: pending.snapshot)
        }
        if isDirty, isEditable, let url = noteURL, !isBlockedByBanner,
           !(pendingCreation && text.isEmpty) {
            let snapshot = SaveSnapshot(documentID: editorIdentity.document, url: url, text: text,
                                        previousText: lastDiskText, createsFile: pendingCreation)
            let result = ThunderstormNotesDisk.finishForQuit { Self.save(snapshot) }
            apply(result, saved: snapshot)
        }
        guard isDirty, isEditable, let url = noteURL, !(pendingCreation && text.isEmpty) else { return }
        guard let copy = writeRecoveryCopy(of: url) else { return }
        UserDefaults.standard.set(copy.path, forKey: Self.recoveredCopyKey)
    }

    private func writeRecoveryCopy(of url: URL) -> URL? {
        let title = Self.title(of: url)
        let name = ThunderstormNotesFiles.safeTitle(String(localized: "\(title) (unsaved)"))
        let data = Data(text.utf8)
        var directories = [url.deletingLastPathComponent().standardizedFileURL]
        if let folder, !directories.contains(folder) { directories.append(folder) }
        directories.append(Self.recoveryFolder)
        let manager = FileManager.default
        for directory in directories {
            if directory == Self.recoveryFolder {
                try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            guard manager.fileExists(atPath: directory.path),
                  let target = ThunderstormNotesFiles.availableURL(for: name, in: directory, ext: url.pathExtension.isEmpty ? "md" : url.pathExtension) else { continue }
            if (try? data.write(to: target, options: .atomic)) != nil {
                return target.standardizedFileURL
            }
        }
        return nil
    }

    /// Application Support, Allie, Vela, Notes Recovery: where typing goes when
    /// the notes folder cannot take it.
    private static var recoveryFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let legacy = base.appendingPathComponent("Droppy/Notes Recovery", isDirectory: true)
        return ThunderstormLibrary.storageFileURL(named: "Notes Recovery", legacyURL: legacy)
            .standardizedFileURL
    }

    /// The window's first show after a quit that kept typing: a banner says
    /// where it went. The record of it is let go only once the banner is up
    /// (or the copy is gone), so a show that lands on a banner waiting for
    /// an answer says it on a later show instead.
    func surfaceRecoveredCopyIfNeeded() {
        let defaults = UserDefaults.standard
        guard let path = defaults.string(forKey: Self.recoveredCopyKey) else { return }
        guard FileManager.default.fileExists(atPath: path) else {
            defaults.removeObject(forKey: Self.recoveredCopyKey)
            return
        }
        // A banner waiting on the user keeps its place.
        guard !isBlockedByBanner else { return }
        showBanner(.recovered(URL(fileURLWithPath: path).standardizedFileURL))
        defaults.removeObject(forKey: Self.recoveredCopyKey)
    }

    /// Whether the recovered copy is a note the window can open.
    func isNoteInFolder(_ url: URL) -> Bool {
        isInFolder(url)
    }

    /// The recovered copy's banner: the copy opens in the window when it is
    /// in the notes folder, else it shows in Finder.
    func openRecoveredCopy(_ url: URL) {
        guard isInFolder(url) else {
            dismissBanner()
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        open(url, clearingRecoveryBanner: true)
    }

    private func showBanner(_ value: Banner) {
        bannerTask?.cancel()
        bannerTask = nil
        banner = value
        guard case .trashed = value else { return }
        bannerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled, let self else { return }
            if case .trashed = self.banner { self.banner = nil }
        }
    }

    // MARK: Renaming and trashing

    /// Both the launcher and title field use the same save/path transaction.
    func renameNote(_ rawURL: URL, to proposed: String) async -> URL? {
        let url = rawURL.standardizedFileURL
        let documentID = editorIdentity.document
        let isOpen = noteURL == url
        if isOpen {
            guard await savePendingChanges(), editorIdentity.document == documentID,
                  noteURL == url else { return nil }
        }
        let createsFile = isOpen && pendingCreation
        return await runFileOperation(when: {
            isOpen
                ? self.editorIdentity.document == documentID && self.noteURL == url && self.pendingCreation == createsFile
                : self.noteURL != url
        }, {
            createsFile
                ? ThunderstormNotesFiles.availableURL(for: proposed, in: url.deletingLastPathComponent())?.standardizedFileURL
                : ThunderstormNotesFiles.rename(url, to: proposed)
        }, applying: { [weak self] renamed in
            guard let self, let renamed else { return }
            guard self.editorIdentity.document == documentID, self.noteURL == url else {
                self.replaceRecent(url, with: renamed)
                return
            }
            self.startedUntitled = false
            if createsFile {
                self.noteURL = renamed
                self.titleDraft = Self.title(of: renamed)
            } else {
                self.adopt(renamed, replacing: url)
            }
        })
    }

    /// Typing during an asynchronous Trash stays in the editor for recovery.
    func trashNote(_ rawURL: URL) async -> URL? {
        let url = rawURL.standardizedFileURL
        let documentID = editorIdentity.document
        let isOpen = noteURL == url
        if isOpen {
            guard await savePendingChanges(), editorIdentity.document == documentID,
                  noteURL == url else { return nil }
        }
        let revision = textRevision
        return await runFileOperation(when: {
            isOpen
                ? self.editorIdentity.document == documentID && self.noteURL == url && !self.isDirty
                : self.noteURL != url
        }, { ThunderstormNotesFiles.moveToTrash(url) }, applying: { [weak self] trashed in
            guard let self else { return }
            guard trashed != nil else {
                if self.editorIdentity.document == documentID, self.noteURL == url { self.watch(url) }
                return
            }
            self.forget(url)
            guard self.noteURL == url else { return }
            self.stopWatching()
            guard self.editorIdentity.document == documentID, self.textRevision == revision else {
                self.banner = .missing
                return
            }
            self.isDirty = false
            self.noteURL = nil
        })
    }

    /// The title field: renames the file (the file name is the title).
    func commitTitle() {
        guard let url = noteURL else { return }
        let current = Self.title(of: url)
        let proposed = ThunderstormNotesFiles.safeTitle(titleDraft)
        guard !proposed.isEmpty, proposed != current else {
            titleDraft = current
            return
        }
        let documentID = editorIdentity.document
        Task { @MainActor [weak self] in
            guard let self, self.editorIdentity.document == documentID else { return }
            guard await self.renameNote(url, to: proposed) != nil else {
                guard self.editorIdentity.document == documentID, let current = self.noteURL else { return }
                NSSound.beep()
                self.titleDraft = Self.title(of: current)
                return
            }
            _ = await self.savePendingChanges()
        }
    }

    /// ⌘Delete: asks in a glass dialog, then moves the note to the Trash.
    func confirmMoveToTrash(in window: NSWindow?) {
        let documentID = editorIdentity.document
        Task { @MainActor [weak self] in
            guard let self, await self.savePendingChanges(),
                  self.editorIdentity.document == documentID else {
                self?.refuseLeavingUnsavedNote()
                return
            }
            self.presentTrashConfirmation(in: window)
        }
    }

    private func presentTrashConfirmation(in window: NSWindow?) {
        guard let url = noteURL else { return }
        if pendingCreation {
            // Never written: there is nothing to trash.
            isLoading = true
            text = ""
            isLoading = false
            isDirty = false
            pendingCreation = false
            startedUntitled = false
            noteURL = nil
            openNext(excluding: url)
            return
        }
        let name = Self.title(of: url)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Move “\(name)” to the Trash?")
        alert.informativeText = String(localized: "You can put it back from the Trash.")
        alert.droppySymbol = "trash"
        alert.addButton(withTitle: String(localized: "Move to Trash")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        DroppyNativeAlert.present(alert, for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.moveToTrash(url)
        }
    }

    private func moveToTrash(_ url: URL) {
        Task { @MainActor [weak self] in await self?.performMoveToTrash(url) }
    }

    private func performMoveToTrash(_ url: URL) async {
        let isOpen = url == noteURL
        let document = editorIdentity.document
        guard let trashed = await trashNote(url) else {
            NSSound.beep()
            return
        }
        let name = Self.title(of: url)
        ThunderstormNotesLibrary.shared.refreshNow { [weak self] in
            guard let self, self.editorIdentity.document == document else { return }
            if isOpen {
                guard self.noteURL == nil else { return }
                self.openNext(excluding: url)
            }
            guard !self.isBlockedByBanner else { return }
            self.showBanner(.trashed(title: name, trashedURL: trashed, originalURL: url))
        }
    }

    /// The banner's Undo: the note comes back from the Trash and opens.
    func undoTrash() {
        guard case .trashed(_, let trashedURL, let originalURL) = banner else { return }
        bannerTask?.cancel()
        banner = nil
        Task { @MainActor [weak self] in
            guard await ThunderstormNotesDisk.run({ ThunderstormNotesFiles.restore(trashedURL, to: originalURL) }) else {
                NSSound.beep()
                return
            }
            ThunderstormNotesLibrary.shared.noteDidChange()
            self?.open(originalURL)
        }
    }

    /// The launcher trashed a note: if it is the open one, move on.
    func noteWasTrashed(_ url: URL) {
        let url = url.standardizedFileURL
        if noteURL == nil { openNext(excluding: url) }
    }

    private func openNext(excluding url: URL) {
        let next = recentFirst(ThunderstormNotesLibrary.shared.notes)
            .first { $0.url != url && FileManager.default.fileExists(atPath: $0.url.path) }
        if let next {
            open(next.url)
        } else {
            isLoading = true
            text = ""
            isLoading = false
            noteURL = nil
            titleDraft = ""
            UserDefaults.standard.removeObject(forKey: Self.lastNoteKey)
        }
    }

    // MARK: The folder

    func refreshFolderState() {
        // Keep a retained draft reachable if its configured folder was removed.
        let has = folder != nil || noteURL != nil
        if hasFolder != has { hasFolder = has }
    }

    /// Another folder was chosen: the open note belongs to the old one.
    func folderDidChange() {
        // The provider awaited finishEditing before changing the preference.
        // Apply both changes in the same actor turn, without another await.
        navigationID = UUID()
        finishChangingFolder()
    }

    private func finishChangingFolder() {
        stopWatching()
        isLoading = true
        text = ""
        isLoading = false
        isDirty = false
        noteURL = nil
        titleDraft = ""
        banner = nil
        pendingCreation = false
        startedUntitled = false
        UserDefaults.standard.removeObject(forKey: Self.lastNoteKey)
        refreshFolderState()
        if ThunderstormNotesWindowController.shared.isVisible {
            openInitialNoteIfNeeded()
        }
    }

    func chooseFolder() {
        guard let url = ThunderstormFoldersPage.chooseFolder() else { return }
        ThunderstormMarkdownNotesProvider.shared.setFolder(url)
    }

    /// ⌘O: the folder in Finder, with the open note selected.
    func revealInFinder() {
        if let noteURL, FileManager.default.fileExists(atPath: noteURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([noteURL])
        } else if let folder {
            NSWorkspace.shared.open(folder)
        }
    }

    func openInDefaultApp() {
        let documentID = editorIdentity.document
        Task { @MainActor [weak self] in
            guard let self, await self.savePendingChanges(), self.editorIdentity.document == documentID,
                  let noteURL = self.noteURL, !self.pendingCreation else { return }
            NSWorkspace.shared.open(noteURL)
        }
    }

    // MARK: Recent notes

    private var recentPaths: [String] {
        UserDefaults.standard.stringArray(forKey: Self.recentNotesKey) ?? []
    }

    private func rememberRecent(_ url: URL) {
        var paths = recentPaths
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        UserDefaults.standard.set(Array(paths.prefix(Self.recentLimit)), forKey: Self.recentNotesKey)
    }

    private func replaceRecent(_ old: URL, with new: URL) {
        var paths = recentPaths
        guard let index = paths.firstIndex(of: old.path) else { return }
        paths[index] = new.standardizedFileURL.path
        UserDefaults.standard.set(paths, forKey: Self.recentNotesKey)
    }

    private func forget(_ url: URL) {
        var paths = recentPaths
        paths.removeAll { $0 == url.path }
        UserDefaults.standard.set(paths, forKey: Self.recentNotesKey)
        caretByPath.removeValue(forKey: url.path)
        if UserDefaults.standard.string(forKey: Self.lastNoteKey) == url.path {
            UserDefaults.standard.removeObject(forKey: Self.lastNoteKey)
        }
    }

    /// Notes opened here most recently first, then the rest by their dates.
    func recentFirst(_ records: [ThunderstormNoteRecord]) -> [ThunderstormNoteRecord] {
        let order = Dictionary(recentPaths.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return records.enumerated().sorted { lhs, rhs in
            let left = order[lhs.element.id]
            let right = order[rhs.element.id]
            switch (left, right) {
            case let (left?, right?): return left < right
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    // MARK: The switcher

    func toggleSwitcher() {
        if isSwitcherShown {
            hideSwitcher()
        } else {
            showSwitcher()
        }
    }

    func showSwitcher() {
        saveNow()
        ThunderstormNotesLibrary.shared.refreshIfStale()
        if !switcherQuery.isEmpty {
            switcherQuery = ""
        } else {
            refreshSwitcher()
        }
        switcherSelection = 0
        isSwitcherShown = true
    }

    func hideSwitcher() {
        switcherTask?.cancel()
        switcherTask = nil
        isSwitcherShown = false
    }

    func moveSwitcherSelection(by delta: Int) {
        guard !switcherRows.isEmpty else { return }
        switcherSelection = min(max(0, switcherSelection + delta), switcherRows.count - 1)
        switcherNavigationTick &+= 1
    }

    func selectSwitcherRow(_ index: Int) {
        guard switcherRows.indices.contains(index) else { return }
        switcherSelection = index
    }

    func openSwitcherSelection() {
        guard switcherRows.indices.contains(switcherSelection) else { return }
        let url = switcherRows[switcherSelection].record.url
        hideSwitcher()
        open(url)
    }

    private func libraryDidChange() {
        if isSwitcherShown { refreshSwitcher() }
        if hasFolder, noteURL == nil, ThunderstormNotesWindowController.shared.isVisible {
            openInitialNoteIfNeeded()
        }
    }

    private func refreshSwitcher() {
        switcherTask?.cancel()
        switcherTask = nil
        let library = ThunderstormNotesLibrary.shared
        let query = switcherQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            setSwitcherRows(recentFirst(library.notes).prefix(Self.switcherLimit).map {
                ThunderstormNoteMatch(record: $0, excerpt: "")
            })
            return
        }
        // Titles at once, then what the notes say.
        let titleRows = library.notes
            .compactMap { record -> (ThunderstormNoteMatch, Double)? in
                let score = ThunderstormLibraryScoring.score(title: record.title, keywords: [], query: query)
                return score > 0 ? (ThunderstormNoteMatch(record: record, excerpt: ""), score) : nil
            }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
        setSwitcherRows(Array(titleRows.prefix(Self.switcherLimit)))
        switcherTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            let found = await library.search(query, limit: 200)
            guard !Task.isCancelled, let self,
                  self.switcherQuery.trimmingCharacters(in: .whitespaces) == query else { return }
            var seen = Set(titleRows.map(\.id))
            let excerpts = Dictionary(found.map { ($0.id, $0.excerpt) }, uniquingKeysWith: { first, _ in first })
            let titled = titleRows.map { row in
                ThunderstormNoteMatch(record: row.record, excerpt: excerpts[row.id] ?? "")
            }
            let byContent = found.filter { seen.insert($0.id).inserted }
            self.setSwitcherRows(Array((titled + byContent).prefix(Self.switcherLimit)))
        }
    }

    private func setSwitcherRows(_ rows: [ThunderstormNoteMatch]) {
        let selectedID = switcherRows.indices.contains(switcherSelection) ? switcherRows[switcherSelection].id : nil
        switcherRows = rows
        if let selectedID, let index = rows.firstIndex(where: { $0.id == selectedID }), switcherSelection != 0 {
            switcherSelection = index
        } else {
            switcherSelection = 0
        }
    }

    // MARK: The editor

    /// The editor joined its window: the notes window's extras attach.
    func editorDidMount(_ textView: NSTextView) {
        augmenter.attach(to: textView)
    }

    var textView: NSTextView? { commands.textView }
}
