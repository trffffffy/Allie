import DroppyKit
//
//  ThunderstormFileSearch.swift
//  Droppy
//
//  File search: what the Search Files screen asks for and how it is
//  answered. Two sources, merged:
//
//  1. Droppy's own path index (`ThunderstormPathIndex`), in memory, which
//     answers names on the first keystroke;
//  2. the system index (`ThunderstormFileSpotlight`), which reaches every
//     searched folder, cloud storage included, and can read contents and
//     tags; plus, when the user turned it on, text recognized in images and
//     PDFs on this Mac (`ThunderstormFileTextIndex`).
//
//  Every word typed must be in the name, in any order ("march invoice"
//  finds "Invoice March.pdf"); with contents on, a word may be inside the
//  file instead. ".pdf" keeps one extension, "tag:Red" one tag. Nothing is
//  returned from outside the searched folders or from what is left out
//  (`ThunderstormFileExclusions`). With nothing typed the screen lists what
//  the Mac itself says was opened in the last 30 days or changed in the
//  last 3, newest first, files sitting right in the home folder included.
//

import AppKit
import Combine
import CoreServices
import Foundation
import os
import UniformTypeIdentifiers

// MARK: - Type filter

/// The kinds of file ⌘P narrows a search to, in the order the filter menu
/// lists them: what people look for most on a Mac first (documents and the
/// PDFs among them, then pictures and media), the working files after, and
/// folders last. Each kind is a family of uniform types, with extensions
/// only for files the Mac has no type for.
enum ThunderstormFileTypeFilter: String, CaseIterable, Identifiable, Sendable {
    case anyKind
    case documents
    case pdfs
    case images
    case videos
    case audio
    case code
    case archives
    case folders

    var id: String { rawValue }

    var title: String {
        switch self {
        case .anyKind: return String(localized: "Any kind")
        case .documents: return String(localized: "Documents")
        case .pdfs: return String(localized: "PDFs")
        case .images: return String(localized: "Images")
        case .videos: return String(localized: "Video")
        case .audio: return String(localized: "Audio")
        case .code: return String(localized: "Code")
        case .archives: return String(localized: "Archives")
        case .folders: return String(localized: "Folders")
        }
    }

    var symbolName: String {
        switch self {
        case .anyKind: return "doc.on.doc"
        case .documents: return "doc.plaintext"
        case .pdfs: return "doc.richtext"
        case .images: return "photo.on.rectangle"
        case .videos: return "play.rectangle"
        case .audio: return "music.note"
        case .code: return "curlybraces"
        case .archives: return "doc.zipper"
        case .folders: return "folder"
        }
    }

    /// What the screen says when a search of this kind finds nothing.
    var emptyMessage: String {
        switch self {
        case .anyKind: return String(localized: "No matching files")
        case .documents: return String(localized: "No matching documents")
        case .pdfs: return String(localized: "No matching PDFs")
        case .images: return String(localized: "No matching images")
        case .videos: return String(localized: "No matching videos")
        case .audio: return String(localized: "No matching audio")
        case .code: return String(localized: "No matching code")
        case .archives: return String(localized: "No matching archives")
        case .folders: return String(localized: "No matching folders")
        }
    }

    /// The uniform types behind a kind, as the system index is asked for
    /// them, so a filtered search asks for that kind rather than sifting it
    /// out of a short list afterwards. Nil asks for everything.
    var systemIndexPredicate: String? {
        switch self {
        case .anyKind:
            return nil
        case .documents:
            return ThunderstormFileSpotlight.typeTreeClause(Self.documentTypeIdentifiers)
        case .pdfs:
            return ThunderstormFileSpotlight.typeTreeClause([UTType.pdf.identifier])
        case .images:
            return ThunderstormFileSpotlight.typeTreeClause([UTType.image.identifier])
        case .videos:
            return ThunderstormFileSpotlight.typeTreeClause([UTType.movie.identifier])
        case .audio:
            return ThunderstormFileSpotlight.typeTreeClause([UTType.audio.identifier])
        case .code:
            return ThunderstormFileSpotlight.typeTreeClause([
                UTType.sourceCode.identifier, UTType.script.identifier,
                UTType.json.identifier, UTType.yaml.identifier,
            ])
        case .archives:
            return ThunderstormFileSpotlight.typeTreeClause([UTType.archive.identifier, UTType.diskImage.identifier])
        case .folders:
            return "(kMDItemContentType == \"\(UTType.folder.identifier)\")"
        }
    }

