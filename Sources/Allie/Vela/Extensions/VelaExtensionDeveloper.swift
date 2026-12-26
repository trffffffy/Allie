import DroppyKit
//
//  ThunderstormExtensionDeveloper.swift
//  Droppy
//
//  Developer mode for extensions, behind its switch on the Extensions page:
//
//  - "Add Extension Folder…": a built extension (its compiled command
//    scripts beside `package.json`) runs from where it is; a source folder
//    (`src/<command>.tsx`) is built first. Either way the folder is watched
//    (FSEvents, nothing polls) and a change reloads it (a source folder is
//    built again), so the next run of a command runs the new code.
//  - Source registries: a Git repository of extension sources, cloned once
//    and pulled on request. Each extension in it installs by building it.
//
//  Building uses the package manager the project's lockfile names (npm,
//  pnpm, Yarn or Bun, as installed on the Mac), always with install scripts
//  skipped, then bundles each command with esbuild (installed once into the
//  runtime, scripts skipped too). Everything happens in a staging folder:
//  only a build that finished replaces what was installed, so a failed one
//  leaves nothing half-installed, and a staging folder left by an
//  interrupted build is listed on the page for cleaning up.
//

import AppKit
import Combine
import CoreServices
import CryptoKit
import Foundation
import OSLog

@MainActor
final class ThunderstormExtensionDeveloper: ObservableObject {
    static let shared = ThunderstormExtensionDeveloper()

    struct LinkedFolder: Codable, Identifiable, Hashable {
        var id: String { path }
        let path: String
        /// Built from source into `Builds/`, rather than run as it is.
        var isSource: Bool
    }

    struct Registry: Codable, Identifiable, Hashable {
        let id: String
        let url: String
        var lastUpdated: Date?
    }

    struct RegistryExtension: Identifiable, Hashable {
        let id: String
        let folder: URL
        let name: String
        let title: String
        let summary: String?
    }

    enum BuildState: Equatable {
        case building
        case failed(String)
    }

    private struct StoredFile: Codable {
        var folders: [LinkedFolder] = []
        var registries: [Registry] = []
    }

    @Published private(set) var folders: [LinkedFolder] = []
    @Published private(set) var registries: [Registry] = []
    @Published private(set) var registryExtensions: [String: [RegistryExtension]] = [:]
    /// By linked folder path, or by registry extension id.
    @Published private(set) var buildStates: [String: BuildState] = [:]
    @Published private(set) var registryStates: [String: BuildState] = [:]
    /// Staging folders an interrupted build left behind.
    @Published private(set) var leftovers: [URL] = []

    private static let file = ThunderstormJSONFile<StoredFile>(name: "ExtensionDeveloper.json")
    /// esbuild, pinned: the bundler a source build uses.
    private static let esbuildVersion = "0.24.2"
    /// The linked folders' file events, while developer mode is on.
    private var eventStream: FSEventStreamRef?
    /// The folders `eventStream` watches.
    private var watchedPaths: [String] = []
    /// A check is reading the folders now; events meanwhile ask for one
    /// more afterwards instead of a second check at once.
    private var isChecking = false
    private var needsAnotherCheck = false
    private var signatures: [String: Double] = [:]
    private var activeBuilds = 0
    private var observers: [NSObjectProtocol] = []
    private let log = Logger(subsystem: "app.getdroppy.Droppy", category: "thunderstorm-extensions")

    private init() {
        let stored = Self.file.load() ?? StoredFile()
        folders = stored.folders
        registries = stored.registries
    }

    // MARK: - Places

    nonisolated static var buildsDirectory: URL {
        ThunderstormExtensionRuntime.baseDirectory.appendingPathComponent("Builds", isDirectory: true)
    }

    nonisolated static var stagingDirectory: URL {
        ThunderstormExtensionRuntime.baseDirectory.appendingPathComponent("Staging", isDirectory: true)
    }

