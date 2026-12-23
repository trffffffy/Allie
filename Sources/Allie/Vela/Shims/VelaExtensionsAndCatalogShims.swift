import AppKit
import DroppyKit
import SwiftUI

// MARK: - Extension registry & types

enum ExtensionGroup: String, CaseIterable, Identifiable, Hashable, Sendable {
    case productivity
    case media
    case system
    case utilities

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

protocol ExtensionDefinition {}

struct ExtensionDescriptor: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let symbolName: String
    let group: ExtensionGroup?

    init(id: String, title: String, subtitle: String = "", symbolName: String = "puzzlepiece.extension", group: ExtensionGroup? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.group = group
    }
}

enum ExtensionType: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case todo
    case windowSnap
    case elementCapture
    case voiceTranscribe
    case notificationHUD
    case quickshare
    case terminalNotch
    case localsend
    case ring
    case emojiPicker
    case macDuo
    case cleaner
    case windowSwitcher
    case mcp
    case camera
    case betterMice
    case caffeine
    case pomodoro
    case aiBackgroundRemoval
    case alfred
    case finder
    case finderServices
    case lyrics
    case spotify
    case ffmpegVideoCompression
    case ghostscriptPDFCompression
    case fileConverter
    case appleMusic
    case thunderstorm
    case kaset
    case notes
    case obsidian
    case meetingControls
    case thaw
    case aiCodingHUD
    case mechey
    case weather
    case systemStats
    case ocr
    case audioControl

    var id: String { rawValue }

    var title: String {
        switch self {
        case .todo: return "To-Do"
        case .windowSnap: return "Window Snap"
        case .elementCapture: return "Element Capture"
        case .voiceTranscribe: return "Voice Transcribe"
        case .notificationHUD: return "Notification HUD"
        case .quickshare: return "Quickshare"
        case .terminalNotch: return "Terminal Notch"
        case .localsend: return "LocalSend"
        case .ring: return "Ring"
        case .emojiPicker: return "Emoji Picker"
        case .macDuo: return "Mac Duo"
        case .cleaner: return "Cleaner"
        case .windowSwitcher: return "Window Switcher"
        case .mcp: return "MCP"
        case .camera: return "Camera"
        case .betterMice: return "Better Mice"
        case .caffeine: return "Caffeine"
        case .pomodoro: return "Pomodoro"
        case .aiBackgroundRemoval: return "AI Background Removal"
        case .alfred: return "Alfred"
        case .finder: return "Finder"
        case .finderServices: return "Finder Services"
        case .lyrics: return "Lyrics"
        case .spotify: return "Spotify"
        case .ffmpegVideoCompression: return "Video Compression"
        case .ghostscriptPDFCompression: return "PDF Compression"
        case .fileConverter: return "File Converter"
        case .appleMusic: return "Apple Music"
        case .thunderstorm: return "Vela"
        case .kaset: return "Kaset"
        case .notes: return "Notes"
        case .obsidian: return "Obsidian"
        case .meetingControls: return "Meeting Controls"
        case .thaw: return "Thaw"
        case .aiCodingHUD: return "AI Coding HUD"
        case .mechey: return "Mechey"
        case .weather: return "Weather"
        case .systemStats: return "System Stats"
        case .ocr: return "OCR"
        case .audioControl: return "Audio Control"
        }
    }

    var icon: String {
        switch self {
        case .todo: return "checklist"
        case .windowSnap: return "rectangle.split.2x2"
        case .elementCapture: return "viewfinder"
        case .voiceTranscribe: return "waveform"
        case .notificationHUD: return "bell.badge"
        case .quickshare: return "square.and.arrow.up"
        case .terminalNotch: return "terminal"
        case .localsend: return "arrow.up.arrow.down.circle"
        case .ring: return "circle.dashed"
        case .emojiPicker: return "face.smiling"
        case .macDuo: return "macbook.and.ipad"
        case .cleaner: return "sparkles"
        case .windowSwitcher: return "rectangle.on.rectangle"
        case .mcp: return "point.3.connected.trianglepath.dotted"
        case .camera: return "camera"
        case .betterMice: return "computermouse"
        case .caffeine: return "cup.and.saucer"
        case .pomodoro: return "timer"
        case .aiBackgroundRemoval: return "person.crop.rectangle"
        case .alfred: return "command"
        case .finder: return "folder"
        case .finderServices: return "gearshape.2"
        case .lyrics: return "quote.bubble"
        case .spotify: return "music.note"
        case .ffmpegVideoCompression: return "film"
        case .ghostscriptPDFCompression: return "doc.richtext"
        case .fileConverter: return "arrow.triangle.2.circlepath"
        case .appleMusic: return "music.note.list"
        case .thunderstorm: return "bolt.fill"
        case .kaset: return "cassette"
        case .notes: return "note.text"
        case .obsidian: return "hexagon"
        case .meetingControls: return "video"
        case .thaw: return "snowflake"
        case .aiCodingHUD: return "cpu"
        case .mechey: return "keyboard"
        case .weather: return "cloud.sun"
        case .systemStats: return "gauge"
        case .ocr: return "text.viewfinder"
        case .audioControl: return "slider.horizontal.3"
        }
    }

    var isRemoved: Bool {
        UserDefaults.standard.bool(forKey: Self.removedDefaultsKey(for: self))
    }

    var subtitle: String { "Allie integration" }

    @ViewBuilder
    func iconView(size: CGFloat = 20, cornerRadius: CGFloat = 6) -> some View {
        Image(systemName: icon)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    static func removedDefaultsKey(for type: ExtensionType) -> String {
        "allie.vela.extensionRemoved.\(type.rawValue)"
    }

    var iconPrewarmURL: URL? { nil }

    var hasThemedIcon: Bool { false }

    var themedIconSource: DropletIconSource? { nil }

    var isEnabledInSettings: Bool {
        !isRemoved
    }

    var isInstalledInSystem: Bool {
        true
    }

    static let activationPreferences: [ExtensionType: String] = [:]
}

