import DroppyKit
import Foundation

struct ThunderstormIndexedItem: Hashable, Sendable {
    let path: String
    let title: String
    let kind: ThunderstormResultKind
    let normalizedTitle: String
    let normalizedStem: String
    let normalizedPath: String
    /// Normalized user-defined aliases (see `ThunderstormEntryStore`). Empty
    /// for every non-app source; only the app index merges aliases in. Scored
    /// alongside the title so typing an alias finds the app exactly as typing
    /// its real name does.
    ///
    /// `var` with a default so every existing construction site keeps compiling
    /// while the app index's alias merge can pass explicit values.
    var normalizedAliases: [String] = []
    /// The app's entry id (`ThunderstormEntryID`), set by the app index,
    /// which read the bundle. Nil from every other source.
    var entryID: String? = nil
    /// The bundle identifier, matched only when typed literally.
    var bundleIdentifier: String? = nil
    /// Normalized names that count like the title: the name in the Mac's
    /// language and in English, the bundle's own name, former names and
    /// Latin spellings (`ThunderstormAppNames`).
    var alternativeNames: [String] = []
    /// Normalized names in other languages, matched at a lower weight.
    var foreignNames: [String] = []
    /// Folded initials of the title's words and CamelCase humps
    /// (`ThunderstormFuzzyMatch.boundaryInitials`).
    var initials: String = ""
}
