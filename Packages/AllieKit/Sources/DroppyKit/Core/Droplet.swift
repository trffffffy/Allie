//
//  Droplet.swift
//  DroppyKit
//
//  The two root protocols of every .droplet bundle: the Objective-C visible
//  principal class the loader instantiates, and the Swift droplet object it
//  vends.
//

import Foundation

/// Principal object of every .droplet bundle.
///
/// The loader resolves this class through `NSPrincipalClass` in the bundle's
/// Info.plist, so it is an `@objc` protocol and the conforming class must be
/// an `NSObject` subclass exposed under a stable Objective-C name:
///
/// ```swift
/// @objc(WorldClockPrincipal)
/// public final class WorldClockPrincipal: NSObject, DropletPrincipal {
///     public func makeDroplet() -> AnyObject { WorldClockDroplet() }
/// }
/// ```
///
/// `makeDroplet()` returns `AnyObject` rather than `any Droplet` because
/// Objective-C protocol members cannot carry Swift-only protocol types. The
/// returned object MUST conform to ``Droplet``; the loader casts and refuses
/// the bundle if the cast fails.
///
/// ``makeDroplet()`` is `@MainActor` since DroppyKit 0.3.0, because the object
/// it returns is: ``Droplet`` is main-actor isolated, so constructing one from
/// a nonisolated factory would not compile. The isolation is on that one
/// member rather than on the protocol, so `init()` stays nonisolated and
/// `NSObject`'s inherited initializer keeps satisfying it. A principal that
/// declares nothing but `makeDroplet()` needs no changes.
@objc public protocol DropletPrincipal: NSObjectProtocol {
    /// The loader creates the principal with a plain `init()`. Keep it cheap:
    /// real work belongs in ``Droplet/activate(host:)``.
    init()

    /// Creates the droplet object. Called exactly once per load, on the main
    /// actor. The result must conform to ``Droplet``.
    @MainActor func makeDroplet() -> AnyObject
}

/// The runtime object representing one droplet inside the host process.
///
/// A droplet is created once per launch (via ``DropletPrincipal/makeDroplet()``)
/// and activated when it is installed, enabled, and not removed. Capabilities
/// beyond the base lifecycle are discovered by conditional cast to the optional
/// capability protocols (``ShelfWidgetProviding``, ``SettingsPaneProviding``,
/// ``LiveActivityProviding``, and the rest).
///
/// Droplets run in-process on the main actor and share fate with the host app.
/// There is no sandbox between a droplet and Droppy; the store is
/// review-and-sign precisely because of that. Keep `activate` fast and never
/// block the main thread. Synchronous activation cannot be interrupted by the
/// host. Start expensive work asynchronously and cancel it in `deactivate`.
///
/// The protocol is `@MainActor`, which states in the type system what the
/// paragraph above states in prose. Every capability protocol refines
/// ``Droplet`` and shares that isolation, so a droplet builds its
/// model in `activate(host:)` on the same actor its view factories run on and
/// needs no `MainActor.assumeIsolated` anywhere. Before DroppyKit 0.3.0 the
/// lifecycle was nonisolated while the view factories were not, and every
/// droplet paid for the mismatch with an escape hatch that did not compile in
/// Swift 6 language mode.
///
/// Since 0.4.0 every capability protocol spells `@MainActor` explicitly
/// rather than relying on inference from the refinement. The isolation is
/// identical either way inside this module; the difference is at the module
/// boundary. This module compiles in Swift 5 language mode, and a Swift 5
/// module does not export inference-derived protocol isolation, so a droplet
/// compiled with `-swift-version 6` saw the refining protocols' requirements
/// as nonisolated and its own main-actor witnesses were rejected as
/// conformance-isolation errors. The explicit attribute is serialized and
/// printed in the generated interface, which makes every capability protocol
/// adoptable from Swift 6 language mode.
@MainActor
public protocol Droplet: AnyObject {
    /// Stable identifier. Must equal the `DroppyDropletID` Info.plist key and
    /// the store manifest id.
    ///
    /// Nonisolated so the loader can read it during the identity cross-check
    /// before the droplet is fully constructed, and from whatever context the
    /// bundle boundary hands it back on.
    nonisolated static var id: DropletID { get }

    /// Called once per launch when the droplet is installed, enabled, and not
    /// removed, after the host's own managers are up. Store the `host` value;
    /// it is the only sanctioned way to reach host functionality.
    ///
    /// Throwing from `activate` marks the droplet failed for this session; the
    /// host calls `deactivate` to clean up partial activation and restores its
    /// built-in twin while one exists.
    func activate(host: DropletHost) throws

    /// Called when activation fails or the user disables or removes the droplet.
    /// Must be safe after partial activation and on repeated calls. Tear down timers,
    /// observers, windows, and registered shortcuts. Code stays mapped until
    /// relaunch (Swift cannot unload); after `deactivate` the droplet must be
    /// inert.
    func deactivate()

    /// Veto gate shown before removal, mirroring the existing droplet removal
    /// semantics in Droppy. Return `false` to cancel removal (for example when
    /// removal mid-operation would leave the system in a bad state).
    /// Defaults to `true`.
    func prepareForRemoval() -> Bool
}

public extension Droplet {
    /// Instance-side convenience for the static identifier. Nonisolated,
    /// matching ``Droplet/id-swift.type.property``.
    nonisolated var id: DropletID { Self.id }

    func prepareForRemoval() -> Bool { true }
}
