import DroppyKit
//
//  ThunderstormQuickActionsSettingsPage.swift
//  Droppy
//
//  Settings, Thunderstorm, AI quick actions: a category page of
//  Thunderstorm's droplet page (`ThunderstormSettingsPages`), so a native
//  Form of sections. While AI is off it offers AI's own switch and nothing
//  else; once AI is on: the model quick actions use, the built-in actions
//  (each on a page of its own: what its result does, its model and
//  reasoning effort, its alias), the user's own actions (each edited on a
//  page of its own), the translation languages, and a link to the
//  Shortcuts page, where every action can have a hotkey.
//
//  Pages: "aiQuickActions" (this one), "aiQuickAction.builtIn:<id>",
//  "aiQuickAction:<uuid>".
//

import AppKit
import SwiftUI

struct ThunderstormQuickActionsSettingsPage: View {
    nonisolated static let categoryID = "aiQuickActions"
    nonisolated static let builtInPagePrefix = "aiQuickAction.builtIn:"
    nonisolated static let customPagePrefix = "aiQuickAction:"

    // Settings search anchors (literal on their rows, as settings search
    // reads them): "droplet-thunderstorm-ai-quick-actions",
    // "droplet-thunderstorm-ai-custom-actions",
    // "droplet-thunderstorm-ai-translation".

    /// The page for a Thunderstorm page id this file owns.
    @MainActor
    static func page(id: String) -> AnyView? {
        if id == categoryID { return AnyView(ThunderstormQuickActionsSettingsPage()) }
        if id.hasPrefix(builtInPagePrefix),
           let builtIn = ThunderstormQuickActionBuiltIn(rawValue: String(id.dropFirst(builtInPagePrefix.count))) {
            return AnyView(ThunderstormBuiltInQuickActionPage(builtIn: builtIn))
        }
        if id.hasPrefix(customPagePrefix), let uuid = UUID(uuidString: String(id.dropFirst(customPagePrefix.count))) {
            return AnyView(ThunderstormCustomQuickActionPage(id: uuid))
        }
        return nil
    }

    /// Opens this page in Settings, closing the launcher first.
    @MainActor
    static func open() {
        if ThunderstormWindowController.shared.isVisible {
            ThunderstormWindowController.shared.close()
        }
        AppDelegate.openVelaSettingsPage(pageID: categoryID, title: String(localized: "AI quick actions"))
    }

    @ObservedObject private var ai = ThunderstormAISettings.shared
    @ObservedObject private var store = ThunderstormQuickActionStore.shared
    @ObservedObject private var translation = ThunderstormTranslationSettings.shared
    @State private var languages: [Locale.Language] = ThunderstormTranslation.commonIdentifiers.map { Locale.Language(identifier: $0) }

    var body: some View {
        Group {
            if ai.isEnabled {
                modelSection
                builtInSection
                customSection
                translationSection
                shortcutsSection
            } else {
                DropletSettingsCard {
                    DropletToggleRow(
                        title: String(localized: "Turn on AI"),
                        subtitle: String(localized: "Quick actions use your AI model, so they wait until AI is on."),
                        localizesTitle: false,
                        localizesInfoTip: false,
                        isOn: Binding(get: { ai.isEnabled }, set: { ai.requestEnabled($0) })
                    )
                    .settingsSearchAnchor("droplet-thunderstorm-ai-quick-actions-turn-on")
                }
            }
        }
    }

    // MARK: Model

    private var modelSection: some View {
        DropletSettingsSection {
            settingsSectionHeader("Model")
        } content: {
            DropletSettingsCard {
                ThunderstormAIModelPickerRow(
                    title: String(localized: "Model for quick actions"),
                    subtitle: String(localized: "Used unless an action names its own."),
                    automaticTitle: String(localized: "Same as default"),
                    selection: $store.quickActionsModelKey,
                    groupPosition: .only
                )
                .settingsSearchAnchor("droplet-thunderstorm-ai-quick-actions")
            }
        }
    }

    // MARK: Built-in actions

    private var builtInSection: some View {
        Section {
            ForEach(ThunderstormQuickActionBuiltIn.allCases, id: \.self) { builtIn in
                DropletPageRow(
                    title: builtIn.settingsTitle,
                    subtitle: Self.builtInSubtitle(builtIn, store: store),
                    value: Self.modelName(store.preferences(for: builtIn).modelKey),
                    page: Self.builtInPagePrefix + builtIn.rawValue,
                    pageTitle: builtIn.settingsTitle
                )
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Built-in actions")
                settingsSectionNote("Select text in any app, then run one from Vela or its hotkey.")
            }
        }
    }

