import DroppyKit
//
//  ThunderstormFavoritesStore.swift
//  Droppy
//
//  What is pinned to the top of the launcher's empty listing, in the order
//  it was pinned or rearranged: any entry (`ThunderstormEntryID`), an
//  application, a System Settings page, a command, a droplet's page.
//

import Foundation
import Combine

@MainActor
final class ThunderstormFavoritesStore: ObservableObject {
    static let shared = ThunderstormFavoritesStore()

    /// Every favourite by entry id. The readable backup copy watches it
    /// (`ThunderstormLibraryBackup.mirroredDefaultsKeys`): nothing else says
    /// when a favourite changes.
    static let storageKey = "thunderstormFavoriteEntries"
    /// The list before entry ids: `url:<bundle path>` for an application,
    /// `command:<id>` for a command. Read once to carry those pins over and
    /// never written, so an older version still finds its own pins.
    private static let previousKey = "thunderstormFavoriteKeys"
    /// The applications-only list before that, bare bundle paths.
    private static let legacyPathsKey = "thunderstormFavoriteApplicationPaths"

    @Published private(set) var keys: [String] {
        didSet { UserDefaults.standard.set(keys, forKey: Self.storageKey) }
    }

    private init() {
        let defaults = UserDefaults.standard
        if let stored = defaults.stringArray(forKey: Self.storageKey) {
            keys = stored
            return
        }
        var migrated: [String] = []
        let filePrefix = ThunderstormSearchResult.UsageIdentifier.file(path: "")
        if let previous = defaults.stringArray(forKey: Self.previousKey) {
            for key in previous {
                if key.hasPrefix(filePrefix) {
                    migrated.append(ThunderstormEntryID.app(path: String(key.dropFirst(filePrefix.count))))
                } else {
                    migrated.append(key)
                }
            }
        } else {
            for path in defaults.stringArray(forKey: Self.legacyPathsKey) ?? [] {
                migrated.append(ThunderstormEntryID.app(path: path))
            }
        }
        var seen = Set<String>()
        keys = migrated.filter { seen.insert($0).inserted }
    }

    var isEmpty: Bool { keys.isEmpty }

    /// The pinned commands' ids, in pinned order.
    var commandIDs: [String] {
        keys.compactMap(ThunderstormEntryID.commandID(of:))
    }

    func isFavorite(_ result: ThunderstormSearchResult) -> Bool {
        guard let key = Self.key(of: result) else { return false }
        return keys.contains(key)
    }

    func isFavorite(entryID: String) -> Bool {
        keys.contains(entryID)
    }

    func toggle(_ result: ThunderstormSearchResult) {
        guard let key = Self.key(of: result) else { return }
        if let existing = keys.firstIndex(of: key) {
            keys.remove(at: existing)
        } else {
            keys.append(key)
        }
    }

    func forget(_ entryID: String) {
        guard let index = keys.firstIndex(of: entryID) else { return }
        keys.remove(at: index)
    }

    /// Pins these after the ones already pinned, in this order, skipping
    /// any that already are (a backup import). Returns how many it pinned.
    @discardableResult
    func add(entryIDs: [String]) -> Int {
        var updated = keys
        var pinned = Set(keys)
        for entryID in entryIDs where !entryID.isEmpty && pinned.insert(entryID).inserted {
            updated.append(entryID)
        }
        let added = updated.count - keys.count
        if added > 0 { keys = updated }
        return added
    }

    /// Moves a favourite up (negative) or down (positive) past its
    /// neighbours in `visibleOrder`, the keys of the favourites on screen
    /// from top to bottom, stopping at the ends. A pin that is not on screen
    /// (its droplet switched off) keeps its place and is never counted as a
    /// step.
    func move(_ result: ThunderstormSearchResult, by delta: Int, visibleOrder: [String]) {
        guard let key = Self.key(of: result),
              let from = visibleOrder.firstIndex(of: key) else { return }
        let to = min(max(from + delta, 0), visibleOrder.count - 1)
        guard to != from else { return }
        let neighbour = visibleOrder[to]
        var reordered = keys
        guard let current = reordered.firstIndex(of: key) else { return }
        reordered.remove(at: current)
        guard let anchor = reordered.firstIndex(of: neighbour) else { return }
        reordered.insert(key, at: delta < 0 ? anchor : anchor + 1)
        keys = reordered
    }

    /// Forgets applications that are no longer installed. Anything else is
    /// kept while it cannot be shown (its droplet switched off, its
    /// extension being updated), so it comes back where it was; a deleted
    /// quicklink or extension is forgotten by `ThunderstormEntryStore`.
    func prune() {
        let fileManager = FileManager.default
        var kept: [String] = []
        for key in keys {
            if let path = ThunderstormEntryID.appPath(of: key), !fileManager.fileExists(atPath: path) {
                continue
            }
            kept.append(key)
        }
        if kept != keys { keys = kept }
    }

    /// Splits a listing into the favourites, in pinned order, and everything
    /// else in the order it came.
    func ordered(_ results: [ThunderstormSearchResult]) -> (favorites: [ThunderstormSearchResult], rest: [ThunderstormSearchResult]) {
        guard !keys.isEmpty else { return ([], results) }
        let pinned = Set(keys)
        var favoriteByKey: [String: ThunderstormSearchResult] = [:]
        var rest: [ThunderstormSearchResult] = []
        for result in results {
            if let key = Self.key(of: result), pinned.contains(key), favoriteByKey[key] == nil {
                favoriteByKey[key] = result
            } else {
                rest.append(result)
            }
        }
        var favorites: [ThunderstormSearchResult] = []
        for key in keys {
            if let result = favoriteByKey[key] { favorites.append(result) }
        }
        return (favorites, rest)
    }

    /// The key `result` is pinned under: its entry id. Nil for a row that is
    /// not an entry (a file, an answer, a query-only row). Whether a row may
    /// be pinned at all is `ThunderstormSearchModel.canFavorite`.
    static func key(of result: ThunderstormSearchResult) -> String? {
        result.entryID
    }
}
