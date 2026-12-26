import DroppyKit
//
//  ThunderstormQuicklinks.swift
//  Droppy
//
//  Quicklinks: a named link, opened from Thunderstorm. A link is a web
//  address, a file or folder, an app's own link (`obsidian://…`) or a host
//  and port (`localhost:3000`), and may carry placeholders
//  (`ThunderstormPlaceholders`): "wiki thunderstorm" opens a Wikipedia
//  search for thunderstorm, and a quicklink with several named arguments
//  asks for each in the argument bar. A quicklink can open with a chosen
//  app, wear its site's icon or a symbol, be pinned to the top of the list,
//  and stand in as a fallback for any query the launcher has no good answer
//  to.
//

import AppKit
import Combine
import Foundation

struct ThunderstormQuicklink: Codable, Identifiable, Hashable {
    /// What `{selection}` becomes when nothing is selected.
    enum SelectionFallback: String, Codable, CaseIterable, Sendable {
        /// Ask for it in the argument bar.
        case ask
        /// Take the copied text instead.
        case clipboard
    }

    var id = UUID()
    var name: String
    /// A URL, a path (`~/Downloads`), an app link or `host:port`, with
    /// placeholders.
    var link: String
    /// A short word that finds it and takes the argument after it ("wiki").
    var keyword: String = ""
    /// The SF Symbol chosen for its row; nil shows the site's, the file's
    /// or the app's own icon.
    var symbolName: String?
    /// The app the link opens in, by bundle identifier; nil leaves it to
    /// the Mac's default for that kind of link.
    var preferredAppBundleID: String?
    /// Whether it takes part in search, as a fallback and on its hotkey.
    /// An inactive quicklink stays in the library, untouched.
    var isActive: Bool = true
    /// Offered as "<name>: <query>" when nothing else matches well.
    var isFallback: Bool = false
    /// Pinned to the top of the quicklinks list, in the order pinned.
    var pinnedAt: Date?
    /// When it was made; nil for one made before this was kept.
    var created: Date?
    var selectionFallback: SelectionFallback = .ask

    init(
        id: UUID = UUID(),
        name: String,
        link: String,
        keyword: String = "",
        symbolName: String? = nil,
        preferredAppBundleID: String? = nil,
        isActive: Bool = true,
        isFallback: Bool = false,
        pinnedAt: Date? = nil,
        created: Date? = Date(),
        selectionFallback: SelectionFallback = .ask
    ) {
        self.id = id
        self.name = name
        self.link = link
        self.keyword = keyword
        self.symbolName = symbolName
        self.preferredAppBundleID = preferredAppBundleID
        self.isActive = isActive
        self.isFallback = isFallback
        self.pinnedAt = pinnedAt
        self.created = created
        self.selectionFallback = selectionFallback
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, link, keyword, symbolName, preferredAppBundleID, isActive, isFallback, pinnedAt, created, selectionFallback
    }

    /// The names earlier builds wrote three of the fields under, in a
    /// library or a backup. Read when the current name is absent, never
    /// written.
    private enum EarlierCodingKeys: String, CodingKey {
        case symbol = "iconSymbol"
        case app = "openWithBundleID"
        case active = "isEnabled"
    }

