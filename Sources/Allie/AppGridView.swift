import AppKit
import SwiftUI

// MARK: - App / extension key helpers

enum LaunchpadKeys {
    /// The Extensions window itself, placeable as an App widget / folder item.
    static let extensionsStore = "__extensions__"

    static func extensionKey(_ id: String) -> String { "extension:\(id)" }

    static func extensionID(for key: String) -> String? {
        key.hasPrefix("extension:") ? String(key.dropFirst("extension:".count)) : nil
    }
}

/// Shared Launchpad entry calculation for the Apps page, Home App/Folder widgets and the edit shelf.
@MainActor
enum LaunchpadCatalog {
    static func visibleEntries() -> [LaunchpadEntry] {
        let saved = AppSettings.shared.launchpadEntries
        let builtIns = NotchSection.featurePages.map(\.rawValue)
        let installed = ExtensionManager.shared.installedItems.map { LaunchpadKeys.extensionKey($0.id) }
        let shownExtensionKeys = AppSettings.shared.showExtensionsInFeaturePage ? Set(installed) : []
        let available = Set(builtIns).union(installed)
        var seen = Set<String>()
        var result: [LaunchpadEntry] = []

        for entry in saved {
            switch entry {
            case .feature(let key):
                guard available.contains(key),
                      !key.hasPrefix("extension:") || shownExtensionKeys.contains(key),
                      seen.insert(key).inserted else { continue }
                result.append(.feature(key))
            case .folder(let id, let name, let items):
                let visibleItems = items.filter { key in
                    available.contains(key) &&
                    (!key.hasPrefix("extension:") || shownExtensionKeys.contains(key)) &&
                    seen.insert(key).inserted
                }
                if !visibleItems.isEmpty || items.isEmpty {
                    result.append(.folder(id: id, name: name, items: visibleItems))
                }
            }
        }

        for key in builtIns where seen.insert(key).inserted { result.append(.feature(key)) }
        for key in installed where shownExtensionKeys.contains(key) && seen.insert(key).inserted {
            result.append(.feature(key))
        }
        return result
    }

    /// Every app/extension key that can be an App widget or a folder item: the flattened apps grid
    /// entries plus the Extensions window tile itself.
    static func allAppKeys() -> [String] {
        var keys: [String] = []
        var seen = Set<String>()
        func append(_ key: String) {
            guard key != LaunchpadKeys.extensionsStore, seen.insert(key).inserted else { return }
            keys.append(key)
        }
        for entry in visibleEntries() {
            switch entry {
            case .feature(let key): append(key)
            case .folder(_, _, let items): items.forEach(append)
            }
        }
        // Installed extensions are always placeable even if hidden from the Apps grid.
        for item in ExtensionManager.shared.installedItems {
            append(LaunchpadKeys.extensionKey(item.id))
        }
        if seen.insert(LaunchpadKeys.extensionsStore).inserted {
            keys.append(LaunchpadKeys.extensionsStore)
        }
        return keys
    }

    static func title(for key: String) -> String {
        if let page = NotchSection(rawValue: key) { return page.title }
        if key == LaunchpadKeys.extensionsStore { return "Extensions" }
        if let id = LaunchpadKeys.extensionID(for: key) {
            if let item = ExtensionManager.shared.installedItems.first(where: { $0.id == id }) {
                return item.name
            }
            if let loaded = ExtensionManager.shared.loadedExtensions[id] {
                return loaded.manifest.name
            }
            if let item = ExtensionManager.shared.catalog.first(where: { $0.id == id }) {
                return item.name
            }
            return "Extension"
        }
        return key
    }

    /// Whether the key opens a built-in island page directly.
    static func isBuiltInPage(_ key: String) -> Bool {
        NotchSection(rawValue: key) != nil && NotchSection(rawValue: key) != .features
    }
}

// MARK: - Shared app icon

/// One icon renderer for Apps, Extensions, folders and Home App/Folder widgets.
struct AppIconView: View {
    let key: String
    let side: CGFloat

    var body: some View {
        if let page = NotchSection(rawValue: key) {
            FeatureIcon(page: page, side: side)
        } else if key == LaunchpadKeys.extensionsStore {
            ExtensionsAppIcon(side: side)
        } else if let id = LaunchpadKeys.extensionID(for: key),
                  let image = Self.extensionImage(id: id) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: max(5, side * 0.22), style: .continuous))
        } else {
            Image(systemName: "puzzlepiece.extension.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: side * 0.8, height: side * 0.8)
                .foregroundStyle(DesignTokens.Palette.textSecondary)
                .frame(width: side, height: side)
        }
    }

    private static func extensionImage(id: String) -> NSImage? {
        if let item = ExtensionManager.shared.installedItems.first(where: { $0.id == id }),
           let image = ExtensionManager.shared.iconImage(for: item) {
            return image
        }
        if let item = ExtensionManager.shared.catalog.first(where: { $0.id == id }),
           let image = ExtensionManager.shared.iconImage(for: item) {
            return image
        }
        return nil
    }
}

