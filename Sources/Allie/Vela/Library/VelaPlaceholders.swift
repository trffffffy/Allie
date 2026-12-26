import DroppyKit
//
//  ThunderstormPlaceholders.swift
//  Droppy
//
//  The placeholder engine quicklinks and snippets share, and any other
//  feature that fills a template (a custom command, an AI action). A
//  template is plain text with tokens in braces:
//
//      {argument}                          typed in the argument bar
//      {argument name="Language" default="en" options="en, fr, de"}
//      {selection}                         the text selected in the app in front
//      {clipboard}   {clipboard offset=2}  the clipboard, or an older copy
//      {date} {time} {datetime} {day}      now; format="yyyy-MM-dd",
//                                          locale="nl_NL", offset="+3d"
//      {uuid}                              a fresh UUID every time
//      {cursor}                            where the caret ends up
//      {snippet name="Signature"}          another snippet, up to five deep
//
//  Modifiers follow a bar and apply left to right:
//  `{clipboard | trim | uppercase}`. They are uppercase, lowercase, trim,
//  percent-encode, json-stringify and raw. A link percent-encodes every
//  value it is given unless the token says raw (or encoded it already).
//
//  `{query}` is the older name of `{argument}` and still works. Names are
//  read without regard to case, so an imported `{Query}` works too. A value
//  may be quoted with straight quotes or with the curly ones smart quotes
//  type in their place (`closingQuotes(for:)`).
//
//  A token Thunderstorm cannot read (an unknown name, a modifier or option
//  it does not know, a value it cannot parse) is left in the output exactly
//  as it was written, so a typo shows where it is instead of quietly
//  becoming nothing. Each one is reported as an issue, which the editors
//  show under their live preview.
//
//  Using it:
//
//  - `ThunderstormPlaceholders.arguments(in:snippets:)` lists the arguments
//    a template asks for, once each, in the order they first appear,
//    nested snippets included. `argumentFields(...)` turns them into the
//    argument bar's fields, and `argumentValues(from:)` reads the bar's
//    answer back into `ThunderstormPlaceholderContext.arguments`.
//  - `ThunderstormPlaceholders.render(_:context:)` fills a template.
//  - `ThunderstormPlaceholders.preview(_:target:snippets:)` fills it with
//    sample values, for an editor's live preview.
//  - `ThunderstormPlaceholders.issues(in:snippets:)` lists what is wrong.
//

import AppKit
import ApplicationServices
import Foundation

// MARK: - Pieces of a template

/// A modifier, applied to a token's value after it is worked out.
enum ThunderstormPlaceholderModifier: String, CaseIterable, Sendable {
    case uppercase
    case lowercase
    case trim
    case percentEncode = "percent-encode"
    case jsonStringify = "json-stringify"
    /// For a link: the value goes in exactly as it is, not percent-encoded.
    case raw

    func apply(to value: String) -> String {
        switch self {
        case .uppercase:
            return value.uppercased()
        case .lowercase:
            return value.lowercased()
        case .trim:
            return value.trimmingCharacters(in: .whitespacesAndNewlines)
        case .percentEncode:
            return ThunderstormPlaceholders.percentEncoded(value)
        case .jsonStringify:
            return ThunderstormPlaceholders.jsonStringLiteral(value)
        case .raw:
            return value
        }
    }
}

/// One placeholder as written: what it is, its options and its modifiers.
struct ThunderstormPlaceholderToken: Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case argument
        case selection
        case clipboard
        case date
        case time
        case datetime
        case day
        case uuid
        case cursor
        case snippet

        /// The options each kind takes.
        var allowedOptions: Set<String> {
            switch self {
            case .argument: return ["name", "default", "options"]
            case .clipboard: return ["offset"]
            case .date, .time, .datetime, .day: return ["format", "locale", "offset"]
            case .snippet: return ["name"]
            case .selection, .uuid, .cursor: return []
            }
        }
    }

    let kind: Kind
    /// Option names lowercased, values as written (quotes removed).
    let options: [String: String]
    let modifiers: [ThunderstormPlaceholderModifier]
    /// The token exactly as written, braces included.
    let source: String
}

/// What is wrong with a token, for the editors' preview.
struct ThunderstormPlaceholderIssue: Hashable, Sendable {
    enum Reason: Hashable, Sendable {
        case unknownPlaceholder(String)
        case unknownModifier(String)
        case unknownOption(String)
        case invalidValue(String)
        case missingSnippet(String)
        case snippetLoop(String)
        case nestingTooDeep
    }

