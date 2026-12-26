import DroppyKit
import AppKit
import Foundation

/// Shorthand for the canonical usage-store key vocabulary. Boost lookups and
/// `ThunderstormSearchResult.id` are built from the same functions so they
/// cannot drift apart the way they had.
private typealias UsageKey = ThunderstormSearchResult.UsageIdentifier

/// Parses localized command templates around a runtime object without assuming
/// that the verb comes first or that either side is separated by whitespace.
/// Translators can place the `%@` object before or after the command phrase;
/// the extracted app, disk, URL, or query always comes back verbatim.
enum ThunderstormLocalizedIntentParsing {
    static let objectMarker = "\u{F8FF}droppy-command-object\u{F8FF}"

    struct CommandPattern {
        let prefix: String
        let suffix: String

        init(localizedTemplate: String) {
            guard let markerRange = localizedTemplate.range(of: objectMarker) else {
                preconditionFailure("Localized command template must contain one object marker")
            }
            precondition(
                localizedTemplate.range(
                    of: objectMarker,
                    range: markerRange.upperBound..<localizedTemplate.endIndex
                ) == nil,
                "Localized command template must contain one object marker"
            )
            prefix = localizedTemplate[..<markerRange.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            suffix = localizedTemplate[markerRange.upperBound...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func object(in input: String) -> String? {
            let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.isEmpty == false else { return nil }

            var objectStart = trimmed.startIndex
            if prefix.isEmpty == false {
                guard let prefixRange = trimmed.range(
                    of: prefix,
                    options: [.anchored, .caseInsensitive, .diacriticInsensitive],
                    locale: .autoupdatingCurrent
                ) else { return nil }
                objectStart = prefixRange.upperBound

                if objectStart < trimmed.endIndex,
                   trimmed[objectStart].isWhitespace == false,
                   needsLatinSeparator(between: prefix.last, and: trimmed[objectStart]) {
                    return nil
                }
            }

            var objectEnd = trimmed.endIndex
            if suffix.isEmpty == false {
                guard let suffixRange = trimmed.range(
                    of: suffix,
                    options: [.backwards, .caseInsensitive, .diacriticInsensitive],
                    locale: .autoupdatingCurrent
                ), suffixRange.upperBound == trimmed.endIndex,
                suffixRange.lowerBound >= objectStart else {
                    return nil
                }
                objectEnd = suffixRange.lowerBound

                if objectEnd > objectStart {
                    let precedingIndex = trimmed.index(before: objectEnd)
                    if trimmed[precedingIndex].isWhitespace == false,
                       needsLatinSeparator(between: trimmed[precedingIndex], and: suffix.first) {
                        return nil
                    }
                }
            }

            let object = trimmed[objectStart..<objectEnd]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return object.isEmpty ? nil : object
        }
    }

    static func object(
        in input: String,
        matching patterns: [CommandPattern],
        orLeadingAny aliases: [String]
    ) -> String? {
        for pattern in patterns {
            if let object = pattern.object(in: input) {
                return object
            }
        }

        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for alias in aliases.sorted(by: { $0.count > $1.count }) {
            guard let aliasRange = trimmed.range(
                of: alias,
                options: [.anchored, .caseInsensitive, .diacriticInsensitive],
                locale: .autoupdatingCurrent
            ) else { continue }

            let remainder = trimmed[aliasRange.upperBound...]
            if let first = remainder.first,
               first.isWhitespace == false,
               needsLatinSeparator(between: alias.last, and: first) {
                continue
            }
            return remainder.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    static func hasLeadingAlias(_ alias: String, in input: String) -> Bool {
        guard let aliasRange = input.range(
            of: alias,
            options: [.anchored, .caseInsensitive, .diacriticInsensitive],
            locale: .autoupdatingCurrent
        ) else { return false }

        let remainder = input[aliasRange.upperBound...]
        guard let first = remainder.first else { return true }
        return first.isWhitespace || needsLatinSeparator(between: alias.last, and: first) == false
    }

    private static func needsLatinSeparator(between lhs: Character?, and rhs: Character?) -> Bool {
        guard let lhs, let rhs else { return false }
        return isASCIIWordCharacter(lhs) && isASCIIWordCharacter(rhs)
    }

    private static func isASCIIWordCharacter(_ character: Character) -> Bool {
        (character.isLetter || character.isNumber)
            && character.unicodeScalars.allSatisfy { $0.value < 128 }
    }
}

@MainActor
final class ThunderstormSearchService: NSObject {
    private static let suspendDelayNanoseconds: UInt64 = 90_000_000_000

    private struct QueryContext: Sendable {
        let trimmed: String
        let normalized: String
        let tokens: [String]

        var isEmpty: Bool {
            trimmed.isEmpty
        }
    }

    private let searchIndex = ThunderstormSearchIndex()
    private let pathIndex = ThunderstormPathIndex.shared
    private let appIndex = ThunderstormAppIndex()
    private let usageStore = ThunderstormUsageStore.shared
    private let entryStore = ThunderstormEntryStore.shared
    private let commandCatalog = ThunderstormCommandCatalog.shared
    private let integrationCatalog = ThunderstormIntegrationCatalog.shared
    private let dropletContentSearch = ThunderstormDropletContentSearch.shared
    private let utilityIntentEngine = ThunderstormUtilityIntentEngine.shared
    private let webIntentEngine = ThunderstormWebIntentEngine.shared
    private lazy var quitTriggers = localizedAliases(["quit"])
    private lazy var ejectTriggers = localizedAliases(["eject"])
    private lazy var uninstallTriggers = localizedAliases(["uninstall"])
    private lazy var quitPatterns = [
        ThunderstormLocalizedIntentParsing.CommandPattern(
            localizedTemplate: String(
                localized: "Quit \(ThunderstormLocalizedIntentParsing.objectMarker)",
                comment: "Thunderstorm command pattern. The placeholder is the app to quit."
            )
        )
    ]
    private lazy var ejectPatterns = [
        ThunderstormLocalizedIntentParsing.CommandPattern(
            localizedTemplate: String(
                localized: "Eject \(ThunderstormLocalizedIntentParsing.objectMarker)",
                comment: "Thunderstorm command pattern. The placeholder is the disk to eject."
            )
        )
    ]
    private lazy var uninstallPatterns = [
        ThunderstormLocalizedIntentParsing.CommandPattern(
            localizedTemplate: String(
                localized: "Uninstall \(ThunderstormLocalizedIntentParsing.objectMarker)",
                comment: "Thunderstorm command pattern. The placeholder is the app to uninstall."
            )
        )
    ]
    private lazy var quitAllTokens = localizedAliases(["all", "all apps", "all applications"])
    private lazy var ejectAllTokens = localizedAliases(["all", "all disks", "all drives", "all volumes"])
    private var suspendTask: Task<Void, Never>?
    private var appLaunchObserver: NSObjectProtocol?
    private var appTerminateObserver: NSObjectProtocol?
    private var aliasChangeObserver: NSObjectProtocol?
    private var scopesChangeObserver: NSObjectProtocol?
    /// FSEvents on the application folders, so an install or a removal
    /// reaches the app index as it lands.
    private var appFolderWatcher: ThunderstormAppFolderWatcher?
    /// The walk after an install-set change, waiting for the change to settle.
    private var installSetRefreshTask: Task<Void, Never>?
    /// How long an install-set change waits for more of itself (a large app
    /// still being copied in) before the walk.
    private static let installSetSettleNanoseconds: UInt64 = 400_000_000
    /// Told when an application is installed or removed, once the app index
    /// already lists the change (the launcher's idle listing lists every
    /// application, and is rebuilt on this rather than on every open).
    var onApplicationsChanged: (@MainActor () -> Void)?

    override init() {
        super.init()
        warmIndex()
        installAppChangeObservers()
        installAliasChangeObserver()
        installScopesChangeObserver()
        watchApplicationFolders()
    }

    // installAppChangeObservers stores block-based observer tokens. The deinit
    // never removed them, so each ClipboardWindowController teardown
    // (searchModel = nil) leaked two NSWorkspace observers and the closures
    // that captured the search service.
    //
    // Thread-bound isolation rather than `MainActor.assumeIsolated`, which asks
    // the runtime whether the current executor is the main one — in a raw ARC
    // release that bookkeeping can hold a stale reference and segfault on
    // macOS 27. `isolated deinit` is NOT the alternative: disassembly shows it
    // emits the same `swift_task_isCurrentExecutor` call as a checked
    // assertion rather than scheduling onto the actor.
    deinit {
        withMainThreadIsolation {
            suspendTask?.cancel()
            installSetRefreshTask?.cancel()
            appFolderWatcher?.stop()
            let center = NSWorkspace.shared.notificationCenter
            if let appLaunchObserver { center.removeObserver(appLaunchObserver) }
            if let appTerminateObserver { center.removeObserver(appTerminateObserver) }
            if let aliasChangeObserver { NotificationCenter.default.removeObserver(aliasChangeObserver) }
            if let scopesChangeObserver { NotificationCenter.default.removeObserver(scopesChangeObserver) }
        }
    }

    func cancel() {
        // Search tasks are cancelled at the model layer.
    }

    func warmIndex() {
        suspendTask?.cancel()
        suspendTask = nil

        utilityIntentEngine.warm()
        MacSystemSettingsCatalog.warmIfNeeded()
        pushAliasesIntoIndex()

        // Boosted destinations get deleted, renamed and moved like any other
        // file. Re-check them here, once per warm-up and off the main thread,
        // so scoring can read a cached answer instead of stating per keystroke.
        usageStore.refreshMissingPathsIfNeeded()

        Task(priority: .utility) { [searchIndex, pathIndex, appIndex] in
            // Path index first: the in-memory file corpus is what makes
            // keystrokes feel instant. Apps and Spotlight scopes warm beside it.
            async let pathWarm: Void = pathIndex.warm()
            async let appWarm: Void = appIndex.warm()
            async let spotlightWarm: Void = searchIndex.warm()
            _ = await (pathWarm, appWarm, spotlightWarm)
        }
    }

    /// The launcher is opening: keep everything it may search loaded. The
    /// rest of the warm-up waits for the panel to arrive (`warmIndex`).
    func cancelSuspension() {
        suspendTask?.cancel()
        suspendTask = nil
    }

    func suspend() {
        suspendTask?.cancel()

        suspendTask = Task(priority: .utility) { [searchIndex] in
            try? await Task.sleep(nanoseconds: Self.suspendDelayNanoseconds)
            guard !Task.isCancelled else { return }
            // Drop the Spotlight query cache only. The in-memory path index
            // stays resident so the next open still answers files from RAM —
            // unloading it forced every idle reopen back onto MDQuery.
            await searchIndex.unload()
        }
    }

    /// Returns top recently-used apps for display when the query is empty.
    /// Every installed application, alphabetically, for the launcher's idle
    /// listing. Waits for the first index walk the same way `topApps` does,
    /// since an empty launcher is worse than a short wait on the first open.
    ///
    /// The rows are made off the main thread: one per installed application
    /// (often several hundred), each with a path to shorten.
    func allApplications() async -> [ThunderstormSearchResult] {
        let runningPaths = runningApplicationPaths()
        let items = await appIndex.allApplications()
        return await Task.detached(priority: .userInitiated) {
            items.map { item in
                ThunderstormSearchResult(
                    kind: .app,
                    title: item.title,
                    subtitle: Self.compactPath(URL(fileURLWithPath: item.path).deletingLastPathComponent()),
                    detail: item.path,
                    url: URL(fileURLWithPath: item.path),
                    command: nil,
                    commandID: nil,
                    quitBundleIdentifier: nil,
                    score: 0,
                    isRunning: runningPaths.contains(item.path),
                    symbolName: nil,
                    integrationID: nil,
                    settingsSearchEntryID: nil
                )
            }
        }.value
    }

    func topApps(limit: Int) async -> [ThunderstormSearchResult] {
        let runningPaths = runningApplicationPaths()

        // Pre-compute boosts on the main actor. The app index will combine these
        // with running-state bonuses to rank the top results.
        let boosts = usageStore.fileBoosts()

        let items = await appIndex.topApps(limit: limit, boosts: boosts, runningPaths: runningPaths)
        return items.map { item in
            let isRunning = runningPaths.contains(item.path)
            return ThunderstormSearchResult(
                kind: .app,
                title: item.title,
                subtitle: compactPath(URL(fileURLWithPath: item.path).deletingLastPathComponent()),
                detail: item.path,
                url: URL(fileURLWithPath: item.path),
                command: nil,
                commandID: nil,
                quitBundleIdentifier: nil,
                score: 0,
                isRunning: isRunning,
                symbolName: nil,
                integrationID: nil,
                settingsSearchEntryID: nil
            )
        }
    }

    /// Bundle path of every running application.
    ///
    /// Read at three call sites, all on the main actor and all hot: every
    /// keystroke of a search, every folder navigation, and the idle listing.
    /// Rebuilding it walked every process and asked each for its bundle URL,
    /// a Launch Services round trip, and every app launching or quitting
    /// threw the answer away. `ThunderstormRunningApps` walks once and keeps
    /// the set current as applications start and quit.
    private func runningApplicationPaths() -> Set<String> {
        ThunderstormRunningApps.shared.paths
    }

    private func installAppChangeObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let invalidateBlock: @Sendable (Notification) -> Void = { [weak self] notification in
            // Read the bundle here, on the notification's own main queue, and
            // carry only its path across the hop: the index decides from that
            // whether anything about the *installed* set actually changed, so
            // an ordinary app switch no longer costs a 4000-bundle walk.
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication
            let bundlePath = application?.bundleURL?.standardizedFileURL.path
            Task { @MainActor [weak self] in
                guard let self else { return }
                let appIndex = self.appIndex
                Task(priority: .utility) { @MainActor [weak self] in
                    // Only an install or a removal changes what the idle
                    // listing lists; a running app's dot follows by itself
                    // (`ThunderstormRunningApps`).
                    guard await appIndex.invalidateIfInstallSetChanged(forBundlePath: bundlePath) else { return }
                    self?.installSetDidChange()
                }
            }
        }

        appLaunchObserver = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main,
            using: invalidateBlock
        )
        appTerminateObserver = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main,
            using: invalidateBlock
        )
    }

    /// Alias edits land here: snapshot the store once on the main actor and
    /// hand the map to the app index, which re-merges its warmed entries
    /// without a directory rescan.
    private func installAliasChangeObserver() {
        aliasChangeObserver = NotificationCenter.default.addObserver(
            forName: ThunderstormEntryStore.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pushAliasesIntoIndex()
            }
        }
    }

