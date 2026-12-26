import DroppyKit
//
//  ThunderstormClipboardSearch.swift
//  Droppy
//
//  What the launcher's Clipboard screen lists, and in what order: pinned
//  entries first, then favorites, then every other entry under the day it
//  was copied, newest first. A search covers the whole history (no cap):
//  every word typed has to appear somewhere in an entry (its text, its file
//  path, the app it came from, its tag), and entries that only come close
//  (one typo, or the letters in order) follow in a section of their own.
//  With "Find clips by their text" on, the words recognized in an
//  image or a PDF count too; what is pasted is always the entry itself.
//
//  Pure functions over a value snapshot, so a search runs off the main
//  thread and can be cancelled between entries.
//

import Foundation

/// The type filter, the tag filter and the words typed.
struct ThunderstormClipboardQuery: Equatable, Sendable {
    var text: String = ""
    var kind: ThunderstormClipboardKind?
    var tagID: UUID?
    var searchesRecognizedText = false

    var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The screen's rows, in sections.
struct ThunderstormClipboardListing: Sendable {
    struct Section: Identifiable, Sendable {
        enum Kind: Sendable {
            case pinned
            case favorites
            case day
            case closeMatches
        }

        let id: String
        let title: String
        let kind: Kind
        let matches: [ThunderstormClipboardMatch]
    }

    let sections: [Section]
    /// Every row, top to bottom, for the arrow keys.
    let rows: [ThunderstormClipboardMatch]
    /// How many entries the history holds, whatever the filters let through.
    let historyCount: Int

    static let empty = ThunderstormClipboardListing(sections: [], rows: [], historyCount: 0)

    init(sections: [Section], rows: [ThunderstormClipboardMatch]? = nil, historyCount: Int) {
        self.sections = sections
        self.rows = rows ?? sections.flatMap(\.matches)
        self.historyCount = historyCount
    }

    /// The pinned rows in their order, for ⌘1 to ⌘0.
    var pinnedRows: [ThunderstormClipboardMatch] {
        sections.first { $0.kind == .pinned }?.matches ?? []
    }

    /// The newest entry that is not pinned or a favorite: where the
    /// highlight starts.
    var newestRow: ThunderstormClipboardMatch? {
        sections.first { $0.kind == .day }?.matches.first ?? rows.first
    }
}

enum ThunderstormClipboardSearch {
    /// A copy of what the search reads, taken on the main thread.
    struct Inputs: Sendable {
        let history: [ClipboardItem]
        let tagNames: [UUID: String]
        let tagsEnabled: Bool
        let pinnedBeforeFavorites: Bool
        /// Text recognized in copied PDFs and image files, by entry id
        /// (`ThunderstormClipboardTextIndex`). Images copied as pictures
        /// carry theirs on the entry (`ClipboardItem.ocrText`).
        let recognizedText: [UUID: String]
    }

    /// How much of an entry's text a search reads.
    private static let searchedTextLength = 10_000
    /// The most "close matches" listed under the exact ones.
    private static let closeMatchLimit = 40

    // MARK: - Listing

