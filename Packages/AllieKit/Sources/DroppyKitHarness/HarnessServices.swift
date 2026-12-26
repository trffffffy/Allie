//
//  HarnessServices.swift
//  DroppyKitHarness
//
//  An in-memory implementation of every host service.
//
//  A droplet that only touches `host.<service>` therefore behaves the same
//  here as it does inside Droppy - that is the whole point of the harness. The
//  differences are deliberate and all in the same direction: nothing here
//  touches the real system. Preferences live in a dictionary rather than
//  Droppy's defaults domain, permissions are whatever you toggle in the
//  Capabilities page, and `workspace.open` records the URL instead of opening
//  it, so a droplet under test cannot fling Safari at you every time you press
//  its button.
//

import Foundation
import Combine
import SwiftUI
import DroppyKit

// MARK: - Recorded effects

/// One thing the droplet asked the host to do.
///
/// The harness records instead of acting, and the Log page lists these in
/// order. It is the fastest way to see that a button is wired up: press it and
/// watch the line appear.
public struct HarnessEffect: Identifiable, Sendable {
    public let id = UUID()
    /// When it happened.
    public let date: Date
    /// Which service was called, for example `"workspace"`.
    public let service: String
    /// What was asked for.
    public let detail: String
    /// Whether the harness refused it because a capability was missing.
    public let wasRefused: Bool

    public init(service: String, detail: String, wasRefused: Bool = false) {
        self.date = Date()
        self.service = service
        self.detail = detail
        self.wasRefused = wasRefused
    }
}

/// Shared state every harness service writes into, and the harness UI reads.
@MainActor
public final class HarnessRecorder: ObservableObject {
    /// Everything the droplet has asked for, newest last.
    @Published public private(set) var effects: [HarnessEffect] = []

    /// Lines the droplet wrote through ``DropletLogService``.
    @Published public private(set) var logLines: [HarnessLogLine] = []

    /// Capabilities currently granted. Toggling one here is exactly what
    /// granting or revoking it in Droppy does.
    @Published public var grantedCapabilities: Set<DropletPermission> = []

    /// Declarations the app host checks before accepting a routed surface.
    /// The harness refreshes these from the droplet before each activation so
    /// an invalid id is refused here for the same reason it is in Droppy.
    var providedWidgetIDs: Set<ShelfWidgetID> = []
    /// Widget declarations that opt into keyboard focus. Kept separately so
    /// the harness refuses the same unsafe requests as the real host.
    var keyboardFocusableWidgetIDs: Set<ShelfWidgetID> = []
    var providedExpandedSurfaceIDs: Set<ExpandedSurfaceID> = []
    var providesSettingsPane = false
    var providesSettingsPages = false

    /// Settings subpage navigation stack opened via `dropletSettingsPageOpener`
    /// or `host.workspace.openSettingsPage(_:title:)`.
    @Published public internal(set) var settingsSubpageStack: [HarnessSettingsSubpage] = []

    /// Bumped when a droplet asks to open its Shortcuts section.
    @Published public internal(set) var shortcutsOpenRequests = 0

    /// Bumped when a droplet asks to open the Command Center panel or a tile detail.
    @Published public internal(set) var commandCenterOpenRequests = 0
    @Published public internal(set) var commandCenterDetailRequestTileID: DropletCommandCenterTileID?

    /// Bumped when a droplet asks to open Thunderstorm via `host.thunderstorm`.
    @Published public internal(set) var thunderstormOpenRequests = 0

    /// The HUD the droplet currently has up, if any.
    @Published public internal(set) var currentHUD: HarnessHUD? {
        didSet {
            // The recorder survives host reactivation. Clearing or replacing
            // its HUD retires the old deadline even when the id is reused.
            hudPresentationID = UUID()
            hudTimeoutTask?.cancel()
            hudTimeoutTask = nil
        }
    }

    private var hudPresentationID = UUID()
    private var hudTimeoutTask: Task<Void, Never>?

    /// Whether the simulated shelf is open.
    @Published public internal(set) var isShelfExpanded = false {
        didSet { if oldValue != isShelfExpanded { shelfDidChange.send() } }
    }

    /// The widget the simulated shelf is showing alone.
    @Published public internal(set) var soloWidgetID: ShelfWidgetID? {
        didSet { if oldValue != soloWidgetID { shelfDidChange.send() } }
    }

    /// Whether the droplet is holding the shelf open.
    @Published public internal(set) var isShelfHeldOpen = false {
        didSet { if oldValue != isShelfHeldOpen { shelfDidChange.send() } }
    }

    let shelfDidChange = PassthroughSubject<Void, Never>()

    /// Bumped each time the droplet asks for its Settings page, so the
    /// harness window can switch to the Settings pane page.
    @Published public internal(set) var settingsOpenRequests = 0

    /// The live-activity seat the droplet currently holds.
    @Published public internal(set) var liveActivitySeat: DropletLiveActivitySeat = .none(.idle)

    /// The expanded surface currently presented, if any.
    @Published public internal(set) var expandedPresentation: ExpandedSurfacePresentation?

    /// Shortcuts the droplet registered.
    @Published public internal(set) var shortcuts: [HarnessShortcut] = []

    public init() {}

    deinit {
        hudTimeoutTask?.cancel()
    }

    func presentHUD(_ hud: HarnessHUD, duration: TimeInterval?) {
        currentHUD = hud
        guard let duration else { return }
        // An unrepresentable deadline stays up until replaced or dismissed,
        // like a request whose duration is nil, rather than trapping here.
        guard let nanoseconds = UInt64(exactly: (duration * 1_000_000_000).rounded(.towardZero)) else { return }
        // Capture after publication settles, before recording another effect
        // can synchronously publish a replacement through its subscribers.
        let presentationID = hudPresentationID
        hudTimeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: nanoseconds)
            } catch {
                return
            }
            guard !Task.isCancelled, let self,
                  self.hudPresentationID == presentationID else { return }
            self.currentHUD = nil
        }
    }

    func record(_ effect: HarnessEffect) {
        effects.append(effect)
        if effects.count > 500 { effects.removeFirst(effects.count - 500) }
    }

    func append(_ line: HarnessLogLine) {
        logLines.append(line)
        if logLines.count > 500 { logLines.removeFirst(logLines.count - 500) }
    }

    /// Empties the recorded effects and log.
    public func clear() {
        effects.removeAll()
        logLines.removeAll()
    }
}

/// One line the droplet logged.
public struct HarnessLogLine: Identifiable, Sendable {
    public let id = UUID()
    public let date: Date
    public let level: DropletLogLevel
    public let message: String
}

/// A HUD the droplet has presented into the simulated notch.
public struct HarnessHUD: Identifiable {
    public let id: String
    public let accessibilityLabel: String
    public let priority: DropletHUDPriority
    /// The at-rest strip.
    public let strip: AnyView
    /// The card, when the request ships one.
    ///
    /// Held whether or not it is the live shape, so the harness can draw both
    /// at once. Showing only the live one meant a droplet's card was invisible
    /// until something expanded it, which is the wrong way round: the card is
    /// the shape that is hard to get right and the one an author most needs to
    /// look at.
    public let card: AnyView?
    /// The card's content height, as the request asked for it.
    public let cardHeight: CGFloat?
    /// Whether the request shipped a card at all. A droplet that only ever
    /// sends one shape is a normal droplet, most of Droppy's own HUDs are
    /// strips, but the harness says which, because "my HUD will not expand"
    /// is otherwise a silent failure.
    public var canExpand: Bool { card != nil }
    /// Whether the card is the shape on screen.
    public let isExpanded: Bool

