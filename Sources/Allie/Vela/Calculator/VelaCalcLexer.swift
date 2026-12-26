import DroppyKit
//
//  ThunderstormCalcLexer.swift
//  Droppy
//
//  Turns what was typed into the calculator's tokens: numbers in the Mac's
//  own format (a decimal comma, space, apostrophe or underscore grouping),
//  scientific notation, hex, binary and octal, written multipliers ("3k",
//  "2.5 million"), units and currencies after an amount (and currency
//  symbols before one), operators, functions and words.
//

import Foundation

/// What a calculation needs from outside it.
struct ThunderstormCalcContext: Sendable {
    var locale: Locale = .autoupdatingCurrent
    /// The pixel density pixels, ems and rems convert at.
    var pixelsPerInch = ThunderstormCalcUnits.referencePixelsPerInch
    /// Units of each currency per euro, by uppercase code.
    var rates: [String: Double] = [:]
    var currencies: ThunderstormCalcCurrencies.Index
    /// Unit names in the Mac's language, lowercased, to unit ids.
    var localizedUnitNames: [String: String] = [:]
    /// Whether a word that is both a unit and money ("pounds") means money.
    var prefersCurrency = false

    var decimalSeparator: Character {
        locale.decimalSeparator?.first ?? "."
    }

    var groupingSeparator: Character {
        locale.groupingSeparator?.first ?? ","
    }
}

enum ThunderstormCalcLiteral: Sendable, Equatable {
    case plain
    case hexadecimal
    case binary
    case octal
    case scientific
    case multiplied

    var base: Int? {
        switch self {
        case .hexadecimal: return 16
        case .binary: return 2
        case .octal: return 8
        default: return nil
        }
    }
}

enum ThunderstormCalcOperator: Sendable, Equatable {
    case plus, minus, times, divide, power, percent, factorial, modulo
    case bitAnd, bitOr, bitXor, bitNot, shiftLeft, shiftRight
    case equal, notEqual, less, lessEqual, greater, greaterEqual
}

enum ThunderstormCalcToken: Sendable, Equatable {
    case number(Double, ThunderstormCalcLiteral)
    case unit(ThunderstormCalcUnit)
    case currency(String)
    /// A word that is both a unit and a currency ("pounds").
    case ambiguous(ThunderstormCalcUnit, String)
    case identifier(String)
    case op(ThunderstormCalcOperator)
    case leftParen
    case rightParen
    case comma
}

enum ThunderstormCalcError: Error, Equatable {
    case syntax
    /// No real answer (a square root of a negative number, a division by
    /// zero).
    case domain
    /// Two units or currencies that cannot meet, by their symbols.
    case incompatible(String, String)
    /// A currency whose rate is not known yet.
    case missingRate
}

struct ThunderstormCalcLexer {
    private let chars: [Character]
    private let context: ThunderstormCalcContext
    private var index = 0
    private var tokens: [ThunderstormCalcToken] = []
    private var pendingCurrency: String?

    private init(_ text: String, context: ThunderstormCalcContext) {
        chars = Array(Self.prepared(text))
        self.context = context
    }

    static func tokenize(_ text: String, context: ThunderstormCalcContext) throws -> [ThunderstormCalcToken] {
        var lexer = ThunderstormCalcLexer(text, context: context)
        try lexer.run()
        guard !lexer.tokens.isEmpty, lexer.pendingCurrency == nil else { throw ThunderstormCalcError.syntax }
        return lexer.tokens
    }

    /// Typographic operators and symbols in their plain form, and the
    /// word forms ("square root of 25", "half of 80", "average of 1, 2
    /// and 3") as symbols.
    static func prepared(_ text: String) -> String {
        var value = ThunderstormCalcWordForms.rewritten(text)
        let replacements: [(String, String)] = [
            ("−", "-"), ("–", "-"), ("—", "-"), ("×", "*"), ("✕", "*"), ("÷", "/"), ("∕", "/"),
            ("**", "^"), ("≠", "!="), ("≤", "<="), ("≥", ">="), ("π", " pi "), ("τ", " tau "),
            ("φ", " phi "), ("√", " sqrt "), ("∛", " cbrt "), ("\u{00A0}", "\u{202F}"),
        ]
        for (from, to) in replacements {
            value = value.replacingOccurrences(of: from, with: to)
        }
        return value
    }

