//
//  DropletServices.swift
//  DroppyKit
//
//  Everything a droplet can ask the host to do.
//
//  Each service is a protocol so the real app and the local harness can both
//  satisfy it: Droppy implements them against its own managers, and
//  `DroppyKitHarness` implements them against an in-memory simulation. A
//  droplet that only ever touches `host.<service>` therefore runs unchanged in
//  both, which is the entire point of the harness.
//
//  Every service is `@MainActor`. Droplets are main-actor isolated (see
//  ``Droplet``), and so is Droppy's UI, so an async hop between them would buy
//  nothing but a race.
//

import Foundation
import Combine
import SwiftUI

// MARK: - Preferences

/// Persistent, droplet-scoped settings.
///
/// Keys are automatically namespaced to `droplet.<your-id>.<key>` in Droppy's
/// own preferences domain, so two droplets can both store `"interval"` without
/// colliding, and a droplet can never read or overwrite a host preference or
/// another droplet's. That namespacing is why ``DropletID`` forbids `.` - see
/// the charset note on ``DropletID/isValid(_:)``.
///
/// Settings survive being disabled and re-enabled, and survive an update.
/// Removing a droplet does not erase them either, so a user who removes and
/// reinstalls finds their configuration intact.
@MainActor public protocol DropletPreferencesService: AnyObject {
    /// Reads a stored value, or `nil` when the key was never written.
    func value<Value: Codable>(forKey key: String, as type: Value.Type) -> Value?

    /// Writes a value. Pass `nil` to clear the key.
    func setValue<Value: Codable>(_ value: Value?, forKey key: String)

    /// Whether the key currently holds a value.
    func hasValue(forKey key: String) -> Bool

    /// Removes every key this droplet has written.
    func removeAll()

    /// Fires after any of this droplet's keys changes, including changes made
    /// from the droplet's own settings pane.
    var didChange: AnyPublisher<String, Never> { get }

    /// The droplet's own `UserDefaults` suite (DroppyKit 1.23.0), for code
    /// and libraries that need a `UserDefaults` rather than ``value(forKey:as:)``.
    ///
    /// Inside Droppy it is a suite of the droplet's own, never Droppy's
    /// defaults domain, and ``removeAll()`` clears it too. Never write
    /// `UserDefaults.standard`: inside Droppy that is Droppy's own settings.
    ///
    /// `@AppStorage` reads `UserDefaults.standard` unless told otherwise, and
    /// Droppy never switches it for you (a droplet whose settings are already
    /// saved there would lose them). Opt in at the root of EVERY view you hand
    /// Droppy (the widget, the settings pane and its pages and toolbar, the
    /// live activity's accessories, a takeover), so they all read one store:
    ///
    /// ```swift
    /// SalesWidget(model: model)
    ///     .defaultAppStorage(host.preferences.userDefaults)
    /// ```
    ///
    /// Moving settings a droplet already saved under `UserDefaults.standard`
    /// is the droplet's own one-time copy: read each of its keys from there
    /// once, write it here, and remove it there.
    ///
    /// Available from DroppyKit 1.23.0.
    var userDefaults: UserDefaults { get }
}

public extension DropletPreferencesService {
    /// Reads a value, falling back to `defaultValue` when the key is unset.
    func value<Value: Codable>(forKey key: String, default defaultValue: Value) -> Value {
        value(forKey: key, as: Value.self) ?? defaultValue
    }

    /// Default for a host that has no suite to give (the harness): the
    /// process's standard defaults, which in the harness are the harness's
    /// own.
    var userDefaults: UserDefaults { .standard }
}

// MARK: - Environment

/// What sits in the middle of a display's top edge, inside the closed shape
/// Droppy draws there (1.22.0). Read it from
/// ``DropletNotchGeometry/cutout``.
///
/// Not frozen: a later Mac may bring another kind of camera cutout. Switch
/// with `@unknown default` and treat an unknown case as ``notch``: keep
/// ``DropletNotchGeometry/closedWidth`` clear in the middle of a strip.
public enum DropletDisplayCutout: Sendable {
    /// No hardware inside the shape: the island on a display without a
    /// camera cutout, the island a notched Mac is set to draw below its
    /// camera, or a notch drawn on a display without one. Nothing in the
    /// middle is hidden.
    case none
    /// A camera notch, every notched MacBook since 2021: the closed shape is
    /// drawn around it, flush with the screen's top edge.
    case notch
    /// The camera island of the MacBook Pro with an OLED display: a small
    /// camera pill a few points below the screen's top edge, in place of a
    /// notch. Droppy is always the island on that display, and the resting
    /// island is the pill itself.
    case cameraIsland
}

/// How Droppy lays out a compact row and a HUD strip on one display
/// (1.22.0), read from ``DropletNotchGeometry/compactShell``. It is the
/// shell Droppy draws, which the hardware alone does not decide: the user
/// picks Notch or Dynamic Island per display, so a display with no camera
/// can still draw a notch, and a notched Mac can draw the island below its
/// camera.
///
/// Not frozen: switch with `@unknown default` and treat an unknown case as
/// ``islandCapsule``.
public enum DropletCompactShell: Sendable {
    /// A notch-styled shell, with or without a camera inside it: content sits
    /// in two wings either side of the cutout, and the shell's concave
    /// shoulders take ``DroppyLiveActivityMetrics/wingCornerCompensation``
    /// at its outer edges. Pass `usesNotchStyle: true` to the metrics.
    case notchWings
    /// The floating island: one centred row inside a capsule, no cutout to
    /// keep clear. Pass `usesNotchStyle: false`.
    case islandCapsule
    /// The camera island: the island's capsule with the camera pill in its
    /// middle, so content takes two wings either side of
    /// ``DropletNotchGeometry/closedWidth`` plus Droppy's clearance, with the
    /// island's convex edges (no shoulder compensation). Pass
    /// `usesNotchStyle: false`.
    case islandWings

