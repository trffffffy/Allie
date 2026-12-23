import AppKit
import ApplicationServices
import AVFoundation
import Combine
import Contacts
import CoreGraphics
import CoreLocation
import DroppyKit
import EventKit
import Foundation
import Speech
import SwiftUI

@MainActor
enum AllieDropletHostFactory {
    private static var environments: [String: AllieEnvironmentService] = [:]
    private static var installStates: [String: AllieInstallStateService] = [:]
    private static var liveServices: [String: AllieLiveActivityService] = [:]
    private static var commandCenterServices: [String: AllieCommandCenterService] = [:]

    static func makeHost(dropletID: DropletID, granted: Set<DropletPermission>) -> DropletHost {
        let id = dropletID.rawValue
        let prefs = AlliePreferencesService(dropletID: dropletID)
        let env = AllieEnvironmentService(dropletID: dropletID)
        let log = AllieLogService(dropletID: dropletID)
        let installState = AllieInstallStateService(dropletID: dropletID)
        let hud = AllieHUDService(dropletID: id)
        let shelf = AllieShelfService(dropletID: id)
        let liveActivity = AllieLiveActivityService(dropletID: id)
        environments[id] = env
        installStates[id] = installState
        liveServices[id] = liveActivity
        let commandCenter = AllieCommandCenterService(dropletID: id, granted: granted)
        commandCenterServices[id] = commandCenter
        let notchSurface = AllieNotchSurfaceService(
            dropletID: dropletID,
            granted: granted,
            provider: {
                guard let droplet = ExtensionManager.shared.loadedExtensions[dropletID.rawValue]?.droplet
                        as? any ExpandedSurfaceHosting else { return nil }
                return droplet.expandedSurfaceProvider
            },
            present: { descriptor, provider, request in
                AppDelegate.presentExpandedSurface(dropletID: dropletID, descriptor: descriptor,
                                                    provider: provider, request: request)
            },
            dismiss: { surfaceID in
                AppDelegate.dismissExpandedSurface(dropletID: dropletID, surfaceID: surfaceID)
            },
            state: { AppDelegate.expandedSurfaceState() }
        )
        let shortcuts = AllieShortcutsService(dropletID: id,
                                              isAuthorized: granted.contains(.globalShortcuts))
        let workspace = AllieWorkspaceService(
            dropletID: id,
            commandCenter: commandCenter,
            aiIsAuthorized: granted.contains(.ai)
        )
        let feedback = AllieFeedbackService()
        let permissions = AlliePermissionsService(declaredCapabilities: granted)
        let launcher = AllieLauncherService(dropletID: id, granted: granted)
        return DropletHost(
            grantedCapabilities: granted,
            preferences: prefs,
            environment: env,
            log: log,
            installState: installState,
            hud: hud,
            shelf: shelf,
            liveActivity: liveActivity,
            notchSurface: notchSurface,
            shortcuts: shortcuts,
            workspace: workspace,
            feedback: feedback,
            permissions: permissions,
            launcher: launcher
        )
    }

    /// Subscribes to the per-droplet host capabilities once activation succeeded.
    static func didActivate(dropletID: String, droplet: any Droplet) {
        if let provider = droplet as? any LiveActivityProviding {
            AllieLiveActivityManager.shared.register(dropletID: dropletID, provider: provider,
                                                     service: liveServices[dropletID])
        }
        if let provider = droplet as? any LockScreenStatusProviding {
            AllieLockScreenStatusManager.shared.register(dropletID: dropletID, provider: provider)
        }
        if droplet is any CommandCenterTileProviding || droplet is any MenuBarExtraProviding {
            AllieCommandCenterManager.shared.refresh()
        }
        AllieLauncherService.notifyCatalogChanged()
        AllieMCPToolRegistry.shared.refresh()
        syncInstallStates()
    }

    /// Tears down subscriptions and per-droplet services before/after deactivation.
    static func willDeactivate(dropletID: String) {
        AllieLiveActivityManager.shared.unregister(dropletID: dropletID)
        AllieLockScreenStatusManager.shared.unregister(dropletID: dropletID)
        liveServices.removeValue(forKey: dropletID)
        installStates.removeValue(forKey: dropletID)
        environments.removeValue(forKey: dropletID)
        commandCenterServices.removeValue(forKey: dropletID)
        AllieCommandCenterManager.shared.refresh()
        AllieLauncherService.notifyCatalogChanged()
        AllieMCPToolRegistry.shared.refresh()
    }

    /// Pushes current enabled/active-widget state to every droplet's install-state service.
    static func syncInstallStates() {
        guard !installStates.isEmpty else { return }
        let loaded = ExtensionManager.shared.loadedExtensions
        for (id, service) in installStates {
            let enabled = loaded[id]?.isEnabled ?? false
            var widgets = Set<ShelfWidgetID>()
            for item in WidgetShelfStore.shared.items {
                if case .extensionWidget(let dropletID, let widgetID) = item, dropletID == id {
                    widgets.insert(ShelfWidgetID(rawValue: widgetID))
                }
            }
            service.update(enabled: enabled, activeWidgetIDs: widgets)
        }
    }

    /// Notifies extensions that the host's notch geometry changed.
    static func environmentGeometryDidChange() {
        environments.values.forEach { $0.publishChange() }
    }
}

@MainActor
private final class AlliePreferencesService: DropletPreferencesService {
    private let dropletID: DropletID
    let userDefaults: UserDefaults
    private let subject = PassthroughSubject<String, Never>()
    var didChange: AnyPublisher<String, Never> { subject.eraseToAnyPublisher() }

    init(dropletID: DropletID) {
        self.dropletID = dropletID
        self.userDefaults = UserDefaults(suiteName: "allie.droplet.\(dropletID.rawValue)") ?? .standard
    }

    private func namespaced(_ key: String) -> String { key }

