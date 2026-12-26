import DroppyKit
//
//  ThunderstormExtensionCommandProvider.swift
//  Droppy
//
//  Installed extensions' commands in Thunderstorm's search, found by their
//  title, their extension's name and their keywords like any other command.
//  Return runs the command inside the launcher (`ThunderstormSearchModel.
//  openExtensionCommand`); its icon is the command's or the extension's own,
//  or the custom one set on the extension's page.
//
//  Only while extensions are on (`ThunderstormExtensionConfiguration`), and
//  only the commands switched on: a manifest's `disabledByDefault` starts a
//  command off until its extension's page turns it on. A command that set
//  a subtitle for itself (`updateCommandMetadata`) wears it.
//

import AppKit
import Foundation
import Observation

@MainActor
final class ThunderstormExtensionCommandProvider: ThunderstormLibraryProvider {
    static let shared = ThunderstormExtensionCommandProvider()

    let commandPrefix = "extension"

    /// Set by the launcher: runs a command inside it.
    var launch: ((ThunderstormInstalledExtension, ThunderstormExtensionManifest.Command, ThunderstormExtensionLaunchOptions) -> Void)?

    /// The store and the Raycast import, found from the launcher itself, so
    /// nobody has to know extensions live under Thunderstorm's settings.
    static let storeCommandID = "extension:store"
    static let importCommandID = "extension:importRaycast"

    private var configurationObserver: NSObjectProtocol?
    private var libraryObserver: NSObjectProtocol?