    /// Text, word processing, spreadsheets, presentations and books,
    /// including the formats of Pages, Numbers, Keynote and Office that
    /// the Mac knows only by identifier.
    private static let documentTypeIdentifiers: [String] = [
        UTType.text.identifier, UTType.pdf.identifier, UTType.compositeContent.identifier,
        UTType.spreadsheet.identifier, UTType.presentation.identifier, UTType.epub.identifier,
        "org.openxmlformats.openxml", "com.microsoft.word.doc", "com.microsoft.excel.xls",
        "com.microsoft.powerpoint.ppt", "com.apple.iwork.pages.sffpages",
        "com.apple.iwork.numbers.sffnumbers", "com.apple.iwork.keynote.sffkey",
    ]

    /// Whether a file of `type` (or, for a kind the Mac does not know, of
    /// this extension) is of this kind.
    func admits(type: UTType?, pathExtension: String, isFolder: Bool) -> Bool {
        switch self {
        case .anyKind:
            return true
        case .folders:
            return isFolder
        default:
            break
        }
        guard !isFolder else { return false }
        let ext = pathExtension.lowercased()
        switch self {
        case .documents:
            if Self.isCode(type, ext) { return false }
            return Self.isDocumentLike(type, ext) || type?.conforms(to: .text) == true
        case .pdfs:
            return type?.conforms(to: .pdf) == true || ext == "pdf"
        case .images:
            return type?.conforms(to: .image) == true
        case .videos:
            return type?.conforms(to: .movie) == true || type?.conforms(to: .video) == true
        case .audio:
            return type?.conforms(to: .audio) == true
        case .code:
            return Self.isCode(type, ext)
        case .archives:
            if Self.isDocumentLike(type, ext) { return false }
            return type?.conforms(to: .archive) == true
                || type?.conforms(to: .diskImage) == true
                || Self.archiveExtensions.contains(ext)
        case .anyKind, .folders:
            return true
        }
    }

    private static let codeExtensions: Set<String> = [
        "swift", "m", "mm", "h", "hpp", "c", "cc", "cpp", "cs", "go", "rs", "java", "kt", "kts", "scala",
        "js", "jsx", "mjs", "cjs", "ts", "tsx", "vue", "svelte", "py", "rb", "php", "pl", "lua", "r",
        "dart", "sh", "zsh", "bash", "fish", "sql", "json", "yaml", "yml", "toml", "xml", "html", "htm",
        "css", "scss", "less", "gradle", "ini", "plist", "ipynb",
    ]

    private static let documentExtensions: Set<String> = [
        "pdf", "doc", "docx", "pages", "rtf", "rtfd", "txt", "md", "markdown", "odt", "ods", "odp",
        "xls", "xlsx", "numbers", "csv", "ppt", "pptx", "key", "epub",
    ]

    private static let archiveExtensions: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "dmg", "iso", "pkg", "aar",
    ]

    private static func isCode(_ type: UTType?, _ ext: String) -> Bool {
        if codeExtensions.contains(ext) { return true }
        guard let type else { return false }
        return type.conforms(to: .sourceCode) || type.conforms(to: .script)
            || type.conforms(to: .json) || type.conforms(to: .yaml)
    }

    private static func isDocumentLike(_ type: UTType?, _ ext: String) -> Bool {
        if documentExtensions.contains(ext) { return true }
        guard let type else { return false }
        return type.conforms(to: .pdf) || type.conforms(to: .compositeContent)
            || type.conforms(to: .spreadsheet) || type.conforms(to: .presentation)
            || type.conforms(to: .epub) || type.conforms(to: .rtf)
    }
}

// MARK: - Settings

/// File search's own switches, on the File search page.
@MainActor
final class ThunderstormFileSearchSettings: ObservableObject {
    static let shared = ThunderstormFileSearchSettings()

    static let contentsKey = "thunderstormFileSearchContents"
    static let recognizedTextKey = "thunderstormFileSearchRecognizedText"
    static let recognitionPausedKey = "thunderstormFileSearchRecognitionPaused"

    /// Words may match inside a file too, from the system index. Off until
    /// the user turns it on: names alone are what most searches mean.
    @Published var searchesContents: Bool {
        didSet {
            guard searchesContents != oldValue else { return }
            UserDefaults.standard.set(searchesContents, forKey: Self.contentsKey)
        }
    }

