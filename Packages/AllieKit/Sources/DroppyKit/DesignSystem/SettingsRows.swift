//
//  SettingsRows.swift
//  DroppyKit
//
//  The settings kit: card container plus the row family. Shapes and metrics
//  match Droppy's internal settings components one to one, so droplet panes
//  are indistinguishable from core settings pages.
//
//  Every primitive renders one of two ways. Inside a `DropletSettingsPane`
//  it is the grouped Form's own construct (a `Section`, a `Toggle`, a
//  `LabeledContent`) and draws nothing itself. Outside one, which is every
//  pane compiled before 1.9.0 and the harness, it draws that Form's card,
//  separators, rows and header by hand, to the measured pixel, because a
//  legacy pane sits on the same page as native ones and must be
//  indistinguishable from them. Jordy, looking at a pre-1.9.0 droplet's
//  page after Settings moved to the Form: "doesn't have the new native
//  style at all? fix that 100%."
//

import SwiftUI

// MARK: - The pane root

/// The root of a droplet's settings pane (DroppyKit 1.9.0).
///
/// Wrap your sections and cards in it and return it from
/// ``SettingsPaneProviding/makeSettingsPane(context:)``. The host places the
/// pane in the grouped `Form` its own Settings pages are built from, and
/// every row inside renders as that Form's own row: a ``DropletSettingsCard``
/// is a `Section`, a ``DropletToggleRow`` is the Form's switch row, a
/// ``DropletSliderRow`` is its slider, a picker row carries the System
/// Settings pop-up face. Nothing in the pane draws a card, a divider or a
/// row metric by hand any more, so the page is indistinguishable from
/// System Settings, and it follows the OS when the OS moves.
///
/// Its content is a list of sections, never a stack: a `VStack` inside a
/// Form is one row. Put cards and ``DropletSettingsSection``s straight
/// inside it, top to bottom.
///
/// ```swift
/// DropletSettingsPane {
///     DropletSettingsCard {
///         DropletToggleRow(title: "Show seconds", isOn: droplet.showsSecondsBinding)
///     }
///     DropletSettingsSection {
///         settingsSectionHeader("Clocks")
///     } content: {
///         DropletSettingsCard { ... }
///     }
/// }
/// ```
///
/// A pane whose root is a `VStack` of cards, the shape every droplet built
/// before 1.9.0 has, keeps working: the host mounts it on the same Form
/// page, and the primitives draw the Form's card, rows and header by hand,
/// so its page looks the same. What it does not get is the Form's own
/// vertical rhythm between sections (that is the stack's spacing, which the
/// pane owns) and the Form's native menu, keyboard and VoiceOver on each
/// row. Wrapping the sections in this pane is the whole migration.
///
/// Before macOS 15 the host has no native form page, so the pane is a plain
/// group of its content and the rows draw that hand-made chrome.
public struct DropletSettingsPane<Content: View>: View {
    private let content: Content

    /// Creates a pane from its sections and cards.
    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        if #available(macOS 15.0, *) {
            Group { content }
                .buttonStyle(DropletSettingsButtonStyle())
                .environment(\.settingsNativeForm, true)
                // How the host tells this pane apart from a legacy one: the
                // pane arrives as an `AnyView`, and this value is readable
                // off its subviews through `Group(subviews:)`.
                .containerValue(\.dropletSettingsPaneIsNative, true)
        } else {
            Group { content }
                .buttonStyle(DropletSettingsButtonStyle())
        }
    }
}

@available(macOS 15.0, *)
public extension ContainerValues {
    /// `true` on every subview of a ``DropletSettingsPane``.
    ///
    /// For a host: read it through `Group(subviews:)` on the pane a droplet
    /// returned, and when it is set mount the pane inside a grouped `Form`
    /// (the pane itself, not the extracted subviews: re-hosting the subviews
    /// flattens the pane's sections and the Form stops recognising its
    /// rows). When it is not set, the pane brings its own cards and belongs
    /// in a plain stack, as every pane did before 1.9.0.
    @Entry var dropletSettingsPaneIsNative: Bool = false
}

