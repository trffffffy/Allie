import DroppyKit
import CoreServices
import Foundation

actor ThunderstormSearchIndex {
    private static let searchableUserDirectoryNames = [
        "Applications",
        "Desktop",
        "Documents",
        "Downloads"
    ]
    private static let blockedPackageExtensions: Set<String> = [
        "appex",
        "bundle",
        "framework",
        "kext",
        "mdimporter",
        "plugin",
        "prefPane",
        "qlgenerator",
        "xpc"
    ]
    private static let maxCachedQueries = 18
    /// Every path fragment MDQuery results are skipped for, and (as a cheap
    /// pre-stat string check in `spotlightMatches`) filtered against before the
    /// filesystem is ever touched. One list, two call sites, so the two can never
    /// drift apart.
    private static let blockedPathFragments = [
        "/System/Volumes/Data/private",           // internal system data mirror, not user-visible
        "/private/var/",                           // system private var tree
        "/var/protected/",                         // system-protected var tree
        ".app/Contents/",                          // inside an app bundle — the .app itself already matches
        ".bundle/Contents/",                       // inside a bundle package
        ".framework/Versions/",                    // inside a framework package
        "/Library/Caches/",                        // regenerable cache data, never something a user searches for
        "/Library/Application Support/",           // app-private data stores, not user documents
        "/Library/Containers/",                    // sandboxed app containers, not user-facing
        "/Library/Group Containers/",               // shared sandboxed app containers, not user-facing
        "/Library/Logs/",                          // diagnostic logs
        "/Library/Saved Application State/",       // window-restoration state, not user content
        "/Library/Developer/",                     // Xcode caches/derived data, not user documents
        "/.Trash/",                                // deleted items
        "/node_modules/",                          // dependency trees, not user-authored content
        "/.git/",                                  // VCS internals
        "/DerivedData/",                           // Xcode build products
        "/Pods/",                                  // CocoaPods dependency trees
        "/.build/",                                // SwiftPM build products
        "/vendor/",                                // vendored dependency trees
        "/.cache/",                                // regenerable cache data
        "/.docker/"                                // Docker internals
        // Deliberately NOT here: "/Movies/" — that is ordinary user content
        // (~/Movies) and Spotlight returns it; a prior version of this list
        // blanket-excluded the whole folder, which is the bug this guards against.
    ]

    /// The one thread in the process allowed to sit inside `MDQueryExecute`.
    ///
    /// `kMDQuerySynchronous` blocks its thread for as long as `mds` takes to
    /// gather, and a `*term*` predicate over `kMDQueryScopeComputer` cannot use
    /// the index's prefix tables, so "as long as it takes" is seconds on a busy
    /// machine and unbounded when the daemon or a mounted volume wedges. Run on
    /// the Swift cooperative pool — which is what `Task.detached` does — each of
    /// those calls permanently consumes one of the machine's few pool threads,
    /// and cancelling the awaiting task does not free it, because a blocked C
    /// call never sees the cancellation flag. A handful of searches was enough
    /// to park the whole pool, after which every `await` in the app waited
    /// forever: Thunderstorm sat on "Searching your Mac…" with no rows at all,
    /// because it could not even get past the first `await` of the next search.
    ///
    /// Serial, so one wedged query costs Spotlight enrichment and nothing else.
    private static let spotlightQueue = DispatchQueue(
        label: "app.getdroppy.thunderstorm.spotlight",
        qos: .userInitiated
    )

    /// Stage 3 is enrichment behind results the user can already see. A launcher
    /// has no use for an answer that arrives later than this, and waiting longer
    /// only holds the "searching" affordance up over a list that is done.
    private static let spotlightDeadlineSeconds: TimeInterval = 4

    private var cachedQueryResults: [String: [ThunderstormIndexedItem]] = [:]
    private var cachedQueryOrder: [String] = []
    private var cachedScopes: [String]?
    private var activeGeneration = UUID()

    func warm() async {
        if cachedScopes == nil {
            cachedScopes = Self.spotlightSearchScopes()
        }
    }

    func unload() {
        activeGeneration = UUID()
        cachedQueryResults.removeAll(keepingCapacity: false)
        cachedQueryOrder.removeAll(keepingCapacity: false)
    }

    func search(matching query: String, limit: Int) async -> [ThunderstormIndexedItem] {
        guard limit > 0 else { return [] }

        let normalizedQuery = Self.normalized(query)
        guard !normalizedQuery.isEmpty else { return [] }

        if let cachedResults = cachedResults(for: normalizedQuery) {
            return Array(cachedResults.prefix(limit))
        }

        let tokens = normalizedQuery
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !$0.isEmpty }
        let searchScopes = resolvedSearchScopes()
        let generation = activeGeneration
        // The scope now covers the whole computer instead of a handful of
        // folders, so the candidate pool is capped independently of `limit`
        // to keep the per-keystroke stat cost bounded (each candidate pays a
        // synchronous `resourceValues` call in `makeIndexedItem`).
        let candidateLimit = min(max(limit * 6, 200), 600)

        let spotlightOutcome = await withOffPoolBlockingOperation(
            on: Self.spotlightQueue,
            deadline: Self.spotlightDeadlineSeconds
        ) {
            Self.spotlightMatches(
                normalizedQuery: normalizedQuery,
                tokens: tokens,
                scopes: searchScopes,
                limit: candidateLimit
            )
        }

        guard generation == activeGeneration, !Task.isCancelled else { return [] }

        let directRootMatches = Self.directRootMatches(
            normalizedQuery: normalizedQuery,
            tokens: tokens
        )
        let mergedMatches = Self.uniquedByPath(directRootMatches + (spotlightOutcome ?? []))

        let rankedResults = Self.topRankedMatches(
            from: mergedMatches,
            normalizedQuery: normalizedQuery,
            tokens: tokens,
            limit: limit
        )
        // A timed-out or abandoned query answered nothing; caching that would
        // teach the index that this query has no Spotlight hits and keep
        // answering from the miss for the rest of the session.
        if spotlightOutcome != nil {
            storeCachedResults(rankedResults, for: normalizedQuery)
        }
        return rankedResults
    }

    private func resolvedSearchScopes() -> [String] {
        if let cachedScopes {
            return cachedScopes
        }

        let scopes = Self.spotlightSearchScopes()
        cachedScopes = scopes
        return scopes
    }

    /// Spotlight-parity scope: MDQuery scopes are already recursive, so the
    /// previous bug was never depth, it was a fixed allowlist of a handful of
    /// subfolders that left the home directory itself, ~/Music, ~/Pictures,
    /// ~/Developer, custom top-level folders, and /Volumes/* out of scope
    /// entirely. `kMDQueryScopeComputer` matches what Spotlight itself
    /// searches: the whole home directory plus mounted volumes. These are
    /// constants, not paths, so they are safe to cache forever.
    nonisolated private static func spotlightSearchScopes() -> [String] {
        [kMDQueryScopeComputer as String]
    }

    nonisolated private static func directRootMatches(
        normalizedQuery: String,
        tokens: [String]
    ) -> [ThunderstormIndexedItem] {
        prioritizedRoots()
            .compactMap { makeIndexedItem(forPath: $0.path) }
            .filter { matches(entry: $0, normalizedQuery: normalizedQuery, tokens: tokens) }
    }

    nonisolated private static func uniquedByPath(_ entries: [ThunderstormIndexedItem]) -> [ThunderstormIndexedItem] {
        var seenPaths = Set<String>()
        var uniqueEntries: [ThunderstormIndexedItem] = []
        uniqueEntries.reserveCapacity(entries.count)

        for entry in entries {
            guard seenPaths.insert(entry.path).inserted else { continue }
            uniqueEntries.append(entry)
        }

        return uniqueEntries
    }

    private func cachedResults(for normalizedQuery: String) -> [ThunderstormIndexedItem]? {
        guard let results = cachedQueryResults[normalizedQuery] else { return nil }

        if let cachedIndex = cachedQueryOrder.firstIndex(of: normalizedQuery) {
            cachedQueryOrder.remove(at: cachedIndex)
        }
        cachedQueryOrder.append(normalizedQuery)
        return results
    }

    private func storeCachedResults(_ results: [ThunderstormIndexedItem], for normalizedQuery: String) {
        cachedQueryResults[normalizedQuery] = results

        if let cachedIndex = cachedQueryOrder.firstIndex(of: normalizedQuery) {
            cachedQueryOrder.remove(at: cachedIndex)
        }
        cachedQueryOrder.append(normalizedQuery)

        while cachedQueryOrder.count > Self.maxCachedQueries {
            let expiredQuery = cachedQueryOrder.removeFirst()
            cachedQueryResults.removeValue(forKey: expiredQuery)
        }
    }

    nonisolated private static func spotlightMatches(
        normalizedQuery: String,
        tokens: [String],
        scopes: [String],
        limit: Int
    ) -> [ThunderstormIndexedItem] {
        guard limit > 0 else { return [] }
        guard let queryString = makeSpotlightQuery(normalizedQuery: normalizedQuery, tokens: tokens) else {
            return []
        }
        guard let query = MDQueryCreate(kCFAllocatorDefault, queryString as CFString, nil, nil) else {
            return []
        }

        MDQuerySetSearchScope(query, scopes as CFArray, 0)
        MDQuerySetMaxCount(query, limit as CFIndex)

        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else {
            return []
        }
        defer { MDQueryStop(query) }

        let resultCount = MDQueryGetResultCount(query)
        guard resultCount > 0 else { return [] }

        var seenPaths = Set<String>()
        var matches: [ThunderstormIndexedItem] = []
        matches.reserveCapacity(min(Int(resultCount), limit))

        for index in 0..<resultCount {
            guard !Task.isCancelled else { return [] }

            autoreleasepool {
                guard let rawItem = MDQueryGetResultAtIndex(query, index) else { return }
                let item = unsafeBitCast(rawItem, to: MDItem.self)
                guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { return }
                guard seenPaths.insert(path).inserted else { return }
                // Cheap string check on the MDItem's path attribute (already in
                // hand, no filesystem access) before paying for the synchronous
                // `resourceValues` stat inside `makeIndexedItem`. `shouldSkip`
                // still runs the authoritative check afterward; this only avoids
                // stating candidates that are obviously going to be discarded.
                guard !blockedPathFragments.contains(where: path.contains) else { return }

                if let indexedItem = makeIndexedItem(forPath: path) {
                    matches.append(indexedItem)
                }
            }
        }

        return matches
    }

    nonisolated private static func makeSpotlightQuery(
        normalizedQuery: String,
        tokens: [String]
    ) -> String? {
        let terms = tokens.isEmpty ? [normalizedQuery] : tokens
        let predicates = terms.compactMap { term -> String? in
            let escapedTerm = escapedQueryTerm(term)
            guard !escapedTerm.isEmpty else { return nil }

            return [
                "kMDItemFSName == \"*\(escapedTerm)*\"cdw",
                "kMDItemDisplayName == \"*\(escapedTerm)*\"cdw",
                "kMDItemPath == \"*\(escapedTerm)*\"cdw"
            ]
            .joined(separator: " || ")
            .wrappedInParentheses()
        }

        guard !predicates.isEmpty else { return nil }
        return predicates.joined(separator: " && ")
    }

    nonisolated private static func escapedQueryTerm(_ term: String) -> String {
        term
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    nonisolated private static func prioritizedRoots() -> [URL] {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        let candidates =
            searchableUserDirectoryNames.map { name in
                home.appendingPathComponent(name, isDirectory: true)
            }
            + cloudStorageProviderRoots(home: home, fileManager: fileManager)
            + [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true)
        ]

        var seen = Set<String>()
        return candidates.filter { url in
            guard seen.insert(url.path).inserted else { return false }
            var isDirectory: ObjCBool = false
            return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
    }

    /// File Provider sync roots (OneDrive, Dropbox, Google Drive, and friends) live
    /// under ~/Library/CloudStorage as one real directory per provider domain.
    /// Spotlight indexes their contents by name even while files are dataless
    /// placeholders, so scoping the query there lets cloud files match like local
    /// ones without triggering any downloads.
    nonisolated private static func cloudStorageProviderRoots(
        home: URL,
        fileManager: FileManager
    ) -> [URL] {
        let cloudStorage = home.appendingPathComponent("Library/CloudStorage", isDirectory: true)
        let domains = (try? fileManager.contentsOfDirectory(
            at: cloudStorage,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        return domains
            .filter { url in
                (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            }
            .sorted { lhs, rhs in
                lhs.lastPathComponent.localizedCaseInsensitiveCompare(rhs.lastPathComponent) == .orderedAscending
            }
    }

    nonisolated private static func makeIndexedItem(forPath path: String) -> ThunderstormIndexedItem? {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let resourceKeys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isPackageKey,
            .isSymbolicLinkKey,
            .isAliasFileKey,
            .localizedNameKey,
            .isHiddenKey,
            .isReadableKey
        ]

        guard let values = try? url.resourceValues(forKeys: resourceKeys) else {
            return nil
        }

        return makeIndexedItem(for: url, values: values)
    }

    nonisolated private static func makeIndexedItem(
        for url: URL,
        values: URLResourceValues
    ) -> ThunderstormIndexedItem? {
        let standardizedURL = url.standardizedFileURL
        let path = standardizedURL.path

        guard !shouldSkip(url: standardizedURL, values: values) else {
            return nil
        }

        let isApp = standardizedURL.pathExtension.lowercased() == "app"
        let isFolder = (values.isDirectory ?? false) && !isPackageDirectory(url: standardizedURL, values: values)
        let kind: ThunderstormResultKind = isApp ? .app : (isFolder ? .folder : .file)
        let rawTitle = values.localizedName ?? standardizedURL.deletingPathExtension().lastPathComponent
        let title = isApp ? standardizedURL.deletingPathExtension().lastPathComponent : rawTitle

        return ThunderstormIndexedItem(
            path: path,
            title: title,
            kind: kind,
            normalizedTitle: normalized(title),
            normalizedStem: normalized(standardizedURL.deletingPathExtension().lastPathComponent),
            normalizedPath: normalized(path)
        )
    }

    nonisolated private static func shouldSkip(url: URL, values: URLResourceValues) -> Bool {
        let path = url.path
        let name = url.lastPathComponent

        if name.hasPrefix(".") {
            return true
        }

        if values.isReadable == false {
            return true
        }

        if values.isHidden == true && !isVisibleApplicationLink(url: url, values: values) {
            return true
        }

        if values.isDirectory == true && blockedPackageExtensions.contains(url.pathExtension.lowercased()) {
            return true
        }

        return blockedPathFragments.contains { fragment in
            path.contains(fragment)
        }
    }

    nonisolated private static func isPackageDirectory(url: URL, values: URLResourceValues) -> Bool {
        guard values.isDirectory == true else { return false }
        let pathExtension = url.pathExtension.lowercased()
        return values.isPackage == true
            || pathExtension == "app"
            || blockedPackageExtensions.contains(pathExtension)
    }

    nonisolated private static func isVisibleApplicationLink(url: URL, values: URLResourceValues) -> Bool {
        ThunderstormApplicationVisibility.isVisibleApplicationLink(url: url, values: values)
    }

    nonisolated private static func matchScore(
        entry: ThunderstormIndexedItem,
        normalizedQuery: String,
        tokens: [String]
    ) -> Int {
        var score = 0
        let hasDistinctStem = entry.normalizedStem != entry.normalizedTitle

        if entry.normalizedTitle == normalizedQuery
            || (hasDistinctStem && entry.normalizedStem == normalizedQuery) {
            score += 3000
        }
        if entry.normalizedTitle.hasPrefix(normalizedQuery)
            || (hasDistinctStem && entry.normalizedStem.hasPrefix(normalizedQuery)) {
            score += 2200
        }
        if containsWordPrefix(entry.normalizedTitle, query: normalizedQuery)
            || (hasDistinctStem && containsWordPrefix(entry.normalizedStem, query: normalizedQuery)) {
            score += 1600
        }
        if entry.normalizedTitle.contains(normalizedQuery)
            || (hasDistinctStem && entry.normalizedStem.contains(normalizedQuery)) {
            score += 900
        }
        if normalizedQuery.count >= 3 && entry.normalizedPath.contains(normalizedQuery) {
            score += 220
        }

        for token in tokens where token != normalizedQuery {
            if entry.normalizedTitle.contains(token)
                || (hasDistinctStem && entry.normalizedStem.contains(token)) {
                score += 120
            }
            if token.count >= 3 && entry.normalizedPath.contains(token) {
                score += 30
            }
        }

        score += kindPriority(entry.kind) * 100
        score -= min(entry.normalizedPath.count, 240) / 4

        // The wider computer-wide scope means system paths are now genuinely
        // reachable results; keep the user's own files ranked ahead of them so
        // /System, /usr, /Library, /private matches don't push home-directory
        // content off the fixed-size result list.
        if entry.path.hasPrefix(homeDirectoryPath) {
            score += 150
        } else if systemPathPrefixes.contains(where: { entry.path.hasPrefix($0) }) {
            score -= 400
        }

        return score
    }

    /// Standardized home directory path, computed once. Used only for ranking
    /// (favor the user's own files), never for scoping — scoping now uses
    /// `kMDQueryScopeComputer` so it does not depend on this value.
    nonisolated private static let homeDirectoryPath: String =
        FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path

    nonisolated private static let systemPathPrefixes = ["/System/", "/usr/", "/Library/", "/private/"]

    /// Deliberately NOT given `matchScore`'s `hasDistinctStem` fast path.
    ///
    /// The reduction argument holds here too, but the scale does not. This has a
    /// single call site, `directRootMatches`, so it runs over `prioritizedRoots()`:
    /// 8 entries on a normal Mac, not the 600-candidate ranking cap. Spotlight
    /// results never reach it, because `makeSpotlightQuery` filters them inside
    /// MDQuery instead.
    ///
    /// Measured by the `thunderstorm-pre-ranking-filter-proxy` row of
    /// scripts/tests/thunderstorm_search_index_performance_proxy.mjs: gating the
    /// stem operands here is ~10% off the predicate's own string work, but that
    /// work is 19us per query, so the saving is 1.9us. The `makeIndexedItem` stat
    /// sweep over those same 8 roots, one line above in `directRootMatches`, costs
    /// ~613us warm, which already makes this ~0.3% of `directRootMatches`, and the
    /// same per-candidate stat is then paid up to `candidateLimit` (600) more times
    /// for the Spotlight pool, behind a synchronous whole-computer MDQuery. A 1.9us
    /// saving is not observable anywhere in that.
    ///
    /// The same gating IS worth it at ranking scale, where the proxy puts it at
    /// ~16% over 600 candidates, which is why `matchScore` has it. If this ever
    /// grows a call site that feeds it the candidate pool, revisit.
    nonisolated private static func matches(
        entry: ThunderstormIndexedItem,
        normalizedQuery: String,
        tokens: [String]
    ) -> Bool {
        if entry.normalizedTitle.contains(normalizedQuery) || entry.normalizedStem.contains(normalizedQuery) {
            return true
        }

        if normalizedQuery.count >= 3 && entry.normalizedPath.contains(normalizedQuery) {
            return true
        }

        return tokens.allSatisfy { token in
            entry.normalizedTitle.contains(token)
                || entry.normalizedStem.contains(token)
                || (token.count >= 3 && entry.normalizedPath.contains(token))
        }
    }

    nonisolated private static func topRankedMatches(
        from matches: [ThunderstormIndexedItem],
        normalizedQuery: String,
        tokens: [String],
        limit: Int
    ) -> [ThunderstormIndexedItem] {
        guard limit > 0 else { return [] }

        var rankedMatches: [(entry: ThunderstormIndexedItem, score: Int)] = []
        rankedMatches.reserveCapacity(min(matches.count, limit))

        for entry in matches {
            guard !Task.isCancelled else { return [] }
            let candidate = (
                entry: entry,
                score: matchScore(entry: entry, normalizedQuery: normalizedQuery, tokens: tokens)
            )

            insert(candidate, into: &rankedMatches, limit: limit)
        }

        return rankedMatches.map(\.entry)
    }

    nonisolated private static func insert(
        _ candidate: (entry: ThunderstormIndexedItem, score: Int),
        into rankedMatches: inout [(entry: ThunderstormIndexedItem, score: Int)],
        limit: Int
    ) {
        if rankedMatches.count >= limit,
           !isRankedMatch(candidate, higherPriorityThan: rankedMatches[rankedMatches.count - 1]) {
            return
        }

        var lo = 0
        var hi = rankedMatches.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if isRankedMatch(candidate, higherPriorityThan: rankedMatches[mid]) {
                hi = mid
            } else {
                lo = mid + 1
            }
        }

        if lo == rankedMatches.endIndex {
            guard rankedMatches.count < limit else { return }
            rankedMatches.append(candidate)
            return
        }

        rankedMatches.insert(candidate, at: lo)

        if rankedMatches.count > limit {
            rankedMatches.removeLast()
        }
    }

    nonisolated private static func isRankedMatch(
        _ lhs: (entry: ThunderstormIndexedItem, score: Int),
        higherPriorityThan rhs: (entry: ThunderstormIndexedItem, score: Int)
    ) -> Bool {
        if lhs.score != rhs.score {
            return lhs.score > rhs.score
        }

        if lhs.entry.kind != rhs.entry.kind {
            return kindPriority(lhs.entry.kind) > kindPriority(rhs.entry.kind)
        }

        if lhs.entry.title.count != rhs.entry.title.count {
            return lhs.entry.title.count < rhs.entry.title.count
        }

        return lhs.entry.path.localizedCaseInsensitiveCompare(rhs.entry.path) == .orderedAscending
    }

    nonisolated private static func kindPriority(_ kind: ThunderstormResultKind) -> Int {
        switch kind {
        case .utility:
            return 0
        case .web:
            return 0
        case .folder:
            return 3
        case .app:
            return 2
        case .integration, .dropletItem:
            return 2
        case .file:
            return 1
        case .settings:
            return 1
        case .command:
            return 0
        }
    }

    nonisolated private static func containsWordPrefix(_ value: String, query: String) -> Bool {
        ThunderstormStringUtilities.containsWordPrefix(value, query: query)
    }

    nonisolated private static func normalized(_ value: String) -> String {
        ThunderstormStringUtilities.normalized(value)
    }
}

private extension String {
    func wrappedInParentheses() -> String {
        "(\(self))"
    }
}
