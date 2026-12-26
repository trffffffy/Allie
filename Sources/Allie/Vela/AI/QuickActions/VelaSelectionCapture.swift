import DroppyKit
//
//  ThunderstormSelectionCapture.swift
//  Droppy
//
//  The text a quick action works on, and the way its result goes back.
//
//  Reading the selection:
//  1. Through Accessibility: the focused element of the app in front and
//     its selected text, read off the main thread with one deadline for
//     the whole read, so a busy app never stalls Droppy. Accessibility is
//     asked for the first time an action runs, never before.
//  2. When the app does not say (many web views and editors do not), by
//     copying it: a ⌘C typed for the user, the text read from the
//     clipboard, and the clipboard put back exactly as it was, every item
//     and every type. The copy is kept out of Droppy's clipboard history.
//     When the app says plainly that nothing is selected, nothing is
//     copied: an editor that copies the whole line on an empty selection
//     never hands an action a line nobody chose.
//  3. In one of Droppy's own windows (a note), straight from its text view.
//
//  It refuses in a password field, while secure input is on (macOS keeps
//  every keystroke from other apps then), and inside the launcher or the
//  quick action panel itself.
//
//  Putting a result back re-activates the app it came from when another app
//  came forward meanwhile, and pastes through Thunderstorm's own paste path
//  (`ThunderstormTextInsertion`), which restores the clipboard afterwards.
//  When that cannot work the caller copies the result and says so.
//

import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Where a selection was read, and where its result goes back.
@MainActor
final class ThunderstormSelectionTarget {
    enum Source: Equatable {
        case accessibility
        case copy
        /// One of Droppy's own text views.
        case droppy
    }

    let source: Source
    let application: NSRunningApplication?
    /// For a selection in one of Droppy's own windows.
    weak var textView: NSTextView?
    let range: NSRange?
    /// The selection on screen, in AppKit's coordinates, when the app says.
    let screenRect: CGRect?
    let focus: ThunderstormSelectionFocus?
    let originalText: String?

    init(source: Source, application: NSRunningApplication?, textView: NSTextView? = nil, range: NSRange? = nil, screenRect: CGRect?, focus: ThunderstormSelectionFocus? = nil, originalText: String? = nil) {
        self.source = source
        self.application = application
        self.textView = textView
        self.range = range
        self.screenRect = screenRect
        self.focus = focus
        self.originalText = originalText
    }

    var applicationName: String {
        application?.localizedName ?? "Allie"
    }

    /// Whether the app it came from is still the one in front.
    var isFrontmost: Bool {
        if source == .droppy { return textView?.window != nil }
        guard let application, !application.isTerminated else { return false }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier
    }
}

/// Immutable remote Accessibility identity, carried from the worker read to
/// the main actor. No mutable Swift state crosses the boundary.
final class ThunderstormSelectionFocus: @unchecked Sendable {
    let element: AXUIElement
    let range: CFRange?

    init(element: AXUIElement, range: CFRange?) {
        self.element = element
        self.range = range
    }

    func matches(_ other: ThunderstormSelectionFocus) -> Bool {
        guard CFEqual(element, other.element), let range, let otherRange = other.range else { return false }
        return range.location == otherRange.location && range.length == otherRange.length
    }
}

struct ThunderstormCapturedSelection {
    let text: String
    let target: ThunderstormSelectionTarget
}

enum ThunderstormSelectionFailure: Error, Equatable {
    case secureInput
    case secureField
    case insideDroppy
    case needsAccessibility
    case nothingSelected

    var message: String {
        switch self {
        case .secureInput: return String(localized: "Secure input is on, so the selection cannot be read.")
        case .secureField: return String(localized: "Quick actions never read password fields.")
        case .insideDroppy: return String(localized: "Select text in another app first.")
        case .needsAccessibility: return String(localized: "Allow Allie in Accessibility to read the selected text.")
        case .nothingSelected: return String(localized: "Select some text first.")
        }
    }
}

@MainActor
enum ThunderstormSelectionCapture {
    /// How long one Accessibility request may take.
    private nonisolated static let timeout: Float = 0.25
    /// How long the whole read may take before the app is taken not to say.
    private nonisolated static let deadline: TimeInterval = 0.3

    // MARK: Reading

