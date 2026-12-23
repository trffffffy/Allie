import DroppyKit
//
//  ThunderstormEntrySections.swift
//  Droppy
//
//  The launcher's list in titled sections:
//
//  - Typing a section's name exactly ("Snippets", "System Settings",
//    "Window management") lists the whole section under its heading,
//    alphabetically, above the rest of what the query found.
//  - The empty launcher shows Favourites, then Suggestions (a handful of
//    entries picked from recent use and the time of day), then
//    Applications, then any section the user added on the Search results
//    page, each alphabetical, in a fixed order.
//
//  A package adds a section of its own with `register` (layouts,
//  workspaces, AI actions), and a card above everything in the empty
//  launcher with `registerIdleLeading` (a meeting about to start).
//

import AppKit
import Foundation

/// A titled run of rows in the launcher's list: `model.results[range]`
/// under `title`. The view draws a heading per section; `id` is unique
/// within one list, so it can key the heading row.
struct ThunderstormListSection: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let range: Range<Int>
}

/// One section the launcher can list as a whole.
struct ThunderstormEntrySection {
    let id: String
    /// The heading, in the app's language.
    let title: () -> String
    /// What else typing lists it: English and other names people use.
    let englishNames: [String]
    /// The switch on the Search results page it answers to, if any.
    let owner: ThunderstormSearchSourceOwner?
    /// Whether the Search results page offers it for the empty launcher.
    let isOfferedInIdleList: Bool
    /// Every entry in it, unsorted; hidden entries are taken out after.
    let rows: @MainActor (ThunderstormSearchService) async -> [ThunderstormSearchResult]
    /// Lists the rows in the order `rows` gives them instead of
    /// alphabetically (meetings, by time).
    var keepsOrder = false
}

@MainActor
enum ThunderstormEntrySections {
    // MARK: - Registry

    private static var registered: [ThunderstormEntrySection] = []
    private static var idleLeading: [@MainActor () -> (id: String, title: String, rows: [ThunderstormSearchResult])?] = []

    /// Adds a section a package owns. Its id must be new.
    static func register(_ section: ThunderstormEntrySection) {
        guard !all.contains(where: { $0.id == section.id }) else { return }
        registered.append(section)
    }

    /// Adds a card section above everything in the empty launcher; the
    /// closure returns nil while there is nothing to show.
    static func registerIdleLeading(_ provider: @escaping @MainActor () -> (id: String, title: String, rows: [ThunderstormSearchResult])?) {
        idleLeading.append(provider)
    }

    static var all: [ThunderstormEntrySection] {
        builtIn + registered
    }

    /// The sections the Search results page can add to the empty launcher,
    /// in the order they appear there.
    static var idleOptional: [ThunderstormEntrySection] {
        all.filter(\.isOfferedInIdleList)
    }

    /// The section a query names exactly, if its switch is on.
    static func section(named query: String) -> ThunderstormEntrySection? {
        let normalized = ThunderstormStringUtilities.normalized(query)
        guard normalized.count >= 3 else { return nil }
        let sources = ThunderstormSearchSources.shared
        return all.first { section in
            guard sources.allows(section.owner) else { return false }
            let names = [section.title()] + section.englishNames
            return names.contains { ThunderstormStringUtilities.normalized($0) == normalized }
        }
    }

