import AppKit
import AVFoundation
import DroppyKit
import EventKit
import SwiftUI

// MARK: - macOS System Settings catalog & icons

struct MacSystemSettingsEntry: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let url: URL
    let symbolName: String
    let keywords: [String]
    var subtitle: String { "System Settings" }
    var detail: String { title }
}

struct MacSystemSettingsMatch: Identifiable, Hashable, Sendable {
    let id: String
    let entry: MacSystemSettingsEntry
    let score: Int
}

enum MacSystemSettingsCatalog {
    static let entries: [MacSystemSettingsEntry] = [
        MacSystemSettingsEntry(id: "wifi", title: "Wi-Fi", url: URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension")!, symbolName: "wifi", keywords: ["network", "internet"]),
        MacSystemSettingsEntry(id: "bluetooth", title: "Bluetooth", url: URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!, symbolName: "bluetooth", keywords: ["headphones", "airpods"]),
        MacSystemSettingsEntry(id: "sound", title: "Sound", url: URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!, symbolName: "speaker.wave.2", keywords: ["audio", "volume", "mic"]),
        MacSystemSettingsEntry(id: "displays", title: "Displays", url: URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!, symbolName: "display", keywords: ["brightness", "screen"]),
        MacSystemSettingsEntry(id: "appearance", title: "Appearance", url: URL(string: "x-apple.systempreferences:com.apple.Appearance-Settings.extension")!, symbolName: "paintbrush", keywords: ["dark mode", "theme"]),
        MacSystemSettingsEntry(id: "keyboard", title: "Keyboard", url: URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!, symbolName: "keyboard", keywords: ["shortcuts", "input"]),
        MacSystemSettingsEntry(id: "battery", title: "Battery", url: URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!, symbolName: "battery.100", keywords: ["power", "energy"]),
        MacSystemSettingsEntry(id: "privacy", title: "Privacy & Security", url: URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!, symbolName: "hand.raised", keywords: ["permissions", "accessibility"]),
    ]

    static func entry(id: String) -> MacSystemSettingsEntry? {
        entries.first { $0.id == id }
    }

    static var allEntries: [MacSystemSettingsEntry] { entries }

    static func warmIfNeeded() {}

    static func matches(_ query: String) -> [MacSystemSettingsMatch] {
        search(query)
    }

    static func matches(matching query: String) -> [MacSystemSettingsMatch] {
        search(query)
    }

    static func matchesIfBuilt(_ query: String) -> [MacSystemSettingsMatch] {
        search(query)
    }

    static func matchesIfBuilt(matching query: String) -> [MacSystemSettingsMatch]? {
        search(query)
    }

    static func search(_ query: String) -> [MacSystemSettingsMatch] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            return entries.map { MacSystemSettingsMatch(id: $0.id, entry: $0, score: 1) }
        }
        return entries.compactMap { entry in
            if entry.title.lowercased().contains(q) {
                return MacSystemSettingsMatch(id: entry.id, entry: entry, score: 10)
            }
            if entry.keywords.contains(where: { $0.contains(q) }) {
                return MacSystemSettingsMatch(id: entry.id, entry: entry, score: 5)
            }
            return nil
        }.sorted { $0.score > $1.score }
    }
}

@MainActor
final class MacSystemSettingsPaneIcons {
    static let shared = MacSystemSettingsPaneIcons()
    var icons: [String: NSImage] = [:]
    private init() {}

    static func cachedIcon(for _: MacSystemSettingsEntry, points _: CGFloat = 24) -> NSImage? { nil }
    static func cachedIcon(for _: String, points _: CGFloat = 24) -> NSImage? { nil }
    func cachedIcon(for _: MacSystemSettingsEntry, points _: CGFloat = 24) -> NSImage? { nil }
    func cachedIcon(for _: String, points _: CGFloat = 24) -> NSImage? { nil }
    func icons(for _: [MacSystemSettingsEntry], points _: CGFloat = 24) async -> [String: NSImage] { [:] }

    static func symbolEnclosure(_ symbolName: String, points: CGFloat) -> NSImage {
        let size = NSSize(width: points, height: points)
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = NSRect(origin: .zero, size: size)
        NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: rect, xRadius: points * 0.22, yRadius: points * 0.22).fill()
        if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            let iconRect = rect.insetBy(dx: points * 0.22, dy: points * 0.22)
            sym.draw(in: iconRect)
        }
        image.unlockFocus()
        return image
    }

    static func rowImage(_ image: NSImage, points: CGFloat) -> NSImage {
        let copy = image.copy() as? NSImage ?? image
        copy.size = NSSize(width: points, height: points)
        return copy
    }

    func icon(for entry: MacSystemSettingsEntry, points: CGFloat) async -> NSImage {
        Self.symbolEnclosure(entry.symbolName, points: points)
    }
}

// MARK: - System quick toggles

