import DroppyKit
//
//  ThunderstormExtensionConfiguration.swift
//  Droppy
//
//  What the user decided about extensions, apart from their preferences:
//
//  - Whether extensions run at all. They are other people's code, so the
//    first time the switch goes on a glass dialog says so. A backup never
//    restores this switch (`enabledKey`, `consentKey`, `developerModeKey`).
//  - Developer mode, which adds local extension folders and source builds.
//  - Per command: switched off (a manifest's `disabledByDefault` starts it
//    off), running in the background on its interval, shown in the menu bar,
//    and the subtitle the command set for itself (`updateCommandMetadata`).
//  - Per extension: a custom icon (an SF Symbol on a colour tile).
//
//  Kept in one JSON file next to the library, written on each change.
//

import AppKit
import Combine
import Foundation
import SwiftUI

struct ThunderstormExtensionCommandSettings: Codable, Equatable {
    /// Nil keeps the manifest's own default (`disabledByDefault`).
    var isEnabled: Bool?
    /// Runs on its interval in the background. Nil until the first run or
    /// the switch on its extension's page.
    var runsInBackground: Bool?
    /// A menu bar command's item is in the menu bar.
    var showsInMenuBar: Bool?
    /// What `updateCommandMetadata` set, shown beside the command's name.
    var subtitle: String?

    var isEmpty: Bool {
        isEnabled == nil && runsInBackground == nil && showsInMenuBar == nil && subtitle == nil
    }
}

/// An extension's own icon replaced by an SF Symbol on a colour tile.
struct ThunderstormExtensionCustomIcon: Codable, Equatable, Hashable {
    var symbol: String
    var color: String

    /// The tile colours, by name.
    static let colorNames = ["blue", "indigo", "purple", "pink", "red", "orange", "yellow", "green", "teal", "graphite"]

    static func color(named name: String) -> NSColor {
        switch name {
        case "indigo": return .systemIndigo
        case "purple": return .systemPurple
        case "pink": return .systemPink
        case "red": return .systemRed
        case "orange": return .systemOrange
        case "yellow": return .systemYellow
        case "green": return .systemGreen
        case "teal": return .systemTeal
        case "graphite": return .systemGray
        default: return .systemBlue
        }
    }

    var nsColor: NSColor {
        Self.color(named: color)
    }

    /// The tile at `side` points: the colour, rounded, the symbol in white.
    func image(side: CGFloat) -> NSImage {
        let symbolName = symbol
        let fill = nsColor
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let tile = NSBezierPath(roundedRect: rect, xRadius: side * 0.225, yRadius: side * 0.225)
            fill.setFill()
            tile.fill()
            let configuration = NSImage.SymbolConfiguration(pointSize: side * 0.5, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
            if let glyph = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) {
                let size = glyph.size
                let origin = NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
                glyph.draw(in: NSRect(origin: origin, size: size))
            }
            return true
        }
        return image
    }
}

struct ThunderstormExtensionSettingsRecord: Codable, Equatable {
    var commands: [String: ThunderstormExtensionCommandSettings] = [:]
    var icon: ThunderstormExtensionCustomIcon?
    /// The extension asked to sign in through a redirect page Droppy cannot
    /// use; its page says so.
    var needsHostedRedirect: Bool?

    var isEmpty: Bool {
        commands.isEmpty && icon == nil && needsHostedRedirect == nil
    }
}

@MainActor
final class ThunderstormExtensionConfiguration: ObservableObject {
    static let shared = ThunderstormExtensionConfiguration()

    /// Posted after every change. Command Center tiles, background runs and the
    /// launcher's commands follow it.
    static let didChange = Notification.Name("ThunderstormExtensionConfiguration.didChange")

    /// Never restored from a backup: extensions run other people's code.
    nonisolated static let enabledKey = "thunderstormExtensionsEnabled"
    /// The consent dialog was answered yes once; never restored from a backup.
    nonisolated static let consentKey = "thunderstormExtensionsConsentGiven"
    /// Local folders and source builds; never restored from a backup.
    nonisolated static let developerModeKey = "thunderstormExtensionsDeveloperMode"
    nonisolated static let updatesAutomaticallyKey = "thunderstormExtensionsUpdateAutomatically"

    @Published private(set) var isEnabled: Bool
    @Published var isDeveloperMode: Bool {
        didSet {
            guard isDeveloperMode != oldValue else { return }
            UserDefaults.standard.set(isDeveloperMode, forKey: Self.developerModeKey)
            changed()
            // Linked folders join or leave the installed extensions at once,
            // and with them their commands, tiles and background runs.
            ThunderstormExtensionStore.shared.reload()
        }
    }
    @Published var updatesAutomatically: Bool {
        didSet {
            guard updatesAutomatically != oldValue else { return }
            UserDefaults.standard.set(updatesAutomatically, forKey: Self.updatesAutomaticallyKey)
            changed()
        }
    }
    @Published private(set) var records: [String: ThunderstormExtensionSettingsRecord] = [:]

    private struct StoredFile: Codable {
        var version = 1
        var records: [String: ThunderstormExtensionSettingsRecord] = [:]
    }

    private static let file = ThunderstormJSONFile<StoredFile>(name: "ExtensionSettings.json")
    private var isAsking = false

