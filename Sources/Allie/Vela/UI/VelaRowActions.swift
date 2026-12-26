import AllieKit
//
//  VelaRowActions.swift
//  Droppy
//
//  ⌘K actions a feature adds to launcher rows without editing the model's
//  menu builder (`VelaSearchModel.actionMenuItems(for:)`). Each
//  contributor says where its rows go, and may withdraw standard actions
//  that do not fit a row, such as the file actions on an app bundle.
//

import Foundation

/// Where a contributor's actions sit in a row's ⌘K menu.
enum VelaRowActionPlacement: Int, CaseIterable, Sendable {
    /// Right after Open, Browse, Show in Finder and the other ways to open
    /// or look at the row.
    case primary
    /// After the entry's own settings (favourite, alias, hide, ranking):
    /// hotkey, deeplink and the like.
    case entry
    /// After the standard secondary actions, before the destructive section.
    case secondary
    /// Last, after Move to Trash and Quit.
    case destructive
}

@MainActor
enum VelaRowActions {
    typealias Contributor = @MainActor (VelaSearchResult, VelaSearchModel) -> [VelaMenuItem]
    typealias Suppressor = @MainActor (VelaSearchResult) -> Set<String>

    private struct Registration {
        let id: String
        let placement: VelaRowActionPlacement
        let make: Contributor
    }

    private static var contributors: [Registration] = []
    private static var suppressors: [(id: String, suppress: Suppressor)] = []

    /// Adds actions to rows. Registering the same id again replaces it, so
    /// a bootstrap that runs twice adds nothing twice. A contributor returns
    /// no items for rows it does not serve; the first item it returns should
    /// set `startsSection` when it opens a new group.
    static func register(
        id: String,
        placement: VelaRowActionPlacement,
        _ make: @escaping Contributor
    ) {
        contributors.removeAll { $0.id == id }
        contributors.append(Registration(id: id, placement: placement, make: make))
    }

    /// Withdraws actions by their menu item id from rows they do not fit.
    static func registerSuppression(id: String, _ suppress: @escaping Suppressor) {
        suppressors.removeAll { $0.id == id }
        suppressors.append((id: id, suppress: suppress))
    }

    /// Every contributed action for `result` at `placement`, in registration
    /// order.
    static func items(
        at placement: VelaRowActionPlacement,
        for result: VelaSearchResult,
        model: VelaSearchModel
    ) -> [VelaMenuItem] {
        contributors
            .filter { $0.placement == placement }
            .flatMap { $0.make(result, model) }
    }

    /// The menu item ids no row of this kind should offer.
    static func suppressedIDs(for result: VelaSearchResult) -> Set<String> {
        suppressors.reduce(into: Set<String>()) { $0.formUnion($1.suppress(result)) }
    }
}