    func value<Value: Codable>(forKey key: String, as type: Value.Type) -> Value? {
        guard let data = userDefaults.data(forKey: namespaced(key)) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    func setValue<Value: Codable>(_ value: Value?, forKey key: String) {
        let full = namespaced(key)
        if let value {
            guard let data = try? JSONEncoder().encode(value) else { return }
            userDefaults.set(data, forKey: full)
        } else {
            userDefaults.removeObject(forKey: full)
        }
        subject.send(key)
    }

    func hasValue(forKey key: String) -> Bool {
        userDefaults.object(forKey: namespaced(key)) != nil
    }

    func removeAll() {
        let prefix = "droplet.\(dropletID.rawValue)."
        for key in userDefaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            userDefaults.removeObject(forKey: key)
        }
        for key in userDefaults.dictionaryRepresentation().keys {
            userDefaults.removeObject(forKey: key)
        }
    }
}

@MainActor
final class AllieEnvironmentService: DropletEnvironmentService {
    let appVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    let isHarness = false
    let containerDirectory: URL
    private let dropletID: DropletID
    private let subject = PassthroughSubject<Void, Never>()
    var didChange: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    init(dropletID: DropletID) {
        self.dropletID = dropletID
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("Allie/ExtensionData/\(dropletID.rawValue)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.containerDirectory = dir
    }

    var notchGeometry: DropletNotchGeometry {
        let geo = NotchGeometry.main
        let screen = NSScreen.screens.first
        let displayID = UInt32(CGMainDisplayID())
        let cutout: DropletDisplayCutout = geo.hasHardwareNotch ? .notch : .none
        let shell: DropletCompactShell = geo.isIsland ? .islandCapsule : .notchWings
        return DropletNotchGeometry(
            closedWidth: geo.notchWidth,
            closedHeight: geo.closedHeight,
            cornerRadius: geo.isIsland ? geo.closedHeight / 2 : 10,
            cutout: cutout,
            cutoutTopInset: geo.topInset,
            compactRowHeight: geo.closedHeight,
            compactShell: shell,
            displayID: displayID
        )
    }

    var surfaceAppearance: DropletSurfaceAppearance { .dark }

    /// The URL extensions use to call back into themselves via the droppy:// scheme.
    var dropletCallbackURL: URL? {
        URL(string: "droppy://droplet/\(dropletID.rawValue)/")
    }

    /// Called by AllieNotchSurfaceService when the display's geometry changes.
    func publishChange() { subject.send(()) }
}

@MainActor
private final class AllieLogService: DropletLogService {
    private let dropletID: DropletID
    init(dropletID: DropletID) { self.dropletID = dropletID }
    func log(_ level: DropletLogLevel, _ message: String) {
        NSLog("[Extension:%@] %@", dropletID.rawValue, message)
    }
}

@MainActor
private final class AllieInstallStateService: DropletInstallStateService {
    private let dropletID: DropletID
    private let subject = CurrentValueSubject<DropletInstallState, Never>(DropletInstallState(isEnabled: true, activeWidgetIDs: []))
    var state: DropletInstallState { subject.value }
    var statePublisher: AnyPublisher<DropletInstallState, Never> { subject.eraseToAnyPublisher() }

    init(dropletID: DropletID) {
        self.dropletID = dropletID
    }

    /// Called whenever the shelf store reconciles widgets so active IDs stay current.
    func update(enabled: Bool, activeWidgetIDs: Set<ShelfWidgetID>) {
        let next = DropletInstallState(isEnabled: enabled, activeWidgetIDs: activeWidgetIDs)
        guard next != subject.value else { return }
        subject.send(next)
    }
}

@MainActor
private final class AllieHUDService: DropletHUDService, DropletNotificationHosting {
    private let dropletID: String
    let dropletNotifications: any DropletNotificationService

    init(dropletID: String) {
        self.dropletID = dropletID
        self.dropletNotifications = AllieNotificationService(dropletID: dropletID)
    }

    func present(_ request: DropletHUDRequest) -> Bool {
        AppDelegate.presentExtensionHUD(request, dropletID: dropletID)
    }
    func dismiss(id: String) { AppDelegate.dismissExtensionHUD(id: "\(dropletID).\(id)") }
}

@MainActor
final class AllieShelfService: DropletShelfService {
    private let dropletID: String

    init(dropletID: String) { self.dropletID = dropletID }

    var isExpanded: Bool {
        guard let model = AppDelegate.activeIslandModel else { return false }
        return model.isExpanded && model.section == .player
    }

    var soloWidgetID: ShelfWidgetID? {
        guard let model = AppDelegate.activeIslandModel else { return nil }
        return model.focusedWidgetID.map { ShelfWidgetID(rawValue: $0) }
    }

    var holdsOpen: Bool {
        AppDelegate.activeIslandModel?.isHeldOpenForExtension ?? false
    }

    private var dropletHasFocusedWidget: Bool {
        guard let loaded = ExtensionManager.shared.loadedExtensions[dropletID],
              let provider = loaded.droplet as? any ShelfWidgetProviding else { return false }
        if let focused = soloWidgetID {
            return provider.widgetDescriptors.contains { $0.id == focused }
        }
        return !provider.widgetDescriptors.isEmpty
    }

    private func isKeyboardFocusable(_ policy: ShelfWidgetFocusPolicy) -> Bool {
        if case .keyboardFocusable = policy { return true }
        return false
    }

    private var dropletHasKeyboardFocusableWidget: Bool {
        guard let loaded = ExtensionManager.shared.loadedExtensions[dropletID],
              let provider = loaded.droplet as? any ShelfWidgetProviding else { return false }
        let descriptors = provider.widgetDescriptors
        if let focused = soloWidgetID {
            return descriptors.contains { $0.id == focused && isKeyboardFocusable($0.focusPolicy) }
        }
        return descriptors.contains { isKeyboardFocusable($0.focusPolicy) }
    }

