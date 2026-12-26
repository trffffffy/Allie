import DroppyKit
//
//  ThunderstormAIMarkdown.swift
//  Droppy
//
//  How a reply reads: Markdown blocks (headings, paragraphs, lists, quotes,
//  tables, rules), code blocks with a Copy button, and math. Inline styling
//  and links come from Foundation's own Markdown parser, block by block, the
//  way Thunderstorm's extension pages render theirs.
//
//  Math is drawn as text: TeX between $…$, \(…\), $$…$$ or \[…\] becomes
//  Unicode (Greek letters, operators, fractions, sub- and superscripts,
//  roots, accents, double-struck sets) set in an italic serif, with display
//  math centred on its own line. A formula still being written shows an
//  ellipsis until it closes, and a dollar amount stays money: "$5" opens
//  nothing, since a closing "$" must follow a non-space and must not be
//  followed by a digit.
//

import AppKit
import SwiftUI

// MARK: - Blocks

enum ThunderstormAIMarkdownBlock: Hashable {
    case heading(Int, String)
    case paragraph(String)
    case listItem(String, marker: String, depth: Int)
    case quote(String)
    case code(language: String, code: String)
    case math(String, isComplete: Bool)
    case table(header: [String], rows: [[String]])
    case rule
}

enum ThunderstormAIMarkdownParser {
    /// `streaming`: the text may stop mid-block, so an open formula shows
    /// as still coming rather than as its raw source.
    static func blocks(_ markdown: String, streaming: Bool) -> [ThunderstormAIMarkdownBlock] {
        parse(markdown, streaming: streaming).blocks
    }

    /// The blocks, and where the text last came to rest: the end of the last
    /// blank line outside a code block or a formula. Nothing after that
    /// point can change a block before it, so a reply still streaming in
    /// only parses again from there (`ThunderstormAIMarkdownBlockCache`).
    struct Parsed {
        let blocks: [ThunderstormAIMarkdownBlock]
        /// Blocks that end before the resting point.
        let settledBlockCount: Int
        /// The resting point, in UTF-8 bytes from the start.
        let settledByteCount: Int
    }