    // MARK: Main loop

    private mutating func run() throws {
        while index < chars.count {
            let character = chars[index]
            if character == " " || character == "\t" || character == "\n" || character == "\u{202F}" || character == "\u{2009}" {
                index += 1
                continue
            }
            if Self.isDigit(character) || (character == "." && index + 1 < chars.count && Self.isDigit(chars[index + 1])) {
                try lexNumber()
                continue
            }
            if pendingCurrency == nil, let (code, length) = prefixCurrency(at: index) {
                pendingCurrency = code
                index += length
                continue
            }
            if try lexOperator(character) {
                continue
            }
            if character.isLetter || character == "_" {
                lexWord()
                continue
            }
            throw ThunderstormCalcError.syntax
        }
    }

    // MARK: Numbers

    private mutating func lexNumber() throws {
        if let (value, literal) = lexPrefixedInteger() {
            tokens.append(.number(value, literal))
            finishAmount()
            return
        }

        var text = ""
        var separators: [(character: Character, position: Int)] = []
        var digitsSinceSeparator = 0
        while index < chars.count {
            let character = chars[index]
            if Self.isDigit(character) {
                text.append(character)
                digitsSinceSeparator += 1
                index += 1
                continue
            }
            let following = digitRun(from: index + 1)
            if character == "." || character == "," {
                guard following > 0 else { break }
                if character == ",", context.decimalSeparator != "," {
                    // A comma in a "1,234.5" locale only groups thousands;
                    // otherwise it separates a function's arguments.
                    guard following == 3, !isDigit(at: index + 4) else { break }
                }
                separators.append((character, text.count))
                text.append(character)
                digitsSinceSeparator = 0
                index += 1
                continue
            }
            if character == "_" {
                guard following > 0 else { break }
                index += 1
                continue
            }
            if character == "'" || character == "’" {
                // Swiss grouping ("1'000") where the Mac groups that way;
                // anywhere else an apostrophe is feet.
                guard context.groupingSeparator == "'" || context.groupingSeparator == "’",
                      following == 3, !isDigit(at: index + 4) else { break }
                index += 1
                continue
            }
            if character == "\u{202F}" || character == "\u{2009}" || (character == " " && context.groupingSeparator.isWhitespace) {
                // Space grouping ("1 234,5"): exactly three digits follow,
                // so "5 3" stays two numbers.
                guard digitsSinceSeparator <= 3, following == 3, !isDigit(at: index + 4) else { break }
                index += 1
                digitsSinceSeparator = 0
                continue
            }
            break
        }

        var literal: ThunderstormCalcLiteral = .plain
        var exponent = ""
        if index < chars.count, chars[index] == "e" || chars[index] == "E" {
            var lookahead = index + 1
            var sign = ""
            if lookahead < chars.count, chars[lookahead] == "-" || chars[lookahead] == "+" {
                sign = String(chars[lookahead])
                lookahead += 1
            }
            if lookahead < chars.count, Self.isDigit(chars[lookahead]) {
                var digits = ""
                while lookahead < chars.count, Self.isDigit(chars[lookahead]) {
                    digits.append(chars[lookahead])
                    lookahead += 1
                }
                exponent = "e" + sign + digits
                literal = .scientific
                index = lookahead
            }
        }

        let digits = try resolvedDigits(text, separators: separators)
        guard var value = Double(digits + exponent), value.isFinite else {
            throw ThunderstormCalcError.syntax
        }
        if literal == .plain, let multiplier = lexMultiplier() {
            value *= multiplier
            literal = .multiplied
        }
        tokens.append(.number(value, literal))
        finishAmount()
    }

