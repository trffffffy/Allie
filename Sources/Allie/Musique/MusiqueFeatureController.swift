import AppKit
import SwiftUI

/// Lifecycle host for the embedded Musique engine inside Allie ("Stage").
/// Can be toggled on/off at runtime from Settings → Stage.
@MainActor
final class MusiqueFeatureController {
    static let shared = MusiqueFeatureController()

    private(set) var isRunning = false
    private(set) var menuBarController: MenuBarController?
    private(set) var lockScreenController: LockScreenController?
    let playerMonitor = PlayerMonitor()
    let scrobbler = ScrobblerService()
    let nowPlaying = NowPlayingService()
    private(set) var settingsWindow = MusiqueSettingsWindowController()
    private var attachedServices = false
    private var widgetObserver: NSObjectProtocol?

    /// Callback wired by AppDelegate to open Allie's own Stage settings pane.
    var onOpenSettings: (() -> Void)?

    private init() {}

    static func applyDockVisibility() {
        // Defer to Allie's own Dock visibility policy while embedded,
        // unless Musique's Dock toggle is explicitly enabled.
        if SettingsStore.shared.bool(["general", "show_in_dock"]) {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        }
    }

    static func setRegularPolicyForFullscreen() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func syncEnabled(_ enabled: Bool) {
        if enabled {
            start()
        } else {
            stop()
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true

        if !attachedServices {
            scrobbler.attach(monitor: playerMonitor)
            nowPlaying.attach(monitor: playerMonitor)
            NotificationService.shared.attach(monitor: playerMonitor, scrobbler: scrobbler)
            WebhookDispatcher.shared.attach(monitor: playerMonitor, scrobbler: scrobbler)
            HistoryRecorder.shared.attach(monitor: playerMonitor, scrobbler: scrobbler)
            LyricsPrefetcher.shared.attach(monitor: playerMonitor)
            PendingScrobbleQueue.shared.start()
            DebugServer.shared.attach(monitor: playerMonitor)
            WebScrobblerReceiver.shared.attach(monitor: playerMonitor)
            attachedServices = true
        }

        if SettingsStore.shared.bool(["debug", "server_enabled"]) {
            let port = UInt16(SettingsStore.shared.int(["debug", "server_port"]))
            DebugServer.shared.start(port: port == 0 ? 8765 : port)
        }

        if menuBarController == nil {
            menuBarController = MenuBarController(playerMonitor: playerMonitor, scrobbler: scrobbler)
        }
        if lockScreenController == nil {
            lockScreenController = LockScreenController(playerMonitor: playerMonitor)
        }

        playerMonitor.start()

        if widgetObserver == nil {
            widgetObserver = DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.nopxx.musique.WidgetCommand"),
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let command = notification.object as? String else { return }
                Task { @MainActor in
                    self?.executeCommand(command)
                }
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false

        if let widgetObserver {
            DistributedNotificationCenter.default().removeObserver(widgetObserver)
            self.widgetObserver = nil
        }

        menuBarController = nil
        lockScreenController = nil
        DebugServer.shared.stop()
    }

    func handleURL(_ url: URL) {
        guard url.scheme == "musique", let host = url.host else { return }
        executeCommand(host)
    }

    private func executeCommand(_ command: String) {
        switch command {
        case "play":       MusicAppController.play()
        case "pause":      MusicAppController.pause()
        case "playpause":  MusicAppController.playPause()
        case "next":       MusicAppController.next()
        case "previous":   MusicAppController.previous()
        case "fullscreen": menuBarController?.toggleDesktopFullscreen()
        default: break
        }
        playerMonitor.refresh()
    }

    func openSettings() {
        if let onOpenSettings {
            onOpenSettings()
        } else {
            settingsWindow.show()
        }
    }
}
