import DroppyKit
//
//  ThunderstormNotesWindow.swift
//  Droppy
//
//  Thunderstorm's floating notes window: one Markdown note at a time from
//  the notes folder, over every app, in Droppy's own Markdown editor.
//
//  "Show Notes" in the launcher (or its hotkey on the Shortcuts page)
//  brings it up; the same hotkey hides it again while it is in front. It
//  remembers its size and place, and a double-click on its top edge sends
//  it to the top-right corner of its screen.
//
//  Keys, besides the editor's own (⌘B, ⌘I, ⌘U, ⇧⌘H, ⌥⌘1 to 3, ⇧⌘7 8 9,
//  ⌘Z, ⇧⌘Z, Return continuing a list, Tab and ⇧Tab indenting):
//
//      ⌘N  new note             ⌘P  note switcher      ⌘O  show in Finder
//      ⌘⌫  move to the Trash    ⌘F  find (⌘G, ⇧⌘G, ⌘E, ⌥⌘F replace)
//      ⌘K  link                 ⇧⌘X strikethrough      ⌥⌘T formatting bar
//      ⌘S  save now             ⌘W or Escape  hide
//
//  Escape while renaming in the title field cancels the rename and goes
//  back to the note. Hiding always hides: typing a save could not take
//  stays in the window, with the banner that says so, for the next show.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class ThunderstormNotesWindowController {
    static let shared = ThunderstormNotesWindowController()

    enum Metrics {
        static let defaultSize = NSSize(width: 460, height: 560)
        static let minimumSize = NSSize(width: 320, height: 260)
        static let cornerRadius: CGFloat = 20
        static let edgeMargin: CGFloat = 16
    }

    /// Where AppKit keeps the window's size and place
    /// ("NSWindow Frame ThunderstormNotesWindow").
    static let frameAutosaveName = "ThunderstormNotesWindow"

    let session = ThunderstormNotesSession()
    private var panel: ThunderstormNotesPanel?
    /// The app that was in front when the window came up, to hand the
    /// keyboard back to when it hides.
    private var returnApplication: NSRunningApplication?
    private var presentationGeneration = 0

    private init() {}

    var isVisible: Bool { panel?.isVisible == true }
    var window: NSWindow? { panel }

    // MARK: Showing and hiding

    /// "Show Notes": hides the window while it is in front, shows it
    /// otherwise.
    func toggle() {
        if let panel, panel.isVisible, panel.isOnActiveSpace, panel.isKeyWindow, NSApp.isActive {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let panel = ensurePanel()
        presentationGeneration += 1
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            returnApplication = frontmost
        }
        session.refreshFolderState()
        ThunderstormNotesLibrary.shared.refreshIfStale()
        session.openInitialNoteIfNeeded()
        session.surfaceRecoveredCopyIfNeeded()
        if !panel.isVisible {
            ensureOnScreen(panel)
            AppKitMotion.prepareForPresent(panel, initialScale: 0.97)
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            AppKitMotion.animateIn(panel, initialScale: 0.97, duration: 0.2)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
        focusEditor()
    }

    /// Opens `url` in the window.
    func open(_ url: URL) {
        show()
        session.open(url)
    }

    /// A new note, named `title` when there is one.
    func newNote(title: String? = nil) {
        show()
        session.startNewNote(title: title)
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        // Saves what it can and names an untitled note. A save that is
        // blocked or failed never keeps the window up: the typing and its
        // banner wait here for the next show, and a quit keeps a copy.
        let session = session
        let documentID = session.editorIdentity.document
        Task { @MainActor in
            guard session.editorIdentity.document == documentID else { return }
            _ = await session.finishEditing()
        }
        presentationGeneration += 1
        let generation = presentationGeneration
        session.hideSwitcher()
        session.titleDraft = session.title
        AppKitMotion.animateOut(panel, targetScale: 0.97, duration: 0.14) {
            Task { @MainActor in
                ThunderstormNotesWindowController.shared.finishHiding(generation: generation)
            }
        }
    }

    private func finishHiding(generation: Int) {
        guard presentationGeneration == generation, let panel else { return }
        panel.orderOut(nil)
        AppKitMotion.resetPresentationState(panel)
        // Back to where the user was, unless they went to another Droppy
        // window meanwhile.
        if NSApp.isActive, NSApp.keyWindow == nil || NSApp.keyWindow === panel {
            returnApplication?.activate()
        }
        returnApplication = nil
    }

    /// Double-click on the top edge: the top-right corner of its screen.
    func snapToTopRight() {
        guard let panel else { return }
        guard let visible = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        var frame = panel.frame
        frame.size.width = min(frame.width, visible.width - Metrics.edgeMargin * 2)
        frame.size.height = min(frame.height, visible.height - Metrics.edgeMargin * 2)
        frame.origin.x = visible.maxX - frame.width - Metrics.edgeMargin
        frame.origin.y = visible.maxY - frame.height - Metrics.edgeMargin
        let animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(frame, display: true, animate: animates)
    }

    func focusEditor() {
        guard let panel, let editor = session.textView, editor.window === panel else { return }
        if panel.firstResponder !== editor {
            panel.makeFirstResponder(editor)
        }
    }

    // MARK: The window

    private func ensurePanel() -> ThunderstormNotesPanel {
        if let panel { return panel }

        let root = ThunderstormNotesWindowView(
            session: session,
            onClose: { ThunderstormNotesWindowController.shared.hide() },
            onSnap: { ThunderstormNotesWindowController.shared.snapToTopRight() },
            onFocusEditor: { ThunderstormNotesWindowController.shared.focusEditor() },
            onTrash: { ThunderstormNotesWindowController.shared.trashCurrentNote() }
        )
        let hostingView = DroppyFixedWindowHostingView(rootView: root)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        let container = DroppyHostingContainerView(hosting: hostingView)
        container.frame = NSRect(origin: .zero, size: Metrics.defaultSize)
        container.wantsLayer = true
        if let layer = container.layer {
            layer.masksToBounds = true
            layer.cornerCurve = .continuous
            layer.cornerRadius = Metrics.cornerRadius
        }

        let panel = ThunderstormNotesPanel(
            contentRect: NSRect(origin: .zero, size: Metrics.defaultSize),
            styleMask: [.borderless, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        // A floating surface: the system's appearance, live. The editor's ink
        // is a dynamic colour and follows it.
        panel.applyDroppySurfaceRole(.floating)
        panel.contentMinSize = Metrics.minimumSize
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.contentView = container
        panel.onKeyDown = { event in
            ThunderstormNotesWindowController.shared.handleKey(event)
        }
        panel.onEditorMount = { textView in
            ThunderstormNotesWindowController.shared.session.editorDidMount(textView)
        }

        if !panel.setFrameUsingName(Self.frameAutosaveName) {
            panel.setFrame(defaultFrame(for: Metrics.defaultSize), display: false)
        }
        _ = panel.setFrameAutosaveName(Self.frameAutosaveName)
        self.panel = panel
        return panel
    }

    /// The top-right corner of the pointer's screen.
    private func defaultFrame(for size: NSSize) -> NSRect {
        let screen = CalloutSafeScreens.underMouse(NSEvent.mouseLocation) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return NSRect(origin: .zero, size: size) }
        return NSRect(
            x: visible.maxX - size.width - Metrics.edgeMargin,
            y: visible.maxY - size.height - Metrics.edgeMargin,
            width: size.width,
            height: size.height
        )
    }

    /// A remembered place on a display that is gone comes back on screen.
    private func ensureOnScreen(_ panel: NSWindow) {
        for screen in NSScreen.screens where screen.visibleFrame.intersects(panel.frame) {
            return
        }
        panel.setFrame(defaultFrame(for: panel.frame.size), display: false)
    }

    private func trashCurrentNote() {
        session.confirmMoveToTrash(in: panel)
    }

    /// The field editor of a text field other than the note itself (the
    /// title, while it is renamed), when it has the keyboard.
    private func titleFieldEditor(besides editor: NSTextView?) -> NSTextView? {
        guard let fieldEditor = panel?.firstResponder as? NSTextView,
              fieldEditor.isFieldEditor,
              fieldEditor !== editor else { return nil }
        return fieldEditor
    }

    /// Escape in the title field, as everywhere on the Mac: the rename is
    /// cancelled and the note gets the keyboard back. The window stays.
    private func cancelTitleEdit(_ fieldEditor: NSTextView) {
        guard let panel else { return }
        let title = session.title
        // The field hands its text to the title as it ends editing, so it
        // ends with the old title in it: leaving it never renames.
        fieldEditor.string = title
        session.titleDraft = title
        if let editor = session.textView, editor.window === panel {
            panel.makeFirstResponder(editor)
        } else {
            panel.makeFirstResponder(nil)
        }
        session.titleDraft = title
    }

    // MARK: Keys

    private enum Chord {
        static let newNote = ThunderstormKeyChord("n", [.command])
        static let switcher = ThunderstormKeyChord("p", [.command])
        static let reveal = ThunderstormKeyChord("o", [.command])
        static let trash = ThunderstormKeyChord(.delete, [.command])
        static let find = ThunderstormKeyChord("f", [.command])
        static let replace = ThunderstormKeyChord("f", [.command, .option])
        static let findNext = ThunderstormKeyChord("g", [.command])
        static let findPrevious = ThunderstormKeyChord("g", [.command, .shift])
        static let useSelectionForFind = ThunderstormKeyChord("e", [.command])
        static let hide = ThunderstormKeyChord("w", [.command])
        static let save = ThunderstormKeyChord("s", [.command])
        static let link = ThunderstormKeyChord("k", [.command])
        static let strikethrough = ThunderstormKeyChord("x", [.command, .shift])
        static let formattingBar = ThunderstormKeyChord("t", [.command, .option])
        static let nextRow = ThunderstormKeyChord("n", [.control])
        static let previousRow = ThunderstormKeyChord("p", [.control])
    }

    /// Runs before any view sees the key. True when it was the window's.
    fileprivate func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let editor = session.textView

        if session.isSwitcherShown {
            switch event.keyCode {
            case 125 where modifiers.isEmpty:
                session.moveSwitcherSelection(by: 1)
                return true
            case 126 where modifiers.isEmpty:
                session.moveSwitcherSelection(by: -1)
                return true
            case 36 where modifiers.isEmpty, 76 where modifiers.isEmpty:
                session.openSwitcherSelection()
                focusEditor()
                return true
            case 53 where modifiers.isEmpty:
                session.hideSwitcher()
                focusEditor()
                return true
            default:
                break
            }
            if Chord.nextRow?.matches(event) == true {
                session.moveSwitcherSelection(by: 1)
                return true
            }
            if Chord.previousRow?.matches(event) == true {
                session.moveSwitcherSelection(by: -1)
                return true
            }
            if Chord.switcher?.matches(event) == true {
                session.hideSwitcher()
                focusEditor()
                return true
            }
            return false
        }

        // An input method's composition keeps every key it wants.
        if editor?.hasMarkedText() == true { return false }

        if event.keyCode == 53, modifiers.isEmpty {
            if let editor, ThunderstormNotesFormatting.isFindBarVisible(in: editor) {
                ThunderstormNotesFormatting.find(.hideFindInterface, in: editor)
                focusEditor()
            } else if let titleEditor = titleFieldEditor(besides: editor) {
                // An input method's composition in the title keeps Escape.
                if titleEditor.hasMarkedText() { return false }
                cancelTitleEdit(titleEditor)
            } else {
                hide()
            }
            return true
        }

        guard modifiers.contains(.command) || modifiers.contains(.control) else { return false }

        if Chord.newNote?.matches(event) == true {
            session.startNewNote()
            focusEditor()
            return true
        }
        if Chord.switcher?.matches(event) == true {
            session.showSwitcher()
            return true
        }
        if Chord.reveal?.matches(event) == true {
            session.revealInFinder()
            return true
        }
        if Chord.trash.matches(event) {
            trashCurrentNote()
            return true
        }
        if Chord.hide?.matches(event) == true {
            hide()
            return true
        }
        if Chord.save?.matches(event) == true {
            session.saveNow()
            return true
        }
        if Chord.formattingBar?.matches(event) == true {
            session.showsFormattingBar.toggle()
            return true
        }

        guard let editor, editor.window === panel else { return false }
        let finderActions: [(ThunderstormKeyChord?, NSTextFinder.Action)] = [
            (Chord.find, .showFindInterface),
            (Chord.replace, .showReplaceInterface),
            (Chord.findNext, .nextMatch),
            (Chord.findPrevious, .previousMatch),
            (Chord.useSelectionForFind, .setSearchString),
        ]
        for (chord, action) in finderActions where chord?.matches(event) == true {
            focusEditor()
            ThunderstormNotesFormatting.find(action, in: editor)
            return true
        }
        guard editor.isEditable, panel?.firstResponder === editor else { return false }
        if Chord.link?.matches(event) == true {
            ThunderstormNotesFormatting.insertLink(in: editor)
            return true
        }
        if Chord.strikethrough?.matches(event) == true {
            ThunderstormNotesFormatting.wrap("~~", "~~", in: editor)
            return true
        }
        return false
    }
}

