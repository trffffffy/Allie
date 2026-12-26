//
//  SettingsChrome.swift
//  DroppyKit
//
//  Grouped-corner primitives, layout metrics, and the info tip: the shared
//  chrome every settings row builds on.
//

import AppKit
import SwiftUI

/// Shared metric constants for settings rows.
public enum DroppySettingsControlMetrics {
    /// Height of compact trailing controls (pills, small buttons) in settings
    /// rows. This is the "Record shortcut" pill height; every inline trailing
    /// control matches it so rows line up across pages.
    public static let compactTrailingControlHeight: CGFloat = 24
}

/// Shared layout metrics for settings rows and cards.
///
/// Every number here is measured against the grouped `Form` System Settings
/// is built from, and Droppy's own Settings pages are that Form now. A
/// one-line row is 36.5pt tall, separated from the next by a 1pt line; text,
/// separators and controls sit 10pt in from the card edge; the card itself
/// is 20pt in from the page edge and draws no border. The legacy card and
/// rows (a pane built before ``DropletSettingsPane`` existed) draw exactly
/// these numbers, so a droplet compiled against an older kit renders the
/// same page as one written the 1.9.0 way. Jordy, on such a droplet's page:
/// "doesn't have the new native style at all? fix that 100%."
///
/// The values changed in 1.9.0 (row 38pt on a 6pt inner padding, 11pt text
/// column paid half by a group box). A droplet that composed its own rows
/// from these constants gets the Form's geometry for free through the
/// resilient framework.
public enum DroppySettingsLayoutMetrics {
    /// Horizontal inner padding of a settings row: the Form's 10pt text and
    /// control column.
    public static let rowPadding: CGFloat = DroppySpacing.smd
    /// Vertical inner padding of a settings row. One point less than the
    /// column: the Form's row is 36.5pt with a switch or a line of text in
    /// it and 39pt with a 21pt value pill, which is 9pt above and below a
    /// content floor of 18.5pt, not 10pt around 16.5.
    public static let rowVerticalPadding: CGFloat = 9
    /// Minimum content height of a one-line row; with the vertical padding
    /// on both sides it is the Form's 36.5pt row.
    public static let rowMinHeight: CGFloat = 18.5
    /// Vertical spacing between a stacked row's title and its content.
    public static let stackedRowSpacing: CGFloat = DroppySpacing.sm
    /// Spacing between a row's label block and its trailing control.
    public static let controlSpacing: CGFloat = 16
    /// Spacing between picker tiles.
    public static let pickerTileSpacing: CGFloat = DroppySpacing.sm
    /// Horizontal inset of in-card dividers: the row text column, on both
    /// sides, like the Form's separators.
    public static let dividerLeadingInset: CGFloat = rowPadding
    /// Content inset the card adds inside its edge. Zero: the Form's card is
    /// a flat fill with no border and no inner margin, and the rows pay the
    /// whole column themselves. Was 5 while the card was a group box.
    public static let cardContentInset: CGFloat = 0
    /// Leading inset of a section header, on the row text column of the
    /// card beneath it.
    public static let sectionHeaderLeadingInset: CGFloat = cardContentInset + rowPadding
    /// Vertical gap between a section header and the card under it: the
    /// Form's, measured from the header's line box to the card's top edge.
    public static let sectionHeaderSpacing: CGFloat = DroppySpacing.smd
    /// Vertical gap between two cards in one pane, and between a card and
    /// the next section's header: what the Form leaves between sections.
    public static let sectionSpacing: CGFloat = 30
    /// Corner radius of a card. Circular, not continuous: the Form's corner
    /// profile matches an 11pt circle to the half pixel at every depth and
    /// a continuous corner of any radius does not.
    public static let cardCornerRadius: CGFloat = 11

    /// Horizontal inset of a full settings PAGE's content column: the cards
    /// themselves, not the rows inside them.
    ///
    /// This is the inset THE HOST applies around every settings page,
    /// droplet detail pages included (the grouped Form's own 20pt side
    /// inset). Under ``SettingsPanePresentation/dropletDetail`` the host has
    /// already paid it, so a pane must NOT add it again: a pane that
    /// self-applies a page inset renders its cards narrower than every
    /// native page beside it. Apply it yourself only when you own the whole
    /// page, which is the harness and standalone-tool case.
    ///
    /// Was 24 before 0.4.2, which taught exactly that double-inset: the
    /// proof-bundle pane rendered 24pt narrower per side than the built-in
    /// detail pages the same shop shows. 24 is an info-view-local inset, not
    /// a page inset; the Store preserves it rather than applying a negative
    /// counter-inset that can push narrow three-column content out of bounds.
    /// Was 16 until the host moved to the grouped Form, whose inset is 20.
    public static let pageHorizontalInset: CGFloat = 20

