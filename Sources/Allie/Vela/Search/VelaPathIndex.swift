import DroppyKit
import CoreServices
import Foundation

/// Thunderstorm's in-memory filesystem index: file names answer from RAM.
///
/// - Walks user-facing local folders once (or loads a persisted binary index)
/// - 64-bit letter bitmask prefilter before string work
/// - Incremental FSEvents add/remove (not full rebuilds)
/// - Extension tokens (`.pdf invoice`) and light basename fuzzy matching
/// - Usage boosts consulted before the top-N cut
///
/// Cloud Storage stays on Spotlight — walking File Provider domains can
/// download dataless placeholders.
actor ThunderstormPathIndex {
    /// The one corpus in the process. Root search, the launcher droplets'
    /// file search and the Search Files screen all read it: one walk, one
    /// FSEvents stream (`PathIndexFSEventsBridge` serves a single index),
    /// one resident copy.
    static let shared = ThunderstormPathIndex()

    /// Compact resident row — normalized strings are derived only for
    /// bitmask survivors / near-misses during rank, not stored ×N in RAM.
    fileprivate struct Entry: Sendable, Equatable {
        let path: String
        let title: String
        let kind: ThunderstormResultKind
        let basenameMask: UInt64
        let pathExtension: String
        let pathUTF8Length: UInt16
    }

    struct ParsedQuery: Sendable {
        let normalizedQuery: String
        let tokens: [String]
        let extensionFilter: String?
        let queryMask: UInt64
        let tokenMasks: [UInt64]
    }

    private static let maxEntries = 250_000
    private static let maxDepth = 12
    private static let binaryMagic: UInt32 = 0x5450_4932 // "TPI2"
    // 3: home-root increments are direct children only, Library and
    // CoreSimulator are blocked; a persisted 2 can hold simulator device trees.
    private static let binaryVersion: UInt32 = 3
    private static let indexStaleInterval: TimeInterval = 3 * 24 * 60 * 60
    /// Fuzzy only for near mask-misses in this length band (typos), never corpus-wide.
    private static let fuzzyQueryMinCount = 3
    private static let fuzzyQueryMaxCount = 14
    /// Long on purpose: the persisted index only shortens the next cold warm,
    /// and it is already accepted as up to `indexStaleInterval` old, so paying a
    /// multi-MB rewrite every few seconds of background churn bought nothing.
    private static let persistDebounceNanoseconds: UInt64 = 60_000_000_000
    fileprivate static let fseventsLatencySeconds: CFTimeInterval = 3.0
    fileprivate static let fseventsCoalesceSeconds: TimeInterval = 3.0
    private static let newDirectoryWalkBudget = 500
    private static let compactFreeSlotThreshold = 4_096
    /// Extra rows reserved beyond an FSEvents batch so successive small
    /// batches do not each reallocate the multi-MB corpus buffer.
    private static let upsertReserveSlack = 256
    private static let blockedDirectoryNames: Set<String> = [
        "node_modules", ".git", "DerivedData", "Pods", ".build", "vendor",
        ".cache", ".docker", ".Trash", "Caches", "Application Support",
        "Containers", "Group Containers", "Logs", "Saved Application State",
        ".npm", ".cargo", ".rustup", ".gradle", ".m2", ".venv", ".tox",
        ".mypy_cache", ".pytest_cache", "xcuserdata", "__pycache__",
        // ~/Library is hidden, so the walk never enters it, but an FSEvents
        // path is not filtered by hidden-ness: simulator device trees under
        // Library/Developer/CoreSimulator arrived by that door and put a
        // dozen "Downloads" folders next to the real one.
        "Library", "CoreSimulator"
    ]
    private static let blockedPackageExtensions: Set<String> = [
        "appex", "bundle", "framework", "kext", "mdimporter", "plugin",
        "prefPane", "qlgenerator", "xpc", "photoslibrary", "app"
    ]

    private var entries: ContiguousArray<Entry> = []
    private var pathToIndex: [String: Int] = [:]
    private var freeSlots: [Int] = []
    /// How many whole-corpus descendant sweeps deletions have cost since the
    /// last reset. The deletion path used to run one per removed path, which
    /// made a batch cost `removals × corpus`; the oracle asserts the count
    /// stays at one per deletion run, not one per deleted path (see
    /// `testingApplyRemovalRun`).
    private var descendantSweepCount = 0
    private var isWarmed = false
    private var isBuilding = false
    private var needsRebuild = false
    /// Dropped history requires a walk, including after an interrupted build.
    private var needsFreshRescan = false
    /// Replay changes that would otherwise be overwritten by installEntries.
    private var pendingEventPaths: Set<String> = []
    private var pendingEventID: FSEventStreamEventId?
    private var appliedEventID: FSEventStreamEventId?
    private var buildGeneration = UUID()
    /// The FSEvents stream lives in a `Sendable` box rather than directly in
    /// actor storage so `deinit` — which is nonisolated — can still tear it
    /// down. Reading an actor-isolated `var` of a non-`Sendable` type from
    /// `deinit` is rejected under Swift 6; a `let` box is not.
    private final class EventStreamBox: @unchecked Sendable {
        var stream: FSEventStreamRef?

        func teardown() {
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    private let eventStreamBox = EventStreamBox()
    private var eventStream: FSEventStreamRef? {
        get { eventStreamBox.stream }
        set { eventStreamBox.stream = newValue }
    }
    private var watchedRoots: [String] = []
    private var persistTask: Task<Void, Never>?
    private var isPersistDirty = false
    private static let persistenceQueue = DispatchQueue(label: "app.getdroppy.path-index-persistence", qos: .utility)

    // MARK: Idle dormancy
    //
    // A heap census of the running app (2026-09-01, 14 h uptime) put this
    // corpus at ~130 MB resident — 502k Swift string objects for paths and
    // titles, the entries array and the path map — whether or not Thunderstorm
    // had been opened in hours. It was the largest single allocation in the
    // process, ahead of every image cache. The persisted binary index restores
    // it in well under a second, so holding it while nobody searches buys
    // nothing. Ten minutes after the last search or warm the corpus and its
    // FSEvents stream are released; the next Thunderstorm open warms from disk.
    //
    // Correctness across the gap: the FSEvents ID the persisted index is
    // current up to is stored beside it, and the next stream starts from that
    // ID instead of "now", so every create, rename and delete that happened
    // while dormant replays into the corpus. An ID the kernel no longer holds
    // history for arrives as MustScanSubDirs, which already forces a rebuild.
    // Before this the stream always started at "now", so a warm from disk
    // silently missed everything since the last persist.
    private static let idleUnloadInterval: TimeInterval = 10 * 60
    private var lastUsedAt: Date = .distantPast
    private var idleUnloadTask: Task<Void, Never>?
    /// The FSEvents ID to resume from when the next stream starts. Set when a
    /// persisted index is loaded, consumed by `startWatchingIfNeeded`.
    private var resumeEventID: FSEventStreamEventId?
    private static let resumeEventIDDefaultsKey = "ThunderstormPathIndex.resumeEventID.v1"

    /// Termination and memory-pressure hooks share the box trick above for the
    /// same reason: `deinit` is nonisolated and cannot touch actor storage.
    private final class LifecycleBox: @unchecked Sendable {
        var terminationObserver: NSObjectProtocol?
        var memoryPressureSource: DispatchSourceMemoryPressure?

        func teardown() {
            if let terminationObserver {
                NotificationCenter.default.removeObserver(terminationObserver)
                self.terminationObserver = nil
            }
            memoryPressureSource?.cancel()
            memoryPressureSource = nil
        }
    }

    private let lifecycleBox = LifecycleBox()

    deinit {
        eventStreamBox.teardown()
        lifecycleBox.teardown()
        PathIndexFSEventsBridge.shared.forceClear()
    }

    func warm() async {
        await warm(expectedGeneration: nil)
    }

    private func warm(expectedGeneration: UUID?) async {
        while true {
            if let expectedGeneration, expectedGeneration != buildGeneration {
                return
            }
            if isBuilding {
                // Only invalidate may request another pass.
                return
            }
            guard !isWarmed || needsRebuild || needsFreshRescan else { return }

            let forcesFreshScan = needsFreshRescan
            needsRebuild = false
            needsFreshRescan = false
            isBuilding = true
            let generation = buildGeneration

            let loaded: (entries: [Entry], eventID: FSEventStreamEventId)?
            if forcesFreshScan {
                loaded = nil
            } else {
                loaded = await Task.detached(priority: .utility) {
                    Self.persistenceQueue.sync { Self.loadPersistedIndex() }
                }.value
            }
            guard generation == buildGeneration else { return }

            let built: [Entry]
            if let loaded {
                built = loaded.entries
                appliedEventID = loaded.eventID
                resumeEventID = loaded.eventID
            } else {
                // Watch before walking so edits during the walk can be replayed.
                appliedEventID = FSEventsGetCurrentEventId()
                resumeEventID = appliedEventID
                startWatchingIfNeeded()
                built = await Task.detached(priority: .utility) {
                    Self.buildIndex()
                }.value
            }

            guard generation == buildGeneration else { return }
            isBuilding = false

            installEntries(built)
            replayPendingEventPaths()
            isWarmed = true
            startWatchingIfNeeded()
            installLifecycleHooksIfNeeded()
            noteUse()

            if loaded == nil {
                schedulePersist()
            }

            if needsRebuild || needsFreshRescan {
                isWarmed = false
                continue
            }
            return
        }
    }

    func unload() {
        buildGeneration = UUID()
        needsFreshRescan = needsFreshRescan || isBuilding
        isBuilding = false
        needsRebuild = false
        pendingEventPaths.removeAll(keepingCapacity: false)
        pendingEventID = nil
        appliedEventID = nil
        resumeEventID = nil
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        persistTask?.cancel()
        persistTask = nil
        // The corpus is about to go; a later flush must never write it empty.
        isPersistDirty = false
        stopWatching()
        entries.removeAll(keepingCapacity: false)
        pathToIndex.removeAll(keepingCapacity: false)
        freeSlots.removeAll(keepingCapacity: false)
        isWarmed = false
    }

    func invalidate(expectedGeneration: UUID? = nil) {
        if let expectedGeneration, expectedGeneration != buildGeneration { return }
        guard eventStream != nil || !entries.isEmpty || isBuilding else { return }
        isWarmed = false
        needsRebuild = true
        // Restoring the invalidated disk corpus cannot repair missing history.
        needsFreshRescan = true
        let generation = buildGeneration
        Task { await self.warm(expectedGeneration: generation) }
    }

    /// Incremental FSEvents batch: add/update existing paths, remove missing ones.
    func applyFilesystemChanges(
        _ paths: [String],
        through eventID: FSEventStreamEventId? = nil,
        expectedGeneration: UUID? = nil
    ) {
        if let expectedGeneration, expectedGeneration != buildGeneration { return }
        if isBuilding {
            pendingEventPaths.formUnion(paths)
            if let eventID { pendingEventID = max(pendingEventID ?? 0, eventID) }
            return
        }
        defer {
            if let eventID { appliedEventID = max(appliedEventID ?? 0, eventID) }
        }
        guard !paths.isEmpty else { return }
        var changed = false
        let fileManager = FileManager.default
        // indexRoots() stats every root, so resolving it per path made a
        // 200-path batch issue ~2,600 syscalls. It cannot change inside one
        // batch — resolve it once and reuse it.
        let indexableRoots = Self.indexRoots(fileManager: fileManager).map(\.path)
        // installEntries leaves the corpus at exact capacity, so the first
        // append of a batch would double the whole ~16MB buffer. Reserve just
        // the batch (plus slack) so growth stays incremental instead of 2x.
        reserveCapacityForUpserts(paths.count)
        // Deletions accumulate into a run and are swept together. The
        // descendant sweep is a whole-corpus walk, and clearing a cache
        // directory arrives as hundreds of deletions in one batch — one sweep
        // per path made that `removals × corpus` (see
        // `removeIndexedDescendants`). The run is flushed before the next
        // upsert and again at the end, so a delete still lands before every
        // path that follows it and after every path that preceded it.
        var pendingRemovalRoots: [String] = []
        func flushPendingRemovals() {
            guard !pendingRemovalRoots.isEmpty else { return }
            if applyRemovalRun(pendingRemovalRoots) { changed = true }
            pendingRemovalRoots.removeAll(keepingCapacity: true)
        }

        for rawPath in paths {
            let path = (rawPath as NSString).standardizingPath
            guard Self.isIndexablePath(path, roots: indexableRoots) else { continue }

            var isDirectory: ObjCBool = false
            let exists = fileManager.fileExists(atPath: path, isDirectory: &isDirectory)
            if !exists {
                pendingRemovalRoots.append(path)
                continue
            }
            flushPendingRemovals()

            // An edit to a file already in the index re-derives the identical
            // row (`upsert` then reports no change), so the resource lookup
            // bought nothing. It is a getattrlist plus a LaunchServices
            // localized-name query per path, and a launch that resumes the
            // stream replays every write since the corpus went dormant: a
            // 10s sample of a fresh launch spent 2.9s in it. Only a kind flip
            // (file replaced by a folder of the same name) still needs it.
            if let existing = pathToIndex[path],
               entries[existing].kind == (isDirectory.boolValue ? .folder : .file) {
                continue
            }

            let url = URL(fileURLWithPath: path, isDirectory: isDirectory.boolValue)
            if url.pathExtension.lowercased() == "app" { continue }
            if let values = try? url.resourceValues(forKeys: [
                .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
                .isAliasFileKey, .isHiddenKey, .isReadableKey, .localizedNameKey
            ]) {
                if values.isSymbolicLink == true || values.isAliasFile == true {
                    continue
                }
                // FileEvents already delivers per-file paths — only walk a
                // directory when it is brand new (create/rename), not on every touch.
                let alreadyIndexed = pathToIndex[path] != nil
                if let entry = Self.makeEntry(for: url, values: values), upsert(entry) {
                    changed = true
                }
                if !alreadyIndexed,
                   values.isDirectory == true,
                   values.isPackage != true,
                   !Self.blockedPackageExtensions.contains(url.pathExtension.lowercased()) {
                    var seen = Set<String>()
                    var nested: [Entry] = []
                    Self.enumerate(
                        directory: url,
                        fileManager: fileManager,
                        seen: &seen,
                        results: &nested,
                        entryLimit: min(Self.newDirectoryWalkBudget, Self.maxEntries)
                    )
                    reserveCapacityForUpserts(nested.count)
                    for entry in nested {
                        if upsert(entry) { changed = true }
                    }
                }
            }
        }
        flushPendingRemovals()
        if changed {
            isWarmed = true
            compactIfNeeded()
            schedulePersist()
        }
    }

    func search(
        matching query: String,
        limit: Int,
        boosts: ThunderstormPathBoosts = .empty
    ) async -> [ThunderstormIndexedItem] {
        // Never block a keystroke on a cold walk — return whatever is already
        // resident (or empty). Warmth is owned by warmIndex / invalidate.
        guard limit > 0, !entries.isEmpty else { return [] }
        noteUse()
        guard let parsed = Self.parseQuery(query) else { return [] }

        let snapshot = entries
        return await withCancellableDetachedOperation(priority: .userInitiated) {
            Self.rank(
                entries: snapshot,
                parsed: parsed,
                boosts: boosts,
                limit: limit
            )
        }
    }

    // MARK: - Query parse (extension tokens)

    /// Splits `.pdf invoice` / `invoice .PDF` into an extension filter + name tokens.
    nonisolated static func parseQuery(_ query: String) -> ParsedQuery? {
        let normalized = ThunderstormStringUtilities.normalized(query)
        guard !normalized.isEmpty else { return nil }

        var extensionFilter: String?
        var nameParts: [String] = []
        for raw in normalized.split(whereSeparator: { $0.isWhitespace }) {
            let part = String(raw)
            if part.count > 1, part.hasPrefix(".") {
                let ext = String(part.dropFirst()).lowercased()
                if !ext.isEmpty, ext.allSatisfy({ $0.isLetter || $0.isNumber }) {
                    extensionFilter = ext
                    continue
                }
            }
            nameParts.append(part)
        }

        let nameQuery = nameParts.joined(separator: " ")
        let tokens = nameQuery
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !$0.isEmpty }

        // Extension-only queries (just `.pdf`) still search.
        let effectiveQuery = nameQuery.isEmpty ? (extensionFilter ?? normalized) : nameQuery
        guard !effectiveQuery.isEmpty || extensionFilter != nil else { return nil }

        return ParsedQuery(
            normalizedQuery: effectiveQuery,
            tokens: tokens,
            extensionFilter: extensionFilter,
            queryMask: letterMask(for: effectiveQuery),
            tokenMasks: tokens.map(letterMask(for:))
        )
    }

    // MARK: - Ranking

    nonisolated private static func rank(
        entries: ContiguousArray<Entry>,
        parsed: ParsedQuery,
        boosts: ThunderstormPathBoosts,
        limit: Int
    ) -> [ThunderstormIndexedItem] {
        var ranked: [(entry: Entry, score: Int)] = []
        ranked.reserveCapacity(min(entries.count, limit))
        var examined = 0

        for entry in entries {
            examined += 1
            if examined & 0x3FF == 0, Task.isCancelled {
                break
            }
            // Tombstone from incremental delete — skip without string work.
            if entry.path.isEmpty { continue }

            if let ext = parsed.extensionFilter, entry.pathExtension != ext {
                continue
            }

            // Extension-only query: any file with that extension scores.
            if parsed.tokens.isEmpty, parsed.extensionFilter != nil {
                let score = 500 + kindBonus(entry.kind)
                    - Int(min(entry.pathUTF8Length, 240)) / 4
                    + Int(boosts[entry.path])
                insert((entry, score), into: &ranked, limit: limit)
                continue
            }

            // Bitmask first: every query letter must appear in the basename.
            // That rejects the corpus before any String work. Typos that drop
            // or reorder letters still pass; substituted letters do not (by design).
            let maskPass = parsed.queryMask == 0
                || entry.basenameMask & parsed.queryMask == parsed.queryMask

            if !maskPass {
                guard !parsed.tokens.isEmpty else { continue }
                var tokenOK = false
                for mask in parsed.tokenMasks {
                    if mask == 0 || entry.basenameMask & mask == mask {
                        tokenOK = true
                        break
                    }
                }
                if !tokenOK { continue }
            }

            // Normalize basename only for the small survivor set.
            let norms = normalizedBasename(for: entry)
            var score = matchScore(
                entry: entry,
                normalizedTitle: norms.title,
                normalizedStem: norms.stem,
                parsed: parsed
            )
            // Subsequence fuzzy only on bitmask survivors (never corpus-wide).
            if score <= 0,
               parsed.normalizedQuery.count >= fuzzyQueryMinCount,
               parsed.normalizedQuery.count <= fuzzyQueryMaxCount,
               let fuzzy = fuzzyScore(query: parsed.normalizedQuery, in: norms.title)
                ?? fuzzyScore(query: parsed.normalizedQuery, in: norms.stem) {
                score = fuzzy + kindBonus(entry.kind)
                    - Int(min(entry.pathUTF8Length, 240)) / 4
            }

            guard score > 0 else { continue }

            // Usage boost applied BEFORE the top-N cut so frequent deep files
            // are not discarded by the 180-candidate ceiling.
            score += Int(boosts[entry.path])
            insert((entry, score), into: &ranked, limit: limit)
        }

        return ranked.map { candidate in
            let norms = normalizedBasename(for: candidate.entry)
            return ThunderstormIndexedItem(
                path: candidate.entry.path,
                title: candidate.entry.title,
                kind: candidate.entry.kind,
                normalizedTitle: norms.title,
                normalizedStem: norms.stem,
                normalizedPath: ThunderstormStringUtilities.normalized(candidate.entry.path)
            )
        }
    }

    /// Derive title/stem norms on demand (not stored per entry).
    nonisolated private static func normalizedBasename(for entry: Entry) -> (title: String, stem: String) {
        let title = ThunderstormStringUtilities.normalized(entry.title)
        if entry.pathExtension.isEmpty {
            return (title, title)
        }
        let stem = ThunderstormStringUtilities.normalized(
            URL(fileURLWithPath: entry.path).deletingPathExtension().lastPathComponent
        )
        return (title, stem)
    }

    nonisolated private static func matchScore(
        entry: Entry,
        normalizedTitle: String,
        normalizedStem: String,
        parsed: ParsedQuery
    ) -> Int {
        let normalizedQuery = parsed.normalizedQuery
        let tokens = parsed.tokens
        var score = 0

        if normalizedTitle == normalizedQuery || normalizedStem == normalizedQuery {
            score += 3000
        }
        if normalizedTitle.hasPrefix(normalizedQuery) || normalizedStem.hasPrefix(normalizedQuery) {
            score += 2200
        }
        if ThunderstormStringUtilities.containsWordPrefix(normalizedTitle, query: normalizedQuery)
            || ThunderstormStringUtilities.containsWordPrefix(normalizedStem, query: normalizedQuery) {
            score += 1600
        }
        if normalizedTitle.contains(normalizedQuery) || normalizedStem.contains(normalizedQuery) {
            score += 900
        }

        // Path substring is relatively expensive — only after a basename signal,
        // and never for ultra-short queries.
        var normalizedPath: String?
        if score > 0, normalizedQuery.count >= 3 {
            let path = ThunderstormStringUtilities.normalized(entry.path)
            normalizedPath = path
            if path.contains(normalizedQuery) {
                score += 220
            }
        }

        for token in tokens where token != normalizedQuery {
            if normalizedTitle.contains(token) || normalizedStem.contains(token) {
                score += 120
            } else if token.count >= 3 {
                let path = normalizedPath ?? ThunderstormStringUtilities.normalized(entry.path)
                normalizedPath = path
                if path.contains(token) {
                    score += 30
                }
            }
        }

        guard score > 0 else { return 0 }
        score += kindBonus(entry.kind)
        score -= Int(min(entry.pathUTF8Length, 240)) / 4
        // The user's own top-level folders outrank any nested folder of the
        // same name: "downloads" means ~/Downloads, not a Downloads three
        // levels down some project.
        if isTopLevelHomeEntry(entry.path) {
            score += 300
        }
        return score
    }

    nonisolated private static let homeDirectoryPath: String =
        FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path

    nonisolated private static func isTopLevelHomeEntry(_ path: String) -> Bool {
        let home = homeDirectoryPath
        guard path.hasPrefix(home + "/") else { return false }
        return !path.dropFirst(home.count + 1).contains("/")
    }

    nonisolated private static func kindBonus(_ kind: ThunderstormResultKind) -> Int {
        switch kind {
        case .folder: return 80
        case .file: return 35
        case .app: return 110
        default: return 0
        }
    }

    /// True when every query character appears in order in `target` (typo-tolerant).
    nonisolated static func fuzzyMatches(query: String, in target: String) -> Bool {
        guard !query.isEmpty, query.count <= target.count else {
            return query == target
        }
        var qi = query.startIndex
        var ti = target.startIndex
        while qi < query.endIndex, ti < target.endIndex {
            if query[qi] == target[ti] {
                qi = query.index(after: qi)
            }
            ti = target.index(after: ti)
        }
        return qi == query.endIndex
    }

    /// Scores a fuzzy hit; nil if no subsequence match. Prefers tight matches.
    nonisolated static func fuzzyScore(query: String, in target: String) -> Int? {
        guard fuzzyMatches(query: query, in: target) else { return nil }
        guard query.count >= fuzzyQueryMinCount else { return nil }
        // Penalize length gap so `sf` does not rank Safari over exact hits.
        let gap = target.count - query.count
        return max(200, 700 - gap * 25)
    }

    nonisolated private static func insert(
        _ candidate: (entry: Entry, score: Int),
        into ranked: inout [(entry: Entry, score: Int)],
        limit: Int
    ) {
        if ranked.count >= limit,
           !isHigher(candidate, than: ranked[ranked.count - 1]) {
            return
        }

        var lo = 0
        var hi = ranked.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if isHigher(candidate, than: ranked[mid]) {
                hi = mid
            } else {
                lo = mid + 1
            }
        }

        if lo == ranked.endIndex {
            guard ranked.count < limit else { return }
            ranked.append(candidate)
            return
        }

        ranked.insert(candidate, at: lo)
        if ranked.count > limit {
            ranked.removeLast()
        }
    }

    nonisolated private static func isHigher(
        _ lhs: (entry: Entry, score: Int),
        than rhs: (entry: Entry, score: Int)
    ) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.entry.kind != rhs.entry.kind {
            return kindBonus(lhs.entry.kind) > kindBonus(rhs.entry.kind)
        }
        if lhs.entry.title.count != rhs.entry.title.count {
            return lhs.entry.title.count < rhs.entry.title.count
        }
        return lhs.entry.path < rhs.entry.path
    }

    // MARK: - Letter mask

    nonisolated static func letterMask(for string: String) -> UInt64 {
        var mask: UInt64 = 0
        for byte in string.utf8 {
            let low: UInt8 = (byte >= 0x41 && byte <= 0x5A) ? byte &+ 0x20 : byte
            if low >= 0x61, low <= 0x7A {
                mask |= 1 << UInt64(low &- 0x61)
            } else if low >= 0x30, low <= 0x39 {
                mask |= 1 << UInt64(26 &+ low &- 0x30)
            } else if low == 0x2E {
                mask |= 1 << 36
            } else if low == 0x2D {
                mask |= 1 << 37
            } else if low == 0x5F {
                mask |= 1 << 38
            }
        }
        return mask
    }

    // MARK: - Mutation helpers

    private func replayPendingEventPaths() {
        let paths = Array(pendingEventPaths)
        let eventID = pendingEventID
        pendingEventPaths.removeAll(keepingCapacity: true)
        pendingEventID = nil
        applyFilesystemChanges(paths, through: eventID)
    }

    private func installEntries(_ built: [Entry]) {
        entries = ContiguousArray(built)
        pathToIndex.removeAll(keepingCapacity: true)
        freeSlots.removeAll(keepingCapacity: true)
        pathToIndex.reserveCapacity(built.count)
        for (index, entry) in entries.enumerated() where !entry.path.isEmpty {
            pathToIndex[entry.path] = index
        }
    }

    /// Collapse tombstones when deletes have hollowed out a large fraction of the array.
    private func compactIfNeeded() {
        guard freeSlots.count >= Self.compactFreeSlotThreshold
            || (entries.count >= 1_024 && freeSlots.count * 4 >= entries.count) else {
            return
        }
        installEntries(entries.filter { !$0.path.isEmpty })
    }

    /// Capacity hint before applying a batch of upserts. `installEntries`
    /// leaves `entries` at exact capacity, so the first plain `append` after a
    /// (re)build doubles the whole corpus allocation; growing by the incoming
    /// batch plus a small slack keeps the resident footprint tight. No-op
    /// whenever free slots or existing capacity already cover the batch.
    private func reserveCapacityForUpserts(_ upcoming: Int) {
        let appendable = upcoming - freeSlots.count
        guard appendable > 0 else { return }
        let needed = min(entries.count + appendable, Self.maxEntries)
        guard needed > entries.capacity else { return }
        entries.reserveCapacity(min(needed + Self.upsertReserveSlack, Self.maxEntries))
    }

    /// Returns true only when the corpus actually moved. A plain `modified`
    /// FSEvent on an already-indexed file re-derives an identical row, and
    /// treating that as a change is what made background churn rewrite the
    /// whole on-disk index every few seconds.
    @discardableResult
    private func upsert(_ entry: Entry) -> Bool {
        if let existing = pathToIndex[entry.path] {
            guard entries[existing] != entry else { return false }
            entries[existing] = entry
            return true
        }
        if entries.count >= Self.maxEntries, freeSlots.isEmpty {
            return false
        }
        if let slot = freeSlots.popLast() {
            entries[slot] = entry
            pathToIndex[entry.path] = slot
        } else {
            pathToIndex[entry.path] = entries.count
            entries.append(entry)
        }
        return true
    }

    @discardableResult
    private func removePath(_ path: String) -> Bool {
        guard let index = pathToIndex.removeValue(forKey: path) else { return false }
        entries[index] = Entry(
            path: "",
            title: "",
            kind: .file,
            basenameMask: 0,
            pathExtension: "",
            pathUTF8Length: 0
        )
        freeSlots.append(index)
        return true
    }

    /// Removes a run of deleted paths and every indexed descendant they own
    /// (directory deletes): every named row goes, then a single corpus
    /// sweep drops whatever descendants the run owned. Deletions inside a run
    /// cannot affect each other, so this is exactly the per-path behaviour at
    /// one sweep for the whole run instead of one sweep each.
    @discardableResult
    private func applyRemovalRun(_ paths: [String]) -> Bool {
        var removed = false
        for path in paths where removePath(path) {
            removed = true
        }
        if removeIndexedDescendants(underAnyOf: paths) { removed = true }
        if removed {
            compactIfNeeded()
        }
        return removed
    }

    /// One pass over the corpus, dropping every indexed path under any of
    /// `roots`.
    ///
    /// This is the deletion path's whole cost, and it used to run once per
    /// removed path as `pathToIndex.keys.filter { $0.hasPrefix(prefix) }` — so
    /// an FSEvents batch cost `removals × corpus`, and it materialised a fresh
    /// `[String]` of every matching key (with a retain/release per key) each
    /// time. A 20 s `sample` of the live app caught that loop holding one core
    /// at 100%: 1,662 of 1,862 samples inside it. Callers now hand it a whole
    /// run of removals at once, and it walks `entries` — contiguous structs,
    /// UTF-8 prefix compare, no intermediate array.
    ///
    /// Free slots hold a cleared `Entry` with an empty path, and an empty path
    /// never matches a non-empty prefix, so tombstones fall out for free.
    @discardableResult
    private func removeIndexedDescendants(underAnyOf roots: [String]) -> Bool {
        guard !roots.isEmpty else { return false }
        descendantSweepCount &+= 1

        // Dedupe, and drop any root already contained by another: a nested
        // root can only re-test paths the wider one already claims.
        var prefixes: [[UInt8]] = []
        for root in Set(roots).sorted() {
            let prefix = Array((root.hasSuffix("/") ? root : root + "/").utf8)
            if prefixes.contains(where: { prefix.starts(with: $0) }) { continue }
            prefixes.append(prefix)
        }

        var removed = false
        for index in entries.indices {
            let candidate = entries[index].path
            guard !candidate.isEmpty else { continue }
            var matches = false
            for prefix in prefixes where candidate.utf8.starts(with: prefix) {
                matches = true
                break
            }
            guard matches else { continue }
            if removePath(candidate) { removed = true }
        }
        return removed
    }

    // MARK: - Persistence (binary .tpi)

    nonisolated private static func persistedIndexURL() -> URL {
        ThunderstormLibrary.storageDirectory.appendingPathComponent("PathIndex.tpi")
    }

    nonisolated private static func loadPersistedIndex() -> (entries: [Entry], eventID: FSEventStreamEventId)? {
        let url = persistedIndexURL()
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attrs[.modificationDate] as? Date,
              Date().timeIntervalSince(modified) < indexStaleInterval else {
            return nil
        }
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else {
            return nil
        }
        guard let entries = decodeBinaryIndex(data),
              let eventID = loadResumeEventID(),
              eventID != FSEventStreamEventId(kFSEventStreamEventIdSinceNow) else { return nil }
        return (entries, eventID)
    }

    /// Coalescing persist. The old cancel-and-restart debounce copied the whole
    /// corpus for every FSEvents batch and, because home-directory churn never
    /// really stops, rewrote the multi-MB index file every few seconds forever.
    /// A dirty flag plus a single in-flight flush caps that at one snapshot and
    /// one write per debounce window, however many batches land inside it.
    private func schedulePersist() {
        isPersistDirty = true
        guard persistTask == nil else { return }
        persistTask = Task.detached(priority: .utility) { [weak self] in
            try? await Task.sleep(nanoseconds: Self.persistDebounceNanoseconds)
            guard !Task.isCancelled else { return }
            await self?.flushPersistIfNeeded()
        }
    }

    private func flushPersistIfNeeded() {
        persistTask = nil
        guard isPersistDirty else { return }
        if isBuilding || needsFreshRescan {
            // The outgoing corpus cannot represent an unfinished rescan.
            schedulePersist()
            return
        }
        isPersistDirty = false
        let snapshot = entries.filter { !$0.path.isEmpty }
        let eventID = appliedEventID
        Self.persistenceQueue.async {
            Self.savePersistedIndex(snapshot, currentUpTo: eventID)
        }
    }

    /// Writes the pending corpus inline. Termination cannot wait on a detached
    /// task, so a normal quit still lands the increments the debounce is holding.
    func flushPersistNow() {
        persistTask?.cancel()
        persistTask = nil
        guard isPersistDirty, !isBuilding, !needsFreshRescan else { return }
        isPersistDirty = false
        let snapshot = entries.filter { !$0.path.isEmpty }
        let eventID = appliedEventID
        Self.persistenceQueue.sync {
            Self.savePersistedIndex(snapshot, currentUpTo: eventID)
        }
    }

    /// The index and the ID it is current up to are written as a pair, so a
    /// later warm resumes FSEvents from exactly the point this snapshot covers.
    nonisolated private static func savePersistedIndex(
        _ entries: [Entry],
        currentUpTo eventID: FSEventStreamEventId?
    ) {
        guard let data = encodeBinaryIndex(entries) else { return }
        // A crash between these writes must force a walk, not pair old rows
        // with a checkpoint newer than those rows.
        saveResumeEventID(nil)
        guard (try? data.write(to: persistedIndexURL(), options: .atomic)) != nil else { return }
        saveResumeEventID(eventID)
    }

    nonisolated private static func saveResumeEventID(_ eventID: FSEventStreamEventId?) {
        if let eventID {
            UserDefaults.standard.set(String(eventID), forKey: resumeEventIDDefaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: resumeEventIDDefaultsKey)
        }
    }

    nonisolated private static func loadResumeEventID() -> FSEventStreamEventId? {
        guard let raw = UserDefaults.standard.string(forKey: resumeEventIDDefaultsKey) else { return nil }
        return FSEventStreamEventId(raw)
    }

    /// Keeps a persisted index that did not change from ageing past
    /// `indexStaleInterval` while the corpus sleeps. Staleness no longer
    /// guards correctness — the resumed FSEvents stream does — and a full
    /// walk on every reopen after a quiet few days would be the wrong price
    /// for dormancy.
    nonisolated private static func touchPersistedIndex() {
        let url = persistedIndexURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    // MARK: - Idle dormancy

    /// Stamps a use and re-arms the dormancy timer. Reached by every search
    /// and every completed warm.
    private func noteUse() {
        lastUsedAt = Date()
        idleUnloadTask?.cancel()
        idleUnloadTask = Task.detached(priority: .background) { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.idleUnloadInterval * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.unloadIfIdle()
        }
    }

    /// Releases the corpus once it has gone unused for `idleUnloadInterval`.
    /// The pending persist lands first so the on-disk index and its resume ID
    /// describe the same state the next warm restores.
    private func unloadIfIdle() {
        idleUnloadTask = nil
        guard isWarmed, !isBuilding,
              Date().timeIntervalSince(lastUsedAt) >= Self.idleUnloadInterval else { return }
        if isPersistDirty {
            flushPersistNow()
        } else {
            Self.touchPersistedIndex()
        }
        unload()
    }

    nonisolated fileprivate static func encodeBinaryIndex(_ entries: [Entry]) -> Data? {
        var data = Data()
        func appendU32(_ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendU64(_ value: UInt64) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendU16(_ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        appendU32(binaryMagic)
        appendU32(binaryVersion)
        appendU32(UInt32(entries.count))

        for entry in entries {
            let kindByte: UInt8
            switch entry.kind {
            case .app: kindByte = 1
            case .folder: kindByte = 2
            default: kindByte = 3
            }
            data.append(kindByte)
            appendU64(entry.basenameMask)
            let pathData = Data(entry.path.utf8)
            let titleData = Data(entry.title.utf8)
            appendU32(UInt32(pathData.count))
            data.append(pathData)
            appendU16(UInt16(min(titleData.count, Int(UInt16.max))))
            data.append(titleData.prefix(Int(UInt16.max)))
        }
        return data
    }

    nonisolated fileprivate static func decodeBinaryIndex(_ data: Data) -> [Entry]? {
        var offset = 0
        func readU32() -> UInt32? {
            guard offset + 4 <= data.count else { return nil }
            let value = data.subdata(in: offset..<(offset + 4)).withUnsafeBytes {
                UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))
            }
            offset += 4
            return value
        }
        func readU64() -> UInt64? {
            guard offset + 8 <= data.count else { return nil }
            let value = data.subdata(in: offset..<(offset + 8)).withUnsafeBytes {
                UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self))
            }
            offset += 8
            return value
        }
        func readU16() -> UInt16? {
            guard offset + 2 <= data.count else { return nil }
            let value = data.subdata(in: offset..<(offset + 2)).withUnsafeBytes {
                UInt16(littleEndian: $0.loadUnaligned(as: UInt16.self))
            }
            offset += 2
            return value
        }

        guard readU32() == binaryMagic, readU32() == binaryVersion else { return nil }
        guard let count32 = readU32() else { return nil }
        let count = Int(count32)
        guard count >= 0, count <= maxEntries else { return nil }

        var result: [Entry] = []
        result.reserveCapacity(count)
        for _ in 0..<count {
            guard offset < data.count else { return nil }
            let kindByte = data[offset]
            offset += 1
            guard let mask = readU64(),
                  let pathLen = readU32(),
                  offset + Int(pathLen) <= data.count else { return nil }
            let pathData = data.subdata(in: offset..<(offset + Int(pathLen)))
            offset += Int(pathLen)
            guard let titleLen = readU16(),
                  offset + Int(titleLen) <= data.count else { return nil }
            let titleData = data.subdata(in: offset..<(offset + Int(titleLen)))
            offset += Int(titleLen)

            guard let path = String(data: pathData, encoding: .utf8),
                  let title = String(data: titleData, encoding: .utf8) else { return nil }
            let kind: ThunderstormResultKind
            switch kindByte {
            case 1: kind = .app
            case 2: kind = .folder
            default: kind = .file
            }
            let url = URL(fileURLWithPath: path)
            result.append(
                Entry(
                    path: path,
                    title: title,
                    kind: kind,
                    basenameMask: mask,
                    pathExtension: url.pathExtension.lowercased(),
                    pathUTF8Length: UInt16(min(path.utf8.count, Int(UInt16.max)))
                )
            )
        }
        return result
    }

    // MARK: - Index build

    nonisolated private static func buildIndex() -> [Entry] {
        let fileManager = FileManager.default
        let roots = indexRoots(fileManager: fileManager)
        var seen = Set<String>()
        var results: [Entry] = []
        results.reserveCapacity(8_192)
        let perRootBudget = max(maxEntries / max(roots.count, 1), 8_000)

        for root in roots {
            guard results.count < maxEntries else { break }
            guard fileManager.fileExists(atPath: root.path) else { continue }
            let rootLimit = min(maxEntries, results.count + perRootBudget)
            enumerate(
                directory: root,
                fileManager: fileManager,
                seen: &seen,
                results: &results,
                entryLimit: rootLimit
            )
        }
        return results
    }

    nonisolated static func indexRoots(fileManager: FileManager = .default) -> [URL] {
        let home = fileManager.homeDirectoryForCurrentUser
        let named = [
            "Applications", "Desktop", "Documents", "Downloads",
            "Movies", "Music", "Pictures", "Developer", "Projects", "Code"
        ].map { home.appendingPathComponent($0, isDirectory: true) }
        let extras = [
            home,
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true)
        ]
        var seen = Set<String>()
        return (named + extras).filter { url in
            guard seen.insert(url.path).inserted else { return false }
            var isDirectory: ObjCBool = false
            return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory)
                && isDirectory.boolValue
        }
    }

    /// Whether an FSEvents path belongs in the index: the same rule the walk
    /// applies. The home root is special there, walked one level deep (its
    /// top-level folders), so a path under home qualifies through the home
    /// root only when it IS a top-level entry; anything deeper has to sit
    /// under one of the named roots. Without that, every change anywhere in
    /// the home directory qualified, and the walk's depth rule meant nothing.
    nonisolated private static func isIndexablePath(_ path: String, roots: [String]) -> Bool {
        if path.contains("/.") { return false }
        for fragment in blockedDirectoryNames {
            if path.contains("/\(fragment)/") || path.hasSuffix("/\(fragment)") {
                return false
            }
        }
        let home = homeDirectoryPath
        return roots.contains { root in
            if path == root { return true }
            guard path.hasPrefix(root + "/") else { return false }
            if root == home {
                return !path.dropFirst(root.count + 1).contains("/")
            }
            return true
        }
    }

    nonisolated private static func enumerate(
        directory: URL,
        fileManager: FileManager,
        seen: inout Set<String>,
        results: inout [Entry],
        entryLimit: Int = maxEntries
    ) {
        if let rootEntry = makeEntry(for: directory, values: nil, assumeDirectory: true),
           seen.insert(rootEntry.path).inserted {
            results.append(rootEntry)
        }

        let homePath = fileManager.homeDirectoryForCurrentUser.standardizedFileURL.path
        let isHomeRoot = directory.standardizedFileURL.path == homePath

        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [
                .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
                .isAliasFileKey, .isHiddenKey, .isReadableKey, .localizedNameKey
            ],
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return }

        for case let url as URL in enumerator {
            if results.count >= entryLimit { break }
            if enumerator.level > maxDepth {
                enumerator.skipDescendants()
                continue
            }
            if isHomeRoot && enumerator.level > 1 {
                enumerator.skipDescendants()
                continue
            }

            let name = url.lastPathComponent
            if name.hasPrefix(".") || blockedDirectoryNames.contains(name) {
                enumerator.skipDescendants()
                continue
            }
            if url.pathExtension.lowercased() == "app" {
                enumerator.skipDescendants()
                continue
            }

            let values = try? url.resourceValues(forKeys: [
                .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
                .isAliasFileKey, .isHiddenKey, .isReadableKey, .localizedNameKey
            ])
            if values?.isSymbolicLink == true || values?.isAliasFile == true {
                enumerator.skipDescendants()
                continue
            }
            if values?.isDirectory == true {
                let ext = url.pathExtension.lowercased()
                if blockedPackageExtensions.contains(ext) || values?.isPackage == true {
                    if let entry = makeEntry(for: url, values: values),
                       seen.insert(entry.path).inserted {
                        results.append(entry)
                    }
                    enumerator.skipDescendants()
                    continue
                }
            }
            if let entry = makeEntry(for: url, values: values),
               seen.insert(entry.path).inserted {
                results.append(entry)
            }
        }
    }

    nonisolated fileprivate static func makeEntry(
        for url: URL,
        values: URLResourceValues?,
        assumeDirectory: Bool = false
    ) -> Entry? {
        let standardized = url.standardizedFileURL
        let path = standardized.path
        guard !path.isEmpty else { return nil }
        if let values {
            if values.isReadable == false { return nil }
            if values.isHidden == true { return nil }
        }

        let isApp = standardized.pathExtension.lowercased() == "app"
        let isDirectory = assumeDirectory || (values?.isDirectory ?? false)
        let isPackage = values?.isPackage == true
            || blockedPackageExtensions.contains(standardized.pathExtension.lowercased())
        if isApp { return nil }
        if standardized.pathExtension.lowercased() == "photoslibrary" { return nil }

        let kind: ThunderstormResultKind
        if isDirectory && isPackage {
            kind = .file
        } else if isDirectory {
            kind = .folder
        } else {
            kind = .file
        }

        let title = values?.localizedName ?? standardized.lastPathComponent
        let stem = standardized.deletingPathExtension().lastPathComponent
        let normalizedTitle = ThunderstormStringUtilities.normalized(title)
        let normalizedStem = ThunderstormStringUtilities.normalized(stem)
        return Entry(
            path: path,
            title: title,
            kind: kind,
            basenameMask: letterMask(for: normalizedTitle) | letterMask(for: normalizedStem),
            pathExtension: standardized.pathExtension.lowercased(),
            pathUTF8Length: UInt16(min(path.utf8.count, Int(UInt16.max)))
        )
    }

    // MARK: - FSEvents (incremental)

    private func startWatchingIfNeeded() {
        guard eventStream == nil else { return }
        let roots = Self.indexRoots().map(\.path)
        guard !roots.isEmpty else { return }
        watchedRoots = roots

        let bridge = PathIndexFSEventsBridge.shared
        bridge.attach(index: self, generation: buildGeneration)

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(bridge).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, eventFlags, eventIDs in
            guard let info else { return }
            let bridge = Unmanaged<PathIndexFSEventsBridge>.fromOpaque(info).takeUnretainedValue()
            let pathsPointer = UnsafeRawPointer(eventPaths).assumingMemoryBound(to: UnsafePointer<CChar>?.self)
            var batch: [String] = []
            batch.reserveCapacity(numEvents)
            var needsFullRescan = false
            for index in 0..<numEvents {
                let flags = eventFlags[index]
                if flags & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0
                    || flags & UInt32(kFSEventStreamEventFlagUserDropped) != 0
                    || flags & UInt32(kFSEventStreamEventFlagKernelDropped) != 0
                    || flags & UInt32(kFSEventStreamEventFlagRootChanged) != 0 {
                    needsFullRescan = true
                }
                guard let cString = pathsPointer[index] else { continue }
                // Ignore xattr-only noise (Spotlight, tags) — kFSEventStreamEventFlagItemXattrMod
                // is deliberately omitted; it is not a path change.
                if flags & UInt32(kFSEventStreamEventFlagItemRemoved) != 0
                    || flags & UInt32(kFSEventStreamEventFlagItemRenamed) != 0
                    || flags & UInt32(kFSEventStreamEventFlagItemCreated) != 0
                    || flags & UInt32(kFSEventStreamEventFlagItemModified) != 0
                    || flags == 0 {
                    batch.append(String(cString: cString))
                }
            }
            if needsFullRescan {
                bridge.requestFullRebuild()
            }
            if numEvents > 0 {
                bridge.notePaths(batch, through: eventIDs[numEvents - 1])
            }
        }

        // Resume from where the restored index left off, so changes made while
        // the corpus was dormant replay in; a fresh walk starts at now.
        let sinceWhen = resumeEventID ?? FSEventStreamEventId(kFSEventStreamEventIdSinceNow)
        resumeEventID = nil
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            roots as CFArray,
            sinceWhen,
            Self.fseventsLatencySeconds,
            FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagFileEvents
                    | kFSEventStreamCreateFlagWatchRoot
            )
        ) else {
            bridge.detach(index: self)
            return
        }

        eventStream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility))
        FSEventStreamStart(stream)
    }

    private func stopWatching() {
        if let stream = eventStream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            eventStream = nil
        }
        PathIndexFSEventsBridge.shared.detach(index: self)
        watchedRoots.removeAll(keepingCapacity: false)
    }

    // MARK: - Dormancy

    /// Both hooks are edge-triggered, so an armed index costs nothing while idle.
    private func installLifecycleHooksIfNeeded() {
        if lifecycleBox.terminationObserver == nil {
            // Raw notification name rather than `NSApplication.willTerminateNotification`
            // so this file keeps building without AppKit in the standalone oracle.
            lifecycleBox.terminationObserver = NotificationCenter.default.addObserver(
                forName: Notification.Name("NSApplicationWillTerminateNotification"),
                object: nil,
                queue: nil
            ) { [weak self] _ in
                guard let self else { return }
                let finished = DispatchSemaphore(value: 0)
                Task {
                    await self.flushPersistNow()
                    finished.signal()
                }
                // Bounded: a slow write must not hang quit, and the write is
                // atomic, so a timeout leaves the previous index intact.
                _ = finished.wait(timeout: .now() + 2.0)
            }
        }

        if lifecycleBox.memoryPressureSource == nil {
            let source = DispatchSource.makeMemoryPressureSource(
                eventMask: .critical,
                queue: DispatchQueue.global(qos: .utility)
            )
            // Nonisolated static factory: a closure literal written here would
            // inherit THIS ACTOR's isolation (`setEventHandler` takes a
            // non-`@Sendable` parameter, so nothing warns), and the compiler
            // emits the dynamic executor check into the closure preamble.
            // Dispatch fires it on the global utility queue, where that check
            // traps. Same crash class as `ScreenRecordingManager` and
            // `TrackedFoldersManager`; the trap is not main-actor-specific.
            source.setEventHandler(handler: Self.makeMemoryPressureHandler(index: self))
            source.resume()
            lifecycleBox.memoryPressureSource = source
        }
    }

    /// Built in a nonisolated context and typed `@Sendable` so the memory
    /// pressure handler cannot inherit actor isolation from its call site.
    private nonisolated static func makeMemoryPressureHandler(
        index: ThunderstormPathIndex
    ) -> @Sendable () -> Void {
        { [weak index] in
            guard let index else { return }
            Task { await index.releaseForMemoryPressure() }
        }
    }

    /// Critical system memory pressure: hand back the resident corpus and the
    /// FSEvents stream instead of holding tens of megabytes nobody is searching.
    /// The next Thunderstorm open warms again from the persisted binary index.
    /// Only `.critical` — routine `.warning` pressure must not cost the user a
    /// rebuild, which is why idle dormancy stays out of this.
    ///
    /// Deliberately does not persist first: encoding the corpus would allocate
    /// megabytes on the way to freeing them, and the on-disk index is already
    /// allowed to trail the live one.
    private func releaseForMemoryPressure() {
        guard isWarmed || !entries.isEmpty || eventStream != nil else { return }
        unload()
    }

    // MARK: - Oracle / testing surface

    nonisolated private static func testingEntry(
        path: String,
        title: String,
        isFolder: Bool
    ) -> Entry {
        let url = URL(fileURLWithPath: path)
        let stem = url.deletingPathExtension().lastPathComponent
        let normalizedTitle = ThunderstormStringUtilities.normalized(title)
        let normalizedStem = ThunderstormStringUtilities.normalized(stem)
        return Entry(
            path: path,
            title: title,
            kind: isFolder ? .folder : .file,
            basenameMask: letterMask(for: normalizedTitle) | letterMask(for: normalizedStem),
            pathExtension: url.pathExtension.lowercased(),
            pathUTF8Length: UInt16(min(path.utf8.count, Int(UInt16.max)))
        )
    }

    /// Round-trips a tiny synthetic corpus through the TPI2 binary codec.
    nonisolated static func testingBinaryRoundTrip(
        samples: [(path: String, title: String, isFolder: Bool)]
    ) -> Bool {
        let entries = samples.map {
            testingEntry(path: $0.path, title: $0.title, isFolder: $0.isFolder)
        }
        guard let data = encodeBinaryIndex(entries),
              let decoded = decodeBinaryIndex(data),
              decoded.count == entries.count else {
            return false
        }
        for (lhs, rhs) in zip(entries, decoded) {
            guard lhs.path == rhs.path,
                  lhs.title == rhs.title,
                  lhs.kind == rhs.kind,
                  lhs.basenameMask == rhs.basenameMask,
                  lhs.pathExtension == rhs.pathExtension else {
                return false
            }
        }
        return true
    }

    /// Ranks a synthetic in-memory corpus (no disk walk) for oracle tests.
    nonisolated static func testingRank(
        samples: [(path: String, title: String, isFolder: Bool)],
        query: String,
        limit: Int,
        boosts: ThunderstormPathBoosts = .empty
    ) -> [String] {
        guard let parsed = parseQuery(query) else { return [] }
        let entries = ContiguousArray(
            samples.map { testingEntry(path: $0.path, title: $0.title, isFolder: $0.isFolder) }
        )
        return rank(entries: entries, parsed: parsed, boosts: boosts, limit: limit).map(\.path)
    }

    /// Installs a synthetic corpus, deletes `removals` as one FSEvents run
    /// through the real deletion path, and reports what survived plus how many
    /// whole-corpus descendant sweeps that cost. The sweep count is the
    /// regression oracle: a run costs exactly one sweep however many paths it
    /// names, and what survives has to match the per-path behaviour exactly.
    func testingApplyRemovalRun(
        samples: [(path: String, title: String, isFolder: Bool)],
        removals: [String]
    ) -> (remaining: [String], descendantSweeps: Int) {
        installEntries(
            samples.map { Self.testingEntry(path: $0.path, title: $0.title, isFolder: $0.isFolder) }
        )
        descendantSweepCount = 0
        applyRemovalRun(removals)
        let remaining = entries.filter { !$0.path.isEmpty }.map(\.path).sorted()
        return (remaining, descendantSweepCount)
    }
}

