//
//  DropletWidgetKit.swift
//  DroppyKit
//
//  The building blocks of a shelf widget (DroppyKit 1.23.0): the header row
//  that wraps beside the camera by itself, the scaffold around it, value
//  rows, whole-row lists with "N more", a control row that folds into a More
//  disc, the ring, the readout, the empty state, the text field, a timeline
//  that pauses with the widget, and the automatic wash every unstyled button
//  takes. Each one reads the mount's `ShelfWidgetLayout` from the
//  environment, so none takes a size.
//
//  They are Droppy's own pieces, not drawings of them: the wrapped row is
//  `ShelfWidgetNotchWrapRow`, which Droppy's `NotchWingRow` draws with; the
//  readout is the one Pomodoro draws its time with; the ring arc is the one
//  System Stats draws with; the controls are the wash; every number comes
//  from `DroppyWidgetMetrics`, which Droppy's own widgets read.
//

import AppKit
import SwiftUI

// MARK: - The automatic wash

/// Droppy's wash for a `Button`, disc or pill by its label (DroppyKit 1.23.0):
/// a symbol on Pomodoro's disc, words on its pill, at the mount's control
/// size.
///
/// Droppy sets it as the style of each `Button` that sets none inside a
/// ``ShelfWidgetCompositionProviding`` widget, so a plain `Button` there is
/// already right. A widget on the classic
/// ``ShelfWidgetProviding/makeWidgetView(_:context:)`` is never restyled:
/// set the style yourself there (`droppykit lint` warns about a `Button`
/// with no style in a widget file). A button in a popover or a sheet Droppy
/// presents for the droplet keeps the native look: the host marks what it
/// presents. A `.popover` or `.sheet` the widget opens itself inherits the
/// mount's style like any other modifier, so give the buttons there a style
/// of their own. Set it yourself only for an accent:
///
/// ```swift
/// Button("Start", systemImage: "play.fill") { start() }
///     .buttonStyle(DroppyWashButtonStyle(tone: .accent(.orange)))
/// ```
///
/// The size comes from ``SwiftUI/EnvironmentValues/droppyWashControlSize``:
/// 28 in the header row wherever it is (1.29.0); in the body 34 alone and 28
/// in a row; 24 in a narrow row or a list row.
///
/// Available from DroppyKit 1.23.0.
public struct DroppyWashButtonStyle: PrimitiveButtonStyle {
    private let tone: DroppyWashTone
    private let size: CGFloat?

    /// Creates the style.
    /// - Parameters:
    ///   - tone: ``DroppyWashTone/neutral``, or the accent for the one action
    ///     the widget is for.
    ///   - size: The disc or pill height; `nil` takes the mount's.
    public init(tone: DroppyWashTone = .neutral, size: CGFloat? = nil) {
        self.tone = tone
        self.size = size
    }

    public func makeBody(configuration: Configuration) -> some View {
        DroppyWashAutomaticButton(configuration: configuration, tone: tone, size: size)
    }
}

private struct DroppyWashAutomaticButton: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let tone: DroppyWashTone
    let size: CGFloat?
    @Environment(\.dropletPresentedSurface) private var isPresentedSurface
    @Environment(\.droppyWashControlSize) private var environmentSize
    @Environment(\.dropletWidgetLayout) private var layout

    var body: some View {
        if isPresentedSurface {
            // A popover or a sheet Droppy presents for the droplet inherits
            // the mount's environment; controls there are native, never wash.
            // Keyed on the host's own mark, never on `\.isPresented`: SwiftUI
            // reports that true at the root of every NSHostingView, the
            // shelf's included, so every plain button of every composition
            // widget drew as a grey native rounded rect (P2-11, 23 Nov 2026).
            Button(configuration)
                .buttonStyle(.automatic)
        } else {
            Button(configuration)
                .buttonStyle(DroppyWashShapeButtonStyle(
                    height: size ?? environmentSize ?? DroppyWashSize.solo,
                    tone: tone,
                    usesAdaptiveForegrounds: layout?.usesAdaptiveForegrounds ?? false
                ))
        }
    }
}

/// The disc or the pill, decided by the label's own width: a label no wider
/// than about three quarters of the control is a symbol and takes the disc.
private struct DroppyWashShapeButtonStyle: ButtonStyle {
    let height: CGFloat
    let tone: DroppyWashTone
    let usesAdaptiveForegrounds: Bool

