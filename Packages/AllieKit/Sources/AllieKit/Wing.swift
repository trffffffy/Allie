//
//  Wing.swift
//  AllieKit
//
//  Core public protocol and identity types for building Allie Wings.
//  Designed to be clean, modern, and interoperable with legacy Droplet bundles.
//

import Foundation
@_exported import DroppyKit

/// Unique identifier for an Allie Wing (e.g. `"com.example.my-wing"` or `"weather-plus"`).
public struct WingID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }

    /// Converts to the underlying host identifier for dual-SDK interoperability.
    public var dropletID: DropletID { DropletID(rawValue: rawValue) }

    /// Validates that the ID is safe to use as a bundle filename and preference key.
    public var isValid: Bool {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 96 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}

/// Capabilities an Allie Wing can request from the host app.
public typealias WingPermission = DropletPermission

/// Surfaces an Allie Wing can contribute to inside the host app.
public typealias WingSurface = DropletSurface

/// Runtime services provided by Allie to an active Wing.
public typealias WingHost = DropletHost

/// Semantic version helper reused across manifests and compatibility checks.
public typealias WingVersion = SemanticVersion

/// Primary protocol adopted by an Allie Wing.
@MainActor
public protocol Wing: Droplet {
    /// Human-readable display name shown in Settings → Wings and the Island.
    static var displayName: String { get }
}

public extension Wing {
    static var displayName: String { String(describing: Self.self) }
}

/// Base class referenced by `NSPrincipalClass` inside a `.wing` bundle's `Info.plist`.
open class WingPrincipal: NSObject, DropletPrincipal {
    public required override init() {
        super.init()
    }

    /// Override to return the Wing instance hosted by Allie.
    @MainActor
    open func makeWing() -> any Wing {
        fatalError("Subclasses of WingPrincipal must override makeWing().")
    }

    @MainActor
    public func makeDroplet() -> AnyObject {
        makeWing() as AnyObject
    }
}
