import AllieKit
//
//  VelaLibraryEditors.swift
//  Droppy
//
//  The quicklink and snippet editors, as screens inside the launcher. They
//  serve "Create Quicklink" and "Create Snippet", Edit from the browse
//  screens and from a row's ⌘K menu, "Save as Quicklink" and "Save as
//  Snippet" on other rows, and an extension's own Create Quicklink or
//  Create Snippet action.
//
//  For any feature (an extension action included), the whole API is:
//
//      VelaLibraryEditors.presentQuicklinkEditor(
//          VelaLibraryEditors.QuicklinkPrefill(name:link:keyword:application:symbolName:),
//          onSave: { quicklink in … }
//      )
//      VelaLibraryEditors.presentSnippetEditor(
//          VelaLibraryEditors.SnippetPrefill(name:text:keyword:),
//          onSave: { snippet in … }
//      )
//      VelaLibraryEditors.editQuicklink(id) / editSnippet(id)
//
//  Each opens the launcher if it is closed, pushes the editor prefilled,
//  and saves to the library only when the user presses Save (⌘↵). Escape
//  leaves without saving; an unsaved new item is kept for the next "Create"
//  of the same kind in this session, so nothing typed is lost to a stray
//  key.
//
//  Keys: Tab and ⇧Tab move between the text fields, Return in a one-line
//  field saves, ⌘↵ or ⌘S saves anywhere (the snippet text keeps Return for
//  its own lines, and Tab for its own tabs: ⇧Tab or ⌃Tab leave it). With
//  Keyboard navigation on in System Settings, Tab follows AppKit's key-view
//  loop and reaches every control, pickers and checkboxes included.
//

import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum VelaLibraryEditors {
    /// What a new quicklink starts with. Every field is optional.
    struct QuicklinkPrefill: Sendable {
        var name: String?
        var link: String?
        var keyword: String?
        /// The app it opens with: a bundle id, an app name or a path.
        var application: String?
        /// An SF Symbol; nil for the automatic icon.
        var symbolName: String?

        init(name: String? = nil, link: String? = nil, keyword: String? = nil, application: String? = nil, symbolName: String? = nil) {
            self.name = name
            self.link = link
            self.keyword = keyword
            self.application = application
            self.symbolName = symbolName
        }
    }

    /// What a new snippet starts with. Every field is optional.
    struct SnippetPrefill: Sendable {
        var name: String?
        var text: String?
        var keyword: String?

        init(name: String? = nil, text: String? = nil, keyword: String? = nil) {
            self.name = name
            self.text = text
            self.keyword = keyword
        }
    }

    /// The unsaved new items left by Escape, for the next Create.
    fileprivate static var unsavedQuicklink: VelaQuicklink?
    fileprivate static var unsavedSnippet: VelaSnippet?

    /// Opens the quicklink editor for a new quicklink, in the launcher.
    static func presentQuicklinkEditor(
        _ prefill: QuicklinkPrefill = QuicklinkPrefill(),
        onSave: (@MainActor (VelaQuicklink) -> Void)? = nil
    ) {
        let isEmptyPrefill = prefill.name == nil && prefill.link == nil && prefill.keyword == nil && prefill.application == nil
        var draft: VelaQuicklink
        if isEmptyPrefill, let unsaved = unsavedQuicklink {
            draft = unsaved
        } else {
            draft = VelaQuicklink(
                name: prefill.name ?? "",
                link: prefill.link ?? "",
                keyword: prefill.keyword ?? "",
                symbolName: prefill.symbolName,
                preferredAppBundleID: VelaQuicklinkOpener.bundleID(forApplication: prefill.application)
            )
        }
        unsavedQuicklink = nil
        present(VelaQuicklinkEditorScreen(draft: draft, isNew: true, onSave: onSave))
    }

    static func editQuicklink(_ id: UUID) {
        guard let quicklink = VelaQuicklinkStore.shared.quicklink(id: id) else { return }
        present(VelaQuicklinkEditorScreen(draft: quicklink, isNew: false, onSave: nil))
    }

    /// Opens the snippet editor for a new snippet, in the launcher.
    static func presentSnippetEditor(
        _ prefill: SnippetPrefill = SnippetPrefill(),
        onSave: (@MainActor (VelaSnippet) -> Void)? = nil
    ) {
        let isEmptyPrefill = prefill.name == nil && prefill.text == nil && prefill.keyword == nil
        var draft: VelaSnippet
        if isEmptyPrefill, let unsaved = unsavedSnippet {
            draft = unsaved
        } else {
            let text = prefill.text ?? ""
            draft = VelaSnippet(
                name: prefill.name ?? suggestedName(for: text),
                text: text,
                keyword: prefill.keyword ?? ""
            )
        }
        unsavedSnippet = nil
        present(VelaSnippetEditorScreen(draft: draft, isNew: true, onSave: onSave))
    }

    static func editSnippet(_ id: UUID) {
        guard let snippet = VelaSnippetStore.shared.snippet(id: id) else { return }
        present(VelaSnippetEditorScreen(draft: snippet, isNew: false, onSave: nil))
    }

    /// The first line of some text, short enough to be a name.
    static func suggestedName(for text: String) -> String {
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = firstLine.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 40 ? String(trimmed.prefix(40)) + "…" : trimmed
    }

    private static func present(_ screen: VelaLibraryEditorScreen) {
        let controller = VelaWindowController.shared
        guard !controller.isVisible else {
            controller.push(screen)
            return
        }
        // Opened from outside the launcher (a hotkey, a droplet): the panel
        // opens on the editor alone, Escape closes it, and so does Save.
        screen.closesPanelWhenDone = true
        controller.showStandalone(key: "screen:" + screen.id) { _ in
            controller.palette.push(screen)
        }
    }
}

