//
//  ThunderstormSearchSources.swift
//  Droppy
//
//  What a Thunderstorm search may return, picked and mixed on Thunderstorm's
//  settings page: whole kinds of result, single droplets, and single System
//  Settings pages. Only what the user typed is filtered; the idle listing
//  (favourites and applications) is the launcher's home, not a result.
//

import Combine
import DroppyKit
import Foundation

/// A kind of result that can be switched off as a whole.
enum ThunderstormSearchCategory: String, CaseIterable, Identifiable, Sendable {
    case applications
    case files
    case systemSettings
    case droppySettings
    case commands
    case library
    case extensions
    case calculator
    case web
    case clipboard
    case shelf
    case windows

    var id: String { rawValue }

    var title: String {
        switch self {
        case .applications: String(localized: "Applications")
        case .files: String(localized: "Files and folders")
        case .systemSettings: String(localized: "System Settings")
        case .droppySettings: String(localized: "Allie settings")
        case .commands: String(localized: "System commands")
        case .library: String(localized: "Your library")
        case .extensions: String(localized: "Extensions")
        case .calculator: String(localized: "Calculator and conversions")
        case .web: String(localized: "Web search")
        case .clipboard: String(localized: "Clipboard history")
        case .shelf: String(localized: "File trays")
        case .windows: String(localized: "Window management")
        }
    }

    var detail: String {
        switch self {
        case .applications:
            String(localized: "Apps installed on this Mac.")
        case .files:
            String(localized: "Files and folders on this Mac, including Spotlight's results.")
        case .systemSettings:
            String(localized: "Pages of macOS System Settings.")
        case .droppySettings:
            String(localized: "Allie's settings and extension library, opened inside Vela.")
        case .commands:
            String(localized: "Lock, sleep, restart and shut down, and quit apps, eject disks and uninstall apps.")
        case .library:
            String(localized: "Quicklinks, snippets, scripts, Apple Shortcuts, windows, menus, the dictionary and notes.")
        case .extensions:
            String(localized: "Commands from the extensions you installed, and the extension store.")
        case .calculator:
            String(localized: "Maths, and unit, currency and time conversions.")
        case .web:
            String(localized: "Searching the web and opening websites.")
        case .clipboard:
            String(localized: "Items from your clipboard history.")
        case .shelf:
            String(localized: "Files in your file tray and floating file tray.")
        case .windows:
            String(localized: "Window commands, layouts and workspaces.")
        }
    }
}

/// The switch a result answers to. `nil` from `owner(of:)` means none: the
/// result always shows.
enum ThunderstormSearchSourceOwner: Hashable {
    case category(ThunderstormSearchCategory)
    /// `ExtensionType.rawValue` for Droppy's own droplets, `droplet:<id>`
    /// for a droplet somebody else made.
    case droplet(String)
    case systemSettingsPage(String)
}

/// The switches. Stored as what is OFF, so anything that arrives later (a
/// droplet installed tomorrow, a page added to the catalog) shows up on.
@MainActor
final class ThunderstormSearchSources: ObservableObject {
    static let shared = ThunderstormSearchSources()

    private enum Key {
        static let categories = "thunderstormDisabledSearchCategories"
        static let droplets = "thunderstormDisabledSearchDroplets"
        static let systemSettingsPages = "thunderstormDisabledSystemSettingsPages"
    }

    @Published private(set) var disabledCategories: Set<String>
    @Published private(set) var disabledDroplets: Set<String>
    @Published private(set) var disabledSystemSettingsPages: Set<String>

    private var defaultsObserver: NSObjectProtocol?

