import DroppyKit
//
//  ThunderstormScriptCommands.swift
//  Droppy
//
//  Script commands: every script in the scripts folder (and the folders in
//  it, a few levels deep) becomes a command. A script describes itself in
//  comment lines at its top, in the widely used script command format, so
//  scripts written for other launchers work here too:
//
//      #!/bin/bash
//      # @raycast.schemaVersion 1
//      # @raycast.title Say Hello
//      # @raycast.mode compact
//      # @raycast.icon 👋
//      # @raycast.iconDark icons/hello-dark.png
//      # @raycast.packageName Greetings
//      # @raycast.author Jane
//      # @raycast.needsConfirmation false
//      # @raycast.currentDirectoryPath ~/Projects
//      # @raycast.refreshTime 1m
//      # @raycast.argument1 { "type": "text", "placeholder": "Name" }
//      # @raycast.argument2 { "type": "dropdown", "placeholder": "Greeting",
//      #                      "data": [{ "title": "Hi", "value": "hi" }] }
//
//  `@thunderstorm.` works the same as `@raycast.`. A script without a title
//  line is listed under its file name. Modes: `silent` and `compact` show
//  the last line printed in a pill, `fullOutput` opens the output window,
//  `inline` shows the first line as the row's subtitle and, when its
//  schedule is switched on in Settings, refreshes it every `refreshTime`.
//  Arguments are text, password (typed as dots) or a dropdown with its
//  data; each may be optional and percent-encoded. A script runs in the
//  login shell (`ThunderstormCommandRunner`), from its own folder unless it
//  names another, after a glass dialog when it asks to be confirmed.
//
//  Its icon (an emoji, an image beside the script, or an https image, with
//  a dark-appearance variant) is drawn by `ThunderstormCommandIcons`.
//

import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

struct ThunderstormScriptCommand: Hashable, Sendable {
    enum Mode: String, Sendable { case silent, compact, fullOutput, inline }

    struct Argument: Hashable, Sendable {
        enum Kind: Hashable, Sendable {
            case text
            case password
            case dropdown([Option])
        }

        struct Option: Hashable, Sendable {
            let title: String
            let value: String
        }

        let kind: Kind
        let placeholder: String
        let isOptional: Bool
        let isPercentEncoded: Bool
    }

    let url: URL
    let title: String
    let mode: Mode
    let icon: String?
    let iconDark: String?
    let packageName: String?
    let description: String?
    let author: String?
    let arguments: [Argument]
    let needsConfirmation: Bool
    /// Where it runs: its own folder unless it names another.
    let currentDirectoryPath: String?
    /// How often an inline script refreshes, at least ten seconds.
    let refreshInterval: TimeInterval?
    /// The interpreter a script that is not executable names on its first
    /// line ("#!/usr/bin/env python3" gives ["/usr/bin/env", "python3"]).
    let interpreter: [String]?

    var id: String { "script:\(url.path)" }

    /// The arguments' names, in order.
    var argumentPlaceholders: [String] { arguments.map(\.placeholder) }

    var requiredArguments: Int { arguments.filter { !$0.isOptional }.count }

    /// The folder it runs in.
    var workingDirectory: URL {
        guard let path = currentDirectoryPath?.trimmingCharacters(in: .whitespaces), !path.isEmpty else {
            return url.deletingLastPathComponent()
        }
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded, isDirectory: true) }
        return url.deletingLastPathComponent().appendingPathComponent(expanded, isDirectory: true).standardizedFileURL
    }

    /// An SF Symbol its icon line names, or the terminal.
    var symbolName: String {
        if let icon, !icon.isEmpty, !icon.contains("/"), !icon.contains("."),
           NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil {
            return icon
        }
        return "terminal"
    }
}

@MainActor
final class ThunderstormScriptCommandProvider: ObservableObject, ThunderstormLibraryProvider, ThunderstormArgumentProviding {
    static let shared = ThunderstormScriptCommandProvider()
    let commandPrefix = "script"

    static let folderKey = "thunderstormScriptCommandsFolder"
    /// How deep into the scripts folder scripts are found.
    nonisolated static let maximumDepth = 4
    nonisolated static let maximumFiles = 3_000

