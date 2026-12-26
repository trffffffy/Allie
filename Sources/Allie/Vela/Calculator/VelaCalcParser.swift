import DroppyKit
//
//  ThunderstormCalcParser.swift
//  Droppy
//
//  The calculator's grammar and arithmetic, on values that carry a unit, a
//  currency or a percent:
//
//  - implicit multiplication ("4(2+3)", "2pi", "3x3"), but never between
//    two bare numbers ("5 3" is a search);
//  - `mod` for modulo, while % stays a percent: relative with + and −
//    ("10kg + 20%" is 12 kg), absolute with × and ÷;
//  - compound amounts ("5 ft 3 in", "1h 30min") in their first unit, a
//    bare number taking its neighbour's unit ("5kg + 5"), and the last unit
//    named setting the answer's unit ("1 m + 20 cm" is 120 cm);
//  - temperatures add only within one scale;
//  - functions, constants, comparisons and bitwise operators.
//

import Foundation

/// A value as the calculator carries it.
struct ThunderstormCalcValue: Sendable, Equatable {
    var number: Double
    var unit: ThunderstormCalcUnit?
    var currency: String?
    var isPercent = false
    var isBoolean = false
    /// Write the answer in this base (16, 2, 8, or 2...36).
    var displayBase: Int?
    var isScientific = false

    init(_ number: Double, unit: ThunderstormCalcUnit? = nil, currency: String? = nil, isPercent: Bool = false) {
        self.number = number
        self.unit = unit
        self.currency = currency
        self.isPercent = isPercent
    }

    var isPlain: Bool { unit == nil && currency == nil && !isPercent && !isBoolean }

    /// A percent as the fraction it stands for.
    var fraction: Double { isPercent ? number / 100 : number }
}

/// What evaluating a query found.
struct ThunderstormCalcEvaluation: Sendable {
    let value: ThunderstormCalcValue
    /// Nothing happened: a lone number, or a lone amount of something.
    let isLoneLiteral: Bool
    /// The kind of the lone literal (hex, scientific, "2.5 million"…).
    let literal: ThunderstormCalcLiteral
    /// A hex, binary or octal number was typed.
    let inputBase: Int?
}

struct ThunderstormCalcParser {
    private let tokens: [ThunderstormCalcToken]
    private let context: ThunderstormCalcContext
    private var position = 0
    private var depth = 0
    private var didOperate = false
    private var literal: ThunderstormCalcLiteral = .plain
    private var inputBase: Int?

    private static let maxDepth = 48

    private init(tokens: [ThunderstormCalcToken], context: ThunderstormCalcContext) {
        self.tokens = tokens
        self.context = context
    }

    static func evaluate(_ text: String, context: ThunderstormCalcContext) throws -> ThunderstormCalcEvaluation {
        try evaluate(tokens: ThunderstormCalcLexer.tokenize(text, context: context), context: context)
    }

    /// Tokens lexed already (the engine lexes each expression once, to find
    /// its currencies, and hands the same tokens here).
    static func evaluate(tokens: [ThunderstormCalcToken], context: ThunderstormCalcContext) throws -> ThunderstormCalcEvaluation {
        var parser = ThunderstormCalcParser(tokens: tokens, context: context)
        let value = try parser.parseExpression()
        guard parser.position == tokens.count else { throw ThunderstormCalcError.syntax }
        guard value.number.isFinite else { throw ThunderstormCalcError.domain }
        return ThunderstormCalcEvaluation(
            value: value,
            isLoneLiteral: !parser.didOperate,
            literal: parser.literal,
            inputBase: parser.inputBase
        )
    }

    // MARK: Grammar

    private mutating func parseExpression() throws -> ThunderstormCalcValue {
        depth += 1
        defer { depth -= 1 }
        guard depth <= Self.maxDepth else { throw ThunderstormCalcError.syntax }
        return try parseComparison()
    }

    private mutating func parseComparison() throws -> ThunderstormCalcValue {
        let lhs = try parseBitOr()
        guard case .op(let op)? = peek(), Self.isComparison(op) else { return lhs }
        position += 1
        didOperate = true
        let rhs = try parseBitOr()
        return try compare(lhs, rhs, op)
    }

    private mutating func parseBitOr() throws -> ThunderstormCalcValue {
        var value = try parseBitXor()
        while match(.op(.bitOr)) {
            let rhs = try parseBitXor()
            value = try integerOperation(value, rhs) { $0 | $1 }
        }
        return value
    }

