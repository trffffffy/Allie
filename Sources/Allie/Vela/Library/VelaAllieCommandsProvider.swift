import Combine
import DroppyKit
import Foundation

/// Makes Allie's own launcher catalog searchable from Vela. Allie owns the
/// commands and their behavior; Vela only supplies the search surface.
@MainActor
final class ThunderstormAllieCommandsProvider: ThunderstormLibraryProvider {
    static let shared = ThunderstormAllieCommandsProvider()

    let commandPrefix = "allie"

    private let launcher = AllieLauncherService(dropletID: "vela", granted: [.launcher])
    private var catalogObserver: AnyCancellable?

    private init() {
        catalogObserver = launcher.catalogDidChange.sink {
            Task { @MainActor in ThunderstormLibrary.notifyChanged() }
        }
    }

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        launcher.catalog.compactMap { item in
            guard item.actions.first != nil else { return nil }
            return ThunderstormCommandDescriptor(
                id: commandID(for: item),
                title: item.title,
                subtitle: item.subtitle ?? item.section,
                detail: item.section,
                symbolName: "sparkles",
                keywords: item.keywords + [item.section],
                rankingBias: 38
            )
        }
    }

    func queryResults(for query: String) -> [ThunderstormSearchResult] {
        launcher.catalog.compactMap { item in
            guard item.actions.first != nil else { return nil }
            let keywords = item.keywords + [item.section]
            let score = ThunderstormLibraryScoring.score(title: item.title, keywords: keywords, query: query)
            guard score > 0 else { return nil }
            return .libraryCommand(
                id: commandID(for: item),
                title: item.title,
                subtitle: item.subtitle ?? item.section,
                detail: item.section,
                symbolName: "sparkles",
                score: score
            )
        }
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        guard owns(commandID),
              let item = launcher.catalog.first(where: { Self.commandID(for: $0) == commandID }),
              let action = item.actions.first else { return nil }

        return { [weak self] in
            _ = self?.launcher.perform(itemID: item.id, actionID: action.id, query: "")
        }
    }

    private static func commandID(for item: DropletLauncherItem) -> String {
        "allie:" + item.id
    }

    private func commandID(for item: DropletLauncherItem) -> String {
        Self.commandID(for: item)
    }
}
