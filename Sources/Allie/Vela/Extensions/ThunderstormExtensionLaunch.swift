import DroppyKit
//
//  ThunderstormExtensionLaunch.swift
//  Droppy
//
//  Every way an extension command starts, through one place:
//
//  - From the launcher's list, its alias, its hotkey or ⌘number. A command
//    whose manifest declares arguments asks for them in the argument bar
//    first (text, secret and dropdown fields, required or optional), and
//    every declared argument reaches the command, an empty string when it
//    was left blank.
//  - From a link (`droppy://thunderstorm/extensions/<owner>/<extension>/
//    <command>`, or a Raycast-shaped one handed in by another extension),
//    with its arguments, launch type, context and fallback text.
//  - From another extension (`launchCommand`), as a user-initiated launch
//    that opens its view or a background one that does not.
//
//  Menu bar commands go to the Command Center (`ThunderstormExtensionMenuBar`);
//  background launches run without a window and never toast or ask
//  (`ThunderstormExtensionBackground`).
//

import AppKit
import Foundation

/// How a command is launched: what `LaunchProps` it receives.
struct ThunderstormExtensionLaunchOptions: Sendable {
    enum LaunchType: String, Sendable {
        case userInitiated
        case background
    }

    /// By argument name.
    var arguments: [String: String] = [:]
    var launchType: LaunchType = .userInitiated
    /// `props.launchContext`, any JSON.
    var launchContext: ThunderstormJSON?
    /// `props.fallbackText`; also the search field's starting text.
    var fallbackText: String?

    init(
        arguments: [String: String] = [:],
        launchType: LaunchType = .userInitiated,
        launchContext: ThunderstormJSON? = nil,
        fallbackText: String? = nil
    ) {
        self.arguments = arguments
        self.launchType = launchType
        self.launchContext = launchContext
        self.fallbackText = fallbackText
    }

    /// Every argument the command declares, an empty string for the ones
    /// nobody filled in.
    func completeArguments(for command: ThunderstormExtensionManifest.Command) -> [String: String] {
        var complete = arguments
        for argument in command.arguments ?? [] where complete[argument.name] == nil {
            complete[argument.name] = ""
        }
        return complete
    }
}

@MainActor
enum ThunderstormExtensionLauncher {
    /// Why a launch did not happen, for `launchCommand`'s rejection.
    enum Refusal: Error {
        case extensionsOff
        case commandOff(String)
        case notFound(String)
        case viewInBackground(String)

        var message: String {
            switch self {
            case .extensionsOff:
                return String(localized: "Extensions are turned off.")
            case .commandOff(let title):
                return String(localized: "\(title) is turned off in its extension's settings.")
            case .notFound(let name):
                return String(localized: "No installed extension has a command named \(name).")
            case .viewInBackground(let title):
                return String(localized: "\(title) opens a view, so it cannot run in the background.")
            }
        }
    }

    /// Runs a command the way `options` asks. Inside the launcher when it
    /// opens a view, on its own (`standalone`) unless the launcher is
    /// already showing something it should stack on.
    @discardableResult
    static func launch(
        _ installedExtension: ThunderstormInstalledExtension,
        _ command: ThunderstormExtensionManifest.Command,
        options: ThunderstormExtensionLaunchOptions = ThunderstormExtensionLaunchOptions(),
        standalone: Bool = true
    ) -> Refusal? {
        if let refusal = refusal(for: installedExtension, command) {
            report(refusal)
            return refusal
        }
        switch command.mode ?? "view" {
        case "menu-bar":
            ThunderstormExtensionMenuBar.shared.activate(installedExtension, command, launchType: options.launchType)
            return nil
        case "no-view" where options.launchType == .background:
            ThunderstormExtensionBackground.shared.run(installedExtension, command, options: options)
            return nil
        default:
            break
        }
        if needsArguments(command, options) {
            presentArguments(installedExtension, command, options: options, standalone: standalone)
            return nil
        }
        openInPanel(installedExtension, command, options: options, standalone: standalone)
        return nil
    }

    /// Nil when the command may run now.
    static func refusal(
        for installedExtension: ThunderstormInstalledExtension,
        _ command: ThunderstormExtensionManifest.Command
    ) -> Refusal? {
        let configuration = ThunderstormExtensionConfiguration.shared
        guard configuration.isEnabled else { return .extensionsOff }
        guard configuration.isCommandEnabled(installedExtension, command) else { return .commandOff(command.title) }
        return nil
    }