@MainActor
final class ExtensionRegistry {
    static let shared = ExtensionRegistry()

    private init() {}

    func definition(for id: String) -> ExtensionDescriptor? {
        if let type = ExtensionType(rawValue: id) {
            return ExtensionDescriptor(
                id: type.rawValue,
                title: type.title,
                subtitle: "Allie integration",
                symbolName: type.icon
            )
        }
        if let loaded = ExtensionManager.shared.loadedExtensions[id] {
            return ExtensionDescriptor(
                id: loaded.manifest.id,
                title: loaded.manifest.name,
                subtitle: loaded.manifest.allieDescription,
                symbolName: "puzzlepiece.extension"
            )
        }
        return nil
    }

    func allDefinitions() -> [ExtensionDescriptor] {
        ExtensionType.allCases.compactMap { definition(for: $0.rawValue) }
    }
}

enum BundledExtensionMedia {
    static func url(named name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: nil)
    }

    static func urlForImageLoading(from url: URL?) -> URL? {
        url
    }
}

final class ExtensionIconCache: @unchecked Sendable {
    static let shared = ExtensionIconCache()

    enum DecodeSize: Equatable, Sendable {
        case original
        case maxPixels(CGFloat)

        static func maxPixels(_ value: Int) -> DecodeSize {
            .maxPixels(CGFloat(value))
        }
    }

    private let cache = NSCache<NSURL, NSImage>()

    private init() {
        cache.countLimit = 128
    }

    func memoryImage(for url: URL) -> NSImage? {
        cache.object(forKey: url as NSURL)
    }

