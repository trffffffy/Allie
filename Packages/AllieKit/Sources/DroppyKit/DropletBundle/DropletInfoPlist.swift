//
//  DropletInfoPlist.swift
//  DroppyKit
//
//  The .droplet Info.plist contract: key constants plus a metadata reader
//  that never executes bundle code.
//

import Foundation

/// Info.plist keys of a .droplet bundle.
///
/// A .droplet is a standard macOS loadable bundle
/// (`CFBundlePackageType = BNDL`) whose Info.plist carries these keys next to
/// the usual CFBundle keys. The host reads them BEFORE `Bundle.load`, so an
/// incompatible bundle is rejected without running its code.
public enum DropletInfoPlistKey {
    /// Store id of the droplet. Must equal the manifest id and `Droplet.id`.
    public static let dropletID = "DroppyDropletID"

    /// Integer DroppyKit ABI generation the bundle was built against.
    public static let kitABI = "DroppyKitABI"

    /// Minimum DroppyKit API version (semver string) the bundle requires.
    public static let kitMinAPI = "DroppyKitMinAPI"

    /// Minimum Droppy version (numeric dotted compare). Optional.
    public static let minAppVersion = "DroppyMinAppVersion"

    /// Array of capability strings; see ``DropletPermission``.
    public static let permissions = "DroppyPermissions"

    /// Deep-link aliases routed to the droplet. Optional.
    public static let urlAliases = "DroppyURLAliases"
    /// The oldest macOS the droplet runs on, from the manifest's `minMacOS`.
    /// The system's own key, so Finder and `codesign` read it too. Since 1.12.0.
    public static let minMacOS = "LSMinimumSystemVersion"

    /// Required value of `CFBundlePackageType`. Enforced by
    /// ``DropletBundleInfo`` since DroppyKit 0.3.0.
    public static let requiredPackageType = "BNDL"

    /// Prefix every droplet bundle identifier uses:
    /// `app.getdroppy.droplet.<id>`. Enforced by ``DropletBundleInfo`` since
    /// DroppyKit 0.3.0.
    public static let bundleIdentifierPrefix = "app.getdroppy.droplet."

    /// The bundle identifier a droplet with this id must declare.
    public static func expectedBundleIdentifier(for dropletID: String) -> String {
        bundleIdentifierPrefix + dropletID
    }

    /// Keys the host owns. Droplet authors never write these.
    public enum Reserved {
        /// `ExtensionType` raw value this bundle shadows while the built-in
        /// twin still ships (dual-mode transition key). Host-internal:
        /// `ExtensionType` is a Droppy type a droplet author cannot look up,
        /// and the key exists only for as long as the transition does.
        public static let replacesBuiltIn = "DroppyReplacesBuiltIn"
    }
}

/// Errors thrown while reading a .droplet's metadata.
public enum DropletBundleInfoError: Error, Equatable, Sendable {
    /// The bundle has no readable Info.plist.
    case missingInfoPlist
    /// A required key is missing or has the wrong type.
    case missingKey(String)
    /// A value failed to parse; the message names the key.
    case invalidValue(String)
    /// `CFBundlePackageType` is not ``DropletInfoPlistKey/requiredPackageType``.
    /// The payload carries the value that was found, or the empty string when
    /// the key is absent.
    case notALoadableBundle(String)
    /// `CFBundleIdentifier` is not `app.getdroppy.droplet.<DroppyDropletID>`.
    case bundleIdentifierMismatch(expected: String, actual: String)
}