enum SystemQuickToggle: String, CaseIterable, Identifiable, Hashable, Sendable {
    struct Snapshot: Equatable, Sendable {
        var states: [SystemQuickToggle: SystemQuickToggleState] = [:]
        static let current = Snapshot()
        func isOn(_ toggle: SystemQuickToggle) -> Bool { states[toggle]?.isOn ?? false }
    }

    static let stateDidChange = NSNotification.Name("allie.systemQuickToggle.stateDidChange")

    case desktopIcons
    case sleepDisplays
    case darkMode
    case hiddenFiles
    case screenSaver
    case emptyTrash

    var isDroppingAllowed: Bool { true }
    var id: String { rawValue }

    var isAvailable: Bool { true }

    func isOn(in _: SystemQuickToggle.Snapshot = .current) -> Bool { false }
    var isOn: Bool { false }

    var title: String {
        switch self {
        case .desktopIcons: return "Toggle Desktop Icons"
        case .sleepDisplays: return "Sleep Displays"
        case .darkMode: return "Toggle Dark Mode"
        case .hiddenFiles: return "Toggle Hidden Files"
        case .screenSaver: return "Start Screen Saver"
        case .emptyTrash: return "Empty Trash"
        }
    }

    var commandTitle: String { title }
    func commandTitle(isOn _: Bool) -> String { title }
    var commandDetail: String { title }
    func commandDetail(isOn _: Bool) -> String { title }
    var searchKeywords: [String] { [title.lowercased(), rawValue.lowercased()] }

    var symbolName: String {
        switch self {
        case .desktopIcons: return "macwindow"
        case .sleepDisplays: return "moon.zzz"
        case .darkMode: return "circle.lefthalf.filled"
        case .hiddenFiles: return "eye.slash"
        case .screenSaver: return "sparkles.tv"
        case .emptyTrash: return "trash"
        }
    }

    func symbolName(isOn _: Bool) -> String { symbolName }
}

struct SystemQuickToggleState: Equatable, Sendable {
    static let finderBundleIdentifier = "com.apple.finder"
    var isOn: Bool
}

enum SystemQuickToggleRunner {
    @MainActor
    static func perform(_ toggle: SystemQuickToggle) {
        switch toggle {
        case .sleepDisplays:
            _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/pmset"), arguments: ["displaysleepnow"])
        case .darkMode:
            AppleScriptRuntime.run("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
        case .desktopIcons:
            let current = UserDefaults(suiteName: "com.apple.finder")?.bool(forKey: "CreateDesktop") ?? true
            AppleScriptRuntime.run("do shell script \"defaults write com.apple.finder CreateDesktop -bool \(!current) && killall Finder\"")
        case .hiddenFiles:
            let current = UserDefaults(suiteName: "com.apple.finder")?.bool(forKey: "AppleShowAllFiles") ?? false
            AppleScriptRuntime.run("do shell script \"defaults write com.apple.finder AppleShowAllFiles -bool \(!current) && killall Finder\"")
        case .screenSaver:
            _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/open"), arguments: ["-a", "ScreenSaverEngine"])
        case .emptyTrash:
            AppleScriptRuntime.run("tell application \"Finder\" to empty trash")
        }
    }
}

// MARK: - Window snap

enum SnapAction: String, CaseIterable, Identifiable, Hashable, Sendable {
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf
    case maximize
    case center
    case restore

    var isDroppingAllowed: Bool { true }
    var id: String { rawValue }
}

@MainActor
final class WindowSnapManager: ObservableObject {
    static let shared = WindowSnapManager()
    var engineTargetPID: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    private var savedFrames: [pid_t: CGRect] = [:]
    private init() {}

    func loadAndStartMonitoring() {}
    func shortcut(for _: SnapAction) -> VelaSavedShortcut? { nil }

    private func focusedWindow(for pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let window = value else { return nil }
        return (window as! AXUIElement)
    }

    private func currentFrame(of window: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success else { return nil }
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard let posRef, let sizeRef,
              AXValueGetValue(posRef as! AXValue, .cgPoint, &pos),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: pos, size: size)
    }