    /// The pill, or the Extensions page when extensions are off.
    static func report(_ refusal: Refusal) {
        switch refusal {
        case .extensionsOff:
            ThunderstormStatus.failure(refusal.message) {
                ThunderstormExtensionCommandProvider.openExtensionsPage()
            }
        default:
            ThunderstormStatus.failure(refusal.message)
        }
    }

    // MARK: - Arguments

    /// A required argument nobody handed in.
    private static func needsArguments(
        _ command: ThunderstormExtensionManifest.Command,
        _ options: ThunderstormExtensionLaunchOptions
    ) -> Bool {
        (command.arguments ?? []).contains { argument in
            argument.required == true
                && (options.arguments[argument.name] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// The argument bar for `command`: its declared fields, each starting
    /// with what `options` already holds, and running it with the rest of
    /// `options` once Return is pressed.
    static func argumentRequest(
        _ installedExtension: ThunderstormInstalledExtension,
        _ command: ThunderstormExtensionManifest.Command,
        options: ThunderstormExtensionLaunchOptions = ThunderstormExtensionLaunchOptions()
    ) -> ThunderstormArgumentRequest? {
        let declared = command.arguments ?? []
        guard !declared.isEmpty else { return nil }
        let arguments = declared.map { argument -> ThunderstormArgument in
            let kind: ThunderstormArgument.Kind
            switch argument.type ?? "text" {
            case "password":
                kind = .secret
            case "dropdown":
                kind = .dropdown((argument.data ?? []).compactMap { option in
                    guard let value = option.value else { return nil }
                    return ThunderstormArgument.Option(title: option.title ?? value, value: value)
                })
            default:
                kind = .text
            }
            let placeholder = argument.placeholder.flatMap { $0.isEmpty ? nil : $0 } ?? argument.name
            let given = options.arguments[argument.name]
            return ThunderstormArgument(
                id: argument.name,
                placeholder: placeholder,
                kind: kind,
                isRequired: argument.required == true,
                defaultValue: (given?.isEmpty ?? true) ? nil : given
            )
        }
        let commandID = ThunderstormExtensionCommandProvider.commandID(installedExtension, command)
        let extensionID = installedExtension.id
        let commandName = command.name
        let carried = options
        return ThunderstormArgumentRequest(
            commandID: commandID,
            title: command.title,
            symbolName: "puzzlepiece.extension",
            arguments: arguments,
            actionTitle: String(localized: "Open Command"),
            completion: .keepsPanelOpen
        ) { values in
            guard let installedExtension = ThunderstormExtensionStore.shared.installedExtension(id: extensionID),
                  let command = installedExtension.manifest.commands.first(where: { $0.name == commandName }) else { return }
            var options = carried
            for (name, value) in values.byID { options.arguments[name] = value }
            ThunderstormExtensionLauncher.openInPanel(installedExtension, command, options: options, standalone: false)
        }
    }

    private static func presentArguments(
        _ installedExtension: ThunderstormInstalledExtension,
        _ command: ThunderstormExtensionManifest.Command,
        options: ThunderstormExtensionLaunchOptions,
        standalone: Bool
    ) {
        guard let request = argumentRequest(installedExtension, command, options: options) else {
            openInPanel(installedExtension, command, options: options, standalone: standalone)
            return
        }
        ThunderstormWindowController.shared.presentArguments(request, standalone: standalone)
    }

    // MARK: - The panel

    /// Opens the command's view in the launcher, opening the launcher first
    /// when it is closed.
    static func openInPanel(
        _ installedExtension: ThunderstormInstalledExtension,
        _ command: ThunderstormExtensionManifest.Command,
        options: ThunderstormExtensionLaunchOptions,
        standalone: Bool
    ) {
        let controller = ThunderstormWindowController.shared
        if controller.isVisible, !controller.isClosing,
           let launch = ThunderstormExtensionCommandProvider.shared.launch {
            launch(installedExtension, command, options)
            return
        }
        let entryID = ThunderstormEntryID.command(ThunderstormExtensionCommandProvider.commandID(installedExtension, command))
        controller.showStandalone(key: "entry:\(entryID)") { model in
            model.openExtensionCommand(installedExtension, command, options: options)
        }
        if !standalone, controller.isVisible {
            controller.palette.clearStandalone()
        }
    }

    /// A command that let go of the launcher for a sign-in, back on screen.
    static func reattach(_ session: ThunderstormExtensionSession) {
        ThunderstormWindowController.shared.showStandalone(key: "extension-session:\(session.id.uuidString)") { model in
            model.adoptExtensionSession(session)
        }
    }

    // MARK: - Links

    /// `ThunderstormExtensionDeeplinkRoute.handler`: true when the link
    /// names an installed command (it ran, or said why not); false lets the
    /// router fall back to searching for the fallback text.
    static func handle(_ link: ThunderstormExtensionDeeplink) -> Bool {
        guard let commandID = ThunderstormExtensionDeeplinkRoute.commandID(for: link),
              let (installedExtension, command) = ThunderstormExtensionCommandProvider.shared.resolve(commandID) else {
            return false
        }
        var options = ThunderstormExtensionLaunchOptions(
            arguments: link.arguments,
            launchType: link.launchType == "background" ? .background : .userInitiated,
            fallbackText: link.fallbackText
        )
        if let context = link.context, let data = context.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            options.launchContext = ThunderstormJSON(any: object)
        }
        // A view cannot run without a window: it opens as a link opens
        // anything else.
        if options.launchType == .background, (command.mode ?? "view") == "view" {
            options.launchType = .userInitiated
        }
        launch(installedExtension, command, options: options, standalone: true)
        return true
    }

    // MARK: - launchCommand

    /// An extension's `launchCommand`. `caller` is the extension asking;
    /// without `extensionName` the command is one of its own. A `quiet`
    /// caller (one running in the background) never opens anything: a view
    /// it asks for is refused, and anything else runs in the background, so
    /// a menu bar command it starts does not come back as a tile the user
    /// removed or announce itself with a HUD.
    static func launch(
        request params: ThunderstormJSON,
        from caller: ThunderstormInstalledExtension,
        callerIsInPanel: Bool,
        quiet: Bool = false
    ) -> Refusal? {
        let name = params["name"]?.string ?? ""
        let target: ThunderstormInstalledExtension?
        if let extensionName = params["extensionName"]?.string, !extensionName.isEmpty {
            let owner = params["ownerOrAuthorName"]?.string ?? ""
            let store = ThunderstormExtensionStore.shared
            target = store.installedExtension(id: "\(owner).\(extensionName)")
                ?? store.installed.first { $0.manifest.name == extensionName }
        } else {
            target = caller
        }
        guard let target, let command = target.manifest.commands.first(where: { $0.name == name }) else {
            return .notFound(name)
        }
        if let refusal = refusal(for: target, command) { return refusal }

        var options = ThunderstormExtensionLaunchOptions(
            launchType: params["type"]?.string == "background" ? .background : .userInitiated,
            launchContext: params["context"].flatMap { $0.isNull ? nil : $0 },
            fallbackText: params["fallbackText"]?.string
        )
        for (key, value) in params["arguments"]?.object ?? [:] {
            if let text = value.string { options.arguments[key] = text }
        }
        if quiet {
            options.launchType = .background
            // Only a menu bar command already in the Command Center
            // refreshes; one switched off stays off, as a background
            // request that opens nothing succeeds without doing anything.
            if (command.mode ?? "view") == "menu-bar",
               !ThunderstormExtensionConfiguration.shared.showsInMenuBar(target.id, command.name) {
                return nil
            }
        }
        if options.launchType == .background, (command.mode ?? "view") == "view" {
            return .viewInBackground(command.title)
        }
        launch(target, command, options: options, standalone: !callerIsInPanel)
        return nil
    }
}

// MARK: - The argument bar

extension ThunderstormExtensionCommandProvider: ThunderstormArgumentProviding {
    func argumentRequest(for commandID: String) -> ThunderstormArgumentRequest? {
        guard let (installedExtension, command) = resolve(commandID),
              (command.mode ?? "view") != "menu-bar" else { return nil }
        return ThunderstormExtensionLauncher.argumentRequest(installedExtension, command)
    }
}