    /// What is on the notch right now.
    public var content: AnyView {
        isExpanded ? (card ?? strip) : strip
    }
}

/// A shortcut the droplet registered.
public struct HarnessShortcut: Identifiable {
    public let id: String
    public let title: String
    public let shortcut: DropletKeyboardShortcut?
    public let handler: @MainActor () -> Void
}

/// One settings subpage pushed on top of the droplet's main Settings pane.
public struct HarnessSettingsSubpage: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

// MARK: - Preferences

/// In-memory preferences, namespaced the way Droppy namespaces them.
@MainActor
public final class HarnessPreferencesService: DropletPreferencesService {
    private let dropletID: DropletID
    private var storage: [String: Data] = [:]
    private let subject = PassthroughSubject<String, Never>()
    private let recorder: HarnessRecorder

    public init(dropletID: DropletID, recorder: HarnessRecorder) {
        self.dropletID = dropletID
        self.recorder = recorder
    }

    /// The key Droppy would actually write, shown on the harness's Settings
    /// page so a droplet's storage is inspectable.
    public func namespacedKey(_ key: String) -> String { "droplet.\(dropletID.rawValue).\(key)" }

    public func value<Value: Codable>(forKey key: String, as type: Value.Type) -> Value? {
        guard let data = storage[key] else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    public func setValue<Value: Codable>(_ value: Value?, forKey key: String) {
        if let value {
            storage[key] = try? JSONEncoder().encode(value)
            recorder.record(HarnessEffect(service: "preferences", detail: "set \(namespacedKey(key))"))
        } else {
            storage.removeValue(forKey: key)
            recorder.record(HarnessEffect(service: "preferences", detail: "clear \(namespacedKey(key))"))
        }
        subject.send(key)
    }

    public func hasValue(forKey key: String) -> Bool { storage[key] != nil }

    public func removeAll() {
        storage.removeAll()
        recorder.record(HarnessEffect(service: "preferences", detail: "removeAll"))
    }

    public var didChange: AnyPublisher<String, Never> { subject.eraseToAnyPublisher() }

    /// Every key the droplet has written, for the harness's inspector.
    public var storedKeys: [String] { storage.keys.sorted() }
}

// MARK: - Environment

/// A simulated machine. The harness's Overview page drives these.
@MainActor
public final class HarnessEnvironmentService: DropletEnvironmentService {
    public var appVersion: String
    public let isHarness = true
    @Published public var notchGeometry: DropletNotchGeometry
    @Published public var surfaceAppearance: DropletSurfaceAppearance
    public let containerDirectory: URL
    private let subject = PassthroughSubject<Void, Never>()

    /// A MacBook with a notch, the display the harness starts on. The notch
    /// is as tall as the harness draws it (`DroppyShellMetrics.physicalNotchHeight`),
    /// and the compact row is the notch's height, as in Droppy.
    public static let notchedDisplay = DropletNotchGeometry(
        closedWidth: 200,
        closedHeight: DroppyShellMetrics.physicalNotchHeight,
        cornerRadius: 12,
        cutout: .notch,
        cutoutTopInset: 0,
        compactRowHeight: DroppyShellMetrics.physicalNotchHeight,
        compactShell: .notchWings,
        displayID: 1
    )

    /// A display without a camera cutout, where Droppy draws the Dynamic
    /// Island. The sizes are a notch's numbers, as the host reports a
    /// notch's numbers there (`DropletNotchGeometry`, cutout `.none`), and
    /// the island's row is the compact shell's 33 points in one row
    /// (`compactShell` `.islandCapsule`), as the host draws it.
    public static let islandDisplay = DropletNotchGeometry(
        closedWidth: 200,
        closedHeight: 32,
        cornerRadius: 12,
        cutout: .none,
        cutoutTopInset: 0,
        compactRowHeight: HarnessCompactRow.islandHeight,
        compactShell: .islandCapsule,
        displayID: 1
    )

    /// The 16-inch MacBook Pro with an OLED display: its camera island's
    /// pill, 59 by 31 points, 8.5 points below the screen's top edge, the
    /// numbers Droppy resolves there (`DroppyShellMetrics.cameraIslandWidth`,
    /// mirrored from `Droppy/App/Notch/CameraIslandGeometry.swift`). Its
    /// compact row is the shell's 33 points, 2 taller than the pill.
    public static let cameraIslandDisplay = DropletNotchGeometry(
        closedWidth: DroppyShellMetrics.cameraIslandWidth,
        closedHeight: DroppyShellMetrics.cameraIslandHeight,
        cornerRadius: 12,
        cutout: .cameraIsland,
        cutoutTopInset: DroppyShellMetrics.cameraIslandTopInset,
        compactRowHeight: HarnessCompactRow.islandHeight,
        compactShell: .islandWings,
        displayID: 1
    )

    public init(appVersion: String, dropletID: DropletID) {
        self.appVersion = appVersion
        self.notchGeometry = Self.notchedDisplay
        self.surfaceAppearance = .dark
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyKitHarness", isDirectory: true)
            .appendingPathComponent(dropletID.rawValue, isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.containerDirectory = base
    }

    public var didChange: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    /// Swaps the simulated display, so a droplet can be checked on a notchless
    /// screen, or on the camera island, without the Mac in hand.
    public func setGeometry(_ geometry: DropletNotchGeometry) {
        notchGeometry = geometry
        subject.send(())
    }

    /// Swaps the simulated surface appearance.
    public func setAppearance(_ appearance: DropletSurfaceAppearance) {
        surfaceAppearance = appearance
        subject.send(())
    }
}

// MARK: - Log

@MainActor
public final class HarnessLogService: DropletLogService {
    private let recorder: HarnessRecorder

    public init(recorder: HarnessRecorder) { self.recorder = recorder }

    public func log(_ level: DropletLogLevel, _ message: String) {
        recorder.append(HarnessLogLine(date: Date(), level: level, message: message))
    }
}

// MARK: - Install state

@MainActor
public final class HarnessInstallStateService: DropletInstallStateService {
    @Published public private(set) var state: DropletInstallState
    private let subject = CurrentValueSubject<DropletInstallState, Never>(DropletInstallState(isEnabled: true))

    public init() {
        self.state = DropletInstallState(isEnabled: true)
    }

    public var statePublisher: AnyPublisher<DropletInstallState, Never> { subject.eraseToAnyPublisher() }

    /// Simulates the user switching the droplet, or one of its widgets, on and
    /// off.
    public func setState(_ newState: DropletInstallState) {
        state = newState
        subject.send(newState)
    }
}

// MARK: - HUD

@MainActor
public final class HarnessHUDService: DropletHUDService {
    private let recorder: HarnessRecorder

    public init(recorder: HarnessRecorder) { self.recorder = recorder }

    public func present(_ request: DropletHUDRequest) -> Bool {
        guard recorder.grantedCapabilities.contains(.hud) else {
            recorder.record(HarnessEffect(service: "hud", detail: "present \"\(request.id)\" refused: missing hud capability", wasRefused: true))
            return false
        }
        recorder.presentHUD(HarnessHUD(
            id: request.id,
            accessibilityLabel: request.accessibilityLabel,
            priority: request.priority,
            strip: request.makeContent(),
            card: request.makeExpandedContent?(),
            cardHeight: request.expandedContentHeight,
            isExpanded: request.showsExpandedContent
        ), duration: request.duration)
        recorder.record(HarnessEffect(
            service: "hud",
            detail: "present \"\(request.id)\"\(request.showsExpandedContent ? " (card)" : "")"
        ))
        return true
    }