    /// A section's rows as the list shows them: no hidden entries, nothing a
    /// switch took out, one row per entry, alphabetical.
    static func listedRows(of section: ThunderstormEntrySection, service: ThunderstormSearchService) async -> [ThunderstormSearchResult] {
        let rows = await section.rows(service)
        let store = ThunderstormEntryStore.shared
        let sources = ThunderstormSearchSources.shared
        var seen = Set<String>()
        let listed = sources.filter(rows)
            .filter { row in
                guard seen.insert(row.id).inserted else { return false }
                guard let entryID = row.entryID else { return true }
                return !store.isHidden(entryID)
            }
        guard !section.keepsOrder else { return listed }
        return listed
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// The cards registered for the top of the empty launcher, that have
    /// something to show now.
    static func idleLeadingSections() -> [(id: String, title: String, rows: [ThunderstormSearchResult])] {
        idleLeading.compactMap { $0() }.filter { !$0.rows.isEmpty }
    }

    // MARK: - Built-in sections

    private static func commands(withPrefix prefix: String) -> [ThunderstormSearchResult] {
        ThunderstormCommandCatalog.shared.descriptors(withIDPrefix: prefix).map { ThunderstormEntryResolver.commandRow($0) }
    }

    private static let builtIn: [ThunderstormEntrySection] = [
        ThunderstormEntrySection(
            id: "applications",
            title: { String(localized: "Applications") },
            englishNames: ["Applications", "Apps"],
            owner: .category(.applications),
            isOfferedInIdleList: false,
            rows: { service in await service.allApplications() }
        ),
        ThunderstormEntrySection(
            id: "systemSettings",
            title: { String(localized: "System Settings") },
            englishNames: ["System Settings", "System Preferences"],
            owner: .category(.systemSettings),
            isOfferedInIdleList: false,
            rows: { _ in MacSystemSettingsCatalog.allEntries.map { ThunderstormEntryResolver.settingsRow($0) } }
        ),
        ThunderstormEntrySection(
            id: "systemCommands",
            title: { String(localized: "System commands") },
            englishNames: ["System commands", "System actions"],
            owner: .category(.commands),
            isOfferedInIdleList: true,
            rows: { _ in commands(withPrefix: "system.") }
        ),
        ThunderstormEntrySection(
            id: "quicklinks",
            title: { String(localized: "Quicklinks") },
            englishNames: ["Quicklinks"],
            owner: .category(.library),
            isOfferedInIdleList: true,
            rows: { _ in commands(withPrefix: "quicklink:") }
        ),
        ThunderstormEntrySection(
            id: "snippets",
            title: { String(localized: "Snippets") },
            englishNames: ["Snippets"],
            owner: .category(.library),
            isOfferedInIdleList: true,
            rows: { _ in commands(withPrefix: "snippet:") }
        ),
        ThunderstormEntrySection(
            id: "scripts",
            title: { String(localized: "Script commands") },
            englishNames: ["Script commands", "Scripts"],
            owner: .category(.library),
            isOfferedInIdleList: false,
            rows: { _ in commands(withPrefix: "script:") }
        ),
        ThunderstormEntrySection(
            id: "appleShortcuts",
            title: { String(localized: "Apple Shortcuts") },
            englishNames: ["Apple Shortcuts"],
            owner: .category(.library),
            isOfferedInIdleList: false,
            rows: { _ in commands(withPrefix: "shortcut:") }
        ),
        ThunderstormEntrySection(
            id: "windowManagement",
            title: { String(localized: "Window management") },
            englishNames: ["Window management", "Window Snap"],
            owner: .category(.windows),
            isOfferedInIdleList: true,
            rows: { _ in commands(withPrefix: "windowSnap.") }
        ),
        ThunderstormEntrySection(
            id: "extensions",
            title: { String(localized: "Extensions") },
            englishNames: ["Extensions"],
            owner: .category(.extensions),
            isOfferedInIdleList: true,
            rows: { _ in commands(withPrefix: "extension:") }
        ),
    ]
}

// MARK: - The empty launcher

/// What the empty launcher shows besides Favourites and Applications, set on
/// the Search results page.
enum ThunderstormIdleListPreferences {
    static let suggestionsKey = "thunderstormIdleSuggestions"
    static let sectionsKey = "thunderstormIdleSections"
    static let didChange = Notification.Name("ThunderstormIdleListPreferences.didChange")

    static var showsSuggestions: Bool {
        get { UserDefaults.standard.object(forKey: suggestionsKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: suggestionsKey)
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    /// The optional sections switched on, by section id.
    static var sectionIDs: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: sectionsKey) ?? [])
    }

    static func setSection(_ id: String, shown: Bool) {
        var ids = sectionIDs
        if shown { ids.insert(id) } else { ids.remove(id) }
        UserDefaults.standard.set(ids.sorted(), forKey: sectionsKey)
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}

/// A handful of entries for the empty launcher, from what is opened often
/// and lately, weighted to what is opened at this time of day. Worked out on
/// this Mac from the launcher's own usage records.
@MainActor
enum ThunderstormSuggestions {
    static let count = 5

    /// - Parameters:
    ///   - excluding: entry ids already shown (the favourites).
    ///   - applications: the app rows in hand, by row id.
    static func rows(
        excluding: Set<String>,
        applications: [String: ThunderstormSearchResult]
    ) -> [ThunderstormSearchResult] {
        let store = ThunderstormEntryStore.shared
        let sources = ThunderstormSearchSources.shared
        let catalog = ThunderstormCommandCatalog.shared
        var picked: [ThunderstormSearchResult] = []
        var seen = excluding

        for candidate in ThunderstormUsageStore.shared.suggestionScores() {
            guard picked.count < count else { break }
            let identifier = candidate.identifier
            let row: ThunderstormSearchResult?
            if let app = applications[identifier] {
                row = app
            } else if let commandID = ThunderstormEntryID.commandID(of: identifier) {
                // The Mac's own power commands are never offered unasked.
                guard !commandID.hasPrefix("system."), catalog.hasCommand(commandID) else { continue }
                row = ThunderstormEntryResolver.row(for: identifier)
            } else if ThunderstormEntryID.kind(of: identifier) == .setting
                        || ThunderstormEntryID.kind(of: identifier) == .integration {
                row = ThunderstormEntryResolver.row(for: identifier)
            } else {
                row = nil
            }
            guard let row, let entryID = row.entryID,
                  !store.isHidden(entryID), sources.allows(row),
                  seen.insert(entryID).inserted else { continue }
            picked.append(row)
        }
        return picked
    }
}
