import DroppyKit
//
//  ThunderstormLibraryBackupMirror.swift
//  Droppy
//
//  The readable copy: when the user turns it on (Settings, Thunderstorm,
//  Backup) and picks a folder, "Thunderstorm Settings.json" there holds the
//  library and settings in the backup's own format, rewritten a moment
//  after anything in them changes. Off until turned on; turning it off
//  leaves the file where it is. It is written, never read back: to bring
//  it in on another Mac, import it like any backup.
//
//  What it holds: the categories marked `isMirrored`, which leaves out
//  learned ranking, script files, and calculator, emoji and clipboard
//  history, so a launch or a copy never rewrites it. Its contents change
//  only when something worth reading changed, so the file is rewritten only
//  then (the copy carries no date). A defaults write anywhere in Droppy is
//  checked first against the defaults the copy is made of, a few lookups:
//  the settings a backup carries and the library data kept in the defaults
//  (the favourites, `ThunderstormLibraryBackup.mirroredDefaultsKeys`). Only
//  a change to one of them asks for a write. A write waits for a quiet
//  moment, but never longer than `maximumWait` after the first change.
//
//  Library sync between Macs through Droppy Sync is not built: Droppy Sync
//  carries a fixed set of record collections, and a new one needs a new
//  collection in DroppySyncKit plus the server's allowlist and an edge
//  function deploy (an unknown collection is refused and quarantined for
//  good). A readable copy in an iCloud Drive folder goes between Macs
//  without any of that.
//

import AppKit
import Combine
import Foundation

@MainActor
final class ThunderstormBackupMirror: ObservableObject {
    static let shared = ThunderstormBackupMirror()

    /// The folder the copy is kept in: this Mac's choice, never in a backup.
    static let folderKey = "thunderstormBackupMirrorFolder"
    static let fileName = "Thunderstorm Settings.json"
    /// How long after a change the copy is written, so a burst of edits is
    /// one write.
    private static let delay: Duration = .seconds(2)
    /// However busy things stay, a change is written within this long.
    private static let maximumWait: Duration = .seconds(10)

    @Published private(set) var folder: URL?
    /// Why the last write failed (the folder is gone, say); nil after one
    /// that worked.
    @Published private(set) var lastError: String?

    private var observers: [NSObjectProtocol] = []
    private var pendingWrite: Task<Void, Never>?
    private var inFlightWrite: Task<Void, Never>?
    private var writeID: UUID?
    private var destinationID = UUID()
    private var needsWrite = false
    private var lastWritten: Data?
    /// When the first change still waiting to be written came in.
    private var pendingSince: ContinuousClock.Instant?
    /// The defaults the copy is made of, as stored at the last look.
    private var watchedDefaults: NSDictionary?

    private init() {
        if let path = UserDefaults.standard.string(forKey: Self.folderKey), !path.isEmpty {
            folder = URL(fileURLWithPath: path, isDirectory: true)
        }
    }

    var isOn: Bool { folder != nil }

    var fileURL: URL? {
        folder?.appendingPathComponent(Self.fileName)
    }

