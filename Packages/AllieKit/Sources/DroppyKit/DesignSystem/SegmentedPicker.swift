//
//  SegmentedPicker.swift
//  DroppyKit
//
//  The unified segmented picker row, copied from Droppy's own.
//
//  Native selection menus matching Droppy's own Settings controls. Existing
//  public initializers remain compatible with already compiled droplets.
//

import AppKit
import SwiftUI

/// One option of a segmented settings picker.
public struct SettingsPickerOption<ID: Hashable>: Hashable {
    /// The option's identity value.
    public let id: ID
    /// User-visible title, sentence case.
    public let title: String
    /// SF Symbol for the segment.
    public let icon: String

    /// Creates an option.
    public init(id: ID, title: String, icon: String) {
        self.id = id
        self.title = title
        self.icon = icon
    }
}

/// Neutral chrome fill shared by Droppy's quiet filled control family.
///
/// Mirrors Droppy's own `DroppyButtonChrome.neutralFill`. The numbers are the
/// host's, not this file's: a droplet's segmented row has to be
/// indistinguishable from a built-in one, and an independently chosen opacity
/// ramp is exactly how that stops being true.
public enum DroppyButtonChrome {
    /// The resting/hover/pressed fill for a neutral control surface.
    public static func neutralFill(
        isSelected: Bool = false,
        isEnabled: Bool,
        isHovering: Bool,
        isPressed: Bool = false
    ) -> Color {
        let opacity: Double
        if !isEnabled {
            opacity = isSelected ? 0.40 : 0.24
        } else if isPressed {
            opacity = isSelected ? 0.82 : 0.58
        } else if isHovering {
            opacity = isSelected ? 0.76 : 0.48
        } else {
            opacity = isSelected ? 0.68 : 0.40
        }
        return AdaptiveColors.buttonBackgroundAuto.opacity(opacity)
    }
}

/// Selectable surface for a segment or a tile, copied from Droppy's
/// `SettingsSelectableSurface`.
///
/// Strokeless by design: the choice reads from the brighter fill, the
/// highlight tinted over it and the drop shadow, never from an outline ring.
struct SettingsSelectableSurface<SurfaceShape: InsettableShape>: View {
    let shape: SurfaceShape
    let isSelected: Bool
    let isHovering: Bool
    var isEnabled: Bool = true
    var accentColor: Color = AdaptiveColors.selectionBlueAuto
    /// Unselected, unhovered segments draw nothing, so only the chosen one
    /// carries chrome.
    var transparentWhenUnselected: Bool = false

    private var isResting: Bool { !isSelected && !isHovering }
    private var useTransparent: Bool { transparentWhenUnselected && isResting }

    var body: some View {
        shape
            .fill(baseFillColor)
            .overlay {
                if isSelected && isEnabled {
                    shape
                        .fill(accentColor.opacity(accentTintOpacity))
                        .blendMode(.plusLighter)
                }
            }
            .shadow(color: Color.black.opacity(selectionShadowOpacity), radius: 8, x: 0, y: 1)
            .animation(DroppyAnimation.hover, value: isHovering)
            .animation(DroppyAnimation.segmentedSelection, value: isSelected)
    }

    private var baseFillColor: Color {
        if useTransparent { return .clear }
        return DroppyButtonChrome.neutralFill(
            isSelected: isSelected,
            isEnabled: isEnabled,
            isHovering: isHovering
        )
    }

    private var accentTintOpacity: Double {
        if !isSelected { return 0 }
        return isHovering ? SettingsSelectionChrome.hoverAccentTint : SettingsSelectionChrome.restAccentTint
    }

    private var selectionShadowOpacity: Double {
        guard isSelected else { return 0 }
        guard isEnabled else { return 0.05 }
        return isHovering ? 0.18 : 0.14
    }
}

/// One option of a settings pop-up: its SF Symbol, then its title, in the
/// menu's own font.
///
/// The `icon` is drawn in front of the title in the pop-up face and in the
/// open menu, the way System Settings lists an option that has one (the
/// host's rule: every option in a pop-up carries its icon, so you can tell
/// the options apart at a glance). An empty icon lists the plain title. The view this returns is how
/// ``SettingsUnifiedSegmentedRow`` learns the title it lists in the native
/// menu; a label built any other way keeps the SwiftUI menu picker.
@MainActor
public func settingsUnifiedSegmentLabel(
    icon: String,
    title: String,
    isSelected: Bool,
    isEnabled: Bool = true
) -> some View {
    SettingsPickerLabel(title: title, isEnabled: isEnabled, icon: icon.isEmpty ? nil : icon)
}

/// What a settings picker needs from one option's label: the words, so the
/// native menu can list them. Mirror of the host's protocol.
protocol SettingsPickerTitleProviding {
    var pickerTitle: String { get }
}

/// One pop-up option, as ``settingsUnifiedSegmentLabel`` builds it: the
/// title, and the SF Symbol or colour swatch in front of it. Mirror of the
/// host's `SettingsPickerLabel`.
///
/// Inside a native Form the item is SwiftUI's menu picker content, and the
/// shape decides what reaches the open menu (host probe `menu-icons`, macOS
/// 27): a `Label` hands its icon to the `NSMenuItem` as an image that
/// SwiftUI marks always visible, so the menu draws it even though AppKit
/// hides menu images by default now; an `HStack` of a shape and a `Text`
/// reaches the menu as a bare title. So an icon is `Label` +
/// `Image(systemName:)` and a swatch is `Label` + a rasterised non-template
/// `Image(nsImage:)`, laid out by ``SettingsSwatchLabelStyle`` so the face
/// keeps System Settings' 16pt swatch and 8pt gap. An enabled title is a
/// plain `Text`: a foreground style makes the menu title an attributed
/// string with a fixed colour, which the highlighted row cannot invert.
struct SettingsPickerLabel: View, SettingsPickerTitleProviding {
    let title: String
    var isEnabled: Bool = true
    /// SF Symbol drawn in front of the title, in the face and in the menu.
    var icon: String? = nil
    /// Colour swatch (16pt circle) drawn in front of the title, in the face
    /// and in the menu. `icon` wins when both are set.
    var swatch: Color? = nil

    var pickerTitle: String { title }

    /// The label a view built by an option closure is, looking through the
    /// wrappers a `@ViewBuilder` adds (`_ConditionalContent` for an `if`,
    /// `Optional`), or `nil` for a label built some other way.
    static func found(in content: Any, depth: Int = 0) -> SettingsPickerLabel? {
        if let label = content as? SettingsPickerLabel { return label }
        guard depth < 4 else { return nil }
        for child in Mirror(reflecting: content).children {
            if let label = found(in: child.value, depth: depth + 1) { return label }
        }
        return nil
    }