    /// Which of "." and "," is the decimal point, the rest grouping.
    private func resolvedDigits(_ text: String, separators: [(character: Character, position: Int)]) throws -> String {
        guard !separators.isEmpty else { return text }
        let kinds = Set(separators.map(\.character))
        let characters = Array(text)
        var decimalPosition: Int?
        if kinds.count > 1 {
            decimalPosition = separators.last?.position
        } else if separators.count == 1, let only = separators.first {
            let digitsAfter = characters.count - only.position - 1
            if only.character == context.decimalSeparator || digitsAfter != 3 {
                decimalPosition = only.position
            }
        }
        // Grouping separators sit between groups of three.
        let groupingPositions = separators.map(\.position).filter { $0 != decimalPosition }
        for (offset, position) in groupingPositions.enumerated() {
            let next = offset + 1 < groupingPositions.count ? groupingPositions[offset + 1] : (decimalPosition ?? characters.count)
            guard next - position - 1 == 3 else { throw ThunderstormCalcError.syntax }
        }
        var result = ""
        for (position, character) in characters.enumerated() {
            if position == decimalPosition {
                result.append(".")
            } else if character == "." || character == "," {
                continue
            } else {
                result.append(character)
            }
        }
        if result.hasPrefix(".") { result = "0" + result }
        return result
    }

    private mutating func lexPrefixedInteger() -> (Double, ThunderstormCalcLiteral)? {
        guard chars[index] == "0", index + 2 < chars.count else { return nil }
        let marker = chars[index + 1]
        let radix: Int
        let literal: ThunderstormCalcLiteral
        switch marker {
        case "x", "X": radix = 16; literal = .hexadecimal
        case "b", "B": radix = 2; literal = .binary
        case "o", "O": radix = 8; literal = .octal
        default: return nil
        }
        var cursor = index + 2
        var digits = ""
        while cursor < chars.count, chars[cursor].isHexDigit || chars[cursor] == "_" {
            if chars[cursor] != "_" { digits.append(chars[cursor]) }
            cursor += 1
        }
        guard !digits.isEmpty, let value = UInt64(digits, radix: radix) else { return nil }
        if cursor < chars.count, chars[cursor].isLetter { return nil }
        index = cursor
        return (Double(value), literal)
    }

    /// "3k", "2.5 million", "1.2bn".
    private mutating func lexMultiplier() -> Double? {
        let attachedStart = index
        // Attached "k" or "M" with nothing after them.
        if attachedStart < chars.count {
            let first = chars[attachedStart]
            let after = attachedStart + 1
            let isAlone = after >= chars.count || !chars[after].isLetter
            if isAlone, first == "k" {
                index = after
                return 1e3
            }
            if isAlone, first == "M" {
                index = after
                return 1e6
            }
        }
        var cursor = index
        while cursor < chars.count, chars[cursor] == " " { cursor += 1 }
        var word = ""
        var end = cursor
        while end < chars.count, chars[end].isLetter {
            word.append(chars[end])
            end += 1
        }
        let multipliers: [String: Double] = [
            "k": 1e3, "thousand": 1e3, "thousands": 1e3, "hundred": 100, "dozen": 12,
            "million": 1e6, "millions": 1e6, "mio": 1e6, "mln": 1e6,
            "billion": 1e9, "billions": 1e9, "bn": 1e9, "bln": 1e9,
            "trillion": 1e12, "trillions": 1e12, "tn": 1e12,
            "lakh": 1e5, "lakhs": 1e5, "crore": 1e7, "crores": 1e7,
        ]
        // An uppercase K on its own is kelvin.
        guard !word.isEmpty, word != "K", let multiplier = multipliers[word.lowercased()] else { return nil }
        index = end
        return multiplier
    }

    /// After an amount: the currency typed before it, then a unit or a
    /// currency after it.
    private mutating func finishAmount() {
        if let currency = pendingCurrency {
            tokens.append(.currency(currency))
            pendingCurrency = nil
            return
        }
        if let (token, end) = matchSuffix(at: index) {
            tokens.append(token)
            index = end
        }
    }

    // MARK: Units and currencies

    private func matchSuffix(at start: Int) -> (ThunderstormCalcToken, Int)? {
        var cursor = start
        while cursor < chars.count, chars[cursor] == " " { cursor += 1 }
        guard cursor < chars.count else { return nil }

        let unitMatch = matchCompositeUnit(at: cursor)
        let currencyMatch = matchCurrency(at: cursor)
        switch (unitMatch, currencyMatch) {
        case let (unit?, currency?):
            if currency.end > unit.end { return (.currency(currency.code), currency.end) }
            if unit.end > currency.end { return (.unit(unit.unit), unit.end) }
            return (.ambiguous(unit.unit, currency.code), unit.end)
        case let (unit?, nil):
            if let code = ambiguousCurrency(at: cursor, end: unit.end) {
                return (.ambiguous(unit.unit, code), unit.end)
            }
            return (.unit(unit.unit), unit.end)
        case let (nil, currency?):
            return (.currency(currency.code), currency.end)
        case (nil, nil):
            return nil
        }
    }