    private mutating func parseBitXor() throws -> ThunderstormCalcValue {
        var value = try parseBitAnd()
        while match(.op(.bitXor)) {
            let rhs = try parseBitAnd()
            value = try integerOperation(value, rhs) { $0 ^ $1 }
        }
        return value
    }

    private mutating func parseBitAnd() throws -> ThunderstormCalcValue {
        var value = try parseShift()
        while match(.op(.bitAnd)) {
            let rhs = try parseShift()
            value = try integerOperation(value, rhs) { $0 & $1 }
        }
        return value
    }

    private mutating func parseShift() throws -> ThunderstormCalcValue {
        var value = try parseAdditive()
        while true {
            if match(.op(.shiftLeft)) {
                let amount = try parseAdditive()
                value = try integerOperation(value, amount) { lhs, rhs in
                    rhs >= 0 && rhs < 63 ? lhs << rhs : 0
                }
            } else if match(.op(.shiftRight)) {
                let amount = try parseAdditive()
                value = try integerOperation(value, amount) { lhs, rhs in
                    rhs >= 0 && rhs < 63 ? lhs >> rhs : 0
                }
            } else {
                return value
            }
        }
    }

    private mutating func parseAdditive() throws -> ThunderstormCalcValue {
        var value = try parseMultiplicative()
        while true {
            if match(.op(.plus)) {
                let rhs = try parseMultiplicative()
                value = try add(value, rhs, sign: 1)
            } else if match(.op(.minus)) {
                let rhs = try parseMultiplicative()
                value = try add(value, rhs, sign: -1)
            } else {
                return value
            }
        }
    }

    private mutating func parseMultiplicative() throws -> ThunderstormCalcValue {
        var value = try parseUnary()
        while true {
            if match(.op(.times)) {
                let rhs = try parseUnary()
                value = try multiply(value, rhs)
            } else if match(.op(.divide)) {
                let rhs = try parseUnary()
                value = try divide(value, rhs)
            } else if match(.op(.modulo)) {
                let rhs = try parseUnary()
                value = try modulo(value, rhs)
            } else if startsImplicitFactor {
                didOperate = true
                let rhs = try parseUnary()
                value = try multiply(value, rhs)
            } else {
                return value
            }
        }
    }

    /// "4(2+3)", "2pi", "3 sqrt(4)": a bracket or a known word right after
    /// a value multiplies it. Never another number.
    private var startsImplicitFactor: Bool {
        switch peek() {
        case .leftParen?: return true
        case .identifier(let name)?: return Self.constants[name] != nil || Self.isFunction(name)
        default: return false
        }
    }

    private mutating func parseUnary() throws -> ThunderstormCalcValue {
        // A sign alone is not a calculation: "-5" stays a lone number.
        if peek() == .op(.minus) {
            position += 1
            var value = try parseUnary()
            value.number = -value.number
            return value
        }
        if peek() == .op(.plus) {
            position += 1
            return try parseUnary()
        }
        if match(.op(.bitNot)) {
            let value = try parseUnary()
            return try integerOperation(value, ThunderstormCalcValue(0)) { lhs, _ in ~lhs }
        }
        return try parsePower()
    }

    private mutating func parsePower() throws -> ThunderstormCalcValue {
        let base = try parsePostfix()
        guard match(.op(.power)) else { return base }
        let exponent = try parseUnary()
        return try power(base, exponent)
    }

    private mutating func parsePostfix() throws -> ThunderstormCalcValue {
        var value = try parsePrimary()
        while true {
            if match(.op(.factorial)) {
                value = try factorial(value)
            } else if case .op(.percent)? = peek() {
                guard !value.isPercent, !value.isBoolean, value.currency == nil, value.unit == nil else {
                    throw ThunderstormCalcError.syntax
                }
                position += 1
                didOperate = true
                value.isPercent = true
            } else {
                return value
            }
        }
    }

