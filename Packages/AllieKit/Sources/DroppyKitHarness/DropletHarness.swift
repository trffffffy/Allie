//
//  DropletHarness.swift
//  DroppyKitHarness
//
//  The entry point a droplet's own executable calls.
//

import SwiftUI
import AppKit
import Combine
import DroppyKit

// MARK: - Session

/// The live state of one harness run: the droplet, the host it was activated
/// with, and everything it has done since.
@MainActor
public final class HarnessSession: ObservableObject {
    /// The droplet under test.
    public let droplet: any Droplet

    /// The manifest, when one was found or supplied.
    @Published public private(set) var manifest: DropletManifest?

    /// Why the manifest could not be loaded, if it could not be.
    @Published public private(set) var manifestProblem: String?

    /// Everything the droplet has asked the host to do.
    public let recorder: HarnessRecorder

    /// The host handed to the droplet.
    public private(set) var host: DropletHost!

    /// The error `activate(host:)` threw, if it threw.
    @Published public private(set) var activationError: String?

    /// Whether the droplet is currently activated.
    @Published public private(set) var isActive = false

    let preferences: HarnessPreferencesService
    let environment: HarnessEnvironmentService
    let installState: HarnessInstallStateService
    let shelf: HarnessShelfService
    let liveActivity: HarnessLiveActivityService
    let notchSurface: HarnessNotchSurfaceService
    let permissions: HarnessPermissionsService
    public let workspace: HarnessWorkspaceService

    /// Active Light/Dark/System appearance controlled from the top bar.
    @Published public var appearanceMode: HarnessAppearanceMode = .system

    private var cancellables: Set<AnyCancellable> = []
    /// Redraws every page when simulated host services change, for the
    /// session's whole life, not only while the droplet is active.
    private var serviceObservations: Set<AnyCancellable> = []

    /// The live-activity state the droplet is currently publishing.
    @Published public private(set) var liveActivityState: LiveActivityState?

    /// The lock-screen row the droplet is currently publishing.
    @Published public private(set) var lockScreenStatus: LockScreenStatusEntry?

    /// The Command Center live status readout the droplet is currently publishing (1.35.0).
    @Published public private(set) var commandCenterLiveStatus: DropletCommandCenterLiveStatus?

    /// The media player state the droplet is currently publishing (1.31.0).
    @Published public private(set) var mediaPlayerState: DropletMediaPlayerState?

    /// The iPhone Companion widget snapshot the droplet is currently publishing (1.35.0).
    @Published public private(set) var companionWidgetSnapshot: DropletCompanionWidgetSnapshot?

    /// The droplet's icon, composited from its Icon Composer document.
    @Published public private(set) var iconImage: NSImage?

    /// The creator's avatar.
    @Published public private(set) var creatorAvatar: NSImage?

    /// Why the icon could not be loaded, if it could not be.
    @Published public private(set) var iconProblem: String?

    /// The built bundle's icon in the six icon styles, drawn by the system's
    /// renderer the way Droppy draws it. Empty until they are rendered, and
    /// when they cannot be (see ``iconRenditionsNote``).
    @Published private(set) var iconRenditions: [HarnessIconRendition] = []

    /// Why the six styles are not drawn, when they are not.
    @Published private(set) var iconRenditionsNote: String?

    /// The bundle the six styles come from.
    @Published private(set) var iconRenditionsSource: String?

    /// Directory `droplet.json` was found in. Assets resolve relative to it.
    public private(set) var packageRoot: URL?

    public init(
        droplet: any Droplet,
        manifest: DropletManifest?,
        manifestProblem: String?,
        packageRoot: URL? = nil
    ) {
        self.droplet = droplet
        self.manifest = manifest
        self.manifestProblem = manifestProblem
        self.packageRoot = packageRoot

        DroppyKitSurfaceBridge.installConfirmationDialogProvider { title, message, confirmTitle, symbol in
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = message
            alert.icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            let confirm = alert.addButton(withTitle: confirmTitle)
            let cancel = alert.addButton(withTitle: "Cancel")
            confirm.keyEquivalent = ""
            cancel.keyEquivalent = "\r"
            return alert.runModal() == .alertFirstButtonReturn
        }

        let recorder = HarnessRecorder()
        // Start with exactly the capabilities the manifest asks for. That way
        // the first thing a developer sees is their own declared surface, and
        // a call that fails here fails in the app for the same reason.
        recorder.grantedCapabilities = Set(manifest?.capabilities ?? [])
        self.recorder = recorder

        let id = type(of: droplet).id
        self.preferences = HarnessPreferencesService(dropletID: id, recorder: recorder)
        self.environment = HarnessEnvironmentService(appVersion: "16.3.0", dropletID: id)
        self.installState = HarnessInstallStateService()
        self.shelf = HarnessShelfService(recorder: recorder)
        self.liveActivity = HarnessLiveActivityService(recorder: recorder)
        self.notchSurface = HarnessNotchSurfaceService(recorder: recorder, dropletID: id)
        self.permissions = HarnessPermissionsService(recorder: recorder)
        self.workspace = HarnessWorkspaceService(recorder: recorder)
        self.notchSurface.delegate = droplet

        rebuildHost()
        loadArtwork()
        loadIconRenditions()
        observeSimulatedServices()
    }