    private func ambiguousCurrency(at start: Int, end: Int) -> String? {
        let word = String(chars[start..<end]).lowercased()
        return context.currencies.ambiguousWithUnits[word]
    }

    /// A unit with its powers and quotients: "km/h", "m²", "ft^3",
    /// "MB/s", "liters per minute".
    func matchCompositeUnit(at start: Int) -> (unit: ThunderstormCalcUnit, end: Int)? {
        guard var (unit, cursor) = matchUnitAtom(at: start) else { return nil }
        while cursor < chars.count {
            var next = cursor
            if chars[next] == "/" {
                next += 1
            } else if let perEnd = matchWord("per", at: cursor) {
                next = perEnd
            } else {
                break
            }
            guard let (denominator, end) = matchUnitAtom(at: next) else { break }
            unit = ThunderstormCalcUnit.quotient(unit, denominator)
            cursor = end
        }
        guard unit.dimension.isReasonable else { return nil }
        return (Self.canonical(unit), cursor)
    }

    /// " per " between two units.
    private func matchWord(_ word: String, at start: Int) -> Int? {
        var cursor = start
        guard cursor < chars.count, chars[cursor] == " " else { return nil }
        while cursor < chars.count, chars[cursor] == " " { cursor += 1 }
        let letters = Array(word)
        guard cursor + letters.count < chars.count,
              String(chars[cursor..<(cursor + letters.count)]).lowercased() == word,
              chars[cursor + letters.count] == " " else { return nil }
        cursor += letters.count
        while cursor < chars.count, chars[cursor] == " " { cursor += 1 }
        return cursor
    }

    /// One unit and its power.
    private func matchUnitAtom(at start: Int) -> (ThunderstormCalcUnit, Int)? {
        let index = ThunderstormCalcUnits.index
        let maxLength = min(index.longestName, chars.count - start)
        guard maxLength > 0 else { return nil }
        for length in stride(from: maxLength, through: 1, by: -1) {
            let end = start + length
            let text = String(chars[start..<end])
            guard let first = text.first, first != " ", text.last != " " else { continue }
            let id = index.symbols[text]
                ?? index.names[text.lowercased()]
                ?? context.localizedUnitNames[text.lowercased()]
            guard let id, var unit = resolve(id) else { continue }
            var cursor = end
            // Powers: m², ft³, m^2, m^-1, and m2 or cm3 for lengths.
            if cursor < chars.count {
                if chars[cursor] == "²" {
                    unit = .power(unit, 2); cursor += 1
                } else if chars[cursor] == "³" {
                    unit = .power(unit, 3); cursor += 1
                } else if chars[cursor] == "^" {
                    var lookahead = cursor + 1
                    var digits = ""
                    if lookahead < chars.count, chars[lookahead] == "-" {
                        digits.append("-"); lookahead += 1
                    }
                    while lookahead < chars.count, Self.isDigit(chars[lookahead]) {
                        digits.append(chars[lookahead]); lookahead += 1
                    }
                    if let exponent = Int(digits), exponent != 0, abs(exponent) <= 6 {
                        unit = .power(unit, exponent)
                        cursor = lookahead
                    }
                } else if unit.dimension == .length, chars[cursor] == "2" || chars[cursor] == "3",
                          !isDigit(at: cursor + 1), !(cursor + 1 < chars.count && chars[cursor + 1].isLetter),
                          text.last?.isLetter == true {
                    unit = .power(unit, chars[cursor] == "2" ? 2 : 3)
                    cursor += 1
                }
            }
            // A unit ends where the word ends.
            if let last = chars[cursor - 1].unicodeScalars.first,
               CharacterSet.letters.contains(last),
               cursor < chars.count,
               chars[cursor].isLetter || Self.isDigit(chars[cursor]) {
                continue
            }
            return (unit, cursor)
        }
        return nil
    }

