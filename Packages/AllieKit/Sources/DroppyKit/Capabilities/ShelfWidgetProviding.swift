//
//  ShelfWidgetProviding.swift
//  DroppyKit
//
//  The shelf-widget capability. Everything Droppy's core used to decide by
//  switching on a widget enum becomes a declarative descriptor field here, so
//  core keeps its single layout algorithm and droplets supply parameters.
//

import Combine
import SwiftUI

/// Stable identifier of one shelf widget a droplet provides.
public struct ShelfWidgetID: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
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

/// How tall the widget's card should be inside the shelf.
///
/// Both cases describe the card: the area the widget draws in, in points at
/// the Regular shelf size, the same number the harness renders it at. The
/// shelf adds its own slot inset and chrome around it, and the Enlarged shelf
/// size scales the card with everything else. A paired row honours the same
/// height, so a widget with a compact composition declares the height that
/// composition needs too. The height includes
/// ``ShelfWidgetContext/contentInsets``, so content sized to fit exactly
/// budgets 16pt for it alone under a notch and none alone on the island.
public enum ShelfWidgetContentHeight: Sendable, Equatable {
    /// The shelf's standard card height,
    /// ``DroppyShellMetrics/shelfWidgetStandardContentHeight`` points.
    case standard
    /// A fixed card height in points, clamped to
    /// ``DroppyShellMetrics/shelfWidgetFixedContentHeightRange``.
    case fixed(CGFloat)
}

/// Declarative layout parameters for one shelf widget.
///
/// These replace the per-widget width tables Droppy used to hardcode. The
/// shelf owns the single layout algorithm; the widget only supplies numbers.
/// The width fields remain optional solely for source and binary compatibility,
/// but current Droppy hosts admit a descriptor only when both are explicit.
/// `nil` never selects a host geometry fallback; the descriptor is refused.
///
/// Every number here is the widget's RECTANGLE, in points at the Regular
/// shelf size: the area ``ShelfWidgetProviding/makeWidgetView(_:context:)``
/// draws in, which is what ``ShelfWidgetContext/availableSize`` reports back
/// and what the harness renders. The shelf adds its own chrome around it (the
/// slot inset, the side insets, the cutout clearance), and the Enlarged shelf
/// size scales the rectangle with everything else. See ``DroppyShellMetrics``
/// for the chrome. The metrics call the rectangle the card; nothing is drawn
/// around it. Droppy paints no fill or border behind a widget, and a droplet
/// should not either. See <doc:DesignGuidelines>.
public struct ShelfWidgetLayoutTraits: Sendable {
    /// Preferred width of the card in points when the widget is shown alone.
    ///
    /// The shell opens to the card plus its chrome, and never narrower than
    /// ``DroppyShellMetrics/shelfMinimumWidth(usesNotchStyle:)``: a card that
    /// declares less than
    /// ``DroppyShellMetrics/shelfMinimumSoloCardWidth(usesNotchStyle:)`` is
    /// stretched to it rather than centred in a shell that stays wide.
    ///
    /// This remains optional for source and binary compatibility. Current
    /// Droppy hosts refuse a descriptor whose solo width is `nil`; `nil` does
    /// not use a standard solo-width fallback.
    public let preferredSoloWidth: CGFloat?

    /// Preferred width of the card in points when the widget shares a row
    /// with one to three other widgets. The compatibility name "paired" means
    /// every grouped row (`2...4`), not only exactly two widgets. The row
    /// splits its width by ``pairWeight`` and floors each card at
    /// ``minimumWidth``, so this is a preference, not a guarantee.
    ///
    /// This remains optional for source and binary compatibility. Current
    /// Droppy hosts refuse a descriptor whose grouped width is `nil`; `nil`
    /// does not use a standard grouped-width fallback.
    public let preferredPairedWidth: CGFloat?

    /// Relative weight when the shelf splits space across a grouped row. 1 is
    /// an even share. The compatibility name "pair" applies to every row
    /// containing two to four widgets.
    public let pairWeight: Double

    /// Hard minimum width of the card in points. The shelf never lays the
    /// widget out narrower than this in a grouped row. `nil` uses the
    /// shelf's floor.
    public let minimumWidth: CGFloat?

    /// Card height request. See ``ShelfWidgetContentHeight``.
    public let contentHeight: ShelfWidgetContentHeight

    /// Opt-in to wrapping the widget's header row around the camera on a
    /// notched Mac or the camera island (``ShelfWidgetNotchWrapTraits``), or
    /// `nil` to keep the classic layout everywhere. Added in 1.21.0; every widget built before
    /// it, and every widget that leaves this `nil`, never wraps.
    public let notchWrap: ShelfWidgetNotchWrapTraits?

    /// The single composition's size, when the traits were made with
    /// ``init(single:split:splitMinimumWidth:pairWeight:header:)``
    /// (DroppyKit 1.23.0); `nil` for every other initializer, whose one
    /// ``contentHeight`` serves both compositions.
    ///
    /// Available from DroppyKit 1.23.0.
    public let single: ShelfWidgetModeSize?

    /// The split composition's size, on the same terms as ``single``.
    ///
    /// Available from DroppyKit 1.23.0.
    public let split: ShelfWidgetModeSize?

    /// The header row the single composition starts with, on the same terms
    /// as ``single``. ``notchWrap`` carries the same row for hosts that read
    /// the 1.21.0 field.
    ///
    /// Available from DroppyKit 1.23.0.
    public let header: ShelfWidgetHeaderTraits?

