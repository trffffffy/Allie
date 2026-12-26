import DroppyKit
//
//  ThunderstormTextInsertion.swift
//  Droppy
//
//  Puts text into whatever app has the keyboard. A short line is typed, key
//  by key, and never touches the clipboard. Anything longer goes through the
//  pasteboard and a synthetic Command-V, after which the pasteboard gets
//  back what it held before, so a snippet never costs the user their
//  clipboard. A Markdown snippet pastes as rich text where the app takes
//  rich text, and as its plain Markdown everywhere else.
//
//  `prepare` does everything that can take a moment (rendering Markdown as
//  rich text, which runs WebKit; reading the clipboard to give it back,
//  which can wait on the app that copied) and `post` only puts it in, so a
//  caller that deletes text first (a snippet keyword) posts the deletions
//  and the text back to back, with no gap for a keystroke to land in.
//

import AppKit
import Carbon.HIToolbox

@MainActor
enum ThunderstormTextInsertion {
    /// Marks the events this file posts, so the snippet expander's own tap
    /// never reads them as typing.
    nonisolated static let syntheticEventMarker: Int64 = 0x5448_5354 // "THST"

    /// Text this short, on one line, is typed rather than pasted.
    static let typedLengthLimit = 40

    private struct ScratchPaste {
        let generation = UUID()
        let baseline: [[NSPasteboard.PasteboardType: Data]]
        let changeCount: Int
    }

    private static var scratchPaste: ScratchPaste?
    private static var restoreTask: Task<Void, Never>?

    /// Text made ready to go in (`prepare`), for `post` to put in. Use it in
    /// the same turn it was made: the clipboard it gives back afterwards is
    /// the one read then.
    struct Prepared {
        fileprivate enum Delivery {
            case typed(String)
            case pasted(NSPasteboardItem, baseline: [[NSPasteboard.PasteboardType: Data]], keyCode: CGKeyCode)
        }

        fileprivate let delivery: Delivery
        fileprivate let cursorOffsetFromEnd: Int
    }

    /// Puts `text` where the caret is: typed when it is a short plain line,
    /// pasted otherwise. `cursorOffsetFromEnd` moves the caret back that
    /// many characters afterwards (a snippet's `{cursor}`).
    static func insert(_ text: String, cursorOffsetFromEnd: Int = 0, markdown: Bool = false) {
        post(prepare(text, cursorOffsetFromEnd: cursorOffsetFromEnd, markdown: markdown))
    }

    /// Everything `insert` does before anything is posted: the rich text
    /// rendered, the clipboard read to give it back, the paste key found.
    /// Posts nothing and leaves the clipboard alone, so a caller may still
    /// drop it.
    static func prepare(_ text: String, cursorOffsetFromEnd: Int = 0, markdown: Bool = false) -> Prepared {
        let delivery: Prepared.Delivery
        if !markdown, shouldType(text) {
            delivery = .typed(text)
        } else if markdown {
            delivery = pasteDelivery(markdownItem(text))
        } else {
            delivery = pasteDelivery(plainItem(text))
        }
        return Prepared(delivery: delivery, cursorOffsetFromEnd: cursorOffsetFromEnd)
    }

    /// Puts prepared text in: keystrokes, or the pasteboard and ⌘V. Nothing
    /// here waits on another app.
    static func post(_ prepared: Prepared) {
        switch prepared.delivery {
        case .typed(let text):
            type(text)
            moveCaretLeft(prepared.cursorOffsetFromEnd)
        case .pasted(let item, let baseline, let keyCode):
            paste(item, baseline: baseline, keyCode: keyCode, cursorOffsetFromEnd: prepared.cursorOffsetFromEnd)
        }
    }

    static func shouldType(_ text: String) -> Bool {
        !text.isEmpty && text.count <= typedLengthLimit && !text.contains(where: \.isNewline)
    }

    /// Pastes `text`. `cursorOffsetFromEnd` moves the caret back that many
    /// characters afterwards (a snippet's `{cursor}`).
    static func paste(_ text: String, cursorOffsetFromEnd: Int = 0) {
        post(Prepared(delivery: pasteDelivery(plainItem(text)), cursorOffsetFromEnd: cursorOffsetFromEnd))
    }

    /// Pastes Markdown: rich text (HTML and RTF) for an app that takes it,
    /// the Markdown itself for one that only takes plain text.
    static func pasteMarkdown(_ markdown: String, cursorOffsetFromEnd: Int = 0) {
        post(Prepared(delivery: pasteDelivery(markdownItem(markdown)), cursorOffsetFromEnd: cursorOffsetFromEnd))
    }