    var body: some View {
        if let icon {
            // Rasterised, never `Image(systemName:)`: macOS 27 hides symbol
            // images in menus and the option then read as bare text.
            Label { titleText } icon: { Image(nsImage: Self.symbolImage(icon)) }
                .labelStyle(SettingsSwatchLabelStyle())
        } else if let swatch {
            Label { titleText } icon: { Image(nsImage: Self.swatchImage(swatch)) }
                .labelStyle(SettingsSwatchLabelStyle())
        } else {
            titleText
        }
    }

    @ViewBuilder
    private var titleText: some View {
        if isEnabled {
            Text(title)
                .lineLimit(1)
        } else {
            Text(title)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    /// The symbol as a 16pt drawing-handler image flooded with the label
    /// colour at draw time: not a symbol image, so the menu shows it; not a
    /// template, so the menu does not hide it either. Mirror of the host's
    /// `SettingsMenuGlyphs.image(systemName:)`, filled like it.
    static func symbolImage(_ systemName: String) -> NSImage {
        let symbol = DroppyFilledSymbol.image(systemName)?
            .withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: NSFont.systemFontSize, weight: .semibold, scale: .medium)
            )
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            guard let symbol, symbol.size.width > 0, symbol.size.height > 0 else { return true }
            let scale = min(14 / symbol.size.width, 14 / symbol.size.height)
            let size = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
            let target = NSRect(
                x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                width: size.width, height: size.height
            )
            symbol.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSColor.labelColor.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }

    /// The swatch as a bitmap-backed image: a 16pt circle, not a template,
    /// so the menu draws the colour rather than tinting it. The drawing
    /// handler runs per appearance and scale, so a dynamic colour resolves
    /// at draw time.
    static func swatchImage(_ color: Color) -> NSImage {
        let fill = NSColor(color)
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            fill.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// Swatch in front of the title at System Settings' gap. The default label
/// style puts 11pt between a bitmap icon and its title in a pop-up face;
/// the reference has 8pt, and an `HStack` spacing is what lands it. A label
/// style rather than a bare `HStack` because only a `Label` carries its
/// icon into the open menu. Mirror of the host's.
struct SettingsSwatchLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 8) {
            configuration.icon
            configuration.title
        }
    }
}

/// One value out of a short list, as the pop-up a System Settings row
/// carries: the current choice with the up/down chevrons and a checkmarked
/// menu of every option. Inside Droppy the menu is Droppy's own Liquid menu,
/// the one every Droppy dropdown morphs into, when every option's label is
/// ``settingsUnifiedSegmentLabel(icon:title:isSelected:isEnabled:)``; in the
/// harness and previews it is AppKit's pop-up menu.
///
/// The `cornerRadius`, `groupPosition` and `segmentHeight` parameters are
/// kept so every already compiled droplet keeps building and running; the
/// pop-up owns its own chrome. Exactly one option is selected at a time.
public struct SettingsUnifiedSegmentedRow<Option: Hashable, Content: View>: View {
    private let options: [Option]
    private let cornerRadius: CGFloat
    private let groupPosition: SettingsGroupPosition
    private let separatorThickness: CGFloat
    private let segmentHeight: CGFloat
    private let accessibilityLabel: String
    private let isEnabled: (Option) -> Bool
    private let isSelected: (Option) -> Bool
    private let action: (Option) -> Void
    private let content: (Option, Bool) -> Content

    /// Creates a native selection row.
    /// - Parameters:
    ///   - options: The options, leading to trailing.
    ///   - cornerRadius: Retained for compatibility; macOS owns the pop-up chrome.
    ///   - groupPosition: Retained for compatibility with existing panes.
    ///   - segmentHeight: Retained for compatibility; the pop-up sizes itself.
    ///   - accessibilityLabel: Label for the whole control.
    ///   - isEnabled: Per-option enablement.
    ///   - isSelected: Per-option selection state.
    ///   - action: Selection handler.
    ///   - content: Option label builder, receiving the option and its
    ///     selected state. Use ``settingsUnifiedSegmentLabel(icon:title:isSelected:isEnabled:)``.
    public init(
        options: [Option],
        cornerRadius: CGFloat = DroppyRadius.large,
        groupPosition: SettingsGroupPosition,
        segmentHeight: CGFloat = 34,
        accessibilityLabel: String,
        isEnabled: @escaping (Option) -> Bool = { _ in true },
        isSelected: @escaping (Option) -> Bool,
        action: @escaping (Option) -> Void,
        @ViewBuilder content: @escaping (Option, Bool) -> Content
    ) {
        self.options = options
        self.cornerRadius = cornerRadius
        self.groupPosition = groupPosition
        self.separatorThickness = 1
        self.segmentHeight = segmentHeight
        self.accessibilityLabel = accessibilityLabel
        self.isEnabled = isEnabled
        self.isSelected = isSelected
        self.action = action
        self.content = content
    }

    /// Reads the caller's selection and writes through the caller's action.
    /// A disabled option is refused here as well as dimmed in the menu.
    private var selection: Binding<Option?> {
        Binding(
            get: { options.first(where: isSelected) },
            set: { newValue in
                guard let newValue, isEnabled(newValue), !isSelected(newValue) else { return }
                action(newValue)
            }
        )
    }

    /// The option titles, when every option's label is one the native menu
    /// can list (the view ``settingsUnifiedSegmentLabel`` returns). A row
    /// that draws its options some other way keeps the SwiftUI menu picker,
    /// so a custom label never disappears.
    private var nativeTitles: [Option: String]? {
        var titles: [Option: String] = [:]
        for option in options {
            guard let label = content(option, false) as Any as? SettingsPickerTitleProviding else { return nil }
            titles[option] = label.pickerTitle
        }
        return titles
    }

    @Environment(\.settingsNativeForm) private var nativeForm
    @Environment(\.settingsPickerRowLabel) private var rowLabel

    /// Every option's label, when each is a ``settingsUnifiedSegmentLabel``
    /// view (looked for through the `if`s and optionals a `@ViewBuilder`
    /// adds), or `nil`.
    private func pickerLabels() -> [SettingsPickerLabel]? {
        var labels: [SettingsPickerLabel] = []
        labels.reserveCapacity(options.count)
        for option in options {
            guard let label = SettingsPickerLabel.found(in: content(option, isSelected(option))) else { return nil }
            labels.append(label)
        }
        return labels
    }

