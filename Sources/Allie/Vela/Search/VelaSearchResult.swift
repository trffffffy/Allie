import DroppyKit
import Foundation

enum ThunderstormResultKind: String, Hashable, Sendable {
    case utility
    case web
    case command
    case settings
    case integration
    case app
    case folder
    case file
    case dropletItem

    var label: String {
        switch self {
        case .utility:
            return String(localized: "Utility")
        case .web:
            return String(localized: "Web")
        case .command:
            return String(localized: "Command")
        case .settings:
            return String(localized: "Setting")
        case .integration:
            return String(localized: "Extension")
        case .app:
            return String(localized: "App")
        case .folder:
            return String(localized: "Folder")
        case .file:
            return String(localized: "File")
        case .dropletItem:
            return String(localized: "Droplet")
        }
    }

    var symbolName: String {
        switch self {
        case .utility:
            return "function"
        case .web:
            return "globe"
        case .command:
            return "sparkle.magnifyingglass"
        case .settings:
            return "gearshape.2.fill"
        case .integration:
            return "slider.horizontal.3"
        case .app:
            return "app.fill"
        case .folder:
            return "folder.fill"
        case .file:
            return "doc.fill"
        case .dropletItem:
            return "drop.fill"
        }
    }
}

enum ThunderstormCommand: String, Hashable, Sendable {
    case openDroppySettings
}

enum ThunderstormDropletItemKind: Hashable, Sendable {
    case clipboard(id: UUID)
    case ocr(id: UUID)
    case voiceRecording(url: URL)
    case voiceTranscript(text: String)
    case note(id: UUID)
    case obsidianNote(id: String)
    case task(id: UUID)
    case calendarEvent(id: String)
    case shelfItem(url: URL)
    case dropletAction(extensionTypeRaw: String)
}

struct ThunderstormSearchResult: Identifiable, Hashable, Sendable {
    let kind: ThunderstormResultKind
    let title: String
    let subtitle: String
    let detail: String
    let url: URL?
    let command: ThunderstormCommand?
    let commandID: String?
    let quitBundleIdentifier: String?
    let score: Double
    /// Whether the app was running when the row was made, for ranking. Not
    /// part of the row's equality: the dot a row draws follows the app live
    /// (`ThunderstormRunningApps`), so an app launching or quitting never
    /// makes a list differ and never re-renders it.
    let isRunning: Bool
    let symbolName: String?
    let integrationID: String?
    let settingsSearchEntryID: String?
    let utilityIdentifier: String?
    let utilityCopyText: String?
    let dropletItemKind: ThunderstormDropletItemKind?
    /// The row's identity, the key the usage store records it under
    /// (`UsageIdentifier`). Built once here: every list diff, every
    /// selection lookup and every rows-cache pass reads it, and building it
    /// standardizes a file URL.
    let id: String
    /// The entry id the row has (`entryID`), except that a command row's is
    /// only an entry while the command catalog lists the command, which the
    /// main actor answers on access. Built once here, off the main thread
    /// wherever the row is made there.
    let entryIDCandidate: String?

    init(
        kind: ThunderstormResultKind,
        title: String,
        subtitle: String,
        detail: String,
        url: URL? = nil,
        command: ThunderstormCommand? = nil,
        commandID: String? = nil,
        quitBundleIdentifier: String? = nil,
        score: Double,
        isRunning: Bool,
        symbolName: String? = nil,
        integrationID: String? = nil,
        settingsSearchEntryID: String? = nil,
        utilityIdentifier: String? = nil,
        utilityCopyText: String? = nil,
        dropletItemKind: ThunderstormDropletItemKind? = nil
    ) {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.detail = detail
        self.url = url
        self.command = command
        self.commandID = commandID
        self.quitBundleIdentifier = quitBundleIdentifier
        self.score = score
        self.isRunning = isRunning
        self.symbolName = symbolName
        self.integrationID = integrationID
        self.settingsSearchEntryID = settingsSearchEntryID
        self.utilityIdentifier = utilityIdentifier
        self.utilityCopyText = utilityCopyText
        self.dropletItemKind = dropletItemKind
        self.id = Self.makeID(
            kind: kind,
            title: title,
            url: url,
            command: command,
            commandID: commandID,
            quitBundleIdentifier: quitBundleIdentifier,
            integrationID: integrationID,
            settingsSearchEntryID: settingsSearchEntryID,
            utilityIdentifier: utilityIdentifier,
            dropletItemKind: dropletItemKind
        )
        self.entryIDCandidate = Self.makeEntryIDCandidate(
            kind: kind,
            url: url,
            command: command,
            commandID: commandID,
            quitBundleIdentifier: quitBundleIdentifier,
            integrationID: integrationID,
            settingsSearchEntryID: settingsSearchEntryID,
            utilityIdentifier: utilityIdentifier,
            dropletItemKind: dropletItemKind
        )
    }

