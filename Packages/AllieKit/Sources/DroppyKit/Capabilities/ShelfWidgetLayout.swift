//
//  ShelfWidgetLayout.swift
//  DroppyKit
//
//  The host-owned widget box (DroppyKit 1.23.0).
//
//  A widget built through `ShelfWidgetCompositionProviding` never touches
//  the outer box. Droppy pads it by the clearance its clip needs, makes it
//  fill the card, clips it, blocks a second entrance transition and takes no
//  clicks while the shelf springs, and hands the droplet the exact box that
//  is left, its mode and the metrics to lay it out with. Those cannot be
//  overridden or doubled, because the droplet is never asked for them.
//

import SwiftUI

// MARK: - The mode and the box

/// What a widget mount is, and the box it draws in (DroppyKit 1.23.0).
///
/// The host builds one for every mount and hands it to
/// ``ShelfWidgetCompositionProviding/makeWidgetContent(_:layout:)``, and the
/// same value is in the environment (``SwiftUI/EnvironmentValues/dropletWidgetLayout``)
/// for every building block inside the widget. Branch on ``mode``, never on
/// a width: ``density`` is already the host's answer to "how much room".
///
/// Available from DroppyKit 1.23.0.
public struct ShelfWidgetLayout: Sendable, Equatable {
    /// Where the widget is.
    public enum Mode: Sendable, Equatable {
        /// Alone on the shelf: the full single composition.
        case single
        /// Alone on the shelf with the header row wrapped beside the camera
        /// (a notched Mac or the camera island): the single composition,
        /// with ``ShelfWidgetHeader`` drawn into the bands.
        case singleWrapped(ShelfWidgetNotchWrap)
        /// Sharing a row with one to three other widgets: the split
        /// composition, in this slot.
        case split(ShelfWidgetPlacement)
    }

    /// How much room the host gave the mount.
    public enum Density: Sendable, Equatable {
        /// Alone on the shelf.
        case regular
        /// In a row of two to four widgets.
        case compact
        /// In a row so full the card is narrower than
        /// ``DroppyWidgetMetrics/tightCardWidth``: drop the least essential
        /// control, as Pomodoro does.
        case tight
    }

    /// Where the widget is.
    public let mode: Mode
    /// How much room the mount has.
    public let density: Density
    /// The settled box inside the host's insets, in points at the Regular
    /// shelf size: exactly what the widget's content is laid out in. Never a
    /// frame from the middle of a spring. Its height is zero while the host
    /// has not measured the card yet (the first frame of a mount, a
    /// preview); lay out to the box, not to this number.
    public let contentSize: CGSize
    /// The metrics for this mount: spacing, control sizes, the type scale.
    public let metrics: DroppyWidgetMetrics
    /// The shelf's shape.
    public let surface: DropletSurfaceKind
    /// `false` while the shelf springs open or closed and in a preview: the
    /// host takes no clicks then and blocks animations, so do not start one.
    public let isInteractive: Bool
    /// The mount is a non-interactive preview (Settings, the Custom Shelf
    /// editor, the harness's screenshots). Skip side effects.
    public let isPreview: Bool
    /// The mount is on a shelf the user can see. Pause timers, polling and
    /// animation while it is `false`.
    public let isVisible: Bool
    /// The host draws the shelf over a transparent notch and asks for
    /// adaptive foregrounds.
    public let usesAdaptiveForegrounds: Bool
    /// The primary ink: the user's Widget Text colour when one applies, the
    /// label colour under adaptive foregrounds, white on the notch.
    public let foreground: Color

    /// Carries notch-wrap bands when a split (straddling) mount wraps around
    /// the camera cutout, where `mode` remains `.split(...)`.
    private let wrappedNotchBands: ShelfWidgetNotchWrap?

    /// Creates a layout. Constructed by hosts, read by droplets.
    public init(
        mode: Mode,
        density: Density,
        contentSize: CGSize,
        surface: DropletSurfaceKind,
        isInteractive: Bool,
        isPreview: Bool,
        isVisible: Bool,
        usesAdaptiveForegrounds: Bool,
        foreground: Color
    ) {
        self.init(
            mode: mode,
            density: density,
            contentSize: contentSize,
            surface: surface,
            isInteractive: isInteractive,
            isPreview: isPreview,
            isVisible: isVisible,
            usesAdaptiveForegrounds: usesAdaptiveForegrounds,
            foreground: foreground,
            notchWrap: nil
        )
    }