    private static func plainItem(_ text: String) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        return item
    }

    /// The Markdown, and the same as HTML and RTF. Rendering the RTF runs
    /// WebKit, which can take tens of milliseconds.
    private static func markdownItem(_ markdown: String) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(markdown, forType: .string)
        let html = NotesMarkdownConverter.html(fromMarkdown: markdown)
        item.setString(html, forType: .html)
        if let data = html.data(using: .utf8),
           let attributed = NSAttributedString(
               html: data,
               options: [.characterEncoding: String.Encoding.utf8.rawValue],
               documentAttributes: nil
           ),
           let rtf = attributed.rtf(from: NSRange(location: 0, length: attributed.length), documentAttributes: [:]) {
            item.setData(rtf, forType: .rtf)
        }
        // The caret offset counts the Markdown as written. In an app that
        // takes the rich text the marks are gone, so a rich snippet's
        // `{cursor}` lands near its place rather than on it.
        return item
    }

    /// `item` ready to paste: marked as scratch, with the clipboard to give
    /// back afterwards and the layout's ⌘V. Read after the item is built,
    /// since building rich text may run other work in between.
    private static func pasteDelivery(_ item: NSPasteboardItem) -> Prepared.Delivery {
        let pasteboard = NSPasteboard.general
        // Consecutive snippets share the user's original clipboard while
        // our scratch write still owns it. A real copy starts a new baseline.
        let baseline: [[NSPasteboard.PasteboardType: Data]]
        if let scratchPaste, scratchPaste.changeCount == pasteboard.changeCount {
            baseline = scratchPaste.baseline
        } else {
            baseline = snapshot(of: pasteboard)
        }
        // Scratch, not a copy: clipboard managers (Droppy's own included)
        // keep it out of their history.
        item.setString("", forType: transientType)
        let keyCode = KeyboardLayoutPasteShortcutResolver.currentPasteKeyCode() ?? CGKeyCode(kVK_ANSI_V)
        return .pasted(item, baseline: baseline, keyCode: keyCode)
    }

    private static func paste(
        _ item: NSPasteboardItem,
        baseline: [[NSPasteboard.PasteboardType: Data]],
        keyCode: CGKeyCode,
        cursorOffsetFromEnd: Int
    ) {
        let pasteboard = NSPasteboard.general
        restoreTask?.cancel()

        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        ClipboardManager.shared.markSelfInitiatedPasteboardWrite()
        // The pasteboard as this write left it. Anything else that writes in
        // the next 0.6 s (the user's own ⌘C) moves it on.
        let scratch = ScratchPaste(baseline: baseline, changeCount: pasteboard.changeCount)
        scratchPaste = scratch

        GlobalHotKey.suppressTriggers(keyCode: Int(keyCode), modifiers: NSEvent.ModifierFlags.command.rawValue)
        postKey(CGKeyCode(kVK_Command), down: true, flags: .maskCommand)
        postKey(keyCode, down: true, flags: .maskCommand)
        postKey(keyCode, down: false, flags: .maskCommand)
        postKey(CGKeyCode(kVK_Command), down: false, flags: [])

        moveCaretLeft(cursorOffsetFromEnd)

        // Long enough for the target app to read the pasteboard.
        restoreTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 600_000_000) }
            catch { return }
            guard scratchPaste?.generation == scratch.generation else { return }
            scratchPaste = nil
            restoreTask = nil
            // Somebody copied since: what they copied stays. Restoring over
            // it put back the OLD clipboard, so the next paste gave the
            // previous contents, the "copy does not copy" shape.
            guard pasteboard.changeCount == scratch.changeCount else { return }
            restore(scratch.baseline, to: pasteboard)
            ClipboardManager.shared.markSelfInitiatedPasteboardWrite()
        }
    }

    /// Types `text` as keystrokes that carry the characters themselves, so
    /// the keyboard layout does not matter and the clipboard is not used.
    static func type(_ text: String) {
        let source = CGEventSource(stateID: .hidSystemState)
        // A keystroke carries a handful of UTF-16 units at most; split on
        // character boundaries so an emoji is never cut in half.
        var chunk: [UniChar] = []
        func flush() {
            guard !chunk.isEmpty else { return }
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
                event.post(tap: .cghidEventTap)
            }
            chunk.removeAll()
        }
        for character in text {
            let units = Array(String(character).utf16)
            if chunk.count + units.count > 16 { flush() }
            chunk.append(contentsOf: units)
        }
        flush()
    }

    /// Moves the caret `count` characters to the left.
    static func moveCaretLeft(_ count: Int) {
        guard count > 0 else { return }
        for _ in 0..<count {
            postKey(CGKeyCode(kVK_LeftArrow), down: true, flags: [])
            postKey(CGKeyCode(kVK_LeftArrow), down: false, flags: [])
        }
    }

    /// nspasteboard.org's marker for a write that is not the user's copy.
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    /// Deletes `count` characters behind the caret (a typed snippet keyword).
    static func deleteBackward(_ count: Int) {
        guard count > 0 else { return }
        for _ in 0..<count {
            postKey(CGKeyCode(kVK_Delete), down: true, flags: [])
            postKey(CGKeyCode(kVK_Delete), down: false, flags: [])
        }
    }

    private static func postKey(_ keyCode: CGKeyCode, down: Bool, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else { return }
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        event.post(tap: .cghidEventTap)
    }

    private static func snapshot(of pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            var entry: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { entry[type] = data }
            }
            return entry
        }
    }

    private static func restore(_ items: [[NSPasteboard.PasteboardType: Data]], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let restored: [NSPasteboardItem] = items.map { entry in
            let item = NSPasteboardItem()
            for (type, data) in entry { item.setData(data, forType: type) }
            return item
        }
        pasteboard.writeObjects(restored)
    }
}
