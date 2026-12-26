//
//  ExpandedSurfaceProviding.swift
//  DroppyKit
//
//  A droplet taking over the whole expanded shelf, rather than occupying a
//  widget slot inside it. The droplet supplies content, a size, and lifecycle;
//  the host owns the mount, the springs, the window, and every piece of its own
//  chrome that has to stand down while a takeover is on screen.
//

import SwiftUI
import Combine

/// Stable identifier of one expanded surface a droplet provides.
public struct ExpandedSurfaceID: RawRepresentable, Hashable, Codable, Sendable,
                                 ExpressibleByStringLiteral, CustomStringConvertible {
    /// The raw string value.
    public let rawValue: String

    /// Creates an identifier from a raw string.
    public init(rawValue: String) { self.rawValue = rawValue }

    /// Creates an identifier from a raw string.
    public init(_ rawValue: String) { self.rawValue = rawValue }

    /// String-literal convenience.
    public init(stringLiteral value: String) { self.rawValue = value }

    public var description: String { rawValue }
}

/// Which of the host's own expanded-shelf behaviors stand down while a
/// takeover is on screen.
///
/// Every option here is a rule the shipping host used to apply by asking one
/// hardcoded question: "is the transcription surface up right now". Seven
/// separate sites asked it, each with its own copy of the answer, and none of
/// them could be reused by a second takeover. Declaring the set turns those
/// seven questions into one descriptor field, which is the same trade
/// ``ShelfWidgetDescriptor`` makes for widget layout: the host keeps one
/// algorithm and the droplet supplies parameters.
///
/// Suppression is a request like everything else here. A host is free to
/// decline one, and a host that has never heard of an option simply does not
/// act on it.
public struct ExpandedSurfaceHostSuppression: OptionSet, Sendable, Hashable {
    /// The raw bit set.
    public let rawValue: Int
    /// Creates a suppression set from raw bits.
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// The host's own shelf widgets, which would otherwise render behind or
    /// beside your content.
    public static let shelfWidgets = ExpandedSurfaceHostSuppression(rawValue: 1 << 0)

    /// The favorites bar along the bottom of the expanded shelf.
    public static let favoritesBar = ExpandedSurfaceHostSuppression(rawValue: 1 << 1)

    /// The floating navigation lane that rides the shelf's bottom edge.
    public static let floatingNavLane = ExpandedSurfaceHostSuppression(rawValue: 1 << 2)

    /// Notification banners, which would otherwise arrive over your content.
    ///
    /// Droppy never honours this from a droplet: no droplet may silence the
    /// user's notifications. It does not need to, either, because a banner
    /// never draws over the open shelf: it waits in the banner queue and
    /// comes out of the notch once the shelf has closed. The bit stays so
    /// droplets that set it, including through ``takeover``, keep compiling.
    public static let notificationBanners = ExpandedSurfaceHostSuppression(rawValue: 1 << 3)

    /// The host's auto-collapse timer. Suppress this for a surface the user is
    /// reading or dictating into rather than pointing at: the timer measures
    /// how long the pointer has been outside the shelf, and a surface nobody
    /// needs to hover collapses out from under them.
    public static let autoCollapse = ExpandedSurfaceHostSuppression(rawValue: 1 << 4)

    /// Dismissal on a click outside the shelf.
    public static let outsideClickDismissal = ExpandedSurfaceHostSuppression(rawValue: 1 << 5)

    /// The host's trackpad swipe gestures over the shelf.
    public static let swipeGestures = ExpandedSurfaceHostSuppression(rawValue: 1 << 6)

    /// Nothing stands down: your content shares the shelf with the host's.
    public static let none: ExpandedSurfaceHostSuppression = []

    /// The full set, for a surface that genuinely owns the shelf until it is
    /// done: the host's content is hidden and none of its dismissal paths fire.
    ///
    /// Ask for this only when your surface has its own visible way out. A
    /// takeover with no close affordance and no host dismissal path is a shelf
    /// the user cannot get rid of, and review rejects it.
    public static let takeover: ExpandedSurfaceHostSuppression = [
        .shelfWidgets, .favoritesBar, .floatingNavLane,
        .notificationBanners, .autoCollapse, .outsideClickDismissal, .swipeGestures
    ]
}

