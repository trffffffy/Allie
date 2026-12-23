import DroppyKit
//
//  ThunderstormShellCommandsSettings.swift
//  Droppy
//
//  Settings, Thunderstorm, Scripts and notes: the sections for shell and
//  script commands (the notes folder follows them on the same page), and
//  the page of each shell command. A switch is saved as it is changed; what
//  is typed is saved on Return, when the field is left, a moment after
//  typing stops and when the page goes. Native Form sections throughout
//  (`ThunderstormSettingsPages`).
//
//  - Shell commands: the switch that allows them (asked in a glass dialog,
//    off until then) and the interactive shell setup.
//  - Your commands: one row per command, Add command….
//  - Script commands: the scripts folder, Import Raycast scripts, the
//    inline scripts that may refresh on a schedule, then every script by
//    package, with its author.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - The page's sections

struct ThunderstormScriptsAndCommandsSections: View {
    static let shellAnchor = "droplet-thunderstorm-shell-commands"
    static let setupAnchor = "droplet-thunderstorm-shell-setup"
    static let commandsAnchor = "droplet-thunderstorm-custom-commands"
    static let importAnchor = "droplet-thunderstorm-import-scripts"
    static let inlineAnchor = "droplet-thunderstorm-inline-scripts"

    @ObservedObject private var settings = ThunderstormShellSettings.shared
    @ObservedObject private var store = ThunderstormCustomCommandStore.shared
    @ObservedObject private var provider = ThunderstormScriptCommandProvider.shared
    @ObservedObject private var inline = ThunderstormInlineScripts.shared

    var body: some View {
        Group {
            shellSection
            commandsSection
            scriptsSection
            if !schedulable.isEmpty {
                inlineSection
            }
            ForEach(packages, id: \.name) { package in
                packageSection(package)
            }
        }
    }

    // MARK: Shell