    @Published private(set) var scripts: [ThunderstormScriptCommand] = []
    /// When a read of the folder last landed; nil until the first one has.
    private var scannedAt: Date?
    private var isScanning = false
    private var scanAgain = false
    private var watchers: [DispatchSourceFileSystemObject] = []
    /// The folders `watchers` follow, so a read that finds the same ones
    /// keeps them instead of closing and opening up to 64 of them again.
    private var watchedFolders: [URL] = []
    private var rescanWork: DispatchWorkItem?
    /// The default folder, made once: `folder` is read from Settings' body.
    private var defaultFolder: URL?

    /// Whether a read of the folder has landed yet.
    var hasScanned: Bool { scannedAt != nil }

    /// The folder scripts are read from. Defaults to one in Droppy's
    /// Application Support folder, made on first use and made again by the
    /// next read should it be deleted (`folderToRemake`).
    var folder: URL {
        if let path = UserDefaults.standard.string(forKey: Self.folderKey), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        if let defaultFolder { return defaultFolder }
        let url = ThunderstormLibrary.storageDirectory.appendingPathComponent("Scripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defaultFolder = url
        return url
    }

    /// The default folder, which a read makes again when it has gone
    /// missing (deleted in the Finder, say), so it is there to hold scripts
    /// and to watch. Nil for a folder the user picked: that one is theirs.
    private var folderToRemake: URL? {
        let custom = UserDefaults.standard.string(forKey: Self.folderKey) ?? ""
        return custom.isEmpty ? folder : nil
    }

    /// Makes `folder` again when it is missing; a few file system lookups.
    nonisolated private static func remake(_ folder: URL?) {
        guard let folder, !FileManager.default.fileExists(atPath: folder.path) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func setFolder(_ url: URL?) {
        UserDefaults.standard.set(url?.path, forKey: Self.folderKey)
        rescan()
    }

    func script(forCommandID commandID: String) -> ThunderstormScriptCommand? {
        guard owns(commandID) else { return nil }
        let path = payload(of: commandID).split(separator: "|", maxSplits: 1).first.map(String.init) ?? ""
        return scripts.first { $0.url.path == path }
    }

    /// The script at `path` to run: as the last read of the folder found
    /// it, else read from its file now. A hotkey or alias that fires before
    /// the first read lands (it starts at launch, off the main thread) still
    /// runs the script, and still asks for its arguments first.
    func runnableScript(atPath path: String) -> ThunderstormScriptCommand? {
        scripts.first { $0.url.path == path } ?? Self.parse(URL(fileURLWithPath: path))
    }

    // MARK: Commands

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        // The first read starts at bootstrap, off the main thread. Until it
        // lands this is what is known; its `ThunderstormLibrary.didChange`
        // rebuilds the catalog, and a script's hotkey works meanwhile
        // (`runnableScript(atPath:)` reads the script itself).
        scanIfNeeded()
        return scripts.map { script in
            ThunderstormCommandDescriptor(
                id: script.id,
                title: script.title,
                subtitle: script.packageName ?? String(localized: "Script"),
                detail: script.description ?? script.url.lastPathComponent,
                symbolName: script.symbolName,
                keywords: [script.url.deletingPathExtension().lastPathComponent, script.packageName ?? ""],
                rankingBias: 38
            )
        }
    }

    func queryResults(for query: String) -> [ThunderstormSearchResult] {
        // "Title rest of the query": the script with its arguments.
        let normalized = ThunderstormStringUtilities.normalized(query)
        var rows: [ThunderstormSearchResult] = []
        for script in scripts where !script.arguments.isEmpty {
            let title = ThunderstormStringUtilities.normalized(script.title)
            guard normalized.hasPrefix(title + " ") else { continue }
            let rest = String(query.trimmingCharacters(in: .whitespaces).dropFirst(script.title.count))
                .trimmingCharacters(in: .whitespaces)
            guard !rest.isEmpty else { continue }
            let encoded = rest.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? rest
            rows.append(.libraryCommand(
                id: "\(script.id)|\(encoded)",
                title: "\(script.title): \(rest)",
                subtitle: script.packageName ?? String(localized: "Script"),
                symbolName: script.symbolName,
                score: 2500
            ))
        }
        return rows
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        let parts = payload(of: commandID).split(separator: "|", maxSplits: 1).map(String.init)
        guard let path = parts.first, let script = runnableScript(atPath: path) else {
            return nil
        }
        let rest = parts.count > 1 ? (parts[1].removingPercentEncoding ?? parts[1]) : ""
        let arguments = Self.arguments(from: rest, for: script)
        return { ThunderstormScriptRunner.run(script, arguments: arguments) }
    }

    /// One argument takes the whole rest; several split on spaces, the last
    /// one taking what remains. A dropdown takes an option by its title or
    /// its value.
    static func arguments(from rest: String, for script: ThunderstormScriptCommand) -> [String] {
        let count = script.arguments.count
        guard count > 0, !rest.isEmpty else { return [] }
        var parts = count == 1 ? [rest] : rest.split(separator: " ", maxSplits: count - 1).map(String.init)
        while parts.count < count { parts.append("") }
        for (index, argument) in script.arguments.enumerated() {
            guard case .dropdown(let options) = argument.kind else { continue }
            let typed = parts[index]
            if let option = options.first(where: {
                $0.value == typed || $0.title.compare(typed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }) {
                parts[index] = option.value
            }
        }
        return parts
    }

    // MARK: Arguments

    func argumentRequest(for commandID: String) -> ThunderstormArgumentRequest? {
        let path = self.payload(of: commandID)
        // "script:<path>|<arguments>" already carries its values.
        guard !path.contains("|"),
              let script = runnableScript(atPath: path),
              !script.arguments.isEmpty else { return nil }
        let arguments = script.arguments.enumerated().map { index, argument -> ThunderstormArgument in
            let placeholder = argument.placeholder.isEmpty ? String(localized: "Argument") : argument.placeholder
            let kind: ThunderstormArgument.Kind
            switch argument.kind {
            case .text: kind = .text
            case .password: kind = .secret
            case .dropdown(let options):
                kind = .dropdown(options.map { ThunderstormArgument.Option(title: $0.title, value: $0.value) })
            }
            return ThunderstormArgument(
                id: "argument\(index + 1)",
                placeholder: placeholder,
                kind: kind,
                isRequired: !argument.isOptional
            )
        }
        return ThunderstormArgumentRequest(
            commandID: commandID,
            title: script.title,
            symbolName: script.symbolName,
            arguments: arguments,
            actionTitle: String(localized: "Run")
        ) { values in
            ThunderstormScriptRunner.run(script, arguments: values.ordered)
        }
    }

    // MARK: Reading the folder

    /// The first read of the folder, off the main thread, unless one has
    /// landed or is under way. Thunderstorm's bootstrap starts it.
    func scanIfNeeded() {
        guard scannedAt == nil, !isScanning else { return }
        rescan()
    }

    /// Reads the folder again: off the main thread, unless `waiting` (a
    /// backup's count or export that needs every script before any read
    /// has landed; nothing else waits on the folder).
    func rescan(waiting: Bool = false) {
        let folder = self.folder
        let remaking = folderToRemake
        if waiting {
            Self.remake(remaking)
            apply(Self.scan(folder), folder: folder)
            return
        }
        guard !isScanning else {
            scanAgain = true
            return
        }
        isScanning = true
        Task.detached(priority: .utility) {
            ThunderstormScriptCommandProvider.remake(remaking)
            let found = ThunderstormScriptCommandProvider.scan(folder)
            await MainActor.run {
                let provider = ThunderstormScriptCommandProvider.shared
                provider.isScanning = false
                provider.apply(found, folder: folder)
                if provider.scanAgain {
                    provider.scanAgain = false
                    provider.rescan()
                }
            }
        }
    }

    /// Reads the folder off the main thread and returns once what it found
    /// is in (a backup's scripts, before the aliases and hotkeys that follow
    /// them are brought in).
    func rescanNow() async {
        let folder = self.folder
        let remaking = folderToRemake
        let found = await Task.detached(priority: .userInitiated) {
            ThunderstormScriptCommandProvider.remake(remaking)
            return ThunderstormScriptCommandProvider.scan(folder)
        }.value
        apply(found, folder: folder)
    }

    private func apply(_ found: (scripts: [ThunderstormScriptCommand], folders: [URL]), folder: URL) {
        scannedAt = Date()
        if found.scripts != scripts {
            scripts = found.scripts
            ThunderstormLibrary.notifyChanged()
            ThunderstormCommandIcons.forgetScriptIcons()
            ThunderstormInlineScripts.shared.reschedule()
        }
        watch([folder] + found.folders)
    }

    /// Every script under `folder`, a few levels deep, sorted by title, and
    /// the folders read (to watch).
    nonisolated static func scan(_ folder: URL) -> (scripts: [ThunderstormScriptCommand], folders: [URL]) {
        let fileManager = FileManager.default
        var scripts: [ThunderstormScriptCommand] = []
        var folders: [URL] = []
        var visited = 0
        func walk(_ directory: URL, depth: Int) {
            guard visited < maximumFiles,
                  let entries = try? fileManager.contentsOfDirectory(
                      at: directory,
                      includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                      options: [.skipsHiddenFiles, .skipsPackageDescendants]
                  ) else { return }
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                visited += 1
                guard visited < maximumFiles else { return }
                let values = try? entry.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
                if values?.isDirectory == true {
                    guard depth < maximumDepth, !skippedFolders.contains(entry.lastPathComponent) else { continue }
                    folders.append(entry)
                    walk(entry, depth: depth + 1)
                } else if values?.isRegularFile == true,
                          !skippedExtensions.contains(entry.pathExtension.lowercased()),
                          let script = parse(entry) {
                    scripts.append(script)
                }
            }
        }
        walk(folder, depth: 0)
        scripts.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return (scripts, folders)
    }

    nonisolated private static let skippedFolders: Set<String> = ["node_modules", "images", "icons", "assets", "__pycache__"]
    nonisolated private static let skippedExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "svg", "icns", "tif", "tiff", "pdf", "webp", "heic",
        "md", "markdown", "txt", "json", "yml", "yaml", "plist", "lock", "log", "csv", "html", "css",
    ]

