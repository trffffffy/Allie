//
//  DropletHost.swift
//  DroppyKit
//
//  The single object a droplet is handed at activation, and the only
//  sanctioned way to reach anything outside itself.
//

import Foundation

/// Everything the host offers a droplet.
///
/// A droplet receives one of these in ``Droplet/activate(host:)`` and should
/// store it. There is no global accessor and no singleton: if you did not keep
/// the host, you cannot reach the host, which is deliberate. It keeps a
/// droplet's dependencies visible in its own source and lets the harness hand
/// you a different implementation without changing a line of droplet code.
///
/// ## Capabilities
///
/// Services are present whether or not the droplet is allowed to use them, but
/// the *effect* is gated: a call the droplet lacks the capability for returns
/// `false`, `nil`, or does nothing, and the host logs the refusal. Check
/// ``isGranted(_:)`` when you want to hide UI for something you cannot do,
/// rather than offering a button that will quietly fail.
///
/// Declare the capabilities you need in `droplet.json`; the store shows them
/// to the user before they install.
///
/// ```swift
/// final class WorldClockDroplet: Droplet, ShelfWidgetProviding {
///     static let id: DropletID = "worldclock"
///     private var host: DropletHost?
///
///     func activate(host: DropletHost) throws {
///         self.host = host
///         let zone = host.preferences.value(forKey: "zone", default: "UTC")
///         host.log.info("activated for \(zone)")
///     }
///
///     func deactivate() { host = nil }
/// }
/// ```
@MainActor
public struct DropletHost {
    /// The capabilities the user granted this droplet at install time.
    public let grantedCapabilities: Set<DropletPermission>

    /// Persistent, droplet-scoped settings.
    public let preferences: any DropletPreferencesService

    /// Read-only facts about the host and the machine.
    public let environment: any DropletEnvironmentService

    /// Droppy's own log stream, tagged with your droplet id.
    public let log: any DropletLogService

    /// Which of this droplet's pieces the user has switched on.
    public let installState: any DropletInstallStateService

    /// Transient HUDs on the notch surface. Requires `hud`.
    public let hud: any DropletHUDService

    /// Opening, closing, and re-measuring the shelf. Requires `shelf-read`
    /// to observe and `shelf-write` to act.
    public let shelf: any DropletShelfService

    /// The seat this droplet's live activity currently holds.
    public let liveActivity: any DropletLiveActivityService

    /// Expanded (takeover) surfaces. Requires `expanded-surface`.
    public let notchSurface: any DropletNotchSurfaceService

    /// Global keyboard shortcuts. Requires `global-shortcuts`.
    public let shortcuts: any DropletShortcutsService

    /// Opening URLs and files, and writing the pasteboard.
    public let workspace: any DropletWorkspaceService

    /// Droppy's own sound and haptic cues.
    public let feedback: any DropletFeedbackService

    /// Checking and requesting macOS permissions.
    public let permissions: any DropletPermissionsService

    /// Droppy's commands, settings, droplets and content, for a droplet that
    /// draws a launcher. Requires `launcher`. Since 1.12.0: a host older than
    /// that has no such property, so declare `minAPI` 1.12.0 to read it.
    public let launcher: any DropletLauncherService

    /// Creates a host. Implemented by Droppy and by `DroppyKitHarness`;
    /// droplets never call this.
    public init(
        grantedCapabilities: Set<DropletPermission>,
        preferences: any DropletPreferencesService,
        environment: any DropletEnvironmentService,
        log: any DropletLogService,
        installState: any DropletInstallStateService,
        hud: any DropletHUDService,
        shelf: any DropletShelfService,
        liveActivity: any DropletLiveActivityService,
        notchSurface: any DropletNotchSurfaceService,
        shortcuts: any DropletShortcutsService,
        workspace: any DropletWorkspaceService,
        feedback: any DropletFeedbackService,
        permissions: any DropletPermissionsService
    ) {
        self.grantedCapabilities = grantedCapabilities
        self.preferences = preferences
        self.environment = environment
        self.log = log
        self.installState = installState
        self.hud = hud
        self.shelf = shelf
        self.liveActivity = liveActivity
        self.notchSurface = notchSurface
        self.shortcuts = shortcuts
        self.workspace = workspace
        self.feedback = feedback
        self.permissions = permissions
        self.launcher = DropletUnavailableLauncherService()
    }

    /// Creates a host that offers a launcher bridge. Implemented by Droppy;
    /// droplets never call this. A second initializer rather than a defaulted
    /// parameter, so the 1.0 initializer keeps its symbol.
    public init(
        grantedCapabilities: Set<DropletPermission>,
        preferences: any DropletPreferencesService,
        environment: any DropletEnvironmentService,
        log: any DropletLogService,
        installState: any DropletInstallStateService,
        hud: any DropletHUDService,
        shelf: any DropletShelfService,
        liveActivity: any DropletLiveActivityService,
        notchSurface: any DropletNotchSurfaceService,
        shortcuts: any DropletShortcutsService,
        workspace: any DropletWorkspaceService,
        feedback: any DropletFeedbackService,
        permissions: any DropletPermissionsService,
        launcher: any DropletLauncherService
    ) {
        self.grantedCapabilities = grantedCapabilities
        self.preferences = preferences
        self.environment = environment
        self.log = log
        self.installState = installState
        self.hud = hud
        self.shelf = shelf
        self.liveActivity = liveActivity
        self.notchSurface = notchSurface
        self.shortcuts = shortcuts
        self.workspace = workspace
        self.feedback = feedback
        self.permissions = permissions
        self.launcher = launcher
    }

    /// Whether the user granted a capability.
    ///
    /// Use it to hide affordances you cannot honour, not as a substitute for
    /// handling a refusal: capabilities can be revoked while the droplet runs.
    public func isGranted(_ capability: DropletPermission) -> Bool {
        // An open permission type lets a newer droplet carry a string this
        // host does not understand. Preserve that value for diagnostics, but
        // never report it as granted when this host has no service for it.
        capability.isKnown && grantedCapabilities.contains(capability)
    }
}