    /// The token as written.
    let token: String
    let reason: Reason

    /// One short line saying what is wrong and with which token.
    var message: String {
        switch reason {
        case .unknownPlaceholder(let name):
            return String(localized: "Unknown placeholder “\(name)” in \(token).")
        case .unknownModifier(let name):
            return String(localized: "Unknown modifier “\(name)” in \(token).")
        case .unknownOption(let name):
            return String(localized: "Unknown option “\(name)” in \(token).")
        case .invalidValue(let name):
            return String(localized: "The value of “\(name)” in \(token) cannot be read.")
        case .missingSnippet(let name):
            return String(localized: "No snippet is called “\(name)”.")
        case .snippetLoop(let name):
            return String(localized: "The snippet “\(name)” includes itself.")
        case .nestingTooDeep:
            return String(localized: "Snippets nest at most five deep: \(token).")
        }
    }
}

/// A template, read into text and tokens.
enum ThunderstormPlaceholderSegment: Hashable, Sendable {
    case text(String)
    case token(ThunderstormPlaceholderToken)
    /// Reads like a placeholder but is not one: kept exactly as written.
    case invalid(String, ThunderstormPlaceholderIssue)
}

/// An argument a template asks for.
struct ThunderstormPlaceholderArgument: Hashable, Sendable {
    /// The argument's name lowercased, or "" for a plain `{argument}`. Every
    /// token with the same key is one argument, asked once.
    let key: String
    /// The name as written, nil for a plain `{argument}`.
    let name: String?
    let defaultValue: String?
    /// A fixed list to pick from (a dropdown in the argument bar).
    let options: [String]

    /// The id of its field in the argument bar.
    var fieldID: String {
        key.isEmpty ? "argument" : "argument:" + key
    }
}

/// How a template is filled.
@MainActor
struct ThunderstormPlaceholderContext {
    enum Target: Sendable {
        /// Text to paste or type.
        case text
        /// A link: every value is percent-encoded unless the token says raw.
        case link
    }

    var target: Target = .text
    /// Argument values by argument key (`ThunderstormPlaceholderArgument.key`).
    var arguments: [String: String] = [:]
    /// The moment `{date}` and its kin describe.
    var now = Date()
    /// The clipboard's text, `offset` copies back (0 is the clipboard itself).
    var clipboard: @MainActor (Int) -> String = { ThunderstormPlaceholderSources.clipboardText(offset: $0) }
    /// The text selected in the app in front, empty when there is none.
    var selection: @MainActor () -> String = { ThunderstormPlaceholderSources.selectedText() ?? "" }
    /// A snippet's text by its name (or keyword), for `{snippet name=…}`.
    var snippet: @MainActor (String) -> String? = { ThunderstormSnippetStore.shared.placeholderText(named: $0) }

    init(target: Target = .text) {
        self.target = target
    }
}

/// A filled template.
struct ThunderstormPlaceholderRendering: Sendable {
    let text: String
    /// Characters from the end of `text` to where `{cursor}` was, 0 for none.
    let cursorOffsetFromEnd: Int
    let issues: [ThunderstormPlaceholderIssue]
    /// Whether the template read the selection (and found it empty).
    let selectionWasEmpty: Bool
    let usesSelection: Bool
}

// MARK: - The engine

enum ThunderstormPlaceholders {
    /// Snippets nest at most this deep.
    static let maximumNesting = 5

    /// Where `{cursor}` was, while a template is being filled. A character
    /// from Unicode's private use area, so no real text carries it.
    private static let cursorMark = "\u{E000}"

    // MARK: Reading

    /// The template as text and tokens, in order.
    static func parse(_ template: String) -> [ThunderstormPlaceholderSegment] {
        var segments: [ThunderstormPlaceholderSegment] = []
        var literal = ""
        var index = template.startIndex

        func flushLiteral() {
            guard !literal.isEmpty else { return }
            segments.append(.text(literal))
            literal = ""
        }

        while index < template.endIndex {
            let character = template[index]
            guard character == "{",
                  let close = closingBrace(in: template, openingAt: index) else {
                literal.append(character)
                index = template.index(after: index)
                continue
            }
            let source = String(template[index...close])
            let inner = String(template[template.index(after: index)..<close])
            flushLiteral()
            segments.append(readToken(inner, source: source))
            index = template.index(after: close)
        }
        flushLiteral()
        return segments
    }