    private func pushAliasesIntoIndex() {
        let map = entryStore.appAliasMap()
        Task(priority: .utility) { [appIndex] in
            await appIndex.updateAliases(map)
        }
    }

    /// The application folders changed on the Search results page: walk
    /// them again on the next search, and warm right away so the idle
    /// listing does not wait for it.
    private func installScopesChangeObserver() {
        scopesChangeObserver = NotificationCenter.default.addObserver(
            forName: ThunderstormAppScopes.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let appIndex = self.appIndex
                // The watch follows the folders.
                self.watchApplicationFolders()
                Task(priority: .utility) {
                    await appIndex.invalidateScopes()
                    await appIndex.warm()
                }
            }
        }
    }

    /// Watches the application folders (`ThunderstormAppFolderWatcher`):
    /// an app dragged into /Applications, installed by a package or the App
    /// Store, moved there from Downloads, removed or renamed reaches the app
    /// index within about a second. The index used to learn of an install
    /// only when the new app was first launched, so a fresh install stayed
    /// out of search, and out of the idle listing, until then.
    private func watchApplicationFolders() {
        appFolderWatcher?.stop()
        let roots = ThunderstormAppScopes.current().map { $0.url.standardizedFileURL.path }
        let watcher = ThunderstormAppFolderWatcher(roots: roots) { [weak self] folders, mustRescan in
            Task { @MainActor [weak self] in
                self?.applicationFoldersChanged(folders, mustRescan: mustRescan)
            }
        }
        watcher.start()
        appFolderWatcher = watcher
    }

    private func applicationFoldersChanged(_ folders: [String], mustRescan: Bool) {
        let appIndex = self.appIndex
        Task(priority: .utility) { @MainActor [weak self] in
            // The index marks itself stale only when the change can alter
            // what is installed; a search typed meanwhile walks on its own
            // (`refreshedSearch`).
            guard await appIndex.applicationFoldersChanged(folders, mustRescan: mustRescan) else { return }
            self?.installSetDidChange()
        }
    }