    private init() {
        customIcons.countLimit = 128
        customIconSnapshot = ThunderstormExtensionConfiguration.shared.records.compactMapValues(\.icon)
        storeRevision = ThunderstormExtensionStore.shared.revision
        // A switched-off command or a custom icon changes what the rows show.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: ThunderstormExtensionConfiguration.didChange,
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                ThunderstormExtensionCommandProvider.shared.configurationDidChange()
                ThunderstormLibrary.notifyChanged()
            }
        }
        // An install, update or removal can replace artwork at the same path.
        libraryObserver = NotificationCenter.default.addObserver(
            forName: ThunderstormLibrary.didChange,
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                ThunderstormExtensionCommandProvider.shared.libraryDidChange()
            }
        }
    }

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        var descriptors = [
            ThunderstormCommandDescriptor(
                id: Self.storeCommandID,
                title: String(localized: "Extension Store"),
                subtitle: "Vela",
                detail: String(localized: "Browse and install extensions for Vela."),
                symbolName: "puzzlepiece.extension",
                keywords: ["extensions", "store", "install", "browse", "raycast", "plugins"],
                rankingBias: 20
            )
        ]
        if FileManager.default.fileExists(atPath: ThunderstormExtensionStore.raycastExtensionsDirectory.path) {
            descriptors.append(ThunderstormCommandDescriptor(
                id: Self.importCommandID,
                title: String(localized: "Import Raycast Extensions"),
                subtitle: "Vela",
                detail: String(localized: "Bring every extension installed in Raycast into Vela."),
                symbolName: "square.and.arrow.down",
                keywords: ["raycast", "import", "extensions", "migrate"],
                rankingBias: 20
            ))
        }
        return descriptors + installedCommandDescriptors
    }

    private var installedCommandDescriptors: [ThunderstormCommandDescriptor] {
        let configuration = ThunderstormExtensionConfiguration.shared
        guard configuration.isEnabled else { return [] }
        return ThunderstormExtensionStore.shared.installed.flatMap { installedExtension in
            installedExtension.launchableCommands
                .filter { configuration.isCommandEnabled(installedExtension, $0) }
                .map { command in
                    let subtitle = configuration.subtitle(installedExtension.id, command.name)
                    return ThunderstormCommandDescriptor(
                        id: Self.commandID(installedExtension, command),
                        title: command.title,
                        subtitle: subtitle ?? installedExtension.title,
                        detail: command.subtitle ?? command.description ?? installedExtension.title,
                        symbolName: "puzzlepiece.extension",
                        keywords: [installedExtension.title, command.name] + (command.keywords ?? []),
                        rankingBias: 40
                    )
                }
        }
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        switch commandID {
        case Self.storeCommandID:
            return { Self.openExtensionsPage() }
        case Self.importCommandID:
            // The page shows the import's progress and what came across.
            return {
                Self.openExtensionsPage()
                Task {
                    guard await ThunderstormExtensionConfiguration.shared.enable() else { return }
                    await ThunderstormExtensionStore.shared.importAllFromRaycast()
                }
            }
        default:
            break
        }
        guard resolve(commandID) != nil else { return nil }
        return {
            guard let (installedExtension, command) = ThunderstormExtensionCommandProvider.shared.resolve(commandID) else { return }
            ThunderstormExtensionLauncher.launch(installedExtension, command)
        }
    }

    /// Settings, on Thunderstorm's Extensions page.
    static func openExtensionsPage() {
        AppDelegate.openVelaSettingsPage(
            pageID: ThunderstormSettingsPages.extensions,
            title: String(localized: "Extensions")
        )
    }

    static func commandID(_ installedExtension: ThunderstormInstalledExtension, _ command: ThunderstormExtensionManifest.Command) -> String {
        "extension:" + installedExtension.id + "/" + command.name
    }

    /// The installed extension and command an id names, whether or not it
    /// may run right now (`ThunderstormExtensionLauncher.refusal`): the entry
    /// store asks this to know what is gone for good.
    func resolve(_ commandID: String) -> (ThunderstormInstalledExtension, ThunderstormExtensionManifest.Command)? {
        guard owns(commandID) else { return nil }
        let payload = payload(of: commandID)
        guard let slash = payload.lastIndex(of: "/") else { return nil }
        let extensionID = String(payload[..<slash])
        let commandName = String(payload[payload.index(after: slash)...])
        guard let installedExtension = ThunderstormExtensionStore.shared.installedExtension(id: extensionID),
              let command = installedExtension.manifest.commands.first(where: { $0.name == commandName }) else { return nil }
        return (installedExtension, command)
    }

    // MARK: Icons
    //
    // A row, a Settings tile or a Command Center tile asks for an icon in its
    // body, so asking never touches the disk: a command's or extension's
    // icon file is found once, off the main thread, and decoded at the size
    // it is drawn at by `ThunderstormExtensionImageCache`, which wakes the
    // bodies that asked when it lands. A custom icon (an SF Symbol on a
    // colour tile) is drawn as asked, it is a few vector strokes.

    /// What a row or tile shows for an icon now.
    enum IconLookup {
        case ready(NSImage)
        /// Being read; `loadIcon(forCommandID:)` waits for it.
        case loading
        /// Nothing of its own: the row's symbol.
        case noIcon
    }

    /// The file an icon request is drawn from, once found.
    private enum IconFile: Sendable {
        case file(URL)
        case missing
    }

    /// Wakes every row and tile that drew an extension icon when a custom
    /// icon changes or the installed extensions do.
    @MainActor
    @Observable
    final class IconRevision {
        var value: UInt64 = 0
    }

    let iconRevision = IconRevision()

    private var iconFiles: [String: IconFile] = [:]
    private var resolvingIcons: [String: Task<Void, Never>] = [:]
    /// Bumped when the installed extensions change: a file found before it
    /// does not land after it.
    private var iconGeneration = 0
    private let customIcons = NSCache<NSString, NSImage>()
    private var customIconSnapshot: [String: ThunderstormExtensionCustomIcon] = [:]
    private var storeRevision = 0
    private var warmTask: Task<Void, Never>?

    /// The row icon of a command id this provider owns, in the launcher's
    /// own appearance: what is cached, never any file work.
    func iconLookup(forCommandID commandID: String) -> IconLookup {
        guard let request = rowRequest(commandID) else { return .noIcon }
        if let custom = ThunderstormExtensionConfiguration.shared.customIcon(request.extensionID) {
            return .ready(customImage(custom, side: request.side))
        }
        return lookup(request.key, side: request.side, dark: request.dark) {
            guard let (installedExtension, command) = self.resolve(commandID) else { return nil }
            return (installedExtension, [command.icon, installedExtension.manifest.icon])
        }
    }

    /// The row icon, if one is cached right now.
    func icon(forCommandID commandID: String) -> NSImage? {
        if case .ready(let image) = iconLookup(forCommandID: commandID) { return image }
        return nil
    }

    /// The row icon once it is read and decoded; nil when the command has
    /// none of its own.
    func loadIcon(forCommandID commandID: String) async -> NSImage? {
        switch iconLookup(forCommandID: commandID) {
        case .ready(let image): return image
        case .noIcon: return nil
        case .loading: break
        }
        guard let request = rowRequest(commandID) else { return nil }
        return await loadFile(request.key, side: request.side)
    }

    /// An extension's icon for Settings and the Command Center: its custom
    /// tile, else the icon `iconName` names (a command's), else its own, at
    /// `side` points in the variant for `dark`. Only what is cached: a miss
    /// returns nil while the icon is read and decoded off the main thread,
    /// and a view body that asked is woken when it lands.
    static func extensionImage(
        _ installedExtension: ThunderstormInstalledExtension,
        iconName: String? = nil,
        side: CGFloat,
        dark: Bool
    ) -> NSImage? {
        if case .ready(let image) = shared.extensionLookup(installedExtension, iconName: iconName, side: side, dark: dark) {
            return image
        }
        return nil
    }

    /// `extensionImage`, once read and decoded.
    static func loadExtensionImage(
        _ installedExtension: ThunderstormInstalledExtension,
        iconName: String? = nil,
        side: CGFloat,
        dark: Bool
    ) async -> NSImage? {
        switch shared.extensionLookup(installedExtension, iconName: iconName, side: side, dark: dark) {
        case .ready(let image): return image
        case .noIcon: return nil
        case .loading: break
        }
        return await shared.loadFile(Self.extensionKey(installedExtension, iconName: iconName, dark: dark), side: side)
    }

    /// Reads every installed command's row icon ahead of the launcher, one
    /// at a time and off the main thread, so its first open draws real
    /// icons instead of symbols that swap. From `ThunderstormExtensionsFeature`.
    func warmIcons() {
        warmTask?.cancel()
        warmTask = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            let configuration = ThunderstormExtensionConfiguration.shared
            guard !Task.isCancelled, let self, ThunderstormWindowController.isOn, configuration.isEnabled else { return }
            for installedExtension in ThunderstormExtensionStore.shared.installed {
                for command in installedExtension.launchableCommands where configuration.isCommandEnabled(installedExtension, command) {
                    guard !Task.isCancelled else { return }
                    _ = await self.loadIcon(forCommandID: Self.commandID(installedExtension, command))
                }
            }
        }
    }

    private struct RowRequest {
        let key: String
        let extensionID: String
        let side: CGFloat
        let dark: Bool
    }

    /// A command's row request, from its id alone (no lookup of the
    /// installed list): nil for the store and import commands.
    private func rowRequest(_ commandID: String) -> RowRequest? {
        guard owns(commandID) else { return nil }
        let payload = payload(of: commandID)
        guard let slash = payload.lastIndex(of: "/") else { return nil }
        let dark = ThunderstormWindowController.shared.launcherIsDark
        return RowRequest(
            key: "command|" + commandID + (dark ? "|dark" : "|light"),
            extensionID: String(payload[..<slash]),
            side: ThunderstormStyle.Metric.listIcon,
            dark: dark
        )
    }

    private static func extensionKey(_ installedExtension: ThunderstormInstalledExtension, iconName: String?, dark: Bool) -> String {
        "extension|" + installedExtension.id + "|" + (iconName ?? "") + (dark ? "|dark" : "|light")
    }

    private func extensionLookup(
        _ installedExtension: ThunderstormInstalledExtension,
        iconName: String?,
        side: CGFloat,
        dark: Bool
    ) -> IconLookup {
        if let custom = ThunderstormExtensionConfiguration.shared.customIcon(installedExtension.id) {
            return .ready(customImage(custom, side: side))
        }
        return lookup(Self.extensionKey(installedExtension, iconName: iconName, dark: dark), side: side, dark: dark) {
            (installedExtension, [iconName, installedExtension.manifest.icon])
        }
    }

    /// A request's icon: its file's cached picture, or the file found (and
    /// then decoded) off the main thread. `source` names the extension and
    /// the icon names to try, in order; it runs once per request.
    private func lookup(
        _ key: String,
        side: CGFloat,
        dark: Bool,
        source: () -> (ThunderstormInstalledExtension, [String?])?
    ) -> IconLookup {
        // A body that drew an icon redraws when a custom one changes.
        _ = iconRevision.value
        let images = ThunderstormExtensionImageCache.shared
        switch iconFiles[key] {
        case .file(let url)?:
            return images.image(file: url, pixels: images.pixels(forPoints: side)).map(IconLookup.ready) ?? .loading
        case .missing?:
            return .noIcon
        case nil:
            guard let (installedExtension, names) = source() else {
                iconFiles[key] = .missing
                return .noIcon
            }
            var seen = Set<String>()
            let candidates = names.compactMap { $0 }.filter { !$0.isEmpty && seen.insert($0).inserted }
            guard !candidates.isEmpty else {
                iconFiles[key] = .missing
                return .noIcon
            }
            // Woken when the file is found and decoded.
            _ = images.signal.revision
            findFile(key, installedExtension, candidates, side: side, dark: dark)
            return .loading
        }
    }

    /// Finds a request's file off the main thread, then decodes it at
    /// `side`, which wakes the bodies that asked.
    private func findFile(_ key: String, _ installedExtension: ThunderstormInstalledExtension, _ names: [String], side: CGFloat, dark: Bool) {
        guard resolvingIcons[key] == nil else { return }
        let generation = iconGeneration
        resolvingIcons[key] = Task { [weak self] in
            let file = await Task.detached(priority: .userInitiated) {
                ThunderstormExtensionCommandProvider.iconFile(installedExtension, names, dark: dark)
            }.value
            guard let self, self.iconGeneration == generation else { return }
            self.resolvingIcons[key] = nil
            self.iconFiles[key] = file
            let images = ThunderstormExtensionImageCache.shared
            if case .file(let url) = file {
                _ = await images.loadImage(file: url, pixels: images.pixels(forPoints: side))
            } else {
                images.wake()
            }
        }
    }

    /// Waits for a request's file to be found and decoded.
    private func loadFile(_ key: String, side: CGFloat) async -> NSImage? {
        if let finding = resolvingIcons[key] { await finding.value }
        guard case .file(let url)? = iconFiles[key] else { return nil }
        let images = ThunderstormExtensionImageCache.shared
        return await images.loadImage(file: url, pixels: images.pixels(forPoints: side))
    }

    /// The first of `names` that is a file in the extension's assets, in
    /// the variant for `dark`.
    nonisolated private static func iconFile(_ installedExtension: ThunderstormInstalledExtension, _ names: [String], dark: Bool) -> IconFile {
        for name in names {
            if let url = installedExtension.iconURL(for: name, dark: dark) { return .file(url) }
        }
        return .missing
    }

    private func customImage(_ custom: ThunderstormExtensionCustomIcon, side: CGFloat) -> NSImage {
        let key = "\(custom.symbol)|\(custom.color)|\(side)" as NSString
        if let cached = customIcons.object(forKey: key) { return cached }
        let image = custom.image(side: side)
        customIcons.setObject(image, forKey: key)
        return image
    }

    /// A custom icon set or taken away: what was drawn redraws.
    private func configurationDidChange() {
        let icons = ThunderstormExtensionConfiguration.shared.records.compactMapValues(\.icon)
        guard icons != customIconSnapshot else { return }
        customIconSnapshot = icons
        iconRevision.value &+= 1
    }

    /// The installed extensions changed (an install, an update, a removal,
    /// a rebuilt developer folder): their files are found and decoded again.
    /// Nothing else in the library touches icons.
    private func libraryDidChange() {
        let revision = ThunderstormExtensionStore.shared.revision
        guard revision != storeRevision else { return }
        storeRevision = revision
        iconGeneration &+= 1
        iconFiles.removeAll()
        resolvingIcons.removeAll()
        ThunderstormExtensionImageCache.shared.removeAll()
        iconRevision.value &+= 1
        warmIcons()
    }
}