    /// Creates layout traits.
    ///
    /// The optional width defaults preserve existing source and binary call
    /// sites, but they do not create a host-layout fallback. A current Droppy
    /// host refuses a widget descriptor unless both `preferredSoloWidth` and
    /// `preferredPairedWidth` are explicit. `minimumWidth` and `contentHeight`
    /// retain their ordinary host defaults.
    public init(
        preferredSoloWidth: CGFloat? = nil,
        preferredPairedWidth: CGFloat? = nil,
        pairWeight: Double = 1,
        minimumWidth: CGFloat? = nil,
        contentHeight: ShelfWidgetContentHeight = .standard
    ) {
        self.preferredSoloWidth = preferredSoloWidth
        self.preferredPairedWidth = preferredPairedWidth
        self.pairWeight = pairWeight
        self.minimumWidth = minimumWidth
        self.contentHeight = contentHeight
        self.notchWrap = nil
        self.single = nil
        self.split = nil
        self.header = nil
    }

    /// Creates traits with a separate single and split composition
    /// (DroppyKit 1.23.0).
    ///
    /// The single composition can be much bigger than the split one: each
    /// gets its own width and its own content height, and the host adds the
    /// insets its clip needs for the placement on top, so no number here
    /// budgets for them. A grouped row is never handed "the single height
    /// less 16" again: it gets the split height.
    ///
    /// ```swift
    /// ShelfWidgetLayoutTraits(
    ///     single: ShelfWidgetModeSize(width: 420, contentHeight: 160),
    ///     split: ShelfWidgetModeSize(width: 210, contentHeight: 96),
    ///     header: .standard // it starts with ShelfWidgetHeader
    /// )
    /// ```
    ///
    /// The legacy fields are filled from the same numbers, for a host or a
    /// harness that reads them: ``preferredSoloWidth`` and
    /// ``preferredPairedWidth`` are the two widths, ``contentHeight`` the
    /// single card (content plus the 16pt it takes alone under a notch) and
    /// ``notchWrap`` the header row.
    ///
    /// - Parameters:
    ///   - single: The widget alone on the shelf.
    ///   - split: The widget in a row of two to four.
    ///   - splitMinimumWidth: The narrowest a row may make the card; `nil`
    ///     takes the shelf's floor.
    ///   - pairWeight: The card's share of a row; 1 is an even share.
    ///   - header: The header row the single composition starts with
    ///     (``ShelfWidgetHeader``), which wraps beside the camera where it
    ///     fits. `nil`, the default, offers no wrap: opt in with
    ///     ``ShelfWidgetHeaderTraits/standard`` only when the widget draws
    ///     ``ShelfWidgetHeader`` at its top.
    ///
    /// Available from DroppyKit 1.23.0.
    public init(
        single: ShelfWidgetModeSize,
        split: ShelfWidgetModeSize,
        splitMinimumWidth: CGFloat? = nil,
        pairWeight: Double = 1,
        header: ShelfWidgetHeaderTraits? = nil
    ) {
        // What a solo card under a notch adds around its content: the
        // `contentInsets` of that mount, read from the SDK's own context so
        // the two never disagree.
        let soloInsets = ShelfWidgetContext(availableSize: .zero, surface: .builtInNotch).contentInsets
        self.preferredSoloWidth = single.width
        self.preferredPairedWidth = split.width
        self.pairWeight = pairWeight
        self.minimumWidth = splitMinimumWidth
        self.contentHeight = .fixed(single.initialContentHeight + soloInsets.top + soloInsets.bottom)
        self.notchWrap = header.map {
            ShelfWidgetNotchWrapTraits(headerHeight: $0.height, besideExtent: $0.besideExtent)
        }
        self.single = single
        self.split = split
        self.header = header
    }

    /// Creates traits that opt in to the notch wrap (1.21.0).
    ///
    /// The same fields as the initializer above, plus `notchWrap`. A droplet
    /// that calls this declares `minAPI` 1.21.0.
    public init(
        preferredSoloWidth: CGFloat? = nil,
        preferredPairedWidth: CGFloat? = nil,
        pairWeight: Double = 1,
        minimumWidth: CGFloat? = nil,
        contentHeight: ShelfWidgetContentHeight = .standard,
        notchWrap: ShelfWidgetNotchWrapTraits?
    ) {
        self.preferredSoloWidth = preferredSoloWidth
        self.preferredPairedWidth = preferredPairedWidth
        self.pairWeight = pairWeight
        self.minimumWidth = minimumWidth
        self.contentHeight = contentHeight
        self.notchWrap = notchWrap
        self.single = nil
        self.split = nil
        self.header = nil
    }
}

/// How a widget's header row wraps around the camera, declared in
/// ``ShelfWidgetLayoutTraits/notchWrap``.
///
/// On a Mac with a notch, a widget that has the shelf to itself can rise
/// into the two bands beside the camera, the way Droppy's own Notes,
/// Pomodoro and Calendar do: its top row splits, one part left of the notch
/// and one right of it, and everything under that row starts below the
/// camera. The shelf gets shorter by roughly the row's height. The camera
/// island wraps the same way around its camera pill (1.22.0): the island's
/// own walls stand at the card's sides and the bands run to the pill plus
/// the 6pt Droppy keeps clear of it, 70 points in the middle on the 16-inch
/// MacBook Pro.
///
/// Declare the height of the header row as your classic layout draws it,
/// inside ``ShelfWidgetContext/contentInsets``, and the narrowest band its
/// two halves still fit in. When the host wraps the widget, it tells the
/// mount through ``ShelfWidgetContext/notchWrap``; when that is `nil` (a
/// grouped row, the Dynamic Island on a display without a camera cutout, an
/// external display, a band narrower than you asked for, a host older than
/// 1.21.0) lay the widget out exactly as before. The host grows the widget's rectangle by what the wrapped row
/// adds over `headerHeight`, so a fixed content height stays the classic one.
public struct ShelfWidgetNotchWrapTraits: Sendable, Equatable {
    /// The classic header row's height, inside the content insets.
    public let headerHeight: CGFloat
    /// The number the host's wrap rule takes, under its 1.21.0 name: how far
    /// the wider of the row's two halves reaches. Read ``besideExtent``.
    @available(macOS, deprecated: 100000, renamed: "besideExtent")
    public let minimumBandWidth: CGFloat

