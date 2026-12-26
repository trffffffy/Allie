import DroppyKit
import Foundation

/// Usage boosts projected onto standardized filesystem paths, for the bulk
/// scorers that only ever hold a path.
///
/// `ThunderstormUsageStore` is keyed by `ThunderstormSearchResult.id`, so a file
/// at `/Applications/Safari.app` is stored under `url:/Applications/Safari.app`.
/// The app index, the path index and the folder-browse row builder all score
/// from a bare `entry.path`, and all three used to index the store's dictionary
/// with that bare path directly. It never matched, so the frequently-opened
/// bonus silently never reached any file, folder or app result.
///
/// This is a distinct type rather than another `[String: Double]` precisely so
/// that mistake cannot come back: the raw identifier-keyed dictionary no longer
/// type-checks where a path-keyed one is expected, so re-introducing the bug is
/// a compile error rather than a silent zero. The projection itself lives in
/// `ThunderstormUsageStore.fileBoosts()`, which is the single place that knows
/// how an identifier maps back to a path.
struct ThunderstormPathBoosts: Sendable {
    static let empty = ThunderstormPathBoosts(pathValues: [:])

    private let pathValues: [String: Double]

    /// `pathValues` must be keyed by standardized filesystem paths, matching the
    /// `path` form `ThunderstormSearchResult.UsageIdentifier.file(path:)` takes.
    init(pathValues: [String: Double]) {
        self.pathValues = pathValues
    }

    var isEmpty: Bool { pathValues.isEmpty }

    /// Zero for anything unknown, so scoring never has to unwrap.
    subscript(path: String) -> Double {
        pathValues[path] ?? 0
    }
}
