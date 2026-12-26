//
//  DroppyButtonStyles.swift
//  DroppyKit
//
//  The button styles droplet UI needs: the accent pill for a primary action,
//  the quiet pill for everything else, and the circular icon button. All
//  three are Droppy's one control, Liquid Glass (`DroppyGlassControl`), with
//  the app's own sizing: the same disc the File Tray puts on an item and the
//  shelf's floating close chip, the same pill every regular button in
//  Settings is. No outlines, no gradients, no white slab.
//
//  Every constant below is copied from Droppy's own button family
//  (Droppy/UI/DesignSystem/DroppyButtonStyle.swift). Before 1.4.0 this file drew
//  the flat washes those buttons wore until 2026-09-07; Droppy moved every
//  regular button to the glass control that day, and a droplet's buttons
//  followed here, so a droplet's controls never sit flat beside glass ones.
//
//  The flat family at the end of the file (1.21.0; its sizes, the choice
//  pill, the stretched pill and the menu disc 1.22.0) is the one a widget's
//  controls use: Pomodoro and Stay Awake's deliberate iOS wash, copied from
//  Droppy/Extensions/Pomodoro/PomodoroNotchView.swift. Since 2026-10-03 every
//  control a widget draws on the shelf is that wash; the glass styles above
//  stay for existing droplets and for controls floating over content outside
//  a widget.
//

import AppKit
import SwiftUI

/// Size variants of the Droppy button family.
public enum DroppyButtonSize: Sendable {
    /// Compact, for inline row controls and inside a widget. Inside a
    /// settings card the height snaps to the compact trailing-control metric;
    /// elsewhere it sizes by padding, exactly like the host's small pill.
    case small
    /// Standard size.
    case medium
    /// Prominent actions.
    case large

    /// Host font sizes: 12/13/15 (Droppy/DroppyButtonStyle.swift).
    var fontSize: CGFloat {
        switch self {
        case .small: return 12
        case .medium: return 13
        case .large: return 15
        }
    }

    /// Host horizontal padding: 12/16/20.
    var horizontalPadding: CGFloat {
        switch self {
        case .small: return 12
        case .medium: return 16
        case .large: return 20
        }
    }

    /// Host vertical padding: 8/10/12. Small inside a settings card drops to
    /// 4 with the 24pt minimum height instead.
    var verticalPadding: CGFloat {
        switch self {
        case .small: return 8
        case .medium: return 10
        case .large: return 12
        }
    }
}

/// The pill silhouette the host's button family uses:
/// `RoundedRectangle(cornerRadius: 999, style: .continuous)`, which reads as
/// a capsule at control sizes while staying a single shape type.
private func droppyButtonPillShape() -> AnyShape {
    AnyShape(RoundedRectangle(cornerRadius: DroppyRadius.full, style: .continuous))
}

// MARK: - Accent pill

/// The accent pill for a primary action: Liquid Glass with the accent washed
/// over it (0.18 at rest, 0.24 under the pointer, 0.30 pressed) and the
/// adaptive label ink, exactly the host's `DroppyAccentButtonStyle`. When the
/// colour IS the highlight the user picked in Settings, Theming, the wash is
/// dropped and the pill is the neutral control, so a pale accent never
/// carries an invisible wash.
public struct DroppyAccentButtonStyle: ButtonStyle {
    private let color: Color
    private let size: DroppyButtonSize

    /// Creates the style.
    /// - Parameters:
    ///   - color: The accent washed over the glass, defaults to the accent token.
    ///   - size: Button size.
    public init(color: Color = AdaptiveColors.selectionBlueAuto, size: DroppyButtonSize = .medium) {
        self.color = color
        self.size = size
    }

    public func makeBody(configuration: Configuration) -> some View {
        DroppyAccentButtonContent(configuration: configuration, color: color, size: size)
    }
}

private struct DroppyAccentButtonContent: View {
    let configuration: ButtonStyleConfiguration
    let color: Color
    let size: DroppyButtonSize
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.droppySettingsCompactControlActiveHeight) private var compactControlHeight

    private var usesCompactSettingsSizing: Bool {
        compactControlHeight != nil && size == .small
    }

    /// The accent as the wash over the glass; the neutral control when the
    /// accent is the theme highlight itself.
    private var fill: DroppyGlassControl.Fill {
        DroppyGlassControl.fill(for: color)
    }

    var body: some View {
        let resolvedFill = fill
        configuration.label
            .lineLimit(1)
            .truncationMode(.tail)
            .minimumScaleFactor(0.9)
            .font(.system(size: size.fontSize, weight: .semibold))
            .foregroundStyle(DroppyGlassControl.ink(for: resolvedFill, colorScheme: colorScheme, isEnabled: isEnabled))
            .padding(.horizontal, usesCompactSettingsSizing ? 12 : size.horizontalPadding)
            .padding(.vertical, usesCompactSettingsSizing ? 4 : size.verticalPadding)
            .frame(minHeight: usesCompactSettingsSizing ? compactControlHeight : nil, alignment: .center)
            .droppyGlassControlChrome(
                shape: droppyButtonPillShape(),
                fill: resolvedFill,
                isHovering: isHovering,
                isPressed: configuration.isPressed
            )
            .onHover { isHovering = $0 }
    }
}

