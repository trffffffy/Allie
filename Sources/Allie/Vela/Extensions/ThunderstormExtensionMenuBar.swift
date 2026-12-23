import DroppyKit
//
//  ThunderstormExtensionMenuBar.swift
//  Droppy
//
//  Menu bar commands (`MenuBarExtra`), hosted by Droppy in its Command Center:
//
//  - Running one from the launcher, or its switch on the extension's page,
//    gives it a Command Center tile (`thunderstorm.menubar.<key>`) with its
//    icon, its title and what it last drew as its title. The switch takes the
//    tile away again.
//  - Pressing the tile builds a native menu from what the command last drew
//    (its sections, items, subtitles, icons, submenus, shortcuts and ⌥
//    alternates), pops it over the Command Center and runs the command again
//    at the same time, so the menu fills in with fresh values while it is
//    open and an item's action runs in a live process.
//  - On the manifest's interval the command refreshes in the background,
//    quietly; a failing refresh waits longer each time, up to a day. A
//    refresh that could not start (the runtime was being reinstalled) is
//    planned again, and every tile refreshes once the runtime is back.
//  - What it drew last is kept on disk, written off the main thread a
//    moment after it settles, so the tiles are back after a relaunch
//    without running anything.
//  - The command's process ends once it has finished loading and nothing
//    is waiting on it, and after two minutes however it is doing. The tile
//    is told to redraw only when its title or icon actually changed, never
//    per render; an open menu changes in place when only what its items say
//    changed, so the highlight and an open submenu stay.
//  - Removing the tile in the Command Center editor switches the command
//    off, as its switch on the extension's page does.
//
//  No status item: the Droppy icon is the only thing Droppy puts in the
//  menu bar.
//

import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
final class ThunderstormExtensionMenuBar: NSObject, NSMenuDelegate, CommandCenterTileProvider {
    static let shared = ThunderstormExtensionMenuBar()

    /// One menu bar command.
    private final class Entry {
        let key: String
        var installedExtension: ThunderstormInstalledExtension {
            didSet { resolvedIcon = nil }
        }
        var command: ThunderstormExtensionManifest.Command
        /// The last tree the command drew (the whole render).
        var tree: ThunderstormJSON? {
            didSet {
                node = Entry.menuBarNode(of: tree)
                resolvedIcon = nil
            }
        }
        /// The tree's menu bar node, parsed once per render for every reader.
        private(set) var node: ThunderstormExtensionNode?
        /// The tile's icon as the render names it, resolved once per render
        /// and menu bar appearance (resolving can look for a file).
        var resolvedIcon: (dark: Bool, image: ThunderstormExtensionImage?)?
        /// The tree came from the process running now, so its handlers work.
        var treeIsLive = false
        /// What the tile shows, rebuilt only when the render changed it.
        var tile = TileState()
        /// What `tile.icon` was made from. The tile keeps its picture when
        /// the shared image cache lets it go.
        var drawnIconIdentity: String?
        var session: ThunderstormExtensionSession?
        /// When `session` started, for the run limit.
        var sessionStartedAt: Date?
        var runDeadline: Task<Void, Never>?
        var refreshTimer: Timer?
        var failures = 0
        var lastError: String?
        var pendingPick: Pick?
        var unload: DispatchWorkItem?
        /// The last render's tree, waiting to be written.
        var save: DispatchWorkItem?
        weak var openMenu: NSMenu?

        init(key: String, installedExtension: ThunderstormInstalledExtension, command: ThunderstormExtensionManifest.Command) {
            self.key = key
            self.installedExtension = installedExtension
            self.command = command
        }

        static func menuBarNode(of tree: ThunderstormJSON?) -> ThunderstormExtensionNode? {
            guard let tree, let node = ThunderstormExtensionNode(json: tree).screen, node.type == "menubar" else { return nil }
            return node
        }
    }

    /// The icon a tile draws on its wash disc.
    enum TileIcon {
        case symbol(String)
        case image(NSImage)
        case text(String)
    }

    /// What one command's tile shows.
    struct TileState {
        var icon: TileIcon = .symbol("puzzlepiece.extension")
        /// The title the command drew last ("BTC 64,210"), if any.
        var drawnTitle: String?
        var tooltip: String?
        var failed = false
    }

    /// A chosen item, found again in a fresh tree by where it sits.
    struct Pick {
        let key: String
        /// Indexes through each level's content, from the menu bar node.
        let path: [Int]
        let title: String
        let isAlternate: Bool
    }

    private final class PickBox: NSObject {
        let pick: Pick
        init(_ pick: Pick) { self.pick = pick }
    }

    private var entries: [String: Entry] = [:]
    /// Which entry a popped menu belongs to.
    private var menuOwners: [ObjectIdentifier: String] = [:]
    /// Where each command's tile sits in the Command Center, in its SwiftUI
    /// root's coordinates: a menu opened from the keyboard opens under it.
    private var tileFrames: [String: CGRect] = [:]
    private var observers: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []
    private var isStarted = false
    /// `hide` is taking a command's tiles away itself.
    private var isHidingTiles = false

    private static let longestWait: TimeInterval = 86_400
    /// The tile's and the menu's icon edge, in points.
    private static let iconSide: CGFloat = 16
    /// A render's tree is written this long after the renders settle.
    private static let saveDelay: TimeInterval = 2
    nonisolated private static let treeWriter = DispatchQueue(label: "app.getdroppy.thunderstorm.extension.menubar-trees", qos: .utility)