    /// Whether content is split into two wings around a cutout: true for
    /// ``notchWings`` and ``islandWings``.
    public var splitsAroundCutout: Bool {
        switch self {
        case .notchWings, .islandWings: return true
        case .islandCapsule: return false
        }
    }

    /// Whether the shell is notch-styled, the `usesNotchStyle` the metrics
    /// take (``DroppyLiveActivityMetrics/symmetricPadding(iconSize:notchHeight:usesNotchStyle:)``,
    /// ``DroppyShellMetrics/shelfContentInsets(usesNotchStyle:notchHeight:)``).
    public var usesNotchStyle: Bool { self == .notchWings }
}

/// How the notch surface is physically shaped on one display.
///
/// What `closedWidth` and `closedHeight` measure depends on ``cutout``:
///
/// - ``DropletDisplayCutout/notch``: the closed notch, the width of the
///   camera housing Droppy draws around and its height from the screen's
///   top edge. Keep `closedWidth` clear in the middle of a HUD strip.
/// - ``DropletDisplayCutout/cameraIsland``: the camera pill itself, 58 by
///   31 points on the 16-inch MacBook Pro, centred, ``cutoutTopInset``
///   below the screen's top edge, a capsule (its corner radius is half
///   `closedHeight`). It is the closed shape: the resting island is the
///   pill, and the compact row and a HUD strip are capsules 2 points
///   taller, on the same floor; an expanded surface starts 2.5 points above
///   the pill. Droppy keeps 6 points more on each side of it clear
///   (``DroppyShellMetrics/cameraIslandContentClearance``), so its own
///   wings straddle `closedWidth` plus 12; a strip that leaves `closedWidth`
///   free between its leading and trailing content never draws over the
///   camera.
/// - ``DropletDisplayCutout/none``: nothing to keep clear. The two sizes
///   are the notch Droppy would draw on that display, not the island's
///   pill, and `closedHeight` is 0 on a display without a camera cutout:
///   lay an island out from the size your view is given.
///
/// ``isHardwareNotch`` is true for both kinds of camera cutout: the camera
/// island is hardware a strip keeps clear, the way it keeps a notch clear.
public struct DropletNotchGeometry: Sendable, Equatable {
    /// Width of the closed shape's cutout, in points: the notch, or the
    /// camera island's pill. See the type's discussion for each ``cutout``.
    public let closedWidth: CGFloat
    /// Height of the closed shape's cutout, in points: the notch from the
    /// screen's top edge, or the camera island's pill, which starts
    /// ``cutoutTopInset`` below it.
    public let closedHeight: CGFloat
    /// Corner radius the host rounds its expanded surfaces to: on an island
    /// the user's Island corners choice (Apple's 32 by default, 44 for
    /// Rounded), under a notch the notch shelf's 40.
    public let cornerRadius: CGFloat
    /// Whether this display has a camera cutout Droppy draws around: a
    /// notch or a camera island (``cutout``). `false` means the host is
    /// drawing a shape with no hardware in it, a simulated island near the
    /// top edge.
    public let isHardwareNotch: Bool
    /// The display this geometry describes.
    public let displayID: UInt32
    /// What the closed shape is drawn around (1.22.0). A geometry made with
    /// the original initializer reads ``DropletDisplayCutout/notch`` when
    /// `isHardwareNotch` is true and ``DropletDisplayCutout/none`` when it is
    /// not.
    public let cutout: DropletDisplayCutout
    /// The gap between the screen's top edge and the cutout's top, in points
    /// (1.22.0): 8.5 for the camera island on the 16-inch MacBook Pro, where
    /// the pill starts that far down, and 0 for a notch, which starts at the
    /// edge, and for ``DropletDisplayCutout/none``. On the camera island a
    /// compact row starts 2 points above the pill and an expanded surface 2.5
    /// points above it, so inside an expanded card the pill's floor sits
    /// 2.5 + ``closedHeight`` under the card's top
    /// (``DroppyShellMetrics/expandedHUDContentInsets(cameraIslandHeight:)``).
    public let cutoutTopInset: CGFloat
    /// The height Droppy draws the compact row and a HUD strip at on this
    /// display, in points (1.22.0): the measured notch on a notched Mac (32
    /// on a MacBook Air, more or less after the user's height calibration),
    /// 2 points taller than the camera pill on the camera island (33 on the
    /// 16-inch), the island's
    /// height plus the user's offset on a floating island, and the
    /// menu-bar-derived silhouette (at most 32) on a notch drawn where there
    /// is no camera. Read it through
    /// ``DroppyLiveActivityMetrics/rowHeight(on:)``.
    public let compactRowHeight: CGFloat
    /// How the compact row and a HUD strip are laid out on this display
    /// (1.22.0): in wings around a notch, in one island row, or in wings
    /// around the camera island's pill. See ``DropletCompactShell``.
    public let compactShell: DropletCompactShell

    /// Creates a geometry from the original facts. The cutout follows
    /// `isHardwareNotch` (``DropletDisplayCutout/notch`` or
    /// ``DropletDisplayCutout/none``) and its top inset is 0; a host
    /// describing a camera island uses
    /// ``init(closedWidth:closedHeight:cornerRadius:cutout:cutoutTopInset:displayID:)``.
    /// The compact row is `closedHeight` tall in wings around a notch, and
    /// ``DroppyLiveActivityMetrics/rowHeight`` tall in one island row
    /// without one.
    public init(
        closedWidth: CGFloat,
        closedHeight: CGFloat,
        cornerRadius: CGFloat,
        isHardwareNotch: Bool,
        displayID: UInt32
    ) {
        self.closedWidth = closedWidth
        self.closedHeight = closedHeight
        self.cornerRadius = cornerRadius
        self.isHardwareNotch = isHardwareNotch
        self.displayID = displayID
        let cutout: DropletDisplayCutout = isHardwareNotch ? .notch : .none
        self.cutout = cutout
        self.cutoutTopInset = 0
        self.compactShell = Self.typicalShell(for: cutout)
        self.compactRowHeight = Self.typicalRowHeight(for: cutout, closedHeight: closedHeight)
    }