    public func dismiss(id: String) {
        if recorder.currentHUD?.id == id { recorder.currentHUD = nil }
        recorder.record(HarnessEffect(service: "hud", detail: "dismiss \"\(id)\""))
    }

    private lazy var notifications = HarnessNotificationService(recorder: recorder)
}

// The harness carries droplet notifications through its HUD service, the
// way Droppy does (`DropletHost.notifications`, 1.23.0).
extension HarnessHUDService: DropletNotificationHosting {
    public var dropletNotifications: any DropletNotificationService { notifications }
}

// MARK: - Notifications

/// Records a droplet's notifications. Droppy draws them in its own banner
/// stack; the harness has no notch, so it lists each post in the effects log
/// and answers `.shown` at once, which is what a post on an idle notch gets.
@MainActor
public final class HarnessNotificationService: DropletNotificationService {
    private let recorder: HarnessRecorder
    private let subject = PassthroughSubject<DropletNotificationEvent, Never>()
    private var posted: Set<String> = []

    public init(recorder: HarnessRecorder) { self.recorder = recorder }

    @discardableResult
    public func post(_ notification: DropletNotification) -> Bool {
        guard recorder.grantedCapabilities.contains(.notchBanner) else {
            recorder.record(HarnessEffect(
                service: "notifications",
                detail: "post \"\(notification.id)\" refused: missing notch-banner capability",
                wasRefused: true
            ))
            return false
        }
        let actions = notification.actions.map(\.title).joined(separator: ", ")
        recorder.record(HarnessEffect(
            service: "notifications",
            detail: "post \"\(notification.id)\": \(notification.title)"
                + (notification.body.map { " / \($0)" } ?? "")
                + (actions.isEmpty ? "" : " [\(actions)]")
        ))
        posted.insert(notification.id)
        subject.send(.shown(id: notification.id))
        return true
    }

    public func withdraw(id: String) {
        guard posted.remove(id) != nil else { return }
        recorder.record(HarnessEffect(service: "notifications", detail: "withdraw \"\(id)\""))
        subject.send(.dismissed(id: id))
    }

    public func withdrawAll() {
        for id in posted.sorted() { withdraw(id: id) }
    }

    public var events: AnyPublisher<DropletNotificationEvent, Never> { subject.eraseToAnyPublisher() }
}

// MARK: - Shelf

@MainActor
public final class HarnessShelfService: DropletShelfService {
    private let recorder: HarnessRecorder
    private let subject = PassthroughSubject<Void, Never>()
    /// Fires when the droplet asks the host to re-measure a widget.
    public let layoutInvalidated = PassthroughSubject<ShelfWidgetID, Never>()

    public init(recorder: HarnessRecorder) { self.recorder = recorder }

    public var isExpanded: Bool { recorder.isShelfExpanded }
    public var soloWidgetID: ShelfWidgetID? { recorder.soloWidgetID }

    public func open(revealing widgetID: ShelfWidgetID?) -> Bool {
        guard recorder.grantedCapabilities.contains(.shelfWrite) else {
            recorder.record(HarnessEffect(service: "shelf", detail: "open refused: missing shelf-write capability", wasRefused: true))
            return false
        }
        if let widgetID, !recorder.providedWidgetIDs.contains(widgetID) {
            recorder.record(HarnessEffect(
                service: "shelf",
                detail: "open refused: widget \(widgetID.rawValue) is not declared",
                wasRefused: true
            ))
            return false
        }
        recorder.isShelfExpanded = true
        recorder.soloWidgetID = widgetID
        recorder.record(HarnessEffect(service: "shelf", detail: "open revealing \(widgetID?.rawValue ?? "nothing")"))
        subject.send(())
        return true
    }

    public func close() {
        guard recorder.grantedCapabilities.contains(.shelfWrite) else {
            recorder.record(HarnessEffect(service: "shelf", detail: "close refused: missing shelf-write capability", wasRefused: true))
            return
        }
        recorder.isShelfExpanded = false
        recorder.soloWidgetID = nil
        recorder.record(HarnessEffect(service: "shelf", detail: "close"))
        subject.send(())
    }

    @discardableResult
    public func requestKeyboardFocus() -> Bool {
        guard recorder.grantedCapabilities.contains(.shelfWrite) else {
            recorder.record(HarnessEffect(service: "shelf", detail: "request keyboard focus refused: missing shelf-write capability", wasRefused: true))
            return false
        }
        guard recorder.isShelfExpanded else {
            recorder.record(HarnessEffect(service: "shelf", detail: "request keyboard focus refused: shelf is closed", wasRefused: true))
            return false
        }
        // Droppy grants the request for a widget that is really on the
        // expanded shelf. The harness knows the solo surface it opened; with
        // none, the user's pinned row is not modelled here, so any declared
        // keyboard-focusable widget stands in for it, the way the real shelf
        // would show one the user pinned.
        let candidate = recorder.soloWidgetID
            ?? recorder.keyboardFocusableWidgetIDs.sorted { $0.rawValue < $1.rawValue }.first
        guard let widgetID = candidate else {
            recorder.record(HarnessEffect(service: "shelf", detail: "request keyboard focus refused: no widget declares ShelfWidgetFocusPolicy.keyboardFocusable", wasRefused: true))
            return false
        }
        guard recorder.keyboardFocusableWidgetIDs.contains(widgetID) else {
            recorder.record(HarnessEffect(service: "shelf", detail: "request keyboard focus refused: widget \(widgetID.rawValue) is not keyboard-focusable", wasRefused: true))
            return false
        }
        recorder.record(HarnessEffect(service: "shelf", detail: "request keyboard focus \(widgetID.rawValue)"))
        return true
    }

    public func invalidateLayout(for widgetID: ShelfWidgetID) {
        guard recorder.providedWidgetIDs.contains(widgetID) else {
            recorder.record(HarnessEffect(
                service: "shelf",
                detail: "invalidateLayout refused: widget \(widgetID.rawValue) is not declared",
                wasRefused: true
            ))
            return
        }
        recorder.record(HarnessEffect(service: "shelf", detail: "invalidateLayout \(widgetID.rawValue)"))
        layoutInvalidated.send(widgetID)
    }

    public var didChange: AnyPublisher<Void, Never> {
        subject.merge(with: recorder.shelfDidChange).eraseToAnyPublisher()
    }

    @discardableResult
    public func setHoldsOpen(_ holdsOpen: Bool) -> Bool {
        guard recorder.grantedCapabilities.contains(.shelfWrite) else {
            recorder.record(HarnessEffect(service: "shelf", detail: "hold open refused: missing shelf-write capability", wasRefused: true))
            return false
        }
        guard holdsOpen != recorder.isShelfHeldOpen else { return true }
        recorder.isShelfHeldOpen = holdsOpen
        recorder.record(HarnessEffect(service: "shelf", detail: holdsOpen ? "hold open" : "release hold"))
        return true
    }

    public var holdsOpen: Bool { recorder.isShelfHeldOpen }
}

// MARK: - Live activity

@MainActor
public final class HarnessLiveActivityService: DropletLiveActivityService {
    private let recorder: HarnessRecorder
    private let subject = CurrentValueSubject<DropletLiveActivitySeat, Never>(.none(.idle))

    public init(recorder: HarnessRecorder) { self.recorder = recorder }

    public var seat: DropletLiveActivitySeat { recorder.liveActivitySeat }

    public func yield(reason: DropletLiveActivityYieldReason) {
        setSeat(.none(reason))
        recorder.record(HarnessEffect(service: "liveActivity", detail: "yield \(reason.rawValue)"))
    }

