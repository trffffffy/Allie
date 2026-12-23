import DroppyKit
import Foundation
import Observation

/// A folder placed on Home as a widget. Holds app/extension keys; the apps themselves are not owned
/// by the folder (removing the widget never deletes apps).
struct WidgetFolder: Identifiable, Hashable, Codable {
    var id: UUID
    var name: String
    var items: [String]
}

enum HomeWidget: Identifiable, Hashable {
    case builtin(String)
    case extensionWidget(dropletID: String, widgetID: String)
    /// A single app tile: any Apps-tile key (`NotchSection` raw value, `extension:<id>`, or the
    /// Extensions window key `__extensions__`).
    case app(key: String)
    /// A folder widget backed by `WidgetShelfStore.folders`.
    case folder(id: UUID)

    var id: String {
        switch self {
        case .builtin(let key): "builtin:\(key)"
        case .extensionWidget(let dropletID, let widgetID): "extension:\(dropletID):\(widgetID)"
        case .app(let key): "app:\(key)"
        case .folder(let id): "folder:\(id.uuidString)"
        }
    }

    var builtinKey: String? {
        guard case .builtin(let key) = self else { return nil }
        return key
    }

    var appKey: String? {
        guard case .app(let key) = self else { return nil }
        return key
    }

    var folderID: UUID? {
        guard case .folder(let id) = self else { return nil }
        return id
    }

    static func decode(_ id: String) -> HomeWidget? {
        if id.hasPrefix("builtin:") { return .builtin(String(id.dropFirst("builtin:".count))) }
        if id.hasPrefix("app:") { return .app(key: String(id.dropFirst("app:".count))) }
        if id.hasPrefix("folder:") {
            let raw = String(id.dropFirst("folder:".count))
            guard let uuid = UUID(uuidString: raw) else { return nil }
            return .folder(id: uuid)
        }
        if id.hasPrefix("extension:") {
            let parts = id.dropFirst("extension:".count).split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
            return .extensionWidget(dropletID: parts[0], widgetID: parts[1])
        }
        // Round 1's v1 store kept built-in widget keys bare ("music", "weather", …).
        if WidgetShelfStore.builtInKeys.contains(id) { return .builtin(id) }
        return nil
    }
}

@MainActor
@Observable
final class WidgetShelfStore {
    static let shared = WidgetShelfStore()
    /// Home is a column grid: 7 columns of 88pt (plus 12pt gaps) fill the ~732pt body.
    static let maxColumns = 7

    static let builtInKeys = ["music", "weather", "calendar", "timer", "system", "clipboard"]

    private(set) var items: [HomeWidget]
    private(set) var folders: [UUID: WidgetFolder]
    /// Column span per widget id (persisted together with the layout).
    private(set) var spans: [String: Int]
    var isCustomizing = false

    private let storageKey = "allie.home.widgets.v2"
    private let legacyStorageKey = "allie.home.widgets.v1"

    private struct StoredWidget: Codable {
        var id: String
        var columns: Int
        var folderName: String?
        var folderItems: [String]?
    }

    private struct Snapshot {
        var items: [HomeWidget]
        var folders: [UUID: WidgetFolder]
        var spans: [String: Int]
    }

    @ObservationIgnored private var editingSnapshot: Snapshot?

    private init() {
        items = []
        folders = [:]
        spans = [:]

        if let data = UserDefaults.standard.data(forKey: storageKey),
           let stored = try? JSONDecoder().decode([StoredWidget].self, from: data) {
            apply(stored, limitItems: false)
        } else if let ids = UserDefaults.standard.stringArray(forKey: legacyStorageKey) {
            // Migrate round 1's string layout: default spans, capped at three widgets as before.
            var seen = Set<String>()
            let migrated = ids.compactMap(HomeWidget.decode).filter { seen.insert($0.id).inserted }
                .filter { if case .builtin(let key) = $0 { Self.builtInKeys.contains(key) } else { true } }
                .prefix(3).map { $0 }
            for widget in migrated {
                items.append(widget)
                spans[widget.id] = defaultSpan(for: widget)
            }
        } else {
            // Fresh installs start with the music player. An explicitly saved empty array stays empty.
            items = [.builtin("music")]
            spans[HomeWidget.builtin("music").id] = 3
        }
    }

