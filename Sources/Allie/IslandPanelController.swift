import AppKit
import CoreAudio
import AllieKit
import LocalAuthentication
import SwiftUI

/// Borderless panel flush with the top-center of the main display, above the menu bar; only the
/// notch's own pixels take the pointer.
final class IslandPanel: NSPanel {
    init(size: CGSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        // Before the level: making a panel floating resets its level to the ordinary floating one.
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        // ignoresMouseEvents is deliberately never set: left alone, the window server lets clicks
        // and drags fall through the panel's transparent pixels and lands them on the notch itself.
        // Setting it (even back to false) switches that off, and with it drag-and-drop.
    }

    /// Only while a field in the notch is being typed in; the app in front stays in front.
    var takesKeyboard = false
    override var canBecomeKey: Bool { takesKeyboard }
    override var canBecomeMain: Bool { false }

    /// It sits over the menu bar on purpose; never let AppKit push it below.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Hosts the SwiftUI notch. Pointer tracking lives on `IslandHitRegionView` instead, so hover does
/// not depend on SwiftUI view bounds.
final class IslandHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A transparent, non-hit-testable view whose frame is the island's hit region: the full expanded
/// body PLUS `IslandMetrics.hitSlop` on every side, including the floating switcher pill. It uses
/// a single `.inVisibleRect` tracking area, so `updateTrackingAreas` (and frame changes driven by
/// `updateHitRegion`) keep the area following the island as it grows and shrinks.
final class IslandHitRegionView: NSView {
    var onPointer: (() -> Void)?
    private var trackingArea: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onPointer?()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onPointer?()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onPointer?()
    }
}

/// Owns the panel and turns the pointer, file drags and trackpad swipes into notch state.
@MainActor
final class IslandPanelController {
    private let panel = IslandPanel(size: Metrics.window)
    let model: IslandModel
    private let media: MediaController
    private let shelf: ShelfStore
    private let calendar: CalendarMonitor
    private let timer: NotchTimer
    private var monitors: [Any] = []
    private weak var hostView: IslandHostingView<IslandRootView>?
    private var hitRegionView: IslandHitRegionView?
    private var layoutObservationInstalled = false
    /// Nesting depth of NSMenu tracking (SwiftUI Menus, output picker); the island never collapses
    /// while this is above zero.
    private var menuTrackingDepth = 0
    private var pollTimer: Timer?
    private var pendingExpand: DispatchWorkItem?
    private var pendingCollapse: DispatchWorkItem?
    private var surfaceDismissalWork: DispatchWorkItem?
    private var surfaceTransitionWork: DispatchWorkItem?
    /// Delays shrinking the transparent panel until the close/resize morph has finished, so the
    /// animating island is never clipped by a window that already shrank.
    private var panelShrinkWork: DispatchWorkItem?
    private var swipeDistance: CGFloat = 0
    private var swipeActive = false
    /// The current two-finger gesture turned out horizontal, so it's paging (not scrolling the shelf).
    private var swipePaging = false
    /// The swipe has passed the point where releasing changes page (felt once as a haptic tick).
    private var swipePastThreshold = false
    /// The current two-finger gesture began over the timer's ruler, so it sets the time instead.
    private var swipeSetsTimer = false
    private var hideDots: DispatchWorkItem?
    private let tracksPointer: Bool
    private let settings = AppSettings.shared
    /// The display this notch is on.
    let displayID: CGDirectDisplayID
    /// Something fullscreen is in front (whether or not Settings says to hide for it).
    private var fullscreenInFront = false
    private var fullscreenWatcher: FullscreenWatcher?
    private var systemObservers: [NSObjectProtocol] = []
    /// Hidden because something fullscreen is in front.
    private var isSuppressed = false
    private var isLocked = false
    /// The drag pasteboard's change count when the mouse went down; a change means a drag with content.
    private var dragChangeCount = NSPasteboard(name: .drag).changeCount
    /// The current drag began inside the open notch (a file being dragged off the shelf).
    private var dragStartedInside = false
    /// Polls only while the mouse button is held, to spot file drags heading for the notch even when
    /// the dragging app keeps the drag events to itself.
    private var dragWatch: Timer?
    /// Files were just kept on the shelf by the drop that's finishing.
    private var justKept = false
    /// After keeping files the notch stays open on the shelf at least this long, as confirmation.
    private var holdOpenUntil = Date.distantPast

    private static let swipeThreshold: CGFloat = 70

