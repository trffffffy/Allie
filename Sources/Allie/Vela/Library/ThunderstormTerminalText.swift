import DroppyKit
//
//  ThunderstormTerminalText.swift
//  Droppy
//
//  A command's output read the way a terminal reads it, a chunk at a time:
//
//  - ANSI colours and styles (the 16 colours, the 256-colour palette and
//    24-bit colour; bold, dim, italic, underline, inverse, strikethrough),
//  - a carriage return that sends the cursor back to the start of the line,
//    so a progress line rewrites itself in place instead of piling up,
//  - backspace, erase-in-line, cursor left and right on the current line,
//  - "clear screen", which empties the output,
//  - every other escape sequence (titles, hyperlinks, cursor moves between
//    lines, private modes) read and dropped, so no stray `[0K` reaches the
//    window.
//
//  `ThunderstormTerminalBuffer` is not thread-safe: the queue that reads a
//  command's pipe owns it. It hands back plain value lines
//  (`ThunderstormTerminalLine`); the main actor turns them into attributed
//  text (`ThunderstormTerminalRendering`).
//

import AppKit
import Foundation

// MARK: - Styles

enum ThunderstormTerminalColor: Hashable, Sendable {
    /// 0 to 255: the 16 named colours, then the 6×6×6 cube, then greys.
    case palette(Int)
    case rgb(UInt8, UInt8, UInt8)
}

struct ThunderstormTerminalStyle: Hashable, Sendable {
    var foreground: ThunderstormTerminalColor?
    var background: ThunderstormTerminalColor?
    var isBold = false
    var isDim = false
    var isItalic = false
    var isUnderlined = false
    var isInverse = false
    var isStruck = false

    static let plain = ThunderstormTerminalStyle()
}

/// A run of text in one style.
struct ThunderstormTerminalRun: Hashable, Sendable {
    var text: String
    var style: ThunderstormTerminalStyle
}

/// One line of output, without its line break.
struct ThunderstormTerminalLine: Hashable, Sendable {
    var runs: [ThunderstormTerminalRun]

    var plainText: String { runs.map(\.text).joined() }
    var isEmpty: Bool { runs.allSatisfy { $0.text.isEmpty } }
}

/// What a chunk of output changed.
struct ThunderstormTerminalUpdate: Sendable {
    /// The output was cleared (`clear`, ESC [2J) before the lines below.
    var clears = false
    /// Lines that ended, oldest first.
    var committed: [ThunderstormTerminalLine] = []
    /// The line still being written, when it changed.
    var current: ThunderstormTerminalLine?

    var isEmpty: Bool { !clears && committed.isEmpty && current == nil }

    /// `next` applied after this one.
    mutating func merge(_ next: ThunderstormTerminalUpdate) {
        if next.clears {
            self = next
            return
        }
        committed += next.committed
        if next.current != nil || !next.committed.isEmpty {
            current = next.current
        }
    }
}

// MARK: - The reader

final class ThunderstormTerminalBuffer {
    /// A line this long with no line break is ended where it stands, so a
    /// command that prints one enormous line still shows and still trims.
    static let maximumLineLength = 8_192

    private struct Cell {
        var text: String
        var style: ThunderstormTerminalStyle
    }

    private enum State {
        case text
        case escape
        /// ESC followed by a character that takes one more (ESC ( B).
        case escapeIntermediate
        case csi(String)
        case osc
        /// ESC inside an OSC: a backslash ends it.
        case oscEscape
    }

    private var cells: [Cell] = []
    private var cursor = 0
    private var style = ThunderstormTerminalStyle.plain
    private var state = State.text
    /// The end of a multibyte character split across two reads.
    private var pendingBytes: [UInt8] = []
    /// The last scalar written joins the next one (a zero width joiner).
    private var joinsNext = false

    /// Reads `data` and says what changed.
    func feed(_ data: Data) -> ThunderstormTerminalUpdate {
        var bytes = pendingBytes
        bytes.append(contentsOf: data)
        let complete = Self.completeUTF8Prefix(of: bytes)
        pendingBytes = Array(bytes[complete...])
        let text = String(decoding: bytes[..<complete], as: UTF8.self)
        return read(text)
    }

    /// The command ended: whatever was half written is flushed.
    func finish() -> ThunderstormTerminalUpdate {
        guard !pendingBytes.isEmpty else { return ThunderstormTerminalUpdate() }
        let text = String(decoding: pendingBytes, as: UTF8.self)
        pendingBytes = []
        return read(text)
    }

