import DroppyKit
//
//  ThunderstormDeeplinks.swift
//  Droppy
//
//  Links that run anything in Thunderstorm, for Shortcuts, scripts, other
//  launchers and web pages:
//
//    droppy://thunderstorm                         opens the launcher
//    droppy://thunderstorm/search?query=…          opens it searching for …
//    droppy://thunderstorm/run?entry=<entry id>    runs that entry
//        &arguments=<JSON object, or array>        values for its arguments
//        &argument=<value>                         or one value, repeatable
//        &fallbackText=<text>                      text for the search field
//    droppy://thunderstorm/screen/<screen id>      opens a registered screen
//    droppy://thunderstorm/extensions/<owner>/<extension>/<command>
//        ?arguments=…&launchType=…&fallbackText=…&context=…
//
//  The last is the shape Raycast's public documentation gives extension
//  command links, under Droppy's own scheme; a `raycast://extensions/…`
//  link handed to `handle` (an extension opening one) routes the same way.
//  Droppy never registers that scheme itself, so Raycast's own links keep
//  opening Raycast.
//
//  ⌘K "Copy Deeplink" copies an entry's `run` link. A link that arrives from
//  outside Droppy asks once per entry, in a glass dialog, before it runs a
//  command (anything that does more than open an app, a settings page or a
//  droplet's page). Input supplied by a link always needs fresh consent;
//  otherwise an allowed entry runs from links without asking.
//  Opening the launcher or a search never asks.
//

import AppKit
import Foundation

@MainActor
enum ThunderstormDeeplinks {
    enum Origin {
        /// Another app, a web page, Shortcuts: anything `URLSchemeHandler`
        /// was handed.
        case external
        /// Droppy itself: an extension opening a link from inside the panel.
        case inApp
    }

    static let scheme = "droppy"
    static let host = "thunderstorm"

    /// The entries links from outside may run without asking, by entry id.
    private static let consentKey = "thunderstormDeeplinkConsents"

    // MARK: - Building

