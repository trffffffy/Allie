import DroppyKit
//
//  ThunderstormDictionary.swift
//  Droppy
//
//  The dictionaries on the Mac, from the launcher. "define serendipity"
//  (or "def", "meaning of", "definition of", "dict") is a row with the
//  word's first sense; Return opens the whole entry in a pane of its own
//  (`ThunderstormDictionaryScreen`), ⌘Return opens the Dictionary app on
//  it. "Define Word" opens the pane empty, to look up whatever is typed,
//  and can have a hotkey of its own.
//
//  What is public: Dictionary Services' `DCSCopyTextDefinition`, which
//  returns the full text of the entry from the first of the Mac's active
//  dictionaries (Dictionary, Settings) that has the word. The pane shows
//  all of that text, split into its senses and sections. Reading every
//  dictionary at once, the thesaurus included, and the entries' own
//  formatting takes Dictionary Services calls Apple does not publish, so
//  for those ⌘Return opens the Dictionary app, which shows every one.
//

import AppKit
import Combine
import CoreServices
import SwiftUI

// MARK: - Looking up

@MainActor
enum ThunderstormDictionaryLookup {
    /// A word looked up: its entry's text, parsed, or nothing.
    struct Entry: Sendable {
        let text: String
        let definition: ThunderstormDefinition
    }

    /// What is known about a word without looking it up.
    enum Cached {
        case found(Entry)
        case missing
        case unknown
    }

    private static var cache: [String: Entry] = [:]
    private static var misses: Set<String> = []
    private static var order: [String] = []
    private static let cacheLimit = 64
    /// The lookups under way, by word: the launcher's row and the pane ask
    /// for the same word, and share one lookup.
    private static var inFlight: [String: Task<Entry?, Never>] = [:]

    /// Dictionary Services, one lookup at a time. It is not documented as
    /// safe on several threads at once.
    private nonisolated static let dictionaryServicesQueue = DispatchQueue(
        label: "iordv.Droppy.thunderstorm.dictionary",
        qos: .userInitiated
    )

    /// What the last few lookups found, from memory only. Never touches
    /// Dictionary Services, so it is safe on every keystroke.
    static func cached(_ word: String) -> Cached {
        let key = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return .missing }
        if let entry = cache[key] { return .found(entry) }
        return misses.contains(key) ? .missing : .unknown
    }

    /// The entry from the first active dictionary that has `word`, or nil.
    /// Dictionary Services runs off the main thread (the first lookup after
    /// launch loads the dictionaries, which takes long), and the entry is
    /// parsed there too. Remembered for the last few words.
    static func entry(of word: String) async -> Entry? {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch cached(trimmed) {
        case .found(let entry): return entry
        case .missing: return nil
        case .unknown: break
        }
        let key = trimmed.lowercased()
        if let running = inFlight[key] { return await running.value }
        // Not tied to the caller: when the next keystroke cancels the
        // caller, the lookup still finishes and is remembered.
        let lookup = Task<Entry?, Never> {
            let found = await Self.lookUpInDictionaryServices(trimmed)
            Self.remember(key, found)
            Self.inFlight[key] = nil
            return found
        }
        inFlight[key] = lookup
        return await lookup.value
    }

    /// `word` looked up on Dictionary Services' queue.
    private static func lookUpInDictionaryServices(_ word: String) async -> Entry? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Entry?, Never>) in
            Self.dictionaryServicesQueue.async {
                continuation.resume(returning: Self.lookUpNow(word))
            }
        }
    }

    private nonisolated static func lookUpNow(_ word: String) -> Entry? {
        let range = CFRange(location: 0, length: (word as NSString).length)
        guard let found = DCSCopyTextDefinition(nil, word as CFString, range)?.takeRetainedValue() else { return nil }
        let text = found as String
        return Entry(text: text, definition: ThunderstormDefinitionText.parse(text, word: word))
    }

    private static func remember(_ key: String, _ entry: Entry?) {
        guard cache[key] == nil, !misses.contains(key) else { return }
        if let entry {
            cache[key] = entry
        } else {
            misses.insert(key)
        }
        order.append(key)
        if order.count > cacheLimit {
            let dropped = order.removeFirst()
            cache.removeValue(forKey: dropped)
            misses.remove(dropped)
        }
    }

    /// Opens the Dictionary app on `word`, every dictionary in reach.
    static func openInDictionary(_ word: String) {
        let encoded = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? word
        if let url = URL(string: "dict://\(encoded)") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Reading an entry

/// A dictionary entry, split for reading: the headword, its pronunciation,
/// and the body in blocks (numbered senses, sections such as ORIGIN, plain
/// text). Nothing of the text is dropped, only broken into lines.
struct ThunderstormDefinition: Equatable, Sendable {
    struct Block: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case text
            case sense
            case section
        }

        let id: Int
        let kind: Kind
        /// The sense's number or the section's name.
        let label: String?
        let text: String
    }

    let headword: String
    let pronunciation: String?
    let blocks: [Block]
    /// All of it as plain text, for copying.
    let plainText: String

    /// The first sense, on one line, for a row's subtitle.
    var summary: String {
        let first = blocks.first { $0.kind == .sense } ?? blocks.first
        return String((first?.text ?? "").prefix(160))
    }
}

