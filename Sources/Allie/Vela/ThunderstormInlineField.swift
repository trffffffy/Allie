import DroppyKit
//
//  ThunderstormInlineField.swift
//  Droppy
//
//  The launcher's small text fields that are not its search field: the
//  filter of a searchable menu, and the fields of the argument bar. They are
//  AppKit fields of their own classes, so the panel can tell them from the
//  search field (`ThunderstormPanel.searchField(in:)` skips them, and the
//  keyboard reclaim hands the keyboard to the one that claims it).
//
//  Both wear the system's own chrome: an argument is a rounded text field
//  with the focus ring, a menu's filter a search field with its magnifier
//  and clear button. Nothing draws a box of its own around them. A dropdown
//  argument's arrows sit inside its field's bezel, where a pop-up keeps
//  them, and the field's text stops short of them (`trailingInset`).
//
//  Keys are not handled here. ThunderstormView's key monitor sees every key
//  first and decides (Tab, Return, Escape, Delete on an empty field, the
//  arrows); whatever it leaves is typing, and lands in the field.
//

import AppKit
import SwiftUI

/// A launcher field that is not the search field.
@MainActor
protocol ThunderstormInlineFieldView: NSTextField {
    var role: ThunderstormInlineField.Role { get }
    /// True while this field should hold the keyboard: the panel gives it
    /// back to this field when nothing else holds it.
    var claimsKeyboard: Bool { get }
}

final class ThunderstormInlineTextField: NSTextField, ThunderstormInlineFieldView {
    var role: ThunderstormInlineField.Role = .argument
    var claimsKeyboard = false
    var onFocus: (@MainActor () -> Void)?

    override class var cellClass: AnyClass? {
        get { ThunderstormInlineTextFieldCell.self }
        set {}
    }

    /// Room kept clear at the trailing end of the text, inside the bezel,
    /// for a glyph drawn there (a dropdown's arrows).
    var trailingInset: CGFloat {
        get { (cell as? ThunderstormInlineTextFieldCell)?.trailingInset ?? 0 }
        set {
            guard let cell = cell as? ThunderstormInlineTextFieldCell, cell.trailingInset != newValue else { return }
            cell.trailingInset = newValue
            needsDisplay = true
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }
}

/// An argument field's cell: the text stops short of the trailing end by
/// `trailingInset`, as a combo box's text stops short of its button. The
/// field editor is laid out from the same rectangle, so typed text stops
/// there too.
final class ThunderstormInlineTextFieldCell: NSTextFieldCell {
    var trailingInset: CGFloat = 0

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var drawing = super.drawingRect(forBounds: rect)
        let inset = min(trailingInset, max(0, drawing.width - 1))
        guard inset > 0 else { return drawing }
        drawing.size.width -= inset
        // Right to left, the trailing end is on the left.
        if controlView?.userInterfaceLayoutDirection == .rightToLeft {
            drawing.origin.x += inset
        }
        return drawing
    }
}

/// A searchable menu's filter: the system's search field.
final class ThunderstormInlineSearchField: NSSearchField, ThunderstormInlineFieldView {
    var role: ThunderstormInlineField.Role = .menuFilter
    var claimsKeyboard = false
    var onFocus: (@MainActor () -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }
}

final class ThunderstormInlineSecureField: NSSecureTextField, ThunderstormInlineFieldView {
    var role: ThunderstormInlineField.Role = .argument
    var claimsKeyboard = false
    var onFocus: (@MainActor () -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }
}

struct ThunderstormInlineField: NSViewRepresentable {
    enum Role {
        /// A searchable menu's filter.
        case menuFilter
        /// A field of the argument bar.
        case argument
    }

