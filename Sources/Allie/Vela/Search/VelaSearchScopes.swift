import AllieKit
//
//  VelaSearchScopes.swift
//  Droppy
//
//  Where Vela looks for applications and for files, and what it
//  leaves out of file results. The application folders are a list on the
//  Search results page, the searched folders and what is left out on the
//  File search page. Folders are stored with "~" for the home folder, so a
//  list means the same thing on another Mac.
//

import Darwin
import Foundation

// MARK: - Application folders

/// One folder the app index walks, and how deep.
struct VelaAppScope: Codable, Hashable, Identifiable, Sendable {
    /// With "~" for the home folder.
    var path: String
    /// Folder levels below this one the walk still looks into.
    var depth: Int

    var id: String { path }

    var url: URL {
        URL(fileURLWithPath: NSString(string: path).expandingTildeInPath, isDirectory: true)
    }
}

enum VelaAppScopes {
    static let storageKey = "velaAppScopes"
    static let didChange = Notification.Name("VelaAppScopes.didChange")
    static let defaultDepth = 4
    static let depthRange = 1...8

    /// The folders macOS installs applications into.
    static var defaultScopes: [VelaAppScope] {
        var scopes = [
            VelaAppScope(path: "/Applications", depth: defaultDepth),
            VelaAppScope(path: "/Applications/Utilities", depth: defaultDepth),
            VelaAppScope(path: "/System/Applications", depth: defaultDepth),
            VelaAppScope(path: "/System/Applications/Utilities", depth: defaultDepth),
            VelaAppScope(path: "~/Applications", depth: defaultDepth),
        ]
        if FileManager.default.fileExists(atPath: "/Users/Shared") {
            scopes.append(VelaAppScope(path: "/Users/Shared", depth: defaultDepth))
        }
        return scopes
    }

    /// The folders the walk covers now. Safe to read from any thread.
    static func current() -> [VelaAppScope] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let scopes = try? JSONDecoder().decode([VelaAppScope].self, from: data) else {
            return defaultScopes
        }
        return scopes
    }

    static var isCustomized: Bool {
        UserDefaults.standard.data(forKey: storageKey) != nil
    }

    static func set(_ scopes: [VelaAppScope]) {
        var seen = Set<String>()
        let cleaned = scopes
            .map { VelaAppScope(path: $0.path, depth: min(max($0.depth, depthRange.lowerBound), depthRange.upperBound)) }
            .filter { seen.insert($0.path).inserted }
        if let data = try? JSONEncoder().encode(cleaned) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static func add(_ url: URL) {
        let path = VelaSearchScopePaths.storedPath(for: url)
        var scopes = current()
        guard !scopes.contains(where: { $0.path == path }) else { return }
        scopes.append(VelaAppScope(path: path, depth: defaultDepth))
        set(scopes)
    }

    static func remove(_ path: String) {
        set(current().filter { $0.path != path })
    }

    static func setDepth(_ depth: Int, for path: String) {
        set(current().map { $0.path == path ? VelaAppScope(path: path, depth: depth) : $0 })
    }

    static func restoreDefaults() {
        UserDefaults.standard.removeObject(forKey: storageKey)
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}

enum VelaSearchScopePaths {
    /// `url`'s path with "~" for the home folder.
    static func storedPath(for url: URL) -> String {
        let path = url.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + String(path.dropFirst(home.count)) }
        return path
    }

    /// A stored path made absolute: "~" read as the home folder, no
    /// trailing slash.
    static func expandedPath(_ stored: String) -> String {
        var expanded = NSString(string: stored).expandingTildeInPath
        while expanded.count > 1, expanded.hasSuffix("/") { expanded.removeLast() }
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }
}

// MARK: - Searched folders

/// The folders file search looks in, on the File search page: the home
/// folder, cloud storage and iCloud Drive until the user changes the list.
/// Each is stored with "~" for the home folder. An empty list searches
/// nothing; it never falls back to the defaults.
///
/// The home folder does not reach into ~/Library, which belongs to the Mac
/// and its apps: only a folder chosen inside it (cloud storage, iCloud
/// Drive) is searched there.
enum VelaFileScopes {
    static let storageKey = "velaFileSearchScopes"
    static let didChange = Notification.Name("VelaFileScopes.didChange")

    static let defaultScopes = [
        "~",
        "~/Library/CloudStorage",
        "~/Library/Mobile Documents/com~apple~CloudDocs",
    ]

    /// The list as stored, with "~". Safe to read from any thread.
    static func current() -> [String] {
        UserDefaults.standard.stringArray(forKey: storageKey) ?? defaultScopes
    }

    /// The list as absolute paths, one per folder.
    static func expandedCurrent() -> [String] {
        var seen = Set<String>()
        return current()
            .map(VelaSearchScopePaths.expandedPath)
            .filter { seen.insert($0.lowercased()).inserted }
    }

    static var isCustomized: Bool {
        UserDefaults.standard.object(forKey: storageKey) != nil
    }

    static func set(_ paths: [String]) {
        var seen = Set<String>()
        let cleaned = paths
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        UserDefaults.standard.set(cleaned, forKey: storageKey)
        postChange()
    }

    static func add(_ url: URL) {
        let path = VelaSearchScopePaths.storedPath(for: url)
        let paths = current()
        guard !paths.contains(where: { $0.caseInsensitiveCompare(path) == .orderedSame }) else { return }
        set(paths + [path])
    }

    static func remove(_ path: String) {
        set(current().filter { $0 != path })
    }

    static func restoreDefaults() {
        UserDefaults.standard.removeObject(forKey: storageKey)
        postChange()
    }

    /// What a search may return changed, so the launcher's file rows are
    /// re-run as for a new exclusion.
    private static func postChange() {
        NotificationCenter.default.post(name: didChange, object: nil)
        NotificationCenter.default.post(name: VelaFileExclusions.didChange, object: nil)
    }
}