    @MainActor
    static func builtInSubtitle(_ builtIn: ThunderstormQuickActionBuiltIn, store: ThunderstormQuickActionStore) -> String {
        if builtIn == .translate {
            return ThunderstormTranslation.hasOnDeviceTranslation
                ? String(localized: "On this Mac first, with a preview.")
                : String(localized: "With your model, with a preview.")
        }
        return store.output(for: builtIn).settingsTitle
    }

    /// A chosen model's name for a row's value, or nothing for automatic.
    @MainActor
    static func modelName(_ key: String) -> String? {
        guard !key.isEmpty else { return nil }
        return ThunderstormAI.model(forKey: key)?.name ?? String(localized: "Unavailable")
    }

    // MARK: Your actions

    private var customSection: some View {
        Section {
            if store.customActions.isEmpty {
                Text("No actions of your own yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.customActions) { action in
                DropletPageRow(
                    title: action.displayName,
                    subtitle: action.output.settingsTitle,
                    value: Self.modelName(action.modelKey),
                    page: Self.customPagePrefix + action.id.uuidString,
                    pageTitle: action.displayName
                )
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Your actions")
                settingsSectionNote("Your own instructions for the text you select.")
            }
            .settingsSearchAnchor("droplet-thunderstorm-ai-custom-actions")
        } footer: {
            settingsFooterButtonBar {
                Button(String(localized: "Add action…")) {
                    let action = ThunderstormCustomQuickAction()
                    store.save(action)
                    BuiltInDropletSettingsPages.open(
                        .thunderstorm,
                        page: Self.customPagePrefix + action.id.uuidString,
                        title: String(localized: "New action")
                    )
                }
            }
        }
    }

    // MARK: Translation

    private var translationSection: some View {
        Section {
            Picker(selection: $translation.targetIdentifier) {
                Text(verbatim: String(localized: "This Mac's language (\(ThunderstormTranslation.displayName(ThunderstormTranslation.macLanguage)))"))
                    .tag("")
                Divider()
                ForEach(Self.options(languages, including: translation.targetIdentifier), id: \.minimalIdentifier) { language in
                    Text(verbatim: ThunderstormTranslation.displayName(language)).tag(language.minimalIdentifier)
                }
            } label: {
                Text("Translate into")
            }
            .settingsSearchAnchor("droplet-thunderstorm-ai-translation")
            Picker(selection: $translation.secondLanguageIdentifier) {
                Text("Automatic").tag("")
                Divider()
                ForEach(Self.options(languages, including: translation.secondLanguageIdentifier), id: \.minimalIdentifier) { language in
                    Text(verbatim: ThunderstormTranslation.displayName(language)).tag(language.minimalIdentifier)
                }
            } label: {
                Text("Text already in that language")
                Text("Goes into this one instead.")
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Translation")
                if ThunderstormTranslation.hasOnDeviceTranslation {
                    settingsSectionNote("Translated on this Mac; your model helps with other languages.")
                } else {
                    settingsSectionNote("Translated by your model; macOS 15 translates on this Mac.")
                }
            }
        } footer: {
            settingsFooterButtonBar {
                Button(String(localized: "Open translator")) {
                    ThunderstormTranslatorScreen.open()
                }
            }
        }
        .task {
            languages = await ThunderstormTranslation.languages()
        }
    }

    /// The list, with a stored language it does not hold, so the picker
    /// never shows a blank.
    static func options(_ languages: [Locale.Language], including identifier: String) -> [Locale.Language] {
        guard !identifier.isEmpty, !languages.contains(where: { $0.minimalIdentifier == identifier }) else { return languages }
        return languages + [Locale.Language(identifier: identifier)]
    }

    // MARK: Shortcuts

    private var shortcutsSection: some View {
        DropletSettingsCard {
            ShortcutsSettingsLinkRow(
                sectionID: ThunderstormHotkeyCatalog.sectionID,
                entryID: ThunderstormHotkeyCatalog.anchorID(
                    forEntryID: ThunderstormEntryID.command(ThunderstormQuickActionBuiltIn.fixGrammar.commandID)
                ),
                subtitle: String(localized: "Give any quick action a hotkey of its own.")
            )
        }
    }
}

// MARK: - A built-in action

struct ThunderstormBuiltInQuickActionPage: View {
    let builtIn: ThunderstormQuickActionBuiltIn
    @ObservedObject private var store = ThunderstormQuickActionStore.shared