    private func read(_ text: String) -> ThunderstormTerminalUpdate {
        var update = ThunderstormTerminalUpdate()
        var currentChanged = false

        for scalar in text.unicodeScalars {
            switch state {
            case .text:
                switch scalar.value {
                case 0x1B:
                    state = .escape
                case 0x0A: // line feed: the line is done
                    update.committed.append(line())
                    cells.removeAll(keepingCapacity: true)
                    cursor = 0
                    joinsNext = false
                    currentChanged = true
                case 0x0D: // carriage return: back to the start
                    cursor = 0
                    joinsNext = false
                case 0x08: // backspace
                    cursor = max(0, cursor - 1)
                    joinsNext = false
                case 0x09: // tab, to the next multiple of eight
                    let stop = (cursor / 8 + 1) * 8
                    while cursor < stop { place(" ") }
                    currentChanged = true
                case 0x00..<0x20, 0x7F:
                    break
                default:
                    put(scalar)
                    currentChanged = true
                    if cells.count >= Self.maximumLineLength {
                        update.committed.append(line())
                        cells.removeAll(keepingCapacity: true)
                        cursor = 0
                    }
                }
            case .escape:
                switch scalar {
                case "[": state = .csi("")
                case "]": state = .osc
                case "(", ")", "*", "+", "#", "%": state = .escapeIntermediate
                default: state = .text
                }
            case .escapeIntermediate:
                state = .text
            case .csi(let parameters):
                if (0x40...0x7E).contains(scalar.value) {
                    state = .text
                    switch performCSI(parameters, final: Character(scalar)) {
                    case .nothing: break
                    case .lineChanged: currentChanged = true
                    case .cleared:
                        update = ThunderstormTerminalUpdate()
                        update.clears = true
                        currentChanged = true
                    }
                } else if parameters.count < 64 {
                    state = .csi(parameters + String(Character(scalar)))
                } else {
                    // Not a sequence anyone writes: drop it.
                    state = .text
                }
            case .osc:
                if scalar.value == 0x07 { state = .text }
                else if scalar.value == 0x1B { state = .oscEscape }
            case .oscEscape:
                state = scalar == "\\" ? .text : .osc
            }
        }

        if currentChanged {
            update.current = line()
        }
        return update
    }

    // MARK: Writing

    private func put(_ scalar: Unicode.Scalar) {
        // Marks, variation selectors and anything after a joiner belong to
        // the character before them, so an accented letter or a family
        // emoji stays one cell.
        let properties = scalar.properties
        let attaches = joinsNext
            || properties.generalCategory == .nonspacingMark
            || properties.generalCategory == .enclosingMark
            || properties.isVariationSelector
            || scalar.value == 0x200D
            || (0x1F3FB...0x1F3FF).contains(scalar.value)
        joinsNext = scalar.value == 0x200D
        if attaches, cursor > 0, cursor <= cells.count {
            cells[cursor - 1].text.unicodeScalars.append(scalar)
            return
        }
        place(String(Character(scalar)))
    }

    private func place(_ text: String) {
        // A cursor moved past the end pads with blanks, but never past the
        // longest line kept: one "ESC[2000000000G" would otherwise ask for
        // billions of cells.
        cursor = min(cursor, Self.maximumLineLength)
        let cell = Cell(text: text, style: style)
        if cursor < cells.count {
            cells[cursor] = cell
        } else {
            while cells.count < cursor {
                cells.append(Cell(text: " ", style: .plain))
            }
            cells.append(cell)
        }
        cursor += 1
    }

    private func line() -> ThunderstormTerminalLine {
        var runs: [ThunderstormTerminalRun] = []
        for cell in cells {
            if let last = runs.indices.last, runs[last].style == cell.style {
                runs[last].text += cell.text
            } else {
                runs.append(ThunderstormTerminalRun(text: cell.text, style: cell.style))
            }
        }
        return ThunderstormTerminalLine(runs: runs)
    }

    // MARK: Control sequences

    private enum CSIEffect {
        case nothing
        case lineChanged
        case cleared
    }