/// A titled group of rows inside a ``DropletSettingsPane`` (DroppyKit 1.9.0).
///
/// The header is what sits above the card: usually
/// ``settingsSectionHeader(_:)``, optionally with a secondary line under it
/// for the "Energy Mode" shape System Settings uses:
///
/// ```swift
/// DropletSettingsSection {
///     VStack(alignment: .leading, spacing: 2) {
///         settingsSectionHeader("Clocks")
///         Text("Shown in the widget, in this order.")
///             .font(.body)
///             .foregroundStyle(.secondary)
///     }
/// } content: {
///     DropletSettingsCard { ... }
/// }
/// ```
///
/// In native mode it is the Form's `Section`, and the card inside it joins
/// that section rather than opening a second one. Outside native mode it
/// stacks the header over the card at the Form's own header-to-card gap,
/// which is what a hand-written `VStack { settingsSectionHeader;
/// DropletSettingsCard }` should draw.
public struct DropletSettingsSection<Header: View, Content: View>: View {
    private let header: Header
    private let content: Content

    @Environment(\.settingsNativeForm) private var nativeForm

    /// Creates a section from its header and its content.
    public init(@ViewBuilder header: () -> Header, @ViewBuilder content: () -> Content) {
        self.header = header()
        self.content = content()
    }

