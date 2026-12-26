import DroppyKit
import AppKit
import Combine
import Quartz
import SwiftUI

@MainActor
final class ThunderstormWindowController: NSObject, NSWindowDelegate {
    static let shared = ThunderstormWindowController()

    private var searchModel: ThunderstormSearchModel?
    private(set) var window: NSWindow?
    /// The shell's own state: pushed screens, the argument bar, the status
    /// pill. Packages push screens and present argument requests through it.
    let palette = ThunderstormPaletteState()
    /// The guide lines a dragged launcher snaps to.
    private let snapGuides = ThunderstormSnapGuides()
    /// Set while the launcher is closed but keeps its screen, text and
    /// highlight ("Return to root search" in Settings); running it starts
    /// the next open over.
    private var preservedSessionExpiry: DispatchWorkItem?
    private var outsideClickMonitor: Any?
    private var localOutsideClickMonitor: Any?
    private var menuTrackingObservers: [NSObjectProtocol] = []
    /// Re-pins the visible panel's appearance when a preference changes.
    private var appearancePreferenceObserver: NSObjectProtocol?
    private var activeMenuTrackingDepth = 0
    private var isAnimating = false
    /// True only while the close fade runs — lets a summon during the fade
    /// queue a reopen instead of being dropped.
    private var isClosingAnimationInFlight = false
    private var pendingShowAfterClose = false
    /// Queues a dismiss requested while the open spring is still running —
    /// `close()` refuses `isAnimating`, so without this the hotkey during open
    /// is silently eaten until the spring settles.
    private var pendingCloseDuringOpen = false
    /// The close under way starts the next open over.
    private var pendingCloseResets = false
    /// The latest external intent wins until the queued delivery executes.
    /// Keeping the closure here, rather than in an animation completion,
    /// lets a repeated Return/double-click replace an older launch without
    /// ever executing either intent over the still-visible status-level panel.
    private var pendingExternalAction: (@MainActor @Sendable () -> Void)?
    private var isExternalActionDeliveryScheduled = false
    private var previousApp: NSRunningApplication?
    /// The foreground this summon borrowed; handed back on every dismissal.
    private var activationSession: ThunderstormActivationSession?
    /// Shortcut reconfiguration replaces the pending prewarm instead of
    /// leaving another panel/index warmup queued.
    ///
    /// The panel is built once (here, or by the first summon) and kept for
    /// the session, as the clipboard panel is: a summon only orders the
    /// existing window front. It used to be torn down two minutes after
    /// every close, so most summons rebuilt the hosting view, the glass and
    /// every row behind the open. Only a structural change (the interface
    /// size, `applyLauncherSize`) builds it again, while it is hidden.
    private var deferredPrewarmWorkItem: DispatchWorkItem?
    #if DEBUG
    /// When the current open started, for its `[ts-open]` step timings.
    private var openStartedAt: CFTimeInterval = 0

    /// Where an open's main-thread time goes, step by step, from the summon.
    private func markOpenStep(_ step: String) {
        let milliseconds = (CACurrentMediaTime() - openStartedAt) * 1000
        ThunderstormDiagnostics.log("[ts-open] \(step) at \(Int(milliseconds.rounded()))ms")
    }
    #endif
    private var isHiddenLayoutSettleScheduled = false

    var isVisible: Bool {
        window?.isVisible == true
    }

    /// True while the panel fades out.
    var isClosing: Bool {
        isClosingAnimationInFlight
    }

    /// Seconds since the panel last saw a key, a scroll, a click or the
    /// pointer move: how long the user has been resting on what it shows.
    var secondsSinceLastPanelInput: TimeInterval {
        guard let panel = window as? ThunderstormPanel else { return .infinity }
        return ProcessInfo.processInfo.systemUptime - panel.lastInputUptime
    }

    private override init() {
        super.init()
        installMenuTrackingObservers()
        installAppearancePreferenceObserver()
    }

    private var isInstalledAndEnabled: Bool { Self.isOn }

    /// Vela is a built-in Allie feature, so it does not use Droppy's
    /// installation, removal, or licensing gates. Allie's shortcut center
    /// owns the launch binding; this flag only keeps Vela's internal
    /// background work consistent with its always-available host lifecycle.
    static var isOn: Bool { true }

    func toggle() {
        // A hotkey press while the close fade is still in flight means
        // "bring it back" — queue the reopen instead of dropping the press
        // (the old `!isAnimating` guards silently ate summons for ~0.2s
        // after every dismiss, which read as the hotkey being flaky).
        if isClosingAnimationInFlight || isExternalActionDeliveryScheduled {
            pendingShowAfterClose = true
            return
        }
        // Mirror for dismiss-during-open: close() guards on `!isAnimating`, so
        // queue the dismiss and fire it from the open spring's completion.
        if isVisible, isAnimating, !isClosingAnimationInFlight {
            pendingCloseDuringOpen = true
            return
        }
        if isVisible {
            close()
        } else {
            show()
        }
    }

    /// Builds the panel, search model, and Spotlight index ahead of the
    /// first summon so the first hotkey press presents instantly instead of
    /// paying hosting-view construction + index warmup on demand.
    func prewarmIfNeeded() {
        deferredPrewarmWorkItem?.cancel()
        deferredPrewarmWorkItem = nil
        guard isInstalledAndEnabled else { return }
        applyLauncherSize()
        let searchModel = ensureSearchModel()
        if window == nil {
            setupWindow(using: searchModel)
            // Sized for where it will open and laid out now, hidden: the
            // first summon orders in a built panel instead of mounting and
            // resizing the whole tree behind its open.
            if let window {
                positionWindow(window, height: searchModel.panelHeight)
                window.contentView?.layoutSubtreeIfNeeded()
                searchModel.prepareHiddenFirstOpen()
            }
        }
        searchModel.prewarmSearchIndex()
    }

    func show() {
        guard isInstalledAndEnabled else { return }

        deferredPrewarmWorkItem?.cancel()
        deferredPrewarmWorkItem = nil

        if isClosingAnimationInFlight || isExternalActionDeliveryScheduled {
            pendingShowAfterClose = true
            return
        }

        applyLauncherSize()
        let searchModel = ensureSearchModel()

        if window == nil {
            setupWindow(using: searchModel)
        }

        guard let window, !isAnimating else { return }
        #if DEBUG
        // [ts-scroll] and [ts-open] lines time everything from here.
        ThunderstormScrollDiagnostics.shared.noteOpen(window: window)
        openStartedAt = CACurrentMediaTime()
        #endif

        // Fresh open — drop any stale dismiss queued against a prior spring.
        pendingCloseDuringOpen = false

        if ThunderstormPaletteSettings.velaLook == .island {
            NotificationCenter.default.post(name: Notification.Name("Allie.VelaIslandModeDidChange"), object: true)
        }

        // Closed less than "Return to root search" ago: it opens where it
        // was, on the same screen with the same text and highlight.
        let resumes = preservedSessionExpiry != nil
        preservedSessionExpiry?.cancel()
        preservedSessionExpiry = nil

        if let frontmost = DroppyStatusItemController.shared.commandSourceApplication,
           frontmost.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = frontmost
        } else {
            previousApp = nil
        }
        // The app underneath, noted for "search the menu bar" rows. Its menus
        // and every app's windows are read once the panel has arrived
        // (`animateSurfaceIn`'s completion), never on the open's path.
        ThunderstormMenuSearchProvider.shared.noteTarget(previousApp)

        if !resumes {
            // The close already put both back where a fresh open starts
            // (`startOver`), so in the common case this changes nothing and
            // the open publishes nothing: the rows on screen are the ones the
            // hidden panel already drew. Only what changed while it was
            // hidden is put back.
            ThunderstormWindowMode.endTemporaryExpansion()
            if !palette.screens.isEmpty || palette.argumentBar != nil
                || palette.standalone != nil || palette.status != nil {
                palette.reset()
            }
            searchModel.prepareForPresentation()
            #if DEBUG
            markOpenStep("prepared")
            #endif
        }
        palette.beginPresentation()
        positionWindow(window, height: searchModel.panelHeight)
        #if DEBUG
        markOpenStep("positioned")
        #endif
        isAnimating = true
        ThunderstormInputSourceSwitcher.shared.apply()

        // Open disarmed: a pointer already over a row must not highlight it.
        ThunderstormPointerState.shared.disarmHoverHighlight(pointerAt: NSEvent.mouseLocation, reason: "show")
        // Arrive from nothing: transparent, the surface a touch small, and
        // drawn that way before the window is ordered in. The scale is the
        // container layer's (`ThunderstormArrivalContainerView`), so SwiftUI
        // lays nothing out under a scaled geometry.
        AppKitMotion.resetPresentationState(window)
        window.alphaValue = 0
        searchModel.isSurfaceShown = false
        (window.contentView as? ThunderstormArrivalContainerView)?.setArrivalScale(
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : ThunderstormArrivalContainerView.arrivingScale
        )
        // Flush first-mount layout off-screen, so the header's safe-area
        // settle (which moves the list's resting offset) is never visible.
        window.contentView?.layoutSubtreeIfNeeded()
        #if DEBUG
        markOpenStep("laid out")
        #endif

        window.orderFront(nil)
        #if DEBUG
        markOpenStep("ordered in")
        #endif