    func open(revealing widgetID: ShelfWidgetID?) -> Bool {
        guard let model = AppDelegate.activeIslandModel,
              let controller = AppDelegate.activeIslandController else { return false }
        // Refuse to steal focus while the user is typing or interacting with another surface.
        if model.isTyping || model.isMenuOpen || model.isEditingWidgets { return false }
        if let mount = model.expandedSurfaceMount, mount.dropletID != dropletID { return false }
        if let wid = widgetID {
            guard dropletHasFocusedWidget(for: wid) else { return false }
            model.focusedWidgetID = wid.rawValue
        }
        model.section = .player
        if !model.isExpanded { controller.setExpanded(true) }
        Self.subject.send(())
        return true
    }

    private func dropletHasFocusedWidget(for widgetID: ShelfWidgetID) -> Bool {
        guard let loaded = ExtensionManager.shared.loadedExtensions[dropletID],
              let provider = loaded.droplet as? any ShelfWidgetProviding else { return false }
        return provider.widgetDescriptors.contains { $0.id == widgetID }
    }

    func close() {
        if let model = AppDelegate.activeIslandModel {
            model.isHeldOpenForExtension = false
            model.focusedWidgetID = nil
        }
        AppDelegate.activeIslandController?.setExpanded(false)
        Self.subject.send(())
    }

    func invalidateLayout(for widgetID: ShelfWidgetID) {
        WidgetShelfStore.shared.reconcileInstalledExtensions()
        Self.subject.send(())
    }

    @discardableResult
    func setHoldsOpen(_ holdsOpen: Bool) -> Bool {
        guard let model = AppDelegate.activeIslandModel else { return false }
        // Only counts while one of this droplet's widgets is on the shelf.
        let value = holdsOpen && dropletHasFocusedWidget
        model.isHeldOpenForExtension = value
        return true
    }

    func requestKeyboardFocus() -> Bool {
        guard let model = AppDelegate.activeIslandModel,
              let controller = AppDelegate.activeIslandController,
              model.isExpanded, model.section == .player,
              dropletHasKeyboardFocusableWidget else { return false }
        controller.makeKeyForExtension()
        return true
    }

    /// Called by host when shelf state changes so droplets get `didChange`.
    func publishChange() {
        Self.subject.send(())
    }

    private static let subject = PassthroughSubject<Void, Never>()
    var didChange: AnyPublisher<Void, Never> { Self.subject.eraseToAnyPublisher() }
}

@MainActor
final class AllieLiveActivityService: DropletLiveActivityService {
    let dropletID: String
    private var currentSeat: DropletLiveActivitySeat = .none(.idle)
    private let subject = PassthroughSubject<DropletLiveActivitySeat, Never>()
    var seat: DropletLiveActivitySeat { currentSeat }
    var seatDidChange: AnyPublisher<DropletLiveActivitySeat, Never> { subject.eraseToAnyPublisher() }

    init(dropletID: String) { self.dropletID = dropletID }

    func yield(reason: DropletLiveActivityYieldReason) {
        setSeat(.none(reason))
    }

    func setSeat(_ seat: DropletLiveActivitySeat) {
        guard seat != currentSeat else { return }
        currentSeat = seat
        subject.send(seat)
    }
}

/// Arbitrates the compact live-activity seat between all activated droplets and
/// publishes the winner's compact views to Allie's islands.
@MainActor
final class AllieLiveActivityManager {
    static let shared = AllieLiveActivityManager()

    private final class Entry {
        let dropletID: String
        let provider: any LiveActivityProviding
        weak var service: AllieLiveActivityService?
        var state: LiveActivityState?
        var seat: DropletLiveActivitySeat = .none(.idle)
        var lastChange = Date.distantPast
        var cancellable: AnyCancellable?
        init(dropletID: String, provider: any LiveActivityProviding, service: AllieLiveActivityService?) {
            self.dropletID = dropletID
            self.provider = provider
            self.service = service
        }
    }

    private var entries: [String: Entry] = [:]

    func register(dropletID: String, provider: any LiveActivityProviding, service: AllieLiveActivityService?) {
        unregister(dropletID: dropletID)
        let entry = Entry(dropletID: dropletID, provider: provider, service: service)
        entries[dropletID] = entry
        entry.cancellable = provider.liveActivityState
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak entry] state in
                MainActor.assumeIsolated {
                    guard let self, let entry else { return }
                    entry.state = state
                    entry.lastChange = Date()
                    self.reconcile()
                }
            }
    }

    func unregister(dropletID: String) {
        guard let entry = entries.removeValue(forKey: dropletID) else { return }
        entry.cancellable = nil
        entry.service?.setSeat(.none(.idle))
        reconcile()
    }

    private func reconcile() {
        let live = entries.values.filter { $0.state != nil }
        let winner = live.max { lhs, rhs in
            let lp = lhs.state?.priority ?? 0, rp = rhs.state?.priority ?? 0
            if lp != rp { return lp < rp }
            if lhs.lastChange != rhs.lastChange { return lhs.lastChange < rhs.lastChange }
            return lhs.dropletID > rhs.dropletID
        }
        for entry in entries.values {
            let seat: DropletLiveActivitySeat
            if let state = entry.state {
                if entry.dropletID == winner?.dropletID {
                    seat = .compact
                } else if state.joinsPersistentActivitySet {
                    seat = .secondary
                } else {
                    seat = .none(.outranked)
                }
            } else {
                seat = .none(.idle)
            }
            guard seat != entry.seat else { continue }
            entry.seat = seat
            entry.service?.setSeat(seat)
            entry.provider.liveActivitySeatDidChange(seat)
        }

        guard let winner, let state = winner.state, winner.seat.isPresented else {
            AppDelegate.updateExtensionLiveActivity(nil)
            return
        }
        let geometry = NotchGeometry.main
        let shell: DropletCompactShell = geometry.isIsland ? .islandCapsule : .notchWings
        let context = CompactLiveActivityContext(
            surface: .dynamicIsland,
            seat: winner.seat,
            slotSize: CGSize(width: 70, height: 22),
            presentation: .settled,
            compactShell: shell
        )
        let presentation = ExtensionLiveActivityPresentation(
            dropletID: winner.dropletID,
            title: state.accessibilityTitle,
            leading: winner.provider.makeCompactLeading(context: context),
            trailing: winner.provider.makeCompactTrailing(context: context),
            expandedWidgetID: state.expandedWidgetID
        )
        AppDelegate.updateExtensionLiveActivity(presentation)
    }
}