    /// Inside Droppy every settings pop-up opens Droppy's Liquid menu, the
    /// one every Droppy dropdown morphs into, through the host's menu button
    /// (``DroppyKitSurfaceBridge/liquidMenuButtonProvider``): the chosen
    /// option with the round chevron badge as the face, every option with
    /// its symbol and a checkmark on the current one in the menu. Already
    /// built droplets get it too: this body runs in the SDK Droppy embeds.
    /// Outside Droppy (the harness, previews) there is no provider and the
    /// row keeps the pop-up below.
    @ViewBuilder
    private func hostLiquidMenuPicker(
        makeHostButton: @MainActor (DropletLiquidMenuButtonConfiguration) -> AnyView,
        labels: [SettingsPickerLabel]
    ) -> some View {
        let selectedIndex = options.firstIndex(where: isSelected)
        let faceLabel = selectedIndex.map { labels[$0] }
        let options = self.options
        let isEnabled = self.isEnabled
        let isSelected = self.isSelected
        let action = self.action
        let button = makeHostButton(
            DropletLiquidMenuButtonConfiguration(
                title: accessibilityLabel,
                attachment: .topTrailing,
                items: {
                    var items: [DropletLiquidMenuItem] = []
                    items.reserveCapacity(options.count)
                    for (index, option) in options.enumerated() {
                        let label = labels[index]
                        items.append(
                            DropletLiquidMenuItem(
                                id: "option.\(index)",
                                title: label.title,
                                systemImage: label.icon,
                                isSelected: isSelected(option),
                                isEnabled: isEnabled(option) && label.isEnabled,
                                action: {
                                    guard isEnabled(option), !isSelected(option) else { return }
                                    action(option)
                                }
                            )
                        )
                    }
                    return items
                },
                label: {
                    AnyView(
                        SettingsLiquidMenuFaceLabel(
                            title: faceLabel?.title ?? "",
                            icon: faceLabel?.icon,
                            swatch: faceLabel?.swatch
                        )
                    )
                }
            )
        )
        .fixedSize()
        .accessibilityLabel(Text(accessibilityLabel))
        .accessibilityValue(Text(faceLabel?.title ?? ""))

        if nativeForm, let rowLabel {
            LabeledContent {
                button
            } label: {
                rowLabel
            }
        } else {
            button
        }
    }

    public var body: some View {
        if let makeHostButton = DroppyKitSurfaceBridge.liquidMenuButtonProvider,
           let labels = pickerLabels() {
            hostLiquidMenuPicker(makeHostButton: makeHostButton, labels: labels)
        } else if nativeForm {
            formPicker
        } else if let titles = nativeTitles {
            // The face System Settings gives a pop-up in a grouped form: the
            // chosen title as plain text, the chevrons in a round badge.
            SettingsNativePopUp(
                options: options,
                title: { titles[$0] ?? "" },
                isEnabled: isEnabled,
                isSelected: isSelected,
                accessibilityLabel: accessibilityLabel,
                select: action
            )
            .fixedSize()
        } else {
            Picker(selection: selection) {
                ForEach(options, id: \.self) { option in
                    content(option, false)
                        .disabled(!isEnabled(option))
                        .tag(Optional(option))
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.regular)
            .fixedSize()
            .accessibilityLabel(Text(accessibilityLabel))
        }
    }

    /// The picker inside a grouped Form: SwiftUI's own menu picker, which
    /// is what draws the System Settings face there (the chosen title as
    /// plain text, the chevrons in a round badge, the hover included). The
    /// AppKit pop-up above reproduces that face for a card outside a Form
    /// and is not needed inside one. Every option is the caller's label as
    /// built: a ``SettingsPickerLabel`` carries its icon into the face and
    /// the open menu, which a bare title never could. A disabled option is
    /// dimmed in the menu and refused by the selection binding either way.
    /// With a row label from the environment it is the row itself (a
    /// top-level Picker, the Form's pop-up row, hugging the trailing edge);
    /// without one it is a labels-hidden control that hugs its content in
    /// whatever row hosts it.
    private var formPicker: some View {
        Picker(selection: selection) {
            ForEach(options, id: \.self) { option in
                content(option, false)
                    .disabled(!isEnabled(option))
                    .tag(Optional(option))
            }
        } label: {
            if let rowLabel {
                rowLabel
            }
        }
        .modifier(SettingsPickerLabelVisibility(hidden: rowLabel == nil))
        .accessibilityLabel(Text(accessibilityLabel))
    }

}

extension SettingsUnifiedSegmentedRow: SettingsPickerRowLabelConsuming {}

/// Hides a picker's label, and sizes it to its content, only when it has no
/// row label to show.
private struct SettingsPickerLabelVisibility: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        if hidden {
            content
                .labelsHidden()
                .fixedSize(horizontal: true, vertical: false)
        } else {
            content
        }
    }
}

// MARK: - The native pop-up

/// The pop-up button a System Settings row carries, driving a settings
/// picker's options: the chosen title as plain text with the round chevron
/// badge beside it (`SettingsFormPopUpButton`), a native menu with a
/// checkmark on the current option, disabled options dimmed and refused.
/// Mirror of the host's `SettingsNativePopUp`.
///
/// Selection is read through `isSelected` rather than stored, so the
/// update that lands once a menu closes reads the caller's live state.
struct SettingsNativePopUp<Option: Hashable>: NSViewRepresentable {
    let options: [Option]
    let title: (Option) -> String
    let isEnabled: (Option) -> Bool
    let isSelected: (Option) -> Bool
    let accessibilityLabel: String
    let select: (Option) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = SettingsFormPopUpButton(frame: .zero, pullsDown: false)
        button.target = context.coordinator
        button.action = #selector(Coordinator.choose(_:))
        context.coordinator.button = button
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        button.isEnabled = context.environment.isEnabled
        let coordinator = context.coordinator
        coordinator.parent = self
        updateButton(button, coordinator: coordinator)
    }

    private func updateButton(_ button: NSPopUpButton, coordinator: Coordinator) {
        // A menu that is open keeps its items; the update lands once it
        // closes.
        guard !coordinator.isTracking else { return }
        coordinator.displayedOptions = options
        let entries = options.map { MenuEntry(option: $0, title: title($0), isEnabled: isEnabled($0)) }
        let menuChanged = coordinator.menuEntries != entries || button.menu == nil
        let previousSelection = button.indexOfSelectedItem
        if menuChanged {
            let menu = NSMenu()
            menu.autoenablesItems = false
            menu.delegate = coordinator
            for (index, entry) in entries.enumerated() {
                let item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
                item.tag = index
                item.isEnabled = entry.isEnabled
                menu.addItem(item)
            }
            button.menu = menu
            coordinator.menuEntries = entries
        }
        // Reconcile AppKit's actual selection even when the menu is unchanged:
        // an action the caller refused still has to snap back after tracking.
        let selected = options.first(where: isSelected)
        if let selected, let index = options.firstIndex(of: selected) {
            button.selectItem(at: index)
        } else {
            button.select(nil)
        }
        button.setAccessibilityLabel(accessibilityLabel)
        button.setAccessibilityValue(selected.map(title) ?? "")
        if menuChanged || previousSelection != button.indexOfSelectedItem {
            button.invalidateIntrinsicContentSize()
        }
    }

    struct MenuEntry: Equatable {
        let option: Option
        let title: String
        let isEnabled: Bool
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        SettingsPlatformViewSizing.intrinsic(proposal, of: nsView)
    }

    static func dismantleNSView(_ button: NSPopUpButton, coordinator: Coordinator) {
        button.menu?.delegate = nil
        button.target = nil
        coordinator.button = nil
    }

    @MainActor
    final class Coordinator: NSObject, NSMenuDelegate {
        var parent: SettingsNativePopUp
        var isTracking = false
        var displayedOptions: [Option] = []
        var menuEntries: [MenuEntry]?
        weak var button: NSPopUpButton?

        init(_ parent: SettingsNativePopUp) { self.parent = parent }

        @objc func choose(_ button: NSPopUpButton) {
            guard let index = button.selectedItem?.tag,
                  displayedOptions.indices.contains(index) else { return }
            let option = displayedOptions[index]
            guard parent.isEnabled(option), !parent.isSelected(option) else { return }
            parent.select(option)
        }

        func menuWillOpen(_ menu: NSMenu) { isTracking = true }

        func menuDidClose(_ menu: NSMenu) {
            isTracking = false
            // AppKit sends the item's action after tracking ends; the rebuild
            // waits for it so the face shows what the caller stored, and a
            // refused option snaps back to the real selection.
            Task { @MainActor [weak self] in
                guard let self, let button = self.button else { return }
                self.parent.updateButton(button, coordinator: self)
            }
        }
    }
}