    func makeBody(configuration: Configuration) -> some View {
        let isSmall = height < 30
        DroppyWashControl(
            isPressed: configuration.isPressed,
            shape: DroppyWashAutomaticShape(),
            tone: tone,
            usesAdaptiveForegrounds: usesAdaptiveForegrounds,
            sized: DroppyWashAutomaticLayout(height: height, horizontalPadding: isSmall ? 9 : 16) {
                configuration.label
                    .font(.system(size: isSmall ? 12 : 15, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        )
    }
}

private struct DroppyWashAutomaticLayout: Layout {
    let height: CGFloat
    let horizontalPadding: CGFloat

    private func isSymbol(_ ideal: CGSize) -> Bool { ideal.width <= height * 0.72 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let label = subviews.first else { return CGSize(width: height, height: height) }
        let ideal = label.sizeThatFits(.unspecified)
        guard !isSymbol(ideal) else { return CGSize(width: height, height: height) }
        let natural = ceil(ideal.width) + horizontalPadding * 2
        let width = proposal.width.map { min(natural, max(height, $0)) } ?? natural
        return CGSize(width: max(height, width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let label = subviews.first else { return }
        let padding = bounds.width > bounds.height + 0.5 ? horizontalPadding : 0
        label.place(
            at: CGPoint(x: bounds.midX, y: bounds.midY),
            anchor: .center,
            proposal: ProposedViewSize(width: max(0, bounds.width - padding * 2), height: bounds.height)
        )
    }
}

private struct DroppyWashAutomaticShape: InsettableShape {
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let insetRect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard insetRect.width > 0, insetRect.height > 0 else { return Path() }
        if rect.width <= rect.height + 0.5 { return Circle().path(in: insetRect) }
        return Capsule(style: .continuous).path(in: insetRect)
    }

    func inset(by amount: CGFloat) -> DroppyWashAutomaticShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

private struct DropletPresentedSurfaceKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True inside content Droppy presents for a droplet in a popover or a
    /// sheet of its own (the host's presenters set it), where a plain
    /// `Button` keeps the native look instead of the automatic wash. False
    /// everywhere else, the shelf's mount included.
    var dropletPresentedSurface: Bool {
        get { self[DropletPresentedSurfaceKey.self] }
        set { self[DropletPresentedSurfaceKey.self] = newValue }
    }
}

// MARK: - Header

/// A widget's header row (DroppyKit 1.23.0): a 12pt medium symbol and a 12pt
/// semibold title in secondary ink, the controls that act on the whole widget
/// at its trailing end.
///
/// Alone on a notched Mac or the camera island, it wraps itself beside the
/// camera whenever the host offers it: the title in the left band, dropping
/// its words for its symbol before it reaches the camera, the controls in the
/// right band at 28pt, nothing in between. Everywhere else it is the classic
/// row, ``DroppyWidgetMetrics/headerHeight`` tall, its controls at the same
/// 28pt (``DroppyWidgetMetrics/headerControlSize``, 34 alone before 1.29.0)
/// centred in it: a header's buttons are one size on every Mac. Declare
/// `header: .standard` in
/// ``ShelfWidgetLayoutTraits/init(single:split:splitMinimumWidth:pairWeight:header:)``
/// (the default is `nil`, no wrap) and draw this at the top: nothing else
/// to keep in step. Its title is looked up in your droplet's own String
/// Catalog first, then Droppy's.
///
/// ```swift
/// ShelfWidgetHeader("World Clock", systemImage: "globe") {
///     Button("Seconds", systemImage: "clock") { showsSeconds.toggle() }
///         .labelStyle(.iconOnly)
/// }
/// ```
///
/// Available from DroppyKit 1.23.0.
public struct ShelfWidgetHeader<Trailing: View>: View {
    private let title: String
    private let systemImage: String?
    private let stringsBundle: Bundle?
    private let trailing: Trailing
    @Environment(\.dropletWidgetLayout) private var layout
    @Environment(\.dropletShelfWidgetTextColor) private var textColor

    /// Creates the row.
    /// - Parameters:
    ///   - title: The widget's name, sentence case, looked up in your
    ///     droplet's own String Catalog first, then Droppy's.
    ///   - systemImage: Its SF Symbol, or `nil`.
    ///   - dso: Filled in by the compiler; never pass it.
    ///   - trailing: The controls that act on the whole widget. A plain
    ///     `Button` is the wash at the header's size.
    public init(
        _ title: String,
        systemImage: String? = nil,
        dso: UnsafeRawPointer = #dsohandle,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.init(title, systemImage: systemImage, stringsBundle: DropletStringCatalog.bundle(containing: dso), trailing: trailing)
    }

    init(_ title: String, systemImage: String?, stringsBundle: Bundle?, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.systemImage = systemImage
        self.stringsBundle = stringsBundle
        self.trailing = trailing()
    }

    public var body: some View {
        let resolved = layout ?? .standalone
        let metrics = resolved.metrics
        let ink = DroppyWidgetInk(layout: resolved, override: textColor)
        Group {
            if let wrap = resolved.notchWrap {
                // Match `ShelfWidgetNotchWrapRow`'s exact wing geometry without
                // tight `.clipped()` bounds hugging the header controls so
                // corner buttons never get sliced flat on top or trailing edges
                // when pressing or flexing. `label(...)` already enforces
                // `.lineLimit(1).truncationMode(.tail)` within `wrap.bandWidth`.
                HStack(alignment: .center, spacing: 0) {
                    // The words go before the title reaches the camera.
                    ViewThatFits(in: .horizontal) {
                        label(metrics: metrics, ink: ink, showsTitle: true)
                        label(metrics: metrics, ink: ink, showsTitle: systemImage == nil)
                    }
                    .frame(maxWidth: wrap.bandWidth, alignment: .leading)
                    Spacer(minLength: 0)
                    controls(metrics: metrics)
                        .frame(maxWidth: wrap.bandWidth, alignment: .trailing)
                }
                .frame(maxWidth: .infinity)
                .frame(height: wrap.headerHeight, alignment: .top)
            } else {
                HStack(spacing: metrics.headerSpacing) {
                    label(metrics: metrics, ink: ink, showsTitle: true)
                    Spacer(minLength: DroppySpacing.sm)
                    controls(metrics: metrics)
                }
                .frame(height: metrics.headerHeight)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .preference(key: ShelfWidgetHeaderPresenceKey.self, value: true)
    }

    private func label(metrics: DroppyWidgetMetrics, ink: DroppyWidgetInk, showsTitle: Bool) -> some View {
        HStack(spacing: metrics.headerSpacing) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(metrics.headerSymbolFont)
            }
            if showsTitle {
                Text(verbatim: DropletStringCatalog.localized(title, in: stringsBundle))
                    .font(metrics.font(.header))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .foregroundStyle(ink.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func controls(metrics: DroppyWidgetMetrics) -> some View {
        HStack(spacing: metrics.controlSpacing) {
            trailing
        }
        .environment(\.droppyWashControlSize, metrics.headerControlSize)
    }
}

public extension ShelfWidgetHeader where Trailing == EmptyView {
    /// A header with no controls.
    init(_ title: String, systemImage: String? = nil, dso: UnsafeRawPointer = #dsohandle) {
        self.init(title, systemImage: systemImage, stringsBundle: DropletStringCatalog.bundle(containing: dso)) { EmptyView() }
    }
}

// MARK: - Scaffold

/// A widget's whole layout (DroppyKit 1.23.0): the header row, the content
/// laid out at the room that is left, and an optional last row of controls
/// on the card's bottom line.
///
/// It is the layout every Droppy widget shares, with Droppy's numbers:
/// - the header on the top edge, wrapped beside the camera where the host
///   offers it (``ShelfWidgetHeader``);
/// - ``DroppyWidgetMetrics/sectionSpacing`` down to the content, which is
///   laid out with zero minimums, so a varying list never grows the card;
/// - alone, the content hangs from the header; in a row the room a taller
///   neighbour gives opens above it, so its last row ends on the row's
///   bottom line beside the built-ins;
/// - the footer, a ``DroppyWidgetMetrics/controlRowHeight`` row on the
///   bottom line, its controls centred, so control rows on both sides of a
///   divider share their centre line.
///
/// ```swift
/// ShelfWidgetScaffold("Disks", systemImage: "internaldrive") {
///     Button("Eject all", systemImage: "eject") { ejectAll() }
/// } content: {
///     ShelfWidgetRows(disks) { disk in
///         ShelfWidgetValueRow(disk.name, value: disk.free)
///     }
/// }
/// ```
///
/// Available from DroppyKit 1.23.0.
public struct ShelfWidgetScaffold<Trailing: View, Content: View, Footer: View>: View {
    private let title: String
    private let systemImage: String?
    private let stringsBundle: Bundle?
    private let trailing: Trailing
    private let content: Content
    private let footer: Footer
    @Environment(\.dropletWidgetLayout) private var layout

    /// The full scaffold.
    /// - Parameters:
    ///   - title: The header's title.
    ///   - systemImage: The header's symbol.
    ///   - trailing: The header's controls.
    ///   - content: The widget's content.
    ///   - footer: A last row of controls, on the card's bottom line.
    ///   - dso: Filled in by the compiler; never pass it.
    public init(
        _ title: String,
        systemImage: String? = nil,
        dso: UnsafeRawPointer = #dsohandle,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.title = title
        self.systemImage = systemImage
        self.stringsBundle = DropletStringCatalog.bundle(containing: dso)
        self.trailing = trailing()
        self.content = content()
        self.footer = footer()
    }

    public var body: some View {
        let resolved = layout ?? .standalone
        let metrics = resolved.metrics
        VStack(alignment: .leading, spacing: 0) {
            ShelfWidgetHeader(title, systemImage: systemImage, stringsBundle: stringsBundle) { trailing }
            content
                .frame(
                    minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
                    // Alone the content hangs from the header; in a row it
                    // sits on the bottom line and the room opens above it.
                    alignment: resolved.isSplit && Footer.self == EmptyView.self ? .bottomLeading : .topLeading
                )
                .padding(.top, metrics.sectionSpacing)
            if Footer.self != EmptyView.self {
                HStack(spacing: metrics.controlSpacing) { footer }
                    .environment(\.droppyWashControlSize, metrics.controlSize)
                    .frame(maxWidth: .infinity)
                    .frame(height: metrics.controlRowHeight)
                    .padding(.top, metrics.rowSpacing)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    }
}

public extension ShelfWidgetScaffold where Footer == EmptyView {
    /// A header with controls, and the content.
    init(
        _ title: String,
        systemImage: String? = nil,
        dso: UnsafeRawPointer = #dsohandle,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title, systemImage: systemImage, dso: dso, trailing: trailing, content: content) { EmptyView() }
    }
}

public extension ShelfWidgetScaffold where Trailing == EmptyView, Footer == EmptyView {
    /// A header with no controls, and the content.
    init(_ title: String, systemImage: String? = nil, dso: UnsafeRawPointer = #dsohandle, @ViewBuilder content: () -> Content) {
        self.init(title, systemImage: systemImage, dso: dso, trailing: { EmptyView() }, content: content) { EmptyView() }
    }
}

public extension ShelfWidgetScaffold where Trailing == EmptyView {
    /// A header with no controls, the content, and a last row of controls.
    init(
        _ title: String,
        systemImage: String? = nil,
        dso: UnsafeRawPointer = #dsohandle,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.init(title, systemImage: systemImage, dso: dso, trailing: { EmptyView() }, content: content, footer: footer)
    }
}

/// An asymmetric cutout-wrapping layout with a full-height leading stage
/// (artwork or drop target) and cutout-cleared trailing column.
///
/// When wrapped around a notch or camera island pill, the leading `stage` stays
/// at the top-leading corner and clamps strictly within `wrap.bandWidth` so it
/// never touches the hardware cutout, optional `trailing` controls sit inside
/// the top-trailing wing, and `content` + `footer` center vertically below the
/// cutout floor. Outside wrapped mounts, `stage` and the right column align
/// normally across the full card height.
///
/// Available from DroppyKit 1.24.0; a droplet that uses it declares `minAPI` 1.24.0.
public struct ShelfWidgetStageScaffold<Stage: View, Trailing: View, Content: View, Footer: View>: View {
    private let stageWidth: CGFloat?
    private let spacing: CGFloat
    private let stage: Stage
    private let trailing: Trailing
    private let content: Content
    private let footer: Footer
    @Environment(\.dropletWidgetLayout) private var layout

    public init(
        stageWidth: CGFloat? = nil,
        spacing: CGFloat = DroppySpacing.md,
        @ViewBuilder stage: () -> Stage,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.stageWidth = stageWidth
        self.spacing = spacing
        self.stage = stage()
        self.trailing = trailing()
        self.content = content()
        self.footer = footer()
    }

    public var body: some View {
        let resolved = layout ?? .standalone
        let metrics = resolved.metrics
        let wrap = resolved.notchWrap
        let targetWidth = stageWidth ?? (resolved.isSplit ? 84 : 112)
        let clampedStageWidth = wrap.map { min(targetWidth, max(0, $0.bandWidth)) } ?? targetWidth
        let rightTopClearance = wrap.map { $0.headerHeight + metrics.sectionSpacing } ?? 0

        HStack(alignment: .center, spacing: spacing) {
            stage
                .frame(width: clampedStageWidth)
                .frame(maxHeight: .infinity)
                .clipped()

            ZStack(alignment: .topTrailing) {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    content
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if Footer.self != EmptyView.self {
                        HStack(spacing: metrics.controlSpacing) { footer }
                            .environment(\.droppyWashControlSize, metrics.controlSize)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: metrics.controlRowHeight)
                            .padding(.top, metrics.rowSpacing)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, rightTopClearance)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                if Trailing.self != EmptyView.self, let wrap {
                    HStack(spacing: metrics.controlSpacing) { trailing }
                        .environment(\.droppyWashControlSize, metrics.headerControlSize)
                        .frame(maxWidth: wrap.bandWidth, alignment: .trailing)
                        .frame(height: wrap.headerHeight, alignment: .top)
                } else if Trailing.self != EmptyView.self {
                    HStack(spacing: metrics.controlSpacing) { trailing }
                        .environment(\.droppyWashControlSize, metrics.headerControlSize)
                        .frame(height: metrics.headerHeight, alignment: .top)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .preference(key: ShelfWidgetHeaderPresenceKey.self, value: true)
    }
}

public extension ShelfWidgetStageScaffold where Trailing == EmptyView, Footer == EmptyView {
    init(
        stageWidth: CGFloat? = nil,
        spacing: CGFloat = DroppySpacing.md,
        @ViewBuilder stage: () -> Stage,
        @ViewBuilder content: () -> Content
    ) {
        self.init(stageWidth: stageWidth, spacing: spacing, stage: stage, trailing: { EmptyView() }, content: content) {
            EmptyView()
        }
    }
}

public extension ShelfWidgetStageScaffold where Trailing == EmptyView {
    init(
        stageWidth: CGFloat? = nil,
        spacing: CGFloat = DroppySpacing.md,
        @ViewBuilder stage: () -> Stage,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.init(stageWidth: stageWidth, spacing: spacing, stage: stage, trailing: { EmptyView() }, content: content, footer: footer)
    }
}

public extension ShelfWidgetStageScaffold where Footer == EmptyView {
    init(
        stageWidth: CGFloat? = nil,
        spacing: CGFloat = DroppySpacing.md,
        @ViewBuilder stage: () -> Stage,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) {
        self.init(stageWidth: stageWidth, spacing: spacing, stage: stage, trailing: trailing, content: content) {
            EmptyView()
        }
    }
}

// MARK: - Rows

/// A label at the leading edge and its value at the trailing edge, the
/// value in monospaced digits so it never jitters (DroppyKit 1.23.0).
///
/// Available from DroppyKit 1.23.0.
public struct ShelfWidgetValueRow: View {
    private let label: String
    private let value: String
    private let systemImage: String?
    private let stringsBundle: Bundle?
    @Environment(\.dropletWidgetLayout) private var layout
    @Environment(\.dropletShelfWidgetTextColor) private var textColor

    /// Creates the row. The label is looked up in your droplet's own
    /// String Catalog first, then Droppy's; the value is drawn as it is.
    public init(_ label: String, value: String, systemImage: String? = nil, dso: UnsafeRawPointer = #dsohandle) {
        self.label = label
        self.value = value
        self.systemImage = systemImage
        self.stringsBundle = DropletStringCatalog.bundle(containing: dso)
    }

    public var body: some View {
        let resolved = layout ?? .standalone
        let metrics = resolved.metrics
        let ink = DroppyWidgetInk(layout: resolved, override: textColor)
        HStack(spacing: DroppySpacing.xsm) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(metrics.font(.secondary))
                    .foregroundStyle(ink.secondary)
            }
            Text(verbatim: DropletStringCatalog.localized(label, in: stringsBundle))
                .font(metrics.font(.body))
                .foregroundStyle(ink.secondary)
                .lineLimit(1)
            Spacer(minLength: DroppySpacing.md)
            Text(verbatim: value)
                .font(metrics.font(.body))
                .monospacedDigit()
                .foregroundStyle(ink.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .environment(\.droppyWashControlSize, metrics.listRowControlSize)
        .accessibilityElement(children: .combine)
    }
}

/// As many whole rows as fit the room, then "N more" (DroppyKit 1.23.0).
///
/// Never a half-cut row and never a scroll view that hides the overflow:
/// the rows are laid out at the box they are given, and the richest
/// composition that fits whole is drawn (`ViewThatFits`), every row, or the
/// first few and a caption for the rest. In the single composition the list
/// may scroll instead (`scrollsWhenSingle`), with Droppy's edge fade.
///
/// ```swift
/// ShelfWidgetRows(clocks) { clock in
///     ShelfWidgetValueRow(clock.city, value: clock.time)
/// }
/// ```
///
/// Available from DroppyKit 1.23.0.
public struct ShelfWidgetRows<Data: RandomAccessCollection, ID: Hashable, Row: View>: View {
    private let data: Data
    private let id: KeyPath<Data.Element, ID>
    private let maximumRows: Int
    private let scrollsWhenSingle: Bool
    private let row: (Data.Element) -> Row
    @Environment(\.dropletWidgetLayout) private var layout
    @Environment(\.dropletShelfWidgetTextColor) private var textColor

    /// Creates the list.
    /// - Parameters:
    ///   - data: The rows' data.
    ///   - id: Each element's identity.
    ///   - maximumRows: The most rows ever drawn; the rest are counted.
    ///   - scrollsWhenSingle: Alone on the shelf, scroll through every row
    ///     instead of counting the ones that do not fit.
    ///   - row: One row.
    public init(
        _ data: Data,
        id: KeyPath<Data.Element, ID>,
        maximumRows: Int = 12,
        scrollsWhenSingle: Bool = false,
        @ViewBuilder row: @escaping (Data.Element) -> Row
    ) {
        self.data = data
        self.id = id
        self.maximumRows = max(1, maximumRows)
        self.scrollsWhenSingle = scrollsWhenSingle
        self.row = row
    }

    public var body: some View {
        let resolved = layout ?? .standalone
        let metrics = resolved.metrics
        let items = Array(data.prefix(maximumRows))
        let total = data.count
        Group {
            if scrollsWhenSingle && resolved.isSingle {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: metrics.rowSpacing) {
                        ForEach(Array(data), id: id) { element in row(element) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
                .defaultScrollAnchor(.top)
                .droppyScrollEdgeFade(.vertical)
            } else {
                ViewThatFits(in: .vertical) {
                    ForEach(Array((0...items.count).reversed()), id: \.self) { shown in
                        VStack(alignment: .leading, spacing: metrics.rowSpacing) {
                            ForEach(Array(items.prefix(shown)), id: id) { element in row(element) }
                            if shown < total {
                                Text(verbatim: String(format: DropletStrings.localized("%lld more"), total - shown))
                                    .font(metrics.font(.caption))
                                    .foregroundStyle(DroppyWidgetInk(layout: resolved, override: textColor).tertiary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .environment(\.droppyWashControlSize, metrics.listRowControlSize)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    }
}

public extension ShelfWidgetRows where Data.Element: Identifiable, ID == Data.Element.ID {
    /// Creates the list over identifiable data.
    init(
        _ data: Data,
        maximumRows: Int = 12,
        scrollsWhenSingle: Bool = false,
        @ViewBuilder row: @escaping (Data.Element) -> Row
    ) {
        self.init(data, id: \.id, maximumRows: maximumRows, scrollsWhenSingle: scrollsWhenSingle, row: row)
    }
}

// MARK: - Controls

/// One control of a ``ShelfWidgetControlRow`` (DroppyKit 1.23.0): a symbol
/// on the wash disc, its title as the tooltip, the accessibility label and
/// its line in the More menu.
///
/// Available from DroppyKit 1.23.0.
public struct ShelfWidgetControl: Identifiable {
    public let id: String
    /// The control's name, sentence case.
    public let title: String
    /// Its SF Symbol.
    public let systemImage: String
    /// Neutral, or the accent for the one action the widget is for.
    public let tone: DroppyWashTone
    /// What it does.
    public let action: () -> Void
    /// Where its title is looked up first: the droplet that made it.
    let stringsBundle: Bundle?

    /// Creates a control. The title is looked up in your droplet's own
    /// String Catalog first, then Droppy's.
    public init(
        _ title: String,
        systemImage: String,
        tone: DroppyWashTone = .neutral,
        id: String? = nil,
        dso: UnsafeRawPointer = #dsohandle,
        action: @escaping () -> Void
    ) {
        self.id = id ?? "\(title)|\(systemImage)"
        self.title = title
        self.systemImage = systemImage
        self.tone = tone
        self.stringsBundle = DropletStringCatalog.bundle(containing: dso)
        self.action = action
    }

    /// The title in Droppy's language.
    var localizedTitle: String { DropletStringCatalog.localized(title, in: stringsBundle) }
}

/// A row of wash controls at the mount's size (DroppyKit 1.23.0),
/// ``DroppyWidgetMetrics/controlRowHeight`` tall.
///
/// Given controls, it draws as many as fit and folds the rest into a More
/// disc, never a scroll view that hides them (Notes' formatting bar). Given
/// a view, it lays the view's buttons out at the row's size and spacing.
///
/// ```swift
/// ShelfWidgetControlRow([
///     ShelfWidgetControl("Start", systemImage: "play.fill", tone: .accent(.orange)) { start() },
///     ShelfWidgetControl("Reset", systemImage: "arrow.counterclockwise") { reset() },
///     ShelfWidgetControl("Sound", systemImage: "speaker.wave.2") { toggleSound() },
/// ])
/// ```
///
/// Available from DroppyKit 1.23.0.
public struct ShelfWidgetControlRow: View {
    private let controls: [ShelfWidgetControl]?
    private let custom: AnyView?
    private let alignment: HorizontalAlignment
    @Environment(\.dropletWidgetLayout) private var layout

    /// A row of controls that folds what does not fit into a More disc.
    public init(_ controls: [ShelfWidgetControl], alignment: HorizontalAlignment = .center) {
        self.controls = controls
        self.custom = nil
        self.alignment = alignment
    }

    /// A row of your own buttons at the row's size and spacing.
    public init<Content: View>(alignment: HorizontalAlignment = .center, @ViewBuilder content: () -> Content) {
        self.controls = nil
        self.custom = AnyView(content())
        self.alignment = alignment
    }

    public var body: some View {
        let resolved = layout ?? .standalone
        let metrics = resolved.metrics
        Group {
            if let controls {
                ViewThatFits(in: .horizontal) {
                    ForEach(Array((0...controls.count).reversed()), id: \.self) { shown in
                        HStack(spacing: metrics.controlSpacing) {
                            ForEach(controls.prefix(shown)) { control in
                                disc(control, resolved: resolved)
                            }
                            if shown < controls.count {
                                more(Array(controls.dropFirst(shown)), resolved: resolved)
                            }
                        }
                    }
                }
            } else if let custom {
                HStack(spacing: metrics.controlSpacing) { custom }
            }
        }
        .environment(\.droppyWashControlSize, metrics.controlSize)
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
        .frame(height: metrics.controlRowHeight)
    }

    private func disc(_ control: ShelfWidgetControl, resolved: ShelfWidgetLayout) -> some View {
        let title = control.localizedTitle
        return Button(action: control.action) {
            Image(systemName: control.systemImage)
        }
        .buttonStyle(DroppyWashCircleButtonStyle(
            diameter: resolved.metrics.controlSize,
            tone: control.tone,
            usesAdaptiveForegrounds: resolved.usesAdaptiveForegrounds
        ))
        .help(title)
        .accessibilityLabel(title)
    }

    private func more(_ rest: [ShelfWidgetControl], resolved: ShelfWidgetLayout) -> some View {
        DroppyKitLiquidMenuButton(
            title: DropletStrings.localized("More"),
            items: {
                rest.map { control in
                    DropletLiquidMenuItem(
                        id: control.id,
                        title: control.localizedTitle,
                        systemImage: control.systemImage,
                        action: { control.action() }
                    )
                }
            },
            label: {
                Image(systemName: "ellipsis")
                    .droppyWashCircle(
                        diameter: resolved.metrics.controlSize,
                        usesAdaptiveForegrounds: resolved.usesAdaptiveForegrounds
                    )
            }
        )
        .accessibilityLabel(DropletStrings.localized("More"))
    }
}

// MARK: - Liquid Menu button and environment presenter bridge

/// Request passed to an environment-injected ``DropletHostLiquidMenuPresenter``.
@MainActor
public struct DropletLiquidMenuRequest {
    public let anchorView: NSView
    public let title: String
    public let items: [DropletLiquidMenuItem]
    public let attachment: DropletLiquidMenuAttachment
    public let maxHeight: CGFloat?
    public let onClose: @MainActor () -> Void

    public init(
        anchorView: NSView,
        title: String = "",
        items: [DropletLiquidMenuItem],
        attachment: DropletLiquidMenuAttachment = .automatic,
        maxHeight: CGFloat? = nil,
        onClose: @escaping @MainActor () -> Void = {}
    ) {
        self.anchorView = anchorView
        self.title = title
        self.items = items
        self.attachment = attachment
        self.maxHeight = maxHeight
        self.onClose = onClose
    }
}

/// Optional per-subtree Liquid Menu presenter closure injected via
/// ``SwiftUI/EnvironmentValues/droppyHostLiquidMenuPresenter``.
public typealias DropletHostLiquidMenuPresenter = @MainActor @Sendable (DropletLiquidMenuRequest) -> Void

private struct DroppyHostLiquidMenuPresenterKey: EnvironmentKey {
    static let defaultValue: DropletHostLiquidMenuPresenter? = nil
}

public extension EnvironmentValues {
    /// Optional host-injected Liquid Menu presenter for custom subtrees.
    /// Defaults to `nil`; inside Droppy, ``DroppyKitSurfaceBridge/liquidMenuButtonProvider``
    /// supplies the host's morphing `DroppyLiquidMenuButton`, and outside Droppy
    /// callers fall back cleanly to native SwiftUI `Menu`.
    var droppyHostLiquidMenuPresenter: DropletHostLiquidMenuPresenter? {
        get { self[DroppyHostLiquidMenuPresenterKey.self] }
        set { self[DroppyHostLiquidMenuPresenterKey.self] = newValue }
    }
}

/// The wash disc a ``DroppyKitLiquidMenuButton`` on the shelf wears, sized
/// from the widget mount's `droppyWashControlSize` (28 in a header). Off the
/// shelf, ``DropletOptionsButton`` (1.30.0) draws the native glass circle
/// instead.
public struct DroppyKitLiquidMenuCircleTrigger: View {
    private let systemImage: String
    private let diameter: CGFloat?
    private let tone: DroppyWashTone
    private let glyphSize: CGFloat?
    private let usesAdaptiveForegrounds: Bool?
    @Environment(\.droppyWashControlSize) private var environmentSize
    @Environment(\.dropletWidgetLayout) private var layout

    public init(
        systemImage: String = "ellipsis",
        diameter: CGFloat? = nil,
        tone: DroppyWashTone = .neutral,
        glyphSize: CGFloat? = nil,
        usesAdaptiveForegrounds: Bool? = nil
    ) {
        self.systemImage = systemImage
        self.diameter = diameter
        self.tone = tone
        self.glyphSize = glyphSize
        self.usesAdaptiveForegrounds = usesAdaptiveForegrounds
    }

    public var body: some View {
        let resolvedDiameter = diameter ?? environmentSize ?? layout?.metrics.controlSize ?? DroppyWashSize.solo
        let adaptive = usesAdaptiveForegrounds ?? layout?.usesAdaptiveForegrounds ?? false
        Image(systemName: systemImage)
            .droppyWashCircle(
                diameter: resolvedDiameter,
                tone: tone,
                glyphSize: glyphSize,
                usesAdaptiveForegrounds: adaptive
            )
    }
}

/// Morphing Liquid Menu trigger button for droplets.
///
/// Inside Droppy, delegates directly to ``DroppyKitSurfaceBridge/liquidMenuButtonProvider``
/// (backed by the host's `DroppyLiquidMenuButton` with 120 Hz GPU morphing and
/// lazy item evaluation). If a custom ``SwiftUI/EnvironmentValues/droppyHostLiquidMenuPresenter``
/// is injected instead, invokes that presenter with a live `NSView` anchor.
/// Outside Droppy (standalone `DroppyKitHarness` or previews), falls back
/// cleanly to native SwiftUI `Menu`.
public struct DroppyKitLiquidMenuButton<Label: View>: View {
    private let title: String
    private let attachment: DropletLiquidMenuAttachment
    private let maxHeight: CGFloat?
    private let items: @MainActor () -> [DropletLiquidMenuItem]
    private let onClose: @MainActor () -> Void
    private let label: () -> Label

    @Environment(\.droppyHostLiquidMenuPresenter) private var environmentPresenter
    @State private var anchorBox = DropletLiquidMenuAnchorBox()

    /// Creates a Liquid Menu button whose items are evaluated lazily on tap.
    public init(
        title: String = "",
        attachment: DropletLiquidMenuAttachment = .automatic,
        maxHeight: CGFloat? = nil,
        items: @escaping @MainActor () -> [DropletLiquidMenuItem],
        onClose: @escaping @MainActor () -> Void = {},
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.title = title
        self.attachment = attachment
        self.maxHeight = maxHeight
        self.items = items
        self.onClose = onClose
        self.label = label
    }

    /// Creates a Liquid Menu button from a prebuilt item array.
    public init(
        title: String = "",
        attachment: DropletLiquidMenuAttachment = .automatic,
        maxHeight: CGFloat? = nil,
        items: [DropletLiquidMenuItem],
        onClose: @escaping @MainActor () -> Void = {},
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.title = title
        self.attachment = attachment
        self.maxHeight = maxHeight
        self.items = { items }
        self.onClose = onClose
        self.label = label
    }

    public var body: some View {
        if let makeHostButton = DroppyKitSurfaceBridge.liquidMenuButtonProvider {
            makeHostButton(
                DropletLiquidMenuButtonConfiguration(
                    title: title,
                    attachment: attachment,
                    maxHeight: maxHeight,
                    items: items,
                    onClose: onClose,
                    label: { AnyView(label()) }
                )
            )
        } else if let presenter = environmentPresenter {
            Button {
                guard let anchor = anchorBox.view else { return }
                let resolvedItems = items()
                guard !resolvedItems.isEmpty else { return }
                presenter(DropletLiquidMenuRequest(
                    anchorView: anchor,
                    title: title,
                    items: resolvedItems,
                    attachment: attachment,
                    maxHeight: maxHeight,
                    onClose: onClose
                ))
            } label: {
                label()
            }
            .buttonStyle(DropletLiquidMenuTriggerButtonStyle())
            .background { DropletLiquidMenuAnchorRepresentable(box: anchorBox) }
        } else {
            Menu {
                DropletLiquidMenuFallbackContent(items: items())
            } label: {
                label()
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }
}

public extension DroppyKitLiquidMenuButton where Label == DroppyKitLiquidMenuCircleTrigger {
    /// Creates a Liquid Menu button with an optical Liquid Glass circular
    /// icon trigger matching the mount's control size.
    init(
        title: String = "",
        systemImage: String = "ellipsis",
        diameter: CGFloat? = nil,
        tone: DroppyWashTone = .neutral,
        attachment: DropletLiquidMenuAttachment = .automatic,
        maxHeight: CGFloat? = nil,
        items: @escaping @MainActor () -> [DropletLiquidMenuItem],
        onClose: @escaping @MainActor () -> Void = {}
    ) {
        self.init(
            title: title,
            attachment: attachment,
            maxHeight: maxHeight,
            items: items,
            onClose: onClose,
            label: {
                DroppyKitLiquidMenuCircleTrigger(
                    systemImage: systemImage,
                    diameter: diameter,
                    tone: tone
                )
            }
        )
    }

    /// Creates a Liquid Menu button from a prebuilt item array with an optical
    /// Liquid Glass circular icon trigger matching the mount's control size.
    init(
        title: String = "",
        systemImage: String = "ellipsis",
        diameter: CGFloat? = nil,
        tone: DroppyWashTone = .neutral,
        attachment: DropletLiquidMenuAttachment = .automatic,
        maxHeight: CGFloat? = nil,
        items: [DropletLiquidMenuItem],
        onClose: @escaping @MainActor () -> Void = {}
    ) {
        self.init(
            title: title,
            attachment: attachment,
            maxHeight: maxHeight,
            items: items,
            onClose: onClose,
            label: {
                DroppyKitLiquidMenuCircleTrigger(
                    systemImage: systemImage,
                    diameter: diameter,
                    tone: tone
                )
            }
        )
    }
}

private struct DropletLiquidMenuTriggerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(DroppyAnimation.hoverQuick, value: configuration.isPressed)
    }
}

@MainActor
private final class DropletLiquidMenuAnchorBox {
    weak var view: NSView?
}

private struct DropletLiquidMenuAnchorRepresentable: NSViewRepresentable {
    let box: DropletLiquidMenuAnchorBox

    func makeNSView(context: Context) -> DropletLiquidMenuAnchorView {
        let view = DropletLiquidMenuAnchorView(frame: .zero)
        box.view = view
        return view
    }

    func updateNSView(_ nsView: DropletLiquidMenuAnchorView, context: Context) {
        box.view = nsView
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DropletLiquidMenuAnchorView, context: Context) -> CGSize? {
        CGSize(
            width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 0,
            height: proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? 0
        )
    }
}

private final class DropletLiquidMenuAnchorView: NSView {
    nonisolated override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var mouseDownCanMoveWindow: Bool { false }
}

private struct DropletLiquidMenuFallbackContent: View {
    let items: [DropletLiquidMenuItem]

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            if item.beginsGroup && index > 0 {
                Divider()
            }
            if let groupTitle = item.groupTitle, !groupTitle.isEmpty {
                Text(verbatim: groupTitle)
            }
            itemView(item)
        }
    }

    @ViewBuilder
    private func itemView(_ item: DropletLiquidMenuItem) -> some View {
        if let children = item.children, !children.isEmpty {
            Menu {
                AnyView(DropletLiquidMenuFallbackContent(items: children))
            } label: {
                itemLabel(item)
            }
            .disabled(!item.isEnabled)
        } else {
            Button(role: item.isDestructive ? .destructive : nil, action: item.action) {
                itemLabel(item)
            }
            .disabled(!item.isEnabled)
        }
    }

    @ViewBuilder
    private func itemLabel(_ item: DropletLiquidMenuItem) -> some View {
        switch item.icon {
        case .symbol(let systemImage):
            Label(item.title, systemImage: systemImage)
        case .image(let image):
            Label {
                Text(verbatim: item.title)
            } icon: {
                Image(nsImage: image)
            }
        case .emoji(let characters):
            Text(verbatim: "\(characters) \(item.title)")
        case .none:
            Text(verbatim: item.title)
        }
    }
}

// MARK: - The option button (DroppyKit 1.30.0)

/// The "..." button every droplet's options live behind (DroppyKit 1.30.0):
/// a round button that morphs into Droppy's Liquid menu, the one every
/// option button and dropdown in Droppy opens.
///
/// It draws the right disc for where it is, so a droplet never picks: on the
/// shelf (inside a widget's mount) the flat wash disc at the mount's control
/// size, 28pt in the header and 34 or 28pt in the body; anywhere else (a
/// droplet's panel, an expanded surface's toolbar, a popover) the native
/// circular Liquid Glass button at Droppy's one control height, 36pt.
///
/// ```swift
/// DropletOptionsButton("Clock options") {
///     [
///         DropletLiquidMenuItem(title: "Show seconds", systemImage: "clock.fill", isSelected: showsSeconds) {
///             showsSeconds.toggle()
///         },
///         DropletLiquidMenuItem(title: "Remove clock", systemImage: "trash.fill", isDestructive: true) {
///             remove()
///         },
///     ]
/// }
/// ```
///
/// Inside Droppy the menu is Droppy's own (keyboard, VoiceOver, submenus,
/// the chosen row's trailing checkmark, opening away from the notch or the
/// island on the shelf); in the harness and previews it is SwiftUI's `Menu`.
/// The items are built when the button is pressed. Its title is what
/// VoiceOver says and the tooltip shows, looked up in your droplet's own
/// String Catalog first, then Droppy's.
///
/// Available from DroppyKit 1.30.0; it needs a Droppy that embeds 1.30.0.
public struct DropletOptionsButton: View {
    private let title: String
    private let systemImage: String
    private let attachment: DropletLiquidMenuAttachment
    private let stringsBundle: Bundle?
    private let items: @MainActor () -> [DropletLiquidMenuItem]

    /// Creates the button.
    /// - Parameters:
    ///   - title: What the button does, sentence case ("Clock options");
    ///     empty says "More".
    ///   - systemImage: The glyph; `ellipsis` unless the options are better
    ///     said by another symbol.
    ///   - attachment: The corner the menu grows from; `.automatic` lets
    ///     Droppy decide (away from the notch or the island on the shelf).
    ///   - dso: Filled in by the compiler; never pass it.
    ///   - items: The rows, built when the button is pressed.
    public init(
        _ title: String = "",
        systemImage: String = "ellipsis",
        attachment: DropletLiquidMenuAttachment = .automatic,
        dso: UnsafeRawPointer = #dsohandle,
        items: @escaping @MainActor () -> [DropletLiquidMenuItem]
    ) {
        self.title = title
        self.systemImage = systemImage
        self.attachment = attachment
        self.stringsBundle = DropletStringCatalog.bundle(containing: dso)
        self.items = items
    }

    public var body: some View {
        let name = title.isEmpty
            ? DropletStrings.localized("More")
            : DropletStringCatalog.localized(title, in: stringsBundle)
        DroppyKitLiquidMenuButton(title: name, attachment: attachment, items: items) {
            DropletOptionsButtonFace(systemImage: systemImage)
        }
        .help(name)
        .accessibilityLabel(Text(verbatim: name))
    }
}

/// The disc ``DropletOptionsButton`` draws: the wash on the shelf, the native
/// glass circle everywhere else.
struct DropletOptionsButtonFace: View {
    let systemImage: String
    @Environment(\.dropletWidgetLayout) private var layout
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        if layout != nil {
            // On the shelf every control is the flat wash, at the size the
            // mount or the header hands down.
            DroppyKitLiquidMenuCircleTrigger(systemImage: systemImage)
        } else {
            let side = DropletSettingsToolbarMetrics.pillHeight
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DroppyGlassControl.ink(for: .veil, colorScheme: colorScheme, isEnabled: isEnabled))
                .frame(width: side, height: side)
                .droppyGlassControlChrome(shape: AnyShape(Circle()), isHovering: isHovering)
                .contentShape(Circle())
                .onHover { hovering in
                    let next = hovering && isEnabled
                    guard isHovering != next else { return }
                    isHovering = next
                }
        }
    }
}

// MARK: - Menus opened from a view and popovers on the shared glass (1.30.0)

@MainActor
enum DropletLiquidMenuRouting {
    /// Whether a menu opened from a view has somewhere to go: the subtree's
    /// own presenter (1.28.0) or the host's (1.30.0).
    static func canPresent(environmentPresenter: (@MainActor (DropletLiquidMenuRequest) -> Void)?) -> Bool {
        environmentPresenter != nil || DroppyKitSurfaceBridge.liquidMenuPresenterProvider != nil
    }

    /// Opens `request` through the subtree's presenter, else the host's.
    static func present(_ request: DropletLiquidMenuRequest,
                        environmentPresenter: (@MainActor (DropletLiquidMenuRequest) -> Void)?) {
        guard !request.items.isEmpty else { return }
        if let environmentPresenter {
            environmentPresenter(request)
        } else {
            DroppyKitSurfaceBridge.liquidMenuPresenterProvider?(request)
        }
    }
}

public extension View {
    /// Opens Droppy's Liquid menu on a right-click or a Control-click, for a
    /// row, a card or a tile (DroppyKit 1.30.0): the menu every context menu
    /// in Droppy is, out of the point that was clicked.
    ///
    /// ```swift
    /// ClockRow(clock)
    ///     .dropletContextMenu("Clock") {
    ///         [
    ///             DropletLiquidMenuItem(title: "Rename", systemImage: "pencil") { rename(clock) },
    ///             DropletLiquidMenuItem(title: "Remove", systemImage: "trash.fill", isDestructive: true) { remove(clock) },
    ///         ]
    ///     }
    /// ```
    ///
    /// VoiceOver's Show Menu opens it too, from the view. Left clicks, hover,
    /// scrolling and drops reach your view as before. Inside Droppy the menu
    /// is Droppy's own; in the harness and previews it is SwiftUI's
    /// `.contextMenu`. The items are built when the menu opens.
    ///
    /// - Parameters:
    ///   - title: What VoiceOver calls the menu (the row's name).
    ///   - attachment: The corner of the clicked point the menu grows from;
    ///     `.automatic` lets Droppy decide (away from the notch or the
    ///     island on the shelf, toward the window's middle elsewhere).
    ///   - items: The rows.
    ///
    /// Available from DroppyKit 1.30.0; it needs a Droppy that embeds 1.30.0.
    func dropletContextMenu(
        _ title: String = "",
        attachment: DropletLiquidMenuAttachment = .automatic,
        items: @escaping @MainActor () -> [DropletLiquidMenuItem]
    ) -> some View {
        modifier(DropletContextMenuModifier(title: title, attachment: attachment, items: items))
    }

    /// Shows `content` in a popover on Droppy's shared Liquid Glass surface,
    /// the panel every Droppy menu and chooser morphs out of, grown out of
    /// this view (DroppyKit 1.30.0). Use it where SwiftUI's `.popover` would
    /// draw the system's arrowed popover.
    ///
    /// ```swift
    /// Button("Add clock", systemImage: "plus") { isAdding = true }
    ///     .dropletPopover(isPresented: $isAdding, acceptsKeyboardInput: true) {
    ///         AddClockForm(model: model) { isAdding = false }
    ///             .frame(width: 280)
    ///     }
    /// ```
    ///
    /// The glass takes the content's own size: give it a width. A click
    /// outside, Escape or setting `isPresented` to `false` closes it, and a
    /// close from anywhere sets `isPresented` back to `false`. Plain buttons
    /// inside keep the native look, never the shelf's wash.
    ///
    /// The content is drawn in Droppy's panel, outside this view's
    /// environment: hand it what it reads (your model, and
    /// `.defaultAppStorage(host.preferences.userDefaults)` for `@AppStorage`).
    /// In the harness and previews it is SwiftUI's `.popover`.
    ///
    /// - Parameters:
    ///   - isPresented: Whether the popover is open.
    ///   - attachment: The corner of this view the glass grows from;
    ///     `.automatic` lets Droppy decide.
    ///   - acceptsKeyboardInput: The content holds a text field; the glass
    ///     takes the keyboard while it is open.
    ///   - content: The popover's content.
    ///
    /// Available from DroppyKit 1.30.0; it needs a Droppy that embeds 1.30.0.
    func dropletPopover<PopoverContent: View>(
        isPresented: Binding<Bool>,
        attachment: DropletLiquidMenuAttachment = .automatic,
        acceptsKeyboardInput: Bool = false,
        @ViewBuilder content: @escaping () -> PopoverContent
    ) -> some View {
        modifier(DropletPopoverModifier(
            isPresented: isPresented,
            attachment: attachment,
            acceptsKeyboardInput: acceptsKeyboardInput,
            popoverContent: content
        ))
    }
}

private struct DropletContextMenuModifier: ViewModifier {
    let title: String
    let attachment: DropletLiquidMenuAttachment
    let items: @MainActor () -> [DropletLiquidMenuItem]

    @Environment(\.droppyHostLiquidMenuPresenter) private var environmentPresenter
    @State private var anchorBox = DropletLiquidMenuAnchorBox()

    @ViewBuilder
    func body(content: Content) -> some View {
        if DropletLiquidMenuRouting.canPresent(environmentPresenter: environmentPresenter) {
            content
                .overlay {
                    DropletSecondaryClickCatcher(box: anchorBox) { anchor in
                        open(from: anchor)
                    }
                }
                .accessibilityAction(.showMenu) {
                    open(from: nil)
                }
        } else {
            content.contextMenu {
                DropletLiquidMenuFallbackContent(items: items())
            }
        }
    }

    /// From the clicked point, or the whole view when VoiceOver asked.
    private func open(from anchor: NSView?) {
        guard let anchor = anchor ?? anchorBox.view else { return }
        DropletLiquidMenuRouting.present(
            DropletLiquidMenuRequest(
                anchorView: anchor,
                title: title,
                items: items(),
                attachment: attachment
            ),
            environmentPresenter: environmentPresenter
        )
    }
}

/// An invisible view over a context menu's content that answers only a
/// right-click or a Control-click; every other event goes through it.
private struct DropletSecondaryClickCatcher: NSViewRepresentable {
    let box: DropletLiquidMenuAnchorBox
    let onSecondaryClick: @MainActor (NSView) -> Void

    func makeNSView(context: Context) -> DropletSecondaryClickView {
        let view = DropletSecondaryClickView(frame: .zero)
        view.onSecondaryClick = onSecondaryClick
        box.view = view
        return view
    }

    func updateNSView(_ nsView: DropletSecondaryClickView, context: Context) {
        nsView.onSecondaryClick = onSecondaryClick
        box.view = nsView
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DropletSecondaryClickView, context: Context) -> CGSize? {
        CGSize(
            width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 0,
            height: proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? 0
        )
    }
}

private final class DropletSecondaryClickView: NSView {
    var onSecondaryClick: (@MainActor (NSView) -> Void)?
    /// A point-sized anchor at the click, so the menu opens where the
    /// pointer is, like every context menu.
    private let pointAnchor = DropletLiquidMenuAnchorView(frame: .zero)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(pointAnchor)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, frame.contains(point), let event = NSApp.currentEvent else { return nil }
        switch event.type {
        case .rightMouseDown, .rightMouseUp:
            return self
        case .leftMouseDown, .leftMouseUp:
            return event.modifierFlags.contains(.control) ? self : nil
        default:
            return nil
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        open(at: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard event.modifierFlags.contains(.control) else {
            super.mouseDown(with: event)
            return
        }
        open(at: event)
    }

    private func open(at event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pointAnchor.frame = NSRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2)
        onSecondaryClick?(pointAnchor)
    }
}

@MainActor
private final class DropletPresentationBox {
    var presentation: DropletLiquidPresentation?
}

private struct DropletPopoverModifier<PopoverContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    let attachment: DropletLiquidMenuAttachment
    let acceptsKeyboardInput: Bool
    let popoverContent: () -> PopoverContent

    @State private var anchorBox = DropletLiquidMenuAnchorBox()
    @State private var presentationBox = DropletPresentationBox()

    @ViewBuilder
    func body(content: Content) -> some View {
        if DroppyKitSurfaceBridge.liquidPopoverProvider != nil {
            content
                .background { DropletLiquidMenuAnchorRepresentable(box: anchorBox) }
                .onChange(of: isPresented, initial: true) { _, presented in
                    if presented { show() } else { hide() }
                }
                .onDisappear { hide() }
        } else {
            content.popover(isPresented: $isPresented) {
                popoverContent()
                    .environment(\.dropletPresentedSurface, true)
            }
        }
    }

    private func show() {
        guard presentationBox.presentation == nil,
              let provider = DroppyKitSurfaceBridge.liquidPopoverProvider else { return }
        let binding = $isPresented
        guard let anchor = anchorBox.view, anchor.window != nil else {
            binding.wrappedValue = false
            return
        }
        let box = presentationBox
        let makeContent = popoverContent
        let presentation = provider(DropletLiquidPopoverRequest(
            anchorView: anchor,
            attachment: attachment,
            acceptsKeyboardInput: acceptsKeyboardInput,
            content: {
                AnyView(
                    makeContent()
                        .environment(\.dropletPresentedSurface, true)
                )
            },
            onClose: {
                box.presentation = nil
                if binding.wrappedValue { binding.wrappedValue = false }
            }
        ))
        // A close reported while the host opened it (no room, no window)
        // already cleared the box; keep only a presentation that is open.
        if binding.wrappedValue, let presentation {
            box.presentation = presentation
        } else if presentation == nil {
            binding.wrappedValue = false
        }
    }

    private func hide() {
        let presentation = presentationBox.presentation
        presentationBox.presentation = nil
        presentation?.dismiss()
    }
}

// MARK: - Ring

/// The arc Droppy's System Stats rings are drawn with (DroppyKit 1.23.0): a
/// quiet track, the value as a rounded arc from its darker tail to its
/// bright head, quantized to half a percent so a sample that moves nothing
/// redraws nothing, and never animated. ``ShelfWidgetRing`` is the ring a
/// widget draws; use this only for a ring of your own size.
///
/// Available from DroppyKit 1.23.0.
public struct DroppyRingArc: View {
    private let progress: Double?
    private let lineWidth: CGFloat
    private let track: Color
    private let start: Color
    private let end: Color

    /// Creates the arc.
    /// - Parameters:
    ///   - progress: 0 through 1, or `nil` for the track alone.
    ///   - lineWidth: The stroke.
    ///   - track: The track's colour.
    ///   - start: The tail's colour.
    ///   - end: The head's colour.
    public init(progress: Double?, lineWidth: CGFloat, track: Color, start: Color, end: Color) {
        self.progress = progress
        self.lineWidth = lineWidth
        self.track = track
        self.start = start
        self.end = end
    }

    /// Quantized to half a percent: below that the arc does not visibly move,
    /// so a sample that changes nothing on screen invalidates nothing.
    private var quantized: Double {
        guard let progress else { return 0 }
        return (min(max(progress, 0), 1) * 200).rounded() / 200
    }

    public var body: some View {
        let progress = quantized
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let radius = max(1, (side - lineWidth) / 2)
            // The round start cap reaches back past 12 o'clock by this much;
            // the gradient starts there so the cap is the tail's colour.
            let capDegrees = Double(lineWidth / 2 / radius) * 180 / .pi
            ZStack {
                Circle()
                    .inset(by: lineWidth / 2)
                    .stroke(track, lineWidth: lineWidth)
                Circle()
                    .inset(by: lineWidth / 2)
                    .trim(from: 0, to: progress)
                    .stroke(
                        AngularGradient(
                            gradient: Gradient(colors: [start, end]),
                            center: .center,
                            startAngle: .degrees(-capDegrees),
                            endAngle: .degrees(max(1, 360 * progress))
                        ),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .opacity(progress > 0.004 ? 1 : 0)
            }
        }
    }
}

/// A progress ring in the widget's colour, at the mount's size
/// (DroppyKit 1.23.0): System Stats' ring, 60pt alone and 42pt in a row,
/// with an optional symbol in the middle.
///
/// Available from DroppyKit 1.23.0.
public struct ShelfWidgetRing: View {
    private let progress: Double?
    private let tint: Color
    private let systemImage: String?
    @Environment(\.dropletWidgetLayout) private var layout

    /// Creates the ring.
    /// - Parameters:
    ///   - progress: 0 through 1, or `nil` before the first reading.
    ///   - tint: The widget's colour.
    ///   - systemImage: A symbol in the middle, or `nil`.
    public init(progress: Double?, tint: Color, systemImage: String? = nil) {
        self.progress = progress
        self.tint = tint
        self.systemImage = systemImage
    }

    public var body: some View {
        let metrics = (layout ?? .standalone).metrics
        ZStack {
            DroppyRingArc(
                progress: progress,
                lineWidth: metrics.ringLineWidth,
                track: tint.opacity(0.2),
                start: tint.opacity(0.55),
                end: tint
            )
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: metrics.ringGlyphSize, weight: .semibold))
                    .foregroundStyle(tint)
                    // A variable symbol interpolates its variants under the
                    // shelf spring's implicit animation and tears apart.
                    .symbolRenderingMode(.monochrome)
                    .transaction { $0.disablesAnimations = true }
            }
        }
        .frame(width: metrics.ringDiameter, height: metrics.ringDiameter)
    }
}

// MARK: - Readout

/// A number that is the widget, drawn the way Pomodoro draws its time
/// (DroppyKit 1.23.0): rounded semibold at the mount's figure size,
/// monospaced digits, one line that shrinks to 70% before it truncates, a
/// numeric content transition, and in a row its last digit's ink pulled onto
/// the card's edge.
///
/// Droppy's Pomodoro draws its readout with this very view.
///
/// Available from DroppyKit 1.23.0.
public struct ShelfWidgetReadout: View {
    private let text: String
    private let tint: Color?
    private let size: CGFloat?
    private let trailingBearing: CGFloat?
    @Environment(\.dropletWidgetLayout) private var layout
    @Environment(\.dropletShelfWidgetTextColor) private var textColor

    /// A readout at the mount's size.
    /// - Parameters:
    ///   - text: The number, formatted.
    ///   - tint: Its colour; `nil` takes the primary ink.
    public init(_ text: String, tint: Color? = nil) {
        self.text = text
        self.tint = tint
        self.size = nil
        self.trailingBearing = nil
    }

    /// A readout at an explicit size and digit bearing, for a view that is
    /// not inside a widget mount.
    public init(_ text: String, size: CGFloat, tint: Color?, trailingBearing: CGFloat) {
        self.text = text
        self.tint = tint
        self.size = size
        self.trailingBearing = trailingBearing
    }

    public var body: some View {
        let resolved = layout ?? .standalone
        let metrics = resolved.metrics
        Text(verbatim: text)
            .font(.system(size: size ?? metrics.figureTextSize, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(tint ?? DroppyWidgetInk(layout: resolved, override: textColor).primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .contentTransition(.numericText())
            .padding(.trailing, -(trailingBearing ?? metrics.readoutTrailingBearing))
    }
}

// MARK: - Empty state

/// What a widget shows when it has nothing to show yet (DroppyKit 1.23.0): a
/// symbol, a title and a line, centred, and its one action. In a row the
/// action sits on the row's bottom line, beside its neighbours' last rows.
///
/// Droppy draws its own "not running" slot with it.
///
/// Available from DroppyKit 1.23.0.
public struct ShelfWidgetEmptyState: View {
    /// The empty state's one action.
    public struct Action {
        public let title: String
        public let systemImage: String?
        public let tone: DroppyWashTone
        public let handler: () -> Void
        let stringsBundle: Bundle?

        /// Creates the action. The title is looked up in your droplet's own
        /// String Catalog first, then Droppy's.
        public init(
            _ title: String,
            systemImage: String? = nil,
            tone: DroppyWashTone = .neutral,
            dso: UnsafeRawPointer = #dsohandle,
            handler: @escaping () -> Void
        ) {
            self.title = title
            self.systemImage = systemImage
            self.tone = tone
            self.stringsBundle = DropletStringCatalog.bundle(containing: dso)
            self.handler = handler
        }
    }

    private let title: String
    private let systemImage: String
    private let message: String?
    private let action: Action?
    private let stringsBundle: Bundle?
    @Environment(\.dropletWidgetLayout) private var layout
    @Environment(\.dropletShelfWidgetTextColor) private var textColor

    /// Creates the empty state. The title and the message are looked up in
    /// your droplet's own String Catalog first, then Droppy's.
    public init(
        _ title: String,
        systemImage: String,
        message: String? = nil,
        action: Action? = nil,
        dso: UnsafeRawPointer = #dsohandle
    ) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
        self.action = action
        self.stringsBundle = DropletStringCatalog.bundle(containing: dso)
    }

    public var body: some View {
        let resolved = layout ?? .standalone
        let metrics = resolved.metrics
        let ink = DroppyWidgetInk(layout: resolved, override: textColor)
        VStack(spacing: metrics.rowSpacing) {
            if resolved.isSplit, action != nil { Spacer(minLength: 0) }
            VStack(spacing: DroppySpacing.xsm) {
                Image(systemName: systemImage)
                    .font(.system(size: metrics.emptyStateGlyphSize, weight: .medium))
                    .foregroundStyle(ink.tertiary)
                Text(verbatim: DropletStringCatalog.localized(title, in: stringsBundle))
                    .font(metrics.font(.title))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                if let message {
                    Text(verbatim: DropletStringCatalog.localized(message, in: stringsBundle))
                        .font(metrics.font(.secondary))
                        .foregroundStyle(ink.tertiary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
            }
            if let action {
                if resolved.isSplit { Spacer(minLength: 0) }
                actionButton(action, metrics: metrics, resolved: resolved)
                    .frame(height: resolved.isSplit ? metrics.controlRowHeight : nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }

    private func actionButton(_ action: Action, metrics: DroppyWidgetMetrics, resolved: ShelfWidgetLayout) -> some View {
        Button(action: action.handler) {
            if let systemImage = action.systemImage {
                Label(DropletStringCatalog.localized(action.title, in: action.stringsBundle), systemImage: systemImage)
            } else {
                Text(verbatim: DropletStringCatalog.localized(action.title, in: action.stringsBundle))
            }
        }
        .buttonStyle(DroppyWashPillButtonStyle(
            height: metrics.controlSize,
            tone: action.tone,
            usesAdaptiveForegrounds: resolved.usesAdaptiveForegrounds
        ))
    }
}

// MARK: - Text field

/// A text field on the shelf (DroppyKit 1.23.0): the native rounded field,
/// its system border and focus ring kept, in the mount's body type. Never a
/// capsule or a fill of your own.
///
/// A widget whose primary surface is a field declares
/// ``ShelfWidgetFocusPolicy/keyboardFocusable``, so the shelf makes its panel
/// key when the widget opens alone.
///
/// Available from DroppyKit 1.23.0.
public struct DroppyShelfTextField: View {
    private let placeholder: String
    @Binding private var text: String
    private let onSubmit: () -> Void
    private let stringsBundle: Bundle?
    @Environment(\.dropletWidgetLayout) private var layout

    /// Creates the field.
    /// - Parameters:
    ///   - placeholder: The prompt, which is also its accessibility name,
    ///     looked up in your droplet's own String Catalog first.
    ///   - text: The text.
    ///   - dso: Filled in by the compiler; never pass it.
    ///   - onSubmit: Return.
    public init(
        _ placeholder: String,
        text: Binding<String>,
        dso: UnsafeRawPointer = #dsohandle,
        onSubmit: @escaping () -> Void = {}
    ) {
        self.placeholder = placeholder
        self._text = text
        self.onSubmit = onSubmit
        self.stringsBundle = DropletStringCatalog.bundle(containing: dso)
    }

    public var body: some View {
        let resolved = layout ?? .standalone
        let prompt = DropletStringCatalog.localized(placeholder, in: stringsBundle)
        TextField(text: $text, prompt: Text(verbatim: prompt)) {
            Text(verbatim: prompt)
        }
        .labelsHidden()
        .font(resolved.metrics.font(.body))
        .controlSize(resolved.isSplit ? .regular : .large)
        .dropletGlassTextField(height: resolved.isSplit ? 28 : 32, usesFlatChrome: true)
        .onSubmit(onSubmit)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Search field

/// Native capsule search field for notch and shelf widgets (DroppyKit 1.35.0):
/// mirrors Droppy's recessed capsule search well (`DroppyPopupSearchField`)
/// with a borderless native `NSSearchField`, leading magnifying glass, inline
/// `xmark.circle.fill` clear button, Return submit, and Escape cancel.
///
/// Available from DroppyKit 1.35.0.
public struct DroppyShelfSearchField: View {
    private let placeholder: String
    @Binding private var text: String
    private let focusesOnAppear: Bool
    private let stringsBundle: Bundle?
    private let onSubmit: @MainActor () -> Void
    private let onCancel: (@MainActor () -> Void)?

    @Environment(\.dropletWidgetLayout) private var layout
    @Environment(\.colorScheme) private var colorScheme
    @State private var isFocused = false
    @State private var isHoveringClear = false
    @State private var fieldHandle = DroppyShelfSearchFieldHandle()

    private static let horizontalPadding: CGFloat = 12
    private static let iconSpacing: CGFloat = 6
    private static let searchGlyphSize: CGFloat = 12.5
    private static let clearGlyphSize: CGFloat = 14

    /// Creates a native capsule search field styled for Droppy's shelf.
    /// - Parameters:
    ///   - placeholder: Prompt and accessibility label, localized from the
    ///     droplet's String Catalog first.
    ///   - text: Bound search query.
    ///   - focusesOnAppear: Whether to request first responder when mounted.
    ///   - dso: Filled in by the compiler; never pass it.
    ///   - onSubmit: Called when Return is pressed.
    ///   - onCancel: Called when Escape is pressed.
    public init(
        _ placeholder: String,
        text: Binding<String>,
        focusesOnAppear: Bool = false,
        dso: UnsafeRawPointer = #dsohandle,
        onSubmit: @escaping @MainActor () -> Void = {},
        onCancel: (@MainActor () -> Void)? = nil
    ) {
        self.placeholder = placeholder
        self._text = text
        self.focusesOnAppear = focusesOnAppear
        self.stringsBundle = DropletStringCatalog.bundle(containing: dso)
        self.onSubmit = onSubmit
        self.onCancel = onCancel
    }

    public var body: some View {
        let resolved = layout ?? .standalone
        let prompt = DropletStringCatalog.localized(placeholder, in: stringsBundle)
        let fieldHeight: CGFloat = resolved.density == .tight ? 24 : 28
        let fontPointSize: CGFloat = resolved.density == .tight ? 12 : 13
        let showsClearButton = !text.isEmpty
        let trailingPadding = showsClearButton
            ? max(4, (fieldHeight - Self.clearGlyphSize) / 2)
            : Self.horizontalPadding
        let wellFillOpacity: Double = isFocused ? 0.13 : 0.10
        let wellFill: Color = resolved.usesAdaptiveForegrounds
            ? AdaptiveColors.overlayAuto(wellFillOpacity)
            : Color.white.opacity(wellFillOpacity)
        let iconInk: Color = resolved.usesAdaptiveForegrounds
            ? AdaptiveColors.secondaryTextAuto.opacity(0.85)
            : AdaptiveColors.notchSurfaceSecondaryText.opacity(0.75)
        let clearInk: Color = resolved.usesAdaptiveForegrounds
            ? (isHoveringClear ? AdaptiveColors.primaryTextAuto : AdaptiveColors.secondaryTextAuto)
            : (isHoveringClear ? AdaptiveColors.notchSurfacePrimaryText : AdaptiveColors.notchSurfaceSecondaryText.opacity(0.75))
        let usesDarkAppearance = !resolved.usesAdaptiveForegrounds || colorScheme == .dark

        HStack(alignment: .center, spacing: Self.iconSpacing) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Self.searchGlyphSize, weight: .medium))
                .foregroundStyle(iconInk)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            DroppyShelfSearchNSFieldRepresentable(
                text: text,
                placeholder: prompt,
                fontPointSize: fontPointSize,
                usesDarkAppearance: usesDarkAppearance,
                focusesOnAppear: focusesOnAppear,
                fieldHandle: fieldHandle,
                onFocusChange: { focused in
                    if isFocused != focused { isFocused = focused }
                },
                onTextChange: { updated in
                    if text != updated {
                        text = updated
                    }
                },
                onSubmit: onSubmit,
                onCancel: onCancel
            )
            .frame(maxWidth: .infinity, alignment: .leading)

            if showsClearButton {
                Button {
                    isHoveringClear = false
                    fieldHandle.clearAndKeepFocus()
                    if !text.isEmpty {
                        text = ""
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: Self.clearGlyphSize, height: Self.clearGlyphSize)
                        .foregroundStyle(clearInk)
                        .contentShape(Circle().inset(by: -4))
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    if isHoveringClear != hovering { isHoveringClear = hovering }
                }
                .onDisappear {
                    if isHoveringClear { isHoveringClear = false }
                }
                .accessibilityLabel(Text(verbatim: DropletStringCatalog.localized("Clear", in: stringsBundle)))
            }
        }
        .padding(.leading, Self.horizontalPadding)
        .padding(.trailing, trailingPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: fieldHeight, alignment: .center)
        .background {
            Capsule(style: .continuous)
                .fill(wellFill)
                .contentShape(Capsule(style: .continuous))
                .onTapGesture {
                    fieldHandle.focus()
                }
        }
        .clipShape(Capsule(style: .continuous))
    }
}

@MainActor
private final class DroppyShelfSearchFieldHandle {
    weak var field: NSSearchField?

    func focus() {
        guard let field, let window = field.window else { return }
        if !window.isKeyWindow {
            window.makeKey()
        }
        let responder = window.firstResponder
        let currentEditor = field.currentEditor()
        if responder !== currentEditor, responder !== field {
            window.makeFirstResponder(field)
        }
    }

    func clearAndKeepFocus() {
        guard let field else { return }
        if let editor = field.currentEditor() as? NSTextView {
            editor.string = ""
            editor.selectedRange = NSRange(location: 0, length: 0)
        }
        field.stringValue = ""
        focus()
    }
}

private final class DroppyShelfBorderlessSearchFieldCell: NSSearchFieldCell {
    override init(textCell string: String) {
        super.init(textCell: string)
        configureBorderless()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func configureBorderless() {
        isEditable = true
        isSelectable = true
        isScrollable = true
        wraps = false
        usesSingleLineMode = true
        isBordered = false
        isBezeled = false
        drawsBackground = false
        backgroundColor = .clear
        focusRingType = .none
        searchButtonCell = nil
        cancelButtonCell = nil
        sendsSearchStringImmediately = true
        sendsWholeSearchString = false
    }

    override func searchButtonRect(forBounds rect: NSRect) -> NSRect { .zero }
    override func cancelButtonRect(forBounds rect: NSRect) -> NSRect { .zero }
    override func searchTextRect(forBounds rect: NSRect) -> NSRect { rect }
    override func drawingRect(forBounds rect: NSRect) -> NSRect { rect }
    override func titleRect(forBounds rect: NSRect) -> NSRect { rect }

    override func cellSize(forBounds rect: NSRect) -> NSSize {
        let resolvedFont = font ?? NSFont.systemFont(ofSize: 13)
        let metricsHeight = ceil(resolvedFont.ascender - resolvedFont.descender + resolvedFont.leading)
        return NSSize(width: min(rect.width, 120), height: max(16, metricsHeight + 1))
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        drawInterior(withFrame: cellFrame, in: controlView)
    }
}

private final class DroppyShelfSearchNSField: NSSearchField {
    var focusesOnAppear = false
    var insertionPointInk: NSColor = .white
    private var didApplyAppearFocus = false

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, focusesOnAppear, !didApplyAppearFocus else { return }
        didApplyAppearFocus = true
        Task { @MainActor [weak self] in
            guard let self, let window = self.window else { return }
            let responder = window.firstResponder
            let currentEditor = self.currentEditor()
            if responder !== currentEditor, responder !== self {
                window.makeFirstResponder(self)
            }
            if let editor = self.currentEditor() as? NSTextView {
                editor.insertionPointColor = self.insertionPointInk
            }
        }
    }
}

@MainActor
private struct DroppyShelfSearchNSFieldRepresentable: NSViewRepresentable {
    let text: String
    let placeholder: String
    let fontPointSize: CGFloat
    let usesDarkAppearance: Bool
    let focusesOnAppear: Bool
    let fieldHandle: DroppyShelfSearchFieldHandle
    let onFocusChange: @MainActor (Bool) -> Void
    let onTextChange: @MainActor (String) -> Void
    let onSubmit: @MainActor () -> Void
    let onCancel: (@MainActor () -> Void)?

    private var resolvedAppearance: NSAppearance? {
        NSAppearance(named: usesDarkAppearance ? .darkAqua : .aqua)
    }

    private var resolvedTextInk: NSColor {
        if usesDarkAppearance {
            return NSColor.white.withAlphaComponent(0.95)
        }
        let appearance = resolvedAppearance ?? NSAppearance.currentDrawing()
        var resolved = NSColor.labelColor
        appearance.performAsCurrentDrawingAppearance {
            resolved = NSColor.labelColor.usingColorSpace(.deviceRGB) ?? NSColor.labelColor
        }
        return resolved
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onFocusChange: onFocusChange,
            onTextChange: onTextChange,
            onSubmit: onSubmit,
            onCancel: onCancel
        )
    }

    func makeNSView(context: Context) -> DroppyShelfSearchNSField {
        // Direct `init(frame:)`, never bare `init()` (macOS 27 AttributeGraph safety).
        let field = DroppyShelfSearchNSField(frame: .zero)
        let borderlessCell = DroppyShelfBorderlessSearchFieldCell(textCell: "")
        field.cell = borderlessCell
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.backgroundColor = .clear
        field.focusRingType = .none
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.font = .systemFont(ofSize: fontPointSize)
        field.appearance = resolvedAppearance
        let ink = resolvedTextInk
        field.textColor = ink
        field.insertionPointInk = ink
        field.placeholderString = placeholder
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel(placeholder)
        field.focusesOnAppear = focusesOnAppear
        field.stringValue = text
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.searched(_:))
        fieldHandle.field = field
        return field
    }

    func updateNSView(_ field: DroppyShelfSearchNSField, context: Context) {
        fieldHandle.field = field
        field.focusesOnAppear = focusesOnAppear
        context.coordinator.onFocusChange = onFocusChange
        context.coordinator.onTextChange = onTextChange
        context.coordinator.onSubmit = onSubmit
        context.coordinator.onCancel = onCancel

        let targetAppearance = resolvedAppearance
        if field.appearance?.name != targetAppearance?.name {
            field.appearance = targetAppearance
        }
        let ink = resolvedTextInk
        if field.textColor != ink {
            field.textColor = ink
        }
        field.insertionPointInk = ink
        if let editor = field.currentEditor() as? NSTextView, editor.insertionPointColor != ink {
            editor.insertionPointColor = ink
        }
        if field.placeholderString != placeholder {
            field.placeholderString = placeholder
            field.setAccessibilityLabel(placeholder)
        }
        if field.font?.pointSize != fontPointSize {
            field.font = .systemFont(ofSize: fontPointSize)
        }
        let hasMarkedText = (field.currentEditor() as? NSTextView)?.hasMarkedText() == true
        if !hasMarkedText, field.stringValue != text {
            context.coordinator.isSyncingFromSwiftUI = true
            if let editor = field.currentEditor() as? NSTextView {
                let previousSelection = editor.selectedRange()
                editor.string = text
                let maxLength = (text as NSString).length
                let clampedLocation = min(previousSelection.location, maxLength)
                let clampedLength = min(previousSelection.length, max(0, maxLength - clampedLocation))
                editor.selectedRange = NSRange(location: clampedLocation, length: clampedLength)
            }
            field.stringValue = text
            context.coordinator.isSyncingFromSwiftUI = false
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DroppyShelfSearchNSField, context: Context) -> CGSize? {
        let resolvedFont = nsView.font ?? NSFont.systemFont(ofSize: fontPointSize)
        let metricsHeight = ceil(resolvedFont.ascender - resolvedFont.descender + resolvedFont.leading)
        let lineHeight = max(16, metricsHeight + 1)
        let width: CGFloat
        if let proposedWidth = proposal.width, proposedWidth.isFinite, proposedWidth >= 0 {
            width = proposedWidth
        } else {
            width = 120
        }
        return CGSize(width: width, height: lineHeight)
    }

    static func dismantleNSView(_ nsView: DroppyShelfSearchNSField, coordinator: Coordinator) {
        nsView.delegate = nil
        nsView.target = nil
        nsView.action = nil
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var onFocusChange: @MainActor (Bool) -> Void
        var onTextChange: @MainActor (String) -> Void
        var onSubmit: @MainActor () -> Void
        var onCancel: (@MainActor () -> Void)?
        var isSyncingFromSwiftUI = false

        init(
            onFocusChange: @escaping @MainActor (Bool) -> Void,
            onTextChange: @escaping @MainActor (String) -> Void,
            onSubmit: @escaping @MainActor () -> Void,
            onCancel: (@MainActor () -> Void)?
        ) {
            self.onFocusChange = onFocusChange
            self.onTextChange = onTextChange
            self.onSubmit = onSubmit
            self.onCancel = onCancel
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            if let field = notification.object as? DroppyShelfSearchNSField,
               let editor = field.currentEditor() as? NSTextView {
                editor.insertionPointColor = field.insertionPointInk
            }
            onFocusChange(true)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            onFocusChange(false)
        }

        func controlTextDidChange(_ notification: Notification) {
            guard !isSyncingFromSwiftUI,
                  let field = notification.object as? NSSearchField else { return }
            onTextChange(field.stringValue)
        }

        @objc func searched(_ sender: NSSearchField) {
            guard !isSyncingFromSwiftUI else { return }
            onTextChange(sender.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                onSubmit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                if let onCancel {
                    onCancel()
                    return true
                }
                return false
            }
            return false
        }
    }
}

// MARK: - A timeline that pauses with the widget

/// A `TimelineView` that ticks only while the widget is on screen and the
/// shelf is still (DroppyKit 1.23.0): it stops while
/// ``SwiftUI/EnvironmentValues/dropletWidgetIsVisible`` is `false` and while
/// the shelf springs, so a clock costs nothing on a closed shelf.
///
/// ```swift
/// DroppyWidgetTimeline(every: 1) { now in
///     ShelfWidgetReadout(now.formatted(date: .omitted, time: .standard))
/// }
/// ```
///
/// Available from DroppyKit 1.23.0.
public struct DroppyWidgetTimeline<Content: View>: View {
    private let interval: TimeInterval
    private let content: (Date) -> Content
    @Environment(\.dropletWidgetIsVisible) private var isVisible
    @Environment(\.dropletWidgetLayout) private var layout

    /// Creates the timeline.
    /// - Parameters:
    ///   - interval: Seconds between ticks, at least a twentieth of a second.
    ///     A non-finite interval (`.nan`, `.infinity`) ticks once a second, as
    ///     ``DroppyCompactClock`` does.
    ///   - content: The view for one tick's date.
    public init(every interval: TimeInterval, @ViewBuilder content: @escaping (Date) -> Content) {
        self.interval = interval
        self.content = content
    }

    public var body: some View {
        let isPaused = !isVisible || !(layout?.isInteractive ?? true)
        TimelineView(DroppyWidgetTimelineSchedule(interval: interval, isPaused: isPaused)) { context in
            content(context.date)
        }
    }
}

private struct DroppyWidgetTimelineSchedule: TimelineSchedule {
    let interval: TimeInterval
    let isPaused: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        if isPaused {
            var isDone = false
            return AnyIterator {
                guard !isDone else { return nil }
                isDone = true
                return startDate
            }
        }
        // `max` lets NaN through (every comparison with it is false), and an
        // infinite step turns the grid below into NaN on the next line: a
        // non-finite interval ticks once a second, as `DroppyCompactClock`
        // resolves it.
        let step = interval.isFinite ? max(interval, 0.05) : 1
        // On the interval's own grid, so a one-second clock ticks on the
        // second rather than wherever the shelf happened to open.
        var next = Date(timeIntervalSinceReferenceDate: (startDate.timeIntervalSinceReferenceDate / step).rounded(.down) * step)
        return AnyIterator {
            let current = next
            next = next.addingTimeInterval(step)
            return current
        }
    }
}

// MARK: - Drop target

public extension View {
    /// Droppy's drop zone on a widget that takes files (DroppyKit 1.23.0): the
    /// File Tray's dashed outline at the card's corner, brighter while a drag
    /// is over it. Never on a solo island card, whose island is the target,
    /// the way the File Tray leaves it off there.
    ///
    /// ```swift
    /// content
    ///     .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in accept(providers) }
    ///     .droppyWidgetDropTarget(isTargeted: isTargeted)
    /// ```
    ///
    /// Available from DroppyKit 1.23.0.
    func droppyWidgetDropTarget(isTargeted: Bool) -> some View {
        modifier(DroppyWidgetDropTargetModifier(isTargeted: isTargeted))
    }

    /// Key presses for a widget whose panel is key (DroppyKit 1.23.0): the
    /// view takes focus without a focus ring and hands each key down to
    /// `action`. Declare ``ShelfWidgetFocusPolicy/keyboardFocusable`` so the
    /// shelf makes its panel key; never a hidden text field to catch keys.
    ///
    /// Maintains focus across opens, button taps and key-window transitions,
    /// and normalizes macOS Backspace (`keyCode 51`, `0x7F`) to `KeyEquivalent.delete`
    /// (`U+0008`) so `.delete` matches reliably in SwiftUI `.onKeyPress`.
    ///
    /// Available from DroppyKit 1.23.0.
    func onDropletKeyPress(_ action: @escaping (KeyPress) -> KeyPress.Result) -> some View {
        modifier(DropletKeyPressModifier(action: action))
    }
}

private struct DropletKeyPressModifier: ViewModifier {
    let action: (KeyPress) -> KeyPress.Result
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .background(
                DropletKeyFocusAnchorRepresentable(onRequestFocus: {
                    if !isFocused { isFocused = true }
                })
            )
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(phases: [.down, .repeat], action: action)
            .simultaneousGesture(
                TapGesture().onEnded {
                    if !isFocused { isFocused = true }
                }
            )
            .onAppear {
                isFocused = true
                // Re-assert once after the host panel finishes its deferred
                // non-activating `makeKey()` promotion on shelf open.
                Task { @MainActor in
                    if !isFocused { isFocused = true }
                }
            }
    }
}

/// Thread-bound main-actor hop for raw AppKit callouts inside DroppyKit
/// (mirrors `withMainThreadIsolation` in `MainActorCalloutSafety.swift` so
/// macOS 27's raw-callout executor check never faults).
private func dropletKitWithMainThreadIsolation<T>(_ body: @MainActor () -> T) -> T {
    precondition(Thread.isMainThread, "DropletKeyFocusAnchorView callback must run on the main thread")
    return withoutActuallyEscaping(body) { escaping in
        unsafeBitCast(escaping, to: (() -> T).self)()
    }
}

/// Passthrough anchor view inside `.onDropletKeyPress` that:
/// 1. Identifies the droplet's keyboard-focusable subtree to `NotchWindow`
///    (`DroppyKit.KeyboardFocusAnchor`) so clicking inside a paired widget
///    promotes the non-activating shelf panel to key on tap #1.
/// 2. Re-focuses SwiftUI `@FocusState` when its host window becomes key
///    (as long as no real `NSText` / editable `NSTextField` owns typing).
/// 3. Normalizes macOS hardware Backspace (`keyCode 51`, DEL `0x7F`) into
///    BS (`0x08` == `KeyEquivalent.delete`) before SwiftUI constructs `KeyPress`,
///    working around macOS SwiftUI's DEL/BS mismatch in `.onKeyPress`.
private struct DropletKeyFocusAnchorRepresentable: NSViewRepresentable {
    let onRequestFocus: @MainActor () -> Void

    func makeNSView(context: Context) -> DropletKeyFocusAnchorView {
        let view = DropletKeyFocusAnchorView(frame: .zero)
        view.setAccessibilityIdentifier("DroppyKit.KeyboardFocusAnchor")
        view.onRequestFocus = onRequestFocus
        return view
    }

    func updateNSView(_ nsView: DropletKeyFocusAnchorView, context: Context) {
        nsView.onRequestFocus = onRequestFocus
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DropletKeyFocusAnchorView, context: Context) -> CGSize? {
        CGSize(
            width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 0,
            height: proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? 0
        )
    }

    static func dismantleNSView(_ nsView: DropletKeyFocusAnchorView, coordinator: ()) {
        nsView.teardown()
    }
}

private final class DropletKeyFocusAnchorView: NSView {
    var onRequestFocus: (@MainActor () -> Void)?
    nonisolated(unsafe) private var keyWindowObserver: NSObjectProtocol?
    nonisolated(unsafe) private var localKeyDownMonitor: Any?

    nonisolated override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var mouseDownCanMoveWindow: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        teardown()
        guard let window else { return }

        keyWindowObserver = Self.installKeyWindowObserver(for: self, window: window)
        localKeyDownMonitor = Self.installDeleteKeyNormalizer(for: self)

        if window.isKeyWindow {
            Self.requestFocusIfAllowed(self)
        }
    }

    func teardown() {
        if let keyWindowObserver {
            NotificationCenter.default.removeObserver(keyWindowObserver)
            self.keyWindowObserver = nil
        }
        if let localKeyDownMonitor {
            NSEvent.removeMonitor(localKeyDownMonitor)
            self.localKeyDownMonitor = nil
        }
    }

    deinit {
        if let keyWindowObserver {
            NotificationCenter.default.removeObserver(keyWindowObserver)
        }
        if let localKeyDownMonitor {
            NSEvent.removeMonitor(localKeyDownMonitor)
        }
    }

    /// Formed outside main-actor isolation so macOS 27's raw NotificationCenter
    /// callout never trips a Swift executor check.
    nonisolated private static func installKeyWindowObserver(
        for anchor: DropletKeyFocusAnchorView,
        window: NSWindow
    ) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: window,
            queue: .main
        ) { [weak anchor] _ in
            Self.handleWindowBecameKeyOnMainThread(anchor)
        }
    }

    /// Formed outside main-actor isolation so macOS 27's raw event-monitor
    /// callout never trips a Swift executor check.
    nonisolated private static func installDeleteKeyNormalizer(for anchor: DropletKeyFocusAnchorView) -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak anchor] event in
            guard let anchor else { return event }
            return dropletKitWithMainThreadIsolation {
                anchor.normalizeBackspaceEventIfNeeded(event)
            }
        }
    }

    nonisolated private static func handleWindowBecameKeyOnMainThread(_ anchor: DropletKeyFocusAnchorView?) {
        guard let anchor else { return }
        let focus: @Sendable () -> Void = { [weak anchor] in
            guard let anchor else { return }
            dropletKitWithMainThreadIsolation {
                Self.requestFocusIfAllowed(anchor)
            }
        }
        DispatchQueue.main.async(execute: focus)
    }

    @MainActor
    private static func requestFocusIfAllowed(_ anchor: DropletKeyFocusAnchorView) {
        guard let window = anchor.window, window.isVisible, !anchor.isHiddenOrHasHiddenAncestor else { return }
        guard !Self.hasActiveTextFieldResponder(in: window) else { return }
        anchor.onRequestFocus?()
    }

    @MainActor
    private static func hasActiveTextFieldResponder(in window: NSWindow) -> Bool {
        if window.firstResponder is NSText { return true }
        if let field = window.firstResponder as? NSTextField, field.isEditable { return true }
        return false
    }

    @MainActor
    private func normalizeBackspaceEventIfNeeded(_ event: NSEvent) -> NSEvent? {
        guard let window, window.isVisible, window.isKeyWindow, !isHiddenOrHasHiddenAncestor else {
            return event
        }
        guard event.window == nil || event.window === window else {
            return event
        }
        guard !Self.hasActiveTextFieldResponder(in: window) else {
            return event
        }

        // Re-assert SwiftUI focus ahead of key dispatch in case a button tap
        // or responder change left the focusable container unfocused.
        onRequestFocus?()

        // macOS hardware Delete/Backspace (keyCode 51) sends DEL (U+007F),
        // whereas SwiftUI's `KeyEquivalent.delete` is BS (U+0008). Rewrite
        // DEL -> BS for non-text droplet `.onKeyPress` handlers so `.delete`
        // matches reliably.
        guard event.keyCode == 51 else { return event }
        let chars = event.characters ?? ""
        let rawChars = event.charactersIgnoringModifiers ?? ""
        guard chars == "\u{7F}" || rawChars == "\u{7F}" else { return event }

        return NSEvent.keyEvent(
            with: .keyDown,
            location: event.locationInWindow,
            modifierFlags: event.modifierFlags,
            timestamp: event.timestamp,
            windowNumber: event.windowNumber,
            context: nil,
            characters: "\u{08}",
            charactersIgnoringModifiers: "\u{08}",
            isARepeat: event.isARepeat,
            keyCode: event.keyCode
        ) ?? event
    }
}

private struct DroppyWidgetDropTargetModifier: ViewModifier {
    let isTargeted: Bool
    @Environment(\.dropletWidgetLayout) private var layout

    func body(content: Content) -> some View {
        let resolved = layout ?? .standalone
        let isIslandCard = resolved.surface == .dynamicIsland && resolved.isSingle
        content.overlay {
            if !isIslandCard {
                RoundedRectangle(cornerRadius: DroppyShellMetrics.shelfWidgetCornerRadius, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .foregroundStyle(
                        (resolved.usesAdaptiveForegrounds ? AdaptiveColors.overlayAuto(1) : Color.white)
                            .opacity(isTargeted ? 0.35 : 0.12)
                    )
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Scroll edge fade

public extension View {
    /// Fades a scrolling list into the shelf at the edges content is passing
    /// under, instead of hard-clipping it (DroppyKit 1.23.0): Droppy's own
    /// in-notch scroll fade. An edge fades only while rows are really
    /// disappearing under it, so a list that fits never dims its first or
    /// last row. Apply it to the `ScrollView`.
    ///
    /// Not on a list that holds Liquid Glass (`glassEffect`): the fade is a
    /// mask, and glass inside a mask renders empty.
    ///
    /// - Parameters:
    ///   - axis: The scrolled axis.
    ///   - fadeLength: How far the fade reaches in.
    ///
    /// Available from DroppyKit 1.23.0.
    func droppyScrollEdgeFade(_ axis: Axis, fadeLength: CGFloat = 14) -> some View {
        modifier(DroppyKitScrollEdgeFadeModifier(axis: axis, fadeLength: fadeLength))
    }
}

/// Droppy's `DroppyScrollEdgeFadeModifier`
/// (`Droppy/UI/DesignSystem/DroppyScrollEdgeFade.swift`): the same
/// activation rule, the same one-gradient mask, the same fade.
private struct DroppyKitScrollEdgeFadeModifier: ViewModifier {
    let axis: Axis
    let fadeLength: CGFloat
    @State private var startEdgeHasClippedContent = false
    @State private var endEdgeHasClippedContent = false

    private struct EdgeClipState: Equatable {
        var start: Bool
        var end: Bool
    }

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            observed(content)
        } else {
            // No scroll geometry to observe before macOS 15: a constant
            // fade on both edges, as Droppy draws there.
            content
                .droppyKitGlassControlRenderingMode(.flat)
                .mask(
                    DroppyKitEdgeFadeMask(axis: axis, fadeLength: fadeLength, startEdgeAlpha: 0, endEdgeAlpha: 0)
                        .allowsHitTesting(false)
                )
        }
    }

    @available(macOS 15.0, *)
    private func observed(_ content: Content) -> some View {
        let currentAxis = axis
        return content
            .droppyKitGlassControlRenderingMode(.flat)
            .onScrollGeometryChange(for: EdgeClipState.self) { [currentAxis] geometry in
                // Whole points: a sub-point offset changes every frame of a
                // smooth scroll without anything visible moving.
                let offset: CGFloat
                let overflow: CGFloat
                switch currentAxis {
                case .vertical:
                    offset = (geometry.contentOffset.y + geometry.contentInsets.top).rounded()
                    overflow = (geometry.contentSize.height + geometry.contentInsets.top
                        + geometry.contentInsets.bottom - geometry.containerSize.height).rounded()
                case .horizontal:
                    offset = (geometry.contentOffset.x + geometry.contentInsets.leading).rounded()
                    overflow = (geometry.contentSize.width + geometry.contentInsets.leading
                        + geometry.contentInsets.trailing - geometry.containerSize.width).rounded()
                }
                let hasOverflow = overflow > 1
                return EdgeClipState(
                    start: hasOverflow && offset > 1,
                    end: hasOverflow && (overflow - offset > 1)
                )
            } action: { _, state in
                if startEdgeHasClippedContent != state.start { startEdgeHasClippedContent = state.start }
                if endEdgeHasClippedContent != state.end { endEdgeHasClippedContent = state.end }
            }
            .onChange(of: axis) { _, _ in
                startEdgeHasClippedContent = false
                endEdgeHasClippedContent = false
            }
            .mask(
                DroppyKitEdgeFadeMask(
                    axis: axis,
                    fadeLength: fadeLength,
                    startEdgeAlpha: startEdgeHasClippedContent ? 0 : 1,
                    endEdgeAlpha: endEdgeHasClippedContent ? 0 : 1
                )
                .animation(.easeOut(duration: 0.18), value: startEdgeHasClippedContent)
                .animation(.easeOut(duration: 0.18), value: endEdgeHasClippedContent)
                .allowsHitTesting(false)
            )
            .droppyKitHidesSystemScrollEdge(for: axis)
    }
}

private extension View {
    /// Hides the system's own scroll-edge effect on the faded axis from
    /// macOS 26, so the mask is the only fade, as on Droppy's lists.
    @ViewBuilder
    func droppyKitHidesSystemScrollEdge(for axis: Axis) -> some View {
        if #available(macOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: axis == .vertical ? .vertical : .horizontal)
        } else {
            self
        }
    }
}

/// One gradient layer, never a stack of bands: the mask is re-laid out on
/// every frame of a shelf spring, and a single gradient moves four stops
/// where a stack re-distributes space and re-composites three layers.
private struct DroppyKitEdgeFadeMask: View {
    let axis: Axis
    let fadeLength: CGFloat
    let startEdgeAlpha: Double
    let endEdgeAlpha: Double

    var body: some View {
        GeometryReader { proxy in
            let span = axis == .vertical ? proxy.size.height : proxy.size.width
            let ramp = Self.ramp(span: span, fadeLength: fadeLength, start: startEdgeAlpha, end: endEdgeAlpha)
            LinearGradient(
                stops: [
                    Gradient.Stop(color: .black.opacity(ramp.startAlpha), location: 0),
                    Gradient.Stop(color: .black, location: ramp.inset),
                    Gradient.Stop(color: .black, location: 1 - ramp.inset),
                    Gradient.Stop(color: .black.opacity(ramp.endAlpha), location: 1),
                ],
                startPoint: axis == .vertical ? .top : .leading,
                endPoint: axis == .vertical ? .bottom : .trailing
            )
        }
    }

    private static func ramp(
        span: CGFloat,
        fadeLength: CGFloat,
        start: Double,
        end: Double
    ) -> (inset: CGFloat, startAlpha: Double, endAlpha: Double) {
        guard fadeLength > 0, span > 0 else { return (0, start, end) }
        guard span < fadeLength * 2 else { return (fadeLength / span, start, end) }
        // Shorter than both ramps together: each edge already shows the ramp
        // part of the way in, and the opaque middle collapses to nothing.
        let consumed = Double(1 - (span / 2) / fadeLength)
        return (0.5, start + (1 - start) * consumed, end + (1 - end) * consumed)
    }
}
