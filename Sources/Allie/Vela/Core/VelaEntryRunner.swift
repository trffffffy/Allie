import DroppyKit
//
//  ThunderstormEntryRunner.swift
//  Droppy
//
//  Runs any launcher entry by its id (`ThunderstormEntryID`), from outside
//  the list: its global hotkey, a `droppy://thunderstorm/…` link, an
//  extension launching another command. One path for every kind of entry, so
//  an entry type a feature adds later (a window layout, an AI action, a note
//  command) runs from a hotkey and a link the day it lands:
//
//  - An entry whose row takes values (`ThunderstormArguments`) runs at once
//    when every required value was handed in; otherwise the panel opens on
//    its argument bar alone, focused on the first empty field, with what was
//    handed in already filled. Pressed again while that bar is up, the hotkey
//    closes it.
//  - An application opens or comes forward; from its hotkey, pressed while
//    it is already in front, it hides.
//  - A System Settings page or a Allie settings row opens in place.
//  - A droplet's page, an extension's command or a registered screen opens
//    in the panel on its own ("standalone"): Escape closes the panel rather
//    than revealing the root, and the hotkey pressed again closes it.
//  - Anything else runs its command the way Return does, with the panel out
//    of the way first.
//
//  Entry kinds the resolver does not know register a handler by id prefix
//  (`register(entryIDPrefix:_:)`). Nothing run from here teaches the ranking:
//  a hotkey is habit, not a choice among matches.
//

import AppKit
import Foundation

/// How an entry is asked to run.
struct ThunderstormEntryRun {
    enum Origin: Sendable {
        /// Its global hotkey or double tap.
        case hotkey
        /// A link. The router has already asked when the link came from
        /// outside Droppy (`ThunderstormDeeplinks`).
        case deeplink
        /// Droppy's own code: an extension launching another command.
        case code
    }

    var origin: Origin
    /// The panel opens for this entry alone: Escape closes it, and the
    /// hotkey pressed again closes it. False when the launcher is already
    /// up and the entry should open inside it, under what is showing.
    var standalone: Bool = true
    /// Values for the entry's arguments, by argument id or by the name the
    /// field shows (case does not matter).
    var arguments: [String: String] = [:]
    /// Values in field order, for a link that passes them that way.
    var orderedArguments: [String] = []
    /// Text for the search field of the screen the entry opens; for an entry
    /// that cannot be found, what the launcher opens searching for instead.
    var fallbackText: String?

    init(
        origin: Origin,
        standalone: Bool = true,
        arguments: [String: String] = [:],
        orderedArguments: [String] = [],
        fallbackText: String? = nil
    ) {
        self.origin = origin
        self.standalone = standalone
        self.arguments = arguments
        self.orderedArguments = orderedArguments
        self.fallbackText = fallbackText
    }
}

@MainActor
enum ThunderstormEntryRunner {
    /// Runs one entry of a kind this file does not know. True when it ran
    /// (or opened what it needs).
    typealias Handler = @MainActor (_ entryID: String, _ run: ThunderstormEntryRun) -> Bool

    private static var handlers: [(prefix: String, handle: Handler)] = []

    /// Hands every entry id starting with `prefix` to `handler`, ahead of the
    /// built-in kinds. Registering a prefix again replaces it; the longest
    /// matching prefix wins.
    static func register(entryIDPrefix prefix: String, _ handler: @escaping Handler) {
        handlers.removeAll { $0.prefix == prefix }
        handlers.append((prefix: prefix, handle: handler))
        handlers.sort { $0.prefix.count > $1.prefix.count }
    }