// MARK: - The panel

/// Borderless so its own glass draws it, able to become key so its keys
/// work, resizable from its edges. It hosts the Markdown editor the way the
/// shelf does: it is where the editor asks for the keyboard, and where a
/// keystroke the system's text input dropped is caught and typed anyway
/// (`MarkdownEditorKeyFallback`).
final class ThunderstormNotesPanel: NSPanel, MarkdownEditorFocusHosting, MarkdownEditorKeyEventFallbackHosting {
    var onKeyDown: ((NSEvent) -> Bool)?
    var onEditorMount: ((NSTextView) -> Void)?

    private weak var mountedEditor: NSTextView?
    /// The keyDown AppKit just reported as unhandled, for this event only.
    private var fallenThroughEvent: NSEvent?

    nonisolated override var canBecomeKey: Bool { true }
    nonisolated override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let onKeyDown, onKeyDown(event) { return }
        super.sendEvent(event)
    }

    // MARK: MarkdownEditorFocusHosting

    func focusMountedNotesEditor(reason: String) {
        guard let editor = mountedEditor, editor.window === self else { return }
        if isVisible, !isKeyWindow { makeKey() }
        if firstResponder !== editor { makeFirstResponder(editor) }
    }

    var ownsKeyboardForMountedMarkdownEditor: Bool {
        guard let editor = mountedEditor, NSApp.keyWindow === self else { return false }
        return firstResponder === editor
    }

    // MARK: MarkdownEditorKeyEventFallbackHosting

    func registerMarkdownEditorKeyFallbackTextView(_ textView: NSTextView) {
        fallenThroughEvent = nil
        guard mountedEditor !== textView else { return }
        mountedEditor = textView
        onEditorMount?(textView)
    }

    func unregisterMarkdownEditorKeyFallbackTextView(_ textView: NSTextView) {
        guard mountedEditor === textView else { return }
        mountedEditor = nil
        fallenThroughEvent = nil
    }

    func consumeMarkdownEditorKeyDownFallthrough(for event: NSEvent) -> Bool {
        guard let armed = fallenThroughEvent else { return false }
        fallenThroughEvent = nil
        if armed === event { return true }
        return armed.type == event.type
            && armed.keyCode == event.keyCode
            && armed.timestamp == event.timestamp
    }

    /// A key that ran off the responder chain while the editor had the
    /// keyboard: the editor types it after all, and nothing beeps. Any key
    /// the editor cannot take still beeps.
    override func noResponder(for eventSelector: Selector) {
        if eventSelector == #selector(NSResponder.keyDown(with:)) {
            fallenThroughEvent = nil
            if let event = NSApp.currentEvent, event.type == .keyDown,
               let editor = mountedEditor, editor.window === self,
               firstResponder === editor {
                fallenThroughEvent = event
                if editor.isEditable, !editor.hasMarkedText(), MarkdownEditorKeyFallback.canRescue(event) {
                    return
                }
            }
        }
        super.noResponder(for: eventSelector)
    }
}