    /// Creates a layout with explicit notch-wrap bands even for split mounts
    /// that straddle the camera cutout. Constructed by hosts, read by droplets.
    ///
    /// Available from DroppyKit 1.24.0.
    public init(
        mode: Mode,
        density: Density,
        contentSize: CGSize,
        surface: DropletSurfaceKind,
        isInteractive: Bool,
        isPreview: Bool,
        isVisible: Bool,
        usesAdaptiveForegrounds: Bool,
        foreground: Color,
        notchWrap: ShelfWidgetNotchWrap?
    ) {
        let isSplit: Bool
        let resolvedWrap: ShelfWidgetNotchWrap?
        switch mode {
        case .single:
            isSplit = false
            resolvedWrap = nil
        case .singleWrapped(let wrap):
            isSplit = false
            resolvedWrap = wrap
        case .split:
            isSplit = true
            resolvedWrap = notchWrap
        }
        // A split mount is never `.regular`, and a single one never compact:
        // the density follows the mode whatever a caller passed.
        let resolvedDensity: Density = isSplit ? (density == .regular ? .compact : density) : .regular
        self.mode = mode
        self.density = resolvedDensity
        self.contentSize = contentSize
        self.metrics = DroppyWidgetMetrics.metrics(for: resolvedDensity, isWrapped: resolvedWrap != nil)
        self.surface = surface
        self.isInteractive = isInteractive
        self.isPreview = isPreview
        self.isVisible = isVisible
        self.usesAdaptiveForegrounds = usesAdaptiveForegrounds
        self.foreground = foreground
        self.wrappedNotchBands = resolvedWrap
    }

    /// The widget shares its row.
    public var isSplit: Bool {
        if case .split = mode { return true }
        return false
    }

    /// The widget is alone on the shelf, wrapped or not.
    public var isSingle: Bool { !isSplit }

    /// The bands beside the camera while the header row is wrapped (either
    /// alone or straddling the cutout in a grouped row).
    public var notchWrap: ShelfWidgetNotchWrap? {
        if case .singleWrapped(let wrap) = mode { return wrap }
        return wrappedNotchBands
    }

    /// True when the mount wraps a camera cutout (`notchWrap != nil`).
    ///
    /// Available from DroppyKit 1.24.0; a droplet that uses it declares `minAPI` 1.24.0.
    public var isWrapped: Bool { notchWrap != nil }

    /// The widget's slot in its row; `.solo` alone.
    public var placement: ShelfWidgetPlacement {
        if case .split(let placement) = mode { return placement }
        return .solo
    }

    /// The secondary ink (0.82 of ``foreground``).
    public var secondaryForeground: Color { foreground.opacity(0.82) }
    /// The tertiary ink (0.60 of ``foreground``).
    public var tertiaryForeground: Color { foreground.opacity(0.60) }

    /// The host's density rule: a card in a row narrower than
    /// ``DroppyWidgetMetrics/tightCardWidth`` is tight, any other card in a
    /// row compact, a card alone regular.
    public static func density(isSplit: Bool, cardWidth: CGFloat?) -> Density {
        guard isSplit else { return .regular }
        if let cardWidth, cardWidth > 0, cardWidth < DroppyWidgetMetrics.tightCardWidth { return .tight }
        return .compact
    }

    /// The ink a mount uses before any Widget Text colour applies.
    public static func standardForeground(usesAdaptiveForegrounds: Bool) -> Color {
        usesAdaptiveForegrounds ? AdaptiveColors.primaryTextAuto : AdaptiveColors.notchSurfacePrimaryText
    }

    /// What a building block reads outside a host mount (a SwiftUI preview,
    /// a view drawn on its own): alone on the notch.
    static let standalone = ShelfWidgetLayout(
        mode: .single,
        density: .regular,
        contentSize: .zero,
        surface: .builtInNotch,
        isInteractive: true,
        isPreview: true,
        isVisible: true,
        usesAdaptiveForegrounds: false,
        foreground: AdaptiveColors.notchSurfacePrimaryText
    )
}

