import DroppyKit
import Foundation

struct ThunderstormDropletLibraryItem: Identifiable, Hashable {
    let extensionType: ExtensionType
    let isInstalled: Bool

    var id: String {
        "droplet:\(extensionType.rawValue)"
    }

    var title: String {
        extensionType.title
    }

    var subtitle: String {
        extensionType.subtitle
    }
}