    /// Runs `entryID` the way `run` asks. True when it ran or opened what it
    /// needs (its argument bar, its screen); false when it could not be
    /// found, Thunderstorm is off, or (from a hotkey) its kind of result is
    /// switched off on the Search results page.
    @discardableResult
    static func run(entryID: String, _ run: ThunderstormEntryRun) -> Bool {
        // A hotkey can fire before any search model exists.
        ThunderstormBootstrap.run()
        guard ThunderstormWindowController.isOn else { return false }

        for handler in handlers where entryID.hasPrefix(handler.prefix) {
            return handler.handle(entryID, run)
        }

        // A row of Droppy's own settings, which the resolver leaves out.
        if let settingID = ThunderstormEntryID.settingID(of: entryID),
           MacSystemSettingsCatalog.entry(id: settingID) == nil {
            guard let category = ThunderstormSettingsPages.category(forSearchAnchor: settingID) else { return notFound(run) }
            dismissPanel {
                AppDelegate.openVelaSettingsPage(pageID: category.id, title: category.title)
            }
            return true
        }

        guard let row = ThunderstormEntryResolver.row(for: entryID) else { return notFound(run) }

        // A kind of result switched off on the Search results page takes its
        // hotkeys with it; hiding one entry does not.
        if run.origin == .hotkey, !ThunderstormSearchSources.shared.allows(row) { return false }

        if let request = ThunderstormArguments.request(for: row) {
            return runWithArguments(request, entryID: entryID, row: row, run: run)
        }

        switch ThunderstormEntryID.kind(of: entryID) {
        case .app:
            return openApplication(row, entryID: entryID, run: run)
        case .setting:
            guard let url = row.url else { return notFound(run) }
            dismissPanel {
                _ = NSWorkspace.shared.open(url)
            }
            return true
        case .integration:
            if let integrationID = row.integrationID,
               ThunderstormIntegrationCatalog.shared.descriptor(for: integrationID)?.builtInSettingsKind == .droppyApp {
                dismissPanel {
                    AppDelegate.openVelaSettings()
                }
                return true
            }
            openInPanel(key: entryID, run: run) { model in
                model.open(result: row, teachesRanking: false)
            }
            return true
        case .command:
            guard let commandID = row.commandID else { return notFound(run) }
            // An extension's command draws in the panel.
            if ThunderstormExtensionCommandProvider.shared.resolve(commandID) != nil {
                openInPanel(key: entryID, run: run) { model in
                    model.open(result: row, teachesRanking: false)
                }
                return true
            }
            guard let action = ThunderstormCommandCatalog.shared.launcherAction(for: commandID) else {
                return notFound(run)
            }
            dismissPanel(then: action)
            return true
        case .unknown:
            return notFound(run)
        }
    }

    /// The common case, spelled out: a hotkey firing for `entryID`.
    @discardableResult
    static func runFromHotkey(_ entryID: String) -> Bool {
        run(entryID: entryID, ThunderstormEntryRun(origin: .hotkey))
    }

    // MARK: - Arguments

    private static func runWithArguments(
        _ request: ThunderstormArgumentRequest,
        entryID: String,
        row: ThunderstormSearchResult,
        run: ThunderstormEntryRun
    ) -> Bool {
        let filled = filling(request, from: run, row: row)
        let values = values(of: filled)
        var isMissingRequired = false
        for (argument, value) in zip(filled.arguments, values.ordered)
        where argument.isRequired && value.trimmingCharacters(in: .whitespaces).isEmpty {
            isMissingRequired = true
        }

        guard isMissingRequired else {
            perform(filled, values: values, entryID: entryID, run: run)
            return true
        }

        let controller = ThunderstormWindowController.shared
        // The hotkey pressed again while its own bar is waiting closes it.
        if run.standalone, controller.isVisible, !controller.isClosing,
           let bar = controller.palette.argumentBar, bar.isStandalone,
           bar.request.commandID == request.commandID {
            controller.close(resetting: true)
            return true
        }
        controller.presentArguments(filled, standalone: run.standalone)
        return true
    }