    private func observeSimulatedServices() {
        environment.didChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &serviceObservations)
        workspace.desktopBackdrop.stateDidChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &serviceObservations)
        workspace.ai.stateDidChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &serviceObservations)
        workspace.commandCenter.didChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &serviceObservations)
        workspace.thunderstorm.didChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &serviceObservations)
    }

    /// Draws the droplet's built icon in the six icon styles.
    ///
    /// The harness runs the droplet from source, so the compiled icon is only
    /// wherever `droppykit build` last wrote the bundle: `.build/<Name>.droplet`
    /// beside `droplet.json`. That bundle's `Assets.car` is what Droppy draws
    /// in the user's style, so it is what this draws, through the same system
    /// renderer, off the main thread.
    private func loadIconRenditions() {
        guard let packageRoot else { return }
        guard let bundle = Self.builtBundle(in: packageRoot, dropletID: type(of: droplet).id.rawValue) else {
            iconRenditionsNote = "Run droppykit build first: the six styles are drawn from the compiled icon in the bundle it writes to .build."
            return
        }
        iconRenditionsSource = bundle.lastPathComponent
        guard DroppySystemIconRenderer.isAvailable else {
            iconRenditionsNote = "Icon styles need macOS 26 or later. On this Mac, Droppy draws every icon in its Default style."
            return
        }
        guard DroppySystemIconRenderer.bundleHasCompiledIcon(at: bundle) else {
            iconRenditionsNote = "\(bundle.lastPathComponent) carries no compiled icon, so Droppy would draw it Default in every style. Rebuild it with droppykit build."
            return
        }

        // The user's own tint when they picked Tinted, else the Automatic
        // swatch's blue, the tint the system falls back to.
        let tint = DroppyIconStyleObserver.shared.style.tint ?? DroppyIconStyle.fallbackTint
        let styles = DroppyIconStyle.allRenditions(tint: tint)
        let render = Task.detached(priority: .userInitiated) { () -> HarnessRenderedIcons in
            HarnessRenderedIcons(styles.map { style in
                DroppySystemIconRenderer.image(forBundleAt: bundle, style: style, pixelSize: 128)
            })
        }
        Task { [weak self] in
            let rendered = await render.value
            guard let self else { return }
            let renditions = zip(styles, rendered.images).compactMap { style, image in
                image.map { HarnessIconRendition(style: style, image: $0) }
            }
            if renditions.count == styles.count {
                self.iconRenditions = renditions
            } else {
                self.iconRenditionsNote = "The system's icon renderer drew \(renditions.count) of the \(styles.count) styles for \(bundle.lastPathComponent)."
            }
        }
    }

    /// The `.droplet` `droppykit build` wrote for this droplet, the newest
    /// when there are several, or `nil` before the first build.
    private static func builtBundle(in packageRoot: URL, dropletID: String) -> URL? {
        let buildDirectory = packageRoot.appendingPathComponent(".build", isDirectory: true)
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: buildDirectory,
            includingPropertiesForKeys: keys
        ) else { return nil }
        let bundles = entries.filter { url in
            guard url.pathExtension == "droplet",
                  let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                  let id = info["DroppyDropletID"] as? String
            else { return false }
            return id == dropletID
        }
        return bundles.max { lhs, rhs in
            let left = (try? lhs.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            let right = (try? rhs.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            return left < right
        }
    }

    /// Reads the droplet's Icon Composer document and creator avatar, and
    /// records why either could not be loaded.
    ///
    /// Both are mandatory for a submission, so the harness reports a missing or
    /// malformed one on the Overview page rather than quietly showing a
    /// placeholder - a droplet whose icon fails intake should fail here first.
    private func loadArtwork() {
        guard let manifest, let packageRoot else { return }

        // The scaffold keeps its placeholder under .droppykit/ (1.23.0), out of
        // git and out of every merge request; older scaffolds wrote it at the
        // package's top, where Jordy's icon lives in the Store's copy.
        var iconURL = packageRoot.appendingPathComponent(manifest.icon)
        let previewIconURL = packageRoot
            .appendingPathComponent(".droppykit", isDirectory: true)
            .appendingPathComponent(manifest.icon)
        if !FileManager.default.fileExists(atPath: iconURL.path),
           FileManager.default.fileExists(atPath: previewIconURL.path) {
            iconURL = previewIconURL
        }
        do {
            try DropletIconValidation.validate(at: iconURL)
            iconImage = DropletIconRenderer.render(documentAt: iconURL)
            iconProblem = iconImage == nil ? "The icon validated but could not be composited for preview." : nil
        } catch {
            iconProblem = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }

        let avatarURL = packageRoot
            .appendingPathComponent("Assets", isDirectory: true)
            .appendingPathComponent(manifest.creator.avatar)
        // Keep the harness on the same admission path as Store intake. The
        // manifest normally guarantees this filename is a leaf, but callers
        // can construct a session directly and must not make the preview walk
        // outside Assets or accept a malformed image as a creator mark.
        guard !manifest.creator.avatar.contains("/"),
              !manifest.creator.avatar.contains("\\"),
              !manifest.creator.avatar.contains("..") else {
            creatorAvatar = nil
            return
        }
        do {
            try DropletCreatorAvatar.validate(at: avatarURL)
            creatorAvatar = NSImage(contentsOf: avatarURL)
        } catch {
            creatorAvatar = nil
        }
    }

    private func rebuildHost() {
        recorder.providedWidgetIDs = Set(widgetDescriptors.map { $0.id })
        recorder.keyboardFocusableWidgetIDs = Set(widgetDescriptors.compactMap { descriptor in
            switch descriptor.focusPolicy {
            case .keyboardFocusable:
                return descriptor.id
            case .none:
                return nil
            @unknown default:
                return nil
            }
        })
        recorder.providedExpandedSurfaceIDs = Set(expandedDescriptors.map { $0.id })
        recorder.providesSettingsPane = droplet is any SettingsPaneProviding
        recorder.providesSettingsPages = droplet is any SettingsPagesProviding
        host = DropletHost(
            grantedCapabilities: recorder.grantedCapabilities,
            preferences: preferences,
            environment: environment,
            log: HarnessLogService(recorder: recorder),
            installState: installState,
            hud: HarnessHUDService(recorder: recorder),
            shelf: shelf,
            liveActivity: liveActivity,
            notchSurface: notchSurface,
            shortcuts: HarnessShortcutsService(recorder: recorder),
            workspace: workspace,
            feedback: HarnessFeedbackService(recorder: recorder),
            permissions: permissions
        )
    }

    /// Runs `activate(host:)`, recording anything it throws.
    public func activate() {
        guard !isActive else { return }
        rebuildHost()
        do {
            try droplet.activate(host: host)
            let descriptors = (droplet as? any ShelfWidgetProviding)?.widgetDescriptors ?? []
            guard Set(descriptors.map(\.id)).count == descriptors.count else {
                throw NSError(domain: "DropletAdmission", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "The droplet declares duplicate shelf widget IDs. Each widget must have a unique ID."
                ])
            }
            activationError = nil
            isActive = true
            observePublishers()
        } catch {
            tearDown()
            activationError = String(describing: error)
        }
    }

    /// Runs `deactivate()` and drops every observation.
    public func deactivate() {
        guard isActive else { return }
        tearDown()
    }

    private func tearDown() {
        cancellables.removeAll()
        recorder.currentHUD = nil
        recorder.expandedPresentation = nil
        recorder.isShelfHeldOpen = false
        recorder.shortcuts.removeAll()
        recorder.settingsSubpageStack.removeAll()
        droplet.deactivate()
        liveActivity.setSeat(.none(.idle))
        hasPinnedSeat = false
        liveActivityState = nil
        lockScreenStatus = nil
        commandCenterLiveStatus = nil
        mediaPlayerState = nil
        companionWidgetSnapshot = nil
        isActive = false
    }

    /// Deactivates and activates again, which is what enabling and disabling
    /// the droplet in Droppy does. Run it after changing capabilities: a
    /// droplet reads its grants at activation, so a live toggle should not
    /// silently appear to work.
    public func reactivate() {
        deactivate()
        activate()
    }

    private func observePublishers() {
        var invalidations = shelf.layoutInvalidated.eraseToAnyPublisher()
        if let provider = droplet as? any ShelfWidgetDynamicLayoutProviding {
            invalidations = invalidations.merge(with: provider.shelfWidgetLayoutInvalidationPublisher).eraseToAnyPublisher()
        }
        invalidations.receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.isActive else { return }
                self.objectWillChange.send()
            }
            .store(in: &cancellables)
        if let provider = droplet as? any LiveActivityProviding {
            provider.liveActivityState
                .receive(on: RunLoop.main)
                .sink { [weak self] state in
                    guard let self else { return }
                    self.liveActivityState = state
                    self.awardSeat(for: state, to: provider)
                }
                .store(in: &cancellables)
        }
        if let provider = droplet as? any LockScreenStatusProviding {
            provider.lockScreenStatus
                .receive(on: RunLoop.main)
                .sink { [weak self] entry in self?.lockScreenStatus = entry }
                .store(in: &cancellables)
        }
        if let provider = droplet as? any CommandCenterTileProviding {
            provider.commandCenterLiveStatus
                .receive(on: RunLoop.main)
                .sink { [weak self] status in self?.commandCenterLiveStatus = status }
                .store(in: &cancellables)
        }
        if let provider = droplet as? any MediaPlayerIntegrating {
            provider.mediaPlayerState
                .receive(on: RunLoop.main)
                .sink { [weak self] state in self?.mediaPlayerState = state }
                .store(in: &cancellables)
        }
        if let provider = droplet as? any CompanionWidgetProviding {
            provider.companionWidgetSnapshot
                .receive(on: RunLoop.main)
                .sink { [weak self] snapshot in self?.companionWidgetSnapshot = snapshot }
                .store(in: &cancellables)
        }
    }

    /// Gives the compact seat to a droplet that has just published a state, and
    /// takes it back when it publishes `nil`.
    ///
    /// Droppy awards the seat to the highest-priority activity, and in a harness
    /// there is only ever one competitor - so a droplet that publishes a state
    /// and stays at "None (idle)" would be the harness disagreeing with the app
    /// about what its own droplet is doing. `pinnedSeat` is what the Live
    /// activity page's Simulate buttons set; once a developer has taken the seat
    /// away by hand, this stops overriding them, because the point of taking it
    /// away is to watch what happens next.
    private func awardSeat(for state: LiveActivityState?, to provider: any LiveActivityProviding) {
        guard !hasPinnedSeat else { return }
        let seat: DropletLiveActivitySeat = state == nil ? .none(.idle) : .compact
        guard seat != liveActivity.seat else { return }
        liveActivity.setSeat(seat)
        provider.liveActivitySeatDidChange(seat)
    }

    /// Whether the developer has taken manual control of the seat.
    private var hasPinnedSeat = false

    /// Pins the seat to a value the developer chose, and stops tracking the
    /// published state until the droplet is reactivated.
    public func pinSeat(_ seat: DropletLiveActivitySeat) {
        hasPinnedSeat = true
        liveActivity.setSeat(seat)
        (droplet as? any LiveActivityProviding)?.liveActivitySeatDidChange(seat)
    }

    // MARK: Capability editing

    /// Grants or revokes a capability, then reactivates the droplet so it
    /// observes the change the way it would in the app.
    public func setCapability(_ capability: DropletPermission, granted: Bool) {
        if granted {
            recorder.grantedCapabilities.insert(capability)
        } else {
            recorder.grantedCapabilities.remove(capability)
        }
        reactivate()
    }

    // MARK: Surface discovery

    /// The widgets this droplet provides, or an empty array.
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        guard let provider = droplet as? any ShelfWidgetProviding else { return [] }
        let descriptors = provider.widgetDescriptors
        guard Set(descriptors.map(\.id)).count == descriptors.count else { return [] }
        return descriptors.map { descriptor in
            guard let traits = (provider as? any ShelfWidgetDynamicLayoutProviding)?
                .currentLayoutTraits(for: descriptor.id) else { return descriptor }
            return ShelfWidgetDescriptor(
                id: descriptor.id, title: descriptor.title, systemImage: descriptor.systemImage,
                layoutTraits: traits, focusPolicy: descriptor.focusPolicy,
                prewarmPolicy: descriptor.prewarmPolicy, activityPriority: descriptor.activityPriority,
                searchKeywords: descriptor.searchKeywords
            )
        }
    }

    /// The expanded surfaces this droplet declares, or an empty array.
    public var expandedDescriptors: [ExpandedSurfaceDescriptor] {
        (droplet as? any ExpandedSurfaceProviding)?.expandedSurfaces ?? []
    }

    /// Which surfaces the droplet actually implements, derived from its
    /// conformances rather than from what the manifest claims.
    ///
    /// The Overview page compares this against `manifest.surfaces` and reports
    /// the difference, because the two disagreeing is the single most common
    /// reason a droplet validates locally and then does nothing in the app.
    public var implementedSurfaces: Set<DropletSurface> {
        var found: Set<DropletSurface> = []
        if droplet is any ShelfWidgetProviding { found.insert(.shelfWidget) }
        if droplet is any LiveActivityProviding { found.insert(.liveActivity) }
        if droplet is any ExpandedSurfaceProviding { found.insert(.expandedSurface) }
        if droplet is any SettingsPaneProviding { found.insert(.settingsPane) }
        if droplet is any HUDPresenting { found.insert(.hud) }
        if droplet is any LockScreenStatusProviding { found.insert(.lockScreenStatus) }
        if droplet is any MenuBarExtraProviding { found.insert(.menuBarExtra) }
        return found
    }
}

