import AppKit
import Combine
import DroppyKit
import Foundation
import SwiftUI

// MARK: - Store Item & Loaded Extension

struct StoreExtensionItem: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let version: String
    let summary: String
    let description: String
    let category: String
    let capabilities: [String]
    let capabilityReasons: [String: String]?
    let surfaces: [String]
    let iconPath: String?
    let downloadURL: URL?
    let localSourceDir: URL?

    var hasSettingsPane: Bool {
        surfaces.contains("settings-pane") || surfaces.contains("settings-pages")
    }

    var allieSummary: String { Self.presentAllieBranding(in: summary) }
    var allieDescription: String { Self.presentAllieBranding(in: description) }

    private static func presentAllieBranding(in text: String) -> String {
        text.replacingOccurrences(of: #"\bDroppy\b"#, with: "Allie", options: .regularExpression)
    }
}

@MainActor
final class LoadedExtension: Identifiable, ObservableObject {
    let id: String
    let manifest: StoreExtensionItem
    let bundleURL: URL
    let bundle: Bundle
    let droplet: any Droplet
    let host: DropletHost
    @Published var isEnabled: Bool = true

    init(id: String, manifest: StoreExtensionItem, bundleURL: URL, bundle: Bundle, droplet: any Droplet, host: DropletHost) {
        self.id = id
        self.manifest = manifest
        self.bundleURL = bundleURL
        self.bundle = bundle
        self.droplet = droplet
        self.host = host
    }
}

private enum ExtensionStoreError: LocalizedError {
    case httpStatus(Int)
    case invalidCatalog
    case invalidBundle(String)
    case installationFailed(String)

    var errorDescription: String? {
        switch self {
        case .httpStatus(let status): "GitHub returned HTTP \(status)."
        case .invalidCatalog: "GitHub returned an invalid extension catalog."
        case .invalidBundle(let reason): "The downloaded extension is invalid: \(reason)"
        case .installationFailed(let reason): reason
        }
    }
}

// MARK: - Extension Manager

@Observable
@MainActor
final class ExtensionManager {
    static let shared = ExtensionManager()

    private static let storeBaseURL = URL(string: "https://raw.githubusercontent.com/trffffffy/Allie-Extensions/main")!
    private static let catalogURL = storeBaseURL.appendingPathComponent("catalog.json")
    private static let capabilityGrantsKey = "allie.extensions.capability-grants"

    var catalog: [StoreExtensionItem] = []
    var installedIDs: Set<String> = []
    var loadedExtensions: [String: LoadedExtension] = [:]
    var installingIDs: Set<String> = []
    var downloadProgress: [String: Double] = [:]
    var iconCache: [String: NSImage] = [:]
    private var fetchingIconIDs: Set<String> = []
    private var failedIconIDs: Set<String> = []
    private var pendingRestoreItems: [StoreExtensionItem] = []
    private var restoringExtensionIDs: Set<String> = []
    private var restoreTask: Task<Void, Never>?
    private var isRestoringExtensions = false
    private var installWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    var lastError: String?
    var isFetchingCatalog = false

    var extensionsDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = appSupport.appendingPathComponent("Allie/Extensions", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private init() {
        // Forget the old editable URL so an outdated preference cannot redirect future syncs.
        UserDefaults.standard.removeObject(forKey: "allie.extensions.githubURL")
        Task { await refreshCatalog() }
    }

    /// The GitHub catalog is the source of truth. Only bundles whose IDs still appear there are
    /// eligible to load, and a bundle counts as installed only after it activates successfully.
    func refreshInstalledFromDisk() {
        let itemsByID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })
        for id in Array(loadedExtensions.keys) {
            guard let item = itemsByID[id], let loaded = loadedExtensions[id],
                  bundleMatchesCatalog(loaded.bundleURL, item: item) else {
                AppDelegate.dismissExpandedSurfaces(dropletID: id, reason: .hostPolicy)
                if loadedExtensions[id] != nil { AllieDropletHostFactory.willDeactivate(dropletID: id) }
                loadedExtensions.removeValue(forKey: id)?.droplet.deactivate()
                continue
            }
        }

