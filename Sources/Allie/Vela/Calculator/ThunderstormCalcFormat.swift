import DroppyKit
//
//  ThunderstormCalcFormat.swift
//  Droppy
//
//  How answers read: in the Mac's number format, rounded to what a
//  floating point sum can actually promise (0.1 + 0.2 is 0.3), money to the
//  cent (or to significant digits under one), and a copyable form without
//  grouping that the calculator reads back in.
//

import Foundation

enum ThunderstormCalcFormat {
    /// Significant digits an answer keeps.
    static let significantDigits = 12

    /// `value` rounded to `significantDigits`, so binary noise never shows.
    static func rounded(_ value: Double, significantDigits digits: Int = significantDigits) -> Double {
        guard value.isFinite, value != 0 else { return value }
        let magnitude = Foundation.floor(Foundation.log10(abs(value)))
        let scale = Foundation.pow(10, Double(digits - 1) - magnitude)
        guard scale.isFinite, scale > 0 else { return value }
        let result = (value * scale).rounded() / scale
        return result.isFinite ? result : value
    }

    /// How many fraction digits a value needs to show its significant ones.
    static func fractionDigits(for value: Double) -> Int {
        let value = abs(value)
        guard value != 0, value.isFinite else { return 0 }
        let magnitude = Int(Foundation.floor(Foundation.log10(value)))
        return min(15, max(0, significantDigits - 1 - magnitude))
    }

    static func usesScientific(_ value: Double) -> Bool {
        let magnitude = abs(value)
        return magnitude != 0 && (magnitude >= 1e15 || magnitude < 1e-9)
    }

    /// For reading: grouped, in the Mac's format.
    static func number(_ value: Double, locale: Locale) -> String {
        guard value.isFinite else { return nonFinite(value, locale: locale) }
        let value = rounded(value)
        if usesScientific(value) { return scientific(value, locale: locale, forCopy: false) }
        return value.formatted(
            .number.precision(.fractionLength(0...fractionDigits(for: value))).locale(locale)
        )
    }

    /// For copying and for the search field: no grouping, the Mac's decimal
    /// separator.
    static func raw(_ value: Double, locale: Locale) -> String {
        guard value.isFinite else { return nonFinite(value, locale: locale) }
        let value = rounded(value)
        if usesScientific(value) { return scientific(value, locale: locale, forCopy: true) }
        return value.formatted(
            .number.precision(.fractionLength(0...fractionDigits(for: value))).grouping(.never).locale(locale)
        )
    }

    /// "1.23 × 10¹⁶" to read, "1.23e16" to copy.
    static func scientific(_ value: Double, locale: Locale, forCopy: Bool) -> String {
        guard value.isFinite else { return nonFinite(value, locale: locale) }
        guard value != 0 else { return raw(value, locale: locale) }
        let exponent = Int(Foundation.floor(Foundation.log10(abs(value))))
        let mantissa = rounded(value / Foundation.pow(10, Double(exponent)), significantDigits: 10)
        let mantissaText = mantissa.formatted(
            .number.precision(.fractionLength(0...9)).grouping(.never).locale(locale)
        )
        if forCopy {
            return "\(mantissaText)e\(exponent)"
        }
        return "\(mantissaText) × 10\(superscript(exponent))"
    }

    /// Infinity or not a number, written out. It never reaches the
    /// scientific path: `raw` and `scientific` used to hand an infinity back
    /// and forth until the stack ran out.
    private static func nonFinite(_ value: Double, locale: Locale) -> String {
        value.formatted(.number.locale(locale))
    }

    static func superscript(_ number: Int) -> String {
        let map: [Character: Character] = [
            "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵",
            "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹", "-": "⁻",
        ]
        return String(String(number).compactMap { map[$0] })
    }

    /// An integer in a base: 0xFF, 0b1010, 0o17, or plain digits in any
    /// other base.
    static func integer(_ value: Double, base: Int) -> String? {
        guard let integer = ThunderstormCalcParser.exactInteger(value) else { return nil }
        let sign = integer < 0 ? "-" : ""
        let magnitude = integer.magnitude
        let digits = String(magnitude, radix: base, uppercase: true)
        switch base {
        case 16: return sign + "0x" + digits
        case 2: return sign + "0b" + digits
        case 8: return sign + "0o" + digits
        default: return sign + digits
        }
    }

    // MARK: Money

    /// The fraction digits a currency is written with (2 for most, 0 for
    /// the yen).
    static func currencyFractionDigits(_ code: String) -> Int {
        guard !ThunderstormCalcCurrencies.isCrypto(code) else { return 8 }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        return formatter.maximumFractionDigits
    }

    /// Whether an amount is too small for the currency's smallest coin, so
    /// it shows significant digits instead of rounding to zero.
    static func isBelowSmallestUnit(_ amount: Double, code: String) -> Bool {
        let smallest = Foundation.pow(10, -Double(currencyFractionDigits(code)))
        return amount != 0 && abs(amount) < smallest
    }

    /// A cryptocurrency amount: up to eight decimals, significant digits
    /// below one.
    static func crypto(_ amount: Double, code: String, locale: Locale, forCopy: Bool) -> String {
        let base = FloatingPointFormatStyle<Double>(locale: locale)
        let style: FloatingPointFormatStyle<Double>
        if amount != 0, abs(amount) < 1 {
            style = base.precision(.significantDigits(1...6))
        } else {
            let wholeDigits = amount.isFinite ? Int(Foundation.log10(max(abs(amount), 1))) : 0
            style = base.precision(.fractionLength(0...max(2, 8 - wholeDigits)))
        }
        let text = (forCopy ? style.grouping(.never) : style).format(amount)
        return "\(text) \(code)"
    }

    /// The amount to copy: rounded to the currency's coins (or significant
    /// digits under one), no grouping.
    static func moneyRaw(_ amount: Double, code: String, locale: Locale) -> String {
        if ThunderstormCalcCurrencies.isCrypto(code) {
            return crypto(amount, code: code, locale: locale, forCopy: true)
        }
        let digits = currencyFractionDigits(code)
        let text: String
        if isBelowSmallestUnit(amount, code: code) {
            text = amount.formatted(.number.precision(.significantDigits(1...3)).grouping(.never).locale(locale))
        } else {
            text = amount.formatted(.number.precision(.fractionLength(digits)).grouping(.never).locale(locale))
        }
        return "\(text) \(code)"
    }
}
