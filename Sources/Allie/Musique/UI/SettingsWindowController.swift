import AppKit
import SwiftUI

@MainActor
final class MusiqueSettingsWindowController {
    private var window: NSWindow?

    func show() {
        if let w = window {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(rootView: MusiqueSettingsView())
        host.view.frame = NSRect(x: 0, y: 0, width: 760, height: 560)
        let w = NSWindow(contentViewController: host)
        w.title = "Echo Settings"
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        w.titlebarAppearsTransparent = false
        w.setContentSize(NSSize(width: 760, height: 560))
        w.center()
        w.isReleasedWhenClosed = false
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}
