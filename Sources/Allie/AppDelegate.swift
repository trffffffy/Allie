import AppKit
import AllieKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings.shared
    private let media = MediaController()
    private let outputs = AudioOutputController()
    private let shelf = ShelfStore()
    /// A notch on each display it's shown on, each with its own state; music, the shelf, the timer
    /// and the calendar are shared.
    private var islands: [CGDirectDisplayID: (controller: IslandPanelController, model: IslandModel)] = [:]
    private var upcomingEvent: UpcomingEvent?
    private var statusItem: NSStatusItem?
    private var battery: BatteryMonitor?
    private let capsLock = CapsLockMonitor()
    private let drives = DriveMonitor()
    private let touchID = TouchIDMonitor()
    private let calendar = CalendarMonitor()
    private let timer = NotchTimer()
    private lazy var settingsWindow = SettingsWindowController(settings: settings, shelf: shelf, calendar: calendar)
    private lazy var onboarding = OnboardingWindowController(settings: settings)

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Filmstrip.runIfRequested() || WaveformBench.runIfRequested() { return }
        if ProcessInfo.processInfo.environment["ALLIE_SETTINGS_SNAPSHOT"] != nil {
            SettingsSnapshot.run(settings: settings, shelf: shelf, calendar: calendar)
            return
        }
        AgentConnection.refreshExecutablePaths()
        battery = BatteryMonitor()
        ClipboardStore.shared.startMonitoring()
        installAllieShortcutRecorderProvider()
        MusicManager.shared.controller = media
        VelaIntegration.bootstrap()
        WidgetShelfStore.shared.reconcileInstalledExtensions()
        startHUD()
        syncDisplays()
        startPomodoroCompatibilitySync()
        registerBuiltInShortcuts()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.syncDisplays()
        }
        trackChanges { [weak self] in
            _ = self?.settings.displayPreferences
            DispatchQueue.main.async { self?.syncDisplays() }
        }
        trackChanges { [weak self] in
            let shelfEnabled = self?.settings.shelfEnabled ?? true
            guard !shelfEnabled else { return }
            DispatchQueue.main.async {
                self?.islands.values.forEach {
                    $0.controller.dismissExpandedSurface(reason: .shelfDisabled)
                }
            }
        }
        media.start()
        LockScreenManager.shared.startMonitoring()
        LockScreenPanelManager.shared.start(media: media)
        startBuiltInLiveActivitySync()
        MusiqueFeatureController.shared.onOpenSettings = { [weak self] in
            self?.settingsWindow.show(.stage)
        }
        MusiqueFeatureController.shared.syncEnabled(settings.musiqueEnabled)
        battery?.onAlert = { [weak self] alert in self?.activeIsland?.showBatteryAlert(alert) }
        outputs.onConnect = { [weak self] device in
            guard self?.settings.deviceActivity == true else { return }
            self?.activeIsland?.showDeviceAlert(device)
        }
        capsLock.onChange = { [weak self] on in
            self?.activeIsland?.showStatus(StatusAlert(symbol: on ? "capslock.fill" : "capslock", title: "Caps Lock",
                                                       state: on ? "On" : "Off", isOn: on))
        }
        drives.onConnect = { [weak self] drive in self?.activeIsland?.showDrive(drive) }
        FocusMonitor.shared.onChange = { [weak self] focus, on in
            self?.activeIsland?.showStatus(StatusAlert(symbol: focus.symbol, title: focus.name, state: on ? "On" : "Off",
                                                       isOn: on, tint: focus.color))
        }
        drives.onEject = { [weak self] drive in self?.activeIsland?.showDrive(drive) }
        // The prompt shows on the display in use; how it ends goes to whichever notch took it.
        touchID.onEvent = { [weak self] event in
            guard let self else { return }
            if event == .began { self.activeIsland?.showTouchID(event) } else { self.islands.values.forEach { $0.controller.showTouchID(event) } }
        }
        calendar.onChange = { [weak self] event in
            guard let self else { return }
            self.upcomingEvent = event
            withAnimation(Motion.compact) { self.islands.values.forEach { $0.model.upcomingEvent = event } }
        }
        calendar.recalculate()
        NotificationWatcher.shared.onNotification = { [weak self] notification in
            self?.activeIsland?.showNotification(notification) ?? false
        }
        if ProcessInfo.processInfo.environment["ALLIE_DEMO_TOUCHID"] != nil {
            // For testing without a prompt: one that's answered with a finger.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.activeIsland?.showTouchID(.began) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.activeIsland?.showTouchID(.ended(succeeded: true)) }
        }
        if let demo = ProcessInfo.processInfo.environment["ALLIE_DEMO_DEVICE"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.activeIsland?.showDemoDevice(demo) }
        }
        installMainMenu()
        installStatusItem()
        settingsWindow.onShowOnboarding = { [weak self] in self?.onboarding.show() }
        if !settings.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, !self.settings.hasCompletedOnboarding else { return }
                self.onboarding.show()
            }
        }
        trackChanges { [weak self] in
            guard let self else { return }
            self.statusItem?.isVisible = self.settings.showMenuBarIcon
        }
        trackChanges { [weak self] in
            guard let self else { return }
            SnowOverlayController.shared.setEnabled(self.settings.showSnowParticles)
        }
        trackChanges { [weak self] in
            guard let self else { return }
            MusiqueFeatureController.shared.syncEnabled(self.settings.musiqueEnabled)
        }
        if settings.autoCheckForUpdates {
            Task { @MainActor in
                await AppUpdater.shared.checkForUpdates(silent: true)
            }
        }
    }

    @MainActor
    private func startBuiltInLiveActivitySync() {
        trackChanges { [weak self] in
            guard let self else { return }
            let timerActive = self.timer.isActive
            let musicActive = self.settings.showMusicWhenClosed && self.media.hasMedia && self.media.isPlaying
            let musicTitle = self.media.title
            let musicArtist = self.media.artist
            let musicTint = Color(nsColor: self.media.artworkPalette.highlightColor)
            let voiceActive = VoiceMemoStore.shared.isRecording
            let agentWorking = self.settings.agentActivity && !AgentMonitor.shared.working.isEmpty
            let extActivity = self.activeIsland?.model.extensionLiveActivity

            DispatchQueue.main.async {
                let center = LiveActivityCenter.shared
                if voiceActive {
                    center.start(NotchLiveActivity(
                        id: BuiltInActivityID.voiceMemo,
                        title: "Voice Memo",
                        subtitle: "Recording",
                        symbol: "waveform",
                        tint: .red,
                        priority: LiveActivityPriority.voiceMemo
                    ))
                } else {
                    center.end(id: BuiltInActivityID.voiceMemo)
                }

                if timerActive {
                    center.start(NotchLiveActivity(
                        id: BuiltInActivityID.timer,
                        title: "Timer",
                        symbol: "timer",
                        tint: .orange,
                        priority: LiveActivityPriority.timer
                    ))
                } else {
                    center.end(id: BuiltInActivityID.timer)
                }

                if musicActive {
                    center.start(NotchLiveActivity(
                        id: BuiltInActivityID.music,
                        title: musicTitle.isEmpty ? "Now Playing" : musicTitle,
                        subtitle: musicArtist,
                        symbol: "music.note",
                        tint: musicTint,
                        priority: LiveActivityPriority.media
                    ))
                } else {
                    center.end(id: BuiltInActivityID.music)
                }

                if agentWorking {
                    center.start(NotchLiveActivity(
                        id: BuiltInActivityID.agent,
                        title: "Agent",
                        subtitle: "Working",
                        symbol: "sparkles",
                        tint: .purple,
                        priority: LiveActivityPriority.agent
                    ))
                } else {
                    center.end(id: BuiltInActivityID.agent)
                }

                if let ext = extActivity {
                    center.start(NotchLiveActivity(
                        id: BuiltInActivityID.ext,
                        title: ext.title,
                        symbol: "puzzlepiece.extension.fill",
                        tint: .cyan,
                        priority: LiveActivityPriority.extensionActivity
                    ))
                } else {
                    center.end(id: BuiltInActivityID.ext)
                }
            }
        }
    }

    /// A notch on every display it's turned on for in Settings, added and removed as displays come
    /// and go.
    @MainActor
    private func syncDisplays() {
        let screens = NSScreen.screens.filter { settings.preference(for: $0.displayKey).shown }
        let wanted = Set(screens.map(\.displayID))
        for (id, island) in islands where !wanted.contains(id) {
            LiveActivityCenter.shared.detach(island.model)
            island.controller.close(reason: .displayChanged)
            islands[id] = nil
        }
        for screen in screens where islands[screen.displayID] == nil {
            let model = IslandModel()
            model.upcomingEvent = upcomingEvent
            LiveActivityCenter.shared.attach(model)
            let controller = IslandPanelController(model: model, media: media, outputs: outputs, shelf: shelf,
                                                   calendar: calendar, timer: timer, displayID: screen.displayID)
            controller.ejectDrive = { [weak self] drive, completion in self?.drives.eject(drive, completion: completion) }
            islands[screen.displayID] = (controller, model)
        }
        AllieDropletHostFactory.environmentGeometryDidChange()
        AllieCommandCenterManager.shared.refresh()
    }

    /// The notch where you're working, for things that appear in one place (an alert, a notification):
    /// the one on the display with the pointer.
    private var activeIsland: IslandPanelController? {
        if settings.alertDisplay == .main, let main = islands[CGMainDisplayID()]?.controller { return main }
        let pointer = NSEvent.mouseLocation
        let display = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) }?.displayID
        return display.flatMap { islands[$0]?.controller }
            ?? islands[CGMainDisplayID()]?.controller
            ?? islands.values.first?.controller
    }

    // MARK: Expanded extension surfaces

    /// The extension host is a trust boundary: a droplet can only mount a surface when it is still
    /// installed, enabled, declares the capability, has the user's grant, and returns the same live
    /// provider that the extension host registered.
    @MainActor
    static func presentExpandedSurface(
        dropletID: DropletID,
        descriptor: ExpandedSurfaceDescriptor,
        provider: any ExpandedSurfaceProviding,
        request: ExpandedSurfacePresentationRequest
    ) -> ExpandedSurfacePresentation? {
        guard let app = NSApp.delegate as? AppDelegate,
              app.settings.shelfEnabled,
              let loaded = ExtensionManager.shared.loadedExtensions[dropletID.rawValue],
              loaded.isEnabled,
              loaded.manifest.capabilities.contains(DropletPermission.expandedSurface.rawValue),
              loaded.host.grantedCapabilities.contains(.expandedSurface),
              let hosting = loaded.droplet as? any ExpandedSurfaceHosting,
              let liveProvider = hosting.expandedSurfaceProvider,
              (provider as AnyObject) === (liveProvider as AnyObject),
              liveProvider.expandedSurfaces.contains(where: { $0.id == descriptor.id && $0.title == descriptor.title })
        else { return nil }
        let controller: IslandPanelController?
        if let requestedDisplayID = request.displayID {
            controller = app.islands[CGDirectDisplayID(requestedDisplayID)]?.controller
        } else {
            controller = app.activeIsland
        }
        guard let controller else { return nil }
        return controller.presentExpandedSurface(
            dropletID: dropletID.rawValue,
            descriptor: descriptor,
            provider: liveProvider,
            request: request
        )
    }

    @MainActor
    static func dismissExpandedSurface(dropletID: DropletID, surfaceID: ExpandedSurfaceID) {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        app.islands.values.forEach {
            $0.controller.dismissExpandedSurface(dropletID: dropletID.rawValue,
                                                 surfaceID: surfaceID,
                                                 reason: .dropletRequested)
        }
    }

    @MainActor
    static func dismissExpandedSurfaces(dropletID: String, reason: ExpandedSurfaceDismissalReason) {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        app.islands.values.forEach {
            $0.controller.dismissExpandedSurface(dropletID: dropletID, reason: reason)
        }
    }

    @MainActor
    static func expandedSurfaceState() -> DropletExpandedShelfState {
        guard let app = NSApp.delegate as? AppDelegate else { return DropletExpandedShelfState() }
        let controllers = [app.activeIsland].compactMap { $0 } + app.islands.values.map(\.controller)
        guard let model = controllers.first(where: { $0.model.expandedSurfaceMount != nil })?.model,
              let mount = model.expandedSurfaceMount else { return DropletExpandedShelfState() }
        return DropletExpandedShelfState(current: mount.presentation,
                                         isTransitioning: model.isHostShelfTransitioning)
    }

    @MainActor
    static func openShortcutsSettings() -> Bool {
        guard let app = NSApp.delegate as? AppDelegate else { return false }
        app.settingsWindow.show(.shortcuts)
        return true
    }

    /// Shows an extension's own shortcut recorder sheet instead of sending the user to the
    /// global Shortcuts page. Keeps the extension's settings page visible behind it.
    @MainActor
    static func presentExtensionShortcutPrompt(_ dropletID: String) -> Bool {
        guard let app = NSApp.delegate as? AppDelegate else { return false }
        app.settingsWindow.showExtensionShortcuts(dropletID)
        return true
    }

    @MainActor
    private func registerBuiltInShortcuts() {
        AllieShortcutCenter.shared.registerBuiltIn(
            id: "vela", title: "Open Vela",
            subtitle: "Search apps, files, settings and the web from anywhere",
            symbol: "sparkles",
            defaultShortcut: DropletKeyboardShortcut(keyCode: 49, modifiers: NSEvent.ModifierFlags.option.rawValue)
        ) { [weak self] in
            _ = self
            VelaIntegration.toggle()
        }
        for page in NotchSection.featurePages {
            AllieShortcutCenter.shared.registerBuiltIn(
                id: "feature.\(page.rawValue)", title: page.title,
                subtitle: "Open this feature in the Dynamic Island", symbol: page.symbol
            ) { [weak self] in
                self?.openFeatureFromShortcut(page)
            }
        }
    }

    private func openFeatureFromShortcut(_ page: NotchSection) {
        guard let controller = activeIsland,
              let model = islands[controller.displayID]?.model else { return }
        model.section = .features
        model.featureSelection = page
        model.featureExtensionID = nil
        model.isExtensionCatalogOpen = false
        model.isExpanded = true
    }

    /// Opening Allie again (from Finder, Spotlight, or Launchpad) brings up Settings, which is the way
    /// back when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        islands.values.forEach { $0.controller.close(reason: .hostPolicy) }
        ClipboardStore.shared.stopMonitoring()
        media.stop()
        VelaIntegration.shutdown()
    }

    // MARK: URL scheme (droppy://)

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let request = DropletURLRequest(parsing: url) else { continue }
            guard let loaded = ExtensionManager.shared.loadedExtensions[request.dropletID],
                  loaded.isEnabled,
                  let handling = loaded.droplet as? any DropletURLHandling else { continue }
            handling.handle(request)
        }
    }

    // MARK: HUD

    private func startHUD() {
        let monitor = HUDMonitor.shared
        monitor.onEvent = { [weak self] event in
            guard let self else { return }
            switch event {
            case .volume where !self.settings.hudSettings.soundEnabled: return
            case .brightness where !self.settings.hudSettings.brightnessEnabled: return
            case .keyboardBacklight where !self.settings.hudSettings.keyboardBacklightEnabled: return
            default: break
            }
            Task { @MainActor in
                self.activeIsland?.showHUD(IslandHUDPresentation(id: UUID().uuidString, event: event))
            }
        }
        monitor.start()
        installHUDKeyMonitor()
    }

    @MainActor
    static func presentExtensionHUD(_ request: DropletHUDRequest, dropletID: String) -> Bool {
        guard let app = NSApp.delegate as? AppDelegate, let island = app.activeIsland else { return false }
        let id = "\(dropletID).\(request.id)"
        let showsExpanded = request.showsExpandedContent
        let expanded = showsExpanded ? request.makeExpandedContent?() : nil
        let presentation = IslandHUDPresentation(
            id: id,
            content: request.makeContent(),
            expandedContent: expanded,
            expandedContentHeight: request.expandedContentHeight,
            isExpanded: showsExpanded,
            card: request.card,
            priority: request.priority.rawValue
        )
        island.showHUD(presentation, duration: request.duration)
        return true
    }

    @MainActor
    static func dismissExtensionHUD(id: String) {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        app.islands.values.forEach { $0.controller.dismissHUD(id: id) }
    }

    @MainActor
    static func updateExtensionLiveActivity(_ presentation: ExtensionLiveActivityPresentation?) {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        app.islands.values.forEach { $0.model.extensionLiveActivity = presentation }
    }

    @MainActor
    static func updateExtensionLockStatus(_ entries: [LockScreenStatusEntry]) {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        app.islands.values.forEach { $0.model.extensionLockStatus = entries }
    }

    @MainActor
    static func openSettingsWindow() {
        (NSApp.delegate as? AppDelegate)?.settingsWindow.show()
    }

    @MainActor
    static func openVelaSettings() {
        (NSApp.delegate as? AppDelegate)?.settingsWindow.show(.vela)
    }

    @MainActor
    @discardableResult
    static func openVelaSettingsPage(pageID: String, title: String) -> Bool {
        guard let app = NSApp.delegate as? AppDelegate else { return false }
        app.settingsWindow.show(.vela)
        app.settingsWindow.navigation.openVelaPage(pageID: pageID, title: title)
        return true
    }

    @MainActor
    static func popVelaSettingsPage() {
        (NSApp.delegate as? AppDelegate)?.settingsWindow.navigation.popVelaPage()
    }

    @MainActor
    static func openNotchSection(_ section: NotchSection) {
        guard let app = NSApp.delegate as? AppDelegate, let island = app.activeIsland else { return }
        island.model.section = section
        island.setExpanded(true)
    }

    @MainActor
    static func toggleMediaPlayback() { (NSApp.delegate as? AppDelegate)?.media.togglePlayPause() }
    @MainActor
    static func nextMediaTrack() { (NSApp.delegate as? AppDelegate)?.media.next() }
    @MainActor
    static func previousMediaTrack() { (NSApp.delegate as? AppDelegate)?.media.previous() }

    @MainActor
    static func startPomodoro() {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        app.timer.setMode(.pomodoro)
        app.timer.setPomodoroPhase(.focus)
        app.timer.start(minutes: app.timer.focusMinutes)
    }

    @MainActor
    static func showHUDPreview(event: HUDEvent) {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        app.activeIsland?.showHUD(IslandHUDPresentation(id: UUID().uuidString, event: event))
    }

    /// Global key monitor for media/function keys that change brightness and keyboard backlight.
    /// These keys don't generate normal key events in many apps, so we watch for them globally.
    private var hudKeyMonitor: Any?

    private func installHUDKeyMonitor() {
        // NX key codes from IOKit/hidsystem/ev_keymap.h:
        // NX_KEYTYPE_SOUND_UP = 0x00, NX_KEYTYPE_SOUND_DOWN = 0x01, NX_KEYTYPE_MUTE = 0x07
        // NX_KEYTYPE_BRIGHTNESS_UP = 0x02, NX_KEYTYPE_BRIGHTNESS_DOWN = 0x03
        // NX_KEYTYPE_ILLUMINATION_UP = 0x15, NX_KEYTYPE_ILLUMINATION_DOWN = 0x16
        hudKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { event in
            guard event.type == .systemDefined, event.subtype.rawValue == 8 else { return }
            let keyCode = (event.data1 & 0xFFFF0000) >> 16
            let keyState = (event.data1 & 0x0000FF00) >> 8
            guard keyState == 0x0A else { return }
            switch keyCode {
            case 0x02, 0x03:  // brightness up / down
                HUDMonitor.shared.brightnessKeyPressed()
            case 0x15, 0x16:  // keyboard backlight up / down
                HUDMonitor.shared.keyboardBacklightKeyPressed()
            case 0x00, 0x01, 0x07:  // volume up / down / mute
                HUDMonitor.shared.volumeKeyPressed()
            default:
                break
            }
        }
    }

    @objc private func showSettings() { settingsWindow.show() }
    @objc private func showAbout() { settingsWindow.show(.about) }

    // MARK: Extension host helpers

    /// The active island's model, exposed to host services.
    @MainActor
    static var activeIslandModel: IslandModel? {
        (NSApp.delegate as? AppDelegate)?.activeIsland?.model
    }

    /// The active island controller, exposed to host services.
    @MainActor
    static var activeIslandController: IslandPanelController? {
        (NSApp.delegate as? AppDelegate)?.activeIsland
    }

    /// Open Settings to the extension's own settings pane.
    @MainActor
    @discardableResult
    static func openExtensionSettings(_ dropletID: String) -> Bool {
        guard let app = NSApp.delegate as? AppDelegate else { return false }
        app.settingsWindow.show(.extensions)
        app.settingsWindow.navigation.openExtension(dropletID)
        return true
    }

    /// Open a named sub-page inside the extension's settings pane.
    @MainActor
    @discardableResult
    static func openExtensionSettingsPage(_ dropletID: String, pageID: String, title: String) -> Bool {
        guard let app = NSApp.delegate as? AppDelegate else { return false }
        app.settingsWindow.show(.extensions)
        app.settingsWindow.navigation.openExtension(dropletID)
        app.settingsWindow.navigation.pushExtensionPage(pageID: pageID, title: title)
        return true
    }

    /// Pop the current extension sub-page (if any).
    @MainActor
    @discardableResult
    static func goBackInExtensionSettings(_ dropletID: String) -> Bool {
        guard let app = NSApp.delegate as? AppDelegate else { return false }
        app.settingsWindow.navigation.popExtensionPage()
        return true
    }

    /// Show an extension notification as a notch banner.
    @MainActor
    @discardableResult
    static func showExtensionNotification(_ notification: NotchNotification) -> Bool {
        guard let app = NSApp.delegate as? AppDelegate else { return false }
        return app.activeIsland?.showNotification(notification) ?? false
    }

    /// Dismiss an extension notification that is currently showing.
    @MainActor
    @discardableResult
    static func dismissExtensionNotification(id: String) -> Bool {
        guard let app = NSApp.delegate as? AppDelegate else { return false }
        var cleared = false
        for island in app.islands.values {
            if island.controller.clearNotificationIfCurrent(id: id) { cleared = true }
        }
        return cleared
    }

    @objc private func showCommandCenter() {
        Task { @MainActor in AllieCommandCenterManager.shared.openPanel() }
    }

    private var pomodoroCompatTimer: Timer?

    private func startPomodoroCompatibilitySync() {
        trackChanges { [weak self] in
            guard let self else { return }
            _ = self.timer.mode
            _ = self.timer.pomodoroPhase
            _ = self.timer.focusMinutes
            _ = self.timer.breakMinutes
            _ = self.timer.completedPomodoros
            _ = self.timer.duration
            let state = self.timer.state
            let isPomodoroRunning: Bool
            if self.timer.mode == .pomodoro, case .running = state {
                isPomodoroRunning = true
            } else {
                isPomodoroRunning = false
            }
            pomodoroCompatibilityManager.sync(from: self.timer)
            self.updatePomodoroCompatTimer(running: isPomodoroRunning)
        }
    }

    private func updatePomodoroCompatTimer(running: Bool) {
        if running {
            guard pomodoroCompatTimer == nil else { return }
            let compat = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    pomodoroCompatibilityManager.sync(from: self.timer)
                }
            }
            compat.tolerance = 0.25
            RunLoop.main.add(compat, forMode: .common)
            pomodoroCompatTimer = compat
        } else {
            pomodoroCompatTimer?.invalidate()
            pomodoroCompatTimer = nil
        }
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = MenuBarIcon.image
        let menu = NSMenu()
        let commandCenterItem = menu.addItem(withTitle: "Command Center…", action: #selector(showCommandCenter), keyEquivalent: "")
        commandCenterItem.target = self
        menu.addItem(.separator())
        let settingsItem = menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Allie", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    /// The menus shown while the Settings window is open (Allie has none otherwise).
    private func installMainMenu() {
        let main = NSMenu()

        let appMenu = NSMenu(title: "Allie")
        appMenu.addItem(withTitle: "About Allie", action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Allie", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Allie", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "Allie", action: nil, keyEquivalent: "").submenu = appMenu

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(withTitle: "Window", action: nil, keyEquivalent: "").submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = main
    }
}