    private func resolve(_ id: String) -> ThunderstormCalcUnit? {
        guard id.hasPrefix("@") else { return ThunderstormCalcUnits.unit(id: id) }
        let word = String(id.dropFirst())
        switch word {
        case "ton", "tons": return ThunderstormCalcUnits.tonUnit(for: context.locale)
        case "gallon", "gallons", "gal": return ThunderstormCalcUnits.gallonUnit(for: context.locale)
        case "pint", "pints": return ThunderstormCalcUnits.pintUnit(for: context.locale)
        default:
            guard let pixel = ThunderstormCalcUnits.pixelUnits.first(where: { $0.id == word }) else { return nil }
            return ThunderstormCalcUnits.pixelUnit(
                id: pixel.id, symbol: pixel.symbol, pixels: pixel.pixels, pixelsPerInch: context.pixelsPerInch
            )
        }
    }

    /// A composite that is a catalog unit under another name (km/h,
    /// kW·h, m²) becomes that unit, so it formats like one.
    static func canonical(_ unit: ThunderstormCalcUnit) -> ThunderstormCalcUnit {
        guard unit.id.hasPrefix("("), unit.offset == 0 else { return unit }
        for entry in ThunderstormCalcUnits.entries where entry.unit.dimension == unit.dimension && entry.unit.offset == 0 {
            if abs(entry.unit.factor - unit.factor) <= abs(unit.factor) * 1e-9 {
                return entry.unit
            }
        }
        return unit
    }

    private func matchCurrency(at start: Int) -> (code: String, end: Int)? {
        let currencies = context.currencies
        let maxLength = min(currencies.longest, chars.count - start)
        guard maxLength > 0 else { return nil }
        for length in stride(from: maxLength, through: 1, by: -1) {
            let end = start + length
            let text = String(chars[start..<end])
            guard let code = currencies.symbols[text] ?? currencies.names[text.lowercased()] else { continue }
            if let last = text.last, last.isLetter, end < chars.count, chars[end].isLetter || Self.isDigit(chars[end]) {
                continue
            }
            return (code, end)
        }
        return nil
    }

    /// A currency symbol or code before an amount: "$5", "€ 12", "USD 40".
    private func prefixCurrency(at start: Int) -> (String, Int)? {
        let currencies = context.currencies
        let maxLength = min(currencies.longest, chars.count - start)
        guard maxLength > 0 else { return nil }
        for length in stride(from: maxLength, through: 1, by: -1) {
            let end = start + length
            let text = String(chars[start..<end])
            var code = currencies.symbols[text]
            if code == nil, text.count >= 3, text.count <= 4,
               let named = currencies.names[text.lowercased()], named == text.uppercased() {
                code = named
            }
            guard let code else { continue }
            var cursor = end
            while cursor < chars.count, chars[cursor] == " " { cursor += 1 }
            guard cursor < chars.count, Self.isDigit(chars[cursor]) || chars[cursor] == "." else { continue }
            if let last = text.last, last.isLetter, end < chars.count, chars[end].isLetter { continue }
            return (code, cursor - start)
        }
        return nil
    }

    // MARK: Operators and words

    private mutating func lexOperator(_ character: Character) throws -> Bool {
        let next: Character? = index + 1 < chars.count ? chars[index + 1] : nil
        var length = 1
        let token: ThunderstormCalcToken
        switch character {
        case "+": token = .op(.plus)
        case "-": token = .op(.minus)
        case "*", "·": token = .op(.times)
        case "/": token = .op(.divide)
        case "^": token = .op(.power)
        case "%": token = .op(.percent)
        case "!":
            if next == "=" { token = .op(.notEqual); length = 2 } else { token = .op(.factorial) }
        case "=":
            token = .op(.equal)
            if next == "=" { length = 2 }
        case "<":
            if next == "<" { token = .op(.shiftLeft); length = 2 }
            else if next == "=" { token = .op(.lessEqual); length = 2 }
            else if next == ">" { token = .op(.notEqual); length = 2 }
            else { token = .op(.less) }
        case ">":
            if next == ">" { token = .op(.shiftRight); length = 2 }
            else if next == "=" { token = .op(.greaterEqual); length = 2 }
            else { token = .op(.greater) }
        case "&": token = .op(.bitAnd)
        case "|": token = .op(.bitOr)
        case "~": token = .op(.bitNot)
        case "(": token = .leftParen
        case ")": token = .rightParen
        case ",", ";": token = .comma
        default: return false
        }
        tokens.append(token)
        index += length
        if token == .rightParen, let (unitToken, end) = matchSuffix(at: index) {
            // "(2 + 3) kg": a unit after a bracket.
            if case .unit = unitToken {
                tokens.append(unitToken)
                index = end
            }
        }
        return true
    }