/// The bundled Extensions artwork (BentoKit glyph) as a normal app tile icon.
struct ExtensionsAppIcon: View {
    let side: CGFloat

    private static let icon: NSImage? = {
        guard let url = Bundle.main.url(forResource: "Extensions", withExtension: "webp", subdirectory: "FeatureIcons") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }()

    var body: some View {
        Group {
            if let icon = Self.icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "puzzlepiece.extension.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(side * 0.18)
                    .foregroundStyle(DesignTokens.Palette.textPrimary)
            }
        }
        .frame(width: side, height: side)
    }
}

// MARK: - Shared cell

/// Fixed-size app cell: icon + centered, tail-truncated label (1–2 lines). Cell width never depends
/// on the label, so icons never touch.
@MainActor
struct AppGridCell: View {
    let key: String
    let title: String?
    let iconSide: CGFloat
    let labelFont: Font

    init(key: String, title: String? = nil, iconSide: CGFloat = DesignTokens.Size.appIcon,
         labelFont: Font = DesignTokens.Fonts.appLabel) {
        self.key = key
        self.title = title ?? LaunchpadCatalog.title(for: key)
        self.iconSide = iconSide
        self.labelFont = labelFont
    }

    var body: some View {
        VStack(spacing: 6) {
            AppIconView(key: key, side: iconSide)
                .frame(width: iconSide, height: iconSide)
            if let title {
                Text(title)
                    .font(labelFont)
                    .foregroundStyle(DesignTokens.Palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .truncationMode(.tail)
                    .frame(width: DesignTokens.Size.appCellWidth - 6, height: DesignTokens.Size.appLabelHeight, alignment: .top)
            }
        }
        .frame(width: DesignTokens.Size.appCellWidth, height: DesignTokens.Size.appRowHeight, alignment: .top)
        .contentShape(Rectangle())
    }
}

// MARK: - Shared 2-row horizontal grid

/// ONE grid for the Apps page, the Extensions window and folder contents.
/// Exactly 2 fixed rows (`LazyHGrid`), horizontally scrolling with column snapping and no
/// half-clipped columns. The caller frames it to the hugged visible columns. Mouse-wheel steps
/// arriving through `WheelScrollStore` move it one column at a time.
@MainActor
struct AppGridView<Cell: View>: View {
    let ids: [String]
    let regionID: String?
    let regionActive: Bool
    let cell: (String) -> Cell
    @State private var columnIndex = 0
    @State private var scrolledID: String?

    init(ids: [String], regionID: String? = nil, regionActive: Bool = true,
         @ViewBuilder cell: @escaping (String) -> Cell) {
        self.ids = ids
        self.regionID = regionID
        self.regionActive = regionActive
        self.cell = cell
    }

    private let rowCount = DesignTokens.Size.appRows

    private var rows: [GridItem] {
        Array(repeating: GridItem(.fixed(DesignTokens.Size.appRowHeight),
                                  spacing: DesignTokens.Size.appRowGap, alignment: .top),
              count: max(1, rowCount))
    }

    private var gridHeight: CGFloat {
        CGFloat(rowCount) * DesignTokens.Size.appRowHeight
            + CGFloat(max(0, rowCount - 1)) * DesignTokens.Size.appRowGap
    }

    private var columnCount: Int { max(1, (ids.count + rowCount - 1) / rowCount) }

    private var currentColumn: Int {
        if let id = scrolledID, let index = ids.firstIndex(of: id) {
            return min(max(index / rowCount, 0), columnCount - 1)
        }
        return min(max(columnIndex, 0), columnCount - 1)
    }

    var body: some View {
        let step = regionID.flatMap { WheelScrollStore.shared.steps[$0] } ?? 0
        let scroll = ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(rows: rows, spacing: DesignTokens.Size.appColumnGap) {
                ForEach(ids, id: \.self) { id in
                    cell(id)
                        .frame(width: DesignTokens.Size.appCellWidth,
                               height: DesignTokens.Size.appRowHeight, alignment: .top)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $scrolledID, anchor: .leading)
        .scrollIndicators(.hidden)
        .frame(height: gridHeight)
        .onChange(of: step) { old, new in
            let delta = new - old
            guard delta != 0, !ids.isEmpty else { return }
            let target = currentColumn + delta
            guard target >= 0, target < columnCount, target != currentColumn else { return }
            columnIndex = target
            let targetID = ids[min(ids.count - 1, target * rowCount)]
            withIslandAnimation(Motion.open) {
                scrolledID = targetID
            }
        }

        if let regionID {
            scroll.scrollRegion(regionID, kind: .horizontalScroll, enabled: regionActive)
        } else {
            scroll
        }
    }
}
