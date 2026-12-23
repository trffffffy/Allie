import DroppyKit
//
//  ThunderstormQuickAdd.swift
//  Droppy
//
//  "todo buy milk" adds a task without opening To Do: the row reads
//  Add "buy milk" to To Do, and Return files it.
//

import Foundation

@MainActor
final class ThunderstormQuickAddProvider: ThunderstormLibraryProvider {
    static let shared = ThunderstormQuickAddProvider()
    let commandPrefix = "quickadd"

    private static let taskWords: Set<String> = ["todo", "task", "remind", "add"]

    var commandDescriptors: [ThunderstormCommandDescriptor] { [] }

    func queryResults(for query: String) -> [ThunderstormSearchResult] {
        guard isToDoActive,
              let split = ThunderstormLibraryScoring.splitArgument(query),
              Self.taskWords.contains(split.head.lowercased()) else { return [] }
        let encoded = split.rest.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? split.rest
        return [
            .libraryCommand(
                id: "quickadd:todo|\(encoded)",
                title: String(localized: "Add \u{201C}\(split.rest)\u{201D} to To Do"),
                subtitle: "To Do",
                symbolName: "checklist",
                score: 2700
            )
        ]
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        let parts = payload(of: commandID).split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0] == "todo" else { return nil }
        let title = parts[1].removingPercentEncoding ?? parts[1]
        return {
            ToDoManager.shared.addItem(title: title, priority: .normal)
            HapticFeedback.copy()
        }
    }

    private var isToDoActive: Bool {
        !ExtensionType.todo.isRemoved
            && UserDefaults.standard.preference(AppPreferenceKey.todoInstalled, default: PreferenceDefault.todoInstalled)
            && UserDefaults.standard.preference(AppPreferenceKey.todoEnabled, default: PreferenceDefault.todoEnabled)
    }
}
