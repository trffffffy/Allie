import AppKit
import SwiftUI

/// Independent presentation state for the Lock Screen Music Widget.
/// Deliberately separate from the Dynamic Island's expansion state.
enum LockScreenMusicPresentation: Equatable {
    case compact
    case expanded
}

/// Borderless, non-activating floating panel sized strictly to the Lock Screen Music Widget.
/// It never covers the full screen, never replaces the wallpaper, and never steals focus
/// from the native loginwindow password field.
final class LockScreenPanelWindow: NSPanel {
    init(frame: NSRect) {
        super.init(contentRect: frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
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

/// Owns the standalone Lock Screen Music Widget panel.
/// Opens strictly in `.compact` mode centered above the native password field, and expands
/// in place on click to reveal larger artwork, synchronized lyrics, and volume controls.
@MainActor
final class LockScreenPanelManager {
    static let shared = LockScreenPanelManager()
    /// Posted when the panel is brought over the lock screen so the notch can stay above it.
    static let didPresent = Notification.Name("Allie.LockScreenPanel.didPresent")

    /// Compact widget dimensions (Dynamic Island-sized, matching reference).
    static let compactSize = NSSize(width: 356, height: 124)
    /// Maximum expanded widget dimensions (stays well inside screen bounds, clear of password UI).
    static let expandedMaxWidth: CGFloat = 760
    static let expandedHeight: CGFloat = 356
    /// Minimum clearance from bottom of screen so the native password field is never covered.
    static let passwordSafeBottomMargin: CGFloat = 210
    /// Minimum clearance from top of screen so the native Lock Screen clock stays unobstructed.
    static let clockSafeTopMargin: CGFloat = 170

    private weak var media: MediaController?
    private var window: LockScreenPanelWindow?
    private var hostingView: LockScreenPanelHostingView?
    private var observers: [NSObjectProtocol] = []
    private var isStarted = false
    private var isShowing = false
    private(set) var presentation: LockScreenMusicPresentation = .compact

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

    func setPresentation(_ next: LockScreenMusicPresentation, animated: Bool = true) {
        guard presentation != next else { return }
        presentation = next
        guard isShowing, let media, let screen else { return }
        updateWindowFrame(for: next, on: screen, animated: animated)
        updateRootView(media: media, size: targetFrame(for: next, on: screen).size)
    }

    func togglePresentation() {
        setPresentation(presentation == .compact ? .expanded : .compact, animated: true)
    }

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

    private func targetFrame(for state: LockScreenMusicPresentation, on screen: NSScreen) -> NSRect {
        let sf = screen.frame
        let size: NSSize
        switch state {
        case .compact:
            size = NSSize(
                width: min(Self.compactSize.width, max(280, sf.width - 40)),
                height: Self.compactSize.height
            )
        case .expanded:
            let maxAvailableHeight = max(260, sf.height - Self.passwordSafeBottomMargin - Self.clockSafeTopMargin)
            size = NSSize(
                width: min(Self.expandedMaxWidth, max(540, sf.width - 80)),
                height: min(Self.expandedHeight, maxAvailableHeight)
            )
        }

        let offset = CGFloat(AppSettings.shared.lockScreenSettings.clampedVerticalOffset)
        let x = sf.midX - size.width / 2
        let minY = sf.minY + Self.passwordSafeBottomMargin
        let maxY = max(minY, sf.maxY - Self.clockSafeTopMargin - size.height)
        let baseY: CGFloat = (state == .compact)
            ? (sf.minY + Self.passwordSafeBottomMargin + 36)
            : (sf.minY + Self.passwordSafeBottomMargin + max(0, (maxY - minY) * 0.45))
        let y = min(max(baseY + offset, minY), maxY)
        return NSRect(x: x.rounded(), y: y.rounded(), width: size.width.rounded(), height: size.height.rounded())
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
        if !isShowing {
            // Always start in compact mode; never auto-expand on lock.
            presentation = .compact
        }
        let window = makeWindowIfNeeded()
        let frame = targetFrame(for: presentation, on: screen)
        if window.frame != frame {
            window.setFrame(frame, display: true)
        }
        updateRootView(media: media, size: frame.size)
        window.orderFrontRegardless()
        NotchSpace.raiseOverLockScreen(window)
        if !isShowing {
            isShowing = true
            NotificationCenter.default.post(name: Self.didPresent, object: nil)
        }
    }

    private func updateWindowFrame(for state: LockScreenMusicPresentation, on screen: NSScreen, animated: Bool) {
        guard let window else { return }
        let frame = targetFrame(for: state, on: screen)
        guard window.frame != frame else { return }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.28
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                context.allowsImplicitAnimation = true
                window.animator().setFrame(frame, display: true)
            }
        } else {
            window.setFrame(frame, display: true)
        }
    }

    private func updateRootView(media: MediaController, size: NSSize) {
        guard let window else { return }
        let root = AnyView(
            LockScreenNowPlayingPanelView(
                media: media,
                presentation: presentation,
                onTogglePresentation: { [weak self] in self?.togglePresentation() },
                onCollapse: { [weak self] in self?.setPresentation(.compact, animated: true) }
            )
        )
        if let hostingView {
            hostingView.rootView = root
            hostingView.frame = NSRect(origin: .zero, size: size)
            if window.contentView !== hostingView { window.contentView = hostingView }
        } else {
            let host = LockScreenPanelHostingView(rootView: root)
            host.frame = NSRect(origin: .zero, size: size)
            host.autoresizingMask = [.width, .height]
            hostingView = host
            window.contentView = host
        }
    }

    private func hide() {
        guard let window, isShowing else { return }
        isShowing = false
        presentation = .compact
        window.orderOut(nil)
        NotchSpace.lowerFromLockScreen(window)
    }

    private func makeWindowIfNeeded() -> LockScreenPanelWindow {
        if let window { return window }
        let window = LockScreenPanelWindow(frame: NSRect(origin: .zero, size: Self.compactSize))
        self.window = window
        return window
    }
}