    /// Vertical inset of a full settings page's content column. The host's
    /// own value (the grouped Form's top inset); see ``pageHorizontalInset``
    /// for who pays it.
    public static let pageVerticalInset: CGFloat = 20

    /// Widest a full settings page's content column grows on a wide window
    /// (DroppyKit 0.4.1).
    ///
    /// A CEILING, not a width. Droppy resolves the actual column from the
    /// live window (base width minus sidebar, floor 380) and only reaches
    /// this cap when the user widens the window, so a pane must fill the
    /// width the host proposes (`preferredContentWidth`, or the proposed
    /// layout width) rather than framing itself at a flat 900. Clamp to this
    /// value only when you own the whole page (the harness case), the same
    /// rule as ``pageHorizontalInset``.
    public static let pageContentReadableMaxWidth: CGFloat = 900
}

private struct DroppySettingsCompactControlHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = DroppySettingsControlMetrics.compactTrailingControlHeight
}

/// The nil-outside-a-card twin of the public key. Droppy's own environment
/// value is optional: `nil` means "not inside a settings card", and the
/// host's controls size intrinsically there (8pt vertical padding) instead of
/// snapping to the 24pt row metric. The public SDK key shipped non-optional
/// in 0.4.0 and cannot change type, so the kit's own components read this
/// internal twin to reproduce the host's two-mode sizing exactly.
private struct DroppySettingsCompactControlActiveHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

public extension EnvironmentValues {
    /// Height every inline trailing control in a settings row adopts, so rows
    /// line up vertically across pages. ``DropletSettingsCard`` publishes it,
    /// matching Droppy's own card.
    var droppySettingsCompactControlHeight: CGFloat {
        get { self[DroppySettingsCompactControlHeightKey.self] }
        set { self[DroppySettingsCompactControlHeightKey.self] = newValue }
    }
}

extension EnvironmentValues {
    /// Non-nil only inside a settings card. Mirrors the host's optional
    /// environment value so kit controls can tell "in a settings row, snap to
    /// the compact metric" apart from "elsewhere, size intrinsically".
    var droppySettingsCompactControlActiveHeight: CGFloat? {
        get { self[DroppySettingsCompactControlActiveHeightKey.self] }
        set { self[DroppySettingsCompactControlActiveHeightKey.self] = newValue }
    }
}

public extension View {
    /// Publishes the compact trailing-control height to descendant rows.
    func droppySettingsCompactControls(
        height: CGFloat = DroppySettingsControlMetrics.compactTrailingControlHeight
    ) -> some View {
        environment(\.droppySettingsCompactControlHeight, height)
            .environment(\.droppySettingsCompactControlActiveHeight, height)
    }
}

// MARK: - Native form mode

/// True inside a ``DropletSettingsPane``, where the host mounts the pane in
/// its grouped `Form`. Mirror of the host's own `settingsNativeForm` value.
///
/// Internal on purpose: the keys are per type, so the host's flag and this
/// one never see each other, and a droplet cannot set it by hand. What sets
/// it is the pane root, and what honours it is every primitive in this kit:
/// under the flag they render the Form's own constructs (a `Section`, a
/// top-level `Toggle`, a `LabeledContent`) and draw no chrome of their own;
/// without it they render exactly what they rendered before, so an already
/// compiled droplet's page is pixel-unchanged.
private struct SettingsNativeFormKey: EnvironmentKey {
    static let defaultValue = false
}

/// True for the content of a ``DropletSettingsSection`` in native mode: the
/// section has already opened the Form section, so a card inside it joins
/// that section instead of opening a second one.
private struct SettingsSectionOwnsCardKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the settings primitives render as native grouped-Form rows.
    var settingsNativeForm: Bool {
        get { self[SettingsNativeFormKey.self] }
        set { self[SettingsNativeFormKey.self] = newValue }
    }

    /// Whether an enclosing section already owns the Form section a card
    /// would otherwise open.
    var settingsSectionOwnsCard: Bool {
        get { self[SettingsSectionOwnsCardKey.self] }
        set { self[SettingsSectionOwnsCardKey.self] = newValue }
    }

    /// The row label a picker row hands to the picker it hosts in native
    /// mode, so the picker can be a TOP-LEVEL `Picker` with that label: the
    /// only shape the grouped Form lays out as a pop-up row, the label
    /// leading and the pop-up hugging the trailing edge. The same picker
    /// inside a `LabeledContent` is a flexible control there, and the Form
    /// gives it a 55% column in which the pop-up draws its title and
    /// chevrons centred, so the chevrons of a card's pickers never lined up
    /// (Thump's Actions card, 2026-09-24). Set only for a picker type that
    /// declares ``SettingsPickerRowLabelConsuming``, so a picker that cannot
    /// take a label never loses its title. Mirror of the host's key.
    var settingsPickerRowLabel: AnyView? {
        get { self[SettingsPickerRowLabelKey.self] }
        set { self[SettingsPickerRowLabelKey.self] = newValue }
    }
}