// MARK: - Quiet pill

/// The quiet pill for a secondary action: plain Liquid Glass with the adaptive
/// label ink, the host's `DroppyPillButtonStyle`. Inside a shelf widget a
/// labelled action is ``DroppyWashPillButtonStyle`` since 1.21.0; this pill
/// stays for the droplets that already use it and for a control floating
/// over content outside a widget.
public struct DroppyQuietButtonStyle: ButtonStyle {
    private let size: DroppyButtonSize
    private let destructive: Bool

    /// Creates the style.
    public init(size: DroppyButtonSize = .medium) {
        self.size = size
        self.destructive = false
    }

    /// Creates the style for an action that takes something away: the label
    /// is red on the same glass. Never for a close, a clear-the-search or a
    /// reset.
    public init(size: DroppyButtonSize, destructive: Bool) {
        self.size = size
        self.destructive = destructive
    }

    public func makeBody(configuration: Configuration) -> some View {
        DroppyQuietButtonContent(configuration: configuration, size: size, destructive: destructive)
    }
}

private struct DroppyQuietButtonContent: View {
    let configuration: ButtonStyleConfiguration
    let size: DroppyButtonSize
    let destructive: Bool
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.droppySettingsCompactControlActiveHeight) private var compactControlHeight

    private var usesCompactSettingsSizing: Bool {
        compactControlHeight != nil && size == .small
    }

    private var ink: Color {
        guard destructive else { return DroppyGlassControl.neutralInk(isEnabled: isEnabled) }
        return isEnabled ? Color.red.opacity(0.92) : Color.red.opacity(0.5)
    }

    var body: some View {
        configuration.label
            .lineLimit(1)
            .truncationMode(.tail)
            .minimumScaleFactor(0.9)
            .font(.system(size: size.fontSize, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, usesCompactSettingsSizing ? 12 : size.horizontalPadding)
            .padding(.vertical, usesCompactSettingsSizing ? 4 : size.verticalPadding)
            .frame(minHeight: usesCompactSettingsSizing ? compactControlHeight : nil, alignment: .center)
            .droppyGlassControlChrome(
                shape: droppyButtonPillShape(),
                isHovering: isHovering,
                isPressed: configuration.isPressed
            )
            .onHover { isHovering = $0 }
    }
}

// MARK: - Circle

/// The circular icon button for an icon-only action: the Liquid Glass disc
/// the File Tray puts on an item (remove, pin) and the shelf's floating close
/// chip, the host's `DroppyCircleButtonStyle`. 32pt by default; the File Tray
/// uses 20 on an item and the shelf 24 for a control inside a row. A bold
/// glyph at 40% of the diameter, the adaptive ink, the shared hover and
/// press.
///
/// For the 24pt controls inside a live-activity row use
/// ``DroppyLiveActivityControlStyle`` instead: that row is Dynamic Island
/// chrome and its controls are the deliberate iOS wash, not glass. For a
/// control inside a shelf widget use ``DroppyWashCircleButtonStyle``: every
/// control a widget draws is the wash since 1.21.0, and this disc stays for
/// the droplets that already use it and for a control floating over content
/// outside a widget.
public struct DroppyCircleButtonStyle: ButtonStyle {
    private let size: CGFloat
    private let destructive: Bool
    private let tint: Color?
    private let solidFill: Color?
    private let foregroundColorOverride: Color?

    /// Creates the style.
    /// - Parameter size: Diameter in points. The host's default is 32.
    public init(size: CGFloat = 32) {
        self.size = size
        self.destructive = false
        self.tint = nil
        self.solidFill = nil
        self.foregroundColorOverride = nil
    }

    /// Creates the style with a tinted or destructive optical/glass disc.
    /// - Parameters:
    ///   - size: Diameter in points. Defaults to 32.
    ///   - tint: Optional translucent tint washed over the disc.
    ///   - destructive: A delete, remove or forget: red ink on a red-tinted
    ///     disc when `tint` is nil. Never for a close or a reset.
    public init(size: CGFloat = 32, tint: Color?, destructive: Bool = false) {
        self.size = size
        self.destructive = destructive
        self.tint = tint
        self.solidFill = nil
        self.foregroundColorOverride = nil
    }