    nonisolated static var registriesDirectory: URL {
        ThunderstormExtensionRuntime.baseDirectory.appendingPathComponent("Registries", isDirectory: true)
    }

    nonisolated static var buildToolsDirectory: URL {
        ThunderstormExtensionRuntime.runtimeDirectory.appendingPathComponent("build-tools", isDirectory: true)
    }

    // MARK: - Lifecycle

    /// From `ThunderstormBootstrap`: watches the linked folders while
    /// developer mode is on.
    func start() {
        guard observers.isEmpty else { return }
        observers.append(NotificationCenter.default.addObserver(
            forName: ThunderstormExtensionConfiguration.didChange,
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation { ThunderstormExtensionDeveloper.shared.updateWatching() }
        })
        updateWatching()
    }

    /// Watches the linked folders with FSEvents while developer mode is on
    /// and there are folders, coalesced to a second; nothing runs while
    /// nothing changes. Follows the folder list as it changes.
    private func updateWatching() {
        let paths = ThunderstormExtensionConfiguration.shared.isDeveloperMode ? folders.map(\.path) : []
        guard paths != watchedPaths else { return }
        stopWatching()
        watchedPaths = paths
        guard !paths.isEmpty else { return }
        eventStream = Self.makeEventStream(paths: paths)
        // One check now: it notes where each folder stands, so the first
        // save after this counts as a change, and it rebuilds a folder that
        // changed while developer mode was off.
        foldersChanged()
    }

    private func stopWatching() {
        if let stream = eventStream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        eventStream = nil
        watchedPaths = []
    }

