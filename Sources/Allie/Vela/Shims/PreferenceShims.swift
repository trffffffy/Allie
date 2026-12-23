import AppKit
import Foundation
import SwiftUI

// MARK: - Preferences

/// Preference keys Vela shares with the rest of the app.
enum AppPreferenceKey {
    static let betterMiceEnabled = "betterMiceEnabled"
    static let betterMiceInstalled = "betterMiceInstalled"
    static let caffeineEnabled = "caffeineEnabled"
    static let caffeineInstalled = "caffeineInstalled"
    static let caffeineMode = "caffeineMode"
    static let cameraEnabled = "cameraEnabled"
    static let cameraInstalled = "cameraInstalled"
    static let clipboardRetentionDays = "clipboardRetentionDays"
    static let clipboardTagsEnabled = "clipboardTagsEnabled"
    static let enableHUDReplacement = "enableHUDReplacement"
    static let enableVolumeHUDReplacement = "enableVolumeHUDReplacement"
    static let hyperKeyPhysicalKey = "hyperKeyPhysicalKey"
    static let hyperKeyQuickPress = "hyperKeyQuickPress"
    static let notificationHUDEnabled = "notificationHUDEnabled"
    static let notificationHUDInstalled = "notificationHUDInstalled"
    static let pomodoroEnabled = "pomodoroEnabled"
    static let pomodoroInstalled = "pomodoroInstalled"
    static let terminalNotchEnabled = "terminalNotchEnabled"
    static let terminalNotchInstalled = "terminalNotchInstalled"
    static let thunderstormAppAliases = "thunderstormAppAliases"
    static let thunderstormClipboardDeleteWarningEnabled = "thunderstormClipboardDeleteWarningEnabled"
    static let thunderstormEmojiTrigger = "thunderstormEmojiTrigger"
    static let thunderstormInstalled = "thunderstormInstalled"
    static let thunderstormQueryPicks = "thunderstormQueryPicks"
    static let thunderstormShortcut = "thunderstormShortcut"
    static let thunderstormUsageRecords = "thunderstormUsageRecords"
    static let todoEnabled = "todoEnabled"
    static let todoInstalled = "todoInstalled"
    static let weatherEnabled = "weatherEnabled"
}

enum PreferenceDefault {
    static let betterMiceEnabled = false
    static let betterMiceInstalled = false
    static let caffeineEnabled = true
    static let caffeineInstalled = false
    static let caffeineMode = "indefinite"
    static let cameraEnabled = true
    static let cameraInstalled = false
    static let clipboardTagsEnabled = true
    static let enableHUDReplacement = true
    static let enableVolumeHUDReplacement = true
    static let notificationHUDEnabled = true
    static let notificationHUDInstalled = false
    static let pomodoroEnabled = true
    static let pomodoroInstalled = false
    static let terminalNotchEnabled = true
    static let terminalNotchInstalled = false
    static let thunderstormClipboardDeleteWarningEnabled = true
    static let thunderstormEmojiTrigger = ";"
    static let todoEnabled = true
    static let todoInstalled = false
}

extension UserDefaults {
    func preference<T>(_ key: String, default defaultValue: T) -> T {
        object(forKey: key) as? T ?? defaultValue
    }
}

/// Calls `handler` whenever any of `keys` changes in UserDefaults.
final class DroppyDefaultsKeyObserver {
    private var tokens: [NSObjectProtocol] = []
    private let handler: () -> Void

    init(keys: [String], handler: @escaping () -> Void) {
        self.handler = handler
        for key in keys {
            tokens.append(NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                _ = key
                self?.handler()
            })
        }
    }

    func invalidate() {
        tokens.forEach(NotificationCenter.default.removeObserver)
        tokens.removeAll()
    }

    deinit { invalidate() }
}

// MARK: - Shortcut helpers

extension VelaSavedShortcut {
    func matches(_ other: VelaSavedShortcut) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }
}

enum KeyCodeHelper {
    static func isModifierKey(code: UInt16) -> Bool {
        AllieKeyCode.isModifierKey(code: code)
    }
}

@MainActor
final class ModifierDoubleTapMonitor {
    static let shared = ModifierDoubleTapMonitor()
    private var triggers: [Int: @MainActor () -> Void] = [:]
    private var monitor: Any?
    private var lastFlags: NSEvent.ModifierFlags = []
    private var lastTapTime: TimeInterval = 0

    private init() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handle(event)
            }
        }
    }

    func setTriggers(_ triggers: [Int: @MainActor () -> Void]) {
        self.triggers = triggers
    }

    private func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        defer { lastFlags = flags }
        guard flags.isEmpty, lastFlags != [] else { return }
        // A modifier was released: if it was a lone modifier and it was
        // released quickly twice, fire the assigned trigger.
        let now = ProcessInfo.processInfo.systemUptime
        let code = Int(event.keyCode)
        if now - lastTapTime < 0.35, triggers[code] != nil {
            triggers[code]?()
            lastTapTime = 0
        } else {
            lastTapTime = now
        }
    }
}

/// A keycap drawn on the launcher row for an entry's hotkey.
struct ShortcutKeycap: Hashable {
    var symbol: String?
    var symbolName: String?
}

enum ShortcutKeycapCatalog {
    static func caps(for shortcut: SavedShortcut) -> [ShortcutKeycap] {
        var caps: [ShortcutKeycap] = []
        let flags = NSEvent.ModifierFlags(rawValue: shortcut.modifiers)
        if flags.contains(.control) { caps.append(ShortcutKeycap(symbol: "⌃")) }
        if flags.contains(.option) { caps.append(ShortcutKeycap(symbol: "⌥")) }
        if flags.contains(.shift) { caps.append(ShortcutKeycap(symbol: "⇧")) }
        if flags.contains(.command) { caps.append(ShortcutKeycap(symbol: "⌘")) }
        caps.append(ShortcutKeycap(symbol: AllieKeyCode.string(for: UInt16(clamping: shortcut.keyCode))))
        return caps
    }
}

enum ShortcutCatalog {
    static let didChange = Notification.Name("AllieShortcutCatalogDidChange")

    static func notify() {
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}

// MARK: - Misc host flags

enum DroppyBuildFlavor {
    static let isPlayground = false
}

enum DroppyAppLanguage {
    static func optionLabel(_ title: String, markedAlpha: Bool = false) -> String {
        markedAlpha ? title : title
    }
}

extension Notification.Name {
    static let extensionStateChanged = Notification.Name("AllieExtensionStateChanged")
    static let licensedFeatureGateDidChange = Notification.Name("AllieLicensedFeatureGateDidChange")
    static let dropletWidgetCatalogChanged = Notification.Name("AllieDropletWidgetCatalogChanged")
}