    /// How far the wider of the row's two halves reaches from the card's
    /// edge, where a wrapped row starts (a wrapped context's
    /// ``ShelfWidgetContext/contentInsets`` are zero), labels included
    /// (1.26.0).
    ///
    /// A host from 1.26.0 on wraps the row when
    /// ``DropletCutoutWrap/fitsBesideCutout(surfaceWidth:cutoutWidth:besideExtent:)``
    /// says this fits beside the cutout on the display in hand, the one rule
    /// every surface of Droppy's own uses, and otherwise keeps the classic
    /// layout: the row starts just under the cutout. Declare what the halves
    /// need to show whole: a control that only fits by dropping its label
    /// needs the wider number, so the row hangs under a MacBook's notch
    /// instead of losing it (a title may still shorten). Hosts before 1.26.0
    /// wrap when the band is at least the larger of this and 64 points.
    ///
    /// Compiled into the droplet (it reads the 1.21.0 property), so it needs
    /// no newer host.
    @_alwaysEmitIntoClient
    public var besideExtent: CGFloat { minimumBandWidth }

    /// Creates the declaration (1.26.0).
    ///
    /// Compiled into the droplet and forwarded to the 1.21.0 initializer, so
    /// it needs no newer host: a droplet that declares `minAPI` 1.21.0 or
    /// later spells it this way with no availability check.
    ///
    /// - Parameters:
    ///   - headerHeight: The classic header row's height.
    ///   - besideExtent: How far the wider half reaches from the card's
    ///     edge, labels included.
    @_alwaysEmitIntoClient
    public init(headerHeight: CGFloat, besideExtent: CGFloat) {
        self.init(headerHeight: headerHeight, minimumBandWidth: besideExtent)
    }

    /// Creates the declaration under the old band name (1.21.0).
    ///
    /// Superseded by ``init(headerHeight:besideExtent:)`` in 1.26.0, which
    /// takes the same number under the name the host's rule uses. Kept,
    /// unchanged, for droplets already built with it.
    @available(macOS, deprecated: 100000, renamed: "init(headerHeight:besideExtent:)")
    public init(headerHeight: CGFloat, minimumBandWidth: CGFloat = 56) {
        self.headerHeight = headerHeight
        self.minimumBandWidth = minimumBandWidth
    }
}

/// The bands beside the camera for a widget the host wrapped around the
/// notch or the camera island, handed down in
/// ``ShelfWidgetContext/notchWrap``.
///
/// Both numbers are inside ``ShelfWidgetContext/contentInsets``, which is
/// zero on every edge while the widget is wrapped (the host clips a wrapped
/// card square): after the root's `.padding(context.contentInsets)`, the
/// first `headerHeight` points of the widget start at the card's top edge,
/// beside the camera, exactly where Droppy's own wrapped rows start, with
/// `bandWidth` usable on each side from the card's edge and
/// the middle under the notch, or around the camera island's pill, where
/// nothing may draw. Put the header row's
/// two halves in the bands with ``ShelfWidgetNotchWrapRow``, Droppy's own
/// wrapped row (1.22.0), and start the rest under the row; never raise or lower the
/// row yourself:
///
/// ```swift
/// VStack(spacing: 0) {
///     if let wrap = context.notchWrap {
///         ShelfWidgetNotchWrapRow(wrap) {
///             title
///         } trailing: {
///             addButton
///         }
///     } else {
///         HStack { title; Spacer(); addButton }
///     }
///     list
/// }
/// .padding(context.contentInsets)
/// ```
///
/// `headerHeight` is never less than the declared
/// ``ShelfWidgetNotchWrapTraits/headerHeight``, and grows when the camera is
/// taller than the row, so that what follows the row clears it. On the
/// camera island the row starts 16pt under the island's top, which stands
/// 2.5pt above the pill's, and `headerHeight` grows until what follows
/// clears the pill's floor (33.5pt under the island's top for the 31pt pill).
public struct ShelfWidgetNotchWrap: Sendable, Equatable {
    /// Height of the row beside the camera.
    public let headerHeight: CGFloat
    /// Usable width of each band: from the content edge to the notch, or to
    /// the clearance around the camera island's pill.
    public let bandWidth: CGFloat
    /// Center cutout width between the two bands (`0` when unspecified by an
    /// earlier host; every Droppy so far leaves it `0`, so measure the gap
    /// from the bands rather than from this).
    ///
    /// Available from DroppyKit 1.24.0; a droplet that uses it declares `minAPI` 1.24.0.
    public let cutoutWidth: CGFloat

    /// Creates the geometry. Constructed by hosts, read by droplets.
    public init(headerHeight: CGFloat, bandWidth: CGFloat) {
        self.headerHeight = headerHeight
        self.bandWidth = bandWidth
        self.cutoutWidth = 0
    }

