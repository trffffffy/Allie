import DroppyKit
import Foundation

/// Which row Thunderstorm highlights after a wave of results lands.
///
/// Thunderstorm's search is progressive on purpose: in-memory catalogs
/// (commands, integrations, apps) paint first, the RAM path index lands next,
/// utility intents and Spotlight fill in last. Every stage replaces the whole
/// list, re-sorted by score, so a later wave can insert better matches *above*
/// whatever was showing.
///
/// The old rule was "keep the current selection if its id is still in the
/// list". Because the first wave always produced a selection, and because the
/// early rows survive into later waves, the highlight stayed pinned to a row
/// that had since been out-ranked: typing "weeklies" selected `Open Droppy
/// Cloud` from stage one and kept it there while two exactly-named `Weeklies`
/// folders arrived above it, so Return ran the wrong thing.
///
/// The rule here re-evaluates on every wave instead, with one hard exception:
/// once the user has explicitly moved the highlight for the current query
/// (arrow keys, or clicking a row), incoming results must never pull it away
/// from his pick. Yanking a selection out from under someone at the moment he
/// commits is a worse bug than the one this policy fixes.
///
/// Pure and dependency free so it can be compiled and run as a behavioural
/// oracle: see `scripts/tests/ThunderstormSelectionPolicyTests.swift`.
enum ThunderstormSelectionPolicy {
    /// Who last moved the highlight for the query that is currently typed.
    enum SelectionOwner: Equatable {
        /// Nobody has touched it since the query changed, so the selection
        /// follows the ranking and every new wave re-evaluates it.
        case ranking
        /// The user moved it himself. His pick is held for as long as it exists.
        case user
    }

    /// - Parameters:
    ///   - candidateIDs: the visible rows, already merged and sorted best first.
    ///   - currentSelectionID: what is highlighted right now, if anything.
    ///   - owner: who last moved the highlight for the current query.
    /// - Returns: the id to highlight, or nil when there is nothing to select.
    static func selection(
        candidateIDs: [String],
        currentSelectionID: String?,
        owner: SelectionOwner
    ) -> String? {
        guard let bestID = candidateIDs.first else { return nil }

        guard owner == .user else {
            // Nobody claimed the highlight: it belongs to the ranking, and the
            // ranking just changed. Follow it.
            return bestID
        }

        if let currentSelectionID, candidateIDs.contains(currentSelectionID) {
            return currentSelectionID
        }

        // His pick fell out of the list entirely (the query moved on, or the
        // row disappeared). There is nothing left to protect, so fall back to
        // the best match rather than leaving nothing highlighted.
        return bestID
    }
}