    static func key(_ extensionID: String, _ commandName: String) -> String {
        extensionID + "/" + commandName
    }

    // MARK: - Lifecycle

    /// From `ThunderstormBootstrap`, at launch: the commands that were shown
    /// come back as tiles, and every switch is followed from then on.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        for name in [
            ThunderstormExtensionConfiguration.didChange,
            ThunderstormLibrary.didChange,
            .extensionStateChanged,
            // A lapsed license stops the commands and takes their tiles out;
            // a restored one brings them back.
            .licensedFeatureGateDidChange,
        ] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                withMainThreadIsolation { ThunderstormExtensionMenuBar.shared.sync() }
            })
        }
        // Icons decoded off the main thread: the tiles and an open menu
        // show them as they land.
        observers.append(NotificationCenter.default.addObserver(
            forName: ThunderstormExtensionImageCache.didLoadImages,
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation { ThunderstormExtensionMenuBar.shared.imagesDidLoad() }
        })
        // The runtime back after a reinstall or a "Try again": every tile
        // that was waiting on it refreshes now, not one interval later.
        ThunderstormExtensionRuntime.shared.$state
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard state == .ready else { return }
                self?.runtimeBecameReady()
            }
            .store(in: &cancellables)
        sync()
    }

    /// Running a menu bar command: it goes into the Command Center (staying
    /// there) and draws itself now.
    func activate(
        _ installedExtension: ThunderstormInstalledExtension,
        _ command: ThunderstormExtensionManifest.Command,
        launchType: ThunderstormExtensionLaunchOptions.LaunchType
    ) {
        let configuration = ThunderstormExtensionConfiguration.shared
        let wasShown = configuration.showsInMenuBar(installedExtension.id, command.name)
        if !wasShown {
            configuration.setShowsInMenuBar(true, installedExtension.id, command.name)
        }
        sync()
        let key = Self.key(installedExtension.id, command.name)
        guard let entry = entries[key] else { return }
        // Switched on, or run on purpose: it gets a tile even when one was
        // removed before (adoption offers a kind only once).
        if !wasShown || launchType == .userInitiated {
            placeTileIfMissing(for: key)
        }
        if !wasShown, launchType == .userInitiated {
            ThunderstormExtensionFeedback.showHUD(String(localized: "\(command.title) is in the Command Center"))
        }
        refresh(entry, launchType: launchType)
    }

    /// The extension page's switch turned off: the command stops, and its
    /// tile leaves the Command Center.
    func hide(_ installedExtension: ThunderstormInstalledExtension, _ command: ThunderstormExtensionManifest.Command) {
        ThunderstormExtensionConfiguration.shared.setShowsInMenuBar(false, installedExtension.id, command.name)
        let kind = CommandCenterTileKindID.thunderstormMenuBar(Self.key(installedExtension.id, command.name))
        let store = CommandCenterStore.shared
        let tileIDs = store.pages.flatMap { $0.tiles.filter { $0.kind == kind }.map(\.id) }
        isHidingTiles = true
        for id in tileIDs { store.removeTile(id) }
        isHidingTiles = false
        sync()
    }

    /// The last tile of a command's kind left the Command Center (removed in
    /// its editor): the command stops, and the switch on its extension's
    /// page reads off, as if it had been switched off there. The entry goes
    /// with it, so nothing refreshes a tile nobody can see. Also for a
    /// command not running right now (extensions off), so it does not come
    /// back invisible. Not while `hide` takes the tiles away itself.
    func tileKindWasRemoved(_ kindID: String) {
        let prefix = CommandCenterTileKindID.thunderstormMenuBarPrefix
        guard !isHidingTiles, kindID.hasPrefix(prefix) else { return }
        // "<extension id>/<command name>" (`key`).
        let key = kindID.dropFirst(prefix.count)
        guard let slash = key.lastIndex(of: "/") else { return }
        let extensionID = String(key[..<slash])
        let commandName = String(key[key.index(after: slash)...])
        let configuration = ThunderstormExtensionConfiguration.shared
        guard configuration.showsInMenuBar(extensionID, commandName) else { return }
        configuration.setShowsInMenuBar(false, extensionID, commandName)
        sync()
    }

    /// The commands that should be shown, there; the others gone. Off with
    /// Thunderstorm, which reads the license gate too
    /// (`ThunderstormWindowController.isOn`): unlicensed, no command runs on
    /// its interval.
    func sync() {
        let configuration = ThunderstormExtensionConfiguration.shared
        var wanted: [String: (ThunderstormInstalledExtension, ThunderstormExtensionManifest.Command)] = [:]
        if ThunderstormWindowController.isOn, configuration.isEnabled {
            for installedExtension in ThunderstormExtensionStore.shared.installed {
                for command in installedExtension.manifest.commands where command.mode == "menu-bar" {
                    guard configuration.isCommandEnabled(installedExtension, command),
                          configuration.showsInMenuBar(installedExtension.id, command.name) else { continue }
                    wanted[Self.key(installedExtension.id, command.name)] = (installedExtension, command)
                }
            }
        }
        var changed = false
        for key in Array(entries.keys) where wanted[key] == nil {
            remove(key)
            changed = true
        }
        for (key, pair) in wanted {
            if let entry = entries[key] {
                if entry.command.title != pair.1.title || entry.installedExtension.title != pair.0.title {
                    changed = true
                }
                entry.installedExtension = pair.0
                entry.command = pair.1
            } else {
                let entry = Entry(key: key, installedExtension: pair.0, command: pair.1)
                entry.tree = loadTree(entry)
                entries[key] = entry
                updateTile(entry, notifies: false)
                changed = true
                if entry.tree == nil {
                    refresh(entry, launchType: .background)
                } else {
                    scheduleRefresh(entry, after: nil)
                }
            }
        }
        guard changed else { return }
        CommandCenterTileRegistry.shared.providerDidChange()
        // A command that was in the menu bar before lands on a Droppy page
        // once; one the user then removes stays removed.
        CommandCenterStore.shared.adoptContributedKinds(tileKinds())
    }

    /// A command's tile goes. What it drew last is still written for a
    /// command switched off, so it is back as it was when switched on
    /// again; not for an uninstall (`writesTree` false), which is about to
    /// remove its folder.
    private func remove(_ key: String, writesTree: Bool = true) {
        guard let entry = entries[key] else { return }
        if writesTree, entry.save != nil { saveNow(key) }
        entries.removeValue(forKey: key)
        entry.refreshTimer?.invalidate()
        entry.unload?.cancel()
        entry.runDeadline?.cancel()
        entry.save?.cancel()
        entry.session?.stop(immediately: true)
        entry.session = nil
        tileFrames[key] = nil
        if let menu = entry.openMenu {
            menu.cancelTrackingWithoutAnimation()
        }
    }

    /// An uninstalled extension: its tiles go, and what they drew.
    func forget(_ extensionID: String) {
        var changed = false
        for key in Array(entries.keys) where key.hasPrefix(extensionID + "/") {
            remove(key, writesTree: false)
            changed = true
        }
        // A write already queued lands before the caller removes the
        // extension's folder, never after it (it would leave the folder
        // behind). The writes are a few kilobytes of JSON.
        Self.treeWriter.sync {}
        if changed { CommandCenterTileRegistry.shared.providerDidChange() }
    }

    // MARK: - Command Center tiles

    nonisolated var providerID: String { "thunderstorm.menubar" }

    func tileKinds() -> [CommandCenterTileKind] {
        let sorted = entries.values.sorted {
            $0.command.title.localizedStandardCompare($1.command.title) == .orderedAscending
        }
        return sorted.map { entry in
            let key = entry.key
            let title = entry.command.title
            let extensionTitle = entry.installedExtension.title
            return CommandCenterTileKind(
                id: .thunderstormMenuBar(key),
                title: title,
                subtitle: extensionTitle,
                symbol: Self.gallerySymbol(entry.tile.icon),
                category: .menuBarExtras,
                supportedSizes: [.small, .wide, .banner],
                defaultSize: .wide,
                keywords: [extensionTitle, String(localized: "menu bar"), String(localized: "extension")],
                isAvailable: { ThunderstormExtensionMenuBar.shared.entries[key] != nil },
                primaryAction: { context in
                    guard !context.isEditing, !context.isPreview else { return }
                    ThunderstormExtensionMenuBar.shared.openMenu(key)
                },
                makeView: { context in
                    let state = ThunderstormExtensionMenuBar.shared.entries[key]?.tile ?? TileState()
                    return AnyView(ThunderstormMenuBarCommandTile(
                        key: key,
                        title: title,
                        extensionTitle: extensionTitle,
                        state: state,
                        context: context
                    ))
                }
            )
        }
    }

    private static func gallerySymbol(_ icon: TileIcon) -> String {
        if case .symbol(let name) = icon { return name }
        return "puzzlepiece.extension"
    }

    /// Pressing a tile: the command's menu, built from what it drew last,
    /// over the Command Center, while the command runs again to refresh it.
    func openMenu(_ key: String) {
        guard let entry = entries[key] else { return }
        let menu = NSMenu(title: entry.command.title)
        menu.delegate = self
        menu.autoenablesItems = false
        menuOwners[ObjectIdentifier(menu)] = key
        build(menu, for: entry)
        entry.openMenu = menu
        refresh(entry, launchType: .userInitiated)
        // Under the tile when it was pressed from the keyboard or with
        // VoiceOver; at the pointer for a click.
        CommandCenterController.shared.popUpMenu(menu, anchor: tileFrames[key])
    }

    /// A command's tile was laid out at `frame` (its SwiftUI root's
    /// coordinates), from the tile itself.
    func noteTileFrame(_ frame: CGRect, for key: String) {
        tileFrames[key] = frame
    }

    /// A tile for `key` on a page, when there is none: on the page contributed
    /// tiles land on, else the first.
    private func placeTileIfMissing(for key: String) {
        let kindID = CommandCenterTileKindID.thunderstormMenuBar(key)
        let store = CommandCenterStore.shared
        guard !store.pages.contains(where: { $0.tiles.contains { $0.kind == kindID } }) else { return }
        let pageID = store.pages.first?.id
        store.addTile(kind: kindID, size: .wide, toPage: pageID)
    }

    // MARK: - Running the command

    private func refresh(_ entry: Entry, launchType: ThunderstormExtensionLaunchOptions.LaunchType) {
        if let session = entry.session, session.isRunning {
            // A click while a quiet refresh runs: the click's run replaces it,
            // so what the menu does may show a HUD.
            guard launchType == .userInitiated, session.isBackground else { return }
            session.stop(immediately: true)
            entry.session = nil
        }
        guard ThunderstormExtensionRuntime.shared.isReady else {
            // The runtime is being removed or installed again: the next
            // refresh is planned as usual, so the tile does not freeze.
            if launchType == .background, entry.refreshTimer == nil {
                scheduleRefresh(entry, after: nil)
            }
            return
        }
        entry.unload?.cancel()
        let key = entry.key
        let session = ThunderstormExtensionSession(
            installedExtension: entry.installedExtension,
            command: entry.command,
            presentation: .menuBar
        )
        entry.session = session
        entry.sessionStartedAt = Date()
        entry.runDeadline?.cancel()
        entry.runDeadline = Task { @MainActor [weak self, weak session] in
            try? await Task.sleep(for: .seconds(ThunderstormExtensionBackground.runLimit))
            guard !Task.isCancelled, let self, let session,
                  self.entries[key]?.session === session else { return }
            session.stop(immediately: true)
        }
        entry.treeIsLive = false
        session.onRender = { [weak self, weak session] tree in
            self?.received(tree, for: key, session: session)
        }
        session.onActivity = { [weak self, weak session] in
            self?.keepAlive(key, session: session)
        }
        session.onFinish = { [weak self, weak session] succeeded in
            self?.finished(key, session: session, succeeded: succeeded)
        }
        session.start(ThunderstormExtensionLaunchOptions(launchType: launchType))
    }

    private func received(_ tree: ThunderstormJSON, for key: String, session: ThunderstormExtensionSession?) {
        guard let session, let entry = entries[key], entry.session === session else { return }
        entry.tree = tree
        entry.treeIsLive = true
        entry.lastError = nil
        scheduleSave(entry)
        updateTile(entry)
        if let menu = entry.openMenu {
            build(menu, for: entry)
        }
        if let pick = entry.pendingPick {
            entry.pendingPick = nil
            perform(pick)
        }
        scheduleUnloadIfSettled(entry)
    }

    private func keepAlive(_ key: String, session: ThunderstormExtensionSession?) {
        guard let session, let entry = entries[key], entry.session === session else { return }
        scheduleUnloadIfSettled(entry)
    }

    /// The process ends once the command finished loading, its menu is
    /// closed and nothing is waiting on it.
    private func scheduleUnloadIfSettled(_ entry: Entry) {
        entry.unload?.cancel()
        guard entry.session != nil else { return }
        let delay: TimeInterval = entry.openMenu != nil ? 30 : (entry.pendingPick != nil ? 10 : 3)
        let key = entry.key
        let work = DispatchWorkItem { [weak self] in
            withMainThreadIsolation {
                guard let self, let entry = self.entries[key], entry.openMenu == nil, entry.pendingPick == nil else { return }
                // Signing in, in the browser, is not settled.
                if entry.session?.isAwaitingSignIn == true {
                    self.scheduleUnloadIfSettled(entry)
                    return
                }
                // Still loading keeps it running, but never past the limit a
                // background run has: a command whose fetch hangs, or that
                // never clears isLoading, gives its process back. The tile
                // keeps what it drew last.
                if self.isLoading(entry),
                   Date().timeIntervalSince(entry.sessionStartedAt ?? .distantPast) < ThunderstormExtensionBackground.runLimit {
                    self.scheduleUnloadIfSettled(entry)
                    return
                }
                entry.session?.stop()
            }
        }
        entry.unload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func finished(_ key: String, session: ThunderstormExtensionSession?, succeeded: Bool) {
        guard let session, let entry = entries[key], entry.session === session else { return }
        entry.runDeadline?.cancel()
        entry.runDeadline = nil
        entry.session = nil
        entry.sessionStartedAt = nil
        entry.pendingPick = nil
        entry.unload?.cancel()
        entry.unload = nil
        entry.treeIsLive = false
        // What it drew last goes to disk now that it is done.
        if entry.save != nil { saveNow(key) }
        if succeeded {
            entry.failures = 0
        } else {
            entry.failures += 1
            entry.lastError = session.failure
            if entry.tree == nil { updateTile(entry) }
        }
        scheduleRefresh(entry, after: succeeded)
    }

    /// The next background refresh: the manifest's interval, or longer after
    /// failures. A command without an interval refreshes only on a press.
    private func scheduleRefresh(_ entry: Entry, after succeeded: Bool?) {
        entry.refreshTimer?.invalidate()
        entry.refreshTimer = nil
        guard let interval = entry.command.intervalSeconds else { return }
        let wait = succeeded == false
            ? min(interval * pow(2, Double(entry.failures)), Self.longestWait)
            : interval
        let key = entry.key
        let timer = Timer(fire: Date().addingTimeInterval(wait), interval: 0, repeats: false) { _ in
            withMainThreadIsolation {
                let menuBar = ThunderstormExtensionMenuBar.shared
                guard let entry = menuBar.entries[key] else { return }
                entry.refreshTimer = nil
                menuBar.refresh(entry, launchType: .background)
            }
        }
        timer.tolerance = min(wait * 0.1, 60)
        RunLoop.main.add(timer, forMode: .common)
        entry.refreshTimer = timer
    }

    // MARK: - The tree

    private func menuBarNode(_ entry: Entry) -> ThunderstormExtensionNode? {
        entry.node
    }

    private func isLoading(_ entry: Entry) -> Bool {
        menuBarNode(entry)?.bool("isLoading") == true
    }

    /// The runtime is ready again: every tile that is not running and has
    /// something to refresh (an interval, or nothing drawn yet) runs now.
    private func runtimeBecameReady() {
        for entry in entries.values where entry.session == nil {
            guard entry.command.intervalSeconds != nil || entry.tree == nil else { continue }
            entry.refreshTimer?.invalidate()
            entry.refreshTimer = nil
            refresh(entry, launchType: .background)
        }
    }

    private func treeURL(_ entry: Entry) -> URL {
        ThunderstormExtensionStore.supportDirectory
            .appendingPathComponent(entry.installedExtension.id, isDirectory: true)
            .appendingPathComponent("menubar-\(entry.command.name).json")
    }

    private func loadTree(_ entry: Entry) -> ThunderstormJSON? {
        guard let data = try? Data(contentsOf: treeURL(entry)),
              let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return ThunderstormJSON(any: object)
    }

    /// Writes the tree once the renders settle, not on every one: a
    /// command re-renders on every state change.
    private func scheduleSave(_ entry: Entry) {
        entry.save?.cancel()
        let key = entry.key
        let work = DispatchWorkItem {
            withMainThreadIsolation { ThunderstormExtensionMenuBar.shared.saveNow(key) }
        }
        entry.save = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveDelay, execute: work)
    }

    private func saveNow(_ key: String) {
        guard let entry = entries[key] else { return }
        entry.save?.cancel()
        entry.save = nil
        guard let tree = entry.tree else { return }
        Self.writeTree(tree, to: treeURL(entry))
    }

    /// Serialised and written on a queue of its own, in the order asked.
    nonisolated private static func writeTree(_ tree: ThunderstormJSON, to url: URL) {
        treeWriter.async {
            guard let data = try? JSONSerialization.data(withJSONObject: tree.foundationValue) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: - The tile's state

    /// Title, tooltip and icon from the last render; the Command Center is
    /// told only when one of them changed. The icon is rebuilt only when
    /// what it is drawn from changed, and only from pictures already
    /// decoded: one still loading draws its fallback (or the extension's own
    /// icon) until `imagesDidLoad`.
    private func updateTile(_ entry: Entry, notifies: Bool = true) {
        let node = menuBarNode(entry)
        let drawn = node?.string("title").flatMap { $0.isEmpty ? nil : $0 }
        let failed = entry.tree == nil && entry.lastError != nil
        var next = entry.tile
        var changed = false
        if failed {
            if entry.drawnIconIdentity != "failed" {
                entry.drawnIconIdentity = "failed"
                next.icon = .symbol("exclamationmark.triangle")
                changed = true
            }
        } else {
            let resolved = tileImage(entry)
            // The picture it should show is on the tile already: kept, even
            // when the shared cache has let it go meanwhile.
            if entry.drawnIconIdentity != primaryIdentity(of: resolved, entry: entry) {
                let (identity, pick) = pickTileIcon(resolved, entry: entry)
                if entry.drawnIconIdentity != identity {
                    entry.drawnIconIdentity = identity
                    next.icon = tileIcon(pick)
                    changed = true
                }
            }
        }
        let tooltip = failed ? entry.lastError : node?.string("tooltip")
        if next.drawnTitle != drawn || next.tooltip != tooltip || next.failed != failed {
            next.drawnTitle = drawn
            next.tooltip = tooltip
            next.failed = failed
            changed = true
        }
        guard changed else { return }
        entry.tile = next
        if notifies { CommandCenterTileRegistry.shared.providerDidChange() }
    }

    private var isDarkMenuBar: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func tileImage(_ entry: Entry) -> ThunderstormExtensionImage? {
        let dark = isDarkMenuBar
        if let resolved = entry.resolvedIcon, resolved.dark == dark { return resolved.image }
        let image = menuBarNode(entry)?["icon"].map {
            ThunderstormExtensionImage.resolve($0, assets: entry.installedExtension.assetsDirectory, appearanceIsDark: dark)
        }
        entry.resolvedIcon = (dark, image)
        return image
    }

    /// Where a tile's picture comes from, decided without decoding anything.
    private enum IconPick {
        case symbol(String)
        case text(String)
        case image(NSImage, template: Bool)
        case fileIcon(URL)
    }

    /// What the tile shows for `image` once everything it needs is loaded.
    private func primaryIdentity(of image: ThunderstormExtensionImage?, entry: Entry) -> String {
        switch image {
        case .symbol(let name, _)?:
            if NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil { return "symbol:" + name }
        case .text(let text)?:
            return "text:" + text
        case .file(let url, let tint, _)?:
            return fileIdentity(url, template: tint == .primary || tint == .secondary)
        case .remote(let url, _, _)?:
            return Self.remoteIdentity(url)
        case .fileIcon(let url)?:
            return "fileIcon:" + url.path
        default:
            break
        }
        return ownIdentity(entry)
    }

    /// What the tile can show now: the drawn icon when its picture is
    /// decoded, else its fallback, else the extension's own icon, else a
    /// puzzle piece. A picture not decoded yet is asked for, and lands
    /// through `imagesDidLoad`.
    private func pickTileIcon(_ image: ThunderstormExtensionImage?, entry: Entry) -> (String, IconPick) {
        let cache = ThunderstormExtensionImageCache.shared
        let pixels = cache.pixels(forPoints: Self.iconSide)
        switch image {
        case .symbol(let name, _)?:
            if NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil { return ("symbol:" + name, .symbol(name)) }
        case .text(let text)?:
            return ("text:" + text, .text(text))
        case .file(let url, let tint, _)?:
            let template = tint == .primary || tint == .secondary
            if let picture = cache.image(file: url, pixels: pixels) {
                return (fileIdentity(url, template: template), .image(picture, template: template))
            }
        case .remote(let url, _, let fallback)?:
            if let picture = remotePicture(url, pixels: pixels) {
                return (Self.remoteIdentity(url), .image(picture, template: false))
            }
            if let fallback { return pickTileIcon(fallback, entry: entry) }
        case .fileIcon(let url)?:
            return ("fileIcon:" + url.path, .fileIcon(url))
        default:
            break
        }
        if let own = ThunderstormExtensionCommandProvider.extensionImage(
            entry.installedExtension,
            side: Self.iconSide,
            dark: isDarkMenuBar
        ) {
            return (ownIdentity(entry), .image(own, template: false))
        }
        return ("symbol:puzzlepiece.extension", .symbol("puzzlepiece.extension"))
    }

    /// The tile's icon from a pick: a copy at the wash disc's size, so the
    /// shared picture is never resized under another user of it.
    private func tileIcon(_ pick: IconPick) -> TileIcon {
        switch pick {
        case .symbol(let name):
            return .symbol(name)
        case .text(let text):
            return .text(text)
        case .image(let picture, let template):
            guard let image = picture.copy() as? NSImage else { return .symbol("puzzlepiece.extension") }
            image.size = fitted(image.size, side: Self.iconSide)
            image.isTemplate = template
            return .image(image)
        case .fileIcon(let url):
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: Self.iconSide, height: Self.iconSide)
            return .image(icon)
        }
    }

    private func fileIdentity(_ url: URL, template: Bool) -> String {
        // An update can replace the file at the same path.
        "file:\(url.path):\(template):\(ThunderstormExtensionStore.shared.revision)"
    }

    private func ownIdentity(_ entry: Entry) -> String {
        let custom = ThunderstormExtensionConfiguration.shared.customIcon(entry.installedExtension.id)
        return "own:\(entry.installedExtension.id):\(isDarkMenuBar):"
            + (custom.map { $0.symbol + "/" + $0.color } ?? "file")
            + ":\(ThunderstormExtensionStore.shared.revision)"
    }

    private static func remoteIdentity(_ url: URL) -> String {
        // A `data:` image can be long and change every render: its hash.
        url.scheme == "data" ? "data:\(url.absoluteString.hashValue)" : "remote:" + url.absoluteString
    }

    private func fitted(_ size: NSSize, side: CGFloat) -> NSSize {
        guard size.width > 0, size.height > 0 else { return NSSize(width: side, height: side) }
        let scale = side / max(size.width, size.height)
        return NSSize(width: size.width * scale, height: size.height * scale)
    }

    /// A web or `data:` picture at `pixels`, if decoded; asked for otherwise.
    private func remotePicture(_ url: URL, pixels: Int) -> NSImage? {
        let cache = ThunderstormExtensionImageCache.shared
        if url.scheme == "data" {
            return cache.image(dataURI: url.absoluteString, pixels: pixels)
        }
        return cache.image(remote: url, pixels: pixels)
    }

    /// Pictures landed: the tiles that waited on one show it, and an open
    /// menu updates in place.
    private func imagesDidLoad() {
        for entry in entries.values {
            updateTile(entry)
            if let menu = entry.openMenu {
                build(menu, for: entry)
            }
        }
    }

    // MARK: - Menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let key = menuOwners[ObjectIdentifier(menu)], let entry = entries[key] else { return }
        build(menu, for: entry)
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard let key = menuOwners[ObjectIdentifier(menu)], let entry = entries[key] else { return }
        entry.openMenu = menu
        // The command runs again as the menu opens; the menu fills in.
        refresh(entry, launchType: .userInitiated)
    }

    func menuDidClose(_ menu: NSMenu) {
        guard let key = menuOwners.removeValue(forKey: ObjectIdentifier(menu)) else { return }
        guard let entry = entries[key] else { return }
        if entry.openMenu === menu { entry.openMenu = nil }
        scheduleUnloadIfSettled(entry)
    }

    /// The command's menu from what it drew last. A menu on screen whose
    /// items only say something new (a title, a subtitle, an icon, a
    /// shortcut) changes in place: rebuilding it while the pointer is on it
    /// lost the highlight and closed an open submenu on every render.
    private func build(_ menu: NSMenu, for entry: Entry) {
        let fresh = NSMenu(title: menu.title)
        fresh.autoenablesItems = false
        fill(fresh, for: entry)
        if !menu.items.isEmpty, Self.sameShape(menu.items, fresh.items) {
            Self.update(menu.items, from: fresh.items)
            return
        }
        menu.removeAllItems()
        for item in fresh.items {
            fresh.removeItem(item)
            menu.addItem(item)
        }
    }

    /// Same items in the same places: kinds, submenus and actions alike.
    private static func sameShape(_ current: [NSMenuItem], _ fresh: [NSMenuItem]) -> Bool {
        guard current.count == fresh.count else { return false }
        for (item, source) in zip(current, fresh) {
            guard item.isSeparatorItem == source.isSeparatorItem,
                  item.isSectionHeader == source.isSectionHeader,
                  item.isAlternate == source.isAlternate,
                  (item.action == nil) == (source.action == nil),
                  (item.submenu == nil) == (source.submenu == nil) else { return false }
            if let submenu = item.submenu, let freshSubmenu = source.submenu,
               !sameShape(submenu.items, freshSubmenu.items) {
                return false
            }
        }
        return true
    }

    /// Copies what each fresh item says onto the item on screen.
    private static func update(_ current: [NSMenuItem], from fresh: [NSMenuItem]) {
        for (item, source) in zip(current, fresh) where !item.isSeparatorItem {
            if item.title != source.title { item.title = source.title }
            if item.attributedTitle != source.attributedTitle { item.attributedTitle = source.attributedTitle }
            item.image = source.image
            if item.toolTip != source.toolTip { item.toolTip = source.toolTip }
            if item.keyEquivalent != source.keyEquivalent { item.keyEquivalent = source.keyEquivalent }
            if item.keyEquivalentModifierMask != source.keyEquivalentModifierMask {
                item.keyEquivalentModifierMask = source.keyEquivalentModifierMask
            }
            if item.isEnabled != source.isEnabled { item.isEnabled = source.isEnabled }
            item.representedObject = source.representedObject
            if let submenu = item.submenu, let freshSubmenu = source.submenu {
                if submenu.title != freshSubmenu.title { submenu.title = freshSubmenu.title }
                update(submenu.items, from: freshSubmenu.items)
            }
        }
    }

    private func fill(_ menu: NSMenu, for entry: Entry) {
        guard let node = menuBarNode(entry), !node.content.isEmpty else {
            let placeholder: String
            if entry.lastError != nil, entry.tree == nil {
                placeholder = String(localized: "This command could not run.")
            } else if entry.session != nil || isLoading(entry) {
                placeholder = String(localized: "Loading…")
            } else {
                placeholder = String(localized: "Nothing to show")
            }
            let item = NSMenuItem(title: placeholder, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            return
        }
        addEntries(node.content, to: menu, path: [], entry: entry)
        // A trailing separator left by the last section goes.
        while let last = menu.items.last, last.isSeparatorItem { menu.removeItem(last) }
    }

    private func addEntries(_ nodes: [ThunderstormExtensionNode], to menu: NSMenu, path: [Int], entry: Entry) {
        for (index, node) in nodes.enumerated() {
            let nodePath = path + [index]
            switch node.type {
            case "menubar-item":
                let primary = menuItem(node, path: nodePath, entry: entry, isAlternate: false)
                menu.addItem(primary)
                // Held ⌥ shows the alternate in its place: the same key,
                // with ⌥ added.
                if let alternate = node.slot("alternate"), alternate.type == "menubar-item" {
                    let item = menuItem(alternate, path: nodePath, entry: entry, isAlternate: true)
                    item.keyEquivalent = primary.keyEquivalent
                    item.keyEquivalentModifierMask = primary.keyEquivalentModifierMask.union(.option)
                    item.isAlternate = true
                    menu.addItem(item)
                }
            case "menubar-section":
                if let last = menu.items.last, !last.isSeparatorItem { menu.addItem(.separator()) }
                if let title = node.string("title"), !title.isEmpty {
                    menu.addItem(NSMenuItem.sectionHeader(title: title))
                }
                addEntries(node.content, to: menu, path: nodePath, entry: entry)
                if index < nodes.count - 1, let last = menu.items.last, !last.isSeparatorItem {
                    menu.addItem(.separator())
                }
            case "menubar-submenu":
                let row = NSMenuItem(title: node.string("title") ?? "", action: nil, keyEquivalent: "")
                row.image = menuImage(resolvedIcon(node, entry))
                let submenu = NSMenu(title: row.title)
                submenu.autoenablesItems = false
                addEntries(node.content, to: submenu, path: nodePath, entry: entry)
                while let last = submenu.items.last, last.isSeparatorItem { submenu.removeItem(last) }
                row.submenu = submenu
                menu.addItem(row)
            case "menubar-separator":
                if let last = menu.items.last, !last.isSeparatorItem { menu.addItem(.separator()) }
            default:
                addEntries(node.content, to: menu, path: nodePath, entry: entry)
            }
        }
    }

    private func resolvedIcon(_ node: ThunderstormExtensionNode, _ entry: Entry) -> ThunderstormExtensionImage? {
        guard let icon = node["icon"], !icon.isNull else { return nil }
        return ThunderstormExtensionImage.resolve(
            ThunderstormExtensionTooltip.split(icon).value,
            assets: entry.installedExtension.assetsDirectory,
            appearanceIsDark: isDarkMenuBar
        )
    }

    private func menuItem(_ node: ThunderstormExtensionNode, path: [Int], entry: Entry, isAlternate: Bool) -> NSMenuItem {
        let title = node.string("title") ?? ""
        let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = PickBox(Pick(key: entry.key, path: path, title: title, isAlternate: isAlternate))
        if let subtitle = node.string("subtitle"), !subtitle.isEmpty {
            let attributed = NSMutableAttributedString(string: title, attributes: [.font: NSFont.menuFont(ofSize: 0)])
            attributed.append(NSAttributedString(string: "  " + subtitle, attributes: [
                .font: NSFont.menuFont(ofSize: 0),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]))
            item.attributedTitle = attributed
        }
        item.image = menuImage(resolvedIcon(node, entry))
        item.toolTip = node.string("tooltip")
        if let (equivalent, modifiers) = Self.keyEquivalent(node["shortcut"]) {
            item.keyEquivalent = equivalent
            item.keyEquivalentModifierMask = modifiers
        } else {
            item.keyEquivalentModifierMask = []
        }
        // An item without an action is shown, not chosen.
        item.isEnabled = node.handler("onAction") != nil
        return item
    }

    private func menuImage(_ image: ThunderstormExtensionImage?) -> NSImage? {
        guard let image else { return nil }
        let side: CGFloat = 16
        switch image {
        case .symbol(let name, let tint):
            guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
            var configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            if let tint, tint != .primary, tint != .secondary {
                configuration = configuration.applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(tint)]))
                return symbol.withSymbolConfiguration(configuration)
            }
            let template = symbol.withSymbolConfiguration(configuration)
            template?.isTemplate = true
            return template
        case .file(let url, _, _):
            let cache = ThunderstormExtensionImageCache.shared
            guard let loaded = cache.image(file: url, pixels: cache.pixels(forPoints: side))?.copy() as? NSImage else { return nil }
            loaded.size = fitted(loaded.size, side: side)
            return loaded
        case .remote(let url, _, let fallback):
            let pixels = ThunderstormExtensionImageCache.shared.pixels(forPoints: side)
            guard let loaded = remotePicture(url, pixels: pixels)?.copy() as? NSImage else {
                // Its fallback while it loads, or when it cannot.
                return fallback.flatMap { menuImage($0) }
            }
            loaded.size = fitted(loaded.size, side: side)
            return loaded
        case .fileIcon(let url):
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: side, height: side)
            return icon
        case .color(let color):
            return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                NSColor(color).setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 3, dy: 3)).fill()
                return true
            }
        case .text, .none:
            return nil
        }
    }

    /// A shortcut as a menu's key equivalent.
    private static func keyEquivalent(_ shortcut: ThunderstormJSON?) -> (String, NSEvent.ModifierFlags)? {
        guard let shortcut else { return nil }
        let value = shortcut["macOS"] ?? shortcut
        guard let key = value["key"]?.string, !key.isEmpty else { return nil }
        func function(_ code: Int) -> String { String(Character(UnicodeScalar(UInt32(code)) ?? " ")) }
        let named: [String: String] = [
            "return": "\r", "enter": "\r", "tab": "\t", "space": " ", "escape": "\u{1B}",
            "delete": "\u{8}", "backspace": "\u{8}", "deleteForward": function(NSDeleteFunctionKey),
            "arrowUp": function(NSUpArrowFunctionKey), "arrowDown": function(NSDownArrowFunctionKey),
            "arrowLeft": function(NSLeftArrowFunctionKey), "arrowRight": function(NSRightArrowFunctionKey),
            "pageUp": function(NSPageUpFunctionKey), "pageDown": function(NSPageDownFunctionKey),
            "home": function(NSHomeFunctionKey), "end": function(NSEndFunctionKey),
        ]
        let equivalent: String
        if let special = named[key] {
            equivalent = special
        } else if key.count == 1 {
            equivalent = key.lowercased()
        } else {
            return nil
        }
        var modifiers: NSEvent.ModifierFlags = []
        for modifier in (value["modifiers"]?.array ?? []).compactMap(\.string) {
            switch modifier {
            case "cmd": modifiers.insert(.command)
            case "shift": modifiers.insert(.shift)
            case "opt": modifiers.insert(.option)
            case "ctrl": modifiers.insert(.control)
            default: break
            }
        }
        return (equivalent, modifiers)
    }

    // MARK: - Choosing

    @objc private func choose(_ sender: NSMenuItem) {
        guard let pick = (sender.representedObject as? PickBox)?.pick, let entry = entries[pick.key] else { return }
        if entry.treeIsLive, entry.session?.isRunning == true {
            perform(pick)
        } else {
            // The click's run has not drawn yet: the action waits for it.
            entry.pendingPick = pick
            if entry.session?.isRunning != true {
                refresh(entry, launchType: .userInitiated)
            }
        }
        scheduleUnloadIfSettled(entry)
    }

    /// Runs the chosen item's action in the live process, found again by
    /// where it sits, or by its title when the menu moved.
    private func perform(_ pick: Pick) {
        guard let entry = entries[pick.key], let session = entry.session, let root = menuBarNode(entry) else { return }
        var node: ThunderstormExtensionNode? = root
        for index in pick.path {
            guard let current = node, current.content.indices.contains(index) else { node = nil; break }
            node = current.content[index]
        }
        if pick.isAlternate { node = node?.slot("alternate") }
        if node?.string("title") != pick.title {
            node = Self.find(title: pick.title, in: root, alternate: pick.isAlternate)
        }
        guard let handler = node?.handler("onAction") else { return }
        session.call(handler, [["type": "left-click"]])
    }

    private static func find(title: String, in node: ThunderstormExtensionNode, alternate: Bool) -> ThunderstormExtensionNode? {
        for child in node.content {
            if child.type == "menubar-item" {
                let candidate = alternate ? child.slot("alternate") : child
                if candidate?.string("title") == title { return candidate }
            }
            if let found = find(title: title, in: child, alternate: alternate) { return found }
        }
        return nil
    }
}
