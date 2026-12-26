import DroppyKit
//
//  ThunderstormEntryResolver.swift
//  Droppy
//
//  From an entry id back to the row a search finds that entry as: for a
//  favourite of any kind, an entry found by its alias alone, the entries of
//  a section, a suggestion, and the lists in Settings. Each kind is built the
//  way its own source builds it, so a row looks and opens the same whichever
//  way it was reached.
//

import AppKit
import Foundation

@MainActor
enum ThunderstormEntryResolver {
    /// The row for `entryID`, or nil while the entry is not available (its
    /// droplet off, its app not installed). `applications` are the app rows
    /// already in hand, by entry id, so an app resolves from the index rather
    /// than from Launch Services.
    static func row(
        for entryID: String,
        applications: [String: ThunderstormSearchResult] = [:]
    ) -> ThunderstormSearchResult? {
        switch ThunderstormEntryID.kind(of: entryID) {
        case .app:
            if let row = applications[entryID] { return row }
            return appRow(forEntryID: entryID)
        case .command:
            guard let commandID = ThunderstormEntryID.commandID(of: entryID) else { return nil }
            return ThunderstormCommandCatalog.shared.favoriteResult(forCommandID: commandID)
        case .setting:
            guard let id = ThunderstormEntryID.settingID(of: entryID),
                  let entry = MacSystemSettingsCatalog.entry(id: id) else { return nil }
            return settingsRow(entry)
        case .integration:
            guard let id = ThunderstormEntryID.integrationID(of: entryID),
                  let descriptor = ThunderstormIntegrationCatalog.shared.launcherDescriptors.first(where: { $0.id == id }) else {
                return nil
            }
            return integrationRow(descriptor)
        case .unknown:
            return nil
        }
    }

    /// The name to list an entry under in Settings, even when it cannot be
    /// shown right now.
    static func title(for entryID: String) -> String {
        if let row = row(for: entryID) { return row.title }
        if let stored = ThunderstormEntryStore.shared.record(for: entryID)?.title, !stored.isEmpty {
            return stored
        }
        if let path = ThunderstormEntryID.appPath(of: entryID) {
            return URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        }
        if let bundleIdentifier = ThunderstormEntryID.bundleIdentifier(of: entryID) { return bundleIdentifier }
        return ThunderstormEntryID.commandID(of: entryID)
            ?? ThunderstormEntryID.settingID(of: entryID)
            ?? ThunderstormEntryID.integrationID(of: entryID)
            ?? entryID
    }

    // MARK: - Rows

    /// An application row the way the index builds one: the bundle's
    /// installed copy, found by Launch Services when the index has not
    /// listed it (an app outside the application folders).
    static func appRow(forEntryID entryID: String) -> ThunderstormSearchResult? {
        let url: URL?
        if let path = ThunderstormEntryID.appPath(of: entryID) {
            url = FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
        } else if let bundleIdentifier = ThunderstormEntryID.bundleIdentifier(of: entryID) {
            url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
        } else {
            url = nil
        }
        guard let url else { return nil }
        let standardized = url.standardizedFileURL
        let title = ThunderstormAppNames.cleaned(FileManager.default.displayName(atPath: standardized.path))
        // Running state comes from the search service's cached set; asking
        // every running application for its bundle here would cost a round
        // trip per process.
        return appRow(path: standardized.path, title: title, isRunning: false)
    }

    static func appRow(path: String, title: String, isRunning: Bool, score: Double = 0) -> ThunderstormSearchResult {
        let url = URL(fileURLWithPath: path)
        return ThunderstormSearchResult(
            kind: .app,
            title: title,
            subtitle: ThunderstormStringUtilities.compactPath(url.deletingLastPathComponent()),
            detail: path,
            url: url,
            score: score,
            isRunning: isRunning
        )
    }

    /// A System Settings page, as the search lists one.
    static func settingsRow(_ entry: MacSystemSettingsEntry, score: Double = 0) -> ThunderstormSearchResult {
        ThunderstormSearchResult(
            kind: .settings,
            title: entry.title,
            subtitle: entry.subtitle,
            detail: entry.detail,
            url: entry.url,
            score: score,
            isRunning: false,
            symbolName: entry.symbolName,
            settingsSearchEntryID: entry.id
        )
    }

    /// A droplet's page or widget, as the search lists one.
    static func integrationRow(_ descriptor: ThunderstormIntegrationDescriptor, score: Double = 0) -> ThunderstormSearchResult {
        ThunderstormSearchResult(
            kind: .integration,
            title: descriptor.title,
            subtitle: descriptor.subtitle,
            detail: descriptor.detail,
            score: score,
            isRunning: false,
            symbolName: descriptor.symbolName,
            integrationID: descriptor.id
        )
    }

    /// The command row for `descriptor`, as the catalog lists it.
    static func commandRow(_ descriptor: ThunderstormCommandDescriptor, score: Double = 0) -> ThunderstormSearchResult {
        ThunderstormSearchResult(
            kind: .command,
            title: descriptor.title,
            subtitle: descriptor.subtitle,
            detail: descriptor.detail,
            commandID: descriptor.id,
            score: score,
            isRunning: false,
            symbolName: descriptor.symbolName
        )
    }
}