    /// Watches every folder read; any change reads them again, once things
    /// settle. The same folders keep their watchers; a watched folder that
    /// was renamed or deleted has them all made again on the next read, as
    /// its watcher follows what is no longer there.
    private func watch(_ folders: [URL]) {
        let wanted = Array(folders.prefix(64))
        guard wanted != watchedFolders else { return }
        for watcher in watchers { watcher.cancel() }
        watchers = []
        watchedFolders = wanted
        for folder in wanted {
            let descriptor = open(folder.path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak source] in
                let moved = source.map { !$0.data.intersection([.rename, .delete]).isEmpty } ?? false
                withMainThreadIsolation {
                    let provider = ThunderstormScriptCommandProvider.shared
                    if moved { provider.watchedFolders = [] }
                    provider.scheduleRescan()
                }
            }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            watchers.append(source)
        }
    }

    private func scheduleRescan() {
        rescanWork?.cancel()
        let work = DispatchWorkItem {
            withMainThreadIsolation { ThunderstormScriptCommandProvider.shared.rescan() }
        }
        rescanWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    // MARK: Reading a script

    /// Reads a script's header comments. Only the first 60 lines are read.
    nonisolated static func parse(_ url: URL) -> ThunderstormScriptCommand? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 16_384)) ?? Data()
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(60)
        let isExecutable = FileManager.default.isExecutableFile(atPath: url.path)
        guard let first = lines.first, first.hasPrefix("#!") || isExecutable else {
            return nil
        }
        var fields: [String: String] = [:]
        var arguments: [(Int, ThunderstormScriptCommand.Argument)] = []
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let body = line.drop { "#/-;*".contains($0) || $0 == " " }
            for prefix in ["@raycast.", "@thunderstorm."] where body.hasPrefix(prefix) {
                let rest = body.dropFirst(prefix.count)
                guard let space = rest.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
                let key = String(rest[..<space])
                let value = String(rest[space...]).trimmingCharacters(in: .whitespaces)
                if key.hasPrefix("argument"), let index = Int(key.dropFirst("argument".count)), index >= 1 {
                    if let argument = parseArgument(value, index: index) {
                        arguments.append((index, argument))
                    }
                } else {
                    fields[key] = value
                }
            }
        }
        arguments.sort { $0.0 < $1.0 }

        let title = fields["title"].flatMap { $0.isEmpty ? nil : $0 } ?? url.deletingPathExtension().lastPathComponent
        var interpreter: [String]?
        if !isExecutable, first.hasPrefix("#!") {
            let words = first.dropFirst(2).split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            interpreter = words.isEmpty ? nil : words
        }
        return ThunderstormScriptCommand(
            url: url,
            title: title,
            mode: ThunderstormScriptCommand.Mode(rawValue: fields["mode"] ?? "") ?? .compact,
            icon: fields["icon"].flatMap { $0.isEmpty ? nil : $0 },
            iconDark: fields["iconDark"].flatMap { $0.isEmpty ? nil : $0 },
            packageName: fields["packageName"].flatMap { $0.isEmpty ? nil : $0 },
            description: fields["description"].flatMap { $0.isEmpty ? nil : $0 },
            author: fields["author"].flatMap { $0.isEmpty ? nil : $0 },
            arguments: arguments.prefix(3).map { $0.1 },
            needsConfirmation: (fields["needsConfirmation"] ?? "").lowercased() == "true",
            currentDirectoryPath: fields["currentDirectoryPath"].flatMap { $0.isEmpty ? nil : $0 },
            refreshInterval: fields["refreshTime"].flatMap(refreshInterval(from:)),
            interpreter: interpreter
        )
    }

    /// `{ "type": "text", "placeholder": "Name", "optional": true,
    /// "percentEncoded": true }`, or a dropdown with `"data"`.
    nonisolated private static func parseArgument(_ json: String, index: Int) -> ThunderstormScriptCommand.Argument? {
        let parsed = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        let placeholder = parsed?["placeholder"] as? String ?? "Argument \(index)"
        let type = (parsed?["type"] as? String ?? "text").lowercased()
        let kind: ThunderstormScriptCommand.Argument.Kind
        switch type {
        case "password":
            kind = .password
        case "dropdown":
            let data = parsed?["data"] as? [[String: Any]] ?? []
            let options = data.compactMap { item -> ThunderstormScriptCommand.Argument.Option? in
                let value = (item["value"] as? String) ?? (item["value"]).map { "\($0)" } ?? (item["title"] as? String)
                let title = (item["title"] as? String) ?? value
                guard let value, let title else { return nil }
                return ThunderstormScriptCommand.Argument.Option(title: title, value: value)
            }
            kind = options.isEmpty ? .text : .dropdown(options)
        default:
            kind = (parsed?["secure"] as? Bool) == true ? .password : .text
        }
        return ThunderstormScriptCommand.Argument(
            kind: kind,
            placeholder: placeholder,
            isOptional: parsed?["optional"] as? Bool ?? false,
            isPercentEncoded: parsed?["percentEncoded"] as? Bool ?? false
        )
    }

    /// "10s", "1m", "12h", "1d" in seconds; never under ten seconds.
    nonisolated static func refreshInterval(from text: String) -> TimeInterval? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard let unit = trimmed.last, let amount = Double(trimmed.dropLast()), amount > 0 else { return nil }
        let seconds: Double
        switch unit {
        case "s": seconds = amount
        case "m": seconds = amount * 60
        case "h": seconds = amount * 3_600
        case "d": seconds = amount * 86_400
        default: return nil
        }
        guard seconds.isFinite, Int(exactly: seconds.rounded(.towardZero)) != nil else { return nil }
        return max(10, seconds)
    }
}

