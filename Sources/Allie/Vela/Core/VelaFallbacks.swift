import DroppyKit
//
//  ThunderstormFallbacks.swift
//  Droppy
//
//  Fallbacks: what the launcher offers to do with the typed text itself,
//  at the end of every search. "Use “text” with Google", with DuckDuckGo,
//  with any quicklink that takes an argument, and with whatever other
//  features add (file search, the shell, AI). Settings, Thunderstorm,
//  Fallbacks and web lists every fallback whose feature is on, with a
//  switch and an order each, and the one picked most for similar searches
//  moves up on its own, learned on this Mac only.
//
//  The web rows' Return lives here too: the Open in Browser row an address
//  earns, which opens and teaches nothing, and the choice between
//  previewing a web search in the panel and opening it in the browser, with
//  ⌘Return doing the other.
//
//  A feature adds its fallback once, from `ThunderstormBootstrap.run()`:
//
//      ThunderstormFallbacks.register(ThunderstormFallback(
//          id: "files.search",
//          name: { String(localized: "Search files") },
//          symbolName: { "doc.text.magnifyingglass" },
//          order: 20,
//          isAvailable: { ThunderstormSearchSources.shared.isEnabled(.files) },
//          run: { text in
//              ThunderstormWindowController.shared.push(SomeScreen(query: text))
//          }
//      ))
//
//  `run` is called with the launcher still open. A fallback that acts on
//  another app closes it first
//  (`ThunderstormWindowController.shared.dismissForExternalAction`); one
//  that stays in the launcher pushes its screen.
//

import AppKit
import Combine
import Foundation

// MARK: - A fallback

/// Keeps a fallback's switch outside the Fallbacks page's own store: a
/// quicklink keeps it on itself ("Offer as a fallback search"), so the two
/// places it can be set never disagree.
struct ThunderstormFallbackSwitch {
    let get: @MainActor () -> Bool
    let set: @MainActor (Bool) -> Void
}

/// One thing the launcher can do with whatever was typed.
struct ThunderstormFallback: Identifiable {
    /// Stable across launches and renames: the switch, the order and what
    /// the launcher learned hang off it. Never contains "|".
    let id: String
    /// The end of "Use “text” with …", and the row on the Fallbacks page.
    let name: @MainActor () -> String
    let symbolName: @MainActor () -> String
    /// Where it sits until the user reorders, smaller first. Google is 0,
    /// DuckDuckGo 10, quicklinks 100 and up.
    let order: Int
    /// On for a Mac whose user never touched its switch.
    let isOnByDefault: Bool
    /// False while the feature behind it is off: it is then neither offered
    /// nor listed on the Fallbacks page.
    let isAvailable: @MainActor () -> Bool
    /// The Fallbacks page's info tip for its row, if it has one.
    let detail: (@MainActor () -> String?)?
    /// A web search's address for the text. With one, the row is a web row:
    /// → previews it, and Return follows the web row setting.
    let webURL: (@MainActor (String) -> URL?)?
    /// Where its switch lives when not on the Fallbacks page.
    let storedSwitch: ThunderstormFallbackSwitch?
    /// Runs it with the typed text, the launcher still open.
    let run: @MainActor @Sendable (String) -> Void

    init(
        id: String,
        name: @escaping @MainActor () -> String,
        symbolName: @escaping @MainActor () -> String,
        order: Int,
        isOnByDefault: Bool = false,
        isAvailable: @escaping @MainActor () -> Bool = { true },
        detail: (@MainActor () -> String?)? = nil,
        webURL: (@MainActor (String) -> URL?)? = nil,
        storedSwitch: ThunderstormFallbackSwitch? = nil,
        run: @escaping @MainActor @Sendable (String) -> Void
    ) {
        self.id = id
        self.name = name
        self.symbolName = symbolName
        self.order = order
        self.isOnByDefault = isOnByDefault
        self.isAvailable = isAvailable
        self.detail = detail
        self.webURL = webURL
        self.storedSwitch = storedSwitch
        self.run = run
    }
}

