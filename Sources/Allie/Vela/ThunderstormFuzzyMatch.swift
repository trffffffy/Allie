import DroppyKit
//
//  ThunderstormFuzzyMatch.swift
//  Droppy
//
//  The loose ways a query can still mean an app or a command when no part of
//  its name starts with or contains what was typed:
//
//  - Initials at word boundaries and inside CamelCase ("vsc" for Visual
//    Studio Code, "gb" for GarageBand). These are deliberate and match
//    strongly, in the word-prefix tier.
//  - One typo in a query of four letters or more ("safri", "termnal").
//  - The query's letters in order anywhere in the name, starting at a word
//    ("sfr" for Safari). The weakest match there is.
//
//  The scorers use the last two only when nothing better matched, and at a
//  weight below every prefix tier, so a fuzzy hit can never outrank a prefix
//  hit. Pure functions over normalized (case- and diacritic-folded) text.
//

import Foundation

enum ThunderstormFuzzyMatch {
    /// The shortest query a typo is forgiven in.
    static let minimumTypoQueryLength = 4

    // MARK: - Initials

    /// The first letter of every word and of every CamelCase hump in the
    /// title as written, folded: "GarageBand" is "gb", "Visual Studio Code"
    /// is "vsc", "XMLParser" is "xp", "Office365" is "o3".
    static func boundaryInitials(_ title: String) -> String {
        let characters = Array(title)
        var initials = ""
        var previous: Character?
        for (index, character) in characters.enumerated() {
            guard character.isLetter || character.isNumber else {
                previous = nil
                continue
            }
            let startsWord: Bool
            if let previous {
                let next: Character? = index + 1 < characters.count ? characters[index + 1] : nil
                if previous.isLowercase && character.isUppercase {
                    startsWord = true
                } else if previous.isUppercase && character.isUppercase, let next, next.isLowercase {
                    // The P of "XMLParser".
                    startsWord = true
                } else if previous.isLetter != character.isLetter {
                    // A run of digits starts or ends a word: "Office365".
                    startsWord = character.isNumber
                } else {
                    startsWord = false
                }
            } else {
                startsWord = true
            }
            if startsWord { initials.append(character) }
            previous = character
        }
        return ThunderstormStringUtilities.normalized(initials)
    }

    /// Two letters at least, a name of two words or humps at least, and the
    /// query spells their initials from the start.
    static func initialsMatch(initials: String, query: String) -> Bool {
        guard query.count >= 2, initials.count >= 2,
              query.allSatisfy({ $0.isLetter || $0.isNumber }) else { return false }
        return initials.hasPrefix(query)
    }

    // MARK: - Prepared forms

    /// A value's forms the loose matchers read, made once where the value
    /// is kept (a command's title in the catalog's cache) rather than on
    /// every keystroke for every command: its words as characters, all of
    /// them run together, and the whole value as characters.
    struct PreparedValue: Sendable {
        /// What a typo is looked for in: each word, then, for a value of
        /// more than one word, the words run together.
        let typoCandidates: [[Character]]
        /// What scattered letters are looked for in.
        let characters: [Character]

        init(_ value: String) {
            let words = value.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            var candidates: [[Character]] = words.map { Array($0) }
            if words.count > 1 {
                candidates.append(Array(value.filter { $0.isLetter || $0.isNumber }))
            }
            typoCandidates = candidates
            characters = Array(value)
        }
    }

    /// A query's forms, made once per search.
    struct PreparedQuery: Sendable {
        let characters: [Character]
        /// The letters and digits, for scattered letters (spaces ignored).
        let scatteredNeedle: [Character]

        init(_ query: String) {
            characters = Array(query)
            scatteredNeedle = Array(query.filter { $0.isLetter || $0.isNumber })
        }
    }

    /// The rows the typo check works in, kept across the candidates of one
    /// search instead of three new arrays per comparison.
    final class TypoScratch {
        fileprivate var rowA: [Int] = []
        fileprivate var rowB: [Int] = []
        fileprivate var rowC: [Int] = []

        init() {}

        fileprivate func reserve(_ count: Int) {
            guard rowA.count < count else { return }
            rowA = [Int](repeating: 0, count: count)
            rowB = [Int](repeating: 0, count: count)
            rowC = [Int](repeating: 0, count: count)
        }
    }

