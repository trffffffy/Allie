import DroppyKit
//
//  ThunderstormCustomCommands.swift
//  Droppy
//
//  Shell commands of the user's own, with no script file: a name, the
//  command, an icon, a working folder (home when empty), up to three
//  arguments (named, required or optional, text or secret), and whether it
//  asks before running (on unless turned off), shows its output in a window,
//  shows in the launcher and is on at all. They are made and edited in
//  Settings, Thunderstorm, Scripts and notes; "Create Shell Command" in the
//  launcher starts a new one there.
//
//  Only the name is searchable. The values typed for the arguments reach
//  the shell as $1, $2 and $3, never pasted into the command's text, so
//  quoting them is the command's own business and a value can never become
//  code. Every command has a stable id, so its alias, hotkey, favourite and
//  hidden state survive a rename.
//
//  Shell commands as a whole are off until the user turns them on, and so
//  is the "Shell" fallback that runs whatever was typed. This file also
//  registers the package's row actions, its Shortcuts page group and the
//  inline script schedule (`ThunderstormShellCommandsFeature`).
//

import AppKit
import Combine
import Foundation

// MARK: - A command

struct ThunderstormCustomCommand: Codable, Identifiable, Hashable, Sendable {
    struct Argument: Codable, Identifiable, Hashable, Sendable {
        var id: UUID
        var name: String
        var isRequired: Bool
        /// Typed as dots in the argument bar.
        var isSecret: Bool

        init(id: UUID = UUID(), name: String = "", isRequired: Bool = true, isSecret: Bool = false) {
            self.id = id
            self.name = name
            self.isRequired = isRequired
            self.isSecret = isSecret
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
            name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
            isRequired = try container.decodeIfPresent(Bool.self, forKey: .isRequired) ?? true
            isSecret = try container.decodeIfPresent(Bool.self, forKey: .isSecret) ?? false
        }
    }

    static let maximumArguments = 3

    var id: UUID
    var name: String
    var command: String
    /// An SF Symbol name or an emoji; empty for the terminal.
    var icon: String
    /// Empty for the home folder.
    var workingFolder: String
    var arguments: [Argument]
    var confirmsBeforeRunning: Bool
    var showsOutput: Bool
    var isEnabled: Bool
    var created: Date

    init(
        id: UUID = UUID(),
        name: String = "",
        command: String = "",
        icon: String = "",
        workingFolder: String = "",
        arguments: [Argument] = [],
        confirmsBeforeRunning: Bool = true,
        showsOutput: Bool = true,
        isEnabled: Bool = true,
        created: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.icon = icon
        self.workingFolder = workingFolder
        self.arguments = arguments
        self.confirmsBeforeRunning = confirmsBeforeRunning
        self.showsOutput = showsOutput
        self.isEnabled = isEnabled
        self.created = created
    }

    /// Reads what an older or newer Droppy wrote: a missing field takes its
    /// default.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        command = try container.decodeIfPresent(String.self, forKey: .command) ?? ""
        icon = try container.decodeIfPresent(String.self, forKey: .icon) ?? ""
        workingFolder = try container.decodeIfPresent(String.self, forKey: .workingFolder) ?? ""
        arguments = Array((try container.decodeIfPresent([Argument].self, forKey: .arguments) ?? []).prefix(Self.maximumArguments))
        confirmsBeforeRunning = try container.decodeIfPresent(Bool.self, forKey: .confirmsBeforeRunning) ?? true
        showsOutput = try container.decodeIfPresent(Bool.self, forKey: .showsOutput) ?? true
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        created = try container.decodeIfPresent(Date.self, forKey: .created) ?? Date()
    }

    var commandID: String { ThunderstormCustomCommandProvider.commandID(for: id) }
    var entryID: String { ThunderstormEntryID.command(commandID) }

    var displayName: String {
        name.trimmingCharacters(in: .whitespaces).isEmpty ? String(localized: "New command") : name
    }

    /// Ready to list: named, with something to run.
    var isComplete: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Its icon when that is an SF Symbol, the terminal otherwise (an emoji
    /// is drawn by `ThunderstormCommandIcons`).
    var symbolName: String {
        let trimmed = icon.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, NSImage(systemSymbolName: trimmed, accessibilityDescription: nil) != nil {
            return trimmed
        }
        return "terminal"
    }

    var workingDirectory: URL {
        let trimmed = workingFolder.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return FileManager.default.homeDirectoryForCurrentUser }
        return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath, isDirectory: true)
    }
}

// MARK: - The store

@MainActor
final class ThunderstormCustomCommandStore: ObservableObject {
    static let shared = ThunderstormCustomCommandStore()

    private static let file = ThunderstormJSONFile<[ThunderstormCustomCommand]>(name: "ShellCommands.json")

