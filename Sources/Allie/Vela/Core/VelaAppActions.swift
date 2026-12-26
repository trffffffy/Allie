import AllieKit
//
//  VelaAppActions.swift
//  Droppy
//
//  ⌘K on an application row. On any app: Get Info and Share after the ways
//  to look at it, Uninstall… at the end. On a running app (the row's dot):
//  Hide, Hide Others and Restart, then Quit and Force Quit. The file
//  actions that make no sense for an app bundle (Duplicate, Rename,
//  Compress, Transform, Move to Trash) leave app rows; Add to Basket, Add to
//  File tray and Copy to Clipboard stay, since an app is a file you can
//  carry to another Mac. Set Hotkey… and Copy Deeplink come from the
//  hotkeys feature for every entry.
//
//  Shortcuts: Get Info ⌘I, Hide ⌘H, Hide Others ⌥⌘H, Restart ⌥⌘R, Quit ⌃⇧Q
//  (the launcher's standard one), Force Quit ⌃⌥⇧Q, Uninstall ⌥⌘⌫. None of
//  them is a chord another action on an app row uses. Restart asks first,
//  as Force Quit does: ⌘R alone is too close to a reload to quit an app.
//
//  Building the menu walks no processes: whether the app runs is read from
//  `VelaRunningApps`, and its running copies are found only when an
//  action runs, by bundle identifier.
//

import AppKit
import Foundation

@MainActor
enum VelaAppActions {
    static func register() {
        VelaRowActions.register(id: "appsAndSystem.appLook", placement: .primary) { result, _ in
            lookActions(for: result)
        }
        VelaRowActions.register(id: "appsAndSystem.appRunning", placement: .secondary) { result, _ in
            runningActions(for: result)
        }
        VelaRowActions.register(id: "appsAndSystem.appEnding", placement: .destructive) { result, _ in
            endingActions(for: result)
        }
        VelaRowActions.registerSuppression(id: "appsAndSystem.fileActions") { result in
            appTarget(of: result) == nil ? [] : ["duplicate", "rename", "compress", "transform", "trash"]
        }
    }

    // MARK: - The row's app

    private struct AppTarget {
        let url: URL
        let name: String
        let isDroppy: Bool
        /// The row is a running app's quit row ("quit safari"): it has its
        /// own Quit.
        let isQuitRow: Bool
    }

    private static func appTarget(of result: VelaSearchResult) -> AppTarget? {
        guard result.kind == .app, let url = result.url, url.isFileURL else { return nil }
        let standardized = url.standardizedFileURL
        guard standardized.pathExtension.lowercased() == "app" else { return nil }
        return AppTarget(
            url: standardized,
            name: result.title,
            isDroppy: standardized == Bundle.main.bundleURL.standardizedFileURL,
            isQuitRow: result.quitBundleIdentifier != nil
        )
    }

    /// Whether a copy of the app started from this very bundle is running,
    /// from the running paths `VelaRunningApps` keeps current. Every
    /// ⌘K menu on an app row asks; walking every process for it read a
    /// bundle URL per process, a Launch Services round trip each.
    private static func isRunning(_ target: AppTarget) -> Bool {
        VelaRunningApps.shared.paths.contains(target.url.path)
    }

    /// The app's running copies: the ones started from this very bundle.
    /// Read when an action runs, never when the menu is built: Launch
    /// Services answers by bundle identifier, and only those copies are
    /// asked for their bundle URL.
    private static func runningCopies(of url: URL) -> [NSRunningApplication] {
        let ownProcessIdentifier = ProcessInfo.processInfo.processIdentifier
        let candidates: [NSRunningApplication]
        if let bundleIdentifier = VelaAppIdentity.shared.bundleIdentifier(forAppPath: url.path) {
            candidates = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        } else {
            // A bundle without an identifier: only a walk can find it.
            candidates = NSWorkspace.shared.runningApplications
        }
        return candidates.filter { application in
            application.processIdentifier != ownProcessIdentifier
                && !application.isTerminated
                && application.bundleURL?.standardizedFileURL == url
        }
    }

    // MARK: - Any app

    private static func lookActions(for result: VelaSearchResult) -> [VelaMenuItem] {
        guard let target = appTarget(of: result) else { return [] }
        let url = target.url
        return [
            VelaMenuItem(
                id: "getInfo",
                title: String(localized: "Get Info"),
                symbolName: "info.circle",
                chord: VelaKeyChord("i", [.command])
            ) {
                VelaConfirmation.closeLauncher {
                    Task { @MainActor in
                        let outcome = await VelaSystemActions.showInfoInFinder(for: url)
                        guard !outcome.succeeded else { return }
                        VelaSystemActions.reportFailure(
                            outcome,
                            controlling: "Finder",
                            otherwise: String(localized: "Get Info could not open.")
                        )
                    }
                }
            },
            VelaMenuItem(
                id: "share",
                title: String(localized: "Share…"),
                symbolName: "square.and.arrow.up"
            ) {
                share(url)
            },
        ]
    }