    static func parse(_ markdown: String, streaming: Bool) -> Parsed {
        var blocks: [ThunderstormAIMarkdownBlock] = []
        var settledLineCount = 0
        var settledBlockCount = 0
        var paragraph: [String] = []
        let lines = markdown.components(separatedBy: "\n")
        var index = 0

        func flushParagraph() {
            let text = paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { blocks.append(.paragraph(text)) }
            paragraph = []
        }

        while index < lines.count {
            let raw = lines[index]
            let line = raw.trimmingCharacters(in: .whitespaces)
            index += 1

            // Code: until the closing fence, or the end.
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                flushParagraph()
                let fence = String(line.prefix(3))
                let language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[index])
                    index += 1
                }
                if index < lines.count { index += 1 }
                blocks.append(.code(language: language, code: code.joined(separator: "\n")))
                continue
            }

            // Display math: $$ … $$ or \[ … \], on one line or several.
            if line.hasPrefix("$$") || line.hasPrefix("\\[") {
                let closer = line.hasPrefix("$$") ? "$$" : "\\]"
                let opening = String(line.dropFirst(2))
                if let close = opening.range(of: closer) {
                    flushParagraph()
                    blocks.append(.math(String(opening[..<close.lowerBound]), isComplete: true))
                    let rest = opening[close.upperBound...].trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty { paragraph.append(rest) }
                    continue
                }
                var body = [opening]
                var cursor = index
                var closed = false
                while cursor < lines.count {
                    let next = lines[cursor]
                    cursor += 1
                    if let close = next.range(of: closer) {
                        body.append(String(next[..<close.lowerBound]))
                        closed = true
                        break
                    }
                    body.append(next)
                }
                if closed || streaming {
                    flushParagraph()
                    index = cursor
                    blocks.append(.math(body.joined(separator: "\n"), isComplete: closed))
                    continue
                }
                // Never closed: it was text after all.
                paragraph.append(raw)
                continue
            }

            if line.isEmpty {
                flushParagraph()
                // A final split component after one newline is not a
                // completed blank line. The next chunk may continue this
                // paragraph, so only settle a blank line whose newline has
                // already arrived.
                if index < lines.count {
                    settledLineCount = index
                    settledBlockCount = blocks.count
                }
                continue
            }

            if line.contains("|"), index < lines.count, isTableSeparator(lines[index]) {
                flushParagraph()
                let header = tableCells(line)
                index += 1
                var rows: [[String]] = []
                while index < lines.count {
                    let row = lines[index].trimmingCharacters(in: .whitespaces)
                    guard !row.isEmpty, row.contains("|") else { break }
                    rows.append(tableCells(row))
                    index += 1
                }
                blocks.append(.table(header: header, rows: rows))
                continue
            }

            if line.hasPrefix("#") {
                let level = line.prefix(while: { $0 == "#" }).count
                let rest = line.dropFirst(level)
                if level <= 6, rest.first == " " || rest.isEmpty {
                    flushParagraph()
                    blocks.append(.heading(level, rest.trimmingCharacters(in: .whitespaces)))
                    continue
                }
            }

            if line == "---" || line == "***" || line == "___" {
                flushParagraph()
                blocks.append(.rule)
                continue
            }

            if line.hasPrefix(">") {
                flushParagraph()
                blocks.append(.quote(String(line.dropFirst()).trimmingCharacters(in: .whitespaces)))
                continue
            }

            let indent = raw.prefix(while: { $0 == " " || $0 == "\t" }).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let depth = min(indent / 2, 4)
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flushParagraph()
                var text = String(line.dropFirst(2))
                var marker = "•"
                if text.hasPrefix("[ ] ") {
                    marker = "☐"
                    text = String(text.dropFirst(4))
                } else if text.lowercased().hasPrefix("[x] ") {
                    marker = "☑"
                    text = String(text.dropFirst(4))
                }
                blocks.append(.listItem(text, marker: marker, depth: depth))
                continue
            }
            if let dot = line.firstIndex(where: { $0 == "." || $0 == ")" }),
               !line[..<dot].isEmpty, line[..<dot].count <= 3, line[..<dot].allSatisfy(\.isNumber),
               line.index(after: dot) < line.endIndex, line[line.index(after: dot)] == " " {
                flushParagraph()
                blocks.append(.listItem(String(line[line.index(dot, offsetBy: 2)...]), marker: String(line[...dot]), depth: depth))
                continue
            }

            paragraph.append(raw)
        }
        flushParagraph()
        let settledByteCount = lines[..<settledLineCount].reduce(0) { $0 + $1.utf8.count + 1 }
        return Parsed(blocks: blocks, settledBlockCount: settledBlockCount, settledByteCount: settledByteCount)
    }

    private static func tableCells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-"), trimmed.contains("|") || trimmed.hasPrefix("-") else { return false }
        return trimmed.allSatisfy { "|-: ".contains($0) }
    }
}

// MARK: - Inline text and math

enum ThunderstormAIInline {
    enum Segment: Equatable {
        case text(String)
        case math(String)
        /// A formula still being written.
        case pendingMath
    }

