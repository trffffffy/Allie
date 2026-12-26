import DroppyKit
import AppKit
import Foundation

/// Value-only inputs for ``ThunderstormDropletContentSearch/computeMatches(inputs:query:)``,
/// snapshotted on the main actor so the fold + score pass itself can run on a
/// detached task. Mirrors `ThunderstormClipboardService.MatchComputationInputs`,
/// which exists for the same reason and against the same data.
///
/// Every field here is an array the store already holds, so building the
/// snapshot is a handful of copy-on-write retains. Nothing in it is trimmed,
/// split, folded or formatted: that is the whole point, because the scoring
/// pass reads the *full* text of every note, OCR result and clipboard entry,
/// and doing that on the main actor put megabytes of Unicode folding on the
/// keystroke path.
///
/// A store whose droplet is uninstalled, disabled or removed is absent, not
/// empty-by-accident: see `ThunderstormDropletContentSearch.searchInputs()`.
struct ThunderstormDropletContentInputs: Sendable {
    /// A shelf or basket row, projected to the fields search needs.
    /// `DroppedItem` itself carries an `NSImage` and cannot cross actors.
    struct ShelfEntry: Sendable {
        let url: URL
        let name: String
        let isDirectory: Bool
        let isBasket: Bool
    }

    var quickNotes: [QuickNote] = []
    var obsidianNotes: [ObsidianVaultNotesManager.VaultNote] = []
    var ocrItems: [OCRHistoryItem] = []
    var clipboardItems: [ClipboardItem] = []
    var liveTranscript: String?
    var voiceRecordings: [VoiceRecordingInfoItem] = []
    var todoItems: [ToDoItem] = []
    var shelfEntries: [ShelfEntry] = []
}

/// One scored droplet-content row, built entirely off the main actor.
///
/// It stops one field short of a `ThunderstormSearchResult`: the usage boost
/// lives on the main-actor `ThunderstormUsageStore`, so `baseScore` is the
/// relevance score alone and the boost is added when the matches come back.
/// Only matched rows pay for that lookup, which is how it worked before the
/// scoring moved off the main actor.
struct ThunderstormDropletContentMatch: Sendable {
    let title: String
    let subtitle: String
    let detail: String
    let url: URL?
    let baseScore: Double
    let symbolName: String
    let utilityCopyText: String?
    let itemKind: ThunderstormDropletItemKind
}

@MainActor
final class ThunderstormDropletContentSearch {
    static let shared = ThunderstormDropletContentSearch()

    private init() {}

    /// Snapshots every droplet store whose droplet the user actually has.
    ///
    /// Availability is asked of `ShelfWidgetsRegistry`, the same authority
    /// `ThunderstormIntegrationCatalog.activeDescriptors()` uses to decide which
    /// widgets a search may surface, so a droplet cannot be missing from the
    /// launcher's widget rows while its stored contents keep appearing above
    /// them. Clipboard and OCR history in particular are the kind of thing a
    /// user turns off on purpose, and it should stay off.
    ///
    /// Shelf and basket rows are not a droplet; they answer to their own
    /// switch on Thunderstorm's settings page.
    func searchInputs() -> ThunderstormDropletContentInputs {
        var inputs = ThunderstormDropletContentInputs()
        // A store the user switched off on Thunderstorm's settings page is
        // not read either: filtering its rows afterwards would still pay for
        // folding every note and clipboard entry on each keystroke.
        let sources = ThunderstormSearchSources.shared

        if ShelfWidgetsRegistry.isAvailable(.notes), sources.isDropletEnabled(ExtensionType.notes.rawValue) {
            inputs.quickNotes = QuickNotesManager.shared.notes
        }

        if ShelfWidgetsRegistry.isAvailable(.obsidian), sources.isDropletEnabled(ExtensionType.obsidian.rawValue) {
            inputs.obsidianNotes = ObsidianVaultNotesManager.shared.notes
        }

        if ShelfWidgetsRegistry.isAvailable(.ocr), sources.isDropletEnabled(ExtensionType.ocr.rawValue) {
            inputs.ocrItems = OCRHistoryStore.shared.items.map {
                OCRHistoryItem(text: $0.plainText, createdAt: Date())
            }
        }

        if ShelfWidgetsRegistry.isAvailable(.clipboard), sources.isEnabled(.clipboard) {
            inputs.clipboardItems = ClipboardManager.shared.history
        }

        if ShelfWidgetsRegistry.isAvailable(.voiceTranscribe), sources.isDropletEnabled(ExtensionType.voiceTranscribe.rawValue) {
            let manager = VoiceTranscribeManager.shared
            inputs.liveTranscript = manager.hasTranscript ? manager.transcriptionResult : nil
            inputs.voiceRecordings = manager.syncRecordingsSnapshot
        }

        if ShelfWidgetsRegistry.isAvailable(.tasksCalendar), sources.isDropletEnabled(ExtensionType.todo.rawValue) {
            inputs.todoItems = ToDoManager.shared.items
        }

        if sources.isEnabled(.shelf) {
            let state = DroppyState.shared
            let basketIdentifiers = Set(state.basketItems.map(\.id))
            inputs.shelfEntries = (state.shelfPowerFolders + state.shelfItems + state.basketItems)
                .map { item in
                    ThunderstormDropletContentInputs.ShelfEntry(
                        url: item.url,
                        name: item.name,
                        isDirectory: item.isDirectory,
                        isBasket: basketIdentifiers.contains(item.id)
                    )
                }
        }

        return inputs
    }

