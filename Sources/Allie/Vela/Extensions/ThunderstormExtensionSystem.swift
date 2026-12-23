import DroppyKit
//
//  ThunderstormExtensionSystem.swift
//  Droppy
//
//  What an extension command can ask of the Mac through Droppy: the text
//  selected in the app underneath, Finder's selection, the applications, a
//  question, and the short confirmation (`showHUD`) shown after the launcher
//  closes.
//

import AppKit
import ApplicationServices
import SwiftUI

@MainActor
enum ThunderstormExtensionSystem {
    /// The text selected in the app the user works in (`workingApplication`),
    /// read through Accessibility (Droppy already holds that permission for
    /// its hotkeys).
    ///
    /// Never Droppy itself. While the launcher is up Droppy is the active
    /// app, and the system-wide focused element was the launcher's own
    /// search field, asked from Droppy's main thread (a request that can
    /// wait on this very thread, see `ThunderstormPlaceholderSources`), so a
    /// command calling `getSelectedText()` never got the text selected in the
    /// app it was opened over. That app is the one asked, and every request
    /// gives up after `ThunderstormAccessibility.timeout`.
    static func selectedText() -> String? {
        guard let pid = workingApplication()?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, ThunderstormAccessibility.timeout)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let value = focused, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, ThunderstormAccessibility.timeout)
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selected) == .success,
              let text = selected as? String, !text.isEmpty else { return nil }
        return text
    }

    /// The app the user works in, the way an extension means "frontmost":
    /// the app in front, or, while Droppy is in front because the launcher
    /// is up over another app, that app.
    static func workingApplication() -> NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
           let underneath = ThunderstormWindowController.shared.pasteTargetApplication,
           !underneath.isTerminated {
            return underneath
        }
        return front
    }

    /// Finder's selected files, when Finder is the app underneath.
    static func selectedFinderItems() async -> [String]? {
        guard workingApplication()?.bundleIdentifier == "com.apple.finder" else { return nil }
        let source = """
        with timeout of 3 seconds
        tell application "Finder"
            set theSelection to selection as alias list
            set output to ""
            repeat with anItem in theSelection
                set output to output & POSIX path of anItem & linefeed
            end repeat
            return output
        end tell
        end timeout
        """
        return await withOneShotContinuation { continuation in
            // `with timeout` bounds the Apple Event, not the wait for
            // AppleScriptRuntime's process-wide lock, which another caller can
            // hold for up to 120 seconds. The command gets its answer by this
            // deadline either way; whichever side comes second is dropped.
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 4) {
                guard !continuation.isResumed else { return }
                continuation.resume(returning: [])
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let paths: [String]? = AppleScriptRuntime.execute {
                    var error: NSDictionary?
                    guard let result = NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue,
                          error == nil else { return nil }
                    return result.split(separator: "\n").map(String.init)
                }
                guard !continuation.isResumed else { return }
                continuation.resume(returning: paths)
            }
        }
    }

    static func frontmostApplication() -> [String: Any]? {
        guard let app = workingApplication() else { return nil }
        return describe(app.bundleURL, name: app.localizedName, bundleID: app.bundleIdentifier)
    }

    static func applications(opening target: String?) -> [[String: Any]] {
        var urls: [URL]
        if let target, !target.isEmpty {
            let url = URL(string: target).flatMap { $0.scheme == nil ? nil : $0 } ?? URL(fileURLWithPath: (target as NSString).expandingTildeInPath)
            urls = NSWorkspace.shared.urlsForApplications(toOpen: url)
        } else {
            urls = ["/Applications", "/System/Applications", "/System/Applications/Utilities"].flatMap { folder in
                ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
                    .filter { $0.hasSuffix(".app") }
                    .map { URL(fileURLWithPath: folder).appendingPathComponent($0) }
            }
        }
        return urls.compactMap { describe($0, name: nil, bundleID: nil) }
    }

    static func defaultApplication(for target: String) -> [String: Any]? {
        let url = URL(string: target).flatMap { $0.scheme == nil ? nil : $0 } ?? URL(fileURLWithPath: (target as NSString).expandingTildeInPath)
        return NSWorkspace.shared.urlForApplication(toOpen: url).flatMap { describe($0, name: nil, bundleID: nil) }
    }

    /// An application by name, bundle identifier or path.
    static func applicationURL(named application: String) -> URL? {
        if application.hasPrefix("/") { return URL(fileURLWithPath: application) }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: application) { return url }
        let name = application.hasSuffix(".app") ? application : application + ".app"
        for folder in ["/Applications", "/System/Applications", "/System/Applications/Utilities"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    private static func describe(_ url: URL?, name: String?, bundleID: String?) -> [String: Any]? {
        guard let url else { return nil }
        let bundle = Bundle(url: url)
        var app: [String: Any] = [
            "name": name ?? FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
            "path": url.path,
        ]
        if let id = bundleID ?? bundle?.bundleIdentifier { app["bundleId"] = id }
        return app
    }
}