    private func apply(_ stored: [StoredWidget], limitItems: Bool) {
        var seen = Set<String>()
        for entry in stored {
            guard let widget = HomeWidget.decode(entry.id), seen.insert(widget.id).inserted else { continue }
            if case .builtin(let key) = widget, !Self.builtInKeys.contains(key) { continue }
            if case .folder(let id) = widget {
                let folder = WidgetFolder(id: id, name: entry.folderName ?? "Folder", items: entry.folderItems ?? [])
                folders[id] = folder
            }
            let allowed = allowedSpans(for: widget)
            let clamped = allowed.min { abs($0 - entry.columns) < abs($1 - entry.columns) } ?? 1
            let remaining = Self.maxColumns - usedColumns
            let chosen: Int
            if clamped <= remaining {
                chosen = clamped
            } else if let fit = allowed.last(where: { $0 <= remaining }) {
                // Store was older/hand-edited: shrink to what still fits instead of overflowing.
                chosen = fit
            } else {
                continue
            }
            items.append(widget)
            spans[widget.id] = chosen
        }
    }

    // MARK: Geometry / sizes

    /// Allowed column spans per widget type (the widget size table).
    func allowedSpans(for widget: HomeWidget) -> [Int] {
        switch widget {
        case .builtin(let key):
            switch key {
            case "music", "calendar": return [3, 4]
            case "weather", "timer", "system", "clipboard": return [2, 3]
            default: return [2, 3]
            }
        case .extensionWidget: return [2, 3]
        case .app: return [1]
        case .folder: return [1, 2]
        }
    }

    func defaultSpan(for widget: HomeWidget) -> Int {
        switch widget {
        case .builtin(let key):
            switch key {
            case "music", "calendar": return 3
            case "weather", "timer", "system", "clipboard": return 2
            default: return 2
            }
        case .extensionWidget: return 3
        case .app: return 1
        case .folder: return 1
        }
    }

    func span(for widget: HomeWidget) -> Int {
        resolvedSpan(for: widget, overriding: nil)
    }

    private func resolvedSpan(for widget: HomeWidget,
                              overriding override: (widgetID: String, columns: Int)?) -> Int {
        let allowed = allowedSpans(for: widget)
        let raw: Int
        if let override, override.widgetID == widget.id {
            raw = override.columns
        } else {
            raw = spans[widget.id] ?? defaultSpan(for: widget)
        }
        if allowed.contains(raw) { return raw }
        return allowed.min { abs($0 - raw) < abs($1 - raw) } ?? 1
    }

    /// Wrapped grid placements: consecutive 1-col App/Folder items stack 2-high in a single column.
    struct WidgetPlacement: Identifiable {
        let widget: HomeWidget
        let bottomWidget: HomeWidget?
        let span: Int
        let column: Int
        var id: String {
            if let bottomWidget { return "\(widget.id)+\(bottomWidget.id)" }
            return widget.id
        }
        var isStacked: Bool { bottomWidget != nil || (span == 1 && (widget.appKey != nil || widget.folderID != nil)) }
    }

    struct WidgetRow {
        var placements: [WidgetPlacement] = []
        var columns: Int = 0
    }

    private func isStackableTile(_ widget: HomeWidget,
                                 overriding override: (widgetID: String, columns: Int)? = nil) -> Bool {
        guard resolvedSpan(for: widget, overriding: override) == 1 else { return false }
        switch widget {
        case .app, .folder: return true
        default: return false
        }
    }

    func rowLayout() -> (rows: [WidgetRow], used: Int) {
        rowLayout(overriding: nil)
    }