private struct SettingsPickerRowLabelKey: EnvironmentKey {
    // `AnyView` is not Sendable; a `nil` default holds nothing to share.
    nonisolated(unsafe) static let defaultValue: AnyView? = nil
}

/// A picker that renders ``EnvironmentValues/settingsPickerRowLabel`` as its
/// own label when the environment carries one. Mirror of the host's protocol.
protocol SettingsPickerRowLabelConsuming {}

/// Whether a row's accessory type declares ``SettingsPickerRowLabelConsuming``.
/// `as?` on the metatype: a bare `is (any P).Type` on a generic metatype is
/// false at runtime for a conforming type.
func settingsAccessoryConsumesRowLabel<Accessory>(_ type: Accessory.Type) -> Bool {
    type as? any SettingsPickerRowLabelConsuming.Type != nil
}

/// Whether a row's accessory is a SwiftUI `Picker` the droplet built itself,
/// under any number of modifiers (`.labelsHidden()`, `.pickerStyle(_:)`,
/// `.frame`…). Such a picker cannot take the row's label, and left to itself
/// it fills whatever width the row offers and centres its face in it, so it
/// is made to hug its content instead (``SettingsHugsIntrinsicWidth``),
/// which is what puts it on the trailing edge like every System Settings
/// pop-up. Read from the type's name because `Picker` has no protocol to
/// test for; a picker wrapped in the droplet's own view type is not seen,
/// and keeps the row's ordinary layout.
func settingsAccessoryIsPicker<Accessory>(_ type: Accessory.Type) -> Bool {
    var name = String(reflecting: type)
    let wrapper = "SwiftUI.ModifiedContent<"
    while name.hasPrefix(wrapper) {
        name.removeFirst(wrapper.count)
    }
    return name.hasPrefix("SwiftUI.Picker<")
}

/// Sizes a control to its own width when `enabled`, so a row places it on
/// the trailing edge instead of stretching it.
struct SettingsHugsIntrinsicWidth: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.fixedSize(horizontal: true, vertical: false)
        } else {
            content
        }
    }
}

/// The colours the grouped Form draws its card with, for the legacy card to
/// draw the same card by hand.
///
/// Both were measured off the Form on this SDK, in both appearances, against
/// every system colour that could plausibly be the source (probe
/// `legacy-host`, 2026-09-21):
///
/// - The card is an 8/255 wash of the ink over the page: (37,37,37) on the
///   dark page's (30,30,30), (247,247,247) on the light page's white.
///   `quaternarySystemFill`, the nearest system colour, is 7/255 and lands
///   one unit off in both schemes, so the wash is spelled out.
/// - The separator between rows is `tertiarySystemFill`: 4.7% of the ink,
///   which on the card is exactly the (47,47,47) and (235,235,235) the Form
///   draws. `separatorColor` (10%) is twice too strong, and it is what a
///   `Divider()` uses.
enum SettingsFormChrome {
    /// The card fill.
    static let cardFill = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return NSColor(white: isDark ? 1 : 0, alpha: 8.0 / 255.0)
    })

    /// The 1pt line between two rows.
    static let rowSeparator = Color(nsColor: .tertiarySystemFill)
}

/// The two columns of a grouped Form's labelled row, for the legacy rows to
/// lay out by hand: the label leading, the control trailing.
///
/// Why a `Layout` and not `LabeledContent` or an `HStack`: the host mounts a
/// legacy pane in a Form section header, and a `LabeledContent` there gets
/// the automatic style (label and control hugged together), not the Form's
/// row style. An `HStack` with a spacer puts a fixed control where the Form
/// puts it but hands a flexible one (a slider, a text field) every point the
/// label leaves, where the Form gives it a 55% column and wraps the label in
/// the other 45% (probe `legacy-host/sliders`, at 480, 715 and 1000pt: the
/// control column is 55% of the row's inner width at every one).
///
/// So: a control that fills what it is offered gets the 55% column and the
/// label wraps in the rest; a control that hugs its size sits at the trailing
/// edge and the label may run up to it. Either way the control is centred on
/// the label's first line, which is where the Form puts a switch beside a
/// title that wrapped.
struct SettingsFormRowColumns: Layout {
    static let controlFraction: CGFloat = 0.55