/// Static description of one expanded surface, readable by the host without
/// mounting anything.
public struct ExpandedSurfaceDescriptor: Sendable {
    /// Stable identifier, unique within the droplet.
    public let id: ExpandedSurfaceID

    /// User-visible title, sentence case. Used in the host's own logs, its
    /// settings copy, and anywhere it has to name what is holding the shelf.
    public let title: String

    /// SF Symbol name for those same surfaces.
    public let systemImage: String

    /// Which host behaviors stand down while this surface is presented.
    public let suppresses: ExpandedSurfaceHostSuppression

    /// Opt-in to wrapping this surface's top header row around the hardware
    /// notch or camera island pill, or `nil` to sit below the cutout.
    ///
    /// Available from DroppyKit 1.24.0; a droplet that uses it declares `minAPI` 1.24.0.
    public let notchWrap: ShelfWidgetNotchWrapTraits?

    /// Creates a descriptor.
    public init(
        id: ExpandedSurfaceID,
        title: String,
        systemImage: String,
        suppresses: ExpandedSurfaceHostSuppression = .none
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.suppresses = suppresses
        self.notchWrap = nil
    }

    /// Creates a descriptor that can wrap its header row beside the camera
    /// cutout.
    /// Creates a descriptor whose top row wraps around the notch or the
    /// camera pill when `notchWrap` is set.
    ///
    /// Available from DroppyKit 1.24.0; a droplet that uses it declares `minAPI` 1.24.0.
    public init(
        id: ExpandedSurfaceID,
        title: String,
        systemImage: String,
        suppresses: ExpandedSurfaceHostSuppression = .none,
        notchWrap: ShelfWidgetNotchWrapTraits?
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.suppresses = suppresses
        self.notchWrap = notchWrap
    }

    /// Creates a descriptor wrapped using standard header traits
    /// (``ShelfWidgetHeader`` / ``ShelfWidgetScaffold``).
    /// Creates a descriptor whose top row is a ``ShelfWidgetHeader`` of
    /// `header`'s height, wrapped around the notch or the camera pill.
    ///
    /// Available from DroppyKit 1.24.0; a droplet that uses it declares `minAPI` 1.24.0.
    public init(
        id: ExpandedSurfaceID,
        title: String,
        systemImage: String,
        suppresses: ExpandedSurfaceHostSuppression = .none,
        header: ShelfWidgetHeaderTraits
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.suppresses = suppresses
        self.notchWrap = ShelfWidgetNotchWrapTraits(
            headerHeight: header.height,
            besideExtent: header.besideExtent
        )
    }
}

/// One live presentation of an expanded surface, as the host records it.
///
/// Constructed by hosts. A droplet receives one back from
/// ``DropletNotchSurfaceService/presentExpandedSurface(_:)`` and reads others
/// out of ``DropletExpandedShelfState``.
///
/// ``id`` identifies the presentation, not the surface, and the two are
/// different on purpose. Tearing a takeover down runs after the host's close
/// spring settles, and by then the user may have summoned the same surface
/// again; a teardown keyed on the surface id would then kill the fresh one. The
/// shipping code this aperture replaces carries a hand-rolled `presentationID`
/// for exactly that reason. Capture the presentation you started with and
/// compare before you act on a delayed callback.
public struct ExpandedSurfacePresentation: Sendable, Equatable, Identifiable {
    /// Identity of this presentation.
    public let id: UUID

    /// The surface being presented.
    public let surfaceID: ExpandedSurfaceID

    /// The droplet that owns it. Present so a droplet reading
    /// ``DropletExpandedShelfState`` can tell its own takeover from somebody
    /// else's, since the shelf is one surface shared by every droplet.
    public let dropletID: DropletID

    /// The display hosting it, resolved by the host.
    public let displayID: UInt32

    /// Creates a presentation record. Constructed by hosts, read by droplets.
    public init(id: UUID = UUID(), surfaceID: ExpandedSurfaceID, dropletID: DropletID, displayID: UInt32) {
        self.id = id
        self.surfaceID = surfaceID
        self.dropletID = dropletID
        self.displayID = displayID
    }
}