/// An `NSPopUpButton` with the grouped-Form face: title, then a round
/// chevron badge. Mirror of the host's `SettingsFormPopUpButton`, measured
/// against a native Form on the macOS 26 SDK: a 20pt badge filled with the
/// label colour at 8%, the chevrons at the small symbol scale of the 13pt
/// body font, 13pt of air between title and badge, the badge ending 3.5pt
/// before the row's switches end, and the title in the label colour.
/// Unbordered, so AppKit keeps the menu, the checkmark, keyboard navigation
/// and VoiceOver while the face stays plain; the badge is part of the
/// button, so a click anywhere opens it.
class SettingsFormPopUpButton: NSPopUpButton {
    static let badgeDiameter: CGFloat = 20
    /// Air between the end of the title and the badge, net of the padding
    /// the cell keeps after its title.
    static let titleToBadgeSpacing: CGFloat = 7.5
    /// The Form's pop-up ends this much before its switches do.
    static let badgeTrailingInset: CGFloat = 3.5

    override class var cellClass: AnyClass? {
        get { SettingsFormPopUpButtonCell.self }
        set {}
    }

    let badge = SettingsPopUpChevronBadge()

    override init(frame buttonFrame: NSRect, pullsDown flag: Bool) {
        super.init(frame: buttonFrame, pullsDown: flag)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isBordered = false
        (cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        alignment = .left
        controlSize = .regular
        addSubview(badge)
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
        setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(
            width: base.width + Self.titleToBadgeSpacing + Self.badgeDiameter + Self.badgeTrailingInset,
            height: max(base.height, Self.badgeDiameter)
        )
    }

    override func layout() {
        super.layout()
        let diameter = Self.badgeDiameter
        badge.frame = NSRect(
            x: bounds.width - Self.badgeTrailingInset - diameter,
            y: ((bounds.height - diameter) / 2).rounded(),
            width: diameter,
            height: diameter
        )
    }

    override var isEnabled: Bool {
        didSet { badge.alphaValue = isEnabled ? 1 : 0.4 }
    }
}

/// The cell behind `SettingsFormPopUpButton`: draws the title in the label
/// colour (tertiary when disabled), the same ink as the row title beside it;
/// the cell's own control-text colour is brighter, and the mismatch shows.
final class SettingsFormPopUpButtonCell: NSPopUpButtonCell {
    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        let recoloured = NSMutableAttributedString(attributedString: title)
        recoloured.addAttribute(
            .foregroundColor,
            value: isEnabled ? NSColor.labelColor : NSColor.tertiaryLabelColor,
            range: NSRange(location: 0, length: recoloured.length)
        )
        return super.drawTitle(recoloured, withFrame: frame, in: controlView)
    }
}

/// The round badge with the up/down chevrons. Not hit-testable, so the
/// pop-up button underneath takes the click.
final class SettingsPopUpChevronBadge: NSView {
    private let glyph = NSImageView()

    /// The host face's hover: the badge's wash deepens under the pointer.
    var isHovering = false {
        didSet { if isHovering != oldValue { needsDisplay = true } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        glyph.image = NSImage(
            systemSymbolName: "chevron.up.chevron.down",
            accessibilityDescription: nil
        )?.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: NSFont.systemFontSize, weight: .semibold, scale: .small)
        )
        glyph.contentTintColor = .labelColor
        glyph.imageScaling = .scaleNone
        addSubview(glyph)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        glyph.frame = bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(isHovering ? 0.13 : 0.08).setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }

    override var isFlipped: Bool { false }
}

// MARK: - The face of a pop-up that opens the host's Liquid menu

/// The face ``SettingsUnifiedSegmentedRow`` hands the host's Liquid menu
/// button as its label: the chosen option's symbol or swatch and title, then
/// the round chevron badge, the same AppKit face the host's own Settings
/// pop-ups draw. The host's button takes the click (the face is never hit
/// tested; the shape behind it is the button's target); the face draws its
/// own hover from a tracking area, so hovering costs the page no SwiftUI
/// update.
struct SettingsLiquidMenuFaceLabel: View {
    let title: String
    let icon: String?
    let swatch: Color?

    var body: some View {
        SettingsLiquidMenuFace(title: title, icon: icon, swatch: swatch)
            .fixedSize()
            .allowsHitTesting(false)
            .background {
                // The button's hit target, the face's whole size.
                Rectangle()
                    .fill(Color.primary.opacity(0.001))
                    .contentShape(Rectangle())
            }
            .accessibilityHidden(true)
    }
}

/// The AppKit face of ``SettingsLiquidMenuFaceLabel``: one menu item, the
/// one it shows; the button never opens that menu.
private struct SettingsLiquidMenuFace: NSViewRepresentable {
    let title: String
    let icon: String?
    let swatch: Color?

    struct Signature: Equatable {
        let title: String
        let icon: String?
        let swatch: Color?
    }

    final class Coordinator {
        var signature: Signature?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SettingsLiquidMenuFaceButton {
        let button = SettingsLiquidMenuFaceButton(frame: .zero, pullsDown: false)
        apply(to: button, coordinator: context.coordinator)
        return button
    }

    func updateNSView(_ button: SettingsLiquidMenuFaceButton, context: Context) {
        if button.isEnabled != context.environment.isEnabled {
            button.isEnabled = context.environment.isEnabled
        }
        apply(to: button, coordinator: context.coordinator)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SettingsLiquidMenuFaceButton, context: Context) -> CGSize? {
        SettingsPlatformViewSizing.intrinsic(proposal, of: nsView)
    }

