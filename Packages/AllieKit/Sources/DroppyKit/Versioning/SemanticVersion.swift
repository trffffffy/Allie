//
//  SemanticVersion.swift
//  DroppyKit
//

import Foundation

/// A three-component semantic version, compared numerically.
///
/// The string initializer also accepts `X` and `X.Y` as shorthand and fills
/// missing components with zero. Droplet release manifests require the full
/// `X.Y.Z` form; requirement fields can use the shorthand where documented.
public struct SemanticVersion: Hashable, Comparable, Sendable, CustomStringConvertible, Codable {
    /// Major component.
    public let major: Int
    /// Minor component.
    public let minor: Int
    /// Patch component.
    public let patch: Int

    /// Creates a version from components.
    public init(_ major: Int, _ minor: Int, _ patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// Parses `X`, `X.Y`, or `X.Y.Z` with bounded ASCII decimal components.
    /// Returns `nil` for anything else. Droplet release manifests apply their
    /// stricter `X.Y.Z` rule before constructing this value.
    public init?(string: String) {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard part.count <= 9,
                  part.allSatisfy(\.isASCII),
                  part.allSatisfy(\.isNumber),
                  let value = Int(part), value >= 0 else { return nil }
            numbers.append(value)
        }
        while numbers.count < 3 { numbers.append(0) }
        self.init(numbers[0], numbers[1], numbers[2])
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let version = SemanticVersion(string: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid semantic version: \(raw)"))
        }
        self = version
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
