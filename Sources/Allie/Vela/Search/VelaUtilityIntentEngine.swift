import DroppyKit
import Foundation

/// Shorthand for the canonical usage-store key vocabulary. Boost lookups and
/// `ThunderstormSearchResult.id` are built from the same functions so they
/// cannot drift apart the way they had.
private typealias UsageKey = ThunderstormSearchResult.UsageIdentifier

/// Parses a complete localized conversion command without assuming either
/// operand order or whitespace around the language's grammatical separators.
/// Both extracted operands retain the user's exact spelling and punctuation.
enum ThunderstormLocalizedConversionParsing {
    static let sourceMarker = "\u{F8FF}droppy-conversion-source\u{F8FF}"
    static let targetMarker = "\u{F8FF}droppy-conversion-target\u{F8FF}"

    struct CommandPattern {
        private enum OperandOrder {
            case sourceThenTarget
            case targetThenSource
        }

        private let prefix: String
        private let separator: String
        private let suffix: String
        private let operandOrder: OperandOrder

        init(localizedTemplate: String) {
            guard let sourceRange = Self.uniqueRange(
                of: sourceMarker,
                in: localizedTemplate
            ),
            let targetRange = Self.uniqueRange(
                of: targetMarker,
                in: localizedTemplate
            ) else {
                preconditionFailure("Localized conversion template must contain each operand marker once")
            }

            if sourceRange.lowerBound < targetRange.lowerBound {
                prefix = localizedTemplate[..<sourceRange.lowerBound]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                separator = localizedTemplate[sourceRange.upperBound..<targetRange.lowerBound]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                suffix = localizedTemplate[targetRange.upperBound...]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                operandOrder = .sourceThenTarget
            } else {
                prefix = localizedTemplate[..<targetRange.lowerBound]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                separator = localizedTemplate[targetRange.upperBound..<sourceRange.lowerBound]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                suffix = localizedTemplate[sourceRange.upperBound...]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                operandOrder = .targetThenSource
            }

            precondition(
                separator.isEmpty == false,
                "Localized conversion template must separate its two operands"
            )
        }

        func operands(in input: String) -> [(source: String, target: String)] {
            let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.isEmpty == false else { return [] }

            var bodyStart = trimmed.startIndex
            if prefix.isEmpty == false {
                guard let prefixRange = trimmed.range(
                    of: prefix,
                    options: [.anchored, .caseInsensitive, .diacriticInsensitive],
                    locale: .autoupdatingCurrent
                ) else { return [] }
                bodyStart = prefixRange.upperBound

                if bodyStart < trimmed.endIndex,
                   trimmed[bodyStart].isWhitespace == false,
                   Self.needsLatinSeparator(between: prefix.last, and: trimmed[bodyStart]) {
                    return []
                }
            }

            var bodyEnd = trimmed.endIndex
            if suffix.isEmpty == false {
                guard let suffixRange = trimmed.range(
                    of: suffix,
                    options: [.backwards, .caseInsensitive, .diacriticInsensitive],
                    locale: .autoupdatingCurrent
                ),
                suffixRange.upperBound == trimmed.endIndex,
                suffixRange.lowerBound >= bodyStart else {
                    return []
                }
                bodyEnd = suffixRange.lowerBound

                if bodyEnd > bodyStart {
                    let precedingIndex = trimmed.index(before: bodyEnd)
                    if trimmed[precedingIndex].isWhitespace == false,
                       Self.needsLatinSeparator(
                           between: trimmed[precedingIndex],
                           and: suffix.first
                       ) {
                        return []
                    }
                }
            }

            var operands: [(source: String, target: String)] = []
            var searchStart = bodyStart
            while searchStart < bodyEnd,
                  let separatorRange = trimmed.range(
                      of: separator,
                      options: [.caseInsensitive, .diacriticInsensitive],
                      range: searchStart..<bodyEnd,
                      locale: .autoupdatingCurrent
                  ) {
                if Self.hasScriptAwareBoundaries(separatorRange, in: trimmed) {
                    let leadingOperand = trimmed[bodyStart..<separatorRange.lowerBound]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let trailingOperand = trimmed[separatorRange.upperBound..<bodyEnd]
                        .trimmingCharacters(in: .whitespacesAndNewlines)

                    if leadingOperand.isEmpty == false, trailingOperand.isEmpty == false {
                        switch operandOrder {
                        case .sourceThenTarget:
                            operands.append((source: leadingOperand, target: trailingOperand))
                        case .targetThenSource:
                            operands.append((source: trailingOperand, target: leadingOperand))
                        }
                    }
                }
                searchStart = separatorRange.upperBound
            }

            return operands
        }

        private static func uniqueRange(
            of marker: String,
            in template: String
        ) -> Range<String.Index>? {
            guard let range = template.range(of: marker),
                  template.range(
                      of: marker,
                      range: range.upperBound..<template.endIndex
                  ) == nil else {
                return nil
            }
            return range
        }

        private static func hasScriptAwareBoundaries(
            _ range: Range<String.Index>,
            in value: String
        ) -> Bool {
            if range.lowerBound > value.startIndex {
                let preceding = value[value.index(before: range.lowerBound)]
                let first = value[range.lowerBound]
                if needsLatinSeparator(between: preceding, and: first) {
                    return false
                }
            }

            if range.upperBound < value.endIndex {
                let last = value[value.index(before: range.upperBound)]
                let following = value[range.upperBound]
                if needsLatinSeparator(between: last, and: following) {
                    return false
                }
            }

            return true
        }

        private static func needsLatinSeparator(
            between lhs: Character?,
            and rhs: Character?
        ) -> Bool {
            guard let lhs, let rhs else { return false }
            return isASCIIWordCharacter(lhs) && isASCIIWordCharacter(rhs)
        }