    /// Every field but the name and link is optional in the file, so a
    /// library or a backup written before a field existed still reads, and
    /// so does one that still carries a field under its earlier name.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let earlier = try decoder.container(keyedBy: EarlierCodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        link = try container.decodeIfPresent(String.self, forKey: .link) ?? ""
        keyword = try container.decodeIfPresent(String.self, forKey: .keyword) ?? ""
        symbolName = try container.decodeIfPresent(String.self, forKey: .symbolName)
            ?? earlier.decodeIfPresent(String.self, forKey: .symbol)
        preferredAppBundleID = try container.decodeIfPresent(String.self, forKey: .preferredAppBundleID)
            ?? earlier.decodeIfPresent(String.self, forKey: .app)
        isActive = try container.decodeIfPresent(Bool.self, forKey: .isActive)
            ?? earlier.decodeIfPresent(Bool.self, forKey: .active)
            ?? true
        isFallback = try container.decodeIfPresent(Bool.self, forKey: .isFallback) ?? false
        pinnedAt = try? container.decodeIfPresent(Date.self, forKey: .pinnedAt)
        created = try? container.decodeIfPresent(Date.self, forKey: .created)
        selectionFallback = (try? container.decodeIfPresent(SelectionFallback.self, forKey: .selectionFallback)) ?? .ask
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(link, forKey: .link)
        try container.encode(keyword, forKey: .keyword)
        try container.encodeIfPresent(symbolName, forKey: .symbolName)
        try container.encodeIfPresent(preferredAppBundleID, forKey: .preferredAppBundleID)
        try container.encode(isActive, forKey: .isActive)
        try container.encode(isFallback, forKey: .isFallback)
        try container.encodeIfPresent(pinnedAt, forKey: .pinnedAt)
        try container.encodeIfPresent(created, forKey: .created)
        try container.encode(selectionFallback, forKey: .selectionFallback)
    }

    /// Whether the link asks for anything in the argument bar (its own
    /// placeholders; a nested snippet's are counted where the store is at
    /// hand, `ThunderstormQuicklinkOpener.arguments(for:)`).
    var takesArgument: Bool { ThunderstormPlaceholders.takesArguments(link) }

    var isPinned: Bool { pinnedAt != nil }

    /// The id its command, hotkey, alias and favourite are kept under.
    var commandID: String { ThunderstormQuicklinkStore.commandID(for: id) }
}

@MainActor
final class ThunderstormQuicklinkStore: ObservableObject {
    static let shared = ThunderstormQuicklinkStore()

    @Published private(set) var quicklinks: [ThunderstormQuicklink]
    private let file = ThunderstormJSONFile<[ThunderstormQuicklink]>(name: "quicklinks.json")
    /// New quicklinks nothing has been typed into yet: kept for their page,
    /// never written to the library until they hold a name or a link.
    private var unsavedBlankIDs: Set<UUID> = []

    private init() {
        quicklinks = file.load() ?? []
    }

    nonisolated static func commandID(for id: UUID) -> String {
        "quicklink:" + id.uuidString
    }

    /// The quicklink behind a command id, its argument part ignored.
    func quicklink(forCommandID commandID: String) -> ThunderstormQuicklink? {
        let base = ThunderstormEntryID.baseCommandID(commandID)
        guard base.hasPrefix("quicklink:"), let id = UUID(uuidString: String(base.dropFirst("quicklink:".count))) else {
            return nil
        }
        return quicklink(id: id)
    }

    func quicklink(id: UUID) -> ThunderstormQuicklink? {
        quicklinks.first { $0.id == id }
    }

    /// Pinned first, in the order they were pinned, then by name.
    var sorted: [ThunderstormQuicklink] {
        quicklinks.sorted(by: Self.listOrder)
    }