// MARK: - Running a script

@MainActor
enum ThunderstormScriptRunner {
    /// Runs `script` with `arguments` (in its arguments' order), the way
    /// its mode asks: after a glass dialog when it needs confirming, in its
    /// working folder, which must exist.
    static func run(_ script: ThunderstormScriptCommand, arguments: [String]) {
        guard script.needsConfirmation else {
            start(script, arguments: arguments, announces: true)
            return
        }
        Task { @MainActor in
            let detail = String(localized: "This script asks to be confirmed before it runs.")
                + "\n" + (script.url.path as NSString).abbreviatingWithTildeInPath
            guard await ThunderstormCommandRunner.confirm(title: script.title, detail: detail) else { return }
            ThunderstormScriptRunner.start(script, arguments: arguments, announces: true)
        }
    }

    /// An inline script's scheduled refresh: no dialog, no pill, its row's
    /// subtitle only.
    static func refreshInline(_ script: ThunderstormScriptCommand) {
        let folder = script.workingDirectory
        guard FileManager.default.fileExists(atPath: folder.path) else {
            ThunderstormCommandActivity.shared.setInlineOutput(String(localized: "Working folder not found"), for: script.id)
            return
        }
        ThunderstormCommandRunner.launch(invocation(for: script, arguments: [], presentation: .inline(announces: false), isBackground: true))
    }