/// A request to take the expanded shelf over with one of your surfaces.
public struct ExpandedSurfacePresentationRequest: Sendable {
    /// The surface to present. Must be an id the droplet publishes through
    /// ``ExpandedSurfaceProviding/expandedSurfaces``; the host refuses ids it
    /// does not recognize.
    public let surfaceID: ExpandedSurfaceID

    /// Which display to present on. `nil` lets the host choose, which is
    /// almost always what you want: it resolves the same display its own
    /// surfaces would open on, following the pointer.
    public let displayID: UInt32?

    /// Whether the host should open its shelf if it is currently closed.
    ///
    /// `true` is the takeover shape: the user pressed a shortcut and expects
    /// something to appear. `false` is for a surface that only makes sense
    /// inside a shelf the user already opened, and makes the call a no-op
    /// rather than a summons when the shelf is closed.
    ///
    /// Droppy opens the shelf for a droplet through one gate, the same one
    /// ``DropletShelfService/open(revealing:)`` goes through. Right after a
    /// user action addressed to your droplet (its shortcut, a click inside
    /// its widget or HUD card) the open happens at once. Otherwise
    /// it is refused while the user is working in the shelf (the pointer on
    /// it, typing in it, another droplet's surface on it), during a file
    /// drag or a notification reply, and waits for a notification banner to
    /// finish before it opens. A takeover never replaces another droplet's
    /// takeover on the same display unless the user just acted on yours, and
    /// presenting on one display never touches another display's.
    public let opensShelf: Bool

    /// How long the host holds the shelf open against its own auto-collapse
    /// timer, in seconds. `nil` uses the host's standard grace period, and it
    /// is ignored entirely by a descriptor that suppresses
    /// ``ExpandedSurfaceHostSuppression/autoCollapse``.
    public let autoCollapseGrace: TimeInterval?

    /// True when the presentation should fire the host's standard open haptic.
    public let triggersHaptic: Bool

    /// Creates a request.
    public init(
        surfaceID: ExpandedSurfaceID,
        displayID: UInt32? = nil,
        opensShelf: Bool = true,
        autoCollapseGrace: TimeInterval? = nil,
        triggersHaptic: Bool = true
    ) {
        self.surfaceID = surfaceID
        self.displayID = displayID
        self.opensShelf = opensShelf
        self.autoCollapseGrace = autoCollapseGrace
        self.triggersHaptic = triggersHaptic
    }
}

/// Why an expanded surface stopped being presented.
public enum ExpandedSurfaceDismissalReason: Hashable, Sendable {
    /// The droplet called ``DropletNotchSurfaceService/dismissExpandedSurface(_:)``.
    case dropletRequested
    /// The user collapsed the shelf, by clicking away, swiping, or pressing
    /// the host's own close affordance.
    case userCollapsedShelf
    /// Another surface took the shelf, or the same droplet presented again.
    case preempted
    /// The display it was presented on went away or changed arrangement.
    case displayChanged
    /// The user turned the notch shelf off.
    case shelfDisabled
    /// A host policy ended it: the droplet was disabled or removed, the lock
    /// surface took over, the app is shutting down.
    case hostPolicy
}

/// What the host tells expanded-surface content about its mount.
///
/// Passed on every render pass, so read the live values rather than caching
/// them. This is the same contract ``ShelfWidgetContext`` sets, with the
/// presentation identity added, because a takeover can outlive a single mount.
public struct ExpandedSurfaceContext: Sendable {
    /// The size the host is laying the surface out at. Lay out to this; it is
    /// the host's clamped answer to whatever you asked for through
    /// ``ExpandedSurfaceProviding/expandedSurfaceSize(_:fitting:)``.
    public let availableSize: CGSize

    /// The surface kind hosting it.
    public let surface: DropletSurfaceKind

    /// The display hosting it.
    public let displayID: UInt32

    /// True while the shelf's open or close spring is in flight. Freeze live
    /// content while true; host springs never compete with content animation.
    public let isHostShelfTransitioning: Bool

    /// True when the view is mounted in a non-interactive preview (settings
    /// mockups, the harness screenshot mode). Skip side effects.
    public let isPreview: Bool

    /// The presentation this mount belongs to.
    public let presentation: ExpandedSurfacePresentation