    // MARK: Equality

    /// Everything the row is, except `isRunning` (see there). `id` and
    /// `entryIDCandidate` are built from the fields compared here.
    static func == (lhs: ThunderstormSearchResult, rhs: ThunderstormSearchResult) -> Bool {
        lhs.id == rhs.id
            && lhs.kind == rhs.kind
            && lhs.title == rhs.title
            && lhs.subtitle == rhs.subtitle
            && lhs.detail == rhs.detail
            && lhs.url == rhs.url
            && lhs.command == rhs.command
            && lhs.commandID == rhs.commandID
            && lhs.quitBundleIdentifier == rhs.quitBundleIdentifier
            && lhs.score == rhs.score
            && lhs.symbolName == rhs.symbolName
            && lhs.integrationID == rhs.integrationID
            && lhs.settingsSearchEntryID == rhs.settingsSearchEntryID
            && lhs.utilityIdentifier == rhs.utilityIdentifier
            && lhs.utilityCopyText == rhs.utilityCopyText
            && lhs.dropletItemKind == rhs.dropletItemKind
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(kind)
        hasher.combine(title)
        hasher.combine(subtitle)
        hasher.combine(score)
    }

    // MARK: Identity

    private static func makeID(
        kind: ThunderstormResultKind,
        title: String,
        url: URL?,
        command: ThunderstormCommand?,
        commandID: String?,
        quitBundleIdentifier: String?,
        integrationID: String?,
        settingsSearchEntryID: String?,
        utilityIdentifier: String?,
        dropletItemKind: ThunderstormDropletItemKind?
    ) -> String {
        if let dropletItemKind {
            return UsageIdentifier.dropletItem(dropletItemKind)
        }
        if let utilityIdentifier {
            return UsageIdentifier.utility(utilityIdentifier)
        }
        if let integrationID {
            return UsageIdentifier.integration(integrationID)
        }
        if let settingsSearchEntryID {
            return UsageIdentifier.setting(settingsSearchEntryID)
        }
        if let commandID {
            return UsageIdentifier.command(commandID)
        }
        if let command {
            return UsageIdentifier.command(command.rawValue)
        }
        if let quitBundleIdentifier {
            return UsageIdentifier.quit(bundleIdentifier: quitBundleIdentifier)
        }
        if let url {
            if url.isFileURL {
                return UsageIdentifier.file(path: url.standardizedFileURL.path)
            }
            return UsageIdentifier.web(url)
        }
        return UsageIdentifier.fallback(kind: kind, title: title)
    }

    /// The rules of `entryID`, without the command catalog's say. See the
    /// file comment of ThunderstormEntryIdentity.swift.
    private static func makeEntryIDCandidate(
        kind: ThunderstormResultKind,
        url: URL?,
        command: ThunderstormCommand?,
        commandID: String?,
        quitBundleIdentifier: String?,
        integrationID: String?,
        settingsSearchEntryID: String?,
        utilityIdentifier: String?,
        dropletItemKind: ThunderstormDropletItemKind?
    ) -> String? {
        if dropletItemKind != nil || utilityIdentifier != nil || quitBundleIdentifier != nil {
            return nil
        }
        if let integrationID {
            return ThunderstormEntryID.integration(integrationID)
        }
        if let settingsSearchEntryID {
            return ThunderstormEntryID.setting(settingsSearchEntryID)
        }
        if let commandID {
            return ThunderstormEntryID.command(ThunderstormEntryID.baseCommandID(commandID))
        }
        if command != nil { return nil }
        if kind == .app, let url, url.isFileURL {
            return ThunderstormEntryID.app(path: url.standardizedFileURL.path)
        }
        return nil
    }