    /// Text in images and scanned PDFs, recognized on this Mac in the
    /// background. Off until the user turns it on.
    @Published var recognizesText: Bool {
        didSet {
            guard recognizesText != oldValue else { return }
            UserDefaults.standard.set(recognizesText, forKey: Self.recognizedTextKey)
            ThunderstormFileTextIndex.settingsChanged()
        }
    }

    /// Recognition holds where it is until resumed.
    @Published var isRecognitionPaused: Bool {
        didSet {
            guard isRecognitionPaused != oldValue else { return }
            UserDefaults.standard.set(isRecognitionPaused, forKey: Self.recognitionPausedKey)
            ThunderstormFileTextIndex.settingsChanged()
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        searchesContents = defaults.bool(forKey: Self.contentsKey)
        recognizesText = defaults.bool(forKey: Self.recognizedTextKey)
        isRecognitionPaused = defaults.bool(forKey: Self.recognitionPausedKey)
    }
}

// MARK: - A result

/// One file or folder file search found.
struct ThunderstormFileHit: Identifiable, Hashable, Sendable {
    enum Match: Hashable, Sendable {
        /// Every word is in the name.
        case name
        /// A word is inside the file (the system index read it).
        case contents
        /// A word is in text recognized in the image or PDF.
        case recognizedText
        /// Listed as recent, with nothing typed.
        case recent
    }

    let path: String
    var name: String
    var isFolder: Bool
    var contentTypeID: String?
    var modified: Date?
    var lastUsed: Date?
    var tags: [ThunderstormFileTag] = []
    var match: Match
    var score: Double

    var id: String { path }

    var url: URL { URL(fileURLWithPath: path, isDirectory: isFolder) }

    var contentType: UTType? {
        if let contentTypeID, let type = UTType(contentTypeID) { return type }
        if isFolder { return .folder }
        return UTType(filenameExtension: (path as NSString).pathExtension)
    }

    /// The folder it is in, with "~" for the home folder.
    var location: String {
        ThunderstormStringUtilities.compactPath(URL(fileURLWithPath: path).deletingLastPathComponent())
    }

    /// When it was last opened or changed, whichever is later.
    var latestDate: Date? {
        switch (lastUsed, modified) {
        case let (opened?, changed?): return max(opened, changed)
        case let (opened?, nil): return opened
        case let (nil, changed?): return changed
        case (nil, nil): return nil
        }
    }

    /// The same file as a launcher row: its icon, its usage key, its ⌘K
    /// actions from other features.
    var searchResult: ThunderstormSearchResult {
        ThunderstormSearchResult(
            kind: isFolder ? .folder : .file,
            title: name,
            subtitle: location,
            detail: path,
            url: url,
            score: score,
            isRunning: false
        )
    }
}

// MARK: - The typed text

/// What was typed, read as file search reads it.
struct ThunderstormFileQuery: Hashable, Sendable {
    /// Normalized words; a name must hold every one.
    let words: [String]
    /// The words joined, for the whole-name tiers.
    let phrase: String
    /// ".pdf" typed: only that extension, lowercased, without the dot.
    let extensionFilter: String?
    /// "tag:…" typed: the tag's name as written.
    let tagText: String?

    init(_ raw: String) {
        var words: [String] = []
        var extensionFilter: String?
        var tagText: String?
        for piece in raw.split(whereSeparator: \.isWhitespace) {
            let part = String(piece)
            if part.lowercased().hasPrefix("tag:") {
                let value = String(part.dropFirst(4))
                if !value.isEmpty { tagText = value }
                continue
            }
            if part.count > 1, part.hasPrefix("."),
               part.dropFirst().allSatisfy({ $0.isLetter || $0.isNumber }) {
                extensionFilter = String(part.dropFirst()).lowercased()
                continue
            }
            let normalized = ThunderstormStringUtilities.normalized(part)
            if !normalized.isEmpty { words.append(normalized) }
        }
        self.words = words
        self.phrase = words.joined(separator: " ")
        self.extensionFilter = extensionFilter
        self.tagText = tagText
    }

    /// Something to match names against: a word or an extension.
    var hasNameTerms: Bool { !words.isEmpty || extensionFilter != nil }

