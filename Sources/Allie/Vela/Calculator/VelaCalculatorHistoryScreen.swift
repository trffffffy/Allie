import AllieKit
//
//  VelaCalculatorHistoryScreen.swift
//  Droppy
//
//  "Calculator History": every answer copied from the calculator, newest
//  first, each with the expression that made it. The search field filters
//  by either.
//
//  Keys: ↑ ↓ (⌃N ⌃P) move, ↵ copies the answer, ⇧⌘↵ copies the
//  expression, ⌘↵ takes the answer back to the search to keep calculating,
//  ⌃X deletes one, ⌃⇧X clears them all (asked first).
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class VelaCalculatorHistoryScreen: VelaScreen {
    static let screenID = "vela.calculatorHistory"

    @Published var selected: VelaCalculation?
    /// The entries the search field lets through, filtered once per change
    /// of the query or the history, never per render or per arrow key.
    @Published private(set) var items: [VelaCalculation] = []
    private var historyObserver: AnyCancellable?
    /// Whether an answer reads back in as a number (not a date, a time or
    /// "16:9"), remembered since checking it calculates.
    private var continuableAnswers: [String: Bool] = [:]

    init() {
        super.init(
            id: Self.screenID,
            title: String(localized: "Calculator History"),
            symbolName: "clock.arrow.circlepath",
            searchPlaceholder: String(localized: "Search calculations…")
        )
        // `$entries` delivers the new entries before they are stored and
        // before anything redraws, so the filtered list is never behind.
        historyObserver = VelaCalculatorHistory.shared.$entries
            .sink { [weak self] entries in self?.filter(entries) }
    }

    private func filter(_ entries: [VelaCalculation]) {
        let needle = VelaStringUtilities.normalized(query)
        guard !needle.isEmpty else {
            items = entries
            return
        }
        items = entries.filter { entry in
            VelaStringUtilities.normalized(entry.expression).contains(needle)
                || VelaStringUtilities.normalized(entry.answer).contains(needle)
        }
    }

    var current: VelaCalculation? {
        guard let selected, items.contains(selected) else { return items.first }
        return selected
    }

    override func queryDidChange(_ query: String) {
        filter(VelaCalculatorHistory.shared.entries)
        selected = items.first
    }

    private func continuesCalculating(_ answer: String) -> Bool {
        if let known = continuableAnswers[answer] { return known }
        let continues = VelaUtilityIntentEngine.shared.canContinueCalculating(with: answer)
        continuableAnswers[answer] = continues
        return continues
    }

    override func makeBody() -> AnyView {
        AnyView(VelaCalculatorHistoryView(screen: self, history: .shared))
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        var step = 0
        if VelaKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) { step = 1 }
        if VelaKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) { step = -1 }
        guard step != 0 else { return false }
        guard !items.isEmpty else { return true }
        let index = selected.flatMap { items.firstIndex(of: $0) } ?? 0
        selected = items[min(max(index + step, 0), items.count - 1)]
        return true
    }

    override var actionsTitle: String? { current?.answer }

    override var primaryAction: VelaMenuItem? {
        guard let entry = current else { return nil }
        return VelaMenuItem(
            id: "open",
            title: String(localized: "Copy Answer"),
            symbolName: "doc.on.doc",
            shortcut: ["↵"]
        ) {
            Self.copyAnswer(entry)
        }
    }

    override var actions: [VelaMenuItem] {
        guard let entry = current else { return [] }
        var items: [VelaMenuItem] = []
        if let primary = primaryAction { items.append(primary) }
        // Like the card's, it copies, says so and stays open.
        items.append(VelaMenuItem(
            id: "calculator.copyExpression",
            title: String(localized: "Copy Expression"),
            symbolName: "function",
            chord: VelaCalculatorFeature.copyExpressionChord
        ) {
            VelaCalculatorFeature.copy(entry.expression)
            VelaStatus.success(String(localized: "Expression copied"))
        })
        // Only for an answer the calculator reads back in: a date, a time
        // or "16:9" would land in the field and calculate nothing.
        if continuesCalculating(entry.answer) {
            items.append(VelaMenuItem(
                id: "calculator.keepCalculating",
                title: String(localized: "Keep Calculating"),
                symbolName: "arrow.turn.down.left",
                chord: VelaCalculatorFeature.keepCalculatingChord
            ) {
                let controller = VelaWindowController.shared
                controller.palette.clearStandalone()
                controller.palette.popAll()
                if controller.isVisible, let model = controller.rootSearchModel {
                    model.query = entry.answer
                } else {
                    controller.show(query: entry.answer)
                }
            })
        }
        items.append(VelaMenuItem(
            id: "calculator.deleteCalculation",
            title: String(localized: "Delete Calculation"),
            symbolName: "trash",
            startsSection: true,
            chord: VelaKeyChord("x", [.control]),
            isDestructive: true
        ) { [weak self] in
            self?.delete(entry)
        })
        items.append(VelaMenuItem(
            id: "calculator.clearHistory",
            title: String(localized: "Clear Calculator History…"),
            symbolName: "trash.slash",
            chord: VelaKeyChord("x", [.control, .shift]),
            isDestructive: true
        ) {
            Self.confirmClear()
        })
        return items
    }

    private func delete(_ entry: VelaCalculation) {
        let index = items.firstIndex(of: entry) ?? 0
        VelaCalculatorHistory.shared.remove(entry)
        // The observer has filtered the new entries by now.
        let remaining = items
        selected = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)]
        VelaStatus.success(String(localized: "Calculation deleted"))
    }

    static func copyAnswer(_ entry: VelaCalculation) {
        VelaCalculatorFeature.copy(entry.answer)
        if VelaUtilityIntentEngine.shared.canContinueCalculating(with: entry.answer) {
            VelaCalculatorSession.noteCopied(entry.answer)
        }
        VelaWindowController.shared.close()
    }

    /// Clearing everything asks first, in the glass dialog.
    static func confirmClear() {
        guard !VelaCalculatorHistory.shared.entries.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Clear calculator history?")
        alert.informativeText = String(localized: "Every saved calculation is removed.")
        alert.droppySymbol = "trash"
        alert.addButton(withTitle: String(localized: "Clear")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        DroppyNativeAlert.present(alert, for: NSApp.keyWindow) { response in
            guard response == .alertFirstButtonReturn else { return }
            VelaCalculatorHistory.shared.clear()
            VelaStatus.success(String(localized: "Calculator history cleared"))
        }
    }
}