    public var body: some View {
        if nativeForm {
            Section {
                content
                    .buttonStyle(DropletSettingsButtonStyle())
                    .environment(\.settingsSectionOwnsCard, true)
            } header: {
                header
                    .buttonStyle(DropletSettingsButtonStyle())
            }
        } else {
            // The header's line box to the card's top edge is the Form's
            // 10pt; a `Section` in a stack lays its header and content out
            // as siblings, so the stack's spacing is that gap.
            VStack(alignment: .leading, spacing: DroppySettingsLayoutMetrics.sectionHeaderSpacing) {
                Section {
                    content
                        .buttonStyle(DropletSettingsButtonStyle())
                } header: {
                    header
                        .buttonStyle(DropletSettingsButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - The card

/// Card wrapper for grouping settings rows.
///
/// Inside a ``DropletSettingsPane`` it is a grouped Form `Section`: the
/// Form draws the card and separates the rows, so the dividers may be left
/// out (they render nothing there). Outside one it draws that Form's card
/// itself: the same fill, the same corner, no border, a 1pt separator on
/// every seam. Separate rows inside a card with ``DropletSettingsDivider``
/// (harmless on macOS 15+, where the card separates its rows on its own).
public struct DropletSettingsCard<Content: View>: View {
    private let content: Content

    @Environment(\.settingsNativeForm) private var nativeForm
    @Environment(\.settingsSectionOwnsCard) private var sectionOwnsCard

    /// Creates a card from its rows.
    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        if nativeForm {
            if sectionOwnsCard {
                // The enclosing `DropletSettingsSection` opened the section;
                // the rows join it.
                Group { content }
                    .buttonStyle(DropletSettingsButtonStyle())
            } else {
                // A standalone card is its own headerless section, 10pt
                // under the card above it, the way System Settings stacks
                // them.
                Section {
                    content
                        .buttonStyle(DropletSettingsButtonStyle())
                }
            }
        } else {
            legacyCard
        }
    }

    /// The grouped Form's card, drawn by hand: a flat wash of the ink with
    /// an 11pt circular corner, no border, no inner margin. Was a
    /// `GroupBox`, which is a bordered, inset box the Form never draws, and
    /// the one thing that made a pre-1.9.0 pane look foreign on the Form
    /// page.
    ///
    /// Rows are separated the way a grouped Form separates them: every seam
    /// between two children gets a 1pt line on macOS 15+, a hand-placed
    /// divider is recognised and not doubled, and a child marked
    /// `settingsRowJoinsPrevious()` sits flush under the row above it.
    ///
    /// `.font(.body)` is set on the card because the host mounts a legacy
    /// pane in a Form section header (the one slot on a Form page that draws
    /// no card of its own), and a header styles the text inside it as a
    /// header, 13pt semibold. The card's rows are body text wherever the
    /// card sits, so the card says so.
    private var legacyCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if #available(macOS 15.0, *) {
                SettingsSeparatedRows { content }
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.body)
        .background(
            RoundedRectangle(cornerRadius: DroppySettingsLayoutMetrics.cardCornerRadius, style: .circular)
                .fill(SettingsFormChrome.cardFill)
        )
        .accessibilityElement(children: .contain)
        // Droppy's own card publishes this; without it every inline trailing
        // control in a droplet's card falls back to its own idea of a height
        // and the rows stop lining up with the rest of settings.
        .droppySettingsCompactControls()
        .buttonStyle(DropletSettingsButtonStyle())
    }
}

/// Lays a card's children out top to bottom with a native separator on
/// every seam that neither side already covers.
@available(macOS 15.0, *)
struct SettingsSeparatedRows<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Group(subviews: content) { subviews in
            let count = subviews.count
            ForEach(Array(subviews.enumerated()), id: \.element.id) { index, subview in
                subview
                if index < count - 1,
                   Self.seamNeedsSeparator(subview, next: subviews[subviews.index(subviews.startIndex, offsetBy: index + 1)]) {
                    SettingsRowDivider()
                }
            }
        }
    }

    private static func seamNeedsSeparator(_ subview: Subview, next: Subview) -> Bool {
        if subview.containerValues.isSettingsRowDivider { return false }
        if next.containerValues.isSettingsRowDivider { return false }
        if next.containerValues.settingsRowJoinsPrevious { return false }
        return true
    }
}

@available(macOS 15.0, *)
extension ContainerValues {
    /// Marks a ``DropletSettingsDivider`` so the card's automatic separators
    /// skip the seam it already covers.
    @Entry var isSettingsRowDivider: Bool = false
    /// Marks a card child that draws flush under the row above it.
    @Entry var settingsRowJoinsPrevious: Bool = false
}

public extension View {
    /// Draws this card child directly under the row above it, with no
    /// separator between them. For content that belongs to that row (a
    /// preview under its picker, a hint under its list) rather than a row of
    /// its own.
    ///
    /// Inside a ``DropletSettingsPane`` it does nothing: the Form separates
    /// every row, and content under a row is the next row, which is what
    /// System Settings does too.
    @ViewBuilder
    func settingsRowJoinsPrevious() -> some View {
        if #available(macOS 15.0, *) {
            containerValue(\.settingsRowJoinsPrevious, true)
        } else {
            self
        }
    }
}

/// The one separator line every settings card draws, inset to the row text
/// column on both sides like a grouped Form's.
///
/// A drawn 1pt line rather than a `Divider()`: the divider's colour is
/// `separatorColor`, twice as strong as the line the Form draws between two
/// rows (``SettingsFormChrome/rowSeparator``).
struct SettingsRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(SettingsFormChrome.rowSeparator)
            .frame(height: 1)
            .padding(.horizontal, DroppySettingsLayoutMetrics.dividerLeadingInset)
            .accessibilityHidden(true)
    }
}

/// Divider between ordinary rows inside a ``DropletSettingsCard``.
///
/// On macOS 15+ the card separates its rows on its own and recognises this
/// divider, so placing one is harmless and never doubles up. Before macOS 15
/// it is the only separator a card has. Inside a ``DropletSettingsPane`` it
/// renders nothing at all: the Form separates the rows.
public struct DropletSettingsDivider: View {
    @Environment(\.settingsNativeForm) private var nativeForm

    /// Creates a divider.
    public init() {}

    public var body: some View {
        if nativeForm {
            // Not a row: an empty view adds nothing to the section.
            EmptyView()
        } else if #available(macOS 15.0, *) {
            SettingsRowDivider()
                .containerValue(\.isSettingsRowDivider, true)
        } else {
            SettingsRowDivider()
        }
    }
}