    /// Snapshot on the main actor, score on a detached task, apply usage boosts
    /// on the way back.
    func search(matching query: String, usageStore: ThunderstormUsageStore) async -> [ThunderstormSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let inputs = searchInputs()
        let matches = await withCancellableDetachedOperation(priority: .userInitiated) {
            Self.computeMatches(inputs: inputs, query: trimmed)
        }
        guard !Task.isCancelled else { return [] }

        return matches.map { match in
            ThunderstormSearchResult(
                kind: .dropletItem,
                title: match.title,
                subtitle: match.subtitle,
                detail: match.detail,
                url: match.url,
                score: match.baseScore + usageStore.boost(
                    for: ThunderstormSearchResult.UsageIdentifier.dropletItem(match.itemKind)
                ),
                isRunning: false,
                symbolName: match.symbolName,
                utilityCopyText: match.utilityCopyText,
                dropletItemKind: match.itemKind
            )
        }
    }

    /// The whole scoring pass, pure and off the main actor.
    ///
    /// It polls `Task.isCancelled` between stores the way the path index does,
    /// so a keystroke that has already been superseded stops folding text
    /// instead of finishing a sweep nobody will read.
    nonisolated static func computeMatches(
        inputs: ThunderstormDropletContentInputs,
        query: String
    ) -> [ThunderstormDropletContentMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let normalizedQuery = normalized(trimmed)
        guard !normalizedQuery.isEmpty else { return [] }

        let tokens = normalizedQuery
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !$0.isEmpty }

        let now = Date()
        // Built once per search and threaded through every row below, never
        // rebuilt per row. It stays local rather than hoisted to a shared
        // instance because this is a per-keystroke detached task and
        // cancellation is cooperative: a superseded search is still formatting
        // when the next one starts, so a shared formatter would be concurrent
        // mutable state. Measured price of keeping it local: ~1.3 us per
        // search, less than one row's localizedString. Reviewed in
        // scripts/tests/formatter_construction_hoisting_contract.test.mjs.
        let relativeDateFormatter = RelativeDateTimeFormatter()
        relativeDateFormatter.unitsStyle = .short

        var results: [ThunderstormDropletContentMatch] = []

        // 1. Search Notes (QuickNotes)
        results.append(contentsOf: searchQuickNotes(
            notes: inputs.quickNotes,
            normalizedQuery: normalizedQuery,
            tokens: tokens,
            now: now,
            formatter: relativeDateFormatter
        ))
        guard !Task.isCancelled else { return [] }

        // 2. Search Obsidian Vault Notes
        results.append(contentsOf: searchObsidianNotes(
            notes: inputs.obsidianNotes,
            normalizedQuery: normalizedQuery,
            tokens: tokens,
            now: now,
            formatter: relativeDateFormatter
        ))
        guard !Task.isCancelled else { return [] }

        // 3. Search OCR History Items
        results.append(contentsOf: searchOCRItems(
            items: inputs.ocrItems,
            normalizedQuery: normalizedQuery,
            tokens: tokens,
            now: now,
            formatter: relativeDateFormatter
        ))
        guard !Task.isCancelled else { return [] }

        // 4. Search Clipboard History
        results.append(contentsOf: searchClipboardItems(
            history: inputs.clipboardItems,
            normalizedQuery: normalizedQuery,
            tokens: tokens,
            now: now,
            formatter: relativeDateFormatter
        ))
        guard !Task.isCancelled else { return [] }

        // 5. Search Voice Transcriptions & Recordings
        results.append(contentsOf: searchVoiceTranscribe(
            liveTranscript: inputs.liveTranscript,
            recordings: inputs.voiceRecordings,
            normalizedQuery: normalizedQuery,
            tokens: tokens
        ))
        guard !Task.isCancelled else { return [] }