        private static func isASCIIWordCharacter(_ character: Character) -> Bool {
            (character.isLetter || character.isNumber)
                && character.unicodeScalars.allSatisfy { $0.value < 128 }
        }
    }
}

@MainActor
final class ThunderstormUtilityIntentEngine {
    static let shared = ThunderstormUtilityIntentEngine()

    /// One conversion to try: what to convert, and into what.
    private struct ConversionCandidate {
        let source: String
        let target: String
    }

    private struct SeparatorMatch {
        let range: Range<String.Index>
        let alias: String
    }

    /// A calculation's context and rates, with what each of its expressions
    /// lexed to: finding the currencies lexes them once, and evaluating
    /// them reuses those tokens instead of lexing again.
    private struct CalculationInput {
        var context: ThunderstormCalcContext
        var rates: ThunderstormCurrencyRateStore.Rates?
        var tokens: [String: [ThunderstormCalcToken]] = [:]
        var unlexable: Set<String> = []

        func evaluate(_ text: String) throws -> ThunderstormCalcEvaluation {
            if let lexed = tokens[text] {
                return try ThunderstormCalcParser.evaluate(tokens: lexed, context: context)
            }
            // Lexing it again would fail the same way.
            if unlexable.contains(text) { throw ThunderstormCalcError.syntax }
            return try ThunderstormCalcParser.evaluate(text, context: context)
        }
    }

    private let currencyRateStore = ThunderstormCurrencyRateStore.shared
    private lazy var localizedConversionPatterns = [
        ThunderstormLocalizedConversionParsing.CommandPattern(
            localizedTemplate: String(
                localized: "Convert \(ThunderstormLocalizedConversionParsing.sourceMarker) to \(ThunderstormLocalizedConversionParsing.targetMarker)",
                comment: "Thunderstorm conversion command pattern. The first placeholder is the source amount and unit or currency; the second is the target unit or currency."
            )
        )
    ]
    private lazy var conversionSeparatorAliases = normalizedSeparators(
        localizedAliases(["into", "to", "in"], exact: ["as", "→", "->", "=>"])
    )
    private lazy var reverseConversionSeparatorAliases = normalizedSeparators(
        localizedAliases(["is", "are", "equals", "equal to"])
    )
    private lazy var conversationalPrefixes = localizedAliases([
        "what is",
        "what's",
        "calculate",
        "calc",
        "compute",
        "convert",
        "how much is",
        "how many",
        "show me",
        "tell me"
    ])

    /// The money and unit names of the Mac's language, rebuilt when the
    /// language changes.
    private var contextLocaleIdentifier: String?
    private var currencyIndex: ThunderstormCalcCurrencies.Index?
    private var localizedUnitNames: [String: String] = [:]
    /// The tables being built off the main thread, for this language.
    private var warmingLocaleIdentifier: String?

    private init() {}

    /// Ahead of the first query: the rates, and every table the calculator
    /// reads (the currency names, the unit names in the Mac's language, the
    /// time zone cities, the unit and word-form tables), built off the main
    /// thread instead of on the first keystroke that needs them.
    func warm() {
        Task(priority: .utility) { [currencyRateStore] in
            await currencyRateStore.refreshIfNeeded()
        }
        let locale = Locale.autoupdatingCurrent
        let identifier = locale.identifier
        guard contextLocaleIdentifier != identifier || currencyIndex == nil,
              warmingLocaleIdentifier != identifier else { return }
        warmingLocaleIdentifier = identifier
        let tables = Task.detached(priority: .utility) { () -> (ThunderstormCalcCurrencies.Index, [String: String]) in
            ThunderstormCalcWordForms.warm()
            _ = ThunderstormCalcUnits.index
            ThunderstormCalcTimeZones.warm()
            return (ThunderstormCalcCurrencies.makeIndex(locale: locale), ThunderstormCalcUnits.localizedNames(for: locale))
        }
        Task { [weak self] in
            let (currencies, unitNames) = await tables.value
            guard let self, self.warmingLocaleIdentifier == identifier else { return }
            self.warmingLocaleIdentifier = nil
            // A query that arrived first built them already; the language
            // may also have changed meanwhile.
            guard Locale.autoupdatingCurrent.identifier == identifier,
                  self.contextLocaleIdentifier != identifier || self.currencyIndex == nil else { return }
            self.contextLocaleIdentifier = identifier
            self.currencyIndex = currencies
            self.localizedUnitNames = unitNames
        }
    }

    // MARK: - Search

    func searchResults(
        for query: String,
        usageStore: ThunderstormUsageStore
    ) async -> [ThunderstormSearchResult] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedQuery.isEmpty == false, trimmedQuery.count <= 256 else { return [] }
        // Single words never calculate ("pi", "july").
        guard !Self.isSingleWord(trimmedQuery) else { return [] }

        let expression = preparedUtilityQuery(from: trimmedQuery)
        guard !expression.isEmpty, !Self.isSingleWord(expression) else { return [] }

