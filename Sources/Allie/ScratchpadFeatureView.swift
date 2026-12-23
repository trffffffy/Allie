import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
private final class ScratchpadStore {
    static let shared = ScratchpadStore()
    var richText: Data = Data() {
        didSet { persist() }
    }
    private let fileURL: URL

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Allie", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        fileURL = support.appendingPathComponent("scratchpad.rtf")
        richText = (try? Data(contentsOf: fileURL)) ?? Data()
    }

    private func persist() { try? richText.write(to: fileURL, options: .atomic) }
}

@MainActor
private final class ScratchpadCommands {
    weak var textView: NSTextView?

    func bold() { toggleFontTrait(.boldFontMask) }
    func italic() { toggleFontTrait(.italicFontMask) }
    func underline() {
        guard let textView else { return }
        let range = targetRange(in: textView)
        let current = textView.typingAttributes[.underlineStyle] as? Int ?? 0
        let next = current == 0 ? NSUnderlineStyle.single.rawValue : 0
        if range.length == 0 {
            var attributes = textView.typingAttributes
            attributes[.underlineStyle] = next
            textView.typingAttributes = attributes
        } else {
            textView.textStorage?.addAttribute(.underlineStyle, value: next, range: range)
        }
    }
    func bullet() { insert("• ") }
    func checklist() {
        guard let textView else { return }
        let start = textView.selectedRange().location
        insert("☐ ")
        if start < (textView.textStorage?.length ?? 0) {
            textView.textStorage?.addAttribute(.font, value: NSFont.systemFont(ofSize: 16, weight: .medium),
                                               range: NSRange(location: start, length: 1))
        }
    }
    func numbered() { insert("1. ") }
    func align(_ mode: NSTextAlignment) {
        guard let textView else { return }
        textView.setAlignment(mode, range: targetRange(in: textView))
    }

    func setFontSize(_ size: CGFloat) {
        guard let textView else { return }
        let range = textView.selectedRange()
        if range.length == 0 {
            var attributes = textView.typingAttributes
            let font = attributes[.font] as? NSFont ?? textView.font ?? .systemFont(ofSize: 12)
            attributes[.font] = NSFontManager.shared.convert(font, toSize: size)
            textView.typingAttributes = attributes
        } else {
            textView.textStorage?.enumerateAttribute(.font, in: range) { value, subrange, _ in
                let font = value as? NSFont ?? textView.font ?? .systemFont(ofSize: 12)
                textView.textStorage?.addAttribute(.font, value: NSFontManager.shared.convert(font, toSize: size), range: subrange)
            }
        }
    }

    func setTextColor(_ color: NSColor) { setAttribute(.foregroundColor, value: color) }

    func setHighlightColor(_ color: NSColor?) {
        guard let textView else { return }
        let range = textView.selectedRange()
        if range.length == 0 {
            var attributes = textView.typingAttributes
            attributes[.backgroundColor] = color
            textView.typingAttributes = attributes
        } else if let color {
            textView.textStorage?.addAttribute(.backgroundColor, value: color, range: range)
        } else {
            textView.textStorage?.removeAttribute(.backgroundColor, range: range)
        }
    }

    private func setAttribute(_ key: NSAttributedString.Key, value: Any) {
        guard let textView else { return }
        let range = textView.selectedRange()
        if range.length == 0 {
            var attributes = textView.typingAttributes
            attributes[key] = value
            textView.typingAttributes = attributes
        } else {
            textView.textStorage?.addAttribute(key, value: value, range: range)
        }
    }

    private func insert(_ value: String) { textView?.insertText(value, replacementRange: textView?.selectedRange() ?? NSRange(location: 0, length: 0)) }

    private func targetRange(in textView: NSTextView) -> NSRange {
        let selection = textView.selectedRange()
        guard selection.length == 0 else { return selection }
        return (textView.string as NSString).lineRange(for: selection)
    }

