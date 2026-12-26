//
//  SettingsSlider.swift
//  DroppyKit
//
//  What a Droppy settings slider row carries besides the slider, copied
//  from the app (`EditableNumericPill` and `sliderArrowKeyAdjust` in
//  Droppy/UI/DesignSystem/SharedComponents.swift): the value pill you can
//  click and type an exact number into, the arrow keys on the row with a
//  self-accelerating repeat while held, and the haptics both knock with.
//
//  The slider itself is SwiftUI's `Slider`, in both modes of
//  ``DropletSliderRow``: it is the control System Settings' grouped Form
//  draws, and since Settings became that Form a slider row has to be that
//  slider on one line beside its title to be indistinguishable from the
//  native rows around it. The step is applied by snapping the bound value,
//  never passed as `Slider(step:)`, because that draws a tick mark per step
//  and nothing in Droppy's settings has ticks.
//
//  Until 1.9.0 the legacy row hosted an `NSSlider` of its own here, for
//  scroll performance (SwiftUI's bridge re-syncs on every scroll frame that
//  re-evaluates the hosted tree). That control left with the two-line row
//  it drew; the native row never used it, and a legacy pane now renders the
//  native row's shape.
//

import AppKit
import SwiftUI

// MARK: - Haptics

/// The knock a slider makes, on the host's terms.
///
/// Droppy's own `HapticFeedback` is not reachable from here, and a droplet
/// runs inside Droppy, so this reads the same `enableHapticFeedback`
/// preference the app writes from Settings and performs the same patterns.
/// A user who switched haptics off gets none from a droplet either.
///
/// The app also arbitrates between a row's value observer and its affordances
/// so one change cannot knock twice. There is no observer here: this row's
/// affordances are the only callers, so they pulse directly.
enum SettingsSliderHaptics {
    private static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: "enableHapticFeedback") as? Bool ?? true
    }

    /// Rate-limits continuous drag ticks to ~25 Hz (40 ms) so 120 Hz sliders
    /// never saturate the synchronous `NSHapticFeedbackManager` Taptic Engine
    /// IPC queue.
    private nonisolated(unsafe) static var lastTickUptime: TimeInterval = -.infinity
    private static let tickMinimumInterval: TimeInterval = 0.04

    /// A step passed under the thumb, a typed value landed, a key nudged.
    static func tick() {
        guard isEnabled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastTickUptime >= tickMinimumInterval else { return }
        lastTickUptime = now
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    /// The end of the range: stronger, because it says you cannot go further.
    static func endpoint() {
        guard isEnabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

// MARK: - Sizing

/// Answers SwiftUI's measurement for a hosted AppKit view without reaching
/// `NSView.fittingSize`. Mirror of the host's `DroppyPlatformViewSizing`.
enum SettingsPlatformViewSizing {
    /// A view with a real `intrinsicContentSize`. Where the view hugs its
    /// content at `.defaultHigh` or above (every NSControl's vertical axis, so
    /// a slider keeps its control height) the answer is the intrinsic size and
    /// the proposal is ignored; where it hugs loosely it grows into a larger
    /// finite proposal, and it never shrinks below the intrinsic size.
    ///
    /// Growing on every axis is not a safe simplification: in a settings stack
    /// the proposal is the rest of the card, so a slider took hundreds of
    /// points with its thumb floating mid-void.
    static func intrinsic(_ proposal: ProposedViewSize, of view: NSView) -> CGSize {
        let intrinsicSize = view.intrinsicContentSize
        return CGSize(
            width: axis(
                proposal.width,
                intrinsic: intrinsicSize.width,
                hugs: view.contentHuggingPriority(for: .horizontal) >= .defaultHigh
            ),
            height: axis(
                proposal.height,
                intrinsic: intrinsicSize.height,
                hugs: view.contentHuggingPriority(for: .vertical) >= .defaultHigh
            )
        )
    }

    private static func axis(_ proposed: CGFloat?, intrinsic: CGFloat, hugs: Bool) -> CGFloat {
        let intrinsic = intrinsic == NSView.noIntrinsicMetric ? nil : finite(intrinsic)
        guard let proposed = finite(proposed) else { return intrinsic ?? 0 }
        guard let intrinsic else { return proposed }
        return hugs ? intrinsic : max(proposed, intrinsic)
    }

    private static func finite(_ value: CGFloat?) -> CGFloat? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }
}

// MARK: - The value pill

/// Click-to-type numeric pill, the value chip on every Droppy settings slider.
///
/// Idle it is ``DropletValuePill`` exactly; clicked it becomes an inline text
/// field. Return or focus loss parses the text, clamps it to the range, snaps
/// it to the nearest step and applies it; Escape cancels.
struct SettingsEditableNumericPill<V: BinaryFloatingPoint>: View where V.Stride: BinaryFloatingPoint {
    /// Pre-formatted display string, used while idle. The field shows the
    /// underlying number instead.
    let displayText: String
    @Binding var value: V
    let range: ClosedRange<V>
    let step: V.Stride
    var minWidth: CGFloat?
    var alignment: HorizontalAlignment = .center

    @State private var isEditing = false
    @State private var draftText = ""
    @State private var isHovering = false
    /// The widest the idle label has been. It only grows, so the pill stops
    /// changing width once it has shown its widest value, and the slider
    /// beside it stops resizing under the pointer mid-drag (the host's
    /// Trench ca96afef, "3 s" to "3.5 s").
    @State private var labelFloor: CGFloat = 0
    /// Non-invalidating storage for the widest idle pill width (button chrome
    /// included), read only when opening the inline editor field.
    @State private var widthBox = NumericPillWidthBox()

    /// The caller's minimum or the widest label so far, whichever is larger;
    /// nil until either exists, so the label keeps its own size until then.
    private var labelMinWidth: CGFloat? {
        let minimum = max(minWidth ?? 0, labelFloor)
        return minimum > 0 ? minimum : nil
    }

    /// The number as the field should show it: whole where the step is whole,
    /// otherwise as many decimals as the step's magnitude needs.
    private var defaultDraft: String {
        let stepDouble = Double(step)
        let valueDouble = Double(value)
        let decimals: Int
        if stepDouble >= 1, stepDouble == stepDouble.rounded() {
            if let whole = Int(exactly: valueDouble.rounded()) { return String(whole) }
            // A valid floating-point slider value can exceed Int's range.
            decimals = 0
        } else if stepDouble >= 0.1 { decimals = 1 }
        else if stepDouble >= 0.01 { decimals = 2 }
        else { decimals = 3 }
        return valueDouble.formatted(
            .number
                .precision(.fractionLength(decimals))
                .grouping(.never)
                .locale(.autoupdatingCurrent)
        )
    }

    var body: some View {
        Group {
            if isEditing {
                editorField
            } else {
                idlePill
            }
        }
    }

    /// A native bordered button carrying the value, the way the host's slider
    /// rows show theirs (Jordy, on the capsule this replaced: "it's like a
    /// capsule thing, like a custom thing, fix that. we said native only!
    /// also for sdk").
    private var idlePill: some View {
        Button(action: beginEditing) {
            Text(displayText)
                .monospacedDigit()
                // One line, whatever the unit says: the slider gives up
                // width before the value truncates ("140 words a minute").
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                // Measured before the frame, so this is the label's own
                // width. Grow-only and guarded against subpixel jitter so it
                // never feeds back into itself or churns mid-drag.
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { width in
                    if width > labelFloor + 0.5 { labelFloor = width }
                }
                .frame(minWidth: labelMinWidth, alignment: Alignment(horizontal: alignment, vertical: .center))
        }
        .dropletSettingsButton(compact: true)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if width > widthBox.idleWidth { widthBox.idleWidth = width }
        }
        .help("Click to type a value, or use the arrow keys")
    }

    private var editorField: some View {
        SettingsNumericPillField(
            text: draftText,
            alignment: alignment,
            height: 24,
            onTextChange: { updated in
                if draftText != updated {
                    draftText = updated
                }
            },
            onCommit: { committed in
                commit(text: committed)
            },
            onCancel: {
                cancel()
            }
        )
        .dropletGlassTextField(height: 24, leadingInset: 5, trailingInset: 5)
        // The idle pill's slot, not a share of the row, so opening the
        // field does not shrink the slider beside it.
        .frame(width: widthBox.idleWidth > 0 ? widthBox.idleWidth : nil)
        .frame(minWidth: minWidth, alignment: Alignment(horizontal: alignment, vertical: .center))
        .onAppear {
            draftText = defaultDraft
        }
        // The slider or the arrow keys moved the value while the field
        // is open. Show that value, or the stale draft stays on screen
        // and Return or focus loss commits it back over the drag.
        .onChange(of: value) { _, _ in
            draftText = defaultDraft
        }
    }

    private func beginEditing() {
        draftText = defaultDraft
        isEditing = true
        SettingsSliderHaptics.tick()
    }

    private func commit(text rawText: String) {
        guard isEditing else { return }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        defer {
            isEditing = false
        }
        guard !text.isEmpty,
              let parsed = try? Double(text, format: .number.locale(.autoupdatingCurrent))
        else { return }
        let stepDouble = Double(step)
        let lower = Double(range.lowerBound)
        let upper = Double(range.upperBound)
        let clamped = min(max(parsed, lower), upper)
        let snapped = stepDouble > 0
            ? lower + (((clamped - lower) / stepDouble).rounded()) * stepDouble
            : clamped
        let final = V(min(max(snapped, lower), upper))
        guard final != value else { return }
        value = final
        if final == range.lowerBound || final == range.upperBound {
            SettingsSliderHaptics.endpoint()
        } else {
            SettingsSliderHaptics.tick()
        }
    }

    private func cancel() {
        isEditing = false
    }
}