    private static func start(_ script: ThunderstormScriptCommand, arguments: [String], announces: Bool) {
        guard ThunderstormCommandRunner.checkWorkingFolder(script.workingDirectory, title: script.title) else { return }
        let presentation: ThunderstormCommandPresentation
        switch script.mode {
        case .fullOutput: presentation = .outputWindow
        case .compact, .silent: presentation = .lastLine(confirmsSuccess: false)
        case .inline: presentation = .inline(announces: announces)
        }
        ThunderstormCommandRunner.launch(invocation(for: script, arguments: arguments, presentation: presentation, isBackground: false))
    }

    static func invocation(
        for script: ThunderstormScriptCommand,
        arguments: [String],
        presentation: ThunderstormCommandPresentation,
        isBackground: Bool
    ) -> ThunderstormCommandInvocation {
        var values = Array(arguments.prefix(script.arguments.count))
        while values.count < script.arguments.count { values.append("") }
        for (index, argument) in script.arguments.enumerated() where argument.isPercentEncoded {
            values[index] = values[index].addingPercentEncoding(withAllowedCharacters: unreserved) ?? values[index]
        }
        // The script itself is `$0`; its values follow as `$1`, `$2`, `$3`.
        let body: String
        if let interpreter = script.interpreter {
            body = "exec " + interpreter.map(ThunderstormShell.quoted).joined(separator: " ") + " \"$0\" \"$@\""
        } else {
            body = "exec \"$0\" \"$@\""
        }
        return ThunderstormCommandInvocation(
            commandID: script.id,
            title: script.title,
            displayCommand: script.url.lastPathComponent,
            symbolName: script.symbolName,
            body: body,
            positional: [script.url.path] + values,
            workingDirectory: script.workingDirectory,
            presentation: presentation,
            isBackground: isBackground
        )
    }