/// Collects lock screen status entries from droplets that adopt `LockScreenStatusProviding`.
@MainActor
final class AllieLockScreenStatusManager {
    static let shared = AllieLockScreenStatusManager()
    private var cancellables: [String: AnyCancellable] = [:]
    private var entries: [String: LockScreenStatusEntry] = [:]

    func register(dropletID: String, provider: any LockScreenStatusProviding) {
        cancellables[dropletID]?.cancel()
        cancellables[dropletID] = provider.lockScreenStatus
            .receive(on: DispatchQueue.main)
            .sink { [weak self] entry in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let entry { self.entries[dropletID] = entry }
                    else { self.entries.removeValue(forKey: dropletID) }
                    self.publish()
                }
            }
    }

    func unregister(dropletID: String) {
        cancellables.removeValue(forKey: dropletID)?.cancel()
        entries.removeValue(forKey: dropletID)
        publish()
    }

    private func publish() {
        let sorted = entries.sorted { lhs, rhs in
            if lhs.key != rhs.key { return lhs.key < rhs.key }
            return lhs.value.id < rhs.value.id
        }.map(\.value)
        AppDelegate.updateExtensionLockStatus(sorted)
    }
}

// MARK: - Notification Service

/// Per-droplet DropletNotificationService. Posts extension notifications as Allie notch banners,
/// routes action/open/dismissed events back to the droplet, and respects the notch-banner grant.
@MainActor
private final class AllieNotificationService: DropletNotificationService {
    private let dropletID: String
    private var pending: [String: NotchNotification] = [:]
    private let eventsSubject = PassthroughSubject<DropletNotificationEvent, Never>()
    var events: AnyPublisher<DropletNotificationEvent, Never> { eventsSubject.eraseToAnyPublisher() }

    init(dropletID: String) { self.dropletID = dropletID }

    @discardableResult
    func post(_ notification: DropletNotification) -> Bool {
        // Check notch-banner grant at call time (grants can change at runtime)
        guard let loaded = ExtensionManager.shared.loadedExtensions[dropletID],
              loaded.host.grantedCapabilities.contains(.notchBanner) else { return false }
        if pending[notification.id] != nil { withdraw(id: notification.id) }

        let id = "\(dropletID).\(notification.id)"
        let eventsSubject = self.eventsSubject
        let dropletNotifID = notification.id

        var notchNote = NotchNotification(
            id: id,
            app: "Allie",
            title: notification.title,
            subtitle: "",
            body: notification.body ?? "",
            banner: AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        )
        notchNote.actions = notification.actions ?? []
        notchNote.onOpen = { eventsSubject.send(.opened(id: dropletNotifID)) }
        notchNote.onAction = { actionID in eventsSubject.send(.action(id: dropletNotifID, actionID: actionID)) }
        notchNote.onDismissed = { [weak self] in
            self?.pending.removeValue(forKey: dropletNotifID)
            eventsSubject.send(.dismissed(id: dropletNotifID))
        }

        pending[notification.id] = notchNote

        let shown = AppDelegate.showExtensionNotification(notchNote)
        if shown {
            eventsSubject.send(.shown(id: dropletNotifID))
        }
        return shown
    }

    func withdraw(id: String) {
        let existed = pending.removeValue(forKey: id) != nil
        let cleared = AppDelegate.dismissExtensionNotification(id: "\(dropletID).\(id)")
        if existed && !cleared {
            eventsSubject.send(.dismissed(id: id))
        }
    }

    func withdrawAll() {
        for id in pending.keys { withdraw(id: id) }
    }
}

@MainActor
final class AllieNotchSurfaceService: DropletNotchSurfaceService {
    private static let subject = PassthroughSubject<Void, Never>()

    private let dropletID: DropletID
    private let granted: Set<DropletPermission>
    private let provider: () -> (any ExpandedSurfaceProviding)?
    private let present: (ExpandedSurfaceDescriptor, any ExpandedSurfaceProviding,
                          ExpandedSurfacePresentationRequest) -> ExpandedSurfacePresentation?
    private let dismiss: (ExpandedSurfaceID) -> Void
    private let state: () -> DropletExpandedShelfState

    init(dropletID: DropletID, granted: Set<DropletPermission>,
         provider: @escaping () -> (any ExpandedSurfaceProviding)?,
         present: @escaping (ExpandedSurfaceDescriptor, any ExpandedSurfaceProviding,
                             ExpandedSurfacePresentationRequest) -> ExpandedSurfacePresentation?,
         dismiss: @escaping (ExpandedSurfaceID) -> Void,
         state: @escaping () -> DropletExpandedShelfState) {
        self.dropletID = dropletID
        self.granted = granted
        self.provider = provider
        self.present = present
        self.dismiss = dismiss
        self.state = state
    }

    var expandedState: DropletExpandedShelfState { state() }
    var didChange: AnyPublisher<Void, Never> { Self.subject.eraseToAnyPublisher() }

    func presentExpandedSurface(_ request: ExpandedSurfacePresentationRequest) -> ExpandedSurfacePresentation? {
        guard granted.contains(.expandedSurface), let provider = provider(),
              let descriptor = provider.expandedSurfaces.first(where: { $0.id == request.surfaceID }) else { return nil }
        return present(descriptor, provider, request)
    }