// MARK: - Shared editor screen

/// What the two editors share: the keys, Save, leaving.
@MainActor
class VelaLibraryEditorScreen: VelaScreen {
    enum Field: Hashable {
        case name
        case link
        case keyword
        case text
    }

    @Published var focusedField: Field?
    /// Why Save did not save, shown above the fields.
    @Published var problem: String?
    /// Done (saved or not) means the launcher closes: it was opened only
    /// for this editor.
    var closesPanelWhenDone = false
    fileprivate var didSave = false

    /// The text fields Tab moves through, in order.
    var tabOrder: [Field] { [] }

    override var usesSearchField: Bool { false }

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 48, !modifiers.contains(.command), !modifiers.contains(.option) {
            // The launcher takes Tab before any view sees it, so the screen
            // does what the view would have done.
            let backward = modifiers.contains(.shift)
            // The snippet text types a tab, as any text view does; ⇧Tab and
            // ⌃Tab leave it.
            if modifiers.isEmpty, focusedField == .text,
               let textView = event.window?.firstResponder as? NSTextView, !textView.isFieldEditor {
                textView.insertTab(nil)
                return true
            }
            // Keyboard navigation on: AppKit's key-view loop, through every
            // control, which the text-field loop below never reached.
            if NSApp.isFullKeyboardAccessEnabled, let window = event.window {
                if backward {
                    window.selectPreviousKeyView(nil)
                } else {
                    window.selectNextKeyView(nil)
                }
                return true
            }
            moveFocus(by: backward ? -1 : 1)
            return true
        }
        if modifiers == [.command], event.keyCode == 36 || event.keyCode == 76 {
            save()
            return true
        }
        if modifiers == [.command], VelaKeyChord("s", [.command])?.matches(event) == true {
            save()
            return true
        }
        return false
    }

    override var primaryAction: VelaMenuItem? {
        VelaMenuItem(
            id: "library.save",
            title: String(localized: "Save"),
            symbolName: "checkmark.circle",
            shortcut: ["⌘", "↵"]
        ) { [weak self] in
            self?.save()
        }
    }

    override var actions: [VelaMenuItem] {
        primaryAction.map { [$0] } ?? []
    }

    override func didAppear() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.focusedField == nil else { return }
            self.focusedField = self.tabOrder.first
        }
    }

    /// Moves through the text fields, round from the last to the first as
    /// AppKit's key-view loop does, so ⌃Tab leaves the snippet text too.
    func moveFocus(by offset: Int) {
        let order = tabOrder
        guard !order.isEmpty else { return }
        let current = focusedField.flatMap(order.firstIndex(of:)) ?? (offset > 0 ? -1 : order.count)
        let next = (current + offset) % order.count
        focusedField = order[next < 0 ? next + order.count : next]
    }

    /// Saves, or says why not. Subclasses do the saving.
    func save() {}

    /// Leaves the editor after a save.
    func finish() {
        didSave = true
        let controller = VelaWindowController.shared
        if closesPanelWhenDone, controller.palette.screens.count <= 1 {
            controller.palette.pop()
            controller.close()
        } else {
            controller.palette.pop()
        }
    }
}