    func loadImage(for url: URL, decodeSize: DecodeSize = .original) async -> NSImage? {
        if let cached = cache.object(forKey: url as NSURL) {
            return cached
        }
        if url.isFileURL, let image = NSImage(contentsOf: url) {
            cache.setObject(image, forKey: url as NSURL)
            return image
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let image = NSImage(data: data) else {
            return nil
        }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }

    func loadImage(for url: URL, maxPixels: Int) async -> NSImage? {
        await loadImage(for: url, decodeSize: .maxPixels(CGFloat(maxPixels)))
    }
}

// MARK: - Shelf widgets registry & descriptors

enum ShelfWidgetType: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case files
    case weather
    case media
    case notifications
    case voiceTranscribe
    case highAlert
    case terminal
    case pomodoro
    case camera
    case tasksCalendar
    case notes
    case obsidian
    case tasks
    case thaw
    case aiCodingHUD
    case mechey
    case clipboard
    case systemStats
    case ocr
    case audioControl
    case backgroundRemoval
    case cleaner
    case droppyApp
    case dropletsLibrary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .files: return "Shelf"
        case .weather: return "Weather"
        case .media: return "Media"
        case .notifications: return "Notifications"
        case .voiceTranscribe: return "Voice Transcribe"
        case .highAlert: return "High Alert"
        case .terminal: return "Terminal"
        case .pomodoro: return "Pomodoro"
        case .camera: return "Camera"
        case .tasksCalendar: return "Calendar & Tasks"
        case .notes: return "Notes"
        case .obsidian: return "Obsidian"
        case .tasks: return "Reminders"
        case .thaw: return "Thaw"
        case .aiCodingHUD: return "AI Coding HUD"
        case .mechey: return "Mechey"
        case .clipboard: return "Clipboard"
        case .systemStats: return "System Stats"
        case .ocr: return "OCR"
        case .audioControl: return "Audio Control"
        case .backgroundRemoval: return "Background Removal"
        case .cleaner: return "Cleaner"
        case .droppyApp: return "Allie"
        case .dropletsLibrary: return "Extensions"
        }
    }

    var subtitle: String {
        switch self {
        case .files: return "Temporary file tray"
        case .weather: return "Current forecast"
        case .media: return "Now playing controls"
        case .notifications: return "Recent alerts"
        case .voiceTranscribe: return "Voice dictation"
        case .highAlert: return "Keep Mac awake"
        case .terminal: return "Quick shell"
        case .pomodoro: return "Focus timer"
        case .camera: return "Mirror preview"
        case .tasksCalendar: return "Agenda & reminders"
        case .notes: return "Quick notes"
        case .obsidian: return "Vault notes"
        case .tasks: return "Reminders list"
        case .thaw: return "Menu bar manager"
        case .aiCodingHUD: return "Coding sessions"
        case .mechey: return "Mechanical key sounds"
        case .clipboard: return "Copied history"
        case .systemStats: return "CPU, memory & disk"
        case .ocr: return "Text capture"
        case .audioControl: return "Output & volume"
        case .backgroundRemoval: return "Cut out subjects"
        case .cleaner: return "Junk & disk cleanup"
        case .droppyApp: return "Open Allie"
        case .dropletsLibrary: return "Browse extensions"
        }
    }

    var symbolName: String {
        switch self {
        case .files: return "tray.and.arrow.down"
        case .weather: return "cloud.sun"
        case .media: return "music.note"
        case .notifications: return "bell.badge"
        case .voiceTranscribe: return "waveform"
        case .highAlert: return "cup.and.saucer"
        case .terminal: return "terminal"
        case .pomodoro: return "timer"
        case .camera: return "camera"
        case .tasksCalendar: return "calendar"
        case .notes: return "note.text"
        case .obsidian: return "hexagon"
        case .tasks: return "checklist"
        case .thaw: return "snowflake"
        case .aiCodingHUD: return "cpu"
        case .mechey: return "keyboard"
        case .clipboard: return "doc.on.clipboard"
        case .systemStats: return "gauge"
        case .ocr: return "text.viewfinder"
        case .audioControl: return "speaker.wave.2"
        case .backgroundRemoval: return "person.crop.rectangle"
        case .cleaner: return "sparkles"
        case .droppyApp: return "sparkle"
        case .dropletsLibrary: return "puzzlepiece.extension"
        }
    }

    struct DropletLayoutInfo: Sendable {
        var contentHeight: CGFloat = 180
        var searchKeywords: [String] = []
        var title: String = ""
        var dropletID: DropletID = DropletID(rawValue: "")
    }

    var dropletLayout: DropletLayoutInfo? { nil }
    var dropletWidget: DropletLayoutInfo? { nil }

    static func assertUnhandledIsDroplet(_ _: ShelfWidgetType) {}
}

extension ShelfWidgetDescriptor {
    var type: ShelfWidgetType {
        ShelfWidgetType(rawValue: id.rawValue) ?? .files
    }