    private func applyFrame(_ frame: CGRect, to window: AXUIElement) {
        var origin = frame.origin
        var size = frame.size
        if let posVal = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal)
        }
        if let sizeVal = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal)
        }
    }

    func engineAnimationTarget(for target: Any? = nil) -> CGRect? {
        guard let pid = (target as? pid_t) ?? engineTargetPID,
              let win = focusedWindow(for: pid) else { return nil }
        return currentFrame(of: win)
    }

    func engineMove(_ target: Any, to frame: CGRect) {
        if let pid = (target as? pid_t) ?? engineTargetPID,
           let win = focusedWindow(for: pid) {
            if let old = currentFrame(of: win), savedFrames[pid] == nil {
                savedFrames[pid] = old
            }
            applyFrame(frame, to: win)
        }
    }

    func engineMove(_ action: SnapAction, target: Any? = nil) {
        guard let pid = (target as? pid_t) ?? engineTargetPID,
              let win = focusedWindow(for: pid),
              let screen = NSScreen.main else { return }
        if action == .restore {
            engineRestore(target: pid)
            return
        }
        if let old = currentFrame(of: win), savedFrames[pid] == nil {
            savedFrames[pid] = old
        }
        let v = screen.visibleFrame
        let targetFrame: CGRect
        switch action {
        case .leftHalf: targetFrame = CGRect(x: v.minX, y: v.minY, width: v.width / 2, height: v.height)
        case .rightHalf: targetFrame = CGRect(x: v.midX, y: v.minY, width: v.width / 2, height: v.height)
        case .topHalf: targetFrame = CGRect(x: v.minX, y: v.minY, width: v.width, height: v.height / 2)
        case .bottomHalf: targetFrame = CGRect(x: v.minX, y: v.midY, width: v.width, height: v.height / 2)
        case .maximize: targetFrame = v
        case .center:
            let w = v.width * 0.72
            let h = v.height * 0.76
            targetFrame = CGRect(x: v.midX - w / 2, y: v.midY - h / 2, width: w, height: h)
        case .restore: return
        }
        applyFrame(targetFrame, to: win)
    }

    func engineSavedFrame(for target: Any? = nil) -> CGRect? {
        guard let pid = (target as? pid_t) ?? engineTargetPID else { return nil }
        return savedFrames[pid]
    }

    func engineRestore(_ target: Any, to frame: CGRect) {
        if let pid = (target as? pid_t) ?? engineTargetPID,
           let win = focusedWindow(for: pid) {
            applyFrame(frame, to: win)
            savedFrames[pid] = nil
        }
    }

    func engineRestore(target: Any? = nil) {
        guard let pid = (target as? pid_t) ?? engineTargetPID,
              let saved = savedFrames[pid],
              let win = focusedWindow(for: pid) else { return }
        applyFrame(saved, to: win)
        savedFrames[pid] = nil
    }
}

@MainActor
final class SnapPreviewWindow {
    static let shared = SnapPreviewWindow()
    private var panel: NSPanel?
    private init() {}

    func showPreview(at frame: CGRect, duration: TimeInterval = 1.2) {
        let p = panel ?? {
            let w = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            w.isOpaque = false
            w.backgroundColor = .clear
            w.level = .floating
            w.ignoresMouseEvents = true
            w.contentView?.wantsLayer = true
            w.contentView?.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
            w.contentView?.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.65).cgColor
            w.contentView?.layer?.borderWidth = 2
            w.contentView?.layer?.cornerRadius = 12
            panel = w
            return w
        }()
        p.setFrame(frame, display: true)
        p.orderFrontRegardless()
        if duration > 0 {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(duration))
                self?.hidePreview()
            }
        }
    }

    func showPreview(for frame: CGRect) {
        showPreview(at: frame, duration: 0)
    }

    func showPreview(_ frame: CGRect, on _: NSScreen? = nil) {
        showPreview(at: frame, duration: 0)
    }

    func hidePreview() {
        panel?.orderOut(nil)
    }
}

// MARK: - App uninstaller

struct AppUninstallItem: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case application
        case leftover
    }

    enum Blocker: String, Sendable {
        case needsFullDiskAccess
        case permissionDenied
        case locked
    }

    enum Match: String, Sendable {
        case name
        case helper
        case launchAgent
        case application
        case identifier
        case related
        case group
    }

    var id: String = UUID().uuidString
    var url: URL
    var name: String
    var bytes: Int64 = 0
    var kind: Kind = .leftover
    var blocker: Blocker? = nil
    var isSelectable: Bool = true
    var match: Match = .name
    var asksForPassword: Bool = false
    var displayName: String { name }
    var folderPath: String { url.deletingLastPathComponent().path }
}

struct AppUninstallRecord: Identifiable, Hashable, Sendable {
    struct TrashSummary: Hashable, Sendable {
        var moved: [URL] = []
        var failures: [URL] = []
    }

    var id: UUID = UUID()
    var appURL: URL
    var appName: String
    var bundleID: String?
    var relatedItems: [AppUninstallItem] = []
    var trash: TrashSummary = TrashSummary()
    var removedApplication: Bool = true
}

enum AppUninstallRefusal: Error, Sendable {
    case protectedSystemApp
    case runningApp
    case permissionDenied

    func title(appName: String) -> String {
        switch self {
        case .protectedSystemApp: return "\(appName) is a protected system app"
        case .runningApp: return "\(appName) is running"
        case .permissionDenied: return "Permission denied for \(appName)"
        }
    }
}

struct AppUninstallRemoval: Sendable {
    var appURL: URL
    var removedBytes: Int64
    var bundleIdentifier: String? = nil
    var anotherCopyInstalled: Bool = false
}