// MARK: - Entry point

/// The entry point of a droplet's harness executable.
///
/// Add an executable target to your droplet package with one file in it:
///
/// ```swift
/// import DroppyKit
/// import DroppyKitHarness
///
/// @main
/// struct WorldClockHarness: DropletHarnessApp {
///     static func makeDroplet() -> any Droplet { WorldClockDroplet() }
/// }
/// ```
///
/// Then `swift run WorldClockHarness`. The window that opens is Droppy's
/// Settings panel with your droplet in it: every surface you provide gets a
/// page, every capability is a switch, and everything you ask the host to do
/// is listed as it happens.
///
/// The harness never touches the real system - see ``HarnessServices`` for
/// exactly which effects are recorded rather than performed - so you can run it
/// while Droppy itself is running, without the two fighting over shortcuts, the
/// pasteboard, or the notch.
///
/// - Note: The file must be named something other than `main.swift`. Swift
///   treats `main.swift` as top-level code, which conflicts with `@main`.
public protocol DropletHarnessApp {
    /// Creates the droplet to test, exactly as your ``DropletPrincipal``
    /// would create it.
    @MainActor static func makeDroplet() -> any Droplet

    /// Where to read `droplet.json`. The default searches upward from the
    /// working directory, which finds it for a normal `swift run` from the
    /// package root.
    @MainActor static var manifestURL: URL? { get }
}