    init(model: IslandModel, media: MediaController, outputs: AudioOutputController, shelf: ShelfStore,
         calendar: CalendarMonitor, timer: NotchTimer, displayID: CGDirectDisplayID = CGMainDisplayID(),
         tracksPointer: Bool = true) {
        self.displayID = displayID
        self.model = model
        self.media = media
        self.shelf = shelf
        self.tracksPointer = tracksPointer
        model.shelfStore = shelf

        self.calendar = calendar
        self.timer = timer
        model.timerIsActive = timer.isActive
        let host = IslandHostingView(rootView: IslandRootView(model: model, media: media, outputs: outputs,
                                                              shelf: shelf, calendar: calendar, timer: timer))
        host.sizingOptions = []
        hostView = host
        host.frame = NSRect(origin: .zero, size: Metrics.window)
        host.autoresizingMask = [.width, .height]
        let hit = IslandHitRegionView(frame: .zero)
        hit.onPointer = { [weak self] in self?.pointerMoved(dragging: false) }
        host.addSubview(hit)
        hitRegionView = hit
        model.onDropFiles = { [weak self] urls, target in self?.receive(urls, on: target) }
        model.onNotificationAction = { [weak self] action in self?.handle(action) }
        model.onEjectDrive = { [weak self] in self?.ejectShownDrive() }
        model.onTyping = { [weak self] typing in self?.setTyping(typing) }
        model.onOpenLayoutChange = { [weak self] in self?.updateOpenPanelSize() }
        replier.onText = { [weak self] text in self?.model.replyText = text }
        replier.onEnd = { [weak self] sent in self?.replyEnded(sent: sent) }
        panel.contentView = host

        place()
        observeLayout()
        applyOpenPanelSize(immediateShrink: true)
        panel.orderFrontRegardless()
        NotchSpace.pin(panel)
        // Its style can change in Settings.
        trackChanges { [weak self] in
            guard let self, let screen = self.screen else { return }
            _ = self.settings.preference(for: screen.displayKey)
            DispatchQueue.main.async { self.place() }
        }

        systemObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.place()
        })
        systemObservers.append(NotificationCenter.default.addObserver(
            forName: Notification.Name("Allie.SetPanelTyping"), object: nil, queue: .main) { [weak self] note in
            if let typing = note.object as? Bool {
                self?.setTyping(typing)
            }
        })
        systemObservers.append(NotificationCenter.default.addObserver(
            forName: Notification.Name("Allie.VelaIslandModeDidChange"), object: nil, queue: .main) { [weak self] note in
            guard let self, let active = note.object as? Bool else { return }
            MainActor.assumeIsolated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = active ? 0.14 : 0.22
                    ctx.timingFunction = CAMediaTimingFunction(name: active ? .easeIn : .easeOut)
                    self.panel.animator().alphaValue = active ? 0 : 1
                }
            }
        })
        // Any open NSMenu (card "..." menus, the output picker…) keeps the island open.
        systemObservers.append(NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuTrackingChanged(true) }
        })
        systemObservers.append(NotificationCenter.default.addObserver(
            forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuTrackingChanged(false) }
        })
        guard tracksPointer else { return }
        installPointerTracking()
        fullscreenWatcher = FullscreenWatcher(display: { [weak self] in self?.screen }) { [weak self] fullscreen in
            self?.fullscreenInFront = fullscreen
            self?.applyFullscreenSetting()
        }
        trackChanges { [weak self] in
            _ = self?.settings.hideInFullscreen
            DispatchQueue.main.async { self?.applyFullscreenSetting() }
        }

        // After sleep or the lock screen, make sure the notch is back in front and in its space.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            systemObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.restore()
            })
        }
        let distributed = DistributedNotificationCenter.default()
        systemObservers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.screenLocked()
        })
        systemObservers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.screenUnlocked()
        })
    }

    private var content: NotchContent { NotchContent.resolve(model: model, media: media, shelf: shelf, timer: timer) }

    // MARK: Battery

    /// Shows a battery event over the closed notch for a few seconds. Skipped while the notch is open,
    /// locked, hidden for a fullscreen app, or taking a drop.
    func showBatteryAlert(_ alert: BatteryAlert) {
        guard !model.isExpanded, !model.isDropping, !isSuppressed, model.lockPhase == .unlocked else { return }
        withAnimation(Motion.compact) { model.batteryAlert = alert }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.model.batteryAlert?.id == alert.id else { return }
            withIslandAnimation(Motion.close) { self.model.batteryAlert = nil }
        }
    }

    // MARK: Status and drives

    /// Shows a quick status (Caps Lock) for a moment; a newer one replaces it.
    func showStatus(_ alert: StatusAlert) {
        guard !model.isExpanded, !model.isDropping, !isSuppressed, model.lockPhase == .unlocked,
              model.notification == nil else { return }
        withAnimation(model.statusAlert == nil ? Motion.compact : .snappy(duration: 0.25)) { model.statusAlert = alert }
        Log.activity.info("status shown: \(alert.state, privacy: .public)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.model.statusAlert?.id == alert.id else { return }
            withIslandAnimation(Motion.close) { self.model.statusAlert = nil }
        }
    }

    private var hudToken = UUID()

    func showHUD(_ presentation: IslandHUDPresentation, duration: TimeInterval? = 1.8) {
        guard model.lockPhase == .unlocked, !model.isDropping else { return }
        // A lower-priority HUD does not displace a higher-priority one with a different id.
        if let current = model.hudPresentation, current.id != presentation.id,
           current.priority > presentation.priority {
            return
        }
        // Keep the island suppressed for ordinary interaction, but briefly reveal the system HUD
        // over fullscreen content. The panel is already a fullscreen auxiliary window; restore()
        // reasserts its display/Space placement before it is shown.
        if isSuppressed {
            restore()
            fade(visible: true)
        }
        let token = UUID()
        hudToken = token
        withAnimation(.snappy(duration: 0.28)) { model.hudPresentation = presentation }
        // A nil duration stays until the extension dismisses or replaces it.
        guard let duration else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + min(max(duration, 0.5), 30)) { [weak self] in
            guard let self, self.hudToken == token, self.model.hudPresentation?.id == presentation.id else { return }
            withIslandAnimation(Motion.close) { self.model.hudPresentation = nil }
            if self.isSuppressed { self.fade(visible: false) }
        }
    }

    func dismissHUD(id: String) {
        guard model.hudPresentation?.id == id else { return }
        hudToken = UUID()
        withIslandAnimation(Motion.close) { model.hudPresentation = nil }
    }

    // MARK: Touch ID

    private var touchIDDismissal: DispatchWorkItem?

    /// Mirrors a Touch ID prompt: the square drops when it appears, and a checkmark shows for a moment
    /// once a finger is accepted. Cancelled, it just folds back up. Not while locked or hidden for a
    /// fullscreen app.
    func showTouchID(_ event: TouchIDMonitor.Event) {
        switch event {
        case .began:
            guard !isSuppressed, model.lockPhase == .unlocked, !model.isDropping else { return }
            touchIDDismissal?.cancel()
            withIslandAnimation(Motion.open) { model.touchID = .waiting }
        case .retry:
            guard model.touchID == .waiting else { return }
            model.touchIDMisses += 1
            if settings.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
        case .ended(let succeeded):
            guard model.touchID == .waiting else { return }
            guard succeeded else {
                withIslandAnimation(Motion.close) { model.touchID = nil }
                return
            }
            model.touchID = .accepted
            if settings.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
            schedule(&touchIDDismissal, after: 1.1) { [weak self] in
                withIslandAnimation(Motion.close) { self?.model.touchID = nil }
            }
        }
    }

    private var driveDismissal: DispatchWorkItem?
    /// Ejects through the drive monitor; set by the app.
    var ejectDrive: ((DriveAlert, @escaping (Bool) -> Void) -> Void)?

    /// Shows a drive that connected (with Eject) or was ejected. It stays under the pointer.
    func showDrive(_ drive: DriveAlert) {
        guard !model.isExpanded, !model.isDropping, !isSuppressed, model.lockPhase == .unlocked,
              model.notification == nil else { return }
        withAnimation(Motion.compact) { model.driveAlert = drive }
        Log.activity.info("drive banner: \(String(describing: drive.phase), privacy: .public)")
        dismissDrive(after: drive.phase == .connected ? 4 : 2.5)
        if ProcessInfo.processInfo.environment["ALLIE_DEMO_DRIVES"] != nil, drive.phase == .connected {
            // For testing without clicking: press Eject a moment later.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.ejectShownDrive() }
        }
    }

    private func dismissDrive(after delay: TimeInterval) {
        driveDismissal?.cancel()
        schedule(&driveDismissal, after: delay) { [weak self] in
            withIslandAnimation(Motion.close) { self?.model.driveAlert = nil }
        }
    }

    private func ejectShownDrive() {
        guard let drive = model.driveAlert, drive.phase == .connected || drive.phase == .inUse else { return }
        driveDismissal?.cancel()
        model.driveAlert?.phase = .ejecting
        ejectDrive?(drive) { [weak self] done in
            guard let self, self.model.driveAlert?.id == drive.id else { return }
            self.model.driveAlert?.phase = done ? .ejected : .inUse
            self.dismissDrive(after: done ? 1.8 : 3)
        }
    }

    // MARK: Notifications

    /// A notification stays this long, and a little longer after the pointer leaves it.
    private static let notificationDuration: TimeInterval = 5
    private var notificationDismissal: DispatchWorkItem?
    private let replier = NotificationReplier()

    /// Shows a notification below the notch, unless the notch is busy (open, taking a drop, locked,
    /// hidden for a fullscreen app, or you're replying to another); then macOS shows its own banner.
    func showNotification(_ notification: NotchNotification) -> Bool {
        guard !model.isExpanded, !model.isDropping, !isSuppressed, model.lockPhase == .unlocked,
              !replier.isActive else { return false }
        pendingExpand?.cancel()
        pendingExpand = nil
        if let current = model.notification, current.id != notification.id {
            clearNotification()
        }
        withAnimation(model.notification == nil ? Motion.compact : .snappy(duration: 0.35)) {
            model.notification = notification
        }
        dismissNotification(after: Self.notificationDuration)
        if ProcessInfo.processInfo.environment["ALLIE_DEMO_SWIPE"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.demoNotificationSwipe() }
        }
        if let text = ProcessInfo.processInfo.environment["ALLIE_DEMO_REPLY"], notification.canReply {
            // For testing replies without typing: reply on its own, then type and press Return.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.handle(.reply) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.replier.debugType(text) }
        }
        return true
    }

    private func dismissNotification(after delay: TimeInterval) {
        notificationDismissal?.cancel()
        schedule(&notificationDismissal, after: delay) { [weak self] in
            withIslandAnimation(Motion.close) { self?.clearNotification() }
        }
    }

    private func clearNotification() {
        let leaving = model.notification
        if replier.isActive { replier.cancel() }
        model.notification = nil
        model.replyPhase = .none
        model.replyText = ""
        model.notificationLift = 0
        leaving?.onDismissed?()
    }

    private func handle(_ action: NotificationAction) {
        guard let notification = model.notification else { return }
        switch action {
        case .open:
            notificationDismissal?.cancel()
            notification.open()
            withIslandAnimation(Motion.close) { clearNotification() }
        case .action(let actionID):
            notificationDismissal?.cancel()
            notification.onAction?(actionID)
            withIslandAnimation(Motion.close) { clearNotification() }
        case .reply:
            notificationDismissal?.cancel()
            notificationDismissal = nil
            model.replyText = ""
            withAnimation(.snappy(duration: 0.35)) { model.replyPhase = .typing }
            replier.begin(notification) { [weak self] ready in
                guard let self, !ready else { return }
                // No reply box after all: open the conversation instead.
                notification.open()
                withIslandAnimation(Motion.close) { self.clearNotification() }
            }
        case .send:
            replier.send()
        }
    }

    private func replyEnded(sent: Bool) {
        guard model.notification != nil else { return }
        if sent {
            withAnimation(.snappy(duration: 0.3)) { model.replyPhase = .sent }
            dismissNotification(after: 1.2)
        } else {
            withAnimation(.snappy(duration: 0.35)) {
                model.replyPhase = .none
                model.replyText = ""
            }
            dismissNotification(after: 2)
        }
    }

    // MARK: Connected devices

    /// Shows headphones or a speaker that just connected, then fills in their battery level as soon
    /// as the system has it (AirPods report it a moment after connecting).
    func showDeviceAlert(_ device: AudioOutputDevice) {
        guard canShowDeviceAlert else { return }
        let alert = DeviceAlert(symbol: device.symbol, name: device.shortName, awaitingBattery: device.isBluetooth)
        guard device.isBluetooth else { return present(alert, of: device) }
        // Wait a moment for the product's spinning video and battery, so the banner opens complete
        // rather than swapping its art in after.
        var presented = false
        let presentOnce = { [weak self] (found: BluetoothInfo.Device?, spin: URL?) in
            guard !presented, let self, self.canShowDeviceAlert else { return }
            presented = true
            var alert = alert
            alert.spin = spin
            if let level = found?.level { alert.battery = level; alert.awaitingBattery = false }
            self.present(alert, of: device)
        }
        BluetoothInfo.lookup(address: device.bluetoothAddress, name: device.name) { presentOnce($0, $1) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { presentOnce(nil, nil) }
    }

    /// For trying the activity without connecting anything. ALLIE_DEMO_DEVICE=<product ID, e.g. 0x2024>
    /// shows that product; ALLIE_DEMO_DEVICE=<the name of connected headphones> goes through the same
    /// lookup as a real connection.
    func showDemoDevice(_ demo: String) {
        guard let productID = BluetoothInfo.hex(demo) else {
            return showDeviceAlert(AudioOutputDevice(id: 0, name: demo, transport: kAudioDeviceTransportTypeBluetooth, uid: nil))
        }
        let device = AudioOutputDevice(id: 0, name: "AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth, uid: nil)
        var alert = DeviceAlert(symbol: device.symbol, name: device.shortName, battery: 85)
        alert.spin = ProductSpin.url(productID: productID)
        present(alert, of: device)
    }

    private var canShowDeviceAlert: Bool {
        !model.isExpanded && !model.isDropping && !isSuppressed && model.lockPhase == .unlocked
    }

    private func present(_ alert: DeviceAlert, of device: AudioOutputDevice) {
        withAnimation(Motion.compact) { model.deviceAlert = alert }
        let steps: [(TimeInterval, () -> Void)] = [
            (0.35, { self.model.deviceAlert?.bounces += 1 }),
            (2.6, { withAnimation(Motion.compact) { self.model.deviceAlert?.isBanner = false } }),
            (4.8, { withIslandAnimation(Motion.close) { self.model.deviceAlert = nil } }),
        ]
        for (delay, step) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard self?.model.deviceAlert?.id == alert.id else { return }
                step()
            }
        }
        guard alert.awaitingBattery || (device.isBluetooth && alert.spin == nil) else { return }
        fillIn(device, alert: alert, retries: 2)
    }

    /// Fills in what wasn't known when the banner opened: the battery level and the spinning video.
    private func fillIn(_ device: AudioOutputDevice, alert: DeviceAlert, retries: Int) {
        BluetoothInfo.lookup(address: device.bluetoothAddress, name: device.name) { [weak self] found, spin in
            guard let self, self.model.deviceAlert?.id == alert.id else { return }
            if self.model.deviceAlert?.spin == nil, let spin {
                withAnimation(.easeOut(duration: 0.25)) { self.model.deviceAlert?.spin = spin }
            }
            if let level = found?.level {
                withAnimation(.snappy(duration: 0.3)) {
                    self.model.deviceAlert?.battery = level
                    self.model.deviceAlert?.awaitingBattery = false
                }
            } else if retries > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    self.fillIn(device, alert: alert, retries: retries - 1)
                }
            } else {
                withAnimation(.snappy(duration: 0.3)) { self.model.deviceAlert?.awaitingBattery = false }
            }
        }
    }

    // MARK: Lock screen

    /// Widens with an open padlock, then snaps the shackle shut, like the iPhone's Dynamic Island.
    /// With "Show on the lock screen" off, the notch simply fades away until unlock.
    func screenLocked() {
        isLocked = true
        model.touchID = nil   // the lock screen has its own fingerprint
        endDropMode()
        dismissExpandedSurface(reason: .hostPolicy, animated: false)
        setExpanded(false)
        guard settings.showOnLockScreen else {
            fade(visible: false)
            return
        }
        restore()
        panel.alphaValue = 1   // shown over the lock screen even if a fullscreen app was in front
        withIslandAnimation(Motion.open) { model.lockPhase = .locking }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.isLocked else { return }
            withAnimation(.snappy) { self.model.lockPhase = .locked }
        }
        watchFingerprint()
    }

    private var lockSensor: UUID?

    /// On Macs with Touch ID, the fingerprint beside the padlock follows the sensor while locked.
    private func watchFingerprint() {
        guard lockSensor == nil, LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return }
        withAnimation(.snappy) { model.lockFinger = .resting }
        lockSensor = TouchIDSensor.shared.start { [weak self] event in
            guard let self, self.isLocked, let finger = self.model.lockFinger else { return }
            switch event {
            case .fingerDown where finger == .resting:
                withAnimation(Motion.compact) { self.model.lockFinger = .reading }
            case .tryAgain where finger != .matched:
                self.model.lockMisses += 1
            case .matched:
                withAnimation(.snappy) { self.model.lockFinger = .matched }
                if self.settings.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
            case .cancelled where finger == .reading, .armed where finger == .reading:
                withAnimation(Motion.compact) { self.model.lockFinger = .resting }
            default:
                break
            }
        }
    }

    private func stopWatchingFingerprint() {
        TouchIDSensor.shared.stop(lockSensor)
        lockSensor = nil
    }

    /// Springs the shackle open, holds a beat, then returns to the normal notch.
    func screenUnlocked() {
        guard isLocked else {
            restore()
            return
        }
        isLocked = false
        stopWatchingFingerprint()
        model.lockMusicKept = false
        restore()
        guard model.lockPhase != .unlocked else {
            model.lockFinger = nil
            return
        }
        // The fingerprint turns into a check as the padlock opens; unlocked some other way (a password,
        // an Apple Watch), the padlock simply opens. The unlock can be announced a moment before the
        // sensor's match reaches Allie, so a finger still being read counts as matched.
        let byFinger = model.lockFinger == .matched || model.lockFinger == .reading
        withAnimation(.snappy) { model.lockFinger = byFinger ? .matched : nil }
        withAnimation(.snappy) { model.lockPhase = .unlocking }
        // Leave the lock screen's space just after it's gone, so nothing flickers on the way out.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, !self.isLocked else { return }
            NotchSpace.lowerFromLockScreen(self.panel)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self, !self.isLocked else { return }
            withIslandAnimation(Motion.close) {
                self.model.lockPhase = .unlocked
                self.model.lockFinger = nil
            }
            if self.isSuppressed { self.fade(visible: false) }
        }
    }

    private func restore() {
        place()
        panel.orderFrontRegardless()
        if isLocked && settings.showOnLockScreen {
            NotchSpace.raiseOverLockScreen(panel)
        } else {
            NotchSpace.pin(panel)
        }
        if !isLocked && !isSuppressed && panel.alphaValue < 1 { fade(visible: true) }
    }

    private func applyFullscreenSetting() {
        setSuppressed(fullscreenInFront && settings.hideInFullscreen)
    }

    /// Fades the notch away while a fullscreen app is in front, and back when it leaves.
    private func setSuppressed(_ suppressed: Bool) {
        guard suppressed != isSuppressed else { return }
        isSuppressed = suppressed
        if suppressed {
            endDropMode()
            dismissExpandedSurface(reason: .hostPolicy, animated: false)
            setExpanded(false)
        }
        guard model.lockPhase == .unlocked else { return }   // the lock screen always shows it
        fade(visible: !suppressed)
    }

    private func fade(visible: Bool) {
        if ReduceMotionObserver.shared.isReduced {
            panel.alphaValue = visible ? 1 : 0
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = visible ? 0.25 : 0.12
            panel.animator().alphaValue = visible ? 1 : 0
        }
    }

    /// The display's screen, while it's connected.
    var screen: NSScreen? { NSScreen.screens.first { $0.displayID == displayID } }

    /// At the top center of its display, measured for that display.
    private func place(display: Bool = true) {
        guard let screen else { return }
        model.availableScreenWidth = screen.visibleFrame.width
        let geometry = NotchGeometry(screen: screen)
        if model.geometry != geometry {
            // Switching between notch and island morphs one into the other; other changes (a new
            // display, a different menu bar) just apply.
            var restyled = model.geometry
            restyled.style = geometry.style
            if restyled == geometry {
                withIslandAnimation(Motion.morph) { model.geometry = geometry }
            } else {
                model.geometry = geometry
            }
        }
        let frame = screen.frame
        let size = CGSize(width: min(max(1, model.panelSize.width), frame.width),
                          height: min(max(1, model.panelSize.height), frame.height))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(NSRect(x: frame.midX - size.width / 2,
                              y: frame.maxY - size.height,
                              width: size.width, height: size.height),
                       display: display)
        hostView?.frame = NSRect(origin: .zero, size: size)
        CATransaction.commit()
        updateHitRegion()
    }

    /// Sizes the transparent panel to the island's natural (content-hugging) body plus the floating
    /// switcher when expanded. Margins cover hover slop and elastic/spring overshoot, so the window
    /// never clips the island; the panel itself stays centered on the display. Growth is immediate;
    /// shrinking waits for the morph to finish so the closing shape is never cut off.
    private func updateOpenPanelSize() {
        applyOpenPanelSize(immediateShrink: false, display: false)
    }

    private func applyOpenPanelSize(immediateShrink: Bool, assumingExpanded: Bool? = nil, display: Bool = false) {
        guard model.expandedSurfaceMount == nil, let screen else { return }
        model.availableScreenWidth = screen.visibleFrame.width
        let targetExpanded = assumingExpanded ?? model.isExpanded
        let spec: NotchSpec
        if targetExpanded && !model.isExpanded {
            spec = model.geometry.expanded(contentHeight: model.openContentHeight,
                                           contentWidth: model.openContentWidth)
        } else {
            spec = content.spec(in: model.geometry, model: model)
        }
        let margin = IslandMetrics.hitSlop + 10
        let bubbleSideReserve = bubbleSidePadding(spec: spec, targetExpanded: targetExpanded)
        var neededWidth = spec.body.width + 2 * max(margin, bubbleSideReserve)
        var neededHeight = spec.topInset + spec.body.height + 2 * margin
        if targetExpanded,
           !(model.expandedSurfaceMount?.descriptor.suppresses.contains(.floatingNavLane) ?? false) {
            let dock = Metrics.dockSize(pageCount: pages.count)
            let scaled = CGFloat(Metrics.normalizedDockScale(settings.dockScale))
            let dx = abs(CGFloat(Metrics.normalizedDockOffsetX(settings.dockOffsetX)))
            let dy = CGFloat(Metrics.normalizedDockOffsetY(settings.dockOffsetY))
            neededWidth = max(neededWidth, dock.width * scaled + 2 * dx + 2 * margin)
            neededHeight = max(neededHeight,
                               spec.topInset + spec.body.height + Metrics.dockGap
                               + dock.height * scaled + max(0, dy) + margin)
        }
        let frame = screen.frame
        let target = CGSize(width: min(max(1, neededWidth), frame.width),
                            height: min(max(1, neededHeight), frame.height))
        LayoutDebugLog.record("panel", size: target)
        let current = model.panelSize
        let grown = CGSize(width: max(current.width, target.width),
                           height: max(current.height, target.height))
        if grown != current {
            panelShrinkWork?.cancel()
            panelShrinkWork = nil
            model.panelSize = grown
            place(display: display)
        }
        let needsShrink = grown.width > target.width + 0.5 || grown.height > target.height + 0.5
        if needsShrink {
            if immediateShrink {
                panelShrinkWork = nil
                if model.panelSize != target {
                    model.panelSize = target
                    place(display: display)
                } else {
                    updateHitRegion()
                }
            } else {
                panelShrinkWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.panelShrinkWork = nil
                    self.applyOpenPanelSize(immediateShrink: true, display: false)
                }
                panelShrinkWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: work)
                if grown == current { updateHitRegion() }
            }
        } else {
            panelShrinkWork?.cancel()
            panelShrinkWork = nil
            if grown == current { updateHitRegion() }
        }
    }

    // MARK: Hit region

    /// The current shape with panel centering filled in (SwiftUI centers the island in the panel).
    private func currentSpec() -> NotchSpec {
        var spec = content.spec(in: model.geometry, model: model)
        spec.panelSize = model.panelSize
        return spec
    }

    private func currentDockRect(spec: NotchSpec) -> CGRect {
        guard model.isExpanded,
              model.expandedSurfaceMount?.descriptor.suppresses.contains(.floatingNavLane) != true else { return .zero }
        return Metrics.dockRect(spec: spec, pageCount: pages.count, scale: settings.dockScale,
                                offsetX: settings.dockOffsetX, offsetY: settings.dockOffsetY)
    }

    private func bubbleSidePadding(spec: NotchSpec, targetExpanded: Bool) -> CGFloat {
        guard !targetExpanded, model.lockPhase == .unlocked else { return 0 }
        let slots = model.liveActivitySlots
        guard slots.left != nil || slots.right != nil else { return 0 }
        let circleSize = min(spec.body.height, 34)
        let spacing: CGFloat = 8
        let maxShift = CGFloat(AppSettings.shared.liveActivitySettings.clampedSwipeShift)
        let stretchBleed: CGFloat = 24
        return spec.ear.width + spacing + circleSize + maxShift + stretchBleed
    }

    /// Rect used for both the tracking area and collapse hit-testing: a plain rectangle around the
    /// body, the switcher pill and the gap between them, outset by the hit slop on all sides.
    private func expandedHitRect(body: CGRect, dock: CGRect) -> CGRect {
        let slop = IslandMetrics.hitSlop + (model.isExpanded ? 2 : 0)
        var rect = body.insetBy(dx: -slop, dy: -slop)
        if !model.isExpanded && model.lockPhase == .unlocked {
            let slots = model.liveActivitySlots
            if slots.left != nil || slots.right != nil {
                let spec = currentSpec()
                let circleSize = min(spec.body.height, 34)
                let spacing: CGFloat = 8
                let extra = spec.ear.width + spacing + circleSize + 16
                if slots.left != nil {
                    rect = rect.union(CGRect(x: body.minX - extra, y: body.minY - 8,
                                             width: extra, height: body.height + 16))
                }
                if slots.right != nil {
                    rect = rect.union(CGRect(x: body.maxX, y: body.minY - 8,
                                             width: extra, height: body.height + 16))
                }
            }
        }
        if !dock.isEmpty {
            rect = rect.union(dock.insetBy(dx: -slop, dy: -slop))
            rect = rect.union(CGRect(x: min(rect.minX, dock.minX), y: min(rect.minY, dock.minY),
                                     width: max(rect.maxX, dock.maxX) - min(rect.minX, dock.minX),
                                     height: max(rect.maxY, dock.maxY) - min(rect.minY, dock.minY)))
        }
        if model.isDropping {
            let drop = model.geometry.drop.bodyRect.insetBy(dx: -slop - 24, dy: -slop - 24)
            rect = rect.union(drop)
        }
        return rect
    }

    /// Applies the hit region to the non-hit-testable tracking view, converting from panel
    /// top-left coordinates. The `.inVisibleRect` tracking area follows the view's frame.
    private func updateHitRegion() {
        guard let hit = hitRegionView, let host = hostView else { return }
        guard !isSuppressed else {
            if hit.frame != .zero { hit.frame = .zero }
            return
        }
        let spec = currentSpec()
        let rect = expandedHitRect(body: spec.bodyRect, dock: currentDockRect(spec: spec))
        let frame: CGRect
        if host.isFlipped {
            frame = rect
        } else {
            frame = CGRect(x: rect.minX, y: host.bounds.height - rect.maxY, width: rect.width, height: rect.height)
        }
        if hit.frame != frame {
            hit.frame = frame
            hit.updateTrackingAreas()
        }
    }

    /// Re-arms observation so the hit region and panel follow every size-affecting change: section
    /// switches, widget edit mode, extension surfaces, dock placement and display geometry.
    private func observeLayout() {
        withObservationTracking {
            _ = layoutSignature()
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.observeLayout()
                self.layoutDidChange()
            }
        }
    }

    private func layoutSignature() -> [CGFloat] {
        let spec = content.spec(in: model.geometry, model: model)
        let dock = currentDockRect(spec: spec)
        let editing = model.isEditingWidgets ? 1 : 0
        let expanded = model.isExpanded ? 1 : 0
        let scale = settings.dockScale
        let dx = settings.dockOffsetX
        let dy = settings.dockOffsetY
        let slots = model.liveActivitySlots
        return [spec.body.width, spec.body.height, spec.panelSize.width,
                dock.minX, dock.minY, dock.width, dock.height,
                CGFloat(editing), CGFloat(expanded), CGFloat(scale), CGFloat(dx), CGFloat(dy),
                model.panelSize.width, model.panelSize.height, timer.isActive ? 1 : 0,
                slots.left != nil ? 1 : 0, slots.right != nil ? 1 : 0]
    }

    private func layoutDidChange() {
        if model.timerIsActive != timer.isActive {
            model.timerIsActive = timer.isActive
        }
        updateOpenPanelSize()
        updateHitRegion()
    }

    private func menuTrackingChanged(_ open: Bool) {
        menuTrackingDepth = max(0, menuTrackingDepth + (open ? 1 : -1))
        model.isMenuOpen = menuTrackingDepth > 0 || model.isMenuOpen && open
        if menuTrackingDepth > 0 {
            pendingCollapse?.cancel()
            pendingCollapse = nil
        } else {
            model.isMenuOpen = false
            pointerMoved(dragging: false)
        }
    }

    // MARK: Pointer

    /// Extension shelf service: make the panel key so it can receive keyboard input.
    func makeKeyForExtension() { panel.makeKey() }

    /// Extension notification service: dismiss a banner by notification ID.
    @discardableResult
    func clearNotificationIfCurrent(id: String) -> Bool {
        guard model.notification?.id == id else { return false }
        clearNotification()
        return true
    }

    /// Takes the notch down for good, when its display goes away or Settings no longer shows it there.
    func close(reason: ExpandedSurfaceDismissalReason = .hostPolicy) {
        dismissExpandedSurface(reason: reason, animated: false)
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        for observer in systemObservers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        systemObservers.removeAll()
        fullscreenWatcher?.stop()
        fullscreenWatcher = nil
        pollTimer?.invalidate()
        dragWatch?.invalidate()
        if replier.isActive { replier.cancel() }
        [pendingExpand, pendingCollapse, hideDots, notificationDismissal, driveDismissal].forEach { $0?.cancel() }
        surfaceDismissalWork?.cancel()
        surfaceTransitionWork?.cancel()
        panelShrinkWork?.cancel()
        panelShrinkWork = nil
        panel.orderOut(nil)
        panel.close()
    }

    /// Hover comes from the hosting view's tracking area, kept on the notch's current shape. Clicks
    /// are watched (cheaply, only on press) to spot file drags starting elsewhere.
    private func installPointerTracking() {
        // The hit region follows the island through the layout observation installed in init.
        updateHitRegion()
        let downs: NSEvent.EventTypeMask = [.leftMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: downs, handler: { [weak self] _ in
            self?.mouseWentDown(inside: false)
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: downs, handler: { [weak self] event in
            self?.mouseWentDown(inside: true)
            return event
        }) { monitors.append(local) }
        if let scroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handleScroll(event)
        }) { monitors.append(scroll) }
    }

    /// While open or taking a drop, also poll: the pointer can leave through a menu bar item where
    /// no move events reach us, and a drag ends without one. Closed, nothing ticks in the background.
    private func updatePolling() {
        let needed = model.isExpanded || model.isDropping
        if needed, pollTimer == nil {
            pollTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                self?.pointerMoved(dragging: false)
            }
            pollTimer?.tolerance = 0.08
        } else if !needed {
            pollTimer?.invalidate()
            pollTimer = nil
        }
    }

    /// Pointer location in panel coordinates with a top-left origin, matching SwiftUI's.
    private var pointer: CGPoint {
        let location = NSEvent.mouseLocation
        let frame = panel.frame
        return CGPoint(x: location.x - frame.minX, y: frame.maxY - location.y)
    }

    private var mouseIsDown: Bool { NSEvent.pressedMouseButtons & 1 != 0 }

    private func mouseWentDown(inside: Bool) {
        // On the lock screen a click brings the lock screen's own window forward; stay in front of it.
        if isLocked, settings.showOnLockScreen {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, self.isLocked else { return }
                self.panel.orderFrontRegardless()
                NotchSpace.raiseOverLockScreen(self.panel)
            }
        }
        // Clicking elsewhere while adding a reminder keeps what was typed, like Reminders does.
        if !inside, model.isTyping {
            let typed = model.typedText.trimmingCharacters(in: .whitespaces)
            if !typed.isEmpty { RemindersMonitor.shared.add(typed) }
            setTyping(false)
        }
        if !inside, let mount = model.expandedSurfaceMount,
           !mount.descriptor.suppresses.contains(.outsideClickDismissal), !model.isTyping,
           !isDraggingFiles {
            let spec = currentSpec()
            let body = spec.bodyRect
            let dock = currentDockRect(spec: spec)
            if !body.insetBy(dx: -IslandMetrics.hitSlop, dy: -IslandMetrics.hitSlop).contains(pointer)
                && !dock.insetBy(dx: -IslandMetrics.hitSlop, dy: -IslandMetrics.hitSlop).contains(pointer) {
                dismissExpandedSurface(dropletID: mount.dropletID, reason: .userCollapsedShelf)
            }
        }
        dragChangeCount = NSPasteboard(name: .drag).changeCount
        dragStartedInside = inside
        // A click on a notification opens it; a click on the closed notch opens the notch (the only
        // way in, with hover-to-open turned off).
        if inside, !model.isExpanded, !isSuppressed, model.lockPhase == .unlocked,
           currentSpec().bodyRect.contains(pointer) {
            // A notification handles its own clicks (open, Reply, send).
            if ![.notification, .notificationReply, .drive, .agentAlert].contains(content) { setExpanded(true) }
        }
        guard !inside, dragWatch == nil else { return }
        dragWatch = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
            guard let self, self.mouseIsDown else {
                timer.invalidate()
                self?.dragWatch = nil
                self?.pointerMoved(dragging: false)
                return
            }
            self.pointerMoved(dragging: true)
        }
        dragWatch?.tolerance = 0.01
    }

    private func pointerMoved(dragging: Bool) {
        guard tracksPointer else { return }
        guard !isSuppressed, model.lockPhase == .unlocked else { return }
        if dragging, !dragStartedInside, settings.shelfEnabled, isDraggingFiles { fileDragMoved() }
        if model.isDropping {
            if !mouseIsDown { finishDrop() }
            return
        }

        let point = pointer
        let spec = currentSpec()
        let body = spec.bodyRect
        if model.isExpanded {
            let dock = currentDockRect(spec: spec)
            let hit = expandedHitRect(body: body, dock: dock)
            let overNotch = body.contains(point)
            let local = CGPoint(x: point.x - body.minX, y: point.y - body.minY)
            if model.pointer != (overNotch ? local : nil) { model.pointer = overNotch ? local : nil }
            // Stays open while the mouse is held (dragging a file off the shelf, or scrubbing), and
            // briefly after files are kept. The floating dock belongs to the open interaction area.
            let suppressesAutoCollapse = model.expandedSurfaceMount?.descriptor.suppresses.contains(.autoCollapse) == true
            let blocked = model.isDropping || model.isTyping || model.isMenuOpen || model.isEditingWidgets
                || model.isHeldOpenForExtension || isDraggingFiles || mouseIsDown || Date() < holdOpenUntil
            if suppressesAutoCollapse {
                pendingCollapse?.cancel()
                pendingCollapse = nil
            } else if hit.contains(point) || blocked {
                pendingCollapse?.cancel()
                pendingCollapse = nil
            } else if pendingCollapse == nil {
                schedule(&pendingCollapse, after: IslandMetrics.collapseDelay) { [weak self] in
                    guard let self else { return }
                    self.pendingCollapse = nil
                    // Exit events near edges and rounded corners can fire while the cursor is still
                    // inside the island: re-check the real pointer location against the hit rect.
                    let nowSpec = self.currentSpec()
                    let nowHit = self.expandedHitRect(body: nowSpec.bodyRect, dock: self.currentDockRect(spec: nowSpec))
                    if nowHit.contains(self.pointer) || self.mouseIsDown { return }
                    if self.model.isDropping || self.model.isTyping || self.model.isMenuOpen
                        || self.model.isEditingWidgets || self.model.isHeldOpenForExtension
                        || self.isDraggingFiles || Date() < self.holdOpenUntil { return }
                    if self.checkSuppressedOnCollapse() { return }
                    if let mount = self.model.expandedSurfaceMount {
                        self.dismissExpandedSurface(dropletID: mount.dropletID, reason: .userCollapsedShelf)
                    } else {
                        self.setExpanded(false)
                    }
                }
            }
        } else if content == .drive {
            // Under the pointer a drive banner stays; it goes a moment after the pointer leaves.
            let over = body.insetBy(dx: -4, dy: -4).contains(point)
            if over, driveDismissal != nil {
                driveDismissal?.cancel()
                driveDismissal = nil
            } else if !over, driveDismissal == nil, model.driveAlert?.phase != .ejecting {
                dismissDrive(after: 2)
            }
        } else if content == .notification || content == .notificationReply {
            // Under the pointer a notification stays (and a chat grows its reply box); it goes a moment
            // after the pointer leaves. While you're replying it stays regardless.
            let over = body.insetBy(dx: -4, dy: -4).contains(point)
            let local = CGPoint(x: point.x - body.minX, y: point.y - body.minY)
            if (model.pointer != nil) != over {
                withAnimation(.snappy(duration: 0.3)) { model.pointer = over ? local : nil }
            } else if over, model.pointer != local {
                model.pointer = local
            }
            if model.replyPhase != .none { return }
            if over, notificationDismissal != nil {
                notificationDismissal?.cancel()
                notificationDismissal = nil
            } else if !over, notificationDismissal == nil {
                dismissNotification(after: 2)
            }
        } else {
            if model.pointer != nil { model.pointer = nil }
            let overNotch = body.insetBy(dx: -4, dy: -4).contains(point)
            if overNotch && !mouseIsDown {
                if pendingExpand == nil {
                    if settings.openOnHover {
                        schedule(&pendingExpand, after: settings.hoverDelay.seconds) { [weak self] in
                            self?.setExpanded(true)
                        }
                    }
                }
            } else {
                pendingExpand?.cancel()
                pendingExpand = nil
            }
        }
    }

    private func checkSuppressedOnCollapse() -> Bool {
        isSuppressed || model.lockPhase != .unlocked
    }

    private func schedule(_ slot: inout DispatchWorkItem?, after delay: TimeInterval, _ action: @escaping () -> Void) {
        let work = DispatchWorkItem(block: action)
        slot = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// The panel takes the keyboard while a field in the notch is in use, without bringing Allie to
    /// the front, and gives it back after.
    private func setTyping(_ typing: Bool) {
        guard typing != model.isTyping else { return }
        if typing {
            panel.takesKeyboard = true
            panel.makeKey()
            withAnimation(.snappy(duration: 0.25)) { model.isTyping = true }
        } else {
            withAnimation(.snappy(duration: 0.25)) { model.isTyping = false }
            model.typedText = ""
            panel.resignKey()
            panel.takesKeyboard = false
            pointerMoved(dragging: false)
        }
    }

    func setExpanded(_ expanded: Bool) {
        pendingExpand = nil
        pendingCollapse = nil
        if !expanded, let mount = model.expandedSurfaceMount {
            dismissExpandedSurface(dropletID: mount.dropletID, reason: .userCollapsedShelf)
            return
        }
        guard model.isExpanded != expanded,
              expanded ? !isSuppressed : !model.isMenuOpen && !model.isTyping && !model.isEditingWidgets else { return }
        if expanded {
            model.batteryAlert = nil
            model.deviceAlert = nil
            model.statusAlert = nil
            model.driveAlert = nil
            clearNotification()
        }
        // Open on what's relevant: the player while something is loaded, otherwise the shelf if it has files.
        if expanded {
            let preferred = pageToOpen()
            if pages.contains(preferred) {
                model.section = preferred
                model.featureSelection = nil
            } else {
                model.section = .features
                model.featureSelection = preferred
            }
            // Pre-grow the panel synchronously before Motion.open begins so AppKit never lowers
            // frame.origin.y with display:true mid-animation (which caused the downward jump).
            applyOpenPanelSize(immediateShrink: false, assumingExpanded: true, display: false)
            flashPageDots(for: 1.2)
        } else {
            model.pageDotsVisible = false
        }
        withIslandAnimation(expanded ? Motion.open : Motion.close) {
            model.isExpanded = expanded
        }
        if expanded && settings.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        updatePolling()
        pointerMoved(dragging: false)
    }

    // MARK: Extension expanded surfaces

    @MainActor
    func presentExpandedSurface(
        dropletID: String,
        descriptor: ExpandedSurfaceDescriptor,
        provider: any ExpandedSurfaceProviding,
        request: ExpandedSurfacePresentationRequest
    ) -> ExpandedSurfacePresentation? {
        guard settings.shelfEnabled, !isSuppressed, !isLocked,
              model.lockPhase == .unlocked, !model.isDropping, !model.isTyping,
              !model.isMenuOpen, !isDraggingFiles, model.replyPhase == .none,
              model.notification == nil,
              (!model.isExpanded || request.opensShelf) else { return nil }

        if let current = model.expandedSurfaceMount {
            if current.dropletID == dropletID && current.descriptor.id == descriptor.id {
                return current.presentation
            }
            // An explicit takeover request represents a user action on this extension. A passive
            // request cannot displace another extension's active surface.
            guard request.opensShelf else { return nil }
        }

        if let requestedDisplayID = request.displayID,
           requestedDisplayID != UInt32(displayID) { return nil }
        guard let screen else { return nil }
        let geometry = NotchGeometry(screen: screen)
        let maxPanelWidth = max(1, screen.frame.width)
        let maxPanelHeight = max(1, screen.frame.height)
        let maxContentWidth = max(1, maxPanelWidth - 2 * Metrics.padding)
        let dockHeight: CGFloat = descriptor.suppresses.contains(.floatingNavLane)
            ? 0 : Metrics.dockGap + Metrics.dockSize(pageCount: pages.count).height + 16
        let maxContentHeight = max(1, maxPanelHeight - geometry.topInset - geometry.contentTop
                                   - Metrics.openBottomPadding - dockHeight)
        let surfaceKind: DropletSurfaceKind = geometry.isIsland ? .dynamicIsland
            : (CGDisplayIsBuiltin(displayID) != 0 ? .builtInNotch : .external)
        let proposal = ExpandedSurfaceSizeProposal(
            standardSize: CGSize(width: min(maxContentWidth, Metrics.openWidth - 2 * Metrics.padding),
                                 height: min(maxContentHeight, Metrics.sectionHeight)),
            maximumSize: CGSize(width: maxContentWidth, height: maxContentHeight),
            surface: surfaceKind,
            displayID: UInt32(displayID)
        )
        let requested = provider.expandedSurfaceSize(descriptor.id, fitting: proposal) ?? proposal.standardSize
        let size = CGSize(
            width: requested.width.isFinite ? min(max(1, requested.width), maxContentWidth) : proposal.standardSize.width,
            height: requested.height.isFinite ? min(max(1, requested.height), maxContentHeight) : proposal.standardSize.height
        )
        let presentation = ExpandedSurfacePresentation(
            surfaceID: descriptor.id, dropletID: DropletID(rawValue: dropletID), displayID: UInt32(displayID)
        )
        let oldMount = model.expandedSurfaceMount
        let panelWidth = min(maxPanelWidth, max(Metrics.window.width, size.width + 2 * Metrics.padding))
        let panelHeight = min(maxPanelHeight, max(Metrics.window.height,
            geometry.topInset + geometry.contentTop + size.height + Metrics.openBottomPadding + dockHeight))
        let mount = AllieExpandedSurfaceMount(
            dropletID: dropletID, descriptor: descriptor, provider: provider,
            presentation: presentation, surfaceKind: surfaceKind, size: size,
            autoCollapseGrace: min(max(request.autoCollapseGrace ?? 1.2, 0), 30),
            onDismiss: { _ in AllieNotchSurfaceService.publishStateChange() }
        )

        surfaceDismissalWork?.cancel()
        surfaceTransitionWork?.cancel()
        if let oldMount { oldMount.finishDismissal(.preempted) }
        model.isHostShelfTransitioning = true
        model.panelSize = CGSize(width: panelWidth, height: panelHeight)
        model.expandedSurfaceMount = mount
        holdOpenUntil = Date() + mount.autoCollapseGrace
        place()
        if !model.isExpanded { setExpanded(true) }
        if request.triggersHaptic && settings.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        surfaceTransitionWork = DispatchWorkItem { [weak self, weak mount] in
            guard let self, let mount, self.model.expandedSurfaceMount?.presentation.id == mount.presentation.id else { return }
            self.model.isHostShelfTransitioning = false
            AllieNotchSurfaceService.publishStateChange()
        }
        if let surfaceTransitionWork {
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.openDuration, execute: surfaceTransitionWork)
        }
        AllieNotchSurfaceService.publishStateChange()
        return presentation
    }

    @MainActor
    func dismissExpandedSurface(dropletID: String? = nil, surfaceID: ExpandedSurfaceID? = nil,
                                reason: ExpandedSurfaceDismissalReason,
                                animated: Bool = true) {
        guard let mount = model.expandedSurfaceMount,
              dropletID == nil || mount.dropletID == dropletID,
              surfaceID == nil || mount.descriptor.id == surfaceID else { return }
        surfaceDismissalWork?.cancel()
        surfaceTransitionWork?.cancel()
        pendingCollapse?.cancel()
        pendingCollapse = nil
        model.isHostShelfTransitioning = animated
        if animated {
            withIslandAnimation(Motion.close) {
                model.isExpanded = false
                model.pageDotsVisible = false
            }
            updatePolling()
            let work = DispatchWorkItem { [weak self, weak mount] in
                guard let self, let mount,
                      self.model.expandedSurfaceMount?.presentation.id == mount.presentation.id else { return }
                self.model.expandedSurfaceMount = nil
                mount.finishDismissal(reason)
                self.model.panelSize = Metrics.window
                self.model.isHostShelfTransitioning = false
                self.place()
                self.updatePolling()
                AllieNotchSurfaceService.publishStateChange()
            }
            surfaceDismissalWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.closeDuration, execute: work)
        } else {
            model.isExpanded = false
            model.pageDotsVisible = false
            model.expandedSurfaceMount = nil
            mount.finishDismissal(reason)
            model.panelSize = Metrics.window
            model.isHostShelfTransitioning = false
            place()
            updatePolling()
            AllieNotchSurfaceService.publishStateChange()
        }
    }

    // MARK: File drops

    /// A drag with file URLs has started somewhere since the mouse went down.
    private var isDraggingFiles: Bool {
        let pasteboard = NSPasteboard(name: .drag)
        return pasteboard.changeCount != dragChangeCount
            && pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    /// Opens the drop targets as a file drag nears the notch, and puts them away if it moves off.
    private func fileDragMoved() {
        let point = pointer
        let drop = model.geometry.drop.bodyRect
        let approach = CGRect(x: drop.minX - 24, y: 0, width: drop.width + 48, height: model.geometry.closedHeight + 48)
        if !model.isDropping, approach.contains(point) {
            pendingExpand?.cancel()
            pendingExpand = nil
            Log.drag.notice("file drag reached the notch: showing drop targets")
            withIslandAnimation(Motion.open) {
                model.isExpanded = false
                model.isDropping = true
            }
            updatePolling()
        } else if model.isDropping, !drop.insetBy(dx: -32, dy: -32).contains(point) {
            Log.drag.notice("file drag left the notch")
            endDropMode()
        }
    }

    private func receive(_ urls: [URL], on target: DropTarget) {
        Log.drag.notice("received \(urls.count) file(s) for \(String(describing: target), privacy: .public)")
        switch target {
        case .shelf:
            withAnimation(Motion.compact) { shelf.add(urls) }
            model.section = .shelf
            holdOpenUntil = Date() + 1.2
            if model.isDropping {
                justKept = true   // finishDrop opens on the shelf
            } else {
                setExpanded(true)
                model.section = .shelf
            }
        case .airDrop:
            // After the drag session unwinds, so the AirDrop sheet isn't fighting it for focus.
            DispatchQueue.main.async { FileActions.airDrop(urls) }
        }
        model.dropTarget = nil
    }

    /// The drag ended (dropped or released elsewhere). After keeping files, the notch opens briefly
    /// on the shelf as confirmation; pointer tracking closes it as usual once the pointer leaves.
    private func finishDrop() {
        endDropMode(showShelf: justKept)
        justKept = false
    }

    private func endDropMode(showShelf: Bool = false) {
        guard model.isDropping else { return }
        Log.drag.notice("drop targets closing (kept: \(showShelf))")
        if showShelf { model.section = .shelf }
        withAnimation(showShelf ? Motion.open : Motion.close) {
            model.isDropping = false
            model.dropTarget = nil
            model.isExpanded = showShelf
        }
        dragChangeCount = NSPasteboard(name: .drag).changeCount
        updatePolling()
        pointerMoved(dragging: false)
    }

    // MARK: Pages

    private var pages: [NotchSection] { NotchSection.dockPages(calendarAccess: calendar.hasAccess) }

    /// Opens on what's relevant: a timer that just finished, the player while music plays, the
    /// calendar while an event is about to start, a running timer, otherwise the page last looked at.
    private func pageToOpen() -> NotchSection {
        let available = NotchSection.available(calendarAccess: calendar.hasAccess)
        if timer.state == .finished, available.contains(.timer) { return .timer }
        if media.isPlaying { return .player }
        if model.upcomingEvent != nil, available.contains(.calendar) { return .calendar }
        if timer.isActive, available.contains(.timer) { return .timer }
        if model.section == .features { return .features }
        return available.contains(model.section) ? model.section : .player
    }

    /// Scroll routing (rule C):
    /// - Inner horizontal scroll areas and timer rulers consume first; one gesture never both scrolls
    ///   content and switches pages.
    /// - Trackpad two-finger swipes (precise, phased events, horizontal-dominant) switch pages when
    ///   the pointer is outside inner scroll areas.
    /// - Mouse wheels (`phase == []`, non-precise) never switch pages: over a horizontal area a
    ///   vertical wheel is mapped to horizontal column steps; over a timer ruler it scrubs minutes.
    private func handleScroll(_ event: NSEvent) -> NSEvent? {
        if model.expandedSurfaceMount?.descriptor.suppresses.contains(.swipeGestures) == true { return event }
        if content == .notification || content == .notificationReply { return handleNotificationSwipe(event) }
        guard content == .open else { return event }
        if event.momentumPhase != [] { return swipePaging || swipeSetsTimer ? nil : event }

        let region = model.pointer.flatMap { ScrollRegionStore.shared.region(at: $0) }

        // Timer rulers (Timer page and Timer widget): scrub, never page-switch.
        if let region, region.kind == .timerRuler {
            guard timer.state == .idle else { return nil }
            if event.phase == [] {
                let delta = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.scrollingDeltaX
                guard delta != 0 else { return nil }
                timer.movePicker(by: (delta > 0) != event.isDirectionInvertedFromDevice ? -1 : 1)
                timer.settlePicker()
                Haptics.tick()
                return nil
            }
            switch event.phase {
            case .began:
                swipeDistance = 0
                swipeActive = false
                swipePaging = false
                swipeSetsTimer = true
                return nil
            case .changed:
                swipeSetsTimer = true
                let delta = event.scrollingDeltaX != 0 ? event.scrollingDeltaX : event.scrollingDeltaY
                let fingerDelta = event.isDirectionInvertedFromDevice ? delta : -delta
                let before = timer.pickedMinutes
                timer.movePicker(by: -Double(fingerDelta / TimerRuler.spacing))
                if timer.pickedMinutes != before { Haptics.tick() }
                return nil
            case .ended, .cancelled:
                swipeSetsTimer = false
                swipeActive = false
                withAnimation(.snappy(duration: 0.3)) { timer.settlePicker() }
                return nil
            default:
                return nil
            }
        }

        // Inner horizontal scroll areas (Apps, Extensions, folders, clipboard, widget shelf).
        if let region, region.kind == .horizontalScroll {
            if !event.hasPreciseScrollingDeltas {
                // Mouse wheel (vertical, horizontal or Shift+wheel): consume and step columns.
                let vertical = event.scrollingDeltaY
                let horizontal = event.scrollingDeltaX
                let primary = abs(vertical) >= abs(horizontal) ? vertical : horizontal
                guard primary != 0 else { return nil }
                WheelScrollStore.shared.addWheel(regionID: region.id, deltaY: primary,
                                                 inverted: event.isDirectionInvertedFromDevice)
                return nil
            }
            // Trackpad: the inner ScrollView consumes the gesture; never also page.
            swipeActive = false
            swipePaging = false
            swipeSetsTimer = false
            return event
        }

        // Page switching belongs to trackpad swipes only. Mouse wheels never switch pages.
        guard event.hasPreciseScrollingDeltas, event.phase != [] else { return event }

        switch event.phase {
        case .began:
            swipeDistance = 0
            swipeActive = true
            swipePaging = false
            swipePastThreshold = false
            swipeSetsTimer = false
            return event
        case .changed where swipeActive:
            if !swipePaging {
                guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY), abs(event.scrollingDeltaX) > 0.5 else {
                    return event
                }
                swipePaging = true
                showPageDots()
            }
            let fingerDelta = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
            swipeDistance += fingerDelta
            model.pageDrag = pageDrag(for: swipeDistance)
            model.pagePreview = target(for: swipeDistance) ?? model.section
            let past = abs(swipeDistance) >= Self.swipeThreshold && target(for: swipeDistance) != nil
            if past != swipePastThreshold {
                swipePastThreshold = past
                if past && settings.haptics {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
            }
            return nil
        case .ended, .cancelled:
            guard swipeActive else { return event }
            swipeActive = false
            guard swipePaging else { return event }
            let destination = abs(swipeDistance) >= Self.swipeThreshold ? target(for: swipeDistance) : nil
            withIslandAnimation(Motion.open) {
                if let destination {
                    model.section = destination
                    model.featureSelection = nil
                }
                model.pagePreview = nil
                model.pageDrag = 0
            }
            flashPageDots(for: 0.9)
            return nil
        default:
            return event
        }
    }

    /// A swipe up this far sends a notification away; less, and it springs back.
    private static let notificationSwipeThreshold: CGFloat = 28

    /// Two fingers swiping up over a notification push it back into the notch, following the fingers;
    /// let go past a short distance and it's gone. Not while replying.
    private func handleNotificationSwipe(_ event: NSEvent) -> NSEvent? {
        guard model.replyPhase == .none else { return event }
        if event.momentumPhase != [] { return nil }
        switch event.phase {
        case .began:
            swipeDistance = 0
            swipeActive = true
            swipePastThreshold = false
        case .changed where swipeActive:
            notificationSwipe(by: event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY)
        case .ended, .cancelled:
            guard swipeActive else { return nil }
            swipeActive = false
            notificationSwipeEnded()
        default:
            break
        }
        return nil
    }

    /// The fingers moved up (positive) or down by this much.
    private func notificationSwipe(by fingersUp: CGFloat) {
        swipeDistance += fingersUp
        model.notificationLift = max(0, swipeDistance)
        let past = swipeDistance >= Self.notificationSwipeThreshold
        if past != swipePastThreshold {
            swipePastThreshold = past
            if past && settings.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }
    }

    private func notificationSwipeEnded() {
        if swipeDistance >= Self.notificationSwipeThreshold {
            notificationDismissal?.cancel()
            notificationDismissal = nil
            Log.notify.info("notification swiped away")
            withIslandAnimation(Motion.close) { clearNotification() }
        } else {
            withAnimation(.snappy(duration: 0.3)) { model.notificationLift = 0 }
        }
    }

    /// For testing without a trackpad: swipe the shown notification up in small steps, then let go.
    func demoNotificationSwipe() {
        swipeDistance = 0
        swipePastThreshold = false
        for step in 1...12 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) * 0.05) { [weak self] in self?.notificationSwipe(by: 4) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.notificationSwipeEnded() }
    }

    /// Shows the page dots until told otherwise (while a swipe is in progress).
    private func showPageDots() {
        hideDots?.cancel()
        hideDots = nil
        guard !model.pageDotsVisible else { return }
        withAnimation(.easeOut(duration: 0.2)) { model.pageDotsVisible = true }
    }

    /// Shows the page dots, then fades them out after a moment.
    private func flashPageDots(for seconds: TimeInterval) {
        showPageDots()
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.4)) { self?.model.pageDotsVisible = false }
        }
        hideDots = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// The page a swipe of this distance leads to, if there is one that way.
    private func target(for distance: CGFloat) -> NotchSection? {
        let pages = self.pages
        guard let index = pages.firstIndex(of: model.section) else { return nil }
        let next = distance < 0 ? index + 1 : index - 1
        return pages.indices.contains(next) ? pages[next] : nil
    }

    /// Pages track the fingers one-to-one towards a neighbor, and resist past the first or last page.
    private func pageDrag(for distance: CGFloat) -> CGFloat {
        if target(for: distance) == nil { return 40 * tanh(distance / 160) }
        return max(-Metrics.openWidth, min(Metrics.openWidth, distance))
    }
}

