import DroppyKit
//
//  ThunderstormCalcAnswer.swift
//  Droppy
//
//  One answer card: what it shows, what Return copies, and the label at
//  its trailing edge saying what kind of answer it is (Tip, Discount,
//  Ratio, Time left…). The label travels in the row's utility identifier
//  ("calculator.tip"), which also keeps the card's identity steady while
//  the user types, so the card updates in place instead of flickering.
//

import Foundation

enum ThunderstormCalcLabel: String, Sendable, CaseIterable {
    case answer
    case conversion
    case currency
    case date
    case timeZone
    case tip
    case discount
    case ratio
    /// An aspect ratio in lowest terms ("16:9"): a ratio, but not a number
    /// to calculate on.
    case aspectRatio
    case total
    case timeLeft
    case elapsed
    case workdays
    case unixTime
    case hex
    case binary
    case octal
    case decimal
    case base
    /// A comparison's true or false.
    case boolean
    case colour
    case incompatible

    static let identifierPrefix = "calculator."

    var utilityIdentifier: String { Self.identifierPrefix + rawValue }

    /// Reads "calculator.tip", or "calculator.colour|#1219ED" for a card
    /// whose identity follows what it shows.
    init?(utilityIdentifier: String?) {
        guard let utilityIdentifier, utilityIdentifier.hasPrefix(Self.identifierPrefix) else { return nil }
        let rest = utilityIdentifier.dropFirst(Self.identifierPrefix.count)
        self.init(rawValue: String(rest.prefix { $0 != "|" }))
    }

    /// The label at the card's trailing edge.
    var title: String {
        switch self {
        case .answer: return String(localized: "Calculator")
        case .conversion: return String(localized: "Conversion")
        case .currency: return String(localized: "Currency")
        case .date: return String(localized: "Date")
        case .timeZone: return String(localized: "Time Zone")
        case .tip: return String(localized: "Tip")
        case .discount: return String(localized: "Discount")
        case .ratio, .aspectRatio: return String(localized: "Ratio")
        case .total: return String(localized: "Total")
        case .timeLeft: return String(localized: "Time Left")
        case .elapsed: return String(localized: "Time Since")
        case .workdays: return String(localized: "Workdays")
        case .unixTime: return String(localized: "Unix Time")
        case .hex: return String(localized: "Hexadecimal")
        case .binary: return String(localized: "Binary")
        case .octal: return String(localized: "Octal")
        case .decimal: return String(localized: "Decimal")
        case .base: return String(localized: "Number Base")
        case .colour: return String(localized: "Color")
        case .boolean, .incompatible: return String(localized: "Calculator")
        }
    }

    var symbolName: String {
        switch self {
        case .answer, .tip, .discount, .ratio, .aspectRatio, .total, .boolean: return "plus.slash.minus"
        case .conversion: return "ruler.fill"
        case .currency: return "dollarsign.arrow.circlepath"
        case .date, .workdays: return "calendar"
        case .timeZone: return "globe"
        case .timeLeft, .elapsed, .unixTime: return "clock"
        case .hex, .binary, .octal, .decimal, .base: return "number"
        case .colour: return "paintpalette.fill"
        case .incompatible: return "exclamationmark.triangle"
        }
    }

    /// Answers that go back into the search field to keep calculating. An
    /// aspect ratio ("16:9") and a true or false do not read back in.
    var continuesCalculation: Bool {
        switch self {
        case .answer, .conversion, .currency, .tip, .discount, .ratio, .total,
             .hex, .binary, .octal, .decimal, .base:
            return true
        default:
            return false
        }
    }
}

struct ThunderstormCalcAnswer: Sendable {
    let title: String
    let subtitle: String
    /// What Return copies; nil for a card that only explains (incompatible
    /// units).
    let copyText: String?
    let label: ThunderstormCalcLabel
    /// Set when the card should count as a new one each time this
    /// changes (a colour card's swatch).
    let identity: String?
    /// A score of its own instead of the label's, for an answer that is a
    /// guess ("tokyo time") and must not take the top row from an app.
    let baseScore: Double?

    init(
        title: String,
        subtitle: String,
        copyText: String?,
        label: ThunderstormCalcLabel,
        identity: String? = nil,
        baseScore: Double? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.copyText = copyText
        self.label = label
        self.identity = identity
        self.baseScore = baseScore
    }

    var utilityIdentifier: String {
        label.utilityIdentifier + (identity.map { "|" + $0 } ?? "")
    }
}