    private func measure(width: CGFloat, subviews: Subviews) -> (label: CGSize, control: CGSize, labelWidth: CGFloat) {
        let spacing = DroppySettingsLayoutMetrics.controlSpacing
        let controlColumn = (width * Self.controlFraction).rounded(.down)
        let control = subviews[1].sizeThatFits(ProposedViewSize(width: controlColumn, height: nil))
        let fills = control.width >= controlColumn - 0.5
        let labelWidth = max(0, width - spacing - (fills ? controlColumn : control.width))
        let label = subviews[0].sizeThatFits(ProposedViewSize(width: labelWidth, height: nil))
        return (label, control, labelWidth)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        guard let width = proposal.width, width.isFinite else {
            let label = subviews[0].sizeThatFits(.unspecified)
            let control = subviews[1].sizeThatFits(.unspecified)
            return CGSize(
                width: label.width + DroppySettingsLayoutMetrics.controlSpacing + control.width,
                height: max(label.height, control.height)
            )
        }
        let measured = measure(width: width, subviews: subviews)
        // The row's content floor is the layout's own, not a `.frame` on
        // top of it: a frame centres a shorter layout on the quarter point
        // and rounds up, half a point below where the Form draws the child.
        return CGSize(
            width: width,
            height: max(DroppySettingsLayoutMetrics.rowMinHeight, measured.label.height, measured.control.height)
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let measured = measure(width: bounds.width, subviews: subviews)
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: Self.centred(measured.label.height, in: bounds.minY, height: bounds.height)),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: measured.labelWidth, height: measured.label.height)
        )
        let firstLine = DroppySettingsLayoutMetrics.rowMinHeight
        let wraps = measured.label.height > firstLine + 1
        let controlTop = Self.centred(
            measured.control.height,
            in: bounds.minY,
            height: wraps ? firstLine : bounds.height
        )
        subviews[1].place(
            at: CGPoint(x: bounds.maxX, y: controlTop),
            anchor: .topTrailing,
            proposal: ProposedViewSize(width: measured.control.width, height: measured.control.height)
        )
    }

    /// The top of a child centred in a band, snapped down to the half point
    /// the way the Form places its rows' children: a 16pt switch in the
    /// 18.5pt floor sits 1pt down, not 1.25 rounded up to 1.5.
    private static func centred(_ height: CGFloat, in top: CGFloat, height band: CGFloat) -> CGFloat {
        top + (((band - height) / 2) * 2).rounded(.down) / 2
    }
}

/// The label of one native settings row: the title and the optional info
/// tip, in the spacing every row shares. Used inside a `Toggle`, a
/// `LabeledContent` and a stacked row alike, so the title column of a card
/// reads as one column whichever row types it mixes. Mirror of the host's
/// `settingsRowLabel`.
///
/// No symbol in front of the title: Droppy's Settings puts no glyph in front
/// of a row, on any page (2026-11-15). A row's public `icon:` is still
/// accepted, so droplets built against it keep compiling, and is not drawn.
///
/// The legacy rows use it too, so a legacy card's title column is the native
/// one to the point.
struct SettingsRowLabel: View {
    let title: String
    let infoTip: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            if let infoTip {
                SettingsInfoTip(infoTip)
            }
        }
    }
}

/// Builds the native row label. `infoTip` is trimmed; blank means none.
@MainActor
func settingsRowLabel(
    title: String,
    infoTip: String? = nil
) -> some View {
    let trimmed = infoTip?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return SettingsRowLabel(
        title: title,
        infoTip: trimmed.isEmpty ? nil : trimmed
    )
}

/// Describes which corners of a cell round when composing grouped rows, where
/// outer corners follow the parent card's curvature and inner edges stay flat.
public struct GroupedCorners: OptionSet, Sendable {
    /// Raw option bits.
    public let rawValue: UInt8

