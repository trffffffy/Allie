//
//  LiveActivityProviding.swift
//  DroppyKit
//

import SwiftUI
import Combine
import Foundation

/// Opaque host-facing metadata for a compact live activity's leading
/// accessory.
///
/// A droplet keeps ownership of the visual by vending it through
/// ``LiveActivityProviding/makeCompactLeading()``. The host only needs this
/// small, product-neutral description to give the mounted accessory a stable
/// interaction identity and accessible text. In particular, `id` is opaque:
/// it is not a provider, phase, icon, or any other product-specific state.
public struct CompactLiveActivityPresentationMetadata: Sendable, Equatable {
    /// Stable identity for this compact presentation while it is live.
    public let id: String

    /// Accessible name for the product-owned leading accessory.
    public let accessibilityLabel: String

    /// Accessible state or detail for the product-owned leading accessory.
    public let accessibilityValue: String

    /// Optional preferred width of each wing, in points. The host still owns
    /// all clamping, placement, and hit testing. This exists for activity text
    /// such as a timer whose width cannot be inferred from accessibility
    /// metadata.
    ///
    /// Droppy honours it from the Droppy that embeds DroppyKit 1.23.0 (before,
    /// it was not read): the wing is this wide, rounded up to a 4-point step
    /// (``DroppyLiveActivityMetrics/preferredWidthStep``) and held to 28
    /// through ``DroppyLiveActivityMetrics/interactiveNotchWingWidth`` (120).
    /// On the island, where both accessories share one centred row, the row is
    /// the camera island's for the same wings, the 70-point cutout plus twice
    /// it (126 through ``DroppyLiveActivityMetrics/interactiveIslandWidth``
    /// (310)). The pill that rides beside your row, and the click zone around
    /// it, move with the width.
    ///
    /// The width only grows while the activity stays published, so a timer
    /// whose digits narrow never makes the shell twitch; it starts again from
    /// the request the next time you publish after `nil`. `nil` keeps the
    /// width ``LiveActivityState/isInteractive`` picks.
    public let preferredWidth: CGFloat?

    /// Optional fixed delay the host should use before auto-collapsing an
    /// expanded shelf while this compact activity is live.  This is a
    /// presentation policy, not a product state leak: the product may ask for
    /// a short reading/typing grace without exposing its editor or manager.
    /// `nil` keeps the host's normal user-configured delay.
    ///
    /// It only reaches the shelf your own widget is on: the host applies it on
    /// a display whose expanded shelf is showing a widget of the droplet that
    /// published this activity, and drops it again when the activity stops
    /// being published. It never delays a shelf showing only Droppy's own
    /// widgets or another droplet's, and it does not outrank the host's own
    /// protections (active typing, a popover, a file operation, an open hold).
    /// A widget keeps this policy while its activity is published even if
    /// another activity owns the compact seat. When several visible widgets
    /// declare a delay, the host uses the longest one.
    ///
    /// Droppy caps it at 10 seconds: a longer delay is applied as 10. The
    /// user's own collapse delay goes to 2 seconds, so this is a grace, not a
    /// hold. A widget the user watches rather than touches keeps the shelf
    /// open with ``DropletShelfService/setHoldsOpen(_:)`` instead.
    public let expandedShelfAutoCollapseDelay: TimeInterval?

    /// Creates compact presentation metadata.
    ///
    /// This exact overload is the 0.6.2 ABI entry point. It keeps the legacy
    /// automatic-width behavior for already compiled droplets.
    public init(id: String, accessibilityLabel: String, accessibilityValue: String) {
        self.init(
            id: id,
            accessibilityLabel: accessibilityLabel,
            accessibilityValue: accessibilityValue,
            preferredWidth: nil,
            expandedShelfAutoCollapseDelay: nil
        )
    }

    /// Creates compact presentation metadata with a preferred width.
    public init(
        id: String,
        accessibilityLabel: String,
        accessibilityValue: String,
        preferredWidth: CGFloat?
    ) {
        self.init(
            id: id,
            accessibilityLabel: accessibilityLabel,
            accessibilityValue: accessibilityValue,
            preferredWidth: preferredWidth,
            expandedShelfAutoCollapseDelay: nil
        )
    }

    /// Creates compact presentation metadata with an explicit shelf
    /// auto-collapse delay.  The original width-aware overload remains above
    /// so already compiled 0.6.2 droplets retain its exact symbol.
    public init(
        id: String,
        accessibilityLabel: String,
        accessibilityValue: String,
        preferredWidth: CGFloat?,
        expandedShelfAutoCollapseDelay: TimeInterval?
    ) {
        precondition(!id.isEmpty, "Compact live-activity presentation metadata needs a stable ID.")
        precondition(
            expandedShelfAutoCollapseDelay == nil || expandedShelfAutoCollapseDelay! >= 0,
            "A compact live-activity auto-collapse delay cannot be negative."
        )
        self.id = id
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityValue = accessibilityValue
        self.preferredWidth = preferredWidth
        self.expandedShelfAutoCollapseDelay = expandedShelfAutoCollapseDelay
    }
}

/// How much a live activity matters right now (DroppyKit 1.23.0).
///
/// Available from DroppyKit 1.23.0.
///
/// Five bands on the 0...1000 scale the host compares
/// ``LiveActivityState/priority`` on, lowest first. Pick the band that says
/// what the row is, never a number to outbid another droplet:
///
/// | Band | Value | Raw priorities in it | For |
/// |---|---|---|---|
/// | ``ambient`` | 100 | below 200 | Something that is simply true: a status, a clock, a price |
/// | ``status`` | 300 | 200...399 | A state the user chose and wants to keep in view: a mode, a connection, a session |
/// | ``progress`` | 500 | 400...599 | Work that runs and ends: a build, an upload, a sync |
/// | ``countdown`` | 700 | 600...799 | Time running out: a timer, a departure, a deadline |
/// | ``attention`` | 900 | 800 and above | Something to act on now: a failed build, a call, a timer that rang |
///
/// Droppy compares bands, not numbers: two droplets in the same band tie,
/// whatever raw numbers they published, and the tie goes to the activity
/// whose presentation changed most recently. A droplet that publishes 299
/// to beat 250 is in the same band and gains nothing. No band takes the seat
/// from Droppy's own activities, which are not on this scale at all.
public enum DropletLiveActivityPriority: Int, Sendable, Hashable, Comparable, CaseIterable {
    /// Something that is simply true: a status, a clock, a price.
    case ambient = 100
    /// A state the user chose and wants in view: a mode, a connection.
    case status = 300
    /// Work that runs and ends: a build, an upload, a sync.
    case progress = 500
    /// Time running out: a timer, a departure, a deadline.
    case countdown = 700
    /// Something the user should act on now.
    case attention = 900