    /// The stream, built away from the main actor's isolation: FSEvents
    /// calls it back on the main queue, where it hops in through
    /// `withMainThreadIsolation`. Changes that only touch what a build or an
    /// install writes (`node_modules`, `.git`, `dist`) are left out.
    nonisolated private static func makeEventStream(paths: [String]) -> FSEventStreamRef? {
        let callback: FSEventStreamCallback = { _, _, eventCount, eventPaths, _, _ in
            let pathPointers = UnsafeRawPointer(eventPaths).assumingMemoryBound(to: UnsafePointer<CChar>?.self)
            let ignored: Set<String> = ["node_modules", ".git", "dist", ".build"]
            var matters = false
            for index in 0..<eventCount {
                guard let pointer = pathPointers[index] else { continue }
                let components = String(cString: pointer).split(separator: "/")
                if !components.contains(where: { ignored.contains(String($0)) }) {
                    matters = true
                    break
                }
            }
            guard matters else { return }
            withMainThreadIsolation { ThunderstormExtensionDeveloper.shared.foldersChanged() }
        }
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            nil,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            1.0,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)
        ) else { return nil }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        return stream
    }

    /// FSEvents saw a change: one check, never two at once.
    private func foldersChanged() {
        guard !isChecking else {
            needsAnotherCheck = true
            return
        }
        checkForChanges()
    }

    // MARK: - Linked folders

    /// The linked folders as installed extensions, while developer mode is
    /// on. Read from disk, so the store can ask before anything else is set
    /// up.
    static func linkedExtensions() -> [ThunderstormInstalledExtension] {
        guard UserDefaults.standard.bool(forKey: ThunderstormExtensionConfiguration.developerModeKey) else { return [] }
        let decoder = JSONDecoder()
        return (file.load()?.folders ?? []).compactMap { folder -> ThunderstormInstalledExtension? in
            let source = URL(fileURLWithPath: folder.path, isDirectory: true)
            guard let manifest = manifest(in: source, decoder: decoder) else { return nil }
            let id = "dev." + manifest.name
            let directory = folder.isSource ? buildsDirectory.appendingPathComponent(id, isDirectory: true) : source
            guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("package.json").path) else { return nil }
            let built = folder.isSource ? (self.manifest(in: directory, decoder: decoder) ?? manifest) : manifest
            var installedExtension = ThunderstormInstalledExtension(id: id, directory: directory, manifest: built, listing: nil)
            installedExtension.isDevelopment = true
            installedExtension.sourceFolder = source
            return installedExtension
        }
    }

    nonisolated private static func manifest(in folder: URL, decoder: JSONDecoder = JSONDecoder()) -> ThunderstormExtensionManifest? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("package.json")) else { return nil }
        return try? decoder.decode(ThunderstormExtensionManifest.self, from: data)
    }

    /// Whether every command's compiled script sits beside `package.json`.
    nonisolated private static func isBuilt(_ folder: URL, _ manifest: ThunderstormExtensionManifest) -> Bool {
        !manifest.commands.isEmpty && manifest.commands.allSatisfy {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.name + ".js").path)
        }
    }

    /// "Add Extension Folder…".
    func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Add")
        panel.message = String(localized: "Choose an extension's folder: a built one, or its source with package.json.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await add(url) }
    }

    private func add(_ url: URL) async {
        guard let manifest = Self.manifest(in: url), !manifest.commands.isEmpty else {
            await DroppyNativeAlert.showError(
                title: String(localized: "Not an extension folder"),
                message: String(localized: "The folder needs a package.json that lists the extension's commands.")
            )
            return
        }
        let isSource = !Self.isBuilt(url, manifest)
        if isSource, !FileManager.default.fileExists(atPath: url.appendingPathComponent("src").path) {
            await DroppyNativeAlert.showError(
                title: String(localized: "Not an extension folder"),
                message: String(localized: "The folder has neither the commands' compiled scripts nor a src folder to build them from.")
            )
            return
        }
        guard !folders.contains(where: { $0.path == url.path }) else { return }
        folders.append(LinkedFolder(path: url.path, isSource: isSource))
        persist()
        updateWatching()
        signatures[url.path] = await Self.signature(of: url)
        if isSource {
            await buildLinked(url)
        } else {
            ThunderstormExtensionStore.shared.reload()
        }
    }

    /// Stops running a linked folder. The folder itself is not touched.
    func unlink(_ installedExtension: ThunderstormInstalledExtension) {
        guard let source = installedExtension.sourceFolder else { return }
        unlink(path: source.path)
    }

    func unlink(path: String) {
        guard let folder = folders.first(where: { $0.path == path }) else { return }
        forgetEntries(ofLinkedFolderAt: path)
        folders.removeAll { $0.path == path }
        signatures[path] = nil
        buildStates[path] = nil
        if folder.isSource, let manifest = Self.manifest(in: URL(fileURLWithPath: path)) {
            try? FileManager.default.removeItem(at: Self.buildsDirectory.appendingPathComponent("dev." + manifest.name))
        }
        persist()
        updateWatching()
        ThunderstormExtensionStore.shared.reload()
    }

    /// A linked folder's commands lose their aliases, hotkeys, favourites,
    /// hidden states and learned ranking when the folder is unlinked. The
    /// entry store keeps them while developer mode is off or the folder
    /// cannot be read (`ThunderstormEntryStore.pruneRemovedLibraryEntries`),
    /// so unlinking is where they go. Read before the link and its build are.
    private func forgetEntries(ofLinkedFolderAt path: String) {
        let extensionID: String
        let commandNames: [String]
        if let linked = ThunderstormExtensionStore.shared.installed.first(where: {
            $0.isDevelopment && $0.sourceFolder?.path == path
        }) {
            extensionID = linked.id
            commandNames = linked.manifest.commands.map(\.name)
        } else if let manifest = Self.manifest(in: URL(fileURLWithPath: path, isDirectory: true)) {
            extensionID = "dev." + manifest.name
            commandNames = manifest.commands.map(\.name)
        } else {
            return
        }
        for name in commandNames {
            let entryID = ThunderstormEntryID.command("extension:" + extensionID + "/" + name)
            ThunderstormEntryStore.shared.forget(entryID)
            ThunderstormUsageStore.shared.forget(identifiers: [entryID])
        }
    }

    /// Builds a linked source folder into `Builds/`.
    func buildLinked(_ url: URL) async {
        guard let manifest = Self.manifest(in: url) else { return }
        buildStates[url.path] = .building
        do {
            try await build(source: url, into: Self.buildsDirectory.appendingPathComponent("dev." + manifest.name, isDirectory: true))
            buildStates[url.path] = nil
            ThunderstormExtensionStore.shared.reload()
        } catch {
            buildStates[url.path] = .failed(Self.message(error))
        }
    }

    /// A linked folder changed: a built one reloads, a source one builds.
    private func checkForChanges() {
        isChecking = true
        let current = folders
        Task { @MainActor in
            for folder in current {
                let url = URL(fileURLWithPath: folder.path)
                let signature = await Self.signature(of: url)
                guard ThunderstormExtensionConfiguration.shared.isDeveloperMode,
                      self.folders.contains(folder) else { continue }
                guard let previous = self.signatures[folder.path] else {
                    self.signatures[folder.path] = signature
                    continue
                }
                guard signature != previous else { continue }
                self.signatures[folder.path] = signature
                if folder.isSource {
                    guard self.buildStates[folder.path] != .building else { continue }
                    await self.buildLinked(url)
                } else {
                    ThunderstormExtensionStore.shared.reload()
                }
            }
            self.isChecking = false
            if self.needsAnotherCheck {
                self.needsAnotherCheck = false
                if ThunderstormExtensionConfiguration.shared.isDeveloperMode, !self.folders.isEmpty {
                    self.checkForChanges()
                }
            }
        }
    }

    /// The newest modification under a folder, leaving out what a build or
    /// an install writes.
    nonisolated private static func signature(of folder: URL) async -> Double {
        await Task.detached(priority: .utility) {
            var newest = 0.0
            let skipped: Set<String> = ["node_modules", ".git", "dist", ".build"]
            guard let enumerator = FileManager.default.enumerator(
                at: folder,
                includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return newest }
            var count = 0
            while let item = enumerator.nextObject() as? URL, count < 4000 {
                count += 1
                let values = try? item.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
                if values?.isDirectory == true, skipped.contains(item.lastPathComponent) {
                    enumerator.skipDescendants()
                    continue
                }
                newest = max(newest, values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
            }
            return newest
        }.value
    }

    // MARK: - Source registries

    /// Adds a Git repository of extension sources and lists what it holds.
    func addRegistry(_ address: String) async {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let scheme = URL(string: trimmed)?.scheme?.lowercased() ?? ""
        guard trimmed.hasPrefix("git@") || ["https", "http", "ssh", "git"].contains(scheme) else {
            await DroppyNativeAlert.showError(
                title: String(localized: "Not a repository address"),
                message: String(localized: "Enter the address of a Git repository, such as https://github.com/owner/extensions.")
            )
            return
        }
        let id = Self.hash(trimmed)
        guard !registries.contains(where: { $0.id == id }) else { return }
        registries.append(Registry(id: id, url: trimmed, lastUpdated: nil))
        persist()
        await updateRegistry(id)
    }

    func removeRegistry(_ id: String) {
        registries.removeAll { $0.id == id }
        registryExtensions[id] = nil
        registryStates[id] = nil
        try? FileManager.default.removeItem(at: Self.registriesDirectory.appendingPathComponent(id))
        persist()
    }

    /// Clones the registry, or pulls it, then lists its extensions.
    func updateRegistry(_ id: String) async {
        guard let index = registries.firstIndex(where: { $0.id == id }) else { return }
        let registry = registries[index]
        let folder = Self.registriesDirectory.appendingPathComponent(id, isDirectory: true)
        registryStates[id] = .building
        do {
            guard try await Self.hasGit() else {
                throw DeveloperError(message: String(localized: "Source registries need Git, which comes with Apple's Command Line Tools (xcode-select --install)."))
            }
            try FileManager.default.createDirectory(at: Self.registriesDirectory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path) {
                _ = try await Self.run(URL(fileURLWithPath: "/usr/bin/git"), ["-C", folder.path, "pull", "--ff-only"], timeout: 300)
            } else {
                try? FileManager.default.removeItem(at: folder)
                _ = try await Self.run(URL(fileURLWithPath: "/usr/bin/git"), ["clone", "--depth", "1", registry.url, folder.path], timeout: 600)
            }
            if let current = registries.firstIndex(where: { $0.id == id }) {
                registries[current].lastUpdated = Date()
                persist()
            }
            registryExtensions[id] = Self.extensions(in: folder)
            registryStates[id] = nil
        } catch {
            registryStates[id] = .failed(Self.message(error))
        }
    }

    /// Lists the registries' extensions from what was cloned already.
    func loadRegistryListings() {
        for registry in registries where registryExtensions[registry.id] == nil {
            let folder = Self.registriesDirectory.appendingPathComponent(registry.id, isDirectory: true)
            if FileManager.default.fileExists(atPath: folder.path) {
                registryExtensions[registry.id] = Self.extensions(in: folder)
            }
        }
        refreshLeftovers()
    }

    /// Extension folders in a repository: at its root, one level down, and
    /// under `extensions/`.
    nonisolated private static func extensions(in repository: URL) -> [RegistryExtension] {
        var candidates = [repository]
        for parent in [repository, repository.appendingPathComponent("extensions", isDirectory: true)] {
            let children = (try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            candidates += children.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        }
        var seen = Set<String>()
        return candidates.compactMap { folder -> RegistryExtension? in
            guard !seen.contains(folder.path), let manifest = manifest(in: folder), !manifest.commands.isEmpty else { return nil }
            seen.insert(folder.path)
            return RegistryExtension(
                id: folder.path,
                folder: folder,
                name: manifest.name,
                title: manifest.title ?? manifest.name,
                summary: manifest.description
            )
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Builds a registry's extension and installs it like any other.
    func install(_ registryExtension: RegistryExtension) async {
        registryStates[registryExtension.id] = .building
        do {
            if !ThunderstormExtensionRuntime.shared.isReady {
                await ThunderstormExtensionRuntime.shared.install()
                guard ThunderstormExtensionRuntime.shared.isReady else {
                    throw DeveloperError(message: String(localized: "The extension runtime could not be installed."))
                }
            }
            guard let data = try? Data(contentsOf: registryExtension.folder.appendingPathComponent("package.json")),
                  let package = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw DeveloperError(message: String(localized: "The folder needs a package.json that lists the extension's commands."))
            }
            let owner = (package["owner"] as? String) ?? (package["author"] as? String) ?? "source"
            let destination = ThunderstormExtensionStore.installedDirectory
                .appendingPathComponent(owner + "." + registryExtension.name, isDirectory: true)
            try await build(source: registryExtension.folder, into: destination) { output in
                try? Data(registryExtension.folder.path.utf8)
                    .write(to: output.appendingPathComponent(ThunderstormExtensionStore.sourceMarkerName))
            }
            registryStates[registryExtension.id] = nil
            ThunderstormExtensionStore.shared.reload()
        } catch {
            registryStates[registryExtension.id] = .failed(Self.message(error))
        }
    }

    // MARK: - Leftovers

    func refreshLeftovers() {
        guard activeBuilds == 0 else { return }
        leftovers = ((try? FileManager.default.contentsOfDirectory(
            at: Self.stagingDirectory,
            includingPropertiesForKeys: nil
        )) ?? []).filter { !$0.lastPathComponent.hasPrefix(".") }
    }

    /// Moves what interrupted builds left to the Trash, after asking.
    func cleanUpLeftovers() async {
        refreshLeftovers()
        guard !leftovers.isEmpty else { return }
        let accepted = await DroppyNativeAlert.confirm(
            title: String(localized: "Move leftover build folders to the Trash?"),
            message: String(localized: "They are what interrupted extension builds left behind. Nothing installed uses them."),
            actionButtonTitle: String(localized: "Move to Trash")
        )
        guard accepted else { return }
        for folder in leftovers {
            try? FileManager.default.trashItem(at: folder, resultingItemURL: nil)
        }
        refreshLeftovers()
    }

    // MARK: - Building

    struct DeveloperError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func message(_ error: Error) -> String {
        (error as? DeveloperError)?.message ?? error.localizedDescription
    }

    /// Builds the extension in `source` and, once the build finished, puts
    /// it at `destination` in place of whatever was there. `finish` adds to
    /// the output before it moves.
    private func build(source: URL, into destination: URL, finish: (@Sendable (URL) -> Void)? = nil) async throws {
        activeBuilds += 1
        let runtime = ThunderstormExtensionRuntime.shared
        guard runtime.isReady, let node = runtime.nodeURL else {
            activeBuilds -= 1
            refreshLeftovers()
            throw DeveloperError(message: String(localized: "Install the extension runtime first."))
        }
        let staging = Self.stagingDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try await buildStaged(source: source, into: destination, staging: staging, node: node, finish: finish)
        } catch {
            await Self.removeAwayFromMain(staging)
            activeBuilds -= 1
            refreshLeftovers()
            throw error
        }
        // The staging folder can hold a whole fresh `node_modules`: tens of
        // thousands of files, removed away from the main thread.
        await Self.removeAwayFromMain(staging)
        activeBuilds -= 1
        refreshLeftovers()
        log.notice("Built extension from \(source.path, privacy: .public)")
    }

    /// Runs blocking file work (copies, moves, removals of whole folders)
    /// away from the main thread.
    nonisolated private static func fileWork<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated, operation: body).value
    }

    nonisolated private static func removeAwayFromMain(_ folder: URL) async {
        _ = try? await fileWork { try FileManager.default.removeItem(at: folder) }
    }

    private func buildStaged(
        source: URL,
        into destination: URL,
        staging: URL,
        node: URL,
        finish: (@Sendable (URL) -> Void)?
    ) async throws {
        let work = staging.appendingPathComponent("work", isDirectory: true)
        let output = staging.appendingPathComponent("out", isDirectory: true)

        // The source, without its dependencies and history.
        try await Self.fileWork {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
            for item in try fileManager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
            where ![".git", "node_modules", "dist"].contains(item.lastPathComponent) {
                try fileManager.copyItem(at: item, to: work.appendingPathComponent(item.lastPathComponent))
            }
        }

        let fileManager = FileManager.default
        let environment = Self.buildEnvironment(node: node)
        let sourceModules = source.appendingPathComponent("node_modules", isDirectory: true)
        if fileManager.fileExists(atPath: sourceModules.path) {
            // A developer's own install is used as it is.
            try fileManager.createSymbolicLink(at: work.appendingPathComponent("node_modules"), withDestinationURL: sourceModules)
        } else if fileManager.fileExists(atPath: work.appendingPathComponent("package.json").path) {
            let manager = try Self.packageManager(for: work, node: node)
            _ = try await Self.run(manager.executable, manager.installArguments, in: work, environment: environment, timeout: 900)
        }

        let esbuild = try await installEsbuild(node: node, environment: environment)
        let script = staging.appendingPathComponent("build.js")
        try Data(Self.buildScript.utf8).write(to: script)
        var buildEnvironment = environment
        buildEnvironment["DROPPY_ESBUILD"] = esbuild.path
        buildEnvironment["DROPPY_WORK"] = work.path
        buildEnvironment["DROPPY_OUT"] = output.path
        _ = try await Self.run(node, [script.path], in: work, environment: buildEnvironment, timeout: 600)

        guard fileManager.fileExists(atPath: output.appendingPathComponent("package.json").path) else {
            throw DeveloperError(message: String(localized: "The build finished without an extension to install."))
        }

        // Swap: the old copy out of the way, the new one in; the old one
        // goes with the staging folder.
        try await Self.fileWork {
            finish?(output)
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let previous = staging.appendingPathComponent("previous", isDirectory: true)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.moveItem(at: destination, to: previous)
            }
            do {
                try fileManager.moveItem(at: output, to: destination)
            } catch {
                if fileManager.fileExists(atPath: previous.path) {
                    try? fileManager.moveItem(at: previous, to: destination)
                }
                throw error
            }
        }
    }

    /// esbuild in the runtime's build tools, installed once with scripts
    /// skipped. Returns the module to require.
    private func installEsbuild(node: URL, environment: [String: String]) async throws -> URL {
        let tools = Self.buildToolsDirectory
        let module = tools.appendingPathComponent("node_modules/esbuild", isDirectory: true)
        if FileManager.default.fileExists(atPath: module.appendingPathComponent("package.json").path) { return module }
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        try Data(#"{"private":true}"#.utf8).write(to: tools.appendingPathComponent("package.json"))
        guard let npm = Self.findTool("npm", node: node) else {
            throw DeveloperError(message: String(localized: "Building from source needs npm, which comes with Node.js."))
        }
        _ = try await Self.run(
            npm,
            ["install", "--ignore-scripts", "--no-audit", "--no-fund", "--prefix", tools.path, "esbuild@\(Self.esbuildVersion)"],
            in: tools,
            environment: environment,
            timeout: 600
        )
        guard FileManager.default.fileExists(atPath: module.appendingPathComponent("package.json").path) else {
            throw DeveloperError(message: String(localized: "esbuild could not be installed."))
        }
        return module
    }

    private struct PackageManager {
        let executable: URL
        let installArguments: [String]
    }

    /// The package manager the project's lockfile names, else npm.
    private static func packageManager(for folder: URL, node: URL) throws -> PackageManager {
        let has = { (name: String) in FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) }
        let wanted: (tool: String, arguments: [String])
        if has("pnpm-lock.yaml") {
            wanted = ("pnpm", ["install", "--ignore-scripts"])
        } else if has("yarn.lock") {
            // Yarn 2 and later read the same switch from the environment.
            wanted = ("yarn", ["install", "--ignore-scripts"])
        } else if has("bun.lockb") || has("bun.lock") {
            wanted = ("bun", ["install", "--ignore-scripts"])
        } else {
            wanted = ("npm", ["install", "--ignore-scripts", "--no-audit", "--no-fund"])
        }
        if let executable = findTool(wanted.tool, node: node) {
            return PackageManager(executable: executable, installArguments: wanted.arguments)
        }
        if let npm = findTool("npm", node: node) {
            return PackageManager(executable: npm, installArguments: ["install", "--ignore-scripts", "--no-audit", "--no-fund"])
        }
        throw DeveloperError(message: String(localized: "Building from source needs npm, pnpm, Yarn or Bun."))
    }

    private static func findTool(_ name: String, node: URL) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folders = [
            node.deletingLastPathComponent().path,
            "/opt/homebrew/bin", "/usr/local/bin",
            home + "/.bun/bin", home + "/.volta/bin", home + "/Library/pnpm", home + "/.local/bin",
        ]
        for folder in folders {
            let path = folder + "/" + name
            if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    private static func buildEnvironment(node: URL) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let path = [node.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        environment["PATH"] = (path + [environment["PATH"] ?? ""]).joined(separator: ":")
        // No package's install script runs, whichever manager installs it.
        environment["npm_config_ignore_scripts"] = "true"
        environment["YARN_ENABLE_SCRIPTS"] = "false"
        environment["NODE_ENV"] = "production"
        return environment
    }

    private static func hasGit() async throws -> Bool {
        do {
            _ = try await run(URL(fileURLWithPath: "/usr/bin/xcode-select"), ["-p"], timeout: 10)
            return true
        } catch {
            return false
        }
    }

    private static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Bundles each command (`src/<command>.tsx`, `.ts`, `.jsx` or `.js`)
    /// into `<command>.js`, leaving React and the API to the host, and
    /// copies the manifest and the assets beside them.
    private static let buildScript = #"""
"use strict";
const fs = require("fs");
const path = require("path");
const esbuild = require(process.env.DROPPY_ESBUILD);
const work = process.env.DROPPY_WORK;
const out = process.env.DROPPY_OUT;
const pkg = JSON.parse(fs.readFileSync(path.join(work, "package.json"), "utf8"));
(async () => {
  fs.mkdirSync(out, { recursive: true });
  for (const command of pkg.commands || []) {
    const entry = ["tsx", "ts", "jsx", "js"].map((ext) => path.join(work, "src", command.name + "." + ext)).find((file) => fs.existsSync(file));
    if (!entry) throw new Error("No source for the command " + command.name + " (src/" + command.name + ".tsx).");
    await esbuild.build({
      entryPoints: [entry], bundle: true, platform: "node", format: "cjs", target: "node18",
      outfile: path.join(out, command.name + ".js"), absWorkingDir: work, jsx: "automatic", logLevel: "error",
      external: ["@raycast/api", "react", "react/*", "react-dom", "scheduler"],
      loader: { ".png": "dataurl", ".jpg": "dataurl", ".svg": "text", ".node": "copy" },
      define: { "process.env.NODE_ENV": "\"production\"" },
    });
  }
  fs.copyFileSync(path.join(work, "package.json"), path.join(out, "package.json"));
  if (fs.existsSync(path.join(work, "assets"))) fs.cpSync(path.join(work, "assets"), path.join(out, "assets"), { recursive: true });
})().catch((error) => { process.stderr.write(String((error && error.stack) || error) + "\n"); process.exit(1); });
"""#

    // MARK: - Processes

    private final class RunningProcess: @unchecked Sendable {
        let process = Process()
        let pipe = Pipe()
    }

    /// Runs a tool and returns what it printed. Fails with the last lines it
    /// printed when it exits with an error, and stops it after `timeout`.
    @discardableResult
    nonisolated private static func run(
        _ executable: URL,
        _ arguments: [String],
        in directory: URL? = nil,
        environment: [String: String]? = nil,
        timeout: TimeInterval
    ) async throws -> String {
        let running = RunningProcess()
        running.process.executableURL = executable
        running.process.arguments = arguments
        if let directory { running.process.currentDirectoryURL = directory }
        if let environment { running.process.environment = environment }
        running.process.standardOutput = running.pipe
        running.process.standardError = running.pipe
        running.process.standardInput = FileHandle.nullDevice
        return try await withOneShotThrowingContinuation { continuation in
            do {
                try running.process.run()
            } catch {
                continuation.resume(throwing: error)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let data = running.pipe.fileHandleForReading.readDataToEndOfFile()
                running.process.waitUntilExit()
                let text = String(decoding: data, as: UTF8.self)
                if running.process.terminationStatus == 0 {
                    continuation.resume(returning: text)
                } else {
                    let tail = text.split(separator: "\n").suffix(8).joined(separator: "\n")
                    continuation.resume(throwing: DeveloperError(message: tail.isEmpty
                        ? String(localized: "\(executable.lastPathComponent) failed.")
                        : tail))
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                guard !continuation.isResumed else { return }
                if running.process.isRunning { running.process.terminate() }
                continuation.resume(throwing: DeveloperError(message: String(localized: "\(executable.lastPathComponent) took too long and was stopped.")))
            }
        }
    }

    private func persist() {
        Self.file.save(StoredFile(folders: folders, registries: registries))
    }
}