    /// Splits text into prose and inline math. Inside `code` nothing is math.
    static func segments(_ text: String, streaming: Bool) -> [Segment] {
        guard text.contains("$") || text.contains("\\(") else { return [.text(text)] }
        let characters = Array(text)
        var segments: [Segment] = []
        var current = ""
        var index = 0
        var inCode = false

        func flush() {
            if !current.isEmpty { segments.append(.text(current)) }
            current = ""
        }

        while index < characters.count {
            let character = characters[index]
            if character == "`" {
                inCode.toggle()
                current.append(character)
                index += 1
                continue
            }
            if inCode {
                current.append(character)
                index += 1
                continue
            }
            // An escaped dollar is a dollar.
            if character == "\\", index + 1 < characters.count, characters[index + 1] == "$" {
                current.append("$")
                index += 2
                continue
            }
            if character == "\\", index + 1 < characters.count, characters[index + 1] == "(" {
                if let close = find(["\\", ")"], in: characters, from: index + 2) {
                    flush()
                    segments.append(.math(String(characters[(index + 2)..<close])))
                    index = close + 2
                    continue
                }
                if streaming {
                    flush()
                    segments.append(.pendingMath)
                    return segments
                }
            }
            if character == "$" {
                let isDouble = index + 1 < characters.count && characters[index + 1] == "$"
                let start = index + (isDouble ? 2 : 1)
                if start < characters.count, !characters[start].isWhitespace,
                   let close = closingDollar(in: characters, from: start, double: isDouble) {
                    flush()
                    segments.append(.math(String(characters[start..<close])))
                    index = close + (isDouble ? 2 : 1)
                    continue
                }
                if streaming, start < characters.count, !characters[start].isWhitespace {
                    let rest = String(characters[start...])
                    if rest.contains("\\") || rest.contains("^") || rest.contains("_") || rest.contains("{") {
                        flush()
                        segments.append(.pendingMath)
                        return segments
                    }
                }
            }
            current.append(character)
            index += 1
        }
        flush()
        return segments
    }

    private static func find(_ needle: [Character], in characters: [Character], from start: Int) -> Int? {
        guard needle.count <= characters.count else { return nil }
        var index = start
        while index + needle.count <= characters.count {
            if Array(characters[index..<(index + needle.count)]) == needle { return index }
            index += 1
        }
        return nil
    }

    /// A closing "$": after a non-space, not followed by a digit.
    private static func closingDollar(in characters: [Character], from start: Int, double: Bool) -> Int? {
        var index = start
        while index < characters.count {
            if characters[index] == "\n", !double, index + 1 < characters.count, characters[index + 1] == "\n" { return nil }
            if characters[index] == "$", characters[index - 1] != "\\" {
                if double {
                    if index + 1 < characters.count, characters[index + 1] == "$" { return index }
                } else if !characters[index - 1].isWhitespace,
                          !(index + 1 < characters.count && characters[index + 1].isNumber) {
                    return index
                }
            }
            index += 1
        }
        return nil
    }

    /// Prose as Markdown and math in an italic serif, as one string.
    static func attributed(_ text: String, streaming: Bool, mathFont: Font) -> AttributedString {
        var result = AttributedString()
        for segment in segments(text, streaming: streaming) {
            switch segment {
            case .text(let prose):
                let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                result += (try? AttributedString(markdown: prose, options: options)) ?? AttributedString(prose)
            case .math(let latex):
                var math = AttributedString(ThunderstormAILaTeX.render(latex))
                math.font = mathFont
                result += math
            case .pendingMath:
                var pending = AttributedString("…")
                pending.foregroundColor = .secondary
                result += pending
            }
        }
        return result
    }
}

// MARK: - TeX to Unicode

