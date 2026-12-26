import DroppyKit
//
//  ThunderstormFileTextIndex.swift
//  Droppy
//
//  Text in images and scanned PDFs, recognized on this Mac so file search
//  can find a screenshot or a scan by what it says. Off until the user
//  turns it on (File search page), and then:
//
//  - only images and PDFs in the searched folders, never what is left out;
//  - images up to 20 MB, PDFs up to 20 pages, and only PDFs with no text of
//    their own (the system index already reads those);
//  - the newest 2,000 such files, one at a time, at background priority,
//    with a pause between files, Droppy's own recognizer (`OCRService`).
//    The system index is asked for the last 90 days first, then the last
//    year, then everything, and only widens while it finds fewer than
//    that, so its cap on answers never hides the newest files;
//  - held while the Mac runs on battery or in low power mode, and whenever
//    the user pauses it;
//  - for search only: a result opens and copies the original file.
//
//  Turning it off forgets every recognized word.
//

import AppKit
import Combine
import Foundation
import IOKit.ps
@preconcurrency import PDFKit
import UniformTypeIdentifiers

actor ThunderstormFileTextIndex {
    static let shared = ThunderstormFileTextIndex()

    static let maxFileBytes: Int64 = 20 * 1024 * 1024
    static let maxPDFPages = 20
    static let maxFiles = 2000
    /// Words kept per file: enough to find it, not a copy of it.
    static let maxTextLength = 4000

    private static let candidateLimit = 4000
    private static let pauseBetweenFilesNanoseconds: UInt64 = 800_000_000
    private static let recrawlInterval: TimeInterval = 30 * 60
    private static let idleUnloadNanoseconds: UInt64 = 10 * 60 * 1_000_000_000

    struct Configuration: Sendable {
        let enabled: Bool
        let paused: Bool
        /// The searched folders as stored, expanded. Each crawl asks the
        /// system index for them as file search does
        /// (`ThunderstormFileSearchEngine.spotlightScopes`), worked out
        /// afresh off the main thread, so a folder made in the home folder
        /// since is crawled too.
        let scopes: [String]
        let matcher: ThunderstormFileExclusionMatcher?
    }

    /// How far back the candidate query looks, widened in turn while it
    /// finds fewer files than `maxFiles`: 90 days, a year, then any age.
    private static let candidateWindowsInDays: [Int?] = [90, 365, nil]

    private struct Record: Codable, Sendable {
        let path: String
        /// The file's change date when it was read.
        let modified: Double
        /// Normalized words; empty when there was nothing to read.
        let text: String
    }

    private struct Candidate: Sendable {
        let path: String
        let modified: Double
        let isPDF: Bool
    }

    private var records: [String: Record] = [:]
    private var isLoaded = false
    private var configuration = Configuration(enabled: false, paused: false, scopes: [], matcher: nil)
    private var worker: Task<Void, Never>?
    /// Which crawl is the current one; an older one that ends late must not
    /// clear a newer one's place.
    private var crawlGeneration = 0
    private var lastCrawl: Date?
    private var remainingCount = 0
    private var isWaitingForPower = false
    private var unloadTask: Task<Void, Never>?

    // MARK: - From the main actor

    /// The switches or the searched folders changed: start, hold or forget.
    @MainActor
    static func settingsChanged() {
        let configuration = currentConfiguration()
        Task { await ThunderstormFileTextIndex.shared.apply(configuration, startNow: true) }
    }

    /// The Search Files screen opened: catch up if it has been a while.
    @MainActor
    static func screenOpened() {
        guard ThunderstormFileSearchSettings.shared.recognizesText else { return }
        let configuration = currentConfiguration()
        Task { await ThunderstormFileTextIndex.shared.apply(configuration, startNow: false) }
    }

    /// The Settings page opened: show where it stands.
    @MainActor
    static func refreshStatus() {
        Task { await ThunderstormFileTextIndex.shared.loadAndPublish() }
    }

    @MainActor
    private static func currentConfiguration() -> Configuration {
        let settings = ThunderstormFileSearchSettings.shared
        return Configuration(
            enabled: settings.recognizesText,
            paused: settings.isRecognitionPaused,
            scopes: ThunderstormFileScopes.expandedCurrent(),
            matcher: ThunderstormFileExclusions.matcher()
        )
    }

    // MARK: - Search

    /// Files whose recognized text holds every word (normalized).
    func paths(matchingAll words: [String], limit: Int) -> [String] {
        guard !words.isEmpty, limit > 0 else { return [] }
        loadIfNeeded()
        noteUse()
        var paths: [String] = []
        for record in records.values where !record.text.isEmpty {
            guard words.allSatisfy({ record.text.contains($0) }) else { continue }
            paths.append(record.path)
            if paths.count >= limit { break }
        }
        return paths
    }

    // MARK: - Control

    private func apply(_ new: Configuration, startNow: Bool) async {
        let wasEnabled = configuration.enabled
        configuration = new
        guard new.enabled else {
            stopCrawl()
            if wasEnabled { erase() }
            await publishStatus()
            return
        }
        if new.paused {
            stopCrawl()
            await publishStatus()
            return
        }
        let isStale = lastCrawl.map { Date().timeIntervalSince($0) > Self.recrawlInterval } ?? true
        if startNow || isStale {
            stopCrawl()
            startCrawl()
        }
        await publishStatus()
    }

    /// Stops the crawl under way; it saves nothing more once it sees this.
    private func stopCrawl() {
        worker?.cancel()
        worker = nil
        crawlGeneration += 1
    }

    private func startCrawl() {
        guard worker == nil else { return }
        let configuration = self.configuration
        crawlGeneration += 1
        let generation = crawlGeneration
        worker = Task(priority: .background) { [weak self] in
            await self?.crawl(configuration, generation: generation)
        }
    }

    private func crawl(_ configuration: Configuration, generation: Int) async {
        loadIfNeeded()
        isWaitingForPower = false
        await publishStatus()
        guard let found = await candidates(for: configuration),
              !Task.isCancelled, generation == crawlGeneration else {
            finishCrawl(generation)
            await publishStatus()
            return
        }

        // Files gone, moved out of the searched folders or left out leave.
        let wanted = Set(found.map(\.path))
        for path in records.keys where !wanted.contains(path) {
            records.removeValue(forKey: path)
        }
        let pending = found.filter { candidate in
            guard let record = records[candidate.path] else { return true }
            return record.modified < candidate.modified
        }
        remainingCount = pending.count
        await publishStatus()

        var unsaved = 0
        for candidate in pending {
            if Task.isCancelled || generation != crawlGeneration { break }
            if Self.shouldWaitForPower {
                isWaitingForPower = true
                break
            }
            let text = await recognizedText(of: candidate)
            if Task.isCancelled || generation != crawlGeneration { break }
            records[candidate.path] = Record(path: candidate.path, modified: candidate.modified, text: text)
            remainingCount = max(0, remainingCount - 1)
            unsaved += 1
            if unsaved >= 20, generation == crawlGeneration {
                save()
                unsaved = 0
                await publishStatus()
            }
            try? await Task.sleep(nanoseconds: Self.pauseBetweenFilesNanoseconds)
        }
        if unsaved > 0, generation == crawlGeneration { save() }
        finishCrawl(generation)
        await publishStatus()
    }

    private func finishCrawl(_ generation: Int) {
        guard generation == crawlGeneration else { return }
        worker = nil
        // Held for power: the next open of Search Files carries on.
        lastCrawl = isWaitingForPower ? nil : Date()
    }

    /// The images and PDFs worth reading, newest first.
    ///
    /// The system index stops at `candidateLimit` answers in no particular
    /// order, so a Mac with more images and PDFs than that could leave its
    /// newest out. Asking for recent files first, and widening only while
    /// fewer than `maxFiles` come back, keeps the newest in.
    private func candidates(for configuration: Configuration) async -> [Candidate]? {
        guard !configuration.scopes.isEmpty else { return [] }
        // Read now, on this actor: crawls are far apart, and the Search
        // Files screen's cache may be days old by the time one runs.
        let scopes = ThunderstormFileSearchEngine.spotlightScopes(for: configuration.scopes)
        guard !scopes.isEmpty else { return [] }
        // Every window's answers are kept: a wider one is capped too, and
        // its share of the cap must not push out the newer files a
        // narrower one already found.
        var byPath: [String: Candidate] = [:]
        for window in Self.candidateWindowsInDays {
            if Task.isCancelled { return nil }
            var clauses = [
                ThunderstormFileSpotlight.typeTreeClause(["public.image", "com.adobe.pdf"]),
                "(kMDItemFSSize <= \(Self.maxFileBytes))",
                ThunderstormFileSpotlight.notAnApplication,
            ]
            if let days = window {
                clauses.append("(kMDItemFSContentChangeDate >= $time.today(-\(days)))")
            }
            guard let outcome = await ThunderstormFileSpotlight.items(
                matching: ThunderstormFileSpotlight.all(clauses),
                in: scopes,
                limit: Self.candidateLimit,
                deadline: 60,
                inBackground: true
            ), case .items(let items) = outcome else { return nil }
            for candidate in Self.candidates(from: items, configuration: configuration) {
                byPath[candidate.path] = candidate
            }
            if byPath.count >= Self.maxFiles { break }
        }
        let newestFirst = byPath.values.sorted { $0.modified > $1.modified }
        return Array(newestFirst.prefix(Self.maxFiles))
    }

    /// The index's answers that may be read: no hidden files, nothing left
    /// out, nothing too big, only images and PDFs.
    private static func candidates(
        from items: [ThunderstormFileSpotlight.Item],
        configuration: Configuration
    ) -> [Candidate] {
        var result: [Candidate] = []
        for item in items {
            guard !item.path.contains("/."),
                  configuration.matcher?.isExcluded(path: item.path) != true,
                  let size = item.size, size > 0, size <= Self.maxFileBytes else { continue }
            let type = item.contentTypeID.flatMap { UTType($0) }
            let isPDF = type?.conforms(to: .pdf) == true
            guard isPDF || type?.conforms(to: .image) == true else { continue }
            result.append(Candidate(
                path: item.path,
                modified: (item.modified ?? .distantPast).timeIntervalSinceReferenceDate,
                isPDF: isPDF
            ))
        }
        return result
    }

    private func recognizedText(of candidate: Candidate) async -> String {
        let url = URL(fileURLWithPath: candidate.path)
        if candidate.isPDF, !Self.pdfNeedsRecognition(url) { return "" }
        guard let text = try? await OCRService.shared.extractText(from: url) else { return "" }
        return Self.normalizedText(text)
    }

    /// A short PDF with no text of its own: a scan.
    private static func pdfNeedsRecognition(_ url: URL) -> Bool {
        guard let document = PDFDocument(url: url),
              document.pageCount > 0,
              document.pageCount <= maxPDFPages else { return false }
        let embedded = document.page(at: 0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return embedded.isEmpty
    }

    private static func normalizedText(_ text: String) -> String {
        let folded = ThunderstormStringUtilities.normalized(text)
        let collapsed = folded.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return String(collapsed.prefix(maxTextLength))
    }

    /// Reading text is the heavy kind of background work: it waits while
    /// the Mac runs on battery, in Droppy's low battery mode or in low
    /// power mode. The clipboard's text index (`ThunderstormClipboardTextIndex`)
    /// waits the same way.
    static var shouldWaitForPower: Bool {
        isOnBattery() || LowBatteryMode.isActiveNow || ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// Laptops on battery wait for power.
    private static func isOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return false }
        let providing = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        return providing == kIOPSBatteryPowerValue
    }

    // MARK: - Storage

    private static var fileURL: URL {
        ThunderstormLibrary.storageDirectory.appendingPathComponent("RecognizedText.json")
    }

    private func loadIfNeeded() {
        guard !isLoaded else { return }
        isLoaded = true
        guard let data = try? Data(contentsOf: Self.fileURL),
              let decoded = try? JSONDecoder().decode([Record].self, from: data) else { return }
        records = Dictionary(decoded.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(Array(records.values)) else { return }
        try? data.write(to: Self.fileURL, options: .atomic)
    }

    private func erase() {
        records = [:]
        isLoaded = true
        remainingCount = 0
        isWaitingForPower = false
        lastCrawl = nil
        try? FileManager.default.removeItem(at: Self.fileURL)
    }

    /// The words leave memory after a while unused; the file keeps them.
    private func noteUse() {
        unloadTask?.cancel()
        unloadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.idleUnloadNanoseconds)
            guard !Task.isCancelled else { return }
            await self?.unloadIfIdle()
        }
    }

    private func unloadIfIdle() {
        guard worker == nil else { return }
        records = [:]
        isLoaded = false
    }

    // MARK: - Status

    private func loadAndPublish() async {
        if configuration.enabled || ThunderstormFileTextIndex.fileExists {
            loadIfNeeded()
        }
        await publishStatus()
    }

    private static var fileExists: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    private func publishStatus() async {
        let recognized = records.values.reduce(0) { $0 + ($1.text.isEmpty ? 0 : 1) }
        let remaining = configuration.enabled ? remainingCount : 0
        let working = worker != nil
        let waiting = isWaitingForPower
        await MainActor.run {
            ThunderstormFileTextIndexStatus.shared.update(
                recognized: recognized,
                remaining: remaining,
                isWorking: working,
                isWaitingForPower: waiting
            )
        }
    }
}

/// Where recognition stands, for the File search page.
@MainActor
final class ThunderstormFileTextIndexStatus: ObservableObject {
    static let shared = ThunderstormFileTextIndexStatus()

    /// Files with text recognized in them.
    @Published private(set) var recognizedCount = 0
    /// Files still to read in this pass.
    @Published private(set) var remainingCount = 0
    @Published private(set) var isWorking = false
    /// Held until the Mac is on power again.
    @Published private(set) var isWaitingForPower = false

    private init() {}

    func update(recognized: Int, remaining: Int, isWorking: Bool, isWaitingForPower: Bool) {
        if recognizedCount != recognized { recognizedCount = recognized }
        if remainingCount != remaining { remainingCount = remaining }
        if self.isWorking != isWorking { self.isWorking = isWorking }
        if self.isWaitingForPower != isWaitingForPower { self.isWaitingForPower = isWaitingForPower }
    }
}