    /// Creates a destructive or neutral disc at the given diameter.
    /// - Parameters:
    ///   - size: Diameter in points. Defaults to 32.
    ///   - destructive: A delete, remove or forget: red ink on a red-tinted
    ///     disc. Never for a close or a reset.
    public init(size: CGFloat = 32, destructive: Bool) {
        self.size = size
        self.destructive = destructive
        self.tint = nil
        self.solidFill = nil
        self.foregroundColorOverride = nil
    }

    /// Creates the style with the host's other arms.
    /// - Parameters:
    ///   - size: Diameter in points.
    ///   - destructive: A delete, remove or forget: the glyph is red on a
    ///     quiet red-tinted disc, so the one control on a row that takes
    ///     something away reads as such. Never for a close or a reset.
    ///   - solidFill: When set, the disc is this exact opaque colour instead
    ///     of glass (a classic black puck, a success flash) and the glyph takes
    ///     contrast ink.
    ///   - foregroundColorOverride: The glyph colour, when the label must not
    ///     take the ink the fill chooses (the File Tray's orange pin).
    public init(size: CGFloat, destructive: Bool, solidFill: Color?, foregroundColorOverride: Color?) {
        self.size = size
        self.destructive = destructive
        self.tint = nil
        self.solidFill = solidFill
        self.foregroundColorOverride = foregroundColorOverride
    }

    public func makeBody(configuration: Configuration) -> some View {
        DroppyCircleButtonContent(
            configuration: configuration,
            size: size,
            destructive: destructive,
            tint: tint,
            solidFill: solidFill,
            foregroundColorOverride: foregroundColorOverride
        )
    }
}

private struct DroppyCircleButtonContent: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    let destructive: Bool
    let tint: Color?
    let solidFill: Color?
    let foregroundColorOverride: Color?
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    private var fill: DroppyGlassControl.Fill {
        if let solidFill { return .solid(solidFill) }
        if let tint { return .tinted(tint) }
        if destructive { return .tinted(.red) }
        return .veil
    }

    private var ink: Color {
        if let override = foregroundColorOverride {
            return isEnabled ? override : override.opacity(0.65)
        }
        return DroppyGlassControl.ink(for: fill, colorScheme: colorScheme, isEnabled: isEnabled)
    }

    var body: some View {
        configuration.label
            .font(.system(size: size * 0.4, weight: .bold))
            .foregroundStyle(ink)
            .frame(width: size, height: size)
            .droppyGlassControlChrome(
                shape: AnyShape(Circle()),
                fill: fill,
                isHovering: isHovering,
                isPressed: configuration.isPressed
            )
            .onHover { isHovering = $0 }
    }
}

// MARK: - Timer wash (1.21.0; sizes, choice pill, stretched pill, menu disc 1.22.0)

/// The wash sizes, by where the control sits: Droppy's own `ShelfWashSize`.
///
/// Every number is the one Pomodoro and Stay Awake draw at, and the one every
/// built-in widget's controls take since 2026-10-03. Read them instead of
/// writing 34, 28 or 24 in a droplet: ``ShelfWidgetContext/headerWashControlSize``
/// is the header row's (1.29.0), ``ShelfWidgetContext/washControlSize`` the
/// body's and the last row's, for the mount in hand.
///
/// Added in 1.22.0; a droplet that uses it declares `minAPI` 1.22.0.
public enum DroppyWashSize {
    /// Alone on the shelf: Pomodoro's discs and its Start Timer pill, a
    /// control in the widget's body or its last row. Never a header row's
    /// control, which is ``header`` alone on the shelf too.
    public static let solo: CGFloat = 34
    /// Beside another widget: Pomodoro's paired discs. Also the height of a
    /// grouped card's last row of controls, so control rows on either side
    /// of a divider share their centre line.
    public static let paired: CGFloat = 28
    /// In the row wrapped beside the camera
    /// (``ShelfWidgetContext/notchWrap``): Stay Awake's wrapped mode control.
    /// Two of them and their gap fit the narrowest band Droppy's own widgets
    /// wrap into.
    public static let wrapped: CGFloat = 28
    /// A small choice, or a control inside a list row: Pomodoro's narrowest
    /// disc and its Focus / Break pill
    /// (``DroppyWashChoiceButtonStyle``).
    public static let row: CGFloat = 24

    /// A control in a widget's header row, wherever the row is: wrapped
    /// beside the camera or the notch, the classic row under a notch or on
    /// an island without a camera, alone on the shelf or beside another
    /// widget (1.29.0). It is ``wrapped``, Stay Awake's 28pt, so a header's
    /// buttons are the same size on every Mac; the classic row alone on the
    /// shelf stays 34pt tall (``DroppyWidgetMetrics/headerHeight``) with its
    /// controls centred in it. Only a row so full the card is narrower than
    /// ``DroppyWidgetMetrics/tightCardWidth`` takes ``row``
    /// (``DroppyWidgetMetrics/headerControlSize``).
    ///
    /// Compiled into the droplet over the 1.22.0 ``wrapped``, so it reads the
    /// host's number and needs no newer host than ``DroppyWashSize`` itself.
    @_alwaysEmitIntoClient
    public static var header: CGFloat { wrapped }

