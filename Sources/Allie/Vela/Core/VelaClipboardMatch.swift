import DroppyKit
import Foundation

/// One clipboard entry as the launcher lists it: the entry, the words its
/// row shows, and a key that changes whenever anything the row draws does.
struct ThunderstormClipboardMatch: Identifiable, Hashable, Sendable {
    let item: ClipboardItem
    let title: String
    let subtitle: String
    let accessoryText: String?
    /// What the entry is, worked out once when the listing is built and
    /// read by the subtitle, the type filter, Open and the preview, so
    /// none of them reads a long clip again.
    let kind: ThunderstormClipboardKind?
    /// Pinned, favorite, tag and content in one string. `ClipboardItem`
    /// compares by id alone, so without this a row whose entry was pinned
    /// or retagged would compare equal to its old self and keep its old look.
    var stateKey: String = ""

    var id: String {
        "clipboard:\(item.id.uuidString)"
    }
}