enum AppUninstallScanResult: Sendable {
    case cancelled
    case refused(AppUninstallRefusal)
    case ready(AppUninstallReview)
}

struct AppUninstallReview: Identifiable, Sendable {
    var id: UUID = UUID()
    var app: AppUninstallItem
    var record: AppUninstallRecord
    var items: [AppUninstallItem] { record.relatedItems }
    var defaultSelection: Set<String> { Set(record.relatedItems.filter(\.isSelectable).map(\.id)) }
    var anotherCopyInstalled: Bool = false
}

enum AppUninstallScanner {
    static func mayOffer(_ url: URL) -> Bool {
        url.pathExtension == "app" && !url.path.hasPrefix("/System/")
    }

    static func scan(
        appURL: URL,
        hasFullDiskAccess _: Bool = false,
        measuresSizes: Bool = false,
        progress: (Double) -> Void = { _ in }
    ) -> AppUninstallScanResult {
        guard mayOffer(appURL) else { return .refused(.protectedSystemApp) }
        let fm = FileManager.default
        let bundle = Bundle(url: appURL)
        let bundleID = bundle?.bundleIdentifier
        let appName = appURL.deletingPathExtension().lastPathComponent
        var tokens: [String] = [appName.lowercased()]
        if let bundleID { tokens.append(bundleID.lowercased()) }

        let library = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
        let searchDirs = [
            "Application Support",
            "Caches",
            "Preferences",
            "Containers",
            "Group Containers",
            "Logs",
            "Saved Application State",
            "HTTPStorages",
            "WebKit",
        ]

        var items: [AppUninstallItem] = []
        for (idx, sub) in searchDirs.enumerated() {
            progress(Double(idx) / Double(searchDirs.count))
            let dir = library.appendingPathComponent(sub, isDirectory: true)
            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for child in children {
                let lower = child.lastPathComponent.lowercased()
                if tokens.contains(where: { !$0.isEmpty && lower.contains($0) }) {
                    let bytes = measuresSizes ? FileSizing.allocatedSize(of: child).bytes : 0
                    items.append(AppUninstallItem(
                        id: child.path,
                        url: child,
                        name: child.lastPathComponent,
                        bytes: bytes,
                        kind: .leftover,
                        match: (bundleID != nil && lower.contains(bundleID!.lowercased())) ? .identifier : .name
                    ))
                }
            }
        }
        progress(1.0)
        let appItem = AppUninstallItem(
            id: appURL.path,
            url: appURL,
            name: appName,
            bytes: measuresSizes ? FileSizing.allocatedSize(of: appURL).bytes : 0,
            kind: .application,
            match: .application
        )
        let record = AppUninstallRecord(
            appURL: appURL,
            appName: appName,
            bundleID: bundleID,
            relatedItems: items
        )
        return .ready(AppUninstallReview(app: appItem, record: record))
    }
}

@MainActor
final class AppUninstaller {
    enum RemovalError: Error, Sendable {
        case didNotQuit
        case cancelled
        case failed
    }
    static let shared = AppUninstaller()
    private static var observers: [String: (AppUninstallRemoval) -> Void] = [:]

    private init() {}

    static func observeRemovals(id: String, handler: @escaping (AppUninstallRemoval) -> Void) {
        observers[id] = handler
    }

    static func notifyRemoval(_ removal: AppUninstallRemoval) {
        for handler in observers.values {
            handler(removal)
        }
    }

    static func quitsApp(_ appURL: URL, leftovers _: [AppUninstallItem] = [], includesApplication _: Bool = true) -> Bool {
        guard let bundleID = Bundle(url: appURL)?.bundleIdentifier else { return false }
        return NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    static func remove(_ review: AppUninstallReview, selectedIDs: Set<String> = []) async throws -> AppUninstallRecord {
        let items = review.record.relatedItems.filter { selectedIDs.isEmpty || selectedIDs.contains($0.id) }
        return try await remove(review: review, leftovers: items, includesApplication: true)
    }

    static func remove(review: AppUninstallReview, leftovers: [AppUninstallItem], includesApplication: Bool) async throws -> AppUninstallRecord {
        let fm = FileManager.default
        var moved: [URL] = []
        var failures: [URL] = []
        var removedBytes: Int64 = 0

        if let bundleID = review.record.bundleID,
           let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) {
            running.terminate()
            try? await Task.sleep(for: .milliseconds(400))
        }

        var targets = leftovers.map(\.url)
        if includesApplication {
            targets.insert(review.record.appURL, at: 0)
        }
        for url in targets {
            var trashed: NSURL?
            do {
                try fm.trashItem(at: url, resultingItemURL: &trashed)
                if let dest = trashed as URL? { moved.append(dest) }
                removedBytes += FileSizing.allocatedSize(of: url).bytes
            } catch {
                failures.append(url)
            }
        }

        var record = review.record
        record.trash = AppUninstallRecord.TrashSummary(moved: moved, failures: failures)
        record.removedApplication = includesApplication && !failures.contains(review.record.appURL)
        notifyRemoval(AppUninstallRemoval(
            appURL: review.record.appURL,
            removedBytes: removedBytes,
            bundleIdentifier: review.record.bundleID,
            anotherCopyInstalled: false
        ))
        return record
    }