/// FSEvents bridge: weakly holds the actor, coalesces path batches, applies
/// incremental updates instead of scheduling full rebuilds.
private final class PathIndexFSEventsBridge: @unchecked Sendable {
    static let shared = PathIndexFSEventsBridge()

    private let lock = NSLock()
    private weak var index: ThunderstormPathIndex?
    private var generation: UUID?
    private var pendingPaths = Set<String>()
    private var pendingEventID: FSEventStreamEventId?
    private var flushWorkItem: DispatchWorkItem?
    private var deliveryTask: Task<Void, Never>?

    func attach(index: ThunderstormPathIndex, generation: UUID) {
        lock.lock()
        defer { lock.unlock() }
        self.index = index
        self.generation = generation
        pendingPaths.removeAll(keepingCapacity: false)
        pendingEventID = nil
        deliveryTask = nil
        flushWorkItem?.cancel()
        flushWorkItem = nil
    }

    func detach(index: ThunderstormPathIndex) {
        lock.lock()
        defer { lock.unlock() }
        guard self.index === index || self.index == nil else { return }
        self.index = nil
        generation = nil
        pendingPaths.removeAll(keepingCapacity: false)
        pendingEventID = nil
        deliveryTask = nil
        flushWorkItem?.cancel()
        flushWorkItem = nil
    }

