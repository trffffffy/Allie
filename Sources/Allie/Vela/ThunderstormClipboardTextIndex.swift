import DroppyKit
//
//  ThunderstormClipboardTextIndex.swift
//  Droppy
//
//  "Find clips by their text" for the launcher's Clipboard screen. Off
//  until the user turns it on (Settings, Thunderstorm, Clipboard). While it
//  is on, the text in every PDF and image file the clipboard holds is read
//  on this Mac, one file at a time at background priority: a PDF's own text
//  first, and Vision's text recognition (Droppy's OCR) for an image or a
//  short scanned PDF. The words are kept only to find the entry by them;
//  pasting an entry always pastes the entry itself.
//
//  Pictures copied as images already carry the words Droppy's clipboard
//  recognized in them (`ClipboardItem.ocrText`); this covers the files.
//  Turning it off forgets everything it read and deletes its file.
//
//  What it read before is loaded off the main thread, and reading waits
//  while the Mac runs on battery or in low power mode, as file search's
//  recognized text does (`ThunderstormFileTextIndex.shouldWaitForPower`).
//  It carries on when Low Power Mode or Droppy's low battery mode turns off,
//  and when the Clipboard screen opens on power again, since plugging in
//  posts nothing it hears.
//

import AppKit
import Combine
import Foundation
import PDFKit
import UniformTypeIdentifiers

@MainActor
final class ThunderstormClipboardTextIndex: ObservableObject {
    static let shared = ThunderstormClipboardTextIndex()

    /// The switch, off until turned on.
    static let enabledKey = "thunderstormClipboardSearchesRecognizedText"

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    /// Bumped as text arrives, so an open search can run again.
    @Published private(set) var revision = 0

    /// Text by entry id; "" for a file with no text in it.
    private(set) var texts: [UUID: String] = [:]

    private var historyObserver: AnyCancellable?
    private var pass: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var saveWork: DispatchWorkItem?
    private var isRunning = false
    /// What was stored before is in memory, so a sweep knows what it read.
    private var isLoaded = false
    /// Which run of the switch the load and the pass belong to: one that
    /// ends after the switch went off (and maybe on again) touches nothing.
    private var sweepGeneration = 0
    /// The history changed while a pass ran (or before the stored text was
    /// in): one more sweep when it ends, so nothing copied meanwhile waits
    /// for the next copy.
    private var needsSweep = false
    /// The last pass stopped to wait for power, with files still unread.
    private var isWaitingForPower = false
    private var powerObservers: [NSObjectProtocol] = []

    /// Files bigger than this are left alone.
    private nonisolated static let largestFile: Int64 = 150 * 1024 * 1024
    /// The most text kept per file.
    private nonisolated static let keptLength = 20_000
    /// PDFs longer than this are read by their own text only, never
    /// recognized page by page.
    private nonisolated static let recognizedPDFPageLimit = 10
    private nonisolated static let readPDFPageLimit = 40

    private static let fileName = "clipboard-recognized-text.json"
    /// Disk operations keep the order requested on the main actor. Forgetting
    /// runs after any save already in progress, and a restart loads after it.
    private nonisolated static let storageQueue = DispatchQueue(
        label: "iordv.Droppy.clipboard-recognized-text-storage", qos: .utility
    )

    private init() {}

    // MARK: - On and off