    private mutating func parsePrimary() throws -> ThunderstormCalcValue {
        guard let token = advance() else { throw ThunderstormCalcError.syntax }
        switch token {
        case .number(let number, let kind):
            if kind != .plain { literal = kind }
            if let base = kind.base { inputBase = base }
            var value = ThunderstormCalcValue(number)
            attachUnit(to: &value)
            try addCompoundParts(to: &value)
            return value

        case .identifier(let name):
            if let constant = Self.constants[name] {
                didOperate = true
                return ThunderstormCalcValue(constant)
            }
            guard Self.isFunction(name) else { throw ThunderstormCalcError.syntax }
            didOperate = true
            var arguments: [ThunderstormCalcValue] = []
            if match(.leftParen) {
                if !match(.rightParen) {
                    repeat {
                        arguments.append(try parseExpression())
                    } while match(.comma)
                    guard match(.rightParen) else { throw ThunderstormCalcError.syntax }
                }
            } else {
                arguments.append(try parseUnary())
            }
            return try ThunderstormCalcFunctions.apply(name, arguments, context: context)

        case .leftParen:
            var value = try parseExpression()
            guard match(.rightParen) else { throw ThunderstormCalcError.syntax }
            if value.isPlain, case .unit(let unit)? = peek() {
                position += 1
                value.unit = unit
            }
            return value

        default:
            throw ThunderstormCalcError.syntax
        }
    }

    /// The unit or currency typed after an amount.
    private mutating func attachUnit(to value: inout ThunderstormCalcValue) {
        switch peek() {
        case .unit(let unit)?:
            position += 1
            value.unit = unit
        case .currency(let code)?:
            position += 1
            value.currency = code
        case .ambiguous(let unit, let code)?:
            position += 1
            if context.prefersCurrency {
                value.currency = code
            } else {
                value.unit = unit
            }
        default:
            break
        }
    }

    /// "5 ft 3 in", "1h 30min", "2 lb 3 oz": in the first unit.
    private mutating func addCompoundParts(to value: inout ThunderstormCalcValue) throws {
        guard let unit = value.unit, !unit.isTemperature else { return }
        while case .number(let number, _)? = peek(), position + 1 < tokens.count {
            let next = tokens[position + 1]
            let partUnit: ThunderstormCalcUnit
            switch next {
            case .unit(let candidate): partUnit = candidate
            case .ambiguous(let candidate, _) where !context.prefersCurrency: partUnit = candidate
            default: return
            }
            guard partUnit.dimension == unit.dimension, !partUnit.isTemperature else {
                throw ThunderstormCalcError.incompatible(unit.symbol, partUnit.symbol)
            }
            position += 2
            didOperate = true
            value.number += number * partUnit.factor / unit.factor
        }
    }

    // MARK: Arithmetic

    private func add(_ lhs: ThunderstormCalcValue, _ rhs: ThunderstormCalcValue, sign: Double) throws -> ThunderstormCalcValue {
        guard !lhs.isBoolean, !rhs.isBoolean else { throw ThunderstormCalcError.syntax }
        // "10kg + 20%": relative to what it is added to.
        if rhs.isPercent, !lhs.isPercent {
            var result = lhs
            result.number = lhs.number * (1 + sign * rhs.number / 100)
            return result
        }
        if lhs.isPercent, rhs.isPercent {
            return ThunderstormCalcValue(lhs.number + sign * rhs.number, isPercent: true)
        }
        let left = lhs.isPercent ? ThunderstormCalcValue(lhs.fraction) : lhs

        if left.currency != nil || rhs.currency != nil {
            if left.unit != nil || rhs.unit != nil {
                throw ThunderstormCalcError.incompatible(
                    left.currency ?? left.unit?.symbol ?? "",
                    rhs.currency ?? rhs.unit?.symbol ?? ""
                )
            }
            // The last currency named is the answer's.
            let target = rhs.currency ?? left.currency!
            let l = try convert(left, toCurrency: target)
            let r = try convert(rhs, toCurrency: target)
            return ThunderstormCalcValue(l + sign * r, currency: target)
        }

        switch (left.unit, rhs.unit) {
        case (nil, nil):
            return ThunderstormCalcValue(left.number + sign * rhs.number)
        case let (unit?, nil):
            return ThunderstormCalcValue(left.number + sign * rhs.number, unit: unit)
        case let (nil, unit?):
            return ThunderstormCalcValue(left.number + sign * rhs.number, unit: unit)
        case let (a?, b?):
            guard a.dimension == b.dimension else {
                throw ThunderstormCalcError.incompatible(a.symbol, b.symbol)
            }
            if a.isTemperature || b.isTemperature {
                // Temperatures only add within one scale.
                guard a.id == b.id else { throw ThunderstormCalcError.incompatible(a.symbol, b.symbol) }
                return ThunderstormCalcValue(left.number + sign * rhs.number, unit: a)
            }
            let converted = left.number * a.factor / b.factor
            return ThunderstormCalcValue(converted + sign * rhs.number, unit: b)
        }
    }