    public var seatDidChange: AnyPublisher<DropletLiveActivitySeat, Never> { subject.eraseToAnyPublisher() }

    /// Simulates the host awarding or withdrawing the seat.
    public func setSeat(_ seat: DropletLiveActivitySeat) {
        recorder.liveActivitySeat = seat
        subject.send(seat)
    }
}

// MARK: - Notch surface

@MainActor
public final class HarnessNotchSurfaceService: DropletNotchSurfaceService {
    private let recorder: HarnessRecorder
    private let subject = PassthroughSubject<Void, Never>()
    private let dropletID: DropletID
    /// The droplet observing expanded-surface teardown, if it conforms.
    public weak var delegate: AnyObject?

    public init(recorder: HarnessRecorder, dropletID: DropletID) {
        self.recorder = recorder
        self.dropletID = dropletID
    }

    public func presentExpandedSurface(
        _ request: ExpandedSurfacePresentationRequest
    ) -> ExpandedSurfacePresentation? {
        guard recorder.grantedCapabilities.contains(.expandedSurface) else {
            recorder.record(HarnessEffect(service: "notchSurface", detail: "present \"\(request.surfaceID.rawValue)\" refused: missing expanded-surface capability", wasRefused: true))
            return nil
        }
        guard recorder.providedExpandedSurfaceIDs.contains(request.surfaceID) else {
            recorder.record(HarnessEffect(
                service: "notchSurface",
                detail: "present \"\(request.surfaceID.rawValue)\" refused: surface is not declared",
                wasRefused: true
            ))
            return nil
        }
        let presentation = ExpandedSurfacePresentation(
            surfaceID: request.surfaceID,
            dropletID: dropletID,
            displayID: request.displayID ?? 1
        )
        recorder.expandedPresentation = presentation
        recorder.record(HarnessEffect(service: "notchSurface", detail: "present \"\(request.surfaceID.rawValue)\""))
        subject.send(())
        return presentation
    }

    public func dismissExpandedSurface(_ id: ExpandedSurfaceID) {
        guard let presentation = recorder.expandedPresentation, presentation.surfaceID == id else { return }
        recorder.expandedPresentation = nil
        recorder.record(HarnessEffect(service: "notchSurface", detail: "dismiss \"\(id.rawValue)\""))
        subject.send(())
        if let observer = delegate as? any ExpandedSurfaceProviding {
            observer.expandedSurfaceDidDismiss(id, presentation: presentation, reason: .dropletRequested)
        }
    }

    public var expandedState: DropletExpandedShelfState {
        DropletExpandedShelfState(current: recorder.expandedPresentation, isTransitioning: false)
    }

    public var didChange: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }
}

// MARK: - Shortcuts

@MainActor
public final class HarnessShortcutsService: DropletShortcutsService {
    private let recorder: HarnessRecorder

    public init(recorder: HarnessRecorder) { self.recorder = recorder }

    public func register(
        id: String,
        title: String,
        defaultShortcut: DropletKeyboardShortcut?,
        handler: @escaping @MainActor () -> Void
    ) {
        guard recorder.grantedCapabilities.contains(.globalShortcuts) else {
            recorder.record(HarnessEffect(service: "shortcuts", detail: "register \"\(id)\" refused: missing global-shortcuts capability", wasRefused: true))
            return
        }
        recorder.shortcuts.removeAll { $0.id == id }
        recorder.shortcuts.append(HarnessShortcut(id: id, title: title, shortcut: defaultShortcut, handler: handler))
        recorder.record(HarnessEffect(service: "shortcuts", detail: "register \"\(id)\""))
    }

    public func unregister(id: String) {
        recorder.shortcuts.removeAll { $0.id == id }
        recorder.record(HarnessEffect(service: "shortcuts", detail: "unregister \"\(id)\""))
    }

    public func currentShortcut(id: String) -> DropletKeyboardShortcut? {
        recorder.shortcuts.first { $0.id == id }?.shortcut
    }
}

// MARK: - Workspace

@MainActor
public final class HarnessWorkspaceService: DropletWorkspaceService {
    private let recorder: HarnessRecorder

    public init(recorder: HarnessRecorder) { self.recorder = recorder }

    public func open(_ url: URL) -> Bool {
        // Recorded, never opened. A droplet under test should not be able to
        // launch applications on the developer's machine.
        let scheme = url.scheme?.lowercased() ?? ""
        guard ["http", "https", "mailto", "file"].contains(scheme) else {
            recorder.record(HarnessEffect(
                service: "workspace",
                detail: "open refused: unsupported \(scheme) URL",
                wasRefused: true
            ))
            return false
        }
        recorder.record(HarnessEffect(service: "workspace", detail: "open \(url.absoluteString)"))
        return true
    }

    public func revealInFinder(_ url: URL) {
        recorder.record(HarnessEffect(service: "workspace", detail: "reveal \(url.path)"))
    }

    public func copyToPasteboard(_ text: String) -> Bool {
        guard recorder.grantedCapabilities.contains(.clipboardWrite) else {
            recorder.record(HarnessEffect(service: "workspace", detail: "copy refused: missing clipboard-write capability", wasRefused: true))
            return false
        }
        let preview = text.count > 40 ? String(text.prefix(40)) + "…" : text
        recorder.record(HarnessEffect(service: "workspace", detail: "copy \"\(preview)\""))
        return true
    }

    @discardableResult
    public func openSettings() -> Bool {
        // The harness's own Settings pane page stands in for the droplet's
        // page in Droppy's Settings window.
        guard recorder.providesSettingsPane else {
            recorder.record(HarnessEffect(service: "workspace", detail: "open settings refused: no settings pane", wasRefused: true))
            return false
        }
        recorder.settingsSubpageStack.removeAll()
        recorder.record(HarnessEffect(service: "workspace", detail: "open settings"))
        recorder.settingsOpenRequests += 1
        return true
    }

    @discardableResult
    public func openSettingsPage(_ id: String, title: String) -> Bool {
        guard recorder.providesSettingsPages else {
            recorder.record(HarnessEffect(
                service: "workspace",
                detail: "openSettingsPage \"\(id)\" refused: droplet does not conform to SettingsPagesProviding",
                wasRefused: true
            ))
            return false
        }
        recorder.settingsSubpageStack.append(HarnessSettingsSubpage(id: id, title: title))
        recorder.record(HarnessEffect(service: "workspace", detail: "openSettingsPage \"\(id)\" (\(title))"))
        recorder.settingsOpenRequests += 1
        return true
    }

    @discardableResult
    public func openShortcuts() -> Bool {
        recorder.record(HarnessEffect(service: "workspace", detail: "openShortcuts"))
        recorder.shortcutsOpenRequests += 1
        return true
    }

    @discardableResult
    public func goBackInSettings() -> Bool {
        guard !recorder.settingsSubpageStack.isEmpty else {
            recorder.record(HarnessEffect(
                service: "workspace",
                detail: "goBackInSettings refused: already on root settings pane",
                wasRefused: true
            ))
            return false
        }
        let popped = recorder.settingsSubpageStack.removeLast()
        recorder.record(HarnessEffect(service: "workspace", detail: "goBackInSettings (left \"\(popped.id)\")"))
        return true
    }

    /// Simulated desktop backdrop service carried on workspace, matching Droppy
    /// (`DropletHost.desktopBackdrop`, 1.33.0).
    public private(set) lazy var desktopBackdrop = HarnessDesktopBackdropService(recorder: recorder)

    /// Simulated host AI service carried on workspace, matching Droppy
    /// (`DropletHost.ai`, 1.34.0).
    public private(set) lazy var ai = HarnessAIService(recorder: recorder)