    private func apply(to button: SettingsLiquidMenuFaceButton, coordinator: Coordinator) {
        let signature = Signature(title: title, icon: icon, swatch: swatch)
        guard coordinator.signature != signature || button.numberOfItems != 1 else { return }
        coordinator.signature = signature
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if let icon {
            item.image = SettingsPickerLabel.symbolImage(icon)
        } else if let swatch {
            item.image = SettingsPickerLabel.swatchImage(swatch)
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(item)
        button.menu = menu
        button.select(item)
        button.imagePosition = item.image == nil ? .noImage : .imageLeading
        button.invalidateIntrinsicContentSize()
    }
}

/// ``SettingsFormPopUpButton`` that is never hit tested and draws the hover
/// the host's Settings pop-ups draw: a 5.5% label-colour wash on the face
/// and a deeper badge.
final class SettingsLiquidMenuFaceButton: SettingsFormPopUpButton {
    private var hoverArea: NSTrackingArea?
    private var isHovering = false {
        didSet {
            guard isHovering != oldValue else { return }
            badge.isHovering = isHovering
            needsDisplay = true
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea {
            removeTrackingArea(hoverArea)
            self.hoverArea = nil
        }
        guard isEnabled else {
            isHovering = false
            return
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard event.trackingArea === hoverArea, isEnabled else { return }
        isHovering = true
    }

    override func mouseExited(with event: NSEvent) {
        guard event.trackingArea === hoverArea else { return }
        isHovering = false
    }

    override func viewDidHide() {
        super.viewDidHide()
        isHovering = false
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { isHovering = false }
    }

    override var isEnabled: Bool {
        didSet {
            if !isEnabled { isHovering = false }
            if isEnabled != oldValue { updateTrackingAreas() }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isEnabled, isHovering {
            NSColor.labelColor.withAlphaComponent(0.055).setFill()
            let radius = min(6, bounds.height / 2)
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        }
        super.draw(dirtyRect)
    }
}

/// The canonical picker row: a title on the left and the native pop-up on
/// the right, one line, inside a ``DropletSettingsCard``. `groupPosition`
/// remains available for source and binary compatibility with existing
/// droplets.
@MainActor
@ViewBuilder
public func settingsUnifiedPickerRow<Option: Hashable, SegmentContent: View>(
    title: String,
    subtitle: String,
    icon: String? = nil,
    iconColor: Color? = nil,
    options: [Option],
    accessibilityLabel: String? = nil,
    groupPosition: SettingsGroupPosition,
    isEnabled: @escaping (Option) -> Bool = { _ in true },
    isSelected: @escaping (Option) -> Bool,
    action: @escaping (Option) -> Void,
    @ViewBuilder content: @escaping (Option, Bool, Bool) -> SegmentContent
) -> some View {
    let segmentPosition: SettingsGroupPosition = {
        switch groupPosition {
        case .only, .bottom: return .bottom
        case .top, .middle: return .middle
        }
    }()
    DropletGroupedPickerRow(title: title, icon: icon, iconColor: iconColor, subtitle: subtitle) {
        SettingsUnifiedSegmentedRow(
            options: options,
            cornerRadius: DroppyRadius.large,
            groupPosition: segmentPosition,
            accessibilityLabel: accessibilityLabel ?? title,
            isEnabled: isEnabled,
            isSelected: isSelected,
            action: action
        ) { option, optionIsSelected in
            content(option, optionIsSelected, isEnabled(option))
        }
    }
}

// MARK: - Native Liquid Glass segmented pill switcher

/// Standard height tiers for native Liquid Glass segmented pickers, each the
/// height of the buttons it sits beside: ``DroppyWashSize/row`` (24pt),
/// ``DroppyWashSize/paired`` (28pt) and the toolbar pill
/// (``DropletSettingsToolbarMetrics/pillHeight``, 36pt). The switch's glass
/// track is never shorter than its tier, whatever the native control draws
/// inside it.
public enum DroppySegmentedPickerSize: Equatable, Sendable {
    /// Compact inline or widget switcher (24pt).
    case compact
    /// Header or card-top switcher (28pt).
    case header
    /// Full-height toolbar switcher (36pt).
    case toolbar

    /// The SwiftUI `ControlSize` that produces this tier's native height.
    public var controlSize: ControlSize {
        switch self {
        case .compact: return .regular
        case .header: return .large
        case .toolbar: return .extraLarge
        }
    }

    /// The tier for a control size, as the `controlSize:` styling reads it.
    init(controlSize: ControlSize) {
        switch controlSize {
        case .extraLarge: self = .toolbar
        case .large: self = .header
        default: self = .compact
        }
    }

    /// The tier's height: the same token as the buttons beside it.
    var trackHeight: CGFloat {
        switch self {
        case .compact: return DroppyWashSize.row
        case .header: return DroppyWashSize.paired
        case .toolbar: return DropletSettingsToolbarMetrics.pillHeight
        }
    }
}

private struct DroppyKitOptionalPickerTintModifier: ViewModifier {
    let tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let tint {
            content.tint(tint)
        } else {
            content
        }
    }
}

/// Makes a glass segmented switch take its true width in its first frame.
///
/// Inside `.glassEffect`, SwiftUI measures the native control once before
/// the control has its final shape and keeps that width until anything
/// updates the view: on macOS 27 a four-glyph switch mounted 144 pt wide
/// while its `NSSegmentedControl` asked for 152. The first update then
/// re-measured it, and the first update was the hover tint, flipped inside
/// an animation: the track grew 8 pt and every segment slid sideways as the
/// pointer came over it (Gate 10, 23 Nov 2026). Mirror of the host's
/// `DroppySegmentedFirstMeasure`: on its first layout in a window it asks
/// the control it sits behind to be measured again, once, so the pass that
/// puts the switch on screen already has the true width and hover never
/// shifts layout.
private struct DroppyKitSegmentedFirstMeasure: NSViewRepresentable {
    func makeNSView(context: Context) -> DroppyKitSegmentedFirstMeasureView {
        DroppyKitSegmentedFirstMeasureView(frame: .zero)
    }

    func updateNSView(_ nsView: DroppyKitSegmentedFirstMeasureView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DroppyKitSegmentedFirstMeasureView, context: Context) -> CGSize? {
        CGSize(
            width: proposal.width.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0,
            height: proposal.height.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0
        )
    }
}

private final class DroppyKitSegmentedFirstMeasureView: NSView {
    /// Layout passes that may still look for the control: its host can join
    /// the window a pass after this view does.
    private var attemptsLeft = 4

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard attemptsLeft > 0, window != nil else { return }
        attemptsLeft -= 1
        if remeasureControl() { attemptsLeft = 0 }
    }

    /// Finds the segmented control this view sits behind, in the nearest
    /// ancestor that holds one, and has it measured again. Several switches
    /// can share that ancestor (a Form card), so the one under this view's
    /// own frame is taken; without a match every one of them is measured
    /// again, which costs nothing when its width was already right.
    private func remeasureControl() -> Bool {
        let ownFrame = convert(bounds, to: nil)
        var ancestor = superview
        var levels = 0
        while let current = ancestor, levels < 8 {
            var controls: [NSSegmentedControl] = []
            Self.collectControls(in: current, into: &controls)
            if !controls.isEmpty {
                let behind = controls.filter { $0.convert($0.bounds, to: nil).intersects(ownFrame) }
                for control in behind.isEmpty ? controls : behind {
                    control.invalidateIntrinsicContentSize()
                }
                return true
            }
            ancestor = current.superview
            levels += 1
        }
        return false
    }

    private static func collectControls(in view: NSView, into controls: inout [NSSegmentedControl]) {
        if let control = view as? NSSegmentedControl {
            controls.append(control)
            return
        }
        for subview in view.subviews {
            collectControls(in: subview, into: &controls)
        }
    }
}

/// Clean flat capsule track behind a native segmented control when
/// Settings -> Theming -> Flat buttons (`useFlatButtons`) is enabled.
/// Matches the host app's `DroppyFlatSegmentedTrackSurface` (zero glass, blur,
/// or bevel) while keeping crisp contrast between the track and the native
/// sliding thumb.
private struct DroppyKitFlatSegmentedTrackSurface: View {
    let tint: Color?
    let colorScheme: ColorScheme
    let isEnabled: Bool
    let isHovering: Bool

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var isDark: Bool {
        colorScheme == .dark
    }