    static func capture() async -> Result<ThunderstormCapturedSelection, ThunderstormSelectionFailure> {
        if IsSecureEventInputEnabled() { return .failure(.secureInput) }
        guard let front = NSWorkspace.shared.frontmostApplication else { return .failure(.nothingSelected) }
        if front.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return captureInDroppy()
        }

        guard AXIsProcessTrusted() else {
            // The first time, macOS asks; after that the pill's Open
            // Settings takes the user there.
            PermissionManager.shared.requestAccessibility(context: .userInitiated)
            return .failure(.needsAccessibility)
        }

        switch await readAccessibility(of: front) {
        case .secure:
            return .failure(.secureField)
        case .selected(let text, let rect, let focus):
            return .success(ThunderstormCapturedSelection(
                text: text,
                target: ThunderstormSelectionTarget(source: .accessibility, application: front, screenRect: rect, focus: focus, originalText: text)
            ))
        case .nothingSelected:
            return .failure(.nothingSelected)
        case .unknown(let rect, let focus):
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front.processIdentifier,
                  let text = await copySelection(in: front) else { return .failure(.nothingSelected) }
            return .success(ThunderstormCapturedSelection(
                text: text,
                target: ThunderstormSelectionTarget(source: .copy, application: front, screenRect: rect, focus: focus, originalText: text)
            ))
        }
    }

    /// The selected text of `application` through Accessibility alone, with
    /// no keystroke: whether running an action from the launcher has
    /// something to work on in the app behind it.
    static func accessibilitySelection(in application: NSRunningApplication) async -> String? {
        guard AXIsProcessTrusted(),
              application.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              case .selected(let text, _, _) = await readAccessibility(of: application) else { return nil }
        return text
    }

    private enum AccessibilityReading: Sendable {
        case selected(String, CGRect?, ThunderstormSelectionFocus)
        case secure
        /// A text element that says no text is selected.
        case nothingSelected
        /// The app does not say; the rect is the caret's place when known.
        case unknown(CGRect?, ThunderstormSelectionFocus?)
    }

    /// The read below, on a thread of its own: a slow app's answers never
    /// hold the main thread, and past the deadline the app is taken not to
    /// say (the copy fallback still works for it).
    private static func readAccessibility(of application: NSRunningApplication) async -> AccessibilityReading {
        let pid = application.processIdentifier
        // Never Droppy itself: the request would wait on its own main thread.
        guard pid != ProcessInfo.processInfo.processIdentifier else { return .unknown(nil, nil) }
        let mainHeight = NSScreen.screens.first?.frame.height
        let deadline = Self.deadline
        return await withOneShotContinuation { (continuation: OneShotContinuation<AccessibilityReading, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let reading = Self.readAccessibility(pid: pid, mainScreenHeight: mainHeight)
                // Past the deadline nobody waits for it any more: an expected
                // end, not the repeated callback the continuation logs.
                guard !continuation.isResumed else { return }
                continuation.resume(returning: reading)
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + deadline) {
                guard !continuation.isResumed else { return }
                continuation.resume(returning: .unknown(nil, nil))
            }
        }
    }

    private nonisolated static func readAccessibility(pid: pid_t, mainScreenHeight: CGFloat?) -> AccessibilityReading {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, timeout)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return .unknown(nil, nil) }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, timeout)

        let role = stringAttribute(kAXRoleAttribute, of: element)
        let subrole = stringAttribute(kAXSubroleAttribute, of: element)
        if subrole == kAXSecureTextFieldSubrole || role == "AXSecureTextField" {
            return .secure
        }

        let rect = selectionRect(of: element, mainScreenHeight: mainScreenHeight)
        let focus = ThunderstormSelectionFocus(element: element, range: selectedRange(of: element))
        var selected: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selected)
        if status == .success, let text = selected as? String, !text.isEmpty {
            return .selected(text, rect, focus)
        }
        let textRoles: Set<String> = [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole]
        if status == .success, let role, textRoles.contains(role), selectedLength(of: element) == 0 {
            return .nothingSelected
        }
        return .unknown(rect, focus)
    }

    private nonisolated static func stringAttribute(_ attribute: String, of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private nonisolated static func selectedLength(of element: AXUIElement) -> Int? {
        selectedRange(of: element)?.length
    }

    private nonisolated static func selectedRange(of element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return range
    }

    /// Where the selection is on screen, in AppKit's coordinates.
    private nonisolated static func selectionRect(of element: AXUIElement, mainScreenHeight: CGFloat?) -> CGRect? {
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID() else { return nil }
        var boundsValue: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &boundsValue
        ) == .success, let boundsValue, CFGetTypeID(boundsValue) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(boundsValue as! AXValue, .cgRect, &rect),
              rect.height > 0, rect.height < 4000, rect.width < 8000 else { return nil }
        // Accessibility measures from the top of the main display.
        guard let mainHeight = mainScreenHeight else { return nil }
        return CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: max(rect.width, 1), height: rect.height)
    }

    /// A result belongs to the same field and unchanged selected text. If an
    /// app cannot prove that identity, the caller offers the copied result.
    static func stillSelectsOriginalText(at target: ThunderstormSelectionTarget) async -> Bool {
        guard let application = target.application, let expectedFocus = target.focus,
              let originalText = target.originalText,
              case .selected(let text, _, let focus) = await readAccessibility(of: application) else { return false }
        return expectedFocus.matches(focus) && text == originalText
    }

    // MARK: Copying

    /// Copies the selection of the app in front with a ⌘C and puts the
    /// clipboard back as it was. Nil when nothing was copied.
    private static func copySelection(in application: NSRunningApplication) async -> String? {
        await waitForModifierRelease()
        guard !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier else { return nil }

        let pasteboard = NSPasteboard.general
        let saved = VoiceTranscribeTextInserter.snapshotPasteboard(pasteboard)
        let before = pasteboard.changeCount
        // The clipboard monitor keeps off the pasteboard from the ⌘C until
        // the clipboard is back: what the app copies here is the user's
        // selection, never a copy for their history (or for Sync). Marking
        // it handled only after it landed left a window of up to 60 ms for
        // a poll to take it.
        let clipboard = ClipboardManager.shared
        clipboard.holdCaptureForSelfInitiatedCopy(for: 2)
        defer { clipboard.endSelfInitiatedCopyHold() }
        guard postCopy() else { return nil }

        // Up to half a second for the app to write.
        var changed = false
        for _ in 0..<25 {
            try? await Task.sleep(for: .milliseconds(20))
            if pasteboard.changeCount != before {
                changed = true
                break
            }
        }
        guard changed else { return nil }
        // An app that clears and then writes changes the count twice.
        try? await Task.sleep(for: .milliseconds(40))
        ClipboardManager.shared.markSelfInitiatedPasteboardWrite()
        let copied = pasteboard.string(forType: .string)

        // The user's clipboard, exactly as it was: every item, every type.
        VoiceTranscribeTextInserter.restore(saved, to: pasteboard)

        guard let copied, !copied.isEmpty else { return nil }
        return copied
    }

    /// ⌘C on the key that types C with ⌘ on the current keyboard layout.
    private static func postCopy() -> Bool {
        let keyCode = ThunderstormQuickActionKeys.commandKeyCode(typing: "c") ?? CGKeyCode(kVK_ANSI_C)
        let source = CGEventSource(stateID: .hidSystemState)
        guard let commandDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: true),
              let copyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let copyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false),
              let commandUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: false) else {
            return false
        }
        commandDown.flags = .maskCommand
        copyDown.flags = .maskCommand
        copyUp.flags = .maskCommand
        commandUp.flags = []
        // The snippet expander's tap knows these are not the user typing.
        for event in [commandDown, copyDown, copyUp, commandUp] {
            event.setIntegerValueField(.eventSourceUserData, value: ThunderstormTextInsertion.syntheticEventMarker)
        }
        // A Droppy hotkey bound to ⌘C must not fire on it.
        GlobalHotKey.suppressTriggers(keyCode: Int(keyCode), modifiers: NSEvent.ModifierFlags.command.rawValue)
        for event in [commandDown, copyDown, copyUp, commandUp] {
            event.post(tap: .cghidEventTap)
        }
        return true
    }

    /// Waits, briefly, until no modifier key is held: a hotkey's ⌥⇧ still
    /// down would turn the ⌘C or ⌘V typed for the user into another chord.
    static func waitForModifierRelease() async {
        let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        for _ in 0..<40 {
            if CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty { return }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    // MARK: Droppy's own windows

    private static func captureInDroppy() -> Result<ThunderstormCapturedSelection, ThunderstormSelectionFailure> {
        guard let window = NSApp.keyWindow,
              !(window is ThunderstormPanel),
              !(window is ThunderstormQuickActionPanel),
              let textView = window.firstResponder as? NSTextView else {
            return .failure(.insideDroppy)
        }
        if textView.delegate is NSSecureTextField { return .failure(.secureField) }
        let range = textView.selectedRange()
        let string = textView.string as NSString
        guard range.length > 0, NSMaxRange(range) <= string.length else { return .failure(.nothingSelected) }
        let rect = textView.firstRect(forCharacterRange: range, actualRange: nil)
        return .success(ThunderstormCapturedSelection(
            text: string.substring(with: range),
            target: ThunderstormSelectionTarget(
                source: .droppy,
                application: nil,
                textView: textView,
                range: range,
                screenRect: rect.isEmpty ? nil : rect,
                originalText: string.substring(with: range)
            )
        ))
    }
}

// MARK: - Putting the result back

@MainActor
enum ThunderstormSelectionReplacement {
    /// Puts `text` where the selection was. False when it cannot: the app
    /// quit or will not come forward, the text view is gone, Accessibility
    /// is off or secure input is on. The caller copies the text instead.
    static func replace(_ text: String, at target: ThunderstormSelectionTarget) async -> Bool {
        if target.source == .droppy {
            return replaceInDroppy(text, at: target)
        }
        guard let application = target.application, !application.isTerminated,
              AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return false }

        if NSWorkspace.shared.frontmostApplication?.processIdentifier != application.processIdentifier {
            application.activate(options: .activateAllWindows)
            var inFront = false
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(20))
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier {
                    inFront = true
                    break
                }
            }
            guard inFront else { return false }
            // Long enough for its window to take the keyboard back.
            try? await Task.sleep(for: .milliseconds(150))
        }

        await ThunderstormSelectionCapture.waitForModifierRelease()
        guard await ThunderstormSelectionCapture.stillSelectsOriginalText(at: target),
              !Task.isCancelled, !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier else { return false }
        ThunderstormTextInsertion.paste(text)
        return true
    }

    private static func replaceInDroppy(_ text: String, at target: ThunderstormSelectionTarget) -> Bool {
        guard let textView = target.textView, textView.window != nil, textView.isEditable,
              let range = target.range, NSMaxRange(range) <= (textView.string as NSString).length,
              let originalText = target.originalText,
              (textView.string as NSString).substring(with: range) == originalText,
              textView.shouldChangeText(in: range, replacementString: text) else { return false }
        textView.replaceCharacters(in: range, with: text)
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: range.location, length: (text as NSString).length))
        return true
    }
}