extension IslandPanelController {
    /// The panel's current contents, mid-animation included; for the debug filmstrip.
    func captureFrame() -> NSBitmapImageRep? {
        guard let view = panel.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    /// Whether the window server lists the panel as on screen; for the debug filmstrip.
    var isOnScreen: Bool {
        let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(panel.windowNumber)) as? [[String: Any]]
        return info?.first?[kCGWindowIsOnscreen as String] as? Bool ?? false
    }

    /// Logs whether the window server lists the panel as on screen; for the debug filmstrip.
    func logOnScreen(_ label: String) {
        NSLog("%@: on screen %d", label, isOnScreen)
    }

    /// Which views in the panel accept which dragged types; for the debug filmstrip.
    func dragRegistrationReport() -> String {
        var lines: [String] = []
        func visit(_ view: NSView, depth: Int) {
            if !view.registeredDraggedTypes.isEmpty {
                let types = view.registeredDraggedTypes.map(\.rawValue).joined(separator: ",")
                lines.append("\(String(repeating: " ", count: depth))\(type(of: view)) \(view.frame) [\(types)]")
            }
            view.subviews.forEach { visit($0, depth: depth + 1) }
        }
        if let root = panel.contentView { visit(root, depth: 0) }
        return lines.isEmpty ? "none" : lines.joined(separator: "\n")
    }

    /// Drags the pages as a two-finger swipe would; for the debug filmstrip.
    func simulatePageDrag(_ distance: CGFloat) {
        swipeDistance = distance
        model.pageDrag = pageDrag(for: distance)
    }

    /// Releases a simulated swipe; for the debug filmstrip.
    func simulatePageRelease() {
        let destination = abs(swipeDistance) >= Self.swipeThreshold ? target(for: swipeDistance) : nil
        withIslandAnimation(Motion.open) {
            if let destination {
                model.section = destination
                model.featureSelection = nil
            }
            model.pagePreview = nil
            model.pageDrag = 0
        }
    }

    /// Opens the notch on a section; for the debug filmstrip.
    func showSection(_ section: NotchSection) {
        withIslandAnimation(Motion.open) {
            model.isExpanded = true
            if pages.contains(section) {
                model.section = section
                model.featureSelection = nil
            } else {
                model.section = .features
                model.featureSelection = section
            }
        }
    }

    /// Puts the notch in its drop state as if files were being dragged to it; for the debug filmstrip.
    func showDropTargets(hovering target: DropTarget?) {
        withIslandAnimation(Motion.open) {
            model.isDropping = true
            model.dropTarget = target
        }
    }
}