    func dismissExpandedSurface(_ id: ExpandedSurfaceID) {
        dismiss(id)
    }

    static func publishStateChange() { subject.send(()) }
}

@MainActor
private final class AllieShortcutsService: DropletShortcutsService {
    private let dropletID: String
    private let isAuthorized: Bool
    private var ids: Set<String> = []
    init(dropletID: String, isAuthorized: Bool) {
        self.dropletID = dropletID
        self.isAuthorized = isAuthorized
    }
    var shortcutEntries: [DropletShortcutEntry] {
        guard isAuthorized else { return [] }
        let center = AllieShortcutCenter.shared
        return ids.sorted().compactMap { shortcutID in
            let key = "extension.\(dropletID).\(shortcutID)"
            guard let entry = center.entries.first(where: { $0.id == key }) else { return nil }
            return DropletShortcutEntry(
                id: key,
                title: entry.title,
                subtitle: entry.subtitle,
                group: entry.group,
                shortcut: { center.shortcut(for: key) },
                setShortcut: { center.setShortcut($0, for: key) },
                isTaken: { center.isTaken($0, excluding: key) },
                onRecordingChanged: { isRecording in
                    if isRecording { center.beginRecording(for: key) }
                    else { center.endRecording(for: key) }
                },
                reset: { center.setShortcut(nil, for: key) }
            )
        }
    }
    func register(
        id: String,
        title: String,
        defaultShortcut: DropletKeyboardShortcut?,
        handler: @escaping @MainActor @Sendable () -> Void
    ) {
        guard isAuthorized, !id.isEmpty else { return }
        ids.insert(id)
        AllieShortcutCenter.shared.registerExtension(dropletID: dropletID, shortcutID: id,
                                                      title: title, defaultShortcut: defaultShortcut,
                                                      handler: handler)
    }
    func unregister(id: String) {
        ids.remove(id)
        AllieShortcutCenter.shared.unregisterExtension(dropletID: dropletID, shortcutID: id)
    }
    func currentShortcut(id: String) -> DropletKeyboardShortcut? {
        guard isAuthorized, ids.contains(id) else { return nil }
        return AllieShortcutCenter.shared.shortcut(for: "extension.\(dropletID).\(id)")
    }
}

@MainActor
private final class AllieWorkspaceService: DropletWorkspaceService, DropletCommandCenterHosting, DropletThunderstormHosting, DropletAIHosting {
    private let dropletID: String
    private let commandCenter: AllieCommandCenterService
    let dropletAI: any DropletAIService
    let dropletThunderstorm: any DropletThunderstormService = AllieThunderstormService()

    init(dropletID: String, commandCenter: AllieCommandCenterService, aiIsAuthorized: Bool) {
        self.dropletID = dropletID
        self.commandCenter = commandCenter
        self.dropletAI = AllieVelaAIService(isAuthorized: aiIsAuthorized)
    }

    var dropletCommandCenter: any DropletCommandCenterService { commandCenter }

    func open(_ url: URL) -> Bool { NSWorkspace.shared.open(url) }
    func revealInFinder(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    func openShortcuts() -> Bool { AppDelegate.presentExtensionShortcutPrompt(dropletID) }
    func copyToPasteboard(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }

    func openSettings() -> Bool {
        AppDelegate.openExtensionSettings(dropletID)
    }

    func openSettingsPage(_ pageID: String, title: String) -> Bool {
        AppDelegate.openExtensionSettingsPage(dropletID, pageID: pageID, title: title)
    }

    func goBackInSettings() -> Bool {
        AppDelegate.goBackInExtensionSettings(dropletID)
    }
}

/// Registry of MCP tools offered by activated droplets (fringe, keywipe, pixpaw, …).
/// Allie has no built-in MCP transport of its own; this registry validates and
/// dispatches `droplet_<id>_<name>` calls for any host-side MCP surface that attaches.
@MainActor
final class AllieMCPToolRegistry {
    static let shared = AllieMCPToolRegistry()

    struct Entry {
        let dropletID: String
        let tool: DropletMCPTool
        let provider: any MCPToolProviding
        var publicName: String {
            let raw = "droplet_\(dropletID)_\(tool.name)"
            guard raw.count > 48 else { return raw }
            let suffix = String(UInt32(truncatingIfNeeded: raw.hashValue), radix: 16).prefix(8)
            let prefix = raw.prefix(48 - 1 - suffix.count)
            return "\(prefix)_\(suffix)"
        }
    }

    private(set) var entries: [Entry] = []

    var toolCount: Int { entries.count }

    func refresh() {
        var next: [Entry] = []
        let loaded = ExtensionManager.shared.loadedExtensions
        for id in loaded.keys.sorted() {
            guard let loaded = loaded[id], loaded.isEnabled,
                  let provider = loaded.droplet as? any MCPToolProviding else { continue }
            var count = 0
            for tool in provider.mcpTools {
                guard count < 32,
                      isValidToolName(tool.name),
                      !tool.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !tool.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      isValidObjectSchema(tool.inputSchemaJSON) else { continue }
                next.append(Entry(dropletID: id, tool: tool, provider: provider))
                count += 1
            }
        }
        entries = next
    }

    func perform(publicName: String, argumentsJSON: String) async throws -> String {
        guard let entry = entries.first(where: { $0.publicName == publicName }) else {
            throw NSError(domain: "AllieMCP", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Unknown tool \(publicName)."])
        }
        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { @MainActor in
                try await entry.provider.performMCPTool(named: entry.tool.name, argumentsJSON: argumentsJSON)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 60_000_000_000)
                throw NSError(domain: "AllieMCP", code: 2,
                              userInfo: [NSLocalizedDescriptionKey: "Tool call timed out."])
            }
            guard let first = try await group.next() else {
                throw NSError(domain: "AllieMCP", code: 2,
                              userInfo: [NSLocalizedDescriptionKey: "Tool call failed."])
            }
            group.cancelAll()
            return first
        }
    }

