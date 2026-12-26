//
//  DropletDesktopBackdrop.swift
//  DroppyKit
//
//  Live wallpapers and SwiftUI views behind the desktop icons (1.33.0).
//
//  A droplet never creates its own desktop-level NSWindow. Droppy owns one
//  borderless, click-through window per screen right behind desktop icons,
//  picks the single active desktop wallpaper droplet from Settings, syncs a
//  static poster image to the real macOS desktop wallpaper so Mission Control,
//  Spaces, and the Lock Screen stay consistent, and pauses playback or lowers
//  frame rates centrally when the screen locks, the desktop is covered, thermal
//  pressure climbs, or the Mac switches to battery or Low Power Mode.
//

import Combine
import CoreGraphics
import Foundation
import SwiftUI

// MARK: - Displays & targeting

/// A physical display that can host a desktop backdrop (1.33.0).
///
/// Available from DroppyKit 1.33.0.
public struct DropletDesktopDisplay: Identifiable, Hashable, Sendable {
    /// CoreGraphics display identifier (`CGDirectDisplayID`).
    public let id: UInt32
    /// User-visible localized display name, such as "Built-in Retina Display".
    public let name: String
    /// Full display frame in AppKit screen coordinates.
    public let frame: CGRect
    /// Visible frame excluding the menu bar and Dock.
    public let visibleFrame: CGRect
    /// Display backing scale factor (for example, `2.0` on Retina displays).
    public let backingScaleFactor: CGFloat
    /// Whether this is currently the primary display.
    public let isMain: Bool

    public init(
        id: UInt32,
        name: String,
        frame: CGRect,
        visibleFrame: CGRect,
        backingScaleFactor: CGFloat = 2.0,
        isMain: Bool = false
    ) {
        self.id = id
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.backingScaleFactor = backingScaleFactor
        self.isMain = isMain
    }
}

/// Which display or displays a desktop backdrop operation targets (1.33.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from DroppyKit 1.33.0.
public enum DropletDesktopBackdropTarget: Hashable, Sendable {
    /// Every attached display (and any display connected later while active).
    case all
    /// The primary display only.
    case main
    /// One specific display identified by its CoreGraphics display ID.
    case display(UInt32)
}

/// How a video or poster image scales to fill a display (1.33.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from DroppyKit 1.33.0.
public enum DropletDesktopBackdropScaling: String, Hashable, Codable, Sendable, CaseIterable {
    /// Scales proportionally to cover the entire display, cropping overflow.
    case fill
    /// Scales proportionally to fit inside the display without cropping.
    case fit
    /// Stretches to fill the display bounds without preserving aspect ratio.
    case stretch
}

// MARK: - Power & pause state

/// Why Droppy has paused a desktop backdrop (1.33.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from DroppyKit 1.33.0.
public enum DropletDesktopBackdropPauseReason: String, Hashable, Sendable, CaseIterable {
    /// The macOS session is locked.
    case screenLocked
    /// The display is asleep.
    case displayAsleep
    /// The Mac is going to sleep.
    case systemAsleep
    /// The Mac is running on battery and the user enabled "Pause on battery".
    case onBattery
    /// macOS Low Power Mode or Droppy Low Battery Mode is active.
    case lowPowerMode
    /// System thermal pressure is serious or critical.
    case thermalPressure
    /// Opaque windows completely cover this display's desktop.
    case occluded
    /// A full-screen app occupies this display.
    case fullScreenApp
    /// The user paused playback manually.
    case userPaused
}

// MARK: - Content

/// A looping, muted local video rendered behind desktop icons (1.33.0).
///
/// Droppy always mutes desktop backdrop video playback and disables display
/// sleep prevention. Supply `posterURL` whenever you have a local image for the
/// wallpaper so Droppy can keep the real macOS desktop wallpaper (Lock Screen,
/// Mission Control, Spaces) visually consistent and avoid any blank flash while
/// the video decodes.
///
/// Available from DroppyKit 1.33.0.
public struct DropletDesktopBackdropVideo: Hashable, Sendable {
    /// Local `file://` URL of the video asset. Non-file URLs are refused.
    public let url: URL
    /// Scaling mode applied to the video layer and synced poster wallpaper.
    public let scaling: DropletDesktopBackdropScaling
    /// Playback speed multiplier (`1.0` is normal speed; clamped by the host).
    public let playbackRate: Double
    /// Optional local `file://` URL of a static poster image synced to the
    /// macOS desktop wallpaper and shown underneath the video layer.
    public let posterURL: URL?