    /// Creates the geometry including the central cutout width between the
    /// two bands. Constructed by hosts, read by droplets.
    ///
    /// Available from DroppyKit 1.24.0.
    public init(headerHeight: CGFloat, bandWidth: CGFloat, cutoutWidth: CGFloat) {
        self.headerHeight = headerHeight
        self.bandWidth = bandWidth
        self.cutoutWidth = cutoutWidth
    }
}

/// The row beside the camera, laid out the way Droppy lays out its own
/// (1.22.0): `leading` pinned to the band left of the notch or the camera
/// island's pill, `trailing` to the band right of it, the middle left empty
/// for the camera, the row as tall as ``ShelfWidgetNotchWrap/headerHeight``,
/// the two halves centred on each other at its top: when the camera makes
/// the row taller than its halves, the room is under them, never above.
///
/// It is Droppy's `NotchWingRow`, the one every wrapped built-in row is drawn
/// with (Pomodoro, Stay Awake, Notes, the Agents widget), so a droplet's row
/// lands exactly where theirs do. Each half's own padding counts against its
/// band, so a side inset goes on the content inside the closure, never on the
/// row, and never move or pad the row itself:
///
/// ```swift
/// VStack(alignment: .leading, spacing: DroppySpacing.sm) {
///     if let wrap = context.notchWrap {
///         ShelfWidgetNotchWrapRow(wrap) {
///             ViewThatFits(in: .horizontal) { title; symbol }
///         } trailing: {
///             addButton(diameter: context.headerWashControlSize)
///         }
///     } else {
///         HStack { title; Spacer(minLength: 0); addButton(diameter: context.headerWashControlSize) }
///     }
///     list
/// }
/// .padding(context.contentInsets)
/// ```
///
/// Added in 1.22.0; a droplet that uses it declares `minAPI` 1.22.0.
public struct ShelfWidgetNotchWrapRow<Leading: View, Trailing: View>: View {
    private let wrap: ShelfWidgetNotchWrap
    private let leading: Leading
    private let trailing: Trailing

    /// Creates the row for the bands the host handed down in
    /// ``ShelfWidgetContext/notchWrap``.
    public init(
        _ wrap: ShelfWidgetNotchWrap,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.wrap = wrap
        self.leading = leading()
        self.trailing = trailing()
    }

    public var body: some View {
        // Keep exact wing layout bounds without tight `.clipped()` modifiers
        // hugging the header controls so corner buttons never get sliced flat
        // on top or trailing rims when pressing or flexing.
        HStack(alignment: .center, spacing: 0) {
            leading
                .frame(maxWidth: wrap.bandWidth, alignment: .leading)
            Spacer(minLength: 0)
            trailing
                .frame(maxWidth: wrap.bandWidth, alignment: .trailing)
        }
        .frame(maxWidth: .infinity)
        .frame(height: wrap.headerHeight, alignment: .top)
    }
}

/// Whether the widget participates in shelf keyboard focus.
///
/// A keyboard-focusable widget is one whose primary surface is a text field.
/// When it opens alone, the host makes the shelf panel key once the view has
/// mounted, so the cursor lands without an extra click; for a field that
/// appears later, ``DropletShelfService/requestKeyboardFocus()`` asks for the
/// same promotion. Both work while the droplet's own page is open in Settings,
/// which is where the panel otherwise yields key. Declare this only for a
/// surface whose primary interaction is typing: a `.none` widget never takes
/// focus and its focus request is refused.
public enum ShelfWidgetFocusPolicy: Sendable {
    /// The widget never takes keyboard focus.
    case none
    /// The widget's primary surface is a text field: the host may make the
    /// shelf panel key for it.
    case keyboardFocusable
}

/// Whether the shelf may mount the widget invisibly ahead of time.
///
/// Current hosts never prewarm external widgets (the safe direction, since
/// prewarming runs code invisibly), so today `.allowed` is a permission the
/// host does not yet use, and `.never` is the guarantee it already keeps.
/// Declare `.never` whenever mounting has user-visible side effects so a
/// future host that does prewarm externals cannot get it wrong.
public enum ShelfWidgetPrewarmPolicy: Sendable {
    /// The shelf may prewarm the widget for smoother first opens.
    case allowed
    /// Never prewarm. Use when mounting has side effects the user must see,
    /// for example a camera widget lighting the privacy LED.
    case never
}

/// Static description of one shelf widget, rendered by the host without
/// calling into the widget's views.
public struct ShelfWidgetDescriptor: Sendable {
    /// Stable identifier, unique within the droplet.
    public let id: ShelfWidgetID

    /// User-visible title, sentence case.
    public let title: String

    /// SF Symbol name for pickers and the widget gallery.
    public let systemImage: String

    /// Declarative layout parameters.
    public let layoutTraits: ShelfWidgetLayoutTraits

    /// Keyboard focus participation.
    public let focusPolicy: ShelfWidgetFocusPolicy

    /// Prewarm participation.
    public let prewarmPolicy: ShelfWidgetPrewarmPolicy

    /// Priority when the compact surface must pick one live widget to show.
    /// Higher wins. 0 is neutral. Forward-declared: current hosts do not yet
    /// consult it, so leave it 0 unless you have a real reason.
    public let activityPriority: Int

    /// Extra keywords for the widget picker's search.
    public let searchKeywords: [String]

    /// Creates a descriptor.
    public init(
        id: ShelfWidgetID,
        title: String,
        systemImage: String,
        layoutTraits: ShelfWidgetLayoutTraits = ShelfWidgetLayoutTraits(),
        focusPolicy: ShelfWidgetFocusPolicy = .none,
        prewarmPolicy: ShelfWidgetPrewarmPolicy = .allowed,
        activityPriority: Int = 0,
        searchKeywords: [String] = []
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.layoutTraits = layoutTraits
        self.focusPolicy = focusPolicy
        self.prewarmPolicy = prewarmPolicy
        self.activityPriority = activityPriority
        self.searchKeywords = searchKeywords
    }
}

