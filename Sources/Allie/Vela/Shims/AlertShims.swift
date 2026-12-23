import AppKit
import Foundation
import ObjectiveC

/// The visual style a Vela confirmation asks for.
enum DroppyAlertStyle {
    case informational
    case warning
    case critical

    var alertStyle: NSAlert.Style {
        switch self {
        case .informational: return .informational
        case .warning: return .warning
        case .critical: return .critical
        }
    }
}

private nonisolated(unsafe) var droppySymbolKey: UInt8 = 0
private nonisolated(unsafe) var droppyWithdrawnKey: UInt8 = 0

extension NSAlert {
    /// The SF Symbol shown beside the alert's title.
    var droppySymbol: String? {
        get { objc_getAssociatedObject(self, &droppySymbolKey) as? String }
        set { objc_setAssociatedObject(self, &droppySymbolKey, newValue, .OBJC_ASSOCIATION_COPY_NONATOMIC) }
    }

    fileprivate var droppyWithdrawn: Bool {
        get { (objc_getAssociatedObject(self, &droppyWithdrawnKey) as? Bool) ?? false }
        set { objc_setAssociatedObject(self, &droppyWithdrawnKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}

/// Presents NSAlerts the way Vela expects: on the owning window as a sheet when
/// one is available, modal otherwise, with a single app-wide "a question is
/// already up" flag so global hotkeys stay quiet while an alert is visible.
@MainActor
enum DroppyNativeAlert {
    private static var asking = 0
    private static var pendingResponses: [ObjectIdentifier: (NSApplication.ModalResponse) -> Void] = [:]
    private static var activeAlerts: [ObjectIdentifier: NSAlert] = [:]

    static var isAsking: Bool { !activeAlerts.isEmpty }

    static func present(
        _ alert: NSAlert,
        for window: NSWindow?,
        level: NSWindow.Level? = nil,
        completion: @escaping (NSApplication.ModalResponse) -> Void
    ) {
        prepare(alert, level: level)
        let id = ObjectIdentifier(alert)
        activeAlerts[id] = alert
        pendingResponses[id] = completion
        if let window, window.isVisible {
            alert.beginSheetModal(for: window) { response in
                Task { @MainActor in finish(alert, response: response) }
            }
        } else {
            DispatchQueue.main.async {
                let response = alert.runModal()
                finish(alert, response: response)
            }
        }
    }

    static func present(_ alert: NSAlert, level: NSWindow.Level? = nil) -> NSApplication.ModalResponse {
        prepare(alert, level: level)
        let id = ObjectIdentifier(alert)
        activeAlerts[id] = alert
        defer { activeAlerts.removeValue(forKey: id) }
        return alert.runModal()
    }

    static func presentWithSafeDefault(
        _ alert: NSAlert,
        level: NSWindow.Level? = nil
    ) -> NSApplication.ModalResponse {
        markSafeDefault(alert)
        return present(alert, level: level)
    }

    static func askWithSafeDefault(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        markSafeDefault(alert)
        return await withCheckedContinuation { continuation in
            let id = ObjectIdentifier(alert)
            activeAlerts[id] = alert
            pendingResponses[id] = { response in
                continuation.resume(returning: response)
            }
            if let window = NSApp.keyWindow, window.isVisible {
                alert.beginSheetModal(for: window) { response in
                    Task { @MainActor in finish(alert, response: response) }
                }
            } else {
                DispatchQueue.main.async {
                    let response = alert.runModal()
                    finish(alert, response: response)
                }
            }
        }
    }

    static func withdraw(_ alert: NSAlert) {
        guard activeAlerts[ObjectIdentifier(alert)] != nil else { return }
        alert.droppyWithdrawn = true
        let id = ObjectIdentifier(alert)
        let window = alert.window
        if let sheetParent = window.sheetParent {
            sheetParent.endSheet(window, returnCode: .cancel)
        } else {
            NSApp.abortModal()
            window.orderOut(nil)
        }
        finish(alert, response: .cancel)
        activeAlerts.removeValue(forKey: id)
    }

    static func confirm(
        title: String,
        message: String? = nil,
        actionButtonTitle: String,
        destructive: Bool = false,
        style: DroppyAlertStyle? = nil,
        symbol: String? = nil,
        cancelButtonTitle: String? = nil
    ) async -> Bool {
        let alert = NSAlert()
        alert.alertStyle = style?.alertStyle ?? (destructive ? .warning : .informational)
        alert.messageText = title
        if let message { alert.informativeText = message }
        alert.droppySymbol = symbol
        alert.addButton(withTitle: actionButtonTitle)
        alert.addButton(withTitle: cancelButtonTitle ?? String(localized: "Cancel"))
        if destructive { alert.buttons.first?.hasDestructiveAction = true }
        let response = await askWithSafeDefault(alert)
        return response == .alertFirstButtonReturn
    }

    static func confirm(
        title: String,
        message: String? = nil,
        actionButtonTitle: String,
        style: DroppyAlertStyle,
        destructive: Bool = false,
        symbol: String? = nil,
        cancelButtonTitle: String? = nil
    ) async -> Bool {
        await confirm(
            title: title,
            message: message,
            actionButtonTitle: actionButtonTitle,
            destructive: destructive,
            style: style,
            symbol: symbol,
            cancelButtonTitle: cancelButtonTitle
        )
    }

    static func showError(title: String, message: String) async {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.droppySymbol = "exclamationmark.triangle"
        alert.addButton(withTitle: String(localized: "OK"))
        _ = await askWithSafeDefault(alert)
    }

    private static func prepare(_ alert: NSAlert, level: NSWindow.Level?) {
        if let level { alert.window.level = level }
        alert.droppyWithdrawn = false
    }

    private static func markSafeDefault(_ alert: NSAlert) {
        guard alert.buttons.count > 1 else { return }
        // Escape picks the last (cancel) button; a destructive first button is
        // never the default.
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        if alert.buttons.first?.hasDestructiveAction == true {
            alert.buttons.first?.keyEquivalent = ""
        }
    }

    private static func finish(_ alert: NSAlert, response: NSApplication.ModalResponse) {
        let id = ObjectIdentifier(alert)
        activeAlerts.removeValue(forKey: id)
        let completion = pendingResponses.removeValue(forKey: id)
        completion?(response)
    }
}
