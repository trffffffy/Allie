import DroppyKit
//
//  ThunderstormRaycastConfigImport.swift
//  Droppy
//
//  Import from Raycast: a Raycast 2.x ".rayconfig" export (Export Settings &
//  Data in Raycast), unlocked with the passphrase the user chose when
//  exporting. The passphrase is typed in Thunderstorm's import page, used
//  once, and never stored or looked up in the Keychain. Droppy's clipboard
//  import already opens this format (`ClipboardRaycastArchive`); this reads
//  the same decrypted file for everything else Thunderstorm has a place
//  for:
//
//  - quicklinks, with `{Query}` turned into `{argument}` and the app each
//    opens with kept when it is on this Mac;
//  - snippets, with their keywords (snippet expansion is never turned on);
//  - aliases, hotkeys and favourites, on the apps, quicklinks, snippets and
//    commands Droppy has too; a hotkey with a modifier or key Thunderstorm
//    does not know (fn, Hyper) is skipped;
//  - clipboard history, through the clipboard's own import;
//  - a few settings: the launcher's appearance and compact window.
//
//  The export's layout is not documented, so the reader does not depend on
//  one: it walks the whole file and recognises each thing by its own fields
//  (a link and a name under a quicklinks key, a text and a name under a
//  snippets key, an alias or a hotkey beside an app's bundle identifier).
//  What it finds becomes a Thunderstorm backup in memory, and the import
//  page shows it and brings it in like any other backup: the same choice of
//  categories, the same additive rules, the same summary. Importing a
//  quicklink turns quicklinks on in search.
//

import AppKit
import Carbon.HIToolbox
import Foundation

/// What a decrypted export holds that Thunderstorm can use: plain values,
/// read off the main thread.
struct ThunderstormRaycastScan: Sendable {
    struct Quicklink: Sendable {
        var name: String
        var link: String
        var keyword: String
        var application: String?
        /// This scan's own name for it, so an alias or hotkey beside it
        /// finds it.
        var marker: String
    }

    struct Snippet: Sendable {
        var name: String
        var text: String
        var keyword: String
        var marker: String
    }

    /// An alias, hotkey or favourite, and every clue to whose it is.
    struct EntryHint: Sendable {
        var bundleIDs: [String] = []
        var appPaths: [String] = []
        var identifiers: [String] = []
        var titles: [String] = []
        var aliases: [String] = []
        var hotkey: SavedShortcut?
        var hasUnreadableHotkey = false
        var isFavorite = false

        var carriesSomething: Bool { !aliases.isEmpty || hotkey != nil || isFavorite }
    }

    var quicklinks: [Quicklink] = []
    var snippets: [Snippet] = []
    var hints: [EntryHint] = []
    /// An id a quicklink or snippet carries in the export -> its marker.
    var sourceIDs: [String: String] = [:]
    var appearance: String?
    var compactWindow: Bool?
    var clipboard: ClipboardImportReader.Batch?
}

enum ThunderstormRaycastConfigImport {
    /// The file type the open panel offers.
    static let fileExtension = "rayconfig"

    // MARK: Reading the export