    private func multiply(_ lhs: ThunderstormCalcValue, _ rhs: ThunderstormCalcValue) throws -> ThunderstormCalcValue {
        guard !lhs.isBoolean, !rhs.isBoolean else { throw ThunderstormCalcError.syntax }
        if lhs.isPercent, rhs.isPercent {
            return ThunderstormCalcValue(lhs.number * rhs.number / 100, isPercent: true)
        }
        // "50 × 10%": absolute.
        if rhs.isPercent {
            var result = lhs
            result.number = lhs.number * rhs.fraction
            return result
        }
        if lhs.isPercent {
            var result = rhs
            result.number = rhs.number * lhs.fraction
            return result
        }
        if lhs.currency != nil || rhs.currency != nil {
            guard lhs.currency == nil || rhs.currency == nil, lhs.unit == nil, rhs.unit == nil else {
                throw ThunderstormCalcError.syntax
            }
            return ThunderstormCalcValue(lhs.number * rhs.number, currency: lhs.currency ?? rhs.currency)
        }
        switch (lhs.unit, rhs.unit) {
        case (nil, nil):
            return ThunderstormCalcValue(lhs.number * rhs.number)
        case let (unit?, nil), let (nil, unit?):
            return ThunderstormCalcValue(lhs.number * rhs.number, unit: unit)
        case let (a?, b?):
            guard !a.isTemperature, !b.isTemperature else { throw ThunderstormCalcError.incompatible(a.symbol, b.symbol) }
            return Self.combined(lhs.number * rhs.number, unit: .product(a, b))
        }
    }

    private func divide(_ lhs: ThunderstormCalcValue, _ rhs: ThunderstormCalcValue) throws -> ThunderstormCalcValue {
        guard !lhs.isBoolean, !rhs.isBoolean else { throw ThunderstormCalcError.syntax }
        guard rhs.number != 0 else { throw ThunderstormCalcError.domain }
        if rhs.isPercent {
            if lhs.isPercent { return ThunderstormCalcValue(lhs.number / rhs.number) }
            var result = lhs
            result.number = lhs.number / rhs.fraction
            return result
        }
        if lhs.isPercent {
            guard rhs.isPlain else { throw ThunderstormCalcError.syntax }
            return ThunderstormCalcValue(lhs.number / rhs.number, isPercent: true)
        }
        if lhs.currency != nil || rhs.currency != nil {
            guard lhs.unit == nil, rhs.unit == nil else { throw ThunderstormCalcError.syntax }
            switch (lhs.currency, rhs.currency) {
            case (_?, let to?):
                return ThunderstormCalcValue(try convert(lhs, toCurrency: to) / rhs.number)
            case let (code?, nil):
                return ThunderstormCalcValue(lhs.number / rhs.number, currency: code)
            default:
                throw ThunderstormCalcError.syntax
            }
        }
        switch (lhs.unit, rhs.unit) {
        case (nil, nil):
            return ThunderstormCalcValue(lhs.number / rhs.number)
        case let (unit?, nil):
            return ThunderstormCalcValue(lhs.number / rhs.number, unit: unit)
        case let (nil, unit?):
            guard !unit.isTemperature else { throw ThunderstormCalcError.syntax }
            return Self.combined(lhs.number / rhs.number, unit: .reciprocal(unit))
        case let (a?, b?):
            guard !a.isTemperature, !b.isTemperature else { throw ThunderstormCalcError.incompatible(a.symbol, b.symbol) }
            if a.dimension == b.dimension {
                return ThunderstormCalcValue(lhs.number * a.factor / (rhs.number * b.factor))
            }
            return Self.combined(lhs.number / rhs.number, unit: .quotient(a, b))
        }
    }

    /// A product or quotient of units: a catalog unit when it is one, a
    /// plain number when the units cancel.
    private static func combined(_ number: Double, unit: ThunderstormCalcUnit) -> ThunderstormCalcValue {
        if unit.dimension.isNone {
            return ThunderstormCalcValue(number * unit.factor)
        }
        return ThunderstormCalcValue(number, unit: ThunderstormCalcLexer.canonical(unit))
    }