    private var shellSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Shell commands")
                settingsSectionNote("Commands of your own, run in your login shell.")
            }
        } content: {
            DropletSettingsCard {
                DropletToggleRow(
                    title: String(localized: "Allow shell commands"),
                    subtitle: String(localized: "Off until you turn it on; Allie asks first."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: Binding(
                        get: { settings.allowsShellCommands },
                        set: { settings.requestAllowsShellCommands($0) }
                    )
                )
                .settingsSearchAnchor(Self.shellAnchor)

                DropletToggleRow(
                    title: String(localized: "Load interactive shell setup"),
                    subtitle: String(localized: "Also reads files like .zshrc, for the aliases and tools they add."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $settings.loadsInteractiveSetup
                )
                .settingsSearchAnchor(Self.setupAnchor)
            }
        }
    }

    // MARK: Your commands

    private var commandsSection: some View {
        Section {
            if store.commands.isEmpty {
                Text("No shell commands yet.")
                    .foregroundStyle(.secondary)
                    .settingsSearchAnchor(Self.commandsAnchor)
            }
            ForEach(Array(store.commands.enumerated()), id: \.element.id) { index, command in
                DropletPageRow(
                    title: command.displayName,
                    subtitle: command.isEnabled ? Self.firstLine(of: command.command) : String(localized: "Off"),
                    page: ThunderstormShellCommandSettingsLink.page(for: command.id),
                    pageTitle: command.displayName
                )
                .settingsSearchAnchorIfPresent(index == 0 ? Self.commandsAnchor : nil)
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Your commands")
                settingsSectionNote("Run one by name; typed values arrive as $1, $2 and $3.")
            }
        } footer: {
            settingsFooterButtonBar {
                if !settings.allowsShellCommands {
                    Text("Allow shell commands to add one.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } buttons: {
                Button(String(localized: "Add command…")) {
                    ThunderstormShellCommandSettingsLink.createCommand()
                }
                .disabled(!settings.allowsShellCommands)
            }
        }
    }

    private static func firstLine(of command: String) -> String {
        let line = command.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.count > 80 ? String(line.prefix(79)) + "…" : line
    }

    // MARK: Script commands

    private var scriptsSection: some View {
        let folder = provider.folder
        return Section {
            LabeledContent {
                HStack(spacing: 8) {
                    Button(String(localized: "Show")) { NSWorkspace.shared.open(folder) }
                    Button(String(localized: "Choose…")) {
                        if let url = ThunderstormFoldersPage.chooseFolder() {
                            ThunderstormScriptCommandProvider.shared.setFolder(url)
                        }
                    }
                }
            } label: {
                Text("Script commands")
                Text(String(localized: "\(provider.scripts.count) in \(folder.lastPathComponent)"))
            }
            LabeledContent {
                Button(String(localized: "Import…")) {
                    ThunderstormScriptImport.chooseAndImport()
                }
            } label: {
                Text("Import Raycast scripts")
                Text("Copies a folder of script commands, icons included.")
            }
            .settingsSearchAnchor(Self.importAnchor)
        } header: {
            // The section's hook rides its header, one view that is always
            // there: a page opened before anything read the folder reads it
            // now, off the main thread, instead of listing no scripts.
            settingsSectionNote("Every script in the scripts folder becomes a command.")
                .onAppear { ThunderstormScriptCommandProvider.shared.scanIfNeeded() }
        }
    }

    // MARK: Inline scripts

    private var schedulable: [ThunderstormScriptCommand] {
        provider.scripts.filter(ThunderstormInlineScripts.canSchedule)
    }

    private var inlineSection: some View {
        let scripts = schedulable
        return DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Refresh inline scripts")
                settingsSectionNote("Their first line shows on their row, refreshed on schedule.")
            }
        } content: {
            DropletSettingsCard {
                ForEach(Array(scripts.enumerated()), id: \.element.id) { index, script in
                    DropletToggleRow(
                        title: script.title,
                        subtitle: Self.refreshDescription(script),
                        localizesTitle: false,
                        localizesInfoTip: false,
                        isOn: Binding(
                            get: { inline.isEnabled(script) },
                            set: { inline.setEnabled($0, for: script) }
                        )
                    )
                    .settingsSearchAnchorIfPresent(index == 0 ? Self.inlineAnchor : nil)
                }
            }
        }
    }

    private static func refreshDescription(_ script: ThunderstormScriptCommand) -> String {
        let seconds = Int(script.refreshInterval ?? 0)
        let every = Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .wide))
        return String(localized: "Runs every \(every) while it is on.")
    }

    // MARK: By package

    private struct Package {
        let name: String
        let scripts: [ThunderstormScriptCommand]
    }

    private var packages: [Package] {
        let grouped = Dictionary(grouping: provider.scripts) { $0.packageName ?? "" }
        return grouped
            .map { Package(name: $0.key, scripts: $0.value) }
            .sorted { lhs, rhs in
                // The scripts with no package come last.
                if lhs.name.isEmpty != rhs.name.isEmpty { return !lhs.name.isEmpty }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }

    private func packageSection(_ package: Package) -> some View {
        Section {
            ForEach(package.scripts, id: \.id) { script in
                LabeledContent {
                    Button(String(localized: "Show in Finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting([script.url])
                    }
                } label: {
                    Text(verbatim: script.title)
                    Text(verbatim: Self.scriptDetail(script))
                }
            }
        } header: {
            if package.name.isEmpty {
                Text("Other scripts")
                    .fontWeight(.semibold)
            } else {
                Text(verbatim: package.name)
                    .fontWeight(.semibold)
            }
        }
    }

    private static func scriptDetail(_ script: ThunderstormScriptCommand) -> String {
        var parts: [String] = []
        if let author = script.author {
            parts.append(String(localized: "Made by \(author)"))
        }
        parts.append(modeTitle(script.mode))
        parts.append(script.url.lastPathComponent)
        return parts.joined(separator: " · ")
    }

    private static func modeTitle(_ mode: ThunderstormScriptCommand.Mode) -> String {
        switch mode {
        case .silent: return String(localized: "Silent")
        case .compact: return String(localized: "Last line")
        case .fullOutput: return String(localized: "Output window")
        case .inline: return String(localized: "Inline")
        }
    }
}

// MARK: - One command

/// One shell command, edited in place. What is typed stays on the page and
/// is saved on Return, when a field is left, a moment after typing stops and
/// when the page goes, never once per keystroke (each save rewrote the
/// library and told the launcher).
struct ThunderstormShellCommandPage: View {
    let id: UUID
    @ObservedObject private var store = ThunderstormCustomCommandStore.shared
    @ObservedObject private var entries = ThunderstormEntryStore.shared
    @ObservedObject private var settings = ThunderstormShellSettings.shared
    /// The text fields as typed.
    @State private var draft: Draft
    /// The text fields as the library last held them.
    @State private var saved: Draft
    @State private var work = ThunderstormSettingsPageWork()
    @FocusState private var focused: Field?

    private enum Field: Hashable {
        case name
        case icon
        case argument(UUID)
    }

    private struct Draft: Equatable {
        var name = ""
        var icon = ""
        var command = ""
        /// Each argument's name, by the argument's id.
        var argumentNames: [UUID: String] = [:]

        init() {}

        init(_ command: ThunderstormCustomCommand) {
            name = command.name
            icon = command.icon
            self.command = command.command
            argumentNames = Dictionary(
                command.arguments.map { ($0.id, $0.name) },
                uniquingKeysWith: { first, _ in first }
            )
        }

        func applied(to command: ThunderstormCustomCommand) -> ThunderstormCustomCommand {
            var edited = command
            edited.name = name
            edited.icon = icon
            edited.command = self.command
            for index in edited.arguments.indices {
                if let typed = argumentNames[edited.arguments[index].id] {
                    edited.arguments[index].name = typed
                }
            }
            return edited
        }

        /// What is typed here over `stored`, a newer copy from elsewhere:
        /// a field typed in since `saved` keeps what was typed, every other
        /// one takes the new value, so a save never puts an old one back. An
        /// argument removed meanwhile goes, typed name and all.
        func merged(onto stored: Draft, since saved: Draft) -> Draft {
            var merged = stored
            if name != saved.name { merged.name = name }
            if icon != saved.icon { merged.icon = icon }
            if command != saved.command { merged.command = command }
            for (id, typed) in argumentNames where stored.argumentNames[id] != nil && typed != saved.argumentNames[id] {
                merged.argumentNames[id] = typed
            }
            return merged
        }
    }

    init(id: UUID) {
        self.id = id
        let draft = ThunderstormCustomCommandStore.shared.command(id: id).map { Draft($0) } ?? Draft()
        _draft = State(initialValue: draft)
        _saved = State(initialValue: draft)
    }

    var body: some View {
        if let command = store.command(id: id) {
            if !settings.allowsShellCommands {
                Section {
                    LabeledContent {
                        Button(String(localized: "Allow…")) {
                            settings.requestAllowsShellCommands(true)
                        }
                    } label: {
                        Text("Shell commands are off")
                        Text("This command runs once you allow shell commands.")
                    }
                }
            }
            Section {
                TextField(String(localized: "Name"), text: $draft.name, prompt: Text(verbatim: "Deploy site"))
                    .focused($focused, equals: .name)
                    .onSubmit { save() }
                    // The page's own hooks ride its first row, which is
                    // always there.
                    .onChange(of: draft) { _, _ in scheduleSave() }
                    .onChange(of: focused) { old, new in
                        if old != nil, old != new { save() }
                    }
                    .onChange(of: command) { _, current in follow(current) }
                    .onChange(of: id) { _, _ in reload() }
                    .onDisappear {
                        save()
                        // A command that was added and never filled in is not kept.
                        dropIfEmpty()
                    }
                LabeledContent {
                    HStack(spacing: 8) {
                        TextField(String(localized: "Icon"), text: $draft.icon, prompt: Text(verbatim: "terminal"))
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 160)
                            .focused($focused, equals: .icon)
                            .onSubmit { save() }
                        ThunderstormShellCommandIconPreview(command: command)
                    }
                } label: {
                    Text("Icon")
                    Text("An SF Symbol name or an emoji.")
                }
            } footer: {
                settingsSectionNote("Vela finds the command by its name only.")
            }
            Section {
                // A text view of its own: Return starts a new line, where a
                // text field ended editing on Return.
                ThunderstormPlainTextEditor(
                    text: $draft.command,
                    placeholder: "git -C ~/Sites/blog pull && open \"$1\"",
                    isMonospaced: true,
                    accessibilityLabel: String(localized: "Command to run"),
                    onEndEditing: { save() }
                )
                .frame(height: 100)
            } header: {
                settingsSectionHeader("Command to run")
            } footer: {
                settingsSectionNote("Typed values arrive as $1, $2 and $3; quote them, as in \"$1\".")
            }
            Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        if !command.workingFolder.isEmpty {
                            Button(String(localized: "Use home folder")) {
                                update { $0.workingFolder = "" }
                            }
                        }
                        Button(String(localized: "Choose…")) {
                            if let url = ThunderstormFoldersPage.chooseFolder() {
                                update { $0.workingFolder = (url.path as NSString).abbreviatingWithTildeInPath }
                            }
                        }
                    }
                } label: {
                    Text("Working folder")
                    Text(verbatim: workingFolderDescription(command))
                }
            }
            argumentSections(command)
            Section {
                Toggle(isOn: field(\.confirmsBeforeRunning, in: command)) {
                    Text("Ask before running")
                    Text("Shows the command and waits for Run.")
                }
                Toggle(isOn: field(\.showsOutput, in: command)) {
                    Text("Show output")
                    Text("In a window; otherwise its last line in a pill.")
                }
                Toggle(isOn: Binding(
                    get: { !entries.isHidden(command.entryID) },
                    set: { entries.setHidden(!$0, for: command.entryID, title: command.name) }
                )) {
                    Text("Show in launcher")
                    Text("Its hotkey and alias work either way.")
                }
                Toggle(isOn: field(\.isEnabled, in: command)) {
                    Text("Enabled")
                    Text("Off keeps it here, out of search and with its hotkey idle.")
                }
            }
            Section {
            } footer: {
                ThunderstormFooterButton(title: String(localized: "Delete command"), role: .destructive) {
                    confirmDelete(command)
                }
            }
        }
    }

    // MARK: Saving what is typed

    /// Typing stopped for a moment: saved then.
    private func scheduleSave() {
        work.cancelSave()
        guard draft != saved else { return }
        work.save = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            save()
        }
    }

    /// Writes what is typed into the command as the library holds it now,
    /// so a switch flipped or an argument added meanwhile is kept.
    private func save() {
        work.cancelSave()
        guard draft != saved, let command = store.command(id: id) else { return }
        let edited = draft.applied(to: command)
        saved = draft
        if edited != command { store.save(edited) }
    }

    /// The library changed (an argument added, a backup): the fields
    /// follow, each one but what is typed here and still waiting to be
    /// saved.
    private func follow(_ command: ThunderstormCustomCommand) {
        let stored = Draft(command)
        guard stored != saved else { return }
        draft = draft.merged(onto: stored, since: saved)
        saved = stored
    }

    /// Another command in the same place: its own fields.
    private func reload() {
        work.cancelSave()
        let current = store.command(id: id).map { Draft($0) } ?? Draft()
        draft = current
        saved = current
    }

    // MARK: Arguments

    @ViewBuilder
    private func argumentSections(_ command: ThunderstormCustomCommand) -> some View {
        ForEach(Array(command.arguments.enumerated()), id: \.element.id) { index, argument in
            Section {
                TextField(String(localized: "Name"), text: argumentName(argument), prompt: Text(verbatim: "Branch"))
                    .focused($focused, equals: .argument(argument.id))
                    .onSubmit { save() }
                Toggle(isOn: argumentField(\.isRequired, id: argument.id, drawn: argument)) {
                    Text("Required")
                    Text("Return waits until it is filled in.")
                }
                Toggle(isOn: argumentField(\.isSecret, id: argument.id, drawn: argument)) {
                    Text("Secret")
                    Text("Typed as dots and never shown.")
                }
            } header: {
                Text(verbatim: String(localized: "Argument \(index + 1)") + "  $\(index + 1)")
                    .fontWeight(.semibold)
            } footer: {
                settingsFooterButtonBar {
                    Button(String(localized: "Remove argument")) {
                        update { $0.arguments.removeAll { $0.id == argument.id } }
                    }
                }
            }
        }
        Section {
        } header: {
            if command.arguments.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    settingsSectionHeader("Arguments")
                    settingsSectionNote("Up to three values, asked for in the launcher before it runs.")
                }
            }
        } footer: {
            settingsFooterButtonBar {
                Button(String(localized: "Add argument")) {
                    update { command in
                        guard command.arguments.count < ThunderstormCustomCommand.maximumArguments else { return }
                        command.arguments.append(ThunderstormCustomCommand.Argument(
                            name: String(localized: "Argument \(command.arguments.count + 1)")
                        ))
                    }
                }
                .disabled(command.arguments.count >= ThunderstormCustomCommand.maximumArguments)
            }
        }
    }

    // MARK: Editing

    /// A binding that outlives its command: Delete removes it while the
    /// page's fields are still mounted, and SwiftUI reads every binding once
    /// more on the way out, so the getter falls back to the last copy drawn.
    private func field<Value>(_ keyPath: WritableKeyPath<ThunderstormCustomCommand, Value>, in drawn: ThunderstormCustomCommand) -> Binding<Value> {
        Binding(
            get: { (store.command(id: id) ?? drawn)[keyPath: keyPath] },
            set: { value in
                update { $0[keyPath: keyPath] = value }
            }
        )
    }

    /// An argument's name as typed; saved with the rest of the page's text.
    private func argumentName(_ argument: ThunderstormCustomCommand.Argument) -> Binding<String> {
        Binding(
            get: { draft.argumentNames[argument.id] ?? argument.name },
            set: { draft.argumentNames[argument.id] = $0 }
        )
    }

    private func argumentField<Value>(
        _ keyPath: WritableKeyPath<ThunderstormCustomCommand.Argument, Value>,
        id argumentID: UUID,
        drawn: ThunderstormCustomCommand.Argument
    ) -> Binding<Value> {
        Binding(
            get: {
                let current = store.command(id: id)?.arguments.first { $0.id == argumentID } ?? drawn
                return current[keyPath: keyPath]
            },
            set: { value in
                update { command in
                    guard let index = command.arguments.firstIndex(where: { $0.id == argumentID }) else { return }
                    command.arguments[index][keyPath: keyPath] = value
                }
            }
        )
    }

    /// Changes the command as the library holds it. What is typed and not
    /// saved yet stays on the page and is saved into it after.
    private func update(_ change: (inout ThunderstormCustomCommand) -> Void) {
        guard var command = store.command(id: id) else { return }
        change(&command)
        store.save(command)
    }

    private func workingFolderDescription(_ command: ThunderstormCustomCommand) -> String {
        guard !command.workingFolder.trimmingCharacters(in: .whitespaces).isEmpty else {
            return String(localized: "Your home folder")
        }
        let path = (command.workingDirectory.path as NSString).abbreviatingWithTildeInPath
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: command.workingDirectory.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return path
        }
        return String(localized: "Missing: \(path)")
    }

    private func dropIfEmpty() {
        guard let command = store.command(id: id),
              command.name.trimmingCharacters(in: .whitespaces).isEmpty,
              command.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.delete(id)
    }

    private func confirmDelete(_ command: ThunderstormCustomCommand) {
        Task { @MainActor in
            let confirmed = await DroppyNativeAlert.confirm(
                title: String(localized: "Delete “\(command.displayName)”?"),
                message: String(localized: "Its alias and hotkey go with it."),
                actionButtonTitle: String(localized: "Delete"),
                destructive: true
            )
            guard confirmed else { return }
            store.delete(command.id)
            BuiltInDropletSettingsPages.goBack(from: .thunderstorm)
        }
    }
}