    private func performCSI(_ parameters: String, final: Character) -> CSIEffect {
        // Private modes (ESC [?25l and the like) change nothing we draw.
        if parameters.hasPrefix("?") || parameters.hasPrefix(">") || parameters.hasPrefix("=") { return .nothing }
        // Parameters are separated by semicolons; a colour may carry its
        // own parts after colons (38:2::255:0:0).
        let groups: [[Int]] = parameters
            .split(separator: ";", omittingEmptySubsequences: false)
            .map { group in group.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) ?? 0 } }
        let first = groups.first?.first ?? 0
        switch final {
        case "m":
            applySGR(groups)
            return .nothing
        case "K":
            switch first {
            case 1:
                for index in 0..<min(cursor + 1, cells.count) {
                    cells[index] = Cell(text: " ", style: .plain)
                }
            case 2:
                cells.removeAll(keepingCapacity: true)
            default:
                if cursor < cells.count { cells.removeSubrange(cursor...) }
            }
            return .lineChanged
        case "G":
            // Clamped, with no arithmetic that can overflow on a huge or
            // negative parameter.
            cursor = first <= 1 ? 0 : min(first - 1, Self.maximumLineLength)
            return .nothing
        case "C":
            cursor = min(cursor + min(max(1, first), Self.maximumLineLength), Self.maximumLineLength)
            return .nothing
        case "D":
            cursor = max(0, cursor - max(1, first))
            return .nothing
        case "J":
            guard first >= 2 else { return .nothing }
            cells.removeAll(keepingCapacity: true)
            cursor = 0
            return .cleared
        default:
            return .nothing
        }
    }

    private func applySGR(_ groups: [[Int]]) {
        var index = 0
        while index < groups.count {
            let group = groups[index]
            let code = group.first ?? 0
            switch code {
            case 0: style = .plain
            case 1: style.isBold = true
            case 2: style.isDim = true
            case 3: style.isItalic = true
            case 4: style.isUnderlined = true
            case 7: style.isInverse = true
            case 9: style.isStruck = true
            case 21, 22:
                style.isBold = false
                style.isDim = false
            case 23: style.isItalic = false
            case 24: style.isUnderlined = false
            case 27: style.isInverse = false
            case 29: style.isStruck = false
            case 30...37: style.foreground = .palette(code - 30)
            case 39: style.foreground = nil
            case 40...47: style.background = .palette(code - 40)
            case 49: style.background = nil
            case 90...97: style.foreground = .palette(code - 90 + 8)
            case 100...107: style.background = .palette(code - 100 + 8)
            case 38, 48:
                var color: ThunderstormTerminalColor?
                if group.count > 1 {
                    // The colon form keeps the whole colour in this group.
                    if group[1] == 5, group.count > 2 {
                        color = .palette(min(max(group[2], 0), 255))
                    } else if group[1] == 2 {
                        let values = Array(group.dropFirst(2))
                        if values.count >= 4 {
                            color = Self.rgb(values[1], values[2], values[3])
                        } else if values.count == 3 {
                            color = Self.rgb(values[0], values[1], values[2])
                        }
                    }
                } else if index + 1 < groups.count {
                    let mode = groups[index + 1].first ?? 0
                    if mode == 5, index + 2 < groups.count {
                        color = .palette(min(max(groups[index + 2].first ?? 0, 0), 255))
                        index += 2
                    } else if mode == 2, index + 4 < groups.count {
                        color = Self.rgb(
                            groups[index + 2].first ?? 0,
                            groups[index + 3].first ?? 0,
                            groups[index + 4].first ?? 0
                        )
                        index += 4
                    } else {
                        index += 1
                    }
                }
                if code == 38 { style.foreground = color } else { style.background = color }
            default:
                break
            }
            index += 1
        }
    }

    private static func rgb(_ red: Int, _ green: Int, _ blue: Int) -> ThunderstormTerminalColor {
        .rgb(UInt8(clamping: red), UInt8(clamping: green), UInt8(clamping: blue))
    }

    // MARK: UTF-8

    /// How many leading bytes of `bytes` hold whole characters: a character
    /// cut off by the end of a read waits for the next one.
    static func completeUTF8Prefix(of bytes: [UInt8]) -> Int {
        let count = bytes.count
        var back = 0
        // A sequence is at most four bytes; look at the last lead byte.
        while back < min(4, count) {
            let byte = bytes[count - 1 - back]
            if byte & 0b1100_0000 == 0b1000_0000 {
                back += 1
                continue
            }
            let needed: Int
            if byte & 0b1000_0000 == 0 { needed = 1 }
            else if byte & 0b1110_0000 == 0b1100_0000 { needed = 2 }
            else if byte & 0b1111_0000 == 0b1110_0000 { needed = 3 }
            else if byte & 0b1111_1000 == 0b1111_0000 { needed = 4 }
            else { return count }
            return back + 1 >= needed ? count : count - 1 - back
        }
        return count
    }
}

