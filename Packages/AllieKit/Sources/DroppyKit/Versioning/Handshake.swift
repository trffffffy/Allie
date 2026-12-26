//
//  Handshake.swift
//  DroppyKit
//
//  The range-based version handshake between a host and a .droplet bundle.
//
//  Design rule, learned the hard way: the handshake is range-based and fails
//  closed for an incompatible external bundle, never equality-based. Two
//  numbers are deliberately
//  decoupled so additive API growth never invalidates working bundles:
//
//  - ABI (integer): bumped only on binary-breaking changes to DroppyKit's
//    module interface. Hosts advertise a supported RANGE, holding the
//    previous generation for at least one stable cycle during transitions.
//    `DroppyKitBuild.supportedABIRange` is that policy expressed as code
//    rather than as prose, so a host cannot advertise `abi...abi` by accident
//    on the day the policy starts mattering.
//  - API (semver): additive surface growth. Bundles declare a minimum; the
//    host refuses only when its API is older than that minimum.
//
//  The host reads both from the bundle's Info.plist BEFORE loading any code,
//  so an incompatible bundle is rejected without ever executing.
//

import Foundation

/// Outcome of evaluating one bundle against one host.
public enum DropletCompatibilityVerdict: Equatable, Sendable {
    /// The bundle may load.
    case compatible

    /// The bundle's ABI is outside the host's supported range. The store
    /// client should resolve a published build whose ABI is in range. The
    /// host must not load or substitute an incompatible product bundle.
    case abiOutOfRange(bundleABI: Int, supported: ClosedRange<Int>)

    /// The bundle needs a newer DroppyKit API than the host has.
    case apiTooNew(bundleMinimum: SemanticVersion, host: SemanticVersion)

    /// The bundle needs a newer host app version.
    case appVersionTooLow(bundleMinimum: String, host: String)

    /// Convenience flag.
    public var isCompatible: Bool { self == .compatible }
}

/// What one host advertises to the handshake.
public struct DropletHostDescriptor: Sendable {
    /// ABI generations this host can load, as a closed range.
    public let supportedABIRange: ClosedRange<Int>

    /// The host's DroppyKit API version.
    public let apiVersion: SemanticVersion

    /// The host app's marketing version, compared numerically like the
    /// runtime manifests compare `minAppVersion`.
    public let appVersion: String

    /// Creates a descriptor.
    public init(supportedABIRange: ClosedRange<Int>, apiVersion: SemanticVersion, appVersion: String) {
        self.supportedABIRange = supportedABIRange
        self.apiVersion = apiVersion
        self.appVersion = appVersion
    }

    /// Evaluates a bundle's declared requirements against this host.
    /// Order matters for error reporting only; every gate is checked the
    /// same way regardless of order.
    public func evaluate(_ info: DropletBundleInfo) -> DropletCompatibilityVerdict {
        guard supportedABIRange.contains(info.kitABI) else {
            return .abiOutOfRange(bundleABI: info.kitABI, supported: supportedABIRange)
        }
        if apiVersion < info.kitMinAPI {
            return .apiTooNew(bundleMinimum: info.kitMinAPI, host: apiVersion)
        }
        if let minApp = info.minAppVersion,
           Self.numericVersionCompare(appVersion, isAtLeast: minApp) == false {
            return .appVersionTooLow(bundleMinimum: minApp, host: appVersion)
        }
        return .compatible
    }

    /// Numeric dotted-version comparison, mirroring the host's runtime
    /// manifest rule: split on dots, compare components as integers, and
    /// missing components count as zero. Malformed or overflowing input fails
    /// closed, so a hostile minimum cannot turn into zero and bypass the app
    /// version gate.
    public static func numericVersionCompare(_ version: String, isAtLeast minimum: String) -> Bool {
        guard let lhs = boundedNumericComponents(version),
              let rhs = boundedNumericComponents(minimum) else { return false }
        let count = max(lhs.count, rhs.count)
        for index in 0..<count {
            let l = index < lhs.count ? lhs[index] : 0
            let r = index < rhs.count ? rhs[index] : 0
            if l != r { return l > r }
        }
        return true
    }

    private static func boundedNumericComponents(_ value: String) -> [Int]? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        numbers.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty,
                  part.count <= 9,
                  part.allSatisfy(\.isASCII),
                  part.allSatisfy(\.isNumber),
                  let number = Int(part) else { return nil }
            numbers.append(number)
        }
        return numbers
    }
}