        // Promote to key on the next run-loop tick so the window's layer tree is
        // committed first (prevents the panel flashing behind the menu bar on
        // fast displays). The panel takes key AND main before Droppy activates,
        // so activation lands on the bar instead of dragging another Droppy
        // window (a Settings window left open behind another app) forward; the
        // activation session also puts such a window back where it was.
        //
        // Droppy must really become the active app while the bar is up. A
        // key non-activating panel in an inactive app gets its mouse-moved
        // stream sporadically, so every hover lagged; with Settings open
        // Droppy was already active and the same panel hovered instantly.
        // Same cause and same activation call as the status menu fix
        // (release/audits/menu-bar-hover-2026-09-06.md). It starts once the
        // panel has arrived (`animateSurfaceIn`'s completion), not here: the
        // app becoming active is answered by every Droppy window, and inside
        // the 0.16 s fade-in (a main-thread animation of the window's alpha)
        // that work stalled the fade. Every open logged 120 to 400 ms of
        // main-thread work before its first frame, the slowest ones beside an
        // activation that took 110 ms (thunderstorm-diagnostics.log,
        // 2026-10-10). The panel is key from this tick, so typing never
        // waits for it. The `[ts-open]` step marks time the rest.
        DispatchQueue.main.async { [weak self] in
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            // Key now: AppKit gets the search field at once, before SwiftUI's
            // focus catches up (`palette.presentations`). The argument bar
            // keeps the keyboard in its own field.
            if self?.palette.argumentBar == nil {
                (window as? ThunderstormPanel)?.focusHeaderSearchFieldForOpen()
            }
            #if DEBUG
            self?.markOpenStep("key and focus")
            #endif
        }

        startClickMonitoring()

        // The global emoji popover stands down while Thunderstorm is open — the
        // trigger is handled by Thunderstorm's own in-panel emoji mode instead.
        ThunderstormEmojiPickerController.shared.setThunderstormSuppression(true)

        animateSurfaceIn(window) { [weak self] in
            guard let self else { return }
            self.isAnimating = false
            #if DEBUG
            self.markOpenStep("arrived")
            #endif
            // Arrived: Droppy becomes the active app and the open's warm-ups
            // run, now that nothing on screen waits for them.
            if window.isVisible, self.pendingExternalAction == nil, !self.pendingCloseDuringOpen {
                self.beginActivationSession(for: window)
                self.searchModel?.presentationDidArrive()
            }
            // No idle listing rebuild here: one landing now replaced the rows
            // just as the user started to scroll them. The close rebuilds it
            // for the next open, and the model only ever updates a visible
            // listing in place (`offerIdleListingWhileVisible`).
            //
            // Arrived: the first levels of the app underneath's menus and
            // the windows are read now, off the main thread and below the
            // user's own work, for the rows a query of two characters finds.
            if window.isVisible, self.pendingExternalAction == nil, !self.pendingCloseDuringOpen {
                ThunderstormMenuSearchProvider.shared.prefetch()
            }
            if self.pendingExternalAction != nil {
                // An external action selected during the opening spring must
                // take the same orderOut-first path as a settled panel.
                self.pendingCloseDuringOpen = false
                self.beginExternalActionDismissal(window)
            } else if self.pendingCloseDuringOpen {
                self.pendingCloseDuringOpen = false
                self.close()
            }
        }

