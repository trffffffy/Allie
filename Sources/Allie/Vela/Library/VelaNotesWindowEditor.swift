import DroppyKit
//
//  ThunderstormNotesWindowEditor.swift
//  Droppy
//
//  What the notes window adds on top of Droppy's Markdown editor
//  (`MarkdownTextEditor`, the Notes droplet's editor, reused as it is):
//
//  - The line being edited shows its Markdown. The editor hides every
//    marker (`**`, `#`, `<u>`…) everywhere; here the caret's line gets its
//    hidden markers back, dimmed, and they hide again once the caret moves
//    on. Off in the window's menu for anyone who prefers it hidden.
//  - Links are links: a web address or a `[text](address)` opens on a click.
//  - Find (⌘F, ⌘G, ⇧⌘G, ⌘E) through the system's find bar.
//  - The styles at the caret, for the formatting bar to light up.
//  - Formatting the editor's own commands do not have: strikethrough,
//    inline code and links.
//
//  None of this rewrites text. The reveal and the links are attributes laid
//  over what the editor's formatter drew, put back after every pass of it,
//  and never part of undo. The editor's TextKit stack (and its retained
//  root) stays the editor's own.
//
//  A keystroke costs the paragraphs it touched, never the whole note: links
//  are looked for only in what was edited (and restyled) since the last
//  pass, and markers are hidden again only where the last pass revealed
//  them. A note loaded is read in full once.
//

import AppKit
import Foundation

extension NSAttributedString.Key {
    /// A Markdown marker the notes window revealed on the caret's line, to
    /// hide again when the caret leaves.
    static let thunderstormNotesRevealedMarker = NSAttributedString.Key("thunderstormNotesRevealedMarker")
}

/// A style at the caret, as the formatting bar shows it.
enum ThunderstormNotesStyle: Hashable, Sendable {
    case heading(Int)
    case bold
    case italic
    case underline
    case strikethrough
    case highlight
    case code
    case link
    case bullet
    case numbered
    case checklist
    case quote
}

// MARK: - The augmenter

@MainActor
final class ThunderstormNotesEditorAugmenter {
    private(set) weak var textView: NSTextView?

    /// Whether the caret's line shows its Markdown.
    var revealsSyntax = true {
        didSet {
            guard revealsSyntax != oldValue else { return }
            schedule()
        }
    }

    /// The styles at the caret, each time they change.
    var onStylesChange: ((Set<ThunderstormNotesStyle>) -> Void)?

    private var observers: [NSObjectProtocol] = []
    private var isApplying = false
    private var isScheduled = false
    /// Look for links through the whole note on the next pass: it was just
    /// attached or loaded.
    private var needsFullLinkScan = true
    /// What was edited or restyled since the last pass looked for links,
    /// in the text's current terms; nil when nothing was. The formatter's
    /// own restyle clears links in what it touches, so its passes count.
    private var linkScanRange: NSRange?
    /// Where the last pass revealed markers (the caret's lines then), grown
    /// with every edit since: the only place hiding them again looks.
    private var revealedRange: NSRange?
    private var lastStyles: Set<ThunderstormNotesStyle> = []

    private static let markerFont = NSFont.systemFont(ofSize: 13)
    private static let markerColor = MarkdownEditorVisualStyle.ink(0.32)
    private static let hiddenFont = NSFont.systemFont(ofSize: 1)
    private static let addressColor = MarkdownEditorVisualStyle.ink(0.38)
    /// The system's link colour, which reads in Light and in Dark.
    static let linkColor = NSColor.linkColor