    public init(
        url: URL,
        scaling: DropletDesktopBackdropScaling = .fill,
        playbackRate: Double = 1.0,
        posterURL: URL? = nil
    ) {
        self.url = url
        self.scaling = scaling
        self.playbackRate = playbackRate
        self.posterURL = posterURL
    }
}

/// Live context passed to a SwiftUI desktop backdrop view and injected into its
/// SwiftUI environment (1.33.0).
///
/// Available from DroppyKit 1.33.0.
public struct DropletDesktopBackdropContext: Equatable, Sendable {
    /// The display hosting this backdrop instance.
    public let display: DropletDesktopDisplay
    /// Whether Droppy has paused live motion on this display.
    public let isPaused: Bool
    /// The specific reasons playback is currently paused on this display.
    public let pauseReasons: Set<DropletDesktopBackdropPauseReason>
    /// User-configured maximum frame rate (frames per second, default `30`).
    /// Use this to pace `TimelineView`, shaders, or procedural animations.
    public let frameRateCap: Int

    public init(
        display: DropletDesktopDisplay,
        isPaused: Bool = false,
        pauseReasons: Set<DropletDesktopBackdropPauseReason> = [],
        frameRateCap: Int = 30
    ) {
        self.display = display
        self.isPaused = isPaused
        self.pauseReasons = pauseReasons
        self.frameRateCap = frameRateCap
    }
}

/// Content rendered inside a Droppy-owned desktop backdrop window (1.33.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from DroppyKit 1.33.0.
public enum DropletDesktopBackdropContent {
    /// A looping, muted local video rendered by Droppy behind desktop icons.
    case video(DropletDesktopBackdropVideo)
    /// A live SwiftUI view rendered behind desktop icons.
    ///
    /// - Parameters:
    ///   - id: Stable identity for this view configuration. Keeping the same
    ///     `id` across pause or display updates preserves SwiftUI `@State`.
    ///   - isTransparent: When `true`, the backdrop window stays transparent so
    ///     the underlying macOS desktop wallpaper shows through.
    ///   - posterURL: Optional local `file://` image URL synced to the real
    ///     macOS desktop wallpaper for Lock Screen, Mission Control, and Spaces.
    ///   - makeContent: View builder invoked on the main actor with the live
    ///     ``DropletDesktopBackdropContext``.
    case view(
        id: String,
        isTransparent: Bool,
        posterURL: URL?,
        makeContent: @MainActor @Sendable (DropletDesktopBackdropContext) -> AnyView
    )
}

public extension DropletDesktopBackdropContent {
    /// Convenience factory for a SwiftUI backdrop view without manually
    /// wrapping the return value in `AnyView`.
    static func swiftUI<Content: View>(
        id: String,
        isTransparent: Bool = false,
        posterURL: URL? = nil,
        @ViewBuilder makeContent: @escaping @MainActor @Sendable (DropletDesktopBackdropContext) -> Content
    ) -> DropletDesktopBackdropContent {
        .view(id: id, isTransparent: isTransparent, posterURL: posterURL) { context in
            AnyView(makeContent(context))
        }
    }
}

// MARK: - Observable state

/// Snapshot of a droplet's desktop backdrop ownership, active displays, pause
/// reasons, and frame rate cap (1.33.0).
///
/// Available from DroppyKit 1.33.0.
public struct DropletDesktopBackdropState: Equatable, Sendable {
    /// Whether this droplet is currently selected as the active desktop
    /// wallpaper droplet in Droppy Settings.
    public let isOwner: Bool
    /// Display IDs currently presenting a backdrop owned by this droplet.
    public let activeDisplayIDs: Set<UInt32>
    /// Display IDs currently paused by Droppy's power or occlusion rules.
    public let pausedDisplayIDs: Set<UInt32>
    /// Machine-wide pause reasons currently active (for example screen lock,
    /// thermal pressure, battery, or Low Power Mode).
    public let globalPauseReasons: Set<DropletDesktopBackdropPauseReason>
    /// Combined pause reasons per active display ID.
    public let pauseReasonsByDisplay: [UInt32: Set<DropletDesktopBackdropPauseReason>]
    /// User-configured maximum frame rate in frames per second (default `30`).
    public let frameRateCap: Int
    /// Currently attached displays.
    public let displays: [DropletDesktopDisplay]