enum ThunderstormDefinitionText {
    /// The sections the Mac's dictionaries write in capitals, as the pane
    /// shows them: in sentence case, since Droppy never shows full capitals.
    /// Only these open a section, so an acronym in a sense ("UNESCO",
    /// "NASDAQ") stays part of its sentence.
    private static let sectionNames: [String: String] = [
        // English (Oxford dictionaries and thesauruses).
        "ORIGIN": "Origin", "PHRASES": "Phrases", "PHRASAL VERBS": "Phrasal verbs",
        "PHRASAL VERB": "Phrasal verb", "DERIVATIVES": "Derivatives", "USAGE": "Usage",
        "NOTE": "Note", "USAGE NOTE": "Usage note", "SYNONYMS": "Synonyms",
        "ANTONYMS": "Antonyms", "CHOOSE THE RIGHT WORD": "Choose the right word",
        "WORD LINKS": "Word links", "WORD TOOLKIT": "Word toolkit", "SPELLING": "Spelling",
        "PRONUNCIATION": "Pronunciation", "GRAMMAR": "Grammar", "IDIOMS": "Idioms",
        // German, Dutch, French, Spanish, Italian, Portuguese.
        "HERKUNFT": "Herkunft", "WENDUNGEN": "Wendungen", "SYNONYME": "Synonyme",
        "HERKOMST": "Herkomst", "AFLEIDINGEN": "Afleidingen", "UITDRUKKINGEN": "Uitdrukkingen",
        "ORIGINE": "Origine", "ÉTYMOLOGIE": "Étymologie", "DÉRIVÉS": "Dérivés", "LOCUTIONS": "Locutions",
        "ORIGEN": "Origen", "ETIMOLOGÍA": "Etimología", "DERIVADOS": "Derivados", "LOCUCIONES": "Locuciones",
        "ETIMOLOGIA": "Etimologia", "DERIVATI": "Derivati", "LOCUZIONI": "Locuzioni",
        "ORIGEM": "Origem", "DERIVADAS": "Derivadas", "EXPRESSÕES": "Expressões",
    ]

    /// The longest section name, in words.
    private static let longestSectionName = sectionNames.keys
        .map { $0.split(separator: " ").count }
        .max() ?? 1

    static func parse(_ raw: String, word: String) -> ThunderstormDefinition {
        let text = raw
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")

        // "word | pronunciation | the rest".
        var headword = word
        var pronunciation: String?
        var body = text
        let parts = text.components(separatedBy: " | ")
        if parts.count >= 2, parts[0].count <= word.count + 40 {
            headword = parts[0].trimmingCharacters(in: .whitespaces)
            if parts.count >= 3 {
                pronunciation = parts[1].trimmingCharacters(in: .whitespaces)
                body = parts[2...].joined(separator: " | ")
            } else {
                body = parts[1]
            }
        }

        var blocks: [ThunderstormDefinition.Block] = []
        var kind = ThunderstormDefinition.Block.Kind.text
        var label: String?
        var words: [String] = []
        var lastSense = 0

        func close() {
            let joined = words.joined(separator: " ")
            if !joined.isEmpty || label != nil {
                blocks.append(ThunderstormDefinition.Block(id: blocks.count, kind: kind, label: label, text: joined))
            }
            words = []
        }

        let tokens = body.split(separator: " ").map(String.init)
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            let next = index + 1 < tokens.count ? tokens[index + 1] : nil
            // A numbered sense: "1", "2"… in order, before a word. The
            // dictionaries often start one straight after an example with
            // no full stop ("filling for teeth 2 a deep lustrous yellow"),
            // so no sentence end is asked for. A number after a word that
            // takes one belongs to its sentence instead ("a rise of 2
            // percent", "(sense 2 of"), unless a bracket opens the sense.
            if token.count <= 2, let number = Int(token), number == 1 || number == lastSense + 1,
               let opening = next?.first, opening.isLetter || opening == "(" || opening == "[",
               opening == "(" || opening == "[" || !Self.wordsBeforeANumber.contains(words.last ?? "") {
                close()
                kind = .sense
                label = token
                lastSense = number
                index += 1
                continue
            }
            // A section the dictionaries name in capitals: ORIGIN, PHRASES,
            // PHRASAL VERBS.
            if let (name, length) = sectionName(at: index, in: tokens) {
                close()
                kind = .section
                label = name
                lastSense = 0
                index += length
                continue
            }
            // A bullet starts a line of its own.
            if token == "•" || token == "▸" {
                close()
                kind = .text
                label = nil
                index += 1
                continue
            }
            words.append(token)
            index += 1
        }
        close()

