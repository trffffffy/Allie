import AppKit
import SwiftUI

/// Borderless, non-activating window covering one display over the lock screen. It never takes
/// key focus; SwiftUI controls inside accept first mouse so the player stays usable while locked.
final class LockScreenPanelWindow: NSPanel {
    init(frame: NSRect) {
        super.init(contentRect: frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) - 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class LockScreenPanelHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the full-screen Lock Screen Now Playing panel (artwork, clock, synced lyrics, player).
@MainActor
final class LockScreenPanelManager {
    static let shared = LockScreenPanelManager()
    /// Posted when the panel is brought over the lock screen so the notch can stay above it.
    static let didPresent = Notification.Name("Allie.LockScreenPanel.didPresent")

    private weak var media: MediaController?
    private var window: LockScreenPanelWindow?
    private var hostingView: LockScreenPanelHostingView?
    private var observers: [NSObjectProtocol] = []
    private var isStarted = false
    private var isShowing = false

    func start(media: MediaController) {
        self.media = media
        guard !isStarted else {
            updatePresentation()
            return
        }
        isStarted = true

        observers.append(NotificationCenter.default.addObserver(
            forName: LockScreenManager.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePresentation() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePresentation() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePresentation() }
        })
        observeState()
        updatePresentation()
    }

    func stop() {
        isStarted = false
        observers.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
        observers.removeAll()
        hide()
        window?.close()
        window = nil
        hostingView = nil
    }

    var panelWindow: NSWindow? { window }

    private func observeState() {
        trackChanges { [weak self] in
            guard let self else { return }
            _ = AppSettings.shared.lockScreenSettings
            _ = LockScreenManager.shared.isLocked
            _ = LockScreenManager.shared.isPreparingLock
            _ = LockScreenManager.shared.isLockIdle
            _ = LockScreenManager.shared.didUnlockWithBiometric
            if let media = self.media {
                _ = media.hasMedia
                _ = media.trackKey
                _ = media.isPlaying
                _ = media.artworkKey
            }
            DispatchQueue.main.async { self.updatePresentation() }
        }
    }

    private var screen: NSScreen? {
        NSScreen.screens.first { $0.displayID == CGMainDisplayID() } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func updatePresentation() {
        guard isStarted, let media, let screen else {
            hide()
            return
        }
        let settings = AppSettings.shared.lockScreenSettings
        let lock = LockScreenManager.shared
        let shouldShow = settings.isMediaPanelEnabled
            && media.hasMedia
            && (lock.isLocked || lock.isPreparingLock)
        if shouldShow {
            present(media: media, on: screen)
        } else {
            hide()
        }
    }

    private func present(media: MediaController, on screen: NSScreen) {
        let window = makeWindowIfNeeded()
        let frame = screen.frame
        if window.frame != frame {
            window.setFrame(frame, display: true)
        }
        let root = AnyView(LockScreenNowPlayingPanelView(media: media, screen: screen))
        if let hostingView {
            hostingView.rootView = root
            hostingView.frame = NSRect(origin: .zero, size: frame.size)
            if window.contentView !== hostingView { window.contentView = hostingView }
        } else {
            let host = LockScreenPanelHostingView(rootView: root)
            host.frame = NSRect(origin: .zero, size: frame.size)
            host.autoresizingMask = [.width, .height]
            hostingView = host
            window.contentView = host
        }
        window.orderFrontRegardless()
        NotchSpace.raiseOverLockScreen(window)
        isShowing = true
        NotificationCenter.default.post(name: Self.didPresent, object: nil)
    }

    private func hide() {
        guard let window, isShowing else { return }
        isShowing = false
        window.orderOut(nil)
        NotchSpace.lowerFromLockScreen(window)
    }

    private func makeWindowIfNeeded() -> LockScreenPanelWindow {
        if let window { return window }
        let window = LockScreenPanelWindow(frame: .zero)
        self.window = window
        return window
    }
}