    private var fillColor: Color {
        if let tint {
            let restOpacity: Double = isDark ? 0.36 : 0.28
            let opacity: Double = isEnabled ? restOpacity + (isHovering ? 0.08 : 0) : 0.18
            return tint.opacity(opacity)
        }
        if isDark {
            let opacity: Double = !isEnabled ? 0.05 : (isHovering ? 0.15 : 0.10)
            return Color.white.opacity(opacity)
        }
        let opacity: Double = !isEnabled ? 0.03 : (isHovering ? 0.10 : 0.06)
        return Color.black.opacity(opacity)
    }

    var body: some View {
        let shape = Capsule(style: .continuous)
        ZStack {
            shape.fill(fillColor)
            if colorSchemeContrast == .increased {
                // 2pt stroke clipped by the capsule draws an exact 1pt inner hairline.
                shape.stroke(
                    isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.20),
                    lineWidth: 2
                )
            }
        }
        .clipShape(shape)
        .allowsHitTesting(false)
    }
}

/// Native macOS Liquid Glass sliding pill styling for segmented switchers
/// placed outside toolbars. Reproduces the toolbar `.segmented` neutral glass
/// sliding thumb on macOS 27 using `.pickerStyle(.tabs)` inside a visual-only
/// glass capsule, and falls back to `.segmented` on macOS 26 and earlier.
/// Outer `FlexInteraction` would compete with the native sliding thumb, so
/// the capsule is never `.interactive()`; it answers hover with a light wash
/// of the same glass instead, the hover every Droppy control has.
///
/// Honors the global Flat buttons preference (`useFlatButtons`) and
/// `accessibilityReduceTransparency`, never `droppyGlassControlsFlat`, so
/// segmented pickers mounted inside flat shelf widgets stay Liquid Glass when
/// Flat buttons is off. The `Glass` value passed to `.glassEffect` stays
/// hover-invariant so pointer entry/exit never reconfigures the glass material;
/// hover lift is painted by an unconditional capsule fill underneath it.
///
/// Section header typography is reset so pickers hosted in `Form` section
/// headers keep standard body sizing and casing. The picker is sized to its
/// own content before the glass goes on: a native segmented control that
/// sized itself from what a popover proposes bounced constraints with that
/// popover until AppKit gave up (the host's Erase popover, 23 Nov 2026).
/// The glass track is never shorter than the tier, and
/// `DroppyKitSegmentedFirstMeasure` settles its intrinsic width on the first
/// layout pass so hover never grows or shifts the control.
private struct DroppyKitNativeSegmentedPickerStyleModifier: ViewModifier {
    let size: DroppySegmentedPickerSize
    let tint: Color?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isHovering = false

    @available(macOS 26.0, *)
    private var resolvedGlass: Glass {
        let isDark = colorScheme == .dark
        if let tint {
            let restOpacity: Double = isDark ? 0.36 : 0.28
            let opacity: Double = isEnabled ? restOpacity : 0.18
            return Glass.regular.tint(tint.opacity(opacity))
        }
        return .regular
    }

    private var hoverWashFill: Color {
        let isDark = colorScheme == .dark
        if let tint {
            return tint.opacity(0.08)
        }
        return Color.primary.opacity(isDark ? 0.10 : 0.06)
    }

    private var flatTrack: DroppyKitFlatSegmentedTrackSurface {
        DroppyKitFlatSegmentedTrackSurface(
            tint: tint,
            colorScheme: colorScheme,
            isEnabled: isEnabled,
            isHovering: isHovering
        )
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let usesFlat = reduceTransparency || DroppyKitFlatButtonsObserver.shared.useFlatButtons
        let base = content
            .labelsHidden()
            .controlSize(size.controlSize)
            .buttonBorderShape(.capsule)
            .font(.body)
            .fontWeight(.regular)
            .foregroundStyle(.primary)
            .textCase(nil)
            .modifier(DroppyKitOptionalPickerTintModifier(tint: tint))

        if #available(macOS 27.0, *) {
            let picker = base
                .pickerStyle(.segmented)
                .fixedSize()
                .frame(minHeight: size.trackHeight)
            if usesFlat {
                picker
                    .background { flatTrack }
                    .background(DroppyKitSegmentedFirstMeasure())
                    .onHover(perform: updateHover)
            } else {
                picker
                    .background {
                        Capsule(style: .continuous)
                            .fill(hoverWashFill)
                            .opacity(isEnabled && isHovering ? 1 : 0)
                            .allowsHitTesting(false)
                    }
                    .glassEffect(resolvedGlass, in: Capsule(style: .continuous))
                    .background(DroppyKitSegmentedFirstMeasure())
                    .onHover(perform: updateHover)
            }
        } else if #available(macOS 26.0, *) {
            let picker = base
                .pickerStyle(.segmented)
                .fixedSize()
                .frame(minHeight: size.trackHeight)
            if usesFlat {
                picker
                    .background { flatTrack }
                    .background(DroppyKitSegmentedFirstMeasure())
                    .onHover(perform: updateHover)
            } else {
                picker
                    .background {
                        Capsule(style: .continuous)
                            .fill(hoverWashFill)
                            .opacity(isEnabled && isHovering ? 1 : 0)
                            .allowsHitTesting(false)
                    }
                    .glassEffect(resolvedGlass, in: Capsule(style: .continuous))
                    .background(DroppyKitSegmentedFirstMeasure())
                    .onHover(perform: updateHover)
            }
        } else {
            base
                .pickerStyle(.segmented)
                .fixedSize()
                .frame(minHeight: size.trackHeight)
        }
    }