    /// The `}` that closes a placeholder opened at `open`, when what follows
    /// the brace reads as one: a letter first, then no line break and no
    /// other brace before the close, outside quotes. JSON (`{"a": 1}`) and
    /// code (`{ return x }`) stay text.
    private static func closingBrace(in text: String, openingAt open: String.Index) -> String.Index? {
        let first = text.index(after: open)
        guard first < text.endIndex, text[first].isLetter, text[first].isASCII else { return nil }
        var index = first
        var closers: Set<Character>?
        var length = 0
        while index < text.endIndex, length < 600 {
            let character = text[index]
            if character.isNewline { return nil }
            if let waitingFor = closers {
                if character == "\\" {
                    index = text.index(after: index)
                    length += 1
                    if index < text.endIndex { index = text.index(after: index) }
                    continue
                }
                if waitingFor.contains(character) { closers = nil }
            } else if let opened = closingQuotes(for: character) {
                closers = opened
            } else if character == "{" {
                return nil
            } else if character == "}" {
                return index
            }
            index = text.index(after: index)
            length += 1
        }
        return nil
    }

    /// The quotes that close a value opened by `character`, when it opens
    /// one. A straight quote closes itself. The curly quotes a text view's
    /// smart quotes type in place of `"` and `'` (the launcher's snippet
    /// editor, a snippets-folder file edited in TextEdit) pair up the way
    /// they are typed, English, German and French alike, so a hand-typed
    /// `{snippet name=“Signature”}` reads as `{snippet name="Signature"}`
    /// instead of looking for a snippet called “Signature” with its quotes.
    /// A right single quote never opens one: it is the apostrophe of "it’s".
    private static func closingQuotes(for character: Character) -> Set<Character>? {
        switch character {
        case "\"": return ["\""]
        case "'": return ["'"]
        case "\u{201C}", "\u{201E}": return ["\u{201C}", "\u{201D}"] // “…”, „…“
        case "\u{2018}", "\u{201A}": return ["\u{2018}", "\u{2019}"] // ‘…’, ‚…‘
        case "\u{00AB}": return ["\u{00BB}"] // «…»
        default: return nil
        }
    }

    private static func readToken(_ inner: String, source: String) -> ThunderstormPlaceholderSegment {
        let parts = splitOutsideQuotes(inner, separator: "|")
        let head = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""

        // The name: letters, digits, "-" and "_".
        let nameEnd = head.firstIndex { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } ?? head.endIndex
        let writtenName = String(head[..<nameEnd])
        var name = writtenName.lowercased()
        if name == "query" { name = "argument" }
        guard let kind = ThunderstormPlaceholderToken.Kind(rawValue: name) else {
            return .invalid(source, ThunderstormPlaceholderIssue(token: source, reason: .unknownPlaceholder(writtenName)))
        }

        guard let options = readOptions(String(head[nameEnd...])) else {
            return .invalid(source, ThunderstormPlaceholderIssue(token: source, reason: .invalidValue(writtenName)))
        }
        for key in options.keys where !kind.allowedOptions.contains(key) {
            return .invalid(source, ThunderstormPlaceholderIssue(token: source, reason: .unknownOption(key)))
        }
        if let invalid = invalidOption(of: kind, options: options) {
            return .invalid(source, ThunderstormPlaceholderIssue(token: source, reason: .invalidValue(invalid)))
        }

        var modifiers: [ThunderstormPlaceholderModifier] = []
        for part in parts.dropFirst() {
            let written = part.trimmingCharacters(in: .whitespaces)
            guard let modifier = ThunderstormPlaceholderModifier(rawValue: written.lowercased()) else {
                return .invalid(source, ThunderstormPlaceholderIssue(token: source, reason: .unknownModifier(written)))
            }
            modifiers.append(modifier)
        }
        return .token(ThunderstormPlaceholderToken(kind: kind, options: options, modifiers: modifiers, source: source))
    }

    /// `key=value key="value with spaces"`, or nil when it does not read.
    private static func readOptions(_ text: String) -> [String: String]? {
        var options: [String: String] = [:]
        var index = text.startIndex

        func skipSpaces() {
            while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }
        }

