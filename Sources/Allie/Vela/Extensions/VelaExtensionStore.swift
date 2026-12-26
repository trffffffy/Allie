import AllieKit
//
//  VelaExtensionStore.swift
//  Droppy
//
//  Extensions for Vela: browsing the public extension store,
//  installing an extension's prebuilt bundle, the installed ones and their
//  preferences.
//
//  An installed extension is a folder under `…/Vela/Extensions/
//  Installed/<owner>.<name>` holding the store's bundle (one compiled
//  script per command, `package.json`, `assets/`) and `store.json`, what the
//  store said about it when it was installed. Source maps are dropped on
//  install: they are most of the download and nothing here reads them.
//
//  Folders added in developer mode (`VelaExtensionDeveloper`) are
//  listed beside them and run from where they are.
//

import AppKit
import Combine
import Foundation
import OSLog
import Security

// MARK: - Store listings

struct VelaStoreListing: Identifiable, Codable, Hashable, Sendable {
    struct Person: Codable, Hashable, Sendable {
        let name: String?
        let handle: String?
        let avatar: String?
    }

    struct Icons: Codable, Hashable, Sendable {
        let light: String?
        let dark: String?
    }

    struct Command: Codable, Hashable, Sendable {
        let name: String
        let title: String
        let subtitle: String?
        let description: String?
        let mode: String?
    }

    let id: String
    let name: String
    let title: String
    let description: String?
    let author: Person?
    let owner: Person?
    let icons: Icons?
    let download_url: String?
    let download_count: Int?
    let commands: [Command]?
    let platforms: [String]?
    let updated_at: Double?
    /// The store's categories ("Productivity", "Developer Tools").
    let categories: [String]?
    /// The revision of the extension's source this listing was built from.
    let commit_sha: String?
    /// Where its README, changelog and screenshots live.
    let readme_assets_path: String?
    let source_url: String?
    /// How many screenshots it has (`metadata/<name>-N.png`).
    let metadata_count: Int?

    /// "owner.name", the folder an install lands in and the key of its
    /// preferences.
    var installID: String {
        let handle = owner?.handle ?? author?.handle ?? "unknown"
        return handle + "." + name
    }

    var makerName: String { author?.name ?? author?.handle ?? owner?.name ?? "" }
    var iconURL: URL? { (icons?.dark ?? icons?.light).flatMap(URL.init(string:)) }
    var runsOnMac: Bool { platforms?.contains("macOS") ?? true }

    /// Its screenshots, in the place the public docs ask extensions to keep
    /// them: `metadata/<name>-1.png` and on.
    var screenshotURLs: [URL] {
        guard let base = readme_assets_path, let count = metadata_count, count > 0 else { return [] }
        let folder = base.hasSuffix("/") ? base : base + "/"
        return (1...min(count, 12)).compactMap { URL(string: folder + "metadata/\(name)-\($0).png") }
    }

    /// The extension's changelog, beside its README.
    var changelogURL: URL? {
        guard let base = readme_assets_path else { return nil }
        let folder = base.hasSuffix("/") ? base : base + "/"
        return URL(string: folder + "CHANGELOG.md")
    }

    /// Whether `other` is a newer build of the same extension.
    func isOlder(than other: VelaStoreListing) -> Bool {
        if let mine = commit_sha, let theirs = other.commit_sha {
            return mine != theirs && (other.updated_at ?? 0) >= (updated_at ?? 0)
        }
        return (other.updated_at ?? 0) > (updated_at ?? 0)
    }
}

private struct VelaStorePage: Decodable {
    let data: [VelaStoreListing]
}

// MARK: - Manifests

struct VelaExtensionPreference: Codable, Hashable, Sendable {
    struct Option: Codable, Hashable, Sendable {
        let title: String?
        let value: String?
    }

    let name: String
    let type: String
    let title: String?
    let label: String?
    let description: String?
    let placeholder: String?
    let required: Bool?
    let `default`: VelaJSONValueBox?
    let data: [Option]?

    var displayTitle: String { title ?? label ?? name }
}