    private func isValidToolName(_ name: String) -> Bool {
        guard let first = name.first, first.isLowercase,
              first.unicodeScalars.allSatisfy(\.isASCII), name.count <= 32 else { return false }
        return name.allSatisfy { ch in
            let scalars = ch.unicodeScalars
            guard scalars.allSatisfy(\.isASCII) else { return false }
            return ch.isLowercase || ch.isNumber || ch == "_"
        }
    }

    private func isValidObjectSchema(_ json: String) -> Bool {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return (object["type"] as? String) == "object"
    }
}

@MainActor
private final class AllieCommandCenterService: DropletCommandCenterService {
    let dropletID: String
    private let granted: Bool

    init(dropletID: String, granted: Set<DropletPermission>) {
        self.dropletID = dropletID
        self.granted = granted.contains(.commandCenter)
    }

    var isSupportedByHost: Bool { true }
    var isPanelOpen: Bool { AllieCommandCenterManager.shared.isPanelOpen }

    func openPanel() {
        guard granted else { return }
        AllieCommandCenterManager.shared.openPanel()
    }
    func dismissPanel() {
        guard granted else { return }
        AllieCommandCenterManager.shared.dismissPanel()
    }
    func reloadTiles() { AllieCommandCenterManager.shared.refresh() }
    func openDetail(for tileID: DropletCommandCenterTileID) {
        guard granted else { return }
        AllieCommandCenterManager.shared.openDetail(for: "\(dropletID).\(tileID.rawValue)")
    }
    func invalidateLiveStatus() { AllieCommandCenterManager.shared.refresh() }
}

/// Allie's bridge for the launcher capability: exposes Allie's own commands and
/// installed extension surfaces to launchers drawn by extensions such as Pixpaw.
@MainActor
final class AllieLauncherService: DropletLauncherService {
    static let catalogDidChangeSubject = PassthroughSubject<Void, Never>()
    static func notifyCatalogChanged() { catalogDidChangeSubject.send(()) }

    private let dropletID: String
    private let granted: Bool

    init(dropletID: String, granted: Set<DropletPermission>) {
        self.dropletID = dropletID
        self.granted = granted.contains(.launcher)
    }

    var isAvailable: Bool { granted }
    var catalogDidChange: AnyPublisher<Void, Never> { Self.catalogDidChangeSubject.eraseToAnyPublisher() }

    private func command(_ id: String, _ title: String, _ symbol: String, keywords: [String] = [],
                         subtitle: String? = nil) -> DropletLauncherItem {
        DropletLauncherItem(
            id: id, kind: .command, title: title, subtitle: subtitle, section: "Allie",
            icon: .symbol(symbol), keywords: keywords,
            actions: [DropletLauncherAction(id: "run", title: "Run", systemImage: "return")]
        )
    }

    var catalog: [DropletLauncherItem] {
        guard granted else { return [] }
        var items: [DropletLauncherItem] = [
            command("allie.settings", "Open Settings", "gearshape", keywords: ["preferences", "settings"]),
            command("allie.shelf", "Open Shelf", "tray.full", keywords: ["shelf", "files"]),
            command("allie.notes", "Show Notes", "note.text", keywords: ["scratchpad", "notes"]),
            command("allie.newNote", "New Note", "square.and.pencil", keywords: ["scratchpad", "note"]),
            command("allie.tasks", "Quick Open Tasks", "checklist", keywords: ["reminders", "tasks", "todo"]),
            command("allie.meetings", "Show Today's Meetings", "video", keywords: ["calendar", "meetings", "events"]),
            command("allie.joinMeeting", "Join Next Meeting", "video.fill", keywords: ["calendar", "meeting", "join"]),
            command("allie.clipboard", "Clipboard History", "doc.on.clipboard", keywords: ["clipboard", "paste"]),
            command("allie.playPause", "Toggle Play/Pause", "playpause", keywords: ["music", "media", "pause", "play"]),
            command("allie.next", "Next", "forward.end", keywords: ["next", "song", "track"]),
            command("allie.previous", "Previous", "backward.end", keywords: ["previous", "song", "track"]),
            command("allie.pomodoro", "Start a Pomodoro", "timer", keywords: ["pomodoro", "focus", "timer"])
        ]
        for loaded in ExtensionManager.shared.loadedExtensions.values where loaded.isEnabled {
            items.append(DropletLauncherItem(
                id: "allie.extension.\(loaded.id)", kind: .droplet,
                title: loaded.manifest.name, subtitle: loaded.manifest.allieSummary,
                section: "Extensions", icon: .symbol("puzzlepiece.extension"),
                keywords: [loaded.id, loaded.manifest.category],
                actions: [DropletLauncherAction(id: "open", title: "Open Settings", systemImage: "gearshape")]
            ))
        }
        return items
    }

    func search(_ query: String) async -> [DropletLauncherItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard granted, !q.isEmpty else { return [] }
        return catalog.filter { item in
            item.title.lowercased().contains(q) || item.keywords.contains { $0.lowercased().contains(q) }
        }.map { item in
            DropletLauncherItem(id: item.id, kind: item.kind, title: item.title, subtitle: item.subtitle,
                                section: item.section, icon: item.icon, keywords: item.keywords,
                                relevance: 1, actions: item.actions, accessoryText: item.accessoryText)
        }
    }