        skipSpaces()
        while index < text.endIndex {
            let keyStart = index
            while index < text.endIndex, text[index].isLetter || text[index].isNumber || text[index] == "_" || text[index] == "-" {
                index = text.index(after: index)
            }
            let key = String(text[keyStart..<index]).lowercased()
            guard !key.isEmpty else { return nil }
            skipSpaces()
            guard index < text.endIndex, text[index] == "=" else { return nil }
            index = text.index(after: index)
            skipSpaces()
            guard index < text.endIndex else { return nil }
            var value = ""
            let opener = text[index]
            if let closers = closingQuotes(for: opener) {
                index = text.index(after: index)
                var closed = false
                while index < text.endIndex {
                    let character = text[index]
                    if character == "\\" {
                        let next = text.index(after: index)
                        if next < text.endIndex {
                            value.append(text[next])
                            index = text.index(after: next)
                            continue
                        }
                    }
                    if closers.contains(character) {
                        closed = true
                        index = text.index(after: index)
                        break
                    }
                    value.append(character)
                    index = text.index(after: index)
                }
                guard closed else { return nil }
                // French smart quotes put a no-break space inside « ».
                if opener == "\u{00AB}" { value = value.trimmingCharacters(in: .whitespaces) }
            } else {
                while index < text.endIndex, !text[index].isWhitespace {
                    value.append(text[index])
                    index = text.index(after: index)
                }
            }
            options[key] = value
            skipSpaces()
        }
        return options
    }

    /// The option whose value cannot be used, if any.
    private static func invalidOption(of kind: ThunderstormPlaceholderToken.Kind, options: [String: String]) -> String? {
        switch kind {
        case .clipboard:
            if let offset = options["offset"], Int(offset.trimmingCharacters(in: .whitespaces)).map({ $0 < 0 }) ?? true {
                return "offset"
            }
        case .date, .time, .datetime, .day:
            if let offset = options["offset"], dateOffsetComponents(offset) == nil { return "offset" }
            if let format = options["format"], format.trimmingCharacters(in: .whitespaces).isEmpty { return "format" }
        case .snippet:
            if (options["name"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty { return "name" }
        default:
            break
        }
        return nil
    }

    private static func splitOutsideQuotes(_ text: String, separator: Character) -> [String] {
        var parts: [String] = []
        var current = ""
        var closers: Set<Character>?
        var escaped = false
        for character in text {
            if escaped {
                current.append(character)
                escaped = false
                continue
            }
            if closers != nil, character == "\\" {
                current.append(character)
                escaped = true
                continue
            }
            if let waitingFor = closers {
                if waitingFor.contains(character) { closers = nil }
                current.append(character)
            } else if let opened = closingQuotes(for: character) {
                closers = opened
                current.append(character)
            } else if character == separator {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        parts.append(current)
        return parts
    }

    // MARK: What a template asks for

    /// The arguments `template` asks for, each once, in the order they first
    /// appear, those of nested snippets included. A later token of the same
    /// argument can give it a default or options the first one left out.
    static func arguments(
        in template: String,
        snippets: (String) -> String? = { _ in nil }
    ) -> [ThunderstormPlaceholderArgument] {
        var found: [ThunderstormPlaceholderArgument] = []
        collectArguments(in: template, snippets: snippets, chain: [], into: &found)
        return found
    }

    private static func collectArguments(
        in template: String,
        snippets: (String) -> String?,
        chain: [String],
        into found: inout [ThunderstormPlaceholderArgument]
    ) {
        for segment in parse(template) {
            guard case .token(let token) = segment else { continue }
            switch token.kind {
            case .argument:
                let name = token.options["name"]
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .flatMap { $0.isEmpty ? nil : $0 }
                let key = name?.lowercased() ?? ""
                let options = (token.options["options"] ?? "")
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                let defaultValue = token.options["default"]
                if let index = found.firstIndex(where: { $0.key == key }) {
                    let existing = found[index]
                    found[index] = ThunderstormPlaceholderArgument(
                        key: key,
                        name: existing.name ?? name,
                        defaultValue: existing.defaultValue ?? defaultValue,
                        options: existing.options.isEmpty ? options : existing.options
                    )
                } else {
                    found.append(ThunderstormPlaceholderArgument(key: key, name: name, defaultValue: defaultValue, options: options))
                }
            case .snippet:
                let name = token.options["name"] ?? ""
                let normalized = name.lowercased()
                guard chain.count < maximumNesting, !chain.contains(normalized),
                      let text = snippets(name) else { continue }
                collectArguments(in: text, snippets: snippets, chain: chain + [normalized], into: &found)
            default:
                continue
            }
        }
    }

    /// Whether `template` asks for anything in the argument bar.
    static func takesArguments(_ template: String, snippets: (String) -> String? = { _ in nil }) -> Bool {
        !arguments(in: template, snippets: snippets).isEmpty
    }

    /// Whether `template` reads the selection anywhere (nested snippets too).
    static func usesSelection(_ template: String, snippets: (String) -> String? = { _ in nil }) -> Bool {
        uses(.selection, in: template, snippets: snippets, chain: [])
    }

    private static func uses(
        _ kind: ThunderstormPlaceholderToken.Kind,
        in template: String,
        snippets: (String) -> String?,
        chain: [String]
    ) -> Bool {
        for segment in parse(template) {
            guard case .token(let token) = segment else { continue }
            if token.kind == kind { return true }
            if token.kind == .snippet {
                let name = token.options["name"] ?? ""
                let normalized = name.lowercased()
                guard chain.count < maximumNesting, !chain.contains(normalized),
                      let text = snippets(name) else { continue }
                if uses(kind, in: text, snippets: snippets, chain: chain + [normalized]) { return true }
            }
        }
        return false
    }

    /// The argument bar's fields for `arguments`. A plain `{argument}`
    /// shows `fallbackPlaceholder` ("Query" for a link).
    static func argumentFields(
        _ arguments: [ThunderstormPlaceholderArgument],
        fallbackPlaceholder: String = String(localized: "Argument")
    ) -> [ThunderstormArgument] {
        arguments.map { argument in
            let kind: ThunderstormArgument.Kind = argument.options.isEmpty
                ? .text
                : .dropdown(argument.options.map { ThunderstormArgument.Option(title: $0, value: $0) })
            return ThunderstormArgument(
                id: argument.fieldID,
                placeholder: argument.name ?? fallbackPlaceholder,
                kind: kind,
                isRequired: argument.defaultValue == nil,
                defaultValue: argument.defaultValue ?? (argument.options.isEmpty ? nil : argument.options.first)
            )
        }
    }

    /// The bar's answer as `ThunderstormPlaceholderContext.arguments`.
    static func argumentValues(
        from values: ThunderstormArgumentValues,
        for arguments: [ThunderstormPlaceholderArgument]
    ) -> [String: String] {
        var result: [String: String] = [:]
        for argument in arguments {
            let typed = values[argument.fieldID]
            result[argument.key] = typed.isEmpty ? (argument.defaultValue ?? "") : typed
        }
        return result
    }

    // MARK: Filling

    /// Fills `template`. Values are read only for the tokens it holds: a
    /// template without `{selection}` never asks the app in front.
    @MainActor
    static func render(_ template: String, context: ThunderstormPlaceholderContext) -> ThunderstormPlaceholderRendering {
        var state = RenderState(context: context)
        let filled = fill(template, state: &state, chain: [])

        var text = filled
        var offset = 0
        if context.target == .text, let mark = text.range(of: cursorMark) {
            offset = text[mark.upperBound...].replacingOccurrences(of: cursorMark, with: "").count
        }
        text = text.replacingOccurrences(of: cursorMark, with: "")
        if context.target == .link {
            text = text.replacingOccurrences(of: percentEncoded(cursorMark), with: "")
        }
        return ThunderstormPlaceholderRendering(
            text: text,
            cursorOffsetFromEnd: offset,
            issues: state.issues,
            selectionWasEmpty: state.selectionWasEmpty,
            usesSelection: state.selectionValue != nil
        )
    }

    /// The template filled with sample values (the argument's default or
    /// name, "copied text", "selected text"), for an editor's live preview.
    @MainActor
    static func preview(
        _ template: String,
        target: ThunderstormPlaceholderContext.Target = .text,
        snippets: @escaping @MainActor (String) -> String? = { ThunderstormSnippetStore.shared.placeholderText(named: $0) }
    ) -> ThunderstormPlaceholderRendering {
        var context = ThunderstormPlaceholderContext(target: target)
        context.snippet = snippets
        context.clipboard = { offset in
            offset == 0
                ? String(localized: "copied text")
                : String(localized: "copied text \(offset)")
        }
        context.selection = { String(localized: "selected text") }
        for argument in arguments(in: template, snippets: { snippets($0) }) {
            context.arguments[argument.key] = argument.defaultValue
                ?? argument.options.first
                ?? (argument.name ?? String(localized: "Argument"))
        }
        return render(template, context: context)
    }

    /// Everything wrong with `template`, nested snippets included.
    @MainActor
    static func issues(in template: String, snippets: @escaping @MainActor (String) -> String?) -> [ThunderstormPlaceholderIssue] {
        preview(template, snippets: snippets).issues
    }

    @MainActor
    private struct RenderState {
        let context: ThunderstormPlaceholderContext
        var issues: [ThunderstormPlaceholderIssue] = []
        var clipboardValues: [Int: String] = [:]
        var selectionValue: String?
        var selectionWasEmpty = false

        init(context: ThunderstormPlaceholderContext) {
            self.context = context
        }

        mutating func clipboard(_ offset: Int) -> String {
            if let cached = clipboardValues[offset] { return cached }
            let value = context.clipboard(offset)
            clipboardValues[offset] = value
            return value
        }

        mutating func selection() -> String {
            if let selectionValue { return selectionValue }
            let value = context.selection()
            selectionValue = value
            selectionWasEmpty = value.isEmpty
            return value
        }

        mutating func report(_ issue: ThunderstormPlaceholderIssue) {
            if !issues.contains(issue) { issues.append(issue) }
        }
    }

    @MainActor
    private static func fill(_ template: String, state: inout RenderState, chain: [String]) -> String {
        var output = ""
        for segment in parse(template) {
            switch segment {
            case .text(let text):
                output += text
            case .invalid(let source, let issue):
                state.report(issue)
                output += source
            case .token(let token):
                guard let value = value(of: token, state: &state, chain: chain) else {
                    output += token.source
                    continue
                }
                var modified = value
                for modifier in token.modifiers {
                    modified = modifier.apply(to: modified)
                }
                if state.context.target == .link,
                   token.kind != .cursor,
                   !token.modifiers.contains(.raw),
                   !token.modifiers.contains(.percentEncode) {
                    modified = percentEncoded(modified)
                }
                output += modified
            }
        }
        return output
    }

    /// A token's value before its modifiers, or nil when it cannot be
    /// worked out (the issue is reported and the token stays as written).
    @MainActor
    private static func value(of token: ThunderstormPlaceholderToken, state: inout RenderState, chain: [String]) -> String? {
        switch token.kind {
        case .argument:
            let key = (token.options["name"] ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            return state.context.arguments[key] ?? token.options["default"] ?? ""
        case .selection:
            return state.selection()
        case .clipboard:
            let offset = Int((token.options["offset"] ?? "0").trimmingCharacters(in: .whitespaces)) ?? 0
            return state.clipboard(offset)
        case .date, .time, .datetime, .day:
            return dateValue(token, now: state.context.now)
        case .uuid:
            return UUID().uuidString
        case .cursor:
            return cursorMark
        case .snippet:
            let name = token.options["name"] ?? ""
            let normalized = name.lowercased()
            if chain.contains(normalized) {
                state.report(ThunderstormPlaceholderIssue(token: token.source, reason: .snippetLoop(name)))
                return nil
            }
            guard chain.count < maximumNesting else {
                state.report(ThunderstormPlaceholderIssue(token: token.source, reason: .nestingTooDeep))
                return nil
            }
            guard let text = state.context.snippet(name) else {
                state.report(ThunderstormPlaceholderIssue(token: token.source, reason: .missingSnippet(name)))
                return nil
            }
            // A nested snippet is text, whatever the outer template is
            // filled for: the outer token encodes it once, as a whole.
            var nestedContext = state.context
            nestedContext.target = .text
            var nested = RenderState(context: nestedContext)
            nested.clipboardValues = state.clipboardValues
            nested.selectionValue = state.selectionValue
            nested.selectionWasEmpty = state.selectionWasEmpty
            let filled = fill(text, state: &nested, chain: chain + [normalized])
            state.clipboardValues = nested.clipboardValues
            if state.selectionValue == nil, let selection = nested.selectionValue {
                state.selectionValue = selection
                state.selectionWasEmpty = nested.selectionWasEmpty
            }
            for issue in nested.issues { state.report(issue) }
            return filled
        }
    }

    // MARK: Dates

    private static func dateValue(_ token: ThunderstormPlaceholderToken, now: Date) -> String? {
        var date = now
        if let offset = token.options["offset"] {
            guard let components = dateOffsetComponents(offset),
                  let shifted = Calendar.current.date(byAdding: components, to: now) else { return nil }
            date = shifted
        }
        let locale = token.options["locale"]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .flatMap { $0.isEmpty ? nil : Locale(identifier: $0) }
            ?? Locale.autoupdatingCurrent

        if let format = token.options["format"]?.trimmingCharacters(in: .whitespaces), !format.isEmpty {
            let styles: [String: DateFormatter.Style] = ["short": .short, "medium": .medium, "long": .long, "full": .full]
            let formatter = DateFormatter()
            formatter.locale = locale
            if let style = styles[format.lowercased()] {
                switch token.kind {
                case .time:
                    formatter.dateStyle = .none
                    formatter.timeStyle = style
                case .datetime:
                    formatter.dateStyle = style
                    formatter.timeStyle = style == .full ? .long : style
                default:
                    formatter.dateStyle = style
                    formatter.timeStyle = .none
                }
                return formatter.string(from: date)
            }
            if format.lowercased() == "iso" || format.lowercased() == "iso8601" {
                let iso = ISO8601DateFormatter()
                iso.timeZone = .current
                switch token.kind {
                case .date, .day: iso.formatOptions = [.withFullDate]
                case .time: iso.formatOptions = [.withFullTime, .withTimeZone]
                default: iso.formatOptions = [.withInternetDateTime]
                }
                return iso.string(from: date)
            }
            formatter.dateFormat = format
            return formatter.string(from: date)
        }

        switch token.kind {
        case .time:
            return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        case .datetime:
            return date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
        case .day:
            return date.formatted(Date.FormatStyle().weekday(.wide).locale(locale))
        default:
            return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
        }
    }

    /// "+3d", "-1w", "+1h30m", "2M" (months), "+1y": the shift to apply, or
    /// nil when it does not read. A lowercase m is minutes, a capital M
    /// months; longer unit names work too ("3 days").
    static func dateOffsetComponents(_ text: String) -> DateComponents? {
        var rest = Substring(text.trimmingCharacters(in: .whitespaces))
        guard !rest.isEmpty else { return nil }
        var sign = 1
        if rest.first == "+" { rest = rest.dropFirst() } else if rest.first == "-" { sign = -1; rest = rest.dropFirst() }
        var components = DateComponents()
        var readAny = false
        while !rest.isEmpty {
            rest = rest.drop { $0.isWhitespace }
            let digits = rest.prefix { $0.isNumber }
            guard let amount = Int(digits) else { return nil }
            rest = rest.dropFirst(digits.count).drop { $0.isWhitespace }
            let written = String(rest.prefix { $0.isLetter })
            guard !written.isEmpty else { return nil }
            rest = rest.dropFirst(written.count)
            // One letter keeps its case (m minutes, M months); a word does not.
            let unit = written.count == 1 ? written : written.lowercased()
            let value = amount * sign
            switch unit {
            case "y", "yr", "yrs", "year", "years": components.year = (components.year ?? 0) + value
            case "M", "mo", "mon", "month", "months": components.month = (components.month ?? 0) + value
            case "w", "wk", "wks", "week", "weeks": components.day = (components.day ?? 0) + value * 7
            case "d", "day", "days": components.day = (components.day ?? 0) + value
            case "h", "hr", "hrs", "hour", "hours": components.hour = (components.hour ?? 0) + value
            case "m", "min", "mins", "minute", "minutes": components.minute = (components.minute ?? 0) + value
            case "s", "sec", "secs", "second", "seconds": components.second = (components.second ?? 0) + value
            default: return nil
            }
            readAny = true
        }
        return readAny ? components : nil
    }

    // MARK: Encoding

    /// What may stand unescaped in one query value of a link.
    static let linkValueAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&+=?#/")
        return set
    }()

    static func percentEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: linkValueAllowed) ?? value
    }

    /// `value` as a JSON string literal, quotes included.
    static func jsonStringLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: [.withoutEscapingSlashes]),
              let array = String(data: data, encoding: .utf8),
              array.count >= 2 else { return "\"\(value)\"" }
        // `["…"]` without its brackets.
        return String(array.dropFirst().dropLast())
    }

    /// Rewrites another launcher's placeholder names to this engine's: a
    /// `{Query}` (any case) becomes `{argument}`.
    static func importedTemplate(_ template: String) -> String {
        var output = ""
        for segment in parse(template) {
            switch segment {
            case .text(let text):
                output += text
            case .invalid(let source, _):
                output += source
            case .token(let token):
                let inner = token.source.dropFirst().dropLast()
                let nameEnd = inner.firstIndex { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } ?? inner.endIndex
                let name = inner[..<nameEnd]
                if name.lowercased() == "query" {
                    output += "{argument" + inner[nameEnd...] + "}"
                } else {
                    output += token.source
                }
            }
        }
        return output
    }
}