    nonisolated static func listOrder(_ lhs: ThunderstormQuicklink, _ rhs: ThunderstormQuicklink) -> Bool {
        switch (lhs.pinnedAt, rhs.pinnedAt) {
        case let (left?, right?): return left < right
        case (.some, nil): return true
        case (nil, .some): return false
        case (nil, nil): return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func isBlank(_ quicklink: ThunderstormQuicklink) -> Bool {
        quicklink.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && quicklink.link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func save(_ quicklink: ThunderstormQuicklink) {
        let isNew: Bool
        if let index = quicklinks.firstIndex(where: { $0.id == quicklink.id }) {
            quicklinks[index] = quicklink
            isNew = false
        } else {
            quicklinks.append(quicklink)
            isNew = true
        }
        // A new quicklink with nothing in it yet (Add quicklink…) is kept for
        // its page only, until it holds something.
        if Self.isBlank(quicklink), isNew || unsavedBlankIDs.contains(quicklink.id) {
            unsavedBlankIDs.insert(quicklink.id)
            return
        }
        unsavedBlankIDs.remove(quicklink.id)
        persist()
    }

    /// Adds every one of `incoming` at once: one library write and one
    /// change announced, however many there are. A backup uses it; one save
    /// each rewrote the whole library file per quicklink.
    func insert(_ incoming: [ThunderstormQuicklink]) {
        guard !incoming.isEmpty else { return }
        var taken = Set(quicklinks.map(\.id))
        var added: [ThunderstormQuicklink] = []
        for var quicklink in incoming {
            if taken.contains(quicklink.id) { quicklink.id = UUID() }
            taken.insert(quicklink.id)
            added.append(quicklink)
        }
        quicklinks.append(contentsOf: added)
        persist()
    }

    /// Deletes it. Its alias, hidden state, hotkey and favourite go with it
    /// (`ThunderstormEntryStore.pruneRemovedLibraryEntries`).
    func delete(_ id: UUID) {
        quicklinks.removeAll { $0.id == id }
        ThunderstormQuicklinkIcons.shared.forget(id)
        // Never written anywhere: only the page's copy goes.
        if unsavedBlankIDs.remove(id) != nil { return }
        persist()
    }

    /// A copy under a new id, so nothing kept for the original (its hotkey,
    /// alias, pin) comes along.
    @discardableResult
    func duplicate(_ id: UUID) -> ThunderstormQuicklink? {
        guard let original = quicklink(id: id) else { return nil }
        var copy = original
        copy.id = UUID()
        copy.name = Self.copyName(original.name, existing: Set(quicklinks.map(\.name)))
        copy.keyword = ""
        copy.pinnedAt = nil
        copy.created = Date()
        quicklinks.append(copy)
        persist()
        return copy
    }

    func setPinned(_ pinned: Bool, for id: UUID) {
        guard let index = quicklinks.firstIndex(where: { $0.id == id }) else { return }
        quicklinks[index].pinnedAt = pinned ? Date() : nil
        persist()
    }

    /// Whether it shows up in the launcher's own search (the entry is not
    /// hidden). Its hotkey, alias and favourite work either way.
    func isShownInSearch(_ id: UUID) -> Bool {
        !ThunderstormEntryStore.shared.isHidden(ThunderstormEntryID.command(Self.commandID(for: id)))
    }

    func setShownInSearch(_ shown: Bool, for id: UUID) {
        let title = quicklink(id: id)?.name
        ThunderstormEntryStore.shared.setHidden(!shown, for: ThunderstormEntryID.command(Self.commandID(for: id)), title: title)
        objectWillChange.send()
    }

    /// An import: adds what is new, skips one with a name or link already
    /// here (or twice in the file), and says how many of each. The new ones
    /// go in at once (`insert`, which gives a taken id a new one): one
    /// library write and one change, where each used to redraw every list
    /// that shows quicklinks.
    func add(importing incoming: [ThunderstormQuicklink]) -> (added: Int, skipped: Int) {
        var names = Set(quicklinks.map { $0.name.lowercased() })
        var links = Set(quicklinks.map { $0.link.trimmingCharacters(in: .whitespaces) })
        var fresh: [ThunderstormQuicklink] = []
        var skipped = 0
        for quicklink in incoming {
            let name = quicklink.name.lowercased()
            let link = quicklink.link.trimmingCharacters(in: .whitespaces)
            guard !link.isEmpty, !names.contains(name), !links.contains(link) else {
                skipped += 1
                continue
            }
            fresh.append(quicklink)
            names.insert(name)
            links.insert(link)
        }
        insert(fresh)
        return (fresh.count, skipped)
    }

    /// What the library file, a backup and the readable copy hold: every
    /// quicklink but the new ones nothing has been typed into yet.
    var storedQuicklinks: [ThunderstormQuicklink] {
        unsavedBlankIDs.isEmpty ? quicklinks : quicklinks.filter { !unsavedBlankIDs.contains($0.id) }
    }

    private func persist() {
        file.save(storedQuicklinks)
        ThunderstormLibrary.notifyChanged()
    }

    /// "Name copy", then "Name copy 2" and on.
    nonisolated static func copyName(_ name: String, existing: Set<String>) -> String {
        let base = String(localized: "\(name) copy")
        guard existing.contains(base) else { return base }
        var number = 2
        while existing.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }
}

// MARK: - Opening

@MainActor
enum ThunderstormQuicklinkOpener {
    enum LinkKind {
        case path
        case web
        case app
    }

    /// The arguments a quicklink asks for, nested snippets included.
    static func arguments(for quicklink: ThunderstormQuicklink) -> [ThunderstormPlaceholderArgument] {
        ThunderstormPlaceholders.arguments(in: quicklink.link) { ThunderstormSnippetStore.shared.placeholderText(named: $0) }
    }

    static func usesSelection(_ quicklink: ThunderstormQuicklink) -> Bool {
        ThunderstormPlaceholders.usesSelection(quicklink.link) { ThunderstormSnippetStore.shared.placeholderText(named: $0) }
    }

    nonisolated static func isPath(_ link: String) -> Bool {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("/") || trimmed.hasPrefix("~") || trimmed.lowercased().hasPrefix("file://")
    }

    nonisolated static func kind(of link: String) -> LinkKind {
        if isPath(link) { return .path }
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if hostAndPort(trimmed) { return .web }
        // An app's own scheme ("obsidian:", "mailto:"): letters first, then
        // letters, digits, "+" or "-". A dot means a host ("example.com").
        guard let colon = trimmed.firstIndex(of: ":") else { return .web }
        let scheme = trimmed[..<colon].lowercased()
        let isScheme = scheme.first?.isLetter == true
            && scheme.allSatisfy { ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "-") && $0.isASCII }
        if isScheme, scheme != "http", scheme != "https" {
            return .app
        }
        return .web
    }

    /// "localhost:3000", "192.168.1.2:8080/admin".
    nonisolated static func hostAndPort(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z0-9.\-]+:\d{1,5}(/.*)?$"#, options: .regularExpression) != nil
    }

    /// What a filled-in link opens, or why it cannot.
    enum Target {
        case url(URL)
        case failure(String)
    }

    /// `link` with its placeholders already filled, as something to open.
    /// Safe off the main thread ("Open with" works out its apps there).
    nonisolated static func target(forFilledLink filled: String, kind: LinkKind) -> Target {
        let text = filled.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(String(localized: "This quicklink has no link.")) }
        switch kind {
        case .path:
            let path: String
            if text.lowercased().hasPrefix("file://") {
                path = URL(string: text)?.path ?? String(text.dropFirst("file://".count))
            } else {
                path = (text as NSString).expandingTildeInPath
            }
            guard FileManager.default.fileExists(atPath: path) else {
                return .failure(String(localized: "Nothing is at \((path as NSString).abbreviatingWithTildeInPath)."))
            }
            return .url(URL(fileURLWithPath: path))
        case .web, .app:
            var candidate = text
            if hostAndPort(candidate) {
                candidate = "http://" + candidate
            }
            var url = URL(string: candidate)
            if url == nil {
                // A space or another character a link may not hold as typed.
                url = candidate.addingPercentEncoding(
                    withAllowedCharacters: .urlFragmentAllowed.union(CharacterSet(charactersIn: "#%"))
                ).flatMap { URL(string: $0) }
            }
            guard var resolved = url else {
                return .failure(String(localized: "“\(text)” is not a link Vela can open."))
            }
            if resolved.scheme == nil, let withScheme = URL(string: "https://" + candidate) {
                resolved = withScheme
            }
            if kind == .app, NSWorkspace.shared.urlForApplication(toOpen: resolved) == nil {
                let scheme = resolved.scheme ?? text
                return .failure(String(localized: "No app opens \(scheme) links."))
            }
            return .url(resolved)
        }
    }