        HapticFeedback.expand()
        #if DEBUG
        markOpenStep("show returned")
        #endif
    }

    // MARK: - Arriving and leaving

    /// The window fades in while the surface settles from a touch small
    /// about its search bar, on one short curve: typeable at once, and seen
    /// arriving rather than cut in. Reduce Motion keeps the fade alone.
    ///
    /// The scale is Core Animation's, on the container layer above the
    /// hosting view: SwiftUI does no per-frame work for it, and the list's
    /// scroll view never lays out under a scaled geometry. A scale on an
    /// ancestor of the glass is fine; an opacity there is not (the glass
    /// would render flat), which is why the fade stays on the window.
    private func animateSurfaceIn(_ window: NSWindow, completion: @escaping @MainActor () -> Void) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = reduceMotion ? 0.12 : 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1
        }, completionHandler: {
            withMainThreadIsolation { completion() }
        })
        if let container = window.contentView as? ThunderstormArrivalContainerView {
            if reduceMotion {
                container.setArrivalScale(1)
            } else {
                container.animateArrival()
            }
        }
        searchModel?.isSurfaceShown = true
    }

    /// The reverse, quicker: a launcher that is done gets out of the way.
    private func animateSurfaceOut(
        _ window: NSWindow,
        duration: TimeInterval,
        completion: @escaping @MainActor () -> Void
    ) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().alphaValue = 0
        }, completionHandler: {
            withMainThreadIsolation { completion() }
        })
        if !reduceMotion, let container = window.contentView as? ThunderstormArrivalContainerView {
            container.animateDeparture(duration: duration)
        }
        searchModel?.isSurfaceShown = false
    }

    /// Opens the panel with a query already typed: a hotkey for a quicklink
    /// that takes an argument lands on that quicklink, waiting for the rest.
    /// When the query names an entry that takes values ("wiki " for a
    /// quicklink's keyword), the panel opens on its own with that entry's
    /// argument bar, focused on the first field.
    func show(query: String) {
        if let match = ThunderstormArguments.request(forTypedText: query) {
            presentArguments(match.request, prefill: match.prefill, standalone: true)
            return
        }
        show()
        searchModel?.query = query
    }

    // MARK: - For packages

    /// The root search, for a screen that hands text back to it (the
    /// calculator history's Keep Calculating).
    var rootSearchModel: ThunderstormSearchModel? { searchModel }

    /// The app the launcher opened over, where a paste lands (the emoji
    /// grid names it in its footer).
    var pasteTargetApplication: NSRunningApplication? { previousApp }

    /// Asks for `request`'s values in the argument bar. Standalone (a
    /// hotkey): the panel opens for the bar alone, and leaving the bar
    /// closes it again.
    func presentArguments(_ request: ThunderstormArgumentRequest, prefill: String? = nil, standalone: Bool) {
        if !isVisible { show() }
        guard let searchModel else { return }
        palette.presentArguments(
            request,
            prefill: prefill,
            restoreQuery: searchModel.query.trimmingCharacters(in: .whitespaces),
            standalone: standalone
        )
    }

    /// Pushes a screen onto the launcher, opening it first if needed.
    func push(_ screen: ThunderstormScreen) {
        if !isVisible { show() }
        palette.push(screen)
    }

    /// Opens a registered screen (`ThunderstormScreens`) the way its hotkey
    /// does: on its own, so Escape closes the panel rather than showing the
    /// root, and the hotkey pressed again while it shows closes it.
    func toggleStandaloneScreen(id: String) {
        showStandalone(key: "screen:\(id)") { [weak self] _ in
            guard let screen = ThunderstormScreens.make(id: id) else { return }
            self?.palette.push(screen)
        }
    }

    /// The hotkey path for anything the launcher shows (an extension's
    /// command, a droplet's page, a pushed screen): pressed while the screen
    /// it opened is still showing, it closes the panel; otherwise the panel
    /// opens on that screen alone.
    func showStandalone(key: String, open: @MainActor (ThunderstormSearchModel) -> Void) {
        if isVisible, let searchModel, let standalone = palette.standalone, standalone.key == key,
           standalone.signature == ThunderstormPaletteState.signature(palette: palette, model: searchModel) {
            close(resetting: true)
            return
        }
        if !isVisible { show() }
        guard let searchModel else { return }
        open(searchModel)
        palette.markStandalone(key: key, signature: ThunderstormPaletteState.signature(palette: palette, model: searchModel))
    }

    func close() {
        close(resetting: false)
    }

    /// `resetting` starts the next open over, whatever "Return to root
    /// search" says (Escape set to "Close and reset", a standalone screen).
    func close(resetting: Bool) {
        guard let window, window.isVisible else { return }
        if resetting || palette.standalone != nil { pendingCloseResets = true }
        // Escape while the panel is still arriving: it leaves once it has.
        if isAnimating, !isClosingAnimationInFlight {
            pendingCloseDuringOpen = true
            return
        }
        guard !isAnimating else { return }
        isAnimating = true
        isClosingAnimationInFlight = true
        stopClickMonitoring()
        ThunderstormQuickLook.shared.dismiss()

        animateSurfaceOut(window, duration: 0.16) { [weak self] in
            guard let self else { return }
            let targetApp = self.previousApp
            // Hand the foreground back while the panel is still the key
            // window: ordering it out first would let AppKit promote another
            // Droppy window to key and read as the user having moved there.
            self.finishActivationSession()
            window.orderOut(nil)
            AppKitMotion.resetPresentationState(window)
            NotificationCenter.default.post(name: Notification.Name("Allie.VelaIslandModeDidChange"), object: false)
            self.releaseHiddenSession()
            self.isAnimating = false
            self.isClosingAnimationInFlight = false
            if self.pendingExternalAction != nil {
                // A selection that arrived during an ordinary close is still
                // valid, but may only run now that orderOut has completed.
                self.schedulePendingExternalAction(afterDismissingTo: targetApp)
            } else if self.pendingShowAfterClose {
                self.pendingShowAfterClose = false
                self.show()
            }
        }
    }

    func dismissForExternalAction(_ action: @MainActor @Sendable @escaping () -> Void) {
        // Deterministic duplicate policy: the most recent explicit selection
        // replaces any older action that has not reached Launch Services yet.
        pendingExternalAction = action

        guard let window, window.isVisible else {
            // A delivery already waiting on previous-app activation will pick
            // up the replacement closure when its scheduled turn arrives.
            guard !isExternalActionDeliveryScheduled else { return }
            runPendingExternalActionIfPanelHidden()
            return
        }

        // Opening and closing animations own the panel until their completion.
        // The opening completion starts a dismissal; every closing completion
        // schedules delivery after its own orderOut.
        guard !isAnimating else { return }
        beginExternalActionDismissal(window)
    }

    private func beginExternalActionDismissal(_ window: NSWindow) {
        isAnimating = true
        // Mark this as a closing animation like close() does, so a hotkey
        // press during the fade queues a reopen instead of being eaten.
        isClosingAnimationInFlight = true
        stopClickMonitoring()

        animateSurfaceOut(window, duration: 0.12) { [weak self] in
            guard let self else { return }
            let targetApp = self.previousApp
            // Hand the foreground back while the panel is still the key
            // window: ordering it out first would let AppKit promote another
            // Droppy window to key and read as the user having moved there.
            self.finishActivationSession()
            window.orderOut(nil)
            AppKitMotion.resetPresentationState(window)
            NotificationCenter.default.post(name: Notification.Name("Allie.VelaIslandModeDidChange"), object: false)
            self.releaseHiddenSession()
            self.isAnimating = false
            self.isClosingAnimationInFlight = false
            self.schedulePendingExternalAction(afterDismissingTo: targetApp)
        }
    }

    private func schedulePendingExternalAction(afterDismissingTo targetApp: NSRunningApplication?) {
        guard pendingExternalAction != nil, !isExternalActionDeliveryScheduled else { return }
        isExternalActionDeliveryScheduled = true

        if let targetApp {
            // 40ms: allow the window server to fully retire our panel before
            // activating the target app, preventing a brief flash.
            MainThreadDispatch.asyncAfter(.now() + 0.04) { [weak self] in
                guard let self else { return }
                targetApp.activate(options: .activateAllWindows)

                // 120ms: give the target app time to become frontmost so the
                // external action (e.g. paste, open URL) lands in the right process.
                MainThreadDispatch.asyncAfter(.now() + 0.12) { [weak self] in
                    self?.runPendingExternalActionIfPanelHidden()
                }
            }
        } else {
            MainThreadDispatch.asyncAfter(.now() + 0.12) { [weak self] in
                self?.runPendingExternalActionIfPanelHidden()
            }
        }
    }

    /// The single execution gate for external actions. Animation state is not
    /// sufficient here: a delayed delivery could race a new summon. Visibility
    /// is the final authority, so no action can execute above an on-screen panel.
    private func runPendingExternalActionIfPanelHidden() {
        guard window?.isVisible != true else {
            isExternalActionDeliveryScheduled = false
            return
        }

        isExternalActionDeliveryScheduled = false
        guard let action = pendingExternalAction else { return }
        pendingExternalAction = nil
        action()
        consumeQueuedSummonAfterExternalAction()
    }

    /// Consume a summon queued while an external-action or paste dismissal was
    /// fading out. The reopen waits until after those paths' deferred
    /// activate-and-act steps (40-170ms) so the paste or URL open still lands
    /// in the target app before our panel takes the stage again.
    private func consumeQueuedSummonAfterExternalAction() {
        guard pendingShowAfterClose else { return }
        pendingShowAfterClose = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.show()
        }
    }

    func reloadShortcutConfiguration() {
        startBackgroundServices()
    }

    /// Runs a system panel's modal session (an extension form's file
    /// picker) with the launcher dropped below it. AppKit puts every modal
    /// window at the modal panel level as its session starts, whatever level
    /// it was given, and that is under the launcher's status level. The
    /// launcher stays on screen, a level lower, until the panel is answered.
    func withLauncherBelowModalLevel<T>(_ body: () -> T) -> T {
        guard let window, window.isVisible else { return body() }
        let previous = window.level
        window.level = .floating
        defer { window.level = previous }
        return body()
    }

    func startBackgroundServices() {
        guard Self.isOn else {
            stopEverything()
            return
        }

        ThunderstormClipboardTextIndex.shared.startIfEnabled()
        // Snippet keywords expand in every app while Thunderstorm is on.
        ThunderstormSnippetExpander.shared.reload()
        ThunderstormCommandHotkeys.shared.reload()
        // Warm the panel and search index shortly after the hotkey arms so
        // the FIRST summon presents instantly — off the launch critical path.
        // Exactly one prewarm may be in flight: a re-arm replaces the pending
        // one instead of stacking another (see deferredPrewarmWorkItem).
        deferredPrewarmWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.prewarmIfNeeded()
        }
        deferredPrewarmWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: workItem)
    }

    func stopBackgroundServices() {
        deferredPrewarmWorkItem?.cancel()
        deferredPrewarmWorkItem = nil
    }

    /// Stops Vela-owned background listeners during Allie's shutdown.
    func stopEverything() {
        stopBackgroundServices()
        ThunderstormCommandHotkeys.shared.removeAll()
        ThunderstormSnippetExpander.shared.stopAll()
        ThunderstormClipboardTextIndex.shared.stop()
        ThunderstormRunningApps.shared.stop()
        close(resetting: true)
        if preservedSessionExpiry != nil, window?.isVisible != true {
            preservedSessionExpiry?.cancel()
            preservedSessionExpiry = nil
            startOver()
        }
    }

    private func setupWindow(using searchModel: ThunderstormSearchModel) {
        let rootView = ThunderstormView(
            model: searchModel,
            palette: palette,
            onClose: { [weak self] resetting in
                self?.close(resetting: resetting)
            }
        )
        let contentRect = NSRect(
            x: 0,
            y: 0,
            width: ThunderstormLayout.windowWidth,
            height: ThunderstormLayout.windowHeight(for: ThunderstormLayout.collapsedHeight)
        )
        let hostingView = NSHostingView(rootView: rootView.droppyFilledSymbols())
        // Keep window sizing under this controller's manual setFrame only.
        // NSHostingView auto-sizing can fight the panel's height animations
        // and loop the window's Update-Constraints pass into an NSException
        // abort. Same guard as the other manually-sized hosting windows.
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.masksToBounds = false
        // The hosting view's own layer belongs to AppKit and SwiftUI, which
        // reset its geometry on layout; the arrival scale goes on a plain
        // container above it instead.
        let container = ThunderstormArrivalContainerView(frame: NSRect(origin: .zero, size: contentRect.size))
        container.autoresizingMask = [.width, .height]
        hostingView.frame = container.bounds
        container.addSubview(hostingView)

        let panel = ThunderstormPanel(
            contentRect: contentRect,
            styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = false
        panel.level = .statusBar
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.contentView = container
        panel.contentView?.superview?.wantsLayer = true
        panel.contentView?.superview?.layer?.masksToBounds = false
        panel.delegate = self
        panel.onDragged = { [weak self] in
            self?.launcherWasDragged()
        }
        panel.onDragMove = { [weak self] proposed in
            self?.snappedDragFrame(proposed) ?? proposed
        }
        panel.onDragEnded = { [weak self] in
            self?.snapGuides.hide()
        }

        // The dark-appearance pin (for Dynamic Glass chrome) is resolved and
        // (re)applied in `positionWindow`, which runs on every `show()` and
        // already knows the target screen - see `refreshAppearancePin`. That
        // keeps it in sync with `ThunderstormView.usesDynamicGlassChrome`
        // even if the user flips the Theming preference while the app is
        // running, instead of freezing whatever was true at cold-build time.

        window = panel
    }

    /// The launcher size in Settings. A hosting view never re-reads the
    /// style's static sizes, so a change builds the hidden panel again.
    private func applyLauncherSize() {
        let scale = ThunderstormPaletteSettings.launcherSize.scale
        guard ThunderstormStyle.scale != scale else { return }
        ThunderstormStyle.scale = scale
        if let window, !window.isVisible {
            destroyHiddenWindow()
        }
        // Heights the search model kept are at the old size: start over.
        if preservedSessionExpiry != nil, window?.isVisible != true {
            preservedSessionExpiry?.cancel()
            preservedSessionExpiry = nil
            startOver()
        }
    }

    private func ensureSearchModel() -> ThunderstormSearchModel {
        if let searchModel {
            return searchModel
        }

        let searchModel = ThunderstormSearchModel()
        // No height observer: the window is fixed-size; the SwiftUI surface
        // animates its own height inside it (see positionWindow).
        self.searchModel = searchModel
        return searchModel
    }

    private func beginActivationSession(for window: NSWindow) {
        finishActivationSession()
        guard window.isVisible else { return }
        // Summoned over Droppy itself (Settings in front): nothing is
        // borrowed, so nothing is handed back when the bar goes away. A
        // summon from the status menu arrives while that menu's own
        // activation is still being handed back, so "active" alone is not
        // "summoned over Droppy".
        let isActive = NSApp.isActive && NSRunningApplication.current.isActive
        guard !isActive || previousApp != nil else { return }
        let session = ThunderstormActivationSession(panel: window, returnApplication: previousApp)
        activationSession = session
        session.begin()
    }

    private func finishActivationSession() {
        let session = activationSession
        activationSession = nil
        session?.finish()
    }

    private func releaseHiddenSession() {
        stopClickMonitoring()
        ThunderstormPointerState.shared.releaseRowsUnderPointer()
        if let window, let attachedSheet = window.attachedSheet {
            window.endSheet(attachedSheet)
        }
        ThunderstormInputSourceSwitcher.shared.restore()
        palette.dismissStatus()
        let resets = pendingCloseResets || palette.standalone != nil
        pendingCloseResets = false
        let delay = ThunderstormPaletteSettings.returnToRootDelay
        if !resets, delay > 0 {
            // Keep the screen, text and highlight for `delay` seconds; a
            // reopen inside that picks them up again (`show`).
            preservedSessionExpiry?.cancel()
            let expiry = DispatchWorkItem { [weak self] in
                self?.expirePreservedSession()
            }
            preservedSessionExpiry = expiry
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(delay), execute: expiry)
        } else {
            preservedSessionExpiry?.cancel()
            preservedSessionExpiry = nil
            startOver()
        }

        // Thunderstorm is gone — re-arm the global emoji popover.
        ThunderstormEmojiPickerController.shared.setThunderstormSuppression(false)

        previousApp = nil
    }

    /// The launcher forgets where it was: the next open starts at the root.
    /// Done while it is hidden, so the hidden panel already shows what the
    /// next open shows (`ThunderstormSearchModel.releaseForHiddenState`).
    private func startOver() {
        ThunderstormWindowMode.endTemporaryExpansion()
        palette.reset()
        searchModel?.releaseForHiddenState()
    }

    /// "Return to root search" ran out while the launcher was closed.
    private func expirePreservedSession() {
        guard preservedSessionExpiry != nil else { return }
        preservedSessionExpiry = nil
        guard window?.isVisible != true else { return }
        startOver()
    }

    /// Lets the hidden panel catch up with a change made while nobody
    /// watches (the fresh state a close settles into, a rebuilt idle
    /// listing): its rows mount and lay out now, so the next open's
    /// `layoutSubtreeIfNeeded` finds nothing to do. Two passes, a turn
    /// apart: the first one's change handlers and deferred writes land in
    /// between.
    func settleHiddenPanelLayout() {
        guard !isHiddenLayoutSettleScheduled else { return }
        isHiddenLayoutSettleScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isHiddenLayoutSettleScheduled = false
            guard let window = self.window, !window.isVisible, !self.isAnimating else { return }
            window.contentView?.layoutSubtreeIfNeeded()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, !window.isVisible, !self.isAnimating else { return }
                window.contentView?.layoutSubtreeIfNeeded()
            }
        }
    }

    /// Drops the hidden panel so the next show() builds it again, for a
    /// change the hosting view cannot pick up in place (the interface size).
    /// The search model (recents, warm index, idle listing) lives on the
    /// controller and survives.
    private func destroyHiddenWindow() {
        guard let window, !window.isVisible else { return }
        (window as? ThunderstormPanel)?.forgetHeaderSearchField()
        window.delegate = nil
        window.contentView = nil
        self.window = nil
    }

    private func positionWindow(_ window: NSWindow, height: CGFloat) {
        guard let targetScreen = ThunderstormPlacement.targetScreen() else { return }

        // FIXED window, placed once on the active (cursor) screen: the frame
        // is sized for the tallest possible surface and never changes while
        // the panel is up. The SwiftUI surface inside hangs from the window's
        // top edge and animates its own height on springs, so the bar never
        // moves while typing and there is zero setFrame churn (per-frame
        // window resizing was the typing stutter).
        //
        // The launcher panel is centred in the screen's visible frame, or
        // rests where the user last dragged it (`ThunderstormPlacement`).
        let visibleFrame = targetScreen.visibleFrame
        let anchor: ThunderstormPlacement.Anchor
        if ThunderstormPaletteSettings.velaLook == .island {
            anchor = ThunderstormPlacement.Anchor(
                midX: targetScreen.frame.midX,
                top: targetScreen.frame.maxY - 2
            )
        } else {
            anchor = ThunderstormPlacement.anchor(on: targetScreen)
        }
        window.setFrame(ThunderstormLayout.windowFrame(for: anchor, in: visibleFrame), display: false)
        refreshAppearancePin(window, for: targetScreen)
    }

    // MARK: - Moving the launcher

    /// The user dropped the launcher after dragging its search bar: it stays
    /// there, pulled back inside the screen it landed on, and opens there
    /// from now on until Recenter.
    private func launcherWasDragged() {
        guard let window, window.isVisible, let screen = screenUnderSearchBar(of: window) else { return }
        let visibleFrame = screen.visibleFrame
        let dropped = ThunderstormLayout.surfaceAnchor(ofWindowFrame: window.frame)
        let anchor = ThunderstormPlacement.settle(droppedAt: dropped, on: screen)
        refreshAppearancePin(window, for: screen)
        move(window, to: ThunderstormLayout.windowFrame(for: anchor, in: visibleFrame))
    }

    /// Where a dragged launcher goes for the frame the pointer asks for: on
    /// the centre line or at the default height when it comes near either,
    /// with the guide it sits on showing.
    private func snappedDragFrame(_ proposed: NSRect) -> NSRect {
        guard let window else { return proposed }
        let anchor = ThunderstormLayout.surfaceAnchor(ofWindowFrame: proposed)
        let bar = NSPoint(x: anchor.midX, y: anchor.top - ThunderstormLayout.collapsedHeight / 2)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(bar) }) else {
            snapGuides.hide()
            return proposed
        }
        let snap = ThunderstormPlacement.snap(anchor, in: screen.visibleFrame)
        snapGuides.update(for: snap, in: screen.visibleFrame, below: window)
        return proposed.offsetBy(dx: snap.anchor.midX - anchor.midX, dy: snap.anchor.top - anchor.top)
    }

    /// Puts the launcher back in the middle of the screen it is on and
    /// forgets the dragged spot.
    func recenter() {
        guard let window, window.isVisible, let screen = screenUnderSearchBar(of: window) else { return }
        ThunderstormPlacement.reset(on: screen)
        let visibleFrame = screen.visibleFrame
        move(window, to: ThunderstormLayout.windowFrame(for: ThunderstormPlacement.centred(in: visibleFrame), in: visibleFrame))
    }

    /// The screen the search bar is on, which is the one the user sees the
    /// launcher on even when its shadow margins reach onto another.
    private func screenUnderSearchBar(of window: NSWindow) -> NSScreen? {
        let anchor = ThunderstormLayout.surfaceAnchor(ofWindowFrame: window.frame)
        let bar = NSPoint(x: anchor.midX, y: anchor.top - ThunderstormLayout.collapsedHeight / 2)
        return NSScreen.screens.first(where: { $0.frame.contains(bar) }) ?? window.screen ?? activeScreen()
    }

    /// Slides the launcher to `target`. The height changes first and at
    /// once, keeping the top where it is: the surface hangs from the top, so
    /// that is invisible, and the slide itself never resizes the hosting
    /// view.
    private func move(_ window: NSWindow, to target: NSRect) {
        let current = window.frame
        if current.size != target.size {
            window.setFrame(
                NSRect(x: current.minX, y: current.maxY - target.height, width: target.width, height: target.height),
                display: false
            )
        }
        guard window.frame.origin != target.origin else { return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.setFrame(target, display: true)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().setFrame(target, display: true)
        }
    }

    /// The launcher is a floating surface (docs-internal/appearance-policy.md):
    /// its window follows the system appearance, unless Settings,
    /// Thunderstorm, General gives the launcher a Light or Dark of its own.
    /// The surface reads the window's scheme, so the two cannot disagree.
    private func refreshAppearancePin(_ window: NSWindow, for screen: NSScreen) {
        let pinned = Self.pinnedAppearanceName()
        // Only on a change: this also runs on every defaults write while the
        // launcher is up (`installAppearancePreferenceObserver`).
        guard window.appearance?.name != pinned else { return }
        window.appearance = pinned.flatMap { NSAppearance(named: $0) }
    }

    /// The appearance the launcher panel is pinned to, or nil to follow
    /// Droppy (the system appearance, the default).
    private static func pinnedAppearanceName() -> NSAppearance.Name? {
        switch ThunderstormPaletteSettings.appearance {
        case .light: return .aqua
        case .dark: return .darkAqua
        case .system: return DroppySurfaceAppearance.windowAppearance(for: .floating)?.name
        }
    }

    /// The appearance the launcher's content is drawn in: the panel's own
    /// once it exists, otherwise what it would be pinned to on the screen it
    /// opens on. Script icons with a dark variant and the appearance an
    /// extension is launched with follow this rather than the system, so a
    /// launcher set to Dark in light mode gets its dark variants.
    var launcherAppearance: NSAppearance {
        if let window {
            return window.effectiveAppearance
        }
        if let name = Self.pinnedAppearanceName(),
           let appearance = NSAppearance(named: name) {
            return appearance
        }
        return NSApp.effectiveAppearance
    }

    /// True when the launcher's content is drawn dark (`launcherAppearance`).
    var launcherIsDark: Bool {
        launcherAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// The launcher's own appearance (Settings, Thunderstorm, General) can
    /// change while the launcher is up, from Settings or a backup restore.
    /// Re-pin then, so AppKit's appearance, the SwiftUI colour scheme and the
    /// glass tint follow at once instead of at the next open.
    private func installAppearancePreferenceObserver() {
        appearancePreferenceObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            withMainThreadIsolation {
                guard let self, let window = self.window, window.isVisible,
                      let screen = self.screenUnderSearchBar(of: window) else { return }
                self.refreshAppearancePin(window, for: screen)
            }
        }
    }

    private func activeScreen() -> NSScreen? {
        ThunderstormPlacement.targetScreen()
    }

    private var isMenuTrackingActive: Bool {
        activeMenuTrackingDepth > 0
    }

    private func startClickMonitoring() {
        stopClickMonitoring()

        // Thread-bound bridge instead of a raw inline closure: global event
        // monitors are raw AppKit callouts with the macOS 27 executor-check
        // hazard (see NotchWindowController.makeMainThreadEventMonitorHandler).
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown],
            handler: NotchWindowController.makeMainThreadEventMonitorHandler { [weak self] _ in
                guard let self, let window = self.window, window.isVisible else { return }
                guard !self.isMenuTrackingActive else { return }
                // A question the launcher asked (an extension's confirmation,
                // a file picker) is being answered: the launcher stays.
                guard NSApp.modalWindow == nil else { return }

                let mouseLocation = NSEvent.mouseLocation
                guard !self.visibleSurfaceScreenRect(in: window).contains(mouseLocation) else { return }

                DispatchQueue.main.async {
                    self.close()
                }
            }
        )

        // Thread-bound bridge instead of a raw inline closure: local event
        // monitors carry the same macOS 27 executor-check hazard (see
        // NotchWindowController.makeMainThreadLocalEventMonitorHandler).
        localOutsideClickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown],
            handler: NotchWindowController.makeMainThreadLocalEventMonitorHandler { [weak self] event in
                guard let self, let window = self.window, window.isVisible else { return event }
                guard !self.isMenuTrackingActive else { return event }
                // Clicks in a dialog or file picker above the launcher answer
                // it; they are not clicks outside the launcher. Queued here,
                // the close would also fire the moment the question ends.
                guard NSApp.modalWindow == nil else { return event }

                if let clickedWindow = event.window, clickedWindow != window {
                    if clickedWindow.parent == window || clickedWindow.sheetParent == window || clickedWindow.isSheet
                        || clickedWindow is QLPreviewPanel {
                        return event
                    }
                }

                let mouseLocation = NSEvent.mouseLocation
                guard !self.visibleSurfaceScreenRect(in: window).contains(mouseLocation) else { return event }

                DispatchQueue.main.async {
                    self.close()
                }
                return event
            }
        )
    }

    /// Screen rect of the VISIBLE surface (the bar + any results), not the
    /// fixed window frame: the window is intentionally taller than the
    /// surface, so outside-click dismissal must hug what the user sees —
    /// including clicks inside our own transparent margins.
    private func visibleSurfaceScreenRect(in window: NSWindow) -> NSRect {
        let frame = window.frame
        let overflow = ThunderstormLayout.animationOverflowVerticalPadding
        let maxSurface = max(ThunderstormLayout.collapsedHeight, frame.height - (overflow * 2))
        let modelHeight = searchModel?.panelHeight ?? ThunderstormLayout.collapsedHeight
        let surfaceHeight = min(
            max(ThunderstormLayout.collapsedHeight, palette.surfaceHeight(modelHeight: modelHeight)),
            maxSurface
        )
        // The surface hangs from the window's top edge (see `positionWindow`
        // and `ThunderstormView.thunderstormSurface`).
        return NSRect(
            x: frame.midX - (ThunderstormLayout.width / 2),
            y: frame.maxY - overflow - surfaceHeight,
            width: ThunderstormLayout.width,
            height: surfaceHeight
        )
    }

    private func stopClickMonitoring() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        if let localOutsideClickMonitor {
            NSEvent.removeMonitor(localOutsideClickMonitor)
            self.localOutsideClickMonitor = nil
        }
    }

    private func installMenuTrackingObservers() {
        let center = NotificationCenter.default

        let beginObserver = center.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            withMainThreadIsolation {
                self?.activeMenuTrackingDepth += 1
            }
        }
        menuTrackingObservers.append(beginObserver)

        let endObserver = center.addObserver(
            forName: NSMenu.didEndTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            withMainThreadIsolation {
                guard let self else { return }
                self.activeMenuTrackingDepth = max(0, self.activeMenuTrackingDepth - 1)
            }
        }
        menuTrackingObservers.append(endObserver)
    }

}

