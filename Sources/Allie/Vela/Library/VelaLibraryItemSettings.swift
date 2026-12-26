import DroppyKit
//
//  ThunderstormLibraryItemSettings.swift
//  Droppy
//
//  The Quicklinks and Snippets pages of Thunderstorm's settings, and the
//  page of each quicklink and snippet. A switch or a picker is saved as it
//  is changed; what is typed is saved on Return, when the field is left, a
//  moment after typing stops and when the page goes. Native Form sections
//  throughout (`ThunderstormSettingsPages`).
//

import AppKit
import SwiftUI

// MARK: - Quicklinks

struct ThunderstormQuicklinksPage: View {
    @ObservedObject private var store = ThunderstormQuicklinkStore.shared
    @State private var message: String?

    var body: some View {
        Section {
            if store.quicklinks.isEmpty {
                Text("No quicklinks yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.sorted) { quicklink in
                DropletPageRow(
                    title: quicklink.name.isEmpty ? String(localized: "New quicklink") : quicklink.name,
                    subtitle: quicklink.isActive ? quicklink.link : String(localized: "Off"),
                    value: quicklink.keyword.isEmpty ? nil : quicklink.keyword,
                    page: ThunderstormSettingsPages.quicklinkPage(quicklink.id),
                    pageTitle: quicklink.name.isEmpty ? String(localized: "New quicklink") : quicklink.name
                )
            }
        } header: {
            settingsSectionNote("Open a site, a search or a folder by its name or keyword.")
        } footer: {
            settingsFooterButtonBar {
                if let message {
                    Text(verbatim: message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } buttons: {
                Button(String(localized: "Import…")) {
                    message = ThunderstormLibraryTransfer.importQuicklinks(inLauncher: false)
                }
                Button(String(localized: "Export…")) {
                    message = ThunderstormLibraryTransfer.exportQuicklinks(inLauncher: false)
                }
                .disabled(store.quicklinks.isEmpty)
                Button(String(localized: "Add quicklink…")) {
                    let quicklink = ThunderstormQuicklink(name: "", link: "")
                    store.save(quicklink)
                    BuiltInDropletSettingsPages.open(
                        .thunderstorm,
                        page: ThunderstormSettingsPages.quicklinkPage(quicklink.id),
                        title: String(localized: "New quicklink")
                    )
                }
            }
        }
    }
}

/// One quicklink, edited in place. What is typed stays on the page and is
/// saved on Return, when a field is left, a moment after typing stops and
/// when the page goes, never once per keystroke (each save rewrites the
/// library and tells every part of the launcher).
struct ThunderstormQuicklinkPage: View {
    let id: UUID
    @ObservedObject private var store = ThunderstormQuicklinkStore.shared
    /// The text fields as typed.
    @State private var draft: Draft
    /// The text fields as the library last held them.
    @State private var saved: Draft
    @State private var work = ThunderstormSettingsPageWork()
    @State private var appChoices: [ThunderstormQuicklinkApps.Choice]
    @FocusState private var focused: Field?

    private enum Field: Hashable {
        case name, link, keyword
    }

    private struct Draft: Equatable {
        var name = ""
        var link = ""
        var keyword = ""

        init() {}

        init(_ quicklink: ThunderstormQuicklink) {
            name = quicklink.name
            link = quicklink.link
            keyword = quicklink.keyword
        }

        func applied(to quicklink: ThunderstormQuicklink) -> ThunderstormQuicklink {
            var edited = quicklink
            edited.name = name
            edited.link = link
            edited.keyword = keyword
            return edited
        }

        /// What is typed here over `stored`, a newer copy from elsewhere:
        /// a field typed in since `saved` keeps what was typed, every other
        /// one takes the new value, so a save never puts an old one back.
        func merged(onto stored: Draft, since saved: Draft) -> Draft {
            var merged = stored
            if name != saved.name { merged.name = name }
            if link != saved.link { merged.link = link }
            if keyword != saved.keyword { merged.keyword = keyword }
            return merged
        }
    }

    init(id: UUID) {
        self.id = id
        let quicklink = ThunderstormQuicklinkStore.shared.quicklink(id: id)
        let draft = quicklink.map { Draft($0) } ?? Draft()
        _draft = State(initialValue: draft)
        _saved = State(initialValue: draft)
        // The app it opens with is listed at once, so the picker never holds
        // a choice it does not show while the rest are worked out.
        _appChoices = State(initialValue: ThunderstormQuicklinkApps.placeholderChoices(current: quicklink?.preferredAppBundleID))
    }

    var body: some View {
        if let quicklink = store.quicklink(id: id) {
            Section {
                TextField(String(localized: "Name"), text: $draft.name, prompt: Text(verbatim: "Wikipedia"))
                    .focused($focused, equals: .name)
                    .onSubmit { save() }
                    // The page's own hooks ride its first row, which is
                    // always there.
                    .onAppear { refreshApps(link: quicklink.link, current: quicklink.preferredAppBundleID) }
                    .onChange(of: draft) { _, _ in scheduleSave() }
                    .onChange(of: focused) { old, new in
                        if old != nil, old != new { save() }
                    }
                    .onChange(of: quicklink) { _, current in follow(current) }
                    .onChange(of: id) { _, _ in reload() }
                    .onDisappear {
                        save()
                        // A quicklink that was added and never filled in is not kept.
                        dropIfEmpty()
                    }
                TextField(String(localized: "Link"), text: $draft.link, prompt: Text(verbatim: "https://en.wikipedia.org/wiki/Special:Search?search={argument}"))
                    .focused($focused, equals: .link)
                    .onSubmit { save() }
                TextField(String(localized: "Keyword"), text: $draft.keyword, prompt: Text(verbatim: "wiki"))
                    .focused($focused, equals: .keyword)
                    .onSubmit { save() }
            } footer: {
                settingsSectionNote("Type the keyword or the name in Vela, then what goes in {argument}.")
            }
            if !draft.link.isEmpty {
                ThunderstormSettingsPreviewSection(
                    rendering: ThunderstormPlaceholders.preview(
                        draft.link,
                        target: ThunderstormQuicklinkOpener.kind(of: draft.link) == .path ? .text : .link
                    )
                )
            }
            Section {
                Picker(String(localized: "Open with"), selection: openWith(in: quicklink)) {
                    Text("Default app").tag("")
                    ForEach(appChoices, id: \.bundleID) { choice in
                        Text(verbatim: choice.name).tag(choice.bundleID)
                    }
                    Divider()
                    Text("Other…").tag(Self.otherTag)
                }
                Picker(String(localized: "Icon"), selection: icon(in: quicklink)) {
                    Text("Automatic").tag("")
                    Divider()
                    ForEach(ThunderstormQuicklinkSymbols.all, id: \.self) { symbol in
                        Label {
                            Text(verbatim: symbol)
                        } icon: {
                            Image(systemName: symbol)
                        }
                        .tag(symbol)
                    }
                }
                if ThunderstormQuicklinkOpener.usesSelection(quicklink) {
                    Picker(String(localized: "When nothing is selected"), selection: field(\.selectionFallback, in: quicklink)) {
                        Text("Ask").tag(ThunderstormQuicklink.SelectionFallback.ask)
                        Text("Use copied text").tag(ThunderstormQuicklink.SelectionFallback.clipboard)
                    }
                }
            }
            Section {
                Toggle(isOn: pinned(in: quicklink)) {
                    Text("Pin to the top of quicklinks")
                    Text("Listed first in Search Quicklinks.")
                }
                Toggle(isOn: Binding(
                    get: { store.isShownInSearch(id) },
                    set: { store.setShownInSearch($0, for: id) }
                )) {
                    Text("Show in search")
                    Text("Its keyword and hotkey work either way.")
                }
                Toggle(isOn: field(\.isActive, in: quicklink)) {
                    Text("Enabled")
                    Text("Off keeps it here, out of search and with its hotkey idle.")
                }
                Toggle(isOn: field(\.isFallback, in: quicklink)) {
                    Text("Offer as a fallback search")
                    Text("Listed under every search that finds nothing better.")
                }
                .disabled(ThunderstormQuicklinkOpener.arguments(for: quicklink).isEmpty)
            }
            Section {
            } footer: {
                ThunderstormFooterButton(title: String(localized: "Delete quicklink"), role: .destructive) {
                    ThunderstormLibraryActions.confirmDeleteQuicklink(id) {
                        BuiltInDropletSettingsPages.goBack(from: .thunderstorm)
                    }
                }
            }
        }
    }

    private static let otherTag = "\u{0}other"

    // MARK: Saving what is typed

    /// Typing stopped for a moment: saved then.
    private func scheduleSave() {
        work.cancelSave()
        guard draft != saved else { return }
        work.save = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            save()
        }
    }

    /// Writes what is typed into the quicklink as the library holds it now,
    /// so a switch flipped meanwhile is kept. Its apps for "Open with" are
    /// worked out again once the link has settled.
    private func save() {
        work.cancelSave()
        guard draft != saved, let quicklink = store.quicklink(id: id) else { return }
        let edited = draft.applied(to: quicklink)
        saved = draft
        if edited != quicklink { store.save(edited) }
        refreshApps(link: edited.link, current: edited.preferredAppBundleID)
    }

    /// The library changed (the launcher's editor, a backup): the fields
    /// follow, each one but what is typed here and still waiting to be
    /// saved, and "Open with" follows the link.
    private func follow(_ quicklink: ThunderstormQuicklink) {
        let stored = Draft(quicklink)
        guard stored != saved else { return }
        draft = draft.merged(onto: stored, since: saved)
        saved = stored
        refreshApps(link: quicklink.link, current: quicklink.preferredAppBundleID)
    }

    /// Another quicklink in the same place: its own fields, and its own apps
    /// for "Open with".
    private func reload() {
        work.cancelSave()
        let quicklink = store.quicklink(id: id)
        let current = quicklink.map { Draft($0) } ?? Draft()
        draft = current
        saved = current
        work.appsLink = nil
        appChoices = ThunderstormQuicklinkApps.placeholderChoices(current: quicklink?.preferredAppBundleID)
        if let quicklink {
            refreshApps(link: quicklink.link, current: quicklink.preferredAppBundleID)
        }
    }

    // MARK: The rest, saved as it is changed

    /// A binding that outlives its quicklink: Delete removes it while the
    /// page's fields are still mounted, and SwiftUI reads every binding once
    /// more on the way out, so the getter falls back to the last copy drawn.
    private func field<Value>(_ keyPath: WritableKeyPath<ThunderstormQuicklink, Value>, in drawn: ThunderstormQuicklink) -> Binding<Value> {
        Binding(
            get: { (store.quicklink(id: id) ?? drawn)[keyPath: keyPath] },
            set: { value in
                guard var quicklink = store.quicklink(id: id) else { return }
                quicklink[keyPath: keyPath] = value
                store.save(quicklink)
            }
        )
    }

    private func openWith(in drawn: ThunderstormQuicklink) -> Binding<String> {
        Binding(
            get: { (store.quicklink(id: id) ?? drawn).preferredAppBundleID ?? "" },
            set: { value in
                guard var quicklink = store.quicklink(id: id) else { return }
                if value == Self.otherTag {
                    guard let chosen = ThunderstormQuicklinkApps.chooseApp(inLauncher: false) else { return }
                    appChoices = ThunderstormQuicklinkApps.including(chosen, in: appChoices)
                    quicklink.preferredAppBundleID = chosen
                    store.save(quicklink)
                } else {
                    quicklink.preferredAppBundleID = value.isEmpty ? nil : value
                    store.save(quicklink)
                }
            }
        )
    }

    private func icon(in drawn: ThunderstormQuicklink) -> Binding<String> {
        Binding(
            get: { (store.quicklink(id: id) ?? drawn).symbolName ?? "" },
            set: { value in
                guard var quicklink = store.quicklink(id: id) else { return }
                quicklink.symbolName = value.isEmpty ? nil : value
                store.save(quicklink)
            }
        )
    }

    private func pinned(in drawn: ThunderstormQuicklink) -> Binding<Bool> {
        Binding(
            get: { (store.quicklink(id: id) ?? drawn).isPinned },
            set: { store.setPinned($0, for: id) }
        )
    }

    /// The apps that open the link, off the main thread, once per link.
    private func refreshApps(link: String, current: String?) {
        guard link != work.appsLink else { return }
        work.appsLink = link
        work.apps?.cancel()
        work.apps = Task { @MainActor in
            var choices = await ThunderstormQuicklinkApps.choices(for: link, current: current)
            guard !Task.isCancelled else { return }
            // An app picked with Other… while these were worked out stays
            // listed, so the picker never holds a choice it does not show.
            if let chosen = store.quicklink(id: id)?.preferredAppBundleID {
                choices = ThunderstormQuicklinkApps.including(chosen, in: choices)
            }
            appChoices = choices
        }
    }

    private func dropIfEmpty() {
        guard let quicklink = store.quicklink(id: id),
              quicklink.name.trimmingCharacters(in: .whitespaces).isEmpty,
              quicklink.link.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        store.delete(id)
    }
}

// MARK: - Snippets

struct ThunderstormSnippetsPage: View {
    @ObservedObject private var store = ThunderstormSnippetStore.shared
    @ObservedObject private var expander = ThunderstormSnippetExpander.shared
    @State private var message: String?
    @State private var folderMessage: String?
    /// A move into or out of a snippets folder is under way.
    @State private var isMovingFolder = false

    var body: some View {
        Section {
            DropletToggleRow(
                title: String(localized: "Expand keywords as you type"),
                subtitle: String(localized: "Typing a snippet's keyword in any app replaces it with the snippet."),
                localizesTitle: false,
                localizesInfoTip: false,
                isOn: Binding(
                    get: { store.isExpansionEnabled },
                    set: { store.isExpansionEnabled = $0 }
                )
            )
            .settingsSearchAnchor("droplet-thunderstorm-snippet-expansion")
            DropletControlRow(
                title: String(localized: "Status"),
                localizesTitle: false,
                localizesInfoTip: false
            ) {
                HStack(spacing: 8) {
                    Text(verbatim: statusTitle)
                        .foregroundStyle(.secondary)
                    if expander.status == .needsPermission {
                        Button(String(localized: "Open Input Monitoring")) {
                            expander.requestKeyboardAccess()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            DropletToggleRow(
                title: String(localized: "Wait for a space or punctuation"),
                subtitle: String(localized: "Expands once a space, Return or punctuation follows the keyword."),
                localizesTitle: false,
                localizesInfoTip: false,
                isOn: Binding(
                    get: { store.expandsAfterDelimiter },
                    set: { store.expandsAfterDelimiter = $0 }
                )
            )
            .disabled(!store.isExpansionEnabled)
            .settingsSearchAnchor("droplet-thunderstorm-snippet-delimiter")
            DropletToggleRow(
                title: String(localized: "Match the keyword's capitals"),
                subtitle: String(localized: "A keyword typed with a capital capitalizes the snippet."),
                localizesTitle: false,
                localizesInfoTip: false,
                isOn: Binding(
                    get: { store.matchesKeywordCase },
                    set: { store.matchesKeywordCase = $0 }
                )
            )
            .disabled(!store.isExpansionEnabled)
        } header: {
            // The lifecycle hooks ride the header: it is one view and always
            // there. Coming back from System Settings is when a grant lands.
            settingsSectionNote("Text you paste from Vela or expand anywhere by keyword.")
                .onAppear { expander.retryIfRefused() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    expander.retryIfRefused()
                }
        } footer: {
            settingsSectionNote("Never in password fields or Allie's own search.")
        }

        Section {
            LabeledContent {
                HStack(spacing: 8) {
                    if isMovingFolder {
                        ProgressView()
                            .controlSize(.small)
                    }
                    if let folder = store.folderURL {
                        Button(String(localized: "Show")) { NSWorkspace.shared.open(folder) }
                        Button(String(localized: "Stop using")) { moveFolder(to: nil) }
                            .disabled(isMovingFolder)
                    }
                    Button(String(localized: "Choose…")) {
                        if let url = ThunderstormFoldersPage.chooseFolder() {
                            moveFolder(to: url)
                        }
                    }
                    .disabled(isMovingFolder)
                }
            } label: {
                Text("Snippets folder")
                if store.isFolderUnavailable {
                    Text("The folder cannot be reached; nothing is saved until it is back.")
                } else if let folderMessage {
                    Text(verbatim: folderMessage)
                } else {
                    Text(verbatim: store.folderURL?.lastPathComponent ?? String(localized: "None"))
                }
            }
            .settingsSearchAnchor("droplet-thunderstorm-snippets-folder")
        } header: {
            settingsSectionNote("Keep each snippet as a Markdown file, to sync with iCloud Drive or Git.")
        }

        Section {
            if store.snippets.isEmpty {
                Text("No snippets yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.sorted) { snippet in
                DropletPageRow(
                    title: snippet.name.isEmpty ? String(localized: "New snippet") : snippet.name,
                    subtitle: snippet.isEnabled
                        ? (snippet.text.isEmpty ? nil : String(snippet.text.prefix(120)))
                        : String(localized: "Off"),
                    value: snippet.keyword.isEmpty ? nil : snippet.keyword,
                    page: ThunderstormSettingsPages.snippetPage(snippet.id),
                    pageTitle: snippet.name.isEmpty ? String(localized: "New snippet") : snippet.name
                )
            }
        } footer: {
            settingsFooterButtonBar {
                if let message {
                    Text(verbatim: message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } buttons: {
                Button(String(localized: "Import…")) {
                    message = ThunderstormLibraryTransfer.importSnippets(inLauncher: false)
                }
                Button(String(localized: "Export…")) {
                    message = ThunderstormLibraryTransfer.exportSnippets(inLauncher: false)
                }
                .disabled(store.snippets.isEmpty)
                Button(String(localized: "Add snippet…")) {
                    let snippet = ThunderstormSnippet(name: "", text: "")
                    store.save(snippet)
                    BuiltInDropletSettingsPages.open(
                        .thunderstorm,
                        page: ThunderstormSettingsPages.snippetPage(snippet.id),
                        title: String(localized: "New snippet")
                    )
                }
            }
        }
    }

    private var statusTitle: String {
        switch expander.status {
        case .off: return String(localized: "Off")
        case .needsPermission: return String(localized: "Needs permission")
        case .active: return String(localized: "Active")
        }
    }

    /// Moves the snippets into `url`, or back into the library for nil. The
    /// folder is read off the main thread, which can take a while for one
    /// in iCloud Drive: one move at a time, with the spinner up meanwhile.
    private func moveFolder(to url: URL?) {
        guard !isMovingFolder else { return }
        isMovingFolder = true
        Task { @MainActor in
            folderMessage = await store.useFolder(url)
            isMovingFolder = false
        }
    }
}

/// One snippet, edited in place. What is typed stays on the page and is
/// saved on Return, when a field is left, a moment after typing stops and
/// when the page goes, never once per keystroke (each save wrote the library
/// or scheduled a file, told the launcher and restarted keyword expansion).
struct ThunderstormSnippetPage: View {
    let id: UUID
    @ObservedObject private var store = ThunderstormSnippetStore.shared
    /// The text fields as typed.
    @State private var draft: Draft
    /// The text fields as the library last held them.
    @State private var saved: Draft
    @State private var work = ThunderstormSettingsPageWork()
    @FocusState private var focused: Field?

    private enum Field: Hashable {
        case name, keyword
    }

    private struct Draft: Equatable {
        var name = ""
        var keyword = ""
        var text = ""

        init() {}

        init(_ snippet: ThunderstormSnippet) {
            name = snippet.name
            keyword = snippet.keyword
            text = snippet.text
        }

        func applied(to snippet: ThunderstormSnippet) -> ThunderstormSnippet {
            var edited = snippet
            edited.name = name
            edited.keyword = keyword
            edited.text = text
            return edited
        }

        /// What is typed here over `stored`, a newer copy from elsewhere:
        /// a field typed in since `saved` keeps what was typed, every other
        /// one takes the new value, so a save never puts an old one back.
        func merged(onto stored: Draft, since saved: Draft) -> Draft {
            var merged = stored
            if name != saved.name { merged.name = name }
            if keyword != saved.keyword { merged.keyword = keyword }
            if text != saved.text { merged.text = text }
            return merged
        }
    }

    init(id: UUID) {
        self.id = id
        let draft = ThunderstormSnippetStore.shared.snippet(id: id).map { Draft($0) } ?? Draft()
        _draft = State(initialValue: draft)
        _saved = State(initialValue: draft)
    }

    var body: some View {
        if let snippet = store.snippet(id: id) {
            let isReadOnly = store.isReadOnly(id)
            Section {
                TextField(String(localized: "Name"), text: $draft.name, prompt: Text(verbatim: "Address"))
                    .focused($focused, equals: .name)
                    .onSubmit { save() }
                    // The page's own hooks ride its first row, which is
                    // always there.
                    .onChange(of: draft) { _, _ in scheduleSave() }
                    .onChange(of: focused) { old, new in
                        if old != nil, old != new { save() }
                    }
                    .onChange(of: snippet) { _, current in follow(current) }
                    .onChange(of: id) { _, _ in reload() }
                    .onDisappear {
                        save()
                        dropIfEmpty()
                    }
                TextField(String(localized: "Keyword"), text: $draft.keyword, prompt: Text(verbatim: ";addr"))
                    .focused($focused, equals: .keyword)
                    .onSubmit { save() }
            } footer: {
                // The fields also wait, briefly and without a note, while the
                // snippets folder is first read; an unreadable file says why.
                if store.isUnreadable(id) {
                    Text("Its file could not be read, so it cannot be changed.")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                } else if let problem = keywordProblem(keyword: draft.keyword) {
                    Text(verbatim: problem)
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
            }
            .disabled(isReadOnly)
            Section {
                // A text view of its own: Return starts a new line and Tab
                // types a tab, where a text field ended editing on Return.
                ThunderstormPlainTextEditor(
                    text: $draft.text,
                    placeholder: String(localized: "The text to paste"),
                    isEditable: !isReadOnly,
                    accessibilityLabel: String(localized: "Text"),
                    onEndEditing: { save() }
                )
                .frame(height: 140)
            } header: {
                settingsSectionHeader("Text")
            } footer: {
                settingsSectionNote("Placeholders: {argument}, {clipboard}, {date}, {cursor}, {snippet name=\"…\"}.")
            }
            if !draft.text.isEmpty {
                ThunderstormSettingsPreviewSection(
                    rendering: ThunderstormPlaceholders.preview(draft.text),
                    caption: String(localized: "\(draft.text.count) characters")
                )
            }
            Section {
                Picker(String(localized: "Format"), selection: field(\.format, in: snippet)) {
                    Text("Plain text").tag(ThunderstormSnippet.Format.plain)
                    Text("Markdown").tag(ThunderstormSnippet.Format.markdown)
                }
                Toggle(isOn: field(\.confirmsBeforeInserting, in: snippet)) {
                    Text("Confirm before inserting")
                    Text("Its keyword asks before it is replaced.")
                }
                Toggle(isOn: Binding(
                    get: { store.snippet(id: id)?.isPinned ?? snippet.isPinned },
                    set: { store.setPinned($0, for: id) }
                )) {
                    Text("Pin to the top of snippets")
                    Text("Listed first in Search Snippets.")
                }
                Toggle(isOn: Binding(
                    get: { store.isShownInSearch(id) },
                    set: { store.setShownInSearch($0, for: id) }
                )) {
                    Text("Show in search")
                    Text("Its keyword and hotkey work either way.")
                }
                Toggle(isOn: field(\.isEnabled, in: snippet)) {
                    Text("Enabled")
                    Text("Off keeps it here, never expanded and out of search.")
                }
            }
            .disabled(isReadOnly)
            if let file = store.fileURL(of: id) {
                Section {
                    LabeledContent {
                        Button(String(localized: "Show in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([file])
                        }
                    } label: {
                        Text("File")
                        Text(verbatim: file.lastPathComponent)
                    }
                }
            }
            Section {
            } footer: {
                ThunderstormFooterButton(title: String(localized: "Delete snippet"), role: .destructive) {
                    ThunderstormLibraryActions.confirmDeleteSnippet(id) {
                        BuiltInDropletSettingsPages.goBack(from: .thunderstorm)
                    }
                }
            }
        }
    }

    // MARK: Saving what is typed

    /// Typing stopped for a moment: saved then.
    private func scheduleSave() {
        work.cancelSave()
        guard draft != saved else { return }
        work.save = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            save()
        }
    }

    /// Writes what is typed into the snippet as the library holds it now,
    /// so a switch flipped meanwhile is kept.
    private func save() {
        work.cancelSave()
        guard draft != saved, !store.isReadOnly(id), let snippet = store.snippet(id: id) else { return }
        let edited = draft.applied(to: snippet)
        saved = draft
        if edited != snippet { store.save(edited) }
    }

    /// The library changed (the launcher's editor, the snippets folder):
    /// the fields follow, each one but what is typed here and still waiting
    /// to be saved.
    private func follow(_ snippet: ThunderstormSnippet) {
        let stored = Draft(snippet)
        guard stored != saved else { return }
        draft = draft.merged(onto: stored, since: saved)
        saved = stored
    }

    /// Another snippet in the same place: its own fields.
    private func reload() {
        work.cancelSave()
        let current = store.snippet(id: id).map { Draft($0) } ?? Draft()
        draft = current
        saved = current
    }

    // MARK: The rest, saved as it is changed

    private func field<Value>(_ keyPath: WritableKeyPath<ThunderstormSnippet, Value>, in drawn: ThunderstormSnippet) -> Binding<Value> {
        Binding(
            get: { (store.snippet(id: id) ?? drawn)[keyPath: keyPath] },
            set: { value in
                guard var snippet = store.snippet(id: id) else { return }
                snippet[keyPath: keyPath] = value
                store.save(snippet)
            }
        )
    }

    /// A keyword another snippet already has, said under the field (the
    /// page saves as it goes, so it warns rather than refuses).
    private func keywordProblem(keyword typed: String) -> String? {
        let keyword = typed.lowercased()
        guard !keyword.isEmpty else { return nil }
        if keyword.count < 2 {
            return String(localized: "A keyword needs at least two characters.")
        }
        if let owner = store.snippets.first(where: { $0.id != id && $0.normalizedKeyword == keyword }) {
            return String(localized: "“\(typed)” is already the keyword of “\(owner.name)”.")
        }
        return nil
    }

    /// A snippet that was added and never filled in is not kept.
    private func dropIfEmpty() {
        guard let snippet = store.snippet(id: id),
              snippet.name.trimmingCharacters(in: .whitespaces).isEmpty,
              snippet.text.isEmpty else { return }
        store.delete(id)
    }
}

// MARK: - Pieces

/// The filled-in result with sample values, and what is wrong, as a
/// Settings section.
private struct ThunderstormSettingsPreviewSection: View {
    let rendering: ThunderstormPlaceholderRendering
    var caption: String? = nil

    var body: some View {
        Section {
            LabeledContent {
                Text(verbatim: rendering.text.isEmpty ? " " : rendering.text)
                    .foregroundStyle(.secondary)
                    .lineLimit(6)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            } label: {
                Text("Preview")
                if let caption {
                    Text(verbatim: caption)
                }
            }
            ForEach(rendering.issues, id: \.self) { issue in
                Label {
                    Text(verbatim: issue.message)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        }
    }
}

/// What a Settings page keeps under way between its updates: the save that
/// waits for typing to stop and the "Open with" lookup. Held by reference,
/// so starting a timer on each keystroke is not a change of the page that
/// SwiftUI draws it again for.
final class ThunderstormSettingsPageWork {
    var save: Task<Void, Never>?
    var apps: Task<Void, Never>?
    /// The link `apps` was started for.
    var appsLink: String?

    func cancelSave() {
        save?.cancel()
        save = nil
    }
}

/// A multi-line text row for Settings: AppKit's own text view (the one a
/// SwiftUI text editor wraps) in the system's bordered box, its focus ring
/// included, where Return starts a new line and Tab types a tab. Smart
/// quotes, dashes, text replacement and autocorrection are off, so a
/// placeholder's `name="…"` or a command's quoting stays exactly as typed;
/// a curly quote would break either. `placeholder` shows while it is empty.
struct ThunderstormPlainTextEditor: View {
    @Binding var text: String
    var placeholder: String?
    var isMonospaced = false
    var isEditable = true
    let accessibilityLabel: String
    /// The text view gave up the keyboard.
    var onEndEditing: () -> Void = {}

    var body: some View {
        ThunderstormPlainTextView(
            text: $text,
            placeholder: placeholder,
            isMonospaced: isMonospaced,
            isEditable: isEditable,
            accessibilityLabel: accessibilityLabel,
            onEndEditing: onEndEditing
        )
        .overlay(alignment: .topLeading) {
            if let placeholder, text.isEmpty {
                // Where the text view starts its first line: inside the
                // border, after its inset and AppKit's line padding.
                Text(verbatim: placeholder)
                    .font(.system(size: NSFont.systemFontSize, design: isMonospaced ? Font.Design.monospaced : Font.Design.default))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .padding(.top, ThunderstormPlainTextView.borderWidth + ThunderstormPlainTextView.textInset.height)
                    .padding(.leading, ThunderstormPlainTextView.borderWidth + ThunderstormPlainTextView.textInset.width
                        + ThunderstormPlainTextView.lineFragmentPadding)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// The text view itself. Built with `scrollableTextView()`, whose text view
/// owns its own TextKit stack.
private struct ThunderstormPlainTextView: NSViewRepresentable {
    /// The bezel border's width, the text's inset inside it, and AppKit's
    /// own padding at each end of a line (its default), where the placeholder
    /// lines up with the text.
    static let borderWidth: CGFloat = 1
    static let textInset = NSSize(width: 0, height: 4)
    static let lineFragmentPadding: CGFloat = 5

    @Binding var text: String
    let placeholder: String?
    let isMonospaced: Bool
    let isEditable: Bool
    let accessibilityLabel: String
    let onEndEditing: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        // The system's own text box: its bezel border and text background,
        // and the focus ring AppKit draws around it while it is typed in.
        scrollView.borderType = .bezelBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        if let textView = scrollView.documentView as? NSTextView {
            textView.delegate = context.coordinator
            textView.drawsBackground = true
            textView.backgroundColor = .textBackgroundColor
            textView.isRichText = false
            textView.importsGraphics = false
            textView.allowsUndo = true
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.isAutomaticDashSubstitutionEnabled = false
            textView.isAutomaticTextReplacementEnabled = false
            textView.isAutomaticSpellingCorrectionEnabled = false
            textView.isAutomaticLinkDetectionEnabled = false
            textView.isAutomaticDataDetectionEnabled = false
            textView.smartInsertDeleteEnabled = false
            textView.isContinuousSpellCheckingEnabled = !isMonospaced
            textView.textContainerInset = Self.textInset
            textView.textContainer?.lineFragmentPadding = Self.lineFragmentPadding
            textView.font = font
            textView.textColor = .labelColor
            textView.isEditable = isEditable
            textView.string = text
            textView.setAccessibilityLabel(accessibilityLabel)
            textView.setAccessibilityPlaceholderValue(placeholder)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        // Only a change from elsewhere: typing already left the two equal.
        // Never in the middle of an input method's composition (or a dead
        // key's accent), which a reset would throw away.
        if textView.string != text, !textView.hasMarkedText() {
            textView.string = text
        }
        if textView.isEditable != isEditable {
            textView.isEditable = isEditable
        }
    }

    /// Answered here, so SwiftUI never measures the scroll view through Auto
    /// Layout (`DroppyPlatformViewSizing`): the row's frame sets the size.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        DroppyPlatformViewSizing.fill(proposal, ideal: CGSize(width: 320, height: 120))
    }

    private var font: NSFont {
        let size = NSFont.systemFontSize
        return isMonospaced
            ? .monospacedSystemFont(ofSize: size, weight: .regular)
            : .systemFont(ofSize: size)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ThunderstormPlainTextView

        init(parent: ThunderstormPlainTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.onEndEditing()
        }
    }
}