// MARK: - The registry

@MainActor
enum ThunderstormFallbacks {
    /// Every fallback row's command id starts with this, then the
    /// fallback's id, "|" and the typed text, percent-encoded.
    static let commandPrefix = "fallback:"

    private static var fixed: [ThunderstormFallback] = []
    private static var sources: [(id: String, make: @MainActor () -> [ThunderstormFallback])] = []

    /// Adds one fallback. Registering the same id again replaces it.
    static func register(_ fallback: ThunderstormFallback) {
        fixed.removeAll { $0.id == fallback.id }
        fixed.append(fallback)
    }

    /// Adds fallbacks that come and go (one per quicklink), asked for
    /// whenever the list is needed. Registering the same id again replaces
    /// the source.
    static func registerSource(id: String, _ make: @escaping @MainActor () -> [ThunderstormFallback]) {
        sources.removeAll { $0.id == id }
        sources.append((id: id, make: make))
    }

    /// Every fallback, in the user's order, whether its feature is on or not.
    static var all: [ThunderstormFallback] {
        // Settings can ask before the launcher ever opened.
        ThunderstormBootstrap.run()
        return ThunderstormFallbackSettings.shared.sorted(fixed + sources.flatMap { $0.make() })
    }

    /// The ones the Fallbacks page lists: those whose feature is on.
    static var listed: [ThunderstormFallback] {
        all.filter { $0.isAvailable() }
    }

    static func fallback(withID id: String) -> ThunderstormFallback? {
        if let fallback = fixed.first(where: { $0.id == id }) { return fallback }
        for source in sources {
            if let fallback = source.make().first(where: { $0.id == id }) { return fallback }
        }
        return nil
    }

    // MARK: Built-ins

    /// Google, DuckDuckGo and the quicklinks that take an argument, plus the
    /// ⌘K actions of web rows. From `ThunderstormBootstrap.run()`.
    static func registerBuiltIns() {
        register(ThunderstormFallback(
            id: "web.google",
            name: { "Google" },
            symbolName: { "globe" },
            order: 0,
            // The row Thunderstorm always ended a search with, so on.
            isOnByDefault: true,
            isAvailable: { ThunderstormSearchSources.shared.isEnabled(.web) },
            webURL: { ThunderstormWebIntentEngine.googleSearchURL(for: $0) },
            run: { text in
                guard let url = ThunderstormWebIntentEngine.googleSearchURL(for: text) else { return }
                ThunderstormFallbacks.openInBrowser(url)
            }
        ))

        register(ThunderstormFallback(
            id: "web.duckduckgo",
            name: { "DuckDuckGo" },
            symbolName: { "binoculars" },
            order: 10,
            isAvailable: { ThunderstormSearchSources.shared.isEnabled(.web) },
            webURL: { ThunderstormWebIntentEngine.duckDuckGoSearchURL(for: $0) },
            run: { text in
                guard let url = ThunderstormWebIntentEngine.duckDuckGoSearchURL(for: text) else { return }
                ThunderstormFallbacks.openInBrowser(url)
            }
        ))

        registerSource(id: "quicklinks") { ThunderstormFallbacks.quicklinkFallbacks() }

        ThunderstormRowActions.register(id: "fallbacksAndWeb.webRow", placement: .primary) { result, model in
            ThunderstormFallbacks.webRowActions(for: result, model: model)
        }
        ThunderstormRowActions.register(id: "fallbacksAndWeb.settings", placement: .entry) { result, _ in
            ThunderstormFallbacks.settingsActions(for: result)
        }
    }