    /// RFC 3986's unreserved characters, the ones a percent-encoded value keeps.
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )
}

// MARK: - Inline scripts on a schedule

/// Inline scripts whose schedule is switched on (Settings, per script) run
/// every `refreshTime` and show their first line on their row. Nothing is
/// scheduled, and no task waits, while none is switched on.
@MainActor
final class ThunderstormInlineScripts: ObservableObject {
    static let shared = ThunderstormInlineScripts()

    static let enabledKey = "thunderstormInlineScriptRefresh"

    @Published private(set) var enabledIDs: Set<String>
    private var loop: Task<Void, Never>?
    private var lastRun: [String: Date] = [:]
    private var observers: [NSObjectProtocol] = []

    private init() {
        enabledIDs = Set(UserDefaults.standard.stringArray(forKey: Self.enabledKey) ?? [])
        // Thunderstorm turned off, or the license gate closing, ends the
        // schedule at its next turn (`scheduled()`). Turned on or opened
        // again, nothing else started it before the scripts folder changed,
        // so scheduled scripts stayed still for the rest of the session.
        for name in [Notification.Name.extensionStateChanged, .licensedFeatureGateDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                withMainThreadIsolation { ThunderstormInlineScripts.shared.reschedule() }
            })
        }
    }

    func isEnabled(_ script: ThunderstormScriptCommand) -> Bool {
        enabledIDs.contains(script.id)
    }

    /// Whether `script` can refresh on its own: inline, with a schedule, no
    /// required values and no confirmation to ask.
    nonisolated static func canSchedule(_ script: ThunderstormScriptCommand) -> Bool {
        script.mode == .inline && script.refreshInterval != nil && script.requiredArguments == 0 && !script.needsConfirmation
    }

    func setEnabled(_ enabled: Bool, for script: ThunderstormScriptCommand) {
        if enabled { enabledIDs.insert(script.id) } else { enabledIDs.remove(script.id) }
        UserDefaults.standard.set(Array(enabledIDs).sorted(), forKey: Self.enabledKey)
        if enabled {
            lastRun[script.id] = nil
        } else {
            ThunderstormCommandActivity.shared.setInlineOutput(nil, for: script.id)
        }
        reschedule()
    }

    /// Starts, restarts or ends the schedule after anything it depends on
    /// changed (a switch, the scripts folder).
    func reschedule() {
        loop?.cancel()
        loop = nil
        guard !scheduled().isEmpty else { return }
        loop = Task { @MainActor [weak self] in
            await self?.runSchedule()
        }
    }

    private func scheduled() -> [ThunderstormScriptCommand] {
        guard !enabledIDs.isEmpty, ThunderstormWindowController.isOn else { return [] }
        return ThunderstormScriptCommandProvider.shared.scripts.filter {
            enabledIDs.contains($0.id) && Self.canSchedule($0)
        }
    }

    private func runSchedule() async {
        while !Task.isCancelled {
            let scripts = scheduled()
            guard !scripts.isEmpty else { return }
            let now = Date()
            var wake = now.addingTimeInterval(3_600)
            for script in scripts {
                guard let interval = script.refreshInterval else { continue }
                let due = (lastRun[script.id] ?? .distantPast).addingTimeInterval(interval)
                if due <= now {
                    if !ThunderstormCommandActivity.shared.isRunning(commandID: script.id) {
                        lastRun[script.id] = now
                        ThunderstormScriptRunner.refreshInline(script)
                    }
                    wake = min(wake, now.addingTimeInterval(interval))
                } else {
                    wake = min(wake, due)
                }
            }
            let delay = max(1, wake.timeIntervalSinceNow)
            try? await Task.sleep(for: .seconds(delay))
        }
    }
}