    /// Simulated Command Center service carried on workspace, matching Droppy
    /// (`DropletHost.commandCenter`, 1.35.0).
    public private(set) lazy var commandCenter = HarnessCommandCenterService(recorder: recorder)

    /// Simulated Thunderstorm service carried on workspace, matching Droppy
    /// (`DropletHost.thunderstorm`, 1.35.0).
    public private(set) lazy var thunderstorm = HarnessThunderstormService(recorder: recorder)
}

extension HarnessWorkspaceService: DropletDesktopBackdropHosting {
    public var dropletDesktopBackdrop: any DropletDesktopBackdropService { desktopBackdrop }
}

extension HarnessWorkspaceService: DropletAIHosting {
    public var dropletAI: any DropletAIService { ai }
}

extension HarnessWorkspaceService: DropletCommandCenterHosting {
    public var dropletCommandCenter: any DropletCommandCenterService { commandCenter }
}

extension HarnessWorkspaceService: DropletThunderstormHosting {
    public var dropletThunderstorm: any DropletThunderstormService { thunderstorm }
}

// MARK: - Command Center (1.35.0)

/// In-memory Command Center host service for testing `CommandCenterTileProviding`
/// droplets inside `DroppyKitHarness` (1.35.0).
@MainActor
public final class HarnessCommandCenterService: DropletCommandCenterService {
    private let recorder: HarnessRecorder
    private let subject = PassthroughSubject<Void, Never>()

    public private(set) var isPanelOpen: Bool = true
    public private(set) var reloadCount: Int = 0
    public private(set) var liveStatusInvalidationCount: Int = 0
    public private(set) var lastDetailTileID: DropletCommandCenterTileID?

    public var isSupportedByHost: Bool { true }
    public var didChange: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    public init(recorder: HarnessRecorder) {
        self.recorder = recorder
    }

    public func openPanel() {
        guard recorder.grantedCapabilities.contains(.commandCenter) else {
            recorder.record(HarnessEffect(
                service: "commandCenter",
                detail: "openPanel refused: missing command-center capability",
                wasRefused: true
            ))
            return
        }
        isPanelOpen = true
        recorder.record(HarnessEffect(service: "commandCenter", detail: "openPanel"))
        recorder.commandCenterOpenRequests += 1
        subject.send(())
    }

    public func dismissPanel() {
        guard recorder.grantedCapabilities.contains(.commandCenter) else {
            recorder.record(HarnessEffect(
                service: "commandCenter",
                detail: "dismissPanel refused: missing command-center capability",
                wasRefused: true
            ))
            return
        }
        isPanelOpen = false
        recorder.commandCenterDetailRequestTileID = nil
        recorder.record(HarnessEffect(service: "commandCenter", detail: "dismissPanel"))
        subject.send(())
    }

    public func reloadTiles() {
        guard recorder.grantedCapabilities.contains(.commandCenter) else {
            recorder.record(HarnessEffect(
                service: "commandCenter",
                detail: "reloadTiles refused: missing command-center capability",
                wasRefused: true
            ))
            return
        }
        reloadCount += 1
        recorder.record(HarnessEffect(service: "commandCenter", detail: "reloadTiles (#\(reloadCount))"))
        subject.send(())
    }

    public func openDetail(for tileID: DropletCommandCenterTileID) {
        guard recorder.grantedCapabilities.contains(.commandCenter) else {
            recorder.record(HarnessEffect(
                service: "commandCenter",
                detail: "openDetail(\(tileID.rawValue)) refused: missing command-center capability",
                wasRefused: true
            ))
            return
        }
        isPanelOpen = true
        lastDetailTileID = tileID
        recorder.commandCenterDetailRequestTileID = tileID
        recorder.commandCenterOpenRequests += 1
        recorder.record(HarnessEffect(service: "commandCenter", detail: "openDetail(\(tileID.rawValue))"))
        subject.send(())
    }

    public func invalidateLiveStatus() {
        guard recorder.grantedCapabilities.contains(.commandCenter) else {
            recorder.record(HarnessEffect(
                service: "commandCenter",
                detail: "invalidateLiveStatus refused: missing command-center capability",
                wasRefused: true
            ))
            return
        }
        liveStatusInvalidationCount += 1
        recorder.record(HarnessEffect(service: "commandCenter", detail: "invalidateLiveStatus (#\(liveStatusInvalidationCount))"))
        subject.send(())
    }

    /// Simulates the user opening or closing Command Center from the harness UI.
    public func setPanelOpen(_ open: Bool) {
        isPanelOpen = open
        subject.send(())
    }
}

// MARK: - Thunderstorm (1.35.0)

/// In-memory Thunderstorm host service for testing `ThunderstormProviding`
/// droplets inside `DroppyKitHarness` (1.35.0).
@MainActor
public final class HarnessThunderstormService: DropletThunderstormService {
    private let recorder: HarnessRecorder
    private let subject = PassthroughSubject<Void, Never>()

    public private(set) var isOpen: Bool = true
    public private(set) var currentQuery: String = ""
    public private(set) var currentScope: String?
    public private(set) var statusMessage: String?
    public private(set) var invalidationCount: Int = 0

    public var isSupportedByHost: Bool { true }
    public var didChange: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    public init(recorder: HarnessRecorder) {
        self.recorder = recorder
    }

    @discardableResult
    public func open(query: String?, scope: String?) -> Bool {
        guard recorder.grantedCapabilities.contains(.thunderstorm) else {
            recorder.record(HarnessEffect(
                service: "thunderstorm",
                detail: "open refused: missing thunderstorm capability",
                wasRefused: true
            ))
            return false
        }
        isOpen = true
        if let query { currentQuery = query }
        currentScope = scope
        let scopeNote = scope.map { " scope=\($0)" } ?? ""
        recorder.record(HarnessEffect(
            service: "thunderstorm",
            detail: "open query=\"\(query ?? "")\"\(scopeNote)"
        ))
        recorder.thunderstormOpenRequests += 1
        subject.send(())
        return true
    }

    public func dismiss() {
        guard recorder.grantedCapabilities.contains(.thunderstorm) else {
            recorder.record(HarnessEffect(
                service: "thunderstorm",
                detail: "dismiss refused: missing thunderstorm capability",
                wasRefused: true
            ))
            return
        }
        isOpen = false
        recorder.record(HarnessEffect(service: "thunderstorm", detail: "dismiss"))
        subject.send(())
    }

    public func invalidateResults() {
        guard recorder.grantedCapabilities.contains(.thunderstorm) else {
            recorder.record(HarnessEffect(
                service: "thunderstorm",
                detail: "invalidateResults refused: missing thunderstorm capability",
                wasRefused: true
            ))
            return
        }
        invalidationCount += 1
        recorder.record(HarnessEffect(service: "thunderstorm", detail: "invalidateResults (#\(invalidationCount))"))
        subject.send(())
    }

    public func presentStatus(_ message: String) {
        guard recorder.grantedCapabilities.contains(.thunderstorm) else {
            recorder.record(HarnessEffect(
                service: "thunderstorm",
                detail: "presentStatus refused: missing thunderstorm capability",
                wasRefused: true
            ))
            return
        }
        statusMessage = message
        recorder.record(HarnessEffect(service: "thunderstorm", detail: "presentStatus \"\(message)\""))
        subject.send(())
    }

    /// Simulates the user opening or dismissing Thunderstorm from the harness UI.
    public func setOpen(_ open: Bool) {
        isOpen = open
        subject.send(())
    }

