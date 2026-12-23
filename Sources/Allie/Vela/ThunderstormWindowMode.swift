import DroppyKit
import Foundation

/// How the panel opens. Full lists the favourites (pinned apps and commands)
/// and then every app under an empty field; compact opens as the search bar
/// alone and grows only once there is something to show.
enum ThunderstormWindowMode {
    static let compactKey = "thunderstormCompactWindow"

    /// Compact, unless ↓ opened the list under the compact bar for this open
    /// (`beginTemporaryExpansion`).
    static var isCompact: Bool {
        isCompactSetting && !isTemporarilyExpanded
    }

    /// The setting itself, whatever this open is doing.
    static var isCompactSetting: Bool {
        UserDefaults.standard.bool(forKey: compactKey)
    }

    /// ↓ on the empty compact bar: the full list, until the launcher starts
    /// over. Main thread only, like everything that reads it.
    nonisolated(unsafe) private(set) static var isTemporarilyExpanded = false

    static func beginTemporaryExpansion() {
        isTemporarilyExpanded = true
    }

    static func endTemporaryExpansion() {
        isTemporarilyExpanded = false
    }

    /// Return on a clipboard entry copies it instead of pasting it.
    static let returnCopiesKey = "thunderstormClipboardReturnCopies"

    static var returnCopiesClipboardItems: Bool {
        UserDefaults.standard.bool(forKey: returnCopiesKey)
    }
}