/// Decodes any JSON value, for defaults that may be a string, a bool or a
/// number.
struct VelaJSONValueBox: Codable, Hashable, Sendable {
    let value: VelaJSON

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let bool = try? container.decode(Bool.self) { value = .bool(bool) }
        else if let number = try? container.decode(Double.self) { value = .number(number) }
        else if let string = try? container.decode(String.self) { value = .string(string) }
        else { value = .null }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case .bool(let bool): try container.encode(bool)
        case .number(let number): try container.encode(number)
        case .string(let string): try container.encode(string)
        default: try container.encodeNil()
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.value == rhs.value }
    func hash(into hasher: inout Hasher) { hasher.combine(String(describing: value)) }
}

struct VelaExtensionManifest: Codable, Sendable {
    struct Argument: Codable, Hashable, Sendable {
        let name: String
        /// "text", "password" or "dropdown".
        let type: String?
        let placeholder: String?
        let required: Bool?
        /// A dropdown's options.
        let data: [VelaExtensionPreference.Option]?
    }

    struct Command: Codable, Hashable, Sendable {
        let name: String
        let title: String
        let subtitle: String?
        let description: String?
        let mode: String?
        let icon: String?
        let keywords: [String]?
        let arguments: [Argument]?
        let preferences: [VelaExtensionPreference]?
        let disabledByDefault: Bool?
        /// How often a no-view or menu bar command runs in the background:
        /// "90s", "10m", "1h", "1d".
        let interval: String?

        /// `interval` in seconds, never under a minute.
        var intervalSeconds: TimeInterval? {
            guard let interval = interval?.trimmingCharacters(in: .whitespaces).lowercased(),
                  let unit = interval.last,
                  let amount = Double(interval.dropLast()), amount > 0 else { return nil }
            let seconds: Double
            switch unit {
            case "s": seconds = amount
            case "m": seconds = amount * 60
            case "h": seconds = amount * 3600
            case "d": seconds = amount * 86_400
            default: return nil
            }
            return max(seconds, 60)
        }
    }

    let name: String
    let title: String?
    let description: String?
    let icon: String?
    let commands: [Command]
    let preferences: [VelaExtensionPreference]?
}

// MARK: - Installed

struct VelaInstalledExtension: Identifiable, Hashable, Sendable {
    let id: String
    let directory: URL
    let manifest: VelaExtensionManifest
    let listing: VelaStoreListing?
    /// A folder added in developer mode, run from where it is.
    var isDevelopment = false
    /// Where a source install was built from (a registry's folder).
    var sourceFolder: URL?

    var title: String { manifest.title ?? listing?.title ?? manifest.name }
    var assetsDirectory: URL { directory.appendingPathComponent("assets", isDirectory: true) }

    /// The extension's own icon, dark variant first, for a caller with no
    /// appearance at hand. Callers that know the appearance they draw in use
    /// `iconURL(for:dark:)`.
    var iconURL: URL? { iconURL(for: manifest.icon) }

    func iconURL(for name: String?) -> URL? {
        iconURL(for: name, dark: true)
    }

    /// The icon for an appearance: `name@dark.png` in dark, the plain file in
    /// light, each falling back to the other. Always taking the dark variant
    /// put a light glyph on the light launcher and on light Settings.
    func iconURL(for name: String?, dark: Bool) -> URL? {
        guard let name, !name.isEmpty else { return nil }
        let base = assetsDirectory.appendingPathComponent(name)
        let darkURL = URL(fileURLWithPath: base.deletingPathExtension().path + "@dark." + base.pathExtension)
        let fileManager = FileManager.default
        if dark, fileManager.fileExists(atPath: darkURL.path) { return darkURL }
        if fileManager.fileExists(atPath: base.path) { return base }
        return fileManager.fileExists(atPath: darkURL.path) ? darkURL : nil
    }