    /// Updates the harness simulator's active query and scope.
    public func setQuery(_ query: String, scope: String?) {
        currentQuery = query
        currentScope = scope
        subject.send(())
    }
}

// MARK: - Desktop backdrop

/// In-memory desktop backdrop service for testing live wallpaper droplets in
/// `DroppyKitHarness` without touching real macOS desktop windows or
/// wallpapers (1.33.0).
@MainActor
public final class HarnessDesktopBackdropService: DropletDesktopBackdropService {
    /// Default primary display simulated by the harness.
    public static let defaultMainDisplay = DropletDesktopDisplay(
        id: 1,
        name: "Built-in Retina Display",
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 74, width: 1512, height: 871),
        backingScaleFactor: 2.0,
        isMain: true
    )

    private let recorder: HarnessRecorder
    private let subject = PassthroughSubject<DropletDesktopBackdropState, Never>()

    private var simulatedDisplays: [DropletDesktopDisplay]
    private var simulatedIsOwner: Bool
    private var simulatedGlobalPauseReasons: Set<DropletDesktopBackdropPauseReason> = []
    private var simulatedDisplayPauseReasons: [UInt32: Set<DropletDesktopBackdropPauseReason>] = [:]
    private var simulatedFrameRateCap: Int = 30
    private var provider: (@MainActor @Sendable (DropletDesktopDisplay) -> DropletDesktopBackdropContent?)?

    /// Content currently mounted per display ID in the harness simulation.
    public private(set) var activeContentByDisplay: [UInt32: DropletDesktopBackdropContent] = [:]
    /// Last poster URL synced per display ID in the harness simulation.
    public private(set) var syncedPosterURLByDisplay: [UInt32: URL] = [:]
    /// Number of accepted `requestReload(on:)` calls recorded so far.
    public private(set) var reloadCount: Int = 0
    /// Whether a provider closure is currently registered.
    public var hasProvider: Bool { provider != nil }

    public init(
        recorder: HarnessRecorder,
        displays: [DropletDesktopDisplay] = [HarnessDesktopBackdropService.defaultMainDisplay],
        isOwner: Bool = true,
        frameRateCap: Int = 30
    ) {
        self.recorder = recorder
        self.simulatedDisplays = displays
        self.simulatedIsOwner = isOwner
        self.simulatedFrameRateCap = max(1, frameRateCap)
    }

    public var displays: [DropletDesktopDisplay] { simulatedDisplays }

    public var state: DropletDesktopBackdropState {
        let activeIDs = Set(activeContentByDisplay.keys)
        var reasonsByDisplay: [UInt32: Set<DropletDesktopBackdropPauseReason>] = [:]
        var pausedIDs: Set<UInt32> = []
        for display in simulatedDisplays {
            let combined = simulatedGlobalPauseReasons.union(simulatedDisplayPauseReasons[display.id] ?? [])
            if !combined.isEmpty {
                reasonsByDisplay[display.id] = combined
                if activeIDs.contains(display.id) {
                    pausedIDs.insert(display.id)
                }
            }
        }
        return DropletDesktopBackdropState(
            isOwner: simulatedIsOwner,
            activeDisplayIDs: activeIDs,
            pausedDisplayIDs: pausedIDs,
            globalPauseReasons: simulatedGlobalPauseReasons,
            pauseReasonsByDisplay: reasonsByDisplay,
            frameRateCap: simulatedFrameRateCap,
            displays: simulatedDisplays
        )
    }

    public var stateDidChange: AnyPublisher<DropletDesktopBackdropState, Never> {
        subject.eraseToAnyPublisher()
    }

    @discardableResult
    public func set(_ content: DropletDesktopBackdropContent, on target: DropletDesktopBackdropTarget) -> Bool {
        guard recorder.grantedCapabilities.contains(.desktopBackdrop) else {
            recorder.record(HarnessEffect(
                service: "desktopBackdrop",
                detail: "set \(Self.describe(content)) on \(Self.describe(target)) refused: missing desktop-backdrop capability",
                wasRefused: true
            ))
            return false
        }
        guard simulatedIsOwner else {
            recorder.record(HarnessEffect(
                service: "desktopBackdrop",
                detail: "set \(Self.describe(content)) on \(Self.describe(target)) refused: droplet is not the selected wallpaper owner",
                wasRefused: true
            ))
            return false
        }
        if case .video(let video) = content, !video.url.isFileURL {
            recorder.record(HarnessEffect(
                service: "desktopBackdrop",
                detail: "set video refused: URL must be a local file URL",
                wasRefused: true
            ))
            return false
        }
        let matching = targetDisplays(for: target)
        guard !matching.isEmpty else {
            recorder.record(HarnessEffect(
                service: "desktopBackdrop",
                detail: "set \(Self.describe(content)) on \(Self.describe(target)) refused: no matching display",
                wasRefused: true
            ))
            return false
        }
        for display in matching {
            activeContentByDisplay[display.id] = content
            if let posterURL = Self.posterURL(of: content), posterURL.isFileURL {
                syncedPosterURLByDisplay[display.id] = posterURL
            }
        }
        recorder.record(HarnessEffect(
            service: "desktopBackdrop",
            detail: "set \(Self.describe(content)) on \(Self.describe(target))"
        ))
        publishState()
        return true
    }

    public func clear(on target: DropletDesktopBackdropTarget) {
        let matching = targetDisplays(for: target)
        for display in matching {
            activeContentByDisplay.removeValue(forKey: display.id)
        }
        recorder.record(HarnessEffect(
            service: "desktopBackdrop",
            detail: "clear on \(Self.describe(target))"
        ))
        publishState()
    }

    public func registerProvider(
        _ provider: (@MainActor @Sendable (DropletDesktopDisplay) -> DropletDesktopBackdropContent?)?
    ) {
        guard recorder.grantedCapabilities.contains(.desktopBackdrop) || provider == nil else {
            recorder.record(HarnessEffect(
                service: "desktopBackdrop",
                detail: "registerProvider refused: missing desktop-backdrop capability",
                wasRefused: true
            ))
            return
        }
        self.provider = provider
        recorder.record(HarnessEffect(
            service: "desktopBackdrop",
            detail: provider == nil ? "unregisterProvider" : "registerProvider"
        ))
        if provider != nil, simulatedIsOwner {
            applyProvider(to: simulatedDisplays)
            publishState()
        }
    }

    @discardableResult
    public func requestReload(on target: DropletDesktopBackdropTarget) -> Bool {
        guard recorder.grantedCapabilities.contains(.desktopBackdrop) else {
            recorder.record(HarnessEffect(
                service: "desktopBackdrop",
                detail: "requestReload on \(Self.describe(target)) refused: missing desktop-backdrop capability",
                wasRefused: true
            ))
            return false
        }
        guard simulatedIsOwner else {
            recorder.record(HarnessEffect(
                service: "desktopBackdrop",
                detail: "requestReload on \(Self.describe(target)) refused: droplet is not the selected wallpaper owner",
                wasRefused: true
            ))
            return false
        }
        guard provider != nil else {
            recorder.record(HarnessEffect(
                service: "desktopBackdrop",
                detail: "requestReload on \(Self.describe(target)) refused: no provider registered",
                wasRefused: true
            ))
            return false
        }
        let matching = targetDisplays(for: target)
        guard !matching.isEmpty else {
            recorder.record(HarnessEffect(
                service: "desktopBackdrop",
                detail: "requestReload on \(Self.describe(target)) refused: no matching display",
                wasRefused: true
            ))
            return false
        }
        reloadCount += 1
        applyProvider(to: matching)
        recorder.record(HarnessEffect(
            service: "desktopBackdrop",
            detail: "requestReload on \(Self.describe(target))"
        ))
        publishState()
        return true
    }