    @discardableResult
    func perform(itemID: String, actionID: String?, query: String) -> DropletLauncherOutcome {
        guard granted else { return .failed("Allie has not been granted the launcher capability.") }
        switch itemID {
        case "allie.settings":
            AppDelegate.openSettingsWindow()
            return .dismiss
        case "allie.shelf":
            AppDelegate.openNotchSection(.shelf)
            return .dismiss
        case "allie.notes", "allie.newNote":
            AppDelegate.openNotchSection(.scratchpad)
            return .dismiss
        case "allie.tasks":
            AppDelegate.openNotchSection(.reminders)
            return .dismiss
        case "allie.meetings", "allie.joinMeeting":
            AppDelegate.openNotchSection(.calendar)
            return .dismiss
        case "allie.clipboard":
            AppDelegate.openNotchSection(.clipboard)
            return .dismiss
        case "allie.playPause":
            AppDelegate.toggleMediaPlayback()
            return .stay
        case "allie.next":
            AppDelegate.nextMediaTrack()
            return .stay
        case "allie.previous":
            AppDelegate.previousMediaTrack()
            return .stay
        case "allie.pomodoro":
            AppDelegate.startPomodoro()
            return .dismiss
        default:
            if itemID.hasPrefix("allie.extension.") {
                let id = String(itemID.dropFirst("allie.extension.".count))
                _ = AppDelegate.openExtensionSettings(id)
                return .dismiss
            }
            return .failed("Allie does not know how to run this item.")
        }
    }

    func makeDetailView(itemID: String, context: DropletLauncherDetailContext) -> AnyView? { nil }
}

/// DroppyKit intentionally leaves its shortcut recorder disabled outside the extension host.
/// Allie supplies this native popover so extension settings record against Allie's one hotkey owner.
@MainActor
private struct ExtensionShortcutRecorderHost: View {
    let configuration: DroppyShortcutRecorder.Configuration

    @State private var isPresented = false
    @State private var eventMonitor: Any?
    @State private var message: String?

    private var shortcut: DropletKeyboardShortcut? { configuration.shortcut.wrappedValue }

    var body: some View {
        Button { setRecording(!isPresented) } label: {
            HStack(spacing: 4) {
                if let shortcut {
                    ForEach(Array(keyCaps(shortcut).enumerated()), id: \.offset) { item in
                        ExtensionShortcutKeyCap(title: item.element)
                    }
                } else {
                    Text(configuration.displayTitle ?? (isPresented ? "Press keys…" : "Record Shortcut"))
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .frame(width: configuration.width, height: 30)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.1)))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) { recorderPopover }
        .onChange(of: isPresented) { _, recording in
            if recording { installRecorder() } else { stopRecording() }
        }
        .onDisappear { stopRecording() }
        .accessibilityLabel(isPresented ? "Press an extension shortcut" : "Record extension shortcut")
    }

    private var recorderPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Press a shortcut").font(.system(size: 13, weight: .semibold))
            Text("Include Command, Option, Control, or Shift.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            if let message {
                Text(message).font(.system(size: 11)).foregroundStyle(.red)
            }
            HStack {
                if configuration.allowsClear {
                    Button("Clear") {
                        configuration.shortcut.wrappedValue = nil
                        setRecording(false)
                    }
                }
                if let onReset = configuration.onReset {
                    Button("Reset to default") {
                        onReset()
                        setRecording(false)
                    }
                }
                Spacer()
                Button("Cancel") { setRecording(false) }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: max(230, configuration.width + 60))
    }

    private func installRecorder() {
        removeEventMonitor()
        configuration.onRecordingChanged?(true)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard isPresented else { return event }
            if event.keyCode == 53 {
                setRecording(false)
                return nil
            }
            if event.keyCode == 51 || event.keyCode == 117 {
                if configuration.allowsClear { configuration.shortcut.wrappedValue = nil }
                setRecording(false)
                return nil
            }
            let modifiers = event.modifierFlags.intersection([.control, .option, .shift, .command])
            guard !modifiers.isEmpty else {
                message = "Include a modifier key."
                NSSound.beep()
                return nil
            }
            let chord = DropletKeyboardShortcut(keyCode: event.keyCode, modifiers: modifiers.rawValue)
            if configuration.isTaken?(chord) == true {
                message = "That shortcut is already assigned."
                NSSound.beep()
                return nil
            }
            configuration.shortcut.wrappedValue = chord
            setRecording(false)
            return nil
        }
    }

    private func setRecording(_ recording: Bool) {
        guard recording != isPresented else { return }
        isPresented = recording
    }

    private func stopRecording() {
        removeEventMonitor()
        configuration.onRecordingChanged?(false)
    }

    private func removeEventMonitor() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
    }

    private func keyCaps(_ shortcut: DropletKeyboardShortcut) -> [String] {
        let flags = NSEvent.ModifierFlags(rawValue: shortcut.modifiers)
        var keys: [String] = []
        if flags.contains(.control) { keys.append("⌃") }
        if flags.contains(.option) { keys.append("⌥") }
        if flags.contains(.shift) { keys.append("⇧") }
        if flags.contains(.command) { keys.append("⌘") }
        let special: [UInt16: String] = [36: "↩", 48: "Tab", 49: "Space", 51: "⌫", 53: "Esc",
                                         115: "Home", 116: "⇞", 117: "⌦", 119: "End", 121: "⇟",
                                         123: "←", 124: "→", 125: "↓", 126: "↑"]
        if let value = special[shortcut.keyCode] {
            keys.append(value)
        } else if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                               isARepeat: false, keyCode: shortcut.keyCode),
                  let character = event.charactersIgnoringModifiers?.uppercased(), !character.isEmpty {
            keys.append(character)
        } else {
            keys.append("Key \(shortcut.keyCode)")
        }
        return keys
    }
}

private struct ExtensionShortcutKeyCap: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .frame(minWidth: 21, minHeight: 22)
            .padding(.horizontal, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.08)))
    }
}

@MainActor
func installAllieShortcutRecorderProvider() {
    DroppyKitSurfaceBridge.installShortcutRecorderProvider { configuration in
        AnyView(ExtensionShortcutRecorderHost(configuration: configuration))
    }
}

@MainActor
private final class AllieFeedbackService: DropletFeedbackService {
    func play(_ cue: DropletFeedbackCue) {
        if AppSettings.shared.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }
}

@MainActor
private final class AlliePermissionsService: DropletPermissionsService {
    private let declaredCapabilities: Set<DropletPermission>

