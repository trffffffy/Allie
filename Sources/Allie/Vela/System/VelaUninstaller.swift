import DroppyKit
//
//  ThunderstormUninstaller.swift
//  Droppy
//
//  Uninstalling an app with what it left behind, from the launcher.
//  "Uninstall…" on an app row (or "uninstall <name>" in search) opens a
//  review screen (`ThunderstormUninstallReviewScreen`) listing the app and
//  every file it left behind, each with a checkbox, its size and where it
//  is. Return asks once in the glass dialog; then the app is quit and it and
//  the checked files go to the Trash. The status pill offers Put Back, which
//  returns every item to where it was.
//
//  Finding and moving the files is Droppy's shared uninstaller
//  (`AppUninstallScanner`, `AppUninstaller`), the same one Cleaner and the
//  shelf use, so an uninstall finds and moves the same files from
//  everywhere. What stays here is the launcher's own part: its screens, its
//  review state, and the launcher data it keeps about an app (alias, hotkey,
//  favourite), which goes with the app and comes back with Put Back.
//

import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

@MainActor
enum ThunderstormUninstaller {
    // MARK: Entry points

    static func register() {
        ThunderstormScreens.register(id: ThunderstormSystemCommands.uninstallerScreenID) {
            ThunderstormUninstallPickerScreen()
        }
        // Whichever feature uninstalled the app, the launcher forgets it and
        // gets it back with Put Back.
        AppUninstaller.observeRemovals(id: "thunderstorm") { removal in
            forgetLauncherData(for: removal)
        }
    }

    /// The review screen for the app at `url`, pushed on the launcher (opened
    /// first when it is not up).
    static func review(appAt url: URL) {
        let controller = ThunderstormWindowController.shared
        controller.push(ThunderstormUninstallReviewScreen(appURL: url))
    }

    /// The list of apps to choose one to uninstall.
    static func chooseApp() {
        let controller = ThunderstormWindowController.shared
        if controller.isVisible, !controller.isClosing {
            controller.push(ThunderstormUninstallPickerScreen())
        } else {
            controller.toggleStandaloneScreen(id: ThunderstormSystemCommands.uninstallerScreenID)
        }
    }

    /// Whether the row's app can be uninstalled from here at all.
    nonisolated static func canUninstall(_ url: URL) -> Bool {
        AppUninstallScanner.mayOffer(url)
    }

    /// The apps installed in the Applications folders, for the chooser.
    nonisolated static func installedApps() -> [URL] {
        let fileManager = FileManager.default
        var folders = [URL(fileURLWithPath: "/Applications", isDirectory: true)]
        if let userApplications = fileManager.urls(for: .applicationDirectory, in: .userDomainMask).first {
            folders.append(userApplications)
        }
        var apps: [URL] = []
        for folder in folders {
            let children = (try? fileManager.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
            apps += children.filter { $0.pathExtension.lowercased() == "app" && canUninstall($0) }
        }
        return apps.sorted {
            $0.deletingPathExtension().lastPathComponent.localizedCaseInsensitiveCompare(
                $1.deletingPathExtension().lastPathComponent
            ) == .orderedAscending
        }
    }

    // MARK: Launcher data

    /// The app left: its row leaves the results, and unless another copy
    /// still answers to it, its alias, hotkey and favourite go too. Answers
    /// what gives them back.
    private static func forgetLauncherData(for removal: AppUninstallRemoval) -> (@MainActor @Sendable () -> Void)? {
        rescanApplications()
        guard !removal.anotherCopyInstalled else {
            return { rescanApplications() }
        }
        let appURL = removal.appURL
        let entryID = ThunderstormEntryID.app(path: appURL.path, bundleIdentifier: removal.bundleIdentifier)
        let entryRecord = ThunderstormEntryStore.shared.record(for: entryID)
        let wasFavorite = ThunderstormFavoritesStore.shared.isFavorite(entryID: entryID)
        ThunderstormEntryStore.shared.forget(entryID)
        return {
            if let entryRecord {
                ThunderstormEntryStore.shared.importRecords([entryID: entryRecord])
            }
            if wasFavorite, !ThunderstormFavoritesStore.shared.isFavorite(entryID: entryID) {
                ThunderstormFavoritesStore.shared.toggle(ThunderstormSearchResult(
                    kind: .app,
                    title: appURL.deletingPathExtension().lastPathComponent,
                    subtitle: "",
                    detail: appURL.path,
                    url: appURL,
                    score: 0,
                    isRunning: false
                ))
            }
            rescanApplications()
        }
    }

    /// The application folders are walked again on the next search, so the
    /// removed (or returned) app leaves (or rejoins) the results.
    private static func rescanApplications() {
        NotificationCenter.default.post(name: ThunderstormAppScopes.didChange, object: nil)
    }

    // MARK: Put Back

    /// Puts every item of `record` back where it was, and says what came
    /// back in the words Cleaner uses (`AppUninstallPutBack`): never "moved
    /// back" when the Trash was emptied or the place was taken. What stays
    /// in the Trash (Finder needs a password for it, or its place is taken)
    /// is shown there.
    static func putBack(_ record: AppUninstallRecord) {
        Task { @MainActor in
            guard let result = try? await AppUninstaller.putBack(record) else { return }
            if !result.leftInTrash.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting(result.leftInTrash)
            }
            let line = result.statusLine(appName: record.appName)
            if result.isComplete {
                ThunderstormStatus.success(line)
            } else {
                ThunderstormStatus.failure(line)
            }
        }
    }
}