    nonisolated static func listing(
        for query: ThunderstormClipboardQuery,
        inputs: Inputs,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ThunderstormClipboardListing {
        let words = query.trimmedText
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        let fuzzyNeedle = ThunderstormStringUtilities.normalized(query.trimmedText)

        var pinned: [Entry] = []
        var favorites: [Entry] = []
        var regular: [Entry] = []
        var close: [Entry] = []

        for (offset, item) in inputs.history.enumerated() {
            if offset % 256 == 0, Task.isCancelled { return .empty }
            if let tagID = query.tagID, item.tagId != tagID { continue }
            // A type filter has to know what every entry is, and what
            // passes it is that type. Without one, only a row that is listed
            // works it out (`RowFormatter.match`), so a search never reads
            // the clips it passes over.
            if let wanted = query.kind, ThunderstormClipboardKind.kind(of: item) != wanted { continue }
            let entry = Entry(item: item, filteredKind: query.kind)

            if !words.isEmpty {
                if !matchesEveryWord(words, item: item, query: query, inputs: inputs) {
                    if isCloseMatch(fuzzyNeedle, item: item) { close.append(entry) }
                    continue
                }
            }
            if item.isPinned {
                pinned.append(entry)
            } else if item.isFavorite {
                favorites.append(entry)
            } else {
                regular.append(entry)
            }
        }

        let byDate: (Entry, Entry) -> Bool = { $0.item.date > $1.item.date }
        pinned.sort(by: byDate)
        favorites.sort(by: byDate)
        regular.sort(by: byDate)
        close.sort(by: byDate)

        let formatter = RowFormatter(now: now, calendar: calendar, inputs: inputs)
        var sections: [ThunderstormClipboardListing.Section] = []

        let pinnedSection = ThunderstormClipboardListing.Section(
            id: "pinned",
            title: String(localized: "Pinned"),
            kind: .pinned,
            matches: pinned.map { formatter.match(for: $0, showsDay: true) }
        )
        let favoritesSection = ThunderstormClipboardListing.Section(
            id: "favorites",
            title: String(localized: "Favorites"),
            kind: .favorites,
            matches: favorites.map { formatter.match(for: $0, showsDay: true) }
        )
        let kept = inputs.pinnedBeforeFavorites
            ? [pinnedSection, favoritesSection]
            : [favoritesSection, pinnedSection]
        sections += kept.filter { !$0.matches.isEmpty }

        // One section per day, newest first.
        var currentDay: Date?
        var dayRows: [ThunderstormClipboardMatch] = []
        func closeDay() {
            guard let day = currentDay, !dayRows.isEmpty else { return }
            sections.append(ThunderstormClipboardListing.Section(
                id: "day-\(Int(day.timeIntervalSinceReferenceDate))",
                title: formatter.dayTitle(for: day),
                kind: .day,
                matches: dayRows
            ))
            dayRows = []
        }
        for (offset, entry) in regular.enumerated() {
            if offset % 256 == 0, Task.isCancelled { return .empty }
            let day = calendar.startOfDay(for: entry.item.date)
            if day != currentDay {
                closeDay()
                currentDay = day
            }
            dayRows.append(formatter.match(for: entry, showsDay: false))
        }
        closeDay()

        if !close.isEmpty {
            sections.append(ThunderstormClipboardListing.Section(
                id: "close-matches",
                title: String(localized: "Close matches"),
                kind: .closeMatches,
                matches: close.prefix(closeMatchLimit).map { formatter.match(for: $0, showsDay: true) }
            ))
        }

        return ThunderstormClipboardListing(sections: sections, historyCount: inputs.history.count)
    }

    /// An entry, with what it is when the type filter already worked that
    /// out.
    private struct Entry {
        let item: ClipboardItem
        /// The type filter's kind, which every entry that passed it has;
        /// nil without a filter.
        let filteredKind: ThunderstormClipboardKind?

        /// What the entry is. Read once per listed row.
        var kind: ThunderstormClipboardKind? {
            filteredKind ?? ThunderstormClipboardKind.kind(of: item)
        }
    }

    // MARK: - Matching

    /// Every typed word appears in one of the entry's fields, ignoring case
    /// and accents.
    nonisolated static func matchesEveryWord(
        _ words: [String],
        item: ClipboardItem,
        query: ThunderstormClipboardQuery,
        inputs: Inputs
    ) -> Bool {
        let fields = searchableFields(of: item, query: query, inputs: inputs)
        return words.allSatisfy { word in
            fields.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    /// The text an entry is found by. A hidden entry (a password manager's)
    /// is found by its app and its name only, never by what it holds.
    nonisolated static func searchableFields(
        of item: ClipboardItem,
        query: ThunderstormClipboardQuery,
        inputs: Inputs
    ) -> [String] {
        var fields: [String] = []
        if let source = item.sourceApp, !source.isEmpty { fields.append(source) }
        if inputs.tagsEnabled, let tagID = item.tagId, let name = inputs.tagNames[tagID] { fields.append(name) }
        if let custom = item.customTitle, !custom.isEmpty { fields.append(custom) }
        guard !item.isConcealed else { return fields }

        switch item.type {
        case .text, .url, .color:
            if let content = item.content { fields.append(String(content.prefix(searchedTextLength))) }
        case .file:
            if let path = item.content { fields.append(path) }
        case .image, .object:
            fields.append(item.title)
        }
        if query.searchesRecognizedText {
            if let ocr = item.ocrText, !ocr.isEmpty { fields.append(String(ocr.prefix(searchedTextLength))) }
            if let recognized = inputs.recognizedText[item.id], !recognized.isEmpty { fields.append(recognized) }
        }
        return fields
    }

    /// One typo, or the letters in order from the start of a word, in the
    /// entry's name or its first line. Never in a hidden entry's content.
    nonisolated static func isCloseMatch(_ needle: String, item: ClipboardItem) -> Bool {
        guard needle.count >= 3, !needle.contains(where: \.isWhitespace) else { return false }
        var candidates: [String] = []
        if item.isConcealed {
            if let source = item.sourceApp { candidates.append(source) }
        } else {
            candidates.append(item.title)
            if item.type == .file, let path = item.content {
                candidates.append((path as NSString).lastPathComponent)
            }
            if let source = item.sourceApp { candidates.append(source) }
        }
        for candidate in candidates {
            let value = ThunderstormStringUtilities.normalized(String(candidate.prefix(120)))
            guard !value.isEmpty else { continue }
            if ThunderstormFuzzyMatch.isOneTypoMatch(value, query: needle)
                || ThunderstormFuzzyMatch.isScatteredMatch(value, query: needle) {
                return true
            }
        }
        return false
    }

    // MARK: - Rows

    /// Turns entries into rows: a clean title, and a subtitle with what the
    /// entry is, its tag, its app and when it was copied.
    private struct RowFormatter {
        let now: Date
        let calendar: Calendar
        let inputs: Inputs
        let timeFormatter: DateFormatter
        let dayFormatter: DateFormatter
        let weekdayFormatter: DateFormatter

        init(now: Date, calendar: Calendar, inputs: Inputs) {
            self.now = now
            self.calendar = calendar
            self.inputs = inputs
            timeFormatter = DateFormatter()
            timeFormatter.dateStyle = .none
            timeFormatter.timeStyle = .short
            dayFormatter = DateFormatter()
            dayFormatter.setLocalizedDateFormatFromTemplate("EEEEdMMMMy")
            weekdayFormatter = DateFormatter()
            weekdayFormatter.setLocalizedDateFormatFromTemplate("EEEE")
        }

        func dayTitle(for day: Date) -> String {
            if calendar.isDateInToday(day) { return String(localized: "Today") }
            if calendar.isDateInYesterday(day) { return String(localized: "Yesterday") }
            if let days = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: now)).day, days < 7 {
                return weekdayFormatter.string(from: day)
            }
            return dayFormatter.string(from: day)
        }

        /// `showsDay`: the row is not under its day's heading (pinned,
        /// favorites, close matches), so it says which day too.
        func match(for entry: Entry, showsDay: Bool) -> ThunderstormClipboardMatch {
            let item = entry.item
            // Worked out once per row: the subtitle, the type filter, Open
            // and the preview all read this one answer.
            let kind = entry.kind
            return ThunderstormClipboardMatch(
                item: item,
                title: ThunderstormClipboardSearch.title(for: item),
                subtitle: subtitle(for: item, kind: kind, showsDay: showsDay),
                accessoryText: nil,
                kind: kind,
                stateKey: [
                    item.isPinned ? "p" : "",
                    item.isFavorite ? "f" : "",
                    item.tagId?.uuidString ?? "",
                    String(item.contentRevision),
                    String(item.ocrText?.count ?? -1),
                ].joined(separator: "|")
            )
        }

        private func subtitle(for item: ClipboardItem, kind: ThunderstormClipboardKind?, showsDay: Bool) -> String {
            var parts: [String] = []
            // Only a colour is read again, and a colour is a short text.
            if !item.isConcealed, kind == .color, let color = ThunderstormClipboardService.colorValue(of: item) {
                let written = item.content?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
                parts.append(contentsOf: [color.hex, color.rgb].filter { $0.lowercased() != written }.prefix(1))
            } else {
                parts.append(ThunderstormClipboardSearch.typeLabel(forKind: kind))
            }
            if inputs.tagsEnabled, let tagID = item.tagId, let name = inputs.tagNames[tagID] {
                parts.append(name)
            }
            if let source = item.sourceApp?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
                parts.append(source)
            }
            if showsDay {
                parts.append(dayTitle(for: calendar.startOfDay(for: item.date)) + ", " + timeFormatter.string(from: item.date))
            } else {
                parts.append(timeFormatter.string(from: item.date))
            }
            return parts.joined(separator: " · ")
        }
    }

    /// The row's name: the entry's own name, its first line of text, or its
    /// file's name. A hidden entry never shows what it holds.
    nonisolated static func title(for item: ClipboardItem) -> String {
        if item.isConcealed {
            if let custom = item.customTitle, !custom.isEmpty { return custom }
            return String(localized: "Hidden item")
        }
        if item.type == .text, item.customTitle?.isEmpty ?? true, let content = item.content {
            let line = content
                .prefix(400)
                .split(whereSeparator: \.isNewline)
                .lazy
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }
            if let line, !line.isEmpty { return String(line.prefix(160)) }
        }
        let collapsed = item.title
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.isEmpty ? String(localized: "Clipboard Item") : collapsed
    }

    /// What kind of entry it is, in a word, for a kind already worked out
    /// (`ThunderstormClipboardMatch.kind`).
    nonisolated static func typeLabel(forKind kind: ThunderstormClipboardKind?) -> String {
        switch kind {
        case .text: return String(localized: "Text")
        case .link: return String(localized: "Link")
        case .email: return String(localized: "Email")
        case .color: return String(localized: "Color")
        case .image: return String(localized: "Image")
        case .file: return String(localized: "File")
        case nil: return String(localized: "Clip")
        }
    }
}