// MARK: - Quicklink editor

/// The apps "Open with" offers for a link.
@MainActor
enum VelaQuicklinkApps {
    struct Choice: Hashable, Sendable {
        let bundleID: String
        let name: String
    }

    /// App names by bundle id, so a detail pane or a picker that draws again
    /// never asks Launch Services again.
    private static var names: [String: String] = [:]

    /// The apps that open `link` (filled with sample values), by name,
    /// with `current` added when it is not one of them. Launch Services and
    /// each app's bundle are read off the main thread.
    static func choices(for link: String, current: String?) async -> [Choice] {
        let kind = VelaQuicklinkOpener.kind(of: link)
        let sample = VelaPlaceholders.preview(link, target: kind == .path ? .text : .link).text
        let choices = await Task.detached(priority: .userInitiated) {
            VelaQuicklinkApps.resolveChoices(forFilledLink: sample, kind: kind, current: current)
        }.value
        for choice in choices { names[choice.bundleID] = choice.name }
        return choices
    }

    nonisolated private static func resolveChoices(
        forFilledLink sample: String,
        kind: VelaQuicklinkOpener.LinkKind,
        current: String?
    ) -> [Choice] {
        var urls: [URL] = []
        if case .url(let url) = VelaQuicklinkOpener.target(forFilledLink: sample, kind: kind) {
            urls = NSWorkspace.shared.urlsForApplications(toOpen: url)
        } else if let web = URL(string: "https://example.com") {
            urls = NSWorkspace.shared.urlsForApplications(toOpen: web)
        }
        var seen = Set<String>()
        var choices: [Choice] = []
        for url in urls.prefix(20) {
            guard let id = Bundle(url: url)?.bundleIdentifier, seen.insert(id).inserted else { continue }
            choices.append(Choice(bundleID: id, name: displayName(of: url)))
        }
        if let current, !seen.contains(current) {
            choices.append(Choice(bundleID: current, name: lookUpName(for: current)))
        }
        return choices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The one choice to show while the full list is worked out, so the
    /// picker never holds a selection it does not list.
    static func placeholderChoices(current: String?) -> [Choice] {
        guard let current, !current.isEmpty else { return [] }
        return [Choice(bundleID: current, name: name(for: current))]
    }

    /// `choices` with the app `bundleID` among them, in name order: a picker
    /// holding it lists it, even when a lookup for another link (or one that
    /// was under way when it was picked) left it out.
    static func including(_ bundleID: String, in choices: [Choice]) -> [Choice] {
        guard !bundleID.isEmpty, !choices.contains(where: { $0.bundleID == bundleID }) else { return choices }
        return (choices + placeholderChoices(current: bundleID))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func name(for bundleID: String) -> String {
        if let known = names[bundleID] { return known }
        let name = lookUpName(for: bundleID)
        names[bundleID] = name
        return name
    }

    nonisolated private static func lookUpName(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return displayName(of: url)
    }

    nonisolated private static func displayName(of url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// Any app on the Mac, from an open panel. `inLauncher` steps the
    /// launcher below the panel while it is up.
    static func chooseApp(inLauncher: Bool) -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        let response = inLauncher
            ? VelaWindowController.shared.withLauncherBelowModalLevel { panel.runModal() }
            : panel.runModal()
        guard response == .OK, let url = panel.url else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }
}

@MainActor
final class VelaQuicklinkEditorScreen: VelaLibraryEditorScreen {
    typealias AppChoice = VelaQuicklinkApps.Choice

    @Published var draft: VelaQuicklink
    @Published var showsInSearch: Bool
    @Published private(set) var appChoices: [AppChoice] = []
    let isNew: Bool
    private let onSave: (@MainActor (VelaQuicklink) -> Void)?
    private var appChoicesLink: String?
    private var appChoicesTask: Task<Void, Never>?

    init(draft: VelaQuicklink, isNew: Bool, onSave: (@MainActor (VelaQuicklink) -> Void)?) {
        self.draft = draft
        self.isNew = isNew
        self.onSave = onSave
        showsInSearch = isNew ? true : VelaQuicklinkStore.shared.isShownInSearch(draft.id)
        super.init(
            id: "vela.quicklinkEditor",
            title: isNew ? String(localized: "Create Quicklink") : String(localized: "Edit Quicklink"),
            symbolName: "link"
        )
        appChoices = VelaQuicklinkApps.placeholderChoices(current: draft.preferredAppBundleID)
        refreshAppChoices()
    }

    override var tabOrder: [Field] { [.name, .link, .keyword] }

    override var actionsTitle: String? { draft.name.isEmpty ? nil : draft.name }

    override func makeBody() -> AnyView {
        AnyView(VelaQuicklinkEditorView(screen: self))
    }

    override func willDisappear() {
        if isNew, !didSave,
           !(draft.name.trimmingCharacters(in: .whitespaces).isEmpty && draft.link.trimmingCharacters(in: .whitespaces).isEmpty) {
            VelaLibraryEditors.unsavedQuicklink = draft
        }
    }

    /// The apps that can open the link, for "Open with". Worked out again
    /// only when the link has changed since, off the main thread.
    func refreshAppChoices() {
        let link = draft.link
        guard link != appChoicesLink else { return }
        appChoicesLink = link
        let current = draft.preferredAppBundleID
        appChoicesTask?.cancel()
        appChoicesTask = Task { [weak self] in
            var choices = await VelaQuicklinkApps.choices(for: link, current: current)
            guard !Task.isCancelled, let self, self.appChoicesLink == link else { return }
            // The app the draft holds now stays listed, whatever the lookup
            // was started with.
            if let chosen = self.draft.preferredAppBundleID {
                choices = VelaQuicklinkApps.including(chosen, in: choices)
            }
            self.appChoices = choices
        }
    }

    static func appName(for bundleID: String) -> String {
        VelaQuicklinkApps.name(for: bundleID)
    }

    /// "Other…": any app on the Mac.
    func chooseOtherApp() {
        guard let id = VelaQuicklinkApps.chooseApp(inLauncher: true) else { return }
        appChoices = VelaQuicklinkApps.including(id, in: appChoices)
        draft.preferredAppBundleID = id
        appChoicesLink = nil
        refreshAppChoices()
    }

    /// Whether the link takes what is typed, so it can be a fallback search
    /// (`VelaFallbacks` fills its first field with the query).
    var takesArguments: Bool {
        !VelaQuicklinkOpener.arguments(for: draft).isEmpty
    }

    var usesSelection: Bool {
        VelaQuicklinkOpener.usesSelection(draft)
    }

    override func save() {
        var quicklink = draft
        quicklink.name = quicklink.name.trimmingCharacters(in: .whitespacesAndNewlines)
        quicklink.link = quicklink.link.trimmingCharacters(in: .whitespacesAndNewlines)
        quicklink.keyword = quicklink.keyword.trimmingCharacters(in: .whitespaces)
        if let problem = VelaLibraryValidation.problem(with: quicklink) {
            self.problem = problem
            return
        }
        if !takesArguments { quicklink.isFallback = false }
        problem = nil
        let store = VelaQuicklinkStore.shared
        store.save(quicklink)
        if store.isShownInSearch(quicklink.id) != showsInSearch {
            store.setShownInSearch(showsInSearch, for: quicklink.id)
        }
        onSave?(quicklink)
        VelaStatus.success(isNew ? String(localized: "Quicklink created") : String(localized: "Quicklink saved"))
        finish()
    }
}

// MARK: - Snippet editor

@MainActor
final class VelaSnippetEditorScreen: VelaLibraryEditorScreen {
    @Published var draft: VelaSnippet
    @Published var showsInSearch: Bool
    let isNew: Bool
    private let onSave: (@MainActor (VelaSnippet) -> Void)?

    init(draft: VelaSnippet, isNew: Bool, onSave: (@MainActor (VelaSnippet) -> Void)?) {
        self.draft = draft
        self.isNew = isNew
        self.onSave = onSave
        showsInSearch = isNew ? true : VelaSnippetStore.shared.isShownInSearch(draft.id)
        super.init(
            id: "vela.snippetEditor",
            title: isNew ? String(localized: "Create Snippet") : String(localized: "Edit Snippet"),
            symbolName: "text.quote"
        )
    }

    override var tabOrder: [Field] { [.name, .keyword, .text] }

    override var actionsTitle: String? { draft.name.isEmpty ? nil : draft.name }

    override func makeBody() -> AnyView {
        AnyView(VelaSnippetEditorView(screen: self))
    }

    override func willDisappear() {
        if isNew, !didSave, !(draft.name.trimmingCharacters(in: .whitespaces).isEmpty && draft.text.isEmpty) {
            VelaLibraryEditors.unsavedSnippet = draft
        }
    }

    override func save() {
        var snippet = draft
        snippet.name = snippet.name.trimmingCharacters(in: .whitespacesAndNewlines)
        snippet.keyword = snippet.keyword.trimmingCharacters(in: .whitespaces)
        if snippet.name.isEmpty {
            snippet.name = VelaLibraryEditors.suggestedName(for: snippet.text)
        }
        if let problem = VelaLibraryValidation.problem(with: snippet) {
            self.problem = problem
            return
        }
        problem = nil
        let store = VelaSnippetStore.shared
        // Not kept (its file could not be read, or the snippets folder is
        // still being read): the status says why, and the editor stays open
        // with the edit in it.
        guard store.save(snippet) else { return }
        if store.isShownInSearch(snippet.id) != showsInSearch {
            store.setShownInSearch(showsInSearch, for: snippet.id)
        }
        onSave?(snippet)
        VelaStatus.success(isNew ? String(localized: "Snippet created") : String(localized: "Snippet saved"))
        finish()
    }
}

// MARK: - What may be saved

@MainActor
enum VelaLibraryValidation {
    /// Why `quicklink` cannot be saved, or nil.
    static func problem(with quicklink: VelaQuicklink) -> String? {
        if quicklink.name.trimmingCharacters(in: .whitespaces).isEmpty {
            return String(localized: "Give the quicklink a name.")
        }
        if quicklink.link.trimmingCharacters(in: .whitespaces).isEmpty {
            return String(localized: "Give the quicklink a link.")
        }
        let keyword = quicklink.keyword.lowercased()
        if !keyword.isEmpty, keyword.contains(" ") {
            return String(localized: "A keyword is one word.")
        }
        if !keyword.isEmpty, let owner = VelaQuicklinkStore.shared.quicklinks.first(where: {
            $0.id != quicklink.id && $0.keyword.lowercased() == keyword
        }) {
            return String(localized: "“\(quicklink.keyword)” is already the keyword of “\(owner.name)”.")
        }
        return nil
    }

    /// Why `snippet` cannot be saved, or nil.
    static func problem(with snippet: VelaSnippet) -> String? {
        if snippet.text.isEmpty {
            return String(localized: "Give the snippet some text.")
        }
        let keyword = snippet.normalizedKeyword
        if !keyword.isEmpty, keyword.contains(where: \.isWhitespace) {
            return String(localized: "A keyword is one word.")
        }
        if !keyword.isEmpty, keyword.count < 2 {
            return String(localized: "A keyword needs at least two characters.")
        }
        if !keyword.isEmpty, let owner = VelaSnippetStore.shared.snippets.first(where: {
            $0.id != snippet.id && $0.normalizedKeyword == keyword
        }) {
            return String(localized: "“\(snippet.keyword)” is already the keyword of “\(owner.name)”.")
        }
        return nil
    }
}

// MARK: - Views

/// A form row of the launcher's editors: the label right-aligned in its
/// column, the control beside it, as an extension's form lays out.
struct VelaEditorRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    static var labelWidth: CGFloat { VelaStyle.scaled(130) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: VelaStyle.Gap.loose) {
            Text(verbatim: title)
                .font(.system(size: VelaStyle.scaled(13)))
                .foregroundStyle(VelaStyle.Ink.secondary)
                .lineLimit(1)
                .frame(width: Self.labelWidth, alignment: .trailing)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The filled-in result with sample values, and what is wrong.
struct VelaPlaceholderPreview: View {
    let rendering: VelaPlaceholderRendering
    var caption: String? = nil
    var lineLimit = 4

    var body: some View {
        VStack(alignment: .leading, spacing: VelaStyle.Gap.hair) {
            Text(verbatim: rendering.text.isEmpty ? " " : rendering.text)
                .font(.system(size: VelaStyle.scaled(12)))
                .foregroundStyle(VelaStyle.Ink.primary)
                .lineLimit(lineLimit)
                .truncationMode(.tail)
                .textSelection(.enabled)
            if let caption {
                Text(verbatim: caption)
                    .font(.system(size: VelaStyle.scaled(11)))
                    .foregroundStyle(VelaStyle.Ink.tertiary)
            }
            ForEach(rendering.issues, id: \.self) { issue in
                Label {
                    Text(verbatim: issue.message)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.system(size: VelaStyle.scaled(11)))
                .foregroundStyle(.orange)
            }
        }
        .padding(VelaStyle.Gap.standard)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: VelaStyle.Corner.listRow, style: .continuous)
                .fill(VelaStyle.Ink.controlFill)
        )
    }
}

/// The symbols a quicklink can wear instead of its automatic icon.
enum VelaQuicklinkSymbols {
    static let all = [
        "link", "globe", "magnifyingglass", "folder", "doc.text", "house", "star", "bookmark",
        "book", "cart", "envelope", "calendar", "map", "music.note", "play.rectangle", "photo",
        "terminal", "hammer", "gearshape", "person.crop.circle", "bubble.left", "newspaper",
        "chart.bar", "lock", "cloud", "bolt", "heart", "flag",
    ]
}

private struct VelaQuicklinkEditorView: View {
    @ObservedObject var screen: VelaQuicklinkEditorScreen
    @FocusState private var focused: VelaLibraryEditorScreen.Field?