    /// Creates an option set from raw bits.
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    /// Top leading corner.
    public static let topLeading = GroupedCorners(rawValue: 1 << 0)
    /// Top trailing corner.
    public static let topTrailing = GroupedCorners(rawValue: 1 << 1)
    /// Bottom leading corner.
    public static let bottomLeading = GroupedCorners(rawValue: 1 << 2)
    /// Bottom trailing corner.
    public static let bottomTrailing = GroupedCorners(rawValue: 1 << 3)

    /// No rounded corners.
    public static let none: GroupedCorners = []
    /// All four corners.
    public static let all: GroupedCorners = [.topLeading, .topTrailing, .bottomLeading, .bottomTrailing]
    /// Both top corners.
    public static let top: GroupedCorners = [.topLeading, .topTrailing]
    /// Both bottom corners.
    public static let bottom: GroupedCorners = [.bottomLeading, .bottomTrailing]
}

public extension UnevenRoundedRectangle {
    /// Rounds only the corners described by `corners` at `radius`; all other
    /// corners are zero.
    init(corners: GroupedCorners, radius: CGFloat, style: RoundedCornerStyle = .continuous) {
        self.init(
            topLeadingRadius: corners.contains(.topLeading) ? radius : 0,
            bottomLeadingRadius: corners.contains(.bottomLeading) ? radius : 0,
            bottomTrailingRadius: corners.contains(.bottomTrailing) ? radius : 0,
            topTrailingRadius: corners.contains(.topTrailing) ? radius : 0,
            style: style
        )
    }
}

/// Vertical position of a grouped row within its parent ``DropletSettingsCard``.
/// Determines which outer corners adopt the card's radius.
///
/// API contract carried over from Droppy's own settings rules: pass the
/// position that reflects where the row actually sits. A picker with a
/// divider and another row below it must be `.middle`, otherwise its selected
/// segment renders rounded corners against a straight divider.
public enum SettingsGroupPosition: Sendable {
    /// The single row in the card; rounds all four outer corners.
    case only
    /// The first row; rounds the top corners only.
    case top
    /// The last row; rounds the bottom corners only.
    case bottom
    /// Rows above and below; no rounded outer corners.
    case middle

    /// The outer corners this position rounds.
    public var outerCorners: GroupedCorners {
        switch self {
        case .only: return .all
        case .top: return .top
        case .bottom: return .bottom
        case .middle: return .none
        }
    }
}

/// Lightweight info button that shows a text popover on hover. Replaces
/// inline subtitle paragraphs throughout settings.
public struct SettingsInfoTip: View {
    private let text: String
    @State private var showPopover = false
    @State private var isHovered = false

    /// Creates a tip with its popover text.
    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Image(systemName: isHovered ? "info.circle.fill" : "info.circle")
            // A line at rest, filled on hover, whatever variant the host sets.
            .environment(\.symbolVariants, isHovered ? .fill : .none)
            .contentTransition(.opacity)
            .font(.system(size: 12))
            .foregroundStyle(isHovered ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
            .onTapGesture { showPopover.toggle() }
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.2)) { isHovered = hovering }
                showPopover = hovering
            }
            .popover(isPresented: $showPopover, arrowEdge: .trailing) {
                Text(text)
                    .font(.caption)
                    .frame(width: 260, alignment: .leading)
                    .padding(DroppySpacing.md)
            }
    }
}

/// Single source of truth for the section headers that sit above settings
/// cards. Sentence case only. Drawn like a grouped Form's section header:
/// bold, primary ink, on the row text column of the card beneath it.
///
/// Inside a ``DropletSettingsPane`` put it in the header of a
/// ``DropletSettingsSection``; there it is the plain `Text` a grouped Form
/// styles itself (13pt semibold, on the row column), with no font and no
/// inset of its own. Outside one it draws that same header by hand.
@MainActor
public func settingsSectionHeader(_ title: LocalizedStringKey) -> some View {
    SettingsSectionHeaderText(title: title)
}

/// The header text behind ``settingsSectionHeader(_:)``: the Form's own
/// header when native, the hand-drawn one otherwise. A view rather than a
/// modifier chain because the choice reads the environment.
///
/// The hand-drawn one is the Form's header to the point: `.headline` is the
/// 13pt semibold the Form sets, primary ink, 10pt in so it sits on the row
/// text column of the card below (the card has no inner margin any more, so
/// the header pays the whole column).
struct SettingsSectionHeaderText: View {
    let title: LocalizedStringKey

    @Environment(\.settingsNativeForm) private var nativeForm

    var body: some View {
        if nativeForm {
            Text(title)
        } else {
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
                .padding(.leading, DroppySettingsLayoutMetrics.sectionHeaderLeadingInset)
        }
    }
}