    /// One fallback per quicklink that takes an argument, read through the
    /// quicklinks' own store and the argument bar's requests, never their
    /// file. Its switch is the quicklink's own "fallback" flag.
    private static func quicklinkFallbacks() -> [ThunderstormFallback] {
        var fallbacks: [ThunderstormFallback] = []
        for (index, quicklink) in ThunderstormQuicklinkStore.shared.quicklinks.enumerated() {
            let quicklinkID = quicklink.id
            let commandID = "quicklink:\(quicklinkID.uuidString)"
            guard ThunderstormArguments.request(forCommandID: commandID) != nil else { continue }
            fallbacks.append(ThunderstormFallback(
                id: "quicklink.\(quicklinkID.uuidString)",
                name: {
                    guard let current = ThunderstormFallbacks.quicklink(quicklinkID) else { return "" }
                    return current.name.isEmpty ? current.link : current.name
                },
                symbolName: {
                    ThunderstormArguments.request(forCommandID: commandID)?.symbolName ?? "magnifyingglass.circle"
                },
                order: 100 + index,
                isAvailable: { ThunderstormSearchSources.shared.isEnabled(.library) },
                detail: { ThunderstormFallbacks.quicklink(quicklinkID)?.link },
                storedSwitch: ThunderstormFallbackSwitch(
                    get: { ThunderstormFallbacks.quicklink(quicklinkID)?.isFallback ?? false },
                    set: { isOn in
                        guard var current = ThunderstormFallbacks.quicklink(quicklinkID),
                              current.isFallback != isOn else { return }
                        current.isFallback = isOn
                        ThunderstormQuicklinkStore.shared.save(current)
                    }
                ),
                run: { text in
                    ThunderstormFallbacks.runArgumentRequest(commandID: commandID, text: text)
                }
            ))
        }
        return fallbacks
    }

    private static func quicklink(_ id: UUID) -> ThunderstormQuicklink? {
        ThunderstormQuicklinkStore.shared.quicklinks.first { $0.id == id }
    }

    /// A library command that takes values, run with the typed text: the
    /// text fills its first text field and every other field keeps its
    /// default. One that needs more than that asks in the argument bar,
    /// with the text already in its first field.
    static func runArgumentRequest(commandID: String, text: String) {
        guard let request = ThunderstormArguments.request(forCommandID: commandID) else { return }
        let firstTextIndex = request.arguments.firstIndex { argument in
            if case .text = argument.kind { return true }
            return false
        }
        let needsMore = request.arguments.enumerated().contains { index, argument in
            index != firstTextIndex && argument.isRequired && (argument.defaultValue ?? "").isEmpty
        }
        guard let firstTextIndex, !needsMore else {
            ThunderstormWindowController.shared.presentArguments(request, prefill: text, standalone: false)
            return
        }

        var ordered: [String] = []
        var byID: [String: String] = [:]
        for (index, argument) in request.arguments.enumerated() {
            let value = index == firstTextIndex ? text : (argument.defaultValue ?? "")
            ordered.append(value)
            byID[argument.id] = value
        }
        let values = ThunderstormArgumentValues(ordered: ordered, byID: byID)
        let perform = request.perform
        switch request.completion {
        case .closesPanel:
            ThunderstormWindowController.shared.dismissForExternalAction { perform(values) }
        case .keepsPanelOpen:
            perform(values)
        }
    }

    // MARK: Rows

