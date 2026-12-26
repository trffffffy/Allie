import DroppyKit
//
//  ThunderstormLibraryTransfer.swift
//  Droppy
//
//  Quicklinks and snippets to and from a readable JSON file: an array of
//  plain objects, one per item, that a person can read, edit and share.
//
//      [{ "name": "Wikipedia", "link": "https://en.wikipedia.org/wiki/Special:Search?search={argument}", "keyword": "wiki" }]
//      [{ "name": "Address", "text": "Droppy Lane 1", "keyword": ";addr" }]
//
//  A quicklink may also carry `app` (the bundle id it opens in), `symbol`
//  (an SF Symbol for its row), `fallback`, `active` (false when switched
//  off) and `whenNothingSelected`.
//
//  An import adds what is new and skips what is already here (the same
//  name, or the same link or text), then says how many of each. It reads
//  this format, files exported by earlier builds (`openWith`, `icon` and
//  `enabled`), the same arrays from another launcher (`url` for `link`,
//  `title` for `name`, `application` for the app it opens with, and
//  `{Query}` becomes `{argument}`), and the quicklinks or snippets inside a
//  Thunderstorm library backup.
//

import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
enum ThunderstormLibraryTransfer {
    // MARK: Quicklinks

    /// Asks where, writes the file, and says what happened (nil when the
    /// user cancelled). In the launcher the answer goes to its status pill.
    @discardableResult
    static func exportQuicklinks(inLauncher: Bool) -> String? {
        let records: [[String: Any]] = ThunderstormQuicklinkStore.shared.sorted.map { quicklink in
            var record: [String: Any] = ["name": quicklink.name, "link": quicklink.link]
            if !quicklink.keyword.isEmpty { record["keyword"] = quicklink.keyword }
            if let app = quicklink.preferredAppBundleID { record["app"] = app }
            if let symbol = quicklink.symbolName { record["symbol"] = symbol }
            if quicklink.isFallback { record["fallback"] = true }
            if !quicklink.isActive { record["active"] = false }
            if quicklink.selectionFallback != .ask { record["whenNothingSelected"] = quicklink.selectionFallback.rawValue }
            return record
        }
        return export(records, suggestedName: String(localized: "Quicklinks") + ".json", inLauncher: inLauncher) {
            String(localized: "Exported \(records.count) quicklinks.")
        }
    }

    @discardableResult
    static func importQuicklinks(inLauncher: Bool) -> String? {
        guard let data = chooseFile(inLauncher: inLauncher) else { return nil }
        let message: String
        if let incoming = quicklinks(from: data), !incoming.isEmpty {
            let result = ThunderstormQuicklinkStore.shared.add(importing: incoming)
            message = summary(added: result.added, skipped: result.skipped, kind: .quicklinks)
        } else {
            message = String(localized: "This file holds no quicklinks Vela can read.")
        }
        report(message, inLauncher: inLauncher)
        return message
    }