        var lines = [headword]
        if let pronunciation { lines.append(pronunciation) }
        for block in blocks {
            lines.append([block.label, block.text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " "))
        }
        return ThunderstormDefinition(
            headword: headword,
            pronunciation: pronunciation,
            blocks: blocks,
            plainText: lines.joined(separator: "\n")
        )
    }

    /// The section name starting at `index`, longest first, as the pane
    /// shows it, and how many words it took.
    private static func sectionName(at index: Int, in tokens: [String]) -> (String, Int)? {
        // Section names are capitals; most words are not, and stop here.
        guard tokens[index].contains(where: \.isUppercase) else { return nil }
        let longest = min(longestSectionName, tokens.count - index)
        guard longest > 0 else { return nil }
        for length in stride(from: longest, through: 1, by: -1) {
            let candidate = tokens[index..<(index + length)].joined(separator: " ")
            if let shown = sectionNames[candidate] { return (shown, length) }
        }
        return nil
    }

    /// Words a number follows inside a sentence ("of 2", "per 1", "than 2",
    /// "(sense 2"), never the last word before a new sense. Particles are
    /// left out on purpose ("about", "in", "by", "over"): a phrasal verb
    /// ("come about 1 happen") and many examples end on one right before
    /// the next sense. So are nouns ("page", "number"), which end senses.
    private static let wordsBeforeANumber: Set<String> = [
        "of", "per", "than", "the", "a", "an", "and", "or", "every", "between",
        "nearly", "almost", "approximately", "roughly", "exactly",
        "sense", "senses", "(sense", "(senses",
    ]
}

// MARK: - The provider

/// "Define Word" as a command, and a definition row for "define …".
@MainActor
final class ThunderstormDictionaryProvider: ThunderstormLibraryProvider, ThunderstormPanelCommandProviding {
    static let shared = ThunderstormDictionaryProvider()

    static let lookupCommandID = "define:dictionary"
    /// A word's row: `define:entry|<word>`.
    private static let entryPrefix = "define:entry|"
    private static let triggers = ["define ", "def ", "meaning of ", "definition of ", "dict "]

    let commandPrefix = "define"

    /// The word waiting to be looked up for the launcher's row.
    private var pendingWord: String?
    private var pendingLookup: Task<Void, Never>?