    /// Between two options of a choice: Pomodoro's Focus and Break
    /// (``DroppyWashChoiceButtonStyle/spacing``).
    ///
    /// Available from DroppyKit 1.23.0.
    public static let choiceSpacing: CGFloat = 6

    /// The disc or pill for a widget's own row controls: wrapped beats
    /// paired beats solo, the order Pomodoro resolves them in. For a
    /// control in the body or the last row; a header row's control is
    /// ``header`` wherever the row is.
    public static func control(isWrapped: Bool, isPaired: Bool) -> CGFloat {
        if isWrapped { return wrapped }
        return isPaired ? paired : solo
    }

    /// Pomodoro's glyph for each disc (14.5 at 34, 12.5 at 28, 11 at 24), and
    /// the same proportion past them.
    public static func glyph(forDiameter diameter: CGFloat) -> CGFloat {
        switch diameter {
        case ..<26: return 11
        case ..<31: return 12.5
        case ..<37: return 14.5
        default: return (diameter * 0.43).rounded()
        }
    }
}

public extension ShelfWidgetContext {
    /// The wash size for this mount's body and last-row controls (1.22.0):
    /// 28 while the widget is wrapped beside the camera (``notchWrap``), 28
    /// in a grouped row, 34 alone on the shelf. Pass it as the `diameter` of
    /// a ``DroppyWashCircleButtonStyle`` and the `height` of a
    /// ``DroppyWashPillButtonStyle`` in the widget's body or its last row. A
    /// control in the header row is ``headerWashControlSize`` (1.29.0), the
    /// same size wrapped or not; one inside a list row is
    /// ``DroppyWashSize/row`` wherever the list is.
    var washControlSize: CGFloat {
        DroppyWashSize.control(isWrapped: notchWrap != nil, isPaired: isPaired)
    }

    /// The wash size for a control in the widget's header row (1.29.0): 28
    /// wherever the row is, wrapped beside the camera or the notch, the
    /// classic row under a notch or on an island without a camera, alone or
    /// in a row (``DroppyWashSize/header``); 24 in a row so full the card is
    /// narrower than ``DroppyWidgetMetrics/tightCardWidth``, where
    /// ``ShelfWidgetHeader`` and Droppy's own widgets draw 24 too
    /// (``DroppyWidgetMetrics/headerControlSize``). A header's buttons are
    /// never bigger under a notch than on the island. Centre them in the
    /// classic row; a wrapped row hangs them from its top.
    ///
    /// Compiled into the droplet, so it needs no newer host than
    /// ``washControlSize``.
    @_alwaysEmitIntoClient
    var headerWashControlSize: CGFloat {
        // The narrow tier, decided the way the host decides it
        // (`ShelfWidgetLayout.density(isSplit:cardWidth:)`): in a row and
        // narrower than `DroppyWidgetMetrics.tightCardWidth` (175). The
        // number is written out so this stays compiled into the droplet
        // without importing that 1.23.0 constant; before, a droplet's header
        // drew 28 beside the 24pt header of a built-in in the same row.
        if isPaired, availableSize.width > 0, availableSize.width < 175 {
            return DroppyWashSize.row
        }
        return DroppyWashSize.header
    }
}

/// What a wash control carries: nothing but the white, or a colour.
///
/// The two tones Droppy's own Pomodoro and Stay Awake widgets draw their
/// controls in (`PomodoroNotchView`, `CaffeineNotchView`). Every control in a
/// widget is ``neutral`` except the one action the widget is for, which takes
/// the accent.
public enum DroppyWashTone: Sendable, Equatable {
    /// Every other control: white at 15% under the ink at 70% (stop, the
    /// stopwatch, Import, Set up).
    case neutral
    /// The one action the widget is for, or a mode that is on: the colour
    /// under ink of the same colour (Start Timer, pause and resume). 30% under
    /// a disc and 22% under a pill, Pomodoro's two numbers.
    case accent(Color)
}