    // MARK: - Scattered letters

    /// The query's letters in order inside `value`, the first of them at the
    /// start of a word. Three letters at least: two scattered letters are in
    /// half of every list. Spaces in the query are ignored.
    static func isScatteredMatch(_ value: String, query: String) -> Bool {
        isScatteredMatch(PreparedValue(value), query: PreparedQuery(query))
    }

    static func isScatteredMatch(_ value: PreparedValue, query: PreparedQuery) -> Bool {
        let needle = query.scatteredNeedle
        guard needle.count >= 3 else { return false }
        let haystack = value.characters
        guard haystack.count >= needle.count else { return false }

        var start: Int?
        for (index, character) in haystack.enumerated() where character == needle[0] {
            let atWordStart = index == 0 || !(haystack[index - 1].isLetter || haystack[index - 1].isNumber)
            if atWordStart {
                start = index
                break
            }
        }
        guard let start else { return false }

        var position = start + 1
        for character in needle.dropFirst() {
            while position < haystack.count, haystack[position] != character {
                position += 1
            }
            guard position < haystack.count else { return false }
            position += 1
        }
        return true
    }

    // MARK: - One typo

    /// One letter wrong, missing, extra or swapped with its neighbour, against
    /// a word of `value` or the start of one. A query of six letters or more
    /// may have its typo in the first letter; a shorter one has to start
    /// right, or "test" would find every "best".
    static func isOneTypoMatch(_ value: String, query: String) -> Bool {
        isOneTypoMatch(PreparedValue(value), query: PreparedQuery(query), scratch: TypoScratch())
    }

    static func isOneTypoMatch(_ value: PreparedValue, query: PreparedQuery, scratch: TypoScratch) -> Bool {
        let needle = query.characters
        guard needle.count >= minimumTypoQueryLength, needle.count <= 40 else { return false }

        for word in value.typoCandidates where word.count >= 3 {
            if needle.count < 6, word.first != needle.first {
                // A swap of the first two letters is still a typo of the start.
                guard word.count >= 2, needle.count >= 2,
                      word[0] == needle[1], word[1] == needle[0] else { continue }
            }
            let lower = max(1, needle.count - 1)
            let upper = min(word.count, needle.count + 1)
            guard lower <= upper else { continue }
            for length in lower...upper where distanceIsAtMostOne(needle, word[0..<length], scratch: scratch) {
                return true
            }
        }
        return false
    }

    /// Optimal string alignment distance <= 1, with an early way out. Reads
    /// `rhs` in place and works in `scratch`'s rows, rotating them, so a
    /// comparison allocates nothing.
    private static func distanceIsAtMostOne(
        _ lhs: [Character],
        _ rhs: ArraySlice<Character>,
        scratch: TypoScratch
    ) -> Bool {
        let rightCount = rhs.count
        guard abs(lhs.count - rightCount) <= 1 else { return false }
        if lhs.elementsEqual(rhs) { return true }
        let rows = lhs.count + 1
        let columns = rightCount + 1
        let base = rhs.startIndex

        scratch.reserve(columns)
        // Taken out of the scratch while in use, so writing them never
        // copies a buffer the scratch still shares.
        var previousPrevious = scratch.rowA
        var previous = scratch.rowB
        var current = scratch.rowC
        scratch.rowA = []
        scratch.rowB = []
        scratch.rowC = []
        defer {
            scratch.rowA = previousPrevious
            scratch.rowB = previous
            scratch.rowC = current
        }

        for j in 0..<columns { previous[j] = j }
        for i in 1..<rows {
            current[0] = i
            var rowMinimum = current[0]
            for j in 1..<columns {
                let right = rhs[base + j - 1]
                let cost = lhs[i - 1] == right ? 0 : 1
                var value = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                if i > 1, j > 1, lhs[i - 1] == rhs[base + j - 2], lhs[i - 2] == right {
                    value = min(value, previousPrevious[j - 2] + 1)
                }
                current[j] = value
                rowMinimum = min(rowMinimum, value)
            }
            if rowMinimum > 1 { return false }
            // previousPrevious <- previous <- current, the oldest row reused.
            swap(&previousPrevious, &previous)
            swap(&previous, &current)
        }
        return previous[columns - 1] <= 1
    }
}