    /// The install set changed. The idle listing reads the index as it is,
    /// so it is told only after the walk, once settled: told before it, it
    /// was rebuilt from the old list and then kept as current. An owner that
    /// lists no applications (a droplet launcher's file search) leaves the
    /// walk to its next search.
    private func installSetDidChange() {
        guard onApplicationsChanged != nil else { return }
        installSetRefreshTask?.cancel()
        let appIndex = self.appIndex
        installSetRefreshTask = Task(priority: .utility) { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.installSetSettleNanoseconds)
            guard !Task.isCancelled else { return }
            await appIndex.warmUntilCurrent()
            guard !Task.isCancelled, let self else { return }
            self.installSetRefreshTask = nil
            self.onApplicationsChanged?()
        }
    }

    /// Global search. When `onEarlyResults` is provided, results publish in
    /// stages so the panel can unfold on the first in-memory hits
    /// and only enrich afterward:
    /// 1. sync catalogs + apps (near-instant)
    /// 2. + path index + utility (still RAM / cheap)
    /// 3. final merge with Spotlight MDQuery
    func searchGlobally(
        text: String,
        onEarlyResults: (@MainActor ([ThunderstormSearchResult]) -> Void)? = nil
    ) async -> [ThunderstormSearchResult] {
        // What the user switched off on Thunderstorm's settings page. Each
        // source below is filtered as it is produced, and a source switched
        // off as a whole is not run at all.
        let sources = ThunderstormSearchSources.shared

        // "quit", "eject" and "uninstall" are the Mac's own commands: with
        // those switched off the words search like any other text.
        // Each also has its own switch on the Search results page.
        if sources.isEnabled(.commands) {
            if isKeywordCommandShown(.quitApps), let quitResults = quitResults(for: text) {
                return quitResults
            }

            if isKeywordCommandShown(.ejectDisks), let ejectResults = ejectResults(for: text) {
                return ejectResults
            }

            if isKeywordCommandShown(.uninstallApps), let uninstallResults = uninstallResults(for: text) {
                return uninstallResults
            }
        }

        let queryContext = makeQueryContext(for: text)
        guard !Task.isCancelled else { return [] }
        let learnedBoosts = usageStore.queryPickBoosts(for: queryContext.normalized)
        // Hidden entries leave, aliases lift theirs (`ThunderstormEntryStore`).
        let entryPass = makeEntryPass(for: text, normalizedQuery: queryContext.normalized, sources: sources)
        // What the Search results page leaves out of file results.
        let exclusions = ThunderstormFileExclusions.matcher()

        // Snapshot running apps once, before the async gap.
        let runningApplicationPaths = self.runningApplicationPaths()
        guard !Task.isCancelled else { return [] }

        // Droplet content is stage-1 material but not synchronous material: it
        // reads the full text of every note, OCR result and clipboard entry.
        // The call snapshots those stores on the main actor and folds and
        // scores them on a detached task, so only the snapshot is ever charged
        // to the keystroke. It runs alongside the app and path index tasks
        // below and is awaited before the first paint.
        async let dropletContentTask = dropletContentSearch.search(matching: text, usageStore: usageStore)

        // Synchronous catalogs — paint these with apps before anything heavier.
        let commandResults = sources.filter(commandCatalog.searchResults(matching: text, usageStore: usageStore))
        let integrationResults = sources.filter(integrationCatalog.searchResults(matching: text, usageStore: usageStore))
        let webSearchResults = sources.isEnabled(.web)
            ? webIntentEngine.searchResults(for: text, usageStore: usageStore)
            : ThunderstormWebIntentEngine.SearchOutput(priorityResults: [], trailingResults: [])
        // System Settings pages, when their search forms are built: the
        // warm-up builds them off the main thread at launch and on every
        // open. A search that comes before that build has finished does not
        // wait for it here (that froze the first keystroke after launch); its
        // pages join the path wave below.
        let builtSystemSettingsMatches = MacSystemSettingsCatalog.matchesIfBuilt(matching: text)
        var systemSettingsResults = builtSystemSettingsMatches.map {
            systemSettingsRows(for: $0, sources: sources)
        } ?? []

        let reservedTrailingSlots = min(3, webSearchResults.trailingResults.count)

        // Kick the three async sources together. Apps are the fastest
        // in-memory hit; path index is a RAM scan; utility may hit
        // network (currency) so it must not gate the first paint.
        let pathBoosts = usageStore.fileBoosts()
        async let utilityTask = utilityResults(for: text, isEnabled: sources.isEnabled(.calculator))
        // The install walk is an enrichment wave, never a gate on the first
        // paint. `appIndex.search` ranks the bundles the index already holds
        // and returns without touching the filesystem; `refreshedSearch` waits
        // for the off-pool walk that call kicks off when the set went stale and
        // answers again once fresher entries land, merged in below beside the
        // path and Spotlight stages. Before this, one app launching anywhere on
        // the system marked the index stale, and the next keystroke held *every*
        // visible row — the web, command, integration and settings catalogs
        // already in hand — behind a six-root walk of up to 4000 bundles.
        async let appRefreshTask = appIndex.refreshedSearch(matching: text, limit: 40)
        async let pathItemsTask = pathIndex.search(matching: text, limit: 180, boosts: pathBoosts)

        let dropletContentResults = await dropletContentTask
        let appItems = await appIndex.search(matching: text, limit: 40)
        guard !Task.isCancelled else { return [] }
        var appResults = sources.filter(appItems.map { item in
            makeResult(
                from: item,
                queryContext: queryContext,
                runningApplicationPaths: runningApplicationPaths
            )
        })

        // Stage 1: catalogs + apps + droplet items — unfold the panel on something real ASAP.
        let stageOne = trimmedMergedResults(
            priority: webSearchResults.priorityResults
                + commandResults
                + integrationResults
                + dropletContentResults
                + systemSettingsResults
                + appResults,
            trailing: webSearchResults.trailingResults,
            reservedTrailingSlots: reservedTrailingSlots,
            learnedBoosts: learnedBoosts,
            entryPass: entryPass
        )
        if let onEarlyResults, !stageOne.isEmpty {
            onEarlyResults(stageOne)
        }

        // Path index next — do not wait on utility (currency rates can stall
        // for seconds and would delay in-memory file hits).
        let pathItems = await pathItemsTask
        guard !Task.isCancelled else { return stageOne }

        // A search that came before the System Settings build gets its pages
        // here, in this wave, once the build finishes. Only the first
        // searches after launch ever wait for it, with stage 1 already on
        // screen, and the build runs off the main thread meanwhile.
        if builtSystemSettingsMatches == nil {
            let lateSystemSettingsMatches = await MacSystemSettingsCatalog.matches(matching: text)
            guard !Task.isCancelled else { return stageOne }
            systemSettingsResults = systemSettingsRows(for: lateSystemSettingsMatches, sources: sources)
        }

        let pathResults = Self.excludingFiles(sources.filter(pathItems.map { item in
            makeResult(
                from: item,
                queryContext: queryContext,
                runningApplicationPaths: runningApplicationPaths
            )
        }), exclusions)

        let stageTwo = trimmedMergedResults(
            priority: webSearchResults.priorityResults
                + commandResults
                + integrationResults
                + dropletContentResults
                + systemSettingsResults
                + appResults
                + pathResults,
            trailing: webSearchResults.trailingResults,
            reservedTrailingSlots: reservedTrailingSlots,
            learnedBoosts: learnedBoosts,
            entryPass: entryPass
        )
        if let onEarlyResults, stageTwo != stageOne, !stageTwo.isEmpty {
            onEarlyResults(stageTwo)
        }

        let utilityResults = await utilityTask
        guard !Task.isCancelled else { return stageTwo }

        let stageTwoWithUtility = trimmedMergedResults(
            priority: webSearchResults.priorityResults
                + utilityResults
                + commandResults
                + integrationResults
                + dropletContentResults
                + systemSettingsResults
                + appResults
                + pathResults,
            trailing: webSearchResults.trailingResults,
            reservedTrailingSlots: reservedTrailingSlots,
            learnedBoosts: learnedBoosts,
            entryPass: entryPass
        )
        if let onEarlyResults,
           stageTwoWithUtility != stageTwo,
           !stageTwoWithUtility.isEmpty {
            onEarlyResults(stageTwoWithUtility)
        }

        // Apps land again here when the install set really did change — a fresh
        // install, or an uninstall of something that was running. This sits
        // after utility rather than before it so a cold walk cannot delay a
        // currency or maths answer; on a warm index it resolves to `nil` with
        // no suspension at all, which is the overwhelmingly common case.
        var latestStage = stageTwoWithUtility
        if let refreshedAppItems = await appRefreshTask {
            appResults = sources.filter(refreshedAppItems.map { item in
                makeResult(
                    from: item,
                    queryContext: queryContext,
                    runningApplicationPaths: runningApplicationPaths
                )
            })
            guard !Task.isCancelled else { return latestStage }

            let stageWithRefreshedApps = trimmedMergedResults(
                priority: webSearchResults.priorityResults
                    + utilityResults
                    + commandResults
                    + integrationResults
                    + dropletContentResults
                    + systemSettingsResults
                    + appResults
                    + pathResults,
                trailing: webSearchResults.trailingResults,
                reservedTrailingSlots: reservedTrailingSlots,
                learnedBoosts: learnedBoosts,
                entryPass: entryPass
            )
            if stageWithRefreshedApps != latestStage, !stageWithRefreshedApps.isEmpty {
                onEarlyResults?(stageWithRefreshedApps)
                latestStage = stageWithRefreshedApps
            }
        }

        // Skip Spotlight when in-memory stages already have confident hits —
        // synchronous MDQuery is the long tail of every keystroke and adds
        // little once basename matches already fill the list. With files
        // switched off it has nothing left to add: apps come from the index.
        if !sources.isEnabled(.files) || Self.shouldSkipSpotlightEnrichment(
            queryLength: queryContext.normalized.count,
            appResults: appResults,
            pathResults: pathResults
        ) {
            return latestStage
        }

        // Stage 3: Spotlight fills gaps (system paths, volumes, deep nests).
        let indexedItems = await searchIndex.search(matching: text, limit: 180)
        guard !Task.isCancelled else { return latestStage }

        let mapped = Self.excludingFiles(sources.filter(indexedItems.map { item in
            makeResult(
                from: item,
                queryContext: queryContext,
                runningApplicationPaths: runningApplicationPaths
            )
        }), exclusions)
        guard !Task.isCancelled else { return latestStage }

        return trimmedMergedResults(
            priority: webSearchResults.priorityResults
                + utilityResults
                + commandResults
                + integrationResults
                + dropletContentResults
                + systemSettingsResults
                + appResults
                + pathResults
                + mapped,
            trailing: webSearchResults.trailingResults,
            reservedTrailingSlots: reservedTrailingSlots,
            learnedBoosts: learnedBoosts,
            entryPass: entryPass
        )
    }

    /// Files and folders alone, for a launcher droplet that lists
    /// Droppy's results beside its own: the two stages `searchGlobally` runs
    /// for them, the in-memory path index first, which is what made
    /// Thunderstorm answer files on the first keystroke, and Spotlight only
    /// when the index is not already confident, ranked by the same score.
    /// Apps are left out: the launcher indexes its own.
    func searchFiles(text: String, limit: Int) async -> [ThunderstormSearchResult] {
        let sources = ThunderstormSearchSources.shared
        let queryContext = makeQueryContext(for: text)
        guard !queryContext.isEmpty, sources.isEnabled(.files) else { return [] }
        let runningApplicationPaths = self.runningApplicationPaths()
        let pathBoosts = usageStore.fileBoosts()

        let exclusions = ThunderstormFileExclusions.matcher()
        func files(_ items: [ThunderstormIndexedItem]) -> [ThunderstormSearchResult] {
            Self.excludingFiles(sources.filter(items.map { item in
                makeResult(from: item, queryContext: queryContext, runningApplicationPaths: runningApplicationPaths)
            }), exclusions)
            .filter { $0.kind == .file || $0.kind == .folder }
        }

        async let appItemsTask = appIndex.search(matching: text, limit: 40)
        let pathItems = await pathIndex.search(matching: text, limit: 180, boosts: pathBoosts)
        guard !Task.isCancelled else { return [] }
        var results = files(pathItems)
        // The same skip the built-in made, on the same evidence: confident app
        // hits count as well as confident files. Passing no apps here made the
        // launcher droplet run the computer-wide MDQuery (the long tail of
        // every keystroke) far more often than Thunderstorm ever did, and
        // every Droppy row, clipboard, notes and settings included, waited on
        // it. The apps are only read for that decision; the droplet lists its
        // own.
        let appEvidence = sources.filter(await appItemsTask.map { item in
            makeResult(from: item, queryContext: queryContext, runningApplicationPaths: runningApplicationPaths)
        })
        guard !Task.isCancelled else { return [] }
        if !Self.shouldSkipSpotlightEnrichment(
            queryLength: queryContext.normalized.count, appResults: appEvidence, pathResults: results
        ) {
            let indexedItems = await searchIndex.search(matching: text, limit: 180)
            guard !Task.isCancelled else { return [] }
            results += files(indexedItems)
        }
        var seen = Set<String>()
        return results
            .filter { seen.insert($0.detail).inserted }
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map { $0 }
    }

    /// True when apps/files already cover the launcher well enough that a
    /// computer-wide MDQuery is unlikely to change the visible top 40.
    ///
    /// Confidence threshold 1180 matches the title-prefix tier in `matchScore`
    /// (exact is 1600). Short queries stay on Spotlight — they under-specify.
    nonisolated private static func shouldSkipSpotlightEnrichment(
        queryLength: Int,
        appResults: [ThunderstormSearchResult],
        pathResults: [ThunderstormSearchResult]
    ) -> Bool {
        guard queryLength >= 3 else { return false }
        // Measured without the app bonus (it used to be 110), so the category
        // an app belongs to never passes for confidence in the match.
        let appBonusRaise = appCategoryBonus - 110
        let confidentHits = (appResults + pathResults).filter { result in
            let relevance = result.kind == .app ? result.score - appBonusRaise : result.score
            return relevance >= 1180
        }.count
        return confidentHits >= 3 && (pathResults.count + appResults.count) >= 6
    }

    /// The calculator and conversion answers, or none when the user switched
    /// them off. Skipped rather than filtered: a currency answer can wait on
    /// the network, and nobody asked for it.
    private func utilityResults(for text: String, isEnabled: Bool) async -> [ThunderstormSearchResult] {
        guard isEnabled else { return [] }
        return await utilityIntentEngine.searchResults(for: text, usageStore: usageStore)
    }

    /// The rows for the System Settings pages a query matched, less the
    /// pages switched off on the Search results page.
    private func systemSettingsRows(
        for matches: [MacSystemSettingsMatch],
        sources: ThunderstormSearchSources
    ) -> [ThunderstormSearchResult] {
        matches
            .filter { sources.allows(.systemSettingsPage($0.entry.id)) }
            .map { match in
                let entry = match.entry
                return ThunderstormSearchResult(
                    kind: .settings,
                    title: entry.title,
                    subtitle: entry.subtitle,
                    detail: entry.detail,
                    url: entry.url,
                    command: nil,
                    commandID: nil,
                    quitBundleIdentifier: nil,
                    score: Double(match.score * 4) + usageStore.boost(for: UsageKey.setting(entry.id)),
                    isRunning: false,
                    symbolName: entry.symbolName,
                    integrationID: nil,
                    settingsSearchEntryID: entry.id
                )
            }
    }

    private func trimmedMergedResults(
        priority: [ThunderstormSearchResult],
        trailing: [ThunderstormSearchResult],
        reservedTrailingSlots: Int,
        learnedBoosts: [String: Double] = [:],
        entryPass: EntryPass = .none
    ) -> [ThunderstormSearchResult] {
        let priority = entryPass.isEmpty ? priority : applying(entryPass, to: priority)
        // What this query (or one it leads to) was answered with before, from
        // every source alike (`ThunderstormUsageStore.queryPickBoosts`).
        let learned = learnedBoosts.isEmpty ? priority : priority.map { result in
            guard let learned = learnedBoosts[result.id], learned > 0 else { return result }
            return result.replacing(score: result.score + learned)
        }
        let sortedPrimary = deduplicated(learned.sorted(by: Self.compareResults(_:_:)))
        let visiblePrimary = Array(sortedPrimary.prefix(max(0, 40 - reservedTrailingSlots)))
        return deduplicated(visiblePrimary + trailing)
            .prefix(40)
            .map { $0 }
    }

    // MARK: - Entries

    /// What the entry store changes about one search: hidden entries leave
    /// (unless their alias was typed), an alias lifts its entry, an entry
    /// only its alias names joins, and "alias text" runs that entry with the
    /// text as its argument.
    private struct EntryPass {
        let hidden: Set<String>
        let aliasMatches: [String: ThunderstormAliasMatch]
        /// Rows no source returned: entries named only by their alias, and
        /// the argument rows "alias text" makes.
        let injected: [ThunderstormSearchResult]
        /// The argument rows, which belong at the top and are never hidden.
        let pinnedRowIDs: Set<String>

        static let none = EntryPass(hidden: [], aliasMatches: [:], injected: [], pinnedRowIDs: [])

        var isEmpty: Bool {
            hidden.isEmpty && aliasMatches.isEmpty && injected.isEmpty
        }
    }

    /// The exact alias puts its entry first, above learning (up to 1800) and
    /// above every relevance tier a source can reach.
    nonisolated static let exactAliasBonus: Double = 1_000_000
    /// An alias the query starts lifts its entry above every other prefix.
    nonisolated static let aliasPrefixBonus: Double = 10_000

    private func makeEntryPass(
        for text: String,
        normalizedQuery: String,
        sources: ThunderstormSearchSources
    ) -> EntryPass {
        guard entryStore.affectsSearch else { return .none }
        let matches = entryStore.aliasMatches(forNormalizedQuery: normalizedQuery)
        var injected: [ThunderstormSearchResult] = []

        // Applications come from the app index, which already matches their
        // aliases; every other kind of entry is found here by its alias.
        for (entryID, match) in matches where ThunderstormEntryID.kind(of: entryID) != .app {
            guard let row = ThunderstormEntryResolver.row(for: entryID) else { continue }
            injected.append(row.replacing(score: Self.aliasNameScore(match) + usageStore.boost(for: row.id)))
        }

        var pinned: Set<String> = []
        if let argument = entryStore.aliasArgument(in: text), !argument.remainder.isEmpty,
           let commandID = ThunderstormEntryID.commandID(of: argument.entryID),
           let provider = ThunderstormLibrary.provider(for: commandID),
           let descriptor = commandCatalog.descriptor(forCommandID: commandID) {
            // The query the entry's own keyword would have made.
            let head = ThunderstormCommandHotkeys.shared.argumentPrefill(for: commandID) ?? (descriptor.title + " ")
            for row in provider.queryResults(for: head + argument.remainder) {
                guard let rowCommandID = row.commandID, rowCommandID != commandID,
                      ThunderstormEntryID.baseCommandID(rowCommandID) == commandID else { continue }
                injected.append(row.replacing(score: Self.exactAliasBonus + row.score))
                pinned.insert(row.id)
            }
        }

        return EntryPass(
            hidden: entryStore.hiddenEntryIDs,
            aliasMatches: matches,
            injected: sources.filter(injected),
            pinnedRowIDs: pinned
        )
    }

    private func applying(_ pass: EntryPass, to results: [ThunderstormSearchResult]) -> [ThunderstormSearchResult] {
        var output: [ThunderstormSearchResult] = []
        output.reserveCapacity(results.count + pass.injected.count)
        for result in results + pass.injected {
            if pass.pinnedRowIDs.contains(result.id) {
                output.append(result)
                continue
            }
            guard let entryID = result.entryID else {
                output.append(result)
                continue
            }
            guard let match = pass.aliasMatches[entryID] else {
                // Hidden from search. Its favourite, hotkey and alias still
                // work; the alias is the branch above.
                if !pass.hidden.contains(entryID) { output.append(result) }
                continue
            }
            let bonus = Self.aliasBonus(match)
            output.append(bonus > 0 ? result.replacing(score: result.score + bonus) : result)
        }
        return output
    }

    /// Where an entry found only by its alias ranks among names: the
    /// command catalog's own title tiers.
    nonisolated private static func aliasNameScore(_ match: ThunderstormAliasMatch) -> Double {
        switch match {
        case .exact: return 1960
        case .prefix: return 1520
        case .wordPrefix: return 1160
        case .contains: return 720
        }
    }

    nonisolated private static func aliasBonus(_ match: ThunderstormAliasMatch) -> Double {
        switch match {
        case .exact: return exactAliasBonus
        case .prefix: return aliasPrefixBonus
        case .wordPrefix, .contains: return 0
        }
    }

    /// Files and folders the Search results page leaves out.
    nonisolated private static func excludingFiles(
        _ results: [ThunderstormSearchResult],
        _ matcher: ThunderstormFileExclusionMatcher?
    ) -> [ThunderstormSearchResult] {
        guard let matcher else { return results }
        return results.filter { result in
            guard result.kind == .file || result.kind == .folder, let url = result.url, url.isFileURL else { return true }
            return !matcher.isExcluded(path: url.standardizedFileURL.path)
        }
    }

    private func isKeywordCommandShown(_ command: ThunderstormKeywordCommand) -> Bool {
        !entryStore.isHidden(command.entryID)
    }

    func browse(folder: URL, matching query: String) async -> ThunderstormFolderListing {
        let queryContext = makeQueryContext(for: query)
        guard !Task.isCancelled else { return .empty }
        let runningApplicationPaths = self.runningApplicationPaths()
        guard !Task.isCancelled else { return .empty }
        let folderURL = folder.standardizedFileURL
        // Snapshot the usage boosts on the main actor so scoring can run off it.
        let boosts = usageStore.fileBoosts()

        // The listing AND the per-entry row building both run here. Building the
        // rows on the main actor meant one synchronous stat + Launch Services
        // lookup per file, which froze the launcher's height spring on any large
        // folder.
        let listingTask = Task.detached(priority: .userInitiated) { () -> ThunderstormFolderListing in
            guard !Task.isCancelled else { return .empty }
            guard case let .success(urls) = ThunderstormFolderReader.readChildren(of: folderURL) else {
                return .unreadable
            }

            var rows: [ThunderstormSearchResult] = []
            rows.reserveCapacity(urls.count)
            for url in urls {
                guard !Task.isCancelled else { return .empty }
                if let result = Self.makeResult(
                    for: url,
                    queryContext: queryContext,
                    runningApplicationPaths: runningApplicationPaths,
                    boosts: boosts
                ) {
                    rows.append(result)
                }
            }
            guard !Task.isCancelled else { return .empty }
            // Sorting a large folder is part of the read, not UI work. Keep
            // the main actor free while the folder scope and surface animate.
            if queryContext.isEmpty {
                rows.sort { lhs, rhs in
                    if lhs.kind != rhs.kind {
                        if lhs.kind == .folder { return true }
                        if rhs.kind == .folder { return false }
                    }
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                }
            } else {
                rows.sort(by: Self.compareResults(_:_:))
            }
            return ThunderstormFolderListing(results: rows, isUnreadable: false)
        }
        let listing = await withTaskCancellationHandler {
            await listingTask.value
        } onCancel: {
            listingTask.cancel()
        }
        guard !Task.isCancelled else { return .empty }
        return listing
    }

    private func makeResult(
        from indexedItem: ThunderstormIndexedItem,
        queryContext: QueryContext,
        runningApplicationPaths: Set<String>
    ) -> ThunderstormSearchResult {
        let url = URL(fileURLWithPath: indexedItem.path)
        let subtitle = compactPath(url.deletingLastPathComponent())
        let isRunning = indexedItem.kind == .app && runningApplicationPaths.contains(indexedItem.path)
        let score = matchScore(
            normalizedTitle: indexedItem.normalizedTitle,
            normalizedSubtitle: normalized(subtitle),
            normalizedPath: indexedItem.normalizedPath,
            queryContext: queryContext,
            kind: indexedItem.kind,
            isRunning: isRunning,
            identifier: UsageKey.file(path: indexedItem.path),
            names: MatchNames(
                aliases: indexedItem.normalizedAliases,
                alternatives: indexedItem.alternativeNames,
                foreign: indexedItem.foreignNames,
                initials: indexedItem.kind == .app && indexedItem.initials.isEmpty
                    ? ThunderstormFuzzyMatch.boundaryInitials(indexedItem.title)
                    : indexedItem.initials,
                bundleIdentifier: indexedItem.bundleIdentifier
            )
        )

        return ThunderstormSearchResult(
            kind: indexedItem.kind,
            title: indexedItem.title,
            subtitle: subtitle,
            detail: indexedItem.path,
            url: url,
            command: nil,
            commandID: nil,
            quitBundleIdentifier: nil,
            score: score,
            isRunning: isRunning,
            symbolName: nil,
            integrationID: nil,
            settingsSearchEntryID: nil
        )
    }

    /// `nonisolated` so folder browsing can build every row inside its detached
    /// task. Nothing here touches main-actor state — the usage boost arrives as
    /// a snapshot in `boosts`.
    nonisolated private static func makeResult(
        for url: URL,
        queryContext: QueryContext,
        runningApplicationPaths: Set<String>,
        boosts: ThunderstormPathBoosts
    ) -> ThunderstormSearchResult? {
        let standardizedURL = url.standardizedFileURL
        let path = standardizedURL.path

        guard !path.hasPrefix("/System/Volumes/Data/private"),
              !path.contains(".app/Contents/"),
              !path.contains("/Library/Caches/"),
              !standardizedURL.lastPathComponent.hasPrefix(".") else {
            return nil
        }

        // Read from the ORIGINAL url, not the standardized copy: the directory
        // listing prefetched these keys onto those URL instances, and
        // `standardizedFileURL` produces a fresh value whose cache is empty —
        // which refetched every key, `.localizedNameKey` included.
        let values = try? url.resourceValues(forKeys: ThunderstormFolderReader.childResourceKeys)

        guard let values, !shouldHide(url: standardizedURL, values: values) else { return nil }

        let isApp = standardizedURL.pathExtension.lowercased() == "app"
        let isPackage = values.isPackage ?? false
        let isFolder = (values.isDirectory ?? false) && !isPackage && !isApp
        let kind: ThunderstormResultKind = isApp ? .app : (isFolder ? .folder : .file)
        let rawTitle = values.localizedName ?? standardizedURL.deletingPathExtension().lastPathComponent
        let title = isApp ? standardizedURL.deletingPathExtension().lastPathComponent : rawTitle
        let subtitle = compactPath(standardizedURL.deletingLastPathComponent())
        let isRunning = isApp && runningApplicationPaths.contains(path)

        let score = matchScore(
            title: title,
            subtitle: subtitle,
            path: standardizedURL.path,
            queryContext: queryContext,
            kind: kind,
            isRunning: isRunning,
            usageBoost: boosts[standardizedURL.path]
        )

        if !queryContext.isEmpty && score <= 0 {
            return nil
        }

        return ThunderstormSearchResult(
            kind: kind,
            title: title,
            subtitle: subtitle,
            detail: standardizedURL.path,
            url: standardizedURL,
            command: nil,
            commandID: nil,
            quitBundleIdentifier: nil,
            score: score,
            isRunning: isRunning,
            symbolName: nil,
            integrationID: nil,
            settingsSearchEntryID: nil
        )
    }

    private func quitResults(for text: String) -> [ThunderstormSearchResult]? {
        guard let appQuery = quitAppQuery(from: text) else { return nil }
        let queryContext = makeQueryContext(for: appQuery)
        let isAllQuery = isQuitAllToken(queryContext.normalized)
        // A bare "quit" and an explicit "quit all" both enumerate every app; a
        // specific query ("quit saf") filters and scores the list instead.
        let listsEverything = appQuery.isEmpty || isAllQuery

        // One row per app, not per process. Copies of one app (several
        // Xcode-bundled Icon Composers) share a bundle identifier and so a row
        // id, and the list draws every repeat of an id as a blank row.
        // Quitting the row already quits every copy.
        var listedBundleIdentifiers = Set<String>()
        let runningApps = NSWorkspace.shared.runningApplications
            .filter { application in
                application.activationPolicy == .regular &&
                application.processIdentifier != ProcessInfo.processInfo.processIdentifier &&
                application.bundleIdentifier?.isEmpty == false &&
                application.bundleURL != nil &&
                application.localizedName?.isEmpty == false
            }
            .filter { listedBundleIdentifiers.insert($0.bundleIdentifier ?? "").inserted }

        let results = runningApps.compactMap { application -> ThunderstormSearchResult? in
            guard let bundleIdentifier = application.bundleIdentifier,
                  let bundleURL = application.bundleURL,
                  let appName = application.localizedName else {
                return nil
            }

            let subtitle = listsEverything
                ? String(localized: "Quit running app")
                : String(localized: "Press Return to quit")
            let score = listsEverything
                ? 1000 + usageStore.boost(for: UsageKey.quit(bundleIdentifier: bundleIdentifier))
                : matchScore(
                    title: appName,
                    subtitle: "",
                    path: bundleURL.path,
                    queryContext: queryContext,
                    kind: .app,
                    isRunning: true,
                    identifier: UsageKey.quit(bundleIdentifier: bundleIdentifier)
                )

            guard listsEverything || score > 0 else { return nil }

            return ThunderstormSearchResult(
                kind: .app,
                title: appName,
                subtitle: subtitle,
                detail: bundleURL.path,
                url: bundleURL,
                command: nil,
                commandID: nil,
                quitBundleIdentifier: bundleIdentifier,
                score: score,
                isRunning: true,
                symbolName: nil,
                integrationID: nil,
                settingsSearchEntryID: nil
            )
        }

        let sortedApps = listsEverything
            ? results.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            : results.sorted(by: Self.compareResults(_:_:))

        // Surface a "Quit All Apps" action: at the very top when the user
        // explicitly typed "quit all" (so Return quits everything), or appended
        // to the bottom of a bare "quit" list for discovery without risking an
        // accidental mass-quit. Only worthwhile when more than one app is open.
        guard sortedApps.count > 1 else { return sortedApps }
        let quitAll = makeQuitAllResult(runningCount: sortedApps.count, prominent: isAllQuery)
        if isAllQuery {
            return [quitAll] + sortedApps
        }
        if appQuery.isEmpty {
            return sortedApps + [quitAll]
        }
        return sortedApps
    }

    private func makeQuitAllResult(runningCount: Int, prominent: Bool) -> ThunderstormSearchResult {
        ThunderstormSearchResult(
            kind: .command,
            title: String(localized: "Quit All Apps"),
            subtitle: String(
                localized: "thunderstorm.quit-all.running-app-count",
                defaultValue: "Quit \(runningCount) running apps",
                comment: "Thunderstorm action subtitle showing how many running apps will be quit."
            ),
            detail: String(localized: "Quit every running application"),
            url: nil,
            command: nil,
            commandID: "system.quitAll",
            quitBundleIdentifier: nil,
            score: prominent ? 100_000 : 1,
            isRunning: false,
            symbolName: "xmark.app.fill",
            integrationID: nil,
            settingsSearchEntryID: nil
        )
    }

    private func isQuitAllToken(_ normalizedQuery: String) -> Bool {
        quitAllTokens.contains { normalized($0) == normalizedQuery }
    }

    // MARK: - Eject

    /// The eject list: "eject" and a disk's name. Nil when the text is not an
    /// eject query, and nil too when the list would be empty, so the text
    /// falls through to the ordinary search instead of leaving only the
    /// fallback rows on screen.
    ///
    /// Eject All Disks is the command catalog's own row in this list. It used
    /// to be a second row of its own, added only with two or more volumes
    /// mounted, and this list replaces every other result. So "eje" found the
    /// command and one more "ct" lost it: with one disk or none mounted,
    /// "eject all" showed nothing but the fallbacks.
    private func ejectResults(for text: String) -> [ThunderstormSearchResult]? {
        guard let query = ejectQuery(from: text) else { return nil }
        let queryContext = makeQueryContext(for: query)
        let isAllQuery = isEjectAllToken(queryContext.normalized)
        // A bare "eject" and an explicit "eject all" both list every removable
        // volume; a specific query ("eject backup") filters and scores instead.
        let listsEverything = query.isEmpty || isAllQuery
        // The text is still spelling the command ("eject a", "eject all d",
        // "eject disks"), so the command leads the list.
        let spellsEjectAll = listsEverything || isEjectAllSpelling(queryContext)

        let keys = ThunderstormSystemActions.ejectableVolumeKeys
        let volumes = ThunderstormSystemActions.ejectableVolumes()

        let results = volumes.compactMap { url -> ThunderstormSearchResult? in
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isNetwork = ThunderstormSystemActions.isNetworkVolume(values)

            let name = values?.volumeName ?? url.lastPathComponent
            let score = listsEverything
                ? 1000 + usageStore.boost(for: UsageKey.command("eject:\(url.path)"))
                : matchScore(
                    title: name,
                    subtitle: "",
                    path: url.path,
                    queryContext: queryContext,
                    kind: .command,
                    isRunning: false,
                    identifier: UsageKey.command("eject:\(url.path)")
                )
            guard listsEverything || score > 0 else { return nil }

            return ThunderstormSearchResult(
                kind: .command,
                title: name,
                subtitle: listsEverything
                    ? (isNetwork ? String(localized: "Eject network drive") : String(localized: "Eject disk"))
                    : String(localized: "Press Return to eject"),
                detail: url.path,
                url: url,
                command: nil,
                commandID: "eject:\(url.path)",
                quitBundleIdentifier: nil,
                score: score,
                isRunning: false,
                symbolName: "eject.fill",
                integrationID: nil,
                settingsSearchEntryID: nil
            )
        }

        let sortedVolumes = listsEverything
            ? results.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            : results.sorted(by: Self.compareResults(_:_:))

        // The command is always in the list, whatever is mounted: first while
        // the text spells it, so Return keeps the row "eje" showed, and after
        // the disks a name picked out. With nothing to eject it says so
        // itself (`ThunderstormSystemCommands`).
        let ejectAll = ejectAllRow(diskCount: volumes.count, leads: spellsEjectAll).map { [$0] } ?? []
        let listed = spellsEjectAll ? ejectAll + sortedVolumes : sortedVolumes + ejectAll
        // A name no disk answers to ("eject backup" with no Backup mounted)
        // is searched like any other text, where the command still matches.
        guard !listed.isEmpty, spellsEjectAll || !sortedVolumes.isEmpty else { return nil }
        return listed
    }

    private static let ejectAllCommandID = "system.ejectAll"

    /// The command catalog's Eject All Disks row: the one an ordinary search
    /// finds, with the same id, so the command is one row wherever it shows.
    /// Nil while it is hidden from search (Search results page) or switched
    /// off with the rest of its kind.
    private func ejectAllRow(diskCount: Int, leads: Bool) -> ThunderstormSearchResult? {
        let commandID = Self.ejectAllCommandID
        guard !entryStore.isHidden(ThunderstormEntryID.command(commandID)),
              let row = commandCatalog.favoriteResult(forCommandID: commandID),
              ThunderstormSearchSources.shared.allows(row) else { return nil }
        // How many disks Return ejects, once there are several to count.
        let subtitle = diskCount > 1
            ? String(
                localized: "thunderstorm.eject-all.disk-count",
                defaultValue: "Eject \(diskCount) disks",
                comment: "Thunderstorm action subtitle showing how many mounted disks will be ejected."
            )
            : nil
        return row.replacing(subtitle: subtitle, score: leads ? 100_000 : 1)
    }

    private func isEjectAllToken(_ normalizedQuery: String) -> Bool {
        ejectAllTokens.contains { normalized($0) == normalizedQuery }
    }

    /// Whether every word after "eject" starts a word of the command's own
    /// names: its title and search words in the Mac's language and English
    /// ("Eject All Disks", "eject all", "unmount") and "all drives" /
    /// "all volumes". So "eject a", "eject all d" and "eject disks" read as
    /// the command, and "eject backup" reads as a disk's name.
    private func isEjectAllSpelling(_ queryContext: QueryContext) -> Bool {
        guard !queryContext.tokens.isEmpty else { return false }
        var names = ejectAllTokens
        if let descriptor = commandCatalog.descriptor(forCommandID: Self.ejectAllCommandID) {
            names.append(descriptor.title)
            names.append(contentsOf: descriptor.keywords)
        }
        let words = Set(names.flatMap { name in
            normalized(name)
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .map(String.init)
        })
        return queryContext.tokens.allSatisfy { token in
            words.contains { $0.hasPrefix(token) }
        }
    }

    private func ejectQuery(from text: String) -> String? {
        query(matching: ejectPatterns, orLeadingAny: ejectTriggers, in: text)
    }

    // MARK: - Uninstall

    private func uninstallResults(for text: String) -> [ThunderstormSearchResult]? {
        guard let query = uninstallQuery(from: text) else { return nil }
        let queryContext = makeQueryContext(for: query)

        let results = userInstalledApps().compactMap { url -> ThunderstormSearchResult? in
            let name = url.deletingPathExtension().lastPathComponent
            let score = query.isEmpty
                ? 500 + usageStore.boost(for: UsageKey.command("uninstall:\(url.path)"))
                : matchScore(
                    title: name,
                    subtitle: "",
                    path: url.path,
                    queryContext: queryContext,
                    kind: .command,
                    isRunning: false,
                    identifier: UsageKey.command("uninstall:\(url.path)")
                )
            guard query.isEmpty || score > 0 else { return nil }

            return ThunderstormSearchResult(
                kind: .command,
                title: name,
                subtitle: query.isEmpty
                    ? String(localized: "Remove the app and its leftover files")
                    : String(localized: "Press Return to review"),
                detail: url.path,
                url: url,
                command: nil,
                commandID: "uninstall:\(url.path)",
                quitBundleIdentifier: nil,
                score: score,
                isRunning: false,
                symbolName: nil,
                integrationID: nil,
                settingsSearchEntryID: nil
            )
        }

        let sorted = query.isEmpty
            ? results.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            : results.sorted(by: Self.compareResults(_:_:))
        return Array(sorted.prefix(20))
    }

    private func uninstallQuery(from text: String) -> String? {
        query(matching: uninstallPatterns, orLeadingAny: uninstallTriggers, in: text)
    }

    private func userInstalledApps() -> [URL] {
        let fileManager = FileManager.default
        var directories = [URL(fileURLWithPath: "/Applications")]
        if let userApps = fileManager.urls(for: .applicationDirectory, in: .userDomainMask).first {
            directories.append(userApps)
        }

        var apps: [URL] = []
        for directory in directories {
            let contents = (try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
            apps.append(contentsOf: contents.filter { $0.pathExtension.lowercased() == "app" })
        }
        return apps
    }

    private func matchScore(
        title: String,
        subtitle: String,
        path: String,
        queryContext: QueryContext,
        kind: ThunderstormResultKind,
        isRunning: Bool,
        identifier: String
    ) -> Double {
        matchScore(
            normalizedTitle: normalized(title),
            normalizedSubtitle: normalized(subtitle),
            normalizedPath: normalized(path),
            queryContext: queryContext,
            kind: kind,
            isRunning: isRunning,
            identifier: identifier,
            names: .none
        )
    }

    /// Main-actor convenience: resolves the usage boost from the store, then
    /// defers to the pure static scorer.
    private func matchScore(
        normalizedTitle: String,
        normalizedSubtitle: String,
        normalizedPath: String,
        queryContext: QueryContext,
        kind: ThunderstormResultKind,
        isRunning: Bool,
        identifier: String,
        names: MatchNames = .none
    ) -> Double {
        Self.matchScore(
            normalizedTitle: normalizedTitle,
            normalizedSubtitle: normalizedSubtitle,
            normalizedPath: normalizedPath,
            queryContext: queryContext,
            kind: kind,
            isRunning: isRunning,
            usageBoost: usageStore.boost(for: identifier),
            names: names
        )
    }

    nonisolated private static func matchScore(
        title: String,
        subtitle: String,
        path: String,
        queryContext: QueryContext,
        kind: ThunderstormResultKind,
        isRunning: Bool,
        usageBoost: Double
    ) -> Double {
        matchScore(
            normalizedTitle: normalized(title),
            normalizedSubtitle: normalized(subtitle),
            normalizedPath: normalized(path),
            queryContext: queryContext,
            kind: kind,
            isRunning: isRunning,
            usageBoost: usageBoost,
            names: .none
        )
    }

    /// The names besides its title a candidate answers to: the user's
    /// aliases and, for an application, its other names, its initials and
    /// its bundle identifier (`ThunderstormAppIndex`).
    private struct MatchNames: Sendable {
        var aliases: [String] = []
        var alternatives: [String] = []
        var foreign: [String] = []
        var initials: String = ""
        var bundleIdentifier: String?

        static let none = MatchNames()
    }

    /// A name in another language counts for this much of the same match on
    /// the title, and only from its start.
    nonisolated private static let foreignNameWeight = 0.6

    // Scoring tiers for global search results (applied to Spotlight-indexed items).
    // Higher tiers dominate: exact title > title prefix > word prefix > title contains > subtitle > path.
    // Kind and running-state bonuses are small tie-breakers; usage boost from ThunderstormUsageStore
    // adds recency and frequency bias on top.
    //
    // Pure and `nonisolated` so folder browsing can score thousands of entries
    // off the main actor. The usage boost arrives as a value (snapshotted from
    // the main-actor store) rather than being read here.
    nonisolated private static func matchScore(
        normalizedTitle: String,
        normalizedSubtitle: String,
        normalizedPath: String,
        queryContext: QueryContext,
        kind: ThunderstormResultKind,
        isRunning: Bool,
        usageBoost: Double,
        names: MatchNames
    ) -> Double {
        guard !queryContext.isEmpty else {
            return 0
        }

        let normalizedQuery = queryContext.normalized
        let tokens = queryContext.tokens
        let normalizedAliases = names.aliases

        // User aliases compete on exactly the same relevance tiers as the real
        // name (no subtitle/path components — an alias is a name, not a place).
        // Best alias replaces the title score when it wins, so "transfer" ranks
        // the aliased app exactly as high as typing its real name would.
        let aliasTierScore = bestAliasTierScore(
            normalizedAliases,
            normalizedQuery: normalizedQuery,
            tokens: tokens
        )
        // An app's other names (English, its bundle's own, former names,
        // Latin spellings) are names too, initials included; a name in
        // another language counts for less and only from its start.
        let alternativeTierScore = bestAlternativeTierScore(
            names.alternatives,
            normalizedQuery: normalizedQuery,
            tokens: tokens
        )
        let foreignTierScore = bestForeignTierScore(names.foreign, normalizedQuery: normalizedQuery)
        let bundleTierScore = bundleIdentifierTierScore(names.bundleIdentifier, normalizedQuery: normalizedQuery)

        // An alias is a name the user gave this app, so it feeds the same two
        // match tests the real name does instead of standing beside the gate as
        // a third way in. Two things ride on that. The gate stays the single
        // expression the usage-key contract pins ahead of `score += usageBoost`,
        // so the "bias, never manufacture" ordering is still watchable. And a
        // query still has to be accounted for in full: as a third disjunct, an
        // alias matching one token of "transfer files" admitted the row — and
        // its usage boost — while "files" matched nothing, which is exactly the
        // habit-outranks-relevance case the gate exists to stop.
        let hasAliasDirectMatch = normalizedAliases.contains { alias in
            aliasDirectTierScore(alias, normalizedQuery: normalizedQuery) > 0
        }
        let hasNameDirectMatch = alternativeTierScore > 0 || foreignTierScore > 0 || bundleTierScore > 0

        // Path-contains gates match ThunderstormPathIndex: short queries must
        // not unlock a browse/Spotlight hit solely via a path substring.
        // Initials count at word boundaries and, for an app, inside CamelCase
        // ("gb" for GarageBand).
        let hasInitialsMatch = ThunderstormStringUtilities.initialsMatch(normalizedTitle, query: normalizedQuery)
            || (kind == .app && ThunderstormFuzzyMatch.initialsMatch(initials: names.initials, query: normalizedQuery))
        let hasDirectMatch =
            hasAliasDirectMatch
            || hasNameDirectMatch
            || normalizedTitle == normalizedQuery
            || normalizedTitle.hasPrefix(normalizedQuery)
            || containsWordPrefix(normalizedTitle, query: normalizedQuery)
            || normalizedTitle.contains(normalizedQuery)
            || hasInitialsMatch
            || normalizedSubtitle.contains(normalizedQuery)
            || (normalizedQuery.count >= 3 && normalizedPath.contains(normalizedQuery))
        let hasTokenMatch = !tokens.isEmpty && tokens.allSatisfy { token in
            normalizedTitle.contains(token)
                || normalizedSubtitle.contains(token)
                || normalizedAliases.contains { $0.contains(token) }
                || names.alternatives.contains { $0.contains(token) }
                || (token.count >= 3 && normalizedPath.contains(token))
        }

        guard hasDirectMatch || hasTokenMatch else {
            return fuzzyAppScore(
                normalizedTitle: normalizedTitle,
                alternatives: names.alternatives,
                normalizedQuery: normalizedQuery,
                kind: kind,
                usageBoost: usageBoost
            )
        }

        var score = 0.0

        if normalizedTitle == normalizedQuery {
            score += 1600
        }
        if normalizedTitle.hasPrefix(normalizedQuery) {
            score += 1180
        }
        if containsWordPrefix(normalizedTitle, query: normalizedQuery) {
            score += 860
        }
        if normalizedTitle.contains(normalizedQuery) {
            score += 520
        }
        // Initials ("vsc" for Visual Studio Code) sit in the word-prefix tier
        // (860 + 520): only when the query is not already in the title, so a
        // match never scores twice, and on a tier the usage cap cannot cross.
        if hasInitialsMatch, !normalizedTitle.contains(normalizedQuery) {
            score += 1380
        }
        if normalizedSubtitle.contains(normalizedQuery) {
            score += 180
        }
        if normalizedQuery.count >= 3 && normalizedPath.contains(normalizedQuery) {
            score += 120
        }

        for token in tokens where token != normalizedQuery {
            if normalizedTitle.contains(token) {
                score += 90
            }
            if token.count >= 3 && normalizedPath.contains(token) {
                score += 40
            }
        }

        // Alias and name competition happens after the title tiers and before
        // the kind bonus, so a hit by another name carries the same .app
        // kind/running tie-breakers a real-name hit would, and never
        // double-counts with them.
        score = max(score, aliasTierScore, alternativeTierScore, foreignTierScore, bundleTierScore)

        switch kind {
        case .utility:
            score += 0
        case .web:
            score += 0
        case .app:
            score += Self.appCategoryBonus + (isRunning ? Self.runningAppExtra : 0)
        case .folder:
            score += 80
        case .file:
            score += 35
        case .command:
            score += 0
        case .settings:
            score += 0
        case .integration, .dropletItem:
            score += 0
        }

        score += usageBoost
        return score
    }

    /// An application nothing named: one typo in a query of four letters or
    /// more, then the query's letters in order. Neither earns the app bonus,
    /// and habit adds at most a little, so a fuzzy hit sits below every
    /// prefix hit from every source (the lowest of those is a library
    /// title-contains at 700).
    nonisolated private static func fuzzyAppScore(
        normalizedTitle: String,
        alternatives: [String],
        normalizedQuery: String,
        kind: ThunderstormResultKind,
        usageBoost: Double
    ) -> Double {
        guard kind == .app else { return 0 }
        let habit = min(usageBoost, 40)
        if ThunderstormFuzzyMatch.isOneTypoMatch(normalizedTitle, query: normalizedQuery)
            || alternatives.contains(where: { ThunderstormFuzzyMatch.isOneTypoMatch($0, query: normalizedQuery) }) {
            return 300 + habit
        }
        if ThunderstormFuzzyMatch.isScatteredMatch(normalizedTitle, query: normalizedQuery) {
            return 60 + habit
        }
        return 0
    }

    /// The alias tiers plus initials, across an app's other names.
    nonisolated private static func bestAlternativeTierScore(
        _ names: [String],
        normalizedQuery: String,
        tokens: [String]
    ) -> Double {
        guard !names.isEmpty else { return 0 }
        var best = 0.0
        for name in names {
            var score = aliasDirectTierScore(name, normalizedQuery: normalizedQuery)
            if !name.contains(normalizedQuery),
               ThunderstormStringUtilities.initialsMatch(name, query: normalizedQuery) {
                score += 1380
            }
            if score > 0 {
                for token in tokens where token != normalizedQuery && name.contains(token) {
                    score += 90
                }
            }
            if score > best { best = score }
        }
        return best
    }

    nonisolated private static func bestForeignTierScore(_ names: [String], normalizedQuery: String) -> Double {
        guard !names.isEmpty else { return 0 }
        var best = 0.0
        for name in names {
            var score = 0.0
            if name == normalizedQuery { score += 1600 }
            if name.hasPrefix(normalizedQuery) {
                score += 1180
            } else if containsWordPrefix(name, query: normalizedQuery) {
                score += 860
            }
            best = max(best, score * foreignNameWeight)
        }
        return best
    }

    /// The bundle identifier, only as typed: whole, or its start with a dot
    /// in it ("com.apple.saf").
    nonisolated private static func bundleIdentifierTierScore(_ bundleIdentifier: String?, normalizedQuery: String) -> Double {
        guard let bundleIdentifier, normalizedQuery.contains(".") else { return 0 }
        let identifier = bundleIdentifier.lowercased()
        if identifier == normalizedQuery { return 1600 + 1180 + 860 + 520 }
        if identifier.hasPrefix(normalizedQuery) { return 1180 + 520 }
        return 0
    }

    /// What an app earns for being an app. Spotlight and Raycast put
    /// applications first, and Thunderstorm did not: an app got 110 (180
    /// running) while a command or droplet scored its title tiers on a larger
    /// ladder (a title prefix is 3400 there against 2560 here), so typing
    /// "edge" listed a command whose keywords mention an edge above Microsoft
    /// Edge (Reddit, 2026-09-29: "thunderstorm seems to not prioritise apps").
    /// 1300 clears the largest gap between the two ladders at a matching tier
    /// (1200, an exact title) and lets an app whose later word matches beat a
    /// file whose name starts with the query ("Microsoft Edge" 2680 against a
    /// folder "Edge stuff" 2595 for "edge"), as Spotlight does. It still never
    /// outranks a better command match: an app's word-prefix hit (2680) stays
    /// below a command's title prefix (3400), its prefix hit (3860) below an
    /// exact command title (5360).
    nonisolated static let appCategoryBonus: Double = 1300
    /// Added on top for an app that is already running.
    nonisolated static let runningAppExtra: Double = 70

    private func makeQueryContext(for query: String) -> QueryContext {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedQuery = normalized(trimmed)
        let tokens = normalizedQuery
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !$0.isEmpty }

        return QueryContext(
            trimmed: trimmed,
            normalized: normalizedQuery,
            tokens: tokens
        )
    }

    private func compactPath(_ url: URL) -> String {
        Self.compactPath(url)
    }

    nonisolated private static func compactPath(_ url: URL) -> String {
        ThunderstormStringUtilities.compactPath(url)
    }

    nonisolated private static func containsWordPrefix(_ value: String, query: String) -> Bool {
        ThunderstormStringUtilities.containsWordPrefix(value, query: query)
    }

    /// The whole-query tiers a single alias competes on. Shared by the match
    /// gate and by `bestAliasTierScore`, so "does this alias match?" and "how
    /// well does it match?" can never answer differently.
    nonisolated private static func aliasDirectTierScore(
        _ alias: String,
        normalizedQuery: String
    ) -> Double {
        var score = 0.0

        if alias == normalizedQuery {
            score += 1600
        }
        if alias.hasPrefix(normalizedQuery) {
            score += 1180
        }
        if containsWordPrefix(alias, query: normalizedQuery) {
            score += 860
        }
        if alias.contains(normalizedQuery) {
            score += 520
        }

        return score
    }

    /// Best relevance-tier score across the alias set, zero when there are no
    /// aliases. Mirrors the title tiers one-to-one (1600 / 1180 / 860 / 520,
    /// plus 90 per contained token) so an alias can reorder within a tier but
    /// the tier ladder itself stays untouched.
    nonisolated private static func bestAliasTierScore(
        _ normalizedAliases: [String],
        normalizedQuery: String,
        tokens: [String]
    ) -> Double {
        guard !normalizedAliases.isEmpty else { return 0 }

        var best = 0.0
        for alias in normalizedAliases {
            var score = aliasDirectTierScore(alias, normalizedQuery: normalizedQuery)

            for token in tokens where token != normalizedQuery {
                if alias.contains(token) {
                    score += 90
                }
            }

            if score > best { best = score }
        }
        return best
    }

    private func localizedAliases(_ resources: [LocalizedStringResource]) -> [String] {
        var seen = Set<String>()
        return (resources.map { String(localized: $0) } + resources.map(\.key))
            .filter { alias in
                let normalizedAlias = normalized(alias)
                return normalizedAlias.isEmpty == false && seen.insert(normalizedAlias).inserted
            }
    }

    /// Resolves a complete localized command pattern first, then retains the
    /// exact English/localized leading aliases for existing muscle memory.
    private func query(
        matching patterns: [ThunderstormLocalizedIntentParsing.CommandPattern],
        orLeadingAny aliases: [String],
        in text: String
    ) -> String? {
        ThunderstormLocalizedIntentParsing.object(
            in: text,
            matching: patterns,
            orLeadingAny: aliases
        )
    }

    private func quitAppQuery(from text: String) -> String? {
        query(matching: quitPatterns, orLeadingAny: quitTriggers, in: text)
    }

    private func normalized(_ value: String) -> String {
        Self.normalized(value)
    }

    nonisolated private static func normalized(_ value: String) -> String {
        ThunderstormStringUtilities.normalized(value)
    }

    private func deduplicated(_ results: [ThunderstormSearchResult]) -> [ThunderstormSearchResult] {
        var seen = Set<String>()
        var deduped: [ThunderstormSearchResult] = []

        for result in results {
            guard seen.insert(result.id).inserted else { continue }
            deduped.append(result)
        }

        return deduped
    }

    nonisolated private static func shouldHide(url: URL, values: URLResourceValues) -> Bool {
        let name = url.lastPathComponent

        if name.hasPrefix(".") {
            return true
        }

        if values.isHidden == true && !isVisibleApplicationLink(url: url, values: values) {
            return true
        }

        return false
    }

    nonisolated private static func isVisibleApplicationLink(url: URL, values: URLResourceValues) -> Bool {
        ThunderstormApplicationVisibility.isVisibleApplicationLink(url: url, values: values)
    }

    nonisolated private static func compareResults(_ lhs: ThunderstormSearchResult, _ rhs: ThunderstormSearchResult) -> Bool {
        if lhs.score != rhs.score {
            return lhs.score > rhs.score
        }

        if lhs.isRunning != rhs.isRunning {
            return lhs.isRunning && !rhs.isRunning
        }

        let lhsKindPriority = kindPriority(lhs.kind)
        let rhsKindPriority = kindPriority(rhs.kind)
        if lhsKindPriority != rhsKindPriority {
            return lhsKindPriority > rhsKindPriority
        }

        if lhs.title.count != rhs.title.count {
            return lhs.title.count < rhs.title.count
        }

        let titleComparison = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        if titleComparison != .orderedSame {
            return titleComparison == .orderedAscending
        }

        return lhs.id.localizedCaseInsensitiveCompare(rhs.id) == .orderedAscending
    }

    /// Ties go to apps before commands, settings and droplets: the list a
    /// launcher is opened for. A calculator answer still leads.
    nonisolated private static func kindPriority(_ kind: ThunderstormResultKind) -> Int {
        switch kind {
        case .utility:
            return 7
        case .web:
            return 4
        case .command:
            return 5
        case .settings:
            return 4
        case .integration, .dropletItem:
            return 3
        case .app:
            return 6
        case .folder:
            return 1
        case .file:
            return 0
        }
    }
}