    private func updateHover(_ hovering: Bool) {
        let next = hovering && isEnabled
        guard isHovering != next else { return }
        withAnimation(.easeOut(duration: 0.1)) {
            isHovering = next
        }
    }
}

public extension View {
    /// Styles a `Picker` as Droppy's native macOS Liquid Glass sliding capsule
    /// pill without forcing `.fixedSize()`, leaving width policy to the caller.
    ///
    /// Returning `ModifiedContent` via `modifier(_:)` preserves
    /// `settingsAccessoryIsPicker` reflection so Settings rows keep trailing
    /// intrinsic-width alignment.
    func droppyNativeSegmentedPickerStyle(controlSize: ControlSize = .regular) -> some View {
        modifier(DroppyKitNativeSegmentedPickerStyleModifier(size: DroppySegmentedPickerSize(controlSize: controlSize), tint: nil))
    }

    /// Styles a `Picker` as Droppy's native macOS Liquid Glass sliding capsule
    /// pill with an explicit accent tint.
    func droppyNativeSegmentedPickerStyle(controlSize: ControlSize = .regular, tint: Color?) -> some View {
        modifier(DroppyKitNativeSegmentedPickerStyleModifier(size: DroppySegmentedPickerSize(controlSize: controlSize), tint: tint))
    }

    /// Styles a `Picker` as Droppy's native macOS Liquid Glass sliding capsule
    /// pill using one of Droppy's standard height tiers and an optional tint.
    func droppyNativeSegmentedPickerStyle(size: DroppySegmentedPickerSize, tint: Color? = nil) -> some View {
        modifier(DroppyKitNativeSegmentedPickerStyleModifier(size: size, tint: tint))
    }
}

// MARK: - A dropdown anywhere (DroppyKit 1.30.0)

/// One value out of a short list, as the dropdown every Droppy pop-up is
/// (DroppyKit 1.30.0): the chosen option's symbol and title with the round
/// chevron badge, opening Droppy's Liquid menu with every option's symbol
/// and the chosen one's checkmark at the trailing edge.
///
/// ``settingsUnifiedPickerRow(title:subtitle:icon:iconColor:options:accessibilityLabel:groupPosition:isEnabled:isSelected:action:content:)``
/// is the same pop-up as a whole Settings row; use this one where the choice
/// is not a row of its own: a toolbar, a droplet's panel, a popover, inside
/// a ``DropletControlRow``.
///
/// ```swift
/// DropletLiquidMenuPicker("Units", selection: $units, options: [
///     SettingsPickerOption(id: Units.metric, title: "Metric", icon: "ruler.fill"),
///     SettingsPickerOption(id: Units.imperial, title: "Imperial", icon: "flag.fill"),
/// ])
/// ```
///
/// Inside Droppy the menu is Droppy's own; in the harness and previews it is
/// AppKit's pop-up menu. A disabled option is dimmed and refused.
///
/// Available from DroppyKit 1.30.0; it needs a Droppy that embeds 1.30.0.
public struct DropletLiquidMenuPicker<ID: Hashable>: View {
    private let title: String
    private let options: [SettingsPickerOption<ID>]
    private let selection: Binding<ID>
    private let attachment: DropletLiquidMenuAttachment
    private let isEnabled: (ID) -> Bool

    /// Creates the dropdown.
    /// - Parameters:
    ///   - title: What the choice is, for VoiceOver ("Units").
    ///   - selection: The chosen option's id.
    ///   - options: Every option with its SF Symbol, leading to trailing.
    ///   - attachment: The corner the menu grows from; `.automatic` lets
    ///     Droppy decide (away from the notch or the island on the shelf).
    ///   - isEnabled: Per-option enablement.
    public init(
        _ title: String,
        selection: Binding<ID>,
        options: [SettingsPickerOption<ID>],
        attachment: DropletLiquidMenuAttachment = .automatic,
        isEnabled: @escaping (ID) -> Bool = { _ in true }
    ) {
        self.title = title
        self.selection = selection
        self.options = options
        self.attachment = attachment
        self.isEnabled = isEnabled
    }

    private var chosen: SettingsPickerOption<ID>? {
        options.first { $0.id == selection.wrappedValue }
    }

    public var body: some View {
        if let makeHostButton = DroppyKitSurfaceBridge.liquidMenuButtonProvider {
            let options = self.options
            let selection = self.selection
            let isEnabled = self.isEnabled
            let chosen = self.chosen
            makeHostButton(
                DropletLiquidMenuButtonConfiguration(
                    title: title,
                    attachment: attachment,
                    items: {
                        options.enumerated().map { index, option in
                            DropletLiquidMenuItem(
                                id: "option.\(index)",
                                title: option.title,
                                systemImage: option.icon.isEmpty ? nil : option.icon,
                                isSelected: option.id == selection.wrappedValue,
                                isEnabled: isEnabled(option.id),
                                action: {
                                    guard isEnabled(option.id), option.id != selection.wrappedValue else { return }
                                    selection.wrappedValue = option.id
                                }
                            )
                        }
                    },
                    label: {
                        AnyView(
                            SettingsLiquidMenuFaceLabel(
                                title: chosen?.title ?? "",
                                icon: chosen.flatMap { $0.icon.isEmpty ? nil : $0.icon },
                                swatch: nil
                            )
                        )
                    }
                )
            )
            .fixedSize()
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityValue(Text(verbatim: chosen?.title ?? ""))
        } else {
            let options = self.options
            let selection = self.selection
            SettingsNativePopUp(
                options: options.map(\.id),
                title: { id in options.first { $0.id == id }?.title ?? "" },
                isEnabled: isEnabled,
                isSelected: { $0 == selection.wrappedValue },
                accessibilityLabel: title,
                select: { selection.wrappedValue = $0 }
            )
            .fixedSize()
        }
    }
}

// MARK: - The sliding glass bar (DroppyKit 1.30.0)

/// One segment of a ``DropletGlassTabBar`` (DroppyKit 1.30.0).
public struct DropletGlassTabBarItem<ID: Hashable>: Identifiable {
    /// The segment's identity value.
    public let id: ID
    /// Its name, sentence case: shown when ``showsTitle``, and always what
    /// VoiceOver reads and the tooltip shows.
    public let title: String
    /// Its SF Symbol, drawn filled where the symbol has a filled variant.
    public let systemImage: String?
    /// Shows the title in the segment, beside the symbol if there is one.
    /// A segment without a symbol always shows its title.
    public let showsTitle: Bool
    /// A count on the segment's shoulder; `nil` or 0 draws none.
    public let badge: Int?
    /// Whether the segment can be chosen.
    public let isEnabled: Bool

    /// Creates a segment.
    public init(
        id: ID,
        title: String,
        systemImage: String? = nil,
        showsTitle: Bool = false,
        badge: Int? = nil,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.showsTitle = showsTitle
        self.badge = badge
        self.isEnabled = isEnabled
    }
}