// MARK: - Where the values come from

@MainActor
enum ThunderstormPlaceholderSources {
    /// The clipboard's text, or an older copy from Droppy's clipboard
    /// history: `offset` 1 is the copy before the current one. Text and
    /// links only; anything Droppy keeps concealed (a password) is skipped.
    static func clipboardText(offset: Int) -> String {
        let current = NSPasteboard.general.string(forType: .string) ?? ""
        guard offset > 0 else { return current }
        var older = ClipboardManager.shared.history
            .filter { ($0.type == .text || $0.type == .url) && !$0.isConcealed }
            .sorted { $0.date > $1.date }
            .compactMap { $0.content }
            .filter { !$0.isEmpty }
        if older.first == current { older.removeFirst() }
        let index = offset - 1
        return older.indices.contains(index) ? older[index] : ""
    }

    /// The text selected wherever the keyboard is: one of Droppy's own text
    /// views (a note), or the app in front, read through Accessibility with
    /// a short timeout so a busy app never stalls Droppy.
    static func selectedText() -> String? {
        // The launcher's own search field is never what a template means.
        if let keyWindow = NSApp.keyWindow, !(keyWindow is ThunderstormPanel),
           let textView = keyWindow.firstResponder as? NSTextView {
            let range = textView.selectedRange()
            guard range.length > 0, NSMaxRange(range) <= (textView.string as NSString).length else { return nil }
            return (textView.string as NSString).substring(with: range)
        }
        // Never ask Droppy itself through Accessibility from the main thread:
        // the request would wait on this very thread until it timed out.
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let element = ThunderstormAccessibility.focusedElement() else { return nil }
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selected) == .success,
              let text = selected as? String, !text.isEmpty else { return nil }
        return text
    }
}

