//
//  PresentationCapabilities.swift
//  DroppyKit
//
//  Small presentation-facing capabilities: HUDs, menu bar extras, and the
//  lock screen status strip.
//

import SwiftUI
import Combine

/// Marker capability for droplets that present transient HUDs.
///
/// There are no callbacks to implement: present through
/// ``DropletHUDService`` on the host. Declaring the conformance is a
/// statement of intent for review and for anyone reading the droplet's
/// source; it is deliberately redundant with the `hud` capability string,
/// which is what the runtime actually gates on.
///
/// - Important: **Retained, and safe to adopt.** Earlier releases described
///   this protocol as provisional and said it might be withdrawn in a minor
///   release. That promise was wrong and is retracted: a conformance emits a
///   protocol descriptor that shipped bundles reference, and three published
///   droplets already carry one, so removing the protocol would stop those
///   bundles LOADING; a marker with no requirements is still ABI. It stays
///   for the life of 0.x and is covered by the 1.0 compatibility promise like
///   any other published protocol.
///
///   What remains true is that adopting it is optional: the runtime gates on
///   the `hud` manifest string, so presenting through `host.hud` works whether
///   or not you conform. See COMPATIBILITY.md at the repository root.
///
/// - Note: Maturity: Stable. Covered by the 1.0 compatibility promise.
@MainActor public protocol HUDPresenting: Droplet {}

/// Static description of a menu bar extra a droplet contributes. The host
/// shows it as a tile in Droppy's Command Center, the panel under Droppy's
/// one menu bar icon.
public struct MenuBarExtraDescriptor {
    /// The tile's title, also read by VoiceOver, sentence case.
    public let title: String

    /// SF Symbol shown on the tile.
    public let systemImage: String

    /// Builds the content shown when the tile is pressed.
    ///
    /// Called each time the content opens, on the descriptor read at that
    /// moment, so a value the closure captures is current for that opening.
    /// The host shows it as a detail over the Command Center's page, at the
    /// panel's width; give a list that can grow without bound a fixed height
    /// and let it scroll.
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

    /// Creates a descriptor.
    public init(title: String, systemImage: String, makeContent: @escaping @MainActor @Sendable () -> AnyView) {
        self.title = title
        self.systemImage = systemImage
        self.makeContent = makeContent
    }
}

/// Adopt to contribute a menu bar extra.
///
/// This is the only supported way to offer something from the menu bar. The
/// host shows the extra as a tile in Droppy's Command Center (the panel
/// under Droppy's one menu bar icon): its symbol and title, and a press opens
/// its content. The first time a droplet offers an extra, the host puts its
/// tile on a Command Center page; the user can move, resize or remove it like
/// any tile. The host owns the tile and its content, and withdraws both when
/// the droplet is disabled, updated, removed, or fails to deactivate. Never
/// create an `NSStatusItem` of your own: a droplet runs in-process, so
/// nothing stops you, but Droppy cannot order, hide or remove an item it did
/// not create, and one your teardown misses stays in the user's menu bar with
/// no owner until Droppy quits.
///
/// ## When the host reads the extra
///
/// The host calls ``makeMenuBarExtra()`` and adds, updates or removes the
/// tile to match:
///
/// - when the droplet starts, stops, is updated or is removed;
/// - each time the user opens its content;
/// - after the droplet broadcasts a state change, which is any of these:
///   its `objectWillChange` fires (when the droplet is an `ObservableObject`,
///   as every `droppykit new` scaffold is); one of its keys in
///   ``DropletPreferencesService`` changes; an `@Observable` property read
///   during the previous call changes (when the droplet is not an
///   `ObservableObject`); or ``DropletInstallStateService/statePublisher``
///   fires.
///
/// So a "Show in Command Center" switch stored through `host.preferences`
/// applies at once, and an extra that returns `nil` until something starts
/// appears when it starts. State held by another object reaches the host only
/// through one of those broadcasts: forward that object's `objectWillChange`
/// to the droplet's own, or store the value in preferences.
///
/// Broadcasts are coalesced: a burst costs one call, and the host makes at
/// most about four a second however often the droplet broadcasts. It redraws
/// the tile only when ``MenuBarExtraDescriptor/systemImage`` or
/// ``MenuBarExtraDescriptor/title`` changed, so a symbol or a short title is
/// the way to show live state; never animate it by returning a new symbol
/// every frame.
///
/// Hosts up to Droppy 16.0.1 read the extra only when the droplet starts,
/// stops, is updated or is removed. Hosts before the Command Center showed
/// the extra as a status item of its own, with its content in a menu.
///
/// - Note: Maturity: Supported. The host consumer has been available since
///   0.3.2. Requires the `menu-bar` capability.
@MainActor public protocol MenuBarExtraProviding: Droplet {
    /// The extra to show, or `nil` when the droplet currently contributes
    /// none. Returning `nil` is how a droplet withdraws its extra; the host
    /// removes its tile. Called on the occasions listed above, never on a timer;
    /// keep it cheap and free of side effects.
    func makeMenuBarExtra() -> MenuBarExtraDescriptor?
}