    private func modulo(_ lhs: ThunderstormCalcValue, _ rhs: ThunderstormCalcValue) throws -> ThunderstormCalcValue {
        guard !lhs.isBoolean, !rhs.isBoolean, !lhs.isPercent, !rhs.isPercent,
              lhs.currency == nil || rhs.currency == nil else { throw ThunderstormCalcError.syntax }
        guard rhs.number != 0 else { throw ThunderstormCalcError.domain }
        var divisor = rhs.number
        if let a = lhs.unit, let b = rhs.unit {
            guard a.dimension == b.dimension, !a.isTemperature else { throw ThunderstormCalcError.incompatible(a.symbol, b.symbol) }
            divisor = rhs.number * b.factor / a.factor
        } else if rhs.unit != nil {
            throw ThunderstormCalcError.syntax
        }
        var result = lhs
        result.number = lhs.number - divisor * (lhs.number / divisor).rounded(.down)
        return result
    }

    private func power(_ base: ThunderstormCalcValue, _ exponent: ThunderstormCalcValue) throws -> ThunderstormCalcValue {
        guard exponent.isPlain || exponent.isPercent, !base.isBoolean, base.currency == nil else {
            throw ThunderstormCalcError.syntax
        }
        let e = exponent.fraction
        if let unit = base.unit {
            guard !unit.isTemperature, e == e.rounded(), abs(e) <= 6, e != 0 else { throw ThunderstormCalcError.syntax }
            let n = Int(e)
            return Self.combined(Foundation.pow(base.number, e), unit: .power(unit, n))
        }
        let result = Foundation.pow(base.fraction, e)
        guard result.isFinite else { throw ThunderstormCalcError.domain }
        return ThunderstormCalcValue(result)
    }

    private func factorial(_ value: ThunderstormCalcValue) throws -> ThunderstormCalcValue {
        guard value.isPlain, value.number >= 0, value.number == value.number.rounded(), value.number <= 170 else {
            throw ThunderstormCalcError.domain
        }
        return ThunderstormCalcValue(Foundation.tgamma(value.number + 1).rounded())
    }

    private func compare(_ lhs: ThunderstormCalcValue, _ rhs: ThunderstormCalcValue, _ op: ThunderstormCalcOperator) throws -> ThunderstormCalcValue {
        guard !lhs.isBoolean, !rhs.isBoolean else { throw ThunderstormCalcError.syntax }
        var l = lhs.fraction
        var r = rhs.fraction
        if lhs.currency != nil || rhs.currency != nil {
            guard lhs.unit == nil, rhs.unit == nil else { throw ThunderstormCalcError.syntax }
            let target = rhs.currency ?? lhs.currency!
            l = try convert(lhs, toCurrency: target)
            r = try convert(rhs, toCurrency: target)
        } else if let a = lhs.unit, let b = rhs.unit {
            guard a.dimension == b.dimension else { throw ThunderstormCalcError.incompatible(a.symbol, b.symbol) }
            l = a.toBase(lhs.number)
            r = b.toBase(rhs.number)
        }
        let tolerance = max(abs(l), abs(r)) * 1e-12
        let result: Bool
        switch op {
        case .equal: result = abs(l - r) <= tolerance
        case .notEqual: result = abs(l - r) > tolerance
        case .less: result = l < r && abs(l - r) > tolerance
        case .lessEqual: result = l <= r || abs(l - r) <= tolerance
        case .greater: result = l > r && abs(l - r) > tolerance
        case .greaterEqual: result = l >= r || abs(l - r) <= tolerance
        default: throw ThunderstormCalcError.syntax
        }
        var value = ThunderstormCalcValue(result ? 1 : 0)
        value.isBoolean = true
        return value
    }

    private mutating func integerOperation(
        _ lhs: ThunderstormCalcValue,
        _ rhs: ThunderstormCalcValue,
        _ operation: (Int64, Int64) -> Int64
    ) throws -> ThunderstormCalcValue {
        didOperate = true
        guard lhs.isPlain, rhs.isPlain,
              let l = Self.exactInteger(lhs.number), let r = Self.exactInteger(rhs.number) else {
            throw ThunderstormCalcError.syntax
        }
        var value = ThunderstormCalcValue(Double(operation(l, r)))
        value.displayBase = inputBase
        return value
    }

    static func exactInteger(_ number: Double) -> Int64? {
        guard number == number.rounded(), abs(number) < 9.0e18 else { return nil }
        return Int64(number)
    }