    /// Creates a geometry that names its cutout (1.22.0). `isHardwareNotch`
    /// is true for every cutout but ``DropletDisplayCutout/none``. The
    /// compact row is derived from the cutout: the pill's height plus 2 in wings on
    /// the camera island, `closedHeight` in wings around a notch, and
    /// ``DroppyLiveActivityMetrics/rowHeight`` in one island row without a
    /// cutout. A host that knows the shell it draws uses
    /// ``init(closedWidth:closedHeight:cornerRadius:cutout:cutoutTopInset:compactRowHeight:compactShell:displayID:)``.
    /// Constructed by hosts, read by droplets.
    public init(
        closedWidth: CGFloat,
        closedHeight: CGFloat,
        cornerRadius: CGFloat,
        cutout: DropletDisplayCutout,
        cutoutTopInset: CGFloat,
        displayID: UInt32
    ) {
        self.init(
            closedWidth: closedWidth,
            closedHeight: closedHeight,
            cornerRadius: cornerRadius,
            cutout: cutout,
            cutoutTopInset: cutoutTopInset,
            compactRowHeight: Self.typicalRowHeight(for: cutout, closedHeight: closedHeight),
            compactShell: Self.typicalShell(for: cutout),
            displayID: displayID
        )
    }

    /// Creates a geometry with the compact row the host really draws on
    /// this display (1.22.0): its height and its shell, which follow the
    /// user's Notch or Dynamic Island choice and the height calibration as
    /// well as the hardware. Constructed by hosts, read by droplets.
    public init(
        closedWidth: CGFloat,
        closedHeight: CGFloat,
        cornerRadius: CGFloat,
        cutout: DropletDisplayCutout,
        cutoutTopInset: CGFloat,
        compactRowHeight: CGFloat,
        compactShell: DropletCompactShell,
        displayID: UInt32
    ) {
        self.closedWidth = closedWidth
        self.closedHeight = closedHeight
        self.cornerRadius = cornerRadius
        self.isHardwareNotch = cutout != .none
        self.displayID = displayID
        self.cutout = cutout
        self.cutoutTopInset = cutoutTopInset
        self.compactRowHeight = compactRowHeight
        self.compactShell = compactShell
    }

    /// The shell a geometry without one reads: wings around a camera,
    /// one island row without one.
    private static func typicalShell(for cutout: DropletDisplayCutout) -> DropletCompactShell {
        switch cutout {
        case .cameraIsland: return .islandWings
        case .notch: return .notchWings
        case .none: return .islandCapsule
        }
    }

    /// The compact row a geometry without one reads: the cutout's own height
    /// where there is one, the typical row without.
    private static func typicalRowHeight(for cutout: DropletDisplayCutout, closedHeight: CGFloat) -> CGFloat {
        switch cutout {
        case .cameraIsland:
            // Apple's compact activity is 2 points taller than the pill.
            return closedHeight > 0 ? closedHeight + 2 : DroppyLiveActivityMetrics.rowHeight
        case .notch:
            return closedHeight > 0 ? closedHeight : DroppyLiveActivityMetrics.rowHeight
        case .none:
            return DroppyLiveActivityMetrics.rowHeight
        }
    }
}

/// Read-only facts about the host and the machine it is running on.
@MainActor public protocol DropletEnvironmentService: AnyObject {
    /// Marketing version of the running Droppy, for example `"15.2.2"`.
    var appVersion: String { get }

    /// Whether this process is the local development harness rather than
    /// Droppy itself. Prefer feature detection over branching on this; it
    /// exists for diagnostics and for demo data in previews.
    var isHarness: Bool { get }

    /// Base URL for callbacks to this droplet in this host, or `nil` when
    /// external URL delivery is unavailable. Append your route, for example
    /// `dropletCallbackURL?.appendingPathComponent("settings")`, instead of
    /// hardcoding Droppy's scheme. Playground uses its own scheme so replies
    /// reach the development app. Requires API 1.20.0.
    var dropletCallbackURL: URL? { get }

    /// Geometry of the notch surface the droplet is currently rendered on.
    var notchGeometry: DropletNotchGeometry { get }

    /// The appearance on the target display described by `notchGeometry`.
    /// Every shell is Dark: a physical-notch shell, an island and the notch
    /// shape on a display without a camera, in either system appearance.
    /// This service is shared by all of a droplet's views. A view mounted on
    /// several displays uses its inherited `colorScheme` or adaptive colour
    /// tokens for drawing, so each mount resolves its own appearance.
    var surfaceAppearance: DropletSurfaceAppearance { get }

    /// A private, per-droplet directory that persists across updates. Create
    /// it lazily; the host guarantees the parent exists.
    var containerDirectory: URL { get }

    /// Fires whenever `notchGeometry` or `surfaceAppearance` changes.
    var didChange: AnyPublisher<Void, Never> { get }
}

public extension DropletEnvironmentService {
    var dropletCallbackURL: URL? { nil }
}

/// The appearance Droppy is drawing its surfaces in.
public enum DropletSurfaceAppearance: String, Sendable, Codable {
    /// Dark chrome: every shell, on every display and in either system
    /// appearance.
    case dark
    /// Light chrome. Droppy no longer reports it, since every shell is dark;
    /// it stays so droplets that switch on it keep compiling, and the
    /// harness can still simulate it.
    case light
}

// MARK: - HUD