/// What the command's row will wear.
private struct ThunderstormShellCommandIconPreview: View {
    let command: ThunderstormCustomCommand

    var body: some View {
        Group {
            if case .ready(let image) = ThunderstormCommandIcons.lookup(forCommandID: command.commandID) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: command.symbolName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}

// MARK: - Ways in

@MainActor
enum ThunderstormShellCommandSettingsLink {
    static let pagePrefix = "shellCommand:"
    /// The category page these sections live on.
    static let categoryPage = "scripts"

    static func page(for id: UUID) -> String { pagePrefix + id.uuidString }

    /// The page with the switch that allows shell commands.
    static func open() {
        ThunderstormWindowController.shared.close()
        AppDelegate.openVelaSettingsPage(pageID: categoryPage, title: String(localized: "Scripts and notes"))
    }

    /// One command's page, in Settings.
    static func open(command id: UUID, title: String) {
        AppDelegate.openVelaSettingsPage(pageID: page(for: id), title: title)
    }

    /// A new, empty command on its own page. It is kept once it has a name
    /// or a command.
    static func createCommand() {
        guard ThunderstormShellSettings.shared.allowsShellCommands else {
            open()
            return
        }
        let command = ThunderstormCustomCommand()
        ThunderstormCustomCommandStore.shared.save(command)
        open(command: command.id, title: String(localized: "New command"))
    }

    /// Opens a script in the Mac's text editor, never in the app that would
    /// run it (Terminal opens a .command file by running it).
    static func openInTextEditor(_ url: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        if let editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText) {
            NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: configuration, completionHandler: nil)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