public extension ShelfWidgetContext {
    /// The same mount as a ``ShelfWidgetLayout`` (DroppyKit 1.23.0), derived
    /// from this context: the mode from ``placement`` and ``notchWrap``, the
    /// density from the settled slot width, the box from ``availableSize``
    /// less ``contentInsets``. A widget still on
    /// ``ShelfWidgetProviding/makeWidgetView(_:context:)`` reads it to use the
    /// building blocks without moving to
    /// ``ShelfWidgetCompositionProviding``.
    ///
    /// Available from DroppyKit 1.23.0.
    var layout: ShelfWidgetLayout {
        let mode: ShelfWidgetLayout.Mode
        if isPaired {
            mode = .split(placement)
        } else if let notchWrap {
            mode = .singleWrapped(notchWrap)
        } else {
            mode = .single
        }
        let insets = contentInsets
        return ShelfWidgetLayout(
            mode: mode,
            density: ShelfWidgetLayout.density(isSplit: isPaired, cardWidth: availableSize.width),
            contentSize: CGSize(
                width: max(0, availableSize.width - insets.leading - insets.trailing),
                height: max(0, availableSize.height - insets.top - insets.bottom)
            ),
            surface: surface,
            isInteractive: !isShelfTransitioning && !isPreview,
            isPreview: isPreview,
            isVisible: !isPreview,
            usesAdaptiveForegrounds: usesAdaptiveForegrounds,
            foreground: ShelfWidgetLayout.standardForeground(usesAdaptiveForegrounds: usesAdaptiveForegrounds),
            notchWrap: notchWrap
        )
    }
}

// MARK: - Per-mode sizes

/// How tall one composition's content is (DroppyKit 1.23.0).
///
/// Content height, not the card's: the host adds the insets its clip needs
/// for the placement (16 alone under a notch, none in a row, beside the
/// camera or alone on the island), so a number never has an inset baked in.
///
/// Available from DroppyKit 1.23.0.
public enum ShelfWidgetModeHeight: Sendable, Equatable {
    /// A fixed content height in points, clamped to
    /// ``DroppyWidgetMetrics/contentHeightRange``.
    case content(CGFloat)
    /// As tall as the content wants at the settled slot width, measured by
    /// the host and clamped to `range` (itself clamped to
    /// ``DroppyWidgetMetrics/contentHeightRange``). The content's ideal
    /// height is what a `VStack` of its rows measures with no height
    /// proposed; a `Spacer` counts as nothing. The shelf opens at the lower
    /// bound the first time and grows on its own spring once the widget has
    /// been measured.
    case fitting(range: ClosedRange<CGFloat>)
}

/// One composition's size: its card width and its content height
/// (DroppyKit 1.23.0).
///
/// Available from DroppyKit 1.23.0.
public struct ShelfWidgetModeSize: Sendable, Equatable {
    /// The card's width in points at the Regular shelf size. Alone, the shell
    /// never opens narrower than
    /// ``DroppyShellMetrics/shelfMinimumSoloCardWidth(usesNotchStyle:)``; in
    /// a row this is a preference the row shares out by weight.
    public let width: CGFloat
    /// The content's height.
    public let height: ShelfWidgetModeHeight

    /// A fixed content height.
    public init(width: CGFloat, contentHeight: CGFloat) {
        self.width = width
        self.height = .content(contentHeight)
    }

    /// Any height.
    public init(width: CGFloat, height: ShelfWidgetModeHeight) {
        self.width = width
        self.height = height
    }

    /// The fixed content height, or `nil` for a fitting one.
    public var contentHeight: CGFloat? {
        if case .content(let value) = height { return value }
        return nil
    }

    /// The height the card is sized at before the host has measured a
    /// fitting widget: the fixed height, or the fitting range's lower bound.
    public var initialContentHeight: CGFloat {
        let range = DroppyWidgetMetrics.contentHeightRange
        let raw: CGFloat
        switch height {
        case .content(let value): raw = value
        case .fitting(let fit): raw = fit.lowerBound
        }
        guard raw.isFinite else { return range.lowerBound }
        return min(max(raw, range.lowerBound), range.upperBound)
    }
}

