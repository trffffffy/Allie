import DroppyKit
import Foundation

/// What a clipboard item is, for the launcher's type filter: typed as
/// "colors:" (or any of a kind's words and a colon) at the start of the
/// clipboard search, or picked from an item's menu. Text that reads as an
/// email address, a link or a CSS colour counts as that kind, so a colour
/// copied as `rgb(…)` lands under Colors beside the picked ones.
enum ThunderstormClipboardKind: String, CaseIterable, Sendable {
    case text
    case link
    case email
    case color
    case image
    case file

    /// The order the Clipboard screen's filter bar lists them in, after All.
    static let filterOrder: [ThunderstormClipboardKind] = [.text, .image, .file, .color, .link, .email]

    var title: String {
        switch self {
        case .text: return String(localized: "Text")
        case .link: return String(localized: "Links")
        case .email: return String(localized: "Emails")
        case .color: return String(localized: "Colors")
        case .image: return String(localized: "Images")
        case .file: return String(localized: "Files")
        }
    }

    var symbolName: String {
        switch self {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .email: return "envelope"
        case .color: return "paintpalette"
        case .image: return "photo"
        case .file: return "doc"
        }
    }

    /// The words a filter prefix answers to: English always, the localized
    /// title too, singular or plural.
    private var prefixWords: [String] {
        let english: [String]
        switch self {
        case .text: english = ["text"]
        case .link: english = ["link", "links", "url", "urls"]
        case .email: english = ["email", "emails", "mail"]
        case .color: english = ["color", "colors", "colour", "colours"]
        case .image: english = ["image", "images", "img"]
        case .file: english = ["file", "files"]
        }
        return english + [title.lowercased()]
    }

    /// "colors: blue" -> (.color, "blue"). Nil when the query starts with no
    /// kind's word and a colon.
    static func parsePrefix(_ query: String) -> (kind: ThunderstormClipboardKind, rest: String)? {
        guard let colon = query.firstIndex(of: ":") else { return nil }
        let head = query[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        guard !head.isEmpty, !head.contains(" ") else { return nil }
        for kind in allCases where kind.prefixWords.contains(head) {
            let rest = query[query.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            return (kind, rest)
        }
        return nil
    }

    /// The longest text, in code units, that can still spell a colour. A
    /// colour is at most 64 characters once trimmed; the rest is room for
    /// the whitespace around it.
    private static let colorTextLimit = 256
    /// The longest text that can still be one email address.
    private static let emailTextLimit = 512
    /// Text this long or longer is never one link. Tracking links run past
    /// 2 KB, so the bound sits well above them.
    private static let singleLinkTextLimit = 16 * 1024

    /// How long a text is, in code units, without walking it: UTF-8 for a
    /// native string, UTF-16 for one bridged from AppKit. Both are O(1),
    /// unlike `count`, which walks every character.
    static func codeUnitCount(_ text: String) -> Int {
        text.isContiguousUTF8 ? text.utf8.count : text.utf16.count
    }

    /// What an entry is. Bounded before it trims anything, so a clip of
    /// several megabytes costs as little as a short one: a long text is
    /// text without being read.
    static func kind(of item: ClipboardItem) -> ThunderstormClipboardKind? {
        switch item.type {
        case .image: return .image
        case .file: return .file
        case .color: return .color
        case .url:
            if let content = item.content, content.prefix(7).lowercased().hasPrefix("mailto:") { return .email }
            return .link
        case .object: return nil
        case .text:
            guard let content = item.content else { return .text }
            let length = codeUnitCount(content)
            guard length < singleLinkTextLimit else { return .text }
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if length <= colorTextLimit, trimmed.count <= 64, ThunderstormColorValue(parsing: trimmed) != nil { return .color }
            if length <= emailTextLimit, isEmailAddress(trimmed) { return .email }
            if isSingleLink(trimmed) { return .link }
            return .text
        }
    }

    /// The colour a text item spells, for its swatch and its conversions.
    static func cssColor(of item: ClipboardItem) -> ThunderstormColorValue? {
        guard item.type == .text,
              let content = item.content,
              codeUnitCount(content) <= colorTextLimit else { return nil }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 64 else { return nil }
        return ThunderstormColorValue(parsing: trimmed)
    }

    private static func isEmailAddress(_ text: String) -> Bool {
        guard text.count <= 254, !text.contains(where: \.isWhitespace) else { return false }
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domain = parts[1]
        guard let dot = domain.lastIndex(of: "."),
              domain.distance(from: domain.startIndex, to: dot) > 0,
              domain.distance(from: dot, to: domain.endIndex) > 2 else { return false }
        return true
    }

    private static func isSingleLink(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace),
              let url = URL(string: text),
              let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https", "ftp"].contains(scheme) && url.host != nil
    }
}
