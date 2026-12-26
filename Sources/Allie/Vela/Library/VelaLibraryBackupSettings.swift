import DroppyKit
//
//  ThunderstormLibraryBackupSettings.swift
//  Droppy
//
//  The settings a Thunderstorm backup carries: an allowlist. Each feature's
//  settings are registered here by key with the kind of value they hold,
//  and with how to apply one when the feature keeps it in memory (its owner
//  hears about the change, so it counts at once, no restart). A key that is
//  not registered is never written to a backup and never read from one.
//
//  Under the allowlist sits a deny list that refuses, at registration, on
//  export and on import, every switch that needs the user's consent and
//  everything that belongs to this Mac: shell commands, extensions and
//  their settings, snippet expansion, the inline scripts that refresh on a
//  schedule, text recognition (OCR indexing), deep link consents, AI, MCP,
//  meeting auto-join and the camera check, the panel's position, the input
//  source, the notes window's frame and recent notes, and caches. Packages
//  with switches like these register them with
//  `registerNeverBackedUp(_:)`; any key whose name says consent, a token, a
//  secret, a password, the Keychain, OAuth, MCP, auto-join or the camera
//  check, or that starts with "thunderstormAI" or "thunderstormExtension",
//  is refused without being listed.
//

import AppKit
import Combine
import Foundation

/// What a stored setting holds, checked before an import writes it.
enum ThunderstormBackupSettingKind: Sendable {
    case bool
    case number
    case string
    case strings
    case data
    case dictionary

    func accepts(_ value: Any) -> Bool {
        switch self {
        case .bool, .number: return value is NSNumber
        case .string: return value is String
        case .strings: return value is [String]
        case .data: return value is Data
        case .dictionary: return value is [String: Any]
        }
    }
}

/// One setting a backup carries. Its closures run on the main actor.
struct ThunderstormBackupSetting {
    let key: String
    let kind: ThunderstormBackupSettingKind
    /// Writes a value from a backup, already checked against `kind`.
    /// Returns whether it changed anything.
    let apply: @MainActor (Any, ThunderstormBackupContext) -> Bool
    /// What the backup holds for it: the stored value unless said otherwise.
    let read: @MainActor () -> Any?
}

extension ThunderstormLibraryBackup {
    private(set) static var settings: [String: ThunderstormBackupSetting] = [:]
    private static var extraNeverBackedUpKeys: Set<String> = []
    private static var neverBackedUpFallbackIDs: Set<String> = ["shell.run"]

    // MARK: The deny list

    /// Never in a backup and never brought in from one, whoever registers
    /// them.
    nonisolated static let neverBackedUpKeys: Set<String> = [
        // Consent: these are turned on by the user, on this Mac, only.
        "droplet.approvals.askBeforeRunning",
        "thunderstormShellCommandsAllowed",
        "thunderstormExtensionsEnabled",
        "thunderstormExtensionsConsentGiven",
        "thunderstormExtensionsDeveloperMode",
        "thunderstormSnippetExpansionOn",
        // The switch from before expansion asked for consent.
        "thunderstormSnippetExpansionEnabled",
        "thunderstormSnippetExpansionMigrated",
        "thunderstormClipboardSearchesRecognizedText",
        "thunderstormFileSearchRecognizedText",
        "thunderstormDeeplinkConsents",
        // Which inline scripts refresh on a schedule: switching one on runs
        // it at once and again every few seconds, so a backup bringing it in
        // would start running scripts nobody chose to run here.
        "thunderstormInlineScriptRefresh",
        // This Mac's: where things are on its screens, its keyboards, what
        // it opened last.
        "thunderstormCustomPlacement",
        "thunderstormPlacementByDisplay",
        "thunderstormInputSource",
        "thunderstormNotesLastNote",
        "thunderstormNotesRecentNotes",
        "NSWindow Frame ThunderstormNotesWindow",
        "thunderstormWindowSwitcherUsed",
        "thunderstormWindowsSearchSwitchMigrated",
        "thunderstormMicrophoneLevelBeforeMute",
        // On Droppy's Shortcuts page, with Droppy's own settings export.
        "thunderstormShortcut",
        // The backup's own choices (`exportChoicesKey`, the readable copy's
        // folder).
        "thunderstormBackupExportChoices",
        "thunderstormBackupMirrorFolder",
    ]

