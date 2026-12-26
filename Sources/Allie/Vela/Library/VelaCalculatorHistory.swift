import AllieKit
//
//  VelaCalculatorHistory.swift
//  Droppy
//
//  The answers copied from Vela's calculator, most recent first.
//  "Calculator History" opens them as a screen of their own
//  (`VelaCalculatorHistoryScreen`); typing "=" lists them inline.
//

import AppKit
import Combine
import Foundation

struct VelaCalculation: Codable, Hashable {
    var expression: String
    var answer: String
    var date: Date
}

@MainActor
final class VelaCalculatorHistory: ObservableObject, VelaLibraryProvider {
    static let shared = VelaCalculatorHistory()
    let commandPrefix = "calc"

    /// Opens the Calculator History screen.
    static let historyCommandID = "calc:history"

    private static let limit = 100
    private let file = VelaJSONFile<[VelaCalculation]>(name: "calculator-history.json")
    @Published private(set) var entries: [VelaCalculation]

    private init() {
        entries = file.load() ?? []
    }

    var commandDescriptors: [VelaCommandDescriptor] {
        [VelaCommandDescriptor(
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
        if VelaUtilityIntentEngine.shared.canContinueCalculating(with: answer) {
            VelaCalculatorSession.noteCopied(answer)
        }
        // A colour is not a calculation.
        guard VelaColorValue(parsing: trimmed) == nil else { return }
        entries.removeAll { $0.expression == trimmed && $0.answer == answer }
        entries.insert(VelaCalculation(expression: trimmed, answer: answer, date: Date()), at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        file.save(entries)
    }

    func remove(_ calculation: VelaCalculation) {
        entries.removeAll { $0 == calculation }
        file.save(entries)
    }

    func clear() {
        entries = []
        file.save(entries)
    }

    func replace(with entries: [VelaCalculation]) {
        self.entries = Array(entries.prefix(Self.limit))
        file.save(self.entries)
    }

    func queryResults(for query: String) -> [VelaSearchResult] {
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
            return { VelaWindowController.shared.toggleStandaloneScreen(id: VelaCalculatorHistoryScreen.screenID) }
        }
        let parts = payload(of: commandID).split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let answer = parts[1].removingPercentEncoding ?? parts[1]
        return {
            VelaCalculatorFeature.copy(answer)
            VelaCalculatorSession.noteCopied(answer)
        }
    }
}

extension VelaCalculatorHistory: VelaPanelCommandProviding {
    /// From inside the launcher the screen slides in instead of the panel
    /// closing and coming back.
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        guard commandID == Self.historyCommandID else { return nil }
        return { VelaWindowController.shared.push(VelaCalculatorHistoryScreen()) }
    }
}