    /// The bundle path an application row's running dot follows
    /// (`ThunderstormRunningApps`), or nil for every other row. Read off the
    /// stored id, so a row's body never standardizes its URL for it.
    var runningIndicatorPath: String? {
        guard kind == .app, quitBundleIdentifier == nil, url?.isFileURL == true else { return nil }
        let prefix = "url:"
        guard id.hasPrefix(prefix) else { return nil }
        return String(id.dropFirst(prefix.count))
    }

    /// The one vocabulary for `ThunderstormUsageStore` keys.
    ///
    /// `ThunderstormSearchModel` records a selection under `result.id`, so the
    /// store is keyed by `id` and nothing else. Every boost lookup therefore has
    /// to reconstruct an `id`, and the only safe way to do that is to build both
    /// sides from the same functions — which is what `id` below now does.
    ///
    /// This exists because they had drifted apart everywhere. Scoring looked up
    /// boosts under a bare filesystem path (`/Applications/Safari.app`), under
    /// `system-setting:<id>` where the store held `setting:<id>`, under
    /// `web:open:<url>` where it held `url:<url>`, and under `eject:<path>` /
    /// `uninstall:<path>` where it held `command:eject:<path>` /
    /// `command:uninstall:<path>`. Every one of those lookups missed on every
    /// keystroke, so the frequently-opened bonus reached only quit, command,
    /// integration and utility results — never a single file, folder or app.
    ///
    /// Do not inline any of these formats at a call site. Build the key here.
    enum UsageIdentifier {
        /// A file, folder or app bundle. `path` must already be standardized
        /// (`URL.standardizedFileURL.path`), because that is the form `id`
        /// stores and therefore the form the record is written under.
        static func file(path: String) -> String {
            "url:\(path)"
        }

        static func web(_ url: URL) -> String {
            "url:\(url.absoluteString)"
        }

        static func command(_ commandID: String) -> String {
            "command:\(commandID)"
        }

        static func setting(_ settingsSearchEntryID: String) -> String {
            "setting:\(settingsSearchEntryID)"
        }

        static func integration(_ integrationID: String) -> String {
            "integration:\(integrationID)"
        }

        static func utility(_ utilityIdentifier: String) -> String {
            "utility:\(utilityIdentifier)"
        }

        static func quit(bundleIdentifier: String) -> String {
            "quit:\(bundleIdentifier)"
        }

        static func dropletItem(_ identifier: String) -> String {
            "dropletItem:\(identifier)"
        }

        /// The key for a droplet-content row, from the row's own kind.
        ///
        /// `id` below and every boost lookup in
        /// `ThunderstormDropletContentSearch` both come through here, so the
        /// two cannot drift the way the file-side keys did. Scoring the rows
        /// off the main actor is what made a second, hand-inlined copy of these
        /// formats attractive; this is that copy, deleted.
        static func dropletItem(_ kind: ThunderstormDropletItemKind) -> String {
            switch kind {
            case .clipboard(let id):
                return dropletItem("clipboard:\(id.uuidString)")
            case .ocr(let id):
                return dropletItem("ocr:\(id.uuidString)")
            case .voiceRecording(let url):
                return dropletItem("voice:\(url.lastPathComponent)")
            case .voiceTranscript(let text):
                return dropletItem("transcript:\(text.prefix(32))")
            case .note(let id):
                return dropletItem("note:\(id.uuidString)")
            case .obsidianNote(let id):
                return dropletItem("obsidian:\(id)")
            case .task(let id):
                return dropletItem("task:\(id.uuidString)")
            case .calendarEvent(let id):
                return dropletItem("calendar:\(id)")
            case .shelfItem(let url):
                return dropletItem("shelf:\(url.standardizedFileURL.path)")
            case .dropletAction(let raw):
                return dropletItem("action:\(raw)")
            }
        }