    private init() {}

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        [
            ThunderstormCommandDescriptor(
                id: Self.lookupCommandID,
                title: String(localized: "Define Word"),
                subtitle: String(localized: "Dictionary"),
                detail: String(localized: "Look up a word in the dictionaries on this Mac."),
                symbolName: "character.book.closed",
                keywords: ["dictionary", "define", "definition", "meaning", "look up", "thesaurus"],
                rankingBias: 24
            ),
        ]
    }

    /// The row shows at once from what is known; a word not looked up yet
    /// is looked up off the main thread, and the row fills in when it
    /// lands. Dictionary Services used to run here, on the main thread, for
    /// every prefix typed ("define serendipity" asked eleven times).
    func queryResults(for query: String) -> [ThunderstormSearchResult] {
        guard let word = Self.word(inQuery: query) else { return [] }
        let entry: ThunderstormDictionaryLookup.Entry?
        switch ThunderstormDictionaryLookup.cached(word) {
        case .found(let found):
            entry = found
        case .missing:
            entry = nil
        case .unknown:
            entry = nil
            lookUpForRow(word)
        }
        let encoded = word.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? word
        return [.libraryCommand(
            id: Self.entryPrefix + encoded,
            title: word,
            subtitle: entry.map(\.definition.summary) ?? String(localized: "Look up in Dictionary"),
            detail: entry?.text ?? "",
            symbolName: "character.book.closed",
            score: 2700
        )]
    }

    /// The word after "define " (or another trigger), or nil.
    private static func word(inQuery query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let lower = trimmed.lowercased()
        guard let trigger = triggers.first(where: { lower.hasPrefix($0) }) else { return nil }
        let word = String(trimmed.dropFirst(trigger.count)).trimmingCharacters(in: .whitespaces)
        return word.isEmpty ? nil : word
    }

    /// Looks `word` up once typing pauses, and runs the launcher's query
    /// again when it found an entry and the launcher still asks for it.
    private func lookUpForRow(_ word: String) {
        let key = word.lowercased()
        guard pendingWord != key else { return }
        pendingWord = key
        pendingLookup?.cancel()
        pendingLookup = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            let entry = await ThunderstormDictionaryLookup.entry(of: word)
            guard let self, self.pendingWord == key else { return }
            self.pendingWord = nil
            self.pendingLookup = nil
            guard entry != nil,
                  let model = ThunderstormWindowController.shared.rootSearchModel,
                  Self.word(inQuery: model.query)?.lowercased() == key else { return }
            model.refreshForLateLibraryResults()
        }
    }

    static func word(fromCommandID commandID: String) -> String? {
        guard commandID.hasPrefix(entryPrefix) else { return nil }
        let encoded = String(commandID.dropFirst(entryPrefix.count))
        let word = encoded.removingPercentEncoding ?? encoded
        return word.isEmpty ? nil : word
    }

    /// From outside the launcher: "Define Word" opens on its own; a word
    /// opens in the Dictionary app.
    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        if commandID == Self.lookupCommandID {
            return {
                ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormDictionaryScreen.screenID)
            }
        }
        guard let word = Self.word(fromCommandID: commandID) else { return nil }
        return { ThunderstormDictionaryLookup.openInDictionary(word) }
    }

    /// Return in the launcher: the whole entry slides in.
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        if commandID == Self.lookupCommandID {
            return { ThunderstormWindowController.shared.push(ThunderstormDictionaryScreen(word: "")) }
        }
        guard let word = Self.word(fromCommandID: commandID) else { return nil }
        return { ThunderstormWindowController.shared.push(ThunderstormDictionaryScreen(word: word)) }
    }

    /// ⌘Return on a definition row opens the Dictionary app on the word.
    static func rowActions(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        guard let commandID = result.commandID, let word = Self.word(fromCommandID: commandID) else { return [] }
        return [
            ThunderstormMenuItem(
                id: "dictionary.open",
                title: String(localized: "Open in Dictionary"),
                symbolName: "book",
                startsSection: true,
                chord: ThunderstormKeyChord(.returnKey, [.command])
            ) {
                ThunderstormWindowController.shared.dismissForExternalAction {
                    ThunderstormDictionaryLookup.openInDictionary(word)
                }
            },
        ]
    }
}

// MARK: - The pane

/// A word's whole entry. The search field holds the word: type another to
/// look it up instead.
///
/// Keys: ↑ ↓ (⌃N ⌃P) step through the senses, ↵ copies the entry, ⌘↵
/// opens the Dictionary app on the word.
@MainActor
final class ThunderstormDictionaryScreen: ThunderstormScreen {
    static let screenID = "thunderstorm.dictionary"

    @Published private(set) var definition: ThunderstormDefinition?
    /// The word the pane shows, once looked up.
    @Published private(set) var word = ""
    @Published var focusedBlock: Int?
    /// A word is being looked up and nothing is on screen yet.
    @Published private(set) var isLookingUp = false

    private var lookup: Task<Void, Never>?