// MARK: - Keys

enum ThunderstormQuickActionKeys {
    /// The key that types `character` with ⌘ held on the current keyboard
    /// layout (Dvorak's ⌘C is not where C is on a US keyboard). Main thread
    /// only, as every read of the layout is.
    @MainActor
    static func commandKeyCode(typing character: String) -> CGKeyCode? {
        guard let inputSource = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutPointer = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        // The layout's bytes belong to the input source: keep it alive.
        defer { withExtendedLifetime(inputSource) {} }
        let layoutData = unsafeBitCast(layoutPointer, to: CFData.self)
        guard let bytes = CFDataGetBytePtr(layoutData), CFDataGetLength(layoutData) > 0 else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        let keyboardType = UInt32(LMGetKbdType())
        let commandState = UInt32(cmdKey) >> 8
        for keyCode in UInt16(0)...UInt16(127) {
            var deadKeyState: UInt32 = 0
            var characters = [UniChar](repeating: 0, count: 4)
            var count = 0
            let status = UCKeyTranslate(
                layout,
                keyCode,
                UInt16(kUCKeyActionDown),
                commandState,
                keyboardType,
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                characters.count,
                &count,
                &characters
            )
            guard status == noErr, count > 0 else { continue }
            if String(utf16CodeUnits: characters, count: count).lowercased() == character {
                return CGKeyCode(keyCode)
            }
        }
        return nil
    }
}