    struct PutBackResult: Sendable {
        var leftInTrash: [URL] = []
        var isComplete: Bool { leftInTrash.isEmpty }
        func statusLine(appName: String) -> String {
            isComplete ? "Restored \(appName)" : "Some items for \(appName) remain in Trash"
        }
    }

    static func putBack(_ record: AppUninstallRecord) async throws -> PutBackResult {
        PutBackResult(leftInTrash: record.trash.moved)
    }
}

// MARK: - Link previews & Raycast archive

struct RichLinkMetadata: Sendable {
    var url: URL
    var title: String?
    var description: String?
    var icon: Data?
    var image: Data? = nil
}

@MainActor
final class LinkPreviewService {
    static let shared = LinkPreviewService()
    private var cache: [URL: RichLinkMetadata] = [:]

    private init() {}

    static func isDirectImageURL(_ url: URL) -> Bool {
        ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff"].contains(url.pathExtension.lowercased())
    }

    func isDirectImageURL(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString) else { return false }
        return Self.isDirectImageURL(url)
    }

    func fetchImagePreview(for _: URL) async -> Data? { nil }
    func fetchImagePreview(for _: String) async -> NSImage? { nil }

    func fetchMetadata(for url: URL) async -> RichLinkMetadata? {
        if let cached = cache[url] { return cached }
        var req = URLRequest(url: url, timeoutInterval: 5)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        var title = url.host
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           let mime = resp.mimeType, mime.contains("html"),
           let html = String(data: data.prefix(65536), encoding: .utf8),
           let range = html.range(of: "<title[^>]*>(.*?)</title>", options: [.regularExpression, .caseInsensitive]) {
            let raw = String(html[range])
            let stripped = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty {
                title = MeetingLinkExtractor.decodeHTMLEntities(stripped)
            }
        }
        let meta = RichLinkMetadata(url: url, title: title, description: url.absoluteString, icon: nil)
        cache[url] = meta
        return meta
    }

    func fetchMetadata(for urlString: String) async -> RichLinkMetadata? {
        guard let url = URL(string: urlString) else { return nil }
        return await fetchMetadata(for: url)
    }
}

@MainActor
final class ClipboardLinkPreviewStore {
    static let shared = ClipboardLinkPreviewStore()
    private var cache: [URL: RichLinkMetadata] = [:]

    private init() {}

    func cachedPreview(for url: URL) -> RichLinkMetadata? {
        cache[url]
    }

    func cachedPreview(for urlString: String) -> RichLinkMetadata? {
        guard let url = URL(string: urlString) else { return nil }
        return cachedPreview(for: url)
    }

    func preview(for url: URL) async -> RichLinkMetadata? {
        if let cached = cache[url] { return cached }
        let meta = await LinkPreviewService.shared.fetchMetadata(for: url)
        if let meta { cache[url] = meta }
        return meta
    }

    func preview(for urlString: String) async -> RichLinkMetadata? {
        guard let url = URL(string: urlString) else { return nil }
        return await preview(for: url)
    }
}

struct ClipboardPreviewView: View {
    let item: ClipboardItem
    var scrollProxy: ScrollViewProxy? = nil
    var showsPrimaryActionsInFooter: Bool = false
    var showsMetadataFooter: Bool = false
    var usesCompactInlineLayout: Bool = false
    var tags: [ClipboardTag] = []
    var onOpenLinkedURL: ((URL) -> Void)? = nil
    var onStyleAttachedSheet: (() -> Void)? = nil
    var topBarTextEditingItemID: Binding<UUID?>? = nil
    var topBarTextEditingContent: Binding<String>? = nil
    var onRemoveBackground: (() -> Void)? = nil
    var isRemovingBackground: Bool = false
    var onPaste: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil

    var body: some View {
        ScrollView {
            Text(item.content ?? "")
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
    }
}

enum ClipboardRaycastArchive {
    static func read(file: URL, passphrase _: String) throws -> Data {
        try Data(contentsOf: file)
    }
}

// MARK: - Meetings & Google Calendar

enum MeetingLinkExtractor {
    static func extractURL(from text: String?) -> URL? {
        guard let text, !text.isEmpty else { return nil }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for match in detector.matches(in: text, options: [], range: range) {
            if let url = match.url, let host = url.host?.lowercased(),
               host.contains("zoom") || host.contains("meet.google") || host.contains("teams.microsoft") {
                return url
            }
        }
        return nil
    }
    static func decodeHTMLEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }
}