    private func toggleFontTrait(_ trait: NSFontTraitMask) {
        guard let textView else { return }
        let range = textView.selectedRange()
        if range.length == 0 {
            var attributes = textView.typingAttributes
            let font = attributes[.font] as? NSFont ?? textView.font ?? .systemFont(ofSize: 12)
            let enabled = NSFontManager.shared.traits(of: font).contains(trait)
            attributes[.font] = enabled
                ? NSFontManager.shared.convert(font, toNotHaveTrait: trait)
                : NSFontManager.shared.convert(font, toHaveTrait: trait)
            textView.typingAttributes = attributes
            return
        }
        textView.textStorage?.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let font = value as? NSFont ?? textView.font ?? .systemFont(ofSize: 12)
            let enabled = NSFontManager.shared.traits(of: font).contains(trait)
            let converted = enabled
                ? NSFontManager.shared.convert(font, toNotHaveTrait: trait)
                : NSFontManager.shared.convert(font, toHaveTrait: trait)
            textView.textStorage?.addAttribute(.font, value: converted, range: subrange)
        }
    }
}

struct ScratchpadFeatureView: View {
    let model: IslandModel
    @State private var store = ScratchpadStore.shared
    @State private var commands = ScratchpadCommands()

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 5) {
                formatButton("bold", label: "Bold") { commands.bold() }
                formatButton("italic", label: "Italic") { commands.italic() }
                formatButton("underline", label: "Underline") { commands.underline() }
                Divider().frame(height: 15).overlay(.white.opacity(0.25))
                formatButton("list.bullet", label: "Bulleted list") { commands.bullet() }
                formatButton("checklist", label: "Checklist") { commands.checklist() }
                formatButton("list.number", label: "Numbered list") { commands.numbered() }
                Menu {
                    ForEach([10, 12, 14, 18, 24, 32], id: \.self) { size in
                        Button("\(size) pt") { commands.setFontSize(CGFloat(size)) }
                    }
                } label: {
                    Image(systemName: "textformat.size").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72)).frame(width: 24, height: 22)
                }.menuStyle(.borderlessButton).fixedSize().help("Font size")
                Menu {
                    colorChoice("White", .white) { commands.setTextColor($0) }
                    colorChoice("Red", .systemRed) { commands.setTextColor($0) }
                    colorChoice("Orange", .systemOrange) { commands.setTextColor($0) }
                    colorChoice("Yellow", .systemYellow) { commands.setTextColor($0) }
                    colorChoice("Green", .systemGreen) { commands.setTextColor($0) }
                    colorChoice("Blue", .systemBlue) { commands.setTextColor($0) }
                    colorChoice("Purple", .systemPurple) { commands.setTextColor($0) }
                } label: {
                    Image(systemName: "a.circle.fill").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72)).frame(width: 24, height: 22)
                }.menuStyle(.borderlessButton).fixedSize().help("Text color")
                Menu {
                    colorChoice("Yellow", .systemYellow) { commands.setHighlightColor($0.withAlphaComponent(0.38)) }
                    colorChoice("Green", .systemGreen) { commands.setHighlightColor($0.withAlphaComponent(0.32)) }
                    colorChoice("Blue", .systemBlue) { commands.setHighlightColor($0.withAlphaComponent(0.32)) }
                    colorChoice("Pink", .systemPink) { commands.setHighlightColor($0.withAlphaComponent(0.32)) }
                    Button("Remove highlight") { commands.setHighlightColor(nil) }
                } label: {
                    Image(systemName: "highlighter").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72)).frame(width: 24, height: 22)
                }.menuStyle(.borderlessButton).fixedSize().help("Highlight")
                Spacer(minLength: 0)
                Menu {
                    Button("Align left") { commands.align(.left) }
                    Button("Center") { commands.align(.center) }
                    Button("Align right") { commands.align(.right) }
                } label: {
                    Image(systemName: "text.alignleft").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72)).frame(width: 24, height: 22)
                }.menuStyle(.borderlessButton).fixedSize()
            }

            ZStack(alignment: .topLeading) {
                RichScratchpadEditor(data: $store.richText, commands: commands) { typing in
                    model.onTyping?(typing)
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if store.richText.isEmpty {
                    Text("Write, plan, or keep a quick note…")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.38))
                        .padding(.leading, 9).padding(.top, 9)
                        .allowsHitTesting(false)
                }
            }
            .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.07), lineWidth: 1))
        }
        .padding(.top, 2)
        .accessibilityElement(children: .contain)
        .onDisappear { model.onTyping?(false) }
    }

    private func formatButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.75)).frame(width: 23, height: 22)
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private func colorChoice(_ title: String, _ color: NSColor, action: @escaping (NSColor) -> Void) -> some View {
        Button { action(color) } label: {
            Label(title, systemImage: "circle.fill").foregroundStyle(Color(nsColor: color))
        }
    }
}