        // 6. Search Tasks & Calendar Events
        results.append(contentsOf: searchTasksAndEvents(
            items: inputs.todoItems,
            normalizedQuery: normalizedQuery,
            tokens: tokens
        ))
        guard !Task.isCancelled else { return [] }

        // 7. Search Shelf & Basket Dropped Items
        results.append(contentsOf: searchShelfAndBasket(
            entries: inputs.shelfEntries,
            normalizedQuery: normalizedQuery,
            tokens: tokens
        ))

        return results
    }

    // MARK: - Notes Search

    nonisolated private static func searchQuickNotes(
        notes: [QuickNote],
        normalizedQuery: String,
        tokens: [String],
        now: Date,
        formatter: RelativeDateTimeFormatter
    ) -> [ThunderstormDropletContentMatch] {
        var matches: [ThunderstormDropletContentMatch] = []

        for note in notes where !note.isBlank {
            let title = note.derivedTitle
            let preview = note.derivedPreview
            let content = note.content

            let score = calculateScore(
                title: title,
                subtitle: preview,
                detail: content,
                normalizedQuery: normalizedQuery,
                tokens: tokens
            )

            guard score > 0 else { continue }

            let timeString = formatter.localizedString(for: note.updatedAt, relativeTo: now)

            matches.append(
                ThunderstormDropletContentMatch(
                    title: title,
                    subtitle: "\(ExtensionType.notes.title) · \(timeString)",
                    detail: preview.isEmpty ? content : preview,
                    url: nil,
                    baseScore: score + 120,
                    symbolName: "note.text",
                    utilityCopyText: nil,
                    itemKind: .note(id: note.id)
                )
            )
        }

        return matches
    }

    // MARK: - Obsidian Notes Search

    nonisolated private static func searchObsidianNotes(
        notes: [ObsidianVaultNotesManager.VaultNote],
        normalizedQuery: String,
        tokens: [String],
        now: Date,
        formatter: RelativeDateTimeFormatter
    ) -> [ThunderstormDropletContentMatch] {
        var matches: [ThunderstormDropletContentMatch] = []

        for note in notes where !note.isBlank {
            let title = note.derivedTitle
            let preview = note.derivedPreview
            let content = note.content
            let path = note.relativePath

            let score = calculateScore(
                title: title,
                subtitle: path,
                detail: content,
                normalizedQuery: normalizedQuery,
                tokens: tokens
            )

            guard score > 0 else { continue }

            let timeString = formatter.localizedString(for: note.updatedAt, relativeTo: now)

            matches.append(
                ThunderstormDropletContentMatch(
                    title: title,
                    subtitle: "\(ExtensionType.obsidian.title) · \(path) · \(timeString)",
                    detail: preview.isEmpty ? content : preview,
                    url: nil,
                    baseScore: score + 110,
                    symbolName: "books.vertical",
                    utilityCopyText: nil,
                    itemKind: .obsidianNote(id: note.id)
                )
            )
        }

        return matches
    }

    // MARK: - OCR Search

    nonisolated private static func searchOCRItems(
        items: [OCRHistoryItem],
        normalizedQuery: String,
        tokens: [String],
        now: Date,
        formatter: RelativeDateTimeFormatter
    ) -> [ThunderstormDropletContentMatch] {
        var matches: [ThunderstormDropletContentMatch] = []

        for item in items {
            let text = item.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            let sourceTitle = item.source.title
            let score = calculateScore(
                title: text,
                subtitle: sourceTitle,
                detail: item.markdown ?? text,
                normalizedQuery: normalizedQuery,
                tokens: tokens
            )

            guard score > 0 else { continue }

            let timeString = formatter.localizedString(for: item.date, relativeTo: now)
            let previewTitle = String(text.prefix(80)).replacingOccurrences(of: "\n", with: " ")

            matches.append(
                ThunderstormDropletContentMatch(
                    title: previewTitle,
                    subtitle: "OCR · \(sourceTitle) · \(timeString)",
                    detail: text,
                    url: nil,
                    baseScore: score + 100,
                    symbolName: "text.viewfinder",
                    utilityCopyText: text,
                    itemKind: .ocr(id: item.id)
                )
            )
        }

        return matches
    }

    // MARK: - Clipboard Search

    nonisolated private static func searchClipboardItems(
        history: [ClipboardItem],
        normalizedQuery: String,
        tokens: [String],
        now: Date,
        formatter: RelativeDateTimeFormatter
    ) -> [ThunderstormDropletContentMatch] {
        var matches: [ThunderstormDropletContentMatch] = []

        for item in history.prefix(300) {
            let itemTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawContent = (item.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let ocrText = (item.ocrText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let sourceApp = item.sourceApp ?? ""

            let previewText: String
            switch item.type {
            case .text, .url, .color:
                previewText = rawContent
            case .file:
                let url = URL(fileURLWithPath: rawContent)
                previewText = url.lastPathComponent
            case .image:
                previewText = !ocrText.isEmpty ? ocrText : (item.customTitle ?? "Image")
            case .object:
                previewText = sourceApp.isEmpty ? item.customTitle ?? "Clip" : sourceApp
            }

            guard !itemTitle.isEmpty || !previewText.isEmpty else { continue }

            let detailText = !rawContent.isEmpty ? rawContent : previewText
            let score = calculateScore(
                title: itemTitle,
                subtitle: sourceApp.isEmpty ? item.type.rawValue : sourceApp,
                detail: detailText,
                normalizedQuery: normalizedQuery,
                tokens: tokens
            )

            guard score > 0 else { continue }

            let timeString = formatter.localizedString(for: item.date, relativeTo: now)
            let displayTitle = String(itemTitle.prefix(80)).replacingOccurrences(of: "\n", with: " ")
            let displayDetail = String(detailText.prefix(200)).replacingOccurrences(of: "\n", with: " ")

            let iconName: String
            switch item.type {
            case .text: iconName = "doc.on.clipboard"
            case .url: iconName = "link"
            case .color: iconName = "paintpalette"
            case .file: iconName = "doc"
            case .image: iconName = "photo"
            case .object: iconName = "shippingbox"
            }

            let subtitle = sourceApp.isEmpty
                ? "Clipboard · \(timeString)"
                : "Clipboard · \(sourceApp) · \(timeString)"

            let priorityBonus = (item.isPinned ? 300 : 0) + (item.isFavorite ? 150 : 0)

            matches.append(
                ThunderstormDropletContentMatch(
                    title: displayTitle,
                    subtitle: subtitle,
                    detail: displayDetail,
                    url: item.type == .file ? URL(fileURLWithPath: rawContent) : nil,
                    baseScore: score + 120 + Double(priorityBonus),
                    symbolName: iconName,
                    utilityCopyText: item.type == .text || item.type == .url ? rawContent : nil,
                    itemKind: .clipboard(id: item.id)
                )
            )
        }

        return matches
    }

    // MARK: - Voice Transcribe Search

    nonisolated private static func searchVoiceTranscribe(
        liveTranscript: String?,
        recordings: [VoiceRecordingInfoItem],
        normalizedQuery: String,
        tokens: [String]
    ) -> [ThunderstormDropletContentMatch] {
        var matches: [ThunderstormDropletContentMatch] = []

        // Live/in-flight transcript
        if let liveTranscript {
            let transcript = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            if !transcript.isEmpty {
                let score = calculateScore(
                    title: transcript,
                    subtitle: "Voice Transcribe",
                    detail: transcript,
                    normalizedQuery: normalizedQuery,
                    tokens: tokens
                )

                if score > 0 {
                    let preview = String(transcript.prefix(80)).replacingOccurrences(of: "\n", with: " ")
                    matches.append(
                        ThunderstormDropletContentMatch(
                            title: preview,
                            subtitle: String(localized: "\(ExtensionType.voiceTranscribe.title) · Live Transcript"),
                            detail: transcript,
                            url: nil,
                            baseScore: score + 150,
                            symbolName: "waveform.badge.mic",
                            utilityCopyText: transcript,
                            itemKind: .voiceTranscript(text: transcript)
                        )
                    )
                }
            }
        }

        // Saved recordings
        for recording in recordings {
            let title = recording.title
            let score = calculateScore(
                title: title,
                subtitle: recording.durationString,
                detail: recording.url.lastPathComponent,
                normalizedQuery: normalizedQuery,
                tokens: tokens
            )

            guard score > 0 else { continue }

            matches.append(
                ThunderstormDropletContentMatch(
                    title: title,
                    subtitle: "\(ExtensionType.voiceTranscribe.title) · \(recording.durationString)",
                    detail: recording.url.path,
                    url: recording.url,
                    baseScore: score + 80,
                    symbolName: "waveform.badge.mic",
                    utilityCopyText: nil,
                    itemKind: .voiceRecording(url: recording.url)
                )
            )
        }

        return matches
    }

    // MARK: - Tasks and Calendar Events Search

    nonisolated private static func searchTasksAndEvents(
        items: [ToDoItem],
        normalizedQuery: String,
        tokens: [String]
    ) -> [ThunderstormDropletContentMatch] {
        var matches: [ThunderstormDropletContentMatch] = []

        for item in items {
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }

            let isCalendar = item.externalSource == .calendar
            let subtitleText: String
            if isCalendar {
                if let due = item.dueDate {
                    subtitleText = String(localized: "Calendar · \(due.formatted(date: .abbreviated, time: .shortened))")
                } else {
                    subtitleText = String(localized: "Calendar Event")
                }
            } else {
                let priorityTitle = item.priority.localizedTitle
                let statusString = item.isCompleted ? String(localized: "Completed") : String(localized: "Task")
                subtitleText = "\(statusString) · \(priorityTitle)"
            }

            let score = calculateScore(
                title: title,
                subtitle: subtitleText,
                detail: item.isCompleted ? String(localized: "Completed") : String(localized: "Pending"),
                normalizedQuery: normalizedQuery,
                tokens: tokens
            )

            guard score > 0 else { continue }

            let iconName: String
            if isCalendar {
                iconName = "calendar"
            } else {
                iconName = item.isCompleted ? "checkmark.circle.fill" : "circle"
            }

            matches.append(
                ThunderstormDropletContentMatch(
                    title: title,
                    subtitle: subtitleText,
                    detail: title,
                    url: nil,
                    baseScore: score + (isCalendar ? 110 : 120),
                    symbolName: iconName,
                    utilityCopyText: nil,
                    itemKind: isCalendar ? .calendarEvent(id: item.id.uuidString) : .task(id: item.id)
                )
            )
        }

        return matches
    }

    // MARK: - Shelf and Basket Items Search

    nonisolated private static func searchShelfAndBasket(
        entries: [ThunderstormDropletContentInputs.ShelfEntry],
        normalizedQuery: String,
        tokens: [String]
    ) -> [ThunderstormDropletContentMatch] {
        var matches: [ThunderstormDropletContentMatch] = []

        for entry in entries {
            let name = entry.name
            let path = entry.url.path

            let score = calculateScore(
                title: name,
                subtitle: path,
                detail: path,
                normalizedQuery: normalizedQuery,
                tokens: tokens
            )

            guard score > 0 else { continue }

            matches.append(
                ThunderstormDropletContentMatch(
                    title: name,
                    subtitle: entry.isBasket ? String(localized: "Floating File Tray") : String(localized: "File Tray"),
                    detail: path,
                    url: entry.url,
                    baseScore: score + 95,
                    symbolName: entry.isDirectory ? "folder.fill" : "tray.2.fill",
                    utilityCopyText: nil,
                    itemKind: .shelfItem(url: entry.url)
                )
            )
        }

        return matches
    }

    // MARK: - Scoring Helpers

    nonisolated private static func calculateScore(
        title: String,
        subtitle: String,
        detail: String,
        normalizedQuery: String,
        tokens: [String]
    ) -> Double {
        let normalizedTitle = normalized(title)
        let normalizedSubtitle = normalized(subtitle)
        let normalizedDetail = normalized(detail)

        var score = 0.0

        if normalizedTitle == normalizedQuery {
            score += 1800
        } else if normalizedTitle.hasPrefix(normalizedQuery) {
            score += 1400
        } else if containsWordPrefix(normalizedTitle, query: normalizedQuery) {
            score += 1000
        } else if normalizedTitle.contains(normalizedQuery) {
            score += 650
        } else if normalizedSubtitle.contains(normalizedQuery) {
            score += 250
        } else if normalizedDetail.hasPrefix(normalizedQuery) {
            score += 600
        } else if containsWordPrefix(normalizedDetail, query: normalizedQuery) {
            score += 450
        } else if normalizedDetail.contains(normalizedQuery) {
            score += 250
        }

        if !tokens.isEmpty {
            let allTokensInTitle = tokens.allSatisfy { normalizedTitle.contains($0) }
            let allTokensInDetail = tokens.allSatisfy { normalizedDetail.contains($0) }

            if allTokensInTitle {
                score += 500
            } else if allTokensInDetail {
                score += 250
            }

            for token in tokens where token != normalizedQuery {
                if normalizedTitle.contains(token) {
                    score += 100
                }
                if normalizedSubtitle.contains(token) {
                    score += 50
                }
                if normalizedDetail.contains(token) {
                    score += 30
                }
            }
        }

        return score
    }

    nonisolated private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .autoupdatingCurrent)
    }

    nonisolated private static func containsWordPrefix(_ text: String, query: String) -> Bool {
        if query.contains(" ") {
            return text.contains(query)
        }
        let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return words.contains(where: { $0.hasPrefix(query) })
    }
}