    /// `true` when machine-wide pause is active or every active display is
    /// currently paused.
    public var isPaused: Bool {
        if !globalPauseReasons.isEmpty { return true }
        guard !activeDisplayIDs.isEmpty else { return false }
        return activeDisplayIDs.isSubset(of: pausedDisplayIDs)
    }

    public init(
        isOwner: Bool = false,
        activeDisplayIDs: Set<UInt32> = [],
        pausedDisplayIDs: Set<UInt32> = [],
        globalPauseReasons: Set<DropletDesktopBackdropPauseReason> = [],
        pauseReasonsByDisplay: [UInt32: Set<DropletDesktopBackdropPauseReason>] = [:],
        frameRateCap: Int = 30,
        displays: [DropletDesktopDisplay] = []
    ) {
        self.isOwner = isOwner
        self.activeDisplayIDs = activeDisplayIDs
        self.pausedDisplayIDs = pausedDisplayIDs
        self.globalPauseReasons = globalPauseReasons
        self.pauseReasonsByDisplay = pauseReasonsByDisplay
        self.frameRateCap = frameRateCap
        self.displays = displays
    }
}

// MARK: - SwiftUI Environment

private struct DroppyDesktopBackdropIsPausedKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

private struct DroppyDesktopBackdropDisplayKey: EnvironmentKey {
    static let defaultValue: DropletDesktopDisplay? = nil
}

private struct DroppyDesktopBackdropPauseReasonsKey: EnvironmentKey {
    static let defaultValue: Set<DropletDesktopBackdropPauseReason> = []
}

private struct DroppyDesktopBackdropFrameRateCapKey: EnvironmentKey {
    static let defaultValue: Int = 30
}

private struct DroppyDesktopBackdropContextKey: EnvironmentKey {
    static let defaultValue: DropletDesktopBackdropContext? = nil
}

public extension EnvironmentValues {
    /// Whether Droppy has paused live desktop backdrop rendering on this
    /// display (1.33.0).
    var droppyDesktopBackdropIsPaused: Bool {
        get { self[DroppyDesktopBackdropIsPausedKey.self] }
        set { self[DroppyDesktopBackdropIsPausedKey.self] = newValue }
    }

    /// The display hosting this desktop backdrop view, or `nil` outside a
    /// backdrop window (1.33.0).
    var droppyDesktopBackdropDisplay: DropletDesktopDisplay? {
        get { self[DroppyDesktopBackdropDisplayKey.self] }
        set { self[DroppyDesktopBackdropDisplayKey.self] = newValue }
    }

    /// The active pause reasons on this display (1.33.0).
    var droppyDesktopBackdropPauseReasons: Set<DropletDesktopBackdropPauseReason> {
        get { self[DroppyDesktopBackdropPauseReasonsKey.self] }
        set { self[DroppyDesktopBackdropPauseReasonsKey.self] = newValue }
    }

    /// User-configured maximum frame rate for live desktop backdrops, defaulting
    /// to `30` FPS (1.33.0).
    var droppyDesktopBackdropFrameRateCap: Int {
        get { self[DroppyDesktopBackdropFrameRateCapKey.self] }
        set { self[DroppyDesktopBackdropFrameRateCapKey.self] = newValue }
    }

    /// Full ``DropletDesktopBackdropContext`` for the current backdrop display
    /// (1.33.0).
    var droppyDesktopBackdropContext: DropletDesktopBackdropContext? {
        get { self[DroppyDesktopBackdropContextKey.self] }
        set { self[DroppyDesktopBackdropContextKey.self] = newValue }
    }
}

// MARK: - Service

/// Presents live wallpapers and SwiftUI views behind the desktop icons (1.33.0).
///
/// Requires the `desktop-backdrop` capability. Read it as
/// ``DropletHost/desktopBackdrop``.
///
/// Droplets can drive backdrops in two ways:
///
/// 1. **Imperative**: call ``set(_:on:)`` and ``clear(on:)`` directly when the
///    user picks a wallpaper.
/// 2. **Provider + reload**: register a per-display provider via
///    ``registerProvider(_:)`` and call ``requestReload(on:)`` whenever the
///    droplet's state changes (for example, weather or time of day). Droppy
///    also invokes the provider automatically when displays connect, resize, or
///    when the user switches to this droplet in Droppy Settings.
///
/// Only one droplet owns the desktop wallpaper at a time, chosen in Droppy
/// Settings. If another droplet is currently selected, mutating calls return
/// `false` and ``state`` reports `isOwner == false` until the user selects this
/// droplet.
///
/// Available from DroppyKit 1.33.0: declare `minAPI` 1.33.0.
@MainActor public protocol DropletDesktopBackdropService: AnyObject {
    /// Currently attached displays.
    var displays: [DropletDesktopDisplay] { get }