    /// `request` with what the run handed in as each field's starting value.
    private static func filling(
        _ request: ThunderstormArgumentRequest,
        from run: ThunderstormEntryRun,
        row: ThunderstormSearchResult
    ) -> ThunderstormArgumentRequest {
        var arguments: [ThunderstormArgument] = []
        for (index, argument) in request.arguments.enumerated() {
            var provided = run.arguments[argument.id]
            if provided == nil {
                for (name, value) in run.arguments
                where name.caseInsensitiveCompare(argument.placeholder) == .orderedSame {
                    provided = value
                }
            }
            if provided == nil, run.orderedArguments.indices.contains(index) {
                provided = run.orderedArguments[index]
            }
            guard let provided else {
                arguments.append(argument)
                continue
            }
            var startingValue = provided
            if argument.isDropdown {
                // A link may name an option by its title or its value.
                var match: String?
                for option in argument.options
                where option.value == provided || option.title.caseInsensitiveCompare(provided) == .orderedSame {
                    match = option.value
                }
                guard let match else {
                    arguments.append(argument)
                    continue
                }
                startingValue = match
            }
            arguments.append(ThunderstormArgument(
                id: argument.id,
                placeholder: argument.placeholder,
                kind: argument.kind,
                isRequired: argument.isRequired,
                defaultValue: startingValue
            ))
        }
        return ThunderstormArgumentRequest(
            commandID: request.commandID,
            title: request.title,
            symbolName: request.symbolName,
            iconSource: request.iconSource ?? row,
            arguments: arguments,
            actionTitle: request.actionTitle,
            completion: request.completion,
            perform: request.perform
        )
    }

    /// Each field's starting value, as the bar would hand it back untouched.
    private static func values(of request: ThunderstormArgumentRequest) -> ThunderstormArgumentValues {
        var ordered: [String] = []
        var byID: [String: String] = [:]
        for argument in request.arguments {
            let value = argument.defaultValue ?? ""
            ordered.append(value)
            byID[argument.id] = value
        }
        return ThunderstormArgumentValues(ordered: ordered, byID: byID)
    }

    private static func perform(
        _ request: ThunderstormArgumentRequest,
        values: ThunderstormArgumentValues,
        entryID: String,
        run: ThunderstormEntryRun
    ) {
        let action = request.perform
        switch request.completion {
        case .closesPanel:
            dismissPanel {
                action(values)
            }
        case .keepsPanelOpen:
            openInPanel(key: entryID, run: run) { _ in
                action(values)
            }
        }
    }

    // MARK: - Kinds

    /// Opens the app or brings it forward. From its hotkey, pressed while
    /// the app is already in front, it hides it instead.
    private static func openApplication(_ row: ThunderstormSearchResult, entryID: String, run: ThunderstormEntryRun) -> Bool {
        guard let url = row.url else { return notFound(run) }
        let target = url.standardizedFileURL
        if run.origin == .hotkey,
           let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            let bundleIdentifier = ThunderstormEntryID.bundleIdentifier(of: entryID)
            let isTarget = (bundleIdentifier != nil && front.bundleIdentifier == bundleIdentifier)
                || front.bundleURL?.standardizedFileURL == target
            if isTarget {
                front.hide()
                return true
            }
        }
        dismissPanel {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: target, configuration: configuration, completionHandler: nil)
        }
        return true
    }

    // MARK: - Panel

    /// Runs `action` with the launcher out of the way: after it has faded
    /// out when it is up, at once when it is not.
    private static func dismissPanel(then action: @escaping @MainActor @Sendable () -> Void) {
        let controller = ThunderstormWindowController.shared
        if controller.isVisible {
            controller.dismissForExternalAction(action)
        } else {
            action()
        }
    }

    /// Opens the launcher on what `open` shows, standalone unless the run
    /// says otherwise, and hands the fallback text to its search field.
    private static func openInPanel(
        key: String,
        run: ThunderstormEntryRun,
        _ open: @MainActor (ThunderstormSearchModel) -> Void
    ) {
        let controller = ThunderstormWindowController.shared
        controller.showStandalone(key: "entry:\(key)", open: open)
        guard controller.isVisible, !controller.isClosing else { return }
        if !run.standalone {
            controller.palette.clearStandalone()
        }
        if let text = run.fallbackText, !text.isEmpty,
           let screen = controller.palette.topScreen, screen.usesSearchField {
            screen.query = text
        }
    }

    /// The entry is gone or not available right now (its droplet off). With
    /// fallback text the launcher opens searching for it instead.
    private static func notFound(_ run: ThunderstormEntryRun) -> Bool {
        if let text = run.fallbackText, !text.isEmpty {
            ThunderstormWindowController.shared.show(query: text)
            return false
        }
        ThunderstormStatus.failure(String(localized: "Vela could not find that."))
        return false
    }
}