/// The kind of surface a droplet view is currently rendered on.
public enum DropletSurfaceKind: Sendable {
    /// The shelf under a built-in physical notch.
    case builtInNotch
    /// The island: on a notchless or external display, on a notched Mac set
    /// to draw the island below its camera, and on the camera island, where
    /// the island sits on the camera pill. Tell the camera island apart with
    /// ``DropletNotchGeometry/cutout``.
    case dynamicIsland
    /// An external display surface.
    case external
}

/// A widget's horizontal position within its shelf row.
///
/// This is deliberately separate from ``ShelfWidgetContext/isPaired``. A
/// three-or-four-card row has both leading and trailing peers around a middle
/// card, whose content must center rather than pretending it owns either
/// edge. The host owns row layout; a product only receives this stable,
/// presentation-neutral placement fact.
public enum ShelfWidgetPlacement: String, Sendable {
    case solo
    case leading
    case trailing
    case middle

    /// Whether the widget shares its row with any other widget. The
    /// compatibility name "paired" includes two-to-four-widget rows.
    public var isPaired: Bool { self != .solo }
}

/// Context passed to widget view factories on every mount.
public struct ShelfWidgetContext: Sendable {
    /// The host-owned layout size for this widget mount.
    ///
    /// A shelf host MUST provide its settled slot width in `width` before it
    /// calls ``ShelfWidgetProviding/makeWidgetView(_:context:)``. A zero
    /// height means this host has no single stable height for the mount;
    /// widgets use their declared ``ShelfWidgetLayoutTraits/contentHeight``
    /// rather than infer height from an animated frame.
    public let availableSize: CGSize

    /// True when the widget shares its row with one to three other widgets.
    /// This compatibility property is true for every grouped row (`2...4`).
    /// Use ``placement`` to distinguish leading, middle, and trailing slots,
    /// and ``isCompact`` to select the grouped visual composition.
    public let isPaired: Bool

    /// The widget's exact row placement. In a three-or-four-widget row, an
    /// inner card receives `.middle`; use this rather than treating every
    /// grouped widget as a leading or trailing peer.
    public let placement: ShelfWidgetPlacement

    /// Whether the host requested the widget's compact composition.
    ///
    /// Every grouped row (`2...4` widgets) is compact. A host may also choose
    /// a compact composition for a solo variant, but it must never hand a
    /// grouped widget a full-density context; use ``placement`` for the
    /// leading, middle, or trailing distinction within that grouped row.
    public let isCompact: Bool

    /// True while the shelf itself is animating open or closed. Freeze
    /// expensive live content while this is true; the shelf's springs must
    /// never compete with widget-internal animation. Droppy's own widgets
    /// with controls (the Clipboard, Terminal, the Camera, OCR, Voice
    /// Transcribe and more) also take no clicks for the spring, with
    /// `.allowsHitTesting(!context.isShelfTransitioning)` at the root, so a
    /// click never lands on a control that is still moving under the
    /// pointer; do the same.
    public let isShelfTransitioning: Bool

    /// True when the view is mounted in a non-interactive preview (settings
    /// mockups, the harness screenshot mode). Skip side effects.
    public let isPreview: Bool

    /// The surface kind hosting the widget.
    public let surface: DropletSurfaceKind

    /// Whether the card is a solo card filling the Dynamic Island, the one
    /// mount the host does not clip at a card corner: the island shell is its
    /// clip. A solo card under a notch is clipped at its 24pt concentric
    /// corner (``DroppyShellMetrics/shelfSoloNotchCardCornerRadius``, 18
    /// before 1.26.0). Products use this only for internal
    /// edge clearance; the host remains the owner of the outer clip.
    public let usesIslandCurvature: Bool

    /// Whether the shelf is drawn over a transparent notch material and the
    /// product should select adaptive foreground colors.
    public let usesAdaptiveForegrounds: Bool

    /// The bands beside the camera when the host wrapped this widget around
    /// the notch, or `nil` for the classic layout. Only ever set for a widget
    /// that opted in through ``ShelfWidgetLayoutTraits/notchWrap``, alone on
    /// the built-in shelf of a Mac with a notch or, since 1.22.0, a camera island (where
    /// ``surface`` is ``DropletSurfaceKind/dynamicIsland`` and
    /// ``usesIslandCurvature`` is true, since the island shell clips the
    /// card). See ``ShelfWidgetNotchWrap``.
    ///
    /// Since the Droppy that embeds DroppyKit 1.24.0 two more mounts carry
    /// it: a card in a grouped row whose width straddles the camera with
    /// bands wide enough (so an opted-in widget can see it while paired),
    /// and a solo widget built on ``ShelfWidgetHeader``,
    /// ``ShelfWidgetScaffold`` or ``ShelfWidgetStageScaffold``, which the
    /// host wraps without the opt-in once it has seen the header drawn.
    /// Added in 1.21.0; contexts built with the older initializers carry `nil`.
    public let notchWrap: ShelfWidgetNotchWrap?