// MARK: - Left out of search

/// Files and folders a search never returns. A pattern is one of:
///
/// - a folder or file path ("~/Library", "/Volumes/Backup"): it and
///   everything inside it;
/// - a path with wildcards ("~/Projects/*/build");
/// - a name with wildcards ("*.log"): any file or folder by that name, and
///   what is inside such a folder;
/// - a plain word ("node_modules"): any file or folder named that, with or
///   without its extension, and what is inside it.
///
/// Case never matters.
enum VelaFileExclusions {
    static let storageKey = "velaFileExclusions"
    static let didChange = Notification.Name("VelaFileExclusions.didChange")

    static func patterns() -> [String] {
        UserDefaults.standard.stringArray(forKey: storageKey) ?? []
    }

    static func set(_ patterns: [String]) {
        var seen = Set<String>()
        let cleaned = patterns
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        UserDefaults.standard.set(cleaned, forKey: storageKey)
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static func add(_ pattern: String) {
        set(patterns() + [pattern])
    }

    static func remove(_ pattern: String) {
        set(patterns().filter { $0 != pattern })
    }

    /// The matcher for the stored list and the searched folders
    /// (`VelaFileScopes`), rebuilt only when either changes. A file
    /// outside every searched folder is left out like a pattern's.
    static func matcher() -> VelaFileExclusionMatcher? {
        VelaFileExclusionMatcher.cached(for: patterns(), scopes: VelaFileScopes.expandedCurrent())
    }
}

final class VelaFileExclusionMatcher: @unchecked Sendable {
    private enum Rule {
        case pathPrefix(String)
        case pathWildcard(String)
        case nameWildcard(String)
        case name(String)
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cachedPatterns: [String] = []
    nonisolated(unsafe) private static var cachedScopes: [String]?
    nonisolated(unsafe) private static var cachedMatcher: VelaFileExclusionMatcher?

    /// `scopes`: absolute folders a path must sit in, or nil for anywhere.
    static func cached(for patterns: [String], scopes: [String]? = nil) -> VelaFileExclusionMatcher {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let cachedMatcher, cachedPatterns == patterns, cachedScopes == scopes { return cachedMatcher }
        let matcher = VelaFileExclusionMatcher(patterns: patterns, scopes: scopes)
        cachedPatterns = patterns
        cachedScopes = scopes
        cachedMatcher = matcher
        return matcher
    }

    private let rules: [Rule]
    /// Lowercased absolute folders, or nil when any path may be returned.
    private let scopeRoots: [String]?
    /// ~/Library, lowercased: reached only through a folder chosen inside it.
    private let libraryRoot: String

    init(patterns: [String], scopes: [String]? = nil) {
        scopeRoots = scopes?.map { root in
            var lowered = root.lowercased()
            while lowered.count > 1, lowered.hasSuffix("/") { lowered.removeLast() }
            return lowered
        }
        libraryRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .standardizedFileURL.path.lowercased()
        rules = patterns.compactMap { raw -> Rule? in
            let pattern = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pattern.isEmpty else { return nil }
            let hasWildcard = pattern.contains(where: { "*?[".contains($0) })
            if pattern.hasPrefix("/") || pattern.hasPrefix("~") {
                var expanded = NSString(string: pattern).expandingTildeInPath
                while expanded.count > 1, expanded.hasSuffix("/") { expanded.removeLast() }
                return hasWildcard ? .pathWildcard(expanded.lowercased()) : .pathPrefix(expanded.lowercased())
            }
            let name = pattern.lowercased()
            return hasWildcard ? .nameWildcard(name) : .name(name)
        }
    }

    /// Whether `path` (standardized, absolute) is left out: outside every
    /// searched folder, or matched by a pattern.
    func isExcluded(path: String) -> Bool {
        let lowered = path.lowercased()
        if let scopeRoots, !Self.isInside(lowered, scopeRoots: scopeRoots, libraryRoot: libraryRoot) { return true }
        guard !rules.isEmpty else { return false }
        let components = lowered.split(separator: "/").map(String.init)
        for rule in rules {
            switch rule {
            case .pathPrefix(let prefix):
                if lowered == prefix || lowered.hasPrefix(prefix + "/") { return true }
            case .pathWildcard(let pattern):
                if Self.fnmatches(pattern, lowered) || Self.fnmatches(pattern + "/*", lowered) { return true }
            case .nameWildcard(let pattern):
                if components.contains(where: { Self.fnmatches(pattern, $0) }) { return true }
            case .name(let name):
                for component in components {
                    if component == name { return true }
                    if (component as NSString).deletingPathExtension == name { return true }
                }
            }
        }
        return false
    }

    /// Whether `lowered` sits in one of `scopeRoots`. Inside ~/Library it
    /// counts only through a folder chosen in there (cloud storage, iCloud
    /// Drive), never through the home folder around it.
    static func isInside(_ lowered: String, scopeRoots: [String], libraryRoot: String) -> Bool {
        var closest: String?
        for root in scopeRoots where root == "/" || lowered == root || lowered.hasPrefix(root + "/") {
            if closest.map({ root.count > $0.count }) ?? true { closest = root }
        }
        guard let closest else { return false }
        if lowered == libraryRoot || lowered.hasPrefix(libraryRoot + "/") {
            return closest == libraryRoot || closest.hasPrefix(libraryRoot + "/")
        }
        return true
    }

    private static func fnmatches(_ pattern: String, _ value: String) -> Bool {
        pattern.withCString { patternPointer in
            value.withCString { valuePointer in
                fnmatch(patternPointer, valuePointer, FNM_CASEFOLD) == 0
            }
        }
    }
}
