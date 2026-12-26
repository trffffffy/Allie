import DroppyKit
import AppKit
import Foundation

/// Shorthand for the canonical usage-store key vocabulary. Boost lookups and
/// `ThunderstormSearchResult.id` are built from the same functions so they
/// cannot drift apart the way they had.
private typealias UsageKey = ThunderstormSearchResult.UsageIdentifier

@MainActor
final class ThunderstormCommandCatalog {
    static let shared = ThunderstormCommandCatalog()

    private struct CachedDescriptor {
        let descriptor: ThunderstormCommandDescriptor
        let normalizedTitle: String
        let normalizedSubtitle: String
        let normalizedDetail: String
        let normalizedKeywords: [String]
        /// Initials of the title's words and CamelCase humps, for "ls" to
        /// find Lock Screen (`ThunderstormFuzzyMatch`).
        let initials: String
        /// The normalized title's words and characters for the typo and
        /// scattered-letter matchers, made once with the cache instead of for
        /// every command on every keystroke.
        let fuzzyTitle: ThunderstormFuzzyMatch.PreparedValue
    }

    /// The loose matchers run only when the strict tiers found fewer
    /// commands than this: with a handful of real matches in hand, a typo
    /// or scattered-letter match would only add noise below them.
    private static let fuzzyTierThreshold = 8

    private var cachedDescriptors: [CachedDescriptor]? {
        didSet { cachedDescriptorIndex = nil }
    }
    /// Command id -> position in `cachedDescriptors`, built with it, so an
    /// entry id check (`hasCommand`) costs a lookup on every row of a search
    /// instead of a walk of every command.
    private var cachedDescriptorIndex: [String: Int]?
    private var cacheInvalidationObserver: NSObjectProtocol?
    private var screenChangeObserver: NSObjectProtocol?
    private var libraryObserver: NSObjectProtocol?