    func forceClear() {
        lock.lock()
        defer { lock.unlock() }
        index = nil
        generation = nil
        pendingPaths.removeAll(keepingCapacity: false)
        pendingEventID = nil
        deliveryTask = nil
        flushWorkItem?.cancel()
        flushWorkItem = nil
    }

    func notePaths(_ paths: [String], through eventID: FSEventStreamEventId) {
        lock.lock()
        defer { lock.unlock() }
        guard index != nil, let generation else { return }
        pendingPaths.formUnion(paths)
        pendingEventID = max(pendingEventID ?? 0, eventID)
        // A busy filesystem must not postpone the batch indefinitely.
        guard flushWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.flush(expectedGeneration: generation)
        }
        flushWorkItem = work
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + ThunderstormPathIndex.fseventsCoalesceSeconds,
            execute: work
        )
    }

    func requestFullRebuild() {
        lock.lock()
        defer { lock.unlock() }
        guard let index, let generation else { return }
        let previous = deliveryTask
        deliveryTask = Task {
            await previous?.value
            await index.invalidate(expectedGeneration: generation)
        }
    }

    private func flush(expectedGeneration: UUID) {
        lock.lock()
        defer { lock.unlock() }
        guard generation == expectedGeneration, let index else { return }
        let paths = Array(pendingPaths)
        let eventID = pendingEventID
        // Not keepingCapacity: the launch replay grows this set to ~2 MB and
        // every batch after it is a handful of paths.
        pendingPaths.removeAll(keepingCapacity: false)
        pendingEventID = nil
        flushWorkItem = nil
        let previous = deliveryTask
        // Actor tasks alone have no FIFO guarantee. Preserve batch order so
        // a saved checkpoint cannot overtake an earlier unapplied batch.
        deliveryTask = Task {
            await previous?.value
            await index.applyFilesystemChanges(paths, through: eventID, expectedGeneration: expectedGeneration)
        }
    }
}