enum ThunderstormAILaTeX {
    static func render(_ latex: String) -> String {
        var parser = Parser(Array(latex))
        return parser.parse(until: nil)
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private struct Parser {
        let characters: [Character]
        var index = 0

        init(_ characters: [Character]) {
            self.characters = characters
        }

        mutating func parse(until terminator: Character?) -> String {
            var output = ""
            while index < characters.count {
                let character = characters[index]
                if let terminator, character == terminator {
                    index += 1
                    return output
                }
                switch character {
                case "\\":
                    output += command()
                case "{":
                    index += 1
                    output += parse(until: "}")
                case "^":
                    index += 1
                    output += script(ThunderstormAILaTeX.superscripts, fallback: "^")
                case "_":
                    index += 1
                    output += script(ThunderstormAILaTeX.subscripts, fallback: "_")
                case "&":
                    output += "  "
                    index += 1
                case "~":
                    output += " "
                    index += 1
                default:
                    output.append(character)
                    index += 1
                }
            }
            return output
        }

        /// The next argument: a group, a command, or one character.
        mutating func argument() -> String {
            while index < characters.count, characters[index] == " " { index += 1 }
            guard index < characters.count else { return "" }
            let character = characters[index]
            if character == "{" {
                index += 1
                return parse(until: "}")
            }
            if character == "\\" { return command() }
            index += 1
            return String(character)
        }

        mutating func optionalArgument() -> String? {
            guard index < characters.count, characters[index] == "[" else { return nil }
            index += 1
            return parse(until: "]")
        }

        mutating func script(_ map: [Character: Character], fallback: String) -> String {
            let content = argument()
            let mapped = content.compactMap { map[$0] }
            if mapped.count == content.count, !content.isEmpty { return String(mapped) }
            return content.count == 1 ? fallback + content : fallback + "(" + content + ")"
        }

        mutating func command() -> String {
            index += 1
            guard index < characters.count else { return "\\" }
            let first = characters[index]
            guard first.isLetter else {
                index += 1
                switch first {
                case ",", ":", ";", " ": return " "
                case "!": return ""
                case "\\": return "\n"
                case "{", "}", "$", "%", "#", "&", "_": return String(first)
                case "|": return "‖"
                default: return String(first)
                }
            }
            var name = ""
            while index < characters.count, characters[index].isLetter {
                name.append(characters[index])
                index += 1
            }
            switch name {
            case "frac", "dfrac", "tfrac", "cfrac":
                let numerator = argument()
                let denominator = argument()
                return ThunderstormAILaTeX.fraction(numerator, denominator)
            case "sqrt":
                let degree = optionalArgument()
                let radicand = argument()
                let root = radicand.count > 1 ? "√(" + radicand + ")" : "√" + radicand
                guard let degree, !degree.isEmpty else { return root }
                let small = String(degree.compactMap { ThunderstormAILaTeX.superscripts[$0] })
                return (small.count == degree.count ? small : degree) + root
            case "text", "textrm", "textit", "textbf", "mathrm", "mathbf", "mathit", "mathsf", "mathtt", "operatorname", "boldsymbol", "mbox":
                return argument()
            case "mathbb":
                return String(argument().map { ThunderstormAILaTeX.doubleStruck[$0] ?? $0 })
            case "mathcal", "mathscr":
                return argument()
            case "hat", "widehat": return ThunderstormAILaTeX.accent(argument(), "\u{0302}")
            case "bar", "overline": return ThunderstormAILaTeX.accent(argument(), "\u{0305}")
            case "vec", "overrightarrow": return ThunderstormAILaTeX.accent(argument(), "\u{20D7}")
            case "dot": return ThunderstormAILaTeX.accent(argument(), "\u{0307}")
            case "ddot": return ThunderstormAILaTeX.accent(argument(), "\u{0308}")
            case "tilde", "widetilde": return ThunderstormAILaTeX.accent(argument(), "\u{0303}")
            case "underline": return ThunderstormAILaTeX.accent(argument(), "\u{0332}")
            case "left", "right", "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "displaystyle", "textstyle", "limits", "nolimits":
                // A sizing word: the delimiter after it is kept as is.
                if index < characters.count, characters[index] == "." { index += 1 }
                return ""
            case "begin", "end":
                _ = argument()
                return ""
            case "quad": return "  "
            case "qquad": return "    "
            case "binom":
                let top = argument()
                let bottom = argument()
                return "(" + top + " choose " + bottom + ")"
            default:
                if let symbol = ThunderstormAILaTeX.symbols[name] { return symbol }
                if ThunderstormAILaTeX.functions.contains(name) { return name }
                return name
            }
        }
    }

    static func fraction(_ numerator: String, _ denominator: String) -> String {
        if numerator.count == 1, denominator.count == 1, numerator.first?.isNumber == true, denominator.first?.isNumber == true {
            let top = String(numerator.compactMap { superscripts[$0] })
            let bottom = String(denominator.compactMap { subscripts[$0] })
            return top + "⁄" + bottom
        }
        let simple: (String) -> Bool = { text in text.allSatisfy { $0.isLetter || $0.isNumber || "′.".contains($0) } }
        let top = simple(numerator) ? numerator : "(" + numerator + ")"
        let bottom = simple(denominator) ? denominator : "(" + denominator + ")"
        return top + "/" + bottom
    }

    static func accent(_ base: String, _ mark: Character) -> String {
        base.isEmpty ? "" : base.map { String($0) + String(mark) }.joined()
    }

    static let functions: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh",
        "log", "ln", "lg", "exp", "lim", "max", "min", "sup", "inf", "det", "dim", "ker", "gcd", "deg", "arg", "mod", "Pr",
    ]

