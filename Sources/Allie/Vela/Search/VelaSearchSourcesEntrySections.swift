import DroppyKit
//
//  ThunderstormSearchSourcesEntrySections.swift
//  Droppy
//
//  The Search results page's sections beyond the kinds of result and the
//  droplets: the Mac's commands one by one, what the empty launcher lists,
//  the folders searched for apps, what file results leave out, and the
//  ranking the launcher learned. Each is a native Form section.
//

import AppKit
import SwiftUI

// MARK: - System commands

/// Every one of the Mac's commands with its own switch: off, it leaves
/// search but keeps its alias, favourite and hotkey.
struct ThunderstormSystemCommandsSection: View {
    @ObservedObject private var store = ThunderstormEntryStore.shared
    @ObservedObject private var sources = ThunderstormSearchSources.shared

    private struct Row: Identifiable {
        let entryID: String
        let title: String
        let detail: String
        let symbolName: String
        var id: String { entryID }
    }

    private var rows: [Row] {
        let commands = ThunderstormCommandCatalog.shared.systemDescriptors.map {
            Row(entryID: ThunderstormEntryID.command($0.id), title: $0.title, detail: $0.detail, symbolName: $0.symbolName)
        }
        let keywords = ThunderstormKeywordCommand.allCases.map {
            Row(entryID: $0.entryID, title: $0.title, detail: $0.detail, symbolName: $0.symbolName)
        }
        return commands + keywords
    }

    var body: some View {
        let enabled = sources.isEnabled(.commands)
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("System commands")
                settingsSectionNote("Choose which of the Mac's commands show up.")
            }
        } content: {
            DropletSettingsCard {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    DropletToggleRow(
                        title: row.title,
                        leadingImage: MacSystemSettingsPaneIcons.symbolEnclosure(
                            row.symbolName,
                            points: ThunderstormSearchSourcesSettingsSection.iconPoints
                        ),
                        subtitle: row.detail,
                        localizesTitle: false,
                        localizesInfoTip: false,
                        isOn: Binding(
                            get: { !store.isHidden(row.entryID) },
                            set: { shown in store.setHidden(!shown, for: row.entryID, title: row.title) }
                        )
                    )
                    .disabled(!enabled)
                    .settingsSearchAnchorIfPresent(index == 0 ? "droplet-thunderstorm-system-commands" : nil)
                }
            }
        }
    }
}

// MARK: - Before you type

/// What the empty launcher lists besides Favourites and Applications.
struct ThunderstormIdleListSection: View {
    @State private var showsSuggestions = ThunderstormIdleListPreferences.showsSuggestions
    @State private var shownSections = ThunderstormIdleListPreferences.sectionIDs

    var body: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Before you type")
                settingsSectionNote("What the launcher lists while nothing is typed.")
            }
        } content: {
            DropletSettingsCard {
                DropletToggleRow(
                    title: String(localized: "Suggestions"),
                    leadingImage: MacSystemSettingsPaneIcons.symbolEnclosure(
                        "sparkles",
                        points: ThunderstormSearchSourcesSettingsSection.iconPoints
                    ),
                    subtitle: String(localized: "A few things you often open at this time of day."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: Binding(
                        get: { showsSuggestions },
                        set: { value in
                            showsSuggestions = value
                            ThunderstormIdleListPreferences.showsSuggestions = value
                        }
                    )
                )
                .settingsSearchAnchor("droplet-thunderstorm-suggestions")

                ForEach(ThunderstormEntrySections.idleOptional, id: \.id) { section in
                    DropletToggleRow(
                        title: section.title(),
                        leadingImage: MacSystemSettingsPaneIcons.symbolEnclosure(
                            Self.symbol(forSectionID: section.id),
                            points: ThunderstormSearchSourcesSettingsSection.iconPoints
                        ),
                        localizesTitle: false,
                        isOn: Binding(
                            get: { shownSections.contains(section.id) },
                            set: { value in
                                if value { shownSections.insert(section.id) } else { shownSections.remove(section.id) }
                                ThunderstormIdleListPreferences.setSection(section.id, shown: value)
                            }
                        )
                    )
                }
            }
        }
    }

    private static func symbol(forSectionID id: String) -> String {
        switch id {
        case "systemCommands": return "command"
        case "quicklinks": return "link"
        case "snippets": return "text.quote"
        case "windowManagement": return "rectangle.split.2x1"
        case "extensions": return "puzzlepiece.extension.fill"
        default: return "list.bullet"
        }
    }
}

// MARK: - Application folders

/// The folders the app index walks, each with how deep it looks.
struct ThunderstormAppFoldersSection: View {
    @State private var scopes = ThunderstormAppScopes.current()
    @State private var isCustomized = ThunderstormAppScopes.isCustomized

