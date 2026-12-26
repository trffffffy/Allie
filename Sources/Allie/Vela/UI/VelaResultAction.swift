import DroppyKit
import Foundation

enum ThunderstormResultAction: String, CaseIterable, Identifiable {
    case addToBasket
    case addToShelf
    case copyToClipboard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .addToBasket:
            return "Floating File Tray"
        case .addToShelf:
            return "File Tray"
        case .copyToClipboard:
            return String(localized: "Clipboard")
        }
    }

    var menuTitle: String {
        switch self {
        case .addToBasket:
            let destination = "Floating File Tray"
            return String(localized: "Add to \(destination)")
        case .addToShelf:
            let destination = "File Tray"
            return String(localized: "Add to \(destination)")
        case .copyToClipboard:
            return String(localized: "Copy to Clipboard")
        }
    }

    var symbolName: String {
        switch self {
        case .addToBasket:
            return "basket.fill"
        case .addToShelf:
            return "tray.and.arrow.down.fill"
        case .copyToClipboard:
            return "doc.on.clipboard.fill"
        }
    }
}