    var body: some View {
        Group {
            if builtIn.choosesOutput {
                Section {
                    Picker(selection: outputBinding) {
                        ForEach(ThunderstormQuickActionOutput.allCases, id: \.self) { output in
                            Text(verbatim: output.settingsTitle).tag(output)
                        }
                    } label: {
                        Text("Result")
                        Text("A preview marks every change; Return puts it in place.")
                    }
                }
            }
            Section {
                ThunderstormAIModelPickerRow(
                    title: builtIn == .translate ? String(localized: "Model for other languages") : String(localized: "Model"),
                    subtitle: builtIn == .translate
                        ? String(localized: "For what this Mac cannot translate.")
                        : String(localized: "Falls back to the model for quick actions."),
                    automaticTitle: String(localized: "Same as quick actions"),
                    selection: preferenceBinding(\.modelKey),
                    groupPosition: .top
                )
                ThunderstormQuickActionEffortPicker(selection: preferenceBinding(\.reasoningEffort))
            }
            Section {
                ThunderstormQuickActionAliasRow(
                    entryID: ThunderstormEntryID.command(builtIn.commandID),
                    title: builtIn.title,
                    example: Self.aliasExample(builtIn),
                    isAlive: { true }
                )
                ShortcutsSettingsLinkRow(
                    sectionID: ThunderstormHotkeyCatalog.sectionID,
                    entryID: ThunderstormHotkeyCatalog.anchorID(forEntryID: ThunderstormEntryID.command(builtIn.commandID)),
                    subtitle: String(localized: "Give this action a hotkey of its own.")
                )
            }
        }
    }

    private var outputBinding: Binding<ThunderstormQuickActionOutput> {
        Binding(
            get: { store.output(for: builtIn) },
            set: { output in store.updatePreferences(for: builtIn) { $0.output = output } }
        )
    }

    private func preferenceBinding<Value>(_ keyPath: WritableKeyPath<ThunderstormQuickActionPreferences, Value>) -> Binding<Value> {
        Binding(
            get: { store.preferences(for: builtIn)[keyPath: keyPath] },
            set: { value in store.updatePreferences(for: builtIn) { $0[keyPath: keyPath] = value } }
        )
    }

    private static func aliasExample(_ builtIn: ThunderstormQuickActionBuiltIn) -> String {
        switch builtIn {
        case .fixGrammar: return "fg"
        case .rewrite: return "rw"
        case .summarize: return "sum"
        case .translate: return "tr"
        }
    }
}

// MARK: - One of your actions

struct ThunderstormCustomQuickActionPage: View {
    let id: UUID
    @ObservedObject private var store = ThunderstormQuickActionStore.shared

    var body: some View {
        if let action = store.action(id: id) {
            Section {
                TextField(String(localized: "Name"), text: field(\.name, in: action), prompt: Text(verbatim: "Friendlier tone"))
                    // An action that was added and never filled in is not kept.
                    .onDisappear { dropIfEmpty() }
                Picker(String(localized: "Icon"), selection: field(\.symbolName, in: action)) {
                    ForEach(Self.symbols(including: action.symbolName), id: \.self) { symbol in
                        Label {
                            Text(verbatim: symbol)
                        } icon: {
                            Image(systemName: symbol)
                        }
                        .tag(symbol)
                    }
                }
            }
            Section {
                TextField(
                    String(localized: "Instructions"),
                    text: field(\.prompt, in: action),
                    prompt: Text(verbatim: "Make this friendlier and shorter. Keep the language it is in."),
                    axis: .vertical
                )
                .lineLimit(3...10)
                .labelsHidden()
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    settingsSectionHeader("Instructions")
                    settingsSectionNote("What to do with the selected text, which is sent along.")
                }
            }
            Section {
                Picker(selection: field(\.output, in: action)) {
                    ForEach(ThunderstormQuickActionOutput.allCases, id: \.self) { output in
                        Text(verbatim: output.settingsTitle).tag(output)
                    }
                } label: {
                    Text("Result")
                    Text("A preview waits for Return before anything changes.")
                }
                if action.output == .preview {
                    Toggle(isOn: field(\.highlightsChanges, in: action)) {
                        Text("Mark changes")
                        Text("The preview shows words added and removed.")
                    }
                }
            }
            Section {
                ThunderstormAIModelPickerRow(
                    title: String(localized: "Model"),
                    subtitle: String(localized: "Falls back to the model for quick actions."),
                    automaticTitle: String(localized: "Same as quick actions"),
                    selection: field(\.modelKey, in: action),
                    groupPosition: .top
                )
                ThunderstormQuickActionEffortPicker(selection: field(\.reasoningEffort, in: action))
            }
            Section {
                ThunderstormQuickActionAliasRow(
                    entryID: action.entryID,
                    title: action.displayName,
                    example: "ft",
                    isAlive: { store.action(id: id) != nil }
                )
                ShortcutsSettingsLinkRow(
                    sectionID: ThunderstormHotkeyCatalog.sectionID,
                    entryID: ThunderstormHotkeyCatalog.anchorID(forEntryID: action.entryID),
                    subtitle: String(localized: "Give this action a hotkey of its own.")
                )
            }
            Section {
            } footer: {
                ThunderstormFooterButton(title: String(localized: "Delete action"), role: .destructive) {
                    confirmDelete(action)
                }
            }
        }
    }