/// Base settings row: title and info tip on the left, any accessory control on
/// the right.
public struct DropletControlRow<Accessory: View>: View {
    private let title: String
    private let icon: String?
    private let iconColor: Color?
    private let infoTip: String?
    private let accessoryAlignment: VerticalAlignment
    private let accessory: Accessory

    /// Creates a control row.
    /// - Parameters:
    ///   - title: Row title, sentence case.
    ///   - icon: Not drawn: Droppy's Settings puts no glyph in front of a
    ///     row. Still accepted so existing droplets compile.
    ///   - iconColor: Icon tint, defaults to secondary.
    ///   - infoTip: Optional info tip text shown behind the (i) affordance.
    ///   - accessoryAlignment: Kept for source compatibility; the control
    ///     sits on the label's first line, as it does in System Settings.
    ///   - accessory: Trailing control.
    public init(
        title: String,
        icon: String? = nil,
        iconColor: Color? = nil,
        infoTip: String? = nil,
        accessoryAlignment: VerticalAlignment = .center,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.icon = icon
        self.iconColor = iconColor
        self.infoTip = infoTip
        self.accessoryAlignment = accessoryAlignment
        self.accessory = accessory()
    }

    private var resolvedInfoTip: String? {
        let trimmed = infoTip?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    @Environment(\.settingsNativeForm) private var nativeForm

    public var body: some View {
        if nativeForm {
            if settingsAccessoryConsumesRowLabel(Accessory.self) {
                // A pop-up that can take the label becomes the row itself, a
                // top-level Picker: the Form's own pop-up row, label leading
                // and pop-up on the trailing edge.
                accessory
                    .environment(\.settingsPickerRowLabel, AnyView(rowLabel))
            } else {
                // The Form's own labelled row: the control sits on the label's
                // first line, which is the System Settings rule, so
                // `accessoryAlignment` has nothing to say here.
                LabeledContent {
                    trailingAccessory
                } label: {
                    rowLabel
                }
            }
        } else {
            legacyRow
        }
    }

    private var rowLabel: some View {
        settingsRowLabel(title: title, infoTip: resolvedInfoTip)
    }

    /// The accessory, with a droplet's own `Picker` sized to its content so
    /// it sits on the trailing edge rather than filling a column with its
    /// face centred in it.
    private var trailingAccessory: some View {
        accessory
            .buttonStyle(DropletSettingsButtonStyle())
            .modifier(SettingsHugsIntrinsicWidth(enabled: settingsAccessoryIsPicker(Accessory.self)))
    }

    /// The Form's labelled row, drawn by hand: the same label the native row
    /// carries, the control trailing, on the Form's 36.5pt row and 10pt
    /// column.
    ///
    /// The two columns are `SettingsFormRowColumns`, not an `HStack` and not
    /// a `LabeledContent`: the Form gives a flexible control (a slider, a
    /// text field) a 55% column and wraps the label in the rest, and neither
    /// of those does so outside a Form row. `accessoryAlignment` has nothing
    /// left to say: the control sits on the label's first line, which is the
    /// System Settings rule the native row follows too.
    private var legacyRow: some View {
        SettingsFormRowColumns {
            rowLabel
                .font(.body)
                .foregroundStyle(.primary)
            trailingAccessory
        }
        .padding(.horizontal, DroppySettingsLayoutMetrics.rowPadding)
        .padding(.vertical, DroppySettingsLayoutMetrics.rowVerticalPadding)
    }
}

/// Standard toggle row: title and info tip on the left, small switch on the
/// right.
public struct DropletToggleRow: View {
    private let title: String
    private let icon: String?
    private let iconColor: Color?
    private let subtitle: String
    @Binding private var isOn: Bool

