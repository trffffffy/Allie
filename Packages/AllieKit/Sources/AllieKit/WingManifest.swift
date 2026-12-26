//
//  WingManifest.swift
//  AllieKit
//
//  Declarative manifest (`wing.json`) for Allie Wings with safe decoding
//  and seamless conversion to/from legacy `droplet.json` manifests.
//

import Foundation
import DroppyKit

public struct WingManifest: Codable, Equatable, Sendable {
    public let id: WingID
    public let name: String
    public let version: WingVersion
    public let summary: String
    public let description: String?
    public let category: String
    public let kit: DropletKitRequirement
    public let minAppVersion: String
    public let capabilities: [WingPermission]
    public let surfaces: [WingSurface]
    public let icon: String
    public let creator: DropletCreator

    public init(
        id: WingID,
        name: String,
        version: WingVersion,
        summary: String,
        description: String? = nil,
        category: String = "Utilities",
        kit: DropletKitRequirement,
        minAppVersion: String = "1.0",
        capabilities: [WingPermission] = [],
        surfaces: [WingSurface] = [],
        icon: String = "icon.png",
        creator: DropletCreator
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.summary = summary
        self.description = description
        self.category = category
        self.kit = kit
        self.minAppVersion = minAppVersion
        self.capabilities = capabilities
        self.surfaces = surfaces
        self.icon = icon
        self.creator = creator
    }

    /// Validates required manifest fields before installation or activation.
    public func validate() throws {
        guard id.isValid else {
            throw WingManifestError.invalidIdentifier(id.rawValue)
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WingManifestError.missingField("name")
        }
        guard !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WingManifestError.missingField("summary")
        }
    }

    /// Converts to the shared host manifest representation for dual-SDK loading.
    public func asDropletManifest() -> DropletManifest {
        DropletManifest(
            id: id.dropletID,
            name: name,
            version: version,
            summary: summary,
            description: description,
            category: category,
            kit: kit,
            minAppVersion: minAppVersion,
            capabilities: capabilities,
            surfaces: surfaces,
            icon: icon,
            creator: creator
        )
    }

    /// Loads either `wing.json` (preferred) or `droplet.json` (legacy) from a bundle URL.
    public static func load(fromBundleAt bundleURL: URL) throws -> WingManifest {
        let resources = bundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        let wingURL = resources.appendingPathComponent("wing.json")
        if FileManager.default.fileExists(atPath: wingURL.path) {
            let data = try Data(contentsOf: wingURL)
            let manifest = try JSONDecoder().decode(WingManifest.self, from: data)
            try manifest.validate()
            return manifest
        }

        let legacyURL = resources.appendingPathComponent("droplet.json")
        guard FileManager.default.fileExists(atPath: legacyURL.path) else {
            throw WingManifestError.manifestNotFound
        }
        let data = try Data(contentsOf: legacyURL)
        let legacy = try JSONDecoder().decode(DropletManifest.self, from: data)
        return WingManifest(
            id: WingID(rawValue: legacy.id.rawValue),
            name: legacy.name,
            version: legacy.version,
            summary: legacy.summary,
            description: legacy.description,
            category: legacy.category,
            kit: legacy.kit,
            minAppVersion: legacy.minAppVersion,
            capabilities: legacy.capabilities,
            surfaces: legacy.surfaces,
            icon: legacy.icon,
            creator: legacy.creator
        )
    }
}

public enum WingManifestError: LocalizedError, Sendable {
    case manifestNotFound
    case invalidIdentifier(String)
    case missingField(String)

    public var errorDescription: String? {
        switch self {
        case .manifestNotFound:
            return "The bundle does not contain wing.json or droplet.json."
        case .invalidIdentifier(let id):
            return "Invalid Wing identifier: '\(id)'."
        case .missingField(let field):
            return "Missing required manifest field: '\(field)'."
        }
    }
}