    private mutating func lexWord() {
        let start = index
        while index < chars.count, chars[index].isLetter || Self.isDigit(chars[index]) || chars[index] == "_" {
            index += 1
        }
        let word = String(chars[start..<index]).lowercased()
        // "5x3" and "5 x 3": x between amounts is times.
        if word.hasPrefix("x"), let previous = tokens.last, Self.endsAmount(previous) {
            let rest = word.dropFirst()
            if rest.isEmpty {
                var cursor = index
                while cursor < chars.count, chars[cursor] == " " { cursor += 1 }
                if cursor < chars.count, Self.isDigit(chars[cursor]) || chars[cursor] == "(" || chars[cursor] == "." {
                    tokens.append(.op(.times))
                    return
                }
            } else if rest.allSatisfy(Self.isDigit) {
                tokens.append(.op(.times))
                index = start + 1
                return
            }
        }
        switch word {
        case "mod", "modulo": tokens.append(.op(.modulo))
        case "xor": tokens.append(.op(.bitXor))
        case "shl": tokens.append(.op(.shiftLeft))
        case "shr": tokens.append(.op(.shiftRight))
        default: tokens.append(.identifier(word))
        }
    }

    private static func endsAmount(_ token: ThunderstormCalcToken) -> Bool {
        switch token {
        case .number, .unit, .currency, .ambiguous, .rightParen: return true
        default: return false
        }
    }

    // MARK: Characters

    static func isDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }

    private func isDigit(at position: Int) -> Bool {
        position < chars.count && Self.isDigit(chars[position])
    }

    private func digitRun(from position: Int) -> Int {
        var cursor = position
        while cursor < chars.count, Self.isDigit(chars[cursor]) { cursor += 1 }
        return cursor - position
    }

    // MARK: Conversion targets

    /// What "to …" names: a unit, a currency, a number base, a percentage
    /// or scientific notation.
    static func target(_ text: String, context: ThunderstormCalcContext) -> ThunderstormCalcTarget? {
        let trimmed = prepared(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        switch lowered {
        case "hex", "hexadecimal", "0x": return .base(16)
        case "bin", "binary", "0b": return .base(2)
        case "oct", "octal", "0o": return .base(8)
        case "dec", "decimal", "decimals": return .base(10)
        case "%", "percent", "percentage", "a percentage", "percent of": return .percent
        case "sci", "scientific", "scientific notation", "exponential": return .scientific
        default: break
        }
        if lowered.hasPrefix("base ") || lowered.hasPrefix("base"),
           let base = Int(lowered.dropFirst(4).trimmingCharacters(in: .whitespaces)), (2...36).contains(base) {
            return .base(base)
        }
        let lexer = ThunderstormCalcLexer(trimmed, context: context)
        let length = lexer.chars.count
        let unit = lexer.matchCompositeUnit(at: 0).flatMap { $0.end == length ? $0.unit : nil }
        let currency = lexer.matchCurrency(at: 0).flatMap { $0.end == length ? $0.code : nil }
            ?? lexer.prefixlessCurrency(trimmed)
        switch (unit, currency) {
        case let (unit?, currency?): return .ambiguous(unit, currency)
        case let (unit?, nil):
            if let code = context.currencies.ambiguousWithUnits[lowered] { return .ambiguous(unit, code) }
            return .unit(unit)
        case let (nil, currency?): return .currency(currency)
        case (nil, nil): return nil
        }
    }

    /// A currency code typed on its own as a target, word-like ones in
    /// capitals only ("TRY").
    private func prefixlessCurrency(_ text: String) -> String? {
        context.currencies.symbols[text]
    }
}

/// What a conversion asks for.
enum ThunderstormCalcTarget: Sendable, Equatable {
    case unit(ThunderstormCalcUnit)
    case currency(String)
    case ambiguous(ThunderstormCalcUnit, String)
    case base(Int)
    case percent
    case scientific

    var isCurrency: Bool {
        switch self {
        case .currency, .ambiguous: return true
        default: return false
        }
    }
}