/// How loudly a HUD asks for attention.
///
/// Droppy queues droplet HUDs first in, first out within a band, so no HUD
/// ever replaces another one that is on screen or waiting. A higher band goes
/// to the front of the queue, and takes the notch from a lower one once that
/// one has had its minimum time on screen; the one it displaced comes back
/// afterwards with the time it had left. See <doc:HUDsAndNotifications>.
public enum DropletHUDPriority: Int, Sendable, Codable, Comparable {
    /// Waits for every `.normal` and `.high` HUD.
    case low = 0
    /// The normal band. Waits its turn behind other `.normal` HUDs.
    case normal = 500
    /// Goes ahead of `.normal`, for something the user acted on directly.
    ///
    /// Droppy honours it only right after a user action addressed to your
    /// droplet: a click inside its widget, HUD card or takeover, one of its
    /// shortcuts, or a click on one of its notifications, within about a
    /// second. A key press does not count. Presented from a timer or a
    /// network reply, it is treated as `.normal`.
    case high = 1000

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A transient HUD to show in the notch.
///
/// Droppy owns the queue, the motion and, when you use the strip and card
/// initializers (1.23.0), the layout: see <doc:HUDsAndNotifications>.
public struct DropletHUDRequest {
    /// Stable id. A second request with the same id replaces the first in
    /// place instead of queueing behind it.
    ///
    /// A request with a different id is a different HUD and waits its turn,
    /// whoever presented the one on screen, your own droplet included.
    public let id: String
    /// How long the HUD stays up. `nil` keeps it until it is replaced or the
    /// droplet dismisses it.
    ///
    /// A HUD with no duration outlasts the shelf: opened over it, the shelf
    /// covers it, and it comes back out of the notch when the shelf closes. A
    /// HUD with a duration is retired when the shelf opens, like Droppy's own
    /// passive toasts, because its moment has passed by the time it closes.
    ///
    /// Droppy keeps a droplet's HUD on screen for 30 seconds at the most,
    /// counted from when it first appeared (time it spent displaced by
    /// another HUD included, time under the open shelf not), however you set this: a `nil` HUD and a longer
    /// duration are taken down then, the way the timer would, unless the
    /// pointer is on its card. Presenting that id again is refused until you
    /// call ``DropletHUDService/dismiss(id:)`` for it. Work that runs longer
    /// is a live activity. A HUD with no duration also gives the notch, after
    /// a second, to a timed HUD of its own band and comes back after it. A HUD waiting in the queue keeps its place for its own
    /// duration (at least 4 seconds), and a `nil` one for those 30 seconds.
    public let duration: TimeInterval?
    /// Priority band.
    public let priority: DropletHUDPriority
    /// Spoken description for VoiceOver.
    public let accessibilityLabel: String
    /// The HUD's content. Built on demand and may be rebuilt on layout
    /// changes, so keep it a pure function of your model.
    ///
    /// `@Sendable` is explicit rather than inferred. A host compiled with
    /// approachable concurrency (SE-0434) treats every global-actor-isolated
    /// function type as `@Sendable` already, while this module's interface is
    /// emitted without that feature. Leaving it implicit therefore made the
    /// two spellings of the SAME type disagree across the module boundary, and
    /// Droppy's own conformance to this protocol failed to compile with a
    /// "sendability of function types does not match" error that named no
    /// difference a reader could see. Written out, it means one thing
    /// everywhere.
    public let makeContent: @MainActor @Sendable () -> AnyView

    /// The card this HUD grows into, or `nil` when it only has the strip.
    ///
    /// Droppy's own HUDs come in both shapes. A Wi-Fi chip is a strip and never
    /// anything else; a low battery and a pair of AirPods start as a strip and
    /// grow into a card with a title, a description and controls. The second
    /// shape is not a different HUD - same id, same slot, same surface - so it
    /// is the same request, and which one is on screen is one Bool.
    public let makeExpandedContent: (@MainActor @Sendable () -> AnyView)?

    /// Whether the card is showing rather than the strip.
    ///
    /// Drive this from your own state and re-present with the SAME id: a second
    /// request with an id already on screen replaces the first in place, which
    /// is what makes the strip morph into the card on the host's own spring
    /// rather than dismissing and re-presenting as two HUDs.
    ///
    /// A droplet HUD is mounted exactly like Droppy's own battery HUD, so its
    /// appearance, this morph and its close are Droppy's own motion. Neither
    /// `content` nor `expanded` takes an entrance transition of its own; swaps
    /// inside them use ``DroppyTransition``.
    public let isExpanded: Bool

    /// Height the card wants, in points, or `nil` for the host's standard
    /// expanded height.
    ///
    /// The host adds the notch cutout itself, so this is the CONTENT height -
    /// the same number Droppy's own expanded HUDs state. On the camera island
    /// it reserves the camera pill above the content the same way. It is
    /// clamped: a card taller than the surface can show is refused down to
    /// what fits.
    public let expandedContentHeight: CGFloat?

    /// The strip's two halves, laid out by the host around the camera
    /// cutout, when the request was made with a host-laid-out strip
    /// (``init(id:duration:priority:accessibilityLabel:leading:trailing:)``).
    /// `nil` for a free-form ``makeContent`` strip.
    ///
    /// Available from DroppyKit 1.23.0.
    public let strip: DropletHUDStrip?

    /// The card as data, drawn by the host in the layout of Droppy's own
    /// battery and No Internet cards, when the request was made with
    /// ``init(id:duration:priority:accessibilityLabel:card:isExpanded:leading:trailing:)``.
    /// `nil` for a free-form card.
    ///
    /// Available from DroppyKit 1.23.0.
    public let card: DropletHUDCard?

    public init(
        id: String,
        duration: TimeInterval? = 2.0,
        priority: DropletHUDPriority = .normal,
        accessibilityLabel: String,
        @ViewBuilder content: @escaping @MainActor @Sendable () -> some View
    ) {
        self.id = id
        self.duration = Self.normalizedDuration(duration)
        self.priority = priority
        self.accessibilityLabel = accessibilityLabel
        self.makeContent = { AnyView(content()) }
        self.makeExpandedContent = nil
        self.isExpanded = false
        self.expandedContentHeight = nil
        self.strip = nil
        self.card = nil
    }