        /// Results with nothing addressable to key on (no URL, no command, no
        /// catalog id) fall back to kind + title.
        static func fallback(kind: ThunderstormResultKind, title: String) -> String {
            "\(kind.rawValue):\(title)"
        }
    }

    /// The catalog id of the macOS System Settings page this row opens, for
    /// its icon and for the switch that can hide it.
    var systemSettingsPageID: String? {
        guard kind == .settings,
              let settingsSearchEntryID,
              MacSystemSettingsCatalog.entry(id: settingsSearchEntryID) != nil else { return nil }
        return settingsSearchEntryID
    }

    var supportsBrowseInPlace: Bool {
        kind == .folder
    }

    /// An "uninstall <app>" result. The row shows the real app icon with a
    /// trash badge instead of a plain trash symbol.
    var isUninstall: Bool {
        commandID?.hasPrefix("uninstall:") == true
    }

    var supportsSecondaryActions: Bool {
        kind != .settings
            && utilityCopyText == nil
            && command == nil
            && commandID == nil
            && quitBundleIdentifier == nil
            && url?.isFileURL == true
    }

    /// The kind label at the trailing edge of a launcher row ("Application",
    /// "File", "Clipboard"…). A droplet-content row names the droplet the item
    /// came from, since "Droplet" alone says nothing about what pressing it does.
    var trailingLabel: String {
        // Calendar, meetings and camera: a meeting counts down to its start.
        if let countdown = ThunderstormMeetingRow.trailingLabel(commandID: commandID) { return countdown }
        if isUninstall { return String(localized: "Uninstall") }
        if quitBundleIdentifier != nil { return String(localized: "Running App") }
        if let dropletItemKind {
            switch dropletItemKind {
            case .clipboard: return String(localized: "Clipboard")
            case .ocr: return String(localized: "OCR")
            case .voiceRecording: return String(localized: "Recording")
            case .voiceTranscript: return String(localized: "Transcript")
            case .note: return String(localized: "Note")
            case .obsidianNote: return String(localized: "Obsidian")
            case .task: return String(localized: "Task")
            case .calendarEvent: return String(localized: "Event")
            case .shelfItem: return String(localized: "File tray")
            case .dropletAction: return String(localized: "Droplet")
            }
        }
        switch kind {
        // Calculator, conversions and colours: what the answer is (Tip,
        // Ratio, Time zone…).
        case .utility: return ThunderstormCalcLabel(utilityIdentifier: utilityIdentifier)?.title ?? String(localized: "Calculator")
        case .web: return String(localized: "Web Search")
        case .command: return String(localized: "Command")
        case .settings: return String(localized: "System Setting")
        case .integration: return String(localized: "Droplet")
        case .app: return String(localized: "Application")
        case .folder: return String(localized: "Folder")
        case .file: return String(localized: "File")
        case .dropletItem: return String(localized: "Droplet")
        }
    }

    /// The secondary text beside the title, when the title alone cannot say
    /// what the row acts on: a file's folder, a note's first line, a web
    /// search's query. An application's install folder is not that, so app
    /// rows read as one clean name.
    /// Part of Thunderstorm's extensions, which are in alpha.
    var isAlphaFeature: Bool {
        commandID?.hasPrefix("extension:") == true
    }

    var inlineSubtitle: String? {
        let trimmed = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != title else { return nil }
        switch kind {
        case .app, .settings, .integration, .command:
            // Calendar, meetings and camera: a meeting shows its time.
            return ThunderstormMeetingRow.isMeeting(commandID) ? trimmed : nil
        default:
            return trimmed
        }
    }

