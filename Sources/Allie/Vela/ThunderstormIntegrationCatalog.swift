import Foundation
import DroppyKit
import SwiftUI

/// Shorthand for the canonical usage-store key vocabulary. Boost lookups and
/// `ThunderstormSearchResult.id` are built from the same functions so they
/// cannot drift apart the way they had.
private typealias UsageKey = ThunderstormSearchResult.UsageIdentifier

@MainActor
final class ThunderstormIntegrationCatalog {
    static let shared = ThunderstormIntegrationCatalog()
    private var cachedDescriptors: [ThunderstormIntegrationDescriptor]?
    private var cachedDescriptorLookup: [String: ThunderstormIntegrationDescriptor] = [:]
    private lazy var settingsSearchTerms = searchableAliases([
        "setting", "settings", "config", "configure", "preferences", "options"
    ])
    private lazy var droppySettingsSearchTerms = searchableAliases([
        "droppy", "droppy settings", "preferences"
    ])
    private lazy var dropletSearchTerms = searchableAliases([
        "droplet", "droplets", "extension", "extensions"
    ])
    private lazy var widgetSearchTerms = searchableAliases([
        "live", "widget", "open", "show"
    ])

    private var observersInstalled = false
    private struct ThunderstormIntegrationCatalogPreferenceSnapshot: Equatable {
        var installedEnabledPairs: [String]
        static func current() -> Self {
            let defaults = UserDefaults.standard
            return Self(installedEnabledPairs: [
                AppPreferenceKey.terminalNotchInstalled, AppPreferenceKey.terminalNotchEnabled,
                AppPreferenceKey.cameraInstalled, AppPreferenceKey.cameraEnabled,
                AppPreferenceKey.notificationHUDInstalled, AppPreferenceKey.notificationHUDEnabled,
                AppPreferenceKey.caffeineInstalled, AppPreferenceKey.caffeineEnabled,
                AppPreferenceKey.pomodoroInstalled, AppPreferenceKey.pomodoroEnabled,
                AppPreferenceKey.todoInstalled, AppPreferenceKey.todoEnabled,
                AppPreferenceKey.betterMiceInstalled, AppPreferenceKey.betterMiceEnabled,
                AppPreferenceKey.weatherEnabled
            ].map { key in
                if let value = defaults.object(forKey: key) {
                    return "\(key)=\(String(describing: value))"
                }
                return "\(key)=nil"
            })
        }
    }
    private var lastPreferenceSnapshot: ThunderstormIntegrationCatalogPreferenceSnapshot?

    private init() {
        installObserversIfNeeded()
    }