    /// Opens `quicklink` with these argument values (by argument key). A
    /// `{selection}` with nothing selected uses the clipboard or asks,
    /// whichever the quicklink says.
    static func open(_ quicklink: ThunderstormQuicklink, arguments: [String: String], selection: String? = nil) {
        let linkKind = Self.kind(of: quicklink.link)
        var context = ThunderstormPlaceholderContext(target: linkKind == .path ? .text : .link)
        context.arguments = arguments
        if let selection {
            context.selection = { selection }
        } else if usesSelection(quicklink) {
            let selected = ThunderstormPlaceholderSources.selectedText() ?? ""
            if selected.isEmpty {
                switch quicklink.selectionFallback {
                case .clipboard:
                    let clipboard = ThunderstormPlaceholderSources.clipboardText(offset: 0)
                    context.selection = { clipboard }
                case .ask:
                    askForSelection(quicklink, arguments: arguments)
                    return
                }
            } else {
                context.selection = { selected }
            }
        }
        let filled = ThunderstormPlaceholders.render(quicklink.link, context: context).text
        switch target(forFilledLink: filled, kind: linkKind) {
        case .failure(let reason):
            ThunderstormStatus.failure(reason)
        case .url(let url):
            open(url, with: quicklink.preferredAppBundleID)
        }
    }