    private typealias Style = VelaStyle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Style.Gap.relaxed) {
                if let problem = screen.problem {
                    VelaEditorProblem(text: problem)
                }
                VelaEditorRow(title: String(localized: "Name")) {
                    TextField(String(), text: $screen.draft.name, prompt: Text(verbatim: "Wikipedia"))
                        .textFieldStyle(.roundedBorder)
                        .focused($focused, equals: .name)
                        .onSubmit { screen.save() }
                }
                VelaEditorRow(title: String(localized: "Link")) {
                    VStack(alignment: .leading, spacing: Style.Gap.snug) {
                        TextField(String(), text: $screen.draft.link, prompt: Text(verbatim: "https://en.wikipedia.org/wiki/Special:Search?search={argument}"))
                            .textFieldStyle(.roundedBorder)
                            .focused($focused, equals: .link)
                            .onSubmit { screen.save() }
                        if !screen.draft.link.isEmpty {
                            VelaPlaceholderPreview(
                                rendering: VelaPlaceholders.preview(
                                    screen.draft.link,
                                    target: VelaQuicklinkOpener.kind(of: screen.draft.link) == .path ? .text : .link
                                ),
                                lineLimit: 2
                            )
                        }
                        Text("Placeholders: {argument}, {selection}, {clipboard}, {date}, {uuid}.")
                            .font(.system(size: Style.scaled(11)))
                            .foregroundStyle(Style.Ink.tertiary)
                    }
                }
                VelaEditorRow(title: String(localized: "Keyword")) {
                    TextField(String(), text: $screen.draft.keyword, prompt: Text(verbatim: "wiki"))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: Style.scaled(160))
                        .focused($focused, equals: .keyword)
                        .onSubmit { screen.save() }
                }
                VelaEditorRow(title: String(localized: "Open with")) {
                    Picker("", selection: openWithBinding) {
                        Text("Default app").tag("")
                        ForEach(screen.appChoices, id: \.bundleID) { choice in
                            Text(verbatim: choice.name).tag(choice.bundleID)
                        }
                        Divider()
                        Text("Other…").tag(Self.otherTag)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                VelaEditorRow(title: String(localized: "Icon")) {
                    Picker("", selection: iconBinding) {
                        Text("Automatic").tag("")
                        Divider()
                        ForEach(VelaQuicklinkSymbols.all, id: \.self) { symbol in
                            Label {
                                Text(verbatim: symbol)
                            } icon: {
                                Image(systemName: symbol)
                            }
                            .tag(symbol)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if screen.usesSelection {
                    VelaEditorRow(title: String(localized: "Nothing selected")) {
                        Picker("", selection: $screen.draft.selectionFallback) {
                            Text("Ask").tag(VelaQuicklink.SelectionFallback.ask)
                            Text("Use copied text").tag(VelaQuicklink.SelectionFallback.clipboard)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                VelaEditorRow(title: "") {
                    VStack(alignment: .leading, spacing: Style.Gap.snug) {
                        Toggle(String(localized: "Pin to the top of quicklinks"), isOn: pinnedBinding)
                        Toggle(String(localized: "Show in search"), isOn: $screen.showsInSearch)
                        Toggle(String(localized: "Enabled"), isOn: $screen.draft.isActive)
                        if screen.takesArguments {
                            Toggle(String(localized: "Offer as a fallback search"), isOn: $screen.draft.isFallback)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
            }
            .frame(maxWidth: VelaEditorRow<EmptyView>.labelWidth + Style.scaled(470))
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Style.Gap.wide)
            .padding(.top, Style.Gap.loose)
            .padding(.bottom, Style.Metric.footerHeight + Style.Gap.standard)
        }
        .scrollIndicators(.hidden)
        .onAppear {
            DispatchQueue.main.async { focused = screen.focusedField }
        }
        .onChange(of: screen.focusedField) { _, field in
            if focused != field { focused = field }
        }
        .onChange(of: focused) { old, field in
            if let field, screen.focusedField != field { screen.focusedField = field }
            // The link was left: its apps are worked out again.
            if old == .link, field != .link { screen.refreshAppChoices() }
        }
    }

    private static let otherTag = "\u{0}other"

    private var openWithBinding: Binding<String> {
        Binding(
            get: { screen.draft.preferredAppBundleID ?? "" },
            set: { value in
                if value == Self.otherTag {
                    screen.chooseOtherApp()
                } else {
                    screen.draft.preferredAppBundleID = value.isEmpty ? nil : value
                }
            }
        )
    }

    private var iconBinding: Binding<String> {
        Binding(
            get: { screen.draft.symbolName ?? "" },
            set: { screen.draft.symbolName = $0.isEmpty ? nil : $0 }
        )
    }

    private var pinnedBinding: Binding<Bool> {
        Binding(
            get: { screen.draft.pinnedAt != nil },
            set: { screen.draft.pinnedAt = $0 ? (screen.draft.pinnedAt ?? Date()) : nil }
        )
    }
}

private struct VelaSnippetEditorView: View {
    @ObservedObject var screen: VelaSnippetEditorScreen
    @FocusState private var focused: VelaLibraryEditorScreen.Field?

    private typealias Style = VelaStyle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Style.Gap.relaxed) {
                if let problem = screen.problem {
                    VelaEditorProblem(text: problem)
                }
                VelaEditorRow(title: String(localized: "Name")) {
                    TextField(String(), text: $screen.draft.name, prompt: Text(verbatim: "Address"))
                        .textFieldStyle(.roundedBorder)
                        .focused($focused, equals: .name)
                        .onSubmit { screen.save() }
                }
                VelaEditorRow(title: String(localized: "Keyword")) {
                    TextField(String(), text: $screen.draft.keyword, prompt: Text(verbatim: ";addr"))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: Style.scaled(160))
                        .focused($focused, equals: .keyword)
                        .onSubmit { screen.save() }
                }
                VelaEditorRow(title: String(localized: "Text")) {
                    VStack(alignment: .leading, spacing: Style.Gap.snug) {
                        // SwiftUI's own text view: it keeps its TextKit
                        // stack alive itself.
                        TextEditor(text: $screen.draft.text)
                            .font(.system(size: Style.scaled(13)))
                            .scrollContentBackground(.hidden)
                            .padding(Style.Gap.tight)
                            .frame(height: Style.scaled(120))
                            .background(
                                RoundedRectangle(cornerRadius: Style.Corner.thumbnail, style: .continuous)
                                    .fill(Style.Ink.controlFill)
                            )
                            .focused($focused, equals: .text)
                        Text("Placeholders: {argument}, {clipboard}, {date}, {cursor}, {snippet name=\"…\"}.")
                            .font(.system(size: Style.scaled(11)))
                            .foregroundStyle(Style.Ink.tertiary)
                    }
                }
                if !screen.draft.text.isEmpty {
                    VelaEditorRow(title: String(localized: "Preview")) {
                        VelaPlaceholderPreview(
                            rendering: VelaPlaceholders.preview(screen.draft.text),
                            caption: String(localized: "\(screen.draft.text.count) characters")
                        )
                    }
                }
                VelaEditorRow(title: String(localized: "Format")) {
                    Picker("", selection: $screen.draft.format) {
                        Text("Plain text").tag(VelaSnippet.Format.plain)
                        Text("Markdown").tag(VelaSnippet.Format.markdown)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                VelaEditorRow(title: "") {
                    VStack(alignment: .leading, spacing: Style.Gap.snug) {
                        Toggle(String(localized: "Confirm before inserting"), isOn: $screen.draft.confirmsBeforeInserting)
                        Toggle(String(localized: "Pin to the top of snippets"), isOn: pinnedBinding)
                        Toggle(String(localized: "Show in search"), isOn: $screen.showsInSearch)
                        Toggle(String(localized: "Enabled"), isOn: $screen.draft.isEnabled)
                    }
                    .toggleStyle(.checkbox)
                }
            }
            .frame(maxWidth: VelaEditorRow<EmptyView>.labelWidth + Style.scaled(470))
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Style.Gap.wide)
            .padding(.top, Style.Gap.loose)
            .padding(.bottom, Style.Metric.footerHeight + Style.Gap.standard)
        }
        .scrollIndicators(.hidden)
        .onAppear {
            DispatchQueue.main.async { focused = screen.focusedField }
        }
        .onChange(of: screen.focusedField) { _, field in
            if focused != field { focused = field }
        }
        .onChange(of: focused) { _, field in
            if let field, screen.focusedField != field { screen.focusedField = field }
        }
    }

    private var pinnedBinding: Binding<Bool> {
        Binding(
            get: { screen.draft.pinnedAt != nil },
            set: { screen.draft.pinnedAt = $0 ? (screen.draft.pinnedAt ?? Date()) : nil }
        )
    }
}

private struct VelaEditorProblem: View {
    let text: String

    var body: some View {
        Label {
            Text(verbatim: text)
        } icon: {
            Image(systemName: "exclamationmark.circle.fill")
        }
        .font(.system(size: VelaStyle.scaled(12), weight: .medium))
        .foregroundStyle(.red)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