/// Foreground activation borrowed for one summon of the bar.
///
/// Droppy is an accessory app that is almost never active. The bar used to
/// take key as a non-activating panel and leave Droppy inactive, and AppKit
/// then delivers the panel's mouse-moved stream only sporadically: every row,
/// button and menu hover landed hundreds of milliseconds late. With Settings
/// open Droppy was already the active app and the same panel hovered
/// instantly, which is the whole diagnosis. The status menu had the identical
/// defect and the identical fix (release/audits/menu-bar-hover-2026-09-06.md):
/// cooperative `activate()` does not activate an accessory app on macOS 27,
/// `activate(ignoringOtherApps:)` does.
///
/// Activation used to drag a Settings window left behind another app to the
/// front (removed in June for that reason). Two guards keep it from coming
/// back: the panel is key and main before Droppy activates, and every visible
/// normal-level Droppy window that sat behind another app's window is put
/// back behind that window once the grant lands.
@MainActor
/// Droppy active while a launcher panel is up, and the foreground handed back
/// when it closes. Thunderstorm's bar and every droplet's floating panel
/// (DroppyKit `DroppyPanelActivation`, installed in `DropletLoader`) use it.
final class ThunderstormActivationSession {
    /// Background refreshes must not compete with a summoned panel's first
    /// frames. Activation/focus owners and permission prompts still run at once.
    private static var backgroundRefreshNotBefore: TimeInterval = 0
    private static var backgroundRefreshes: [String: Task<Void, Never>] = [:]