    static func open(_ url: URL, with bundleID: String?) {
        if let bundleID,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    /// Nothing was selected and the quicklink asks: the launcher opens on
    /// its own with one field for the text.
    private static func askForSelection(_ quicklink: ThunderstormQuicklink, arguments: [String: String]) {
        let request = ThunderstormArgumentRequest(
            commandID: quicklink.commandID,
            title: quicklink.name,
            symbolName: ThunderstormQuicklinkProvider.symbol(for: quicklink),
            arguments: [ThunderstormArgument(id: "selection", placeholder: String(localized: "Selected text"))],
            actionTitle: String(localized: "Open")
        ) { values in
            ThunderstormQuicklinkOpener.open(quicklink, arguments: arguments, selection: values["selection"])
        }
        ThunderstormWindowController.shared.presentArguments(request, standalone: true)
    }

    /// The app a quicklink opens with, by bundle id, from a name, a bundle
    /// id or a path (an extension's "Create Quicklink" gives any of them).
    static func bundleID(forApplication application: String?) -> String? {
        guard let application = application?.trimmingCharacters(in: .whitespacesAndNewlines), !application.isEmpty else {
            return nil
        }
        if application.contains("/") {
            let path = (application as NSString).expandingTildeInPath
            return Bundle(path: path)?.bundleIdentifier
        }
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: application) != nil {
            return application
        }
        let name = application.hasSuffix(".app") ? application : application + ".app"
        let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                       (("~/Applications") as NSString).expandingTildeInPath]
        for folder in folders {
            let path = (folder as NSString).appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: path), let id = Bundle(path: path)?.bundleIdentifier {
                return id
            }
        }
        return nil
    }
}

// MARK: - The launcher's commands

@MainActor
final class ThunderstormQuicklinkProvider: ThunderstormLibraryProvider {
    static let shared = ThunderstormQuicklinkProvider()
    let commandPrefix = "quicklink"

    /// Opens the list of every quicklink.
    static let searchCommandID = "quicklink:search"
    /// Opens the quicklink editor.
    static let createCommandID = "quicklink:create"