enum MeetingLinkEventKitBridge {
    static func meetingURLString(for event: EKEvent) -> String? {
        if let url = event.url { return url.absoluteString }
        if let url = MeetingLinkExtractor.extractURL(from: event.location) { return url.absoluteString }
        if let url = MeetingLinkExtractor.extractURL(from: event.notes) { return url.absoluteString }
        return nil
    }
}

enum CalendarOccurrenceIdentity {
    struct CopyRank: Comparable, Sendable {
        var isWritable: Bool
        var calendarIdentifier: String

        static func < (lhs: CopyRank, rhs: CopyRank) -> Bool {
            if lhs.isWritable != rhs.isWritable { return !lhs.isWritable && rhs.isWritable }
            return lhs.calendarIdentifier < rhs.calendarIdentifier
        }
    }

    struct EventIdentity: Hashable, Sendable {
        var externalUID: String?
        var eventIdentifier: String?
        var localIdentifier: String?
        var calendarIdentifier: String
        var start: Date
    }

    static func key(eventID: String, start: Date) -> String {
        "\(eventID)@\(Int(start.timeIntervalSince1970))"
    }

    static func occurrenceKey(_ eventID: String, start: Date) -> String {
        key(eventID: eventID, start: start)
    }

    static func occurrenceKey(eventID: String, start: Date) -> String {
        key(eventID: eventID, start: start)
    }

    static func occurrenceKey(for event: EKEvent) -> String {
        key(eventID: event.eventIdentifier ?? "", start: event.startDate ?? Date())
    }

    static func occurrenceKey(for identity: EventIdentity) -> String {
        key(eventID: identity.eventIdentifier ?? identity.localIdentifier ?? "", start: identity.start)
    }

    static func baseIdentifier(for key: String) -> String {
        key.components(separatedBy: "@").first ?? key
    }

    static func baseIdentifier(for identity: EventIdentity) -> String {
        identity.eventIdentifier ?? identity.localIdentifier ?? identity.externalUID ?? ""
    }

    static func collapsingDuplicateCopies<T>(
        _ items: [T],
        key _: (T) -> String,
        rank _: (T) -> CopyRank
    ) -> [T] {
        items
    }
}

enum CalendarEventEligibility {
    struct Shape: Sendable {
        var isAllDay: Bool
        var start: Date
        var end: Date
    }

    static func isDaySpanning(_ shape: Shape) -> Bool {
        shape.isAllDay || shape.end.timeIntervalSince(shape.start) >= 20 * 3600
    }
}

@MainActor
final class GoogleCalendarAuthManager: ObservableObject {
    static let shared = GoogleCalendarAuthManager()
    @Published var isConnected: Bool = false
    @Published var accountEmail: String? = nil
    private init() {}
}

struct GoogleCalendarEventRecord: Identifiable, Sendable {
    struct EventPayload: Sendable {
        var summary: String = ""
        var description: String? = nil
        var location: String? = nil
        var htmlLink: String? = nil
    }

    var id: String
    var identifier: String { id }
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool = false
    var calendar: GoogleCalendarRecord = GoogleCalendarRecord(id: "", title: "")
    var event: EventPayload = EventPayload()
    var meetingURL: String? = nil
}

struct GoogleCalendarRecord: Identifiable, Sendable {
    var id: String
    var listID: String { id }
    var title: String
    var backgroundColor: String? = nil
}

@MainActor
final class GoogleCalendarManager: ObservableObject {
    static let shared = GoogleCalendarManager()
    @Published var events: [GoogleCalendarEventRecord] = []
    @Published var calendars: [GoogleCalendarRecord] = []
    private init() {}
}

// MARK: - Camera preview hosting

struct CameraPreviewLayerHosting: NSViewRepresentable {
    var session: AVCaptureSession?

    func makeNSView(context _: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSView, context _: Context) {
        if let layer = nsView.layer as? AVCaptureVideoPreviewLayer {
            layer.session = session
        } else if let session {
            let preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspectFill
            preview.frame = nsView.bounds
            preview.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            nsView.layer = preview
        }
    }
}

// MARK: - Markdown / Notes editor shims

enum NotesMarkdownConverter {
    static func toAttributedString(_ markdown: String) -> NSAttributedString {
        NSAttributedString(string: markdown)
    }

    static func toMarkdown(_ attributed: NSAttributedString) -> String {
        attributed.string
    }

    static func html(from markdown: String) -> String {
        markdown
    }

    static func html(fromMarkdown markdown: String) -> String {
        markdown
    }
}

struct MarkdownEditorVisualStyle: Equatable, Sendable {
    static let ink = Color.primary
    static func ink(_ alpha: CGFloat) -> NSColor {
        NSColor.labelColor.withAlphaComponent(alpha)
    }
    var fontSize: CGFloat = 14
    var lineSpacing: CGFloat = 4
}

class MarkdownEditorTextViewBase: NSTextView {}

protocol MarkdownEditorFocusHosting: AnyObject {}
protocol MarkdownEditorKeyEventFallbackHosting: AnyObject {}