        guard let card = await answer(for: expression, localizedCommandQuery: trimmedQuery) else { return [] }
        return [result(for: card, originalQuery: cleanedCalculationSubtitle(from: trimmedQuery), usageStore: usageStore)]
    }

    /// Whether `text` can go back into the search field and be calculated
    /// on: a number or an amount, not a date or a time.
    func canContinueCalculating(with text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return false }
        var context = makeContext()
        context.prefersCurrency = true
        return (try? ThunderstormCalcParser.evaluate(trimmed, context: context)) != nil
    }

    /// The first answer a query earns: a colour, a time zone, a date, a
    /// labelled sum (tip, discount, ratio), a conversion, then the
    /// calculation itself.
    private func answer(for expression: String, localizedCommandQuery: String) async -> ThunderstormCalcAnswer? {
        if let colour = ThunderstormColors.answer(for: expression) { return colour }
        if let zone = ThunderstormCalcTimeZones.answer(for: expression) { return zone }
        if let date = ThunderstormCalcDates.answer(for: expression) { return date }
        if let labelled = await labelledAnswer(for: expression) { return labelled }
        if let conversion = await conversionAnswer(for: expression, localizedCommandQuery: localizedCommandQuery) {
            return conversion
        }
        return await calculationAnswer(for: expression)
    }

    private func result(
        for answer: ThunderstormCalcAnswer,
        originalQuery: String,
        usageStore: ThunderstormUsageStore
    ) -> ThunderstormSearchResult {
        let title = answer.title
        let utilityIdentifier = answer.utilityIdentifier
        return ThunderstormSearchResult(
            kind: .utility,
            title: title,
            subtitle: answer.subtitle,
            detail: String(localized: "\(originalQuery) = \(title)"),
            score: score(for: answer, utilityIdentifier: utilityIdentifier, usageStore: usageStore),
            isRunning: false,
            symbolName: answer.label.symbolName,
            utilityIdentifier: utilityIdentifier,
            utilityCopyText: answer.copyText
        )
    }

    // MARK: - Context

    private func makeContext() -> ThunderstormCalcContext {
        let locale = Locale.autoupdatingCurrent
        if contextLocaleIdentifier != locale.identifier || currencyIndex == nil {
            contextLocaleIdentifier = locale.identifier
            currencyIndex = ThunderstormCalcCurrencies.makeIndex(locale: locale)
            localizedUnitNames = ThunderstormCalcUnits.localizedNames(for: locale)
        }
        return ThunderstormCalcContext(
            locale: locale,
            currencies: currencyIndex ?? ThunderstormCalcCurrencies.makeIndex(locale: locale),
            localizedUnitNames: localizedUnitNames
        )
    }

    /// The pixel density named at the end of a query ("100 px to cm at
    /// 300 ppi"), for pixels, ems and rems; 96 ppi otherwise.
    private func pixelDensity(in expression: String) -> (expression: String, pixelsPerInch: Double?) {
        guard let groups = ThunderstormCalcDates.captures("(.+?) ?(?:at|@) ?(\\d+(?:[.,]\\d+)?) ?(?:ppi|dpi)", in: expression),
              let body = groups[0], let densityText = groups[1],
              let density = Double(densityText.replacingOccurrences(of: ",", with: ".")), density > 0 else {
            return (expression, nil)
        }
        return (body, density)
    }

    /// The context for `expressions`, with the rates their currencies
    /// need. A word that is both a unit and money ("pounds") is money only
    /// when money is converted to or named elsewhere; otherwise units win.
    /// The tokens come back too: the lexer reads neither the rates nor the
    /// money preference, so they are the ones evaluating would make.
    private func calculationContext(
        for expressions: [String],
        target: ThunderstormCalcTarget? = nil,
        pixelsPerInch: Double? = nil
    ) async -> CalculationInput {
        var context = makeContext()
        if let pixelsPerInch { context.pixelsPerInch = pixelsPerInch }
        var lexed: [String: [ThunderstormCalcToken]] = [:]
        var unlexable: Set<String> = []
        var codes: Set<String> = []
        var ambiguousCodes: Set<String> = []
        for expression in expressions {
            guard let tokens = try? ThunderstormCalcLexer.tokenize(expression, context: context) else {
                unlexable.insert(expression)
                continue
            }
            lexed[expression] = tokens
            for token in tokens {
                switch token {
                case .currency(let code): codes.insert(code)
                case .ambiguous(_, let code): ambiguousCodes.insert(code)
                default: break
                }
            }
        }
        switch target {
        case .currency(let code)?, .ambiguous(_, let code)?:
            context.prefersCurrency = true
            codes.insert(code)
        default:
            // "£5 + 10 pounds": the pounds are money too.
            context.prefersCurrency = !codes.isEmpty
        }
        if context.prefersCurrency { codes.formUnion(ambiguousCodes) }
        guard !codes.isEmpty else {
            return CalculationInput(context: context, rates: nil, tokens: lexed, unlexable: unlexable)
        }
        // A lone amount converts to the Mac's own currency.
        if let home = ThunderstormCalcCurrencies.homeCurrency(for: context.locale) { codes.insert(home) }
        let rates = await currencyRateStore.rates(covering: codes)
        context.rates = rates.rates
        return CalculationInput(context: context, rates: rates, tokens: lexed, unlexable: unlexable)
    }

    // MARK: - Conversions

    private func conversionAnswer(for expression: String, localizedCommandQuery: String) async -> ThunderstormCalcAnswer? {
        let (body, density) = pixelDensity(in: expression)
        for candidate in conversionCandidates(in: body, localizedCommandQuery: localizedCommandQuery) {
            let baseContext = makeContext()
            guard let target = ThunderstormCalcLexer.target(candidate.target, context: baseContext) else { continue }
            let source = Self.closingBrackets(candidate.source)
            let input = await calculationContext(for: [source], target: target, pixelsPerInch: density)
            let context = input.context
            let rates = input.rates
            let evaluation: ThunderstormCalcEvaluation
            do {
                evaluation = try input.evaluate(source)
            } catch ThunderstormCalcError.incompatible(let from, let to) {
                return incompatibleAnswer(from, to)
            } catch {
                continue
            }
            do {
                let converted = try ThunderstormCalcParser.convert(evaluation.value, to: target, context: context)
                return conversionAnswer(from: evaluation.value, to: converted, target: target, rates: rates, context: context)
            } catch ThunderstormCalcError.incompatible(let from, let to) {
                // "5 kg to l" on the way to "5 kg to lb" is still being
                // typed, not a mistake: no error card yet.
                if let dimension = evaluation.value.unit?.dimension,
                   Self.beginsCompatibleUnit(candidate.target, dimension: dimension) {
                    return nil
                }
                return incompatibleAnswer(from, to)
            } catch {
                continue
            }
        }
        return nil
    }

    private func conversionCandidates(in expression: String, localizedCommandQuery: String) -> [ConversionCandidate] {
        var candidates: [ConversionCandidate] = []
        for operands in localizedConversionRequest(from: localizedCommandQuery) {
            candidates.append(ConversionCandidate(source: operands.source, target: operands.target))
        }
        // "5 km to mi": the last separator first, so "5 in in cm" splits
        // before the centimetres.
        let matches = separatorMatches(in: expression, aliases: conversionSeparatorAliases)
            .sorted { lhs, rhs in
                if lhs.range.lowerBound != rhs.range.lowerBound {
                    return lhs.range.lowerBound > rhs.range.lowerBound
                }
                return lhs.alias.count > rhs.alias.count
            }
        for separatorMatch in matches {
            let source = expression[..<separatorMatch.range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let target = expression[separatorMatch.range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !source.isEmpty, !target.isEmpty else { continue }
            candidates.append(ConversionCandidate(source: source, target: target))
        }
        // "km in 5 miles" (after "how many"), "eur is 5 usd".
        for aliases in [conversionSeparatorAliases, reverseConversionSeparatorAliases] {
            for separatorMatch in separatorMatches(in: expression, aliases: aliases) {
                let target = expression[..<separatorMatch.range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
                let source = expression[separatorMatch.range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !source.isEmpty, !target.isEmpty else { continue }
                candidates.append(ConversionCandidate(source: source, target: target))
            }
        }
        return candidates
    }

    /// "Convert 5 km to miles" in the Mac's language. The operands keep
    /// what was typed; their normalized forms follow as a second try.
    private func localizedConversionRequest(from query: String) -> [(source: String, target: String)] {
        var requests: [(source: String, target: String)] = []
        for pattern in localizedConversionPatterns {
            for operands in pattern.operands(in: query) {
                requests.append((operands.source, operands.target))
                let normalizedSource = normalizeQuery(operands.source)
                let normalizedTarget = normalizeQuery(operands.target)
                if normalizedSource != operands.source || normalizedTarget != operands.target {
                    requests.append((normalizedSource, normalizedTarget))
                }
            }
        }
        return requests
    }

    private func conversionAnswer(
        from source: ThunderstormCalcValue,
        to converted: ThunderstormCalcValue,
        target: ThunderstormCalcTarget,
        rates: ThunderstormCurrencyRateStore.Rates?,
        context: ThunderstormCalcContext
    ) -> ThunderstormCalcAnswer {
        let shown = display(converted, context: context)
        let sourceSummary = display(source, context: context).title
        switch target {
        case .currency(let code), .ambiguous(_, let code) where converted.currency != nil:
            return currencyAnswer(
                amount: source.number, from: source.currency ?? code, converted: converted.number, to: code,
                rates: rates, context: context
            )
        case .base, .percent, .scientific:
            let label: ThunderstormCalcLabel
            switch target {
            case .percent: label = .ratio
            case .scientific: label = .answer
            default: label = shown.label ?? .answer
            }
            return ThunderstormCalcAnswer(
                title: shown.title,
                subtitle: sourceSummary,
                copyText: shown.copy,
                label: label
            )
        default:
            return ThunderstormCalcAnswer(
                title: shown.title,
                subtitle: String(localized: "\(sourceSummary) → \(converted.unit?.symbol ?? "")"),
                copyText: shown.copy,
                label: .conversion
            )
        }
    }

    private func currencyAnswer(
        amount: Double,
        from source: String,
        converted: Double,
        to target: String,
        rates: ThunderstormCurrencyRateStore.Rates?,
        context: ThunderstormCalcContext
    ) -> ThunderstormCalcAnswer {
        let title = formatCurrency(converted, code: target, locale: context.locale)
        let sourceSummary = formatCurrency(amount, code: source, locale: context.locale)
        var subtitle = "\(sourceSummary) → \(target)"
        if let rates, let published = rates.publishedAt(source, target) {
            let rateDate = published.formatted(date: .abbreviated, time: .omitted)
            let rateSummary = rates.isCentralBankPair(source, target)
                ? String(localized: "ECB rate from \(rateDate)")
                : String(localized: "Daily rate from \(rateDate)")
            subtitle = String(localized: "\(sourceSummary) → \(target) • \(rateSummary)")
        }
        return ThunderstormCalcAnswer(
            title: title,
            subtitle: subtitle,
            copyText: ThunderstormCalcFormat.moneyRaw(converted, code: target, locale: context.locale),
            label: .currency
        )
    }

    /// Whether `typed` is the start of a longer unit name that measures
    /// `dimension`.
    private static func beginsCompatibleUnit(_ typed: String, dimension: ThunderstormCalcDimension) -> Bool {
        let key = typed.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return false }
        let index = ThunderstormCalcUnits.index
        let lowered = key.lowercased()
        let byName = index.names.contains { name, id in
            name.count > lowered.count && name.hasPrefix(lowered)
                && ThunderstormCalcUnits.unit(id: id)?.dimension == dimension
        }
        return byName || index.symbols.contains { symbol, id in
            symbol.count > key.count && symbol.hasPrefix(key)
                && ThunderstormCalcUnits.unit(id: id)?.dimension == dimension
        }
    }

    private func incompatibleAnswer(_ from: String, _ to: String) -> ThunderstormCalcAnswer {
        ThunderstormCalcAnswer(
            title: String(localized: "Can’t convert \(from) to \(to)"),
            subtitle: incompatibleSubtitle(from, to),
            copyText: nil,
            label: .incompatible
        )
    }

    /// Why the two sides do not convert, by what each measures ("Mass and
    /// volume are different quantities"), or nothing when both measure the
    /// same (two temperature scales) or a side is not one quantity the
    /// calculator can name.
    private func incompatibleSubtitle(_ from: String, _ to: String) -> String {
        let context = makeContext()
        guard let fromQuantity = Self.quantityName(of: from, context: context),
              let toQuantity = Self.quantityName(of: to, context: context),
              fromQuantity != toQuantity else { return "" }
        let sentence = String(
            localized: "\(fromQuantity) and \(toQuantity) are different quantities",
            comment: "Thunderstorm calculator: the line under “Can’t convert kg to l”, giving the reason. Both placeholders are lowercase quantity names, such as “mass” and “volume”; the line’s first letter is capitalized when shown."
        )
        guard let first = sentence.first else { return sentence }
        return String(first).uppercased(with: context.locale) + sentence.dropFirst()
    }

    /// The quantity a unit symbol or currency code measures, as a word.
    private static func quantityName(of symbol: String, context: ThunderstormCalcContext) -> String? {
        switch ThunderstormCalcLexer.target(symbol, context: context) {
        case .currency?:
            return String(localized: "thunderstorm.calculator.quantity.money", defaultValue: "money", comment: "Quantity name, mid-sentence: Mass and money are different quantities.")
        case .unit(let unit)?, .ambiguous(let unit, _)?:
            return quantityName(of: unit.dimension)
        default:
            return nil
        }
    }

    /// Keyed, because "time", "volume", "power" and "area" already mean
    /// other things in the catalog (sound volume, search keywords).
    private static func quantityName(of dimension: ThunderstormCalcDimension) -> String? {
        switch dimension {
        case .length:
            return String(localized: "thunderstorm.calculator.quantity.length", defaultValue: "length", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .mass:
            return String(localized: "thunderstorm.calculator.quantity.mass", defaultValue: "mass", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .time:
            return String(localized: "thunderstorm.calculator.quantity.time", defaultValue: "time", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .temperature:
            return String(localized: "thunderstorm.calculator.quantity.temperature", defaultValue: "temperature", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .current:
            return String(localized: "thunderstorm.calculator.quantity.current", defaultValue: "electric current", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .data:
            return String(localized: "thunderstorm.calculator.quantity.data", defaultValue: "data", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .angle:
            return String(localized: "thunderstorm.calculator.quantity.angle", defaultValue: "angle", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .area:
            return String(localized: "thunderstorm.calculator.quantity.area", defaultValue: "area", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .volume:
            return String(localized: "thunderstorm.calculator.quantity.volume", defaultValue: "volume", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .speed:
            return String(localized: "thunderstorm.calculator.quantity.speed", defaultValue: "speed", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .frequency:
            return String(localized: "thunderstorm.calculator.quantity.frequency", defaultValue: "frequency", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .force:
            return String(localized: "thunderstorm.calculator.quantity.force", defaultValue: "force", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .pressure:
            return String(localized: "thunderstorm.calculator.quantity.pressure", defaultValue: "pressure", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .energy:
            return String(localized: "thunderstorm.calculator.quantity.energy", defaultValue: "energy", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .power:
            return String(localized: "thunderstorm.calculator.quantity.power", defaultValue: "power", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .voltage:
            return String(localized: "thunderstorm.calculator.quantity.voltage", defaultValue: "voltage", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .resistance:
            return String(localized: "thunderstorm.calculator.quantity.resistance", defaultValue: "resistance", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .charge:
            return String(localized: "thunderstorm.calculator.quantity.charge", defaultValue: "electric charge", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .dataRate:
            return String(localized: "thunderstorm.calculator.quantity.data-rate", defaultValue: "data rate", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        case .flow:
            return String(localized: "thunderstorm.calculator.quantity.flow", defaultValue: "flow rate", comment: "Quantity name, mid-sentence: Mass and volume are different quantities.")
        default: return nil
        }
    }

    // MARK: - Labelled answers

    /// Tips, discounts, ratios and totals, each labelled on its card.
    private func labelledAnswer(for expression: String) async -> ThunderstormCalcAnswer? {
        // Every labelled form has a digit or a percent: most queries have
        // neither and skip every pattern below.
        guard expression.contains(where: \.isNumber) || expression.contains("%")
                || expression.range(of: "percent", options: .caseInsensitive) != nil else { return nil }
        let text = ThunderstormCalcDates.collapsingWhitespace(expression)
        let percent = "([0-9]+(?:[.,][0-9]+)?) ?(?:%|percent)"

        // "15% tip on 80", "tip 15% of 80": the tip, with the total.
        if let groups = ThunderstormCalcDates.captures("(?:\(percent) tip|tip (?:of )?\(percent)) (?:on|of|for) (.+)", in: text),
           let rateText = groups[0] ?? groups[1], let amountText = groups[2],
           let (rate, value, context) = await percentAndAmount(rateText, amountText) {
            var tip = value
            tip.number = value.number * rate / 100
            var total = value
            total.number = value.number + tip.number
            let shown = display(tip, context: context)
            return ThunderstormCalcAnswer(
                title: shown.title,
                subtitle: "\(String(localized: "Total")) \(display(total, context: context).title)",
                copyText: shown.copy,
                label: .tip
            )
        }
        // "80 + 15% tip": the total, with the tip.
        if let groups = ThunderstormCalcDates.captures("(.+?) ?(?:\\+|plus|with) ?\(percent) tip", in: text),
           let amountText = groups[0], let rateText = groups[1],
           let (rate, value, context) = await percentAndAmount(rateText, amountText) {
            var tip = value
            tip.number = value.number * rate / 100
            var total = value
            total.number = value.number + tip.number
            let shown = display(total, context: context)
            return ThunderstormCalcAnswer(
                title: shown.title,
                subtitle: "\(String(localized: "Tip")) \(display(tip, context: context).title)",
                copyText: shown.copy,
                label: .total
            )
        }
        // "20% off 95", "95 - 20% discount".
        var discount: (String, String)?
        if let groups = ThunderstormCalcDates.captures("\(percent) (?:off|discount)(?: on| of)? (.+)", in: text),
           let rateText = groups[0], let amountText = groups[1] {
            discount = (rateText, amountText)
        } else if let groups = ThunderstormCalcDates.captures("(.+?) ?(?:-|minus|less|with) ?\(percent) (?:off|discount)", in: text),
                  let amountText = groups[0], let rateText = groups[1] {
            discount = (rateText, amountText)
        }
        if let (rateText, amountText) = discount,
           let (rate, value, context) = await percentAndAmount(rateText, amountText) {
            var price = value
            price.number = value.number * (1 - rate / 100)
            var saved = value
            saved.number = value.number - price.number
            let shown = display(price, context: context)
            return ThunderstormCalcAnswer(
                title: shown.title,
                subtitle: "−\(display(saved, context: context).title)",
                copyText: shown.copy,
                label: .discount
            )
        }
        // "20 is what % of 80", "what % is 20 of 80", "20 as a % of 80".
        var ratio: (String, String)?
        if let groups = ThunderstormCalcDates.captures("(.+?) (?:is )?what (?:percent|percentage|%) of (.+)", in: text) {
            ratio = (groups[0] ?? "", groups[1] ?? "")
        } else if let groups = ThunderstormCalcDates.captures("what (?:percent|percentage|%) (?:is|of) (.+?) (?:of|is) (.+)", in: text) {
            ratio = (groups[0] ?? "", groups[1] ?? "")
        } else if let groups = ThunderstormCalcDates.captures("(.+?) (?:as a|as|in) (?:percent|percentage|%) of (.+)", in: text) {
            ratio = (groups[0] ?? "", groups[1] ?? "")
        }
        if let (partText, wholeText) = ratio, !partText.isEmpty, !wholeText.isEmpty {
            let input = await calculationContext(for: [partText, wholeText])
            let context = input.context
            if let part = try? input.evaluate(partText).value,
               let whole = try? input.evaluate(wholeText).value,
               let share = try? ThunderstormCalcParser.evaluateRatio(part, of: whole, context: context) {
                let value = ThunderstormCalcValue(share * 100, isPercent: true)
                let shown = display(value, context: context)
                return ThunderstormCalcAnswer(
                    title: shown.title,
                    subtitle: "\(partText) / \(wholeText)",
                    copyText: shown.copy,
                    label: .ratio
                )
            }
        }
        // "ratio 1920:1080", "1920x1080 aspect ratio": in lowest terms.
        if let groups = ThunderstormCalcDates.captures(
            "(?:(?:aspect )?ratio (?:of )?([0-9]+) ?[:x×/] ?([0-9]+)|([0-9]+) ?[:x×/] ?([0-9]+) (?:aspect )?ratio)",
            in: text
        ) {
            let numbers = groups.compactMap { $0.flatMap(Int.init) }
            if numbers.count == 2, numbers[0] > 0, numbers[1] > 0 {
                let divisor = Self.gcd(numbers[0], numbers[1])
                let reduced = "\(numbers[0] / divisor):\(numbers[1] / divisor)"
                let context = makeContext()
                return ThunderstormCalcAnswer(
                    title: reduced,
                    subtitle: ThunderstormCalcFormat.number(Double(numbers[0]) / Double(numbers[1]), locale: context.locale),
                    copyText: reduced,
                    label: .aspectRatio
                )
            }
        }
        return nil
    }

    private func percentAndAmount(
        _ rateText: String,
        _ amountText: String
    ) async -> (Double, ThunderstormCalcValue, ThunderstormCalcContext)? {
        let input = await calculationContext(for: [amountText])
        let context = input.context
        guard let rate = try? ThunderstormCalcParser.evaluate(rateText, context: context).value, rate.isPlain,
              let amount = try? input.evaluate(Self.closingBrackets(amountText)).value,
              !amount.isBoolean, !amount.isPercent else { return nil }
        return (rate.number, amount, context)
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int {
        var (a, b) = (a, b)
        while b != 0 { (a, b) = (b, a % b) }
        return max(a, 1)
    }

    // MARK: - Calculation

    private func calculationAnswer(for expression: String) async -> ThunderstormCalcAnswer? {
        let (body, density) = pixelDensity(in: expression)
        let attempts = Self.typingTolerantVariants(of: calculationExpression(from: body))
        for attempt in attempts {
            let input = await calculationContext(for: [attempt], pixelsPerInch: density)
            do {
                let evaluation = try input.evaluate(attempt)
                return calculationAnswer(evaluation, expression: attempt, rates: input.rates, context: input.context)
            } catch ThunderstormCalcError.incompatible(let from, let to) {
                return incompatibleAnswer(from, to)
            } catch {
                continue
            }
        }
        return nil
    }

    private func calculationAnswer(
        _ evaluation: ThunderstormCalcEvaluation,
        expression: String,
        rates: ThunderstormCurrencyRateStore.Rates?,
        context: ThunderstormCalcContext
    ) -> ThunderstormCalcAnswer? {
        var value = evaluation.value
        if evaluation.isLoneLiteral {
            // A lone amount of money converts to the Mac's own currency.
            if let code = value.currency {
                guard let home = ThunderstormCalcCurrencies.homeCurrency(for: context.locale), home != code,
                      let converted = try? ThunderstormCalcParser.convert(value.number, from: code, to: home, rates: context.rates) else {
                    return nil
                }
                return currencyAnswer(amount: value.number, from: code, converted: converted, to: home, rates: rates, context: context)
            }
            // A lone temperature shows on the other scale.
            if let unit = value.unit, unit.isTemperature,
               let target = ThunderstormCalcUnits.unit(id: unit.id == "celsius" ? "fahrenheit" : "celsius") {
                let number = target.fromBase(unit.toBase(value.number))
                guard number.isFinite else { return nil }
                let converted = ThunderstormCalcValue(number, unit: target)
                let shown = display(converted, context: context)
                return ThunderstormCalcAnswer(
                    title: shown.title,
                    subtitle: String(localized: "\(display(value, context: context).title) → \(target.symbol)"),
                    copyText: shown.copy,
                    label: .conversion
                )
            }
            // "0xff", "1e5", "2.5 million": worth spelling out; a lone
            // plain number is not.
            guard value.isPlain, evaluation.literal != .plain else { return nil }
            if evaluation.inputBase != nil {
                let shown = display(value, context: context)
                return ThunderstormCalcAnswer(
                    title: shown.title,
                    subtitle: cleanedCalculationSubtitle(from: expression),
                    copyText: shown.copy,
                    label: .decimal
                )
            }
        }

        if evaluation.inputBase != nil, value.isPlain, value.displayBase == nil {
            value.displayBase = 10
        }
        let shown = display(value, context: context)
        return ThunderstormCalcAnswer(
            title: shown.title,
            subtitle: cleanedCalculationSubtitle(from: expression),
            copyText: shown.copy,
            label: shown.label ?? .answer
        )
    }

    /// What was typed, then (while typing) the same without a trailing
    /// operator and with its brackets closed, so the last answer stays on
    /// screen instead of flickering away.
    static func typingTolerantVariants(of expression: String) -> [String] {
        var variants = [closingBrackets(expression)]
        var trimmed = expression.trimmingCharacters(in: .whitespaces)
        let trailing = CharacterSet(charactersIn: "+-*/^×÷−(=<>&|~,;x ")
        var changed = false
        while let last = trimmed.unicodeScalars.last, trailing.contains(last) {
            trimmed.removeLast()
            changed = true
        }
        for word in [" mod", " xor", " to", " in", " as", " into", " of", " plus", " minus", " times"] where trimmed.lowercased().hasSuffix(word) {
            trimmed.removeLast(word.count)
            changed = true
        }
        if changed {
            let closed = closingBrackets(trimmed.trimmingCharacters(in: .whitespaces))
            if !closed.isEmpty, !variants.contains(closed) { variants.append(closed) }
        }
        return variants
    }

    /// Closes brackets left open while typing ("sqrt(16" is 4).
    static func closingBrackets(_ expression: String) -> String {
        var depth = 0
        for character in expression {
            if character == "(" { depth += 1 }
            if character == ")" { depth = max(0, depth - 1) }
        }
        guard depth > 0, depth <= 8 else { return expression }
        return expression + String(repeating: ")", count: depth)
    }

    // MARK: - Display

    /// The answer as the card shows it, as Return copies it, and the label
    /// its kind earns.
    private func display(
        _ value: ThunderstormCalcValue,
        context: ThunderstormCalcContext
    ) -> (title: String, copy: String, label: ThunderstormCalcLabel?) {
        let locale = context.locale
        if value.isBoolean {
            let truth = value.number != 0
            return (truth ? String(localized: "True") : String(localized: "False"), truth ? "true" : "false", .boolean)
        }
        if let base = value.displayBase, let text = ThunderstormCalcFormat.integer(value.number, base: base) {
            switch base {
            case 16: return (text, text, .hex)
            case 2: return (text, text, .binary)
            case 8: return (text, text, .octal)
            case 10:
                let shown = ThunderstormCalcFormat.number(value.number, locale: locale)
                return (shown, ThunderstormCalcFormat.raw(value.number, locale: locale), .decimal)
            default: return (text, text, .base)
            }
        }
        if value.isScientific {
            return (
                ThunderstormCalcFormat.scientific(value.number, locale: locale, forCopy: false),
                ThunderstormCalcFormat.scientific(value.number, locale: locale, forCopy: true),
                .answer
            )
        }
        if let code = value.currency {
            return (
                formatCurrency(value.number, code: code, locale: locale),
                ThunderstormCalcFormat.moneyRaw(value.number, code: code, locale: locale),
                .currency
            )
        }
        if let unit = value.unit {
            return (
                formatMeasurement(value.number, unit: unit, locale: locale),
                "\(ThunderstormCalcFormat.raw(value.number, locale: locale)) \(Self.copySymbol(for: unit))",
                nil
            )
        }
        if value.isPercent {
            return (
                ThunderstormCalcFormat.number(value.number, locale: locale) + "%",
                ThunderstormCalcFormat.raw(value.number, locale: locale) + "%",
                nil
            )
        }
        return (
            ThunderstormCalcFormat.number(value.number, locale: locale),
            ThunderstormCalcFormat.raw(value.number, locale: locale),
            nil
        )
    }

    /// A unit as it reads back in: "uk gal" rather than "gal (UK)".
    private static func copySymbol(for unit: ThunderstormCalcUnit) -> String {
        switch unit.id {
        case "imperialGallons": return "uk gal"
        case "imperialQuarts": return "uk quart"
        case "imperialPints": return "uk pint"
        case "imperialFluidOunces": return "uk fl oz"
        case "metricCups": return "metric cup"
        default: return unit.symbol
        }
    }

    private func formatMeasurement(_ value: Double, unit: ThunderstormCalcUnit, locale: Locale) -> String {
        let rounded = ThunderstormCalcFormat.rounded(value)
        guard !ThunderstormCalcFormat.usesScientific(rounded),
              let foundationUnit = ThunderstormCalcUnits.foundationUnit(forID: unit.id) else {
            return "\(ThunderstormCalcFormat.number(rounded, locale: locale)) \(unit.symbol)"
        }
        let numberStyle = FloatingPointFormatStyle<Double>(locale: locale)
            .precision(.fractionLength(0...ThunderstormCalcFormat.fractionDigits(for: rounded)))
        return Measurement(value: rounded, unit: foundationUnit)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: numberStyle).locale(locale))
    }

    /// Money to the cent (or significant digits under one), a
    /// cryptocurrency to eight decimals.
    private func formatCurrency(_ amount: Double, code: String, locale: Locale) -> String {
        if ThunderstormCalcCurrencies.isCrypto(code) {
            return ThunderstormCalcFormat.crypto(amount, code: code, locale: locale, forCopy: false)
        }
        if ThunderstormCalcFormat.isBelowSmallestUnit(amount, code: code) {
            return amount.formatted(.currency(code: code).precision(.significantDigits(1...3)).locale(locale))
        }
        return amount.formatted(.currency(code: code))
    }

    // MARK: - Words

    /// One word of letters and nothing else.
    static func isSingleWord(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isLetter }
    }

    private func separatorMatches(
        in normalizedQuery: String,
        aliases: [String]
    ) -> [SeparatorMatch] {
        var matches: [SeparatorMatch] = []
        var seenRanges = Set<String>()

        for alias in aliases {
            var searchStart = normalizedQuery.startIndex
            while searchStart < normalizedQuery.endIndex,
                  let range = normalizedQuery.range(
                      of: alias,
                      options: [.caseInsensitive, .diacriticInsensitive],
                      range: searchStart..<normalizedQuery.endIndex,
                      locale: .autoupdatingCurrent
                  ) {
                if hasScriptAwareBoundaries(range, in: normalizedQuery) {
                    let lowerOffset = normalizedQuery.distance(
                        from: normalizedQuery.startIndex,
                        to: range.lowerBound
                    )
                    let upperOffset = normalizedQuery.distance(
                        from: normalizedQuery.startIndex,
                        to: range.upperBound
                    )
                    if seenRanges.insert("\(lowerOffset):\(upperOffset)").inserted {
                        matches.append(SeparatorMatch(range: range, alias: alias))
                    }
                }
                searchStart = range.upperBound
            }
        }

        return matches.sorted { lhs, rhs in
            if lhs.range.lowerBound != rhs.range.lowerBound {
                return lhs.range.lowerBound < rhs.range.lowerBound
            }
            return lhs.alias.count > rhs.alias.count
        }
    }

    private func hasScriptAwareBoundaries(
        _ range: Range<String.Index>,
        in value: String
    ) -> Bool {
        if range.lowerBound > value.startIndex {
            let preceding = value[value.index(before: range.lowerBound)]
            let first = value[range.lowerBound]
            if requiresLatinSeparator(between: preceding, and: first) {
                return false
            }
        }

        if range.upperBound < value.endIndex {
            let last = value[value.index(before: range.upperBound)]
            let following = value[range.upperBound]
            if requiresLatinSeparator(between: last, and: following) {
                return false
            }
        }

        return true
    }

    private func requiresLatinSeparator(between lhs: Character, and rhs: Character) -> Bool {
        isASCIIWordCharacter(lhs) && isASCIIWordCharacter(rhs)
    }

    private func isASCIIWordCharacter(_ character: Character) -> Bool {
        (character.isLetter || character.isNumber)
            && character.unicodeScalars.allSatisfy { $0.value < 128 }
    }

    private func normalizeAlias(_ value: String) -> String {
        normalizeQuery(value)
    }

    /// Separators as `separatorMatches` reads them, normalized and longest
    /// first, once (it used to redo this for every alias on every search).
    private func normalizedSeparators(_ aliases: [String]) -> [String] {
        aliases.map(normalizeAlias).sorted { $0.count > $1.count }
    }

    private func localizedAliases(
        _ resources: [LocalizedStringResource],
        exact exactAliases: [String] = []
    ) -> [String] {
        var seen = Set<String>()
        return (resources.map { String(localized: $0) } + resources.map(\.key) + exactAliases)
            .filter { alias in
                let normalizedAlias = normalizeAlias(alias)
                return normalizedAlias.isEmpty == false && seen.insert(normalizedAlias).inserted
            }
    }

    private func removingLeadingAlias(_ alias: String, from query: String) -> String? {
        guard let range = query.range(
            of: alias,
            options: [.anchored, .caseInsensitive, .diacriticInsensitive],
            locale: .autoupdatingCurrent
        ) else { return nil }

        let suffix = query[range.upperBound...]
        if let first = suffix.first,
           first.isWhitespace == false,
           let last = alias.last,
           requiresLatinSeparator(between: last, and: first) {
            return nil
        }
        return suffix.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What was typed, without "=", "what is", "calculate" and the like,
    /// keeping its letter case (megabits are "Mb", megabytes "MB").
    private func preparedUtilityQuery(from query: String) -> String {
        var prepared = ThunderstormCalcDates.collapsingWhitespace(calculationExpression(from: query))
            .trimmingCharacters(in: CharacterSet(charactersIn: "?"))

        while let stripped = conversationalPrefixes.lazy.compactMap({
            self.removingLeadingAlias($0, from: prepared)
        }).first {
            prepared = stripped
        }

        return prepared
    }

    private func normalizeQuery(_ query: String) -> String {
        ThunderstormStringUtilities.normalized(query)
            .lowercased()
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "π", with: "pi")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    private func calculationExpression(from query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("=") {
            return String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private func cleanedCalculationSubtitle(from query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("=") {
            return String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private func score(
        for answer: ThunderstormCalcAnswer,
        utilityIdentifier: String,
        usageStore: ThunderstormUsageStore
    ) -> Double {
        let boost = usageStore.boost(for: UsageKey.utility(utilityIdentifier))
        // A guess ("tokyo time") carries a lower score of its own.
        if let own = answer.baseScore { return own + boost }
        let baseScore: Double
        switch answer.label {
        case .currency:
            baseScore = 3_700
        case .conversion, .timeZone, .date, .timeLeft, .elapsed, .workdays, .unixTime, .colour:
            baseScore = 3_650
        case .incompatible:
            baseScore = 3_400
        default:
            baseScore = 3_500
        }

        return baseScore + boost
    }
}