private struct RichScratchpadEditor: NSViewRepresentable {
    @Binding var data: Data
    let commands: ScratchpadCommands
    let onTyping: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder

        let textView = ChecklistTextView()
        textView.onFocus = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onTyping(true)
        }
        textView.delegate = context.coordinator
        textView.isRichText = true
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textColor = .white
        textView.insertionPointColor = .white
        textView.font = .systemFont(ofSize: 12)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView
        commands.textView = textView
        context.coordinator.load(data, into: textView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? NSTextView else { return }
        commands.textView = textView
        context.coordinator.parent = self
        context.coordinator.load(data, into: textView)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichScratchpadEditor
        private var lastLoaded = Data()
        init(_ parent: RichScratchpadEditor) { self.parent = parent }

        func load(_ data: Data, into textView: NSTextView) {
            guard data != lastLoaded, !textView.hasMarkedText() else { return }
            lastLoaded = data
            if data.isEmpty {
                textView.textStorage?.setAttributedString(NSAttributedString(string: ""))
            } else if let value = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
                textView.textStorage?.setAttributedString(value)
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let range = NSRange(location: 0, length: textView.string.utf16.count)
            guard let data = try? textView.attributedString().data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) else { return }
            lastLoaded = data
            parent.data = data
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.onTyping(false)
        }
    }
}

private final class ChecklistTextView: NSTextView {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        onFocus?()
        return super.becomeFirstResponder()
    }

    override func mouseDown(with event: NSEvent) {
        guard let layoutManager, let textContainer, let storage = textStorage else {
            super.mouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
        let character = layoutManager.characterIndexForGlyph(at: glyph)
        let source = string as NSString
        guard character < source.length else { super.mouseDown(with: event); return }
        let line = source.lineRange(for: NSRange(location: character, length: 0))
        guard line.length > 0 else { super.mouseDown(with: event); return }
        let marker = source.substring(with: NSRange(location: line.location, length: 1))
        guard (marker == "☐" || marker == "☑"), character <= line.location + 1 else {
            super.mouseDown(with: event)
            return
        }

        let checked = marker == "☐"
        let replacement = checked ? "☑" : "☐"
        let markerRange = NSRange(location: line.location, length: 1)
        guard shouldChangeText(in: markerRange, replacementString: replacement) else { return }
        storage.replaceCharacters(in: markerRange, with: replacement)
        let lineRange = (string as NSString).lineRange(for: NSRange(location: line.location, length: 0))
        let styleRange = NSRange(location: line.location, length: min(lineRange.length, storage.length - line.location))
        if checked {
            storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                   .foregroundColor: NSColor.systemGreen], range: styleRange)
        } else {
            storage.removeAttribute(.strikethroughStyle, range: styleRange)
            storage.addAttribute(.foregroundColor, value: NSColor.white, range: styleRange)
        }
        didChangeText()
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        if let text = string as? String, text == " ", let storage = textStorage {
            let ns = self.string as NSString
            let sel = selectedRange()
            let line = ns.lineRange(for: NSRange(location: sel.location, length: 0))
            let prefix = ns.substring(with: NSRange(location: line.location, length: max(0, sel.location - line.location)))
            if prefix == "-" {
                let r = NSRange(location: line.location, length: 1)
                if shouldChangeText(in: r, replacementString: "• ") {
                    storage.replaceCharacters(in: r, with: "• ")
                    didChangeText()
                    return
                }
            } else if prefix == "[]" {
                let r = NSRange(location: line.location, length: 2)
                if shouldChangeText(in: r, replacementString: "☐ ") {
                    storage.replaceCharacters(in: r, with: "☐ ")
                    didChangeText()
                    return
                }
            }
        }
        super.insertText(string, replacementRange: replacementRange)
    }
}