/// The header row a widget's single composition starts with
/// (DroppyKit 1.23.0), declared in
/// ``ShelfWidgetLayoutTraits/init(single:split:splitMinimumWidth:pairWeight:header:)``.
///
/// Opt in with `header: .standard` when the widget starts with
/// ``ShelfWidgetHeader`` (on its own or in ``ShelfWidgetScaffold``): Droppy
/// then wraps the row beside the camera on a notched Mac and the camera
/// island wherever its halves fit, and the header block draws itself there.
/// No numbers to keep in step: ``standard`` is the row the header block
/// draws. Leave it `nil` (the default) for a widget with no such row. A
/// widget that declares a header and does not draw ``ShelfWidgetHeader``
/// while wrapped is not wrapped again: the host checks, so nothing lands
/// under the camera.
///
/// Available from DroppyKit 1.23.0.
public struct ShelfWidgetHeaderTraits: Sendable, Equatable {
    /// The classic header row's height, inside the box.
    public let height: CGFloat
    /// The number the host's wrap rule takes, under its 1.23.0 name: how far
    /// the wider of the row's two halves reaches. Read ``besideExtent``.
    @available(macOS, deprecated: 100000, renamed: "besideExtent")
    public let minimumBandWidth: CGFloat

    /// How far the wider of the row's two halves reaches from the card's
    /// edge, where a wrapped row starts, control labels included (1.26.0).
    /// A host from 1.26.0 on wraps the row when
    /// ``DropletCutoutWrap/fitsBesideCutout(surfaceWidth:cutoutWidth:besideExtent:)``
    /// says it fits beside the cutout, and otherwise starts it just under
    /// the cutout. Compiled into the droplet (it reads the 1.23.0
    /// property), so it needs no newer host than the type itself.
    @_alwaysEmitIntoClient
    public var besideExtent: CGFloat { minimumBandWidth }

    /// Creates the traits (1.26.0).
    ///
    /// Compiled into the droplet and forwarded to the 1.23.0 initializer, so
    /// it needs no newer host than the type itself.
    ///
    /// - Parameters:
    ///   - height: The classic header row's height.
    ///   - besideExtent: How far the wider half reaches from the box's edge,
    ///     labels included.
    @_alwaysEmitIntoClient
    public init(
        height: CGFloat = DroppyWidgetMetrics.single.headerHeight,
        besideExtent: CGFloat
    ) {
        self.init(height: height, minimumBandWidth: besideExtent)
    }

    /// Creates the traits under the old band name (1.23.0).
    ///
    /// Superseded by ``init(height:besideExtent:)`` in 1.26.0, which takes
    /// the same number under the name the host's rule uses. Kept, unchanged,
    /// for droplets already built with it.
    @available(macOS, deprecated: 100000, renamed: "init(height:besideExtent:)")
    public init(
        height: CGFloat = DroppyWidgetMetrics.single.headerHeight,
        minimumBandWidth: CGFloat = DroppyWidgetMetrics.wrapMinimumBandWidth
    ) {
        self.height = height
        self.minimumBandWidth = minimumBandWidth
    }

    /// ``ShelfWidgetHeader``'s row: 34pt, its halves reaching 64 from the
    /// box's edge.
    public static let standard = ShelfWidgetHeaderTraits(
        height: DroppyWidgetMetrics.single.headerHeight,
        besideExtent: DroppyWidgetMetrics.wrapMinimumBandWidth
    )
}

// MARK: - The opt-in protocol

/// Adopt to let Droppy own the widget's box (DroppyKit 1.23.0).
///
/// The droplet supplies the content of each composition; Droppy pads it by
/// the clearance its clip needs, makes it fill the card, clips it, gives it
/// the mount's font, ink and wash controls (a `Button` with no style of its
/// own is the wash), blocks a second entrance transition and takes no clicks
/// while the shelf springs. None of that can be forgotten, doubled or
/// overridden, because the droplet is never asked for it.
///
/// ```swift
/// extension WorldClockDroplet: ShelfWidgetCompositionProviding {
///     public func makeWidgetContent(_ id: ShelfWidgetID, layout: ShelfWidgetLayout) -> AnyView {
///         // Its traits declare `header: .standard`: the scaffold's
///         // header row wraps beside the camera.
///         AnyView(DropletWidgetComposition {
///             ShelfWidgetScaffold("World Clock", systemImage: "globe") { clocks }
///         } split: {
///             ShelfWidgetScaffold("World Clock", systemImage: "globe") { firstClock }
///         })
///     }
/// }
/// ```
///
/// The protocol's extension implements
/// ``ShelfWidgetProviding/makeWidgetView(_:context:)`` with the same box, so
/// the harness and any host draw the widget the same way. Droppy calls
/// ``makeWidgetContent(_:layout:)`` itself and ignores a `makeWidgetView`
/// of your own.
///
/// Available from DroppyKit 1.23.0; a droplet that adopts it declares
/// `minAPI` 1.23.0.
@MainActor public protocol ShelfWidgetCompositionProviding: ShelfWidgetProviding {
    /// The widget's content for one mount. Content only: no padding, no
    /// root frame, no background, no transition, no hit-testing gate.
    func makeWidgetContent(_ id: ShelfWidgetID, layout: ShelfWidgetLayout) -> AnyView
}