    init(word: String) {
        super.init(
            id: Self.screenID,
            title: String(localized: "Dictionary"),
            symbolName: "character.book.closed",
            searchPlaceholder: String(localized: "Look up a word…")
        )
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            query = trimmed
            lookUp(trimmed, after: nil)
        }
    }

    override func queryDidChange(_ query: String) {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else {
            lookup?.cancel()
            isLookingUp = false
            definition = nil
            word = ""
            focusedBlock = nil
            return
        }
        lookUp(typed, after: .milliseconds(120))
    }

    /// Shows `typed`'s entry: at once when it was looked up lately,
    /// otherwise off the main thread, after `delay` while typing. What is on
    /// screen stays until the new entry is ready, so the pane never flashes
    /// "No definition" on the way.
    private func lookUp(_ typed: String, after delay: Duration?) {
        lookup?.cancel()
        switch ThunderstormDictionaryLookup.cached(typed) {
        case .found(let entry):
            show(typed, entry.definition)
            return
        case .missing:
            show(typed, nil)
            return
        case .unknown:
            break
        }
        isLookingUp = word.isEmpty
        lookup = Task { [weak self] in
            if let delay {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            let entry = await ThunderstormDictionaryLookup.entry(of: typed)
            guard !Task.isCancelled, let self else { return }
            self.show(typed, entry?.definition)
        }
    }

    private func show(_ typed: String, _ definition: ThunderstormDefinition?) {
        isLookingUp = false
        word = typed
        focusedBlock = nil
        self.definition = definition
    }

    override func willDisappear() {
        lookup?.cancel()
        isLookingUp = false
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        var step = 0
        if ThunderstormKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) { step = 1 }
        if ThunderstormKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) { step = -1 }
        guard step != 0 else { return false }
        guard let blocks = definition?.blocks, !blocks.isEmpty else { return true }
        let index = focusedBlock ?? (step > 0 ? -1 : blocks.count)
        focusedBlock = min(max(index + step, 0), blocks.count - 1)
        return true
    }

    /// What is typed, while it is not the word on screen yet: its lookup is
    /// on its way. Return and ⌘Return act on it, never on the entry it is
    /// about to replace.
    private var pendingWord: String? {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty || typed == word ? nil : typed
    }

    /// The word Return and ⌘Return act on.
    private var actionWord: String { pendingWord ?? word }

    /// Whether Return copies a definition rather than searching the
    /// Dictionary app. While a lookup is on its way the button keeps what it
    /// said (Copy Definition for the first word), so the footer holds still
    /// as you type.
    private var returnCopies: Bool {
        pendingWord == nil ? definition != nil : definition != nil || word.isEmpty
    }

    override var actionsTitle: String? { actionWord.isEmpty ? nil : actionWord }

    override var primaryAction: ThunderstormMenuItem? {
        let target = actionWord
        guard !target.isEmpty else { return nil }
        // No definition here: Return and ⌘Return both search the
        // Dictionary app, which may have the word in another dictionary.
        guard returnCopies else { return Self.openInDictionaryItem(target, startsSection: false) }
        if pendingWord == nil, let definition {
            return Self.copyDefinitionItem { Self.copyToPasteboard(definition) }
        }
        // Typed past the entry on screen: the typed word's entry is copied
        // once its lookup lands, or the Dictionary app searches for the
        // word when the dictionaries have none.
        return Self.copyDefinitionItem {
            Task {
                if let entry = await ThunderstormDictionaryLookup.entry(of: target) {
                    Self.copyToPasteboard(entry.definition)
                } else {
                    Self.searchDictionaryApp(for: target)
                }
            }
        }
    }

    override var actions: [ThunderstormMenuItem] {
        guard let primary = primaryAction else { return [] }
        var items = [primary]
        if returnCopies {
            items.append(Self.openInDictionaryItem(actionWord, startsSection: true))
        }
        return items
    }

    private static func copyDefinitionItem(_ action: @escaping @MainActor () -> Void) -> ThunderstormMenuItem {
        ThunderstormMenuItem(
            id: "open",
            title: String(localized: "Copy Definition"),
            symbolName: "doc.on.doc",
            shortcut: ["↵"],
            action: action
        )
    }

    /// The Dictionary app on `word`: Return's own action when the
    /// dictionaries have no entry, ⌘Return's in a section of its own
    /// beside Copy Definition.
    private static func openInDictionaryItem(_ word: String, startsSection: Bool) -> ThunderstormMenuItem {
        ThunderstormMenuItem(
            id: startsSection ? "dictionary.open" : "open",
            title: String(localized: "Open in Dictionary"),
            symbolName: "book",
            startsSection: startsSection,
            chord: ThunderstormKeyChord(.returnKey, [.command])
        ) {
            Self.searchDictionaryApp(for: word)
        }
    }

    private static func copyToPasteboard(_ definition: ThunderstormDefinition) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(definition.plainText, forType: .string)
        ThunderstormWindowController.shared.close()
        ThunderstormStatus.success(String(localized: "Definition copied"))
    }

    private static func searchDictionaryApp(for word: String) {
        ThunderstormWindowController.shared.dismissForExternalAction {
            ThunderstormDictionaryLookup.openInDictionary(word)
        }
    }

    override func makeBody() -> AnyView {
        AnyView(ThunderstormDictionaryView(screen: self))
    }
}

