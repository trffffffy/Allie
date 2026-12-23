import DroppyKit
//
//  ThunderstormEntryIdentity.swift
//  Droppy
//
//  One id for every launcher entry, whatever its type: an application, a
//  System Settings page, a system action, a Droppy or droplet command, a
//  quicklink, a snippet, a script, an Apple Shortcut, an extension command,
//  a droplet's page. Alias, hidden, favourite and hotkey data all hang off
//  this id (`ThunderstormEntryStore`), so a feature built on it works for
//  every entry type on the day it lands.
//
//  The id survives a relaunch and a rename. An application is kept by its
//  bundle identifier, not its path, so moving it or renaming its bundle in
//  Finder keeps its alias and its pin. Everything else is kept by the
//  catalog id it already had, which never contained a title.
//
//  Rows that only exist for one query (a file, a web search, a calculator
//  answer, a quicklink with its argument filled in for a moment, an
//  open window) are not entries. A quicklink's argument row does count as
//  its quicklink, so hiding a quicklink hides its argument rows too.
//

import AppKit
import Foundation

enum ThunderstormEntryID {
    static let appPrefix = "app:"
    /// An application whose bundle declares no identifier: kept by path, the
    /// one thing left to tell it apart by.
    static let appPathPrefix = "app:path:"
    static let commandPrefix = "command:"
    static let settingPrefix = "setting:"
    static let integrationPrefix = "integration:"

    enum Kind: Equatable {
        case app
        case command
        case setting
        case integration
        case unknown
    }

    static func app(bundleIdentifier: String) -> String {
        appPrefix + bundleIdentifier
    }

    static func app(path: String, bundleIdentifier: String?) -> String {
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            return app(bundleIdentifier: bundleIdentifier)
        }
        return appPathPrefix + path
    }

    /// The id of the application bundle at `path` (standardized). Reads the
    /// bundle's identifier once and remembers it (`ThunderstormAppIdentity`).
    static func app(path: String) -> String {
        app(path: path, bundleIdentifier: ThunderstormAppIdentity.shared.bundleIdentifier(forAppPath: path))
    }

    /// The same vocabulary the usage store keys commands, settings pages and
    /// droplet pages by, so for those an entry id and a row id are one string.
    static func command(_ commandID: String) -> String {
        ThunderstormSearchResult.UsageIdentifier.command(commandID)
    }

    static func setting(_ settingsSearchEntryID: String) -> String {
        ThunderstormSearchResult.UsageIdentifier.setting(settingsSearchEntryID)
    }

    static func integration(_ integrationID: String) -> String {
        ThunderstormSearchResult.UsageIdentifier.integration(integrationID)
    }

    static func kind(of entryID: String) -> Kind {
        if entryID.hasPrefix(appPrefix) { return .app }
        if entryID.hasPrefix(commandPrefix) { return .command }
        if entryID.hasPrefix(settingPrefix) { return .setting }
        if entryID.hasPrefix(integrationPrefix) { return .integration }
        return .unknown
    }

    static func commandID(of entryID: String) -> String? {
        guard entryID.hasPrefix(commandPrefix) else { return nil }
        return String(entryID.dropFirst(commandPrefix.count))
    }

    static func settingID(of entryID: String) -> String? {
        guard entryID.hasPrefix(settingPrefix) else { return nil }
        return String(entryID.dropFirst(settingPrefix.count))
    }

    static func integrationID(of entryID: String) -> String? {
        guard entryID.hasPrefix(integrationPrefix) else { return nil }
        return String(entryID.dropFirst(integrationPrefix.count))
    }

    /// The bundle identifier of an application entry, nil for one kept by
    /// path and for every other kind.
    static func bundleIdentifier(of entryID: String) -> String? {
        guard entryID.hasPrefix(appPrefix), !entryID.hasPrefix(appPathPrefix) else { return nil }
        let identifier = String(entryID.dropFirst(appPrefix.count))
        return identifier.isEmpty ? nil : identifier
    }

    /// The bundle path of an application entry kept by path.
    static func appPath(of entryID: String) -> String? {
        guard entryID.hasPrefix(appPathPrefix) else { return nil }
        return String(entryID.dropFirst(appPathPrefix.count))
    }

    /// A command id without the per-query part a library row appends after
    /// "|" (a quicklink's argument, a shortcut's input).
    static func baseCommandID(_ commandID: String) -> String {
        guard let bar = commandID.firstIndex(of: "|") else { return commandID }
        return String(commandID[..<bar])
    }
}

/// Bundle identifiers by application path, read once per bundle.
///
/// The app index records every bundle it walks (off the main thread), so the
/// launcher's own rows resolve their entry id from memory. A bundle found
/// some other way (Spotlight, a folder listing) is read on first use: one
/// small `Info.plist`, then remembered.
final class ThunderstormAppIdentity: @unchecked Sendable {
    static let shared = ThunderstormAppIdentity()

    private let lock = NSLock()
    /// Path -> bundle identifier; an empty string records "has none".
    private var identifiers: [String: String] = [:]

    func record(path: String, bundleIdentifier: String?) {
        lock.lock()
        identifiers[path] = bundleIdentifier ?? ""
        lock.unlock()
    }

    func bundleIdentifier(forAppPath path: String) -> String? {
        lock.lock()
        let cached = identifiers[path]
        lock.unlock()
        if let cached { return cached.isEmpty ? nil : cached }

        let read = Self.readBundleIdentifier(atPath: path)
        record(path: path, bundleIdentifier: read)
        return read
    }

    /// Every path recorded under `bundleIdentifier`, for forgetting what an
    /// entry learned under each copy of it.
    func paths(forBundleIdentifier bundleIdentifier: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return identifiers.compactMap { $0.value == bundleIdentifier ? $0.key : nil }
    }

    /// `Contents/Info.plist`, or for an iPhone or iPad app wrapped for the
    /// Mac, whatever `Bundle` finds.
    static func readBundleIdentifier(atPath path: String) -> String? {
        let plist = URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")
        if let info = NSDictionary(contentsOf: plist),
           let identifier = info["CFBundleIdentifier"] as? String,
           !identifier.isEmpty {
            return identifier
        }
        return Bundle(path: path)?.bundleIdentifier
    }
}

extension ThunderstormSearchResult {
    /// This row's entry id, or nil for a row that is not an entry (a file, a
    /// web search, an answer, a running app's quit row, a window). See the
    /// file comment.
    ///
    /// Built when the row was made (`entryIDCandidate`); only a command's
    /// is checked here, against the commands the catalog offers now.
    @MainActor
    var entryID: String? {
        guard let candidate = entryIDCandidate else { return nil }
        if let base = ThunderstormEntryID.commandID(of: candidate) {
            guard ThunderstormCommandCatalog.shared.hasCommand(base) else { return nil }
        }
        return candidate
    }

    /// The usage records this row teaches, for forgetting what the launcher
    /// learned about it: its own row id and, for an application, the quit
    /// row of the same app.
    @MainActor
    var learnedRankingIdentifiers: [String] {
        var identifiers = [id]
        if let entryID, entryID != id {
            identifiers.append(entryID)
        }
        if kind == .app, let url, url.isFileURL,
           let bundleIdentifier = ThunderstormAppIdentity.shared.bundleIdentifier(forAppPath: url.standardizedFileURL.path) {
            identifiers.append(UsageIdentifier.quit(bundleIdentifier: bundleIdentifier))
        }
        return identifiers
    }
}