    /// Creates a toggle row.
    /// - Parameters:
    ///   - title: Row title, sentence case.
    ///   - icon: Not drawn: Droppy's Settings puts no glyph in front of a
    ///     row. Still accepted so existing droplets compile.
    ///   - iconColor: Icon tint, defaults to secondary.
    ///   - subtitle: Info tip text; empty hides the tip.
    ///   - isOn: The toggle binding.
    public init(
        title: String,
        icon: String? = nil,
        iconColor: Color? = nil,
        subtitle: String = "",
        isOn: Binding<Bool>
    ) {
        self.title = title
        self.icon = icon
        self.iconColor = iconColor
        self.subtitle = subtitle
        self._isOn = isOn
    }

    @Environment(\.settingsNativeForm) private var nativeForm

    public var body: some View {
        if nativeForm {
            // A top-level Toggle with the label inside it. That is what the
            // grouped Form gives its mini switch to, trailing and aligned
            // to the title's first line; a labels-hidden Toggle inside a
            // `LabeledContent` renders a checkbox.
            Toggle(isOn: $isOn) {
                settingsRowLabel(title: title, infoTip: subtitle)
            }
            .accessibilityLabel(Text(title))
        } else {
            DropletControlRow(title: title, icon: icon, iconColor: iconColor, infoTip: subtitle) {
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .settingsRowSwitchSize()
                    .accessibilityLabel(Text(title))
            }
        }
    }
}

extension View {
    /// The switch size a grouped Form row uses on the running OS: the
    /// `.mini` control on macOS 26 and later (measured against a native Form
    /// toggle), the `.small` one before.
    @ViewBuilder
    func settingsRowSwitchSize() -> some View {
        if #available(macOS 26.0, *) {
            controlSize(.mini)
        } else {
            controlSize(.small)
        }
    }
}

/// Row whose content stacks beneath the title block instead of trailing on
/// the right. For option tiles, shortcut recorders, and similar wide content.
public struct DropletStackedRow<Content: View>: View {
    private let title: String
    private let icon: String?
    private let iconColor: Color?
    private let infoTip: String?
    private let content: Content

    /// Creates a stacked row.
    public init(
        title: String,
        icon: String? = nil,
        iconColor: Color? = nil,
        infoTip: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.iconColor = iconColor
        self.infoTip = infoTip
        self.content = content()
    }

    private var resolvedInfoTip: String? {
        let trimmed = infoTip?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    @Environment(\.settingsNativeForm) private var nativeForm

    public var body: some View {
        if nativeForm {
            // One full-width row: the title, then the content under it,
            // which is how System Settings stacks a title over a list or a
            // radio group. The Form pays the row's padding.
            VStack(alignment: .leading, spacing: 8) {
                settingsRowLabel(title: title, infoTip: resolvedInfoTip)
                content
                    .buttonStyle(DropletSettingsButtonStyle())
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            legacyRow
        }
    }

    /// The native stacked row with the Form's row padding paid by hand: the
    /// same label, the same 8pt to the content, the Form's row padding round it.
    private var legacyRow: some View {
        VStack(alignment: .leading, spacing: DroppySettingsLayoutMetrics.stackedRowSpacing) {
            settingsRowLabel(title: title, infoTip: resolvedInfoTip)
                .font(.body)
                .foregroundStyle(.primary)

            content
                .buttonStyle(DropletSettingsButtonStyle())
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, DroppySettingsLayoutMetrics.rowPadding)
        .padding(.vertical, DroppySettingsLayoutMetrics.rowVerticalPadding)
    }
}

/// The read-only value of a settings row.
///
/// In a settings row, native or not, it is the value of a
/// `LabeledContent(_:value:)` row: secondary text, no capsule, which is how
/// System Settings prints a read-only value ("Wi-Fi address"). The capsule
/// it drew until 1.9.0 is kept for the one place it still belongs: outside a
/// settings card, where a droplet may use it as a chip of its own. Inside a
/// card the capsule was the give-away of a pre-1.9.0 pane on the Form page.
public struct DropletValuePill: View {
    private let text: String

    @Environment(\.droppySettingsCompactControlActiveHeight) private var compactControlHeight
    @Environment(\.settingsNativeForm) private var nativeForm

    /// Creates a pill with its text.
    public init(text: String) {
        self.text = text
    }

    public var body: some View {
        if nativeForm || compactControlHeight != nil {
            Text(text)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        } else {
            // The chip, outside any settings card: sized intrinsically,
            // like Droppy's own pill in that position.
            Text(text)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(AdaptiveColors.overlayAuto(0.08)))
        }
    }
}

/// Standard slider row: title on the left, slider and click-to-type value
/// pill on the right, on one line like a System Settings slider.
public struct DropletSliderRow<V: BinaryFloatingPoint>: View where V.Stride: BinaryFloatingPoint {
    private let title: String
    private let value: String
    @Binding private var binding: V
    private let range: ClosedRange<V>
    private let step: V.Stride
    private let onEditingChanged: ((Bool) -> Void)?