    // MARK: - Harness simulation controls

    /// Updates the simulated display list, pruning disconnected displays and
    /// querying the provider for newly connected ones.
    public func setDisplays(_ displays: [DropletDesktopDisplay]) {
        simulatedDisplays = displays
        let validIDs = Set(displays.map(\.id))
        activeContentByDisplay = activeContentByDisplay.filter { validIDs.contains($0.key) }
        simulatedDisplayPauseReasons = simulatedDisplayPauseReasons.filter { validIDs.contains($0.key) }
        if simulatedIsOwner, provider != nil {
            applyProvider(to: displays)
        }
        publishState()
    }

    /// Simulates the user switching desktop wallpaper ownership in Droppy Settings.
    public func setIsOwner(_ isOwner: Bool) {
        guard simulatedIsOwner != isOwner else { return }
        simulatedIsOwner = isOwner
        if !isOwner {
            activeContentByDisplay.removeAll()
        } else if provider != nil {
            applyProvider(to: simulatedDisplays)
        }
        publishState()
    }

    /// Simulates machine-wide pause reasons (screen lock, battery, thermal, etc.).
    public func setGlobalPauseReasons(_ reasons: Set<DropletDesktopBackdropPauseReason>) {
        guard simulatedGlobalPauseReasons != reasons else { return }
        simulatedGlobalPauseReasons = reasons
        publishState()
    }

    /// Simulates per-display pause reasons (occlusion, full-screen app).
    public func setPauseReasons(_ reasons: Set<DropletDesktopBackdropPauseReason>, forDisplay displayID: UInt32) {
        let normalized = reasons.isEmpty ? nil : reasons
        guard simulatedDisplayPauseReasons[displayID] != normalized else { return }
        simulatedDisplayPauseReasons[displayID] = normalized
        publishState()
    }

    /// Simulates the user changing the frame rate cap in Droppy Settings.
    public func setFrameRateCap(_ fps: Int) {
        let clamped = max(1, fps)
        guard simulatedFrameRateCap != clamped else { return }
        simulatedFrameRateCap = clamped
        publishState()
    }

    /// Builds a live ``DropletDesktopBackdropContext`` for a simulated display,
    /// useful for previewing `.view(...)` content inside a harness test.
    public func context(forDisplay displayID: UInt32) -> DropletDesktopBackdropContext? {
        guard let display = simulatedDisplays.first(where: { $0.id == displayID }) else { return nil }
        let reasons = simulatedGlobalPauseReasons.union(simulatedDisplayPauseReasons[displayID] ?? [])
        return DropletDesktopBackdropContext(
            display: display,
            isPaused: !reasons.isEmpty,
            pauseReasons: reasons,
            frameRateCap: simulatedFrameRateCap
        )
    }

    private func targetDisplays(for target: DropletDesktopBackdropTarget) -> [DropletDesktopDisplay] {
        switch target {
        case .all:
            return simulatedDisplays
        case .main:
            if let main = simulatedDisplays.first(where: \.isMain) {
                return [main]
            }
            return simulatedDisplays.first.map { [$0] } ?? []
        case .display(let id):
            return simulatedDisplays.filter { $0.id == id }
        @unknown default:
            return simulatedDisplays
        }
    }

    private func applyProvider(to displays: [DropletDesktopDisplay]) {
        guard let provider else { return }
        for display in displays {
            if let content = provider(display) {
                if case .video(let video) = content, !video.url.isFileURL {
                    continue
                }
                activeContentByDisplay[display.id] = content
                if let posterURL = Self.posterURL(of: content), posterURL.isFileURL {
                    syncedPosterURLByDisplay[display.id] = posterURL
                }
            } else {
                activeContentByDisplay.removeValue(forKey: display.id)
            }
        }
    }

    private func publishState() {
        subject.send(state)
    }

    private static func posterURL(of content: DropletDesktopBackdropContent) -> URL? {
        switch content {
        case .video(let video):
            return video.posterURL
        case .view(_, _, let posterURL, _):
            return posterURL
        @unknown default:
            return nil
        }
    }

    private static func describe(_ target: DropletDesktopBackdropTarget) -> String {
        switch target {
        case .all: return "all"
        case .main: return "main"
        case .display(let id): return "display(\(id))"
        @unknown default: return "unknown"
        }
    }

    private static func describe(_ content: DropletDesktopBackdropContent) -> String {
        switch content {
        case .video(let video):
            return "video(\(video.url.lastPathComponent), \(video.scaling.rawValue), \(video.playbackRate)x)"
        case .view(let id, let isTransparent, _, _):
            return "view(\(id)\(isTransparent ? ", transparent" : ""))"
        @unknown default:
            return "unknown"
        }
    }
}

// MARK: - AI

/// In-memory host AI service for testing droplets that use `host.ai` in
/// `DroppyKitHarness` without touching real network providers or CLI tools
/// (1.34.0).
@MainActor
public final class HarnessAIService: DropletAIService {
    /// Default on-device model simulated by the harness.
    public static let defaultModel = DropletAIModel(
        id: "apple/on-device",
        name: "Apple Intelligence",
        providerID: "apple",
        providerName: "On this Mac",
        isLocal: true,
        isSubscriptionTool: false,
        detail: "Simulated harness model",
        reasoningEfforts: [],
        supportsFastMode: false
    )

    private let recorder: HarnessRecorder
    private let subject = PassthroughSubject<DropletAIState, Never>()

    private var simulatedIsEnabled: Bool
    private var simulatedIsDiscoveringTools: Bool = false
    private var simulatedStatusMessage: String?
    private var simulatedModels: [DropletAIModel]
    private var simulatedDefaultModelID: String?
    private var simulatedQuickModelID: String?

    /// Optional custom stream responder for harness tests.
    public var streamHandler: (@MainActor @Sendable (DropletAIRequest) -> AsyncThrowingStream<String, Error>)?
    /// Requests accepted by `stream(_:)`, in call order.
    public private(set) var recordedRequests: [DropletAIRequest] = []
    /// Number of accepted `refresh()` calls.
    public private(set) var refreshCount: Int = 0
    /// Number of accepted `openSettings()` calls.
    public private(set) var openSettingsCount: Int = 0

    public init(
        recorder: HarnessRecorder,
        isEnabled: Bool = true,
        models: [DropletAIModel] = [HarnessAIService.defaultModel],
        defaultModelID: String? = HarnessAIService.defaultModel.id,
        quickModelID: String? = HarnessAIService.defaultModel.id
    ) {
        self.recorder = recorder
        self.simulatedIsEnabled = isEnabled
        self.simulatedModels = models
        self.simulatedDefaultModelID = defaultModelID
        self.simulatedQuickModelID = quickModelID
    }

    public var state: DropletAIState {
        guard recorder.grantedCapabilities.contains(.ai) else {
            return DropletAIState(
                isSupportedByHost: true,
                isEnabled: false,
                isDiscoveringTools: false,
                statusMessage: "This droplet does not have the ai capability."
            )
        }
        guard simulatedIsEnabled else {
            return DropletAIState(
                isSupportedByHost: true,
                isEnabled: false,
                isDiscoveringTools: false,
                statusMessage: simulatedStatusMessage ?? "AI is off in Settings."
            )
        }
        return DropletAIState(
            isSupportedByHost: true,
            isEnabled: true,
            isDiscoveringTools: simulatedIsDiscoveringTools,
            statusMessage: simulatedStatusMessage,
            models: simulatedModels,
            defaultModelID: simulatedDefaultModelID ?? simulatedModels.first?.id,
            quickModelID: simulatedQuickModelID ?? simulatedDefaultModelID ?? simulatedModels.first?.id
        )
    }