    static func performBackgroundRefresh(named name: String, _ refresh: @escaping @MainActor () -> Void) {
        backgroundRefreshes.removeValue(forKey: name)?.cancel()
        guard ProcessInfo.processInfo.systemUptime < backgroundRefreshNotBefore else {
            refresh()
            return
        }
        backgroundRefreshes[name] = Task { @MainActor in
            while ProcessInfo.processInfo.systemUptime < backgroundRefreshNotBefore {
                let delay = backgroundRefreshNotBefore - ProcessInfo.processInfo.systemUptime
                do { try await Task.sleep(for: .seconds(max(0, delay))) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            backgroundRefreshes.removeValue(forKey: name)
            refresh()
        }
    }

    private weak var panel: NSWindow?
    private let returnApplication: NSRunningApplication?
    private let stacking: [ThunderstormStackingPin]
    private var activationObserver: NSObjectProtocol?
    /// Watches for a grant that lands after the one-second deadline, so it
    /// can still be handed back (`watchForLateGrant`).
    private var lateGrantObserver: NSObjectProtocol?
    private var finished = false
    private var requestedAt: TimeInterval = 0

    /// Bumped by every `begin()`, so a session can tell that a newer one (the
    /// bar summoned again, a droplet's panel) has asked for the foreground
    /// since it did. An activation grant does not say which request it
    /// answers, and the newer session owns it.
    private static var requestGeneration: UInt64 = 0
    /// The session that began last, whose late-grant watch is the only one
    /// still allowed to run.
    private static weak var latest: ThunderstormActivationSession?
    private var generation: UInt64 = 0
    /// `DroppyFocusAudit.selfActivationRequests` right after this session's
    /// own request. A different count when a late grant lands means Droppy
    /// asked for the foreground again since (a menu, a dialog, a script
    /// command), and the grant may be that request's.
    private var activationRequestStamp: UInt64 = 0

    init(panel: NSWindow, returnApplication: NSRunningApplication?) {
        self.panel = panel
        self.returnApplication = returnApplication
        self.stacking = ThunderstormStackingPin.capture(excluding: panel)
    }

    func begin() {
        Self.backgroundRefreshNotBefore = ProcessInfo.processInfo.systemUptime + 0.8
        Self.requestGeneration &+= 1
        generation = Self.requestGeneration
        // A grant still awaited by an earlier summon is this one's now.
        if let previous = Self.latest, previous !== self {
            previous.stopWatchingLateGrant()
        }
        Self.latest = self
        if let panel, !panel.isMainWindow {
            panel.makeMain()
        }
        requestedAt = ProcessInfo.processInfo.systemUptime
        ThunderstormDiagnostics.log(
            "activation requested main=\(panel?.isMainWindow == true) wasActive=\(NSApp.isActive)"
        )
        DroppyFocusAudit.note("launcher or droplet panel summoned")
        guard !(NSApp.isActive && NSRunningApplication.current.isActive) else {
            // No grant will be posted; re-assert against a hand-back in flight.
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        // Strong captures on purpose: the controller drops its reference in
        // finish(), and a grant that lands after a quick dismissal must still
        // find this session to hand the foreground back. The grant or the
        // deadline, whichever comes first, releases them.
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: NSApp,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                self.activationGranted()
            }
        }
        // An ungranted request must not strand the observer or hand back a
        // foreground Droppy never held.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard self.activationObserver != nil else { return }
            ThunderstormDiagnostics.log("activation not granted within 1s finished=\(self.finished)")
            self.stopWatchingActivation()
            self.watchForLateGrant()
        }
        NSApp.activate(ignoringOtherApps: true)
        activationRequestStamp = DroppyFocusAudit.selfActivationRequests
    }

    /// Whether a newer session has begun since this one did.
    private var isSuperseded: Bool {
        Self.requestGeneration != generation
    }