    /// The fallback rows for `text`: switched on, their feature on, in the
    /// user's order with the one picked most for similar searches first.
    static func rows(for text: String) -> [ThunderstormSearchResult] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let settings = ThunderstormFallbackSettings.shared
        let offered = all.filter { settings.isOn($0) && $0.isAvailable() }
        guard !offered.isEmpty else { return [] }
        return learnedOrder(offered, for: trimmed).map { row(for: $0, text: trimmed) }
    }

    /// `results` with the fallback rows for `query` at the end, which is
    /// where they always are. The low "Search Google for …" row the web
    /// engine ends a search with gives way to the Google fallback, a
    /// quicklink's own fallback row to its fallback, and a fallback whose
    /// page another row already opens is left out. Forty rows at most, as
    /// ever, the fallbacks always among them.
    static func appending(to results: [ThunderstormSearchResult], query: String) -> [ThunderstormSearchResult] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return results }

        var primary = results
        if let trailingID = ThunderstormWebIntentEngine.shared.genericTrailingSearchRowID(for: text) {
            primary.removeAll { $0.id == trailingID }
        }
        // The quicklink list's own fallback rows ("quicklink:<id>|<text>"
        // with the whole text as the argument): the fallback rows below
        // take their place.
        let encodedText = encoded(text)
        primary.removeAll { row in
            guard let commandID = row.commandID,
                  commandID.hasPrefix("quicklink:"),
                  commandID.hasSuffix("|" + encodedText) else { return false }
            let quicklinkPart = commandID.dropFirst("quicklink:".count).dropLast(encodedText.count + 1)
            return !quicklinkPart.contains("|")
        }

        let existingIDs = Set(primary.map(\.id))
        let existingURLs = Set(primary.compactMap { $0.url?.absoluteString })
        let fallbackRows = rows(for: text).filter { row in
            guard !existingIDs.contains(row.id) else { return false }
            guard let url = row.url else { return true }
            return !existingURLs.contains(url.absoluteString)
        }
        guard !fallbackRows.isEmpty else { return primary }
        return Array(primary.prefix(max(0, 40 - fallbackRows.count))) + fallbackRows
    }

    static func row(for fallback: ThunderstormFallback, text: String) -> ThunderstormSearchResult {
        let name = fallback.name()
        let title = String(
            localized: "Use “\(text)” with \(name)",
            comment: "Thunderstorm fallback row at the end of a search. The first placeholder is what the user typed, the second the fallback's name (Google, a quicklink, File search)."
        )
        let rowCommandID = Self.commandID(for: fallback.id, text: text)
        if let url = fallback.webURL?(text) {
            return ThunderstormSearchResult(
                kind: .web,
                title: title,
                subtitle: "",
                detail: url.absoluteString,
                url: url,
                commandID: rowCommandID,
                score: 0,
                isRunning: false,
                symbolName: fallback.symbolName()
            )
        }
        return ThunderstormSearchResult(
            kind: .command,
            title: title,
            subtitle: "",
            detail: "",
            commandID: rowCommandID,
            score: 0,
            isRunning: false,
            symbolName: fallback.symbolName()
        )
    }

    static func commandID(for fallbackID: String, text: String) -> String {
        commandPrefix + fallbackID + "|" + encoded(text)
    }

    /// The fallback and the text a fallback row stands for.
    static func invocation(of result: ThunderstormSearchResult) -> (fallbackID: String, text: String)? {
        guard let commandID = result.commandID, commandID.hasPrefix(commandPrefix) else { return nil }
        let payload = commandID.dropFirst(commandPrefix.count)
        guard let bar = payload.firstIndex(of: "|") else { return nil }
        let encodedText = String(payload[payload.index(after: bar)...])
        return (String(payload[..<bar]), encodedText.removingPercentEncoding ?? encodedText)
    }

    private static func encoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? text
    }

    private static func learnedOrder(_ fallbacks: [ThunderstormFallback], for text: String) -> [ThunderstormFallback] {
        guard fallbacks.count > 1, ThunderstormFallbackSettings.shared.learnsFromPicks else { return fallbacks }
        let scores = ThunderstormFallbackLearning.shared.scores(for: text)
        guard !scores.isEmpty else { return fallbacks }
        func learned(_ fallback: ThunderstormFallback) -> Double {
            let score = scores[fallback.id] ?? 0
            return score >= ThunderstormFallbackLearning.threshold ? score : 0
        }
        return fallbacks.enumerated().sorted { lhs, rhs in
            let left = learned(lhs.element)
            let right = learned(rhs.element)
            if left != right { return left > right }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    // MARK: Opening

    /// Return, a click or ⌘1 to ⌘0 on a row, ahead of the launcher's own
    /// handling (`ThunderstormSearchModel.open(result:teachesRanking:)`).
    /// True when the row was handled here:
    /// - a fallback row runs its fallback, and the pick is learned;
    /// - the Open in Browser row opens the browser and teaches nothing;
    /// - a web row opens the browser while Return is set to.
    /// Every other row, and a web row that previews, is the launcher's.
    static func open(
        _ result: ThunderstormSearchResult,
        in model: ThunderstormSearchModel,
        teachesRanking: Bool
    ) -> Bool {
        if let picked = Self.invocation(of: result) {
            if teachesRanking {
                learnPick(picked.fallbackID, for: picked.text)
            }
            if result.kind == .web, let url = result.url {
                switch ThunderstormWebSettings.returnAction {
                case .previewInPanel: model.previewWebResult(result)
                case .openInBrowser: openInBrowser(url)
                }
            } else {
                Self.fallback(withID: picked.fallbackID)?.run(picked.text)
            }
            return true
        }

        guard result.kind == .web, let url = result.url else { return false }
        if ThunderstormWebIntentEngine.isOpenInBrowserRow(result) {
            openInBrowser(url)
            return true
        }
        guard ThunderstormWebSettings.returnAction == .openInBrowser else { return false }
        if teachesRanking {
            teach(result, model: model)
        }
        openInBrowser(url)
        return true
    }

    /// Opens `url` in the default browser once the launcher is out of the way.
    static func openInBrowser(_ url: URL) {
        ThunderstormWindowController.shared.dismissForExternalAction {
            DroppyWebLink.open(url)
        }
    }

    private static func learnPick(_ fallbackID: String, for text: String) {
        guard ThunderstormFallbackSettings.shared.learnsFromPicks else { return }
        ThunderstormFallbackLearning.shared.recordPick(fallbackID, for: text)
    }

    /// What the launcher learns from any pick (`ThunderstormUsageStore`).
    private static func teach(_ result: ThunderstormSearchResult, model: ThunderstormSearchModel) {
        let query = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
        ThunderstormUsageStore.shared.recordSelection(for: result.id, query: query.isEmpty ? nil : query)
    }

    // MARK: ⌘K

    /// A web row's other way to open (⌘Return), and its link to copy.
    private static func webRowActions(
        for result: ThunderstormSearchResult,
        model: ThunderstormSearchModel
    ) -> [ThunderstormMenuItem] {
        guard result.kind == .web, let url = result.url else { return [] }
        let otherWay = ThunderstormKeyChord(.returnKey, [.command])
        let returnOpensBrowser = ThunderstormWebIntentEngine.isOpenInBrowserRow(result)
            || ThunderstormWebSettings.returnAction == .openInBrowser
        var items: [ThunderstormMenuItem] = []
        if returnOpensBrowser {
            items.append(ThunderstormMenuItem(
                id: "web.preview",
                title: String(localized: "Preview in Panel"),
                symbolName: "text.magnifyingglass",
                chord: otherWay
            ) { [weak model] in
                guard let model else { return }
                // After the menu's own update.
                Task { @MainActor in model.previewWebResult(result) }
            })
        } else {
            items.append(ThunderstormMenuItem(
                id: "web.openInBrowser",
                title: String(localized: "Open in Browser"),
                symbolName: ThunderstormWebIntentEngine.openInBrowserSymbol,
                chord: otherWay
            ) { [weak model] in
                guard let model else { return }
                // A pick like Return: the fallback learns it, a search
                // teaches the ranking.
                if let picked = ThunderstormFallbacks.invocation(of: result) {
                    ThunderstormFallbacks.learnPick(picked.fallbackID, for: picked.text)
                } else {
                    ThunderstormFallbacks.teach(result, model: model)
                }
                ThunderstormFallbacks.openInBrowser(url)
            })
        }
        items.append(ThunderstormMenuItem(
            id: "web.copyLink",
            title: String(localized: "Copy Link"),
            symbolName: "link",
            chord: ThunderstormKeyChord("c", [.command, .option])
        ) {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(url.absoluteString, forType: .string)
            HapticFeedback.copy()
        })
        return items
    }

    /// A fallback row's way to its settings: the Fallbacks and web page.
    private static func settingsActions(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        guard invocation(of: result) != nil else { return [] }
        return [ThunderstormMenuItem(
            id: "fallbacks.settings",
            title: String(localized: "Fallback Settings…"),
            symbolName: "slider.horizontal.3",
            startsSection: true
        ) {
            ThunderstormWindowController.shared.close()
            AppDelegate.openVelaSettingsPage(pageID: ThunderstormSettingsPages.fallbacks, title: "Fallbacks and web")
        }]
    }
}

// MARK: - Web rows in the panel

extension ThunderstormSearchModel {
    /// → on a web row, and Return while web rows preview: the answer card
    /// for a search, or the site's summary for an address, in the panel.
    /// A look is not a pick, so it teaches nothing.
    func previewWebResult(_ result: ThunderstormSearchResult) {
        guard let url = result.url else { return }
        presentWebResult(
            ThunderstormWebPresentation(
                id: result.id,
                initialURL: url,
                initialTitle: result.title,
                query: ThunderstormWebIntentEngine.shared.googleSearchQuery(for: result)
            )
        )
    }
}

// MARK: - Switches and order

/// The Fallbacks page's switches and order, and whether picks are learned.
@MainActor
final class ThunderstormFallbackSettings: ObservableObject {
    static let shared = ThunderstormFallbackSettings()

    private enum Key {
        static let order = "thunderstormFallbackOrder"
        static let switches = "thunderstormFallbackSwitches"
        static let learns = "thunderstormFallbackLearnsFromPicks"
    }

    /// Fallback ids in the order the user arranged them. Ids not here
    /// follow, by their own `order`.
    @Published private(set) var order: [String]
    @Published private(set) var switches: [String: Bool]
    /// The fallback picked most for similar searches moves up. On unless
    /// turned off.
    @Published var learnsFromPicks: Bool {
        didSet { UserDefaults.standard.set(learnsFromPicks, forKey: Key.learns) }
    }

    private init() {
        let defaults = UserDefaults.standard
        order = defaults.stringArray(forKey: Key.order) ?? []
        switches = (defaults.dictionary(forKey: Key.switches) as? [String: Bool]) ?? [:]
        learnsFromPicks = defaults.object(forKey: Key.learns) as? Bool ?? true
    }

    func isOn(_ fallback: ThunderstormFallback) -> Bool {
        if let stored = fallback.storedSwitch { return stored.get() }
        return switches[fallback.id] ?? fallback.isOnByDefault
    }

    func setOn(_ isOn: Bool, for fallback: ThunderstormFallback) {
        if let stored = fallback.storedSwitch {
            stored.set(isOn)
            objectWillChange.send()
            return
        }
        switches[fallback.id] = isOn
        UserDefaults.standard.set(switches, forKey: Key.switches)
    }

    /// `fallbacks` in the user's order: what he arranged first, then the
    /// rest by their own order.
    func sorted(_ fallbacks: [ThunderstormFallback]) -> [ThunderstormFallback] {
        let position = Dictionary(
            order.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        return fallbacks.sorted { lhs, rhs in
            let left = position[lhs.id] ?? Int.max
            let right = position[rhs.id] ?? Int.max
            if left != right { return left < right }
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.id < rhs.id
        }
    }

    /// Adopts the stored order and switches again, after a backup import
    /// wrote them (`ThunderstormLibraryBackup`).
    func reloadFromDefaults() {
        let defaults = UserDefaults.standard
        order = defaults.stringArray(forKey: Key.order) ?? []
        switches = (defaults.dictionary(forKey: Key.switches) as? [String: Bool]) ?? [:]
    }

    /// Moves `id` one place up (-1) or down (+1) among `listed`, the order
    /// the page shows. Fallbacks not listed right now (their feature is
    /// off) keep their place for when they come back.
    func move(_ id: String, by delta: Int, among listed: [String]) {
        var ids = listed
        guard let index = ids.firstIndex(of: id) else { return }
        let target = index + delta
        guard ids.indices.contains(target) else { return }
        ids.swapAt(index, target)
        let listedSet = Set(ids)
        order = ids + order.filter { !listedSet.contains($0) }
        UserDefaults.standard.set(order, forKey: Key.order)
    }
}

// MARK: - Learning

/// Which fallback the user picks for which kind of search, kept on this Mac
/// in the app's defaults and never sent anywhere. Two searches are alike
/// when they start with the same word ("git status", "git log") or have the
/// same shape (a path, a question, a shell line, a sum, one word, a few
/// words, a sentence).
@MainActor
final class ThunderstormFallbackLearning: ObservableObject {
    static let shared = ThunderstormFallbackLearning()

    private struct Record: Codable {
        var picks: [String: Int]
        var lastUsed: Date
    }

    private static let key = "thunderstormFallbackPicks"
    /// Kinds of search remembered at most; the longest unused go first.
    private static let capacity = 200
    /// What moves a fallback up: two picks after the same first word, or
    /// two for the same shape of search.
    static let threshold: Double = 2

    @Published private(set) var isEmpty: Bool
    private var records: [String: Record]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([String: Record].self, from: data) {
            records = decoded
        } else {
            records = [:]
        }
        isEmpty = records.isEmpty
    }

    func recordPick(_ fallbackID: String, for text: String) {
        let now = Date()
        for (signature, _) in Self.signatures(of: text) {
            var record = records[signature] ?? Record(picks: [:], lastUsed: now)
            record.picks[fallbackID, default: 0] += 1
            record.lastUsed = now
            records[signature] = record
        }
        if records.count > Self.capacity {
            let stale = records
                .sorted { $0.value.lastUsed < $1.value.lastUsed }
                .prefix(records.count - Self.capacity)
                .map(\.key)
            for key in stale { records.removeValue(forKey: key) }
        }
        persist()
    }

    /// How strongly each fallback was picked for searches like `text`.
    func scores(for text: String) -> [String: Double] {
        guard !records.isEmpty else { return [:] }
        var scores: [String: Double] = [:]
        for (signature, weight) in Self.signatures(of: text) {
            guard let record = records[signature] else { continue }
            for (fallbackID, count) in record.picks {
                scores[fallbackID, default: 0] += Double(count) * weight
            }
        }
        return scores
    }

    func reset() {
        records = [:]
        persist()
    }

    /// The picks as stored, for a backup (`ThunderstormLibraryBackup`).
    func backupData() -> Data? {
        records.isEmpty ? nil : try? JSONEncoder().encode(records)
    }

    /// A backup's picks in place of these: learned ranking is replaced on
    /// import, never merged. Nil or unreadable data clears them.
    func replace(withBackupData data: Data?) {
        if let data, let decoded = try? JSONDecoder().decode([String: Record].self, from: data) {
            records = decoded
        } else {
            records = [:]
        }
        persist()
    }

    private func persist() {
        isEmpty = records.isEmpty
        guard !records.isEmpty else {
            UserDefaults.standard.removeObject(forKey: Self.key)
            return
        }
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /// The kinds of search `text` belongs to, each with its weight: its
    /// first word counts double, its shape once.
    static func signatures(of text: String) -> [(String, Double)] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var signatures: [(String, Double)] = []
        let folded = ThunderstormStringUtilities.normalized(trimmed).lowercased()
        if let first = folded.split(whereSeparator: { $0.isWhitespace }).first {
            signatures.append(("word:" + String(first.prefix(32)), 2))
        }
        signatures.append(("shape:" + shape(of: trimmed), 1))
        return signatures
    }

    static func shape(of text: String) -> String {
        if text.hasPrefix("/") || text.hasPrefix("~") || text.hasPrefix("./") { return "path" }
        if text.hasSuffix("?") { return "question" }
        if text.contains(" -") || text.contains("|") || text.contains("&&") || text.contains(">") || text.hasPrefix("$") {
            return "shell"
        }
        if text.allSatisfy({ $0.isNumber || $0.isWhitespace || "+-*/×÷^%.,()=".contains($0) }) {
            return "number"
        }
        switch text.split(whereSeparator: { $0.isWhitespace }).count {
        case ...1: return "word"
        case 2...3: return "phrase"
        default: return "sentence"
        }
    }
}