    @Published private(set) var commands: [ThunderstormCustomCommand]

    /// New commands nothing has been typed into yet: kept for their page,
    /// never written to the library until they hold a name or a command.
    private var unsavedBlankIDs: Set<UUID> = []

    private init() {
        commands = Self.file.load() ?? []
    }

    func command(id: UUID) -> ThunderstormCustomCommand? {
        commands.first { $0.id == id }
    }

    func command(forCommandID commandID: String) -> ThunderstormCustomCommand? {
        guard let id = ThunderstormCustomCommandProvider.commandUUID(in: commandID) else { return nil }
        return command(id: id)
    }

    private static func isBlank(_ command: ThunderstormCustomCommand) -> Bool {
        command.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && command.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func save(_ command: ThunderstormCustomCommand) {
        var command = command
        command.arguments = Array(command.arguments.prefix(ThunderstormCustomCommand.maximumArguments))
        let isNew: Bool
        if let index = commands.firstIndex(where: { $0.id == command.id }) {
            guard commands[index] != command else { return }
            commands[index] = command
            isNew = false
        } else {
            commands.append(command)
            isNew = true
        }
        // A new command with nothing in it yet (Add command…) is kept for its
        // page only, until it holds a name or a command.
        if Self.isBlank(command), isNew || unsavedBlankIDs.contains(command.id) {
            unsavedBlankIDs.insert(command.id)
            return
        }
        unsavedBlankIDs.remove(command.id)
        persist()
        ThunderstormCommandIcons.forget(commandID: command.commandID)
    }

    /// Removes the command and everything kept for it: alias, hotkey,
    /// favourite, hidden state.
    func delete(_ id: UUID) {
        guard let command = command(id: id) else { return }
        commands.removeAll { $0.id == id }
        // Never written anywhere: only the page's copy goes.
        if unsavedBlankIDs.remove(id) != nil { return }
        persist()
        ThunderstormEntryStore.shared.forget(command.entryID)
        ThunderstormCommandIcons.forget(commandID: command.commandID)
    }

    /// Adds commands from a backup; one with the same name and command as
    /// one here is skipped, and an id already taken gets a new one. Never
    /// touches the switch that allows shell commands. Returns how many
    /// were added.
    @discardableResult
    func merge(_ incoming: [ThunderstormCustomCommand]) -> Int {
        var added = 0
        for var command in incoming where command.isComplete {
            let duplicate = commands.contains {
                $0.name == command.name && $0.command == command.command
            }
            guard !duplicate else { continue }
            if commands.contains(where: { $0.id == command.id }) { command.id = UUID() }
            command.arguments = Array(command.arguments.prefix(ThunderstormCustomCommand.maximumArguments))
            commands.append(command)
            added += 1
        }
        if added > 0 { persist() }
        return added
    }

    private func persist() {
        Self.file.save(unsavedBlankIDs.isEmpty ? commands : commands.filter { !unsavedBlankIDs.contains($0.id) })
        ThunderstormLibrary.notifyChanged()
    }
}

// MARK: - In the launcher

@MainActor
final class ThunderstormCustomCommandProvider: ThunderstormLibraryProvider, ThunderstormArgumentProviding {
    static let shared = ThunderstormCustomCommandProvider()
    let commandPrefix = "shell"

    /// "Create Shell Command".
    static let newCommandID = "shell:new"
    /// "Import Raycast Scripts".
    static let importScriptsCommandID = "shell:importScripts"

    nonisolated static func commandID(for id: UUID) -> String { "shell:" + id.uuidString }

    static func commandUUID(in commandID: String) -> UUID? {
        let base = ThunderstormEntryID.baseCommandID(commandID)
        guard base.hasPrefix("shell:") else { return nil }
        return UUID(uuidString: String(base.dropFirst("shell:".count)))
    }