/// The Mac's commands a search answers by its first word ("quit safari",
/// "eject", "uninstall"), each with its own switch on the Search results
/// page. Off, the word searches like any other text. Kept as entries
/// (`ThunderstormEntryStore`, hidden), so the switch is the same "show in
/// search" every other entry has.
enum ThunderstormKeywordCommand: String, CaseIterable, Identifiable {
    case quitApps = "system.quitApps"
    case ejectDisks = "system.ejectDisks"
    case uninstallApps = "system.uninstallApps"

    var id: String { rawValue }

    var entryID: String { ThunderstormEntryID.command(rawValue) }

    var title: String {
        switch self {
        case .quitApps: return String(localized: "Quit apps")
        case .ejectDisks: return String(localized: "Eject disks")
        case .uninstallApps: return String(localized: "Uninstall apps")
        }
    }

    var detail: String {
        switch self {
        case .quitApps: return String(localized: "Type quit and an app's name.")
        case .ejectDisks: return String(localized: "Type eject to list your disks.")
        case .uninstallApps: return String(localized: "Type uninstall and an app's name.")
        }
    }

    var symbolName: String {
        switch self {
        case .quitApps: return "xmark.app.fill"
        case .ejectDisks: return "eject.fill"
        case .uninstallApps: return "trash.fill"
        }
    }
}