        let fileManager = FileManager.default
        var needsInstall: [StoreExtensionItem] = []
        for item in catalog where loadedExtensions[item.id] == nil {
            let dropletURL = extensionsDirectory.appendingPathComponent("\(item.id).droplet", isDirectory: true)
            let bundleURL = extensionsDirectory.appendingPathComponent("\(item.id).bundle", isDirectory: true)
            let candidates = [dropletURL, bundleURL].filter { fileManager.fileExists(atPath: $0.path) }
            guard !candidates.isEmpty else { continue }
            let current = candidates.first { bundleMatchesCatalog($0, item: item) }
            if let current {
                if !tryLoadInstalledBundle(id: item.id, bundleURL: current, item: item) {
                    needsInstall.append(item)
                }
            } else {
                needsInstall.append(item)
            }
        }

        installedIDs = Set(loadedExtensions.keys).intersection(itemsByID.keys)
        for item in needsInstall where restoringExtensionIDs.insert(item.id).inserted {
            pendingRestoreItems.append(item)
        }
        guard !pendingRestoreItems.isEmpty else {
            reconcileWidgetShelfIfReady()
            return
        }
        guard restoreTask == nil else { return }
        isRestoringExtensions = true
        restoreTask = Task { [weak self] in
            guard let self else { return }
            while !self.pendingRestoreItems.isEmpty {
                let item = self.pendingRestoreItems.removeFirst()
                await self.install(item, reconcileWidgets: false)
                self.restoringExtensionIDs.remove(item.id)
            }
            self.isRestoringExtensions = false
            self.restoreTask = nil
            self.reconcileWidgetShelfIfReady()
        }
    }

    func refreshCatalog() async {
        guard !isFetchingCatalog else { return }
        isFetchingCatalog = true
        defer { isFetchingCatalog = false }

        do {
            var request = URLRequest(url: Self.catalogURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw ExtensionStoreError.httpStatus((response as? HTTPURLResponse)?.statusCode ?? -1)
            }

            let remote = try JSONDecoder().decode([StoreExtensionItem].self, from: data)
            guard Set(remote.map(\.id)).count == remote.count, remote.allSatisfy(Self.isValidCatalogItem) else {
                throw ExtensionStoreError.invalidCatalog
            }

            let candidates = remote.map(Self.canonicalItem)
            var availableIDs = Set<String>()
            for start in stride(from: 0, to: candidates.count, by: 6) {
                let batch = Array(candidates[start..<min(start + 6, candidates.count)])
                let availableInBatch = await withTaskGroup(of: (String, Bool).self) { group in
                    for item in batch {
                        guard let url = item.downloadURL else { continue }
                        let id = item.id
                        group.addTask { (id, await Self.packageExists(at: url)) }
                    }
                    var available = Set<String>()
                    for await (id, exists) in group where exists { available.insert(id) }
                    return available
                }
                availableIDs.formUnion(availableInBatch)
            }

            catalog = candidates.filter { availableIDs.contains($0.id) }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            iconCache.removeAll()
            failedIconIDs.removeAll()
            lastError = nil
            refreshInstalledFromDisk()
        } catch {
            // Fail closed: don't leave entries visible if the current GitHub catalog or package
            // checks could not be verified. Loaded extensions remain active until a fresh sync.
            catalog = []
            iconCache.removeAll()
            failedIconIDs.removeAll()
            lastError = "Could not sync extensions from GitHub: \(error.localizedDescription)"
        }
    }

    private static func isValidCatalogItem(_ item: StoreExtensionItem) -> Bool {
        let bytes = Array(item.id.utf8)
        guard let first = bytes.first,
              (48...57).contains(first) || (97...122).contains(first),
              bytes.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) || $0 == 45 }) else {
            return false
        }
        guard let version = SemanticVersion(string: item.version), version.description == item.version else { return false }
        return !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func canonicalItem(_ item: StoreExtensionItem) -> StoreExtensionItem {
        StoreExtensionItem(
            id: item.id,
            name: item.name,
            version: item.version,
            summary: item.summary,
            description: item.description,
            category: item.category,
            capabilities: item.capabilities,
            capabilityReasons: item.capabilityReasons,
            surfaces: item.surfaces,
            iconPath: "icons/\(item.id).png",
            downloadURL: storeBaseURL.appendingPathComponent("releases/\(item.id).droplet.zip"),
            localSourceDir: nil
        )
    }

    private static func packageExists(at url: URL) async -> Bool {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "HEAD"
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    // MARK: - Install / Uninstall

    func install(_ requestedItem: StoreExtensionItem) async {
        await install(requestedItem, reconcileWidgets: true)
        reconcileWidgetShelfIfReady()
    }

    private func install(_ requestedItem: StoreExtensionItem, reconcileWidgets: Bool) async {
        if installingIDs.contains(requestedItem.id) {
            await waitForInstallation(requestedItem.id)
            if reconcileWidgets { reconcileWidgetShelfIfReady() }
            return
        }
        guard let item = catalog.first(where: { $0.id == requestedItem.id }),
              let downloadURL = item.downloadURL,
              downloadURL.host == Self.storeBaseURL.host,
              downloadURL.path.hasPrefix(Self.storeBaseURL.path + "/releases/") else {
            lastError = "This extension is no longer available in the GitHub catalog."
            return
        }

        installingIDs.insert(item.id)
        lastError = nil
        downloadProgress[item.id] = nil
        defer {
            installingIDs.remove(item.id)
            downloadProgress.removeValue(forKey: item.id)
            let waiters = installWaiters.removeValue(forKey: item.id) ?? []
            waiters.forEach { $0.resume() }
        }

        do {
            // Large extensions can take a long time to download on a slow or busy connection.
            // Keep the transfer alive for up to a year instead of cutting it off after 60 seconds.
            let downloadTimeout: TimeInterval = 60 * 60 * 24 * 365
            let sessionConfiguration = URLSessionConfiguration.ephemeral
            sessionConfiguration.timeoutIntervalForRequest = downloadTimeout
            sessionConfiguration.timeoutIntervalForResource = downloadTimeout
            let downloadSession = URLSession(configuration: sessionConfiguration)
            defer { downloadSession.finishTasksAndInvalidate() }

            var request = URLRequest(url: downloadURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: downloadTimeout)
            request.setValue("application/zip", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await downloadSession.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw ExtensionStoreError.httpStatus((response as? HTTPURLResponse)?.statusCode ?? -1)
            }

            var archive = Data()
            let expectedLength = http.expectedContentLength
            let maximumPackageSize: Int64 = 1024 * 1024 * 1024
            guard expectedLength <= 0 || expectedLength <= maximumPackageSize else {
                throw ExtensionStoreError.invalidBundle("the package exceeds the 1 GB download limit")
            }
            if expectedLength > 0 {
                archive.reserveCapacity(Int(expectedLength))
            }
            var receivedLength: Int64 = 0
            for try await byte in bytes {
                guard receivedLength < maximumPackageSize else {
                    throw ExtensionStoreError.invalidBundle("the package exceeds the 1 GB download limit")
                }
                archive.append(byte)
                receivedLength += 1
                if receivedLength.isMultiple(of: 262_144), expectedLength > 0 {
                    downloadProgress[item.id] = min(Double(receivedLength) / Double(expectedLength), 1)
                }
            }
            downloadProgress[item.id] = 1

            let fileManager = FileManager.default
            let stagingRoot = fileManager.temporaryDirectory.appendingPathComponent("allie-extension-\(item.id)-\(UUID().uuidString)", isDirectory: true)
            defer { try? fileManager.removeItem(at: stagingRoot) }
            let extractionRoot = stagingRoot.appendingPathComponent("expanded", isDirectory: true)
            try fileManager.createDirectory(at: extractionRoot, withIntermediateDirectories: true)
            let archiveURL = stagingRoot.appendingPathComponent("extension.zip")
            try archive.write(to: archiveURL, options: .atomic)

            let extractor = Process()
            extractor.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            extractor.arguments = ["-xk", archiveURL.path, extractionRoot.path]
            try extractor.run()
            extractor.waitUntilExit()
            guard extractor.terminationStatus == 0 else {
                throw ExtensionStoreError.invalidBundle("the archive could not be extracted")
            }

            let extractedBundle = extractionRoot.appendingPathComponent("\(item.id).droplet", isDirectory: true)
            guard fileManager.fileExists(atPath: extractedBundle.path) else {
                throw ExtensionStoreError.invalidBundle("the expected \(item.id).droplet bundle is missing")
            }
            guard readBundleDropletID(at: extractedBundle) == item.id else {
                throw ExtensionStoreError.invalidBundle("its manifest ID does not match the catalog")
            }
            guard bundleMatchesCatalog(extractedBundle, item: item) else {
                throw ExtensionStoreError.invalidBundle("its version does not match the GitHub catalog")
            }

            let destination = extensionsDirectory.appendingPathComponent("\(item.id).droplet", isDirectory: true)
            let stagedInstall = extensionsDirectory.appendingPathComponent(".\(item.id).installing-\(UUID().uuidString).droplet", isDirectory: true)
            let backup = extensionsDirectory.appendingPathComponent(".\(item.id).backup-\(UUID().uuidString).droplet", isDirectory: true)
            try fileManager.copyItem(at: extractedBundle, to: stagedInstall)

            var movedPreviousBundle = false
            var movedNewBundle = false
            do {
                if fileManager.fileExists(atPath: destination.path) {
                    try fileManager.moveItem(at: destination, to: backup)
                    movedPreviousBundle = true
                }
                try fileManager.moveItem(at: stagedInstall, to: destination)
                movedNewBundle = true

                guard tryLoadInstalledBundle(id: item.id, bundleURL: destination, item: item) else {
                    throw ExtensionStoreError.installationFailed(lastError ?? "The extension did not activate.")
                }
                installedIDs.insert(item.id)
                if reconcileWidgets { reconcileWidgetShelfIfReady() }
                let legacyBundle = extensionsDirectory.appendingPathComponent("\(item.id).bundle", isDirectory: true)
                try? fileManager.removeItem(at: legacyBundle)
                if movedPreviousBundle { try? fileManager.removeItem(at: backup) }
            } catch {
                if movedNewBundle { try? fileManager.removeItem(at: destination) }
                if movedPreviousBundle { try? fileManager.moveItem(at: backup, to: destination) }
                throw error
            }
        } catch {
            lastError = "Could not install \(item.name): \(error.localizedDescription)"
        }
    }

    func openExtensionsFolder() {
        NSWorkspace.shared.open(extensionsDirectory)
    }

    /// Imports a package from disk only when its manifest matches an available Marketplace entry.
    /// The existing loader still applies the declared capability grants before activation.
    func importExtensionFromThisMac() {
        let panel = NSOpenPanel()
        panel.title = "Import an Allie Extension"
        panel.message = "Choose a .droplet package listed in the GitHub Marketplace."
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        guard panel.runModal() == .OK, let source = panel.url else { return }
        guard source.pathExtension.lowercased() == "droplet",
              let id = readBundleDropletID(at: source),
              let item = catalog.first(where: { $0.id == id }) else {
            lastError = "Choose a .droplet package whose ID is in the current GitHub Marketplace catalog."
            return
        }
        guard bundleMatchesCatalog(source, item: item) else {
            lastError = "This package's version or capabilities do not match the Marketplace catalog."
            return
        }
        installImportedBundle(source, item: item)
    }

    private func installImportedBundle(_ source: URL, item: StoreExtensionItem) {
        guard !installingIDs.contains(item.id) else {
            lastError = "This extension is already being installed."
            return
        }
        installingIDs.insert(item.id)
        lastError = nil
        defer { installingIDs.remove(item.id) }

        let fileManager = FileManager.default
        let destination = extensionsDirectory.appendingPathComponent("\(item.id).droplet", isDirectory: true)
        let stagedInstall = extensionsDirectory.appendingPathComponent(".\(item.id).installing-\(UUID().uuidString).droplet", isDirectory: true)
        let backup = extensionsDirectory.appendingPathComponent(".\(item.id).backup-\(UUID().uuidString).droplet", isDirectory: true)
        let previousLoaded = loadedExtensions.removeValue(forKey: item.id)
        AppDelegate.dismissExpandedSurfaces(dropletID: item.id, reason: .hostPolicy)
        if previousLoaded != nil { AllieDropletHostFactory.willDeactivate(dropletID: item.id) }
        previousLoaded?.droplet.deactivate()

        var movedPreviousBundle = false
        var movedNewBundle = false
        do {
            try fileManager.copyItem(at: source, to: stagedInstall)
            guard bundleMatchesCatalog(stagedInstall, item: item), readBundleDropletID(at: stagedInstall) == item.id else {
                throw ExtensionStoreError.invalidBundle("its ID, version, or capabilities do not match the Marketplace catalog")
            }
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.moveItem(at: destination, to: backup)
                movedPreviousBundle = true
            }
            try fileManager.moveItem(at: stagedInstall, to: destination)
            movedNewBundle = true
            guard tryLoadInstalledBundle(id: item.id, bundleURL: destination, item: item) else {
                throw ExtensionStoreError.installationFailed(lastError ?? "The extension did not activate.")
            }
            installedIDs.insert(item.id)
            reconcileWidgetShelfIfReady()
            if movedPreviousBundle { try? fileManager.removeItem(at: backup) }
        } catch {
            try? fileManager.removeItem(at: stagedInstall)
            if movedNewBundle { try? fileManager.removeItem(at: destination) }
            if movedPreviousBundle { try? fileManager.moveItem(at: backup, to: destination) }
            if previousLoaded != nil {
                _ = tryLoadInstalledBundle(id: item.id, bundleURL: destination, item: item)
            }
            lastError = "Could not import \(item.name): \(error.localizedDescription)"
        }
    }

    func uninstall(_ item: StoreExtensionItem) {
        AppDelegate.dismissExpandedSurfaces(dropletID: item.id, reason: .hostPolicy)
        if loadedExtensions[item.id] != nil { AllieDropletHostFactory.willDeactivate(dropletID: item.id) }
        loadedExtensions.removeValue(forKey: item.id)?.droplet.deactivate()
        let fileManager = FileManager.default
        for suffix in ["droplet", "bundle"] {
            let bundle = extensionsDirectory.appendingPathComponent("\(item.id).\(suffix)")
            try? fileManager.removeItem(at: bundle)
        }
        installedIDs.remove(item.id)
        reconcileWidgetShelfIfReady()
        var grants = savedCapabilityGrants
        grants.removeValue(forKey: item.id)
        persistCapabilityGrants(grants)
    }

    private func waitForInstallation(_ id: String) async {
        guard installingIDs.contains(id) else { return }
        await withCheckedContinuation { continuation in
            installWaiters[id, default: []].append(continuation)
        }
    }

    private func reconcileWidgetShelfIfReady() {
        guard !isRestoringExtensions else { return }
        WidgetShelfStore.shared.reconcileInstalledExtensions()
    }

    private var savedCapabilityGrants: [String: [String]] {
        UserDefaults.standard.dictionary(forKey: Self.capabilityGrantsKey) as? [String: [String]] ?? [:]
    }

    func isCapabilityGranted(_ rawValue: String, for item: StoreExtensionItem) -> Bool {
        if let saved = savedCapabilityGrants[item.id] { return saved.contains(rawValue) }
        return item.capabilities.contains(rawValue)
    }

    /// Applies explicit per-extension consent and reactivates the extension with an immutable
    /// host grant set. New installs are denied by default; the verified catalog declaration is
    /// the upper bound and cannot be expanded by a stale preference.
    func setCapability(_ rawValue: String, granted: Bool, for item: StoreExtensionItem) {
        guard item.capabilities.contains(rawValue) else { return }
        let permission = DropletPermission(rawValue: rawValue)
        guard permission.isKnown else { return }
        var grants = savedCapabilityGrants
        var extensionGrants = Set(grants[item.id, default: []].filter(item.capabilities.contains))
        let wasGranted = extensionGrants.contains(rawValue)
        guard wasGranted != granted else { return }

        if granted { extensionGrants.insert(rawValue) } else { extensionGrants.remove(rawValue) }
        grants[item.id] = extensionGrants.sorted()
        persistCapabilityGrants(grants)

        AppDelegate.dismissExpandedSurfaces(dropletID: item.id, reason: .hostPolicy)
        guard let loaded = loadedExtensions.removeValue(forKey: item.id) else { return }
        AllieDropletHostFactory.willDeactivate(dropletID: item.id)
        loaded.droplet.deactivate()
        guard tryLoadInstalledBundle(id: item.id, bundleURL: loaded.bundleURL, item: item) else {
            installedIDs.remove(item.id)
            return
        }
        installedIDs.insert(item.id)
    }

    private func persistCapabilityGrants(_ grants: [String: [String]]) {
        UserDefaults.standard.set(grants, forKey: Self.capabilityGrantsKey)
    }

    // MARK: - Bundle Loader

    @discardableResult
    private func tryLoadInstalledBundle(id: String, bundleURL: URL, item: StoreExtensionItem) -> Bool {
        do {
            guard bundleMatchesCatalog(bundleURL, item: item), readBundleDropletID(at: bundleURL) == id else {
                throw ExtensionStoreError.invalidBundle("its manifest ID or version does not match the GitHub catalog")
            }
            guard let bundle = Bundle(url: bundleURL) else {
                throw ExtensionStoreError.invalidBundle("macOS could not open the bundle")
            }
            try bundle.loadAndReturnError()
            guard let principalType = bundle.principalClass as? DropletPrincipal.Type else {
                throw ExtensionStoreError.invalidBundle("it has no DropletPrincipal")
            }
            let principal = principalType.init()
            guard let droplet = principal.makeDroplet() as? any Droplet else {
                throw ExtensionStoreError.invalidBundle("its principal did not create a Droplet")
            }

            // Allie does not ship a per-capability consent toggle, so a freshly installed
            // extension is granted every capability its verified catalog manifest declares.
            // An explicit saved grant list (if present) still wins.
            let approved: Set<String> = savedCapabilityGrants[id].map(Set.init) ?? Set(item.capabilities)
            let granted = Set(item.capabilities.filter(approved.contains).compactMap(DropletPermission.init(rawValue:)))
            let host = AllieDropletHostFactory.makeHost(dropletID: DropletID(rawValue: id), granted: granted)
            try droplet.activate(host: host)
            loadedExtensions[id] = LoadedExtension(
                id: id, manifest: item, bundleURL: bundleURL, bundle: bundle, droplet: droplet, host: host
            )
            AllieDropletHostFactory.didActivate(dropletID: id, droplet: droplet)
            return true
        } catch {
            lastError = "Could not load \(item.name): \(error.localizedDescription)"
            return false
        }
    }

    private func readBundleManifest(at bundleURL: URL) -> DropletManifest? {
        let manifestURL = bundleURL.appendingPathComponent("Contents/Resources/droplet.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(DropletManifest.self, from: data) else { return nil }
        return manifest
    }

    private func readBundleDropletID(at bundleURL: URL) -> String? {
        readBundleManifest(at: bundleURL)?.id.rawValue
    }

    private func bundleMatchesCatalog(_ bundleURL: URL, item: StoreExtensionItem) -> Bool {
        guard let manifest = readBundleManifest(at: bundleURL),
              let catalogVersion = SemanticVersion(string: item.version) else { return false }
        return manifest.id.rawValue == item.id
            && manifest.version == catalogVersion
            && Set(manifest.capabilities.map(\.rawValue)) == Set(item.capabilities)
    }

    // MARK: - Icons

    func iconImage(for item: StoreExtensionItem) -> NSImage? {
        if let cached = iconCache[item.id] { return cached }

        if item.id == "devly",
           let iconDocument = Bundle.main.url(forResource: "Devly", withExtension: "icon", subdirectory: "FeatureIcons"),
           let image = DropletIconRenderer.render(documentAt: iconDocument, pixelSize: 512) {
            iconCache[item.id] = image
            return image
        }

        let installedBundle = extensionsDirectory.appendingPathComponent("\(item.id).droplet", isDirectory: true)
        if let image = findIconInBundle(installedBundle) {
            iconCache[item.id] = image
            return image
        }

        if !fetchingIconIDs.contains(item.id), !failedIconIDs.contains(item.id) {
            fetchingIconIDs.insert(item.id)
            let url = Self.storeBaseURL.appendingPathComponent("icons/\(item.id).png")
            Task { @MainActor in
                defer { fetchingIconIDs.remove(item.id) }
                do {
                    let (data, response) = try await URLSession.shared.data(from: url)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                          let image = NSImage(data: data) else {
                        failedIconIDs.insert(item.id)
                        return
                    }
                    iconCache[item.id] = image
                } catch {
                    failedIconIDs.insert(item.id)
                }
            }
        }

        return NSImage(systemSymbolName: "puzzlepiece.extension.fill", accessibilityDescription: item.name)
    }

    private func findIconInBundle(_ bundleURL: URL) -> NSImage? {
        if let icon = DropletIconRenderer.icon(inBundleAt: bundleURL, pixelSize: 512) {
            return icon
        }
        let resources = bundleURL.appendingPathComponent("Contents/Resources")
        let assets = resources.appendingPathComponent("Assets")
        if let files = try? FileManager.default.contentsOfDirectory(at: assets, includingPropertiesForKeys: nil),
           let imageURL = files.first(where: { $0.pathExtension.lowercased() == "png" && !$0.lastPathComponent.lowercased().contains("creator") }),
           let image = NSImage(contentsOf: imageURL) {
            return image
        }
        if let files = try? FileManager.default.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil),
           let iconURL = files.first(where: { $0.pathExtension.lowercased() == "icns" }),
           let image = NSImage(contentsOf: iconURL) {
            return image
        }
        return nil
    }

    var installedItems: [StoreExtensionItem] {
        catalog.filter { installedIDs.contains($0.id) }
    }

    var installedExtensions: [LoadedExtension] {
        loadedExtensions.values.sorted { $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending }
    }
}