/// The circular control of Droppy's timer widgets: a flat wash, a semibold
/// glyph, and the 0.94 press. No glass, no hover, no outline.
///
/// This is the deliberate iOS wash Pomodoro and Stay Awake put on the shelf,
/// beside the notch and in their idle and running rows, and since 1.21.0 it
/// is every control a widget draws for a symbol: one family per widget, never
/// beside a glass disc. ``DroppyCircleButtonStyle`` stays for the droplets
/// that already use it and for a control floating over content outside a
/// widget. Never on a Settings page, which uses native macOS controls, and
/// never in a live activity row (``DroppyLiveActivityControlStyle``).
///
/// The sizes are Pomodoro's (``DroppyWashSize``): 28pt in a header row
/// wherever it is (``ShelfWidgetContext/headerWashControlSize``, 1.29.0);
/// in the body or the last row 34pt alone on the shelf and 28pt beside
/// another widget or wrapped beside the camera
/// (``ShelfWidgetContext/washControlSize``, 1.22.0); 24pt for a small choice
/// or a control inside a list row.
/// The glyph follows the diameter unless you pass one. A `Menu`'s label,
/// which takes no button style, draws the same disc with
/// `droppyWashCircle(diameter:tone:glyphSize:usesAdaptiveForegrounds:)`
/// (1.22.0).
///
/// Added in 1.21.0; a droplet that uses it declares `minAPI` 1.21.0.
public struct DroppyWashCircleButtonStyle: ButtonStyle {
    private let diameter: CGFloat
    private let tone: DroppyWashTone
    private let glyphSize: CGFloat?
    private let usesAdaptiveForegrounds: Bool

    /// Creates the style.
    /// - Parameters:
    ///   - diameter: The disc, in points. 28 in a header row wherever it is;
    ///     in the body 34 alone on the shelf, 28 paired or wrapped beside
    ///     the camera; 24 in a list row.
    ///   - tone: ``DroppyWashTone/neutral`` or the accent.
    ///   - glyphSize: The glyph's point size; `nil` takes Pomodoro's for the
    ///     diameter (14.5 at 34, 12.5 at 28, 11 at 24).
    ///   - usesAdaptiveForegrounds: Pass
    ///     ``ShelfWidgetContext/usesAdaptiveForegrounds``: the white becomes the
    ///     label colour where the host asks for adaptive foregrounds.
    public init(
        diameter: CGFloat = 34,
        tone: DroppyWashTone = .neutral,
        glyphSize: CGFloat? = nil,
        usesAdaptiveForegrounds: Bool = false
    ) {
        self.diameter = diameter
        self.tone = tone
        self.glyphSize = glyphSize
        self.usesAdaptiveForegrounds = usesAdaptiveForegrounds
    }

    /// Pomodoro's glyph for each of its disc sizes, and the same proportion
    /// between them.
    static func glyphSize(forDiameter diameter: CGFloat) -> CGFloat {
        DroppyWashSize.glyph(forDiameter: diameter)
    }

    /// The accent under a disc.
    fileprivate static let accentStrength = 0.3

    public func makeBody(configuration: Configuration) -> some View {
        DroppyWashControl(
            isPressed: configuration.isPressed,
            shape: Circle(),
            tone: tone,
            usesAdaptiveForegrounds: usesAdaptiveForegrounds,
            sized: configuration.label
                .font(.system(size: glyphSize ?? Self.glyphSize(forDiameter: diameter), weight: .semibold))
                .frame(width: diameter, height: diameter)
        )
    }
}

public extension View {
    /// ``DroppyWashCircleButtonStyle``'s disc on a label that cannot take a
    /// button style (1.22.0). For a widget's options use
    /// ``DropletOptionsButton`` (1.30.0), which draws this disc and opens
    /// Droppy's Liquid menu; a SwiftUI `Menu` opens the system's menu, which
    /// the Store no longer takes from a droplet on 1.30.0. On an older host,
    /// a `Menu`'s label, with
    /// `.menuStyle(.button)`, `.buttonStyle(.plain)` and
    /// `.menuIndicator(.hidden)` on the menu. The same disc, ink, glyph and
    /// dimming as the style, drawn by the same body, the way Droppy draws its
    /// own menu discs (`shelfWashCircle`); only the press scale is missing,
    /// since a menu reports no press.
    ///
    /// ```swift
    /// Menu {
    ///     Button("Rename") { rename() }
    ///     Button("Remove", role: .destructive) { remove() }
    /// } label: {
    ///     Image(systemName: "ellipsis")
    ///         .droppyWashCircle(
    ///             diameter: context.washControlSize,
    ///             usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
    ///         )
    /// }
    /// .menuStyle(.button)
    /// .buttonStyle(.plain)
    /// .menuIndicator(.hidden)
    /// .fixedSize()
    /// ```
    ///
    /// Added in 1.22.0; a droplet that uses it declares `minAPI` 1.22.0.
    func droppyWashCircle(
        diameter: CGFloat = 34,
        tone: DroppyWashTone = .neutral,
        glyphSize: CGFloat? = nil,
        usesAdaptiveForegrounds: Bool = false
    ) -> some View {
        DroppyWashControl(
            isPressed: false,
            shape: Circle(),
            tone: tone,
            usesAdaptiveForegrounds: usesAdaptiveForegrounds,
            sized: self
                .font(.system(
                    size: glyphSize ?? DroppyWashSize.glyph(forDiameter: diameter),
                    weight: .semibold
                ))
                .frame(width: diameter, height: diameter)
        )
    }
}