    /// The band a raw ``LiveActivityState/priority`` falls in, the way the
    /// host reads it: held to 0...1000, then 200 points per band.
    public init(clamping priority: Int) {
        switch min(max(priority, 0), 1000) {
        case ..<200: self = .ambient
        case ..<400: self = .status
        case ..<600: self = .progress
        case ..<800: self = .countdown
        default: self = .attention
        }
    }

    public static func < (lhs: DropletLiveActivityPriority, rhs: DropletLiveActivityPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// What a live activity is about, so the host never shows two of the same
/// thing (DroppyKit 1.23.0).
///
/// Available from DroppyKit 1.23.0.
///
/// Droppy has live activities of its own for these, and it keeps one per
/// kind on the notch: while Droppy's own activity of a kind holds the notch,
/// a droplet activity of the same kind is not drawn at all, neither its wings
/// nor its companion pill, and its seat reads
/// ``DropletLiveActivitySeat/none(_:)`` with
/// ``DropletLiveActivityYieldReason/duplicatesBuiltIn``. Droppy's own wins,
/// and the notch hands over on Droppy's own motion. When Droppy's activity
/// ends, yours comes back by itself.
///
/// ``custom`` is the default and is never compared: declare a kind only when
/// your activity really is one of these, and leave it `custom` otherwise.
/// Open by design, like ``DropletLiveActivityYieldReason``: a kind Droppy does
/// not know reads as `custom`.
public struct DropletLiveActivityKind: RawRepresentable, Hashable, Codable, Sendable,
                                       ExpressibleByStringLiteral, CustomStringConvertible {
    /// The raw kind string.
    public let rawValue: String
    /// Creates a kind from a raw string.
    public init(rawValue: String) { self.rawValue = rawValue }
    /// String-literal convenience.
    public init(stringLiteral value: String) { self.rawValue = value }
    /// The raw value.
    public var description: String { rawValue }

    /// Anything that is none of the kinds below. Never deduplicated.
    public static let custom: DropletLiveActivityKind = "custom"
    /// Music or other media playing: Droppy's Now Playing.
    public static let nowPlaying: DropletLiveActivityKind = "now-playing"
    /// A running timer: Droppy's Pomodoro and Stay Awake timers.
    public static let timer: DropletLiveActivityKind = "timer"
    /// A calendar event in progress or about to start: Droppy's calendar ring.
    public static let calendarEvent: DropletLiveActivityKind = "calendar-event"
    /// A file arriving: Droppy's download ring.
    public static let download: DropletLiveActivityKind = "download"
    /// The microphone recording: Droppy's recording and mute indicator.
    public static let recording: DropletLiveActivityKind = "recording"
    /// The screen recording: Droppy's screen recording chip.
    public static let screenRecording: DropletLiveActivityKind = "screen-recording"
    /// A call or meeting in progress: Droppy's meeting chip.
    public static let call: DropletLiveActivityKind = "call"
    /// A coding agent at work: Droppy's AI coding chip.
    public static let codingAgent: DropletLiveActivityKind = "coding-agent"
    /// A terminal command running: Droppy's TermiNotch chip.
    public static let terminal: DropletLiveActivityKind = "terminal"
}

/// State of a droplet's compact live activity. `nil` on the publisher means
/// "no activity, release the slot".
public struct LiveActivityState: Sendable, Equatable {
    /// Priority when several droplets want the compact slot at once. Higher
    /// wins.
    ///
    /// Droppy holds it to 0...1000, the scale of ``DropletHUDPriority``
    /// (`low` 0, `normal` 500, `high` 1000), and compares the band it falls
    /// in, ``priorityBand`` (a Droppy that embeds DroppyKit 1.23.0; before,
    /// raw numbers in that range and then the lexically smaller droplet id).
    /// Two droplets in one band tie, and the tie goes to the activity whose
    /// presentation changed most recently. No value takes the seat from
    /// Droppy's own activities, which are not ranked on this scale at all.
    /// The state you publish is not rewritten. Publish a band instead of a
    /// number: `LiveActivityState(priority: .countdown, ...)` (1.23.0).
    public let priority: Int

    /// Accessibility title for the activity pill.
    ///
    /// The name of what the row shows ("Flight KL 1234", "Build"), not a
    /// value that ticks: a reading that changes every second goes in
    /// ``accessibilityValue``, which the host reads when it needs it, so the
    /// state never changes for it. A title that does change is applied in
    /// place and never re-arbitrates the seat (a Droppy that embeds DroppyKit
    /// 1.23.0).
    public let accessibilityTitle: String

    /// What the row reads now, asked for when the host needs it: VoiceOver,
    /// and the stale check (``DroppyLiveActivityMetrics/staleInterval``)
    /// (DroppyKit 1.23.0).
    ///
    /// Available from DroppyKit 1.23.0.
    ///
    /// Capture your model, not a value: `{ [weak model] in model?.remainingText ?? "" }`.
    /// The host keeps the closure from the last state that changed, and it
    /// never compares closures, so a new closure in an otherwise equal state
    /// changes nothing. Keep it cheap and free of side effects; it runs on the
    /// main actor. `nil` reads ``CompactLiveActivityPresentationMetadata/accessibilityValue``
    /// when that is not empty, and nothing otherwise.
    public let accessibilityValue: (@MainActor @Sendable () -> String)?

    /// What the activity is about (DroppyKit 1.23.0). ``DropletLiveActivityKind/custom``
    /// unless you say otherwise.
    ///
    /// Available from DroppyKit 1.23.0.
    ///
    /// Droppy keeps one live activity per kind. While one of Droppy's own of
    /// this kind is live, yours is not drawn, neither the row nor a companion
    /// pill, and it reads ``DropletLiveActivityYieldReason/duplicatesBuiltIn``.
    public let kind: DropletLiveActivityKind

    /// True when the compact row needs the wider interactive wings, 120
    /// points instead of 70 (``DroppyLiveActivityMetrics/interactiveNotchWingWidth``),
    /// when ``CompactLiveActivityPresentationMetadata/preferredWidth`` does
    /// not name a width of its own. A preferred width, when set, decides.
    ///
    /// The row takes no clicks of its own in Droppy, whatever this says: a
    /// click anywhere on it opens the shelf, like a click on Droppy's own
    /// rows, so a control drawn in it is a picture of one. Controls belong in
    /// the droplet's shelf widget.
    public let isInteractive: Bool

    /// True when the activity asks to join the host's persistent
    /// live-activity set: it may own the collapsed surface at rest, and rides
    /// the companion pill (seat ``DropletLiveActivitySeat/secondary``) while
    /// one of Droppy's own activities owns it.
    ///
    /// It is a request, and the user answers it. A Droppy that embeds
    /// DroppyKit 1.23.0 honours it only while the user has switched on
    /// "Show beside Droppy's activities" on your droplet's Settings page, a
    /// switch the host owns and draws once your droplet has asked (published
    /// a state with this set), off until the user turns it on. Until then
    /// your activity behaves as if this were false. Nothing you publish or
    /// store turns it on: the answer lives outside your preferences.
    ///
    /// False keeps it out of that set: Droppy draws the row whenever the notch
    /// is otherwise bare, the same as a member, and the row stands down
    /// (``DropletLiveActivitySeat/none(_:)``, `surfaceSuppressed`) with no
    /// pill while any of Droppy's own activities, a HUD or the shelf holds
    /// the notch. It is not hover-only, as earlier versions of this
    /// documentation said.
    public let joinsPersistentActivitySet: Bool

    /// Product-neutral metadata for a host that mounts a shadowing droplet's
    /// leading compact accessory outside the clipping surface. `nil` means the
    /// activity uses the ordinary compact mount only.
    public let compactPresentation: CompactLiveActivityPresentationMetadata?

    /// The shelf widget a tap on this activity's pill or island seat should
    /// expand into, or `nil` to let the host pick the droplet's first
    /// declared widget (the pre-0.7.0 behavior). The id must match one of
    /// the droplet's own `ShelfWidgetProviding` descriptor ids; anything
    /// else falls back to the first descriptor (DroppyKit 0.7.0).
    public let expandedWidgetID: String?

    /// Creates an activity state without a hoisted compact presentation.
    ///
    /// This overload remains the DroppyKit 0.6.1 ABI entry point. Keep it
    /// alongside the metadata-aware overload so compiled 0.6.1 droplets do
    /// not have to resolve a different initializer symbol.
    public init(
        priority: Int,
        accessibilityTitle: String,
        isInteractive: Bool = false,
        joinsPersistentActivitySet: Bool = false
    ) {
        self.init(
            priority: priority,
            accessibilityTitle: accessibilityTitle,
            isInteractive: isInteractive,
            joinsPersistentActivitySet: joinsPersistentActivitySet,
            compactPresentation: nil
        )
    }

    /// Creates an activity state, optionally describing a product-owned
    /// leading compact accessory that the host may hoist safely.
    ///
    /// This exact overload is the 0.6.2 ABI entry point; the
    /// widget-targeting overload below carries the 0.7.0 additions.
    public init(
        priority: Int,
        accessibilityTitle: String,
        isInteractive: Bool = false,
        joinsPersistentActivitySet: Bool = false,
        compactPresentation: CompactLiveActivityPresentationMetadata?
    ) {
        self.init(
            priority: priority,
            accessibilityTitle: accessibilityTitle,
            isInteractive: isInteractive,
            joinsPersistentActivitySet: joinsPersistentActivitySet,
            compactPresentation: compactPresentation,
            expandedWidgetID: nil
        )
    }

    /// Creates an activity state that also declares which of the droplet's
    /// widgets a pill/island tap expands into (DroppyKit 0.7.0).
    public init(
        priority: Int,
        accessibilityTitle: String,
        isInteractive: Bool = false,
        joinsPersistentActivitySet: Bool = false,
        compactPresentation: CompactLiveActivityPresentationMetadata?,
        expandedWidgetID: String?
    ) {
        self.priority = priority
        self.accessibilityTitle = accessibilityTitle
        self.accessibilityValue = nil
        self.kind = .custom
        self.isInteractive = isInteractive
        self.joinsPersistentActivitySet = joinsPersistentActivitySet
        self.compactPresentation = compactPresentation
        self.expandedWidgetID = expandedWidgetID
    }

    /// Creates an activity state in a priority band, with a kind and a live
    /// accessibility value (DroppyKit 1.23.0). The way to publish a state.
    ///
    /// Available from DroppyKit 1.23.0.
    ///
    /// ```swift
    /// LiveActivityState(
    ///     priority: .countdown,
    ///     kind: .timer,
    ///     accessibilityTitle: "Tea timer",
    ///     accessibilityValue: { [weak timer] in timer?.remainingText ?? "" }
    /// )
    /// ```
    public init(
        priority: DropletLiveActivityPriority,
        kind: DropletLiveActivityKind = .custom,
        accessibilityTitle: String,
        accessibilityValue: (@MainActor @Sendable () -> String)? = nil,
        isInteractive: Bool = false,
        joinsPersistentActivitySet: Bool = false,
        compactPresentation: CompactLiveActivityPresentationMetadata? = nil,
        expandedWidgetID: String? = nil
    ) {
        self.init(
            priority: priority.rawValue,
            kind: kind,
            accessibilityTitle: accessibilityTitle,
            accessibilityValue: accessibilityValue,
            isInteractive: isInteractive,
            joinsPersistentActivitySet: joinsPersistentActivitySet,
            compactPresentation: compactPresentation,
            expandedWidgetID: expandedWidgetID
        )
    }

    /// Creates an activity state with a raw priority, a kind and a live
    /// accessibility value (DroppyKit 1.23.0). Prefer the band initializer;
    /// a raw number is read as the band it falls in
    /// (``DropletLiveActivityPriority/init(clamping:)``).
    ///
    /// Available from DroppyKit 1.23.0.
    public init(
        priority: Int,
        kind: DropletLiveActivityKind,
        accessibilityTitle: String,
        accessibilityValue: (@MainActor @Sendable () -> String)? = nil,
        isInteractive: Bool = false,
        joinsPersistentActivitySet: Bool = false,
        compactPresentation: CompactLiveActivityPresentationMetadata? = nil,
        expandedWidgetID: String? = nil
    ) {
        self.priority = priority
        self.accessibilityTitle = accessibilityTitle
        self.accessibilityValue = accessibilityValue
        self.kind = kind
        self.isInteractive = isInteractive
        self.joinsPersistentActivitySet = joinsPersistentActivitySet
        self.compactPresentation = compactPresentation
        self.expandedWidgetID = expandedWidgetID
    }

    /// The band ``priority`` falls in, which is what Droppy compares
    /// (DroppyKit 1.23.0).
    ///
    /// Available from DroppyKit 1.23.0.
    public var priorityBand: DropletLiveActivityPriority {
        DropletLiveActivityPriority(clamping: priority)
    }

    /// Two states are equal when every published field is, except
    /// ``accessibilityValue``, of which only its presence counts: closures
    /// cannot be compared, and the host reads the closure live anyway.
    public static func == (lhs: LiveActivityState, rhs: LiveActivityState) -> Bool {
        lhs.priority == rhs.priority
            && lhs.accessibilityTitle == rhs.accessibilityTitle
            && (lhs.accessibilityValue == nil) == (rhs.accessibilityValue == nil)
            && lhs.kind == rhs.kind
            && lhs.isInteractive == rhs.isInteractive
            && lhs.joinsPersistentActivitySet == rhs.joinsPersistentActivitySet
            && lhs.compactPresentation == rhs.compactPresentation
            && lhs.expandedWidgetID == rhs.expandedWidgetID
    }
}

/// Where the host is in mounting a compact surface (DroppyKit 1.23.0).
///
/// Available from DroppyKit 1.23.0.
///
/// The host owns every entrance and exit. While it is ``entering`` or
/// ``leaving`` your view is part of Droppy's own motion, and anything you
/// animate on top of it plays twice; hold still until ``steady``.
public enum LiveActivityPresentationPhase: Sendable, Hashable {
    /// The host is revealing the surface, or a shelf spring is moving the
    /// notch around it.
    case entering
    /// The surface is up and at rest. The only phase in which your own
    /// animation and ticking should run.
    case steady
    /// The host is taking the surface away.
    case leaving
}

/// Context passed to ``LiveActivityProviding/makeExpanded(context:)``.
public struct LiveActivityPresentationState: Sendable, Equatable {
    /// True once the host's direct-surface reveal or dismissal spring settled.
    public let isPresentationSettled: Bool
    /// True while the host transform is at its resting identity.
    public let isHostTransformIdentity: Bool
    /// True while the host keeps the surface mounted but visually concealed.
    public let isConcealed: Bool

    /// Where the host is in mounting the surface (DroppyKit 1.23.0).
    ///
    /// Available from DroppyKit 1.23.0.
    public let phase: LiveActivityPresentationPhase

    /// Creates a live activity presentation state.
    public init(
        isPresentationSettled: Bool = true,
        isHostTransformIdentity: Bool = true,
        isConcealed: Bool = false
    ) {
        self.isPresentationSettled = isPresentationSettled
        self.isHostTransformIdentity = isHostTransformIdentity
        self.isConcealed = isConcealed
        if !isPresentationSettled {
            phase = .entering
        } else if !isHostTransformIdentity {
            phase = .leaving
        } else {
            phase = .steady
        }
    }

    /// Creates a presentation state from a phase (DroppyKit 1.23.0).
    ///
    /// Available from DroppyKit 1.23.0.
    public init(phase: LiveActivityPresentationPhase, isConcealed: Bool = false) {
        self.phase = phase
        self.isConcealed = isConcealed
        switch phase {
        case .entering:
            isPresentationSettled = false
            isHostTransformIdentity = false
        case .steady:
            isPresentationSettled = true
            isHostTransformIdentity = true
        case .leaving:
            isPresentationSettled = true
            isHostTransformIdentity = false
        }
    }

    /// True whenever your own animation and ticking should hold still: the
    /// host is entering or leaving, or the surface is concealed
    /// (DroppyKit 1.23.0). ``DroppyCompactClock`` pauses on exactly this.
    ///
    /// Available from DroppyKit 1.23.0.
    public var pausesLiveContent: Bool {
        phase != .steady || isConcealed
    }

    /// The ordinary, visible, settled compact mount.
    public static let settled = LiveActivityPresentationState()
}

public struct LiveActivityContext: Sendable {
    /// The surface kind hosting the activity.
    public let surface: DropletSurfaceKind

    /// The width the card's content is given, inside the host's insets.
    ///
    /// The host has already cleared the camera housing (or the camera
    /// island's pill) above and the opened shoulders either side, so this is
    /// the width you may actually use.
    /// The content is ``DroppyLiveActivityMetrics/cardContentHeight`` tall.
    public let availableWidth: CGFloat

    /// Live host presentation facts. Product views use these to freeze local
    /// animation or metering while the host is transitioning or concealed.
    public let presentation: LiveActivityPresentationState

    /// Creates a context. Constructed by hosts, read by droplets.
    ///
    /// This exact overload remains the legacy ABI entry point and supplies the
    /// same settled presentation old hosts implicitly provided.
    public init(surface: DropletSurfaceKind, availableWidth: CGFloat) {
        self.init(surface: surface, availableWidth: availableWidth, presentation: .settled)
    }

    /// Creates a context with the current host presentation state.
    public init(
        surface: DropletSurfaceKind,
        availableWidth: CGFloat,
        presentation: LiveActivityPresentationState
    ) {
        self.surface = surface
        self.availableWidth = availableWidth
        self.presentation = presentation
    }
}

/// Why a droplet's activity is not holding the compact slot (DroppyKit 0.6.0).
///
/// Open by design: the host's suppression rules are numerous, private, and
/// change with every surface it gains. A droplet that switches on one must
/// write a `default:`, and anything unrecognized means the same thing as the
/// rest, which is "not now".
public struct DropletLiveActivityYieldReason: RawRepresentable, Hashable, Codable, Sendable,
                                              ExpressibleByStringLiteral, CustomStringConvertible {
    /// The raw reason string, the host's own name for it.
    public let rawValue: String
    /// Creates a reason from a raw string.
    public init(rawValue: String) { self.rawValue = rawValue }
    /// Creates a reason from a raw string.
    public init(_ rawValue: String) { self.rawValue = rawValue }
    /// String-literal convenience.
    public init(stringLiteral value: String) { self.rawValue = value }
    /// The raw value.
    public var description: String { rawValue }

    /// The droplet published `nil`: it asked for nothing.
    public static let idle: DropletLiveActivityYieldReason = "idle"
    /// Another activity outranks this one.
    public static let outranked: DropletLiveActivityYieldReason = "outranked"
    /// The compact surface is suppressed entirely right now: a HUD is up, the
    /// shelf is expanded, a drag is in progress, a lock-screen handoff is
    /// running.
    public static let surfaceSuppressed: DropletLiveActivityYieldReason = "surface-suppressed"
    /// The display the user is on does not render compact activities.
    public static let displayIneligible: DropletLiveActivityYieldReason = "display-ineligible"
    /// The user turned this droplet's activity off.
    public static let userDisabled: DropletLiveActivityYieldReason = "user-disabled"
    /// Both live-activity seats (the island owner and the companion pill)
    /// are already taken. Distinct from ``outranked`` so a droplet can tell
    /// "I lost an arbitration" from "the surface is simply full":
    /// the latter frees up on its own when either seated activity ends
    /// (DroppyKit 0.7.0).
    public static let pairFull: DropletLiveActivityYieldReason = "pair-full"
    /// One of Droppy's own live activities of the same
    /// ``LiveActivityState/kind`` is live, and Droppy keeps one per kind. The
    /// seat comes back by itself when Droppy's ends (DroppyKit 1.23.0).
    ///
    /// Available from DroppyKit 1.23.0.
    public static let duplicatesBuiltIn: DropletLiveActivityYieldReason = "duplicates-built-in"
    /// The activity has said the same thing for longer than
    /// ``DroppyLiveActivityMetrics/staleInterval``, so it stands down until
    /// it publishes a different state or its
    /// ``LiveActivityState/accessibilityValue`` reads differently
    /// (DroppyKit 1.23.0). Only a droplet declaring DroppyKit 1.23.0 or later
    /// hears it, and only for a `progress`, `countdown` or `attention` row.
    ///
    /// Available from DroppyKit 1.23.0.
    public static let stale: DropletLiveActivityYieldReason = "stale"
}

/// Where a droplet's activity currently sits (DroppyKit 0.6.0).
public enum DropletLiveActivitySeat: Hashable, Sendable {
    /// The activity owns the compact surface beside the cutout.
    case compact

    /// The activity is riding the secondary activity pill, because another
    /// owner holds the compact surface: one of Droppy's own activities, or,
    /// on the camera island, Apple's own pill (the microphone, camera or
    /// screen recording capsule), which Droppy's island takes as its body
    /// while the activity it held rides a pill beside it (DroppyKit 1.24.0).
    /// Either way only an activity whose state sets
    /// ``LiveActivityState/joinsPersistentActivitySet``, and whose user
    /// allowed it, rides the pill. Draw your mark for
    /// ``CompactLiveActivityContext/slotSize`` there, as for any companion
    /// pill.
    case secondary

    /// The activity is not presented at all.
    case none(DropletLiveActivityYieldReason)

    /// Convenience: true when the activity is visible anywhere.
    public var isPresented: Bool {
        switch self {
        case .compact, .secondary: return true
        case .none: return false
        }
    }
}

/// The outline of the mark a droplet draws in the round companion pill,
/// which decides the box Droppy holds it to there (DroppyKit 1.32.0).
///
/// Available from DroppyKit 1.32.0.
///
/// Droppy's own companions come in two outlines, and the pill sizes them
/// differently: square artwork (album art, a coding agent's logo) fills the
/// square of ``CompactLiveActivityContext/slotSize`` and is clipped to it,
/// while a progress ring (Pomodoro, High Alert, the calendar) is drawn larger,
/// at ``CompactLiveActivityContext/ringDiameter``, because a circle has no
/// corners to clip. The host cannot tell which one your view is, so you say
/// so through ``LiveActivityProviding/companionMarkShape``.
public enum DropletCompanionMarkShape: Hashable, Sendable {
    /// Square artwork, a glyph or a few characters: held to the square of
    /// ``CompactLiveActivityContext/slotSize`` and clipped to it. The
    /// default.
    case square

    /// A progress ring: held to the circle of
    /// ``CompactLiveActivityContext/ringDiameter`` and clipped to it, so a
    /// ring drawn at that diameter matches Droppy's own companion rings.
    /// Size anything the mark shows instead of the ring for
    /// ``CompactLiveActivityContext/slotSize``, as a square mark would be,
    /// and keep its corners inside the circle: inked at four fifths of the
    /// square, as Droppy's own logos are, nothing is clipped. What sits
    /// inside the ring is yours to size with the ring.
    case ring
}

/// Context passed to the seat-aware compact factories (DroppyKit 0.7.0).
///
/// The same compact accessory is mounted in geometrically different places:
/// a wing beside the notch cutout, an island slot, and the small round
/// companion pill. The zero-argument factories predate that spread and
/// cannot tell them apart; this context is how a droplet renders a 60pt
/// wing differently from a 24pt puck.
public struct CompactLiveActivityContext: Sendable {
    /// The surface family hosting the accessory.
    public let surface: DropletSurfaceKind

    /// The seat the accessory is being rendered for. `.compact` is the
    /// island/notch owner seat; `.secondary` is the detached companion pill.
    public let seat: DropletLiveActivitySeat

    /// The resolved content slot, in points. For the companion pill this is
    /// the square Droppy's own companions draw their mark in (album art, a
    /// coding agent's logo), inset from the puck like theirs; the host scales
    /// a larger mark down to it and clips to it. A mark that declares
    /// ``DropletCompanionMarkShape/ring`` is held to the larger circle of
    /// ``ringDiameter`` instead, and this square still sizes everything it
    /// draws that is not the ring (DroppyKit 1.32.0). For owner wings it is the
    /// part of the wing the accessory may fill, inside the padding the host
    /// already applies at the wing's outer edge, by the row's height; on an
    /// island row, where both accessories share one row, each gets half of
    /// it. The host clips to it.
    public let slotSize: CGSize

    /// Where the host is in mounting this accessory: entering, steady or
    /// leaving, and whether the notch is concealed (DroppyKit 1.23.0).
    ///
    /// Available from DroppyKit 1.23.0.
    ///
    /// The same value reaches your views as
    /// `EnvironmentValues.dropletCompactPresentation`, which updates as the
    /// host moves; read that one in a view, since this context is a
    /// snapshot of the moment the factory ran. ``DroppyCompactClock`` reads
    /// it for you.
    public let presentation: LiveActivityPresentationState

    /// How the row is laid out on the display this accessory is mounted on:
    /// two wings around a notch, one island row, or two wings around the
    /// camera pill (DroppyKit 1.23.0).
    ///
    /// Available from DroppyKit 1.23.0.
    ///
    /// Resolved for this mount's display, not the display under the cursor
    /// that `host.environment.notchGeometry` describes, so a droplet drawn on
    /// two displays at once gets each one right.
    public let compactShell: DropletCompactShell

    /// From the outer edge of ``slotSize`` to the centre of the row's round
    /// end, in points, toward the row's middle; `nil` in the companion pill
    /// and from a host that does not pass it (DroppyKit 1.27.0). Read it
    /// through ``roundEndShift(diameter:)``.
    let roundEndCentreFromSlotEdge: CGFloat?

    /// The outer diameter of Droppy's own companion rings in this pill, in
    /// points; `nil` in the owner wings and from a host that does not pass
    /// it (DroppyKit 1.32.0). Read it through ``ringDiameter``.
    let companionRingDiameter: CGFloat?

    /// Creates a compact context. Constructed by hosts, read by droplets.
    ///
    /// This exact overload is the 0.7.0 ABI entry point; it supplies the
    /// settled presentation and the shell the surface implies.
    public init(surface: DropletSurfaceKind, seat: DropletLiveActivitySeat, slotSize: CGSize) {
        self.init(
            surface: surface,
            seat: seat,
            slotSize: slotSize,
            presentation: .settled,
            compactShell: surface == .dynamicIsland ? .islandCapsule : .notchWings
        )
    }

    /// Creates a compact context with the host's presentation state and the
    /// mount's shell (DroppyKit 1.23.0). Constructed by hosts, read by
    /// droplets.
    ///
    /// Available from DroppyKit 1.23.0.
    public init(
        surface: DropletSurfaceKind,
        seat: DropletLiveActivitySeat,
        slotSize: CGSize,
        presentation: LiveActivityPresentationState,
        compactShell: DropletCompactShell
    ) {
        self.init(
            surface: surface,
            seat: seat,
            slotSize: slotSize,
            presentation: presentation,
            compactShell: compactShell,
            roundEndCentreFromSlotEdge: nil
        )
    }

    /// Creates a compact context that also says where the row's round end
    /// is (DroppyKit 1.27.0): `roundEndCentreFromSlotEdge` is the distance
    /// from the slot's outer edge to the centre of the round end, half the
    /// row's height in from its visible end (past a notch's shoulder), less
    /// the padding the host applies before the slot. `nil` for a seat with
    /// no outer end, the companion pill. Constructed by hosts, read by
    /// droplets through ``roundEndShift(diameter:)``.
    ///
    /// Available from DroppyKit 1.27.0.
    public init(
        surface: DropletSurfaceKind,
        seat: DropletLiveActivitySeat,
        slotSize: CGSize,
        presentation: LiveActivityPresentationState,
        compactShell: DropletCompactShell,
        roundEndCentreFromSlotEdge: CGFloat?
    ) {
        self.init(
            surface: surface,
            seat: seat,
            slotSize: slotSize,
            presentation: presentation,
            compactShell: compactShell,
            roundEndCentreFromSlotEdge: roundEndCentreFromSlotEdge,
            ringDiameter: nil
        )
    }

    /// Creates a compact context that also says how big Droppy's own rings
    /// are in the companion pill (DroppyKit 1.32.0): `ringDiameter` is the
    /// outer diameter of the companion rings Droppy draws there (Pomodoro,
    /// High Alert, the calendar), the circle it holds a
    /// ``DropletCompanionMarkShape/ring`` mark to. `nil` for a seat with no
    /// shared ring, the owner wings. Constructed by hosts, read by droplets
    /// through ``ringDiameter``.
    ///
    /// Available from DroppyKit 1.32.0.
    public init(
        surface: DropletSurfaceKind,
        seat: DropletLiveActivitySeat,
        slotSize: CGSize,
        presentation: LiveActivityPresentationState,
        compactShell: DropletCompactShell,
        roundEndCentreFromSlotEdge: CGFloat?,
        ringDiameter: CGFloat?
    ) {
        self.surface = surface
        self.seat = seat
        self.slotSize = slotSize
        self.presentation = presentation
        self.compactShell = compactShell
        self.roundEndCentreFromSlotEdge = roundEndCentreFromSlotEdge.flatMap { $0.isFinite ? $0 : nil }
        self.companionRingDiameter = ringDiameter.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    /// The diameter to draw a progress ring at in the companion pill, so it
    /// matches Droppy's own companion rings (Pomodoro, High Alert, the
    /// calendar) 1 to 1 (DroppyKit 1.32.0): the outer edge of the ring, its
    /// stroke inset inside it, 24 points beside the built-in notch.
    ///
    /// Available from DroppyKit 1.32.0.
    ///
    /// It is larger than ``slotSize``, the square Droppy's own artwork marks
    /// fill, because a ring has no corners to clip and Droppy's rings ride
    /// closer to the pill's edge than its artwork does. Droppy holds a mark
    /// to this circle only when the droplet declares
    /// ``DropletCompanionMarkShape/ring`` as its
    /// ``LiveActivityProviding/companionMarkShape``; draw the ring at this
    /// diameter, and anything the mark shows instead of it (a glyph, a logo)
    /// for ``slotSize``, as square marks do, with its corners inside the
    /// circle:
    ///
    /// ```swift
    /// Circle()
    ///     .inset(by: 1)
    ///     .trim(from: 0, to: progress)
    ///     .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
    ///     .rotationEffect(.degrees(-90))
    ///     .frame(width: context.ringDiameter, height: context.ringDiameter)
    /// ```
    ///
    /// Optional API, with no check of your own: it is compiled into your
    /// droplet and reads the shorter side of ``slotSize`` on a host before
    /// 1.32.0, and in the owner wings, where rings size to the row, so a
    /// ring drawn at it fills the slot as before. Weak-link DroppyKit
    /// (`@_weakLinked import DroppyKit`), as for every optional API, so
    /// your droplet keeps loading on those hosts; `kit.minAPI` stays as it
    /// is.
    @_alwaysEmitIntoClient
    public var ringDiameter: CGFloat {
        guard DroppyKitBuild.apiVersion >= SemanticVersion(1, 32, 0) else {
            return min(slotSize.width, slotSize.height)
        }
        return _ringDiameter
    }

    /// The host side of ``ringDiameter``: read that instead, which checks
    /// the host first (DroppyKit 1.32.0).
    public var _ringDiameter: CGFloat {
        companionRingDiameter ?? min(slotSize.width, slotSize.height)
    }

    /// How far to move a round element at your accessory's outer end, a
    /// ring, a dot or a round glyph `diameter` points across with its ink
    /// centred in its frame, from where the slot puts it toward the end of
    /// the row, so it keeps as much space to that end as above and below it
    /// (DroppyKit 1.27.0).
    ///
    /// Available from DroppyKit 1.27.0.
    ///
    /// The host pads your slot with the line it gives glyphs and text, which
    /// leaves a ring further from the round end than from the top and bottom
    /// of the row. Droppy's own rings and dots sit in the round end, and this
    /// is the same placement, from the same numbers:
    ///
    /// ```swift
    /// ring.offset(x: -context.roundEndShift(diameter: 14))   // leading accessory
    /// ring.offset(x: context.roundEndShift(diameter: 14))    // trailing accessory
    /// ```
    ///
    /// Positive moves the element toward the end; a small dot can come out
    /// negative, which moves it in, and text beside such a dot moves with
    /// it (offset the dot and its label together). Otherwise only the
    /// element at the outer end moves: offset that one view, not your whole
    /// accessory. It is 0 in the companion pill, which has no outer end. A
    /// glyph that is not round (a badge, a rounded square, a wide mark)
    /// stays where the slot puts it.
    ///
    /// Optional API, with no check of your own: it is compiled into your
    /// droplet and returns 0 on a host before 1.27.0, where the ring stays
    /// where the slot puts it. Weak-link DroppyKit
    /// (`@_weakLinked import DroppyKit`), as for every optional API, so
    /// your droplet keeps loading on those hosts; `kit.minAPI` stays as it
    /// is.
    @_alwaysEmitIntoClient
    public func roundEndShift(diameter: CGFloat) -> CGFloat {
        guard DroppyKitBuild.apiVersion >= SemanticVersion(1, 27, 0) else { return 0 }
        return _roundEndShift(diameter: diameter)
    }

    /// The host side of ``roundEndShift(diameter:)``: call that instead,
    /// which checks the host first (DroppyKit 1.27.0).
    public func _roundEndShift(diameter: CGFloat) -> CGFloat {
        guard let centre = roundEndCentreFromSlotEdge,
              diameter.isFinite, diameter > 0 else { return 0 }
        return diameter / 2 - centre
    }
}

private struct DropletCompactPresentationKey: EnvironmentKey {
    static let defaultValue = LiveActivityPresentationState.settled
}

extension EnvironmentValues {
    /// Where the host is in mounting the compact surface this view sits in:
    /// a live activity's wings or island row, or its companion pill
    /// (DroppyKit 1.23.0).
    ///
    /// Available from DroppyKit 1.23.0.
    ///
    /// Droppy writes it on every compact view it mounts for a droplet and
    /// moves it as the reveal, the exit, a shelf spring or a concealed notch
    /// come and go. Outside a compact mount it reads
    /// ``LiveActivityPresentationState/settled``. Freeze anything you animate
    /// yourself while ``LiveActivityPresentationState/pausesLiveContent`` is
    /// true, or let ``DroppyCompactClock`` do it.
    public var dropletCompactPresentation: LiveActivityPresentationState {
        get { self[DropletCompactPresentationKey.self] }
        set { self[DropletCompactPresentationKey.self] = newValue }
    }
}

/// Adopt to show a compact live activity in the notch or island: small leading
/// and trailing accessories beside the (simulated) notch. The row is compact
/// only, like Droppy's own activities: hovering or clicking it opens the shelf,
/// which is where your controls belong (see ``makeExpanded(context:)``).
///
/// The host owns the presentation slot policy: publishing a state is a
/// request, not a command, and a higher-priority activity (a phone call, a
/// screen recording) can hold the slot.
///
/// External activities share a priority band below Droppy's built-in
/// activities. `DroppyReplacesBuiltIn` is reserved host metadata and does
/// not grant an external droplet a built-in activity's precedence.
///
/// - Note: Maturity: Stable. Covered by the 1.0 compatibility promise.
///   Host support: mounted, and the seat is awarded: `compact` while your row
///   is drawn, `secondary` while your activity rides the companion pill beside
///   one of Droppy's own (only when the state sets
///   `joinsPersistentActivitySet`), or, under the same condition, beside
///   Apple's own pill on the camera island (the microphone, camera or screen
///   recording capsule macOS draws there, while your row held the island,
///   from the Droppy that embeds DroppyKit 1.24.0), `outranked`,
///   `surfaceSuppressed` or `idle` otherwise. See <doc:HostSupport>.
@MainActor public protocol LiveActivityProviding: Droplet {
    /// The droplet's current activity, or `nil` when idle. The host subscribes
    /// once at activation; publish on the main thread.
    var liveActivityState: AnyPublisher<LiveActivityState?, Never> { get }

    /// The host moved this droplet's activity to a different seat
    /// (DroppyKit 0.6.0).
    ///
    /// Publishing a state used to be a request into silence: a droplet could
    /// not tell whether it was on screen, riding the secondary pill, or losing
    /// to something it would never see. So it kept animating content nobody was
    /// looking at, and it had no honest answer when a user asked why the
    /// activity did not appear.
    ///
    /// Use it to stop work, not to argue: there is no verb here for taking the
    /// seat back. A droplet that stops its ticker on
    /// ``DropletLiveActivitySeat/none(_:)`` and restarts it on
    /// ``DropletLiveActivitySeat/compact`` is doing exactly what this exists
    /// for.
    func liveActivitySeatDidChange(_ seat: DropletLiveActivitySeat)

    /// Small view rendered on the leading side of the notch while the
    /// activity holds the compact slot.
    ///
    /// On the camera island the host splits the row around the camera pill
    /// exactly as around a notch: this view gets the wing left of the pill,
    /// in a capsule as tall as the pill (31 points on the 16-inch MacBook
    /// Pro, ``DroppyLiveActivityMetrics/rowHeight(on:)``), not one island
    /// row with the camera in its middle.
    ///
    /// Droppy clips the view to its own wing: the wing's width (the row's
    /// half beside the cutout, padding included) by the row's height. Content
    /// past it is cut, never drawn over the cutout, the other wing or off the
    /// shell. On a Dynamic Island, where both views share one row, the row is
    /// the bound.
    ///
    /// From DroppyKit 1.23.0 implement ``makeCompactLeading(context:)``
    /// instead, which says how big the slot is and where the host is in
    /// mounting it; Droppy calls that one, and its default calls this. A
    /// droplet that implements the context factory can leave this one out:
    /// its default draws nothing.
    func makeCompactLeading() -> AnyView

    /// Small view rendered on the trailing side of the notch while the
    /// activity holds the compact slot: the wing right of the camera pill on
    /// the camera island. Clipped to its own wing, like
    /// ``makeCompactLeading()``. From DroppyKit 1.23.0 implement
    /// ``makeCompactTrailing(context:)`` instead.
    func makeCompactTrailing() -> AnyView

    /// The leading accessory, built for the slot it is mounted in
    /// (DroppyKit 1.23.0). Droppy calls this; its default calls
    /// ``makeCompactLeading()``, so a droplet built before it keeps drawing
    /// exactly what it drew.
    ///
    /// Available from DroppyKit 1.23.0.
    ///
    /// `context.slotSize` is the box inside the host's padding, `context.seat`
    /// is ``DropletLiveActivitySeat/compact``, and `context.compactShell` the
    /// layout on this mount's display. Lay out for the slot, never a fixed
    /// frame. Draw only a static view or one driven by ``DroppyCompactClock``:
    /// the host owns the entrance and the exit, and while it is
    /// ``LiveActivityPresentationPhase/entering`` or
    /// ``LiveActivityPresentationPhase/leaving`` it strips the animation out
    /// of every change in this view, so a root `.transition` or a
    /// `repeatForever` started on appear never plays.
    func makeCompactLeading(context: CompactLiveActivityContext) -> AnyView

    /// The trailing accessory, built for the slot it is mounted in
    /// (DroppyKit 1.23.0). The trailing twin of
    /// ``makeCompactLeading(context:)``; its default calls
    /// ``makeCompactTrailing()``.
    ///
    /// Available from DroppyKit 1.23.0.
    func makeCompactTrailing(context: CompactLiveActivityContext) -> AnyView

    /// A card for the compact activity, which Droppy does not mount.
    ///
    /// A droplet's live activity behaves exactly like Droppy's own: hovering
    /// or clicking the row opens the shelf, where the droplet's shelf widget
    /// is, and no card grows out of the row (DroppyKit 1.8.1). The requirement
    /// stays so droplets already built keep loading; return an empty view in
    /// a new droplet and put controls in a shelf widget.
    func makeExpanded(context: LiveActivityContext) -> AnyView

    /// The mark rendered inside the round companion pill while this activity
    /// rides the secondary seat beside another activity (DroppyKit 0.7.0).
    ///
    /// Defaults to ``makeCompactLeading()``, which is what the host mounted
    /// there before this verb existed. Implement it when the leading wing
    /// accessory does not read at puck scale, and draw for the context's
    /// `slotSize`: the host holds the mark to that square, scaling anything
    /// larger down and clipping it, so a wing-sized view comes out small. A
    /// progress ring declares ``DropletCompanionMarkShape/ring`` through
    /// ``companionMarkShape`` and is drawn at the context's `ringDiameter`
    /// (DroppyKit 1.32.0).
    func makeCompanionCompact(context: CompactLiveActivityContext) -> AnyView

    /// The outline of the mark ``makeCompanionCompact(context:)`` draws,
    /// which decides the box Droppy holds it to in the companion pill
    /// (DroppyKit 1.32.0). Defaults to ``DropletCompanionMarkShape/square``,
    /// what Droppy held every mark to before.
    ///
    /// Available from DroppyKit 1.32.0.
    ///
    /// Return ``DropletCompanionMarkShape/ring`` when the mark is a progress
    /// ring, and draw the ring at the context's
    /// ``CompactLiveActivityContext/ringDiameter``: Droppy then holds the
    /// mark to that circle instead of the smaller square, so the ring
    /// matches its own companion rings. Anything the mark shows instead of
    /// the ring, at other times, stays sized for the context's `slotSize`,
    /// with its corners inside the circle. Return a constant: Droppy reads
    /// it whenever it draws the mark.
    ///
    /// A defaulted requirement: a droplet that weak-links DroppyKit
    /// (`@_weakLinked import DroppyKit`) implements it and keeps its
    /// `kit.minAPI`; a host before 1.32.0 never asks, and holds the mark to
    /// the square as before.
    var companionMarkShape: DropletCompanionMarkShape { get }

    /// Detail content revealed when the user hovers the companion pill and
    /// the host grows it into a wide capsule (the accordion), or `nil` to
    /// keep the centered companion mark during the grow (DroppyKit 0.7.0).
    ///
    /// The view is laid out leading-aligned beside the companion mark inside
    /// the grown capsule. Keep it to a line or two of text-scale content;
    /// the interactive surface remains ``makeExpanded(context:)``.
    ///
    /// Droppy does not call this: its companion pill grows on hover around
    /// the mark alone, for Droppy's own companions and a droplet's alike.
    /// Make the mark complete on its own.
    func makeCompanionDetail(context: LiveActivityContext) -> AnyView?
}

public extension LiveActivityProviding {
    /// Default: ignore seat changes, which is what every droplet written
    /// against DroppyKit 0.5.0 and earlier already does.
    func liveActivitySeatDidChange(_ seat: DropletLiveActivitySeat) {}

    /// Default: the leading compact accessory, exactly what hosts mounted in
    /// the companion pill before DroppyKit 0.7.0. From DroppyKit 1.23.0 it is
    /// the context-taking leading factory, whose own default is the
    /// zero-argument one, so a droplet built before either draws the same.
    func makeCompanionCompact(context: CompactLiveActivityContext) -> AnyView {
        makeCompactLeading(context: context)
    }

    /// Default: the square (DroppyKit 1.32.0), the box Droppy held every
    /// companion mark to before a droplet could say otherwise.
    var companionMarkShape: DropletCompanionMarkShape { .square }

    /// Default: the zero-argument leading accessory (DroppyKit 1.23.0).
    func makeCompactLeading(context: CompactLiveActivityContext) -> AnyView {
        makeCompactLeading()
    }

    /// Default: the zero-argument trailing accessory (DroppyKit 1.23.0).
    func makeCompactTrailing(context: CompactLiveActivityContext) -> AnyView {
        makeCompactTrailing()
    }

    /// Default: nothing (DroppyKit 1.23.0), for a droplet that implements
    /// ``makeCompactLeading(context:)``. A droplet built before 1.23.0
    /// implements this itself.
    func makeCompactLeading() -> AnyView {
        AnyView(EmptyView())
    }

    /// Default: nothing (DroppyKit 1.23.0), for a droplet that implements
    /// ``makeCompactTrailing(context:)``.
    func makeCompactTrailing() -> AnyView {
        AnyView(EmptyView())
    }

    /// Default: no accordion detail; the companion keeps its centered mark
    /// while the capsule grows.
    func makeCompanionDetail(context: LiveActivityContext) -> AnyView? {
        nil
    }

    /// Default: an empty view (DroppyKit 1.23.0). Droppy never mounts the
    /// card, so a new droplet leaves this out and puts its controls in a
    /// shelf widget; one built before 1.23.0 keeps its own.
    func makeExpanded(context: LiveActivityContext) -> AnyView {
        AnyView(EmptyView())
    }
}