    private init() {
        cacheInvalidationObserver = NotificationCenter.default.addObserver(
            forName: .extensionStateChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            withMainThreadIsolation {
                self?.cachedDescriptors = nil
            }
        }
        // Window Snap command availability depends on the display layout, so a
        // display (dis)connect must invalidate the cache — otherwise those
        // commands go stale until the next extension-state change.
        // Quicklinks, snippets, scripts and the rest of the library change
        // while Droppy runs; their commands are part of this same cache.
        libraryObserver = NotificationCenter.default.addObserver(
            forName: ThunderstormLibrary.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            withMainThreadIsolation {
                self?.cachedDescriptors = nil
            }
        }
        screenChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            withMainThreadIsolation {
                self?.cachedDescriptors = nil
            }
        }
    }

    func searchResults(matching query: String, usageStore: ThunderstormUsageStore) -> [ThunderstormSearchResult] {
        let normalizedQuery = normalized(query)
        guard !normalizedQuery.isEmpty else { return [] }

        let tokens = normalizedQuery
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !$0.isEmpty }

        let libraryRows = ThunderstormLibrary.providers.flatMap { provider in
            provider.queryResults(for: query).map { row in
                row.replacing(score: row.score + usageStore.boost(for: row.id))
            }
        }

        let descriptors = resolvedDescriptors()
        var scores = [Double](repeating: 0, count: descriptors.count)
        var strictMatches = 0
        for index in descriptors.indices {
            let score = strictScore(for: descriptors[index], normalizedQuery: normalizedQuery, tokens: tokens)
            scores[index] = score
            if score > 0 { strictMatches += 1 }
        }
        if strictMatches < Self.fuzzyTierThreshold {
            // The query's characters once per search, and one set of rows
            // for every typo check of it.
            let preparedQuery = ThunderstormFuzzyMatch.PreparedQuery(normalizedQuery)
            let scratch = ThunderstormFuzzyMatch.TypoScratch()
            for index in descriptors.indices where scores[index] == 0 {
                scores[index] = Self.fuzzyScore(for: descriptors[index], query: preparedQuery, scratch: scratch)
            }
        }

        var results = libraryRows
        for index in descriptors.indices where scores[index] > 0 {
            let cached = descriptors[index]
            results.append(ThunderstormSearchResult(
                kind: .command,
                title: cached.descriptor.title,
                subtitle: cached.descriptor.subtitle,
                detail: cached.descriptor.detail,
                url: nil,
                command: nil,
                commandID: cached.descriptor.id,
                quitBundleIdentifier: nil,
                score: scores[index] + usageStore.boost(for: UsageKey.command(cached.descriptor.id)),
                isRunning: false,
                symbolName: cached.descriptor.symbolName,
                integrationID: nil,
                settingsSearchEntryID: nil
            ))
        }
        return results
    }

    private func resolvedDescriptors() -> [CachedDescriptor] {
        if let cachedDescriptors { return cachedDescriptors }
        let descriptors = activeDescriptors().map { descriptor in
            let normalizedTitle = normalized(descriptor.title)
            return CachedDescriptor(
                descriptor: descriptor,
                normalizedTitle: normalizedTitle,
                normalizedSubtitle: normalized(descriptor.subtitle),
                normalizedDetail: normalized(descriptor.detail),
                normalizedKeywords: descriptor.keywords.map(normalized),
                initials: ThunderstormFuzzyMatch.boundaryInitials(descriptor.title),
                fuzzyTitle: ThunderstormFuzzyMatch.PreparedValue(normalizedTitle)
            )
        }
        cachedDescriptors = descriptors
        return descriptors
    }

    private func descriptorIndex() -> [String: Int] {
        if let cachedDescriptorIndex { return cachedDescriptorIndex }
        var index: [String: Int] = [:]
        for (position, cached) in resolvedDescriptors().enumerated() where index[cached.descriptor.id] == nil {
            index[cached.descriptor.id] = position
        }
        cachedDescriptorIndex = index
        return index
    }

    /// The command behind `id`, while it is available.
    func descriptor(forCommandID id: String) -> ThunderstormCommandDescriptor? {
        guard let position = descriptorIndex()[id] else { return nil }
        let descriptors = resolvedDescriptors()
        return descriptors.indices.contains(position) ? descriptors[position].descriptor : nil
    }

    /// The commands of one family, by id prefix ("quicklink:", "windowSnap."),
    /// for a section of the launcher's list.
    func descriptors(withIDPrefix prefix: String) -> [ThunderstormCommandDescriptor] {
        resolvedDescriptors().compactMap { $0.descriptor.id.hasPrefix(prefix) ? $0.descriptor : nil }
    }

    /// The Mac's own commands (`system.*`), each of which can be switched off
    /// on its own on Thunderstorm's Search results page.
    var systemDescriptors: [ThunderstormCommandDescriptor] {
        descriptors(withIDPrefix: "system.")
    }

    // MARK: Favourites

    /// Whether `id` is one of the commands the launcher always offers (the
    /// list `searchResults` ranks), rather than a row that exists for one
    /// query only (a quicklink with its argument, a window, a menu item).
    /// Only those can be pinned.
    func hasCommand(_ id: String) -> Bool {
        descriptorIndex()[id] != nil
    }

    /// A pinned command's row in the idle listing, the same row a search
    /// finds it as. Nil while the command is not available (its droplet
    /// switched off, its extension removed); the pin is kept for when it is.
    func favoriteResult(forCommandID id: String) -> ThunderstormSearchResult? {
        if let descriptor = descriptor(forCommandID: id) {
            return ThunderstormSearchResult(
                kind: .command,
                title: descriptor.title,
                subtitle: descriptor.subtitle,
                detail: descriptor.detail,
                url: nil,
                command: nil,
                commandID: descriptor.id,
                quitBundleIdentifier: nil,
                score: 0,
                isRunning: false,
                symbolName: descriptor.symbolName,
                integrationID: nil,
                settingsSearchEntryID: nil
            )
        }
        return nil
    }

    func execute(commandID: String) -> Bool {
        // Apps and system actions: a command that asks first (restart, empty
        // the Trash…) or opens a screen of its own (the uninstaller) starts
        // with the launcher up, so a Cancel leaves it as it was.
        if ThunderstormSystemCommands.runInLauncher(commandID) { return true }
        guard let action = action(for: commandID) else { return false }
        ThunderstormWindowController.shared.dismissForExternalAction(action)
        return true
    }

    // MARK: Launcher bridge

    /// Every command available right now, for a droplet launcher's catalog
    /// (`DroppyLauncherBridge`). The same list `searchResults` ranks.
    var launcherDescriptors: [ThunderstormCommandDescriptor] {
        resolvedDescriptors().map(\.descriptor)
    }

    /// The command's action, for a caller that owns its own window and
    /// dismissal. `execute(commandID:)` is Thunderstorm's.
    func launcherAction(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        action(for: commandID)
    }

    private func activeDescriptors() -> [ThunderstormCommandDescriptor] {
        var descriptors: [ThunderstormCommandDescriptor] = []

        // System power / lock commands — always available.
        descriptors.append(contentsOf: systemCommandDescriptors())

        if isExtensionActive(.voiceTranscribe) {
            descriptors.append(
                ThunderstormCommandDescriptor(
                    id: "voiceTranscribe.quickRecord",
                    title: String(localized: "Quick Record"),
                    subtitle: commandSubtitle(
                        productTitle: "Voice Transcribe",
                        shortcut: VoiceTranscribeManager.shared.quickRecordShortcut
                    ),
                    detail: String(localized: "Start or stop a visible Voice Transcribe recording session"),
                    symbolName: "waveform.badge.mic",
                    keywords: searchableAliases([
                        "voice transcribe",
                        "quick record",
                        "quickrecord",
                        "record voice",
                        "dictation",
                        "transcribe audio"
                    ]),
                    rankingBias: 42
                )
            )
            descriptors.append(
                ThunderstormCommandDescriptor(
                    id: "voiceTranscribe.invisiRecord",
                    title: String(localized: "Invisi-record"),
                    subtitle: commandSubtitle(
                        productTitle: "Voice Transcribe",
                        shortcut: VoiceTranscribeManager.shared.invisiRecordShortcut
                    ),
                    detail: String(localized: "Start or stop invisible background voice transcription"),
                    symbolName: "mic.badge.plus",
                    keywords: searchableAliases([
                        "voice transcribe",
                        "invisi record",
                        "invisi-record",
                        "invisirecord",
                        "hidden recording",
                        "background recording",
                        "transcribe audio"
                    ]),
                    rankingBias: 40
                )
            )
        }

        if isExtensionActive(.elementCapture) {
            descriptors.append(contentsOf: ElementCaptureMode.allCases.filter { $0.isAvailable }.enumerated().map { entry in
                let (index, mode) = entry
                return ThunderstormCommandDescriptor(
                    id: "elementCapture.\(mode.rawValue)",
                    title: String(localized: "Capture \(mode.displayName)"),
                    subtitle: commandSubtitle(
                        productTitle: "Element Capture",
                        shortcut: ElementCaptureManager.shared.shortcut(for: mode)
                    ),
                    detail: String(localized: "Start \(mode.displayName) capture"),
                    symbolName: mode.icon,
                    keywords: elementCaptureKeywords(for: mode),
                    rankingBias: 34 - Double(index)
                )
            })
        }

        if isExtensionActive(.ring) {
            descriptors.append(
                ThunderstormCommandDescriptor(
                    id: "ring.open",
                    title: String(localized: "Open Action Ring"),
                    subtitle: commandSubtitle(
                        productTitle: "Action Ring",
                        shortcut: RingManager.shared.shortcut
                    ),
                    detail: String(localized: "Open the ring of actions in the middle of the screen"),
                    symbolName: "circle.circle",
                    keywords: searchableAliases([
                        "ring",
                        "radial menu",
                        "wheel",
                        "actions"
                    ]),
                    rankingBias: 36
                )
            )
        }

        // Window management: Thunderstorm's own commands, sharing Window
        // Snap's engine and ids, whether or not that droplet is on.
        descriptors.append(contentsOf: ThunderstormWindowCommands.descriptors())

        if isExtensionActive(.todo) {
            descriptors.append(
                ThunderstormCommandDescriptor(
                    id: "todo.quickOpen",
                    title: String(localized: "Quick Open Tasks"),
                    subtitle: commandSubtitle(
                        productTitle: "ToDo",
                        shortcut: ToDoManager.shared.quickOpenShortcut
                    ),
                    detail: String(localized: "Open the Tasks input on the current display"),
                    symbolName: "checklist",
                    keywords: searchableAliases([
                        "todo",
                        "quick open",
                        "task input",
                        "upcoming",
                        "reminders"
                    ]),
                    rankingBias: 35
                )
            )
        }

        descriptors.append(contentsOf: ThunderstormLibrary.providers.flatMap(\.commandDescriptors))

        if isExtensionActive(.quickshare) {
            descriptors.append(
                ThunderstormCommandDescriptor(
                    id: "quickshare.open",
                    title: String(localized: "Open Allie Cloud"),
                    subtitle: "Allie Cloud",
                    detail: String(localized: "Open the Allie Cloud manager"),
                    symbolName: "drop.fill",
                    keywords: searchableAliases([
                        "quickshare",
                        "share",
                        "upload",
                        "link sharing",
                        "file sharing"
                    ]),
                    rankingBias: 28
                )
            )
        }

        return descriptors
    }

    /// The Mac's own commands and the Stay Awake droplet's, each a real
    /// entry (`ThunderstormSystemCommands`).
    private func systemCommandDescriptors() -> [ThunderstormCommandDescriptor] {
        ThunderstormSystemCommands.descriptors()
    }

    private func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        if let systemAction = ThunderstormSystemCommands.action(for: commandID) {
            return systemAction
        }
        switch commandID {
        case "voiceTranscribe.quickRecord":
            return {
                VoiceTranscribeManager.shared.runQuickRecordFromThunderstorm()
            }
        case "voiceTranscribe.invisiRecord":
            return {
                VoiceTranscribeManager.shared.runInvisiRecordFromThunderstorm()
            }
        case "todo.quickOpen":
            return {
                ToDoManager.shared.triggerQuickOpenFromThunderstorm()
            }
        case "quickshare.open":
            return {
                QuickshareManagerWindowController.show()
            }
        case "ring.open":
            return {
                RingManager.shared.present()
            }
        default:
            if let provider = ThunderstormLibrary.provider(for: commandID) {
                return provider.action(for: commandID)
            }

            if commandID.hasPrefix("eject:") {
                let path = String(commandID.dropFirst("eject:".count))
                return { ThunderstormSystemActions.eject(URL(fileURLWithPath: path)) }
            }

            if commandID.hasPrefix("uninstall:") {
                // The review of the app and its leftovers, never a silent move.
                let path = String(commandID.dropFirst("uninstall:".count))
                return { ThunderstormUninstaller.review(appAt: URL(fileURLWithPath: path)) }
            }

            if let mode = elementCaptureMode(for: commandID) {
                return {
                    ElementCaptureManager.shared.startCaptureMode(mode: mode)
                }
            }

            if let windowAction = ThunderstormWindowCommands.action(for: commandID) {
                return windowAction
            }

            return nil
        }
    }

    /// Every tier but the loose ones (`fuzzyScore`), which the caller runs
    /// only while these found few commands. Zero when nothing matched.
    private func strictScore(
        for cached: CachedDescriptor,
        normalizedQuery: String,
        tokens: [String]
    ) -> Double {
        let normalizedTitle = cached.normalizedTitle
        let normalizedSubtitle = cached.normalizedSubtitle
        let normalizedDetail = cached.normalizedDetail
        let normalizedKeywords = cached.normalizedKeywords

        // `rankingBias` breaks ties between commands that already matched. It
        // used to seed the score instead, and because every bias is positive
        // and the caller admits anything above zero, every command matched
        // every query: typing "weeklies" listed Quick Record, Invisi-record,
        // Capture Color Picker and Snap Display 1 with no textual relevance at
        // all. Earn a match on text first, add the bias after.
        var score = 0.0

        if normalizedTitle == normalizedQuery {
            score += 1960
        }
        if normalizedTitle.hasPrefix(normalizedQuery) {
            score += 1520
        }
        if containsWordPrefix(normalizedTitle, query: normalizedQuery) {
            score += 1160
        }
        if normalizedTitle.contains(normalizedQuery) {
            score += 720
        }
        if normalizedSubtitle.contains(normalizedQuery) {
            score += 280
        }
        if normalizedDetail.contains(normalizedQuery) {
            score += 180
        }

        // Keywords are synonyms of the title, so the best one counts once. They
        // used to add up, and a substring counted at any length: "e" is inside
        // nearly every English keyword, so a command with five keywords earned
        // 2300 for a letter and buried the apps the query was typed for. A
        // substring now needs three letters to mean anything.
        var bestKeywordScore = 0.0
        for keyword in normalizedKeywords {
            if keyword == normalizedQuery {
                bestKeywordScore = max(bestKeywordScore, 1040)
            } else if keyword.hasPrefix(normalizedQuery) {
                bestKeywordScore = max(bestKeywordScore, 820)
            } else if normalizedQuery.count >= 3, keyword.contains(normalizedQuery) {
                bestKeywordScore = max(bestKeywordScore, 460)
            }
        }
        score += bestKeywordScore

        for token in tokens where token != normalizedQuery {
            if normalizedTitle.contains(token) {
                score += 120
            }
            if normalizedSubtitle.contains(token) || normalizedDetail.contains(token) {
                score += 75
            }
            if normalizedKeywords.contains(where: { $0.contains(token) }) {
                score += 165
            }
        }

        // Initials of the words and CamelCase humps ("ls" for Lock Screen)
        // are deliberate: the word-prefix tier.
        if score == 0, ThunderstormFuzzyMatch.initialsMatch(initials: cached.initials, query: normalizedQuery) {
            score = 1160
        }
        guard score > 0 else { return 0 }
        return score + cached.descriptor.rankingBias
    }

    /// When nothing named the command: one typo in a query of four letters or
    /// more, then the query's letters in order. Below every real match and
    /// without the ranking bias, so a fuzzy hit never outranks a prefix hit.
    private static func fuzzyScore(
        for cached: CachedDescriptor,
        query: ThunderstormFuzzyMatch.PreparedQuery,
        scratch: ThunderstormFuzzyMatch.TypoScratch
    ) -> Double {
        if ThunderstormFuzzyMatch.isOneTypoMatch(cached.fuzzyTitle, query: query, scratch: scratch) {
            return 300
        }
        if ThunderstormFuzzyMatch.isScatteredMatch(cached.fuzzyTitle, query: query) {
            return 60
        }
        return 0
    }

    private func isExtensionActive(_ extensionType: ExtensionType) -> Bool {
        guard !extensionType.isRemoved else { return false }

        switch extensionType {
        case .voiceTranscribe:
            return extensionType.isInstalledInSystem
        case .elementCapture, .windowSnap, .quickshare:
            return true
        case .todo:
            return UserDefaults.standard.preference(
                AppPreferenceKey.todoInstalled,
                default: PreferenceDefault.todoInstalled
            ) && UserDefaults.standard.preference(
                AppPreferenceKey.todoEnabled,
                default: PreferenceDefault.todoEnabled
            )
        default:
            return extensionType.isInstalledInSystem
        }
    }

    private func commandSubtitle(productTitle: String, shortcut: SavedShortcut?) -> String {
        guard let shortcut else { return productTitle }
        return String(localized: "\(productTitle) • \(shortcut.description)")
    }

    private func elementCaptureMode(for commandID: String) -> ElementCaptureMode? {
        let prefix = "elementCapture."
        guard commandID.hasPrefix(prefix) else { return nil }
        return ElementCaptureMode(rawValue: String(commandID.dropFirst(prefix.count)))
    }

    private func elementCaptureKeywords(for mode: ElementCaptureMode) -> [String] {
        let englishAlias = englishElementCaptureModeAlias(for: mode)
        var keywords = searchableAliases(["element capture", "capture", "screenshot"])
        keywords.append(mode.displayName)
        keywords.append(contentsOf: [
            englishAlias,
            "capture \(englishAlias)",
            "screenshot \(englishAlias)"
        ])
        return deduplicatedAliases(keywords)
    }

    private func englishElementCaptureModeAlias(for mode: ElementCaptureMode) -> String {
        switch mode {
        case .element: return "element"
        case .area: return "area"
        case .fullscreen: return "fullscreen"
        case .window: return "window"
        case .scrolling: return "scrolling"
        case .colorPicker: return "color picker"
        case .allInOne: return "all-in-one capture toolbar"
        case .recording: return "screen recording"
        case .watch: return "watch screen area"
        }
    }

    private func searchableAliases(_ resources: [LocalizedStringResource]) -> [String] {
        deduplicatedAliases(resources.map { String(localized: $0) } + resources.map(\.key))
    }

    private func deduplicatedAliases(_ aliases: [String]) -> [String] {
        var seen = Set<String>()
        return aliases.filter { alias in
            let normalizedAlias = normalized(alias)
            return normalizedAlias.isEmpty == false && seen.insert(normalizedAlias).inserted
        }
    }

    private func containsWordPrefix(_ value: String, query: String) -> Bool {
        ThunderstormStringUtilities.containsWordPrefix(value, query: query)
    }

    private func normalized(_ value: String) -> String {
        ThunderstormStringUtilities.normalized(value)
    }
}