    @Binding var text: String
    var placeholder: String
    var role: Role
    /// Dots instead of letters. Fixed for the life of the field: give a
    /// field that changes kind a new identity.
    var isSecure = false
    /// When true the field takes the keyboard (once it is in a window) and
    /// claims it back whenever nothing else holds it.
    var isFocused = false
    /// A required value is missing: the placeholder turns red, beside the
    /// argument bar's warning glyph.
    var showsError = false
    /// Room the text leaves at the trailing end, inside the bezel, for a
    /// glyph the caller draws over it (a dropdown's arrows). Plain argument
    /// fields only.
    var trailingInset: CGFloat = 0
    var onFocus: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSTextField {
        // Direct `init(frame:)`: a bare `init()` round-trips through the @objc
        // `initWithFrame:` thunk (see `ThunderstormWindowDragRegion`).
        let field: NSTextField
        switch role {
        case .menuFilter:
            let search = ThunderstormInlineSearchField(frame: .zero)
            search.role = role
            search.onFocus = { [weak coordinator = context.coordinator] in coordinator?.parent.onFocus() }
            // Every keystroke and the clear button reach the binding.
            search.sendsSearchStringImmediately = true
            search.target = context.coordinator
            search.action = #selector(Coordinator.searchFieldChanged(_:))
            field = search
        case .argument:
            if isSecure {
                let secure = ThunderstormInlineSecureField(frame: .zero)
                secure.role = role
                secure.onFocus = { [weak coordinator = context.coordinator] in coordinator?.parent.onFocus() }
                field = secure
            } else {
                let plain = ThunderstormInlineTextField(frame: .zero)
                plain.role = role
                plain.onFocus = { [weak coordinator = context.coordinator] in coordinator?.parent.onFocus() }
                plain.trailingInset = trailingInset
                field = plain
            }
            // The system's rounded field, focus ring and all. Its height
            // follows the font (`sizeThatFits`); the bar's title pill
            // takes the same height.
            field.isBezeled = true
            field.bezelStyle = .roundedBezel
            field.controlSize = .small
            field.drawsBackground = true
            field.focusRingType = .default
        }
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.textColor = .labelColor
        field.font = .systemFont(ofSize: Self.pointSize(for: role))
        field.delegate = context.coordinator
        field.stringValue = text
        field.placeholderAttributedString = Self.placeholder(placeholder, role: role, showsError: showsError)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel(placeholder)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            if let editor = field.currentEditor() {
                // A field being edited keeps its edit: the text changes in
                // the editor, and the caret goes to the end.
                editor.string = text
                editor.selectedRange = NSRange(location: (text as NSString).length, length: 0)
            } else {
                field.stringValue = text
            }
        }
        if field.placeholderAttributedString?.string != placeholder || context.coordinator.showsError != showsError {
            context.coordinator.showsError = showsError
            field.placeholderAttributedString = Self.placeholder(placeholder, role: role, showsError: showsError)
            field.setAccessibilityLabel(placeholder)
        }
        if let inline = field as? ThunderstormInlineTextField {
            inline.claimsKeyboard = isFocused
            inline.trailingInset = trailingInset
        } else if let inline = field as? ThunderstormInlineSecureField {
            inline.claimsKeyboard = isFocused
        } else if let inline = field as? ThunderstormInlineSearchField {
            inline.claimsKeyboard = isFocused
        }
        if isFocused {
            Self.focus(field)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        // The bezel's own height, as AppKit works it out for the font.
        let intrinsic = nsView.intrinsicContentSize.height
        let height = intrinsic > 0
            ? ceil(intrinsic)
            : ceil(NSFont.systemFont(ofSize: Self.pointSize(for: role)).boundingRectForFont.height)
        return CGSize(width: proposal.width ?? 120, height: height)
    }

    /// An argument is the system's small control size; a menu's filter
    /// keeps the launcher's field size. Both follow its launcher size.
    private static func pointSize(for role: Role) -> CGFloat {
        switch role {
        case .argument: ThunderstormStyle.scaled(NSFont.systemFontSize(for: .small))
        case .menuFilter: ThunderstormStyle.Fonts.inlineFieldPointSize
        }
    }

    /// Puts the keyboard in `field` on the next turn (never inside a view
    /// update), unless it already has it.
    private static func focus(_ field: NSTextField) {
        guard !isEditing(field) else { return }
        DispatchQueue.main.async { [weak field] in
            guard let field, let window = field.window, !isEditing(field) else { return }
            window.makeFirstResponder(field)
            // The text stays as it is, the caret after it.
            if let editor = field.currentEditor() {
                let end = (editor.string as NSString).length
                editor.selectedRange = NSRange(location: end, length: 0)
            }
        }
    }

    private static func isEditing(_ field: NSTextField) -> Bool {
        guard let editor = field.currentEditor() else { return false }
        return field.window?.firstResponder === editor
    }

    private static func placeholder(_ text: String, role: Role, showsError: Bool) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .foregroundColor: showsError ? NSColor.systemRed : NSColor.placeholderTextColor,
            .font: NSFont.systemFont(ofSize: pointSize(for: role)),
        ])
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate, NSSearchFieldDelegate {
        var parent: ThunderstormInlineField
        /// What the placeholder was last drawn for.
        var showsError = false

        init(parent: ThunderstormInlineField) {
            self.parent = parent
            showsError = parent.showsError
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let value = field.stringValue
            if parent.text != value { parent.text = value }
        }

        /// The search field's action: typing, and its clear button, which
        /// changes the text without a text-change notice.
        @objc func searchFieldChanged(_ sender: NSTextField) {
            let value = sender.stringValue
            if parent.text != value { parent.text = value }
        }
    }
}