public extension DropletHarnessApp {
    static var manifestURL: URL? { nil }

    /// Opens the harness window. Supplied for you by `@main`.
    @MainActor
    static func main() {
        DropletHarness.run(makeDroplet(), manifestURL: manifestURL)
    }
}

/// Runs the local development harness.
///
/// Prefer ``DropletHarnessApp``, which is the one-type form of the same thing.
/// Call this directly only when you need to build the droplet yourself first -
/// for example to inject a fake clock before activation.
public enum DropletHarness {
    /// Opens the harness window for a droplet.
    ///
    /// - Parameters:
    ///   - droplet: The droplet to test. Constructed by you, exactly as your
    ///     ``DropletPrincipal`` would construct it.
    ///   - manifestURL: Where to read `droplet.json`. When `nil`, the harness
    ///     searches upward from the current directory, which finds it for a
    ///     normal `swift run` from the package root.
    @MainActor
    public static func run(_ droplet: any Droplet, manifestURL: URL? = nil) -> Never {
        let loaded = DropletManifestLoader.load(explicit: manifestURL)
        let session = HarnessSession(
            droplet: droplet,
            manifest: loaded.manifest,
            manifestProblem: loaded.problem,
            packageRoot: loaded.url?.deletingLastPathComponent()
        )
        session.activate()

        // `--shots <directory>` renders each surface to a PNG and exits without
        // ever putting a window on screen. It is here rather than in a separate
        // tool because a submission wants pictures of the surfaces a droplet
        // provides, and the only thing that can draw them correctly is the
        // harness itself.
        // `--report <file>` writes the harness's findings as JSON: the same
        // verdicts the Overview and Capabilities pages draw, for a tool that
        // cannot read a window. A coding agent driving the edit-build-look
        // loop reads this instead of the pills; a script gates on it. With
        // `--shots` the report also lists the images written.
        let reportURL = reportArgument(relativeTo: session.packageRoot)
        if let directory = shotsArgument(relativeTo: session.packageRoot) {
            renderShots(session: session, into: directory, report: reportURL)
        }
        if let reportURL {
            NSApplication.shared.setActivationPolicy(.prohibited)
            exit(writeReport(session: session, shots: [], to: reportURL) ? 0 : 1)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = HarnessAppDelegate(session: session)
        app.delegate = delegate
        app.run()
        fatalError("NSApplication.run returned")
    }

    /// `--shots <directory>`, when it was passed.
    ///
    /// A relative path is taken from the package root, not the process's
    /// working directory: the bundled harness is launched with `open`, which
    /// gives it `/` as its working directory, so `./shots` used to mean
    /// `/shots`, a directory that cannot be created. The manifest's directory
    /// is the package root `run-harness.sh` always names; without one the
    /// working directory is all there is.
    @MainActor
    private static func shotsArgument(relativeTo packageRoot: URL?) -> URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--shots"), index + 1 < arguments.count else {
            return nil
        }
        let path = arguments[index + 1]
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }
        let base = packageRoot ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        return URL(fileURLWithPath: path, relativeTo: base).standardizedFileURL
    }

    /// `--shot-height <points>`, for a page taller than the window.
    ///
    /// The default is the harness's own height, which is what a reviewer sees.
    /// Passing more renders the whole page in one image instead of cutting it
    /// at the fold, worth it for a surface with several stages, and the only
    /// way to look at one of those without scrolling a window nobody opened.
    @MainActor
    private static var shotHeightArgument: CGFloat? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--shot-height"),
              index + 1 < arguments.count,
              let value = Double(arguments[index + 1]),
              value.isFinite,
              value > 0
        else { return nil }
        // A ceiling, because the bitmap is width x height x 4 bytes at the
        // backing scale and a typo of one extra zero would ask for gigabytes.
        return CGFloat(min(value, 8_000))
    }

    /// Writes one PNG per harness page, then exits.
    ///
    /// Each window is placed far offscreen (`-30_000, -30_000`) under a
    /// `.prohibited` activation policy, briefly ordered so WindowServer backs
    /// the SwiftUI hierarchy, and ordered out immediately after capture.
    @MainActor
    private static func renderShots(session: HarnessSession, into directory: URL, report: URL?) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            FileHandle.standardError.write(Data("error: cannot create \(directory.path): \(error.localizedDescription)\n".utf8))
            exit(1)
        }

        var written = 0
        var failed: [String] = []
        let size = CGSize(width: 1180, height: shotHeightArgument ?? 900)
        for page in HarnessPage.allCases {
            let hosting = NSHostingView(
                rootView: HarnessWindow(initialPage: page)
                    .environmentObject(session)
                    .environmentObject(session.recorder)
                    .frame(width: size.width, height: size.height)
            )
            hosting.sizingOptions = []
            hosting.frame = NSRect(origin: .zero, size: size)

            let window = NSWindow(
                contentRect: hosting.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.appearance = NSAppearance(named: .darkAqua)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.contentView = hosting
            // Position far off any display before ordering so WindowServer
            // backs the SwiftUI view hierarchy without flashing on screen.
            window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
            window.orderFrontRegardless()

            let url = directory.appendingPathComponent("\(page.kebabName).png")
            var captured: NSBitmapImageRep?
            do {
                defer { window.orderOut(nil) }
                // Let the tree settle before capturing: fonts resolve, images
                // decode, and anything an `onAppear` kicks off gets its turn.
                RunLoop.main.run(until: Date().addingTimeInterval(0.9))
                hosting.layoutSubtreeIfNeeded()
                hosting.displayIfNeeded()

                if let representation = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
                    representation.size = hosting.bounds.size
                    hosting.cacheDisplay(in: hosting.bounds, to: representation)
                    captured = representation
                }
            }

            guard let representation = captured else {
                failed.append("\(url.lastPathComponent): could not render")
                continue
            }
            guard let png = representation.representation(using: .png, properties: [:]) else {
                failed.append("\(url.lastPathComponent): could not encode")
                continue
            }
            do {
                try png.write(to: url)
                written += 1
                print("  \(url.lastPathComponent)")
            } catch {
                failed.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        // Say what happened, not what was attempted. The old line reported
        // every page as written after every write had failed.
        print("Wrote \(written) of \(HarnessPage.allCases.count) surface shots to \(directory.path)")
        if let report {
            let shots = HarnessPage.allCases
                .map { directory.appendingPathComponent("\($0.kebabName).png") }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            if !writeReport(session: session, shots: shots, to: report) {
                failed.append("\(report.lastPathComponent): could not write the report")
            }
        }
        if !failed.isEmpty {
            for line in failed {
                FileHandle.standardError.write(Data("error: \(line)\n".utf8))
            }
            exit(1)
        }
        exit(0)
    }
}