    private func rowLayout(overriding spanOverride: (widgetID: String, columns: Int)?) -> (rows: [WidgetRow], used: Int) {
        var row = WidgetRow()
        var index = 0
        while index < items.count {
            let first = items[index]
            if isStackableTile(first, overriding: spanOverride),
               index + 1 < items.count,
               isStackableTile(items[index + 1], overriding: spanOverride) {
                let second = items[index + 1]
                row.placements.append(WidgetPlacement(widget: first, bottomWidget: second, span: 1, column: row.columns))
                row.columns += 1
                index += 2
            } else {
                let widgetSpan = min(resolvedSpan(for: first, overriding: spanOverride), Self.maxColumns)
                row.placements.append(WidgetPlacement(widget: first, bottomWidget: nil, span: widgetSpan, column: row.columns))
                row.columns += widgetSpan
                index += 1
            }
        }
        let rows = row.placements.isEmpty ? [] : [row]
        return (rows, max(row.columns, 1))
    }

    var usedColumns: Int {
        guard !items.isEmpty else { return 0 }
        return rowLayout().rows.first?.columns ?? 0
    }

    var remainingColumns: Int { max(0, Self.maxColumns - usedColumns) }

    /// Whether adding a 1-column App/Folder can pair into a half-filled column without costing a column.
    private var hasOpenHalfStack: Bool {
        guard let last = items.last, isStackableTile(last) else { return false }
        return rowLayout().rows.first?.placements.last?.bottomWidget == nil && rowLayout().rows.first?.placements.last?.span == 1
    }

    /// The size label used in context menus.
    static func spanTitle(_ span: Int) -> String {
        switch span {
        case 1: "Small"
        case 2: "Small"
        case 3: "Medium"
        case 4: "Large"
        default: "\(span) columns"
        }
    }

    /// Context-menu size label derived from the widget's allowed span table.
    func sizeLabel(for span: Int, widget: HomeWidget) -> String {
        let allowed = allowedSpans(for: widget).sorted()
        if allowed.count >= 2, span == allowed.last {
            return allowed.last == 4 ? "Large" : "Medium"
        }
        return span <= 2 ? "Small" : "Medium"
    }

    /// Whether adding `widget` (if not already present) is possible within the column capacity.
    func canAdd(_ widget: HomeWidget) -> Bool {
        guard !items.contains(widget), isAvailable(widget) else { return false }
        let remaining = remainingColumns
        if (widget.appKey != nil || widget.folderID != nil), hasOpenHalfStack {
            return true
        }
        return allowedSpans(for: widget).contains { $0 <= remaining }
    }

    /// Whether the widget's toggle in a picker is blocked (add would exceed capacity).
    func isBlocked(_ widget: HomeWidget) -> Bool {
        !items.contains(widget) && !canAdd(widget)
    }

    // MARK: Folders

    func folder(for id: UUID?) -> WidgetFolder? {
        guard let id else { return nil }
        return folders[id]
    }

    func folderItems(_ id: UUID) -> [String] {
        folders[id]?.items ?? []
    }

    func title(for widget: HomeWidget) -> String {
        switch widget {
        case .builtin(let key):
            return switch key {
            case "music": "Music"
            case "weather": "Weather"
            case "calendar": "Calendar"
            case "timer": "Timer"
            case "system": "System Status"
            case "clipboard": "Clipboard"
            default: "Widget"
            }
        case .extensionWidget(let dropletID, let widgetID):
            guard let loaded = ExtensionManager.shared.loadedExtensions[dropletID],
                  let provider = loaded.droplet as? any ShelfWidgetProviding,
                  let descriptor = provider.widgetDescriptors.first(where: { $0.id.rawValue == widgetID }) else {
                return "Unavailable Widget"
            }
            return descriptor.title
        case .app(let key):
            return LaunchpadCatalog.title(for: key)
        case .folder(let id):
            return folders[id]?.name ?? "Folder"
        }
    }

