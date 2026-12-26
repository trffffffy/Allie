import DroppyKit
import AppKit
import Foundation

/// Fast in-memory index of installed applications for instant search results.
/// Enumerates the application folders (`ThunderstormAppScopes`, set on
/// Thunderstorm's Search results page) at warm-up and caches entries so app
/// matches never wait on Spotlight. FSEvents on those folders
/// (`ThunderstormAppFolderWatcher`) marks it stale when an app is installed,
/// removed or renamed (`applicationFoldersChanged`).
///
/// Each entry carries every name its app answers to (`ThunderstormAppNames`):
/// the walk reads the bundle's `Info.plist`, and a second, slower pass after
/// it reads every localized name the bundle declares.
actor ThunderstormAppIndex {
    /// How many directory levels below each root the walk descends when a
    /// folder does not say otherwise. Bundles found deeper than a folder's
    /// depth (e.g. an app buried inside a vendor's nested installer layout)
    /// simply fall back to the slower Spotlight path.
    private static let maxScanDepth = ThunderstormAppScopes.defaultDepth

    /// Hard ceiling on how many bundles a single warm-up walk will collect,
    /// so a pathological or symlink-cyclical nested tree cannot stall
    /// warm-up or search. Real installs never come close to this.
    private static let maxScanResults = 4000

    /// The one thread in the process allowed to sit inside the install walk.
    ///
    /// The walk covers several roots to depth four for up to 4000 bundles, and
    /// the enumerator prefetches `.localizedNameKey`, which is a synchronous
    /// Launch Services round trip per bundle. Run on the Swift cooperative
    /// pool — which is what an actor's own executor and `Task.detached` both
    /// are — every one of those round trips holds a pool thread whose width
    /// is fixed at the machine's core count and never grows, and a thread
    /// parked on a daemon is not a slow thread, it is a missing one. `lsd`
    /// answering slowly on a busy machine was therefore enough to starve
    /// every later `await` in the app, not just this search.
    ///
    /// Serial, so a wedged walk costs the install list and nothing else.
    private static let scanQueue = DispatchQueue(
        label: "app.getdroppy.thunderstorm.appindex",
        qos: .userInitiated
    )

    /// The localized-name pass runs here, behind the walk and below it.
    private static let namesQueue = DispatchQueue(
        label: "app.getdroppy.thunderstorm.appindex.names",
        qos: .utility
    )

    /// A walk that has not answered in this long is not going to change what
    /// the user is already reading. The caller resumes with the previous
    /// entries and the index stays cold, so the next search tries again.
    private static let scanDeadlineSeconds: TimeInterval = 6

    /// The localized-name pass reads a file per language of some bundles; it
    /// is never waited on, so it gets longer.
    private static let namesDeadlineSeconds: TimeInterval = 30

    /// One `stat`. Short, but it goes to the same queue as the walk because a
    /// wedged network mount blocks it exactly as hard.
    private static let existenceCheckDeadlineSeconds: TimeInterval = 2

    /// Re-reading the folders FSEvents named. Its own queue rather than the
    /// walk's, so a change that lands while a walk runs is looked at now
    /// instead of after it.
    private static let foldersQueue = DispatchQueue(
        label: "app.getdroppy.thunderstorm.appindex.folders",
        qos: .utility
    )

    /// A few directory reads and `stat`s, more only for a new folder.
    private static let folderCheckDeadlineSeconds: TimeInterval = 3

    /// What the walk found, before aliases and localized names are merged.
    private struct ScannedApp: Sendable {
        let item: ThunderstormIndexedItem
        /// When the bundle's `Info.plist` last changed.
        let modified: Date?
    }

    /// Localized names read for one bundle, valid while its plist is the same.
    private struct LocalizedNames: Sendable {
        let modified: Date?
        let primary: [String]
        let foreign: [String]
    }

    /// What the walk saw in one folder it looked into: the names of the
    /// bundles in it and of the folders it went on into ("Name.app",
    /// "Vendor/"). Files and packages are left out, since nothing in them
    /// can change what is installed.
    private struct FolderListing: Sendable {
        /// How many levels the walk looks below this folder; children count
        /// while this is at least one, and child folders while it is two.
        var levelsBelow: Int
        var names: Set<String>
    }

    /// One whole walk: the bundles, and every folder listing it read.
    private struct Walk: Sendable {
        var apps: [ScannedApp] = []
        var listings: [String: FolderListing] = [:]
    }

    /// What reading the changed folders again found.
    private struct FolderInspection: Sendable {
        var installSetChanged = false
        /// The listings to keep when nothing that matters changed, so the
        /// next event compares against the folder as it is now.
        var listings: [String: FolderListing] = [:]
    }

    private var scanned: [ScannedApp] = []
    /// The last walk's folder listings, by standardized path. FSEvents says
    /// which folder changed; comparing its listing says whether the change
    /// could alter the install set, so a file written into /Users/Shared
    /// costs one directory read and never a walk.
    private var folderListings: [String: FolderListing] = [:]
    private var localizedNames: [String: LocalizedNames] = [:]
    private var entries: [ThunderstormIndexedItem] = []
    /// Every path in `entries`, so the workspace observers can answer "is this
    /// bundle already indexed?" without a linear scan per app launch.
    private var indexedPaths: Set<String> = []
    private var isWarmed = false
    /// Bumped every time a completed walk installs entries. A stage-two
    /// enrichment compares it across its suspension to tell "the walk landed
    /// with something new" from "the walk answered nothing".
    private var entriesRevision: UInt64 = 0
    /// The walk currently in flight, if any. Held so a second caller waits on
    /// the same walk instead of starting another, and so a stage-two
    /// enrichment can await exactly the walk stage one kicked off.
    private var scanTask: Task<Void, Never>?
    private var namesTask: Task<Void, Never>?
    /// Set when the install set changed while a walk was already running, so
    /// the result that lands is installed but not trusted as current.
    private var needsRescanAfterCurrentScan = false
    /// App entry id -> raw user aliases, pushed in from
    /// `ThunderstormEntryStore`. Merged into `entries` on every (re)scan so
    /// scoring never touches the store per keystroke.
    private var aliasMap: [String: [String]] = [:]

    func warm() async {
        if let scanTask = refreshIfNeeded() {
            await scanTask.value
        }
    }

    /// Replaces the alias set and re-merges it into the already-warmed entries.
    /// Editing an alias must not pay for a full directory rescan; only the
    /// per-entry alias lists are rebuilt.
    func updateAliases(_ map: [String: [String]]) {
        guard map != aliasMap else { return }
        aliasMap = map
        guard !scanned.isEmpty else { return }
        rebuildEntries()
    }

    /// The application folders changed: the next search walks them again.
    func invalidateScopes() {
        invalidate()
    }

    /// One-off install inventory for the settings pickers. Runs the same
    /// bounded walk the search index warms with, without touching any live
    /// launcher state. Blocking; call off the main thread.
    nonisolated static func installedApplications() -> [ThunderstormIndexedItem] {
        enumerateApplications().apps.map(\.item).sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    /// Marks the index stale — but only when the event could actually have
    /// changed what is installed.
    ///
    /// This is called from every app launch and every app quit on the system,
    /// so rescanning eagerly meant a full multi-directory walk (including a
    /// Launch Services `.localizedNameKey` fetch per bundle) many times an hour
    /// for users who never even open the launcher. Marking stale instead moved
    /// that cost to the next search, which is better but still charges a whole
    /// walk to an event that usually changed nothing at all: this index stores
    /// *bundles*, and running state is resolved per search from
    /// `NSWorkspace.runningApplications`, so launching or quitting an app that
    /// is already indexed and still on disk leaves the install set byte for
    /// byte as it was. That is what the hundreds of ordinary launches and quits
    /// a workday produces.
    ///
    /// What is left after the filter is the two events that do mean something:
    /// a top-level bundle the walk has never seen (a fresh install being opened
    /// for the first time) and an indexed bundle that has since vanished (an
    /// app uninstalled while it was running).
    /// True when it marked the install set as changed, so the callers that
    /// list every application (the launcher's idle listing) rebuild only then.
    @discardableResult
    func invalidateIfInstallSetChanged(forBundlePath bundlePath: String?) async -> Bool {
        // Already stale with no walk in flight: the next search rescans
        // regardless, so there is nothing to learn and nothing to stat.
        guard isWarmed || scanTask != nil else { return false }

        guard let bundlePath else {
            invalidate()
            return true
        }

        guard !Self.isNestedInsideBundle(bundlePath) else { return false }

        guard indexedPaths.contains(bundlePath) else {
            // A bundle outside the application folders (a disk image, a
            // download, a build folder) is one no walk will find, so walking
            // again for it changed nothing, on every launch of it. A new
            // install inside them is also caught as it lands
            // (`applicationFoldersChanged`); this is the fallback.
            guard Self.isInsideApplicationFolders(bundlePath) else { return false }
            invalidate()
            return true
        }

        // Indexed: only its disappearance matters now. `nil` means the check
        // never answered (deadline, or queued behind a walk), and the safe
        // reading of "no answer" is "nothing changed" — an install set is not
        // invalidated on a guess.
        let stillInstalled = await withOffPoolBlockingOperation(
            on: Self.scanQueue,
            deadline: Self.existenceCheckDeadlineSeconds
        ) {
            FileManager.default.fileExists(atPath: bundlePath)
        }
        guard stillInstalled == false else { return false }
        invalidate()
        return true
    }

    private func invalidate() {
        isWarmed = false
        if scanTask != nil {
            needsRescanAfterCurrentScan = true
        }
    }

    /// Walks until the entries describe the application folders as they are
    /// now. A change that lands while a walk runs leaves that walk's result
    /// stale (`needsRescanAfterCurrentScan`), so one more walk follows;
    /// bounded, so a walk that keeps missing its deadline gives up.
    func warmUntilCurrent() async {
        for _ in 0..<3 {
            guard let scanTask = refreshIfNeeded() else { return }
            await scanTask.value
        }
    }

    // MARK: - Folder changes

    /// FSEvents saw changes in these folders (`ThunderstormAppFolderWatcher`).
    /// Marks the index stale and answers true only when the install set may
    /// really have changed: a bundle added, removed or renamed, a folder
    /// holding bundles moved, or an indexed bundle's `Info.plist` rewritten
    /// (an update, or a copy still in progress when the last walk read it).
    /// Anything else (a log file, Finder's .DS_Store, an app writing inside
    /// its own bundle) costs a directory read and never a walk.
    ///
    /// Before this, the index learnt of an install only when the new app was
    /// first launched or the scopes were edited, so a freshly installed app
    /// stayed out of search until something else made the index walk again.
    func applicationFoldersChanged(_ eventPaths: [String], mustRescan: Bool) async -> Bool {
        // Already stale: the caller's walk, or the next search, catches up.
        guard isWarmed || scanTask != nil else { return true }
        // FSEvents dropped events or a watched folder itself moved: no
        // listing can be trusted.
        // Likewise while the first walk is still out: there is nothing yet
        // to compare with.
        guard !mustRescan, !folderListings.isEmpty else {
            invalidate()
            return true
        }

        var folders: [String: FolderListing] = [:]
        var bundles = Set<String>()
        for eventPath in eventPaths {
            let path = Self.standardizedEventPath(eventPath)
            if let bundle = Self.outermostBundle(containing: path) {
                if indexedPaths.contains(bundle) {
                    // Inside an indexed bundle only its Contents folder, where
                    // Info.plist lives, can change what the index knows of it.
                    if path == bundle + "/Contents" { bundles.insert(bundle) }
                } else {
                    // A bundle not indexed yet, most likely still being
                    // copied in: its folder's listing says whether it is new.
                    let parent = (bundle as NSString).deletingLastPathComponent
                    if let listing = folderListings[parent] { folders[parent] = listing }
                }
                continue
            }
            // Folders the walk never looked into (too deep, hidden) cannot
            // hold anything it would index.
            if let listing = folderListings[path] { folders[path] = listing }
        }
        guard !folders.isEmpty || !bundles.isEmpty else { return false }

        let indexed = indexedPaths
        let plistDates = scanned.reduce(into: [String: Date]()) { dates, app in
            if let modified = app.modified { dates[app.item.path] = modified }
        }
        // Constants for the off-pool read: the collected vars cannot cross.
        let changedFolders = folders
        let changedBundles = bundles
        let inspection = await withOffPoolBlockingOperation(
            on: Self.foldersQueue,
            deadline: Self.folderCheckDeadlineSeconds
        ) {
            Self.inspect(folders: changedFolders, bundles: changedBundles, indexedPaths: indexed, plistDates: plistDates)
        }
        // No answer (a wedged mount): one more walk is cheaper than an
        // install that never shows.
        guard let inspection, !inspection.installSetChanged else {
            invalidate()
            return true
        }
        for (path, listing) in inspection.listings {
            folderListings[path] = listing
        }
        return false
    }

    /// Reads the changed folders again and compares them with what the last
    /// walk saw. Blocking; runs on `foldersQueue`.
    nonisolated private static func inspect(
        folders: [String: FolderListing],
        bundles: Set<String>,
        indexedPaths: Set<String>,
        plistDates: [String: Date]
    ) -> FolderInspection {
        let changed = FolderInspection(installSetChanged: true)
        func holdsIndexedBundle(_ folder: String) -> Bool {
            let prefix = folder.hasSuffix("/") ? folder : folder + "/"
            return indexedPaths.contains { $0.hasPrefix(prefix) }
        }

        for bundle in bundles where infoPlistDate(ofBundle: bundle) != plistDates[bundle] {
            return changed
        }

        var inspection = FolderInspection()
        for (path, known) in folders {
            guard let names = listingNames(ofFolder: path, levelsBelow: known.levelsBelow) else {
                // The folder is gone: it mattered only with a bundle in it.
                if holdsIndexedBundle(path) { return changed }
                continue
            }
            // Gone or renamed: a bundle always counts, a folder only with a
            // bundle inside it.
            for name in known.names.subtracting(names) {
                if !name.hasSuffix("/") || holdsIndexedBundle(path + "/" + name) { return changed }
            }
            for name in names.subtracting(known.names) {
                guard name.hasSuffix("/") else { return changed }
                // A new folder: a walk of it alone says whether it brought
                // bundles. Without any, its listings are kept, so a bundle
                // copied into it later is noticed.
                var walk = Walk()
                var seenPaths = Set<String>()
                enumerateBounded(
                    directory: URL(fileURLWithPath: path + "/" + name, isDirectory: true),
                    fileManager: FileManager.default,
                    maxDepth: known.levelsBelow - 1,
                    seenPaths: &seenPaths,
                    walk: &walk
                )
                if !walk.apps.isEmpty { return changed }
                for (folder, listing) in walk.listings {
                    inspection.listings[folder] = listing
                }
            }
            // Still here under the same name: an update rewrites its plist.
            for name in names.intersection(known.names) where !name.hasSuffix("/") {
                let bundle = path + "/" + name
                if indexedPaths.contains(bundle), infoPlistDate(ofBundle: bundle) != plistDates[bundle] {
                    return changed
                }
            }
            inspection.listings[path] = FolderListing(levelsBelow: known.levelsBelow, names: names)
        }
        return inspection
    }

    /// The names `FolderListing` keeps for `path` as it is now, or nil when
    /// it cannot be read.
    nonisolated private static func listingNames(ofFolder path: String, levelsBelow: Int) -> Set<String>? {
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: path, isDirectory: true),
            includingPropertiesForKeys: [.isDirectoryKey, .isHiddenKey, .isSymbolicLinkKey, .isAliasFileKey],
            options: []
        ) else { return nil }
        var names = Set<String>()
        for child in children where !isSkippableHiddenEntry(child) {
            if let name = listingName(of: child, levelsBelowParent: levelsBelow) {
                names.insert(name)
            }
        }
        return names
    }

    /// How a folder's listing names `url`, the same in the walk and in the
    /// change check: a bundle by its name, a folder the walk would go on
    /// into with a trailing slash, anything else not at all.
    nonisolated private static func listingName(of url: URL, levelsBelowParent: Int) -> String? {
        let name = url.lastPathComponent
        if url.pathExtension.lowercased() == "app" { return name }
        // The directory flag comes from the enumerator's prefetch; only a
        // directory asks whether it is a package, which the walk never enters.
        guard levelsBelowParent > 1,
              (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
              (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true else { return nil }
        return name + "/"
    }

    /// When the bundle's `Info.plist` last changed, read fresh: a new `URL`
    /// carries no cached resource values.
    nonisolated private static func infoPlistDate(ofBundle path: String) -> Date? {
        let plistURL = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("Contents/Info.plist")
        return (try? plistURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// FSEvents may name a folder by its Data volume path, with a trailing
    /// slash; the walk names it as the Finder does.
    nonisolated private static func standardizedEventPath(_ eventPath: String) -> String {
        var path = eventPath
        let dataVolume = "/System/Volumes/Data"
        if path.hasPrefix(dataVolume + "/") {
            path.removeFirst(dataVolume.count)
        }
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }

    /// The outermost `.app` the path is, or is inside.
    nonisolated private static func outermostBundle(containing path: String) -> String? {
        let probe = path + "/"
        guard let range = probe.range(of: ".app/", options: .caseInsensitive) else { return nil }
        return String(probe[..<range.upperBound].dropLast())
    }

    /// Whether a bundle at `path` lies where the walk looks: under one of the
    /// application folders and no deeper than that folder's depth.
    nonisolated private static func isInsideApplicationFolders(_ path: String) -> Bool {
        ThunderstormAppScopes.current().contains { scope in
            let root = scope.url.standardizedFileURL.path
            let prefix = root.hasSuffix("/") ? root : root + "/"
            guard path.hasPrefix(prefix) else { return false }
            let levels = path.dropFirst(prefix.count).split(separator: "/").count
            return levels <= scope.depth
        }
    }

    /// Helper bundles nested inside another bundle — Chromium renderers, XPC
    /// services, login items — launch and quit constantly and are never
    /// indexed by the walk (it stops at the outer `.app`). Treating their
    /// launches as install-set changes would rescan on every renderer spawn.
    nonisolated private static func isNestedInsideBundle(_ path: String) -> Bool {
        path.contains(".app/Contents/")
    }

    /// Starts the install walk when the index is cold or stale and hands back
    /// the task to wait on, or `nil` when the resident entries are already
    /// current. Never starts a second walk beside one already running: a burst
    /// of keystrokes coalesces onto the walk the first of them kicked off.
    @discardableResult
    private func refreshIfNeeded() -> Task<Void, Never>? {
        if let scanTask { return scanTask }
        guard !isWarmed else { return nil }

        let task = Task { await self.performScan() }
        scanTask = task
        return task
    }

    /// The install walk, off the cooperative pool. Actor-isolated, but every
    /// blocking part of it happens inside `withOffPoolBlockingOperation`, so
    /// the actor is released for the whole duration.
    private func performScan() async {
        needsRescanAfterCurrentScan = false

        let result = await withOffPoolBlockingOperation(
            on: Self.scanQueue,
            deadline: Self.scanDeadlineSeconds
        ) {
            Self.enumerateApplications()
        }

        scanTask = nil

        // `nil` is "no answer" (the deadline passed, or the caller went away),
        // and an empty walk means the same thing on macOS — `/System/Applications`
        // is never empty. Either way the last known entries are worth more than
        // an authoritative blank, so keep them and stay cold so the next search
        // tries again. A list of folders the user emptied on purpose is the one
        // real blank.
        guard let result, !result.apps.isEmpty || ThunderstormAppScopes.current().isEmpty else { return }

        scanned = result.apps
        folderListings = result.listings
        rebuildEntries()
        indexedPaths = Set(result.apps.lazy.map(\.item.path))
        entriesRevision &+= 1
        // An install-set change that arrived mid-walk describes a Mac this
        // result already predates. Install it anyway — it is fresher than what
        // was there — but stay cold so the next search picks the change up.
        isWarmed = !needsRescanAfterCurrentScan
        needsRescanAfterCurrentScan = false

        readLocalizedNamesIfNeeded()
    }

    /// The second pass: every localized name of every bundle whose names are
    /// not already known for its current plist. Never waited on by a search;
    /// the entries pick the names up when it lands.
    private func readLocalizedNamesIfNeeded() {
        guard namesTask == nil else { return }
        let pending = scanned.filter { app in
            guard let known = localizedNames[app.item.path] else { return true }
            return known.modified != app.modified
        }
        guard !pending.isEmpty else { return }

        namesTask = Task {
            let read = await withOffPoolBlockingOperation(
                on: Self.namesQueue,
                deadline: Self.namesDeadlineSeconds
            ) {
                Self.readLocalizedNames(for: pending)
            }
            await self.adoptLocalizedNames(read)
        }
    }

    private func adoptLocalizedNames(_ read: [String: LocalizedNames]?) {
        namesTask = nil
        guard let read, !read.isEmpty else { return }
        localizedNames.merge(read) { _, new in new }
        rebuildEntries()
        entriesRevision &+= 1
    }

    nonisolated private static func readLocalizedNames(for apps: [ScannedApp]) -> [String: LocalizedNames] {
        var result: [String: LocalizedNames] = [:]
        for app in apps {
            let url = URL(fileURLWithPath: app.item.path, isDirectory: true)
            var primary: [String] = []
            var foreign: [String] = []
            for (language, name) in ThunderstormAppNames.localizedNames(appURL: url) {
                if ThunderstormAppNames.isPrimaryLanguage(language) {
                    primary.append(name)
                    if let latin = ThunderstormAppNames.transliteration(of: name) {
                        primary.append(latin)
                    }
                } else {
                    foreign.append(name)
                }
            }
            result[app.item.path] = LocalizedNames(modified: app.modified, primary: primary, foreign: foreign)
        }
        return result
    }

    /// Composes the searchable entries: what the walk found, the localized
    /// names read since, and the user's aliases.
    private func rebuildEntries() {
        let base = scanned.map { app -> ThunderstormIndexedItem in
            guard let names = localizedNames[app.item.path] else { return app.item }
            var item = app.item
            item.alternativeNames = Self.normalizedNames(
                item.alternativeNames + names.primary.map(ThunderstormStringUtilities.normalized),
                excluding: [item.normalizedTitle]
            )
            item.foreignNames = Self.normalizedNames(
                names.foreign.map(ThunderstormStringUtilities.normalized),
                excluding: Set([item.normalizedTitle] + item.alternativeNames)
            )
            return item
        }
        entries = Self.mergingAliases(aliasMap, into: base)
    }

    /// Ranks the bundles the index already holds and **never waits on the
    /// walk**. A stale app list for one paint is worth far more than a blank
    /// one, and it is what lets the panel show the web, command, integration
    /// and settings catalogs it already has in hand the moment the user types
    /// instead of holding every visible row behind a directory walk.
    /// `refreshedSearch` is the enrichment wave that follows.
    func search(matching query: String, limit: Int) -> [ThunderstormIndexedItem] {
        refreshIfNeeded()
        return rankedEntries(matching: query, limit: limit)
    }

    /// Stage-two counterpart of `search`: waits for the walk that call kicked
    /// off and ranks again against the fresh install set. `nil` means there is
    /// nothing to enrich with — the index was already current, or the walk
    /// answered nothing — so the caller leaves the rows it published alone.
    ///
    /// The wait is a suspension, not a parked thread: the walk itself is on
    /// `scanQueue`, and a superseded keystroke that resumes late has its result
    /// discarded by the caller's generation check.
    func refreshedSearch(matching query: String, limit: Int) async -> [ThunderstormIndexedItem]? {
        let revision = entriesRevision
        guard let scanTask = refreshIfNeeded() else { return nil }

        await scanTask.value

        guard entriesRevision != revision, !Task.isCancelled else { return nil }
        return rankedEntries(matching: query, limit: limit)
    }

    private func rankedEntries(matching query: String, limit: Int) -> [ThunderstormIndexedItem] {
        guard limit > 0, !query.isEmpty else { return [] }

        let normalizedQuery = ThunderstormStringUtilities.normalized(query)
        guard !normalizedQuery.isEmpty else { return [] }

        let tokens = normalizedQuery
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !$0.isEmpty }

        var ranked: [(entry: ThunderstormIndexedItem, score: Int)] = []
        ranked.reserveCapacity(min(entries.count, limit))

        for entry in entries {
            let score = Self.matchScore(entry: entry, normalizedQuery: normalizedQuery, tokens: tokens)
            guard score > 0 else { continue }

            let candidate = (entry: entry, score: score)
            Self.insert(candidate, into: &ranked, limit: limit)
        }

        return ranked.map(\.entry)
    }

    /// The whole install set, sorted by title. The opening list stays
    /// alphabetical: a list that reorders as you use it is unscannable.
    func allApplications() async -> [ThunderstormIndexedItem] {
        let pendingScan = refreshIfNeeded()
        if entries.isEmpty, let pendingScan {
            await pendingScan.value
        }
        return entries
            .filter { $0.kind == .app }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// `boosts` is path-keyed (`ThunderstormUsageStore.fileBoosts()`). It used to
    /// take the store's raw identifier-keyed dictionary and index it by
    /// `entry.path`, which never matched, so the empty-query list was really
    /// just "running apps" — every boost read as zero.
    func topApps(
        limit: Int,
        boosts: ThunderstormPathBoosts,
        runningPaths: Set<String>
    ) async -> [ThunderstormIndexedItem] {
        // The empty-query list IS the panel's whole content, so the one case
        // that waits is the truly empty index — the very first open, before the
        // walk `warmIndex()` started has landed. Waiting there beats painting
        // an empty launcher, and it waits on that same walk rather than
        // starting another. Every later open has entries to show and refreshes
        // behind them.
        let pendingScan = refreshIfNeeded()
        if entries.isEmpty, let pendingScan {
            await pendingScan.value
        }
        guard limit > 0, !entries.isEmpty else { return [] }

        var scored: [(entry: ThunderstormIndexedItem, score: Double)] = entries.compactMap { entry in
            let boost = boosts[entry.path]
            let runningBonus: Double = runningPaths.contains(entry.path) ? 200 : 0
            let total = boost + runningBonus
            guard total > 0 else { return nil }
            return (entry: entry, score: total)
        }

        scored.sort { $0.score > $1.score }
        return Array(scored.prefix(limit).map(\.entry))
    }

    // MARK: - Enumeration

    nonisolated private static func enumerateApplications() -> Walk {
        let fileManager = FileManager.default
        var seenPaths = Set<String>()
        var walk = Walk()
        walk.apps.reserveCapacity(200)

        for scope in ThunderstormAppScopes.current() {
            let directory = scope.url
            guard fileManager.fileExists(atPath: directory.path) else { continue }
            enumerateBounded(
                directory: directory,
                fileManager: fileManager,
                maxDepth: scope.depth,
                seenPaths: &seenPaths,
                walk: &walk
            )
        }

        ThunderstormAppTitleHistory.shared.saveIfNeeded()
        return walk
    }

    /// The walk the depth oracle drives, with the item shape it checks:
    /// `scripts/tests/thunderstorm_app_index_depth_contract.test.mjs` points
    /// it at a temporary tree instead of the real application folders.
    nonisolated static func enumerateBounded(
        directory: URL,
        fileManager: FileManager,
        seenPaths: inout Set<String>,
        results: inout [ThunderstormIndexedItem]
    ) {
        var walk = Walk()
        enumerateBounded(
            directory: directory,
            fileManager: fileManager,
            maxDepth: maxScanDepth,
            seenPaths: &seenPaths,
            walk: &walk
        )
        results.append(contentsOf: walk.apps.map(\.item))
    }

    /// Walks one root directory to a bounded depth, indexing every `.app`
    /// bundle it finds and never descending into a bundle once found
    /// (`.skipsPackageDescendants` plus an explicit `skipDescendants()` call,
    /// belt and suspenders since bundle recognition depends on registered
    /// UTIs). Nested installs (e.g. `/Applications/Vendor/Suite/App.app` or
    /// `~/Applications/Sub/App.app`) reach the fast in-memory path too.
    ///
    /// It also notes what each folder it looked into holds (`FolderListing`),
    /// empty folders included, for the change check FSEvents drives.
    nonisolated private static func enumerateBounded(
        directory: URL,
        fileManager: FileManager,
        maxDepth: Int,
        seenPaths: inout Set<String>,
        walk: inout Walk
    ) {
        func noteListing(_ folder: String, levelsBelow: Int, name: String? = nil) {
            var listing = walk.listings[folder] ?? FolderListing(levelsBelow: levelsBelow, names: [])
            // Two application folders can overlap (/Applications and its
            // Utilities); the deeper look decides.
            listing.levelsBelow = max(listing.levelsBelow, levelsBelow)
            if let name { listing.names.insert(name) }
            walk.listings[folder] = listing
        }
        noteListing(directory.standardizedFileURL.path, levelsBelow: maxDepth)

        // `.skipsHiddenFiles` is deliberately absent. It also hid
        // `/Applications/Safari.app`, which macOS ships as a `UF_HIDDEN` symlink
        // into `/System/Cryptexes/App`, so Safari could never reach this index
        // however many times the user typed it. Hidden entries are filtered
        // explicitly below instead, with the carve-out `ThunderstormSearchIndex`
        // has applied since v13.1.
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .localizedNameKey,
                .isHiddenKey,
                .isSymbolicLinkKey,
                .isAliasFileKey
            ],
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return }

        for case let url as URL in enumerator {
            if walk.apps.count >= maxScanResults { break }

            let level = enumerator.level
            if level > maxDepth {
                enumerator.skipDescendants()
                continue
            }

            if isSkippableHiddenEntry(url) {
                // Dropping the enumerator option must not turn the walk loose
                // inside hidden trees, so a hidden directory loses its
                // descendants exactly as it did before.
                enumerator.skipDescendants()
                continue
            }

            let levelsBelowParent = maxDepth - level + 1
            if let name = listingName(of: url, levelsBelowParent: levelsBelowParent) {
                noteListing(
                    url.deletingLastPathComponent().standardizedFileURL.path,
                    levelsBelow: levelsBelowParent,
                    name: name
                )
                if name.hasSuffix("/") {
                    // A folder the walk goes on into, listed even while empty.
                    noteListing(url.standardizedFileURL.path, levelsBelow: levelsBelowParent - 1)
                }
            }

            guard url.pathExtension.lowercased() == "app" else { continue }

            // Found a bundle: index it and never look inside it.
            enumerator.skipDescendants()

            if let app = makeApp(for: url, seenPaths: &seenPaths) {
                walk.apps.append(app)
            }
        }
    }

    /// The hidden-entry filter the enumerator no longer performs. Application
    /// bundles and links to them stay visible, which is what lets the
    /// `UF_HIDDEN` `/Applications/Safari.app` symlink be indexed; everything
    /// else that is hidden is dropped along with its descendants.
    ///
    /// The resource values are read from the enumerator's own URL rather than a
    /// standardized copy, so they come back from the batch the enumerator
    /// already prefetched instead of costing a fresh stat per entry.
    nonisolated static func isSkippableHiddenEntry(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(
            forKeys: [.isHiddenKey, .isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey]
        ) else { return false }
        guard values.isHidden == true else { return false }

        return !ThunderstormApplicationVisibility.isVisibleApplication(url: url, values: values)
    }

    /// One bundle: its title in the Mac's language (the name Finder shows),
    /// and every other name it answers to that its `Info.plist` and this
    /// Mac's memory know of. `url` is the enumerator's own, whose prefetched
    /// localized name a standardized copy would not carry.
    nonisolated private static func makeApp(
        for url: URL,
        seenPaths: inout Set<String>
    ) -> ScannedApp? {
        let standardized = url.standardizedFileURL
        let path = standardized.path
        guard seenPaths.insert(path).inserted else { return nil }
        guard !standardized.lastPathComponent.hasPrefix(".") else { return nil }

        let fileName = ThunderstormAppNames.cleaned(standardized.deletingPathExtension().lastPathComponent)
        let localizedName = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName
            .map(ThunderstormAppNames.cleaned)
        let title = (localizedName?.isEmpty == false ? localizedName : nil) ?? fileName

        let info = ThunderstormAppNames.readBundleInfo(appURL: standardized)
        ThunderstormAppIdentity.shared.record(path: path, bundleIdentifier: info.bundleIdentifier)

        var names = [fileName]
        if let displayName = info.displayName { names.append(ThunderstormAppNames.cleaned(displayName)) }
        if let bundleName = info.bundleName { names.append(ThunderstormAppNames.cleaned(bundleName)) }
        if let bundleIdentifier = info.bundleIdentifier {
            names += ThunderstormAppNames.knownFormerNames(bundleIdentifier: bundleIdentifier)
            names += ThunderstormAppTitleHistory.shared.formerNames(bundleIdentifier: bundleIdentifier, currentTitle: title)
        }
        for name in [title] + names {
            if let latin = ThunderstormAppNames.transliteration(of: name) { names.append(latin) }
        }

        let normalizedTitle = ThunderstormStringUtilities.normalized(title)
        let item = ThunderstormIndexedItem(
            path: path,
            title: title,
            kind: .app,
            normalizedTitle: normalizedTitle,
            normalizedStem: normalizedTitle,
            normalizedPath: ThunderstormStringUtilities.normalized(path),
            entryID: ThunderstormEntryID.app(path: path, bundleIdentifier: info.bundleIdentifier),
            bundleIdentifier: info.bundleIdentifier,
            alternativeNames: normalizedNames(names.map(ThunderstormStringUtilities.normalized), excluding: [normalizedTitle]),
            initials: ThunderstormFuzzyMatch.boundaryInitials(title)
        )
        return ScannedApp(item: item, modified: info.modified)
    }

    /// Unique, non-empty, and not already the title.
    nonisolated private static func normalizedNames(_ names: [String], excluding excluded: Set<String>) -> [String] {
        var seen = excluded
        return names.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    // MARK: - Scoring

    /// Rebuilds each entry's `normalizedAliases` from `map` (entry-id keyed,
    /// raw alias strings). Entries without aliases pass through untouched, so
    /// an empty map costs one guard and zero allocations.
    nonisolated static func mergingAliases(
        _ map: [String: [String]],
        into items: [ThunderstormIndexedItem]
    ) -> [ThunderstormIndexedItem] {
        guard !map.isEmpty else { return items }

        return items.map { item in
            guard let entryID = item.entryID, let rawAliases = map[entryID], !rawAliases.isEmpty else { return item }

            var seen = Set<String>()
            let normalized = rawAliases.compactMap { raw -> String? in
                let candidate = ThunderstormStringUtilities.normalized(raw)
                guard !candidate.isEmpty, seen.insert(candidate).inserted else { return nil }
                return candidate
            }
            guard !normalized.isEmpty else { return item }

            var merged = item
            merged.normalizedAliases = normalized
            return merged
        }
    }

    /// A name in another language counts for this much of the same match on
    /// the title, and only from its start: "kal" may find Calculator by its
    /// Indonesian name, below every app whose own name starts with "kal".
    nonisolated private static let foreignNameWeight = 0.6

    nonisolated private static func matchScore(
        entry: ThunderstormIndexedItem,
        normalizedQuery: String,
        tokens: [String]
    ) -> Int {
        // Every name competes on the same tiers as the real one: an exact
        // alias hit IS an exact name hit to the user who defined it. Taking
        // the best (rather than summing) keeps a match from scoring twice for
        // saying the same thing twice.
        var best = tierScore(entry.normalizedTitle, normalizedQuery: normalizedQuery, tokens: tokens)
        // Initials of CamelCase humps as well as words ("gb" for GarageBand),
        // in the initials tier.
        if best == 0, ThunderstormFuzzyMatch.initialsMatch(initials: entry.initials, query: normalizedQuery) {
            best = 2500
        }
        for name in entry.alternativeNames {
            best = max(best, tierScore(name, normalizedQuery: normalizedQuery, tokens: tokens))
        }
        for alias in entry.normalizedAliases {
            best = max(best, aliasTierScore(alias, normalizedQuery: normalizedQuery, tokens: tokens))
        }
        for name in entry.foreignNames {
            var score = 0
            if name == normalizedQuery { score += 3000 }
            if name.hasPrefix(normalizedQuery) {
                score += 2200
            } else if ThunderstormStringUtilities.containsWordPrefix(name, query: normalizedQuery) {
                score += 1600
            }
            best = max(best, Int(Double(score) * foreignNameWeight))
        }
        // The bundle identifier, only as typed: "com.apple.safari", or the
        // start of one with its dots ("com.apple.saf").
        if normalizedQuery.contains("."), let bundleIdentifier = entry.bundleIdentifier {
            let identifier = bundleIdentifier.lowercased()
            if identifier == normalizedQuery {
                best = max(best, 3000)
            } else if identifier.hasPrefix(normalizedQuery) {
                best = max(best, 2200)
            }
        }
        guard best == 0 else { return best }

        // Nothing named it: a typo, then scattered letters, both below every
        // real match.
        if ThunderstormFuzzyMatch.isOneTypoMatch(entry.normalizedTitle, query: normalizedQuery)
            || entry.alternativeNames.contains(where: { ThunderstormFuzzyMatch.isOneTypoMatch($0, query: normalizedQuery) }) {
            return 500
        }
        if ThunderstormFuzzyMatch.isScatteredMatch(entry.normalizedTitle, query: normalizedQuery) {
            return 200
        }
        return 0
    }

    /// The shared relevance tiers for one candidate name against the query.
    nonisolated private static func tierScore(
        _ value: String,
        normalizedQuery: String,
        tokens: [String]
    ) -> Int {
        var score = 0

        if value == normalizedQuery {
            score += 3000
        }
        if value.hasPrefix(normalizedQuery) {
            score += 2200
        }
        if ThunderstormStringUtilities.containsWordPrefix(value, query: normalizedQuery) {
            score += 1600
        }
        if value.contains(normalizedQuery) {
            score += 900
        }
        // "vsc" for Visual Studio Code: the word-prefix tier (1600 + 900), and
        // only when the query is not already in the name.
        if !value.contains(normalizedQuery),
           ThunderstormStringUtilities.initialsMatch(value, query: normalizedQuery) {
            score += 2500
        }

        for token in tokens where token != normalizedQuery {
            if value.contains(token) {
                score += 120
            }
        }

        return score
    }

    /// An alias meets a query on the name tiers, but never by initials or
    /// scattered letters: an alias is typed as written.
    nonisolated private static func aliasTierScore(
        _ alias: String,
        normalizedQuery: String,
        tokens: [String]
    ) -> Int {
        var score = 0
        if alias == normalizedQuery { score += 3000 }
        if alias.hasPrefix(normalizedQuery) { score += 2200 }
        if ThunderstormStringUtilities.containsWordPrefix(alias, query: normalizedQuery) { score += 1600 }
        if alias.contains(normalizedQuery) { score += 900 }
        for token in tokens where token != normalizedQuery {
            if alias.contains(token) { score += 120 }
        }
        return score
    }

    nonisolated private static func insert(
        _ candidate: (entry: ThunderstormIndexedItem, score: Int),
        into ranked: inout [(entry: ThunderstormIndexedItem, score: Int)],
        limit: Int
    ) {
        if ranked.count >= limit,
           candidate.score <= ranked[ranked.count - 1].score {
            return
        }

        var lo = 0
        var hi = ranked.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if candidate.score > ranked[mid].score {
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
}

// MARK: - Watching the application folders

/// FSEvents on the application folders (`ThunderstormAppScopes`), handing
/// each batch of changed folders to `handler` on a queue of its own. The
/// index decides whether a batch matters
/// (`ThunderstormAppIndex.applicationFoldersChanged`).
///
/// Folder-level events, not one per file, coalesced by FSEvents over half a
/// second: copying a large app in is a handful of batches, and nothing runs
/// while the folders are quiet. No polling.
///
/// Started and stopped on the main thread by its owner
/// (`ThunderstormSearchService`).
final class ThunderstormAppFolderWatcher {
    typealias Handler = @Sendable (_ folders: [String], _ mustRescan: Bool) -> Void

    /// What the callback reaches through the stream's `info` pointer. The
    /// watcher holds it while the stream runs and the teardown until the
    /// stream is gone, so the callback never reaches a freed object.
    private final class Context: @unchecked Sendable {
        let handler: Handler

        init(handler: @escaping Handler) {
            self.handler = handler
        }
    }

    /// Runs on the stream's own queue, after every callback already queued
    /// there, and no callback follows an invalidated stream.
    private final class Teardown: @unchecked Sendable {
        let stream: FSEventStreamRef
        let context: Context

        init(stream: FSEventStreamRef, context: Context) {
            self.stream = stream
            self.context = context
        }

        func run() {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    private static let latencySeconds: CFTimeInterval = 0.5

    private let roots: [String]
    private let context: Context
    private let queue = DispatchQueue(label: "app.getdroppy.thunderstorm.appfolders", qos: .utility)
    private var stream: FSEventStreamRef?

    init(roots: [String], handler: @escaping Handler) {
        var seen = Set<String>()
        self.roots = roots.filter { seen.insert($0).inserted }
        self.context = Context(handler: handler)
    }

    deinit {
        stop()
    }

    func start() {
        guard stream == nil, !roots.isEmpty else { return }
        var streamContext = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(context).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, eventCount, eventPaths, eventFlags, _ in
            guard let info else { return }
            let context = Unmanaged<Context>.fromOpaque(info).takeUnretainedValue()
            let paths = UnsafeRawPointer(eventPaths).assumingMemoryBound(to: UnsafePointer<CChar>?.self)
            // Events were dropped, or a watched folder itself was created,
            // moved or deleted: the index walks again rather than guess.
            let rescanFlags = UInt32(
                kFSEventStreamEventFlagMustScanSubDirs
                    | kFSEventStreamEventFlagUserDropped
                    | kFSEventStreamEventFlagKernelDropped
                    | kFSEventStreamEventFlagRootChanged
            )
            var folders: [String] = []
            folders.reserveCapacity(eventCount)
            var mustRescan = false
            for index in 0..<eventCount {
                if eventFlags[index] & rescanFlags != 0 { mustRescan = true }
                if let path = paths[index] { folders.append(String(cString: path)) }
            }
            context.handler(folders, mustRescan)
        }
        // The roots too, so a folder that appears later (~/Applications) or
        // is moved is noticed.
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &streamContext,
            roots as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            Self.latencySeconds,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot)
        ) else { return }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return
        }
        stream = created
    }

    func stop() {
        guard let stream else { return }
        self.stream = nil
        let teardown = Teardown(stream: stream, context: context)
        queue.async { teardown.run() }
    }
}
