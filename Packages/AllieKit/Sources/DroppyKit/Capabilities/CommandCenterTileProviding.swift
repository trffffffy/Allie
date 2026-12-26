//
//  CommandCenterTileProviding.swift
//  DroppyKit
//
//  Native multi-size Command Center tiles, island compact widgets, detail
//  popovers, and live menu-bar status readouts for droplets (1.35.0).
//

import Combine
import Foundation
import SwiftUI

// MARK: - Identifiers & sizes

/// Stable identifier for one Command Center tile contributed by a droplet
/// (1.35.0).
///
/// Open string-backed identifier, matching ``ShelfWidgetID`` and
/// ``ExpandedSurfaceID``. Unique within the droplet; the host namespaces it
/// with the droplet's ``DropletID`` when persisting layouts.
///
/// Available from DroppyKit 1.35.0.
public struct DropletCommandCenterTileID: RawRepresentable, Hashable, Codable, Sendable,
                                          ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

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
}

/// Grid footprint of a Command Center tile on Droppy's 4-column grid (1.35.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from DroppyKit 1.35.0.
public enum DropletCommandCenterTileSize: String, Codable, Hashable, Sendable, CaseIterable {
    /// 1x1 square tile (glyph toggle or quick action).
    case small
    /// 2x1 horizontal tile (icon, title, value, or horizontal slider).
    case wide
    /// 1x2 vertical tile (vertical slider or stacked control card).
    case tall
    /// 2x2 square card (live metric with sparkline or rich control).
    case large
    /// 4x1 full-width banner strip (readout bar or quick actions).
    case banner
    /// 4x2 full-width mini widget or interactive list.
    case hero

    /// Number of grid columns spanned on the 4-column Command Center grid.
    public var columns: Int {
        switch self {
        case .small, .tall: return 1
        case .wide, .large: return 2
        case .banner, .hero: return 4
        }
    }

    /// Number of grid rows spanned.
    public var rows: Int {
        switch self {
        case .small, .wide, .banner: return 1
        case .tall, .large, .hero: return 2
        }
    }

    /// Human-readable sentence-case size name for menus and simulators.
    public var displayName: String {
        switch self {
        case .small: return "Small (1x1)"
        case .wide: return "Wide (2x1)"
        case .tall: return "Tall (1x2)"
        case .large: return "Large (2x2)"
        case .banner: return "Banner (4x1)"
        case .hero: return "Hero (4x2)"
        }
    }

    /// Standard Command Center frame size in points (`78pt` cells, `8pt` grid
    /// spacing, `336pt` full width).
    public var frameSize: CGSize {
        let cell: CGFloat = 78
        let gap: CGFloat = 8
        let fullWidth: CGFloat = 336
        let width = columns == 4
            ? fullWidth
            : CGFloat(columns) * cell + CGFloat(columns - 1) * gap
        let height = CGFloat(rows) * cell + CGFloat(rows - 1) * gap
        return CGSize(width: width, height: height)
    }
}

/// Where the host is rendering a Command Center tile (1.35.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from DroppyKit 1.35.0.
public enum DropletCommandCenterTileRenderTarget: Hashable, Codable, Sendable {
    /// Inside the Command Center 4-column grid at the specified footprint.
    case tile(DropletCommandCenterTileSize)
    /// As a compact side widget alongside Droppy's Dynamic Island / notch.
    case islandCompact
}

// MARK: - Descriptors, contexts & live status