// MARK: - Report

extension DropletHarness {
    /// `--report <file>`, when it was passed. Resolved like `--shots`: a
    /// relative path is taken from the package root.
    @MainActor
    fileprivate static func reportArgument(relativeTo packageRoot: URL?) -> URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--report"), index + 1 < arguments.count else {
            return nil
        }
        let path = arguments[index + 1]
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }
        let base = packageRoot ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        return URL(fileURLWithPath: path, relativeTo: base).standardizedFileURL
    }

    /// Writes the report, and says so on stdout or stderr.
    @MainActor
    fileprivate static func writeReport(session: HarnessSession, shots: [URL], to url: URL) -> Bool {
        let report = report(session: session, shots: shots)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url)
            let problems = (report["problems"] as? [String]) ?? []
            print("Wrote \(url.path): \(problems.isEmpty ? "no problems" : "\(problems.count) problem(s)")")
            for problem in problems {
                print("  ! \(problem)")
            }
            return true
        } catch {
            FileHandle.standardError.write(Data("error: cannot write \(url.path): \(error.localizedDescription)\n".utf8))
            return false
        }
    }

    /// JSON has null; a Swift optional has to be handed to JSONSerialization
    /// as `NSNull` explicitly, or the key is dropped or the encoder throws.
    private static func nullable(_ value: Any?) -> Any {
        value ?? NSNull()
    }

    /// The harness's findings, for a tool rather than a person.
    ///
    /// Everything here is what the window already shows. The Overview page's
    /// surface pills become `surfaces[].verdict`; its manifest, icon and
    /// activation cards become entries in `problems`; the Activity page is
    /// `activity` and `log`. An agent that cannot see a window reads this,
    /// and a droplet is not done while `problems` has anything in it.
    @MainActor
    private static func report(session: HarnessSession, shots: [URL]) -> [String: Any] {
        var problems: [String] = []
        let manifest = session.manifest
        let implemented = session.implementedSurfaces
        let declared = Set(manifest?.surfaces ?? [])
        let typeID = type(of: session.droplet).id.rawValue

        var surfaces: [[String: Any]] = []
        for surface in DropletSurface.allCases {
            let isDeclared = declared.contains(surface)
            let isImplemented = implemented.contains(surface)
            let verdict: String
            switch (isImplemented, isDeclared) {
            case (true, true):
                verdict = "provided"
            case (true, false):
                verdict = "undeclared"
                problems.append("\(surface.rawValue) is implemented but not listed under surfaces in droplet.json, so Droppy will never ask for it.")
            case (false, true):
                verdict = "missing"
                problems.append("\(surface.rawValue) is listed under surfaces in droplet.json but the droplet does not conform to its protocol.")
            case (false, false):
                verdict = "not-provided"
            }
            surfaces.append([
                "surface": surface.rawValue,
                "declared": isDeclared,
                "implemented": isImplemented,
                "verdict": verdict,
            ])
        }

        if let problem = session.manifestProblem {
            problems.append("droplet.json: \(problem)")
        }
        if let manifest, manifest.id.rawValue != typeID {
            problems.append("Droplet.id is \"\(typeID)\" but droplet.json says \"\(manifest.id.rawValue)\"; the loader refuses a bundle whose ids disagree.")
        }
        if let error = session.activationError {
            problems.append("activate(host:) threw: \(error)")
        }
        if let problem = session.iconProblem {
            problems.append("icon: \(problem)")
        }
        if let manifest, session.creatorAvatar == nil {
            problems.append("creator avatar: Assets/\(manifest.creator.avatar) could not be loaded.")
        }
        if implemented.isEmpty {
            problems.append("The droplet conforms to no surface protocol, so it has nothing to show.")
        }

        var widgets: [[String: Any]] = []
        for descriptor in session.widgetDescriptors {
            let traits = descriptor.layoutTraits
            if traits.preferredSoloWidth == nil || traits.preferredPairedWidth == nil {
                problems.append("Shelf widget \"\(descriptor.id.rawValue)\" leaves a preferred width to the host; preferredSoloWidth and preferredPairedWidth are both required.")
            }
            widgets.append([
                "id": descriptor.id.rawValue,
                "title": descriptor.title,
                "systemImage": descriptor.systemImage,
                "preferredSoloWidth": nullable(traits.preferredSoloWidth.map { Double($0) }),
                "preferredPairedWidth": nullable(traits.preferredPairedWidth.map { Double($0) }),
                "contentHeight": String(describing: traits.contentHeight),
            ])
        }

        let expanded: [[String: Any]] = session.expandedDescriptors.map {
            ["id": $0.id.rawValue, "title": $0.title, "systemImage": $0.systemImage]
        }

        let formatter = ISO8601DateFormatter()
        let activity: [[String: Any]] = session.recorder.effects.map {
            ["at": formatter.string(from: $0.date), "service": $0.service, "detail": $0.detail, "refused": $0.wasRefused]
        }
        let log: [[String: Any]] = session.recorder.logLines.map {
            ["at": formatter.string(from: $0.date), "level": String(describing: $0.level), "message": $0.message]
        }

        var droplet: [String: Any] = ["typeID": typeID]
        if let manifest {
            droplet["id"] = manifest.id.rawValue
            droplet["name"] = manifest.name
            droplet["version"] = manifest.version.description
            droplet["summary"] = manifest.summary
            droplet["category"] = manifest.category
            droplet["minAppVersion"] = manifest.minAppVersion
            droplet["kit"] = ["abi": manifest.kit.abi, "minAPI": manifest.kit.minAPI.description]
            droplet["capabilities"] = manifest.capabilities.map { $0.rawValue }
            droplet["surfaces"] = manifest.surfaces.map { $0.rawValue }
            droplet["icon"] = manifest.icon
            droplet["creator"] = manifest.creator.name
        }

        let commandCenterTiles: [[String: Any]] = (session.droplet as? any CommandCenterTileProviding)?.commandCenterTiles.map { tile in
            let entry: [String: Any] = [
                "id": tile.id.rawValue,
                "title": tile.title,
                "defaultSize": tile.defaultSize.rawValue,
                "supportedSizes": tile.supportedSizes.map(\.rawValue),
                "supportsIslandCompact": tile.supportsIslandCompact,
                "supportsDetailPopover": tile.supportsDetailPopover,
            ]
            return entry
        } ?? []
        let thunderstormProvider = session.droplet as? any ThunderstormProviding
        let mcpTools: [String] = (session.droplet as? any MCPToolProviding)?.mcpTools.map(\.name) ?? []

        let harnessInfo: [String: Any] = [
            "apiVersion": DroppyKitBuild.apiVersion.description,
            "abi": DroppyKitBuild.abi,
            "simulatedAppVersion": session.environment.appVersion,
        ]
        let manifestInfo: [String: Any] = [
            "path": nullable(session.packageRoot?.appendingPathComponent("droplet.json").path),
            "loaded": manifest != nil,
            "problem": nullable(session.manifestProblem),
        ]
        let activationInfo: [String: Any] = [
            "active": session.isActive,
            "error": nullable(session.activationError),
        ]
        let capabilitiesInfo: [String: Any] = [
            "declared": manifest?.capabilities.map { $0.rawValue } ?? [],
            "granted": session.recorder.grantedCapabilities.map { $0.rawValue }.sorted(),
        ]
        let artworkInfo: [String: Any] = [
            "icon": session.iconProblem ?? "ok",
            "creatorAvatar": session.creatorAvatar == nil ? "missing" : "ok",
        ]
        let thunderstormInfo: [String: Any] = [
            "implemented": thunderstormProvider != nil,
            "commands": thunderstormProvider?.thunderstormCommands.map(\.id) ?? [],
            "slashCommands": thunderstormProvider?.thunderstormSlashCommands.map(\.command) ?? [],
        ]
        let mediaPlayerInfo: [String: Any] = [
            "implemented": session.droplet is any MediaPlayerIntegrating,
        ]
        let fileTrayActionIDs: [String] = (session.droplet as? any FileTrayActionProviding)?.fileTrayActions.map(\.id) ?? []
        let clipboardActionIDs: [String] = (session.droplet as? any ClipboardActionProviding)?.clipboardActions.map(\.id) ?? []
        let transformOperationIDs: [String] = (session.droplet as? any TransformActionProviding)?.transformOperations.map(\.id) ?? []
        let lockScreenWidgetIDs: [String] = (session.droplet as? any LockScreenWidgetProviding)?.lockScreenWidgets.map(\.id) ?? []
        let powerUpsInfo: [String: Any] = [
            "fileTrayActions": fileTrayActionIDs,
            "clipboardActions": clipboardActionIDs,
            "transformOperations": transformOperationIDs,
            "lockScreenWidgets": lockScreenWidgetIDs,
            "companionWidget": session.droplet is any CompanionWidgetProviding,
        ]
        let liveActivityInfo: [String: Any] = [
            "publishing": session.liveActivityState != nil,
            "seat": String(describing: session.liveActivity.seat),
        ]
        let lockScreenInfo: [String: Any] = [
            "publishing": session.lockScreenStatus != nil,
        ]

        var report: [String: Any] = [:]
        report["schema"] = "droppykit-harness-report/1"
        report["verdict"] = problems.isEmpty ? "ok" : "problems"
        report["problems"] = problems
        report["harness"] = harnessInfo
        report["manifest"] = manifestInfo
        report["droplet"] = droplet
        report["activation"] = activationInfo
        report["surfaces"] = surfaces
        report["capabilities"] = capabilitiesInfo
        report["artwork"] = artworkInfo
        report["shelfWidgets"] = widgets
        report["expandedSurfaces"] = expanded
        report["commandCenterTiles"] = commandCenterTiles
        report["thunderstorm"] = thunderstormInfo
        report["mcpTools"] = mcpTools
        report["mediaPlayer"] = mediaPlayerInfo
        report["powerUps"] = powerUpsInfo
        report["liveActivity"] = liveActivityInfo
        report["lockScreen"] = lockScreenInfo
        report["activity"] = activity
        report["log"] = log
        report["shots"] = shots.map { $0.path }
        return report
    }
}