    /// The text the path index is asked with.
    var indexQuery: String {
        var parts = words
        if let extensionFilter { parts.append("." + extensionFilter) }
        return parts.joined(separator: " ")
    }
}

// MARK: - The engine

enum ThunderstormFileSearchEngine {
    /// Everything one search needs, read on the main actor before it starts.
    struct Request: Sendable {
        let query: ThunderstormFileQuery
        let typeFilter: ThunderstormFileTypeFilter
        let tagFilter: ThunderstormFileTagFilter?
        let searchesContents: Bool
        let searchesRecognizedText: Bool
        /// Absolute folders; empty searches nothing.
        let scopes: [String]
        /// The same folders as the system index is asked for them: the home
        /// folder as its visible folders, so ~/Library never fills a query's
        /// share of results. Filled in by `run`, off the main thread, since
        /// it lists the home folder.
        var spotlightScopes: [String] = []
        let matcher: ThunderstormFileExclusionMatcher?
        let boosts: ThunderstormPathBoosts
        let limit: Int

        /// Nothing to match: the recent files.
        var listsRecents: Bool { !query.hasNameTerms && tagFilter == nil }
    }

    /// One wave of results.
    struct Stage: Sendable {
        let hits: [ThunderstormFileHit]
        /// The last wave of this search.
        let isFinal: Bool
        /// The system index would not answer and nothing else did.
        let isUnavailable: Bool
    }

    static let resultLimit = 120

    @MainActor
    static func request(
        for text: String,
        typeFilter: ThunderstormFileTypeFilter,
        tagColor: Int?
    ) -> Request {
        let query = ThunderstormFileQuery(text)
        let tagFilter = query.tagText.map { ThunderstormFileTagFilter.typed($0) }
            ?? tagColor.map { ThunderstormFileTagFilter.color($0) }
        let settings = ThunderstormFileSearchSettings.shared
        let scopes = ThunderstormFileScopes.expandedCurrent()
        return Request(
            query: query,
            typeFilter: typeFilter,
            tagFilter: tagFilter,
            searchesContents: settings.searchesContents,
            searchesRecognizedText: settings.recognizesText,
            scopes: scopes,
            matcher: ThunderstormFileExclusions.matcher(),
            boosts: ThunderstormUsageStore.shared.fileBoosts(),
            limit: resultLimit
        )
    }

    /// Runs `request`, handing each wave to `publish`. Every file read and
    /// every index query happens off the main actor.
    static func run(_ request: Request, publish: @escaping @MainActor @Sendable (Stage) -> Void) async {
        guard !request.scopes.isEmpty else {
            await publish(Stage(hits: [], isFinal: true, isUnavailable: false))
            return
        }
        var request = request
        let scopes = request.scopes
        if let cached = cachedSpotlightScopesIfAvailable(for: scopes) {
            request.spotlightScopes = cached
        } else {
            request.spotlightScopes = await withCancellableDetachedOperation(priority: .userInitiated) {
                cachedSpotlightScopes(for: scopes)
            }
            guard !Task.isCancelled else { return }
        }
        if request.listsRecents {
            await runRecents(request, publish: publish)
        } else {
            await runSearch(request, publish: publish)
        }
    }

    /// The last answer of `spotlightScopes(for:)` and what it was for. Read
    /// and written from the main thread and from detached searches alike.
    private static let spotlightScopeCache = OSAllocatedUnfairLock<(scopes: [String], spotlight: [String])?>(initialState: nil)

    /// `spotlightScopes(for:)` from the cache, or nil when it has to be
    /// worked out (never on the main thread: that lists the home folder).
    static func cachedSpotlightScopesIfAvailable(for scopes: [String]) -> [String]? {
        spotlightScopeCache.withLock { state in
            guard let entry = state, entry.scopes == scopes else { return nil }
            return entry.spotlight
        }
    }

    /// `spotlightScopes(for:)`, worked out once until the Search Files
    /// screen appears again or the searched folders change
    /// (`invalidateSpotlightScopes`). A miss reads the disk: call it off the
    /// main thread.
    static func cachedSpotlightScopes(for scopes: [String]) -> [String] {
        if let cached = cachedSpotlightScopesIfAvailable(for: scopes) { return cached }
        let resolved = spotlightScopes(for: scopes)
        spotlightScopeCache.withLock { $0 = (scopes, resolved) }
        return resolved
    }

    /// The home folder is listed again on the next search.
    static func invalidateSpotlightScopes() {
        spotlightScopeCache.withLock { $0 = nil }
    }