    /// The inset to apply once, at the widget's root: the clearance for the
    /// rounded corner the host clips this rectangle with.
    ///
    /// **8 alone under a notch, 0 for a solo island card, 0 in a grouped row
    /// and 0 while wrapped.** The host clips a solo card under a notch at its
    /// continuous 24pt corner, concentric with the notch shell
    /// (``DroppyShellMetrics/shelfSoloNotchCardCornerRadius``; 18 before
    /// 1.26.0, ``DroppyShellMetrics/shelfWidgetCornerRadius``). On SwiftUI's
    /// own continuous path a square-cornered glyph needs about 7pt on both
    /// axes to clear a 24pt corner (5.25 at 18), so this is 8
    /// (``DroppySpacing/sm``) on every edge there.
    /// A solo card filling the Dynamic Island (``usesIslandCurvature``) is not
    /// clipped at a card corner at all: the island shell clips it and keeps one
    /// even gap around every widget on it, Droppy's and yours, so this is zero
    /// there and the widget draws flush to its rectangle.
    ///
    /// Droppy 16.0.0 and earlier returned zero under the 18pt corner, where a
    /// header's symbol at the top-leading corner lost its corner to the clip,
    /// and 12 on a solo island card, which the card then clipped at 34pt. The
    /// number comes from the Droppy the droplet runs in, so a droplet gets it
    /// without a rebuild.
    ///
    /// The shelf's chrome outside the rectangle (the side gutters, the cutout
    /// and the 1.5pt slot inset) is still the host's: never pad for it, and
    /// never add a spacing token or a corner inset of your own on top of this,
    /// which doubles the gap.
    ///
    /// Alone under a notch it is not how Droppy's own widgets are laid out.
    /// They draw flush to the rectangle and clear the corner element by element
    /// (a header inset by about 11pt and 8pt, row cards rounder than the clip),
    /// so a solo droplet's content sits 8pt in from the edge. One uniform
    /// number is what lets every droplet clear a clip it cannot see.
    ///
    /// **0 on every edge in a grouped row** (1.21.0, ``isPaired``). Two to four
    /// widgets in a row share one alignment: every card's first row starts on
    /// the row's top line (its top edge), its last row ends on the bottom
    /// line (its bottom edge, 16pt over the shell's floor), and its sides
    /// are the gaps the shelf keeps to the walls and to the divider. Droppy's
    /// own widgets draw flush to those edges, so the host clips a grouped
    /// card square and hands it no inset: a droplet's rows land on the same
    /// lines as the built-ins' beside it, where an 8pt inset left its header
    /// 8pt under theirs and its last row 8pt over. The rectangle is the
    /// declared height less the 16pt its insets would have taken, so the
    /// content keeps exactly the room it had. A row is as tall as its tallest
    /// widget, so yours may be given more than it declared: keep the top row
    /// on the top edge, the last row on the bottom edge, and let one
    /// `Spacer(minLength: 0)` between them take the rest.
    ///
    /// **0 on every edge when ``notchWrap`` is set** (1.21.0). A wrapped card
    /// is clipped square, like Droppy's own wrapped cards (Notes, Pomodoro,
    /// the Calendar), so no corner arc can shave a control, and the card's
    /// edges are the 16pt the notch shelf keeps from its walls: the row beside the
    /// camera starts at the card's top edge and its leading and trailing
    /// controls sit flush on its sides, exactly where the built-ins' do. Artwork
    /// that fills a wrapped card rounds itself, as on a solo island card. On
    /// the camera island (1.22.0) the island shell is the clip, as for every solo
    /// island card, and the card's edges are the island's 16pt in (its
    /// 14.5pt inset and the 1.5pt slot).
    ///
    /// A declared ``ShelfWidgetContentHeight/fixed(_:)`` or dynamic height is
    /// the whole rectangle, this inset included: budget 16pt of it alone under
    /// a notch. The host draws a solo card under a notch those 8pt past
    /// its slot on every edge, so the content inside them sits on the
    /// shell's own inset, where every built-in card's content sits; a solo
    /// island card, a grouped row and a wrapped card spend none, and are
    /// handed the height less those 16pt.
    ///
    /// Artwork that fills a grouped or wrapped card rounds itself at
    /// ``DroppyShellMetrics/shelfWidgetCornerRadius``, since that card is
    /// clipped square.
    ///
    /// Apply it as one `.padding(context.contentInsets)` at the root:
    ///
    /// ```swift
    /// VStack(alignment: .leading, spacing: DroppySpacing.smd) {
    ///     header
    ///     body
    /// }
    /// .padding(context.contentInsets)
    /// .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    /// ```
    ///
    /// A widget's root gets no background, fill, outline or rounded box of its
    /// own (see <doc:DesignGuidelines>), and a fill drawn to hold ordinary
    /// content is a card, not an exception. The one narrow exception is
    /// artwork that IS the widget's content, a picture filling the whole tile
    /// the way Droppy's own Weather card is painted with its condition sky.
    /// That artwork shows the tile's edge, so the content over it pads
    /// ``DroppySpacing/mdl`` on every edge in place of this, and the artwork
    /// goes after the padding so it still reaches the rounded edge:
    ///
    /// ```swift
    /// content
    ///     .padding(DroppySpacing.mdl)
    ///     .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    ///     .background { artwork }
    /// ```
    ///
    /// On a solo island card no card corner clips the artwork, so round it
    /// yourself there, at ``DroppyShellMetrics/shelfFullBleedCornerRadius``,
    /// the way the Weather card rounds its sky.
    public var contentInsets: EdgeInsets {
        // `DroppySpacing.sm` clears the host's solo notch card corner
        // (`DroppyShellMetrics.shelfSoloNotchCardCornerRadius`, 24, which
        // needs about 7); a radius change there changes this. A solo island card takes none: the
        // island shell clips it, not a card corner.
        let inset: CGFloat = usesIslandCurvature ? 0 : DroppySpacing.sm
        // Wrapped around the notch (1.21.0) the host clips the card square,
        // so there is no corner to clear: the row beside the camera starts at
        // the card's top edge and its controls sit on the card's sides, where
        // every built-in wrapped row's do (16pt from the shell's walls).
        guard notchWrap == nil else { return EdgeInsets() }
        // In a grouped row (1.21.0) the host clips the card square too, so a
        // droplet's rows start on the row's top line and end on its floor,
        // flush with the built-ins beside it, and its sides keep the gap
        // every card keeps from the divider and the walls.
        guard !isPaired else { return EdgeInsets() }
        return EdgeInsets(top: inset, leading: inset, bottom: inset, trailing: inset)
    }