@MainActor
enum ThunderstormExtensionFeedback {
    private static let alertLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)

    /// A command's `confirmAlert`. Destructive questions default to the safe
    /// answer, as every one of Droppy's own do.
    static func confirm(title: String, message: String?, primaryTitle: String?, dismissTitle: String?, destructive: Bool) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = destructive ? .warning : .informational
        alert.messageText = title
        if let message { alert.informativeText = message }
        alert.addButton(withTitle: primaryTitle ?? String(localized: "OK"))
        alert.addButton(withTitle: dismissTitle ?? String(localized: "Cancel"))
        if destructive {
            alert.buttons.first?.hasDestructiveAction = true
            return DroppyNativeAlert.presentWithSafeDefault(alert, level: alertLevel) == .alertFirstButtonReturn
        }
        return DroppyNativeAlert.present(alert, level: alertLevel) == .alertFirstButtonReturn
    }

    enum PickedDate {
        case date(Date)
        /// "No Date": the command's value is cleared.
        case cleared
    }

    /// `Action.PickDate`: a date picker in a glass dialog. Nil when it was
    /// cancelled.
    static func pickDate(title: String, includesTime: Bool, minimum: Date?, maximum: Date?) -> PickedDate? {
        let picker = NSDatePicker(frame: NSRect(x: 0, y: 0, width: 260, height: 160))
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = includesTime ? [.yearMonthDay, .hourMinute] : [.yearMonthDay]
        picker.dateValue = Date()
        picker.minDate = minimum
        picker.maxDate = maximum
        picker.isBezeled = false
        picker.drawsBackground = false
        picker.sizeToFit()

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.accessoryView = picker
        alert.addButton(withTitle: String(localized: "Choose"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "No Date"))
        switch DroppyNativeAlert.present(alert, level: alertLevel) {
        case .alertFirstButtonReturn: return .date(picker.dateValue)
        case .alertThirdButtonReturn: return .cleared
        default: return nil
        }
    }

    /// Settings, Thunderstorm, Extensions, where an extension's preferences are.
    static func openPreferences(for installedExtension: ThunderstormInstalledExtension) {
        AppDelegate.openVelaSettingsPage(
            pageID: ThunderstormSettingsPages.extensionPage(installedExtension.id),
            title: installedExtension.title
        )
    }

    // MARK: HUD

    private static var hudPanel: NSPanel?
    private static var hudDismissal: DispatchWorkItem?

    /// A short line near the bottom of the screen after the launcher closes.
    static func showHUD(_ title: String) {
        guard !title.isEmpty else { return }
        hudDismissal?.cancel()
        hudPanel?.orderOut(nil)

        let host = NSHostingView(rootView: ThunderstormExtensionHUDView(title: title))
        host.sizingOptions = []
        let size = host.fittingSize
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? .zero
        let frame = NSRect(
            x: visible.midX - size.width / 2,
            y: visible.minY + visible.height * 0.12,
            width: size.width,
            height: size.height
        )
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // A floating surface: the system's appearance, live.
        panel.applyDroppySurfaceRole(.floating)
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = host
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }
        hudPanel = panel

        let dismissal = DispatchWorkItem {
            withMainThreadIsolation {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.25
                    panel.animator().alphaValue = 0
                }, completionHandler: {
                    withMainThreadIsolation {
                        panel.orderOut(nil)
                        if hudPanel === panel { hudPanel = nil }
                    }
                })
            }
        }
        hudDismissal = dismissal
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: dismissal)
    }
}

/// THE floating surface (`DroppyFloatingSurface`) as a capsule, in the
/// system's scheme with adaptive ink (docs-internal/appearance-policy.md).
private struct ThunderstormExtensionHUDView: View {
    let title: String

    var body: some View {
        Text(verbatim: title)
            .font(.body.weight(.medium))
            .foregroundStyle(AdaptiveColors.primaryTextAuto)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: 420)
            .background(DroppyFloatingSurface(cornerRadius: 9999))
            .padding(8)
            .fixedSize()
            .droppySurfaceRole(.floating)
    }
}