    /// The folders the system index is asked for: the home folder becomes
    /// its visible folders (Library left out; a folder chosen inside it is
    /// a scope of its own), every other folder stays as it is. Reads the
    /// disk, so never on the main thread: Search Files goes through
    /// `cachedSpotlightScopes(for:)`, the recognized-text crawl calls it
    /// fresh.
    static func spotlightScopes(for scopes: [String]) -> [String] {
        let fileManager = FileManager.default
        var result: [String] = []
        for scope in scopes {
            guard scope == homePath else {
                result.append(scope)
                continue
            }
            // One directory read, its kinds fetched with it.
            let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
            let children = (try? fileManager.contentsOfDirectory(
                at: URL(fileURLWithPath: scope, isDirectory: true),
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            )) ?? []
            for child in children where child.lastPathComponent != "Library" {
                let values = try? child.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true, values?.isPackage != true {
                    result.append(child.standardizedFileURL.path)
                }
            }
        }
        return result
    }

    // MARK: Recent files

    /// What was opened lately, then what changed lately, asked apart so a
    /// burst of changed files can never crowd out the files that were opened.
    private static func runRecents(_ request: Request, publish: @escaping @MainActor @Sendable (Stage) -> Void) async {
        // The home folder's own files are read while the index answers,
        // not after it.
        async let homeItems = withCancellableDetachedOperation(priority: .userInitiated) {
            homeFolderItems(request: request)
        }
        var shared = [ThunderstormFileSpotlight.notAnApplication]
        if let typeClause = request.typeFilter.systemIndexPredicate { shared.append(typeClause) }
        let opened = await ThunderstormFileSpotlight.items(
            matching: ThunderstormFileSpotlight.all([ThunderstormFileSpotlight.openedRecentlyClause] + shared),
            in: request.spotlightScopes,
            limit: 500
        )
        guard !Task.isCancelled else { return }
        let changed = await ThunderstormFileSpotlight.items(
            matching: ThunderstormFileSpotlight.all([ThunderstormFileSpotlight.changedRecentlyClause] + shared),
            in: request.spotlightScopes,
            limit: 1500
        )
        guard !Task.isCancelled else { return }
        var items: [ThunderstormFileSpotlight.Item] = []
        var failures = 0
        for outcome in [opened, changed] {
            switch outcome {
            case .items(let found)?: items += found
            case .failed?: failures += 1
            case nil: break
            }
        }
        guard failures < 2 else {
            await publish(Stage(hits: [], isFinal: true, isUnavailable: true))
            return
        }
        let home = await homeItems
        guard !Task.isCancelled else { return }
        let collected = items + home
        let hits = await withCancellableDetachedOperation(priority: .userInitiated) {
            recentHits(from: collected, request: request)
        }
        guard !Task.isCancelled else { return }
        await publish(Stage(hits: hits, isFinal: true, isUnavailable: false))
    }