/// Plain-sentence descriptions for every plist refusal.
///
/// Without `LocalizedError`, `error.localizedDescription` on these cases
/// produced Foundation's generic fallback: the store's install failure alert
/// literally read "(DroppyKit.DropletBundleInfoError error 4.)", which tells
/// the user nothing and tells a droplet developer nothing either. Every gate
/// here already knows exactly what was wrong; it just had no way to say it.
extension DropletBundleInfoError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .missingInfoPlist:
            return "This droplet has no readable Info.plist, so Droppy cannot tell what it is."
        case .missingKey(let key):
            return "This droplet's Info.plist is missing the required key \(key)."
        case .invalidValue(let key):
            return "This droplet's Info.plist has an unusable value for \(key)."
        case .notALoadableBundle(let found):
            return found.isEmpty
                ? "This droplet declares no CFBundlePackageType, so macOS cannot load it as a bundle."
                : "This droplet declares CFBundlePackageType '\(found)', which macOS cannot load as a bundle."
        case .bundleIdentifierMismatch(let expected, let actual):
            return "This droplet's bundle identifier is '\(actual)' but must be '\(expected)'."
        }
    }
}

/// Parsed metadata of one .droplet bundle, read from its Info.plist without
/// loading any code.
public struct DropletBundleInfo: Sendable {
    /// The droplet's stable identifier.
    public let dropletID: DropletID

    /// User-visible name (`CFBundleName`, falling back to the id).
    public let name: String

    /// Bundle version (`CFBundleShortVersionString`).
    public let version: String

    /// Bundle identifier (`CFBundleIdentifier`). Always
    /// `app.getdroppy.droplet.<dropletID>`; the parser refuses anything else.
    public let bundleIdentifier: String

    /// Principal class name (`NSPrincipalClass`), when present.
    public let principalClassName: String?

    /// DroppyKit ABI generation the bundle was built against.
    public let kitABI: Int

    /// Minimum DroppyKit API version the bundle requires.
    public let kitMinAPI: SemanticVersion

    /// Minimum host app version, when declared.
    public let minAppVersion: String?

    /// Every capability string the manifest declared, in declaration order.
    ///
    /// Includes strings this SDK build does not recognise: ``DropletPermission``
    /// is open, so an unknown string round-trips as itself rather than being
    /// dropped. Hosts treat anything outside ``DropletPermission/known`` as not
    /// granted, which is how a bundle built against a newer SDK loads with less
    /// capability instead of refusing to load.
    ///
    /// The 0.2.x split into `permissions` plus a separate `unknownPermissions`
    /// array is gone; recover it with
    /// `permissions.filter { !$0.isKnown }` when you need it.
    public let permissions: [DropletPermission]

    /// Deep-link aliases.
    public let urlAliases: [String]

    /// Built-in extension this bundle shadows during dual-mode, when any.
    public let replacesBuiltIn: String?

    /// The oldest macOS this droplet runs on, when it needs more than
    /// Droppy's own minimum. `nil` for every bundle built before 1.12.0.
    public let minMacOS: String?

    /// Whether this Mac's macOS is at least ``minMacOS``.
    public var runsOnThisSystem: Bool {
        minMacOS.map(Self.isSystemAtLeast) ?? true
    }

    /// Whether the running macOS is at least `version`, compared numerically.
    public static func isSystemAtLeast(_ version: String) -> Bool {
        let parts = version.split(separator: ".").map { Int($0) ?? 0 }
        let required = OperatingSystemVersion(
            majorVersion: parts.first ?? 0,
            minorVersion: parts.count > 1 ? parts[1] : 0,
            patchVersion: parts.count > 2 ? parts[2] : 0)
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(required)
    }

    /// Reads metadata from a bundle directory on disk. Opens only
    /// `Contents/Info.plist`; never touches the executable.
    public init(bundleURL: URL) throws {
        let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dictionary = plist as? [String: Any] else {
            throw DropletBundleInfoError.missingInfoPlist
        }
        try self.init(infoDictionary: dictionary)
    }