    private func installObserversIfNeeded() {
        guard !observersInstalled else { return }
        observersInstalled = true

        NotificationCenter.default.addObserver(forName: .extensionStateChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.invalidateCache()
            }
        }
        // A droplet switching on or off does not post `.extensionStateChanged`,
        // so without this the droplet widgets added to `buildAllDescriptors`
        // would only appear once something else happened to invalidate the
        // cache — the same staleness the Widgets page had to be taught about.
        NotificationCenter.default.addObserver(forName: .dropletWidgetCatalogChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.invalidateCache()
            }
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let snapshot = ThunderstormIntegrationCatalogPreferenceSnapshot.current()
                guard snapshot != self.lastPreferenceSnapshot else { return }
                self.lastPreferenceSnapshot = snapshot
                self.invalidateCache()
            }
        }
    }

    func descriptor(for id: String) -> ThunderstormIntegrationDescriptor? {
        _ = allDescriptors()
        return cachedDescriptorLookup[id]
    }

    func searchResults(matching query: String, usageStore: ThunderstormUsageStore) -> [ThunderstormSearchResult] {
        let normalizedQuery = normalized(query)
        guard !normalizedQuery.isEmpty else { return [] }

        let tokens = normalizedQuery
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !$0.isEmpty }

        return activeDescriptors()
            .compactMap { descriptor in
                guard descriptor.isSearchableFromLauncher else { return nil }
                let score = score(for: descriptor, normalizedQuery: normalizedQuery, tokens: tokens)
                guard score > 0 else { return nil }

                return ThunderstormSearchResult(
                    kind: .integration,
                    title: descriptor.title,
                    subtitle: descriptor.subtitle,
                    detail: descriptor.detail,
                    url: nil,
                    command: nil,
                    commandID: nil,
                    quitBundleIdentifier: nil,
                    score: score + usageStore.boost(for: UsageKey.integration(descriptor.id)),
                    isRunning: false,
                    symbolName: descriptor.symbolName,
                    integrationID: descriptor.id,
                    settingsSearchEntryID: nil
                )
            }
    }

    /// Every surface a launcher can list right now, for a droplet launcher's
    /// catalog (`DroppyLauncherBridge`). The same set `searchResults` ranks.
    var launcherDescriptors: [ThunderstormIntegrationDescriptor] {
        activeDescriptors().filter(\.isSearchableFromLauncher)
    }

    /// Every droplet that puts something in Thunderstorm's results right now
    /// (its settings page, its widget, and through those its commands and
    /// stored content), once each, in catalog order. The keys the settings
    /// page offers a switch for.
    func searchableDropletKeys() -> [String] {
        var seen = Set<String>()
        return activeDescriptors().compactMap { descriptor in
            guard descriptor.isSearchableFromLauncher,
                  case .droplet(let key)? = ThunderstormSearchSources.owner(of: descriptor),
                  seen.insert(key).inserted else { return nil }
            return key
        }
    }

    private func activeDescriptors() -> [ThunderstormIntegrationDescriptor] {
        allDescriptors().filter { descriptor in
            if let shelfWidgetType = descriptor.shelfWidgetType, descriptor.kind == .widget {
                return ShelfWidgetsRegistry.availability(for: shelfWidgetType).isAvailable
            }

            guard let extensionType = descriptor.extensionType else {
                return true
            }

            return isActive(extensionType)
        }
    }

    private func allDescriptors() -> [ThunderstormIntegrationDescriptor] {
        if let cachedDescriptors {
            return cachedDescriptors
        }

        let descriptors = buildAllDescriptors()
        cachedDescriptors = descriptors
        cachedDescriptorLookup = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.id, $0) })
        return descriptors
    }

    private func buildAllDescriptors() -> [ThunderstormIntegrationDescriptor] {
        var descriptors: [ThunderstormIntegrationDescriptor] = []

        descriptors.append(
            ThunderstormIntegrationDescriptor(
                id: "builtin-settings:droppy-app",
                kind: .settings,
                title: String(localized: "Allie Settings"),
                subtitle: String(localized: "Open Allie settings inside Vela"),
                detail: String(localized: "Browse and change Allie settings without leaving Vela"),
                symbolName: "gearshape.2.fill",
                keywords: searchableAliases([
                    "droppy settings", "settings", "preferences", "droppy preferences", "options", "configure droppy"
                ]),
                preferredBodyHeight: 586,
                extensionTypeRaw: nil,
                shelfWidgetTypeRaw: nil,
                builtInSettingsKind: .droppyApp,
                relatedDescriptorID: nil
            )
        )

        descriptors.append(
            ThunderstormIntegrationDescriptor(
                id: "builtin-settings:droplets-library",
                kind: .settings,
                title: String(localized: "Show All Droplets"),
                subtitle: String(localized: "Browse, install, uninstall, and manage droplets"),
                detail: String(localized: "See every droplet available in Allie without leaving Vela"),
                symbolName: "square.grid.2x2.fill",
                keywords: searchableAliases([
                    "droplets",
                    "extensions",
                    "show all droplets",
                    "show all extensions",
                    "manage droplets",
                    "manage extensions",
                    "install droplets",
                    "install extensions"
                ]),
                preferredBodyHeight: builtInSettingsBodyHeight(for: .dropletsLibrary),
                extensionTypeRaw: nil,
                shelfWidgetTypeRaw: nil,
                builtInSettingsKind: .dropletsLibrary,
                relatedDescriptorID: nil
            )
        )

        // `allDescriptors()`, not `descriptors`: the latter is Droppy's own
        // widgets only, which left every installed droplet's shelf widget
        // unsearchable here however many droplet-widget branches this file
        // already answers for. The registry's list is the same "every widget"
        // list the shelf pickers use, and a droplet widget is present in it
        // exactly while its droplet is running — the same availability rule
        // `activeDescriptors()` applies below.
        let widgetDescriptors = ShelfWidgetsRegistry.allDescriptors().map { makeWidgetDescriptor(for: $0) }
        descriptors.append(contentsOf: widgetDescriptors)

        let extensionTypes = ExtensionType.allCases.filter { extensionType in
            extensionType != .finderServices &&
            ExtensionRegistry.shared.definition(for: extensionType.rawValue) != nil
        }

        for extensionType in extensionTypes {
            descriptors.append(makeSettingsDescriptor(for: extensionType))
        }

        return descriptors
    }

    private func makeWidgetDescriptor(for descriptor: ShelfWidgetDescriptor) -> ThunderstormIntegrationDescriptor {
        ThunderstormIntegrationDescriptor(
            id: "widget:\(descriptor.type.rawValue)",
            kind: .widget,
            title: descriptor.title,
            subtitle: String(localized: "Live widget"),
            detail: descriptor.subtitle,
            symbolName: descriptor.icon,
            keywords: widgetKeywords(for: descriptor.type),
            preferredBodyHeight: widgetBodyHeight(for: descriptor.type),
            extensionTypeRaw: backingExtensionType(for: descriptor.type)?.rawValue,
            shelfWidgetTypeRaw: descriptor.type.rawValue,
            builtInSettingsKind: nil,
            relatedDescriptorID: relatedSettingsDescriptorID(for: descriptor.type)
        )
    }

    private func makeSettingsDescriptor(for extensionType: ExtensionType) -> ThunderstormIntegrationDescriptor {
        ThunderstormIntegrationDescriptor(
            id: "settings:\(extensionType.rawValue)",
            kind: .settings,
            title: settingsTitle(for: extensionType),
            subtitle: settingsSubtitle(for: extensionType),
            detail: extensionType.subtitle,
            symbolName: "slider.horizontal.3",
            keywords: settingsKeywords(for: extensionType),
            preferredBodyHeight: settingsBodyHeight(for: extensionType),
            extensionTypeRaw: extensionType.rawValue,
            shelfWidgetTypeRaw: widgetType(for: extensionType)?.rawValue,
            builtInSettingsKind: nil,
            relatedDescriptorID: widgetType(for: extensionType).map { "widget:\($0.rawValue)" }
        )
    }

    private func score(
        for descriptor: ThunderstormIntegrationDescriptor,
        normalizedQuery: String,
        tokens: [String]
    ) -> Double {
        let normalizedTitle = normalized(descriptor.title)
        let normalizedSubtitle = normalized(descriptor.subtitle)
        let normalizedDetail = normalized(descriptor.detail)
        let normalizedKeywords = descriptor.keywords.map(normalized)

        var score = 0.0

        if normalizedTitle == normalizedQuery {
            score += 1900
        }
        if normalizedTitle.hasPrefix(normalizedQuery) {
            score += 1480
        }
        if containsWordPrefix(normalizedTitle, query: normalizedQuery) {
            score += 1080
        }
        if normalizedTitle.contains(normalizedQuery) {
            score += 640
        }
        if normalizedSubtitle.contains(normalizedQuery) {
            score += 240
        }
        if normalizedDetail.contains(normalizedQuery) {
            score += 180
        }

        // The best keyword counts once, and a substring needs three letters
        // (see `ThunderstormCommandCatalog.score`).
        var bestKeywordScore = 0.0
        for keyword in normalizedKeywords {
            if keyword == normalizedQuery {
                bestKeywordScore = max(bestKeywordScore, 980)
            } else if keyword.hasPrefix(normalizedQuery) {
                bestKeywordScore = max(bestKeywordScore, 760)
            } else if normalizedQuery.count >= 3, keyword.contains(normalizedQuery) {
                bestKeywordScore = max(bestKeywordScore, 420)
            }
        }
        score += bestKeywordScore

        for token in tokens where token != normalizedQuery {
            if normalizedTitle.contains(token) {
                score += 110
            }
            if normalizedSubtitle.contains(token) || normalizedDetail.contains(token) {
                score += 70
            }
            if normalizedKeywords.contains(where: { $0.contains(token) }) {
                score += 150
            }
        }

        if descriptor.kind == .settings, settingsSearchTerms.contains(where: { normalizedQuery.contains(normalized($0)) }) {
            score += 520
        }
        if descriptor.builtInSettingsKind == .droppyApp,
           droppySettingsSearchTerms.contains(where: { normalized($0) == normalizedQuery }) {
            score += 900
        }
        if descriptor.builtInSettingsKind == .dropletsLibrary,
           dropletSearchTerms.contains(where: { normalizedQuery.contains(normalized($0)) }) {
            score += 1100
        }
        if descriptor.kind == .widget,
           widgetSearchTerms.contains(where: { normalizedQuery.contains(normalized($0)) }) {
            score += 180
        }

        return score
    }

    private func relatedSettingsDescriptorID(for widgetType: ShelfWidgetType) -> String? {
        backingExtensionType(for: widgetType).map { "settings:\($0.rawValue)" }
    }

    private func widgetBodyHeight(for widgetType: ShelfWidgetType) -> CGFloat {
        switch widgetType {
        case .files:
            return 360
        case .weather:
            return 180
        case .media:
            return 220
        case .notifications:
            return 404
        case .voiceTranscribe:
            return 176
        case .highAlert:
            return 320
        case .terminal:
            return 336
        case .pomodoro:
            return 324
        case .camera:
            return 348
        case .tasksCalendar:
            return 456
        case .notes, .obsidian:
            return 420
        case .tasks:
            return 220
        case .thaw:
            return 348
        case .aiCodingHUD:
            return 400
        case .mechey:
            return 320
        case .clipboard:
            return 420
        case .systemStats:
            return 200
        case .ocr:
            return 420
        case .audioControl:
            return 300
        case .backgroundRemoval, .cleaner:
            return 200
                default:
            // An external droplet's widget. Its declared content height when it
            // fixed one, and the same fallback a list widget gets when it did
            // not: Thunderstorm renders a preview at a fixed height, so there
            // is no measurement to fall back to here.
            ShelfWidgetType.assertUnhandledIsDroplet(widgetType)
            return widgetType.dropletLayout?.contentHeight ?? 320
}
    }

    private func builtInSettingsBodyHeight(for kind: ThunderstormBuiltInSettingsKind) -> CGFloat {
        switch kind {
        case .droppyApp:
            return 586
        case .dropletsLibrary:
            return 628
        }
    }

    private func settingsBodyHeight(for extensionType: ExtensionType) -> CGFloat {
        switch extensionType {
        case .todo:
            return 720
        case .windowSnap, .elementCapture, .voiceTranscribe, .notificationHUD, .quickshare, .terminalNotch, .localsend, .ring, .emojiPicker, .macDuo, .cleaner, .windowSwitcher, .mcp:
            return 620
        case .camera, .betterMice, .caffeine:
            return 600
        case .pomodoro:
            return 560
        case .aiBackgroundRemoval, .alfred, .finder, .finderServices, .lyrics, .spotify, .ffmpegVideoCompression, .ghostscriptPDFCompression, .fileConverter, .appleMusic, .thunderstorm, .kaset:
            return 520
        case .notes:
            return 520
        case .obsidian:
            return 620
        case .meetingControls:
            return 700
        case .thaw:
            return 560
        case .aiCodingHUD:
            return 560
        case .mechey:
            return 560
        case .weather:
            return 580
        case .systemStats:
            return 520
        case .ocr:
            return 620
        case .audioControl:
            return 560
        }
    }

    private func backingExtensionType(for widgetType: ShelfWidgetType) -> ExtensionType? {
        switch widgetType {
        case .notifications:
            return .notificationHUD
        case .highAlert:
            return .caffeine
        case .terminal:
            return .terminalNotch
        case .pomodoro:
            return .pomodoro
        case .camera:
            return .camera
        case .voiceTranscribe:
            return .voiceTranscribe
        case .tasksCalendar:
            return .todo
        case .notes:
            return .notes
        case .obsidian:
            return .obsidian
        case .tasks:
            return .todo
        case .media:
            return nil
        case .files:
            return .finder
        case .weather:
            return .weather
        case .systemStats:
            return .systemStats
        case .ocr:
            return .ocr
        case .thaw:
            return .thaw
        case .aiCodingHUD:
            return .aiCodingHUD
        case .mechey:
            return .mechey
        case .audioControl:
            return .audioControl
        case .backgroundRemoval:
            return .aiBackgroundRemoval
        case .cleaner:
            return .cleaner
        case .clipboard:
            return nil
                default:
            // An external droplet is not one of Droppy's own products, so it
            // has no ExtensionType and no Settings page to deep link into.
            ShelfWidgetType.assertUnhandledIsDroplet(widgetType)
            return nil
}
    }

    private func widgetType(for extensionType: ExtensionType) -> ShelfWidgetType? {
        switch extensionType {
        case .notificationHUD:
            return .notifications
        case .caffeine:
            return .highAlert
        case .terminalNotch:
            return .terminal
        case .pomodoro:
            return .pomodoro
        case .camera:
            return .camera
        case .voiceTranscribe:
            return .voiceTranscribe
        case .todo:
            return .tasksCalendar
        case .notes:
            return .notes
        case .obsidian:
            return .obsidian
        case .spotify, .appleMusic, .kaset:
            return .media
        case .weather:
            return .weather
        case .systemStats:
            return .systemStats
        case .thaw:
            return .thaw
        case .aiCodingHUD:
            return .aiCodingHUD
        case .mechey:
            return .mechey
        case .ocr:
            return .ocr
        case .audioControl:
            return .audioControl
        case .aiBackgroundRemoval:
            return .backgroundRemoval
        case .cleaner:
            return .cleaner
        case .finder:
            return .files
        case .alfred,
             .betterMice,
             .elementCapture,
             .ffmpegVideoCompression,
             .fileConverter,
             .finderServices,
             .ghostscriptPDFCompression,
             .localsend,
             .lyrics,
             .meetingControls,
             .quickshare,
             .thunderstorm,
             .windowSnap,
             .ring,
             .emojiPicker,
             .macDuo,
             .windowSwitcher,
             .mcp:
            return nil
        }
    }

    private func settingsTitle(for extensionType: ExtensionType) -> String {
        switch extensionType {
        case .spotify, .appleMusic, .alfred, .finder, .lyrics, .quickshare:
            return extensionType.title
        default:
            return String(localized: "\(extensionType.title) Settings")
        }
    }

    private func settingsSubtitle(for extensionType: ExtensionType) -> String {
        switch extensionType {
        case .spotify:
            return String(localized: "Connection and Spotify controls")
        case .appleMusic:
            return String(localized: "Apple Music integration details")
        case .alfred:
            return String(localized: "Workflow setup and install details")
        case .finder:
            return String(localized: "Finder and setup guide")
        case .lyrics:
            return String(localized: "Lyrics companion settings")
        case .quickshare:
            return String(localized: "Sharing and upload behavior")
        default:
            return String(localized: "Change variables inside Vela")
        }
    }

    private func settingsKeywords(for extensionType: ExtensionType) -> [String] {
        var keywords = extensionKeywords(for: extensionType)
        keywords.append(contentsOf: searchableAliases(["settings", "config", "configure", "preferences"]))
        return keywords
    }

    private func widgetKeywords(for widgetType: ShelfWidgetType) -> [String] {
        switch widgetType {
        case .files:
            return searchableAliases(["files", "tray", "folders", "documents", "finder"])
        case .weather:
            return searchableAliases(["weather", "forecast", "temperature", "conditions"])
        case .media:
            return searchableAliases(["media", "music", "now playing", "spotify", "apple music", "playback"])
        case .notifications:
            return searchableAliases(["notifications", "notify", "notify me", "alerts", "messages"])
        case .voiceTranscribe:
            return searchableAliases(["voice", "transcribe", "speech", "dictation", "record", "microphone"])
        case .highAlert:
            return searchableAliases(["stay awake", "high alert", "hi", "caffeine", "awake", "sleep", "coffee"])
        case .terminal:
            return searchableAliases(["terminal", "shell", "command", "bash", "zsh", "console"])
        case .pomodoro:
            return searchableAliases(["pomodoro", "focus", "timer", "countdown", "stopwatch", "session"])
        case .camera:
            return searchableAliases(["camera", "notchface", "webcam", "preview"])
        case .tasksCalendar:
            return searchableAliases(["tasks", "calendar", "reminders", "todo", "upcoming"])
        case .notes:
            return searchableAliases(["notes", "note", "jot", "memo", "quick note", "write", "notepad"])
        case .obsidian:
            return searchableAliases(["obsidian", "vault", "markdown", "md", "zettelkasten", "pkms"])
        case .tasks:
            return searchableAliases(["tasks", "task list", "checklist", "todo", "reminders"])
        case .thaw:
            return searchableAliases(["thaw", "menu bar", "menubar", "ice", "hide", "toggle"])
        case .aiCodingHUD:
            return searchableAliases(["ai", "claude", "codex", "cursor", "copilot", "coding", "agent"])
        case .mechey:
            return searchableAliases(["mechey", "clicky", "keyboard", "click", "sound", "soundpack", "typing"])
        case .clipboard:
            return searchableAliases(["clipboard", "copy", "paste", "history", "pasteboard", "clip", "snippets"])
        case .systemStats:
            return searchableAliases(["stats", "cpu", "ram", "memory", "gpu", "disk", "usage", "monitor", "activity"])
        case .ocr:
            return searchableAliases(["ocr", "text", "recognition", "screen", "image", "pdf", "history"])
        case .audioControl:
            return searchableAliases(["audio", "volume", "mixer", "per app", "sound", "loudness", "apps"])
        case .backgroundRemoval:
            return searchableAliases(["background", "remove", "cutout", "photo", "image", "ai"])
        case .cleaner:
            return searchableAliases(["cleaner", "uninstall", "uninstaller", "remove app", "cache", "caches", "logs", "storage", "clean"])
                default:
            // The droplet's own search keywords, plus its title and the name of
            // the droplet it came from — the two things a user would actually
            // type to find somebody else's widget.
            ShelfWidgetType.assertUnhandledIsDroplet(widgetType)
            guard let layout = widgetType.dropletLayout else { return [] }
            return searchableAliases(
                layout.searchKeywords + [layout.title, layout.dropletID.rawValue]
            )
}
    }

    private func extensionKeywords(for extensionType: ExtensionType) -> [String] {
        switch extensionType {
        case .aiBackgroundRemoval:
            return searchableAliases(["background", "remove", "cutout", "photo", "image", "ai"])
        case .alfred:
            return searchableAliases(["alfred", "workflow", "launcher"])
        case .finder, .finderServices:
            return searchableAliases(["finder", "services", "folders", "files"])
        case .lyrics:
            return searchableAliases(["lyrics", "words", "music", "song"])
        case .spotify:
            return searchableAliases(["spotify", "music", "playback"])
        case .elementCapture:
            return searchableAliases(["capture", "screenshot", "annotation", "editor"])
        case .windowSnap:
            return searchableAliases(["snap", "window", "resize", "move", "tiling"])
        case .emojiPicker:
            return searchableAliases(["emoji", "picker", "skin tone", "columns", "emoticon", "smiley"])
        case .macDuo:
            return searchableAliases(["lid", "fold", "hinge", "duo", "mac duo", "macbook", "wake", "open", "close"])
        case .cleaner:
            return searchableAliases(["uninstall", "uninstaller", "clean up", "leftovers", "caches", "logs", "storage", "space", "trash"])
        case .windowSwitcher:
            return searchableAliases(["window", "switcher", "switch windows", "app switcher", "option tab", "command tab", "dock", "preview", "thumbnail"])
        case .mcp:
            return searchableAliases(["mcp", "model context protocol", "ai", "claude", "cursor", "codex", "agents", "server"])
        case .ring:
            return searchableAliases(["ring", "radial", "menu", "wheel", "shortcut", "presets"])
        case .voiceTranscribe:
            return searchableAliases(["voice", "transcribe", "speech", "dictate", "record"])
        case .ffmpegVideoCompression:
            return searchableAliases(["ffmpeg", "video", "compress", "target size", "video target size"])
        case .ghostscriptPDFCompression:
            return searchableAliases(["ghostscript", "pdf", "compress", "shrink", "reduce"])
        case .fileConverter:
            return searchableAliases(["convert", "converter", "format", "audio", "video", "mp3", "m4a", "wav", "flac"])
        case .terminalNotch:
            return searchableAliases(["terminal", "shell", "console", "command", "terminotch"])
        case .camera:
            return searchableAliases(["camera", "notchface", "preview", "webcam"])
        case .quickshare:
            return searchableAliases(["share", "upload", "quickshare", "link"])
        case .localsend:
            return searchableAliases(["localsend", "local send", "airdrop", "share", "nearby", "send", "transfer", "wifi"])
        case .appleMusic:
            return searchableAliases(["apple music", "music", "playback"])
        case .kaset:
            return searchableAliases(["kaset", "youtube music", "music", "playback", "queue", "discord"])
        case .notificationHUD:
            return searchableAliases(["notifications", "notify", "alerts", "messages"])
        case .caffeine:
            return searchableAliases(["stay awake", "high alert", "hi", "caffeine", "awake", "sleep"])
        case .pomodoro:
            return searchableAliases(["pomodoro", "timer", "focus", "countdown", "stopwatch"])
        case .todo:
            return searchableAliases(["todo", "tasks", "calendar", "reminders", "notes"])
        case .betterMice:
            return searchableAliases(["mouse", "mice", "scroll", "smooth scrolling"])
        case .meetingControls:
            return searchableAliases(["meeting", "meeting controls", "zoom", "google meet", "teams", "call controls"])
        case .thunderstorm:
            return searchableAliases(["thunderstorm", "search", "spotlight", "clipboard", "launcher"])
        case .notes:
            return searchableAliases(["notes", "note", "jot", "memo", "quick note", "write", "notepad"])
        case .obsidian:
            return searchableAliases(["obsidian", "vault", "markdown", "md", "zettelkasten", "pkms"])
        case .thaw:
            return searchableAliases(["thaw", "menu bar", "menubar", "ice", "hide", "toggle"])
        case .aiCodingHUD:
            return searchableAliases(["ai", "claude", "codex", "cursor", "copilot", "coding", "agent", "progress"])
        case .mechey:
            return searchableAliases(["mechey", "clicky", "thock", "click", "keyboard sound", "soundpack"])
        case .weather:
            return searchableAliases(["weather", "forecast", "temperature", "conditions", "location", "climate", "rain", "sun"])
        case .systemStats:
            return searchableAliases(["stats", "cpu", "ram", "memory", "gpu", "disk", "usage", "monitor", "activity"])
        case .ocr:
            return searchableAliases(["ocr", "text", "copy text", "capture", "recognition", "screen", "image", "pdf", "markdown"])
        case .audioControl:
            return searchableAliases(["audio control", "volume", "mixer", "per app volume", "sound level", "apps"])
        }
    }

    /// Search accepts both the active-language discovery terms and their
    /// original English aliases. Product names and long-standing English
    /// launcher habits therefore keep working after the app language changes.
    private func searchableAliases(_ resources: [LocalizedStringResource]) -> [String] {
        var seen = Set<String>()
        return (resources.map { String(localized: $0) } + resources.map(\.key))
            .filter { alias in
                let normalizedAlias = normalized(alias)
                return normalizedAlias.isEmpty == false && seen.insert(normalizedAlias).inserted
            }
    }

    /// The same normalization for words that are already plain strings.
    ///
    /// An external droplet's search keywords, its widget titles and its own
    /// name are runtime values from a bundle, not `LocalizedStringResource`s in
    /// this app's catalogue, so they have no key to also index and nothing to
    /// look up. Everything after that step is identical, and sharing it is what
    /// keeps a droplet findable by the same typing that finds a built-in.
    private func searchableAliases(_ words: [String]) -> [String] {
        var seen = Set<String>()
        return words.filter { alias in
            let normalizedAlias = normalized(alias)
            return normalizedAlias.isEmpty == false && seen.insert(normalizedAlias).inserted
        }
    }

    private func isActive(_ extensionType: ExtensionType) -> Bool {
        guard !extensionType.isRemoved else { return false }

        switch extensionType {
        case .terminalNotch:
            return UserDefaults.standard.preference(
                AppPreferenceKey.terminalNotchInstalled,
                default: PreferenceDefault.terminalNotchInstalled
            ) && UserDefaults.standard.preference(
                AppPreferenceKey.terminalNotchEnabled,
                default: PreferenceDefault.terminalNotchEnabled
            )
        case .camera:
            return UserDefaults.standard.preference(
                AppPreferenceKey.cameraInstalled,
                default: PreferenceDefault.cameraInstalled
            ) && UserDefaults.standard.preference(
                AppPreferenceKey.cameraEnabled,
                default: PreferenceDefault.cameraEnabled
            )
        case .notificationHUD:
            return UserDefaults.standard.preference(
                AppPreferenceKey.notificationHUDInstalled,
                default: PreferenceDefault.notificationHUDInstalled
            ) && UserDefaults.standard.preference(
                AppPreferenceKey.notificationHUDEnabled,
                default: PreferenceDefault.notificationHUDEnabled
            )
        case .caffeine:
            return UserDefaults.standard.preference(
                AppPreferenceKey.caffeineInstalled,
                default: PreferenceDefault.caffeineInstalled
            ) && UserDefaults.standard.preference(
                AppPreferenceKey.caffeineEnabled,
                default: PreferenceDefault.caffeineEnabled
            )
        case .pomodoro:
            return UserDefaults.standard.preference(
                AppPreferenceKey.pomodoroInstalled,
                default: PreferenceDefault.pomodoroInstalled
            ) && UserDefaults.standard.preference(
                AppPreferenceKey.pomodoroEnabled,
                default: PreferenceDefault.pomodoroEnabled
            )
        case .todo:
            return UserDefaults.standard.preference(
                AppPreferenceKey.todoInstalled,
                default: PreferenceDefault.todoInstalled
            ) && UserDefaults.standard.preference(
                AppPreferenceKey.todoEnabled,
                default: PreferenceDefault.todoEnabled
            )
        case .betterMice:
            return UserDefaults.standard.preference(
                AppPreferenceKey.betterMiceInstalled,
                default: PreferenceDefault.betterMiceInstalled
            ) && UserDefaults.standard.preference(
                AppPreferenceKey.betterMiceEnabled,
                default: PreferenceDefault.betterMiceEnabled
            )
        case .weather:
            return WeatherDropletState.isActive()
        case .systemStats:
            return SystemStatsDropletState.isActive()
        default:
            return extensionType.isInstalledInSystem
        }
    }

    private func containsWordPrefix(_ value: String, query: String) -> Bool {
        ThunderstormStringUtilities.containsWordPrefix(value, query: query)
    }

    private func normalized(_ value: String) -> String {
        ThunderstormStringUtilities.normalized(value)
    }

    func invalidateCache() {
        cachedDescriptors = nil
        cachedDescriptorLookup.removeAll()
    }
}

private extension ThunderstormIntegrationDescriptor {
    var isSearchableFromLauncher: Bool {
        true
    }
}