    /// A key with one of these in its name is refused too.
    nonisolated static let neverBackedUpFragments = [
        "consent", "token", "secret", "password", "keychain", "apikey", "oauth", "mcp", "autojoin", "cameracheck",
    ]

    /// And so is one that starts with one of these: AI and extensions.
    nonisolated static let neverBackedUpPrefixes = ["thunderstormai", "thunderstormextension"]

    static func isNeverBackedUp(_ key: String) -> Bool {
        if neverBackedUpKeys.contains(key) || extraNeverBackedUpKeys.contains(key) { return true }
        let folded = key.lowercased()
        if neverBackedUpPrefixes.contains(where: { folded.hasPrefix($0) }) { return true }
        return neverBackedUpFragments.contains { folded.contains($0) }
    }

    /// Keys a feature never wants in a backup: its consent switches, what
    /// belongs to this Mac. Also unregisters any of them.
    static func registerNeverBackedUp(_ keys: [String]) {
        extraNeverBackedUpKeys.formUnion(keys)
        for key in keys { settings[key] = nil }
    }

    /// Fallbacks whose switch needs consent (the Shell fallback, AI): their
    /// switch stays as it is on this Mac.
    static func registerNeverBackedUpFallbacks(_ ids: [String]) {
        neverBackedUpFallbackIDs.formUnion(ids)
    }

    static func isNeverBackedUpFallback(_ id: String) -> Bool {
        if neverBackedUpFallbackIDs.contains(id) { return true }
        let folded = id.lowercased()
        return folded.hasPrefix("ai.") || folded.hasPrefix("ai:") || folded.hasPrefix("shell.")
    }

    // MARK: The allowlist

    /// Lets a backup carry `key`. Without `apply` an import writes the
    /// stored value; with it, the owner applies it (and hears of it).
    static func registerSetting(
        _ key: String,
        kind: ThunderstormBackupSettingKind,
        apply: (@MainActor (Any, ThunderstormBackupContext) -> Bool)? = nil,
        read: (@MainActor () -> Any?)? = nil
    ) {
        guard !isNeverBackedUp(key) else {
            assertionFailure("\(key) may never be in a Thunderstorm backup")
            return
        }
        settings[key] = ThunderstormBackupSetting(
            key: key,
            kind: kind,
            apply: apply ?? { value, _ in ThunderstormLibraryBackup.writeDefault(value, forKey: key) },
            read: read ?? { UserDefaults.standard.object(forKey: key) }
        )
    }

    /// Writes `value` unless it is already stored. Returns whether it wrote.
    static func writeDefault(_ value: Any, forKey key: String) -> Bool {
        let defaults = UserDefaults.standard
        if let current = defaults.object(forKey: key) as? NSObject, current.isEqual(value) { return false }
        defaults.set(value, forKey: key)
        return true
    }

    // MARK: Values in the file