    /// Creates a HUD that has both shapes.
    ///
    /// A separate initializer rather than defaulted parameters on the one
    /// above: this module is resilient, so adding parameters to an existing
    /// initializer would change its symbol and break every droplet already
    /// compiled against it.
    public init(
        id: String,
        duration: TimeInterval? = 2.0,
        priority: DropletHUDPriority = .normal,
        accessibilityLabel: String,
        isExpanded: Bool,
        expandedContentHeight: CGFloat? = nil,
        @ViewBuilder content: @escaping @MainActor @Sendable () -> some View,
        @ViewBuilder expanded: @escaping @MainActor @Sendable () -> some View
    ) {
        self.id = id
        self.duration = Self.normalizedDuration(duration)
        self.priority = priority
        self.accessibilityLabel = accessibilityLabel
        self.makeContent = { AnyView(content()) }
        self.makeExpandedContent = { AnyView(expanded()) }
        self.isExpanded = isExpanded
        self.expandedContentHeight = Self.normalizedExpandedHeight(expandedContentHeight)
        self.strip = nil
        self.card = nil
    }

    /// The memberwise form the template initializers (1.23.0) build on.
    init(
        id: String,
        duration: TimeInterval?,
        priority: DropletHUDPriority,
        accessibilityLabel: String,
        strip: DropletHUDStrip,
        card: DropletHUDCard?,
        isExpanded: Bool
    ) {
        self.id = id
        self.duration = Self.normalizedDuration(duration)
        self.priority = priority
        self.accessibilityLabel = accessibilityLabel
        // What a host that knows nothing of templates draws: the two halves
        // at the strip's ends, and the card's fallback (the harness's HUD
        // page). Droppy draws `strip` and `card` itself.
        self.makeContent = { @MainActor in AnyView(DropletHUDStripFallback(strip: strip)) }
        if let card {
            self.makeExpandedContent = { @MainActor in AnyView(DropletHUDCardFallback(card: card)) }
        } else {
            self.makeExpandedContent = nil
        }
        self.isExpanded = isExpanded && card != nil
        self.expandedContentHeight = nil
        self.strip = strip
        self.card = card
    }

    /// Whether the host should draw the card rather than the strip.
    ///
    /// Both have to be true: a request that says it is expanded but ships no
    /// card is a strip, not an empty card.
    public var showsExpandedContent: Bool {
        isExpanded && makeExpandedContent != nil
    }

    private static func normalizedDuration(_ value: TimeInterval?) -> TimeInterval? {
        guard let value, value.isFinite else { return nil }
        return max(0, value)
    }

    private static func normalizedExpandedHeight(_ value: CGFloat?) -> CGFloat? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }
}

/// Presents transient HUDs on the notch surface.
///
/// Requires the `hud` capability.
@MainActor public protocol DropletHUDService: AnyObject {
    /// Shows a HUD. Returns `false` when the host refused it: the droplet
    /// lacks the `hud` capability, the shelf is open on that display, or the
    /// droplet is over its HUD budget (a handful of new HUDs a minute, a few
    /// waiting at a time).
    ///
    /// `true` means Droppy took the request, not that it is on screen this
    /// frame: it may wait in the queue behind another HUD, a notification
    /// banner, or a meeting or recording that owns the notch. See
    /// <doc:HUDsAndNotifications>.
    @discardableResult
    func present(_ request: DropletHUDRequest) -> Bool

    /// Takes down a HUD this droplet presented. Does nothing when the id is
    /// not currently showing.
    func dismiss(id: String)
}

// MARK: - Shelf

/// Opens and closes Droppy's shelf, and reveals this droplet's widgets in it.
///
/// Requires the `shelf-read` capability to observe and `shelf-write` to act.
@MainActor public protocol DropletShelfService: AnyObject {
    /// Whether the shelf is currently expanded.
    var isExpanded: Bool { get }

    /// The widget currently shown alone on the shelf, if any. `nil` while the
    /// shelf is closed or showing a paired row.
    var soloWidgetID: ShelfWidgetID? { get }

    /// Opens the shelf, optionally showing one of this droplet's widgets
    /// alone. Returns `false` when the host refused.
    ///
    /// Right after a user action addressed to your droplet (its shortcut, a
    /// click inside its widget, HUD card or takeover) the shelf
    /// opens at once. Otherwise Droppy refuses while the user is working in
    /// the open shelf (the pointer on it, typing in it, another droplet's
    /// takeover on it), during a file drag and while they reply to a
    /// notification, so a timer can never swap the shelf away from what they
    /// are looking at. While a notification banner is up the open waits for
    /// it to finish and returns `true`; it is dropped if the banner is still
    /// up 15 seconds later.
    @discardableResult
    func open(revealing widgetID: ShelfWidgetID?) -> Bool

    /// Asks the host to make the shelf panel key so a text field in one of
    /// this droplet's widgets receives keystrokes.
    ///
    /// Accepted only while one of this droplet's widgets is on the expanded
    /// shelf and that widget declared ``ShelfWidgetFocusPolicy/keyboardFocusable``.
    /// Returns `false` when the shelf is closed, none of the droplet's
    /// widgets is showing, the widget is not keyboard-focusable, the
    /// capability is missing, or the panel could not become key.
    ///
    /// Call it when the field appears, from the view's `onAppear` or the
    /// action that navigates to it. The host then keeps the panel eligible
    /// for the keyboard for as long as that widget stays on the shelf, even
    /// while the droplet's own page is open in Settings; there is nothing to
    /// release. A widget that opens alone is promoted by the host on its own,
    /// so a single field the user types into the instant the widget opens
    /// needs only the focus policy.
    ///
    /// Requires `shelf-write`, and DroppyKit 1.10.0: declare `minAPI` 1.10.0
    /// when a droplet calls this method.
    @discardableResult
    func requestKeyboardFocus() -> Bool

    /// Closes the shelf if this droplet opened it.
    func close()

    /// Asks the host to re-measure a widget whose content changed size. Call
    /// this after your model changes the size your view reports, not on every
    /// keystroke.
    ///
    /// The host re-reads this droplet's
    /// ``ShelfWidgetProviding/widgetDescriptors`` and re-lays the open shelf
    /// out when what they declare changed; a call that changed nothing moves
    /// nothing. It names a widget the droplet already declares: one it does
    /// not is refused. A droplet whose state broadcasts reach the host (see
    /// ``ShelfWidgetProviding``) is re-read on those too, so this call is for
    /// a size change the host cannot otherwise hear about.
    func invalidateLayout(for widgetID: ShelfWidgetID)

