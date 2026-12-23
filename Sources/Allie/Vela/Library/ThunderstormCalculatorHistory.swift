import DroppyKit
//
//  ThunderstormCalculatorHistory.swift
//  Droppy
//
//  The answers copied from Thunderstorm's calculator, most recent first.
//  "Calculator History" opens them as a screen of their own
//  (`ThunderstormCalculatorHistoryScreen`); typing "=" lists them inline.
//

import AppKit
import Combine
import Foundation

struct ThunderstormCalculation: Codable, Hashable {
    var expression: String
    var answer: String
    var date: Date
}

@MainActor
final class ThunderstormCalculatorHistory: ObservableObject, ThunderstormLibraryProvider {
    static let shared = ThunderstormCalculatorHistory()
    let commandPrefix = "calc"

    /// Opens the Calculator History screen.
    static let historyCommandID = "calc:history"

    private static let limit = 100
    private let file = ThunderstormJSONFile<[ThunderstormCalculation]>(name: "calculator-history.json")
    @Published private(set) var entries: [ThunderstormCalculation]

    private init() {
        entries = file.load() ?? []
    }

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        [ThunderstormCommandDescriptor(
            id: Self.historyCommandID,
            title: String(localized: "Calculator History"),
            subtitle: String(localized: "Calculator"),
            detail: String(localized: "Every answer you copied, newest first."),
            symbolName: "clock.arrow.circlepath",
            keywords: ["calculator", "history", "calculations", "answers", "calc history", "results"],
            rankingBias: 30
        )]
    }

    func record(expression: String, answer: String) {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { return }
        // An answer that can be calculated on again carries on when an
        // operator is typed first next time (L9).
        if ThunderstormUtilityIntentEngine.shared.canContinueCalculating(with: answer) {
            ThunderstormCalculatorSession.noteCopied(answer)
        }
        // A colour is not a calculation.
        guard ThunderstormColorValue(parsing: trimmed) == nil else { return }
        entries.removeAll { $0.expression == trimmed && $0.answer == answer }
        entries.insert(ThunderstormCalculation(expression: trimmed, answer: answer, date: Date()), at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        file.save(entries)
    }

    func remove(_ calculation: ThunderstormCalculation) {
        entries.removeAll { $0 == calculation }
        file.save(entries)
    }

    func clear() {
        entries = []
        file.save(entries)
    }

    func replace(with entries: [ThunderstormCalculation]) {
        self.entries = Array(entries.prefix(Self.limit))
        file.save(self.entries)
    }

    func queryResults(for query: String) -> [ThunderstormSearchResult] {
        guard query.trimmingCharacters(in: .whitespaces) == "=" else { return [] }
        return entries.prefix(20).enumerated().map { index, entry in
            let encoded = entry.answer.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? entry.answer
            return .libraryCommand(
                id: "calc:\(index)|\(encoded)",
                title: entry.answer,
                subtitle: entry.expression,
                symbolName: "clock.arrow.circlepath",
                score: 2000 - Double(index)
            )
        }
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        if commandID == Self.historyCommandID {
            return { ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormCalculatorHistoryScreen.screenID) }
        }
        let parts = payload(of: commandID).split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let answer = parts[1].removingPercentEncoding ?? parts[1]
        return {
            ThunderstormCalculatorFeature.copy(answer)
            ThunderstormCalculatorSession.noteCopied(answer)
        }
    }
}

extension ThunderstormCalculatorHistory: ThunderstormPanelCommandProviding {
    /// From inside the launcher the screen slides in instead of the panel
    /// closing and coming back.
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        guard commandID == Self.historyCommandID else { return nil }
        return { ThunderstormWindowController.shared.push(ThunderstormCalculatorHistoryScreen()) }
    }
}
