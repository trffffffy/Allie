import DroppyKit
//
//  ThunderstormAppNames.swift
//  Droppy
//
//  Every name an application answers to besides the one on its row:
//
//  - its name in the Mac's language and in English, and the bundle's own
//    name when the user renamed the bundle in Finder;
//  - every localized name the bundle declares, in any language, at a lower
//    weight so a word in another language never outranks a real hit;
//  - the Latin spelling of a non-Latin name (pinyin, romaji, Cyrillic in
//    Latin letters), with Foundation's own transliteration;
//  - names it had before: the well-known renames below, and any title this
//    Mac saw it under before the developer renamed it.
//
//  The bundle identifier is not a name: the index matches it only when it is
//  typed literally.
//
//  Everything here reads files and runs off the main thread, inside the app
//  index's walk (`ThunderstormAppIndex`).
//

import Foundation

enum ThunderstormAppNames {
    /// What `Contents/Info.plist` says.
    struct BundleInfo: Sendable {
        var bundleIdentifier: String?
        var displayName: String?
        var bundleName: String?
        /// When the plist last changed, so a later walk can tell whether the
        /// localized names it read are still current.
        var modified: Date?
    }

    static func readBundleInfo(appURL: URL) -> BundleInfo {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        let modified = (try? plistURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard let info = NSDictionary(contentsOf: plistURL) else {
            // An iPhone or iPad app wrapped for the Mac keeps its plist inside.
            if let bundle = Bundle(url: appURL) {
                return BundleInfo(
                    bundleIdentifier: bundle.bundleIdentifier,
                    displayName: bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
                    bundleName: bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
                    modified: modified
                )
            }
            return BundleInfo(modified: modified)
        }
        return BundleInfo(
            bundleIdentifier: (info["CFBundleIdentifier"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            displayName: info["CFBundleDisplayName"] as? String,
            bundleName: info["CFBundleName"] as? String,
            modified: modified
        )
    }

    /// A name as people read it: no soft hyphens (Dutch "Reken­machine"
    /// carries one), no ".app", no stray whitespace.
    static func cleaned(_ name: String) -> String {
        var value = name.replacingOccurrences(of: "\u{00AD}", with: "")
        if value.lowercased().hasSuffix(".app") {
            value = String(value.dropLast(4))
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Localized names

    /// The names a bundle declares per language, from `InfoPlist.loctable`
    /// (one file for every language) or, failing that, each
    /// `<language>.lproj/InfoPlist.strings`.
    static func localizedNames(appURL: URL) -> [(language: String, name: String)] {
        let resources = appURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        var names: [(language: String, name: String)] = []

        func collect(_ table: [String: Any], language: String) {
            for key in ["CFBundleDisplayName", "CFBundleName"] {
                if let value = table[key] as? String {
                    let name = cleaned(value)
                    if !name.isEmpty { names.append((language, name)) }
                }
            }
        }

        if let loctable = NSDictionary(contentsOf: resources.appendingPathComponent("InfoPlist.loctable")) as? [String: Any] {
            for (language, table) in loctable {
                if let table = table as? [String: Any] { collect(table, language: language) }
            }
            return names
        }

        guard let items = try? FileManager.default.contentsOfDirectory(atPath: resources.path) else { return [] }
        for item in items where item.hasSuffix(".lproj") {
            let stringsURL = resources.appendingPathComponent(item).appendingPathComponent("InfoPlist.strings")
            guard let table = NSDictionary(contentsOf: stringsURL) as? [String: Any] else { continue }
            collect(table, language: String(item.dropLast(".lproj".count)))
        }
        return names
    }

    /// English, the Mac's own languages and the base localization: the
    /// names that count in full. Every other language is a foreign name.
    static func isPrimaryLanguage(_ language: String) -> Bool {
        let lowered = language.lowercased()
        if lowered == "base" || lowered == "english" || lowered.hasPrefix("en") { return true }
        for preferred in Locale.preferredLanguages {
            let code = preferred.lowercased()
            let base = code.split(separator: "-").first.map(String.init) ?? code
            if lowered == code || lowered.replacingOccurrences(of: "_", with: "-") == code || lowered == base {
                return true
            }
        }
        return false
    }

    // MARK: - Transliteration

    /// The Latin spelling of a name written in another script, without tone
    /// marks or accents ("微信" is "wei xin"), or nil for a name that is
    /// already Latin.
    static func transliteration(of name: String) -> String? {
        let hasNonLatin = name.unicodeScalars.contains { scalar in
            scalar.properties.isAlphabetic && scalar.value > 0x024F
        }
        guard hasNonLatin,
              let latin = name.applyingTransform(.toLatin, reverse: false)?
                .applyingTransform(.stripDiacritics, reverse: false) else { return nil }
        let trimmed = latin.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == name ? nil : trimmed
    }

    // MARK: - Former names

    /// Renames everyone still types the old name of.
    private static let formerNamesByBundle: [String: [String]] = [
        "com.apple.systempreferences": ["System Preferences"],
        "com.apple.Music": ["iTunes"],
        "com.apple.iCal": ["iCal"],
        "com.apple.AddressBook": ["Address Book"],
        "com.apple.Photos": ["iPhoto"],
        "com.apple.iBooksX": ["iBooks"],
        "com.apple.AppStore": ["Mac App Store"],
        "com.apple.ScriptEditor2": ["AppleScript Editor"],
        "com.apple.SystemProfiler": ["System Profiler"],
        "com.apple.exposelauncher": ["Exposé"],
        "com.apple.FinalCut": ["Final Cut Pro X"],
        "com.apple.logic10": ["Logic Pro X"],
        "com.apple.findmy": ["Find My iPhone", "Find My Friends"],
        "com.apple.MobileSMS": ["iChat"],
    ]

    static func knownFormerNames(bundleIdentifier: String) -> [String] {
        formerNamesByBundle[bundleIdentifier] ?? []
    }
}

/// The titles this Mac saw each application under, so an app its developer
/// renamed still answers to the name it had (by bundle identifier). Read and
/// written by the app index's walk, off the main thread.
final class ThunderstormAppTitleHistory: @unchecked Sendable {
    static let shared = ThunderstormAppTitleHistory()

    private struct Entry: Codable {
        var title: String
        var former: [String] = []
    }

    private static let file = ThunderstormJSONFile<[String: Entry]>(name: "AppTitles.json")
    private static let maximumFormerNames = 3

    private let lock = NSLock()
    private var entries: [String: Entry]?
    private var isDirty = false

    /// Notes `title` as the current name of `bundleIdentifier` and returns
    /// the names it had before.
    func formerNames(bundleIdentifier: String, currentTitle title: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        if entries == nil { entries = Self.file.load() ?? [:] }
        guard var entry = entries?[bundleIdentifier] else {
            entries?[bundleIdentifier] = Entry(title: title)
            isDirty = true
            return []
        }
        if entry.title != title {
            entry.former.removeAll { $0 == title }
            entry.former.insert(entry.title, at: 0)
            entry.former = Array(entry.former.prefix(Self.maximumFormerNames))
            entry.title = title
            entries?[bundleIdentifier] = entry
            isDirty = true
        }
        return entry.former
    }

    /// Writes what changed during a walk, once at its end.
    func saveIfNeeded() {
        lock.lock()
        let snapshot = isDirty ? entries : nil
        isDirty = false
        lock.unlock()
        if let snapshot { Self.file.save(snapshot) }
    }
}