    static let symbols: [String: String] = [
        // Greek
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ", "varepsilon": "ε", "zeta": "ζ",
        "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν",
        "xi": "ξ", "pi": "π", "varpi": "ϖ", "rho": "ρ", "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ",
        "upsilon": "υ", "phi": "ϕ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ",
        "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        // Operators
        "cdot": "·", "times": "×", "div": "÷", "pm": "±", "mp": "∓", "ast": "∗", "star": "⋆", "circ": "∘",
        "bullet": "•", "oplus": "⊕", "otimes": "⊗", "odot": "⊙", "setminus": "∖", "wedge": "∧", "vee": "∨",
        "land": "∧", "lor": "∨", "neg": "¬", "lnot": "¬", "cap": "∩", "cup": "∪", "sqcup": "⊔", "uplus": "⊎",
        "sum": "∑", "prod": "∏", "coprod": "∐", "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
        "bigcup": "⋃", "bigcap": "⋂", "bigoplus": "⨁", "bigotimes": "⨂",
        // Relations
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠", "approx": "≈", "equiv": "≡",
        "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝", "ll": "≪", "gg": "≫", "prec": "≺", "succ": "≻",
        "in": "∈", "notin": "∉", "ni": "∋", "subset": "⊂", "subseteq": "⊆", "supset": "⊃", "supseteq": "⊇",
        "perp": "⊥", "parallel": "∥", "mid": "∣", "vdash": "⊢", "models": "⊨", "doteq": "≐",
        // Arrows
        "to": "→", "rightarrow": "→", "leftarrow": "←", "gets": "←", "leftrightarrow": "↔", "Rightarrow": "⇒",
        "Leftarrow": "⇐", "Leftrightarrow": "⇔", "iff": "⇔", "implies": "⟹", "impliedby": "⟸", "mapsto": "↦",
        "longrightarrow": "⟶", "longleftarrow": "⟵", "longmapsto": "⟼", "uparrow": "↑", "downarrow": "↓",
        "updownarrow": "↕", "hookrightarrow": "↪", "rightleftharpoons": "⇌", "nearrow": "↗", "searrow": "↘",
        // Other
        "infty": "∞", "partial": "∂", "nabla": "∇", "forall": "∀", "exists": "∃", "nexists": "∄",
        "emptyset": "∅", "varnothing": "∅", "angle": "∠", "triangle": "△", "square": "□", "prime": "′",
        "ldots": "…", "dots": "…", "cdots": "⋯", "vdots": "⋮", "ddots": "⋱", "therefore": "∴", "because": "∵",
        "hbar": "ℏ", "ell": "ℓ", "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ", "wp": "℘", "top": "⊤", "bot": "⊥",
        "langle": "⟨", "rangle": "⟩", "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉",
        "lbrace": "{", "rbrace": "}", "vert": "|", "Vert": "‖", "degree": "°", "checkmark": "✓",
        "cdotp": "·", "colon": ":", "dagger": "†", "ddagger": "‡", "S": "§", "P": "¶", "copyright": "©",
    ]

    static let superscripts: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "−": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ", "i": "ⁱ", "a": "ᵃ", "b": "ᵇ",
        "c": "ᶜ", "d": "ᵈ", "e": "ᵉ", "f": "ᶠ", "g": "ᵍ", "h": "ʰ", "j": "ʲ", "k": "ᵏ", "l": "ˡ", "m": "ᵐ",
        "o": "ᵒ", "p": "ᵖ", "r": "ʳ", "s": "ˢ", "t": "ᵗ", "u": "ᵘ", "v": "ᵛ", "w": "ʷ", "x": "ˣ", "y": "ʸ",
        "z": "ᶻ", "T": "ᵀ", "′": "′", "*": "*", "∗": "*",
    ]

    static let subscripts: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "−": "₋", "=": "₌", "(": "₍", ")": "₎", "a": "ₐ", "e": "ₑ", "h": "ₕ", "i": "ᵢ",
        "j": "ⱼ", "k": "ₖ", "l": "ₗ", "m": "ₘ", "n": "ₙ", "o": "ₒ", "p": "ₚ", "r": "ᵣ", "s": "ₛ", "t": "ₜ",
        "u": "ᵤ", "v": "ᵥ", "x": "ₓ",
    ]

    static let doubleStruck: [Character: Character] = [
        "R": "ℝ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "C": "ℂ", "P": "ℙ", "H": "ℍ", "E": "𝔼", "F": "𝔽", "1": "𝟙",
    ]
}