    private func convert(_ value: ThunderstormCalcValue, toCurrency target: String) throws -> Double {
        guard let source = value.currency, source != target else { return value.number }
        return try Self.convert(value.number, from: source, to: target, rates: context.rates)
    }

    static func convert(_ amount: Double, from source: String, to target: String, rates: [String: Double]) throws -> Double {
        guard source != target else { return amount }
        guard let fromRate = rates[source], let toRate = rates[target], fromRate > 0 else {
            throw ThunderstormCalcError.missingRate
        }
        // An amount past what a Double holds has no answer to show.
        let converted = amount / fromRate * toRate
        guard converted.isFinite else { throw ThunderstormCalcError.domain }
        return converted
    }

    // MARK: Conversion

    /// What share `part` is of `whole`, both brought to the same unit or
    /// currency ("20 € of 80 €" is 0.25).
    static func evaluateRatio(
        _ part: ThunderstormCalcValue,
        of whole: ThunderstormCalcValue,
        context: ThunderstormCalcContext
    ) throws -> Double {
        guard !part.isBoolean, !whole.isBoolean else { throw ThunderstormCalcError.syntax }
        var numerator = part.fraction
        var denominator = whole.fraction
        if part.currency != nil || whole.currency != nil {
            guard part.unit == nil, whole.unit == nil else { throw ThunderstormCalcError.syntax }
            let target = whole.currency ?? part.currency ?? ""
            if let source = part.currency {
                numerator = try convert(part.number, from: source, to: target, rates: context.rates)
            }
            if let source = whole.currency {
                denominator = try convert(whole.number, from: source, to: target, rates: context.rates)
            }
        } else if let a = part.unit, let b = whole.unit {
            guard a.dimension == b.dimension else { throw ThunderstormCalcError.incompatible(a.symbol, b.symbol) }
            numerator = a.toBase(part.number)
            denominator = b.toBase(whole.number)
        }
        guard denominator != 0 else { throw ThunderstormCalcError.domain }
        return numerator / denominator
    }

    /// The answer in what "to …" asked for.
    static func convert(
        _ value: ThunderstormCalcValue,
        to target: ThunderstormCalcTarget,
        context: ThunderstormCalcContext
    ) throws -> ThunderstormCalcValue {
        switch target {
        case .unit(let unit), .ambiguous(let unit, _) where value.currency == nil:
            guard let source = value.unit else { throw ThunderstormCalcError.syntax }
            guard source.dimension == unit.dimension else {
                throw ThunderstormCalcError.incompatible(source.symbol, unit.symbol)
            }
            // "1e300 km to nm" overflows to infinity, which has no answer.
            let converted = unit.fromBase(source.toBase(value.number))
            guard converted.isFinite else { throw ThunderstormCalcError.domain }
            return ThunderstormCalcValue(converted, unit: unit)
        case .currency(let code), .ambiguous(_, let code):
            guard let source = value.currency else {
                if let unit = value.unit { throw ThunderstormCalcError.incompatible(unit.symbol, code) }
                throw ThunderstormCalcError.syntax
            }
            return ThunderstormCalcValue(try convert(value.number, from: source, to: code, rates: context.rates), currency: code)
        case .base(let base):
            guard value.isPlain, exactInteger(value.number) != nil else { throw ThunderstormCalcError.syntax }
            var result = value
            result.displayBase = base
            return result
        case .percent:
            guard value.isPlain || value.isPercent else { throw ThunderstormCalcError.syntax }
            return ThunderstormCalcValue(value.isPercent ? value.number : value.number * 100, isPercent: true)
        case .scientific:
            guard !value.isBoolean else { throw ThunderstormCalcError.syntax }
            var result = value
            result.isScientific = true
            return result
        }
    }

    // MARK: Words

    static let constants: [String: Double] = [
        "pi": Double.pi,
        "tau": 2 * Double.pi,
        "phi": (1 + 5.0.squareRoot()) / 2,
        "e": M_E,
    ]

    static func isFunction(_ name: String) -> Bool {
        ThunderstormCalcFunctions.names.contains(name)
    }

    private static func isComparison(_ op: ThunderstormCalcOperator) -> Bool {
        switch op {
        case .equal, .notEqual, .less, .lessEqual, .greater, .greaterEqual: return true
        default: return false
        }
    }

    // MARK: Tokens

    private func peek() -> ThunderstormCalcToken? {
        position < tokens.count ? tokens[position] : nil
    }