    /// The request is still in flight after the deadline. If its grant lands
    /// once the bar is gone, Droppy becomes the active app with nothing on
    /// screen and takes every keystroke the user types next, ⌘C included,
    /// until they click another window: `finish()` already ran its hand-back
    /// while Droppy was not yet active, and the grant observer is gone. So a
    /// grant that arrives within two more seconds is still handed back.
    private func watchForLateGrant() {
        guard lateGrantObserver == nil, !isSuperseded else { return }
        lateGrantObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: NSApp,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                self.lateGrantLanded()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            self.stopWatchingLateGrant()
        }
    }

    private func lateGrantLanded() {
        stopWatchingLateGrant()
        ThunderstormDiagnostics.log(
            "late activation grant after \(Int(((ProcessInfo.processInfo.systemUptime - requestedAt) * 1000).rounded()))ms finished=\(finished)"
        )
        // The bar is still up: this is the grant it asked for, handled as an
        // on-time one, and `finish()` hands the foreground back on close.
        guard finished else {
            activationGranted()
            return
        }
        // A grant names no request, so it is only this session's when
        // nothing else has asked for the foreground since. Otherwise it
        // belongs to whatever opened meanwhile, which hands it back itself
        // when it closes:
        //
        // - a newer launcher or droplet panel session (it watches for the
        //   same grant, and this observer was registered first),
        // - any other activation Droppy requested (the menu bar menu, a
        //   dialog, a script command), which has no key window to show for
        //   it while a menu tracks,
        // - this session's own panel shown again, the launcher up, or a
        //   question on screen.
        if let reason = lateGrantClaim() {
            ThunderstormDiagnostics.log("late grant kept: \(reason)")
            return
        }
        handBack()
    }

    /// What, other than this finished session, the late grant may belong
    /// to, or nil when it can only be this session's.
    private func lateGrantClaim() -> String? {
        if isSuperseded { return "a newer launcher or droplet panel asked for it" }
        if DroppyFocusAudit.selfActivationRequests != activationRequestStamp {
            return "Droppy asked to be active again since"
        }
        if let panel, panel.isVisible { return "the panel is back on screen" }
        if ThunderstormWindowController.shared.isVisible { return "the launcher is up" }
        if DroppyNativeAlert.isAsking { return "a question is up" }
        // The user clicked into an ordinary Droppy window (Settings) in the
        // meantime: that activation is theirs.
        if let keyWindow = NSApp.keyWindow, keyWindow.isVisible, keyWindow.level == .normal {
            return "\(type(of: keyWindow)) holds key"
        }
        return nil
    }

    private func stopWatchingLateGrant() {
        if let lateGrantObserver {
            NotificationCenter.default.removeObserver(lateGrantObserver)
        }
        lateGrantObserver = nil
    }

    /// Called while the panel is still ordered in, so a key window that is
    /// not the panel means the user moved into another Droppy window.
    func finish() {
        guard !finished else { return }
        finished = true
        // A grant still in flight hands back when it lands.
        guard activationObserver == nil else { return }
        handBack()
    }

    private func activationGranted() {
        stopWatchingActivation()
        ThunderstormDiagnostics.log(
            "activation granted after \(Int(((ProcessInfo.processInfo.systemUptime - requestedAt) * 1000).rounded()))ms "
            + "finished=\(finished) key=\(panel?.isKeyWindow == true) pinned=\(stacking.count)"
        )
        if finished {
            // A session begun since watches for this same grant and owns it:
            // handing back here would take the foreground from its panel.
            guard !isSuperseded else {
                ThunderstormDiagnostics.log("grant left to the newer session")
                return
            }
            handBack()
            return
        }
        // Activation re-resolves AppKit's key window; the bar is the one
        // being typed into.
        if let panel, panel.isVisible, !panel.isKeyWindow {
            panel.makeKeyAndOrderFront(nil)
        }
        restoreStacking()
        // Window-server reordering from activation can trail the notification.
        DispatchQueue.main.async {
            self.restoreStacking()
        }
    }

    private func stopWatchingActivation() {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
        activationObserver = nil
    }

    private func handBack() {
        // An outside click already gave another app the foreground.
        guard NSApp.isActive || NSRunningApplication.current.isActive else {
            ThunderstormDiagnostics.log("hand back skipped: another app already active")
            return
        }
        // The user clicked into Settings (or another ordinary Droppy window)
        // while the bar was up: that window keeps the foreground. Overlay
        // panels such as the notch, and the bar's own sheets, never claim it.
        if let panel, panel.isVisible,
           let keyWindow = NSApp.keyWindow,
           keyWindow !== panel,
           keyWindow.sheetParent !== panel,
           keyWindow.parent !== panel,
           keyWindow.isVisible,
           keyWindow.level == .normal {
            ThunderstormDiagnostics.log("hand back skipped: \(type(of: keyWindow)) took key")
            return
        }
        // deactivate() alone can leave an accessory process frontmost (see the
        // status menu audit), so yield to the app the bar was summoned over.
        DroppyFocusAudit.note("launcher or droplet panel closed, foreground handed back")
        if let returnApplication,
           !returnApplication.isTerminated,
           returnApplication.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            NSApp.yieldActivation(to: returnApplication)
            returnApplication.activate(options: [])
            ThunderstormDiagnostics.log("handed back to the summoning app")
        } else {
            NSApp.deactivate()
            ThunderstormDiagnostics.log("deactivated (no summoning app)")
        }
    }

    private func restoreStacking() {
        guard !stacking.isEmpty else { return }
        let order = ThunderstormStackingPin.onScreenOrder().map(\.number)
        // Back to front, so windows sharing an anchor keep their order.
        for pin in stacking.reversed() {
            guard let window = pin.window, window.isVisible,
                  let windowIndex = order.firstIndex(of: window.windowNumber),
                  let anchorIndex = order.firstIndex(of: pin.anchorWindowNumber),
                  windowIndex < anchorIndex else { continue }
            window.order(.below, relativeTo: pin.anchorWindowNumber)
        }
    }
}

/// A visible normal-level Droppy window and the nearest other app's window
/// that sat above it when the bar was summoned.
private struct ThunderstormStackingPin {
    weak var window: NSWindow?
    let anchorWindowNumber: Int

    /// Front to back. Empty (and no window-list read) in the common case of
    /// no ordinary Droppy window on screen.
    @MainActor
    static func capture(excluding panel: NSWindow) -> [ThunderstormStackingPin] {
        let candidates = NSApp.windows.filter {
            $0 !== panel && $0.isVisible && $0.level == .normal
        }
        guard !candidates.isEmpty else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var pins: [ThunderstormStackingPin] = []
        var nearestForeignAbove: Int?
        for entry in onScreenOrder() where entry.layer == 0 {
            if entry.pid != ownPID {
                nearestForeignAbove = entry.number
            } else if let anchor = nearestForeignAbove,
                      let window = candidates.first(where: { $0.windowNumber == entry.number }) {
                pins.append(ThunderstormStackingPin(window: window, anchorWindowNumber: anchor))
            }
        }
        return pins
    }

    /// On-screen windows, front to back. Numbers, owners and layers need no
    /// screen-recording permission.
    static func onScreenOrder() -> [(number: Int, pid: pid_t, layer: Int)] {
        guard let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return [] }
        return info.compactMap { entry in
            guard let number = entry[kCGWindowNumber as String] as? Int,
                  let pid = entry[kCGWindowOwnerPID as String] as? Int,
                  let layer = entry[kCGWindowLayer as String] as? Int else { return nil }
            return (number, pid_t(pid), layer)
        }
    }
}

/// The panel's content view: the hosting view, inside a plain layer-backed
/// view whose layer carries the surface's arrival scale.
///
/// The scale used to be a SwiftUI `scaleEffect` on the whole surface. Every
/// frame of its spring then re-placed every hosted NSView (drag regions,
/// right-click catchers, a selection probe per visible row, the text field)
/// and laid the list's scroll view out under a scaled geometry, in the same
/// moments the first scroll gesture of an open was seen to fail. Here Core
/// Animation scales one layer and SwiftUI does nothing per frame.
///
/// The transform pivots on the search bar's centre. An AppKit backing layer
/// keeps `anchorPoint` at (0, 0), the view's bottom-left, and AppKit
/// recomputes `position` from the frame on layout, so the anchor is left
/// alone and the transform carries the pivot: translate to it, scale,
/// translate back (`AppKitMotion.presentationTransform` does the same). The
/// view is not flipped, so the pivot's y counts from the bottom.
final class ThunderstormArrivalContainerView: NSView {
    /// The surface's scale as it starts to arrive and as it finishes leaving.
    static let arrivingScale: CGFloat = 0.96
    private static let animationKey = "thunderstorm.arrival"
    /// The arrival the SwiftUI scale had, `.spring(response: 0.26,
    /// dampingFraction: 0.92)`: unit mass, stiffness (2π / response)²,
    /// damping 4π × fraction / response.
    private static let springResponse: Double = 0.26
    private static let springDampingFraction: Double = 0.92

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    /// The search bar's centre, in the layer's own (bottom-left) space: the
    /// surface hangs from the window's top edge, below the shadow overflow.
    private var scaleAnchor: CGPoint {
        let fromTop = ThunderstormLayout.animationOverflowVerticalPadding + ThunderstormLayout.collapsedHeight / 2
        return CGPoint(x: bounds.midX, y: bounds.height - fromTop)
    }

    private func transform(forScale scale: CGFloat) -> CATransform3D {
        guard scale != 1 else { return CATransform3DIdentity }
        let anchor = scaleAnchor
        var transform = CATransform3DMakeTranslation(anchor.x, anchor.y, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        return CATransform3DTranslate(transform, -anchor.x, -anchor.y, 0)
    }

    /// Puts the surface at `scale` at once, with nothing animating.
    func setArrivalScale(_ scale: CGFloat) {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: Self.animationKey)
        layer.transform = transform(forScale: scale)
        CATransaction.commit()
    }

    /// Where the surface is drawn from: mid-flight, where the running
    /// animation has it; otherwise the model value just set, which the
    /// presentation layer has not seen yet within the same transaction.
    private func currentTransform(of layer: CALayer) -> CATransform3D {
        guard layer.animation(forKey: Self.animationKey) != nil,
              let presented = layer.presentation() else { return layer.transform }
        return presented.transform
    }

    /// From wherever the surface is drawn now to its full size, on the
    /// arrival spring.
    func animateArrival() {
        guard let layer else { return }
        let from = currentTransform(of: layer)
        let spring = CASpringAnimation(keyPath: "transform")
        spring.mass = 1
        spring.stiffness = pow(2 * Double.pi / Self.springResponse, 2)
        spring.damping = 4 * Double.pi * Self.springDampingFraction / Self.springResponse
        spring.initialVelocity = 0
        spring.fromValue = NSValue(caTransform3D: from)
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.duration = spring.settlingDuration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: Self.animationKey)
        layer.transform = CATransform3DIdentity
        layer.add(spring, forKey: Self.animationKey)
        CATransaction.commit()
    }

    /// Back down to the arriving scale while the window fades out.
    func animateDeparture(duration: TimeInterval) {
        guard let layer else { return }
        let from = currentTransform(of: layer)
        let target = transform(forScale: Self.arrivingScale)
        let shrink = CABasicAnimation(keyPath: "transform")
        shrink.fromValue = NSValue(caTransform3D: from)
        shrink.toValue = NSValue(caTransform3D: target)
        shrink.duration = max(duration, 0.01)
        shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: Self.animationKey)
        layer.transform = target
        layer.add(shrink, forKey: Self.animationKey)
        CATransaction.commit()
    }
}

final class ThunderstormPanel: NSPanel {
    nonisolated override var canBecomeKey: Bool { true }
    nonisolated override var canBecomeMain: Bool { true }

    #if DEBUG
    private var lastWheelDiagnosticAt: TimeInterval = -.infinity
    #endif

    /// When the panel last received a key, a scroll, a click or a pointer
    /// move (`ProcessInfo.systemUptime`), for work that waits until the user
    /// rests (`ThunderstormWindowController.secondsSinceLastPanelInput`).
    private(set) var lastInputUptime: TimeInterval = 0