    /// Cutout-wrap bands beside the notch or camera pill when the host
    /// wraps this surface around the camera, or `nil` when laid out cleanly
    /// below the cutout.
    ///
    /// Available from DroppyKit 1.24.0; a droplet that uses it declares `minAPI` 1.24.0.
    public let notchWrap: ShelfWidgetNotchWrap?

    /// True while the host wrapped this surface around the camera cutout.
    ///
    /// Available from DroppyKit 1.24.0; a droplet that uses it declares `minAPI` 1.24.0.
    public var isWrapped: Bool { notchWrap != nil }

    /// Creates a context. Constructed by hosts, read by droplets.
    public init(
        availableSize: CGSize,
        surface: DropletSurfaceKind = .builtInNotch,
        displayID: UInt32,
        isHostShelfTransitioning: Bool = false,
        isPreview: Bool = false,
        presentation: ExpandedSurfacePresentation
    ) {
        self.availableSize = availableSize
        self.surface = surface
        self.displayID = displayID
        self.isHostShelfTransitioning = isHostShelfTransitioning
        self.isPreview = isPreview
        self.presentation = presentation
        self.notchWrap = nil
    }

    /// Creates a context with explicit cutout-wrap bands. Constructed by hosts,
    /// read by droplets.
    public init(
        availableSize: CGSize,
        surface: DropletSurfaceKind = .builtInNotch,
        displayID: UInt32,
        isHostShelfTransitioning: Bool = false,
        isPreview: Bool = false,
        presentation: ExpandedSurfacePresentation,
        notchWrap: ShelfWidgetNotchWrap?
    ) {
        self.availableSize = availableSize
        self.surface = surface
        self.displayID = displayID
        self.isHostShelfTransitioning = isHostShelfTransitioning
        self.isPreview = isPreview
        self.presentation = presentation
        self.notchWrap = surface == .external ? nil : notchWrap
    }

    /// Adapts this expanded-surface context into a ``ShelfWidgetLayout`` so
    /// ``ShelfWidgetHeader``, ``ShelfWidgetScaffold``, ``ShelfWidgetStageScaffold``,
    /// and wash controls align with the same cutout-wrap bands as shelf widgets.
    ///
    /// Available from DroppyKit 1.24.0; a droplet that uses it declares `minAPI` 1.24.0.
    public func shelfWidgetLayout(
        usesAdaptiveForegrounds: Bool = false,
        foreground: Color? = nil
    ) -> ShelfWidgetLayout {
        let mode: ShelfWidgetLayout.Mode = notchWrap.map { .singleWrapped($0) } ?? .single
        return ShelfWidgetLayout(
            mode: mode,
            density: .regular,
            contentSize: availableSize,
            surface: surface,
            isInteractive: !isHostShelfTransitioning && !isPreview,
            isPreview: isPreview,
            isVisible: !isPreview,
            usesAdaptiveForegrounds: usesAdaptiveForegrounds,
            foreground: foreground ?? ShelfWidgetLayout.standardForeground(usesAdaptiveForegrounds: usesAdaptiveForegrounds),
            notchWrap: notchWrap
        )
    }
}

/// Host-aligned container for an ``ExpandedSurfaceProviding`` view.
///
/// Propagates ``ShelfWidgetLayout`` derived from the ``ExpandedSurfaceContext``
/// (including any cutout-wrap bands) so ``ShelfWidgetHeader``,
/// ``ShelfWidgetScaffold``, ``ShelfWidgetStageScaffold``, and Droppy wash controls
/// mask and clear the camera cutout identically to shelf widgets.
///
/// Available from DroppyKit 1.24.0; a droplet that uses it declares `minAPI` 1.24.0.
public struct ExpandedSurfaceBox<Content: View>: View {
    private let layout: ShelfWidgetLayout
    private let content: Content

    public init(
        context: ExpandedSurfaceContext,
        usesAdaptiveForegrounds: Bool = false,
        foreground: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.layout = context.shelfWidgetLayout(
            usesAdaptiveForegrounds: usesAdaptiveForegrounds,
            foreground: foreground
        )
        self.content = content()
    }

    public var body: some View {
        content
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(layout.foreground)
            .droppyWidgetMount(layout)
    }
}

