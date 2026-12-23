import DroppyKit
//
//  ThunderstormTextDiff.swift
//  Droppy
//
//  What changed between a selection and an action's result, word by word,
//  for the preview panel: kept words as they are, new words marked, and
//  words that went struck through. Words, the spaces between them and each
//  punctuation mark are compared on their own, so a fixed comma marks the
//  comma and not the whole sentence.
//
//  A long text that was rewritten through and through is not compared: the
//  marks would cover everything and say nothing.
//

import AppKit

enum ThunderstormTextDiff {
    struct Segment: Equatable, Sendable {
        enum Kind: Sendable {
            case kept
            case added
            case removed
        }

        let kind: Kind
        let text: String
    }

    /// Past this many pieces on either side the texts are not compared.
    static let pieceLimit = 1_200

    /// The segments that turn `old` into `new`, or nil when the texts are
    /// too long to compare.
    static func segments(from old: String, to new: String) -> [Segment]? {
        let oldPieces = pieces(of: old)
        let newPieces = pieces(of: new)
        guard oldPieces.count <= pieceLimit, newPieces.count <= pieceLimit else { return nil }

        let difference = newPieces.difference(from: oldPieces)
        var removed = Set<Int>()
        var added = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }

        var segments: [Segment] = []
        func emit(_ kind: Segment.Kind, _ text: String) {
            if let last = segments.last, last.kind == kind {
                segments[segments.count - 1] = Segment(kind: kind, text: last.text + text)
            } else {
                segments.append(Segment(kind: kind, text: text))
            }
        }

        var oldIndex = 0
        var newIndex = 0
        while oldIndex < oldPieces.count || newIndex < newPieces.count {
            if oldIndex < oldPieces.count, removed.contains(oldIndex) {
                emit(.removed, oldPieces[oldIndex])
                oldIndex += 1
            } else if newIndex < newPieces.count, added.contains(newIndex) {
                emit(.added, newPieces[newIndex])
                newIndex += 1
            } else if oldIndex < oldPieces.count, newIndex < newPieces.count {
                emit(.kept, newPieces[newIndex])
                oldIndex += 1
                newIndex += 1
            } else {
                // Unreachable for a well-formed difference; never loops.
                break
            }
        }
        return segments
    }

    /// Whether any segment changed something a reader would see.
    static func hasVisibleChanges(_ segments: [Segment]) -> Bool {
        segments.contains { $0.kind != .kept && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Words (letters, digits and the marks inside a word, such as "don't"),
    /// runs of white space, and every other character on its own.
    static func pieces(of text: String) -> [String] {
        var pieces: [String] = []
        var current = ""
        var currentIsWord = false
        var currentIsSpace = false

        func flush() {
            if !current.isEmpty { pieces.append(current) }
            current = ""
            currentIsWord = false
            currentIsSpace = false
        }

        for character in text {
            let isWord = character.isLetter || character.isNumber
                || ((character == "'" || character == "’") && currentIsWord)
            let isSpace = character.isWhitespace
            if isWord {
                if !currentIsWord { flush() }
                current.append(character)
                currentIsWord = true
            } else if isSpace {
                if !currentIsSpace { flush() }
                current.append(character)
                currentIsSpace = true
            } else {
                flush()
                pieces.append(String(character))
            }
        }
        flush()
        return pieces
    }

    /// The segments as the panel draws them: added words on a green wash,
    /// removed ones struck through in red.
    @MainActor
    static func attributed(_ segments: [Segment], font: NSFont) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let paragraph = ThunderstormQuickActionTextStyle.paragraph
        for segment in segments {
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .paragraphStyle: paragraph,
                .foregroundColor: NSColor.labelColor,
            ]
            switch segment.kind {
            case .kept:
                break
            case .added:
                attributes[.backgroundColor] = NSColor.systemGreen.withAlphaComponent(0.22)
            case .removed:
                attributes[.foregroundColor] = NSColor.systemRed.withAlphaComponent(0.85)
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                attributes[.strikethroughColor] = NSColor.systemRed.withAlphaComponent(0.85)
            }
            result.append(NSAttributedString(string: segment.text, attributes: attributes))
        }
        return result
    }
}

/// The result text's look, shared by the plain and the marked text.
@MainActor
enum ThunderstormQuickActionTextStyle {
    static var font: NSFont { .systemFont(ofSize: 14) }

    static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        style.paragraphSpacing = 6
        return style
    }()

    static func plain(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: font,
            .paragraphStyle: paragraph,
            .foregroundColor: NSColor.labelColor,
        ])
    }
}
