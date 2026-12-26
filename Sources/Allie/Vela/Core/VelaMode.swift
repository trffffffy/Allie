import AllieKit
import Foundation

/// What the launcher's own list is showing. Search is the only mode left:
/// the clipboard became a screen of its own (`VelaClipboardScreen`),
/// reached by Tab, its command or its hotkey.
enum VelaMode: String, CaseIterable, Equatable {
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