    private var store: ThunderstormQuicklinkStore { .shared }

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        var descriptors = [
            ThunderstormCommandDescriptor(
                id: Self.searchCommandID,
                title: String(localized: "Search Quicklinks"),
                subtitle: String(localized: "Quicklinks"),
                detail: String(localized: "Every quicklink, with its link and hotkey."),
                symbolName: "link.circle",
                keywords: ["quicklinks", "links", "bookmarks", "browse quicklinks", "manage quicklinks"],
                rankingBias: 30
            ),
            ThunderstormCommandDescriptor(
                id: Self.createCommandID,
                title: String(localized: "Create Quicklink"),
                subtitle: String(localized: "Quicklinks"),
                detail: String(localized: "A website, search or folder you open by name."),
                symbolName: "plus.circle",
                keywords: ["new quicklink", "add quicklink", "quicklink", "bookmark"],
                rankingBias: 30
            ),
        ]
        for quicklink in store.quicklinks where quicklink.isActive && !quicklink.name.isEmpty {
            var keywords = [quicklink.keyword].filter { !$0.isEmpty }
            if let host = Self.host(of: quicklink.link) { keywords.append(host) }
            descriptors.append(ThunderstormCommandDescriptor(
                id: quicklink.commandID,
                title: quicklink.name,
                subtitle: String(localized: "Quicklink"),
                detail: quicklink.link,
                symbolName: Self.symbol(for: quicklink),
                keywords: keywords,
                rankingBias: 44
            ))
        }
        return descriptors
    }

    func queryResults(for query: String) -> [ThunderstormSearchResult] {
        var rows: [ThunderstormSearchResult] = []
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        let usable = store.quicklinks.filter { $0.isActive && !$0.name.isEmpty }

        // "keyword rest" or "Name rest": a quicklink with one argument, that
        // argument filled. One with more opens the argument bar instead.
        // A quicklink marked as a fallback is offered by the fallbacks
        // registry (`ThunderstormFallbacks`), not here.
        if let split = ThunderstormLibraryScoring.splitArgument(trimmed) {
            for quicklink in usable where matchesHead(split.head, quicklink) {
                guard let argument = singleArgument(of: quicklink) else { continue }
                rows.append(argumentRow(quicklink, argument: argument, value: split.rest, score: 2600))
            }
        }
        return rows
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        // Outside the launcher (a hotkey, a droplet launcher): the screen
        // opens on its own.
        if commandID == Self.searchCommandID {
            return { ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormQuicklinkBrowserScreen.screenID) }
        }
        if commandID == Self.createCommandID {
            return { ThunderstormLibraryEditors.presentQuicklinkEditor() }
        }
        let payload = self.payload(of: commandID)
        let parts = payload.split(separator: "|", maxSplits: 1).map(String.init)
        guard let first = parts.first, let id = UUID(uuidString: first),
              let quicklink = store.quicklink(id: id), quicklink.isActive else { return nil }
        var typed: [String: String] = [:]
        if parts.count > 1, let argument = singleArgument(of: quicklink) {
            typed[argument.key] = parts[1].removingPercentEncoding ?? parts[1]
        }
        let values = typed
        let arguments = ThunderstormQuicklinkOpener.arguments(for: quicklink)
        if values.isEmpty, arguments.contains(where: { $0.defaultValue == nil }),
           let request = argumentRequest(for: commandID) {
            // Run with nothing typed (a hotkey, a droplet launcher): ask.
            return { ThunderstormWindowController.shared.presentArguments(request, standalone: true) }
        }
        return { ThunderstormQuicklinkOpener.open(quicklink, arguments: values) }
    }

    private func matchesHead(_ head: String, _ quicklink: ThunderstormQuicklink) -> Bool {
        let normalizedHead = ThunderstormStringUtilities.normalized(head)
        if !quicklink.keyword.isEmpty,
           ThunderstormStringUtilities.normalized(quicklink.keyword) == normalizedHead { return true }
        return ThunderstormStringUtilities.normalized(quicklink.name) == normalizedHead
    }

    private func singleArgument(of quicklink: ThunderstormQuicklink) -> ThunderstormPlaceholderArgument? {
        let arguments = ThunderstormQuicklinkOpener.arguments(for: quicklink)
        return arguments.count == 1 ? arguments[0] : nil
    }

    private func argumentRow(
        _ quicklink: ThunderstormQuicklink,
        argument: ThunderstormPlaceholderArgument,
        value: String,
        score: Double
    ) -> ThunderstormSearchResult {
        let encodedValue = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
        return .libraryCommand(
            id: "\(quicklink.commandID)|\(encodedValue)",
            title: String(localized: "\(quicklink.name): \(value)"),
            subtitle: String(localized: "Quicklink"),
            detail: quicklink.link,
            symbolName: Self.symbol(for: quicklink),
            score: score
        )
    }

    /// The symbol a quicklink's row falls back on (its picked symbol, or
    /// one for its kind of link).
    static func symbol(for quicklink: ThunderstormQuicklink) -> String {
        if let symbol = quicklink.symbolName, !symbol.isEmpty { return symbol }
        switch ThunderstormQuicklinkOpener.kind(of: quicklink.link) {
        case .path: return "folder"
        case .app: return "app.badge"
        case .web: return quicklink.takesArgument ? "magnifyingglass.circle" : "link"
        }
    }

    /// "github.com" for a web link, nil for anything else.
    static func host(of link: String) -> String? {
        guard ThunderstormQuicklinkOpener.kind(of: link) == .web else { return nil }
        let trimmed = link.trimmingCharacters(in: .whitespaces)
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        // The host is read before any placeholder, which may not parse.
        let head = withScheme.components(separatedBy: "{").first ?? withScheme
        guard let host = URL(string: head)?.host, !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

extension ThunderstormQuicklinkProvider: ThunderstormArgumentProviding {
    func argumentRequest(for commandID: String) -> ThunderstormArgumentRequest? {
        // "quicklink:<id>|<argument>" already carries its value.
        guard !commandID.contains("|"),
              let quicklink = store.quicklink(forCommandID: commandID), quicklink.isActive else { return nil }
        let arguments = ThunderstormQuicklinkOpener.arguments(for: quicklink)
        guard !arguments.isEmpty else { return nil }
        return ThunderstormArgumentRequest(
            commandID: quicklink.commandID,
            title: quicklink.name,
            symbolName: Self.symbol(for: quicklink),
            arguments: ThunderstormPlaceholders.argumentFields(arguments, fallbackPlaceholder: String(localized: "Query")),
            actionTitle: String(localized: "Open")
        ) { values in
            ThunderstormQuicklinkOpener.open(
                quicklink,
                arguments: ThunderstormPlaceholders.argumentValues(from: values, for: arguments)
            )
        }
    }

    func argumentCommandID(forKeyword keyword: String) -> String? {
        let typed = ThunderstormStringUtilities.normalized(keyword)
        guard !typed.isEmpty,
              let quicklink = store.quicklinks.first(where: {
                  $0.isActive && !$0.keyword.isEmpty && ThunderstormStringUtilities.normalized($0.keyword) == typed
              }),
              !ThunderstormQuicklinkOpener.arguments(for: quicklink).isEmpty else { return nil }
        return quicklink.commandID
    }
}

extension ThunderstormQuicklinkProvider: ThunderstormPanelCommandProviding {
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        switch commandID {
        case Self.searchCommandID:
            return { ThunderstormWindowController.shared.push(ThunderstormQuicklinkBrowserScreen()) }
        case Self.createCommandID:
            return { ThunderstormLibraryEditors.presentQuicklinkEditor() }
        default:
            return nil
        }
    }
}