/// Static metadata describing one tile registered in Droppy's
/// `CommandCenterTileRegistry` (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletCommandCenterTileDescriptor: Identifiable, Hashable, Codable, Sendable {
    /// Stable tile identifier unique within the droplet.
    public let id: DropletCommandCenterTileID
    /// Sentence-case tile title shown in the gallery and edit mode.
    public let title: String
    /// Optional concise description shown in the tile gallery.
    public let subtitle: String?
    /// SF Symbol name representing the tile in the gallery and edit chrome.
    public let systemImage: String
    /// Ordered sizes the user can step through in Edit Mode.
    public let supportedSizes: [DropletCommandCenterTileSize]
    /// Initial size used when the user adds this tile.
    public let defaultSize: DropletCommandCenterTileSize
    /// Whether this tile can also render as an `.islandCompact` side widget.
    public let supportsIslandCompact: Bool
    /// Whether tapping or expanding this tile can present a Liquid Glass detail
    /// popover via ``CommandCenterTileProviding/makeCommandCenterDetailPopover(_:context:)``.
    public let supportsDetailPopover: Bool
    /// Default persisted per-tile key/value options preserved across restarts.
    public let defaultOptions: [String: String]

    public init(
        id: DropletCommandCenterTileID,
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        supportedSizes: [DropletCommandCenterTileSize] = [.small, .wide],
        defaultSize: DropletCommandCenterTileSize = .wide,
        supportsIslandCompact: Bool = false,
        supportsDetailPopover: Bool = false,
        defaultOptions: [String: String] = [:]
    ) {
        let normalizedSizes = supportedSizes.isEmpty ? [defaultSize] : supportedSizes
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.supportedSizes = normalizedSizes
        self.defaultSize = normalizedSizes.contains(defaultSize) ? defaultSize : normalizedSizes[0]
        self.supportsIslandCompact = supportsIslandCompact
        self.supportsDetailPopover = supportsDetailPopover
        self.defaultOptions = defaultOptions
    }
}

/// Render context passed to
/// ``CommandCenterTileProviding/makeCommandCenterTileView(_:context:)``
/// (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletCommandCenterTileContext: Sendable {
    /// Identifier of the tile being rendered.
    public let tileID: DropletCommandCenterTileID
    /// Render target (grid tile size or `.islandCompact`).
    public let target: DropletCommandCenterTileRenderTarget
    /// `true` while Command Center is in Edit Mode (disable interactive taps
    /// and show clean edit layout).
    public let isEditing: Bool
    /// `true` while the panel or surface is visible and live updates should run.
    public let isLive: Bool
    /// `true` when rendered as a static preview inside the tile gallery or
    /// Settings.
    public let isPreview: Bool
    /// Per-tile persisted string options stored with the user's layout JSON.
    public let options: [String: String]
    /// Requests that the host present this tile's Liquid Glass detail popover.
    public let openDetail: @MainActor @Sendable () -> Void
    /// Dismisses the Command Center panel (for example after launching an action).
    public let dismissPanel: @MainActor @Sendable () -> Void
    /// Updates or removes (`nil`) one persisted option key on this tile instance.
    public let updateOption: @MainActor @Sendable (_ key: String, _ value: String?) -> Void

    /// Grid size when ``target`` is `.tile(size)`, or `nil` for `.islandCompact`.
    public var size: DropletCommandCenterTileSize? {
        switch target {
        case .tile(let size): return size
        case .islandCompact: return nil
        }
    }

    /// `true` when rendering inside an island compact side slot.
    public var isIslandCompact: Bool {
        if case .islandCompact = target { return true }
        return false
    }

    public init(
        tileID: DropletCommandCenterTileID,
        target: DropletCommandCenterTileRenderTarget,
        isEditing: Bool = false,
        isLive: Bool = true,
        isPreview: Bool = false,
        options: [String: String] = [:],
        openDetail: @escaping @MainActor @Sendable () -> Void = {},
        dismissPanel: @escaping @MainActor @Sendable () -> Void = {},
        updateOption: @escaping @MainActor @Sendable (_ key: String, _ value: String?) -> Void = { _, _ in }
    ) {
        self.tileID = tileID
        self.target = target
        self.isEditing = isEditing
        self.isLive = isLive
        self.isPreview = isPreview
        self.options = options
        self.openDetail = openDetail
        self.dismissPanel = dismissPanel
        self.updateOption = updateOption
    }
}