    var subtitle: String {
        type.subtitle
    }

    var icon: String {
        systemImage.isEmpty ? type.symbolName : systemImage
    }

    var iconSource: DropletIconSource? {
        nil
    }
}

@MainActor
enum ShelfWidgetsRegistry {
    static func allDescriptors() -> [ShelfWidgetDescriptor] {
        ShelfWidgetType.allCases.map { descriptor(for: $0) }
    }

    static func descriptor(for type: ShelfWidgetType) -> ShelfWidgetDescriptor {
        ShelfWidgetDescriptor(
            id: ShelfWidgetID(rawValue: type.rawValue),
            title: type.title,
            systemImage: type.symbolName
        )
    }

    struct AvailabilityInfo: Sendable {
        var isAvailable: Bool
    }

    static func availability(for type: ShelfWidgetType) -> AvailabilityInfo {
        AvailabilityInfo(isAvailable: isAvailable(type))
    }

    static func isAvailable(_ type: ShelfWidgetType) -> Bool {
        switch type {
        case .files, .weather, .media, .pomodoro, .tasksCalendar, .tasks, .clipboard, .systemStats, .notifications, .audioControl, .droppyApp, .dropletsLibrary:
            return true
        default:
            return ExtensionManager.shared.loadedExtensions[type.rawValue] != nil
        }
    }
}

// MARK: - Droplet icons & catalog bridge

enum DropletIconKey {
    static let dropletStore = "droplet-store"
    static let clipboard = "clipboard"
    static let fileTray = "file-tray"
}

enum DropletIconSource: Hashable, Sendable {
    case builtIn(String)
    case bundle(dropletID: String, url: URL)
    case installedBundle(id: String)
    case symbol(String)

    static func installedBundle(id: String) -> DropletIconSource? {
        .builtIn(id)
    }
}

@MainActor
final class DropletIconCatalog {
    static let shared = DropletIconCatalog()

    private init() {}

    func contains(_ _: String) -> Bool {
        false
    }
}

@MainActor
final class DropletIconStore {
    static let shared = DropletIconStore()

    private init() {}

    func nsImageCacheKey(for source: DropletIconSource, pointSize: CGFloat, scheme: ColorScheme) -> String? {
        "\(source)|\(Int(pointSize))|\(scheme == .dark ? "d" : "l")"
    }

    func canDraw(_ _: DropletIconSource) -> Bool {
        true
    }

    func nsImage(for source: DropletIconSource, pointSize: CGFloat, scheme: ColorScheme) -> NSImage? {
        switch source {
        case .symbol(let name):
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)
        case .bundle(_, let url):
            return NSImage(contentsOf: url)
        case .builtIn, .installedBundle:
            return nil
        }
    }
}

struct DropletThemedIcon: View {
    let source: DropletIconSource
    var size: CGFloat = 32

    var body: some View {
        Group {
            if let image = DropletIconStore.shared.nsImage(for: source, pointSize: size, scheme: .dark) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "puzzlepiece.extension")
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: size, height: size)
    }
}

@MainActor
enum DropletCatalogBridge {
    static func displayName(forDropletID dropletID: String) -> String? {
        if let loaded = ExtensionManager.shared.loadedExtensions[dropletID] {
            return loaded.manifest.name
        }
        return ExtensionType(rawValue: dropletID)?.title
    }

    static func icon(forDropletID dropletID: String) -> NSImage? {
        if let ext = ExtensionType(rawValue: dropletID) {
            return NSImage(systemSymbolName: ext.icon, accessibilityDescription: ext.title)
        }
        return nil
    }

    static func hasNoIcon(forDropletID _: String) -> Bool {
        false
    }
}

// MARK: - Surface display & HUD presenter

@MainActor
enum DropletSurfaceDisplay {
    static var underCursor: CGDirectDisplayID {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return number?.uint32Value ?? CGMainDisplayID()
    }
}

@MainActor
final class DropletHUDPresenter {
    static let shared = DropletHUDPresenter()

    private init() {}

    @discardableResult
    func present(_ request: DropletHUDRequest, from _: DropletID, on _: CGDirectDisplayID? = nil) -> Bool {
        HUDManager.shared.show(title: request.accessibilityLabel, subtitle: nil, symbol: "info.circle")
        return true
    }