    /// The link that runs `entryID`, with `arguments` by argument id when
    /// given.
    static func link(forEntryID entryID: String, arguments: [String: String] = [:]) -> URL? {
        var query = "entry=" + encode(entryID)
        if !arguments.isEmpty,
           let data = try? JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            query += "&arguments=" + encode(json)
        }
        return URL(string: "\(scheme)://\(host)/run?\(query)")
    }

    /// ⌘K "Copy Deeplink".
    static func copyLink(forEntryID entryID: String) {
        guard let url = link(forEntryID: entryID) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.absoluteString, forType: .string)
        HapticFeedback.copy()
        ThunderstormStatus.success(String(localized: "Deeplink copied"))
    }

    /// Query values keep `&`, `=`, `+` and `#` encoded, which the URL query
    /// set allows through and which would split a value in two.
    private static func encode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#?")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    // MARK: - Routing

    /// Routes a Thunderstorm link. True when it ran or opened something.
    @discardableResult
    static func handle(_ url: URL, origin: Origin) async -> Bool {
        ThunderstormBootstrap.run()
        guard ThunderstormWindowController.isOn else { return false }

        let query = Query(url)
        let scheme = url.scheme?.lowercased()
        let host = url.host?.lowercased()
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }

        // A Raycast-style extension link, handed in by Droppy's own code.
        if scheme == "raycast" {
            guard host == "extensions", parts.count >= 3 else { return false }
            return await runExtension(parts: Array(parts.prefix(3)), query: query, origin: origin)
        }

        guard host == Self.host else { return false }
        switch parts.first?.lowercased() ?? "" {
        case "", "open":
            showLauncher(searching: query.fallbackText)
            return true
        case "search":
            showLauncher(searching: query.value("query") ?? query.fallbackText ?? "")
            return true
        case "run", "entry":
            let entryID = query.value("entry")
                ?? query.value("id")
                ?? (parts.count > 1 ? parts.dropFirst().joined(separator: "/") : nil)
            guard let entryID, !entryID.isEmpty else { return false }
            return await runEntry(entryID, query: query, origin: origin)
        case "extensions":
            guard parts.count >= 4 else { return false }
            return await runExtension(parts: Array(parts[1...3]), query: query, origin: origin)
        case "screen":
            guard parts.count > 1, ThunderstormScreens.isRegistered(parts[1]) else { return false }
            return ThunderstormEntryRunner.run(
                entryID: "screen:\(parts[1])",
                ThunderstormEntryRun(origin: .deeplink, fallbackText: query.fallbackText)
            )
        default:
            return false
        }
    }

    // MARK: - Entries

    private static func runEntry(_ entryID: String, query: Query, origin: Origin) async -> Bool {
        if origin == .external, needsConsent(entryID) {
            let title = ThunderstormEntryResolver.title(for: entryID)
            guard await askConsent(key: entryID, title: title, remembers: !query.hasExecutionInput) else { return false }
        }
        return ThunderstormEntryRunner.run(entryID: entryID, ThunderstormEntryRun(
            origin: .deeplink,
            arguments: query.arguments,
            orderedArguments: query.orderedArguments,
            fallbackText: query.fallbackText
        ))
    }

    /// Opening something asks nothing; running a command requires consent.
    private static func needsConsent(_ entryID: String) -> Bool {
        switch ThunderstormEntryID.kind(of: entryID) {
        case .app, .setting, .integration:
            return false
        case .command, .unknown:
            return !entryID.hasPrefix("screen:")
        }
    }

    // MARK: - Extensions

    private static func runExtension(parts: [String], query: Query, origin: Origin) async -> Bool {
        let link = ThunderstormExtensionDeeplink(
            owner: parts[0],
            extensionName: parts[1],
            commandName: parts[2],
            arguments: query.arguments,
            launchType: query.value("launchType"),
            fallbackText: query.fallbackText,
            context: query.value("context")
        )
        var entryID: String?
        if let commandID = ThunderstormExtensionDeeplinkRoute.commandID(for: link) {
            entryID = ThunderstormEntryID.command(commandID)
        }

        if origin == .external {
            let key: String
            let title: String
            if let entryID {
                key = entryID
                title = ThunderstormEntryResolver.title(for: entryID)
            } else {
                key = "extension-link:\(link.owner)/\(link.extensionName)/\(link.commandName)"
                title = link.commandName
            }
            guard await askConsent(key: key, title: title, remembers: !query.hasExecutionInput) else { return false }
        }

        // The extension runtime takes these itself once it knows launch
        // types and context; until then the command runs like any entry.
        if let handler = ThunderstormExtensionDeeplinkRoute.handler, handler(link) {
            return true
        }
        guard let entryID else {
            if let text = link.fallbackText, !text.isEmpty {
                showLauncher(searching: text)
            } else {
                ThunderstormStatus.failure(String(localized: "Vela could not find that."))
            }
            return false
        }
        return ThunderstormEntryRunner.run(entryID: entryID, ThunderstormEntryRun(
            origin: .deeplink,
            arguments: link.arguments,
            fallbackText: link.fallbackText
        ))
    }

    // MARK: - Consent

    private static func hasConsent(_ key: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: consentKey) ?? []).contains(key)
    }

    private static func rememberConsent(_ key: String) {
        var keys = UserDefaults.standard.stringArray(forKey: consentKey) ?? []
        guard !keys.contains(key) else { return }
        keys.append(key)
        UserDefaults.standard.set(keys, forKey: consentKey)
    }

    /// Remember only parameterless entry links. Return and Escape both answer
    /// Cancel: a link must never run a command on a keystroke meant for
    /// something else.
    private static func askConsent(key: String, title: String, remembers: Bool) async -> Bool {
        if remembers, hasConsent(key) { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Run \u{201C}\(title)\u{201D} from a link?")
        alert.informativeText = remembers
            ? String(localized: "Another app or a web page asked Vela to run this. Allow it and links can run it from now on.")
            : String(localized: "This link supplies input to the command. Allow it to run this time only.")
        alert.addButton(withTitle: String(localized: "Run"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let response = await DroppyNativeAlert.askWithSafeDefault(alert)
        guard response == .alertFirstButtonReturn else { return false }
        if remembers { rememberConsent(key) }
        return true
    }

    // MARK: - Launcher

    private static func showLauncher(searching text: String?) {
        let controller = ThunderstormWindowController.shared
        guard let text, !text.isEmpty else {
            if !controller.isVisible { controller.show() }
            return
        }
        if controller.isVisible {
            controller.showStandalone(key: "deeplink:search") { model in
                model.query = text
            }
            controller.palette.clearStandalone()
        } else {
            controller.show(query: text)
        }
    }

    // MARK: - Query

    /// A link's query, read case-insensitively by name.
    private struct Query {
        /// Consent to a command never authorizes input supplied by another app.
        /// Check presence, including malformed payloads, before parsing values.
        var hasExecutionInput: Bool {
            items.contains { ["arguments", "argument", "fallbacktext", "fallback", "context", "launchtype"]
                .contains($0.name.lowercased()) }
        }

        let items: [URLQueryItem]

        init(_ url: URL) {
            items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        }

        func value(_ name: String) -> String? {
            for item in items where item.name.caseInsensitiveCompare(name) == .orderedSame {
                return item.value
            }
            return nil
        }

        var fallbackText: String? {
            value("fallbackText") ?? value("fallback")
        }

        /// `arguments` as a JSON object (by argument name or id).
        var arguments: [String: String] {
            guard let raw = value("arguments"), let data = raw.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
            var arguments: [String: String] = [:]
            for (name, value) in object {
                if let string = value as? String {
                    arguments[name] = string
                } else if let number = value as? NSNumber {
                    arguments[name] = number.stringValue
                }
            }
            return arguments
        }

        /// `arguments` as a JSON array, then every `argument=` in order.
        var orderedArguments: [String] {
            var ordered: [String] = []
            if let raw = value("arguments"), let data = raw.data(using: .utf8),
               let array = try? JSONSerialization.jsonObject(with: data) as? [Any] {
                for value in array {
                    if let string = value as? String {
                        ordered.append(string)
                    } else if let number = value as? NSNumber {
                        ordered.append(number.stringValue)
                    }
                }
            }
            for item in items where item.name.caseInsensitiveCompare("argument") == .orderedSame {
                ordered.append(item.value ?? "")
            }
            return ordered
        }
    }
}

// MARK: - Extension links

/// An extension command link, in the shape Raycast's public documentation
/// gives them: the command by owner, extension and command name, with the
/// values it is launched with.
struct ThunderstormExtensionDeeplink: Sendable {
    let owner: String
    let extensionName: String
    let commandName: String
    /// By argument name.
    let arguments: [String: String]
    /// "userInitiated" (opens its view) or "background".
    let launchType: String?
    let fallbackText: String?
    /// The raw JSON `context`, for the command's `launchContext`.
    let context: String?
}

/// Where an extension link goes. The extension runtime owns what a command
/// does with its launch type and context: it sets `handler` (from its own
/// line in `ThunderstormBootstrap`) and takes every extension link from
/// then on. Until it does, the command runs like any other entry, with its
/// arguments.
@MainActor
enum ThunderstormExtensionDeeplinkRoute {
    /// True when it ran (or opened) the command.
    static var handler: (@MainActor (ThunderstormExtensionDeeplink) -> Bool)?

    /// The installed command a link names: the copy installed from that
    /// owner's listing ("owner.extension"), else any installed extension of
    /// that name.
    static func commandID(for link: ThunderstormExtensionDeeplink) -> String? {
        let store = ThunderstormExtensionStore.shared
        var installed = store.installedExtension(id: "\(link.owner).\(link.extensionName)")
        if installed == nil {
            for candidate in store.installed
            where candidate.manifest.name.caseInsensitiveCompare(link.extensionName) == .orderedSame {
                installed = candidate
                break
            }
        }
        guard let installed else { return nil }
        for command in installed.manifest.commands where command.name == link.commandName {
            return ThunderstormExtensionCommandProvider.commandID(installed, command)
        }
        return nil
    }
}