    /// Creates a slider row.
    /// - Parameters:
    ///   - title: Row title, sentence case.
    ///   - value: Pre-formatted value text for the pill, for example "45 min".
    ///   - binding: The slider binding.
    ///   - range: Slider range.
    ///   - step: Slider step.
    ///   - onEditingChanged: Fired when a drag starts (true) and ends (false);
    ///     defer expensive writes until the drag ends.
    public init(
        title: String,
        value: String,
        binding: Binding<V>,
        range: ClosedRange<V>,
        step: V.Stride = 1,
        onEditingChanged: ((Bool) -> Void)? = nil
    ) {
        self.title = title
        self.value = value
        self._binding = binding
        self.range = range
        self.step = step
        self.onEditingChanged = onEditingChanged
    }

    @Environment(\.settingsNativeForm) private var nativeForm

    public var body: some View {
        if nativeForm {
            nativeRow
        } else {
            legacyRow
        }
    }

    /// The bridge between this row's generic value and the `Double` the
    /// slider controls speak. Snaps to the step on the way in, so a stepped
    /// row stays stepped without the slider drawing a tick mark per step.
    private var doubleBinding: Binding<Double> {
        Binding<Double>(
            get: { Double(binding) },
            set: { binding = V(snapped($0)) }
        )
    }

    private func snapped(_ raw: Double) -> Double {
        let lower = Double(range.lowerBound)
        let upper = Double(range.upperBound)
        let clamped = min(max(raw, lower), upper)
        let stepDouble = Double(step)
        guard stepDouble > 0 else { return clamped }
        let stepped = ((clamped - lower) / stepDouble).rounded() * stepDouble + lower
        return min(max(stepped, lower), upper)
    }

    /// The Form's own slider row: the title in the label column, the
    /// SwiftUI `Slider` (it is System Settings' slider) and the click-to-type
    /// pill on the trailing side. The step is applied by snapping the bound
    /// value rather than passed to the slider, because `Slider(step:)` draws
    /// a tick mark under the track for every step and nothing in Droppy's
    /// settings has ticks; a `step` of 0 means continuous. The drag's
    /// begin/end still reach `onEditingChanged`, and the arrow keys and the
    /// pill keep their haptics. The legacy row below is this row with the
    /// Form's padding paid by hand.
    private var nativeRow: some View {
        LabeledContent {
            HStack(spacing: 10) {
                Slider(
                    value: doubleBinding,
                    in: Double(range.lowerBound)...Double(range.upperBound),
                    onEditingChanged: { editing in
                        onEditingChanged?(editing)
                    }
                )
                .labelsHidden()
                SettingsEditableNumericPill(
                    displayText: value,
                    value: $binding,
                    range: range,
                    step: step
                )
            }
        } label: {
            Text(title)
        }
        .settingsSliderArrowKeys(value: $binding, range: range, step: step)
    }