    private var store: ThunderstormCustomCommandStore { .shared }

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        var descriptors = [
            ThunderstormCommandDescriptor(
                id: Self.importScriptsCommandID,
                title: String(localized: "Import Raycast Scripts"),
                subtitle: String(localized: "Script commands"),
                detail: String(localized: "Copy a folder of script commands into Vela"),
                symbolName: "square.and.arrow.down",
                keywords: ["import scripts", "script commands"],
                rankingBias: 20
            ),
        ]
        // Nothing about shell commands shows until they are allowed.
        guard ThunderstormShellSettings.shared.allowsShellCommands else { return descriptors }
        descriptors.append(ThunderstormCommandDescriptor(
            id: Self.newCommandID,
            title: String(localized: "Create Shell Command"),
            subtitle: String(localized: "Shell commands"),
            detail: String(localized: "Add a command of your own that runs in your shell"),
            symbolName: "plus.rectangle.on.rectangle",
            keywords: ["new command", "custom command", "shell"],
            rankingBias: 22
        ))
        for command in store.commands where command.isEnabled && command.isComplete {
            descriptors.append(ThunderstormCommandDescriptor(
                id: command.commandID,
                title: command.name,
                // Only the name is searchable: never the command's text.
                subtitle: String(localized: "Shell command"),
                detail: "",
                symbolName: command.symbolName,
                keywords: [],
                rankingBias: 38
            ))
        }
        return descriptors
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        switch commandID {
        case Self.newCommandID:
            return { ThunderstormShellCommandSettingsLink.createCommand() }
        case Self.importScriptsCommandID:
            return { ThunderstormScriptImport.chooseAndImport() }
        default:
            guard let command = store.command(forCommandID: commandID) else { return nil }
            return { ThunderstormCustomCommands.run(command, arguments: []) }
        }
    }

    func argumentRequest(for commandID: String) -> ThunderstormArgumentRequest? {
        guard let command = store.command(forCommandID: commandID), !command.arguments.isEmpty else { return nil }
        let arguments = command.arguments.enumerated().map { index, argument in
            ThunderstormArgument(
                id: "argument\(index + 1)",
                placeholder: argument.name.isEmpty ? String(localized: "Argument") : argument.name,
                kind: argument.isSecret ? .secret : .text,
                isRequired: argument.isRequired
            )
        }
        return ThunderstormArgumentRequest(
            commandID: command.commandID,
            title: command.name,
            symbolName: command.symbolName,
            arguments: arguments,
            actionTitle: String(localized: "Run")
        ) { values in
            ThunderstormCustomCommands.run(command, arguments: values.ordered)
        }
    }
}

// MARK: - Running

@MainActor
enum ThunderstormCustomCommands {
    /// Runs `command` with `arguments` as $1, $2, $3: after a glass dialog
    /// unless it was told not to ask, in its working folder, which must
    /// exist.
    static func run(_ command: ThunderstormCustomCommand, arguments: [String]) {
        guard ThunderstormShellSettings.shared.allowsShellCommands else {
            ThunderstormCommandRunner.reportShellCommandsOff()
            return
        }
        // The command as it is now, in case it was edited since its row was drawn.
        let current = ThunderstormCustomCommandStore.shared.command(id: command.id) ?? command
        guard current.isEnabled, current.isComplete else { return }
        guard current.confirmsBeforeRunning else {
            launch(current, arguments: arguments)
            return
        }
        Task { @MainActor in
            guard await ThunderstormCommandRunner.confirm(
                title: current.name,
                detail: ThunderstormCustomCommands.preview(of: current)
            ) else { return }
            ThunderstormCustomCommands.launch(current, arguments: arguments)
        }
    }

    /// The "Shell" fallback: what was typed, in the login shell, with the
    /// output window.
    static func runTypedText(_ text: String) {
        guard ThunderstormShellSettings.shared.allowsShellCommands else {
            ThunderstormCommandRunner.reportShellCommandsOff()
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let title = trimmed.count > 60 ? String(trimmed.prefix(59)) + "…" : trimmed
        ThunderstormCommandRunner.launch(ThunderstormCommandInvocation(
            commandID: nil,
            title: title,
            displayCommand: trimmed,
            symbolName: "terminal",
            body: trimmed,
            positional: ["thunderstorm"],
            workingDirectory: FileManager.default.homeDirectoryForCurrentUser,
            presentation: .outputWindow
        ))
    }

    private static func launch(_ command: ThunderstormCustomCommand, arguments: [String]) {
        let folder = command.workingDirectory
        guard ThunderstormCommandRunner.checkWorkingFolder(folder, title: command.name) else { return }
        var values = Array(arguments.prefix(command.arguments.count))
        while values.count < command.arguments.count { values.append("") }
        ThunderstormCommandRunner.launch(ThunderstormCommandInvocation(
            commandID: command.commandID,
            title: command.name,
            displayCommand: command.command,
            symbolName: command.symbolName,
            body: command.command,
            positional: [command.name] + values,
            workingDirectory: folder,
            presentation: command.showsOutput ? .outputWindow : .lastLine(confirmsSuccess: true)
        ))
    }

    /// What the confirmation shows: the command itself, and where it runs
    /// when that is not home.
    private static func preview(of command: ThunderstormCustomCommand) -> String {
        var text = command.command.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > 400 { text = String(text.prefix(399)) + "…" }
        if !command.workingFolder.trimmingCharacters(in: .whitespaces).isEmpty {
            let folder = (command.workingDirectory.path as NSString).abbreviatingWithTildeInPath
            text += "\n" + String(localized: "In \(folder)")
        }
        return text
    }
}

// MARK: - Registration

/// Package "Script and shell commands", registered once from
/// `ThunderstormBootstrap.run()`.
@MainActor
enum ThunderstormShellCommandsFeature {
    static func register() {
        // "Use “text” with Shell": off until switched on, and only listed
        // while shell commands are allowed.
        ThunderstormFallbacks.register(ThunderstormFallback(
            id: "shell.run",
            name: { String(localized: "Shell") },
            symbolName: { "terminal" },
            order: 40,
            isOnByDefault: false,
            isAvailable: { ThunderstormShellSettings.shared.allowsShellCommands },
            detail: { String(localized: "Runs what you typed in your login shell, with its output in a window.") },
            run: { text in
                ThunderstormWindowController.shared.dismissForExternalAction {
                    ThunderstormCustomCommands.runTypedText(text)
                }
            }
        ))

        ThunderstormHotkeyCatalog.registerCommandGroup(
            prefix: "shell:",
            id: "shellCommands",
            title: String(localized: "Shell commands"),
            order: 15
        )

        ThunderstormRowActions.register(id: "shellCommands.running", placement: .primary) { result, _ in
            ThunderstormShellCommandsFeature.runningActions(for: result)
        }
        ThunderstormRowActions.register(id: "shellCommands.edit", placement: .secondary) { result, _ in
            ThunderstormShellCommandsFeature.editActions(for: result)
        }

        // The first read of the scripts folder, off the main thread, so the
        // first search never waits on it. Any inline schedule that is on
        // starts once it lands.
        ThunderstormScriptCommandProvider.shared.scanIfNeeded()
    }

