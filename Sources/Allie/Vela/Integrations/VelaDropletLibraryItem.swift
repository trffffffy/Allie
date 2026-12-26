import AllieKit
import Foundation

struct VelaDropletLibraryItem: Identifiable, Hashable {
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