    /// SF Symbols to choose from, with the action's own when it is another.
    static func symbols(including current: String) -> [String] {
        let base = [
            "sparkles", "wand.and.stars", "text.badge.checkmark", "pencil.and.outline", "list.bullet.rectangle",
            "translate", "text.quote", "textformat", "character.book.closed", "doc.text.magnifyingglass",
            "envelope", "bubble.left.and.bubble.right", "megaphone", "hand.thumbsup", "face.smiling",
            "heart", "lightbulb", "briefcase", "graduationcap", "checklist",
            "scissors", "arrow.up.left.and.arrow.down.right", "number", "chevron.left.forwardslash.chevron.right",
        ]
        guard !current.isEmpty, !base.contains(current) else { return base }
        return [current] + base
    }

    /// A binding that outlives its action: Delete removes it while the
    /// page's fields are still mounted, and SwiftUI reads every binding once
    /// more on the way out, so the getter falls back to the last copy drawn.
    private func field<Value>(_ keyPath: WritableKeyPath<ThunderstormCustomQuickAction, Value>, in drawn: ThunderstormCustomQuickAction) -> Binding<Value> {
        Binding(
            get: { (store.action(id: id) ?? drawn)[keyPath: keyPath] },
            set: { value in
                guard var action = store.action(id: id) else { return }
                action[keyPath: keyPath] = value
                store.save(action)
            }
        )
    }

    private func dropIfEmpty() {
        guard let action = store.action(id: id), action.isBlank else { return }
        store.delete(id)
    }

    private func confirmDelete(_ action: ThunderstormCustomQuickAction) {
        Task { @MainActor in
            let confirmed = await DroppyNativeAlert.confirm(
                title: String(localized: "Delete “\(action.displayName)”?"),
                message: String(localized: "Its alias and hotkey go with it."),
                actionButtonTitle: String(localized: "Delete"),
                destructive: true
            )
            guard confirmed else { return }
            store.delete(action.id)
            BuiltInDropletSettingsPages.goBack(from: .thunderstorm)
        }
    }
}

// MARK: - Shared rows

/// How hard a reasoning model thinks for one action.
private struct ThunderstormQuickActionEffortPicker: View {
    @Binding var selection: ThunderstormAIReasoningEffort

    var body: some View {
        Picker(selection: $selection) {
            ForEach(ThunderstormAIReasoningEffort.standard, id: \.self) { effort in
                Text(verbatim: effort.title).tag(effort)
            }
        } label: {
            Text("Reasoning effort")
            Text("Low is quickest; models that do not reason ignore it.")
        }
    }
}

/// The name an action is also found by in Thunderstorm. Saved when the
/// field is left; an alias another entry has is refused and named.
private struct ThunderstormQuickActionAliasRow: View {
    let entryID: String
    let title: String
    let example: String
    /// False once the action is deleted: its alias is not written back.
    let isAlive: @MainActor () -> Bool

    @State private var draft = ""
    @State private var conflict: String?

    var body: some View {
        TextField(text: $draft, prompt: Text(verbatim: example)) {
            Text("Alias")
            Text(verbatim: conflict ?? String(localized: "Type it in Vela to find this action."))
        }
        .onAppear {
            draft = ThunderstormEntryStore.shared.alias(for: entryID) ?? ""
        }
        .onSubmit { commit() }
        .onDisappear { commit() }
    }

    private func commit() {
        guard isAlive() else { return }
        let current = ThunderstormEntryStore.shared.alias(for: entryID) ?? ""
        guard ThunderstormEntryStore.sanitizedAlias(draft) != current else {
            conflict = nil
            return
        }
        switch ThunderstormEntryStore.shared.setAlias(draft, for: entryID, title: title) {
        case .conflict(let owner):
            conflict = String(localized: "“\(ThunderstormEntryResolver.title(for: owner))” already has that alias.")
        default:
            conflict = nil
        }
    }
}