    /// While a command of this row runs: its window and Stop.
    private static func runningActions(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        guard let commandID = result.commandID,
              let run = ThunderstormCommandActivity.shared.runningRun(forCommandID: ThunderstormEntryID.baseCommandID(commandID)) else {
            return []
        }
        return [
            ThunderstormMenuItem(
                id: "shellCommands.showOutput",
                title: String(localized: "Show Output"),
                symbolName: "text.alignleft",
                startsSection: true,
                chord: ThunderstormKeyChord("o", [.command])
            ) {
                ThunderstormWindowController.shared.close()
                ThunderstormCommandOutputWindows.show(run)
            },
            ThunderstormMenuItem(
                id: "shellCommands.stop",
                title: String(localized: "Stop Command"),
                symbolName: "stop.circle",
                chord: ThunderstormKeyChord(".", [.command])
            ) {
                run.stop()
            },
        ]
    }

    /// A script's file, a command's settings, an inline script's schedule.
    private static func editActions(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        guard let commandID = result.commandID else { return [] }
        let base = ThunderstormEntryID.baseCommandID(commandID)
        if let script = ThunderstormScriptCommandProvider.shared.script(forCommandID: base) {
            var items = [
                ThunderstormMenuItem(
                    id: "shellCommands.revealScript",
                    title: String(localized: "Show Script in Finder"),
                    symbolName: "folder",
                    startsSection: true,
                    chord: ThunderstormKeyChord(.returnKey, [.command])
                ) {
                    ThunderstormWindowController.shared.close()
                    NSWorkspace.shared.activateFileViewerSelecting([script.url])
                },
                ThunderstormMenuItem(
                    id: "shellCommands.editScript",
                    title: String(localized: "Edit Script"),
                    symbolName: "pencil",
                    chord: ThunderstormKeyChord("e", [.command])
                ) {
                    ThunderstormWindowController.shared.close()
                    ThunderstormShellCommandSettingsLink.openInTextEditor(script.url)
                },
            ]
            if ThunderstormInlineScripts.canSchedule(script) {
                let isOn = ThunderstormInlineScripts.shared.isEnabled(script)
                items.append(ThunderstormMenuItem(
                    id: "shellCommands.inlineSchedule",
                    title: isOn
                        ? String(localized: "Stop Refreshing on Schedule")
                        : String(localized: "Refresh on Schedule"),
                    symbolName: isOn ? "clock.badge.xmark" : "clock.arrow.circlepath"
                ) {
                    ThunderstormInlineScripts.shared.setEnabled(!isOn, for: script)
                })
            }
            return items
        }
        if let command = ThunderstormCustomCommandStore.shared.command(forCommandID: base) {
            return [ThunderstormMenuItem(
                id: "shellCommands.editCommand",
                title: String(localized: "Edit Command…"),
                symbolName: "pencil",
                startsSection: true,
                chord: ThunderstormKeyChord("e", [.command])
            ) {
                ThunderstormWindowController.shared.close()
                ThunderstormShellCommandSettingsLink.open(command: command.id, title: command.displayName)
            }]
        }
        return []
    }
}