/// Context passed to
/// ``CommandCenterTileProviding/makeCommandCenterDetailPopover(_:context:)``
/// (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletCommandCenterDetailContext: Sendable {
    /// Identifier of the tile whose detail popover is being shown.
    public let tileID: DropletCommandCenterTileID
    /// Persisted per-tile options for this tile instance.
    public let options: [String: String]
    /// Available width of the detail popover over Command Center, in points.
    public let width: CGFloat
    /// Closes the detail popover and returns to the Command Center grid.
    public let dismissDetail: @MainActor @Sendable () -> Void
    /// Dismisses the entire Command Center panel.
    public let dismissPanel: @MainActor @Sendable () -> Void
    /// Updates or removes (`nil`) one persisted option key on this tile instance.
    public let updateOption: @MainActor @Sendable (_ key: String, _ value: String?) -> Void

    public init(
        tileID: DropletCommandCenterTileID,
        options: [String: String] = [:],
        width: CGFloat = 336,
        dismissDetail: @escaping @MainActor @Sendable () -> Void = {},
        dismissPanel: @escaping @MainActor @Sendable () -> Void = {},
        updateOption: @escaping @MainActor @Sendable (_ key: String, _ value: String?) -> Void = { _, _ in }
    ) {
        self.tileID = tileID
        self.options = options
        self.width = width
        self.dismissDetail = dismissDetail
        self.dismissPanel = dismissPanel
        self.updateOption = updateOption
    }
}

/// Compact live readout displayed beside Droppy's single menu bar icon
/// (1.35.0).
///
/// Keep emissions at 1 Hz or slower; Droppy rate-limits rapid bursts to protect
/// battery and menu bar readability.
///
/// Available from DroppyKit 1.35.0.
public struct DropletCommandCenterLiveStatus: Hashable, Codable, Sendable {
    /// Short readout text (for example `"24:13"` or `"72%"`).
    public let text: String
    /// Optional SF Symbol drawn beside ``text``.
    public let systemImage: String?
    /// Optional VoiceOver label; defaults to ``text`` when `nil`.
    public let accessibilityLabel: String?
    /// Optional sRGB hex tint (for example `"#1219ED"`). `nil` uses system label ink.
    public let tintHex: String?

    public init(
        text: String,
        systemImage: String? = nil,
        accessibilityLabel: String? = nil,
        tintHex: String? = nil
    ) {
        self.text = text
        self.systemImage = systemImage
        self.accessibilityLabel = accessibilityLabel
        self.tintHex = tintHex
    }
}

// MARK: - Capability protocol

/// Adopt to contribute native multi-size tiles, `.islandCompact` side widgets,
/// Liquid Glass detail popovers, and optional menu bar status readouts to
/// Droppy's Command Center (1.35.0).
///
/// Use DroppyKit's house tile templates (``DropletCommandCenterToggleTile``,
/// ``DropletCommandCenterSliderTile``, ``DropletCommandCenterMetricTile``,
/// ``DropletCommandCenterActionTile``, ``DropletCommandCenterListTile``) so
/// your tiles match Droppy's Command Center visually in both Light and Dark Mode.
///
/// Declare the `command-center` capability (``DropletPermission/commandCenter``)
/// and `kit.minAPI` `1.35.0` in `droplet.json`.
///
/// - Note: Maturity: Supported. Available from DroppyKit 1.35.0.
@MainActor public protocol CommandCenterTileProviding: Droplet {
    /// Tile descriptors registered directly into `CommandCenterTileRegistry`.
    var commandCenterTiles: [DropletCommandCenterTileDescriptor] { get }

    /// Renders a tile for `.tile(size)` or `.islandCompact`, obeying
    /// `isEditing`, `isLive`, and `isPreview`.
    func makeCommandCenterTileView(
        _ tileID: DropletCommandCenterTileID,
        context: DropletCommandCenterTileContext
    ) -> AnyView