struct MarkdownEditorCommands {
    enum Format {
        case heading(Int)
        case bold
        case italic
        case underline
        case highlight
        case bullet
        case numbered
        case checklist
    }

    weak var textView: NSTextView?

    init() {}

    func apply(_ _: Format) {}
}

enum MarkdownEditorKeyFallback {
    static func canRescue(_ _: NSEvent) -> Bool { false }
}

enum MarkdownChecklist {
    struct ParsedLine: Equatable, Sendable {
        var isChecked: Bool
        var text: String
    }

    static func parse(_ line: String) -> ParsedLine? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
            return ParsedLine(isChecked: true, text: String(trimmed.dropFirst(6)))
        }
        if trimmed.hasPrefix("- [ ] ") {
            return ParsedLine(isChecked: false, text: String(trimmed.dropFirst(6)))
        }
        return nil
    }
}

struct MarkdownTextEditor: NSViewRepresentable {
    @Binding var text: String
    var noteID: AnyHashable? = nil
    var commands: MarkdownEditorCommands? = nil
    var onFocusChange: ((Bool) -> Void)? = nil
    var isEditable: Bool = true
    var autoFocus: Bool = false
    var restoreSelectionLocation: Int? = nil
    var onSelectionChange: ((Int) -> Void)? = nil

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let textView = scroll.documentView as? NSTextView {
            textView.delegate = context.coordinator
            textView.string = text
            textView.isRichText = false
            textView.font = .systemFont(ofSize: 13.5)
        }
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context _: Context) {
        if let textView = nsView.documentView as? NSTextView, textView.string != text {
            textView.string = text
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding var text: String
        init(text: Binding<String>) { _text = text }
        func textDidChange(_ notification: Notification) {
            if let tv = notification.object as? NSTextView {
                text = tv.string
            }
        }
    }
}

// MARK: - Emoji picker shims

struct ThunderstormEmoji: Identifiable, Hashable, Sendable {
    var id: String { character }
    var character: String
    var name: String
    var keywords: [String] = []
}

enum ThunderstormEmojiCustomTags {
    static func tags(for _: String) -> [String] { [] }
    static func allTags() -> [String: [String]] { [:] }
    @discardableResult static func add(_ _: String, for _: String) -> Bool { true }
}

@MainActor
final class EmojiPickerPreferences: ObservableObject {
    static let shared = EmojiPickerPreferences()
    static let columns: Int = 8
    static let isEnabled: Bool = true
    static let textTriggerEnabled: Bool = false
    static let copiesToClipboard: Bool = true
    static func character(for emoji: ThunderstormEmoji) -> String { emoji.character }
    static func character(for name: String) -> String { name }
    @Published var recent: [String] = []
    private init() {}
}

struct ThunderstormEmojiGridLayout: Sendable {
    struct SectionRange: Identifiable, Sendable {
        var id: String
        var title: String?
        var emojis: [ThunderstormEmoji]
        var range: Range<Int> { 0..<emojis.count }
    }

    var sections: [SectionRange] = []
    var columns: Int = 8
    var flat: [ThunderstormEmoji] { sections.flatMap(\.emojis) }
    var isEmpty: Bool { flat.isEmpty }
    var count: Int { flat.count }

    func emoji(at index: Int) -> ThunderstormEmoji? {
        let all = flat
        guard all.indices.contains(index) else { return nil }
        return all[index]
    }

    func index(of emoji: ThunderstormEmoji) -> Int? {
        flat.firstIndex(of: emoji)
    }

    func index(from current: Int, movingRows rows: Int) -> Int {
        guard !flat.isEmpty else { return 0 }
        let next = current + rows * max(1, columns)
        return min(max(0, next), flat.count - 1)
    }
}

enum ThunderstormEmojiCatalogWarmer {
    static func warm() {}
    static func warmIfNeeded() {}
}

struct ThunderstormEmojiGrid: View {
    let layout: ThunderstormEmojiGridLayout
    let section: ThunderstormEmojiGridLayout.SectionRange