// MARK: - Importing scripts

/// "Import Raycast Scripts": copies a chosen folder of script commands into
/// the scripts folder, following symbolic links so the copy stands alone.
@MainActor
enum ThunderstormScriptImport {
    static func chooseAndImport() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Import")
        panel.message = String(localized: "Choose a folder of script commands to copy into Vela.")
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                await ThunderstormScriptImport.importFolder(url)
            }
        }
    }

    static func importFolder(_ source: URL) async {
        let destinationRoot = ThunderstormScriptCommandProvider.shared.folder.standardizedFileURL
        let resolvedSource = source.resolvingSymlinksInPath().standardizedFileURL
        if resolvedSource.path == destinationRoot.path || resolvedSource.path.hasPrefix(destinationRoot.path + "/") {
            ThunderstormStatus.neutral(String(localized: "Those scripts are already in your scripts folder."))
            return
        }
        let result = await Task.detached(priority: .userInitiated) {
            ThunderstormScriptImport.copyScripts(from: resolvedSource, into: destinationRoot)
        }.value
        ThunderstormScriptCommandProvider.shared.rescan()
        switch result {
        case .copied(let count):
            ThunderstormStatus.success(String(localized: "Imported \(count) scripts."))
        case .noScripts:
            ThunderstormStatus.neutral(String(localized: "No script commands in that folder."))
        case .failed(let reason):
            ThunderstormStatus.failure(reason)
        }
    }

    enum Result: Sendable {
        case copied(Int)
        case noScripts
        case failed(String)
    }

    /// Copies `source` as a new folder in `root`, keeping its layout (so
    /// icons beside the scripts keep working), following links, leaving out
    /// hidden files. A copy with no scripts in it is taken away again.
    nonisolated static func copyScripts(from source: URL, into root: URL) -> Result {
        let fileManager = FileManager.default
        var destination = root.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        var suffix = 2
        while fileManager.fileExists(atPath: destination.path) {
            destination = root.appendingPathComponent("\(source.lastPathComponent) \(suffix)", isDirectory: true)
            suffix += 1
        }
        do {
            try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        } catch {
            return .failed(error.localizedDescription)
        }

        var visited = Set<String>()
        var copiedFiles = 0
        var scripts = 0
        func copy(_ directory: URL, to target: URL, depth: Int) {
            let resolved = directory.resolvingSymlinksInPath().path
            guard depth <= 8, copiedFiles < 5_000, visited.insert(resolved).inserted,
                  let entries = try? fileManager.contentsOfDirectory(
                      at: directory,
                      includingPropertiesForKeys: nil,
                      options: [.skipsHiddenFiles]
                  ) else { return }
            for entry in entries where copiedFiles < 5_000 {
                let real = entry.resolvingSymlinksInPath()
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: real.path, isDirectory: &isDirectory) else { continue }
                let name = entry.lastPathComponent
                let destinationEntry = target.appendingPathComponent(name, isDirectory: isDirectory.boolValue)
                if isDirectory.boolValue {
                    guard name != "node_modules" else { continue }
                    try? fileManager.createDirectory(at: destinationEntry, withIntermediateDirectories: true)
                    copy(real, to: destinationEntry, depth: depth + 1)
                } else if (try? fileManager.copyItem(at: real, to: destinationEntry)) != nil {
                    copiedFiles += 1
                    if ThunderstormScriptCommandProvider.parse(destinationEntry) != nil { scripts += 1 }
                }
            }
        }
        copy(source, to: destination, depth: 0)

        guard scripts > 0 else {
            // Only what this import just made, and to the Trash.
            try? fileManager.trashItem(at: destination, resultingItemURL: nil)
            return .noScripts
        }
        return .copied(scripts)
    }
}
