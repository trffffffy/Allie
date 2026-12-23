import DroppyKit
import Foundation

/// What the launcher's own list is showing. Search is the only mode left:
/// the clipboard became a screen of its own (`ThunderstormClipboardScreen`),
/// reached by Tab, its command or its hotkey.
enum ThunderstormMode: String, CaseIterable, Equatable {
    case search

    var title: String {
        switch self {
        case .search:
            return String(localized: "Search")
        }
    }

    var symbolName: String {
        switch self {
        case .search:
            return "magnifyingglass"
        }
    }
}