    func attach(to textView: NSTextView) {
        if self.textView === textView {
            schedule(fullLinkScan: true)
            return
        }
        detach()
        self.textView = textView
        linkScanRange = nil
        revealedRange = nil
        configure(textView)
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSTextView.didChangeSelectionNotification,
            object: textView,
            queue: .main
        ) { [weak self] _ in
            withMainThreadIsolation {
                self?.schedule()
            }
        })
        // Typing: straight after the editor's own formatter has run (the
        // editor's delegate hears this first), so the caret's line never
        // shows a frame with its markers hidden.
        observers.append(center.addObserver(
            forName: NSText.didChangeNotification,
            object: textView,
            queue: nil
        ) { [weak self] _ in
            withMainThreadIsolation {
                self?.textDidChange()
            }
        })
        // Any other restyle (a note loaded, a table reflowed to a new width):
        // on the next turn.
        if let storage = textView.textStorage {
            observers.append(center.addObserver(
                forName: NSTextStorage.didProcessEditingNotification,
                object: storage,
                queue: .main
            ) { [weak self] _ in
                withMainThreadIsolation {
                    self?.storageWasEdited()
                }
            })
        }
        schedule(fullLinkScan: true)
    }

    /// The edit itself was recorded as the storage processed it
    /// (`storageWasEdited`); this pass reads only that.
    private func textDidChange() {
        guard !isApplying else { return }
        apply()
    }

    func detach() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        textView = nil
    }

    /// Focus moved into or out of the editor: the reveal follows it.
    func refresh() {
        schedule()
    }

    private func configure(_ textView: NSTextView) {
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticLinkDetectionEnabled = false
        textView.linkTextAttributes = [
            .foregroundColor: Self.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand,
        ]
    }

    /// Runs while the storage processes an edit (the notification is posted
    /// on the main thread and delivered there at once), so its edited range
    /// and change in length still describe that edit.
    private func storageWasEdited() {
        // Our own pass edits the storage too; that is not a reason to run
        // again.
        guard !isApplying, let storage = textView?.textStorage else { return }
        let edited = storage.editedRange
        if edited.location == NSNotFound {
            needsFullLinkScan = true
        } else {
            let delta = storage.changeInLength
            linkScanRange = Self.grow(linkScanRange, toCover: edited, delta: delta)
            if let revealedRange {
                self.revealedRange = Self.grow(revealedRange, toCover: edited, delta: delta)
            }
        }
        schedule()
    }

    /// `range` after an edit of `edited` that changed the length by
    /// `delta`: grown to take in the edit and wherever the text in `range`
    /// moved to. Larger than it needs to be at worst, never smaller.
    private static func grow(_ range: NSRange?, toCover edited: NSRange, delta: Int) -> NSRange {
        guard var range else { return edited }
        if delta > 0 { range.length += delta }
        return NSUnionRange(range, edited)
    }

    /// `range`, inside a text `length` long.
    private static func clamped(_ range: NSRange, toLength length: Int) -> NSRange {
        let location = min(max(0, range.location), length)
        let end = min(max(location, NSMaxRange(range)), length)
        return NSRange(location: location, length: end - location)
    }

    /// One pass per run loop turn, after the formatter's own.
    private func schedule(fullLinkScan: Bool = false) {
        if fullLinkScan { needsFullLinkScan = true }
        guard !isApplying, !isScheduled else { return }
        isScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isScheduled = false
            self.apply()
        }
    }

    private func apply() {
        guard let textView, let storage = textView.textStorage else { return }
        // Never in the middle of a composition: the input method owns the
        // marked text's attributes until it commits.
        guard !textView.hasMarkedText() else { return }
        let length = storage.length
        let linkRange: NSRange?
        if needsFullLinkScan {
            linkRange = NSRange(location: 0, length: length)
        } else {
            linkRange = linkScanRange.map { Self.clamped($0, toLength: length) }
        }
        needsFullLinkScan = false
        linkScanRange = nil
        guard length > 0 else {
            revealedRange = nil
            publish([])
            return
        }
        let text = storage.string as NSString
        let selection = textView.selectedRange()
        let isEditing = textView.window?.firstResponder === textView
        let caretLines = isEditing && revealsSyntax ? Self.lines(covering: selection, in: text) : nil

        isApplying = true
        storage.beginEditing()
        if let linkRange {
            // Whole paragraphs: a link never runs across one.
            applyLinks(in: storage, text: text, range: text.paragraphRange(for: linkRange))
        }
        applyReveal(in: storage, caretLines: caretLines)
        storage.endEditing()
        isApplying = false

        publish(Self.styles(at: selection, in: text))
    }

    private func publish(_ styles: Set<ThunderstormNotesStyle>) {
        guard styles != lastStyles else { return }
        lastStyles = styles
        onStylesChange?(styles)
    }

    // MARK: The caret's line

    /// The lines a selection covers; just the caret's line for a long one.
    private static func lines(covering selection: NSRange, in text: NSString) -> NSRange {
        let location = min(max(0, selection.location), text.length)
        let length = selection.length > 4000 ? 0 : min(selection.length, text.length - location)
        return text.lineRange(for: NSRange(location: location, length: length))
    }

    private func applyReveal(in storage: NSTextStorage, caretLines: NSRange?) {
        // What was revealed off the caret's lines hides again. Markers are
        // only ever revealed on the caret's lines, so only where the last
        // pass revealed them (grown with the edits since) is looked at.
        var toHide: [NSRange] = []
        if let previous = revealedRange {
            let searched = Self.clamped(previous, toLength: storage.length)
            if searched.length > 0 {
                storage.enumerateAttribute(.thunderstormNotesRevealedMarker, in: searched) { value, range, _ in
                    guard value != nil else { return }
                    if let caretLines, NSIntersectionRange(range, caretLines).length == range.length { return }
                    toHide.append(range)
                }
            }
        }
        revealedRange = caretLines
        for range in toHide {
            storage.addAttributes([
                .foregroundColor: NSColor.clear,
                .font: Self.hiddenFont,
            ], range: range)
            storage.removeAttribute(.thunderstormNotesRevealedMarker, range: range)
        }

        guard let caretLines, caretLines.length > 0, NSMaxRange(caretLines) <= storage.length else { return }

        // The caret's lines show what the formatter hid: the 1pt clear runs
        // it gives a marker. A drawn bullet, box or quote bar keeps its
        // drawing, and a table keeps its grid.
        var toReveal: [NSRange] = []
        storage.enumerateAttributes(in: caretLines) { attributes, range, _ in
            guard attributes[.thunderstormNotesRevealedMarker] == nil,
                  attributes[.droppyDrawnMarker] == nil,
                  attributes[.droppyRenderedTableRow] == nil,
                  let font = attributes[.font] as? NSFont, font.pointSize <= 1.5,
                  let color = attributes[.foregroundColor] as? NSColor,
                  Self.isInvisible(color) else { return }
            toReveal.append(range)
        }
        for range in toReveal {
            storage.addAttributes([
                .foregroundColor: Self.markerColor,
                .font: Self.markerFont,
                .thunderstormNotesRevealedMarker: true,
            ], range: range)
        }
    }

    private static func isInvisible(_ color: NSColor) -> Bool {
        if color == NSColor.clear { return true }
        return (color.usingColorSpace(.sRGB)?.alphaComponent ?? 1) < 0.01
    }

    // MARK: Links

    private static let markdownLink = try? NSRegularExpression(pattern: #"\[([^\]\n]+)\]\(([^)\s]+)\)"#)
    private static let bareAddress = try? NSRegularExpression(
        pattern: #"(?:\b[a-zA-Z][a-zA-Z0-9+.-]*://|\bwww\.)[^\s<>\[\]()"'`]+"#
    )

    /// Links in `range` (whole paragraphs): `[text](address)` and bare
    /// addresses.
    private func applyLinks(in storage: NSTextStorage, text: NSString, range scanned: NSRange) {
        guard scanned.length > 0, NSMaxRange(scanned) <= text.length else { return }
        var linked: [NSRange] = []

        Self.markdownLink?.enumerateMatches(in: storage.string, range: scanned) { match, _, _ in
            guard let match, match.numberOfRanges >= 3 else { return }
            let label = match.range(at: 1)
            let addressRange = match.range(at: 2)
            guard let url = Self.url(from: text.substring(with: addressRange)) else { return }
            linked.append(match.range)
            Self.setLink(url, on: label, in: storage)
            // "(address)" reads as a quiet aside to its label.
            let aside = NSRange(location: addressRange.location - 1, length: addressRange.length + 2)
            Self.set(.foregroundColor, Self.addressColor, on: aside, in: storage)
        }

        Self.bareAddress?.enumerateMatches(in: storage.string, range: scanned) { match, _, _ in
            guard let match else { return }
            var range = match.range
            // A sentence's full stop or a closing bracket is not the link's.
            while range.length > 0 {
                let last = text.character(at: NSMaxRange(range) - 1)
                guard let scalar = Unicode.Scalar(last), ".,;:!?".unicodeScalars.contains(scalar) else { break }
                range.length -= 1
            }
            guard range.length > 4,
                  !linked.contains(where: { NSIntersectionRange($0, range).length > 0 }),
                  let url = Self.url(from: text.substring(with: range)) else { return }
            Self.setLink(url, on: range, in: storage)
        }
    }

    private static func url(from address: String) -> URL? {
        let trimmed = address.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        if trimmed.lowercased().hasPrefix("www.") {
            return URL(string: "https://" + trimmed)
        }
        guard let url = URL(string: trimmed), let scheme = url.scheme, !scheme.isEmpty else { return nil }
        if scheme.lowercased() == "javascript" { return nil }
        return url
    }

    /// Sets an attribute only where it differs, so a pass that changes
    /// nothing edits nothing.
    private static func setLink(_ url: URL, on range: NSRange, in storage: NSTextStorage) {
        guard range.length > 0, NSMaxRange(range) <= storage.length else { return }
        var effective = NSRange(location: 0, length: 0)
        if let current = storage.attribute(.link, at: range.location, effectiveRange: &effective) as? URL,
           current == url, NSIntersectionRange(effective, range).length == range.length {
            return
        }
        storage.addAttribute(.link, value: url, range: range)
    }

    private static func set(_ key: NSAttributedString.Key, _ value: NSColor, on range: NSRange, in storage: NSTextStorage) {
        guard range.location >= 0, range.length > 0, NSMaxRange(range) <= storage.length else { return }
        var effective = NSRange(location: 0, length: 0)
        if let current = storage.attribute(key, at: range.location, effectiveRange: &effective) as? NSColor,
           current == value, NSIntersectionRange(effective, range).length == range.length {
            return
        }
        storage.addAttribute(key, value: value, range: range)
    }

    // MARK: Styles at the caret

    private static let inlinePatterns: [(ThunderstormNotesStyle, NSRegularExpression?)] = [
        (.underline, try? NSRegularExpression(pattern: #"<u>(.+?)</u>"#)),
        (.highlight, try? NSRegularExpression(pattern: #"==(.+?)=="#)),
        (.bold, try? NSRegularExpression(pattern: #"\*\*(.+?)\*\*"#)),
        (.italic, try? NSRegularExpression(pattern: #"(?<!\*)\*(?!\*)(.+?)(?<!\*)\*(?!\*)"#)),
        (.strikethrough, try? NSRegularExpression(pattern: #"~~(?=\S)(.+?)(?<=\S)~~"#)),
        (.code, try? NSRegularExpression(pattern: #"`(.+?)`"#)),
        (.link, try? NSRegularExpression(pattern: #"\[([^\]\n]+)\]\(([^)\s]*)\)"#)),
    ]

    static func styles(at selection: NSRange, in text: NSString) -> Set<ThunderstormNotesStyle> {
        var styles: Set<ThunderstormNotesStyle> = []
        let location = min(max(0, selection.location), text.length)
        let lineRange = text.lineRange(for: NSRange(location: location, length: 0))
        var line = text.substring(with: lineRange)
        if line.hasSuffix("\n") { line.removeLast() }

        let trimmed = line.drop { $0 == " " }
        let hashes = trimmed.prefix { $0 == "#" }
        if !hashes.isEmpty, hashes.count <= 4, line.hasPrefix(String(hashes) + " ") {
            styles.insert(.heading(hashes.count))
        } else if MarkdownChecklist.parse(line) != nil {
            styles.insert(.checklist)
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            styles.insert(.bullet)
        } else if trimmed.hasPrefix("> ") {
            styles.insert(.quote)
        } else {
            let digits = trimmed.prefix { $0.isNumber }
            if !digits.isEmpty, trimmed.dropFirst(digits.count).hasPrefix(". ") {
                styles.insert(.numbered)
            }
        }

        let offset = location - lineRange.location
        let lineLength = (line as NSString).length
        for (style, pattern) in inlinePatterns {
            guard let pattern else { continue }
            for match in pattern.matches(in: line, range: NSRange(location: 0, length: lineLength))
            where offset > match.range.location && offset < NSMaxRange(match.range) {
                styles.insert(style)
                break
            }
        }
        return styles
    }
}

// MARK: - Formatting the editor's commands do not have

@MainActor
enum ThunderstormNotesFormatting {
    /// Wraps the selection in `open` and `close`, or unwraps it when it
    /// already is; with nothing selected, a pair with the caret inside, or a
    /// step past the closing marker when the caret sits just before it.
    static func wrap(_ open: String, _ close: String, in textView: NSTextView) {
        let selection = textView.selectedRange()
        let text = textView.string as NSString
        let openLength = (open as NSString).length
        let closeLength = (close as NSString).length

        if selection.length > 0 {
            let content = text.substring(with: selection)
            let contentLength = (content as NSString).length
            if content.hasPrefix(open), content.hasSuffix(close), contentLength > openLength + closeLength {
                let inner = (content as NSString).substring(with: NSRange(location: openLength, length: contentLength - openLength - closeLength))
                if replace(selection, with: inner, in: textView) {
                    textView.setSelectedRange(NSRange(location: selection.location, length: (inner as NSString).length))
                }
            } else if selection.location >= openLength,
                      NSMaxRange(selection) + closeLength <= text.length,
                      text.substring(with: NSRange(location: selection.location - openLength, length: openLength)) == open,
                      text.substring(with: NSRange(location: NSMaxRange(selection), length: closeLength)) == close {
                let outer = NSRange(location: selection.location - openLength, length: selection.length + openLength + closeLength)
                if replace(outer, with: content, in: textView) {
                    textView.setSelectedRange(NSRange(location: outer.location, length: contentLength))
                }
            } else if replace(selection, with: open + content + close, in: textView) {
                textView.setSelectedRange(NSRange(location: selection.location + openLength, length: contentLength))
            }
        } else {
            let caret = selection.location
            if caret + closeLength <= text.length,
               text.substring(with: NSRange(location: caret, length: closeLength)) == close,
               caret > 0 {
                textView.setSelectedRange(NSRange(location: caret + closeLength, length: 0))
            } else if replace(selection, with: open + close, in: textView) {
                textView.setSelectedRange(NSRange(location: caret + openLength, length: 0))
            }
        }
        refocus(textView)
    }

    /// `[text](address)`: the selection becomes the text, and an address
    /// on the clipboard becomes the address.
    static func insertLink(in textView: NSTextView) {
        let selection = textView.selectedRange()
        let text = textView.string as NSString
        let selected = selection.length > 0 ? text.substring(with: selection) : ""
        let clipboard = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let clipboardAddress = Self.isAddress(clipboard) ? clipboard : ""

        let label: String
        let address: String
        if Self.isAddress(selected) {
            label = ""
            address = selected
        } else {
            label = selected
            address = clipboardAddress
        }
        let inserted = "[\(label)](\(address))"
        guard replace(selection, with: inserted, in: textView) else { return }
        let labelLength = (label as NSString).length
        let addressLength = (address as NSString).length
        if label.isEmpty {
            // Type the text next.
            textView.setSelectedRange(NSRange(location: selection.location + 1, length: 0))
        } else if address.isEmpty {
            // Type the address next.
            textView.setSelectedRange(NSRange(location: selection.location + labelLength + 3, length: 0))
        } else {
            textView.setSelectedRange(NSRange(location: selection.location + labelLength + 3 + addressLength + 1, length: 0))
        }
        refocus(textView)
    }

    private static func isAddress(_ value: String) -> Bool {
        guard !value.isEmpty, !value.contains(where: \.isWhitespace),
              let url = URL(string: value), let scheme = url.scheme else { return false }
        return ["http", "https", "mailto", "ftp"].contains(scheme.lowercased())
    }

    /// Runs a find bar action in the editor.
    static func find(_ action: NSTextFinder.Action, in textView: NSTextView) {
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        textView.performTextFinderAction(sender)
    }

    static func isFindBarVisible(in textView: NSTextView) -> Bool {
        textView.enclosingScrollView?.isFindBarVisible ?? false
    }

    /// An undoable replacement that runs the editor's own change path (its
    /// formatter, the note's save).
    @discardableResult
    private static func replace(_ range: NSRange, with string: String, in textView: NSTextView) -> Bool {
        guard textView.isEditable,
              let storage = textView.textStorage,
              NSMaxRange(range) <= storage.length,
              textView.shouldChangeText(in: range, replacementString: string) else { return false }
        storage.replaceCharacters(in: range, with: string)
        textView.didChangeText()
        return true
    }

    private static func refocus(_ textView: NSTextView) {
        if textView.window?.firstResponder !== textView {
            textView.window?.makeFirstResponder(textView)
        }
    }
}