/// Borderless text-field cell that vertically centers both idle drawing and
/// the active field editor (caret and blue selection highlight) inside the
/// 24pt Liquid Glass slider pill.
private final class VerticallyCenteredSettingsNumericPillCell: NSTextFieldCell {
    private var isComputingCenteredRect = false
    private var isApplyingEditorFrame = false

    private func centeredTextRect(forBounds rect: NSRect) -> NSRect {
        guard !isComputingCenteredRect else {
            return super.drawingRect(forBounds: rect)
        }
        isComputingCenteredRect = true
        defer { isComputingCenteredRect = false }

        var textRect = super.drawingRect(forBounds: rect)
        let idealHeight = super.cellSize(forBounds: rect).height
        let heightDelta = textRect.height - idealHeight
        if heightDelta > 0 {
            textRect.origin.y += (heightDelta * 2).rounded() / 4
            textRect.size.height = idealHeight
        }
        return textRect
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        if isApplyingEditorFrame {
            return rect
        }
        return centeredTextRect(forBounds: rect)
    }

    override func titleRect(forBounds rect: NSRect) -> NSRect {
        if isApplyingEditorFrame {
            return rect
        }
        return centeredTextRect(forBounds: rect)
    }

    override func edit(
        withFrame rect: NSRect,
        in controlView: NSView,
        editor textObj: NSText,
        delegate: Any?,
        event: NSEvent?
    ) {
        let centered = centeredTextRect(forBounds: rect)
        isApplyingEditorFrame = true
        defer { isApplyingEditorFrame = false }
        super.edit(
            withFrame: centered,
            in: controlView,
            editor: textObj,
            delegate: delegate,
            event: event
        )
    }