public extension ShelfWidgetCompositionProviding {
    /// The content in the host's box, for a host that mounts the classic way
    /// (the harness).
    func makeWidgetView(_ id: ShelfWidgetID, context: ShelfWidgetContext) -> AnyView {
        let layout = context.layout
        return AnyView(DropletWidgetBox(layout: layout, contentInsets: context.contentInsets) {
            makeWidgetContent(id, layout: layout)
        })
    }
}

// MARK: - The box

/// The box Droppy mounts a widget's content in (DroppyKit 1.23.0): the
/// insets once, the full card, the mount's environment, no entrance
/// transition and no clicks mid-spring. Droppy wraps every
/// ``ShelfWidgetCompositionProviding`` widget in it; a widget never builds
/// one itself.
///
/// Available from DroppyKit 1.23.0.
public struct DropletWidgetBox<Content: View>: View {
    private let layout: ShelfWidgetLayout
    private let contentInsets: EdgeInsets
    private let content: Content

    /// The box for a classic context.
    public init(context: ShelfWidgetContext, @ViewBuilder content: () -> Content) {
        self.layout = context.layout
        self.contentInsets = context.contentInsets
        self.content = content()
    }

    /// The box for a layout and the insets its clip needs.
    public init(layout: ShelfWidgetLayout, contentInsets: EdgeInsets, @ViewBuilder content: () -> Content) {
        self.layout = layout
        self.contentInsets = contentInsets
        self.content = content()
    }

    public var body: some View {
        content
            // The content box: whatever is left inside the insets, never the
            // content's own size, so a varying list is laid out at the box
            // and never grows the card.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .padding(contentInsets)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(layout.foreground)
            .droppyWidgetMount(layout)
    }
}

public extension View {
    /// The mount's environment around a widget (DroppyKit 1.23.0): its
    /// ``ShelfWidgetLayout`` for the building blocks, the body font of its
    /// type scale for unstyled `Text`, no animation on insertion or while
    /// the shelf springs, and no clicks while it springs. With
    /// `defaultsButtonsToWash`, Droppy's wash is also the style of every
    /// `Button` that sets none (``DroppyWashButtonStyle``) at the mount's
    /// control size.
    ///
    /// ``DropletWidgetBox`` applies it, with the wash, around every
    /// ``ShelfWidgetCompositionProviding`` widget. Droppy applies it without
    /// the wash around a widget on the classic
    /// ``ShelfWidgetProviding/makeWidgetView(_:context:)``, whose buttons
    /// keep the style they set (a `Link`, a `Menu` or a `Toggle` styled as a
    /// button would otherwise change look). A widget never needs to apply it.
    ///
    /// Available from DroppyKit 1.23.0.
    func droppyWidgetMount(_ layout: ShelfWidgetLayout, defaultsButtonsToWash: Bool = true) -> some View {
        modifier(DropletWidgetMountModifier(layout: layout, defaultsButtonsToWash: defaultsButtonsToWash))
    }
}

private extension View {
    @ViewBuilder
    func droppyWashDefault(_ isOn: Bool) -> some View {
        if isOn {
            buttonStyle(DroppyWashButtonStyle())
        } else {
            self
        }
    }
}

private struct DropletWidgetMountModifier: ViewModifier {
    let layout: ShelfWidgetLayout
    let defaultsButtonsToWash: Bool
    /// False until the mount's first frame is on screen: the insertion
    /// transaction is the one a root `.transition` would replay the host's
    /// entrance with.
    @State private var hasAppeared = false