    /// The quicklinks in a file, or nil when it holds none it can read.
    static func quicklinks(from data: Data) -> [ThunderstormQuicklink]? {
        guard let objects = objects(in: data, key: "quicklinks") else { return nil }
        var quicklinks: [ThunderstormQuicklink] = []
        for object in objects {
            guard let rawLink = (object["link"] as? String) ?? (object["url"] as? String),
                  !rawLink.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let link = ThunderstormPlaceholders.importedTemplate(rawLink)
            let name = (object["name"] as? String) ?? (object["title"] as? String) ?? ""
            // This format's own keys first, then the ones earlier builds
            // wrote (a readable export, then a library), then another
            // launcher's.
            let application = (object["app"] as? String)
                ?? (object["preferredAppBundleID"] as? String)
                ?? (object["openWith"] as? String)
                ?? (object["openWithBundleID"] as? String)
                ?? (object["application"] as? String)
                ?? ((object["application"] as? [String: Any])?["bundleId"] as? String)
            let symbol = (object["symbol"] as? String)
                ?? (object["symbolName"] as? String)
                ?? (object["icon"] as? String)
                ?? (object["iconSymbol"] as? String)
            let isActive = (object["active"] as? Bool)
                ?? (object["isActive"] as? Bool)
                ?? (object["enabled"] as? Bool)
                ?? (object["isEnabled"] as? Bool)
                ?? true
            quicklinks.append(ThunderstormQuicklink(
                name: name.isEmpty ? (ThunderstormQuicklinkProvider.host(of: link) ?? link) : name,
                link: link,
                keyword: (object["keyword"] as? String) ?? "",
                symbolName: symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil ? nil : $0 },
                preferredAppBundleID: ThunderstormQuicklinkOpener.bundleID(forApplication: application),
                isActive: isActive,
                isFallback: (object["fallback"] as? Bool) ?? (object["isFallback"] as? Bool) ?? false,
                selectionFallback: ((object["whenNothingSelected"] as? String) ?? (object["selectionFallback"] as? String))
                    .flatMap(ThunderstormQuicklink.SelectionFallback.init(rawValue:)) ?? .ask
            ))
        }
        return quicklinks
    }

    // MARK: Snippets

    @discardableResult
    static func exportSnippets(inLauncher: Bool) -> String? {
        let records: [[String: Any]] = ThunderstormSnippetStore.shared.sorted.map { snippet in
            var record: [String: Any] = ["name": snippet.name, "text": snippet.text]
            if !snippet.keyword.isEmpty { record["keyword"] = snippet.keyword }
            if snippet.format != .plain { record["format"] = snippet.format.rawValue }
            if !snippet.isEnabled { record["enabled"] = false }
            if snippet.confirmsBeforeInserting { record["confirm"] = true }
            return record
        }
        return export(records, suggestedName: String(localized: "Snippets") + ".json", inLauncher: inLauncher) {
            String(localized: "Exported \(records.count) snippets.")
        }
    }

    @discardableResult
    static func importSnippets(inLauncher: Bool) -> String? {
        guard let data = chooseFile(inLauncher: inLauncher) else { return nil }
        let message: String
        if let incoming = snippets(from: data), !incoming.isEmpty {
            let result = ThunderstormSnippetStore.shared.add(importing: incoming)
            message = summary(added: result.added, skipped: result.skipped, kind: .snippets)
        } else {
            message = String(localized: "This file holds no snippets Vela can read.")
        }
        report(message, inLauncher: inLauncher)
        return message
    }

    static func snippets(from data: Data) -> [ThunderstormSnippet]? {
        guard let objects = objects(in: data, key: "snippets") else { return nil }
        var snippets: [ThunderstormSnippet] = []
        for object in objects {
            guard let rawText = (object["text"] as? String) ?? (object["snippet"] as? String) ?? (object["content"] as? String),
                  !rawText.isEmpty else { continue }
            let text = ThunderstormPlaceholders.importedTemplate(rawText)
            let name = (object["name"] as? String) ?? (object["title"] as? String) ?? ""
            snippets.append(ThunderstormSnippet(
                name: name.isEmpty ? ThunderstormLibraryEditors.suggestedName(for: text) : name,
                text: text,
                keyword: (object["keyword"] as? String) ?? "",
                isEnabled: (object["enabled"] as? Bool) ?? (object["isEnabled"] as? Bool) ?? true,
                confirmsBeforeInserting: (object["confirm"] as? Bool) ?? (object["confirmsBeforeInserting"] as? Bool) ?? false,
                format: (object["format"] as? String).flatMap { ThunderstormSnippet.Format(rawValue: $0.lowercased()) } ?? .plain
            ))
        }
        return snippets
    }

    // MARK: Pieces

    private enum Kind {
        case quicklinks
        case snippets
    }

    /// Two sentences, each with its own plural: one string holding both
    /// counts can only follow one of them ("Added 1 quicklinks; 1 were").
    private static func summary(added: Int, skipped: Int, kind: Kind) -> String {
        let addedSentence: String
        switch kind {
        case .quicklinks:
            addedSentence = String(localized: "Added \(added) quicklinks.")
        case .snippets:
            addedSentence = String(localized: "Added \(added) snippets.")
        }
        guard skipped > 0 else { return addedSentence }
        return String(
            localized: "thunderstorm.library.import.already-here-count",
            defaultValue: "\(addedSentence) \(skipped) were already here.",
            comment: "Thunderstorm import summary, after the sentence that says how many were added. First argument: that sentence (\"Added 3 quicklinks.\"); second: how many were already in the library."
        )
    }

    /// The objects of a JSON array, or of the array under `key` in an
    /// object (a library backup).
    private static func objects(in data: Data, key: String) -> [[String: Any]]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let array = root as? [[String: Any]] { return array }
        if let object = root as? [String: Any], let array = object[key] as? [[String: Any]] { return array }
        // A library backup from version 2 on keeps each part under
        // "categories", snippets as `{ "items": [ … ] }`.
        if let object = root as? [String: Any], let part = (object["categories"] as? [String: Any])?[key] {
            if let array = part as? [[String: Any]] { return array }
            if let items = (part as? [String: Any])?["items"] as? [[String: Any]] { return items }
        }
        return nil
    }

    private static func export(
        _ records: [[String: Any]],
        suggestedName: String,
        inLauncher: Bool,
        done: () -> String
    ) -> String? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = suggestedName
        let response = inLauncher
            ? ThunderstormWindowController.shared.withLauncherBelowModalLevel { panel.runModal() }
            : panel.runModal()
        guard response == .OK, let url = panel.url else { return nil }
        let message: String
        do {
            let data = try JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: .atomic)
            message = done()
        } catch {
            message = error.localizedDescription
        }
        report(message, inLauncher: inLauncher)
        return message
    }

    private static func chooseFile(inLauncher: Bool) -> Data? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        let response = inLauncher
            ? ThunderstormWindowController.shared.withLauncherBelowModalLevel { panel.runModal() }
            : panel.runModal()
        guard response == .OK, let url = panel.url else { return nil }
        return try? Data(contentsOf: url)
    }

    private static func report(_ message: String, inLauncher: Bool) {
        guard inLauncher else { return }
        ThunderstormStatus.neutral(message)
    }
}