    /// Files sitting right in the home folder, opened in the last 30 days or
    /// changed in the last 3. The system index is asked for the home
    /// folder's folders (so ~/Library never crowds a query), which leaves
    /// these out, and a query scoped to the home folder itself would reach
    /// every folder below it. One directory read, off the main thread.
    private static func homeFolderItems(request: Request) -> [ThunderstormFileSpotlight.Item] {
        guard request.scopes.contains(homePath), !Task.isCancelled else { return [] }
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .contentTypeKey, .fileSizeKey]
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: homePath, isDirectory: true),
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [] }
        let keySet = Set(keys)
        let now = Date()
        let openedSince = now.addingTimeInterval(-30 * 24 * 60 * 60)
        let changedSince = now.addingTimeInterval(-3 * 24 * 60 * 60)
        var items: [ThunderstormFileSpotlight.Item] = []
        for child in children {
            // A search typed meanwhile lets this go at once.
            if Task.isCancelled { return [] }
            guard let values = try? child.resourceValues(forKeys: keySet), values.isRegularFile == true else { continue }
            let modified = values.contentModificationDate
            var lastUsed: Date?
            if let item = MDItemCreate(kCFAllocatorDefault, child.path as CFString) {
                lastUsed = MDItemCopyAttribute(item, "kMDItemLastUsedDate" as CFString) as? Date
            }
            let isRecent = (lastUsed.map { $0 >= openedSince } ?? false)
                || (modified.map { $0 >= changedSince } ?? false)
            guard isRecent else { continue }
            items.append(ThunderstormFileSpotlight.Item(
                path: child.path,
                name: child.lastPathComponent,
                contentTypeID: values.contentType?.identifier,
                lastUsed: lastUsed,
                modified: modified,
                size: values.fileSize.map { Int64($0) }
            ))
        }
        return items
    }

    private static func recentHits(from items: [ThunderstormFileSpotlight.Item], request: Request) -> [ThunderstormFileHit] {
        let now = Date()
        let openedSince = now.addingTimeInterval(-30 * 24 * 60 * 60)
        let changedSince = now.addingTimeInterval(-3 * 24 * 60 * 60)
        var hits: [ThunderstormFileHit] = []
        var seen = Set<String>()
        for item in items {
            guard seen.insert(item.path).inserted, admits(path: item.path, request: request) else { continue }
            let type = item.contentTypeID.flatMap { UTType($0) }
            let isFolder = isFolderType(type)
            let ext = (item.path as NSString).pathExtension
            guard request.typeFilter.admits(type: type, pathExtension: ext, isFolder: isFolder) else { continue }
            let opened = item.lastUsed.flatMap { $0 >= openedSince ? $0 : nil }
            let changed = isFolder ? nil : item.modified.flatMap { $0 >= changedSince ? $0 : nil }
            guard let date = [opened, changed].compactMap({ $0 }).max() else { continue }
            hits.append(ThunderstormFileHit(
                path: item.path,
                name: item.name,
                isFolder: isFolder,
                contentTypeID: item.contentTypeID,
                modified: item.modified,
                lastUsed: item.lastUsed,
                match: .recent,
                score: date.timeIntervalSinceReferenceDate
            ))
        }
        hits.sort { $0.score > $1.score }
        return enriched(Array(hits.prefix(request.limit)))
    }

    // MARK: Search

    private static func runSearch(_ request: Request, publish: @escaping @MainActor @Sendable (Stage) -> Void) async {
        // 1. Droppy's own index, in memory: names on the first keystroke.
        var indexHits: [ThunderstormFileHit] = []
        if request.query.hasNameTerms {
            let items = await ThunderstormPathIndex.shared.search(
                matching: request.query.indexQuery,
                limit: 400,
                boosts: request.boosts
            )
            guard !Task.isCancelled else { return }
            indexHits = await withCancellableDetachedOperation(priority: .userInitiated) {
                finished(indexCandidates(items, request: request), request: request)
            }
            guard !Task.isCancelled else { return }
            if !indexHits.isEmpty {
                await publish(Stage(hits: indexHits, isFinal: false, isUnavailable: false))
            }
        }

        // 2. The system index and recognized text, side by side.
        async let spotlightOutcome = ThunderstormFileSpotlight.items(
            matching: spotlightQuery(for: request),
            in: request.spotlightScopes,
            limit: 400
        )
        async let recognized = recognizedPaths(for: request)
        let outcome = await spotlightOutcome
        let textPaths = await recognized
        guard !Task.isCancelled else { return }

        var foundItems: [ThunderstormFileSpotlight.Item] = []
        var spotlightFailed = false
        switch outcome {
        case .items(let items)?: foundItems = items
        case .failed?: spotlightFailed = true
        case nil: break
        }
        let earlier = indexHits
        let spotlightItems = foundItems
        let merged = await withCancellableDetachedOperation(priority: .userInitiated) {
            var candidates = earlier
            candidates += spotlightCandidates(spotlightItems, request: request)
            candidates += recognizedCandidates(textPaths, request: request)
            return finished(uniqued(candidates), request: request)
        }
        guard !Task.isCancelled else { return }
        await publish(Stage(
            hits: merged,
            isFinal: true,
            isUnavailable: spotlightFailed && merged.isEmpty
        ))
    }

    private static func recognizedPaths(for request: Request) async -> [String] {
        guard request.searchesRecognizedText, !request.query.words.isEmpty else { return [] }
        return await ThunderstormFileTextIndex.shared.paths(matchingAll: request.query.words, limit: 120)
    }

    static func spotlightQuery(for request: Request) -> String {
        var clauses = request.query.words.map {
            ThunderstormFileSpotlight.wordClause($0, contents: request.searchesContents)
        }
        if let ext = request.query.extensionFilter {
            clauses.append(ThunderstormFileSpotlight.extensionClause(ext))
        }
        if let tagFilter = request.tagFilter,
           let tagClause = ThunderstormFileSpotlight.tagClause(tagFilter.spotlightNames) {
            clauses.append(tagClause)
        }
        if let typeClause = request.typeFilter.systemIndexPredicate {
            clauses.append(typeClause)
        }
        clauses.append(ThunderstormFileSpotlight.notAnApplication)
        return ThunderstormFileSpotlight.all(clauses)
    }

    // MARK: Candidates

    private static func indexCandidates(_ items: [ThunderstormIndexedItem], request: Request) -> [ThunderstormFileHit] {
        var hits: [ThunderstormFileHit] = []
        for item in items where item.kind == .file || item.kind == .folder {
            guard admits(path: item.path, request: request) else { continue }
            let isFolder = item.kind == .folder
            let ext = (item.path as NSString).pathExtension.lowercased()
            if let wanted = request.query.extensionFilter, ext != wanted { continue }
            let type: UTType? = isFolder ? .folder : UTType(filenameExtension: ext)
            guard request.typeFilter.admits(type: type, pathExtension: ext, isFolder: isFolder) else { continue }
            let name = (item.path as NSString).lastPathComponent
            guard let score = nameScore(name: name, displayName: item.title, isFolder: isFolder, path: item.path, request: request) else {
                continue
            }
            hits.append(ThunderstormFileHit(
                path: item.path,
                name: name,
                isFolder: isFolder,
                contentTypeID: type?.identifier,
                match: .name,
                score: score
            ))
        }
        return hits
    }

    private static func spotlightCandidates(_ items: [ThunderstormFileSpotlight.Item], request: Request) -> [ThunderstormFileHit] {
        var hits: [ThunderstormFileHit] = []
        for item in items {
            guard admits(path: item.path, request: request) else { continue }
            let type = item.contentTypeID.flatMap { UTType($0) }
            let isFolder = isFolderType(type)
            let ext = (item.path as NSString).pathExtension.lowercased()
            if let wanted = request.query.extensionFilter, ext != wanted { continue }
            guard request.typeFilter.admits(type: type, pathExtension: ext, isFolder: isFolder) else { continue }
            var match = ThunderstormFileHit.Match.name
            let score: Double
            if let named = nameScore(name: item.name, displayName: nil, isFolder: isFolder, path: item.path, request: request) {
                score = named
            } else if request.searchesContents {
                // A word is only inside the file: below every name match.
                match = .contents
                score = 300 + request.boosts[item.path] - Double(min(item.path.utf8.count, 240)) / 4
            } else {
                // The system index matched a name the Mac shows another way
                // (a localized folder name).
                score = 900 + request.boosts[item.path] - Double(min(item.path.utf8.count, 240)) / 4
            }
            hits.append(ThunderstormFileHit(
                path: item.path,
                name: item.name,
                isFolder: isFolder,
                contentTypeID: item.contentTypeID,
                modified: item.modified,
                lastUsed: item.lastUsed,
                match: match,
                score: score
            ))
        }
        return hits
    }

    private static func recognizedCandidates(_ paths: [String], request: Request) -> [ThunderstormFileHit] {
        paths.compactMap { path in
            guard admits(path: path, request: request) else { return nil }
            let ext = (path as NSString).pathExtension.lowercased()
            if let wanted = request.query.extensionFilter, ext != wanted { return nil }
            let type = UTType(filenameExtension: ext)
            guard request.typeFilter.admits(type: type, pathExtension: ext, isFolder: false) else { return nil }
            return ThunderstormFileHit(
                path: path,
                name: (path as NSString).lastPathComponent,
                isFolder: false,
                contentTypeID: type?.identifier,
                match: .recognizedText,
                score: 250 + request.boosts[path] - Double(min(path.utf8.count, 240)) / 4
            )
        }
    }

    /// One row per file: the best-scored, with every date and kind either
    /// source knew.
    private static func uniqued(_ hits: [ThunderstormFileHit]) -> [ThunderstormFileHit] {
        var byPath: [String: ThunderstormFileHit] = [:]
        var order: [String] = []
        for hit in hits {
            guard let existing = byPath[hit.path] else {
                byPath[hit.path] = hit
                order.append(hit.path)
                continue
            }
            var best = hit.score > existing.score ? hit : existing
            let other = hit.score > existing.score ? existing : hit
            best.contentTypeID = best.contentTypeID ?? other.contentTypeID
            best.modified = best.modified ?? other.modified
            best.lastUsed = best.lastUsed ?? other.lastUsed
            byPath[hit.path] = best
        }
        return order.compactMap { byPath[$0] }
    }

    /// Ranks, reads what the list shows (kind, date, tags), applies the tag
    /// filter, favours what was used lately and keeps the best `limit`.
    private static func finished(_ hits: [ThunderstormFileHit], request: Request) -> [ThunderstormFileHit] {
        let ranked = hits.sorted(by: isRankedHigher)
        // Room for the tag filter and for files gone since they were indexed.
        let pool = request.tagFilter == nil ? request.limit + 40 : max(request.limit * 3, 400)
        var result = enriched(Array(ranked.prefix(pool)))
        if let tagFilter = request.tagFilter {
            result = result.filter { tagFilter.admits($0.tags) }
        }
        let now = Date()
        result = result.map { hit in
            guard let date = hit.latestDate else { return hit }
            let age = now.timeIntervalSince(date)
            guard age >= 0, age < 7 * 24 * 60 * 60 else { return hit }
            var lifted = hit
            lifted.score += 200 * (1 - age / (7 * 24 * 60 * 60))
            return lifted
        }
        return Array(result.sorted(by: isRankedHigher).prefix(request.limit))
    }

    private static func isRankedHigher(_ lhs: ThunderstormFileHit, _ rhs: ThunderstormFileHit) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.name.count != rhs.name.count { return lhs.name.count < rhs.name.count }
        return lhs.path < rhs.path
    }

    // MARK: Scoring

    /// The score of a name that holds every word, or nil when one is
    /// missing. The whole phrase as the name beats it as a prefix beats it
    /// at a word's start beats it anywhere.
    private static func nameScore(
        name: String,
        displayName: String?,
        isFolder: Bool,
        path: String,
        request: Request
    ) -> Double? {
        let words = request.query.words
        let normalizedName = ThunderstormStringUtilities.normalized(name)
        let stem = ThunderstormStringUtilities.normalized((name as NSString).deletingPathExtension)
        let display = displayName.map(ThunderstormStringUtilities.normalized)
        func holdsEveryWord(_ value: String) -> Bool { words.allSatisfy { value.contains($0) } }
        guard words.isEmpty || holdsEveryWord(normalizedName) || display.map(holdsEveryWord) == true else {
            return nil
        }
        var score = 1000.0
        let phrase = request.query.phrase
        if !phrase.isEmpty {
            if normalizedName == phrase || stem == phrase || display == phrase {
                score += 3000
            } else if normalizedName.hasPrefix(phrase) || stem.hasPrefix(phrase) {
                score += 2200
            } else if ThunderstormStringUtilities.containsWordPrefix(normalizedName, query: phrase) {
                score += 1600
            } else if normalizedName.contains(phrase) {
                score += 900
            }
        }
        for word in words where ThunderstormStringUtilities.containsWordPrefix(normalizedName, query: word) {
            score += 150
        }
        if isFolder { score += 80 }
        score -= Double(min(path.utf8.count, 240)) / 4
        if isTopLevelHomeEntry(path) { score += 300 }
        score += request.boosts[path]
        return score
    }

    private static let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path

    private static func isTopLevelHomeEntry(_ path: String) -> Bool {
        guard path.hasPrefix(homePath + "/") else { return false }
        return !path.dropFirst(homePath.count + 1).contains("/")
    }

    // MARK: What may be returned

    /// Never: hidden files, the insides of bundles and build trees, and
    /// whatever the searched folders and the left-out list exclude.
    private static let blockedFragments = [
        "/node_modules/", "/.git/", "/DerivedData/", "/Pods/", "/.build/",
        ".app/Contents/", ".framework/", ".bundle/Contents/",
        "/Library/Caches/", "/Library/Containers/", "/Library/Group Containers/",
        "/Library/Application Support/", "/Library/Logs/", "/.Trash/",
    ]

    static func admits(path: String, request: Request) -> Bool {
        if path.contains("/.") { return false }
        if blockedFragments.contains(where: { path.contains($0) }) { return false }
        if let matcher = request.matcher, matcher.isExcluded(path: path) { return false }
        return true
    }

    static func isFolderType(_ type: UTType?) -> Bool {
        guard let type else { return false }
        return type.conforms(to: .folder) && !type.conforms(to: .package)
    }

    /// Reads what a row shows: whether it is (still) there, its kind, its
    /// date and its tags. Files gone since they were indexed leave.
    static func enriched(_ hits: [ThunderstormFileHit]) -> [ThunderstormFileHit] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .contentTypeKey, .contentModificationDateKey, .isHiddenKey]
        return hits.compactMap { hit in
            if Task.isCancelled { return nil }
            let url = URL(fileURLWithPath: hit.path)
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            if values.isHidden == true { return nil }
            var hit = hit
            hit.isFolder = values.isDirectory == true && values.isPackage != true
            if hit.contentTypeID == nil || hit.match == .name {
                hit.contentTypeID = values.contentType?.identifier ?? hit.contentTypeID
            }
            hit.modified = hit.modified ?? values.contentModificationDate
            hit.tags = ThunderstormFileTags.read(atPath: hit.path)
            return hit
        }
    }
}
