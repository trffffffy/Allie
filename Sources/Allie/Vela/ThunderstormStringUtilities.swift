import DroppyKit
import Foundation

enum ThunderstormStringUtilities {
    static func normalized(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func containsWordPrefix(_ value: String, query: String) -> Bool {
        value
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .contains { $0.hasPrefix(query) }
    }

    /// Whether `query` spells the first letters of `value`'s words, the way a
    /// launcher finds "Visual Studio Code" from "vsc" or "Google Chrome" from
    /// "gc". Two letters at least, one word of the query only, and the value
    /// needs two words: a single word's initial is just its prefix.
    static func initialsMatch(_ value: String, query: String) -> Bool {
        guard query.count >= 2,
              query.allSatisfy({ $0.isLetter || $0.isNumber }) else { return false }
        let words = value.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard words.count >= 2 else { return false }
        let initials = String(words.compactMap(\.first))
        return initials.hasPrefix(query)
    }

    static func compactPath(_ url: URL) -> String {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        let standardized = url.standardizedFileURL.path
        if standardized == homePath {
            return "~"
        }
        if standardized.hasPrefix(homePath + "/") {
            return "~" + String(standardized.dropFirst(homePath.count))
        }
        return standardized
    }
}