    private init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.enabledKey) == nil {
            // Extensions shipped before this switch existed: whoever already
            // installed one chose to run it, so they stay on.
            let installed = (try? FileManager.default.contentsOfDirectory(
                atPath: ThunderstormExtensionStore.installedDirectory.path
            )) ?? []
            let hasInstalled = installed.contains { !$0.hasPrefix(".") }
            defaults.set(hasInstalled, forKey: Self.enabledKey)
            if hasInstalled { defaults.set(true, forKey: Self.consentKey) }
        }
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        isDeveloperMode = defaults.bool(forKey: Self.developerModeKey)
        updatesAutomatically = defaults.bool(forKey: Self.updatesAutomaticallyKey)
        records = Self.file.load()?.records ?? [:]
    }

    // MARK: - The switch

    /// Turns extensions on, asking first the first time. True once on.
    @discardableResult
    func enable() async -> Bool {
        if isEnabled { return true }
        if !UserDefaults.standard.bool(forKey: Self.consentKey) {
            guard !isAsking else { return false }
            isAsking = true
            defer { isAsking = false }
            let accepted = await DroppyNativeAlert.confirm(
                title: String(localized: "Turn on extensions?"),
                message: String(localized: "Extensions are written by other people. They run on your Mac with your permissions and can read your files and use the internet. Install only extensions you trust."),
                actionButtonTitle: String(localized: "Turn On"),
                style: .warning,
                symbol: "puzzlepiece.extension"
            )
            guard accepted else { return false }
            UserDefaults.standard.set(true, forKey: Self.consentKey)
        }
        setEnabled(true)
        return true
    }

    func disable() {
        setEnabled(false)
    }

    private func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        changed()
    }

    // MARK: - Commands

    func settings(_ extensionID: String, _ commandName: String) -> ThunderstormExtensionCommandSettings {
        records[extensionID]?.commands[commandName] ?? ThunderstormExtensionCommandSettings()
    }

    func isCommandEnabled(_ installedExtension: ThunderstormInstalledExtension, _ command: ThunderstormExtensionManifest.Command) -> Bool {
        settings(installedExtension.id, command.name).isEnabled ?? !(command.disabledByDefault ?? false)
    }

    func setCommandEnabled(_ enabled: Bool, _ installedExtension: ThunderstormInstalledExtension, _ command: ThunderstormExtensionManifest.Command) {
        let isDefault = enabled == !(command.disabledByDefault ?? false)
        update(installedExtension.id, command.name) { $0.isEnabled = isDefault ? nil : enabled }
    }

    func runsInBackground(_ extensionID: String, _ commandName: String) -> Bool {
        settings(extensionID, commandName).runsInBackground ?? false
    }

    func setRunsInBackground(_ runs: Bool, _ extensionID: String, _ commandName: String) {
        update(extensionID, commandName) { $0.runsInBackground = runs ? true : nil }
    }

    func showsInMenuBar(_ extensionID: String, _ commandName: String) -> Bool {
        settings(extensionID, commandName).showsInMenuBar ?? false
    }

    func setShowsInMenuBar(_ shows: Bool, _ extensionID: String, _ commandName: String) {
        update(extensionID, commandName) { $0.showsInMenuBar = shows ? true : nil }
    }

    func subtitle(_ extensionID: String, _ commandName: String) -> String? {
        settings(extensionID, commandName).subtitle
    }

    /// `updateCommandMetadata({ subtitle })`; nil or empty puts the
    /// manifest's own back. The launcher's commands follow `didChange`
    /// (`ThunderstormExtensionCommandProvider`), once.
    func setSubtitle(_ subtitle: String?, _ extensionID: String, _ commandName: String) {
        let cleaned = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (cleaned?.isEmpty ?? true) ? nil : cleaned
        guard settings(extensionID, commandName).subtitle != value else { return }
        update(extensionID, commandName) { $0.subtitle = value }
    }

    private func update(_ extensionID: String, _ commandName: String, _ change: (inout ThunderstormExtensionCommandSettings) -> Void) {
        var record = records[extensionID] ?? ThunderstormExtensionSettingsRecord()
        var command = record.commands[commandName] ?? ThunderstormExtensionCommandSettings()
        change(&command)
        record.commands[commandName] = command.isEmpty ? nil : command
        store(record, for: extensionID)
    }

    // MARK: - Extensions

    func customIcon(_ extensionID: String) -> ThunderstormExtensionCustomIcon? {
        records[extensionID]?.icon
    }

    func setCustomIcon(_ icon: ThunderstormExtensionCustomIcon?, for extensionID: String) {
        var record = records[extensionID] ?? ThunderstormExtensionSettingsRecord()
        guard record.icon != icon else { return }
        record.icon = icon
        store(record, for: extensionID)
    }

    func needsHostedRedirect(_ extensionID: String) -> Bool {
        records[extensionID]?.needsHostedRedirect ?? false
    }

    func noteNeedsHostedRedirect(_ extensionID: String) {
        var record = records[extensionID] ?? ThunderstormExtensionSettingsRecord()
        guard record.needsHostedRedirect != true else { return }
        record.needsHostedRedirect = true
        store(record, for: extensionID)
    }

    /// The extension is gone: everything kept for it goes.
    func forget(_ extensionID: String) {
        guard records[extensionID] != nil else { return }
        records[extensionID] = nil
        persist()
        changed()
    }

    // MARK: - Storage

    private func store(_ record: ThunderstormExtensionSettingsRecord, for extensionID: String) {
        records[extensionID] = record.isEmpty ? nil : record
        persist()
        changed()
    }

    private func persist() {
        Self.file.save(StoredFile(records: records))
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}