/// Droppy's one sliding glass bar, for a droplet (DroppyKit 1.30.0): macOS's
/// own segmented control, whose segments light under the pointer and whose
/// Liquid Glass bubble slides between them while you press and drag, the bar
/// at the foot of Droppy's Command Center, About and Theming.
///
/// Inside Droppy it is that bar itself, drawn by the host (badges, the glass
/// backdrop for a bar floating over content, scrolling when the segments
/// outgrow the room); in the harness and previews it is the same native
/// control through ``SwiftUI/View/droppyNativeSegmentedPickerStyle(size:tint:)``.
/// A `nil` selection lights no segment, for a bar whose segments open
/// something.
///
/// ```swift
/// DropletGlassTabBar("Section", items: [
///     DropletGlassTabBarItem(id: Section.today, title: "Today", systemImage: "sun.max.fill"),
///     DropletGlassTabBarItem(id: Section.week, title: "This week", systemImage: "calendar"),
///     DropletGlassTabBarItem(id: Section.inbox, title: "Inbox", systemImage: "tray.fill", badge: unread),
/// ], selection: $section)
/// ```
///
/// On the shelf, a mode switch in a widget's header may be this bar at
/// `size: .header` (28pt, Droppy's Calculator and Agents); a choice in a
/// widget's body is ``DroppyWashChoiceButtonStyle``'s pills. A switch of
/// words in a Settings row is a `Picker` with
/// ``SwiftUI/View/droppyNativeSegmentedPickerStyle(size:tint:)``.
///
/// Available from DroppyKit 1.30.0; it needs a Droppy that embeds 1.30.0.
public struct DropletGlassTabBar<ID: Hashable>: View {
    private let title: String
    private let items: [DropletGlassTabBarItem<ID>]
    private let selection: Binding<ID?>
    private let size: DroppySegmentedPickerSize
    private let floatsOverContent: Bool

    /// Creates the bar.
    /// - Parameters:
    ///   - title: What the bar switches, for VoiceOver ("Section").
    ///   - items: The segments, leading to trailing.
    ///   - selection: The chosen segment, or `nil` for none.
    ///   - size: The height tier, the height of the buttons beside it:
    ///     `.toolbar` 36pt (a panel's or a page's bar), `.header` 28pt,
    ///     `.compact` 24pt.
    ///   - floatsOverContent: The bar floats over art or content (a panel's
    ///     foot): Droppy puts a Liquid Glass capsule behind it.
    public init(
        _ title: String,
        items: [DropletGlassTabBarItem<ID>],
        selection: Binding<ID?>,
        size: DroppySegmentedPickerSize = .toolbar,
        floatsOverContent: Bool = false
    ) {
        self.title = title
        self.items = items
        self.selection = selection
        self.size = size
        self.floatsOverContent = floatsOverContent
    }

    public var body: some View {
        if let makeHostBar = DroppyKitSurfaceBridge.glassTabBarProvider {
            makeHostBar(configuration)
        } else {
            Picker(selection: selection) {
                ForEach(items) { item in
                    segmentLabel(item)
                        .help(item.title)
                        .accessibilityLabel(Text(verbatim: item.title))
                        .tag(Optional(item.id))
                }
            } label: {
                Text(verbatim: title)
            }
            .droppyNativeSegmentedPickerStyle(size: size)
        }
    }

    @ViewBuilder
    private func segmentLabel(_ item: DropletGlassTabBarItem<ID>) -> some View {
        if let systemImage = item.systemImage, !systemImage.isEmpty {
            if item.showsTitle {
                Label(item.title, systemImage: systemImage)
            } else {
                Image(systemName: systemImage)
            }
        } else {
            Text(verbatim: item.title)
        }
    }

    private var configuration: DropletGlassTabBarConfiguration {
        let items = self.items
        let selection = self.selection
        return DropletGlassTabBarConfiguration(
            title: title,
            segments: items.map { item in
                let hasSymbol = !(item.systemImage ?? "").isEmpty
                return DropletGlassTabBarSegment(
                    id: AnyHashable(item.id),
                    title: item.title,
                    systemImage: hasSymbol ? item.systemImage : nil,
                    showsTitle: item.showsTitle || !hasSymbol,
                    badge: item.badge,
                    isEnabled: item.isEnabled
                )
            },
            selection: Binding<AnyHashable?>(
                get: { selection.wrappedValue.map { AnyHashable($0) } },
                set: { newValue in
                    guard let newValue else {
                        selection.wrappedValue = nil
                        return
                    }
                    if let match = items.first(where: { AnyHashable($0.id) == newValue }) {
                        selection.wrappedValue = match.id
                    }
                }
            ),
            size: size,
            floatsOverContent: floatsOverContent
        )
    }
}

/// One segment as the host draws it (DroppyKit 1.30.0): the type-erased
/// ``DropletGlassTabBarItem``. Hosts read it.
public struct DropletGlassTabBarSegment {
    public let id: AnyHashable
    public let title: String
    public let systemImage: String?
    public let showsTitle: Bool
    public let badge: Int?
    public let isEnabled: Bool

    public init(id: AnyHashable, title: String, systemImage: String?, showsTitle: Bool, badge: Int?, isEnabled: Bool) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.showsTitle = showsTitle
        self.badge = badge
        self.isEnabled = isEnabled
    }
}

/// What ``DropletGlassTabBar`` hands the host to draw (DroppyKit 1.30.0).
public struct DropletGlassTabBarConfiguration {
    public let title: String
    public let segments: [DropletGlassTabBarSegment]
    public let selection: Binding<AnyHashable?>
    public let size: DroppySegmentedPickerSize
    public let floatsOverContent: Bool

    public init(
        title: String,
        segments: [DropletGlassTabBarSegment],
        selection: Binding<AnyHashable?>,
        size: DroppySegmentedPickerSize,
        floatsOverContent: Bool
    ) {
        self.title = title
        self.segments = segments
        self.selection = selection
        self.size = size
        self.floatsOverContent = floatsOverContent
    }
}

public extension DroppyKitSurfaceBridge {
    /// The host's sliding glass bar for a ``DropletGlassTabBar``. `nil`
    /// outside Droppy, where the bar is the native control on its own.
    @MainActor private(set) static var glassTabBarProvider:
        (@MainActor (DropletGlassTabBarConfiguration) -> AnyView)?

    /// Installs the host's bar. **Host processes only**, once, at launch,
    /// before any droplet is loaded (DroppyKit 1.30.0).
    ///
    /// - Returns: `true` when this call installed it, `false` when one was
    ///   already installed and nothing changed.
    @MainActor
    @discardableResult
    static func installGlassTabBarProvider(
        _ provider: @escaping @MainActor (DropletGlassTabBarConfiguration) -> AnyView
    ) -> Bool {
        guard glassTabBarProvider == nil else { return false }
        glassTabBarProvider = provider
        return true
    }
}