    /// A short label for the narrow tile under App / Folder widgets.
    var availableExtensions: [HomeWidget] {
        ExtensionManager.shared.loadedExtensions.values
            .filter { loaded in
                loaded.isEnabled && loaded.host.grantedCapabilities.contains(.shelfRead)
                    && loaded.manifest.capabilities.contains(DropletPermission.shelfRead.rawValue)
            }
            .sorted { $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending }
            .flatMap { loaded -> [HomeWidget] in
                guard let provider = loaded.droplet as? any ShelfWidgetProviding else { return [] }
                return provider.widgetDescriptors.compactMap { descriptor in
                    // The SDK requires both row modes to be declared. Refuse incomplete descriptors
                    // rather than squeezing an extension view into a size it never promised to support.
                    guard descriptor.layoutTraits.preferredSoloWidth != nil,
                          descriptor.layoutTraits.preferredPairedWidth != nil else { return nil }
                    return .extensionWidget(dropletID: loaded.id, widgetID: descriptor.id.rawValue)
                }
            }
    }

    // MARK: Mutations

    func add(_ widget: HomeWidget) {
        guard !items.contains(widget), isAvailable(widget) else { return }
        let remaining = remainingColumns
        let allowed = allowedSpans(for: widget).sorted()
        let preferred = defaultSpan(for: widget)
        let chosen: Int
        if (widget.appKey != nil || widget.folderID != nil), hasOpenHalfStack {
            chosen = 1
        } else if allowed.contains(preferred), preferred <= remaining {
            chosen = preferred
        } else if let fit = allowed.last(where: { $0 <= remaining }) {
            chosen = fit
        } else {
            return
        }
        items.append(widget)
        spans[widget.id] = chosen
        persist()
    }

    /// Adds a new folder widget and returns its id (nil when no column or open stack slot is free).
    func addFolder(named baseName: String = "Folder") -> UUID? {
        guard remainingColumns >= 1 || hasOpenHalfStack else { return nil }
        var name = baseName
        var suffix = 2
        let existingNames = Set(items.compactMap { widget -> String? in
            guard case .folder(let id) = widget else { return nil }
            return folders[id]?.name
        })
        while existingNames.contains(name) {
            name = "\(baseName) \(suffix)"
            suffix += 1
        }
        let folder = WidgetFolder(id: UUID(), name: name, items: [])
        folders[folder.id] = folder
        let widget = HomeWidget.folder(id: folder.id)
        items.append(widget)
        spans[widget.id] = 1
        persist()
        return folder.id
    }

    func remove(_ widget: HomeWidget) {
        guard let index = items.firstIndex(of: widget) else { return }
        items.remove(at: index)
        spans[widget.id] = nil
        if case .folder(let id) = widget { folders[id] = nil }
        persist()
    }

    func toggle(_ widget: HomeWidget) {
        if items.contains(widget) { remove(widget) } else { add(widget) }
    }

    /// App widget picker: switches an App widget to another app key without changing its column span.
    func setAppKey(from old: HomeWidget, to key: String) {
        guard case .app = old else { return }
        let newWidget = HomeWidget.app(key: key)
        guard newWidget != old, items.contains(old) else { return }
        let oldSpan = spans[old.id]
        if let existing = items.firstIndex(of: newWidget) {
            items.remove(at: existing)
            spans[newWidget.id] = nil
        }
        guard let newIndex = items.firstIndex(of: old) else { return }
        items[newIndex] = newWidget
        spans[old.id] = nil
        spans[newWidget.id] = oldSpan ?? 1
        persist()
    }

    func canSetSpan(_ columns: Int, for widget: HomeWidget) -> Bool {
        guard items.contains(widget), allowedSpans(for: widget).contains(columns) else { return false }
        let projected = rowLayout(overriding: (widgetID: widget.id, columns: columns)).rows.first?.columns ?? 0
        return projected <= Self.maxColumns
    }