    /// Fires when the shelf opens, closes, or swaps widgets.
    var didChange: AnyPublisher<Void, Never> { get }

    /// Keeps the expanded shelf from closing on its own while one of this
    /// droplet's widgets is on it.
    ///
    /// For a widget the user watches rather than touches: a teleprompter
    /// reading out, a timer counting down, a live transcript. The shelf
    /// normally closes a moment after the pointer leaves it and on any click
    /// outside it; while this is on, neither closes it, and it stays on screen
    /// over a full-screen app. The user can still close it: Droppy draws its
    /// floating close button below the shelf for as long as the hold counts, a
    /// swipe up and the shelf shortcut still work, and so does ``close()``.
    ///
    /// The hold only counts while one of your widgets is actually showing on
    /// the expanded shelf, so a hold you forget to release cannot pin the
    /// user's other widgets open. Release it the moment the work that needed
    /// it ends; the host also releases it when the droplet deactivates.
    ///
    /// Requires `shelf-write`, and DroppyKit 1.5.0: declare `minAPI` 1.5.0,
    /// because a droplet that calls it cannot load in an older host. Returns
    /// `false` when the host refused, which is also what a host that does not
    /// implement holds answers.
    @discardableResult
    func setHoldsOpen(_ holdsOpen: Bool) -> Bool

    /// Whether this droplet currently asks the shelf to stay open.
    var holdsOpen: Bool { get }
}

public extension DropletShelfService {
    /// A host that predates explicit shelf focus refuses the request.
    @discardableResult
    func requestKeyboardFocus() -> Bool { false }

    /// A host that does not implement holds refuses every one.
    @discardableResult
    func setHoldsOpen(_ holdsOpen: Bool) -> Bool { false }

    /// A host that does not implement holds never holds.
    var holdsOpen: Bool { false }
}

// MARK: - Live activity

/// Drives this droplet's live activity.
///
/// A droplet publishes ``LiveActivityProviding/liveActivityState``; the host
/// decides which activity wins the compact seat. This service is the imperative
/// half: it reports which seat, if any, the droplet currently holds, and lets
/// the droplet stand down voluntarily.
@MainActor public protocol DropletLiveActivityService: AnyObject {
    /// The seat this droplet currently occupies.
    var seat: DropletLiveActivitySeat { get }

    /// Gives up the seat until the droplet publishes a new state. Use this
    /// when the underlying task finished and the state publisher has not
    /// caught up yet.
    func yield(reason: DropletLiveActivityYieldReason)

    /// Fires whenever `seat` changes.
    var seatDidChange: AnyPublisher<DropletLiveActivitySeat, Never> { get }
}

// MARK: - Expanded surface

/// Presents and dismisses expanded (takeover) surfaces on the notch.
///
/// Requires the `expanded-surface` capability.
@MainActor public protocol DropletNotchSurfaceService: AnyObject {
    /// Presents an expanded surface this droplet declared. Returns the live
    /// presentation, or `nil` when the host refused.
    @discardableResult
    func presentExpandedSurface(
        _ request: ExpandedSurfacePresentationRequest
    ) -> ExpandedSurfacePresentation?

    /// Takes down a surface this droplet presented.
    func dismissExpandedSurface(_ id: ExpandedSurfaceID)

    /// Every expanded surface currently on screen, including other droplets'.
    var expandedState: DropletExpandedShelfState { get }

    /// Fires when any expanded surface is presented or dismissed.
    var didChange: AnyPublisher<Void, Never> { get }
}

/// What the host's expanded shelf is currently showing.
public struct DropletExpandedShelfState: Sendable, Equatable {
    /// The presentation currently on screen, if any.
    public let current: ExpandedSurfacePresentation?
    /// Whether the shelf is mid-animation. Avoid measuring during a transition.
    public let isTransitioning: Bool

    public init(current: ExpandedSurfacePresentation? = nil, isTransitioning: Bool = false) {
        self.current = current
        self.isTransitioning = isTransitioning
    }
}

// MARK: - Shortcuts

/// A key equivalent, as the user recorded it.
public struct DropletKeyboardShortcut: Sendable, Equatable, Codable {
    /// Virtual key code.
    public let keyCode: UInt16
    /// Modifier mask, as `NSEvent.ModifierFlags.rawValue`.
    ///
    /// Build it from AppKit, not from Carbon:
    /// `NSEvent.ModifierFlags([.control, .option, .command]).rawValue`. The
    /// host stores this straight into its own `SavedShortcut` and reads it
    /// back with `NSEvent.ModifierFlags(rawValue:)`, so a Carbon mask
    /// (`controlKey`, `optionKey`, …) resolves to different flags - usually
    /// to none at all, which binds the bare key and swallows it system-wide.
    public let modifiers: UInt

    public init(keyCode: UInt16, modifiers: UInt) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// Registers global keyboard shortcuts the user can rebind in Droppy's
/// Settings, Shortcuts page.
///
/// Requires the `global-shortcuts` capability.
@MainActor public protocol DropletShortcutsService: AnyObject {
    /// Declares a shortcut. The `id` is namespaced to the droplet. `title` is
    /// what the user sees in Settings. `defaultShortcut` is only a suggestion;
    /// the host drops it when it collides with an existing binding.
    func register(
        id: String,
        title: String,
        defaultShortcut: DropletKeyboardShortcut?,
        handler: @escaping @MainActor @Sendable () -> Void
    )

    /// Removes a shortcut this droplet registered. Called for you on
    /// ``Droplet/deactivate()``, so you only need this to retire one early.
    func unregister(id: String)