    /// From the bootstrap: follows changes while the copy is on. Nothing
    /// is observed while it is off.
    func start() {
        guard folder != nil, observers.isEmpty else { return }
        let center = NotificationCenter.default
        // The library's items and the entries' aliases, hidden states and
        // hotkeys live in files that say when they change; the settings and
        // the favourites are in the defaults.
        for name in [ThunderstormLibrary.didChange, ThunderstormEntryStore.didChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                withMainThreadIsolation {
                    ThunderstormBackupMirror.shared.scheduleWrite()
                }
            })
        }
        watchedDefaults = Self.readWatchedDefaults()
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in
            DispatchQueue.main.async {
                withMainThreadIsolation {
                    ThunderstormBackupMirror.shared.defaultsDidChange()
                }
            }
        })
        scheduleWrite()
    }

    /// Any default anywhere in Droppy changed: a write only when one of
    /// those the copy is made of is among them.
    private func defaultsDidChange() {
        guard folder != nil else { return }
        let current = Self.readWatchedDefaults()
        guard watchedDefaults?.isEqual(current) != true else { return }
        watchedDefaults = current
        scheduleWrite()
    }

    /// The stored values of every setting a backup carries, and of the
    /// library data kept in the defaults (the favourites, whose store says
    /// nothing else when they change).
    private static func readWatchedDefaults() -> NSDictionary {
        let defaults = UserDefaults.standard
        let values = NSMutableDictionary()
        let keys = Array(ThunderstormLibraryBackup.settings.keys) + ThunderstormLibraryBackup.mirroredDefaultsKeys
        for key in keys {
            if let value = defaults.object(forKey: key) { values[key] = value }
        }
        return values
    }

    private func stop() {
        pendingWrite?.cancel()
        pendingWrite = nil
        pendingSince = nil
        watchedDefaults = nil
        destinationID = UUID()
        needsWrite = false
        // Keep the task until its worker finishes, so a new destination
        // never starts an overlapping write. A queued write can be skipped.
        inFlightWrite?.cancel()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
    }

    /// Asks for the folder and turns the copy on there.
    func chooseFolder() async {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Keep a readable copy")
        panel.prompt = String(localized: "Choose")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        guard let url = await ThunderstormBackupPanels.choose(panel) else { return }
        setFolder(url)
    }

    /// Nil turns the copy off; the file stays.
    func setFolder(_ url: URL?) {
        stop()
        lastWritten = nil
        lastError = nil
        guard let url else {
            folder = nil
            UserDefaults.standard.removeObject(forKey: Self.folderKey)
            return
        }
        folder = url
        UserDefaults.standard.set(url.path, forKey: Self.folderKey)
        start()
        writeNow()
    }

    func scheduleWrite() {
        guard folder != nil else { return }
        let now = ContinuousClock.now
        let since = pendingSince ?? now
        pendingSince = since
        let deadline = min(now + Self.delay, since + Self.maximumWait)
        pendingWrite?.cancel()
        pendingWrite = Task { @MainActor [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.writeNow()
        }
    }

    /// Writes the copy when its contents changed since the last write.
    func writeNow() {
        guard let fileURL else { return }
        pendingWrite?.cancel()
        pendingWrite = nil
        pendingSince = nil
        guard inFlightWrite == nil else {
            needsWrite = true
            return
        }
        needsWrite = false
        // Registry snapshots stay on the main actor; destination I/O does
        // not. Coalesce changes before taking the next immutable snapshot.
        let ids = Set(ThunderstormLibraryBackup.allCategories.filter { $0.isMirrored }.map { $0.id })
        guard let data = ThunderstormLibraryBackup.makeFile(categories: ids, includesDate: false), data != lastWritten else {
            return
        }
        let owner = UUID()
        let destination = destinationID
        writeID = owner
        inFlightWrite = Task { @MainActor [weak self] in
            let outcome = await ThunderstormBackupMirrorWriter.write(data, to: fileURL)
            guard let self, self.writeID == owner else { return }
            self.inFlightWrite = nil
            self.writeID = nil
            if self.destinationID == destination {
                switch outcome {
                case .written:
                    self.lastWritten = data
                    self.lastError = nil
                case .failed(let message):
                    self.lastError = message
                case .cancelled:
                    break
                }
            }
            if self.needsWrite { self.writeNow() }
        }
    }
}

/// One ordered filesystem lane, including when the destination changes
/// while a cloud or network volume is still completing an atomic write.
nonisolated private enum ThunderstormBackupMirrorWriter {
    enum Outcome: Sendable {
        case written
        case failed(String)
        case cancelled
    }

    private static let queue = DispatchQueue(label: "app.droppy.thunderstorm.backup-mirror", qos: .utility)

    private final class Request: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }

        func begin() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return !cancelled
        }
    }

    static func write(_ data: Data, to destination: URL) async -> Outcome {
        let request = Request()
        return await withTaskCancellationHandler {
            await withOneShotContinuation { continuation in
                queue.async {
                    guard request.begin() else {
                        continuation.resume(returning: .cancelled)
                        return
                    }
                    do {
                        try data.write(to: destination, options: .atomic)
                        continuation.resume(returning: .written)
                    } catch {
                        continuation.resume(returning: .failed(error.localizedDescription))
                    }
                }
            }
        } onCancel: {
            request.cancel()
        }
    }
}