    func setSpan(_ columns: Int, for widget: HomeWidget) {
        let current = span(for: widget)
        guard columns != current, canSetSpan(columns, for: widget) else { return }
        spans[widget.id] = columns
        persist()
    }

    func renameFolder(id: UUID, to rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let folder = folders[id] else { return }
        let name = trimmed.isEmpty ? folder.name : trimmed
        guard name != folder.name else { return }
        folders[id] = WidgetFolder(id: id, name: name, items: folder.items)
        persist()
    }

    func setFolderItems(id: UUID, items newItems: [String]) {
        guard let folder = folders[id], folder.items != newItems else { return }
        folders[id] = WidgetFolder(id: id, name: folder.name, items: newItems)
        persist()
    }

    func toggleFolderItem(id: UUID, key: String) {
        guard let folder = folders[id] else { return }
        var items = folder.items
        if let index = items.firstIndex(of: key) {
            items.remove(at: index)
        } else {
            items.append(key)
        }
        folders[id] = WidgetFolder(id: id, name: folder.name, items: items)
        persist()
    }

    func move(_ widgetID: String, before targetID: String) {
        guard widgetID != targetID,
              let source = items.firstIndex(where: { $0.id == widgetID }),
              let target = items.firstIndex(where: { $0.id == targetID }) else { return }
        let item = items.remove(at: source)
        let adjustedTarget = items.firstIndex(where: { $0.id == targetID }) ?? target
        items.insert(item, at: adjustedTarget)
        persist()
    }

    /// Moves the dragged widget after the target (used when dropping on the right half).
    func move(_ widgetID: String, after targetID: String) {
        guard widgetID != targetID,
              let source = items.firstIndex(where: { $0.id == widgetID }),
              items.contains(where: { $0.id == targetID }) else { return }
        let item = items.remove(at: source)
        guard let adjustedTarget = items.firstIndex(where: { $0.id == targetID }) else {
            items.append(item)
            persist()
            return
        }
        items.insert(item, at: min(adjustedTarget + 1, items.count))
        persist()
    }

    // MARK: Edit session (Cancel restores, Confirm keeps)

    func beginEditing() {
        editingSnapshot = Snapshot(items: items, folders: folders, spans: spans)
        isCustomizing = true
    }

    func cancelEditing() {
        if let snapshot = editingSnapshot {
            items = snapshot.items
            folders = snapshot.folders
            spans = snapshot.spans
            persist()
        }
        editingSnapshot = nil
        isCustomizing = false
    }

    func confirmEditing() {
        editingSnapshot = nil
        isCustomizing = false
        persist()
    }

    func reconcileInstalledExtensions() {
        defer { AllieDropletHostFactory.syncInstallStates() }
        let availableWidgets = Set(availableExtensions.map(\.id))
        let availableAppKeys = Set(ExtensionManager.shared.installedItems.map { LaunchpadKeys.extensionKey($0.id) })
        let next = items.filter { item in
            switch item {
            case .builtin: true
            case .extensionWidget: availableWidgets.contains(item.id)
            case .app(let key):
                if LaunchpadKeys.extensionID(for: key) != nil { availableAppKeys.contains(key) } else { true }
            case .folder: true
            }
        }
        guard next != items else { return }
        items = next
        persist()
    }

    private func isAvailable(_ widget: HomeWidget) -> Bool {
        switch widget {
        case .builtin(let key): Self.builtInKeys.contains(key)
        case .extensionWidget: availableExtensions.contains(widget)
        case .app(let key): LaunchpadCatalog.allAppKeys().contains(key)
        case .folder(let id): folders[id] != nil
        }
    }

    private func persist() {
        let stored: [StoredWidget] = items.map { widget in
            var folderName: String?
            var folderItems: [String]?
            if case .folder(let id) = widget, let folder = folders[id] {
                folderName = folder.name
                folderItems = folder.items
            }
            return StoredWidget(id: widget.id, columns: span(for: widget),
                                folderName: folderName, folderItems: folderItems)
        }
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}