    /// Creates a context. Constructed by hosts, read by droplets.
    public init(
        availableSize: CGSize,
        isPaired: Bool = false,
        isShelfTransitioning: Bool = false,
        isPreview: Bool = false,
        surface: DropletSurfaceKind = .builtInNotch
    ) {
        self.init(
            availableSize: availableSize,
            isPaired: isPaired,
            placement: isPaired ? .leading : .solo,
            isCompact: isPaired,
            isShelfTransitioning: isShelfTransitioning,
            isPreview: isPreview,
            surface: surface,
            usesIslandCurvature: false,
            usesAdaptiveForegrounds: false
        )
    }

    /// Creates a context with the complete host-owned presentation facts.
    /// The legacy initializer above remains intact for already compiled
    /// droplets and older source clients.
    public init(
        availableSize: CGSize,
        isPaired: Bool,
        placement: ShelfWidgetPlacement,
        isCompact: Bool,
        isShelfTransitioning: Bool,
        isPreview: Bool,
        surface: DropletSurfaceKind,
        usesIslandCurvature: Bool,
        usesAdaptiveForegrounds: Bool
    ) {
        let isGrouped = isPaired || placement.isPaired
        self.availableSize = availableSize
        self.isPaired = isGrouped
        self.placement = placement
        // Grouped cards always use the compact composition. Keeping this
        // normalization in the SDK makes the public context truthful even
        // when a host builds it through the legacy initializer above or sends
        // a grouped placement with a stale `isPaired` flag.
        self.isCompact = isGrouped || isCompact
        self.isShelfTransitioning = isShelfTransitioning
        self.isPreview = isPreview
        self.surface = surface
        self.usesIslandCurvature = usesIslandCurvature
        self.usesAdaptiveForegrounds = usesAdaptiveForegrounds
        self.notchWrap = nil
    }

    /// Creates a context that can carry the notch wrap (1.21.0). The same
    /// facts as the initializer above, plus `notchWrap`. In 1.21.0 it dropped
    /// the wrap on every island card; since 1.22.0 it keeps it on one, for
    /// the camera island, and drops it only in a grouped row and on an
    /// external display.
    public init(
        availableSize: CGSize,
        isPaired: Bool,
        placement: ShelfWidgetPlacement,
        isCompact: Bool,
        isShelfTransitioning: Bool,
        isPreview: Bool,
        surface: DropletSurfaceKind,
        usesIslandCurvature: Bool,
        usesAdaptiveForegrounds: Bool,
        notchWrap: ShelfWidgetNotchWrap?
    ) {
        let isGrouped = isPaired || placement.isPaired
        self.availableSize = availableSize
        self.isPaired = isGrouped
        self.placement = placement
        self.isCompact = isGrouped || isCompact
        self.isShelfTransitioning = isShelfTransitioning
        self.isPreview = isPreview
        self.surface = surface
        self.usesIslandCurvature = usesIslandCurvature
        self.usesAdaptiveForegrounds = usesAdaptiveForegrounds
        // Solo cards or grouped cards straddling a camera cutout on a built-in
        // display can wrap around the notch or camera island pill. External
        // displays without a cutout never carry it; non-straddling grouped
        // cards receive `nil` directly from the host.
        self.notchWrap = surface == .external ? nil : notchWrap
    }
}

/// Adopt to contribute one or more widgets to the notch shelf.
///
/// Every member is main-actor isolated, inherited from ``Droplet``.
///
/// ## When the host reads the descriptors
///
/// The host reads ``widgetDescriptors`` (and, for a
/// ``ShelfWidgetDynamicLayoutProviding`` droplet,
/// ``ShelfWidgetDynamicLayoutProviding/currentLayoutTraits(for:)``):
///
/// - when the droplet starts, stops, is updated or is removed;
/// - after the droplet broadcasts a state change, which is any of these: its
///   `objectWillChange` fires (when the droplet is an `ObservableObject`, as
///   every `droppykit new` scaffold is); one of its keys in
///   ``DropletPreferencesService`` changes; an `@Observable` property read
///   during the previous read changes (when the droplet is not an
///   `ObservableObject`); or ``DropletInstallStateService/statePublisher``
///   fires;
/// - when the droplet calls ``DropletShelfService/invalidateLayout(for:)``, or
///   its ``ShelfWidgetDynamicLayoutProviding/shelfWidgetLayoutInvalidationPublisher``
///   emits.
///
/// Broadcasts are coalesced: a burst costs one read, and the host makes at
/// most about four a second however often the droplet broadcasts. A read
/// that changed nothing changes nothing on screen. One that did is applied
/// live, without a relaunch: a new widget id appears in the shelf's widget
/// picker, Settings and search; an id the droplet stops declaring leaves the
/// shelf, while the user's placement of it is kept, so it returns to the
/// same slot when the droplet offers it again; a changed title or symbol
/// shows wherever the widget is listed; and a changed width or height
/// re-lays the open shelf out on its own spring.
///
/// So a widget that should appear only once the droplet is configured can
/// return no descriptor until then and declare it the moment it is: write
/// the setting through `host.preferences`, or publish it on the droplet's
/// own `objectWillChange`. State held by another object reaches the host
/// only through one of those broadcasts: forward that object's
/// `objectWillChange` to the droplet's own, or store the value in
/// preferences. The widget's view is yours to keep current; a broadcast
/// re-reads descriptors and does not rebuild a mounted view whose
/// descriptor is unchanged.
///
/// Droppy 16.0.1 and earlier read the descriptors only when the droplet
/// started, stopped, was updated or was removed, and when it called
/// ``DropletShelfService/invalidateLayout(for:)``.
///
/// - Note: Maturity: Stable. Covered by the 1.0 compatibility promise.
///   Host support: mounted. Droppy lays a droplet's widget out with the
///   same algorithm as its own, from the traits in your descriptor. See
///   <doc:HostSupport>.
@MainActor public protocol ShelfWidgetProviding: Droplet {
    /// The widgets this droplet provides right now. Read on the occasions
    /// listed above, never on a timer; keep it stable, cheap and free of side
    /// effects, and return the same descriptor for the same state, since the
    /// host compares each read with the last one to decide what to update.
    var widgetDescriptors: [ShelfWidgetDescriptor] { get }