    /// The binding currently attached to one of your shortcut ids.
    func currentShortcut(id: String) -> DropletKeyboardShortcut?
}

/// One shortcut a droplet keeps itself, listed on Droppy's Shortcuts page.
///
/// For a droplet that runs its own hotkeys rather than registering them with
/// ``DropletShortcutsService``: the entry is how Droppy reads the binding,
/// records a new one with its own recorder and bubble, and hands it back.
/// Every shortcut in Droppy is set on its Shortcuts page and nowhere else, so
/// a droplet lists every binding it can hold here, not only the bound ones.
public struct DropletShortcutEntry: Identifiable {
    /// Stable across launches: it is the row's search anchor.
    public let id: String
    public let title: String
    /// The explanation in the row's info tip.
    public let subtitle: String?
    /// Consecutive entries with the same group share one titled card.
    public let group: String?
    /// The chord, or `nil` when unbound or bound to something a chord cannot
    /// say (see `displayTitle`).
    public let shortcut: @MainActor () -> DropletKeyboardShortcut?
    /// Stores the user's chord, or clears the binding with `nil`.
    public let setShortcut: @MainActor (DropletKeyboardShortcut?) -> Void
    /// The row's title for a binding that is not a chord (a double tap).
    public let displayTitle: (@MainActor () -> String?)?
    /// Refuses a chord the droplet already uses for something else.
    public let isTaken: (@MainActor (DropletKeyboardShortcut) -> Bool)?
    /// Told when the bubble opens and closes, so the droplet can pause its own
    /// hotkeys while one is being pressed.
    public let onRecordingChanged: (@MainActor (Bool) -> Void)?
    /// Restores the droplet's default binding. `nil` when there is none.
    public let reset: (@MainActor () -> Void)?

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        group: String? = nil,
        shortcut: @escaping @MainActor () -> DropletKeyboardShortcut?,
        setShortcut: @escaping @MainActor (DropletKeyboardShortcut?) -> Void,
        displayTitle: (@MainActor () -> String?)? = nil,
        isTaken: (@MainActor (DropletKeyboardShortcut) -> Bool)? = nil,
        onRecordingChanged: (@MainActor (Bool) -> Void)? = nil,
        reset: (@MainActor () -> Void)? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.group = group
        self.shortcut = shortcut
        self.setShortcut = setShortcut
        self.displayTitle = displayTitle
        self.isTaken = isTaken
        self.onRecordingChanged = onRecordingChanged
        self.reset = reset
    }
}

/// A droplet whose own shortcuts Droppy lists on its Shortcuts page, in a
/// section with the droplet's name and icon.
///
/// Read each time the page builds, so an entry added or removed in the
/// droplet (a new quicklink, say) shows the next time the page is opened.
/// Needs DroppyKit 1.16.0: declare `minAPI` 1.16.0.
@MainActor public protocol ShortcutsProviding: AnyObject {
    /// Every shortcut the droplet can hold, in the order the page lists them.
    var shortcutEntries: [DropletShortcutEntry] { get }
}

// MARK: - Workspace

/// Things a droplet can ask the system to do on the user's behalf.
@MainActor public protocol DropletWorkspaceService: AnyObject {
    /// Opens a URL in the user's default handler. Returns `false` when the
    /// host refused, which it does for schemes outside `http`, `https`,
    /// `mailto`, and `file` unless the droplet declared them.
    @discardableResult
    func open(_ url: URL) -> Bool

    /// Reveals a file in Finder.
    func revealInFinder(_ url: URL)

    /// Copies plain text to the pasteboard. Requires `clipboard-write`.
    @discardableResult
    func copyToPasteboard(_ text: String) -> Bool

    /// Opens Droppy's Settings on this droplet's own page, the one your
    /// ``SettingsPaneProviding`` pane is drawn on.
    ///
    /// For the "Set up" button on a widget that has nothing to show until the
    /// user configures it. The window comes forward on its own; the shelf is
    /// left to close the way it normally does once the pointer leaves it.
    /// Needs DroppyKit 1.5.0: declare `minAPI` 1.5.0. Returns `false` when the
    /// host refused, for example for a droplet without a settings pane.
    @discardableResult
    func openSettings() -> Bool

    /// Opens Droppy's Settings on the Shortcuts page, narrowed to this
    /// droplet's section, where every shortcut in Droppy is set.
    ///
    /// For the place in a droplet's own settings where a recorder used to
    /// be. Needs DroppyKit 1.16.0: declare `minAPI` 1.16.0. Returns `false`
    /// when the host refused.
    @discardableResult
    func openShortcuts() -> Bool

    /// Opens Droppy's Settings on one of this droplet's own pages, the ones
    /// ``SettingsPagesProviding`` builds, with `title` in the toolbar and
    /// Back leading to the droplet's page.
    ///
    /// For a "Settings…" command of the droplet's own, so it lands where its
    /// Settings live instead of in a window of its own. Needs DroppyKit
    /// 1.13.0: declare `minAPI` 1.13.0. Returns `false` when the host
    /// refused, for example for a droplet that provides no pages.
    @discardableResult
    func openSettingsPage(_ id: String, title: String) -> Bool

    /// Takes Droppy's Settings one step back, the way the toolbar's Back
    /// does, when the page on screen is one of this droplet's own.
    ///
    /// For a page that finishes by itself: an editor's Save or Cancel, a
    /// picker's pick. A page reached through ``openSettingsPage(_:title:)``
    /// or a ``DropletSettingsPageLink`` goes back to the page it was reached
    /// from, with that page's title in the toolbar again. Needs DroppyKit
    /// 1.17.0: declare `minAPI` 1.17.0. Returns `false` when the host
    /// refused, which it does when the page on screen is not this
    /// droplet's.
    @discardableResult
    func goBackInSettings() -> Bool
}

public extension DropletWorkspaceService {
    /// A host that cannot open a droplet's Settings page refuses.
    @discardableResult
    func openSettings() -> Bool { false }

    /// A host older than 1.13.0 has no droplet pages, and refuses.
    @discardableResult
    func openSettingsPage(_ id: String, title: String) -> Bool { false }