    /// Starts reading when the switch is on. Safe to call again.
    func startIfEnabled() {
        guard ThunderstormWindowController.isOn, Self.isEnabled, !isRunning else { return }
        isRunning = true
        sweepGeneration &+= 1
        historyObserver = ClipboardManager.shared.$history
            .dropFirst()
            .debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.scheduleSweep()
            }
        observePower()
        // The first sweep runs once the stored text is in.
        needsSweep = true
        load()
    }

    /// Low Power Mode or Droppy's low battery mode turning off lets a pass
    /// that stopped for power carry on.
    private func observePower() {
        guard powerObservers.isEmpty else { return }
        let center = NotificationCenter.default
        for name in [LowBatteryMode.didChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            powerObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                withMainThreadIsolation {
                    self?.resumeIfPowerReturned()
                }
            })
        }
    }

    /// Carries on with files a pass left unread to wait for power, once
    /// the Mac no longer runs on battery or in a low power mode. Cheap when
    /// nothing waits: the Clipboard screen asks each time it opens.
    func resumeIfPowerReturned() {
        guard isRunning, isWaitingForPower, !ThunderstormFileTextIndex.shouldWaitForPower else { return }
        isWaitingForPower = false
        scheduleSweep()
    }

    /// The switch flipped in Settings.
    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if enabled {
            startIfEnabled()
        } else {
            stopAndForget()
        }
        revision &+= 1
    }

    /// Stops background reading while the droplet is off, retaining its saved index.
    func stop() {
        isRunning = false
        isLoaded = false
        needsSweep = false
        isWaitingForPower = false
        sweepGeneration &+= 1
        historyObserver = nil
        for observer in powerObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        powerObservers = []
        loadTask?.cancel()
        loadTask = nil
        pass?.cancel()
        pass = nil
        saveWork?.cancel()
        saveWork = nil
        texts = [:]
    }

    private func stopAndForget() {
        stop()
        let url = Self.fileURL
        Self.storageQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// The text read from an entry's file, while the switch is on.
    func text(for id: UUID) -> String? {
        guard isRunning else { return nil }
        return texts[id]
    }

    /// Everything read so far, for a search snapshot.
    var snapshot: [UUID: String] {
        isRunning ? texts : [:]
    }

    // MARK: - Reading

    private func scheduleSweep() {
        guard isRunning else { return }
        guard isLoaded, pass == nil else {
            needsSweep = true
            return
        }
        needsSweep = false
        let history = ClipboardManager.shared.history
        let liveIDs = Set(history.map(\.id))
        // Entries that left the history leave the index.
        let before = texts.count
        texts = texts.filter { liveIDs.contains($0.key) }
        if texts.count != before { scheduleSave() }

        let pending: [(id: UUID, url: URL)] = history.compactMap { item in
            guard item.type == .file, !item.isConcealed, texts[item.id] == nil,
                  let path = item.content, !path.isEmpty else { return nil }
            let url = URL(fileURLWithPath: path)
            guard Self.isReadable(url) else { return nil }
            return (item.id, url)
        }
        isWaitingForPower = false
        guard !pending.isEmpty else { return }

        let generation = sweepGeneration
        pass = Task(priority: .background) { [weak self] in
            var heldForPower = false
            for entry in pending {
                if Task.isCancelled { break }
                // Laptops on battery wait for power: the pass carries on
                // once the Mac is back on it (`resumeIfPowerReturned`), or
                // with the next change to the history.
                if ThunderstormFileTextIndex.shouldWaitForPower {
                    heldForPower = true
                    break
                }
                let text = await Self.readText(at: entry.url)
                guard !Task.isCancelled, let self else { break }
                guard self.isRunning, generation == self.sweepGeneration else { break }
                self.texts[entry.id] = text ?? ""
                self.revision &+= 1
                self.scheduleSave()
                // Leave the machine to everything else between files.
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            // Only this run's own pass is cleared: a newer one (the switch
            // turned off and on meanwhile) keeps its place.
            guard let self, generation == self.sweepGeneration else { return }
            self.pass = nil
            if heldForPower {
                self.isWaitingForPower = true
            } else if self.needsSweep {
                self.scheduleSweep()
            }
        }
    }

    /// A PDF or an image the Mac can read, small enough to bother with.
    private nonisolated static func isReadable(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension),
              type.conforms(to: .pdf) || type.conforms(to: .image) else { return false }
        return true
    }

    /// The words in the file, or nil when it has none or cannot be read.
    /// Off the main thread: this reads the disk and parses the file.
    @concurrent
    private nonisolated static func readText(at url: URL) async -> String? {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey, .isRegularFileKey])
        guard values?.isRegularFile == true,
              Int64(values?.fileSize ?? 0) <= largestFile,
              let type = values?.contentType else { return nil }

        if type.conforms(to: .pdf) {
            let (embedded, pageCount) = embeddedPDFText(at: url)
            if let embedded, !embedded.isEmpty { return String(embedded.prefix(keptLength)) }
            // A scan: recognized only when it is short.
            guard pageCount > 0, pageCount <= recognizedPDFPageLimit else { return nil }
        } else if !type.conforms(to: .image) {
            return nil
        }
        guard let recognized = try? await OCRService.shared.extractText(from: url) else { return nil }
        let trimmed = recognized.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(keptLength))
    }

    /// The text layer of the first pages, and how many pages there are.
    private nonisolated static func embeddedPDFText(at url: URL) -> (String?, Int) {
        guard let document = PDFDocument(url: url) else { return (nil, 0) }
        var text = ""
        for index in 0..<min(document.pageCount, readPDFPageLimit) {
            guard let page = document.page(at: index), let string = page.string else { continue }
            text += string
            text += "\n"
            if text.count >= keptLength { break }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty ? nil : trimmed, document.pageCount)
    }

    // MARK: - On disk

    private static var fileURL: URL {
        ThunderstormLibrary.storageDirectory.appendingPathComponent(fileName)
    }

    /// Reads what was stored off the main thread (it can be several
    /// megabytes of text), then sweeps for anything new.
    private func load() {
        loadTask?.cancel()
        let url = Self.fileURL
        let generation = sweepGeneration
        loadTask = Task { [weak self] in
            let loaded = await Self.readStored(at: url)
            guard let self, !Task.isCancelled, self.isRunning, generation == self.sweepGeneration else { return }
            self.loadTask = nil
            // Nothing is read before the load lands, but keep anything that
            // was, over what the file held.
            self.texts = loaded.merging(self.texts) { _, current in current }
            self.isLoaded = true
            if !loaded.isEmpty { self.revision &+= 1 }
            self.scheduleSweep()
        }
    }

    private nonisolated static func readStored(at url: URL) async -> [UUID: String] {
        await withOneShotContinuation { (continuation: OneShotContinuation<[UUID: String], Never>) in
            storageQueue.async {
                guard let data = try? Data(contentsOf: url),
                      let stored = try? JSONDecoder().decode([String: String].self, from: data) else {
                    continuation.resume(returning: [:])
                    return
                }
                var loaded: [UUID: String] = [:]
                loaded.reserveCapacity(stored.count)
                for (key, value) in stored {
                    if let id = UUID(uuidString: key) { loaded[id] = value }
                }
                continuation.resume(returning: loaded)
            }
        }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            withMainThreadIsolation { self?.save() }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    private func save() {
        // Never before the stored text is in: that would write over it
        // with less.
        guard isRunning, isLoaded else { return }
        let stored = Dictionary(uniqueKeysWithValues: texts.map { ($0.key.uuidString, $0.value) })
        let url = Self.fileURL
        Self.storageQueue.async {
            guard let data = try? JSONEncoder().encode(stored) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }
}
