import DroppyKit
//
//  ThunderstormWindowInventory.swift
//  Droppy
//
//  What window layouts and workspaces work with: the apps that are open,
//  their windows (read through Accessibility only, never Screen Recording),
//  starting an app that is not open, opening a file, folder, link or
//  quicklink in one, and waiting for a window to appear without holding
//  anything up.
//

import AppKit
import Foundation

/// An open app, read on the main thread.
struct ThunderstormRunningApp: Sendable, Hashable {
    let pid: pid_t
    let bundleID: String
    let name: String
    let path: String?
    let isHidden: Bool
}

/// One window of an open app.
struct ThunderstormWindowSnapshot: Sendable {
    let app: ThunderstormRunningApp
    let info: WindowSnapWindowInfo
    /// Its place among its app's windows, front to back.
    let index: Int
}

enum ThunderstormWindowInventory {
    /// The apps with windows of their own (no menu bar extras, no
    /// background agents), Droppy left out. Each app's bundle path comes
    /// from `ThunderstormRunningApps`, kept current as apps start and quit,
    /// rather than a Launch Services round trip per app on every read.
    @MainActor
    static func runningApps() -> [ThunderstormRunningApp] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let running = ThunderstormRunningApps.shared
        var apps: [ThunderstormRunningApp] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard app.processIdentifier != ownPID, !app.isTerminated,
                  let bundleID = app.bundleIdentifier else { continue }
            apps.append(ThunderstormRunningApp(
                pid: app.processIdentifier,
                bundleID: bundleID,
                name: app.localizedName ?? bundleID,
                path: running.path(forProcess: app.processIdentifier) ?? app.bundleURL?.path,
                isHidden: app.isHidden
            ))
        }
        return apps
    }

    /// Every window of `apps`, minimized and full-screen ones included.
    /// Blocking: run it on `ThunderstormWindowWork`.
    static func windows(of apps: [ThunderstormRunningApp]) -> [ThunderstormWindowSnapshot] {
        var snapshots: [ThunderstormWindowSnapshot] = []
        for app in apps {
            for (index, window) in WindowSnapEngine.windows(of: app.pid).enumerated() {
                guard let info = WindowSnapEngine.info(window) else { continue }
                snapshots.append(ThunderstormWindowSnapshot(app: app, info: info, index: index))
            }
        }
        return snapshots
    }

    /// The open app with this bundle identifier.
    @MainActor
    static func runningPID(bundleID: String) -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first { !$0.isTerminated }?
            .processIdentifier
    }

    @MainActor
    static func applicationURL(bundleID: String, path: String?) -> URL? {
        if let path, FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    /// Starts the app without bringing it forward, and hands back its
    /// process once it runs. Nil when it cannot be found or started.
    @MainActor
    static func launch(bundleID: String, path: String?) async -> pid_t? {
        guard let url = applicationURL(bundleID: bundleID, path: path) else { return nil }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        return await withOneShotContinuation { continuation in
            NSWorkspace.shared.openApplication(
                at: url,
                configuration: configuration,
                completionHandler: launchCompletion(continuation)
            )
        }
    }

    /// Built outside any actor: Launch Services calls it on a queue of its
    /// own, where a closure that inherited the main actor would trap.
    private static func launchCompletion(
        _ continuation: OneShotContinuation<pid_t?, Never>
    ) -> @Sendable (NSRunningApplication?, (any Error)?) -> Void {
        { app, _ in
            continuation.resume(returning: app?.processIdentifier)
        }
    }

    /// Whether `open` can open `target`: a quicklink that still exists, a
    /// link with a scheme of its own, or a file or folder that is there. The
    /// layout editor asks before it saves, because `open` gives up on
    /// anything else without a word.
    @MainActor
    static func canOpen(_ target: String) -> Bool {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if trimmed.hasPrefix("quicklink:") {
            return ThunderstormQuicklinkStore.shared.quicklink(forCommandID: trimmed) != nil
        }
        if let link = URL(string: trimmed), let scheme = link.scheme, scheme.count > 1, scheme != "file" {
            return true
        }
        return FileManager.default.fileExists(atPath: (trimmed as NSString).expandingTildeInPath)
    }

    /// Opens what a layout's window names: a quicklink (`quicklink:<id>`),
    /// a link, or a file or folder, in the window's app where it has one.
    @MainActor
    static func open(_ target: String, bundleID: String, path: String?) {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed.hasPrefix("quicklink:") {
            if let quicklink = ThunderstormQuicklinkStore.shared.quicklink(forCommandID: trimmed) {
                ThunderstormQuicklinkOpener.open(quicklink, arguments: [:])
            }
            return
        }
        let url: URL
        if let link = URL(string: trimmed), let scheme = link.scheme, scheme.count > 1, scheme != "file" {
            url = link
        } else {
            let expanded = (trimmed as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: expanded) else { return }
            url = URL(fileURLWithPath: expanded)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        if let appURL = applicationURL(bundleID: bundleID, path: path) {
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration, completionHandler: nil)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    /// Waits up to `timeout` for a window of the app that is not in
    /// `taken`, starting the app first when it is not open. Asks every
    /// quarter second; nothing blocks while it waits.
    @MainActor
    static func waitForWindow(
        bundleID: String,
        path: String?,
        launchIfNeeded: Bool,
        timeout: TimeInterval = 10,
        isTaken: @escaping @MainActor (WindowSnapWindow) -> Bool
    ) async -> WindowSnapWindow? {
        var pid = runningPID(bundleID: bundleID)
        if pid == nil, launchIfNeeded {
            pid = await launch(bundleID: bundleID, path: path)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let current = pid {
                let windows = await ThunderstormWindowWork.run {
                    WindowSnapEngine.windows(of: current).filter {
                        !WindowSnapEngine.isMinimized($0) && !WindowSnapEngine.isFullScreen($0.element)
                    }
                }
                if let free = windows.first(where: { !isTaken($0) }) {
                    return free
                }
            } else {
                pid = runningPID(bundleID: bundleID)
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return nil
    }
}

/// App icons for the editors and pickers, read once per app.
@MainActor
enum ThunderstormWindowAppIcons {
    private static var icons: [String: NSImage] = [:]

    static func icon(bundleID: String, path: String?) -> NSImage {
        if let cached = icons[bundleID] { return cached }
        let image: NSImage
        if let url = ThunderstormWindowInventory.applicationURL(bundleID: bundleID, path: path) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        }
        image.size = NSSize(width: 32, height: 32)
        icons[bundleID] = image
        return image
    }
}