private struct ThunderstormDictionaryView: View {
    @ObservedObject var screen: ThunderstormDictionaryScreen

    private typealias Style = ThunderstormStyle

    var body: some View {
        if screen.word.isEmpty, screen.isLookingUp {
            // The first word is on its way: not the prompt to type one.
            ThunderstormDictionaryWaitingView()
        } else if screen.word.isEmpty {
            ThunderstormEmptyResults(
                text: String(localized: "Type a word to look it up."),
                symbolName: "character.book.closed"
            )
            .padding(.bottom, Style.Metric.footerHeight)
        } else if let definition = screen.definition {
            entry(definition)
        } else {
            ThunderstormEmptyResults(
                text: String(localized: "No definition for “\(screen.word)”. ⌘↵ searches the Dictionary app."),
                symbolName: "character.book.closed"
            )
            .padding(.bottom, Style.Metric.footerHeight)
        }
    }

    private func entry(_ definition: ThunderstormDefinition) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Style.Gap.relaxed) {
                    VStack(alignment: .leading, spacing: Style.Gap.hair) {
                        Text(verbatim: definition.headword)
                            .font(.system(size: Style.scaled(24), weight: .semibold))
                            .foregroundStyle(Style.Ink.primary)
                        if let pronunciation = definition.pronunciation {
                            Text(verbatim: pronunciation)
                                .font(Style.Fonts.listTitle)
                                .foregroundStyle(Style.Ink.secondary)
                        }
                    }
                    .padding(.bottom, Style.Gap.tight)

                    ForEach(definition.blocks) { block in
                        ThunderstormDefinitionBlockView(block: block, isFocused: block.id == screen.focusedBlock)
                            .id(block.id)
                    }

                    Text(verbatim: String(localized: "From the first of your dictionaries that has the word. ⌘↵ opens every dictionary in the Dictionary app."))
                        .font(Style.Fonts.listAccessory)
                        .foregroundStyle(Style.Ink.tertiary)
                        .padding(.top, Style.Gap.standard)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Style.Gap.wide)
                .padding(.top, Style.Gap.standard)
                .padding(.bottom, Style.Metric.footerHeight + Style.Gap.standard)
            }
            .scrollIndicators(.hidden)
            .onChange(of: screen.focusedBlock) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }
}

/// While the first word is looked up: blank for a moment, so a quick lookup
/// never flashes a spinner, then the launcher's spinner. The first lookup
/// after launch loads the dictionaries and can take a while.
private struct ThunderstormDictionaryWaitingView: View {
    @State private var showsSpinner = false

    var body: some View {
        ZStack {
            if showsSpinner {
                ThunderstormEmptyResults(text: "", isSearching: true)
                    .padding(.bottom, ThunderstormStyle.Metric.footerHeight)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            withAnimation(DroppyAnimation.hoverQuick) { showsSpinner = true }
        }
    }
}

private struct ThunderstormDefinitionBlockView: View {
    let block: ThunderstormDefinition.Block
    let isFocused: Bool

    private typealias Style = ThunderstormStyle

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Style.Gap.standard)
            .padding(.vertical, Style.Gap.snug)
            .background(
                RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                    .fill(isFocused ? Style.Ink.selectedRow : Color.clear)
            )
            .padding(.horizontal, -Style.Gap.standard)
    }

    @ViewBuilder
    private var content: some View {
        switch block.kind {
        case .sense:
            HStack(alignment: .firstTextBaseline, spacing: Style.Gap.standard) {
                Text(verbatim: block.label ?? "")
                    .font(.system(size: Style.scaled(13), weight: .semibold))
                    .foregroundStyle(Style.Ink.secondary)
                    .frame(minWidth: Style.scaled(14), alignment: .trailing)
                Text(verbatim: block.text)
                    .font(Style.Fonts.listTitle)
                    .foregroundStyle(Style.Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .section:
            VStack(alignment: .leading, spacing: Style.Gap.tight) {
                Text(verbatim: block.label ?? "")
                    .font(Style.Fonts.sectionTitle)
                    .foregroundStyle(Style.Ink.tertiary)
                if !block.text.isEmpty {
                    Text(verbatim: block.text)
                        .font(Style.Fonts.listTitle)
                        .foregroundStyle(Style.Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .text:
            Text(verbatim: block.text)
                .font(Style.Fonts.listTitle)
                .foregroundStyle(Style.Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