// MARK: - Views

/// Remembers a reply's parsed blocks between the updates of a reply that
/// is still streaming in. The text only grows, so the blocks that ended
/// before its last resting point (`ThunderstormAIMarkdownParser.Parsed`)
/// are kept and only the rest is parsed again; a finished reply is parsed
/// once. Only the view's body uses it.
final class ThunderstormAIMarkdownBlockCache {
    private var lastText: String?
    private var lastStreaming = false
    private var lastBlocks: [ThunderstormAIMarkdownBlock] = []

    /// While streaming: the text up to its last resting point, and its blocks.
    private var settledText = ""
    private var settledBlocks: [ThunderstormAIMarkdownBlock] = []

    func blocks(for text: String, streaming: Bool) -> [ThunderstormAIMarkdownBlock] {
        if text == lastText, streaming == lastStreaming { return lastBlocks }
        let blocks: [ThunderstormAIMarkdownBlock]
        if streaming, lastStreaming, lastText != nil, text.utf8.starts(with: settledText.utf8) {
            let rest = String(decoding: text.utf8.dropFirst(settledText.utf8.count), as: UTF8.self)
            let parsed = ThunderstormAIMarkdownParser.parse(rest, streaming: true)
            blocks = settledBlocks + parsed.blocks
            if parsed.settledByteCount > 0 {
                settledText += String(decoding: rest.utf8.prefix(parsed.settledByteCount), as: UTF8.self)
                settledBlocks += parsed.blocks[..<parsed.settledBlockCount]
            }
        } else {
            let parsed = ThunderstormAIMarkdownParser.parse(text, streaming: streaming)
            blocks = parsed.blocks
            if streaming {
                settledText = String(decoding: text.utf8.prefix(parsed.settledByteCount), as: UTF8.self)
                settledBlocks = Array(parsed.blocks[..<parsed.settledBlockCount])
            } else {
                settledText = ""
                settledBlocks = []
            }
        }
        lastText = text
        lastStreaming = streaming
        lastBlocks = blocks
        return blocks
    }
}

/// A reply's Markdown, block by block.
struct ThunderstormAIMarkdownView: View {
    let text: String
    var isStreaming = false
    var fontSize: CGFloat = 13
    var secondary = false

    @State private var cache = ThunderstormAIMarkdownBlockCache()

    /// A block's place in the reply, and its kind: a reply grows at its
    /// end, so a block keeps its view while it grows, and gets a new one
    /// only when its text turns out to be something else (a paragraph
    /// becoming a table).
    private struct BlockID: Hashable {
        let ordinal: Int
        let kind: Int
    }

    private struct Entry: Identifiable {
        let id: BlockID
        let block: ThunderstormAIMarkdownBlock
    }

    var body: some View {
        let blocks = cache.blocks(for: text, streaming: isStreaming)
        let entries = blocks.enumerated().map { Entry(id: BlockID(ordinal: $0.offset, kind: $0.element.kind), block: $0.element) }
        VStack(alignment: .leading, spacing: fontSize * 0.6) {
            ForEach(entries) { entry in
                // Equatable: while a reply streams in, only its last block
                // (the one still growing) parses its inline Markdown again.
                ThunderstormAIMarkdownBlockView(block: entry.block, isStreaming: isStreaming, fontSize: fontSize)
                    .equatable()
            }
        }
        .foregroundStyle(secondary ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
        .textSelection(.enabled)
    }
}

private extension ThunderstormAIMarkdownBlock {
    var kind: Int {
        switch self {
        case .heading: return 0
        case .paragraph: return 1
        case .listItem: return 2
        case .quote: return 3
        case .code: return 4
        case .math: return 5
        case .table: return 6
        case .rule: return 7
        }
    }
}

/// One block of a reply.
private struct ThunderstormAIMarkdownBlockView: View, Equatable {
    let block: ThunderstormAIMarkdownBlock
    let isStreaming: Bool
    let fontSize: CGFloat