    public var stateDidChange: AnyPublisher<DropletAIState, Never> {
        subject.eraseToAnyPublisher()
    }

    public func refresh() {
        guard recorder.grantedCapabilities.contains(.ai) else {
            recorder.record(HarnessEffect(
                service: "ai",
                detail: "refresh refused: missing ai capability",
                wasRefused: true
            ))
            return
        }
        refreshCount += 1
        recorder.record(HarnessEffect(service: "ai", detail: "refresh"))
        publishState()
    }

    public func stream(_ request: DropletAIRequest) -> AsyncThrowingStream<String, Error> {
        guard recorder.grantedCapabilities.contains(.ai) else {
            recorder.record(HarnessEffect(
                service: "ai",
                detail: "stream refused: missing ai capability",
                wasRefused: true
            ))
            return AsyncThrowingStream { continuation in
                continuation.finish(
                    throwing: DropletAIError.unavailable("Missing ai capability.")
                )
            }
        }
        guard simulatedIsEnabled else {
            recorder.record(HarnessEffect(
                service: "ai",
                detail: "stream refused: AI is disabled",
                wasRefused: true
            ))
            return AsyncThrowingStream { continuation in
                continuation.finish(
                    throwing: DropletAIError.disabled(simulatedStatusMessage ?? "AI is off in Settings.")
                )
            }
        }
        let targetID = resolvedModelID(for: request.modelID)
        guard let targetID, simulatedModels.contains(where: { $0.id == targetID }) else {
            recorder.record(HarnessEffect(
                service: "ai",
                detail: "stream refused: model \(request.modelID ?? "default") unavailable",
                wasRefused: true
            ))
            return AsyncThrowingStream { continuation in
                continuation.finish(
                    throwing: DropletAIError.noModel("No simulated AI model is available.")
                )
            }
        }

        recordedRequests.append(request)
        recorder.record(HarnessEffect(
            service: "ai",
            detail: "stream (\(targetID), \(request.messages.count) message(s))"
        ))

        if let streamHandler {
            return streamHandler(request)
        }
        let lastText = request.messages.last?.text ?? ""
        return AsyncThrowingStream { continuation in
            continuation.yield("Simulated AI response for: \(lastText)")
            continuation.finish()
        }
    }

    @discardableResult
    public func openSettings() -> Bool {
        guard recorder.grantedCapabilities.contains(.ai) else {
            recorder.record(HarnessEffect(
                service: "ai",
                detail: "open settings refused: missing ai capability",
                wasRefused: true
            ))
            return false
        }
        openSettingsCount += 1
        recorder.record(HarnessEffect(service: "ai", detail: "open settings"))
        return true
    }

    // MARK: - Harness simulation controls

    /// Simulates toggling AI on or off in Settings.
    public func setEnabled(_ enabled: Bool, statusMessage: String? = nil) {
        simulatedIsEnabled = enabled
        simulatedStatusMessage = statusMessage
        publishState()
    }

    /// Simulates updating the host's available AI models and default choices.
    public func setModels(
        _ models: [DropletAIModel],
        defaultModelID: String? = nil,
        quickModelID: String? = nil
    ) {
        simulatedModels = models
        simulatedDefaultModelID = defaultModelID ?? models.first?.id
        simulatedQuickModelID = quickModelID ?? simulatedDefaultModelID
        publishState()
    }

    /// Simulates command-line tool discovery state.
    public func setDiscoveringTools(_ discovering: Bool, statusMessage: String? = nil) {
        simulatedIsDiscoveringTools = discovering
        simulatedStatusMessage = statusMessage
        publishState()
    }

    private func resolvedModelID(for requested: String?) -> String? {
        let trimmed = requested?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed == "default" {
            return simulatedDefaultModelID ?? simulatedModels.first?.id
        }
        if trimmed == "quick" {
            return simulatedQuickModelID ?? simulatedDefaultModelID ?? simulatedModels.first?.id
        }
        return trimmed
    }

    private func publishState() {
        subject.send(state)
    }
}

// MARK: - Feedback

@MainActor
public final class HarnessFeedbackService: DropletFeedbackService {
    private let recorder: HarnessRecorder

    public init(recorder: HarnessRecorder) { self.recorder = recorder }

    public func play(_ cue: DropletFeedbackCue) {
        recorder.record(HarnessEffect(service: "feedback", detail: "play \(cue)"))
    }
}

// MARK: - Permissions

@MainActor
public final class HarnessPermissionsService: DropletPermissionsService {
    private let recorder: HarnessRecorder
    /// Statuses the harness reports, editable on the Capabilities page so a
    /// droplet's denied path can be exercised without revoking anything real.
    @Published public var statuses: [DropletPermission: DropletPermissionStatus] = [:]

    public init(recorder: HarnessRecorder) { self.recorder = recorder }

    public func status(for permission: DropletPermission) -> DropletPermissionStatus {
        guard permission.isKnown, recorder.grantedCapabilities.contains(permission) else {
            return .unavailable
        }
        if let explicit = statuses[permission] { return explicit }
        return .granted
    }

    public func request(_ permission: DropletPermission) async -> DropletPermissionStatus {
        guard permission.isKnown, recorder.grantedCapabilities.contains(permission) else {
            recorder.record(HarnessEffect(
                service: "permissions",
                detail: "request \(permission.rawValue) refused: capability is unavailable",
                wasRefused: true
            ))
            return .unavailable
        }
        recorder.record(HarnessEffect(service: "permissions", detail: "request \(permission.rawValue)"))
        let resolved = status(for: permission)
        if resolved == .notDetermined {
            statuses[permission] = .granted
            return .granted
        }
        return resolved
    }

    public func openSystemSettings(for permission: DropletPermission) {
        switch permission {
        case .accessibility, .screenCapture, .microphone, .speechRecognition,
             .camera, .contacts, .calendars, .reminders:
            break
        default:
            recorder.record(HarnessEffect(
                service: "permissions",
                detail: "openSystemSettings \(permission.rawValue) refused: not a system permission",
                wasRefused: true
            ))
            return
        }
        recorder.record(HarnessEffect(service: "permissions", detail: "openSystemSettings \(permission.rawValue)"))
    }
}

// MARK: - Assembly

public extension DropletHost {
    /// Builds a host backed entirely by the harness's in-memory services.
    ///
    /// You do not normally call this: ``DropletHarness`` builds one for you.
    /// It is public so a droplet's own previews can construct a host without
    /// running the whole harness window.
    static func harness(
        dropletID: DropletID,
        recorder: HarnessRecorder,
        appVersion: String = "16.3.0"
    ) -> DropletHost {
        DropletHost(
            grantedCapabilities: recorder.grantedCapabilities,
            preferences: HarnessPreferencesService(dropletID: dropletID, recorder: recorder),
            environment: HarnessEnvironmentService(appVersion: appVersion, dropletID: dropletID),
            log: HarnessLogService(recorder: recorder),
            installState: HarnessInstallStateService(),
            hud: HarnessHUDService(recorder: recorder),
            shelf: HarnessShelfService(recorder: recorder),
            liveActivity: HarnessLiveActivityService(recorder: recorder),
            notchSurface: HarnessNotchSurfaceService(recorder: recorder, dropletID: dropletID),
            shortcuts: HarnessShortcutsService(recorder: recorder),
            workspace: HarnessWorkspaceService(recorder: recorder),
            feedback: HarnessFeedbackService(recorder: recorder),
            permissions: HarnessPermissionsService(recorder: recorder)
        )
    }
}