    /// Input the panel never sees in `sendEvent`: the launcher's key monitor
    /// (`ThunderstormView.handleKeyDown`) uses up the arrows, Return, Escape,
    /// Tab and the ⌘ chords before the window is sent them.
    func noteInput() {
        lastInputUptime = ProcessInfo.processInfo.systemUptime
    }

    /// Keys driving an open menu; everything else is frozen while one is up,
    /// so typing cannot change the list underneath the menu.
    private static let menuNavigationKeyCodes: Set<UInt16> = [
        123, 124, 125, 126, // arrows
        36, 76, // return, keypad enter
        53, // escape
        48 // tab
    ]

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        becomesKeyOnlyIfNeeded = false
        isFloatingPanel = true
        worksWhenModal = true
        acceptsMouseMovedEvents = true
    }

    /// The one place both event streams pass through: rows light on real
    /// pointer movement, never on a list scrolling under a still pointer, and
    /// ⌘ held numbers the rows. See `ThunderstormPointerState`.
    override func sendEvent(_ event: NSEvent) {
        let pointer = ThunderstormPointerState.shared
        switch event.type {
        case .mouseMoved, .keyDown, .scrollWheel, .leftMouseDown, .leftMouseUp, .rightMouseDown,
             .leftMouseDragged, .otherMouseDown:
            noteInput()
        default:
            break
        }
        switch event.type {
        case .mouseMoved:
            pointer.pointerDidMove(to: NSEvent.mouseLocation)
        case .keyDown:
            pointer.disarmHoverHighlight(pointerAt: NSEvent.mouseLocation, reason: "keyDown")
        case .scrollWheel:
            pointer.noteScrollWheel(event, pointerAt: NSEvent.mouseLocation)
            #if DEBUG
            diagnoseWheelDelivery(event)
            #endif
        case .flagsChanged:
            pointer.commandKeyChanged(event.modifierFlags.contains(.command))
        case .leftMouseDown, .leftMouseUp, .rightMouseDown:
            if ThunderstormDiagnostics.enabled {
                let p = event.locationInWindow
                ThunderstormDiagnostics.log(
                    "\(event.type == .leftMouseDown ? "leftMouseDown" : event.type == .leftMouseUp ? "leftMouseUp" : "rightMouseDown") at \(Int(p.x)),\(Int(p.y)) of \(Int(frame.width))x\(Int(frame.height)) menuOpen=\(pointer.menuOpen) key=\(isKeyWindow) latency=\(ThunderstormDiagnostics.latencyMilliseconds(of: event))ms"
                )
            }
        default:
            break
        }
        // A launcher menu owns the keyboard: only its navigation keys and
        // command chords get through while it is up, and typing when the
        // menu has a filter field holding the keyboard.
        if event.type == .keyDown,
           pointer.menuOpen,
           event.modifierFlags.isDisjoint(with: [.command, .control]),
           !Self.menuNavigationKeyCodes.contains(event.keyCode),
           !isMenuFilterEditing {
            return
        }
        if event.type == .keyDown, !pointer.menuOpen {
            reclaimKeyboardForSearchFieldIfLost()
            if ThunderstormDiagnostics.enabled {
                logKeyOverFullSelection()
            }
        }
        if event.type == .leftMouseDown, pressPicksUpLauncherFromSearchField(event) {
            dragLauncher(with: event)
            return
        }
        super.sendEvent(event)
    }

    #if DEBUG
    /// One sample per gesture or second, including where native hit testing
    /// sends the wheel and the list's geometry as the gesture starts. A
    /// gesture's start is sampled again 150 ms and 600 ms later: one run-loop
    /// turn could not tell "did not scroll" from "had not scrolled yet".
    private func diagnoseWheelDelivery(_ event: NSEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        guard event.phase == .began || now - lastWheelDiagnosticAt >= 1 else { return }
        lastWheelDiagnosticAt = now
        let root = contentView
        let point = root?.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        let target = root?.hitTest(point)
        let scrollView = (target as? NSScrollView) ?? target?.enclosingScrollView
        let before = scrollView?.contentView.bounds.origin.y
        let targetName = target.map { String(describing: type(of: $0)) } ?? "none"
        let scrollName = scrollView.map { String(describing: type(of: $0)) } ?? "none"
        let diagnostics = ThunderstormScrollDiagnostics.shared
        var geometry = "geometry=none"
        if let scrollView { geometry = diagnostics.geometry(of: scrollView) }
        diagnostics.log(
            "wheel target=\(targetName) scroll=\(scrollName) "
                + "phase=\(event.phase.rawValue) momentum=\(event.momentumPhase.rawValue) "
                + "delta=\(event.scrollingDeltaX),\(event.scrollingDeltaY) "
                + "scrollerEnabled=\(scrollView?.verticalScroller?.isEnabled == true) "
                + "key=\(isKeyWindow) active=\(NSApp.isActive) "
                + "\(geometry) \(diagnostics.modelState()) since=\(diagnostics.sinceOpen)"
        )
        guard event.phase == .began, let scrollView, let before else { return }
        for delay in [0.15, 0.6] {
            MainThreadDispatch.asyncAfter(.now() + delay) { [weak scrollView] in
                guard let scrollView else { return }
                let diagnostics = ThunderstormScrollDiagnostics.shared
                diagnostics.log(
                    "wheel +\(Int(delay * 1000))ms yBefore=\(String(format: "%.1f", Double(before))) "
                        + "yAfter=\(String(format: "%.1f", Double(scrollView.contentView.bounds.origin.y))) "
                        + "live=\(diagnostics.isLiveScrolling(scrollView)) "
                        + "\(diagnostics.geometry(of: scrollView)) \(diagnostics.modelState()) since=\(diagnostics.sinceOpen)"
                )
            }
        }
    }
    #endif

    /// Whether a searchable menu's filter field holds the keyboard.
    private var isMenuFilterEditing: Bool {
        guard let editor = firstResponder as? NSText,
              let field = editor.delegate as? any ThunderstormInlineFieldView else { return false }
        return field.role == .menuFilter
    }

    // MARK: Moving the launcher

    /// Told once the user has dragged the launcher somewhere new.
    var onDragged: (@MainActor () -> Void)?
    /// Asked, for each step of a drag, where the window goes for the frame
    /// the pointer asks for (it snaps to guides).
    var onDragMove: (@MainActor (NSRect) -> NSRect)?
    /// The drag ended, wherever it ended.
    var onDragEnded: (@MainActor () -> Void)?

    /// Past the end of the typed text, how far a press still belongs to the
    /// field: pressing just after the last letter and dragging back over it
    /// selects it, as in any field.
    private static let searchTextSlack: CGFloat = 12

    /// How far the pointer travels before a press past the text is a drag
    /// rather than a click.
    private static let dragSlop: CGFloat = 4

    /// Moves the launcher with the pointer until the button comes up. Every
    /// grab ends here: the bar's margins and glyph
    /// (`ThunderstormWindowDragRegion`) and the search field's stretch of the
    /// bar away from the typed text.
    func dragLauncher(with mouseDown: NSEvent) {
        let origin = frame.origin
        let startPointer = NSEvent.mouseLocation
        // The launcher's own tracking loop rather than AppKit's window drag,
        // so each step can snap to the guides.
        while let event = nextEvent(
            matching: [.leftMouseDragged, .leftMouseUp],
            until: .distantFuture,
            inMode: .eventTracking,
            dequeue: true
        ) {
            let pointer = NSEvent.mouseLocation
            let proposed = NSRect(
                origin: NSPoint(x: origin.x + pointer.x - startPointer.x, y: origin.y + pointer.y - startPointer.y),
                size: frame.size
            )
            let target = onDragMove?(proposed) ?? proposed
            if target.origin != frame.origin {
                setFrameOrigin(target.origin)
            }
            if event.type == .leftMouseUp { break }
        }
        onDragEnded?()
        // The rows slid under a still pointer; that is not a hover.
        ThunderstormPointerState.shared.disarmHoverHighlight(pointerAt: NSEvent.mouseLocation, reason: "drag")
        if frame.origin != origin {
            onDragged?()
        }
    }

    /// Whether a press on the search field's stretch of the bar picks the
    /// launcher up: it lands anywhere in that stretch but on the typed text
    /// (so anywhere on an empty or stepped-aside field) and the pointer then
    /// moves. A press that comes straight back up is left in the queue
    /// untouched, so it reaches the field as the click it was.
    private func pressPicksUpLauncherFromSearchField(_ event: NSEvent) -> Bool {
        guard onDragged != nil else { return false }
        // Cheap first: only presses in the bar's band at the surface's top,
        // before any walk of the view tree.
        let fromTop = frame.height - event.locationInWindow.y
        let bandTop = ThunderstormLayout.animationOverflowVerticalPadding
        guard fromTop >= bandTop, fromTop <= bandTop + ThunderstormLayout.collapsedHeight,
              !ThunderstormPointerState.shared.menuOpen,
              attachedSheet == nil,
              let field = headerSearchField,
              isOnSearchFieldStretch(event.locationInWindow, of: field),
              !isOnTypedText(event.locationInWindow, in: field) else {
            return false
        }
        return pointerMovesBeforeRelease(after: event)
    }

    /// The field's AppKit view is only as tall as a line of text; the bar
    /// row it sits in is taller, and all of that row above and below it is
    /// the field's stretch too.
    private func isOnSearchFieldStretch(_ pointInWindow: NSPoint, of field: NSTextField) -> Bool {
        let fieldFrame = field.convert(field.bounds, to: nil)
        let halfRow = ThunderstormStyle.Metric.searchRowHeight / 2
        return pointInWindow.x >= fieldFrame.minX && pointInWindow.x <= fieldFrame.maxX
            && abs(pointInWindow.y - fieldFrame.midY) <= halfRow
    }

    private func isOnTypedText(_ pointInWindow: NSPoint, in field: NSTextField) -> Bool {
        let point = field.convert(pointInWindow, from: nil)
        guard field.bounds.contains(point) else { return false }
        // A command's form has the field stepped aside: nothing to press.
        guard field.isEnabled else { return false }
        let textEnd: CGFloat
        if let editor = field.currentEditor() as? NSTextView,
           let layoutManager = editor.layoutManager,
           let container = editor.textContainer {
            // The editor scrolls a long query sideways; converting through
            // it keeps the end where it is drawn.
            let used = layoutManager.usedRect(for: container)
            let end = NSPoint(x: editor.textContainerOrigin.x + used.maxX, y: 0)
            textEnd = field.convert(editor.convert(end, to: nil), from: nil).x
        } else {
            textEnd = field.attributedStringValue.size().width
        }
        return point.x <= textEnd + Self.searchTextSlack
    }

    /// Waits for the pointer to travel past the slop (a drag) or come back
    /// up (a click). Only the jitter before either is taken out of the
    /// queue; the release stays, for the field's own tracking.
    private func pointerMovesBeforeRelease(after mouseDown: NSEvent) -> Bool {
        let origin = mouseDown.locationInWindow
        while let next = nextEvent(
            matching: [.leftMouseDragged, .leftMouseUp],
            until: .distantFuture,
            inMode: .eventTracking,
            dequeue: false
        ) {
            guard next.type == .leftMouseDragged else { return false }
            let point = next.locationInWindow
            if hypot(point.x - origin.x, point.y - origin.y) >= Self.dragSlop {
                return true
            }
            _ = nextEvent(matching: .leftMouseDragged, until: .distantFuture, inMode: .eventTracking, dequeue: true)
        }
        return false
    }

    /// Diagnostics only. A key that arrives while a field's whole text is
    /// selected replaces all of it, which is how a query "starts over"; the
    /// line says so the next time one is reported. Counts only, never text.
    private func logKeyOverFullSelection() {
        guard let editor = firstResponder as? NSText, editor.isFieldEditor else { return }
        let selection = editor.selectedRange
        guard selection.length > 0, selection.length == (editor.string as NSString).length else { return }
        ThunderstormDiagnostics.log("keyDown over a full selection of \(selection.length) chars")
    }

    /// A keystroke always has a field to go to. Emptying the field in one
    /// stroke (⌥⌫, ⌘⌫, ⌘A then ⌫) collapses the compact panel, and that
    /// collapse could leave the window itself holding the keyboard: every
    /// key after it reached the panel and went nowhere until the field was
    /// clicked. When no view of this window holds the keyboard, the search
    /// field takes it back before the key is delivered, so the key lands in
    /// it. A field that does hold it (an extension's form, a rename) is left
    /// alone.
    ///
    /// A view that CONTAINS the header field is not holding the keyboard for
    /// itself either. As the launcher opens, SwiftUI can leave the keyboard on
    /// its hosting view while its focus state already names the field: keys
    /// then reach the query through SwiftUI, with no field editor behind
    /// them, so there is no caret and ⌘A and Escape only beep until a later
    /// key or a focus retry hands the field the keyboard (Trench 773f5d76).
    /// The field takes it back from such a view too, as long as it is live.
    private func reclaimKeyboardForSearchFieldIfLost() {
        if let view = firstResponder as? NSView, view !== contentView, view.window === self {
            guard let header = headerSearchField, header.isEnabled, header.isDescendant(of: view) else {
                return
            }
        }
        guard let contentView else { return }
        // The argument bar's field, while the bar is up, is where keys go.
        if let claiming = Self.claimingInlineField(in: contentView) {
            ThunderstormDiagnostics.log("keyboard reclaimed for an inline field")
            makeFirstResponder(claiming)
            return
        }
        guard let field = searchField() else { return }
        if ThunderstormDiagnostics.enabled {
            var holder = "nil"
            if let responder = firstResponder {
                holder = String(describing: type(of: responder))
            }
            ThunderstormDiagnostics.log("keyboard reclaimed for the search field from \(holder)")
        }
        makeFirstResponder(field)
    }

    /// An open's first focus, once the panel is key: the header's own field,
    /// and only while it types (not stepped aside for a command's form).
    /// Never any other field of the window.
    func focusHeaderSearchFieldForOpen() {
        guard let field = headerSearchField, field.isEnabled, isHeaderSearchField(field) else { return }
        if let editor = firstResponder as? NSText, editor.delegate === field { return }
        makeFirstResponder(field)
    }

    /// Puts the keyboard in the search field, unless it is already there.
    func focusSearchField() {
        guard let field = searchField() else { return }
        if let editor = firstResponder as? NSText, editor.delegate === field { return }
        makeFirstResponder(field)
    }

    /// Whether the header's search field is being typed into right now.
    var isSearchFieldEditing: Bool {
        guard let field = headerSearchField, let editor = field.currentEditor() else { return false }
        return editor === firstResponder
    }

    /// The header's search field, also while a command's form has it
    /// disabled: it is always the editable field highest in the window.
    private var headerSearchField: NSTextField? {
        searchField(includeDisabled: true)
    }

    /// The header's field as last found. Every keystroke, every press on the
    /// bar and every focus change asks for it, and finding it walks the
    /// whole view tree; the field itself lives as long as the header does,
    /// so the walk runs again only once this one has left the window, hidden,
    /// or stopped being the header's.
    private weak var cachedHeaderSearchField: NSTextField?

    /// Forgets the cached header field (the window's content is going away).
    func forgetHeaderSearchField() {
        cachedHeaderSearchField = nil
    }

    /// The search field (`searchField(in:includeDisabled:)`), from the cache
    /// while it still answers to the same description.
    private func searchField(includeDisabled: Bool = false) -> NSTextField? {
        if let cached = cachedHeaderSearchField {
            if isHeaderSearchField(cached) {
                if includeDisabled || cached.isEnabled { return cached }
            } else {
                cachedHeaderSearchField = nil
            }
        }
        guard let contentView,
              let found = Self.searchField(in: contentView, includeDisabled: includeDisabled) else { return nil }
        if isHeaderSearchField(found) {
            cachedHeaderSearchField = found
        }
        return found
    }

    /// Whether `field` is still this window's header field: on screen in
    /// it, editable, not one of the launcher's own small fields, and in the
    /// search bar's band at the top of the surface. The band keeps a field
    /// found while the header had none (the argument bar up, a command's
    /// form) from being remembered as the header's.
    private func isHeaderSearchField(_ field: NSTextField) -> Bool {
        guard field.window === self, field.isEditable, !field.isHiddenOrHasHiddenAncestor,
              !(field is any ThunderstormInlineFieldView) else { return false }
        let midY = field.convert(field.bounds, to: nil).midY
        let fromTop = frame.height - midY
        let bandTop = ThunderstormLayout.animationOverflowVerticalPadding
        return fromTop >= bandTop && fromTop <= bandTop + ThunderstormLayout.headerExtent
    }

    /// Every way the keyboard is put into a field of the launcher ends here:
    /// the reclaim above, SwiftUI's focus state, `focusSearchField`. An
    /// NSTextField selects ALL of its text when it becomes first responder,
    /// and asked again while it is already being edited, AppKit ends that
    /// edit and starts a new one with everything selected. Either way the
    /// next key replaced what was typed, so "wor" searched for "r" (Trench
    /// adf6d5a5). A field already being edited therefore keeps its edit, its
    /// caret and any marked text, and the header's search field takes the
    /// keyboard with the caret after what is typed. Other fields (an
    /// extension's form) keep AppKit's select-all on Tab, and a click still
    /// puts the caret where it lands: the click reaches the field after this.
    @discardableResult
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if let field = responder as? NSTextField,
           let editor = field.currentEditor(),
           editor === firstResponder {
            ThunderstormDiagnostics.log("focus: kept the running edit (search=\(field === headerSearchField))")
            return true
        }
        let accepted = super.makeFirstResponder(responder)
        if accepted,
           let field = responder as? NSTextField,
           let editor = field.currentEditor(),
           field === headerSearchField {
            let end = (editor.string as NSString).length
            editor.selectedRange = NSRange(location: end, length: 0)
            editor.scrollRangeToVisible(editor.selectedRange)
            ThunderstormDiagnostics.log("focus: search field took the keyboard, caret after \(end) chars")
        }
        return accepted
    }

    /// The search field: the editable field highest in the window, which is
    /// the header's (every other field sits in the body below it). A
    /// disabled field counts only when `includeDisabled` says so.
    /// The launcher's own small fields (a menu's filter, the argument
    /// bar's) are never the search field.
    private static func searchField(in root: NSView, includeDisabled: Bool = false) -> NSTextField? {
        var best: (field: NSTextField, top: CGFloat)?
        var stack: [NSView] = [root]
        while let view = stack.popLast() {
            if view is any ThunderstormInlineFieldView { continue }
            if let field = view as? NSTextField, field.isEditable, includeDisabled || field.isEnabled, !field.isHiddenOrHasHiddenAncestor {
                let top = field.convert(field.bounds, to: nil).maxY
                if top > (best?.top ?? -.infinity) { best = (field, top) }
                continue
            }
            stack.append(contentsOf: view.subviews)
        }
        return best?.field
    }

    /// The inline field that says it should hold the keyboard, if any.
    private static func claimingInlineField(in root: NSView) -> NSTextField? {
        var stack: [NSView] = [root]
        while let view = stack.popLast() {
            if let field = view as? any ThunderstormInlineFieldView {
                if field.claimsKeyboard, field.isEnabled, !field.isHiddenOrHasHiddenAncestor { return field as NSTextField }
                continue
            }
            stack.append(contentsOf: view.subviews)
        }
        return nil
    }

    override func resignKey() {
        super.resignKey()
        ThunderstormPointerState.shared.commandKeyChanged(false)
    }

    // MARK: Quick Look

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        ThunderstormQuickLook.shared.url != nil
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = ThunderstormQuickLook.shared
        // Above the launcher, which floats at status level.
        panel.level = NSWindow.Level(rawValue: level.rawValue + 1)
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
    }

}
