//
//  DropletPermission.swift
//  DroppyKit
//

import Foundation

/// Capability strings a .droplet declares under `DroppyPermissions` in its
/// Info.plist.
///
/// Each value maps to a host facade, a TCC intent, or both. Review enforces
/// the list: at runtime the host hands a droplet only the services its
/// manifest declares, and review diffs declared capabilities against the
/// symbols the bundle actually links. Honest caveat: in-process code can
/// technically bypass Swift-level gating; the enforcement value is review
/// plus store policy, not a sandbox. That is exactly why the store is
/// review-and-sign rather than open sideloading.
///
/// ## Open by design
///
/// This is an open `RawRepresentable` struct rather than a closed enum, the
/// same idiom as ``DropletID``, ``ShelfWidgetID`` and ``ExpandedSurfaceID``.
/// Two reasons, and both are about time:
///
/// - A bundle built against a newer SDK may declare a capability string this
///   build has never heard of. An open type represents that string exactly
///   rather than losing it, and the host treats anything it does not
///   recognise as not granted. Before 0.3.0 the closed enum needed a separate
///   `DropletBundleInfo.unknownPermissions` array to carry the leftovers.
/// - Droplets compile DroppyKit as a non-resilient dependency, so a closed
///   enum makes a missing `switch` case a compile error rather than an
///   `@unknown default` warning. Adding a capability in 1.1 would have broken
///   every droplet that switched on one.
///
/// Because the type is open, ``known`` is the list this SDK build understands
/// and is explicitly not exhaustive at runtime. Always write a `default:` when
/// you switch.
public struct DropletPermission: RawRepresentable, Hashable, Codable, Sendable,
                                 ExpressibleByStringLiteral, CustomStringConvertible {
    /// The raw capability string, as it appears in `DroppyPermissions`.
    public let rawValue: String

    /// Creates a capability from a raw string.
    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// Creates a capability from a raw string.
    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    /// String-literal convenience, so `["hud", "media-read"]` reads naturally.
    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public init(from decoder: Decoder) throws {
        self.rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }

    /// Present expanded surfaces in the notch area.
    public static let notchSurface: DropletPermission = "notch-surface"
    /// Present transient HUDs.
    public static let hud: DropletPermission = "hud"
    /// Read shelf items.
    public static let shelfRead: DropletPermission = "shelf-read"
    /// Add items to the shelf.
    public static let shelfWrite: DropletPermission = "shelf-write"
    /// Read now-playing state.
    public static let mediaRead: DropletPermission = "media-read"
    /// Drive media transport.
    public static let mediaTransport: DropletPermission = "media-transport"
    /// Make outbound network connections.
    public static let networkClient: DropletPermission = "network-client"
    /// Listen for inbound network connections.
    public static let networkServer: DropletPermission = "network-server"
    /// Send Apple events / AppleScript.
    public static let appleEvents: DropletPermission = "apple-events"
    /// Use the Accessibility (AX) APIs. The user grants it to Droppy in the
    /// System Settings list called Accessibility before macOS 27, Device
    /// Control and Data Access on macOS 27.0 to 27.2, and System & App
    /// Protection Override from macOS 27.3, where they click + below the list
    /// and choose Droppy.
    public static let accessibility: DropletPermission = "accessibility"
    /// Capture the screen.
    public static let screenCapture: DropletPermission = "screen-capture"
    /// Record from the microphone.
    public static let microphone: DropletPermission = "microphone"
    /// Transcribe speech with the system's speech recognizer. Request it
    /// through ``DropletPermissionsService``: the host answers `.unavailable`
    /// on a build that cannot prompt for it, where calling Speech directly
    /// would end the process.
    public static let speechRecognition: DropletPermission = "speech-recognition"
    /// Use the camera.
    public static let camera: DropletPermission = "camera"
    /// Read contacts.
    public static let contacts: DropletPermission = "contacts"
    /// Read and write calendars.
    public static let calendars: DropletPermission = "calendars"
    /// Read and write reminders.
    public static let reminders: DropletPermission = "reminders"
    /// Probe for Full Disk Access without requesting it.
    public static let fullDiskAccessProbe: DropletPermission = "full-disk-access-probe"
    /// Register global keyboard shortcuts.
    public static let globalShortcuts: DropletPermission = "global-shortcuts"
    /// Download and install auxiliary artifacts.
    public static let downloads: DropletPermission = "downloads"
    /// Contribute a menu bar extra, shown as a tile in Droppy's Command Center.
    public static let menuBar: DropletPermission = "menu-bar"
    /// Publish lock screen status entries.
    public static let lockScreen: DropletPermission = "lock-screen"
    /// Read the host's clipboard history as value snapshots.
    public static let clipboardRead: DropletPermission = "clipboard-read"
    /// Paste, rename, tag, pin, favorite and delete clipboard history entries.
    public static let clipboardWrite: DropletPermission = "clipboard-write"
    /// List the droplets and shelf widgets this host knows about.
    public static let catalogRead: DropletPermission = "catalog-read"
    /// Bring another droplet's surface forward.
    public static let catalogActivate: DropletPermission = "catalog-activate"
    /// List and invoke commands explicitly published by other products.
    public static let catalogCommands: DropletPermission = "catalog-commands"
    /// Present banners on the host's notification surface.
    public static let notchBanner: DropletPermission = "notch-banner"
    /// Play a semantic host-owned audible cue.
    public static let soundPlayback: DropletPermission = "sound-playback"
    /// Drive the shelf window: keyboard focus, sizing, growth, drag handoff.
    public static let shelfSurface: DropletPermission = "shelf-surface"
    /// Read whether a gated host feature is active.
    public static let entitlementsRead: DropletPermission = "entitlements-read"
    /// Take the expanded notch shelf over with droplet-supplied content.
    public static let expandedSurface: DropletPermission = "expanded-surface"
    /// Read and edit a host-owned scoped document session.
    public static let documentSessions: DropletPermission = "document-sessions"
    /// Temporarily suppress one host interaction route with a revocable token.
    public static let hostInteractionSuppression: DropletPermission = "host-interaction-suppression"
    /// Search and run Droppy's commands, settings, droplets and content from
    /// the droplet's own launcher (``DropletLauncherService``). Since 1.12.0.
    public static let launcher: DropletPermission = "launcher"
    /// Present live wallpapers or SwiftUI views behind desktop icons
    /// (``DropletDesktopBackdropService``). Since 1.33.0.
    public static let desktopBackdrop: DropletPermission = "desktop-backdrop"
    /// Ask the host's configured AI providers and models
    /// (``DropletAIService``). Since 1.34.0.
    public static let ai: DropletPermission = "ai"
    /// Contribute commands, live search results, previews, actions, and slash
    /// commands to Droppy's Thunderstorm launcher (``ThunderstormProviding`` /
    /// ``DropletThunderstormService``). Since 1.35.0.
    public static let thunderstorm: DropletPermission = "thunderstorm"
    /// Contribute multi-size interactive tiles, detail popovers, and live
    /// status readouts to Droppy's Command Center
    /// (``CommandCenterTileProviding`` / ``DropletCommandCenterService``).
    /// Since 1.35.0.
    public static let commandCenter: DropletPermission = "command-center"
    /// Contribute custom Quick Action drop orbs to Droppy's Floating File Tray
    /// and Notch Shelf (``FileTrayActionProviding``). Since 1.35.0.
    public static let fileTrayActions: DropletPermission = "file-tray-actions"
    /// Contribute custom actions on Droppy's Clipboard history items
    /// (``ClipboardActionProviding``). Since 1.35.0.
    public static let clipboardActions: DropletPermission = "clipboard-actions"
    /// Contribute custom file operations to Droppy's Transform pipeline
    /// (``TransformActionProviding``). Since 1.35.0.
    public static let transformActions: DropletPermission = "transform-actions"
    /// Publish structured widget snapshots and quick actions to Droppy for
    /// iPhone (``CompanionWidgetProviding``). Since 1.35.0.
    public static let companionWidgets: DropletPermission = "companion-widgets"

    /// Every capability this SDK build knows.
    ///
    /// **Not exhaustive at runtime.** A bundle built against a newer SDK may
    /// declare a string that is not in here, and that is a supported state:
    /// the host treats it as not granted and the droplet still loads. Use this
    /// to render a capability list or to split declared strings into known and
    /// unknown; never to validate a manifest closed.
    public static let known: [DropletPermission] = [
        .notchSurface, .hud, .shelfRead, .shelfWrite, .mediaRead, .mediaTransport,
        .networkClient, .networkServer, .appleEvents, .accessibility, .screenCapture,
        .microphone, .speechRecognition, .camera, .contacts, .calendars, .reminders, .fullDiskAccessProbe,
        .globalShortcuts, .downloads, .menuBar, .lockScreen,
        .clipboardRead, .clipboardWrite, .catalogRead, .catalogActivate, .catalogCommands,
        .notchBanner, .soundPlayback, .shelfSurface, .entitlementsRead, .expandedSurface,
        .documentSessions, .hostInteractionSuppression, .launcher, .desktopBackdrop, .ai,
        .thunderstorm, .commandCenter, .fileTrayActions, .clipboardActions,
        .transformActions, .companionWidgets
    ]

    /// Whether ``known`` contains this capability, meaning this SDK build
    /// understands it.
    public var isKnown: Bool { Self.known.contains(self) }
}