    override func select(
        withFrame rect: NSRect,
        in controlView: NSView,
        editor textObj: NSText,
        delegate: Any?,
        start selStart: Int,
        length selLength: Int
    ) {
        let centered = centeredTextRect(forBounds: rect)
        isApplyingEditorFrame = true
        defer { isApplyingEditorFrame = false }
        super.select(
            withFrame: centered,
            in: controlView,
            editor: textObj,
            delegate: delegate,
            start: selStart,
            length: selLength
        )
    }
}

/// Borderless native `NSTextField` for `SettingsEditableNumericPill` that
/// focuses and selects its numeric draft on mount without SwiftUI `Form`
/// label-column or top-aligned field-editor offsets.
private final class SettingsNumericPillNSTextField: NSTextField {
    var insertionPointInk: NSColor = .labelColor
    private var didApplyAppearFocus = false

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !didApplyAppearFocus else { return }
        didApplyAppearFocus = true
        Task { @MainActor [weak self] in
            guard let self, let window = self.window else { return }
            if !window.isKeyWindow {
                window.makeKey()
            }
            guard window.makeFirstResponder(self) else { return }
            if let editor = self.currentEditor() as? NSTextView {
                editor.insertionPointColor = self.insertionPointInk
                editor.selectAll(nil)
            } else {
                self.selectText(nil)
            }
        }
    }
}