    private mutating func advance() -> ThunderstormCalcToken? {
        guard position < tokens.count else { return nil }
        defer { position += 1 }
        if case .op = tokens[position] { didOperate = true }
        return tokens[position]
    }

    private mutating func match(_ token: ThunderstormCalcToken) -> Bool {
        guard peek() == token else { return false }
        position += 1
        switch token {
        case .op, .leftParen: didOperate = true
        default: break
        }
        return true
    }
}

/// The calculator's functions.
enum ThunderstormCalcFunctions {
    static let names: Set<String> = [
        "sin", "cos", "tan", "asin", "acos", "atan", "arcsin", "arccos", "arctan", "atan2",
        "sinh", "cosh", "tanh", "asinh", "acosh", "atanh", "arsinh", "arcosh", "artanh",
        "sec", "csc", "cot",
        "sqrt", "cbrt", "root", "exp", "ln", "log", "log2", "log10", "lg",
        "abs", "ceil", "floor", "round", "trunc", "sign", "sgn", "fact", "factorial",
        "deg", "rad", "pow", "hypot",
        "sum", "total", "average", "avg", "mean", "median", "min", "max", "gcd", "lcm",
    ]

    static func apply(
        _ name: String,
        _ arguments: [ThunderstormCalcValue],
        context: ThunderstormCalcContext
    ) throws -> ThunderstormCalcValue {
        guard !arguments.isEmpty, !arguments.contains(where: \.isBoolean) else { throw ThunderstormCalcError.syntax }
        switch name {
        case "sum", "total", "average", "avg", "mean", "median", "min", "max", "hypot":
            return try aggregate(name, arguments, context: context)
        case "gcd", "lcm":
            guard arguments.count >= 2, arguments.allSatisfy(\.isPlain) else { throw ThunderstormCalcError.syntax }
            let integers = try arguments.map { argument -> Int64 in
                guard let integer = ThunderstormCalcParser.exactInteger(argument.number) else { throw ThunderstormCalcError.domain }
                return abs(integer)
            }
            let result = integers.dropFirst().reduce(integers[0]) { partial, next in
                name == "gcd" ? gcd(partial, next) : lcm(partial, next)
            }
            return ThunderstormCalcValue(Double(result))
        case "abs", "ceil", "floor", "trunc", "sign", "sgn", "round":
            return try rounding(name, arguments)
        default:
            break
        }

        // The rest take plain numbers (an angle for the trigonometry).
        let first = arguments[0]
        var x = first.fraction
        if let unit = first.unit {
            guard unit.dimension == .angle, ["sin", "cos", "tan", "sec", "csc", "cot"].contains(name) else {
                throw ThunderstormCalcError.syntax
            }
            x = first.number * unit.factor
        } else if first.currency != nil {
            throw ThunderstormCalcError.syntax
        }
        let second: Double? = arguments.count > 1 ? arguments[1].fraction : nil
        if arguments.count > 1, !arguments[1].isPlain { throw ThunderstormCalcError.syntax }
        guard arguments.count <= 2 else { throw ThunderstormCalcError.syntax }

        let result: Double
        switch name {
        case "sin": result = sin(x)
        case "cos": result = cos(x)
        case "tan": result = tan(x)
        case "sec": result = 1 / cos(x)
        case "csc": result = 1 / sin(x)
        case "cot": result = 1 / tan(x)
        case "asin", "arcsin": result = asin(x)
        case "acos", "arccos": result = acos(x)
        case "atan", "arctan":
            result = second.map { atan2(x, $0) } ?? atan(x)
        case "atan2":
            guard let second else { throw ThunderstormCalcError.syntax }
            result = atan2(x, second)
        case "sinh": result = sinh(x)
        case "cosh": result = cosh(x)
        case "tanh": result = tanh(x)
        case "asinh", "arsinh": result = asinh(x)
        case "acosh", "arcosh": result = acosh(x)
        case "atanh", "artanh": result = atanh(x)
        case "sqrt":
            guard x >= 0 else { throw ThunderstormCalcError.domain }
            result = x.squareRoot()
        case "cbrt": result = cbrt(x)
        case "root":
            guard let n = second, n != 0 else { throw ThunderstormCalcError.syntax }
            if x < 0, n.truncatingRemainder(dividingBy: 2) == 1 {
                result = -Foundation.pow(-x, 1 / n)
            } else {
                result = Foundation.pow(x, 1 / n)
            }
        case "exp": result = Foundation.exp(x)
        case "ln": result = Foundation.log(x)
        case "log":
            if let base = second {
                guard base > 0, base != 1 else { throw ThunderstormCalcError.domain }
                result = Foundation.log(x) / Foundation.log(base)
            } else {
                result = log10(x)
            }
        case "log10", "lg": result = log10(x)
        case "log2": result = Foundation.log2(x)
        case "fact", "factorial":
            guard x >= 0, x == x.rounded(), x <= 170 else { throw ThunderstormCalcError.domain }
            result = Foundation.tgamma(x + 1).rounded()
        case "deg": result = x * 180 / Double.pi
        case "rad": result = x * Double.pi / 180
        case "pow":
            guard let second else { throw ThunderstormCalcError.syntax }
            result = Foundation.pow(x, second)
        default:
            throw ThunderstormCalcError.syntax
        }
        guard result.isFinite else { throw ThunderstormCalcError.domain }
        return ThunderstormCalcValue(result)
    }