    /// The native slider row with the Form's row padding paid by hand: one
    /// line, the title in the label column, SwiftUI's `Slider` (it is System
    /// Settings' slider) and the click-to-type pill on the trailing side.
    ///
    /// Until 1.9.0 this was a two-line row (title and pill above, the slider
    /// below, on Droppy's hosted `NSSlider`). The Form puts a slider on one
    /// line beside its title, so a legacy pane's slider rows were the
    /// tallest give-away on the Form page. The columns are
    /// `SettingsFormRowColumns` for the same reason `DropletControlRow`'s
    /// are: the slider takes the Form's 55% control column, which is what
    /// makes it line up with a native slider row above or below it.
    private var legacyRow: some View {
        SettingsFormRowColumns {
            Text(title)
                .font(.body)
                .foregroundStyle(.primary)
            HStack(spacing: 10) {
                Slider(
                    value: doubleBinding,
                    in: Double(range.lowerBound)...Double(range.upperBound),
                    onEditingChanged: { editing in
                        onEditingChanged?(editing)
                    }
                )
                .labelsHidden()
                SettingsEditableNumericPill(
                    displayText: value,
                    value: $binding,
                    range: range,
                    step: step
                )
            }
        }
        .padding(.horizontal, DroppySettingsLayoutMetrics.rowPadding)
        .padding(.vertical, DroppySettingsLayoutMetrics.rowVerticalPadding)
        .settingsSliderArrowKeys(value: $binding, range: range, step: step)
    }
}

/// Compact nested toggle row for stacked rules and reorder lists.
public struct DropletMiniToggleRow<Leading: View>: View {
    @Binding private var isOn: Bool
    private let leading: Leading

    /// Creates a mini toggle row from its leading content and binding.
    public init(isOn: Binding<Bool>, @ViewBuilder leading: () -> Leading) {
        self._isOn = isOn
        self.leading = leading()
    }

    public var body: some View {
        HStack(spacing: 10) {
            leading

            Spacer()

            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .settingsRowSwitchSize()
        }
        .modifier(NativeSettingsGroup())
    }
}

/// Title and info tip above a picker, inset evenly inside the native card.
/// The shared picker renders independent capsules with a small gap.
public struct DropletGroupedPickerRow<PickerContent: View>: View {
    private let title: String
    private let icon: String?
    private let iconColor: Color?
    private let subtitle: String
    private let picker: PickerContent

    /// Creates a grouped picker row.
    public init(
        title: String,
        icon: String? = nil,
        iconColor: Color? = nil,
        subtitle: String = "",
        @ViewBuilder picker: () -> PickerContent
    ) {
        self.title = title
        self.icon = icon
        self.iconColor = iconColor
        self.subtitle = subtitle
        self.picker = picker()
    }

    private var resolvedInfoTip: String? {
        let trimmed = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    @Environment(\.settingsNativeForm) private var nativeForm

    public var body: some View {
        // One line, like every other row: title on the left, the native
        // pop-up on the right, same padding and height as a toggle row.
        if nativeForm, settingsAccessoryConsumesRowLabel(PickerContent.self) {
            // The kit's own pop-up takes the row label and becomes a
            // top-level Picker, which the Form lays out as its pop-up row
            // with the pop-up hugging the trailing edge. Inside a
            // `LabeledContent` the Form gave it a 55% column instead and it
            // drew its face centred in it, so no two pickers in a card had
            // their chevrons in line. Mirror of the host's row.
            picker
                .environment(
                    \.settingsPickerRowLabel,
                    AnyView(settingsRowLabel(title: title, infoTip: resolvedInfoTip))
                )
        } else {
            // Whatever the droplet passed is a picker by this row's
            // contract, so it hugs its content and sits on the trailing
            // edge in either mode.
            DropletControlRow(title: title, icon: icon, iconColor: iconColor, infoTip: resolvedInfoTip) {
                picker
                    .labelsHidden()
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }
}

private struct NativeSettingsGroup: ViewModifier {
    func body(content: Content) -> some View {
        GroupBox {
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .groupBoxStyle(.automatic)
    }
}