// MARK: - Icons

/// What a quicklink's row wears: the symbol it was given, or else the site's
/// icon for a web link, the file's own icon for a path, and the icon of the
/// app that opens an app link. Site icons are fetched once per Mac (Droppy's
/// link preview cache) and drawn from memory after that; until one arrives
/// the row shows its symbol, and `revision` moves when it does so the rows
/// that show it draw again. A link with no icon to find (a missing path, a
/// scheme no app opens, a site without one) is remembered as such until the
/// quicklink changes, instead of being looked up again on every redraw.
@MainActor
final class ThunderstormQuicklinkIcons: ObservableObject {
    static let shared = ThunderstormQuicklinkIcons()

    /// Moves each time a fetched icon lands.
    @Published private(set) var revision = 0

    private var icons: [String: NSImage] = [:]
    private var misses: Set<String> = []
    private var pending: Set<String> = []

    /// The icon for a quicklink command's row, or nil for its symbol.
    func icon(forCommandID commandID: String) -> NSImage? {
        guard let quicklink = ThunderstormQuicklinkStore.shared.quicklink(forCommandID: commandID) else { return nil }
        return icon(for: quicklink)
    }

    func icon(for quicklink: ThunderstormQuicklink) -> NSImage? {
        if let symbol = quicklink.symbolName, !symbol.isEmpty { return nil }
        let key = cacheKey(for: quicklink)
        if let icon = icons[key] { return icon }
        guard !misses.contains(key) else { return nil }
        let link = quicklink.link.trimmingCharacters(in: .whitespacesAndNewlines)
        switch ThunderstormQuicklinkOpener.kind(of: link) {
        case .path:
            guard !link.contains("{") else { return nil }
            let path: String
            if link.lowercased().hasPrefix("file://") {
                path = URL(string: link)?.path ?? ""
            } else {
                path = (link as NSString).expandingTildeInPath
            }
            guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
                misses.insert(key)
                return nil
            }
            let icon = Self.rasterized(NSWorkspace.shared.icon(forFile: path))
            icons[key] = icon
            return icon
        case .app:
            let head = link.components(separatedBy: "{").first ?? link
            guard let url = URL(string: head), let appURL = NSWorkspace.shared.urlForApplication(toOpen: url) else {
                misses.insert(key)
                return nil
            }
            let icon = Self.rasterized(NSWorkspace.shared.icon(forFile: appURL.path))
            icons[key] = icon
            return icon
        case .web:
            guard let host = ThunderstormQuicklinkProvider.host(of: link) else {
                misses.insert(key)
                return nil
            }
            let site = "https://" + host
            if let cached = ClipboardLinkPreviewStore.shared.cachedPreview(for: site)?.icon,
               let image = NSImage(data: cached) {
                let icon = Self.rasterized(image)
                icons[key] = icon
                return icon
            }
            fetch(site, key: key)
            return nil
        }
    }

    func forget(_ id: UUID) {
        let prefix = id.uuidString
        icons = icons.filter { !$0.key.hasPrefix(prefix) }
        misses = misses.filter { !$0.hasPrefix(prefix) }
    }

    private func cacheKey(for quicklink: ThunderstormQuicklink) -> String {
        quicklink.id.uuidString + "|" + quicklink.link
    }

    /// A file or app icon carries every size up to 1024 px, and a site's
    /// icon arrives at whatever size the site serves; a row draws it at
    /// about 24 points, so it is drawn once into a small bitmap rather than
    /// resampled on every frame.
    private static func rasterized(_ image: NSImage, points: CGFloat = 32) -> NSImage {
        let pixels = Int(points * 2)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return image }
        // The size before the context: a context made first draws at 1x.
        rep.size = NSSize(width: points, height: points)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return image }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: points, height: points))
        NSGraphicsContext.restoreGraphicsState()
        let result = NSImage(size: rep.size)
        result.addRepresentation(rep)
        return result
    }

    private func fetch(_ site: String, key: String) {
        guard !pending.contains(key) else { return }
        pending.insert(key)
        Task { @MainActor [weak self] in
            let preview = await ClipboardLinkPreviewStore.shared.preview(for: site)
            guard let self else { return }
            self.pending.remove(key)
            if let icon = preview?.icon, let image = NSImage(data: icon) {
                self.icons[key] = Self.rasterized(image)
                self.revision &+= 1
            } else {
                self.misses.insert(key)
            }
        }
    }
}