/// What the host offers before asking a droplet how big its surface wants to
/// be.
///
/// Deliberately carries no transition flag. The host freezes your answer for
/// the duration of its own open and close spring, so a droplet that also
/// smoothed its answer would produce two interpolations of one number and the
/// shelf would arrive at the wrong height. Answer with the size you want right
/// now and let the host hold it.
public struct ExpandedSurfaceSizeProposal: Sendable, Equatable {
    /// The size the host would use for a surface that expresses no preference.
    public let standardSize: CGSize

    /// The ceiling for this display and surface style. The host clamps to it
    /// rather than refusing, so asking for more is safe and simply lands here.
    public let maximumSize: CGSize

    /// The surface kind the size is for.
    public let surface: DropletSurfaceKind

    /// The display the size is for.
    public let displayID: UInt32

    /// Creates a proposal. Constructed by hosts, read by droplets.
    public init(standardSize: CGSize, maximumSize: CGSize, surface: DropletSurfaceKind, displayID: UInt32) {
        self.standardSize = standardSize
        self.maximumSize = maximumSize
        self.surface = surface
        self.displayID = displayID
    }
}

/// A provider of expanded surfaces: content, size, and the far end of the
/// host's lifecycle.
///
/// Deliberately `AnyObject` rather than `Droplet`, the same split
/// `QuickActionBarProviding` makes and for the same reason: the object that
/// knows whether a session is running is usually a long-lived manager the
/// droplet owns, not the droplet itself. Vend one by adopting
/// ``ExpandedSurfaceHosting``.
///
/// The split matters more here than it does for the action bar. The host
/// resolves this provider through the droplet registry, so there is exactly one
/// instance and both sides agree on which. The shipping code this replaces used
/// a shared singleton reachable from anywhere in the app, which is why eight
/// unrelated host sites ended up reading it directly and why none of that could
/// survive the move out of the host process boundary.
///
/// ## When the host reads the surface
///
/// - ``expandedSurfaces`` is read each time the droplet calls
///   ``DropletNotchSurfaceService/presentExpandedSurface(_:)``, to find the
///   descriptor for the requested id. A presentation keeps the descriptor it
///   was presented with until it is dismissed, its
///   ``ExpandedSurfaceDescriptor/suppresses`` above all: dropping
///   `autoCollapse` halfway through would close the shelf under the user, and
///   adding `outsideClickDismissal` would take away the way out they were
///   using. A changed descriptor applies on the next presentation.
/// - ``expandedSurfaceSize(_:fitting:)`` is asked on the shelf's layout
///   passes, and again while the surface is up whenever the droplet
///   broadcasts a state change: its `objectWillChange` fires (when the
///   droplet is an `ObservableObject`); one of its keys in
///   ``DropletPreferencesService`` changes; an `@Observable` property read
///   during the previous call changes (when the droplet is not an
///   `ObservableObject`); or ``DropletInstallStateService/statePublisher``
///   fires. That second ask repeats the shelf's last proposal, and the shelf
///   re-lays itself out only when the answer changed. Broadcasts are
///   coalesced: a burst costs one call, at most about four a second.
/// - ``ExpandedSurfaceHosting/expandedSurfaceProvider`` is resolved on every
///   render pass, and after a broadcast while the surface is up: when it names
///   another object, or none, the shelf draws from the provider it returns
///   now, an empty view when there is none. A broadcast never dismisses a
///   presented surface, and one you stop offering stays up until it is
///   dismissed. Call ``DropletNotchSurfaceService/dismissExpandedSurface(_:)``
///   before you take its provider away.
///
/// The host hears the droplet object, not the provider. A provider that is a
/// separate object (a session the droplet owns) reaches the host only by
/// forwarding its `objectWillChange` to the droplet's own, or by storing the
/// value in preferences; `@Observable` state is heard wherever it lives, but
/// only for a droplet that is not itself an `ObservableObject`. Droppy 16.0.1
/// and earlier asked the size only on layout passes the shelf made for its
/// own reasons, so a surface that grew stayed at its old size until
/// something else moved the shelf.
///
/// - Note: Maturity: Stable. Droppy mounts this: your surface replaces the
///   shelf's own contents, sized from your ``expandedSurfaceSize(_:fitting:)``
///   proposal and clamped by the host, and every way out of it calls
///   ``expandedSurfaceDidDismiss(_:presentation:reason:)`` with the real
///   reason. Requires the `expanded-surface` capability. See
///   <doc:HostSupport>.
@MainActor public protocol ExpandedSurfaceProviding: AnyObject {
    /// The surfaces this droplet can present. Read each time the droplet
    /// presents one (see above), never on a timer; keep it stable and cheap.
    var expandedSurfaces: [ExpandedSurfaceDescriptor] { get }