/// The calculator's words as symbols.
enum ThunderstormCalcWordForms {
    private static let replacements: [(pattern: String, template: String)] = [
        ("\\b(?:the )?square root of\\b", " sqrt "),
        ("\\b(?:the )?cube root of\\b", " cbrt "),
        ("\\bsquared\\b", "^2"),
        ("\\bcubed\\b", "^3"),
        ("\\b(?:raised )?to the power(?: of)?\\b", "^"),
        ("\\braised to\\b", "^"),
        ("\\bmultiplied by\\b", "*"),
        ("\\btimes\\b", "*"),
        ("\\bdivided by\\b", "/"),
        ("\\bplus\\b", "+"),
        ("\\bminus\\b", "-"),
        ("\\bis greater than or equal to\\b", ">="),
        ("\\bis less than or equal to\\b", "<="),
        ("\\b(?:is )?greater than\\b", ">"),
        ("\\b(?:is )?less than\\b", "<"),
        ("\\b(?:is equal to|equals)\\b", "=="),
        ("(?:%|\\bpercent\\b|\\bpct\\b) ?of\\b", "% *"),
        ("\\bpercent\\b|\\bpct\\b", "%"),
        ("\\bhalf of\\b", "0.5 *"),
        ("\\b(?:a )?third of\\b", "(1/3) *"),
        ("\\b(?:a )?quarter of\\b", "0.25 *"),
        ("\\b(?:twice|double)\\b", "2 *"),
        ("\\b(?:triple|thrice)\\b", "3 *"),
        ("\\bfactorial of\\b", " fact "),
        ("(\\d) ?factorial\\b", "$1!"),
    ]

    private static let listFunctions: [String: String] = [
        "average": "average", "avg": "average", "mean": "average", "sum": "sum", "total": "sum",
        "min": "min", "minimum": "min", "max": "max", "maximum": "max", "median": "median",
        "gcd": "gcd", "lcm": "lcm",
    ]

    /// The table compiled once. It used to compile all of it on every
    /// lex, several times per keystroke, on the main thread.
    private static let compiledReplacements: [(regex: NSRegularExpression, template: String)] =
        replacements.compactMap { entry in
            guard let regex = try? NSRegularExpression(pattern: entry.pattern, options: [.caseInsensitive]) else { return nil }
            return (regex: regex, template: entry.template)
        }

    private static let listSeparators = try? NSRegularExpression(
        pattern: "\\s*;\\s*|,\\s+|\\s+and\\s+",
        options: [.caseInsensitive]
    )

    /// Compiles the table ahead of the first query.
    static func warm() {
        _ = compiledReplacements
        _ = listSeparators
    }

    static func rewritten(_ text: String) -> String {
        // Every word form needs a letter ("12 + 5" has nothing to rewrite).
        guard text.contains(where: \.isLetter) else { return text }
        var value = listCall(text) ?? text
        for (regex, template) in compiledReplacements {
            value = regex.stringByReplacingMatches(
                in: value,
                range: NSRange(value.startIndex..., in: value),
                withTemplate: template
            )
        }
        return value
    }

    /// "average of 1, 2 and 3", "sum 4; 5; 6" as a call.
    private static func listCall(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let space = trimmed.firstIndex(of: " ") else { return nil }
        let name = trimmed[..<space].lowercased()
        guard let function = listFunctions[name] else { return nil }
        var rest = trimmed[space...].trimmingCharacters(in: .whitespaces)
        if rest.lowercased().hasPrefix("of ") { rest = String(rest.dropFirst(3)) }
        guard !rest.isEmpty, !rest.contains("(") else { return nil }
        var items: [String] = [rest]
        if let separators = listSeparators {
            let marked = separators.stringByReplacingMatches(
                in: rest,
                range: NSRange(rest.startIndex..., in: rest),
                withTemplate: "\u{1F}"
            )
            items = marked.split(separator: "\u{1F}").map(String.init)
        }
        if items.count < 2 {
            // "sum 1 2 3": bare numbers one after another.
            let words = rest.split(separator: " ").map(String.init)
            guard words.count >= 2, words.allSatisfy({ Double($0) != nil }) else { return nil }
            items = words
        }
        let arguments = items.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard arguments.count >= 2 else { return nil }
        return "\(function)(\(arguments.joined(separator: "; ")))"
    }
}