    private var mathFont: Font { .system(size: fontSize + 1, design: .serif).italic() }

    private func inline(_ text: String) -> Text {
        Text(ThunderstormAIInline.attributed(text, streaming: isStreaming, mathFont: mathFont))
    }

    var body: some View {
        switch block {
        case .heading(let level, let text):
            inline(text)
                .font(.system(size: fontSize + CGFloat(max(0, 4 - level) * 2), weight: level <= 2 ? .bold : .semibold))
                .padding(.top, level <= 2 ? fontSize * 0.3 : 0)
                .fixedSize(horizontal: false, vertical: true)
        case .paragraph(let text):
            inline(text)
                .font(.system(size: fontSize))
                .lineSpacing(fontSize * 0.2)
                .fixedSize(horizontal: false, vertical: true)
        case .listItem(let text, let marker, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: marker)
                    .font(.system(size: fontSize))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 12, alignment: .trailing)
                inline(text)
                    .font(.system(size: fontSize))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(depth) * 16)
        case .quote(let text):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(ThunderstormStyle.Ink.outline)
                    .frame(width: 3)
                inline(text)
                    .font(.system(size: fontSize))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let language, let code):
            ThunderstormAICodeBlock(language: language, code: code, fontSize: fontSize)
        case .math(let latex, let isComplete):
            ThunderstormAIDisplayMath(latex: latex, isComplete: isComplete, fontSize: fontSize)
        case .table(let header, let rows):
            table(header: header, rows: rows)
        case .rule:
            Divider().opacity(0.5)
        }
    }

    private func table(header: [String], rows: [[String]]) -> some View {
        let columns = max(header.count, rows.map(\.count).max() ?? 0)
        return ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    ForEach(0..<columns, id: \.self) { column in
                        inline(header.indices.contains(column) ? header[column] : "")
                            .font(.system(size: fontSize - 1, weight: .semibold))
                    }
                }
                Divider().opacity(0.5)
                // A table's rows only ever grow at the end, so a row's place
                // is its identity.
                ForEach(rows.indices, id: \.self) { rowIndex in
                    let row = rows[rowIndex]
                    GridRow {
                        ForEach(0..<columns, id: \.self) { column in
                            inline(row.indices.contains(column) ? row[column] : "")
                                .font(.system(size: fontSize - 1))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(10)
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ThunderstormStyle.Ink.controlFill))
    }
}

/// A code block: its language, a Copy button, the code in a monospaced
/// face that scrolls sideways rather than wrapping.
struct ThunderstormAICodeBlock: View {
    let language: String
    let code: String
    var fontSize: CGFloat = 13

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: language.isEmpty ? String(localized: "Code") : language)
                    .font(.system(size: fontSize - 2, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                } label: {
                    Label(copied ? String(localized: "Copied") : String(localized: "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: fontSize - 2, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(localized: "Copy code")))
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code)
                    .font(.system(size: fontSize - 1, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ThunderstormStyle.Ink.controlFill))
    }
}

/// Display math, centred on its own line; an ellipsis until it closes.
struct ThunderstormAIDisplayMath: View {
    let latex: String
    let isComplete: Bool
    var fontSize: CGFloat = 13

    var body: some View {
        Group {
            if isComplete {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(verbatim: ThunderstormAILaTeX.render(latex))
                        .font(.system(size: fontSize + 3, design: .serif).italic())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: true, vertical: true)
                        .padding(.vertical, 4)
                }
            } else {
                Text(verbatim: "…")
                    .font(.system(size: fontSize + 3, design: .serif))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel(Text(verbatim: latex))
    }
}