/// The labelled control of Droppy's timer widgets: Pomodoro's Start Timer
/// pill and its Focus and Break pills, optical Liquid Glass under rounded
/// semibold type. Since 1.21.0 every labelled control a widget draws; see
/// ``DroppyWashCircleButtonStyle`` for the family's rules.
///
/// 34pt tall alone on the shelf (15pt type, 16pt sides), like Start Timer;
/// under 30pt (28 beside another widget or beside the camera, 24 for a small
/// choice) it is the phase pill (12pt type, 9pt sides). A two- or three-way
/// switch is not this pill but ``DroppyWashChoiceButtonStyle`` (1.22.0).
///
/// Added in 1.21.0; a droplet that uses it declares `minAPI` 1.21.0.
public struct DroppyWashPillButtonStyle: ButtonStyle {
    private let height: CGFloat
    private let tone: DroppyWashTone
    private let usesAdaptiveForegrounds: Bool
    private let fillsWidth: Bool

    /// Creates the style.
    /// - Parameters:
    ///   - height: The pill, in points. 34 alone on the shelf, 28 paired or
    ///     beside the camera, 24 for a small choice.
    ///   - tone: ``DroppyWashTone/neutral`` or the accent.
    ///   - usesAdaptiveForegrounds: Pass
    ///     ``ShelfWidgetContext/usesAdaptiveForegrounds``.
    public init(height: CGFloat = 34, tone: DroppyWashTone = .neutral, usesAdaptiveForegrounds: Bool = false) {
        self.height = height
        self.tone = tone
        self.usesAdaptiveForegrounds = usesAdaptiveForegrounds
        self.fillsWidth = false
    }

    /// Creates the style, optionally stretched across its row (1.22.0), the
    /// way Stay Awake's Start fills the row it was given beside the camera
    /// and Pomodoro's Start Timer fills a paired card. The label stays
    /// centred in the stretched pill.
    /// - Parameters:
    ///   - height: The pill, in points.
    ///   - tone: ``DroppyWashTone/neutral`` or the accent.
    ///   - fillsWidth: `true` stretches the pill to the width it is offered.
    ///   - usesAdaptiveForegrounds: Pass
    ///     ``ShelfWidgetContext/usesAdaptiveForegrounds``.
    public init(height: CGFloat, tone: DroppyWashTone, fillsWidth: Bool, usesAdaptiveForegrounds: Bool) {
        self.height = height
        self.tone = tone
        self.usesAdaptiveForegrounds = usesAdaptiveForegrounds
        self.fillsWidth = fillsWidth
    }

    private var isSmall: Bool { height < 30 }

    private var horizontalPadding: CGFloat {
        height < 26 ? 9 : (height < 30 ? 11 : 16)
    }

    public func makeBody(configuration: Configuration) -> some View {
        DroppyWashControl(
            isPressed: configuration.isPressed,
            shape: Capsule(style: .continuous),
            tone: tone,
            usesAdaptiveForegrounds: usesAdaptiveForegrounds,
            sized: configuration.label
                .font(.system(size: isSmall ? 12 : 15, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, horizontalPadding)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .frame(height: height)
        )
    }
}

/// One option of a two- or three-way choice drawn on the shelf: Pomodoro's
/// Focus / Break pill, Droppy's own `ShelfWashChoiceButtonStyle` (1.22.0).
///
/// Every switch a built-in widget draws is this pill (the Agents widget's
/// Progress / Usage, the Notifications filter, Pomodoro's phases), never a
/// segmented `Picker`, a slider with a glass thumb, or two accent and quiet
/// buttons swapping styles. 24pt high
/// (``DroppyWashChoiceButtonStyle/height``), 12pt semibold rounded type 9pt
/// in from each end; the chosen option in tinted optical Liquid Glass under
/// ink of that colour, the others neutral optical Liquid Glass under muted
/// ink. With a symbol and no title (a paired card, a band too narrow for the
/// words) it is the same choice on Pomodoro's 24pt disc: pass `isIconOnly`.
/// Lay the options out ``DroppyWashChoiceButtonStyle/spacing`` apart, Focus
/// and Break's gap:
///
/// ```swift
/// HStack(spacing: DroppyWashChoiceButtonStyle.spacing) {
///     ForEach(Mode.allCases) { mode in
///         Button(mode.title) { selection = mode }
///             .buttonStyle(DroppyWashChoiceButtonStyle(
///                 isSelected: selection == mode,
///                 accent: .orange,
///                 usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
///             ))
///     }
/// }
/// ```
///
/// The pill carries the selected trait for VoiceOver; give the option an
/// accessibility label when it is icon-only. A boolean on the shelf is a
/// single ``DroppyWashCircleButtonStyle`` that takes the accent while it is
/// on, not a two-option choice; on a Settings page it is a `Toggle`.
///
/// Added in 1.22.0; a droplet that uses it declares `minAPI` 1.22.0.
public struct DroppyWashChoiceButtonStyle: ButtonStyle {
    /// Focus and Break's gap between two options.
    public static let spacing: CGFloat = DroppyWashSize.choiceSpacing
    /// The pill's and the disc's height: ``DroppyWashSize/row``.
    public static let height: CGFloat = DroppyWashSize.row