    init(declaredCapabilities: Set<DropletPermission>) {
        self.declaredCapabilities = declaredCapabilities
    }

    func status(for permission: DropletPermission) -> DropletPermissionStatus {
        guard declaredCapabilities.contains(permission) else { return .unavailable }
        return AllieSystemPermissions.status(for: permission)
    }

    func request(_ permission: DropletPermission) async -> DropletPermissionStatus {
        guard declaredCapabilities.contains(permission) else { return .unavailable }
        return await AllieSystemPermissions.request(permission)
    }

    func openSystemSettings(for permission: DropletPermission) {
        AllieSystemPermissions.openSettings(for: permission)
    }
}

@MainActor
enum AllieSystemPermissions {
    static func status(for permission: DropletPermission) -> DropletPermissionStatus {
        switch permission.rawValue {
        case "accessibility":
            return AXIsProcessTrusted() ? .granted : .denied
        case "location":
            switch CLLocationManager().authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse: return .granted
            case .notDetermined: return .notDetermined
            case .denied, .restricted: return .denied
            @unknown default: return .unavailable
            }
        case "screen-capture":
            return CGPreflightScreenCaptureAccess() ? .granted : .denied
        case "microphone":
            return captureStatus(.audio)
        case "camera":
            return captureStatus(.video)
        case "speech-recognition":
            return speechStatus(SFSpeechRecognizer.authorizationStatus())
        case "contacts":
            return contactsStatus(CNContactStore.authorizationStatus(for: .contacts))
        case "calendars":
            return eventStatus(EKEventStore.authorizationStatus(for: .event))
        case "reminders":
            return eventStatus(EKEventStore.authorizationStatus(for: .reminder))
        case "full-disk-access-probe":
            return FocusMonitor.shared.hasAccess ? .granted : .denied
        case "apple-events":
            // macOS records Automation approval per target app. The capability
            // has no target here, so the host can open its privacy pane but
            // cannot truthfully report a single global grant state.
            return .notDetermined
        default:
            // AllieKit capabilities (network, shelf, HUD, shortcuts, etc.) are
            // not macOS privacy permissions and have no TCC status to query.
            return .unavailable
        }
    }

    static func request(_ permission: DropletPermission) async -> DropletPermissionStatus {
        switch permission.rawValue {
        case "location":
            WeatherMonitor.shared.requestLocation()
            return status(for: permission)
        case "accessibility":
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            return status(for: permission)
        case "screen-capture":
            _ = CGRequestScreenCaptureAccess()
            return status(for: permission)
        case "microphone", "camera":
            let media: AVMediaType = permission.rawValue == "microphone" ? .audio : .video
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: media) { allowed in
                    continuation.resume(returning: allowed ? .granted : .denied)
                }
            }
        case "speech-recognition":
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: speechStatus(status))
                }
            }
        case "contacts":
            return await withCheckedContinuation { continuation in
                CNContactStore().requestAccess(for: .contacts) { allowed, _ in
                    continuation.resume(returning: allowed ? .granted : .denied)
                }
            }
        case "calendars":
            let store = EKEventStore()
            return await withCheckedContinuation { continuation in
                store.requestFullAccessToEvents { allowed, _ in
                    continuation.resume(returning: allowed ? .granted : eventStatus(EKEventStore.authorizationStatus(for: .event)))
                }
            }
        case "reminders":
            let store = EKEventStore()
            return await withCheckedContinuation { continuation in
                store.requestFullAccessToReminders { allowed, _ in
                    continuation.resume(returning: allowed ? .granted : eventStatus(EKEventStore.authorizationStatus(for: .reminder)))
                }
            }
        case "full-disk-access-probe":
            FocusMonitor.shared.openPrivacySettings()
            return status(for: permission)
        case "apple-events":
            openSettings(for: permission)
            return .notDetermined
        default:
            return .unavailable
        }
    }

    static func openSettings(for permission: DropletPermission) {
        if permission.rawValue == "full-disk-access-probe" {
            FocusMonitor.shared.openPrivacySettings()
            return
        }
        let section: String
        switch permission.rawValue {
        case "location": section = "Privacy_LocationServices"
        case "accessibility": section = "Privacy_Accessibility"
        case "screen-capture": section = "Privacy_ScreenCapture"
        case "microphone": section = "Privacy_Microphone"
        case "speech-recognition": section = "Privacy_SpeechRecognition"
        case "camera": section = "Privacy_Camera"
        case "contacts": section = "Privacy_Contacts"
        case "calendars": section = "Privacy_Calendars"
        case "reminders": section = "Privacy_Reminders"
        case "apple-events": section = "Privacy_Automation"
        default: section = "PrivacySecurity"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(section)") {
            NSWorkspace.shared.open(url)
        }
    }

    static func isMacOSPermission(_ permission: DropletPermission) -> Bool {
        switch permission.rawValue {
        case "accessibility", "location", "screen-capture", "microphone", "camera",
             "speech-recognition", "contacts", "calendars", "reminders",
             "full-disk-access-probe", "apple-events": true
        default: false
        }
    }

    private static func captureStatus(_ media: AVMediaType) -> DropletPermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        case .denied, .restricted: .denied
        @unknown default: .unavailable
        }
    }

    private static func speechStatus(_ status: SFSpeechRecognizerAuthorizationStatus) -> DropletPermissionStatus {
        switch status {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        case .denied, .restricted: .denied
        @unknown default: .unavailable
        }
    }

    private static func contactsStatus(_ status: CNAuthorizationStatus) -> DropletPermissionStatus {
        switch status {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        case .denied, .restricted: .denied
        @unknown default: .unavailable
        }
    }

    private static func eventStatus(_ status: EKAuthorizationStatus) -> DropletPermissionStatus {
        switch status {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        case .denied, .restricted, .writeOnly: .denied
        @unknown default: .unavailable
        }
    }
}