    private static func rounding(_ name: String, _ arguments: [ThunderstormCalcValue]) throws -> ThunderstormCalcValue {
        var value = arguments[0]
        var places = 0.0
        if arguments.count == 2 {
            guard name == "round", arguments[1].isPlain else { throw ThunderstormCalcError.syntax }
            places = arguments[1].number.rounded()
        } else if arguments.count > 2 {
            throw ThunderstormCalcError.syntax
        }
        let scale = Foundation.pow(10, places)
        switch name {
        case "abs": value.number = abs(value.number)
        case "ceil": value.number = value.number.rounded(.up)
        case "floor": value.number = value.number.rounded(.down)
        case "trunc": value.number = value.number.rounded(.towardZero)
        case "sign", "sgn": value = ThunderstormCalcValue(value.number > 0 ? 1 : (value.number < 0 ? -1 : 0))
        default: value.number = (value.number * scale).rounded() / scale
        }
        return value
    }

    /// Sums, averages, minima and maxima keep the first argument's unit or
    /// currency; a bare number takes it too.
    private static func aggregate(
        _ name: String,
        _ arguments: [ThunderstormCalcValue],
        context: ThunderstormCalcContext
    ) throws -> ThunderstormCalcValue {
        let lead = arguments.first(where: { $0.unit != nil || $0.currency != nil }) ?? arguments[0]
        let numbers = try arguments.map { argument -> Double in
            if let code = lead.currency {
                guard argument.unit == nil else { throw ThunderstormCalcError.syntax }
                guard let source = argument.currency else { return argument.number }
                return try ThunderstormCalcParser.convert(argument.number, from: source, to: code, rates: context.rates)
            }
            if let unit = lead.unit {
                guard argument.currency == nil else { throw ThunderstormCalcError.syntax }
                guard let source = argument.unit else { return argument.number }
                guard source.dimension == unit.dimension, !source.isTemperature || source.id == unit.id else {
                    throw ThunderstormCalcError.incompatible(unit.symbol, source.symbol)
                }
                return source.isTemperature ? argument.number : argument.number * source.factor / unit.factor
            }
            guard argument.isPlain || argument.isPercent else { throw ThunderstormCalcError.syntax }
            return argument.number
        }
        let result: Double
        switch name {
        case "sum", "total": result = numbers.reduce(0, +)
        case "average", "avg", "mean": result = numbers.reduce(0, +) / Double(numbers.count)
        case "median":
            let sorted = numbers.sorted()
            let middle = sorted.count / 2
            result = sorted.count % 2 == 0 ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        case "min": result = numbers.min() ?? 0
        case "max": result = numbers.max() ?? 0
        default: result = numbers.reduce(0) { $0 + $1 * $1 }.squareRoot()
        }
        var value = ThunderstormCalcValue(result, unit: lead.unit, currency: lead.currency)
        value.isPercent = lead.isPercent && arguments.allSatisfy(\.isPercent)
        return value
    }

    private static func gcd(_ a: Int64, _ b: Int64) -> Int64 {
        var (a, b) = (a, b)
        while b != 0 { (a, b) = (b, a % b) }
        return a
    }

    private static func lcm(_ a: Int64, _ b: Int64) -> Int64 {
        guard a != 0, b != 0 else { return 0 }
        let (product, overflow) = (a / gcd(a, b)).multipliedReportingOverflow(by: b)
        return overflow ? 0 : product
    }
}