// MARK: - Drawing

/// Lines as attributed text in the output window's monospaced font, in
/// colours that read on either appearance. Safe off the main thread: the
/// queue that reads a command's output draws its lines too.
enum ThunderstormTerminalRendering {
    static let fontSize: CGFloat = 12

    static var regularFont: NSFont { .monospacedSystemFont(ofSize: fontSize, weight: .regular) }
    static var boldFont: NSFont { .monospacedSystemFont(ofSize: fontSize, weight: .bold) }

    static func attributedString(for lines: [ThunderstormTerminalLine], trailingNewline: Bool) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            append(line, to: result)
            if trailingNewline || index < lines.count - 1 {
                result.append(NSAttributedString(string: "\n", attributes: baseAttributes))
            }
        }
        return result
    }

    static func attributedString(for line: ThunderstormTerminalLine) -> NSAttributedString {
        let result = NSMutableAttributedString()
        append(line, to: result)
        return result
    }

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: regularFont, .foregroundColor: NSColor.labelColor]
    }

    private static func append(_ line: ThunderstormTerminalLine, to result: NSMutableAttributedString) {
        for run in line.runs where !run.text.isEmpty {
            result.append(NSAttributedString(string: run.text, attributes: attributes(for: run.style)))
        }
    }

    private static func attributes(for style: ThunderstormTerminalStyle) -> [NSAttributedString.Key: Any] {
        if style == .plain { return baseAttributes }
        var foreground = style.foreground.map(color(for:)) ?? NSColor.labelColor
        var background = style.background.map(color(for:))
        if style.isInverse {
            let swapped = background ?? NSColor.textBackgroundColor
            background = foreground
            foreground = swapped
        }
        if style.isDim {
            foreground = foreground.withAlphaComponent(0.6)
        }
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font(bold: style.isBold, italic: style.isItalic),
            .foregroundColor: foreground,
        ]
        if let background { attributes[.backgroundColor] = background }
        if style.isUnderlined { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if style.isStruck { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return attributes
    }

    private static func font(bold: Bool, italic: Bool) -> NSFont {
        let font = bold ? boldFont : regularFont
        guard italic else { return font }
        let descriptor = font.fontDescriptor.withSymbolicTraits(.italic)
        return NSFont(descriptor: descriptor, size: fontSize) ?? font
    }

    /// The 16 named colours follow the appearance: the light palette is
    /// darker so yellow and white stay readable on a light window.
    private static func color(for color: ThunderstormTerminalColor) -> NSColor {
        switch color {
        case .rgb(let red, let green, let blue):
            return NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
        case .palette(let index):
            if index < 16 { return named[max(0, index)] }
            if index < 232 {
                let value = index - 16
                let levels: [CGFloat] = [0, 95, 135, 175, 215, 255]
                return NSColor(
                    srgbRed: levels[value / 36] / 255,
                    green: levels[(value / 6) % 6] / 255,
                    blue: levels[value % 6] / 255,
                    alpha: 1
                )
            }
            let grey = CGFloat(8 + (min(index, 255) - 232) * 10) / 255
            return NSColor(srgbRed: grey, green: grey, blue: grey, alpha: 1)
        }
    }

    nonisolated(unsafe) private static let named: [NSColor] = {
        // (dark appearance, light appearance) per colour, 0 to 15.
        let pairs: [(UInt32, UInt32)] = [
            (0x4D4D4D, 0x000000), (0xFF6B6B, 0xC4271F), (0x5FD07A, 0x1F8A3A), (0xE5C15A, 0x8F6A00),
            (0x6CA8FF, 0x1F5BD6), (0xD48CFF, 0x8E3FC2), (0x5FD3D9, 0x137E8A), (0xD9D9D9, 0x5E5E5E),
            (0x8C8C8C, 0x6E6E6E), (0xFF8F8F, 0xE0352B), (0x86E59E, 0x2BA34B), (0xF5D77A, 0xA67C00),
            (0x92BEFF, 0x3170E8), (0xE2AEFF, 0xA651D8), (0x8BE6EA, 0x1997A6), (0xFFFFFF, 0x2B2B2B),
        ]
        return pairs.map { dark, light in
            NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return hex(isDark ? dark : light)
            }
        }
    }()

    private static func hex(_ value: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}