/// Finds and decodes `droplet.json`.
enum DropletManifestLoader {
    struct Result {
        let manifest: DropletManifest?
        let problem: String?
        /// Where the manifest was found. Assets resolve relative to its
        /// directory, so this travels with the manifest.
        let url: URL?
    }

    static func load(explicit: URL?) -> Result {
        let candidate = explicit ?? launchArgumentURL ?? environmentURL
            ?? searchUpward(from: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        guard let url = candidate else {
            return Result(
                manifest: nil,
                problem: """
                    No droplet.json found. Launch through Scripts/run-harness.sh, \
                    pass --manifest <path>, or run from your droplet's package root.
                    """,
                url: nil
            )
        }
        do {
            let data = try Data(contentsOf: url)
            let manifest = try JSONDecoder().decode(DropletManifest.self, from: data)
            do {
                try manifest.validate()
            } catch {
                let detail = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
                return Result(manifest: manifest, problem: detail, url: url)
            }
            return Result(manifest: manifest, problem: nil, url: url)
        } catch {
            return Result(
                manifest: nil,
                problem: "Could not read \(url.lastPathComponent): \(error.localizedDescription)",
                url: url
            )
        }
    }

    /// `--manifest <path>` on the command line.
    ///
    /// This is how `Scripts/run-harness.sh` tells a bundled harness where its
    /// package is. An app launched with `open` inherits `/` as its working
    /// directory, so searching upward from there finds nothing - which used to
    /// leave a bundled harness reporting "no droplet.json" while the file sat
    /// right beside the executable's source.
    private static var launchArgumentURL: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--manifest"), index + 1 < arguments.count else {
            return nil
        }
        return URL(fileURLWithPath: arguments[index + 1])
    }

    /// `DROPPYKIT_DROPLET_MANIFEST`, for callers that cannot pass arguments.
    private static var environmentURL: URL? {
        guard let path = ProcessInfo.processInfo.environment["DROPPYKIT_DROPLET_MANIFEST"],
              !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    private static func searchUpward(from start: URL) -> URL? {
        var directory = start
        for _ in 0..<6 {
            let candidate = directory.appendingPathComponent("droplet.json")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            let parent = directory.deletingLastPathComponent()
            if parent.path == directory.path { break }
            directory = parent
        }
        return nil
    }
}