// MARK: - The review's state

@MainActor
final class ThunderstormUninstallReview: ObservableObject {
    let appURL: URL
    /// The shared review, once the scan is in.
    @Published private(set) var review: AppUninstallReview?
    /// Why the app cannot be uninstalled, when it cannot.
    @Published private(set) var refusal: AppUninstallRefusal?
    @Published private(set) var items: [AppUninstallItem] = []
    @Published private(set) var isScanning = true
    /// Bytes by item id, as each is measured.
    @Published private(set) var sizes: [String: Int64] = [:]
    @Published private(set) var selected: Set<String> = []
    @Published var highlightedID: String?
    @Published var filter = "" {
        didSet { keepHighlightVisible() }
    }
    @Published private(set) var isRemoving = false

    private var scanTask: Task<Void, Never>?
    private var iconCache: [String: NSImage] = [:]

    init(appURL: URL) {
        self.appURL = appURL.standardizedFileURL
    }

    func start() {
        guard scanTask == nil else { return }
        let url = appURL
        scanTask = Task { @MainActor [weak self] in
            // The list shows as soon as it is read; sizes follow, one by one.
            let result = await Task.detached(priority: .userInitiated) { () -> AppUninstallScanResult in
                let hasFullDiskAccess = FullDiskAccessProbe.probeInProcess().verdict == .granted
                return AppUninstallScanner.scan(
                    appURL: url,
                    hasFullDiskAccess: hasFullDiskAccess,
                    measuresSizes: false,
                    progress: { _ in }
                )
            }.value
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .cancelled:
                return
            case .refused(let refusal):
                self.refusal = refusal
                self.isScanning = false
            case .ready(let review):
                self.review = review
                self.items = review.items
                self.selected = review.defaultSelection
                self.highlightedID = review.items.first?.id
                self.isScanning = false
                await self.measure(review.items)
            }
        }
    }

    func cancel() {
        scanTask?.cancel()
        scanTask = nil
    }

    /// Sizes, one item at a time, each shown as it lands.
    private func measure(_ items: [AppUninstallItem]) async {
        for item in items where item.blocker != .needsFullDiskAccess {
            guard !Task.isCancelled else { return }
            let url = item.url
            let sizing = Task.detached(priority: .utility) {
                FileSizing.allocatedSize(of: url).bytes
            }
            // Leaving the screen stops a large bundle's walk too.
            let size = await withTaskCancellationHandler {
                await sizing.value
            } onCancel: {
                sizing.cancel()
            }
            guard !Task.isCancelled else { return }
            sizes[item.id] = size
        }
    }

    // MARK: Reading

    var visibleItems: [AppUninstallItem] {
        let query = filter.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return items }
        return items.filter {
            $0.displayName.localizedCaseInsensitiveContains(query) || $0.folderPath.localizedCaseInsensitiveContains(query)
        }
    }

    var appName: String {
        review?.app.name ?? appURL.deletingPathExtension().lastPathComponent
    }

    var hasOtherCopies: Bool {
        review?.anotherCopyInstalled ?? false
    }

    var selectedItems: [AppUninstallItem] {
        items.filter { selected.contains($0.id) && $0.isSelectable }
    }

    /// The selected items' size so far, and whether every one is in.
    var selectedSize: (bytes: Int64, isComplete: Bool) {
        var bytes: Int64 = 0
        var isComplete = true
        for item in selectedItems {
            if let size = sizes[item.id] {
                bytes += size
            } else {
                isComplete = false
            }
        }
        return (bytes, isComplete)
    }

    var highlightedItem: AppUninstallItem? {
        guard let highlightedID else { return nil }
        return items.first { $0.id == highlightedID }
    }

    func icon(for item: AppUninstallItem) -> NSImage {
        if let cached = iconCache[item.id] { return cached }
        let image: NSImage
        if item.blocker == .needsFullDiskAccess {
            // Not even its icon is read.
            image = NSWorkspace.shared.icon(for: .folder)
        } else {
            image = NSWorkspace.shared.icon(forFile: item.url.path)
        }
        iconCache[item.id] = image
        return image
    }

    // MARK: Changing

    func toggle(_ id: String) {
        guard let item = items.first(where: { $0.id == id }), item.isSelectable, !isRemoving else { return }
        if selected.contains(id) {
            selected.remove(id)
        } else {
            selected.insert(id)
        }
        HapticFeedback.toggle()
    }

    func selectAll(_ isOn: Bool) {
        guard !isRemoving else { return }
        selected = isOn ? Set(items.filter(\.isSelectable).map(\.id)) : []
    }

    func moveHighlight(by step: Int) {
        let visible = visibleItems
        guard !visible.isEmpty else { return }
        let current = visible.firstIndex { $0.id == highlightedID } ?? (step > 0 ? -1 : visible.count)
        let next = min(max(current + step, 0), visible.count - 1)
        highlightedID = visible[next].id
    }

    private func keepHighlightVisible() {
        let visible = visibleItems
        if let highlightedID, visible.contains(where: { $0.id == highlightedID }) { return }
        highlightedID = visible.first?.id
    }

    func beginRemoving() -> Bool {
        guard !isRemoving else { return false }
        isRemoving = true
        return true
    }

    func endRemoving() {
        isRemoving = false
    }
}