    /// Builds the surface's live view. Views render on dark shelf surfaces;
    /// use light foreground colors and the DroppyKit design tokens.
    ///
    /// Return an empty view for an id you do not recognize rather than
    /// trapping. A host can ask about a surface you published a moment ago and
    /// have since stopped offering.
    func makeExpandedSurfaceView(_ id: ExpandedSurfaceID, context: ExpandedSurfaceContext) -> AnyView

    /// How big the surface wants to be, or `nil` for the host's standard size.
    ///
    /// Called on layout passes rather than once per presentation, because a
    /// surface whose content grows (a transcript arriving a word at a time, a
    /// list gaining rows) has to be able to change its answer, and asked again
    /// after each state change the droplet broadcasts while the surface is up
    /// (see above), which is how a new answer reaches the shelf. Keep it pure and
    /// cheap: no side effects, no allocation you can avoid, and no animation of
    /// your own. The host clamps to
    /// ``ExpandedSurfaceSizeProposal/maximumSize`` and holds your answer still
    /// across its springs.
    func expandedSurfaceSize(_ id: ExpandedSurfaceID, fitting proposal: ExpandedSurfaceSizeProposal) -> CGSize?

    /// The host has taken the surface down.
    ///
    /// Called once per presentation, after the close, for every reason
    /// including your own ``DropletNotchSurfaceService/dismissExpandedSurface(_:)``.
    /// Compare `presentation` against the one you started, because a delayed
    /// teardown can arrive after the user has already summoned the surface
    /// again.
    func expandedSurfaceDidDismiss(
        _ id: ExpandedSurfaceID,
        presentation: ExpandedSurfacePresentation,
        reason: ExpandedSurfaceDismissalReason
    )
}

public extension ExpandedSurfaceProviding {
    /// Default: no preference, so the host uses its standard expanded size.
    func expandedSurfaceSize(_ id: ExpandedSurfaceID, fitting proposal: ExpandedSurfaceSizeProposal) -> CGSize? {
        nil
    }

    /// Default: nothing to tear down.
    func expandedSurfaceDidDismiss(
        _ id: ExpandedSurfaceID,
        presentation: ExpandedSurfacePresentation,
        reason: ExpandedSurfaceDismissalReason
    ) {}
}

/// Adopt to take the expanded shelf over with your own content.
///
/// This is the discovery point: the host casts a loaded droplet to
/// `ExpandedSurfaceHosting` and reads ``expandedSurfaceProvider``.
///
/// ```swift
/// public final class DictationDroplet: Droplet, ExpandedSurfaceHosting {
///     public static let id: DropletID = "dictation"
///     private var session: DictationSession?
///
///     public func activate(host: DropletHost) throws { session = DictationSession(host: host) }
///     public func deactivate() { session = nil }
///
///     public var expandedSurfaceProvider: (any ExpandedSurfaceProviding)? { session }
/// }
/// ```
///
/// A droplet that would rather implement the provider on itself returns
/// `self`.
///
/// - Note: Maturity: Stable. This is how Droppy finds your provider.
///   Requires the `expanded-surface` capability. See <doc:HostSupport>.
@MainActor public protocol ExpandedSurfaceHosting: Droplet {
    /// The provider, or `nil` when the droplet currently offers no expanded
    /// surface. Read each time the droplet presents a surface, on every
    /// render pass of a presented one, and after each state change the
    /// droplet broadcasts while one is up (see ``ExpandedSurfaceProviding``).
    /// Taking it away does not dismiss a presented surface; dismiss it first.
    var expandedSurfaceProvider: (any ExpandedSurfaceProviding)? { get }
}