    /// The commands the launcher offers: view, no-view and menu bar commands
    /// (running a menu bar command puts it in the menu bar).
    var launchableCommands: [VelaExtensionManifest.Command] {
        manifest.commands.filter { ["view", "no-view", "menu-bar"].contains($0.mode ?? "view") }
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - Store

@MainActor
final class VelaExtensionStore: ObservableObject {
    static let shared = VelaExtensionStore()

    @Published private(set) var installed: [VelaInstalledExtension] = []
    /// Bumped each time `installed` is read again from disk: what caches
    /// keyed by an extension's files (its icons) follow, instead of every
    /// library change.
    private(set) var revision = 0
    /// Listing ids being installed right now.
    @Published private(set) var installing: Set<String> = []
    @Published private(set) var lastError: String?

    private let log = Logger(subsystem: "app.getdroppy.Droppy", category: "vela-extensions")
    private static let api = URL(string: "https://backend.raycast.com/api/v1/")!

    nonisolated static var installedDirectory: URL {
        VelaExtensionRuntime.baseDirectory.appendingPathComponent("Installed", isDirectory: true)
    }

    nonisolated static var supportDirectory: URL {
        VelaExtensionRuntime.baseDirectory.appendingPathComponent("Support", isDirectory: true)
    }

    private init() {
        // Created while the command catalog builds its list: nothing to tell
        // it yet, it is reading this very list.
        reload(notify: false)
    }

    // MARK: Browsing

    /// How many listings one page holds.
    static let pageSize = 40

    /// One page (from 1) of the store's most popular extensions, or of those
    /// matching `query`.
    func listings(matching query: String, page: Int = 1) async throws -> [VelaStoreListing] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var components: URLComponents
        let paging = [URLQueryItem(name: "page", value: String(max(page, 1))), URLQueryItem(name: "per_page", value: String(Self.pageSize))]
        if trimmed.isEmpty {
            components = URLComponents(url: Self.api.appendingPathComponent("store_listings"), resolvingAgainstBaseURL: false)!
            components.queryItems = paging
        } else {
            components = URLComponents(url: Self.api.appendingPathComponent("store_listings/search"), resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "q", value: trimmed)] + paging
        }
        let (data, _) = try await URLSession.shared.data(from: components.url!)
        let page = try JSONDecoder().decode(VelaStorePage.self, from: data)
        return page.data.filter(\.runsOnMac)
    }

    func isInstalled(_ listing: VelaStoreListing) -> Bool {
        installed.contains { $0.id == listing.installID }
    }

    // MARK: Installing

    func install(_ listing: VelaStoreListing) async {
        guard !installing.contains(listing.id) else { return }
        installing.insert(listing.id)
        lastError = nil
        defer { installing.remove(listing.id) }
        do {
            if !VelaExtensionRuntime.shared.isReady {
                await VelaExtensionRuntime.shared.install()
                guard VelaExtensionRuntime.shared.isReady else {
                    if case .failed(let message) = VelaExtensionRuntime.shared.state {
                        throw StoreError.message(message)
                    }
                    throw StoreError.message(String(localized: "The extension runtime could not be installed."))
                }
            }
            // The listing from a search can be stale; its download link is
            // signed and short-lived, so ask for a fresh one.
            let fresh = try await freshListing(for: listing) ?? listing
            guard let download = fresh.download_url.flatMap(URL.init(string:)) else {
                throw StoreError.message(String(localized: "The store offers no download for \(listing.title)."))
            }
            let (archive, _) = try await URLSession.shared.download(from: download)
            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent("droppy-extension-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: staging) }
            try await Self.run("/usr/bin/ditto", ["-x", "-k", archive.path, staging.path])
            try? FileManager.default.removeItem(at: archive)

            // The archive holds one folder named after the extension.
            let unpacked = (try FileManager.default.contentsOfDirectory(at: staging, includingPropertiesForKeys: [.isDirectoryKey]))
                .first { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true } ?? staging
            guard FileManager.default.fileExists(atPath: unpacked.appendingPathComponent("package.json").path) else {
                throw StoreError.message(String(localized: "\(listing.title) is not a bundle Allie can run."))
            }
            Self.removeSourceMaps(in: unpacked)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(fresh).write(to: unpacked.appendingPathComponent("store.json"))

            try FileManager.default.createDirectory(at: Self.installedDirectory, withIntermediateDirectories: true)
            let destination = Self.installedDirectory.appendingPathComponent(listing.installID, isDirectory: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: unpacked, to: destination)
            log.notice("Installed extension \(listing.installID, privacy: .public)")
            reload()
        } catch {
            log.error("Extension install failed: \(error.localizedDescription, privacy: .public)")
            lastError = error.localizedDescription
        }
    }

    // MARK: Importing from Raycast

    /// An extension installed in Raycast that Vela does not have yet.
    struct RaycastExtension: Identifiable, Hashable, Sendable {
        let id: String
        let folder: URL
        let title: String
    }

    /// Where Raycast keeps its installed extensions: one folder each, holding
    /// the same prebuilt bundle the store serves.
    nonisolated static var raycastExtensionsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/raycast/extensions", isDirectory: true)
    }