@MainActor
private struct SettingsNumericPillField: NSViewRepresentable {
    let text: String
    let alignment: HorizontalAlignment
    let height: CGFloat
    let onTextChange: @MainActor (String) -> Void
    let onCommit: @MainActor (String) -> Void
    let onCancel: @MainActor () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)

    private var resolvedAppearance: NSAppearance? {
        NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
    }

    private func resolvedInk(for appearance: NSAppearance?) -> NSColor {
        let effective = appearance ?? NSAppearance.currentDrawing()
        var resolved = NSColor.labelColor
        effective.performAsCurrentDrawingAppearance {
            resolved = NSColor.labelColor.usingColorSpace(.deviceRGB) ?? NSColor.labelColor
        }
        return resolved
    }

    private var nsAlignment: NSTextAlignment {
        if alignment == .leading { return .left }
        if alignment == .trailing { return .right }
        return .center
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onTextChange: onTextChange,
            onCommit: onCommit,
            onCancel: onCancel
        )
    }

    func makeNSView(context: Context) -> SettingsNumericPillNSTextField {
        // Direct `init(frame:)`, never bare `init()` (macOS 27 executor safety).
        let field = SettingsNumericPillNSTextField(frame: .zero)
        let centeredCell = VerticallyCenteredSettingsNumericPillCell(textCell: text)
        centeredCell.isEditable = true
        centeredCell.isSelectable = true
        centeredCell.isBordered = false
        centeredCell.isBezeled = false
        centeredCell.drawsBackground = false
        centeredCell.backgroundColor = .clear
        centeredCell.focusRingType = .none
        centeredCell.isScrollable = true
        centeredCell.wraps = false
        centeredCell.usesSingleLineMode = true
        field.cell = centeredCell

        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.backgroundColor = .clear
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.font = Self.font
        field.alignment = nsAlignment
        let appearance = resolvedAppearance
        field.appearance = appearance
        let ink = resolvedInk(for: appearance)
        field.textColor = ink
        field.insertionPointInk = ink
        field.stringValue = text
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: SettingsNumericPillNSTextField, context: Context) {
        context.coordinator.onTextChange = onTextChange
        context.coordinator.onCommit = onCommit
        context.coordinator.onCancel = onCancel

        let targetAppearance = resolvedAppearance
        if field.appearance?.name != targetAppearance?.name {
            field.appearance = targetAppearance
        }
        let ink = resolvedInk(for: targetAppearance)
        if field.textColor != ink {
            field.textColor = ink
        }
        field.insertionPointInk = ink
        if let editor = field.currentEditor() as? NSTextView, editor.insertionPointColor != ink {
            editor.insertionPointColor = ink
        }
        if field.alignment != nsAlignment {
            field.alignment = nsAlignment
        }
        let hasMarkedText = (field.currentEditor() as? NSTextView)?.hasMarkedText() == true
        if !hasMarkedText, field.stringValue != text {
            field.stringValue = text
            if let editor = field.currentEditor() as? NSTextView {
                if editor.string != text {
                    editor.string = text
                }
                editor.selectAll(nil)
            }
        }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: SettingsNumericPillNSTextField,
        context: Context
    ) -> CGSize? {
        let width: CGFloat
        if let proposedWidth = proposal.width, proposedWidth.isFinite, proposedWidth >= 0 {
            width = proposedWidth
        } else {
            let intrinsicWidth = nsView.intrinsicContentSize.width
            width = (intrinsicWidth != NSView.noIntrinsicMetric && intrinsicWidth.isFinite && intrinsicWidth > 0)
                ? intrinsicWidth
                : 44
        }
        let resolvedHeight: CGFloat
        if let proposedHeight = proposal.height, proposedHeight.isFinite, proposedHeight > 0 {
            resolvedHeight = proposedHeight
        } else {
            resolvedHeight = height
        }
        return CGSize(width: width, height: resolvedHeight)
    }

    static func dismantleNSView(_ nsView: SettingsNumericPillNSTextField, coordinator: Coordinator) {
        coordinator.didFinish = true
        nsView.delegate = nil
        if let window = nsView.window,
           let editor = nsView.currentEditor(),
           window.firstResponder === editor {
            window.makeFirstResponder(nil)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onTextChange: @MainActor (String) -> Void
        var onCommit: @MainActor (String) -> Void
        var onCancel: @MainActor () -> Void
        var didFinish = false

        init(
            onTextChange: @escaping @MainActor (String) -> Void,
            onCommit: @escaping @MainActor (String) -> Void,
            onCancel: @escaping @MainActor () -> Void
        ) {
            self.onTextChange = onTextChange
            self.onCommit = onCommit
            self.onCancel = onCancel
        }

        func controlTextDidChange(_ notification: Notification) {
            guard !didFinish, let field = notification.object as? NSTextField else { return }
            onTextChange(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                guard !didFinish else { return true }
                didFinish = true
                let committedText: String
                if let field = control as? NSTextField {
                    committedText = field.stringValue
                } else {
                    committedText = textView.string
                }
                onCommit(committedText)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                guard !didFinish else { return true }
                didFinish = true
                onCancel()
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard !didFinish, let field = notification.object as? NSTextField else { return }
            didFinish = true
            let committedText = field.stringValue
            let commit = onCommit
            Task { @MainActor in
                commit(committedText)
            }
        }
    }
}

private final class NumericPillWidthBox {
    var idleWidth: CGFloat = 0
}

// MARK: - Arrow keys

/// Arrow-key nudging for a slider row. Applied to the row, which is what makes
/// it tab-focusable.
///
/// A tap of the left or down arrow moves one step back, right or up one step
/// on, and Shift multiplies every step by ten. Holding past a short threshold
/// starts a self-accelerating repeat, so a key sweeps a wide range in a couple
/// of seconds. Endpoints knock; repeats stay silent so the trackpad does not
/// buzz while a key is held.
struct SettingsSliderArrowKeyModifier<V: BinaryFloatingPoint>: ViewModifier where V.Stride: BinaryFloatingPoint {
    @Binding var value: V
    let range: ClosedRange<V>
    let step: V.Stride

    @State private var holdState: HoldState?
    @FocusState private var rowFocused: Bool
    @Environment(\.controlActiveState) private var controlActiveState

    private struct HoldState: Equatable {
        let id: UUID
        let direction: Int
        let baseMultiplier: Int
    }

    func body(content: Content) -> some View {
        content
            .focusable(true)
            .focused($rowFocused)
            .focusEffectDisabled()
            .onKeyPress(
                keys: [.leftArrow, .downArrow, .rightArrow, .upArrow],
                phases: [.down, .up]
            ) { press in
                handle(press: press)
            }
            .task(id: holdState) {
                guard let state = holdState else { return }
                await runAcceleratingRepeat(state: state)
            }
            .onChange(of: rowFocused) { _, focused in
                if !focused { holdState = nil }
            }
            .onChange(of: controlActiveState) { _, state in
                if state == .inactive { holdState = nil }
            }
            .onDisappear { holdState = nil }
    }

    private func handle(press: KeyPress) -> KeyPress.Result {
        let direction: Int
        switch press.key {
        case .leftArrow, .downArrow: direction = -1
        case .rightArrow, .upArrow: direction = 1
        default: return .ignored
        }
        let baseMultiplier = press.modifiers.contains(.shift) ? 10 : 1

        switch press.phase {
        case .down:
            adjust(stepsCount: direction * baseMultiplier, silent: false)
            holdState = HoldState(id: UUID(), direction: direction, baseMultiplier: baseMultiplier)
        case .up:
            if let current = holdState, current.direction == direction {
                holdState = nil
            }
        default:
            break
        }
        return .handled
    }

    private func runAcceleratingRepeat(state: HoldState) async {
        // A pause first, so a quick tap never accelerates.
        try? await Task.sleep(nanoseconds: 350_000_000)
        guard !Task.isCancelled, holdState == state, rowFocused, controlActiveState != .inactive else { return }

        var ticks = 0
        while !Task.isCancelled, holdState == state, rowFocused, controlActiveState != .inactive {
            let multiplier: Int
            switch ticks {
            case 0..<14: multiplier = state.baseMultiplier
            case 14..<32: multiplier = state.baseMultiplier * 2
            case 32..<60: multiplier = state.baseMultiplier * 5
            default: multiplier = state.baseMultiplier * 10
            }
            adjust(stepsCount: state.direction * multiplier, silent: true)
            ticks += 1

            let delayNanoseconds: UInt64
            switch ticks {
            case 0..<10: delayNanoseconds = 33_000_000
            case 10..<25: delayNanoseconds = 22_000_000
            default: delayNanoseconds = 14_000_000
            }
            try? await Task.sleep(nanoseconds: delayNanoseconds)
        }
    }

    private func adjust(stepsCount: Int, silent: Bool) {
        let stepDouble = Double(step)
        guard stepDouble > 0 else { return }
        let proposed = Double(value) + Double(stepsCount) * stepDouble
        let lower = Double(range.lowerBound)
        let upper = Double(range.upperBound)
        let clamped = min(max(proposed, lower), upper)
        let final = V(clamped)
        if final == value {
            // No room left this way. Knock on a tap, stay quiet mid-hold.
            if !silent { SettingsSliderHaptics.endpoint() }
            return
        }
        value = final
        guard !silent else { return }
        if final == range.lowerBound || final == range.upperBound {
            SettingsSliderHaptics.endpoint()
        } else {
            SettingsSliderHaptics.tick()
        }
    }
}

extension View {
    /// Makes a slider row keyboard-adjustable with the arrow keys.
    func settingsSliderArrowKeys<V: BinaryFloatingPoint>(
        value: Binding<V>,
        range: ClosedRange<V>,
        step: V.Stride
    ) -> some View where V.Stride: BinaryFloatingPoint {
        modifier(SettingsSliderArrowKeyModifier(value: value, range: range, step: step))
    }
}