    private let isSelected: Bool
    private let accent: Color
    private let isIconOnly: Bool
    private let usesAdaptiveForegrounds: Bool

    /// Creates the style for one option.
    /// - Parameters:
    ///   - isSelected: Whether this option is the chosen one.
    ///   - accent: The widget's own colour, which the chosen option takes
    ///     (Pomodoro: the phase's).
    ///   - isIconOnly: `true` draws the option as a 24pt disc for a symbol
    ///     with no title.
    ///   - usesAdaptiveForegrounds: Pass
    ///     ``ShelfWidgetContext/usesAdaptiveForegrounds``.
    public init(
        isSelected: Bool,
        accent: Color,
        isIconOnly: Bool = false,
        usesAdaptiveForegrounds: Bool = false
    ) {
        self.isSelected = isSelected
        self.accent = accent
        self.isIconOnly = isIconOnly
        self.usesAdaptiveForegrounds = usesAdaptiveForegrounds
    }

    public func makeBody(configuration: Configuration) -> some View {
        DroppyWashChoiceButtonContent(
            configuration: configuration,
            isSelected: isSelected,
            accent: accent,
            isIconOnly: isIconOnly,
            usesAdaptiveForegrounds: usesAdaptiveForegrounds
        )
    }
}

private struct DroppyWashChoiceButtonContent: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    let accent: Color
    let isIconOnly: Bool
    let usesAdaptiveForegrounds: Bool

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    private var effectiveColorScheme: ColorScheme {
        usesAdaptiveForegrounds ? colorScheme : .dark
    }

    private var chromeFill: DroppyGlassControl.Fill {
        guard isSelected else { return .veil }
        return .tinted(DroppyGlassControl.resolvedAccentTint(accent, in: effectiveColorScheme))
    }

    private var ink: Color {
        if isSelected {
            return DroppyGlassControl.ink(for: chromeFill, colorScheme: effectiveColorScheme, isEnabled: isEnabled)
        }
        let opacity = isHovering ? 0.84 : 0.68
        return usesAdaptiveForegrounds
            ? AdaptiveColors.primaryTextAuto.opacity(opacity)
            : Color.white.opacity(opacity)
    }