    private init() {
        let defaults = UserDefaults.standard
        disabledCategories = Set(defaults.stringArray(forKey: Key.categories) ?? [])
        disabledDroplets = Set(defaults.stringArray(forKey: Key.droplets) ?? [])
        disabledSystemSettingsPages = Set(defaults.stringArray(forKey: Key.systemSettingsPages) ?? [])
        // The Store's Thunderstorm writes these same keys from its own
        // settings pages, in Droppy's process but through its own copy of
        // this type, and Droppy's launcher bridge filters by this one. Read
        // once, a switch turned back on there stayed off here until Droppy
        // relaunched. Following the stored keys keeps the two in step, and
        // the bridge's sinks on the published sets rebuild its catalog.
        //
        // Any defaults write in the process lands here, on whichever thread
        // made it and possibly in the middle of one of this object's own
        // writes (`update` holds its set while it stores it), so the reload
        // always runs on a later main-queue turn. It reads three cached
        // arrays and publishes only what changed.
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: nil
        ) { _ in
            DispatchQueue.main.async {
                withMainThreadIsolation { ThunderstormSearchSources.shared.reloadFromDefaults() }
            }
        }
    }

    /// Adopts what the stored keys say now, assigning only the sets that
    /// changed so an unrelated defaults write publishes nothing.
    private func reloadFromDefaults() {
        let defaults = UserDefaults.standard
        let categories = Set(defaults.stringArray(forKey: Key.categories) ?? [])
        let droplets = Set(defaults.stringArray(forKey: Key.droplets) ?? [])
        let pages = Set(defaults.stringArray(forKey: Key.systemSettingsPages) ?? [])
        if categories != disabledCategories { disabledCategories = categories }
        if droplets != disabledDroplets { disabledDroplets = droplets }
        if pages != disabledSystemSettingsPages { disabledSystemSettingsPages = pages }
    }

    // MARK: - Switches

    func isEnabled(_ category: ThunderstormSearchCategory) -> Bool {
        !disabledCategories.contains(category.rawValue)
    }

    func setEnabled(_ enabled: Bool, for category: ThunderstormSearchCategory) {
        Self.update(&disabledCategories, key: Key.categories, member: category.rawValue, enabled: enabled)
    }

    func isDropletEnabled(_ key: String) -> Bool {
        !disabledDroplets.contains(key)
    }

    func setDropletEnabled(_ enabled: Bool, for key: String) {
        Self.update(&disabledDroplets, key: Key.droplets, member: key, enabled: enabled)
    }

    func isSystemSettingsPageEnabled(_ id: String) -> Bool {
        !disabledSystemSettingsPages.contains(id)
    }

    func setSystemSettingsPageEnabled(_ enabled: Bool, for id: String) {
        Self.update(&disabledSystemSettingsPages, key: Key.systemSettingsPages, member: id, enabled: enabled)
    }

    /// Every page on or off at once, for picking a few out of sixty.
    func setAllSystemSettingsPagesEnabled(_ enabled: Bool) {
        let pages = enabled ? [] : Set(MacSystemSettingsCatalog.allEntries.map(\.id))
        guard pages != disabledSystemSettingsPages else { return }
        disabledSystemSettingsPages = pages
        UserDefaults.standard.set(pages.sorted(), forKey: Key.systemSettingsPages)
    }

    private static func update(_ set: inout Set<String>, key: String, member: String, enabled: Bool) {
        let changed = enabled ? set.remove(member) != nil : set.insert(member).inserted
        guard changed else { return }
        UserDefaults.standard.set(set.sorted(), forKey: key)
    }

    // MARK: - Filtering

    func allows(_ owner: ThunderstormSearchSourceOwner?) -> Bool {
        switch owner {
        case nil:
            return true
        case .category(let category):
            return isEnabled(category)
        case .droplet(let key):
            return isDropletEnabled(key)
        case .systemSettingsPage(let id):
            return isEnabled(.systemSettings) && isSystemSettingsPageEnabled(id)
        }
    }

    func allows(_ result: ThunderstormSearchResult) -> Bool {
        allows(Self.owner(of: result))
    }

    /// Whether a command's global hotkey may run: a kind of result switched
    /// off here takes its hotkeys with it. Hiding one entry does not.
    func allowsHotkey(forCommandID commandID: String) -> Bool {
        allows(Self.owner(ofCommand: commandID))
    }

    /// The results every switch lets through. Free while nothing is off,
    /// which is how almost everyone runs it.
    func filter(_ results: [ThunderstormSearchResult]) -> [ThunderstormSearchResult] {
        guard !isEverythingEnabled else { return results }
        return results.filter { allows($0) }
    }

    var isEverythingEnabled: Bool {
        disabledCategories.isEmpty && disabledDroplets.isEmpty && disabledSystemSettingsPages.isEmpty
    }

    // MARK: - Owners

    static func dropletKey(_ dropletID: DropletID) -> String {
        "droplet:\(dropletID.rawValue)"
    }

    /// Which switch a result answers to, read off the fields that already
    /// say where it came from. The order matters: a droplet row, a utility
    /// answer and an integration each also carry a kind, and the kind alone
    /// would file them wrongly.
    static func owner(of result: ThunderstormSearchResult) -> ThunderstormSearchSourceOwner? {
        if let itemKind = result.dropletItemKind {
            return owner(of: itemKind)
        }
        if result.utilityIdentifier != nil {
            return .category(.calculator)
        }
        if let integrationID = result.integrationID {
            return ThunderstormIntegrationCatalog.shared.descriptor(for: integrationID).flatMap { owner(of: $0) }
        }
        if let entryID = result.settingsSearchEntryID {
            return MacSystemSettingsCatalog.entry(id: entryID) == nil
                ? .category(.droppySettings)
                : .systemSettingsPage(entryID)
        }
        if let commandID = result.commandID {
            return owner(ofCommand: commandID)
        }
        if result.command != nil {
            return .category(.droppySettings)
        }
        if result.quitBundleIdentifier != nil {
            return .category(.commands)
        }
        switch result.kind {
        case .app: return .category(.applications)
        case .file, .folder: return .category(.files)
        case .web: return .category(.web)
        case .utility: return .category(.calculator)
        case .settings: return .category(.systemSettings)
        case .command: return .category(.commands)
        case .integration, .dropletItem: return nil
        }
    }

    static func owner(of descriptor: ThunderstormIntegrationDescriptor) -> ThunderstormSearchSourceOwner? {
        if descriptor.builtInSettingsKind != nil {
            return .category(.droppySettings)
        }
        if let extensionTypeRaw = descriptor.extensionTypeRaw {
            return .droplet(extensionTypeRaw)
        }
        guard let widget = descriptor.shelfWidgetType else { return nil }
        if let dropletWidget = widget.dropletWidget {
            return .droplet(dropletKey(dropletWidget.dropletID))
        }
        return widget == .clipboard ? .category(.clipboard) : nil
    }

    private static func owner(of itemKind: ThunderstormDropletItemKind) -> ThunderstormSearchSourceOwner {
        switch itemKind {
        case .clipboard: return .category(.clipboard)
        case .shelfItem: return .category(.shelf)
        case .ocr: return .droplet(ExtensionType.ocr.rawValue)
        case .voiceRecording, .voiceTranscript: return .droplet(ExtensionType.voiceTranscribe.rawValue)
        case .note: return .droplet(ExtensionType.notes.rawValue)
        case .obsidianNote: return .droplet(ExtensionType.obsidian.rawValue)
        case .task, .calendarEvent: return .droplet(ExtensionType.todo.rawValue)
        case .dropletAction(let extensionTypeRaw): return .droplet(extensionTypeRaw)
        }
    }

    /// `system.*`, `eject:` and `uninstall:` are the Mac's own commands; a
    /// droplet's commands are named after it (`voiceTranscribe.quickRecord`,
    /// `elementCapture.area`). Window commands keep Window Snap's names
    /// (`windowSnap.leftHalf`) but are Thunderstorm's own.
    private static func owner(ofCommand commandID: String) -> ThunderstormSearchSourceOwner {
        // Window commands, layouts and workspaces are Thunderstorm's own
        // (they work without the Window Snap droplet), so they answer to
        // their own switch rather than that droplet's.
        if ThunderstormWindowsFeature.ownsCommand(commandID) {
            return .category(.windows)
        }
        // Extensions are a library provider underneath, but they are their
        // own switch: turning off the library hid every installed extension.
        if ThunderstormExtensionCommandProvider.shared.owns(commandID) {
            return .category(.extensions)
        }
        if ThunderstormLibrary.provider(for: commandID) != nil {
            return .category(.library)
        }
        if let separator = commandID.firstIndex(of: "."),
           let extensionType = ExtensionType(rawValue: String(commandID[..<separator])) {
            return .droplet(extensionType.rawValue)
        }
        return .category(.commands)
    }
}
