import Foundation
import DroppyKit
import SwiftUI

enum ThunderstormIntegrationKind: String, Hashable {
    case widget
    case settings
}

enum ThunderstormBuiltInSettingsKind: String, Hashable {
    case droppyApp
    case dropletsLibrary
}

struct ThunderstormIntegrationDescriptor: Identifiable, Hashable {
    let id: String
    let kind: ThunderstormIntegrationKind
    let title: String
    let subtitle: String
    let detail: String
    let symbolName: String
    let keywords: [String]
    let preferredBodyHeight: CGFloat
    let extensionTypeRaw: String?
    let shelfWidgetTypeRaw: String?
    let builtInSettingsKind: ThunderstormBuiltInSettingsKind?
    let relatedDescriptorID: String?

    var extensionType: ExtensionType? {
        guard let extensionTypeRaw else { return nil }
        return ExtensionType(rawValue: extensionTypeRaw)
    }

    var shelfWidgetType: ShelfWidgetType? {
        guard let shelfWidgetTypeRaw else { return nil }
        return ShelfWidgetType(rawValue: shelfWidgetTypeRaw)
    }

    /// The icon a row or header for this surface wears: the droplet's or the
    /// widget's own catalog icon (or an installed droplet's bundle icon), the
    /// same picture Settings and the Store show. `nil` for Droppy's own
    /// settings row, which is not a droplet, and for a bundle with no
    /// compiled icon; those keep `symbolName`.
    @MainActor
    var iconSource: DropletIconSource? {
        switch kind {
        case .widget:
            guard let shelfWidgetType else { return nil }
            return ShelfWidgetsRegistry.descriptor(for: shelfWidgetType).iconSource
        case .settings:
            if builtInSettingsKind == .dropletsLibrary {
                return DropletIconCatalog.shared.contains(DropletIconKey.dropletStore)
                    ? .builtIn(DropletIconKey.dropletStore)
                    : nil
            }
            guard let extensionType, extensionType.hasThemedIcon else { return nil }
            return extensionType.themedIconSource
        }
    }

    var settingsAnchorID: String? {
        if let extensionType {
            return extensionDetailSettingsAnchorID(for: extensionType.anchorID)
        }

        switch builtInSettingsKind {
        case .droppyApp:
            return nil
        case .dropletsLibrary:
            return nil
        case .none:
            return nil
        }
    }

    var usesMeasuredThunderstormHeight: Bool {
        guard kind == .widget, let shelfWidgetType else { return false }

        switch shelfWidgetType {
        case .weather, .media, .voiceTranscribe, .highAlert, .terminal, .pomodoro, .camera, .systemStats:
            return true
        // Audio Control belongs with the LIST widgets, not the measured ones.
        // It is a scrolling picker whose content is empty whenever nothing is
        // playing, which is the exact shape that collapsed Thaw and Agents to
        // an empty bar before they were moved here.
        //
        // Remove Background fills its slot too: its root is a GeometryReader,
        // which under the measured layout's nil height proposal reports 10pt,
        // so the card was clipped to a sliver and the panel fell to its 120pt
        // floor. The fixed body height gives it a real square stage.
        case .files, .notifications, .tasksCalendar, .notes, .obsidian, .tasks, .thaw, .aiCodingHUD, .mechey, .clipboard, .ocr, .audioControl, .backgroundRemoval, .cleaner:
            return false
        default:
            // An external droplet's widget is measured only when it declared a
            // fixed content height; one that asked for the shelf's standard
            // height has nothing for Thunderstorm to measure against and is
            // previewed at the list height like Thaw and Agents.
            ShelfWidgetType.assertUnhandledIsDroplet(shelfWidgetType)
            return shelfWidgetType.dropletLayout?.contentHeight != nil
        }
    }
}

private extension ExtensionType {
    var anchorID: String {
        self == .finderServices ? "finder" : rawValue
    }
}
