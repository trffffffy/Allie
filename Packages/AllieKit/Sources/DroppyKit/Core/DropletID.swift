//
//  DropletID.swift
//  DroppyKit
//

import Foundation

/// Stable identifier of a droplet across the whole system.
///
/// The same string appears in three places and must match in all of them:
/// the `DroppyDropletID` key of the bundle's Info.plist, the `id` field of the
/// store manifest entry, and the `Droplet.id` static property of the runtime
/// object. The loader refuses bundles where these disagree.
///
/// Use a short, lowercase, url-safe string, for example `"worldclock"`.
///
/// The string is not only an identifier. The host builds a filesystem path
/// component from it (`~/Library/Application Support/Droppy/Droplets/<id>/`)
/// and a preference key prefix (`droplet.<id>.`), which makes an unchecked id
/// a path-traversal and namespace-collision hazard. ``isValid(_:)`` is the
/// charset that closes both, and ``DropletBundleInfo`` refuses a bundle whose
/// plist id fails it, before any of that bundle's code is loaded.
public struct DropletID: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    /// The raw string value of the identifier.
    public let rawValue: String

    /// Creates an identifier from a raw string.
    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// Creates an identifier from a raw string.
    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    /// String-literal convenience, so `static let id: DropletID = "worldclock"` reads naturally.
    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public init(from decoder: Decoder) throws {
        self.rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }

    // MARK: - Validation (DroppyKit 0.3.0)

    /// Length bounds a droplet id must fall inside, inclusive.
    public static let validLengthRange = 3...40

    /// Whether `rawValue` is a usable droplet id.
    ///
    /// The rule: 3 to 40 characters, ASCII letters, digits and hyphens only,
    /// starting with a letter and ending with a letter or digit. That rejects
    /// every character that could turn an id into something other than one
    /// path component or one preference namespace:
    ///
    /// - `/` and `\` and `..` cannot appear, so an id can never escape the
    ///   directory the host builds for it.
    /// - `.` cannot appear, so `droplet.<id>.<key>` has exactly one meaning.
    ///   Without that rule, droplet `a` writing key `b.c` and droplet `a.b`
    ///   writing key `c` are the same default.
    /// - No spaces, no leading or trailing hyphen, no empty string.
    ///
    /// Uppercase ASCII letters are accepted because in-tree droplets shipped
    /// with camelCase ids before this rule existed. The store's submission
    /// intake is deliberately stricter and requires lowercase; this function
    /// is the safety floor that runs on the user's machine, not the style
    /// rule for new public submissions. Hosts comparing ids for uniqueness
    /// should fold case, because the id becomes a path component and macOS
    /// filesystems are usually case-insensitive.
    public static func isValid(_ rawValue: String) -> Bool {
        guard validLengthRange.contains(rawValue.count) else { return false }
        guard let first = rawValue.first, first.isASCII, first.isLetter else { return false }
        guard let last = rawValue.last, last.isASCII, last.isLetter || last.isNumber else { return false }
        return rawValue.allSatisfy { character in
            guard character.isASCII else { return false }
            return character.isLetter || character.isNumber || character == "-"
        }
    }

    /// Creates an identifier, returning `nil` when `rawValue` is not a valid
    /// droplet id.
    ///
    /// The unlabelled and `rawValue:` initializers stay unchecked on purpose:
    /// they are how a host reconstructs an id it already trusts, and how a
    /// droplet writes its own `static let id` literal. Use this one for
    /// anything that came from outside the process.
    public init?(validating rawValue: String) {
        guard Self.isValid(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    /// Whether this identifier satisfies ``isValid(_:)``.
    public var isValid: Bool { Self.isValid(rawValue) }
}