    /// Raycast's installed extensions that are not in Vela yet, as
    /// last read (`refreshImportableRaycastExtensions`). The Extensions page
    /// draws this; it never reads Raycast's folder in a body.
    @Published private(set) var importableRaycast: [RaycastExtension] = []
    private var importableScan: Task<Void, Never>?
    /// The Extensions page asked once this session, so an install or an
    /// import keeps the list current from then on.
    private var followsRaycast = false

    /// Reads Raycast's folder again, off the main thread. From the Extensions
    /// page as it opens (Raycast can change it meanwhile), and after every
    /// reload and import once the page asked.
    func refreshImportableRaycastExtensions() {
        followsRaycast = true
        importableScan?.cancel()
        let installedIDs = Set(installed.map(\.id))
        importableScan = Task { [weak self] in
            let found = await Task.detached(priority: .utility) {
                VelaExtensionStore.scanRaycastExtensions(excluding: installedIDs)
            }.value
            guard !Task.isCancelled, let self else { return }
            if self.importableRaycast != found { self.importableRaycast = found }
        }
    }

    /// Raycast's installed extensions whose ids are not in `installedIDs`.
    nonisolated private static func scanRaycastExtensions(excluding installedIDs: Set<String>) -> [RaycastExtension] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: raycastExtensionsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []
        return folders.compactMap { folder -> RaycastExtension? in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("package.json")),
                  let package = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let name = package["name"] as? String,
                  let commands = package["commands"] as? [[String: Any]], !commands.isEmpty else { return nil }
            let owner = (package["owner"] as? String) ?? handle(from: package["author"]) ?? "raycast"
            let id = owner + "." + name
            guard !installedIDs.contains(id) else { return nil }
            return RaycastExtension(id: id, folder: folder, title: (package["title"] as? String) ?? name)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    @Published private(set) var isImportingFromRaycast = false