    @discardableResult
    func present(_ request: DropletHUDRequest, from _: String, on _: CGDirectDisplayID? = nil) -> Bool {
        HUDManager.shared.show(title: request.accessibilityLabel, subtitle: nil, symbol: "info.circle")
        return true
    }

    func dismiss(requestID _: String, from _: DropletID) {}
    func dismiss(requestID _: String, from _: String) {}
}

// MARK: - Command center

enum CommandCenterTileKindID: Hashable, Sendable {
    case builtIn(String)
    case thunderstormMenuBar(String)

    static let thunderstormMenuBarPrefix = "thunderstorm.menuBar."
}

enum CommandCenterTileCategory: String, Sendable {
    case system
    case menuBarExtras
    case media
    case utilities
}

enum CommandCenterTileSize: String, Hashable, Sendable {
    case small
    case wide
    case banner
}

struct CommandCenterTileContext {
    var isEditing: Bool = false
    var isPreview: Bool = false
}

struct CommandCenterTileKind: Identifiable {
    let id: CommandCenterTileKindID
    let title: String
    let subtitle: String
    let symbol: String
    let category: CommandCenterTileCategory
    let supportedSizes: [CommandCenterTileSize]
    let defaultSize: CommandCenterTileSize
    let keywords: [String]
    let isAvailable: () -> Bool
    let primaryAction: (CommandCenterTileContext) -> Void
    let makeView: (CommandCenterTileContext) -> AnyView
}

struct CommandCenterTileInstance: Identifiable {
    let id: UUID
    let kind: CommandCenterTileKindID
}

struct CommandCenterPage: Identifiable {
    let id: UUID
    var symbol: String = "square.grid.2x2"
    var tiles: [CommandCenterTileInstance]
}

protocol CommandCenterTileProvider: AnyObject {
    func tileKinds() -> [CommandCenterTileKind]
}

@MainActor
final class CommandCenterTileRegistry {
    static let shared = CommandCenterTileRegistry()

    private init() {}

    func providerDidChange() {}
}

@MainActor
final class CommandCenterStore: ObservableObject {
    static let shared = CommandCenterStore()

    @Published var pages: [CommandCenterPage] = []
    private var adoptedKinds: [CommandCenterTileKindID] = []

    private init() {}

    func adoptContributedKinds(_ kinds: [CommandCenterTileKind]) {
        for kind in kinds where !adoptedKinds.contains(kind.id) {
            adoptedKinds.append(kind.id)
        }
    }

    func removeTile(_ id: UUID) {
        for index in pages.indices {
            pages[index].tiles.removeAll(where: { $0.id == id })
        }
    }

    @discardableResult
    func addTile(kind: CommandCenterTileKindID, size _: CommandCenterTileSize = .wide, to pageID: UUID? = nil, toPage _: UUID? = nil) -> UUID {
        let instance = CommandCenterTileInstance(id: UUID(), kind: kind)
        if let pageID, let index = pages.firstIndex(where: { $0.id == pageID }) {
            pages[index].tiles.append(instance)
        } else if !pages.isEmpty {
            pages[0].tiles.append(instance)
        } else {
            pages.append(CommandCenterPage(id: UUID(), tiles: [instance]))
        }
        return instance.id
    }

    @discardableResult
    func addTile(_ kind: CommandCenterTileKindID, size: CommandCenterTileSize = .wide, to pageID: UUID? = nil, toPage: UUID? = nil) -> UUID {
        addTile(kind: kind, size: size, to: pageID, toPage: toPage)
    }
}

@MainActor
final class CommandCenterController {
    static let shared = CommandCenterController()

    private init() {}

    func popUpMenu(_ menu: NSMenu, anchor: NSRect?) {
        let point = anchor.map { NSPoint(x: $0.minX, y: $0.minY) } ?? NSEvent.mouseLocation
        menu.popUp(positioning: nil, at: point, in: nil)
    }
}

struct ThunderstormMenuBarCommandTile: View {
    let key: String
    let title: String
    let extensionTitle: String
    let state: Any
    let context: CommandCenterTileContext

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Text(extensionTitle)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
