import DroppyKit
import Foundation

/// One app alias as versions before the entry store kept it: the bundle's
/// standardized path and the alias, stored as a JSON array under
/// `AppPreferenceKey.thunderstormAppAliases`.
///
/// Aliases now hang off entry ids for every kind of entry
/// (`ThunderstormEntryStore`). This shape is only read, once, to carry the
/// old aliases over; the old key is left as it was so an older Droppy still
/// finds its own.
struct ThunderstormAppAlias: Codable, Equatable, Identifiable, Hashable {
    var id: UUID
    var path: String
    var alias: String
}
