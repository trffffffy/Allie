import DroppyKit
import Foundation

/// Reads a folder's children for Thunderstorm's in-place browser, keeping
/// "Droppy could not read this" distinct from "there is nothing in here".
///
/// This type exists because the listing used to be one `try?` expression
/// falling back to `[]`. A permission denial, a missing folder and a genuinely
/// empty folder all rendered byte-identically as an empty list under a status
/// line that said a filter had rejected everything, so a user could not tell
/// the three apart and neither could anyone reading a bug report about it.
enum ThunderstormFolderReader {
    /// Prefetched onto every returned URL so row building never re-stats.
    /// Kept here, next to the read, so the reader and its consumer cannot drift.
    static let childResourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isPackageKey,
        .isSymbolicLinkKey,
        .isAliasFileKey,
        .localizedNameKey,
        .isHiddenKey
    ]

    /// `.failure` on any read error. Never collapse this into an empty array:
    /// that collapse is the regression this file was added to prevent.
    static func readChildren(
        of folderURL: URL,
        fileManager: FileManager = .default
    ) -> Result<[URL], any Error> {
        do {
            let urls = try fileManager.contentsOfDirectory(
                at: folderURL,
                includingPropertiesForKeys: Array(childResourceKeys),
                options: []
            )
            return .success(urls)
        } catch {
            return .failure(error)
        }
    }
}

/// Why a folder listing came back with no rows in it.
enum ThunderstormFolderListingEmptiness: Sendable, Equatable {
    /// The folder could not be read at all.
    case unreadable
    /// The folder was read and holds nothing Thunderstorm shows.
    case empty
    /// The folder was read and holds children, but the typed filter kept none.
    case filteredOut
}

/// The outcome of one folder listing: the rows to show, plus whether the read
/// itself failed.
struct ThunderstormFolderListing: Sendable, Equatable {
    var results: [ThunderstormSearchResult]
    var isUnreadable: Bool

    static let empty = ThunderstormFolderListing(results: [], isUnreadable: false)
    static let unreadable = ThunderstormFolderListing(results: [], isUnreadable: true)

    /// `nil` while the listing has rows, so callers only ask about empties.
    ///
    /// `hasFilter` is whether a query was applied to this listing, not whether
    /// the search field happens to hold text right now: the two differ for a
    /// beat while a drill-in clears the query.
    func emptiness(hasFilter: Bool) -> ThunderstormFolderListingEmptiness? {
        guard results.isEmpty else { return nil }
        if isUnreadable { return .unreadable }
        return hasFilter ? .filteredOut : .empty
    }
}