    /// Builds the widget's live view. Views render on dark shelf surfaces;
    /// use light foreground colors and the DroppyKit design tokens.
    ///
    /// Hosts MUST call this with `.solo`, `isPaired == false`, and the settled
    /// solo slot width for a one-widget row. For every grouped row of two to
    /// four widgets, hosts MUST set `isPaired` and `isCompact` to `true`, pass
    /// each widget's settled slot width, and assign `.leading`, `.middle`, or
    /// `.trailing` according to its real position. Providers MUST render both
    /// the solo and grouped contexts from these facts; they must not infer row
    /// count from a product-specific width table.
    func makeWidgetView(_ id: ShelfWidgetID, context: ShelfWidgetContext) -> AnyView

    /// Optional inline settings popover shown from the widget's gear affordance.
    /// Return `nil` when the widget has no inline settings. Defaults to `nil`.
    func makeWidgetSettingsPopover(_ id: ShelfWidgetID) -> AnyView?
}

public extension ShelfWidgetProviding {
    func makeWidgetSettingsPopover(_ id: ShelfWidgetID) -> AnyView? { nil }
}

/// Optional live-layout refinement for a shelf widget provider.
///
/// This deliberately lives beside ``ShelfWidgetProviding`` instead of adding
/// a requirement to it: an already compiled droplet keeps the original
/// protocol witness table, while a newer product can opt into a host refresh
/// when product-owned content changes its requested canvas. The host still
/// owns the layout envelope and clamps every returned trait before using it.
@MainActor public protocol ShelfWidgetDynamicLayoutProviding: ShelfWidgetProviding {
    /// The current layout traits for one declared widget, or `nil` to keep its
    /// descriptor's static traits. Callers ask at explicit pre-size and render
    /// edges; this must be cheap and must not create views.
    ///
    /// No ``ShelfWidgetContext`` reaches this call, so a height computed to fit
    /// the content exactly cannot tell which
    /// ``ShelfWidgetContext/contentInsets`` it will get: budget the 16pt a
    /// solo card under a notch takes, the larger of the two (a solo island
    /// card takes none).
    func currentLayoutTraits(for id: ShelfWidgetID) -> ShelfWidgetLayoutTraits?

    /// Emits after a product-owned layout input changes. The value identifies
    /// the widget whose traits the host should re-read; it carries no product
    /// model data across the bundle boundary.
    var shelfWidgetLayoutInvalidationPublisher: AnyPublisher<ShelfWidgetID, Never> { get }
}

public extension ShelfWidgetDynamicLayoutProviding {
    func currentLayoutTraits(for id: ShelfWidgetID) -> ShelfWidgetLayoutTraits? { nil }

    var shelfWidgetLayoutInvalidationPublisher: AnyPublisher<ShelfWidgetID, Never> {
        Empty(completeImmediately: true).eraseToAnyPublisher()
    }
}

// MARK: - Dynamic shelf appearance hooks

private struct DropletShelfSlotContentWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

private struct DropletShelfWidgetTextColorKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

public extension EnvironmentValues {
    /// The settled content width of the shelf slot hosting this widget, the
    /// dynamic width hook added in DroppyKit 0.2. The host writes it on every
    /// external widget mount once the slot's layout settles; when non-nil it
    /// supersedes any self-measurement, so the widget reads its correct
    /// compression state from frame 0 instead of reflowing after it measures
    /// itself. `nil` outside a host mount (previews, the harness), where you
    /// should fall back to measuring.
    var dropletShelfSlotContentWidth: CGFloat? {
        get { self[DropletShelfSlotContentWidthKey.self] }
        set { self[DropletShelfSlotContentWidthKey.self] = newValue }
    }

    /// The host-resolved widget foreground override, or `nil` for Automatic.
    ///
    /// This value intentionally travels as a SwiftUI environment value rather
    /// than through ``ShelfWidgetContext``: `Color` is presentation state, not
    /// a sendable layout fact, and the host can update it live when the user
    /// changes the Widget Text setting. External widget modules must read this
    /// key instead of declaring a same-named local EnvironmentKey, whose type
    /// identity cannot receive the host's value.
    var dropletShelfWidgetTextColor: Color? {
        get { self[DropletShelfWidgetTextColorKey.self] }
        set { self[DropletShelfWidgetTextColorKey.self] = newValue }
    }
}