/// Owns the harness window.
final class HarnessAppDelegate: NSObject, NSApplicationDelegate {
    private let session: HarnessSession
    private var window: NSWindow?
    private var appearanceObservation: AnyCancellable?

    init(session: HarnessSession) {
        self.session = session
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let name = session.manifest?.name ?? type(of: session.droplet).id.rawValue
        let contentSize = NSSize(width: 1320, height: 940)
        let hostingController = NSHostingController(
            rootView: AnyView(
                HarnessWindow()
                    .environmentObject(session)
                    .environmentObject(session.recorder)
            )
        )
        hostingController.sizingOptions = []

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hostingController
        window.setContentSize(contentSize)
        window.contentMinSize = NSSize(width: 960, height: 640)
        window.title = "\(name) - DroppyKit Harness"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.toolbarStyle = .unified
        window.isOpaque = true
        window.backgroundColor = HarnessClearSkyPalette.windowPaperNSColor
        window.appearance = session.appearanceMode.nsAppearance
        window.isReleasedWhenClosed = false
        window.animationBehavior = .documentWindow
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window

        appearanceObservation = session.$appearanceMode
            .sink { [weak window] mode in
                window?.appearance = mode.nsAppearance
            }

        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    nonisolated func applicationWillTerminate(_ notification: Notification) {
        // AppKit invokes this synchronously on the main thread right before
        // exit, so teardown must finish inline without tripping macOS 27's
        // raw-callout MainActor executor check.
        Self.withMainThreadIsolation { self.session.deactivate() }
    }

    nonisolated private static func withMainThreadIsolation(_ body: @MainActor () -> Void) {
        precondition(Thread.isMainThread, "HarnessAppDelegate.applicationWillTerminate must run on the main thread")
        withoutActuallyEscaping(body) { escaping in
            unsafeBitCast(escaping, to: (() -> Void).self)()
        }
    }
}