    var body: some View {
        Section {
            ForEach(Array(scopes.enumerated()), id: \.element.id) { index, scope in
                scopeRow(scope)
                    .settingsSearchAnchorIfPresent(index == 0 ? "droplet-thunderstorm-app-folders" : nil)
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Application folders")
                settingsSectionNote("Where Vela looks for apps, and how many folders deep.")
            }
            .onReceive(NotificationCenter.default.publisher(for: ThunderstormAppScopes.didChange)) { _ in
                reload()
            }
        } footer: {
            HStack(spacing: 8) {
                Spacer()
                if isCustomized {
                    Button(String(localized: "Restore defaults")) {
                        ThunderstormAppScopes.restoreDefaults()
                    }
                    .buttonStyle(.bordered)
                }
                Button(String(localized: "Add folder…")) {
                    if let url = ThunderstormFoldersPage.chooseFolder() {
                        ThunderstormAppScopes.add(url)
                    }
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 10)
            .padding(.trailing, -10)
        }
    }

    private func scopeRow(_ scope: ThunderstormAppScope) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                Picker(String(localized: "Depth"), selection: Binding(
                    get: { scope.depth },
                    set: { ThunderstormAppScopes.setDepth($0, for: scope.path) }
                )) {
                    ForEach(Array(ThunderstormAppScopes.depthRange), id: \.self) { depth in
                        Text(verbatim: "\(depth)").tag(depth)
                    }
                }
                .labelsHidden()
                .accessibilityLabel(Text("Depth"))
                .fixedSize()
                .help(String(localized: "How many folders deep to look"))

                Button {
                    ThunderstormAppScopes.remove(scope.path)
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.bordered)
                .help(String(localized: "Remove"))
                .accessibilityLabel(Text("Remove"))
            }
        } label: {
            Text(verbatim: scope.url.lastPathComponent)
            Text(verbatim: scope.path)
        }
        .accessibilityElement(children: .contain)
    }

    private func reload() {
        scopes = ThunderstormAppScopes.current()
        isCustomized = ThunderstormAppScopes.isCustomized
    }
}

// MARK: - Left out of search

/// Files and folders a search never returns: paths, names and patterns
/// (`ThunderstormFileExclusions`).
struct ThunderstormFileExclusionsSection: View {
    @State private var patterns = ThunderstormFileExclusions.patterns()
    @State private var draft = ""

    var body: some View {
        Section {
            ForEach(Array(patterns.enumerated()), id: \.element) { index, pattern in
                LabeledContent {
                    Button {
                        ThunderstormFileExclusions.remove(pattern)
                    } label: {
                        Image(systemName: "minus")
                            .frame(width: 16, height: 16)
                    }
                    .buttonStyle(.bordered)
                    .help(String(localized: "Remove"))
                    .accessibilityLabel(Text("Remove"))
                } label: {
                    Text(verbatim: pattern)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            // The search anchor rides the input row, which every state of
            // the list shows, so its id is declared once.
            TextField(String(localized: "Name or pattern"), text: $draft, prompt: Text(verbatim: "node_modules, *.log, ~/Archive"))
                .onSubmit { addDraft() }
                .settingsSearchAnchor("droplet-thunderstorm-left-out")
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Left out of search")
                settingsSectionNote("Files and folders that never show up in results.")
            }
            .onReceive(NotificationCenter.default.publisher(for: ThunderstormFileExclusions.didChange)) { _ in
                patterns = ThunderstormFileExclusions.patterns()
            }
        } footer: {
            HStack(spacing: 8) {
                Spacer()
                Button(String(localized: "Add")) { addDraft() }
                    .buttonStyle(.bordered)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                Button(String(localized: "Add folder…")) {
                    if let url = ThunderstormFoldersPage.chooseFolder() {
                        ThunderstormFileExclusions.add(ThunderstormSearchScopePaths.storedPath(for: url))
                    }
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 10)
            .padding(.trailing, -10)
        }
    }

    private func addDraft() {
        let pattern = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return }
        ThunderstormFileExclusions.add(pattern)
        draft = ""
    }
}

// MARK: - Ranking by use

/// Forgets everything the launcher learned from what was opened after what
/// was typed. Per row, ⌘K "Reset Ranking" does the same for one entry.
struct ThunderstormLearnedRankingSection: View {
    @State private var hasLearned = ThunderstormUsageStore.shared.hasLearnedAnything

    var body: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Ranking by use")
                settingsSectionNote("Vela puts first what you open most for what you type.")
            }
        } content: {
            DropletSettingsCard {
                DropletControlRow(
                    title: String(localized: "Reset learned ranking"),
                    localizesTitle: false
                ) {
                    Button(String(localized: "Reset…")) {
                        confirmReset()
                    }
                    .disabled(!hasLearned)
                }
                .settingsSearchAnchor("droplet-thunderstorm-reset-ranking")
            }
        }
    }

    private func confirmReset() {
        Task { @MainActor in
            let resets = await DroppyNativeAlert.confirm(
                title: String(localized: "Reset the learned ranking?"),
                message: String(localized: "Vela forgets what you opened and ranks by name again."),
                actionButtonTitle: String(localized: "Reset"),
                destructive: true
            )
            guard resets else { return }
            ThunderstormUsageStore.shared.forgetAll()
            hasLearned = false
        }
    }
}