    /// The Mac's share menu for the app, under the launcher's search bar.
    private static func share(_ url: URL) {
        guard let window = VelaWindowController.shared.window,
              let contentView = window.contentView else { return }
        let picker = NSSharingServicePicker(items: [url])
        let anchorInWindow = NSPoint(
            x: window.frame.width / 2,
            y: window.frame.height - VelaStyle.Metric.collapsedHeight
        )
        let anchor = contentView.convert(anchorInWindow, from: nil)
        picker.show(
            relativeTo: NSRect(x: anchor.x, y: anchor.y, width: 1, height: 1),
            of: contentView,
            preferredEdge: contentView.isFlipped ? .maxY : .minY
        )
    }

    // MARK: - A running app

    private static func runningActions(for result: VelaSearchResult) -> [VelaMenuItem] {
        guard let target = appTarget(of: result), !target.isDroppy, isRunning(target) else { return [] }
        let url = target.url
        let name = target.name
        return [
            VelaMenuItem(
                id: "hideApp",
                title: String(localized: "Hide"),
                symbolName: "eye.slash",
                startsSection: true,
                chord: VelaKeyChord("h", [.command])
            ) {
                VelaConfirmation.closeLauncher {
                    for application in runningCopies(of: url) { application.hide() }
                }
            },
            VelaMenuItem(
                id: "hideOtherApps",
                title: String(localized: "Hide Others"),
                symbolName: "rectangle.on.rectangle.slash",
                chord: VelaKeyChord("h", [.command, .option])
            ) {
                VelaConfirmation.closeLauncher {
                    hideOthers(than: url)
                }
            },
            VelaMenuItem(
                id: "restartApp",
                title: String(localized: "Restart Application"),
                symbolName: "arrow.clockwise",
                chord: VelaKeyChord("r", [.command, .option])
            ) {
                VelaConfirmation.ask(VelaConfirmationQuestion(
                    title: String(localized: "Restart \(name)?"),
                    message: String(localized: "\(name) quits and opens again. It may ask you to save first."),
                    actionTitle: String(localized: "Restart"),
                    symbolName: "arrow.clockwise"
                )) {
                    VelaConfirmation.closeLauncher {
                        relaunch(at: url)
                    }
                }
            },
        ]
    }

    /// The app in front, everything else (but Droppy) hidden. Matched by
    /// process, so only the app's own copies are asked for their bundle.
    private static func hideOthers(than url: URL) {
        let ownProcessIdentifier = ProcessInfo.processInfo.processIdentifier
        let kept = Set(runningCopies(of: url).map(\.processIdentifier))
        for application in NSWorkspace.shared.runningApplications
        where application.activationPolicy == .regular
            && application.processIdentifier != ownProcessIdentifier
            && !application.isHidden {
            if kept.contains(application.processIdentifier) {
                application.unhide()
                application.activate(options: [])
            } else {
                application.hide()
            }
        }
    }

    /// Quits the app the normal way (it may ask to save), waits for it to
    /// go, and opens it again. If it stays (the user kept it open from its
    /// save question), nothing more happens.
    private static func relaunch(at url: URL) {
        let running = runningCopies(of: url)
        running.forEach { $0.terminate() }
        Task { @MainActor in
            let deadline = Date().addingTimeInterval(30)
            while running.contains(where: { !$0.isTerminated }) {
                guard Date() < deadline else { return }
                try? await Task.sleep(for: .milliseconds(200))
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: nil)
        }
    }

    // MARK: - Ending it

    private static func endingActions(for result: VelaSearchResult) -> [VelaMenuItem] {
        guard let target = appTarget(of: result), !target.isDroppy else { return [] }
        var items: [VelaMenuItem] = []
        let name = target.name
        let url = target.url

        if isRunning(target) {
            if !target.isQuitRow {
                // The launcher's standard Quit: ⌃⇧Q by its id.
                items.append(VelaMenuItem(
                    id: "quit",
                    title: String(localized: "Quit Application"),
                    symbolName: "power",
                    startsSection: true,
                    isDestructive: true
                ) {
                    VelaConfirmation.closeLauncher {
                        for application in runningCopies(of: url) { application.terminate() }
                    }
                })
            }
            items.append(VelaMenuItem(
                id: "forceQuit",
                title: String(localized: "Force Quit"),
                symbolName: "xmark.octagon",
                chord: VelaKeyChord("q", [.control, .option, .shift]),
                isDestructive: true
            ) {
                VelaConfirmation.ask(VelaConfirmationQuestion(
                    title: String(localized: "Force quit \(name)?"),
                    message: String(localized: "Unsaved changes in \(name) will be lost."),
                    actionTitle: String(localized: "Force Quit"),
                    isDestructive: true,
                    symbolName: "xmark.octagon"
                )) {
                    VelaConfirmation.closeLauncher {
                        for application in runningCopies(of: url) {
                            application.forceTerminate()
                        }
                    }
                }
            })
        }

        if VelaUninstaller.canUninstall(url) {
            items.append(VelaMenuItem(
                id: "uninstall",
                title: String(localized: "Uninstall…"),
                symbolName: "trash.square",
                startsSection: items.isEmpty,
                chord: VelaKeyChord(.delete, [.command, .option]),
                isDestructive: true
            ) {
                VelaUninstaller.review(appAt: url)
            })
        }
        return items
    }
}