/// Small Accessibility reads, each with a short timeout.
@MainActor
enum ThunderstormAccessibility {
    static let timeout: Float = 0.3

    /// The focused element of the app in front.
    static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, timeout)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let value = focused, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, timeout)
        return element
    }

    /// The `length` characters just before the caret in the focused text,
    /// or nil when the app does not say (many do not). Nil too while text is
    /// selected: then there is no single caret to read behind.
    static func textBeforeCaret(length: Int) -> String? {
        // Droppy itself is never asked this way from the main thread: the
        // request would wait on this very thread until it timed out.
        guard length > 0,
              NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let element = focusedElement() else { return nil }
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID() else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &selection), selection.length == 0 else { return nil }
        let caret = selection.location
        // UTF-16 units; a keyword of emoji may need a little more room.
        let span = min(caret, length * 2)
        guard span > 0 else { return "" }
        var wanted = CFRange(location: caret - span, length: span)
        if let wantedValue = AXValueCreate(.cfRange, &wanted) {
            var piece: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element,
                kAXStringForRangeParameterizedAttribute as CFString,
                wantedValue,
                &piece
            ) == .success, let text = piece as? String {
                return text
            }
        }
        var whole: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &whole) == .success,
              let text = whole as? String else { return nil }
        let utf16 = text.utf16
        guard caret <= utf16.count else { return nil }
        let end = utf16.index(utf16.startIndex, offsetBy: caret)
        let start = utf16.index(end, offsetBy: -span)
        return String(utf16[start..<end])
    }
}

// MARK: - The older template API

/// The template functions the library used before the engine. Kept so
/// nothing that still calls them breaks; new code calls
/// `ThunderstormPlaceholders` directly.
enum ThunderstormTemplate {
    struct Expansion {
        let text: String
        let cursorOffsetFromEnd: Int
    }

    @MainActor
    static func expand(_ template: String, argument: String = "") -> Expansion {
        var context = ThunderstormPlaceholderContext(target: .text)
        context.arguments[""] = argument
        let rendering = ThunderstormPlaceholders.render(template, context: context)
        return Expansion(text: rendering.text, cursorOffsetFromEnd: rendering.cursorOffsetFromEnd)
    }

    static func takesArgument(_ template: String) -> Bool {
        ThunderstormPlaceholders.takesArguments(template)
    }
}
