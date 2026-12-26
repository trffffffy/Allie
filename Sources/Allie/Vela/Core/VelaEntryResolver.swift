import AllieKit
//
//  VelaEntryResolver.swift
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
enum VelaEntryResolver {
    /// The row for `entryID`, or nil while the entry is not available (its
    /// droplet off, its app not installed). `applications` are the app rows
    /// already in hand, by entry id, so an app resolves from the index rather
    /// than from Launch Services.
    static func row(
        for entryID: String,
        applications: [String: VelaSearchResult] = [:]
    ) -> VelaSearchResult? {
        switch VelaEntryID.kind(of: entryID) {
        case .app:
            if let row = applications[entryID] { return row }
            return appRow(forEntryID: entryID)
        case .command:
            guard let commandID = VelaEntryID.commandID(of: entryID) else { return nil }
            return VelaCommandCatalog.shared.favoriteResult(forCommandID: commandID)
        case .setting:
            guard let id = VelaEntryID.settingID(of: entryID),
                  let entry = MacSystemSettingsCatalog.entry(id: id) else { return nil }
            return settingsRow(entry)
        case .integration:
            guard let id = VelaEntryID.integrationID(of: entryID),
                  let descriptor = VelaIntegrationCatalog.shared.launcherDescriptors.first(where: { $0.id == id }) else {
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
        if let stored = VelaEntryStore.shared.record(for: entryID)?.title, !stored.isEmpty {
            return stored
        }
        if let path = VelaEntryID.appPath(of: entryID) {
            return URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        }
        if let bundleIdentifier = VelaEntryID.bundleIdentifier(of: entryID) { return bundleIdentifier }
        return VelaEntryID.commandID(of: entryID)
            ?? VelaEntryID.settingID(of: entryID)
            ?? VelaEntryID.integrationID(of: entryID)
            ?? entryID
    }

    // MARK: - Rows

    /// An application row the way the index builds one: the bundle's
    /// installed copy, found by Launch Services when the index has not
    /// listed it (an app outside the application folders).
    static func appRow(forEntryID entryID: String) -> VelaSearchResult? {
        let url: URL?
        if let path = VelaEntryID.appPath(of: entryID) {
            url = FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
        } else if let bundleIdentifier = VelaEntryID.bundleIdentifier(of: entryID) {
            url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
        } else {
            url = nil
        }
        guard let url else { return nil }
        let standardized = url.standardizedFileURL
        let title = VelaAppNames.cleaned(FileManager.default.displayName(atPath: standardized.path))
        // Running state comes from the search service's cached set; asking
        // every running application for its bundle here would cost a round
        // trip per process.
        return appRow(path: standardized.path, title: title, isRunning: false)
    }

    static func appRow(path: String, title: String, isRunning: Bool, score: Double = 0) -> VelaSearchResult {
        let url = URL(fileURLWithPath: path)
        return VelaSearchResult(
            kind: .app,
            title: title,
            subtitle: VelaStringUtilities.compactPath(url.deletingLastPathComponent()),
            detail: path,
            url: url,
            score: score,
            isRunning: isRunning
        )
    }

    /// A System Settings page, as the search lists one.
    static func settingsRow(_ entry: MacSystemSettingsEntry, score: Double = 0) -> VelaSearchResult {
        VelaSearchResult(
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
    static func integrationRow(_ descriptor: VelaIntegrationDescriptor, score: Double = 0) -> VelaSearchResult {
        VelaSearchResult(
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
    static func commandRow(_ descriptor: VelaCommandDescriptor, score: Double = 0) -> VelaSearchResult {
        VelaSearchResult(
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