    /// Optional Liquid Glass detail popover opened over the Command Center panel.
    func makeCommandCenterDetailPopover(
        _ tileID: DropletCommandCenterTileID,
        context: DropletCommandCenterDetailContext
    ) -> AnyView?

    /// Optional live status readout (at most 1 Hz) beside Droppy's menu bar icon.
    var commandCenterLiveStatus: AnyPublisher<DropletCommandCenterLiveStatus?, Never> { get }
}

public extension CommandCenterTileProviding {
    func makeCommandCenterDetailPopover(
        _ tileID: DropletCommandCenterTileID,
        context: DropletCommandCenterDetailContext
    ) -> AnyView? {
        nil
    }

    var commandCenterLiveStatus: AnyPublisher<DropletCommandCenterLiveStatus?, Never> {
        Empty(completeImmediately: false).eraseToAnyPublisher()
    }
}

// MARK: - Host service

/// Lets a droplet open, dismiss, or refresh its tiles in Droppy's Command Center
/// (1.35.0).
///
/// Requires the `command-center` capability (``DropletPermission/commandCenter``).
/// Read it as ``DropletHost/commandCenter``.
///
/// Available from DroppyKit 1.35.0: declare `kit.minAPI` `1.35.0`.
@MainActor public protocol DropletCommandCenterService: AnyObject {
    /// `true` when the running host supports Command Center tile droplets
    /// (DroppyKit 1.35.0 or newer).
    var isSupportedByHost: Bool { get }

    /// `true` while the Command Center panel is currently visible.
    var isPanelOpen: Bool { get }

    /// Opens the Command Center panel.
    func openPanel()

    /// Dismisses the Command Center panel.
    func dismissPanel()

    /// Asks the host to re-read ``CommandCenterTileProviding/commandCenterTiles``
    /// and refresh mounted tile views.
    func reloadTiles()

    /// Opens the Command Center panel directly on the detail popover for `tileID`.
    func openDetail(for tileID: DropletCommandCenterTileID)

    /// Re-evaluates the droplet's live menu bar status readout.
    func invalidateLiveStatus()
}

/// Adopted by a host's workspace service when the host carries Command Center
/// tile integration (1.35.0). Droplets never adopt it; read
/// ``DropletHost/commandCenter`` instead.
///
/// Available from DroppyKit 1.35.0.
@MainActor public protocol DropletCommandCenterHosting: AnyObject {
    /// The Command Center service for the droplet this workspace service belongs to.
    var dropletCommandCenter: any DropletCommandCenterService { get }
}

public extension DropletHost {
    /// Controls and invalidation hooks for Droppy's Command Center panel.
    /// Requires the `command-center` capability (``DropletPermission/commandCenter``).
    ///
    /// On a host older than 1.35.0, ``DropletCommandCenterService/isSupportedByHost``
    /// is `false` and calls no-op safely.
    ///
    /// Available from DroppyKit 1.35.0: declare `kit.minAPI` `1.35.0`.
    var commandCenter: any DropletCommandCenterService {
        (workspace as? any DropletCommandCenterHosting)?.dropletCommandCenter
            ?? DropletUnavailableCommandCenterService.shared
    }
}

/// What ``DropletHost/commandCenter`` returns on a host without Command Center
/// tile droplet integration (1.35.0).
@MainActor
public final class DropletUnavailableCommandCenterService: DropletCommandCenterService {
    public static let shared = DropletUnavailableCommandCenterService()

    public init() {}

    public var isSupportedByHost: Bool { false }
    public var isPanelOpen: Bool { false }

    public func openPanel() {}
    public func dismissPanel() {}
    public func reloadTiles() {}
    public func openDetail(for tileID: DropletCommandCenterTileID) {}
    public func invalidateLiveStatus() {}
}