    private static let catalog: [(title: String, emojis: [ThunderstormEmoji])] = [
        ("Smileys", [
            ThunderstormEmoji(character: "😀", name: "grinning face", keywords: ["smile", "happy"]),
            ThunderstormEmoji(character: "😄", name: "grinning face with smiling eyes", keywords: ["happy", "joy"]),
            ThunderstormEmoji(character: "😂", name: "face with tears of joy", keywords: ["laugh", "lol"]),
            ThunderstormEmoji(character: "🥰", name: "smiling face with hearts", keywords: ["love", "cute"]),
            ThunderstormEmoji(character: "😎", name: "smiling face with sunglasses", keywords: ["cool"]),
            ThunderstormEmoji(character: "🤔", name: "thinking face", keywords: ["hmm", "think"]),
            ThunderstormEmoji(character: "🙌", name: "raising hands", keywords: ["celebrate", "praise"]),
            ThunderstormEmoji(character: "👍", name: "thumbs up", keywords: ["ok", "yes", "like"]),
            ThunderstormEmoji(character: "👎", name: "thumbs down", keywords: ["no", "dislike"]),
            ThunderstormEmoji(character: "👏", name: "clapping hands", keywords: ["applause", "bravo"]),
            ThunderstormEmoji(character: "🙏", name: "folded hands", keywords: ["please", "thanks"]),
            ThunderstormEmoji(character: "🔥", name: "fire", keywords: ["hot", "lit"]),
            ThunderstormEmoji(character: "✨", name: "sparkles", keywords: ["magic", "shine"]),
            ThunderstormEmoji(character: "🎉", name: "party popper", keywords: ["celebrate", "congrats"]),
            ThunderstormEmoji(character: "❤️", name: "red heart", keywords: ["love"]),
            ThunderstormEmoji(character: "🚀", name: "rocket", keywords: ["launch", "fast"]),
        ]),
        ("Objects & Tech", [
            ThunderstormEmoji(character: "💻", name: "laptop", keywords: ["mac", "computer", "code"]),
            ThunderstormEmoji(character: "📱", name: "mobile phone", keywords: ["iphone", "app"]),
            ThunderstormEmoji(character: "⚡️", name: "high voltage", keywords: ["bolt", "fast", "vela"]),
            ThunderstormEmoji(character: "🔍", name: "magnifying glass", keywords: ["search", "find"]),
            ThunderstormEmoji(character: "📋", name: "clipboard", keywords: ["copy", "paste"]),
            ThunderstormEmoji(character: "📌", name: "pushpin", keywords: ["pin"]),
            ThunderstormEmoji(character: "📝", name: "memo", keywords: ["note", "write"]),
            ThunderstormEmoji(character: "📅", name: "calendar", keywords: ["date", "event"]),
            ThunderstormEmoji(character: "⏰", name: "alarm clock", keywords: ["timer", "time"]),
            ThunderstormEmoji(character: "🎵", name: "musical note", keywords: ["music", "song"]),
            ThunderstormEmoji(character: "☀️", name: "sun", keywords: ["weather", "bright"]),
            ThunderstormEmoji(character: "🌙", name: "crescent moon", keywords: ["night", "dark"]),
            ThunderstormEmoji(character: "⚙️", name: "gear", keywords: ["settings", "config"]),
            ThunderstormEmoji(character: "🔒", name: "locked", keywords: ["security", "private"]),
            ThunderstormEmoji(character: "✅", name: "check mark button", keywords: ["done", "ok"]),
            ThunderstormEmoji(character: "❌", name: "cross mark", keywords: ["cancel", "close"]),
        ]),
    ]

    static func idleSections(columns _: Int = 8) -> [ThunderstormEmojiGridLayout.SectionRange] {
        catalog.map { section in
            ThunderstormEmojiGridLayout.SectionRange(
                id: section.title,
                title: section.title,
                emojis: section.emojis
            )
        }
    }

    static func searchSections(_ query: String, columns _: Int = 8) -> [ThunderstormEmojiGridLayout.SectionRange] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return idleSections() }
        let matched = catalog.flatMap(\.emojis).filter {
            $0.name.lowercased().contains(q) || $0.keywords.contains(where: { $0.contains(q) })
        }
        guard !matched.isEmpty else { return [] }
        return [ThunderstormEmojiGridLayout.SectionRange(id: "search", title: "Results", emojis: matched)]
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 32))], spacing: 6) {
            ForEach(section.emojis) { emoji in
                Text(emoji.character)
                    .font(.system(size: 22))
                    .frame(width: 32, height: 32)
            }
        }
    }
}

@MainActor
final class ThunderstormEmojiPickerController: ObservableObject {
    static let shared = ThunderstormEmojiPickerController()
    private init() {}

    func reloadConfiguration() {}
    func setThunderstormSuppression(_ _: Bool) {}
    func typeEmoji(_ character: String) {
        VoiceTranscribeTextInserter.shared.insert(character)
    }
    func typeEmoji(_ emoji: ThunderstormEmoji) {
        VoiceTranscribeTextInserter.shared.insert(emoji.character)
    }

    static func sanitizeTrigger(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension NSColor {
    convenience init?(hex: String) {
        var sanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if sanitized.hasPrefix("#") { sanitized.removeFirst() }
        guard sanitized.count == 6, let value = UInt64(sanitized, radix: 16) else { return nil }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: 1.0)
    }
}

extension KeyboardLayoutPasteShortcutResolver {
    static var currentPasteKeyCodeValue: UInt16 { pasteKeyCode() }
}

extension CameraPreviewLayerHosting {
    static func adoptIfOrphaned(_ _: CALayer? = nil, into _: NSView? = nil) {}
}

enum ThunderstormHotkeyNavigation {
    @MainActor
    static func open(entryID _: String, title _: String) {}
}