    /// Unlocks and reads an export. Slow on purpose (the passphrase is
    /// stretched before it opens anything): call it off the main thread. A
    /// wrong passphrase throws `ClipboardImportReader.ImportError.passphrase`,
    /// whose message says so.
    static func scan(file: URL, passphrase: String) throws -> ThunderstormRaycastScan {
        let payload = try ClipboardRaycastArchive.read(file: file, passphrase: passphrase)
        guard let root = try JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            throw ClipboardImportReader.ImportError.corruptExport
        }
        var walker = Walker()
        walker.walk(root, path: [], depth: 0)
        var scan = walker.scan
        scan.clipboard = nil
        return scan
    }

    /// Walks the decrypted file once and keeps what it recognises.
    private struct Walker {
        var scan = ThunderstormRaycastScan()
        private var visited = 0
        private static let nodeLimit = 2_000_000
        private static let depthLimit = 48

        mutating func walk(_ value: Any, path: [String], depth: Int) {
            visited += 1
            guard depth < Self.depthLimit, visited < Self.nodeLimit else { return }
            if let array = value as? [Any] {
                for item in array { walk(item, path: path, depth: depth + 1) }
                return
            }
            guard let object = value as? [String: Any] else { return }
            let folded = path.map { $0.lowercased() }
            let underQuicklinks = folded.contains { $0.contains("quicklink") }
            let underSnippets = folded.contains { $0.contains("snippet") }
            let underFavorites = folded.last.map { $0.contains("favorite") || $0.contains("favourite") } ?? false
            let fields = Fields(object)

            var marker: String?
            if underQuicklinks, let quicklink = Self.quicklink(fields, index: scan.quicklinks.count) {
                scan.quicklinks.append(quicklink)
                marker = quicklink.marker
            } else if underSnippets, let snippet = Self.snippet(fields, index: scan.snippets.count) {
                scan.snippets.append(snippet)
                marker = snippet.marker
            }
            if let marker {
                for id in fields.strings(["id", "identifier", "uuid", "key"]) { scan.sourceIDs[id] = marker }
            }

            // An alias, hotkey or favourite on this object itself.
            var hint = Self.hint(fields)
            if let marker { hint.identifiers.insert(marker, at: 0) }
            if underFavorites { hint.isFavorite = true }
            if hint.carriesSomething || hint.hasUnreadableHotkey { scan.hints.append(hint) }

            for key in object.keys.sorted() {
                guard let child = object[key] else { continue }
                let lower = key.lowercased()
                // Clipboard history is read on its own, by the clipboard's
                // reader; walking it would only cost time.
                if lower.contains("clipboard") { continue }
                Self.mapHints(key: lower, value: child, into: &scan)
                noteSetting(key: lower, value: child)
                walk(child, path: path + [key], depth: depth + 1)
            }
        }

        private mutating func noteSetting(key: String, value: Any) {
            if scan.appearance == nil, ["appearance", "theme", "colorscheme", "appearancemode"].contains(key),
               let text = value as? String {
                scan.appearance = text
            }
            if scan.compactWindow == nil, ["compactmode", "iscompactmode", "usecompactmode", "compactmodeenabled"].contains(key),
               let isOn = value as? Bool {
                scan.compactWindow = isOn
            }
        }

        private static func quicklink(_ fields: Fields, index: Int) -> ThunderstormRaycastScan.Quicklink? {
            guard let link = fields.string(["link", "url"]),
                  !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            var application = fields.string(["openwith", "openwithbundleid", "applicationbundleid", "appbundleid", "application"])
            if application == nil, let app = fields.object("application") {
                application = Fields(app).string(["bundleid", "bundleidentifier", "path", "name"])
            }
            return ThunderstormRaycastScan.Quicklink(
                name: fields.string(["name", "title"]) ?? "",
                link: link,
                keyword: fields.string(["keyword"]) ?? "",
                application: application,
                marker: "quicklink#\(index)"
            )
        }

        private static func snippet(_ fields: Fields, index: Int) -> ThunderstormRaycastScan.Snippet? {
            guard let text = fields.string(["text", "snippet", "content"]), !text.isEmpty else { return nil }
            return ThunderstormRaycastScan.Snippet(
                name: fields.string(["name", "title"]) ?? "",
                text: text,
                keyword: fields.string(["keyword"]) ?? "",
                marker: "snippet#\(index)"
            )
        }

        /// What an object says about itself: whose it is, its aliases, its
        /// hotkey, whether it is a favourite.
        private static func hint(_ fields: Fields) -> ThunderstormRaycastScan.EntryHint {
            var hint = ThunderstormRaycastScan.EntryHint()
            hint.bundleIDs = fields.strings(["bundleid", "bundleidentifier", "bundle_id", "appbundleid", "applicationbundleid"])
            hint.appPaths = fields.strings(["path", "apppath", "applicationpath", "url", "fileurl"]).filter {
                let folded = $0.lowercased()
                return folded.hasSuffix(".app") || folded.hasSuffix(".app/")
            }
            hint.identifiers = fields.strings([
                "id", "identifier", "key", "uuid", "commandid", "commandidentifier", "extensionid", "commandname", "itemid",
            ])
            hint.titles = fields.strings(["title", "name", "commandtitle", "displayname"])
            hint.aliases = fields.strings(["alias"]) + fields.stringList("aliases")
            hint.aliases = hint.aliases.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            for key in ["hotkey", "shortcut", "keyboardshortcut", "globalhotkey", "keybinding"] {
                guard let value = fields.value(key) else { continue }
                switch ThunderstormRaycastConfigImport.parseHotkey(value) {
                case .shortcut(let shortcut): hint.hotkey = shortcut
                case .unreadable: hint.hasUnreadableHotkey = true
                case .absent: break
                }
            }
            for key in ["favorite", "isfavorite", "favourite", "isfavourite", "favorited", "isfavorited"] {
                if (fields.value(key) as? Bool) == true { hint.isFavorite = true }
            }
            return hint
        }

        /// Maps whose keys say whose: `{"aliases": {"com.apple.Safari": "sf"}}`,
        /// `{"hotkeys": {"<id>": "cmd+opt+s"}}`, `{"favorites": ["<id>"]}`.
        private static func mapHints(key: String, value: Any, into scan: inout ThunderstormRaycastScan) {
            if key.contains("favorite") || key.contains("favourite"), let list = value as? [String] {
                for id in list where !id.isEmpty {
                    var hint = ThunderstormRaycastScan.EntryHint()
                    hint.identifiers = [id]
                    hint.isFavorite = true
                    scan.hints.append(hint)
                }
                return
            }
            guard let map = value as? [String: Any] else { return }
            if key.contains("alias") {
                for (id, raw) in map {
                    var hint = ThunderstormRaycastScan.EntryHint()
                    hint.identifiers = [id]
                    if let alias = raw as? String {
                        hint.aliases = [alias]
                    } else if let aliases = raw as? [String] {
                        hint.aliases = aliases
                    }
                    hint.aliases = hint.aliases.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                    if !hint.aliases.isEmpty { scan.hints.append(hint) }
                }
            } else if key.contains("hotkey") || key.contains("shortcut") {
                for (id, raw) in map {
                    var hint = ThunderstormRaycastScan.EntryHint()
                    hint.identifiers = [id]
                    switch ThunderstormRaycastConfigImport.parseHotkey(raw) {
                    case .shortcut(let shortcut): hint.hotkey = shortcut
                    case .unreadable: hint.hasUnreadableHotkey = true
                    case .absent: continue
                    }
                    scan.hints.append(hint)
                }
            }
        }
    }

    /// An object's fields, looked up without regard to case.
    private struct Fields {
        private var values: [String: Any] = [:]

        init(_ object: [String: Any]) {
            for (key, value) in object { values[key.lowercased()] = value }
        }

        func value(_ key: String) -> Any? { values[key] }

        func object(_ key: String) -> [String: Any]? { values[key] as? [String: Any] }

        func string(_ keys: [String]) -> String? {
            for key in keys {
                if let text = values[key] as? String, !text.isEmpty { return text }
            }
            return nil
        }

        func strings(_ keys: [String]) -> [String] {
            keys.compactMap { values[$0] as? String }.filter { !$0.isEmpty }
        }

        func stringList(_ key: String) -> [String] {
            if let list = values[key] as? [String] { return list }
            if let text = values[key] as? String { return [text] }
            return []
        }
    }

    // MARK: Hotkeys

    enum HotkeyReading: Equatable {
        case absent
        case shortcut(SavedShortcut)
        /// There is one, but with a modifier or key Thunderstorm does not
        /// have (fn, Hyper), or a bare letter that would take the key from
        /// every app.
        case unreadable
    }

    /// "cmd+shift+k", "Command-Option-K", "⌘⇧K", or
    /// `{ "modifiers": ["cmd", "shift"], "key": "k" }`.
    static func parseHotkey(_ value: Any) -> HotkeyReading {
        if let text = value as? String {
            return parseHotkey(text: text)
        }
        if let object = value as? [String: Any] {
            let fields = Fields(object)
            guard let key = fields.string(["key", "character", "keyequivalent"]) else {
                return object.isEmpty ? .absent : .unreadable
            }
            let modifiers = fields.stringList("modifiers")
            return shortcut(modifiers: modifiers.count == 1 ? tokens(modifiers[0]) : modifiers, key: key)
        }
        return .absent
    }

    static func parseHotkey(text: String) -> HotkeyReading {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return .absent }
        // "⌘⇧K": the symbols, then the key.
        var symbols: [String] = []
        var rest = Substring(trimmed)
        while let first = rest.first, "⌘⌥⌃⇧".contains(first) {
            symbols.append(String(first))
            rest = rest.dropFirst()
        }
        if !symbols.isEmpty {
            return shortcut(modifiers: symbols, key: String(rest))
        }
        let parts = tokens(trimmed)
        guard let key = parts.last else { return .absent }
        return shortcut(modifiers: Array(parts.dropLast()), key: key)
    }

    /// "cmd+shift+-" -> ["cmd", "shift", "-"]: "+", "-" and spaces separate,
    /// and one that is where a word should be is the key itself.
    private static func tokens(_ text: String) -> [String] {
        let separators: Set<Character> = ["+", "-", " "]
        var parts: [String] = []
        var current = ""
        for character in text {
            if separators.contains(character) {
                if current.isEmpty {
                    current.append(character)
                } else {
                    parts.append(current)
                    current = ""
                }
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    private static func shortcut(modifiers names: [String], key: String) -> HotkeyReading {
        var flags: NSEvent.ModifierFlags = []
        for name in names {
            switch name.lowercased() {
            case "cmd", "command", "⌘": flags.insert(.command)
            case "opt", "option", "alt", "⌥": flags.insert(.option)
            case "ctrl", "control", "ctl", "⌃", "^": flags.insert(.control)
            case "shift", "⇧": flags.insert(.shift)
            // fn, Hyper, Caps Lock and anything else: not a chord here.
            default: return .unreadable
            }
        }
        guard let code = keyCode(for: key) else { return .unreadable }
        if flags.isEmpty, !functionKeyCodes.contains(code) { return .unreadable }
        return .shortcut(SavedShortcut(keyCode: code, modifiers: flags.rawValue))
    }

    private static func keyCode(for key: String) -> Int? {
        let folded = key.lowercased()
        if let code = keyCodes[folded] { return code }
        if folded.count > 1, folded.hasPrefix("f"), let number = Int(folded.dropFirst()), (1...20).contains(number) {
            return functionKeys[number - 1]
        }
        return nil
    }

    private static let functionKeys: [Int] = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]
    private static let functionKeyCodes = Set(functionKeys)

    /// Virtual key codes by name, from the US layout the codes are named
    /// after (Carbon's `kVK_ANSI_*`), which is how a chord is stored.
    private static let keyCodes: [String: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
        "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
        "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
        "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "-": kVK_ANSI_Minus, "minus": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "equal": kVK_ANSI_Equal,
        "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket, "\\": kVK_ANSI_Backslash, "backslash": kVK_ANSI_Backslash,
        ";": kVK_ANSI_Semicolon, "semicolon": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, "quote": kVK_ANSI_Quote,
        ",": kVK_ANSI_Comma, "comma": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "period": kVK_ANSI_Period,
        "/": kVK_ANSI_Slash, "slash": kVK_ANSI_Slash, "`": kVK_ANSI_Grave, "grave": kVK_ANSI_Grave, "backtick": kVK_ANSI_Grave,
        "space": kVK_Space, "return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab,
        "escape": kVK_Escape, "esc": kVK_Escape, "delete": kVK_Delete, "backspace": kVK_Delete,
        "forwarddelete": kVK_ForwardDelete, "deleteforward": kVK_ForwardDelete,
        "up": kVK_UpArrow, "arrowup": kVK_UpArrow, "uparrow": kVK_UpArrow, "↑": kVK_UpArrow,
        "down": kVK_DownArrow, "arrowdown": kVK_DownArrow, "downarrow": kVK_DownArrow, "↓": kVK_DownArrow,
        "left": kVK_LeftArrow, "arrowleft": kVK_LeftArrow, "leftarrow": kVK_LeftArrow, "←": kVK_LeftArrow,
        "right": kVK_RightArrow, "arrowright": kVK_RightArrow, "rightarrow": kVK_RightArrow, "→": kVK_RightArrow,
        "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
    ]

    // MARK: As a backup

    /// What the scan found, as a backup the import page shows and brings
    /// in. Nil when it found nothing Thunderstorm has a place for.
    @MainActor
    static func document(from scan: ThunderstormRaycastScan, fileName: String) -> ThunderstormBackupDocument? {
        var payloads: [String: Any] = [:]
        var notes: [String] = []
        /// Marker -> the command id of the item made for it.
        var commandIDs: [String: String] = [:]

        var quicklinks: [ThunderstormQuicklink] = []
        for item in scan.quicklinks {
            let link = ThunderstormPlaceholders.importedTemplate(item.link.trimmingCharacters(in: .whitespacesAndNewlines))
            let quicklink = ThunderstormQuicklink(
                name: item.name.isEmpty ? (ThunderstormQuicklinkProvider.host(of: link) ?? link) : item.name,
                link: link,
                keyword: item.keyword,
                preferredAppBundleID: ThunderstormQuicklinkOpener.bundleID(forApplication: item.application)
            )
            quicklinks.append(quicklink)
            commandIDs[item.marker] = quicklink.commandID
        }
        if !quicklinks.isEmpty {
            payloads[ThunderstormBackupCategoryID.quicklinks] = ThunderstormLibraryBackup.jsonValue(quicklinks)
        }

        var snippets: [ThunderstormSnippet] = []
        for item in scan.snippets {
            let text = ThunderstormPlaceholders.importedTemplate(item.text)
            let snippet = ThunderstormSnippet(
                name: item.name.isEmpty ? ThunderstormLibraryEditors.suggestedName(for: text) : item.name,
                text: text,
                keyword: item.keyword
            )
            snippets.append(snippet)
            commandIDs[item.marker] = snippet.commandID
        }
        if !snippets.isEmpty, let items = ThunderstormLibraryBackup.jsonValue(snippets) {
            payloads[ThunderstormBackupCategoryID.snippets] = ["items": items]
        }

        // Aliases, hotkeys and favourites, on what Droppy has too.
        let commandTitles = Dictionary(
            ThunderstormCommandCatalog.shared.launcherDescriptors.map { ($0.title.lowercased(), $0.id) },
            uniquingKeysWith: { first, _ in first }
        )
        var aliases: [String: ThunderstormEntryRecord] = [:]
        var hotkeys: [String: ThunderstormBackupHotkeyRecord] = [:]
        var favorites: [String] = []
        var unmatched = 0
        var unreadable = 0
        for hint in scan.hints {
            if hint.hasUnreadableHotkey, hint.hotkey == nil { unreadable += 1 }
            guard hint.carriesSomething else { continue }
            guard let entryID = entryID(for: hint, commandIDs: commandIDs, sourceIDs: scan.sourceIDs, commandTitles: commandTitles) else {
                unmatched += 1
                continue
            }
            if !hint.aliases.isEmpty {
                var record = aliases[entryID] ?? ThunderstormEntryRecord()
                for alias in hint.aliases {
                    let clean = ThunderstormEntryStore.sanitizedAlias(alias)
                    guard !clean.isEmpty, !record.aliases.contains(where: { $0.lowercased() == clean.lowercased() }) else { continue }
                    record.aliases.append(clean)
                }
                if record.title == nil { record.title = hint.titles.first }
                if !record.aliases.isEmpty { aliases[entryID] = record }
            }
            if let hotkey = hint.hotkey, hotkeys[entryID] == nil {
                hotkeys[entryID] = ThunderstormBackupHotkeyRecord(hotkey: hotkey, title: hint.titles.first)
            }
            if hint.isFavorite, !favorites.contains(entryID) {
                favorites.append(entryID)
            }
        }
        if !aliases.isEmpty {
            payloads[ThunderstormBackupCategoryID.aliases] = ThunderstormLibraryBackup.jsonValue(aliases)
        }
        if !hotkeys.isEmpty {
            payloads[ThunderstormBackupCategoryID.hotkeys] = ThunderstormLibraryBackup.jsonValue(hotkeys)
        }
        if !favorites.isEmpty {
            payloads[ThunderstormBackupCategoryID.favorites] = favorites
        }
        if unreadable > 0 {
            notes.append(String(localized: "\(unreadable) hotkeys use a key or modifier Vela does not have."))
        }
        if unmatched > 0 {
            notes.append(String(localized: "\(unmatched) aliases, hotkeys or favorites belong to commands Allie does not have."))
        }

        if let batch = scan.clipboard {
            if let part = ThunderstormLibraryBackup.clipboardHistoryPart(from: batch.items) {
                payloads[ThunderstormBackupCategoryID.clipboardHistory] = part
            }
            if batch.unsupported > 0 {
                notes.append(String(localized: "\(batch.unsupported) clipboard entries are images, files or groups Allie cannot bring in."))
            }
        }

        // A few settings, by the allowlist's own keys.
        var settings: [String: Any] = [:]
        if let appearance = scan.appearance?.lowercased() {
            if appearance.contains("dark") {
                settings[ThunderstormPaletteSettings.appearanceKey] = ThunderstormPaletteSettings.Appearance.dark.rawValue
            } else if appearance.contains("light") {
                settings[ThunderstormPaletteSettings.appearanceKey] = ThunderstormPaletteSettings.Appearance.light.rawValue
            } else if appearance.contains("system") || appearance.contains("auto") {
                settings[ThunderstormPaletteSettings.appearanceKey] = ThunderstormPaletteSettings.Appearance.system.rawValue
            }
        }
        if let compact = scan.compactWindow {
            settings[ThunderstormWindowMode.compactKey] = compact
        }
        if !settings.isEmpty {
            payloads[ThunderstormBackupCategoryID.settings] = settings
        }

        guard !payloads.isEmpty else { return nil }
        return ThunderstormBackupDocument(
            version: 0,
            created: nil,
            droppyVersion: nil,
            sourceName: fileName,
            source: .raycast,
            payloads: payloads,
            notes: notes
        )
    }

    /// The Droppy entry a hint belongs to: an item from this same export
    /// first, then an app on this Mac, then a Droppy command by its name.
    @MainActor
    private static func entryID(
        for hint: ThunderstormRaycastScan.EntryHint,
        commandIDs: [String: String],
        sourceIDs: [String: String],
        commandTitles: [String: String]
    ) -> String? {
        for identifier in hint.identifiers {
            if let commandID = commandIDs[identifier] {
                return ThunderstormEntryID.command(commandID)
            }
            if let marker = sourceIDs[identifier], let commandID = commandIDs[marker] {
                return ThunderstormEntryID.command(commandID)
            }
            for (sourceID, marker) in sourceIDs where sourceID.count >= 8 && identifier.contains(sourceID) {
                if let commandID = commandIDs[marker] { return ThunderstormEntryID.command(commandID) }
            }
        }
        for candidate in hint.bundleIDs + hint.identifiers where isInstalledApp(candidate) {
            return ThunderstormEntryID.app(bundleIdentifier: candidate)
        }
        for rawPath in hint.appPaths {
            var path = rawPath
            if path.lowercased().hasPrefix("file://") { path = URL(string: path)?.path ?? path }
            path = (path as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: path) else { continue }
            return ThunderstormEntryID.app(path: URL(fileURLWithPath: path).standardizedFileURL.path)
        }
        for identifier in hint.identifiers {
            for candidate in embeddedBundleIdentifiers(in: identifier) where isInstalledApp(candidate) {
                return ThunderstormEntryID.app(bundleIdentifier: candidate)
            }
        }
        for title in hint.titles {
            if let commandID = commandTitles[title.lowercased()] {
                return ThunderstormEntryID.command(commandID)
            }
        }
        for title in hint.titles {
            if let bundleID = ThunderstormQuicklinkOpener.bundleID(forApplication: title), isInstalledApp(bundleID) {
                return ThunderstormEntryID.app(bundleIdentifier: bundleID)
            }
        }
        return nil
    }

    private static func isInstalledApp(_ candidate: String) -> Bool {
        guard candidate.contains("."), !candidate.contains("/"), !candidate.contains(" ") else { return false }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: candidate) != nil
    }

    /// "com.apple.Safari" inside "applications_com.apple.Safari".
    private static func embeddedBundleIdentifiers(in text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: "[A-Za-z0-9-]+(?:\\.[A-Za-z0-9-]+){2,}") else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
    }
}