    /// Current ownership, active displays, pause reasons, and frame rate cap.
    var state: DropletDesktopBackdropState { get }

    /// Fires on the main actor whenever ``state`` changes: ownership flips,
    /// displays connect or resize, pause reasons change, or the frame rate cap
    /// changes in Settings.
    var stateDidChange: AnyPublisher<DropletDesktopBackdropState, Never> { get }

    /// Presents video or SwiftUI content behind desktop icons on `target`.
    ///
    /// Returns `false` if this droplet lacks `desktop-backdrop`, is not the
    /// selected desktop wallpaper owner, no matching display exists, or a video
    /// URL is not a readable local file.
    @discardableResult
    func set(_ content: DropletDesktopBackdropContent, on target: DropletDesktopBackdropTarget) -> Bool

    /// Removes this droplet's desktop backdrop from `target` displays.
    func clear(on target: DropletDesktopBackdropTarget)

    /// Registers a per-display backdrop provider, or passes `nil` to remove it.
    ///
    /// When this droplet owns the desktop backdrop, Droppy queries the provider
    /// on ``requestReload(on:)``, on display connect/resize, and when the user
    /// selects this droplet in Settings. Returning `nil` for a display clears
    /// that display's backdrop.
    func registerProvider(
        _ provider: (@MainActor @Sendable (DropletDesktopDisplay) -> DropletDesktopBackdropContent?)?
    )

    /// Re-queries the registered provider for `target` displays and updates
    /// their backdrops.
    ///
    /// Returns `false` if this droplet lacks `desktop-backdrop`, is not the
    /// active owner, or has no registered provider.
    @discardableResult
    func requestReload(on target: DropletDesktopBackdropTarget) -> Bool
}

public extension DropletDesktopBackdropService {
    /// Presents content across all attached displays.
    @discardableResult
    func set(_ content: DropletDesktopBackdropContent) -> Bool {
        set(content, on: .all)
    }

    /// Clears this droplet's backdrop from all displays.
    func clear() {
        clear(on: .all)
    }

    /// Re-queries the registered provider across all displays.
    @discardableResult
    func requestReload() -> Bool {
        requestReload(on: .all)
    }
}

/// Adopted by a host's workspace service when the host carries desktop
/// backdrops (1.33.0). Droplets never adopt it; read
/// ``DropletHost/desktopBackdrop`` instead.
///
/// Available from DroppyKit 1.33.0.
@MainActor public protocol DropletDesktopBackdropHosting: AnyObject {
    /// The desktop backdrop service for the droplet this workspace service
    /// belongs to.
    var dropletDesktopBackdrop: any DropletDesktopBackdropService { get }
}

public extension DropletHost {
    /// Live wallpapers and SwiftUI views behind the desktop icons. Requires
    /// `desktop-backdrop`.
    ///
    /// On a host older than 1.33.0, every call is refused.
    ///
    /// Available from DroppyKit 1.33.0: declare `minAPI` 1.33.0.
    var desktopBackdrop: any DropletDesktopBackdropService {
        (workspace as? any DropletDesktopBackdropHosting)?.dropletDesktopBackdrop
            ?? DropletUnavailableDesktopBackdropService.shared
    }
}

/// What ``DropletHost/desktopBackdrop`` returns on a host without desktop
/// backdrops.
@MainActor
final class DropletUnavailableDesktopBackdropService: DropletDesktopBackdropService {
    static let shared = DropletUnavailableDesktopBackdropService()

    var displays: [DropletDesktopDisplay] { [] }
    var state: DropletDesktopBackdropState { DropletDesktopBackdropState() }
    var stateDidChange: AnyPublisher<DropletDesktopBackdropState, Never> {
        Empty(completeImmediately: false).eraseToAnyPublisher()
    }

    @discardableResult
    func set(_ content: DropletDesktopBackdropContent, on target: DropletDesktopBackdropTarget) -> Bool {
        false
    }

    func clear(on target: DropletDesktopBackdropTarget) {}

    func registerProvider(
        _ provider: (@MainActor @Sendable (DropletDesktopDisplay) -> DropletDesktopBackdropContent?)?
    ) {}

    @discardableResult
    func requestReload(on target: DropletDesktopBackdropTarget) -> Bool {
        false
    }
}