    /// Parses metadata from an Info.plist dictionary.
    ///
    /// Every gate here runs on metadata alone, before any of the bundle's code
    /// is loaded. Since DroppyKit 0.3.0 that includes the three rules
    /// ``DropletInfoPlistKey`` had only been declaring: the id's charset, the
    /// package type, and the bundle identifier.
    public init(infoDictionary: [String: Any]) throws {
        guard let rawID = infoDictionary[DropletInfoPlistKey.dropletID] as? String, !rawID.isEmpty else {
            throw DropletBundleInfoError.missingKey(DropletInfoPlistKey.dropletID)
        }
        // The id becomes a path component and a preference namespace, so it is
        // validated before anything is built out of it.
        guard DropletID.isValid(rawID) else {
            throw DropletBundleInfoError.invalidValue(DropletInfoPlistKey.dropletID)
        }
        let packageType = infoDictionary["CFBundlePackageType"] as? String ?? ""
        guard packageType == DropletInfoPlistKey.requiredPackageType else {
            throw DropletBundleInfoError.notALoadableBundle(packageType)
        }
        let expectedBundleIdentifier = DropletInfoPlistKey.expectedBundleIdentifier(for: rawID)
        let actualBundleIdentifier = infoDictionary["CFBundleIdentifier"] as? String ?? ""
        guard actualBundleIdentifier == expectedBundleIdentifier else {
            throw DropletBundleInfoError.bundleIdentifierMismatch(
                expected: expectedBundleIdentifier,
                actual: actualBundleIdentifier
            )
        }
        guard let abi = infoDictionary[DropletInfoPlistKey.kitABI] as? Int else {
            throw DropletBundleInfoError.missingKey(DropletInfoPlistKey.kitABI)
        }
        guard let rawMinAPI = infoDictionary[DropletInfoPlistKey.kitMinAPI] as? String else {
            throw DropletBundleInfoError.missingKey(DropletInfoPlistKey.kitMinAPI)
        }
        guard let minAPI = SemanticVersion(string: rawMinAPI) else {
            throw DropletBundleInfoError.invalidValue(DropletInfoPlistKey.kitMinAPI)
        }
        guard let version = infoDictionary["CFBundleShortVersionString"] as? String else {
            throw DropletBundleInfoError.missingKey("CFBundleShortVersionString")
        }
        guard DropletManifest.isReleaseVersion(version) else {
            throw DropletBundleInfoError.invalidValue("CFBundleShortVersionString")
        }

        let minAppVersion = infoDictionary[DropletInfoPlistKey.minAppVersion] as? String
        if let minAppVersion, !DropletManifest.isNumericDotted(minAppVersion) {
            throw DropletBundleInfoError.invalidValue(DropletInfoPlistKey.minAppVersion)
        }
        let minMacOS = infoDictionary[DropletInfoPlistKey.minMacOS] as? String
        if let minMacOS, !DropletManifest.isNumericDotted(minMacOS) {
            throw DropletBundleInfoError.invalidValue(DropletInfoPlistKey.minMacOS)
        }

        // Fail open on capability strings: an unrecognised one is a newer SDK's
        // capability, not a malformed manifest, and it must not stop the bundle
        // from loading with the capabilities the host does understand.
        var permissions: [DropletPermission] = []
        if let rawPermissions = infoDictionary[DropletInfoPlistKey.permissions] {
            guard let strings = rawPermissions as? [String] else {
                throw DropletBundleInfoError.invalidValue(DropletInfoPlistKey.permissions)
            }
            permissions = strings.map(DropletPermission.init(_:))
        }

        self.dropletID = DropletID(rawID)
        self.name = (infoDictionary["CFBundleName"] as? String) ?? rawID
        self.version = version
        self.bundleIdentifier = actualBundleIdentifier
        self.principalClassName = infoDictionary["NSPrincipalClass"] as? String
        self.kitABI = abi
        self.kitMinAPI = minAPI
        self.minAppVersion = minAppVersion
        self.permissions = permissions
        self.urlAliases = (infoDictionary[DropletInfoPlistKey.urlAliases] as? [String]) ?? []
        self.replacesBuiltIn = infoDictionary[DropletInfoPlistKey.Reserved.replacesBuiltIn] as? String
        self.minMacOS = minMacOS
    }
}