private struct VelaCalculatorHistoryView: View {
    @ObservedObject var screen: VelaCalculatorHistoryScreen
    @ObservedObject var history: VelaCalculatorHistory

    private typealias Style = VelaStyle

    var body: some View {
        let items = screen.items
        let current = screen.current
        if items.isEmpty {
            VelaEmptyResults(
                text: history.entries.isEmpty
                    ? String(localized: "No calculations yet. Copy an answer to keep it here.")
                    : String(localized: "No calculations match."),
                symbolName: "clock.arrow.circlepath"
            )
            .padding(.bottom, Style.Metric.footerHeight)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items, id: \.self) { entry in
                            VelaCalculatorHistoryRow(entry: entry, isSelected: entry == current)
                                .equatable()
                                .id(entry)
                                .onTapGesture(count: 2) { VelaCalculatorHistoryScreen.copyAnswer(entry) }
                                // Selects on the first mouse-up, not after the
                                // double-click interval.
                                .simultaneousGesture(TapGesture().onEnded { screen.selected = entry })
                        }
                    }
                    .padding(.horizontal, Style.Gap.standard)
                    .padding(.top, Style.Gap.tight)
                    .padding(.bottom, Style.Metric.footerHeight + Style.Gap.standard)
                }
                .scrollIndicators(.hidden)
                .onChange(of: screen.selected) { _, entry in
                    guard let entry else { return }
                    proxy.scrollTo(entry)
                }
            }
        }
    }
}

/// Equatable, so a selection step redraws the two rows it moves between.
private struct VelaCalculatorHistoryRow: View, Equatable {
    let entry: VelaCalculation
    let isSelected: Bool

    @State private var hovered = false

    private typealias Style = VelaStyle

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entry == rhs.entry && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        HStack(spacing: Style.Gap.relaxed) {
            Image(systemName: "equal")
                .font(.system(size: Style.scaled(13), weight: .semibold))
                .foregroundStyle(Style.Ink.secondary)
                .frame(width: Style.Metric.listIcon * 0.8, height: Style.Metric.listIcon * 0.8)

            Text(verbatim: entry.answer)
                .font(Style.Fonts.listTitle)
                .foregroundStyle(Style.Ink.primary)
                .lineLimit(1)
                .layoutPriority(1)

            Text(verbatim: entry.expression)
                .font(Style.Fonts.listTitle)
                .foregroundStyle(Style.Ink.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: Style.Gap.standard)

            Text(verbatim: entry.date.formatted(.relative(presentation: .named)))
                .font(Style.Fonts.listAccessory)
                .foregroundStyle(Style.Ink.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, Style.Gap.standard)
        .padding(.vertical, Style.Gap.snug)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: VelaLayout.resultsRowHeight)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                .fill(isSelected ? Style.Ink.selectedRow : (hovered ? Style.Ink.hoveredRow : Color.clear))
        )
        .contentShape(Rectangle())
        .velaArmedHover($hovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