    var body: some View {
        let shape = isIconOnly ? AnyShape(Circle()) : AnyShape(Capsule(style: .continuous))
        configuration.label
            .font(isIconOnly
                ? .system(size: DroppyWashSize.glyph(forDiameter: DroppyWashChoiceButtonStyle.height), weight: .semibold)
                : .system(size: 12, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, isIconOnly ? 0 : 9)
            .frame(width: isIconOnly ? DroppyWashChoiceButtonStyle.height : nil, height: DroppyWashChoiceButtonStyle.height)
            .foregroundStyle(ink)
            .opacity(isSelected ? 1 : (isEnabled ? 1 : 0.5))
            .droppyGlassControlChrome(
                shape: shape,
                fill: chromeFill,
                isHovering: isHovering,
                isPressed: configuration.isPressed
            )
            .environment(\.colorScheme, effectiveColorScheme)
            .onHover { isHovering = $0 }
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The one body every shelf widget control draws: the sized label, its ink,
/// ``DroppyGlassControlChrome`` (respecting `droppyGlassControlsFlat` and
/// `droppyKitGlassRenderingMode`, so shelf slots stay flat while floating
/// windows and pop-outs use real native `.glassEffect()`), hover highlights,
/// and the 0.96 press. All wash button styles, `droppyWashCircle`, and the
/// automatic ``DroppyWashButtonStyle`` (1.23.0) go through it, so a menu's
/// disc and a button's cannot drift apart.
struct DroppyWashControl<ControlShape: InsettableShape, Sized: View>: View {
    let isPressed: Bool
    let shape: ControlShape
    let tone: DroppyWashTone
    let usesAdaptiveForegrounds: Bool
    let sized: Sized

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    private var effectiveColorScheme: ColorScheme {
        usesAdaptiveForegrounds ? colorScheme : .dark
    }

    private var chromeFill: DroppyGlassControl.Fill {
        switch tone {
        case .neutral:
            return .veil
        case .accent(let color):
            return .tinted(DroppyGlassControl.resolvedAccentTint(color, in: effectiveColorScheme))
        }
    }

    private var ink: Color {
        switch chromeFill {
        case .veil:
            let opacity: Double = isEnabled ? 0.90 : 0.50
            return usesAdaptiveForegrounds
                ? AdaptiveColors.primaryTextAuto.opacity(opacity)
                : Color.white.opacity(opacity)
        case .tinted, .solid:
            return DroppyGlassControl.ink(for: chromeFill, colorScheme: effectiveColorScheme, isEnabled: isEnabled)
        }
    }

    var body: some View {
        sized
            .foregroundStyle(ink)
            .droppyGlassControlChrome(
                shape: AnyShape(shape),
                fill: chromeFill,
                isHovering: isHovering,
                isPressed: isPressed
            )
            .environment(\.colorScheme, effectiveColorScheme)
            .onHover { isHovering = $0 }
    }
}

// MARK: - Settings Liquid Glass Button Style

/// SSOT Liquid Glass capsule button style for droplet Settings rows, footers,
/// sidebars, and panels.
///
/// Mirrors Droppy's host `DroppySettingsButtonStyle` 1-on-1: honors the global
/// Flat buttons preference (`useFlatButtons`), `@Environment(\.droppyGlassControlsFlat)`,
/// `@Environment(\.accessibilityReduceTransparency)`, and
/// `@Environment(\.colorSchemeContrast)` automatically.
public struct DropletSettingsButtonStyle: ButtonStyle {
    public var prominent: Bool
    public var destructive: Bool
    public var compact: Bool

    public init(prominent: Bool = false, destructive: Bool = false, compact: Bool = false) {
        self.prominent = prominent
        self.destructive = destructive
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        DropletSettingsButtonContent(
            configuration: configuration,
            prominent: prominent,
            destructive: destructive,
            compact: compact
        )
    }
}

private struct DropletSettingsButtonContent: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    let destructive: Bool
    let compact: Bool

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.droppyGlassControlsFlat) private var prefersFlat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var isDestructive: Bool {
        destructive || configuration.role == .destructive
    }

    private var fill: DroppyGlassControl.Fill {
        if prominent {
            return .tinted(isDestructive ? DroppyGlassControl.destructiveTint : DroppyGlassControl.primaryTint)
        }
        return .veil
    }

    private var ink: Color {
        if isDestructive, fill == .veil {
            return DroppyGlassControl.destructiveInk(isEnabled: isEnabled)
        }
        return DroppyGlassControl.ink(for: fill, colorScheme: colorScheme, isEnabled: isEnabled)
    }

    private var usesLegacyFlat: Bool {
        if #available(macOS 26.0, *) { return false }
        return !prominent
    }

    @MainActor
    private var usesFlatChrome: Bool {
        DroppyKitFlatButtonsObserver.shared.useFlatButtons
            || prefersFlat
            || reduceTransparency
            || usesLegacyFlat
    }

    var body: some View {
        styledBody
    }

    @MainActor
    private var styledBody: some View {
        let shape = Capsule(style: .continuous)
        let resolvedFill = fill
        let isFlat = usesFlatChrome
        let glassScheme: ColorScheme = resolvedFill.isDestructive ? .dark : colorScheme

        return configuration.label
            .font(.system(size: compact ? 11.5 : 12, weight: prominent ? .semibold : .medium))
            .foregroundStyle(ink)
            .lineLimit(1)
            .padding(.horizontal, compact ? 10 : 12)
            .frame(height: compact ? 24 : 28)
            .droppyGlassControlChrome(
                shape: AnyShape(shape),
                fill: resolvedFill,
                isHovering: isEnabled && isHovering,
                isPressed: isEnabled && configuration.isPressed
            )
            .overlay {
                if #available(macOS 26.0, *), !isFlat, colorSchemeContrast == .increased {
                    shape
                        .stroke(
                            glassScheme == .dark ? Color.white.opacity(0.28) : Color.black.opacity(0.22),
                            lineWidth: 2
                        )
                        .clipShape(shape)
                        .allowsHitTesting(false)
                }
            }
            .environment(\.droppyGlassControlsFlat, isFlat)
            .onHover { hovering in
                isHovering = isEnabled ? hovering : false
            }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled { isHovering = false }
            }
    }
}

public extension View {
    /// Applies DroppyKit's Liquid Glass capsule button chrome for Settings rows,
    /// footers, sidebars, and panels.
    func dropletSettingsButton(
        prominent: Bool = false,
        destructive: Bool = false,
        compact: Bool = false
    ) -> some View {
        buttonStyle(DropletSettingsButtonStyle(
            prominent: prominent,
            destructive: destructive,
            compact: compact
        ))
    }
}