    func body(content: Content) -> some View {
        let blocksAnimation = !hasAppeared || !layout.isInteractive
        content
            .environment(\.dropletWidgetLayout, layout)
            .environment(\.droppyWashControlSize, layout.metrics.controlSize)
            .droppyFlatGlassControls()
            .font(layout.metrics.font(.body))
            .droppyWashDefault(defaultsButtonsToWash)
            // The host's shelf already animates the card in, out and through
            // a resize. A droplet's root `.transition` or `withAnimation` on
            // the same transaction plays a second entrance over it, and an
            // animation started mid-spring competes with the spring. Both
            // land instantly instead; animation inside a settled widget is
            // untouched.
            .transaction { transaction in
                guard blocksAnimation else { return }
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
            .allowsHitTesting(layout.isInteractive)
            .onAppear { hasAppeared = true }
    }
}

// MARK: - Choosing the composition

/// The single and the split composition of one widget, of which the host
/// draws the one the mount is (DroppyKit 1.23.0).
///
/// Picked by ``ShelfWidgetLayout/mode``, not by measuring: the shelf sizes
/// the card from your declaration, so the composition is decided before the
/// first frame. Inside each, lay rows out to fit (``ShelfWidgetRows``).
///
/// ```swift
/// DropletWidgetComposition {
///     ShelfWidgetScaffold("Disks", systemImage: "internaldrive") { allDisks }
/// } split: {
///     ShelfWidgetScaffold("Disks", systemImage: "internaldrive") { busiestDisk }
/// }
/// ```
///
/// Available from DroppyKit 1.23.0.
public struct DropletWidgetComposition<Single: View, Split: View>: View {
    private let single: Single
    private let split: Split
    @Environment(\.dropletWidgetLayout) private var layout

    /// Creates the two compositions.
    public init(@ViewBuilder single: () -> Single, @ViewBuilder split: () -> Split) {
        self.single = single()
        self.split = split()
    }

    public var body: some View {
        if (layout ?? .standalone).isSplit {
            split
        } else {
            single
        }
    }
}

// MARK: - Environment

private struct DropletWidgetLayoutKey: EnvironmentKey {
    static let defaultValue: ShelfWidgetLayout? = nil
}

private struct DropletWidgetIsVisibleKey: EnvironmentKey {
    static let defaultValue: Bool = true
}

private struct DroppyWashControlSizeKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

public extension EnvironmentValues {
    /// The mount's ``ShelfWidgetLayout`` (DroppyKit 1.23.0), or `nil`
    /// outside a widget mount. Droppy writes it at every widget mount; every
    /// building block reads it.
    ///
    /// Available from DroppyKit 1.23.0.
    var dropletWidgetLayout: ShelfWidgetLayout? {
        get { self[DropletWidgetLayoutKey.self] }
        set { self[DropletWidgetLayoutKey.self] = newValue }
    }

    /// Whether the widget is on a shelf the user can see right now
    /// (DroppyKit 1.23.0): `false` in a preview, on a shelf another surface
    /// covers, and once the widget is unmounted. Pause a timer, a
    /// `TimelineView` or polling while it is `false`
    /// (``DroppyWidgetTimeline`` does). Droppy writes it at every widget
    /// mount, a droplet's built against an older DroppyKit too; `true`
    /// outside a mount.
    ///
    /// Available from DroppyKit 1.23.0.
    var dropletWidgetIsVisible: Bool {
        get { self[DropletWidgetIsVisibleKey.self] }
        set { self[DropletWidgetIsVisibleKey.self] = newValue }
    }

    /// The wash size a `Button` with no style of its own takes inside a
    /// widget (DroppyKit 1.23.0), or `nil` for 34. The mount sets
    /// ``DroppyWidgetMetrics/controlSize``, ``ShelfWidgetHeader`` the header's
    /// and a list row 24.
    ///
    /// Available from DroppyKit 1.23.0.
    var droppyWashControlSize: CGFloat? {
        get { self[DroppyWashControlSizeKey.self] }
        set { self[DroppyWashControlSizeKey.self] = newValue }
    }
}

public extension View {
    /// The wash size of every unstyled `Button` inside (DroppyKit 1.23.0).
    /// See ``SwiftUI/EnvironmentValues/droppyWashControlSize``.
    ///
    /// Available from DroppyKit 1.23.0.
    func droppyWashControlSize(_ size: CGFloat) -> some View {
        environment(\.droppyWashControlSize, size)
    }
}

/// Set to `true` by ``ShelfWidgetHeader`` (DroppyKit 1.23.0), which is how
/// the host knows a widget that declared a header really draws one before
/// it wraps the row beside the camera. Read by hosts.
///
/// Available from DroppyKit 1.23.0.
public struct ShelfWidgetHeaderPresenceKey: PreferenceKey {
    public static let defaultValue = false
    public static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}