    /// A host older than 1.16.0 lists no droplet shortcuts, and refuses.
    @discardableResult
    func openShortcuts() -> Bool { false }

    /// A host older than 1.17.0 cannot step its Settings back for a droplet,
    /// and refuses.
    @discardableResult
    func goBackInSettings() -> Bool { false }
}

// MARK: - Sounds and haptics

/// One of the host's own feedback cues.
public enum DropletFeedbackCue: Sendable {
    /// The soft click Droppy plays when something lands on the shelf.
    case drop
    /// The confirmation used for a completed action.
    case success
    /// The refusal used when an action could not run.
    case failure
    /// A neutral tick, for stepping through values.
    case tick
}

/// Plays Droppy's own sound and haptic feedback, so a droplet feels like the
/// rest of the app instead of inventing its own vocabulary.
@MainActor public protocol DropletFeedbackService: AnyObject {
    /// Plays a cue. Respects the user's Droppy sound and haptics settings, so
    /// this is a no-op when they have turned them off.
    func play(_ cue: DropletFeedbackCue)
}

// MARK: - Permissions

/// Whether the host currently holds a system permission.
public enum DropletPermissionStatus: Sendable, Equatable {
    /// Granted; the capability can be used now.
    case granted
    /// Not yet asked for.
    case notDetermined
    /// The user said no. Send them to System Settings rather than re-asking.
    case denied
    /// The host cannot use this permission at all in its current
    /// configuration.
    case unavailable
}

/// Checks and requests the macOS permissions behind a capability.
///
/// The host owns every TCC prompt: a droplet asks, Droppy prompts. That keeps
/// the prompt attributed to Droppy, which is what the user granted, and it
/// lets Droppy move the notch out of the way so the system alert is not drawn
/// under the shelf that asked for it.
///
/// Ask for system-backed capabilities through here rather than through the
/// framework that owns them directly. This includes `microphone`,
/// `speech-recognition`, `camera`, `contacts`, `calendars` and `reminders`. A
/// droplet runs inside Droppy, so macOS checks Droppy's Info.plist for the
/// usage description, and a request against a host build that does not carry
/// one ends the whole process. The host checks first and answers `.unavailable`
/// instead.
@MainActor public protocol DropletPermissionsService: AnyObject {
    /// Current status for a capability that maps to a system permission.
    func status(for permission: DropletPermission) -> DropletPermissionStatus

    /// Asks the host to request the permission. Returns the resulting status.
    /// Never call this at activation time; ask when the user reaches for the
    /// feature that needs it.
    func request(_ permission: DropletPermission) async -> DropletPermissionStatus

    /// Opens the relevant System Settings pane, for use after `.denied`.
    func openSystemSettings(for permission: DropletPermission)
}

// MARK: - Install state

/// Which of this droplet's pieces the user currently has switched on.
public struct DropletInstallState: Sendable, Equatable {
    /// Whether the droplet is enabled at all.
    ///
    /// Droppy runs only enabled droplets, so this is `true` for as long as
    /// the droplet runs. Droppy after 16.0.1 sets it to `false` just before
    /// the user switches the droplet off or removes it, ahead of
    /// ``Droplet/deactivate()``.
    public let isEnabled: Bool
    /// The widget ids the user has placed on a shelf layout.
    ///
    /// In Droppy after 16.0.1 these are the droplet's widgets on the user's
    /// Custom Shelf, and only widgets the droplet currently declares. One the
    /// user adds in the shelf editor joins at once; one they remove there
    /// leaves when they click Done, since a Cancel puts it back. The
    /// Widgets page lists every widget and is not a placement, and neither is
    /// a widget opened on its own from a favorite or a shortcut: use the
    /// widget view's lifecycle and ``DropletShelfService`` for whether it is
    /// on screen.
    ///
    /// Droppy 16.0.1 and earlier, and Droppy Playground built from them,
    /// always report an empty set, so treat empty as unknown rather than as
    /// "not placed" for as long as you support those versions.
    public let activeWidgetIDs: Set<ShelfWidgetID>

    public init(isEnabled: Bool, activeWidgetIDs: Set<ShelfWidgetID> = []) {
        self.isEnabled = isEnabled
        self.activeWidgetIDs = activeWidgetIDs
    }
}

/// Reports what the user has switched on, so a droplet can avoid doing work
/// for a widget nobody is showing.
///
/// Subscribe to ``statePublisher`` rather than reading ``state`` once in
/// ``Droplet/activate(host:)``: the state can settle just after activation,
/// once Droppy knows which of the widgets you declare are on the shelf.
@MainActor public protocol DropletInstallStateService: AnyObject {
    /// The current state.
    var state: DropletInstallState { get }

    /// Sends the current state when you subscribe, then every change to
    /// `state`, on the main actor. Droppy after 16.0.1 sends a change when the
    /// user places or removes one of your widgets and when the droplet is
    /// about to be switched off; it never sends a value equal to the last.
    /// Droppy 16.0.1 and earlier never send a change.
    var statePublisher: AnyPublisher<DropletInstallState, Never> { get }
}

// MARK: - Logging

/// Severity of a droplet log line.
public enum DropletLogLevel: Int, Sendable, Comparable {
    case debug = 0
    case info = 1
    case notice = 2
    case error = 3

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Writes into Droppy's own log stream, tagged with the droplet id.
///
/// Use this rather than `print`: a droplet runs inside Droppy, and `print`
/// from an installed app goes nowhere a user or a reviewer can find it.
@MainActor public protocol DropletLogService: AnyObject {
    /// Writes one line.
    func log(_ level: DropletLogLevel, _ message: String)
}

public extension DropletLogService {
    /// Writes at `.debug`.
    func debug(_ message: String) { log(.debug, message) }
    /// Writes at `.info`.
    func info(_ message: String) { log(.info, message) }
    /// Writes at `.notice`.
    func notice(_ message: String) { log(.notice, message) }
    /// Writes at `.error`.
    func error(_ message: String) { log(.error, message) }
}