/// One entry in the lock screen status widget strip.
public struct LockScreenStatusEntry: Sendable, Equatable, Codable {
    /// Stable identifier within the droplet.
    public let id: String

    /// SF Symbol shown in the strip.
    public let systemImage: String

    /// Short status text, for example a remaining time.
    public let text: String

    /// Secondary label beside `text` in the horizontal strip style, for
    /// example a mode name. `nil` shows the primary text alone.
    public let detail: String?

    /// Compact value rendered inside the ring in the rounded strip style.
    /// `nil` falls back to the SF Symbol.
    public let roundedCenterText: String?

    /// Caption under the ring in the rounded strip style. `nil` falls back
    /// to `text`.
    public let roundedBottomText: String?

    /// Ring progress in `0...1` for the rounded strip style, for example a
    /// timer's remaining fraction. `nil` draws the idle arc.
    public let progress: Double?

    /// Whether the host should re-render this entry at second cadence while
    /// the display is awake. This is intentionally independent from
    /// ``progress``: a timer can update its text every second without
    /// rendering a rounded progress ring.
    public let ticksEverySecond: Bool

    /// Creates an entry. Everything past `text` is optional chip payload;
    /// omitting all of it produces the plain horizontal strip entry.
    /// This is the original ABI entry point. Keep its exact symbol and infer
    /// cadence from ring progress so pre-cadence droplets retain their
    /// behavior.
    public init(
        id: String,
        systemImage: String,
        text: String,
        detail: String? = nil,
        roundedCenterText: String? = nil,
        roundedBottomText: String? = nil,
        progress: Double? = nil
    ) {
        self.init(
            id: id,
            systemImage: systemImage,
            text: text,
            detail: detail,
            roundedCenterText: roundedCenterText,
            roundedBottomText: roundedBottomText,
            progress: progress,
            ticksEverySecond: progress != nil
        )
    }

    /// Creates an entry with an explicit display cadence.
    public init(
        id: String,
        systemImage: String,
        text: String,
        detail: String? = nil,
        roundedCenterText: String? = nil,
        roundedBottomText: String? = nil,
        progress: Double? = nil,
        ticksEverySecond: Bool
    ) {
        self.id = id
        self.systemImage = systemImage
        self.text = text
        self.detail = detail
        self.roundedCenterText = roundedCenterText
        self.roundedBottomText = roundedBottomText
        self.progress = progress
        self.ticksEverySecond = ticksEverySecond
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case systemImage
        case text
        case detail
        case roundedCenterText
        case roundedBottomText
        case progress
        case ticksEverySecond
    }

    /// Older persisted entries predate an explicit cadence flag. Preserve
    /// their established interpretation by deriving cadence from progress
    /// when the new key is absent.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let id = try values.decode(String.self, forKey: .id)
        let systemImage = try values.decode(String.self, forKey: .systemImage)
        let text = try values.decode(String.self, forKey: .text)
        let detail = try values.decodeIfPresent(String.self, forKey: .detail)
        let roundedCenterText = try values.decodeIfPresent(String.self, forKey: .roundedCenterText)
        let roundedBottomText = try values.decodeIfPresent(String.self, forKey: .roundedBottomText)
        let progress = try values.decodeIfPresent(Double.self, forKey: .progress)
        self.init(
            id: id,
            systemImage: systemImage,
            text: text,
            detail: detail,
            roundedCenterText: roundedCenterText,
            roundedBottomText: roundedBottomText,
            progress: progress,
            ticksEverySecond: try values.decodeIfPresent(Bool.self, forKey: .ticksEverySecond) ?? (progress != nil)
        )
    }
}

/// Adopt to publish a status entry on Droppy's lock screen surface.
///
/// - Note: Maturity: Stable. Covered by the 1.0 compatibility promise.
@MainActor public protocol LockScreenStatusProviding: Droplet {
    /// The droplet's current lock screen status, or `nil` for none. The host
    /// subscribes once at activation; publish on the main thread.
    var lockScreenStatus: AnyPublisher<LockScreenStatusEntry?, Never> { get }
}