    /// The footer's primary action, in the launcher's "verb + object" voice.
    var openVerb: String {
        // Fallbacks and web: the Open in Browser row, and web rows while
        // Return opens the browser.
        if let webVerb = ThunderstormWebRowVerb.verb(for: self) {
            return webVerb
        }
        // Calendar, meetings and camera: Join Meeting, or Open in Calendar.
        if let meetingVerb = ThunderstormMeetingRow.openVerb(commandID: commandID) {
            return meetingVerb
        }
        // Clipboard in the launcher: Paste, or Copy to Clipboard.
        if case .clipboard = dropletItemKind {
            return ThunderstormClipboardActions.returnVerb
        }
        if utilityCopyText != nil {
            return String(localized: "Copy Answer")
        }
        if isUninstall {
            return String(localized: "Uninstall Application")
        }
        if commandID == "system.quitAll" {
            return String(localized: "Quit All Applications")
        }
        if commandID == "system.ejectAll" {
            return String(localized: "Eject All Disks")
        }
        if quitBundleIdentifier != nil {
            return String(localized: "Quit Application")
        }
        if let dropletItemKind {
            switch dropletItemKind {
            case .clipboard: return String(localized: "Paste")
            case .ocr: return String(localized: "Copy Text")
            case .voiceRecording: return String(localized: "Open Recording")
            case .voiceTranscript: return String(localized: "Copy Transcript")
            case .note: return String(localized: "Open Note")
            case .obsidianNote: return String(localized: "Open Note")
            case .task: return String(localized: "Open Task")
            case .calendarEvent: return String(localized: "Open Event")
            case .shelfItem: return String(localized: "Open Item")
            case .dropletAction: return String(localized: "Run Droplet")
            }
        }
        switch kind {
        case .utility: return String(localized: "Copy Answer")
        case .web: return String(localized: "Search the Web")
        case .command: return String(localized: "Run Command")
        case .settings: return String(localized: "Open System Setting")
        case .integration: return String(localized: "Open Droplet")
        case .folder: return String(localized: "Open Folder")
        case .app: return String(localized: "Open Application")
        case .file: return String(localized: "Open File")
        case .dropletItem: return String(localized: "Open")
        }
    }

    /// A calculator, conversion or colour row with no answer to copy (an
    /// expression that does not compute): Return has nothing to do on it.
    var isUnansweredUtility: Bool {
        kind == .utility && utilityCopyText == nil
    }

    /// Nil for a row Return does nothing on (`isUnansweredUtility`).
    var primaryButtonTitle: String? {
        if isUnansweredUtility { return nil }
        if utilityCopyText != nil {
            return String(localized: "Copy Result")
        }
        if commandID == "system.quitAll" {
            return String(localized: "Quit All")
        }
        if commandID == "system.ejectAll" {
            return String(localized: "Eject All")
        }
        if commandID != nil {
            return String(localized: "Run")
        }
        if quitBundleIdentifier != nil {
            return String(localized: "Quit App")
        }

        switch kind {
        case .utility:
            return String(localized: "Copy Result")
        case .web:
            return String(localized: "Show Result")
        case .command:
            return String(localized: "Run")
        case .settings:
            return String(localized: "Open Settings")
        case .integration:
            return String(localized: "Open")
        case .folder:
            return String(localized: "Open Folder")
        case .app:
            return String(localized: "Open App")
        case .file:
            return String(localized: "Open File")
        case .dropletItem:
            return String(localized: "Open")
        }
    }

    func replacing(
        title: String? = nil,
        subtitle: String? = nil,
        detail: String? = nil,
        score: Double? = nil
    ) -> ThunderstormSearchResult {
        ThunderstormSearchResult(
            kind: kind,
            title: title ?? self.title,
            subtitle: subtitle ?? self.subtitle,
            detail: detail ?? self.detail,
            url: url,
            command: command,
            commandID: commandID,
            quitBundleIdentifier: quitBundleIdentifier,
            score: score ?? self.score,
            isRunning: isRunning,
            symbolName: symbolName,
            integrationID: integrationID,
            settingsSearchEntryID: settingsSearchEntryID,
            utilityIdentifier: utilityIdentifier,
            utilityCopyText: utilityCopyText,
            dropletItemKind: dropletItemKind
        )
    }
}