    /// Copies every extension installed in Raycast into Vela, and
    /// the runtime they need if it is not here yet. Returns how many came
    /// across. Preferences stay behind: Raycast keeps them encrypted.
    @discardableResult
    func importAllFromRaycast() async -> Int {
        guard !isImportingFromRaycast else { return 0 }
        isImportingFromRaycast = true
        lastError = nil
        defer { isImportingFromRaycast = false }
        let installedIDs = Set(installed.map(\.id))
        let candidates = await Task.detached(priority: .userInitiated) {
            VelaExtensionStore.scanRaycastExtensions(excluding: installedIDs)
        }.value
        guard !candidates.isEmpty else { return 0 }
        if !VelaExtensionRuntime.shared.isReady {
            await VelaExtensionRuntime.shared.install()
            guard VelaExtensionRuntime.shared.isReady else {
                if case .failed(let message) = VelaExtensionRuntime.shared.state { lastError = message }
                return 0
            }
        }
        // Copies and removals of whole folders, away from the main thread.
        let log = self.log
        let imported = await Task.detached(priority: .userInitiated) { () -> Int in
            try? FileManager.default.createDirectory(at: VelaExtensionStore.installedDirectory, withIntermediateDirectories: true)
            var imported = 0
            for candidate in candidates {
                let destination = VelaExtensionStore.installedDirectory.appendingPathComponent(candidate.id, isDirectory: true)
                do {
                    try? FileManager.default.removeItem(at: destination)
                    try FileManager.default.copyItem(at: candidate.folder, to: destination)
                    VelaExtensionStore.removeSourceMaps(in: destination)
                    imported += 1
                } catch {
                    log.error("Raycast import of \(candidate.id, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            return imported
        }.value
        log.notice("Imported \(imported) extensions from Raycast")
        reload()
        return imported
    }

    nonisolated private static func handle(from author: Any?) -> String? {
        if let text = author as? String { return text }
        if let object = author as? [String: Any] { return object["name"] as? String }
        return nil
    }

    /// Takes an extension away with everything Droppy kept for it: its
    /// storage and cache, its preferences and sign-ins, its commands'
    /// hotkeys, aliases, favourites, hidden state and learned ranking, its
    /// menu bar items, background runs and custom icon. A folder added in
    /// developer mode is only unlinked; the folder itself stays.
    func uninstall(_ installedExtension: VelaInstalledExtension) {
        for command in installedExtension.manifest.commands {
            let entryID = VelaEntryID.command(VelaExtensionCommandProvider.commandID(installedExtension, command))
            VelaEntryStore.shared.forget(entryID)
            VelaUsageStore.shared.forget(identifiers: [entryID])
        }
        VelaExtensionMenuBar.shared.forget(installedExtension.id)
        VelaExtensionBackground.shared.forget(installedExtension.id)
        VelaExtensionOAuth.removeAll(for: installedExtension)
        VelaExtensionAI.forget(installedExtension.id)
        VelaExtensionPreferences.removeAll(for: installedExtension)
        let dropdownPrefix = VelaExtensionSession.dropdownStorePrefix(installedExtension.id)
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix(dropdownPrefix) {
            UserDefaults.standard.removeObject(forKey: key)
        }
        VelaExtensionConfiguration.shared.forget(installedExtension.id)
        try? FileManager.default.removeItem(at: Self.supportDirectory.appendingPathComponent(installedExtension.id))
        if installedExtension.isDevelopment {
            VelaExtensionDeveloper.shared.unlink(installedExtension)
        } else {
            try? FileManager.default.removeItem(at: installedExtension.directory)
        }
        reload()
    }

    /// The store's current listing of `listing`, with a fresh download link.
    func currentListing(for listing: VelaStoreListing) async throws -> VelaStoreListing? {
        try await freshListing(for: listing)
    }

    private func freshListing(for listing: VelaStoreListing) async throws -> VelaStoreListing? {
        let results = try await listings(matching: listing.name)
        return results.first { $0.id == listing.id }
    }

    // MARK: Reading

    func reload(notify: Bool = true) {
        let directory = Self.installedDirectory
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        var found = folders.compactMap { folder -> VelaInstalledExtension? in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("package.json")),
                  let manifest = try? decoder.decode(VelaExtensionManifest.self, from: data) else { return nil }
            let listing = (try? Data(contentsOf: folder.appendingPathComponent("store.json")))
                .flatMap { try? decoder.decode(VelaStoreListing.self, from: $0) }
            var installedExtension = VelaInstalledExtension(id: folder.lastPathComponent, directory: folder, manifest: manifest, listing: listing)
            if let source = try? String(contentsOf: folder.appendingPathComponent(Self.sourceMarkerName), encoding: .utf8) {
                installedExtension.sourceFolder = URL(fileURLWithPath: source.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return installedExtension
        }
        // Folders added in developer mode, while it is on.
        let takenIDs = Set(found.map(\.id))
        found += VelaExtensionDeveloper.linkedExtensions().filter { !takenIDs.contains($0.id) }
        installed = found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        revision &+= 1
        if followsRaycast { refreshImportableRaycastExtensions() }
        if notify { VelaLibrary.notifyChanged() }
    }

    /// Beside a source install: the folder it was built from.
    nonisolated static let sourceMarkerName = "droppy-source.txt"

    func installedExtension(id: String) -> VelaInstalledExtension? {
        installed.first { $0.id == id }
    }

    // MARK: Helpers

    enum StoreError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self {
            case .message(let message): return message
            }
        }
    }

    nonisolated private static func removeSourceMaps(in directory: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "map" {
            try? FileManager.default.removeItem(at: file)
        }
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) async throws {
        try await withOneShotThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = arguments
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    process.waitUntilExit()
                    if process.terminationStatus == 0 {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: StoreError.message(String(localized: "The download could not be unpacked.")))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

// MARK: - Preferences

/// An extension's preferences and its commands': plain values in
/// UserDefaults, passwords in the Keychain.
@MainActor
enum VelaExtensionPreferences {
    private static let keychainService = "app.getdroppy.Droppy.VelaExtensions"

    private static func key(_ installedExtension: VelaInstalledExtension, _ name: String) -> String {
        "vela.extension.\(installedExtension.id).\(name)"
    }

    /// Every preference a command reads: the extension's, then its own.
    static func definitions(
        for installedExtension: VelaInstalledExtension,
        command: VelaExtensionManifest.Command?
    ) -> [VelaExtensionPreference] {
        (installedExtension.manifest.preferences ?? []) + (command?.preferences ?? [])
    }

    static func value(
        _ preference: VelaExtensionPreference,
        in installedExtension: VelaInstalledExtension
    ) -> VelaJSON {
        if preference.type == "password" {
            if let secret = readSecret(account: key(installedExtension, preference.name)) {
                return .string(secret)
            }
        } else if let stored = UserDefaults.standard.object(forKey: key(installedExtension, preference.name)) {
            return VelaJSON(any: stored)
        }
        if let fallback = preference.default?.value, !fallback.isNull {
            return fallback
        }
        switch preference.type {
        case "checkbox": return .bool(false)
        case "dropdown": return .string(preference.data?.first?.value ?? "")
        default: return .string("")
        }
    }

    static func setValue(
        _ value: VelaJSON,
        for preference: VelaExtensionPreference,
        in installedExtension: VelaInstalledExtension
    ) {
        let storageKey = key(installedExtension, preference.name)
        if preference.type == "password" {
            writeSecret(value.string ?? "", account: storageKey)
        } else {
            UserDefaults.standard.set(value.foundationValue, forKey: storageKey)
        }
    }

    /// Preferences a command needs before it can run.
    static func missingRequired(
        for installedExtension: VelaInstalledExtension,
        command: VelaExtensionManifest.Command
    ) -> [VelaExtensionPreference] {
        definitions(for: installedExtension, command: command).filter { preference in
            guard preference.required == true else { return false }
            let value = self.value(preference, in: installedExtension)
            if let text = value.string { return text.isEmpty }
            return value.isNull
        }
    }

    /// The object `getPreferenceValues()` returns.
    static func values(
        for installedExtension: VelaInstalledExtension,
        command: VelaExtensionManifest.Command?
    ) -> [String: VelaJSON] {
        var values: [String: VelaJSON] = [:]
        for preference in definitions(for: installedExtension, command: command) {
            var value = self.value(preference, in: installedExtension)
            // Text fields that hold a number stay text, as the API defines.
            if preference.type == "checkbox", let text = value.string {
                value = .bool(text == "true")
            }
            values[preference.name] = value
        }
        return values
    }

    static func removeAll(for installedExtension: VelaInstalledExtension) {
        let prefix = "vela.extension.\(installedExtension.id)."
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            UserDefaults.standard.removeObject(forKey: key)
        }
        for preference in definitions(for: installedExtension, command: nil)
            + installedExtension.manifest.commands.flatMap({ $0.preferences ?? [] })
            where preference.type == "password" {
            deleteSecret(account: key(installedExtension, preference.name))
        }
    }

    // MARK: Keychain

    private static func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
    }

    private static func readSecret(account: String) -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func writeSecret(_ secret: String, account: String) {
        deleteSecret(account: account)
        guard !secret.isEmpty else { return }
        var query = baseQuery(account: account)
        query[kSecValueData as String] = Data(secret.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func deleteSecret(account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }
}
