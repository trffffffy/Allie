import DroppyKit
//
//  ThunderstormCalculatorFeature.swift
//  Droppy
//
//  What the calculator adds to the launcher, registered once from
//  `ThunderstormBootstrap`:
//
//  - the "Calculator History" screen, by id, so a hotkey or a deeplink can
//    open it;
//  - ⌘K on an answer card: Keep Calculating (⌘↵) puts the answer in the
//    search field, Copy Expression (⇧⌘↵) copies what was typed, and
//    Calculator History; on a colour card, every notation to copy.
//
//  And keeping on calculating: an operator typed first, right after an
//  answer was copied, carries on from that answer
//  (`ThunderstormCalculatorSession`).
//

import AppKit
import Foundation

@MainActor
enum ThunderstormCalculatorFeature {
    static func register() {
        ThunderstormScreens.register(id: ThunderstormCalculatorHistoryScreen.screenID) {
            ThunderstormCalculatorHistoryScreen()
        }
        ThunderstormRowActions.register(id: "calculator.card", placement: .primary) { result, model in
            Self.cardItems(for: result, model: model)
        }
    }

    static let keepCalculatingChord = ThunderstormKeyChord(.returnKey, [.command])
    static let copyExpressionChord = ThunderstormKeyChord(.returnKey, [.command, .shift])

    private static func cardItems(for result: ThunderstormSearchResult, model: ThunderstormSearchModel) -> [ThunderstormMenuItem] {
        guard result.kind == .utility, let label = ThunderstormCalcLabel(utilityIdentifier: result.utilityIdentifier) else {
            return []
        }
        if label == .colour {
            // The notations come from what was typed when it is this card's
            // colour, so "Copy as oklch()" does not go through the card's
            // rounded 8-bit title first.
            let shown = result.utilityCopyText.flatMap(ThunderstormColorValue.init(parsing:))
            let typed = ThunderstormColorValue(parsing: Self.expression(from: model.query))
            guard let color = typed.flatMap({ $0.hex == shown?.hex ? $0 : nil }) ?? shown else { return [] }
            return ThunderstormColors.copyItems(for: color)
        }
        var items: [ThunderstormMenuItem] = []
        if label.continuesCalculation, let answer = result.utilityCopyText {
            items.append(ThunderstormMenuItem(
                id: "calculator.keepCalculating",
                title: String(localized: "Keep Calculating"),
                symbolName: "arrow.turn.down.left",
                startsSection: true,
                chord: keepCalculatingChord
            ) { [weak model] in
                guard let model else { return }
                ThunderstormCalculatorHistory.shared.record(expression: model.query, answer: answer)
                model.query = answer
            })
        }
        let expression = Self.expression(from: model.query)
        if result.utilityCopyText != nil, !expression.isEmpty {
            items.append(ThunderstormMenuItem(
                id: "calculator.copyExpression",
                title: String(localized: "Copy Expression"),
                symbolName: "function",
                startsSection: items.isEmpty,
                chord: copyExpressionChord
            ) {
                Self.copy(expression)
                ThunderstormStatus.success(String(localized: "Expression copied"))
            })
        }
        items.append(ThunderstormMenuItem(
            id: "calculator.history",
            title: String(localized: "Calculator History"),
            symbolName: "clock.arrow.circlepath",
            startsSection: items.isEmpty
        ) {
            ThunderstormWindowController.shared.push(ThunderstormCalculatorHistoryScreen())
        })
        return items
    }

    /// What was typed, without a leading "=".
    static func expression(from query: String) -> String {
        var text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("=") { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
        return text
    }

    static func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        HapticFeedback.copy()
    }
}

/// The last answer copied, for a moment, so an operator typed first in
/// the next search carries on from it ("+ 5" after copying 12 is 12 + 5).
@MainActor
enum ThunderstormCalculatorSession {
    /// How long a copied answer waits for an operator.
    private static let window: TimeInterval = 120
    private static var lastAnswer: (text: String, at: Date)?
    /// No "/": typed first, it starts a path ("/Users"), and the launcher
    /// opens the path browser for it. "÷" divides instead.
    private static let operators: Set<Character> = ["+", "-", "*", "^", "×", "÷", "−"]

    static func noteCopied(_ answer: String) {
        lastAnswer = (answer, Date())
    }

    /// The query to show instead of `query`: the copied answer followed by
    /// the operator just typed into an empty field, or nil.
    static func carryOver(query: String, previousQuery: String) -> String? {
        guard previousQuery.isEmpty, query.count == 1, let typed = query.first, operators.contains(typed),
              let lastAnswer else { return nil }
        self.lastAnswer = nil
        guard Date().timeIntervalSince(lastAnswer.at) < window else { return nil }
        return lastAnswer.text + " " + String(typed) + " "
    }
}