    /// A stored value as JSON: data as `{"$data": base64}`, anything JSON
    /// cannot hold (a date) left out.
    nonisolated static func portable(_ value: Any) -> Any? {
        if let data = value as? Data { return ["$data": data.base64EncodedString()] }
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number }
        if let array = value as? [Any] { return array.compactMap { ThunderstormLibraryBackup.portable($0) } }
        if let dictionary = value as? [String: Any] {
            return dictionary.compactMapValues { ThunderstormLibraryBackup.portable($0) }
        }
        return nil
    }

    /// `portable`'s way back.
    nonisolated static func storable(_ value: Any) -> Any? {
        if let dictionary = value as? [String: Any] {
            if dictionary.count == 1, let base64 = dictionary["$data"] as? String {
                return Data(base64Encoded: base64)
            }
            return dictionary.compactMapValues { ThunderstormLibraryBackup.storable($0) }
        }
        if let array = value as? [Any] { return array.compactMap { ThunderstormLibraryBackup.storable($0) } }
        if value is String || value is NSNumber { return value }
        return nil
    }

    // MARK: The category

    private static func registerSettingsCategory() {
        register(ThunderstormBackupCategory(
            id: ThunderstormBackupCategoryID.settings,
            order: 900,
            title: { String(localized: "Settings") },
            localCount: { ThunderstormLibraryBackup.settingsSnapshot().count },
            export: {
                let snapshot = ThunderstormLibraryBackup.settingsSnapshot()
                return snapshot.isEmpty ? nil : snapshot
            },
            count: { ($0 as? [String: Any])?.count ?? 0 },
            restore: { payload, context in
                ThunderstormLibraryBackup.restoreSettings(payload, context: context)
            }
        ))
    }

    /// Every registered setting that is set, as JSON.
    static func settingsSnapshot() -> [String: Any] {
        var snapshot: [String: Any] = [:]
        for (key, setting) in settings where !isNeverBackedUp(key) {
            guard let value = setting.read(), let json = portable(value) else { continue }
            snapshot[key] = json
        }
        return snapshot
    }

    private static func restoreSettings(_ payload: Any, context: ThunderstormBackupContext) -> ThunderstormBackupOutcome {
        var outcome = ThunderstormBackupOutcome()
        guard let incoming = payload as? [String: Any] else { return outcome }
        // Sorted, so two runs of the same file apply in the same order.
        for key in incoming.keys.sorted() {
            // A key this Droppy does not carry, or may never carry, is
            // ignored: a newer Droppy's setting, or a switch only the user
            // turns on.
            guard let setting = settings[key], !isNeverBackedUp(key),
                  let raw = incoming[key], let value = storable(raw), setting.kind.accepts(value) else { continue }
            if setting.apply(value, context) {
                outcome.changed += 1
            } else {
                outcome.unchanged += 1
            }
        }
        return outcome
    }

    // MARK: Thunderstorm's own settings

    /// The settings of every Thunderstorm feature, from its settings pages.
    /// Device-specific ones (the input source, the panel's position) and
    /// consent switches are left out on purpose.
    static func registerBuiltInSettings() {
        registerSettingsCategory()

        // General: how the launcher looks, opens and answers keys.
        for key in [
            ThunderstormPaletteSettings.launcherSizeKey,
            ThunderstormPaletteSettings.appearanceKey,
            ThunderstormPaletteSettings.openOnKey,
            ThunderstormPaletteSettings.escapeKey,
            ThunderstormPaletteSettings.openWithKey,
        ] {
            registerSetting(key, kind: .string)
        }
        registerSetting(ThunderstormPaletteSettings.transparencyKey, kind: .number)
        registerSetting(ThunderstormPaletteSettings.returnToRootKey, kind: .number)
        registerSetting(ThunderstormPaletteSettings.favoritesStripKey, kind: .bool)
        registerSetting(ThunderstormWindowMode.compactKey, kind: .bool)
        registerSetting(AppPreferenceKey.thunderstormEmojiTrigger, kind: .string)

        // Search results. `ThunderstormSearchSources` follows its keys.
        for key in [
            "thunderstormDisabledSearchCategories",
            "thunderstormDisabledSearchDroplets",
            "thunderstormDisabledSystemSettingsPages",
        ] {
            registerSetting(key, kind: .strings)
        }
        registerSetting(ThunderstormIdleListPreferences.suggestionsKey, kind: .bool, apply: { value, _ in
            ThunderstormLibraryBackup.write(value, forKey: ThunderstormIdleListPreferences.suggestionsKey, posting: ThunderstormIdleListPreferences.didChange)
        })
        registerSetting(ThunderstormIdleListPreferences.sectionsKey, kind: .strings, apply: { value, _ in
            ThunderstormLibraryBackup.write(value, forKey: ThunderstormIdleListPreferences.sectionsKey, posting: ThunderstormIdleListPreferences.didChange)
        })
        registerSetting(ThunderstormAppScopes.storageKey, kind: .data, apply: { value, _ in
            ThunderstormLibraryBackup.write(value, forKey: ThunderstormAppScopes.storageKey, posting: ThunderstormAppScopes.didChange)
        })

        // File search.
        registerSetting(ThunderstormFileScopes.storageKey, kind: .strings, apply: { value, _ in
            guard let paths = value as? [String], paths != ThunderstormFileScopes.current() else { return false }
            ThunderstormFileScopes.set(paths)
            return true
        })
        registerSetting(ThunderstormFileExclusions.storageKey, kind: .strings, apply: { value, _ in
            guard let patterns = value as? [String], patterns != ThunderstormFileExclusions.patterns() else { return false }
            ThunderstormFileExclusions.set(patterns)
            return true
        })
        registerSetting(ThunderstormFileSearchSettings.contentsKey, kind: .bool, apply: { value, _ in
            let settings = ThunderstormFileSearchSettings.shared
            guard let on = value as? Bool, on != settings.searchesContents else { return false }
            settings.searchesContents = on
            return true
        })
        registerSetting(ThunderstormFileSearchSettings.recognitionPausedKey, kind: .bool, apply: { value, _ in
            let settings = ThunderstormFileSearchSettings.shared
            guard let paused = value as? Bool, paused != settings.isRecognitionPaused else { return false }
            settings.isRecognitionPaused = paused
            return true
        })

        // Fallbacks and web.
        registerSetting(ThunderstormWebSettings.returnActionKey, kind: .string)
        registerSetting(ThunderstormWebSettings.answersWhileTypingKey, kind: .bool)
        registerSetting(ThunderstormWebSettings.googleResultsPageKey, kind: .bool)
        registerFallbackSettings()

        // Scripts, shell commands and notes.
        registerSetting(ThunderstormShellSettings.loadsInteractiveSetupKey, kind: .bool, apply: { value, _ in
            let settings = ThunderstormShellSettings.shared
            guard let on = value as? Bool, on != settings.loadsInteractiveSetup else { return false }
            settings.loadsInteractiveSetup = on
            return true
        })
        registerSetting(
            ThunderstormMarkdownNotesProvider.folderKey,
            kind: .string,
            apply: { value, _ in
                // Only a folder that is on this Mac, and only where none is
                // chosen yet.
                let provider = ThunderstormMarkdownNotesProvider.shared
                guard provider.folder == nil, let path = value as? String,
                      let folder = ThunderstormLibraryBackup.existingFolder(path) else { return false }
                provider.setFolder(folder)
                return true
            },
            read: {
                UserDefaults.standard.string(forKey: ThunderstormMarkdownNotesProvider.folderKey)
                    .map { ($0 as NSString).abbreviatingWithTildeInPath }
            }
        )
        registerSetting(ThunderstormNotesSession.showsFormattingBarKey, kind: .bool)
        registerSetting(ThunderstormNotesSession.revealsSyntaxKey, kind: .bool)

        // Snippets: how keywords expand, never whether they do.
        for key in [ThunderstormSnippetStore.delimiterKey, ThunderstormSnippetStore.matchCaseKey] {
            registerSetting(key, kind: .bool, apply: { value, _ in
                guard ThunderstormLibraryBackup.writeDefault(value, forKey: key) else { return false }
                ThunderstormSnippetStore.shared.objectWillChange.send()
                ThunderstormSnippetExpander.shared.reload()
                return true
            })
        }

        // Clipboard.
        registerSetting(ThunderstormWindowMode.returnCopiesKey, kind: .bool)
        registerSetting(AppPreferenceKey.thunderstormClipboardDeleteWarningEnabled, kind: .bool)
        registerSetting(AppPreferenceKey.clipboardRetentionDays, kind: .number, apply: { value, _ in
            let manager = ClipboardManager.shared
            guard let days = (value as? NSNumber)?.intValue, days >= 0, days != manager.retentionDays else { return false }
            manager.retentionDays = days
            return true
        })

        // Window management.
        registerSetting(ThunderstormWindowSettings.repeatKey, kind: .string)
        registerSetting(ThunderstormWindowSettings.gapKey, kind: .number)
        registerSetting(ThunderstormWindowSettings.spacesKey, kind: .bool)

        // Window switcher and menus.
        registerSetting(ThunderstormNavigationSettings.includesAppleMenuKey, kind: .bool)
        registerSetting(ThunderstormNavigationSettings.excludedMenuAppsKey, kind: .strings, apply: { value, _ in
            guard ThunderstormLibraryBackup.writeDefault(value, forKey: ThunderstormNavigationSettings.excludedMenuAppsKey) else {
                return false
            }
            ThunderstormMenuSearchExclusions.shared.reload()
            return true
        })

        // The Hyper key's options (`HyperKeyManager` follows the stored
        // keys). Whether the Hyper key is on stays this Mac's choice.
        registerSetting(AppPreferenceKey.hyperKeyPhysicalKey, kind: .string)
        registerSetting(AppPreferenceKey.hyperKeyQuickPress, kind: .string)

        registerMeetingsSettings()
    }

    /// Calendar, meetings and camera. Reading calendars at all, which ones,
    /// auto-join and the camera check are the person's to turn on, here
    /// only (`ThunderstormMeetingsSettings.consentGatedKeys`); the camera
    /// in use and the joined ledger belong to this Mac. The rest is how
    /// meetings show, and travels. Meetings follows its keys itself.
    private static func registerMeetingsSettings() {
        registerNeverBackedUp(ThunderstormMeetingsSettings.consentGatedKeys + [
            ThunderstormMeetingsSettings.cameraDeviceKey,
            ThunderstormMeetingsSettings.joinedLedgerKey,
        ])
        registerSetting(ThunderstormMeetingsSettings.leadMinutesKey, kind: .number)
        registerSetting(ThunderstormMeetingsSettings.upcomingCountKey, kind: .number)
        registerSetting(ThunderstormMeetingsSettings.rangeKey, kind: .string)
        registerSetting(ThunderstormMeetingsSettings.onlyWithLinksKey, kind: .bool)
        registerSetting(ThunderstormMeetingsSettings.nativeAppsKey, kind: .bool)
        registerSetting(ThunderstormMeetingsSettings.browserKey, kind: .string)
        registerSetting(ThunderstormMeetingsSettings.notchKey, kind: .string)
        registerSetting(ThunderstormMeetingsSettings.cameraMirrorKey, kind: .bool)
    }

    /// The Fallbacks page: order, switches and learning. A consent-gated
    /// fallback's switch (Shell, AI) is neither written nor read.
    private static func registerFallbackSettings() {
        let orderKey = "thunderstormFallbackOrder"
        let switchesKey = "thunderstormFallbackSwitches"
        registerSetting(orderKey, kind: .strings, apply: { value, context in
            guard let ids = value as? [String] else { return false }
            let remapped = ids.map { context.remap($0) }
            guard remapped != (UserDefaults.standard.stringArray(forKey: orderKey) ?? []) else { return false }
            UserDefaults.standard.set(remapped, forKey: orderKey)
            ThunderstormFallbackSettings.shared.reloadFromDefaults()
            return true
        })
        registerSetting(
            switchesKey,
            kind: .dictionary,
            apply: { value, context in
                guard let incoming = value as? [String: Any] else { return false }
                var switches = UserDefaults.standard.dictionary(forKey: switchesKey) as? [String: Bool] ?? [:]
                var changed = false
                for (rawID, rawValue) in incoming {
                    let id = context.remap(rawID)
                    guard let isOn = rawValue as? Bool,
                          !ThunderstormLibraryBackup.isNeverBackedUpFallback(id),
                          switches[id] != isOn else { continue }
                    switches[id] = isOn
                    changed = true
                }
                guard changed else { return false }
                UserDefaults.standard.set(switches, forKey: switchesKey)
                ThunderstormFallbackSettings.shared.reloadFromDefaults()
                return true
            },
            read: {
                (UserDefaults.standard.dictionary(forKey: switchesKey) as? [String: Bool])?
                    .filter { !ThunderstormLibraryBackup.isNeverBackedUpFallback($0.key) }
            }
        )
        registerSetting("thunderstormFallbackLearnsFromPicks", kind: .bool, apply: { value, _ in
            let settings = ThunderstormFallbackSettings.shared
            guard let on = value as? Bool, on != settings.learnsFromPicks else { return false }
            settings.learnsFromPicks = on
            return true
        })
    }

    // MARK: Pieces

    /// Writes and tells the owner, who reads the stored key itself.
    private static func write(_ value: Any, forKey key: String, posting name: Notification.Name) -> Bool {
        guard writeDefault(value, forKey: key) else { return false }
        NotificationCenter.default.post(name: name, object: nil)
        return true
    }

    /// `path` ("~" for the home folder) when it is a folder on this Mac.
    static func existingFolder(_ path: String) -> URL? {
        let expanded = (path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        guard !expanded.isEmpty else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }
}
