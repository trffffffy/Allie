//
//  DropletAuthoringPowerUps.swift
//  DroppyKit
//
//  ABI-1-resilient authoring power-ups for droplets (1.35.0):
//  - File Tray & Notch Shelf Quick Action drop orbs (`FileTrayActionProviding`)
//  - Clipboard history custom actions (`ClipboardActionProviding`)
//  - Transform pipeline custom file operations (`TransformActionProviding`)
//  - Lock Screen interactive card widgets (`LockScreenWidgetProviding`)
//  - Rich HUD progress & action card templates (`DropletHUDProgressTemplate`,
//    `DropletHUDActionCardTemplate`, `DropletHUDProgressHandle`)
//  - Grouped global shortcuts (`DropletShortcutGroup`, `DropletShortcutBinding`,
//    `ShortcutGroupsProviding`)
//  - iPhone Companion widget feed (`CompanionWidgetProviding`)
//

import Combine
import Foundation
import SwiftUI

// MARK: - 1. File Tray Quick Actions

/// One web link (URL plus optional human-readable title) dropped onto a
/// droplet's File Tray or Notch Shelf Quick Action (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletDroppedLink: Hashable, Codable, Sendable {
    public let url: URL
    public let title: String?

    public init(url: URL, title: String? = nil) {
        self.url = url
        self.title = title
    }
}

/// One custom Quick Action drop orb contributed to Droppy's Floating File Tray
/// and Notch Shelf (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletFileTrayAction: Identifiable, Hashable, Codable, Sendable {
    /// Stable identifier unique within the droplet.
    public let id: String
    /// Short sentence-case title shown on the Quick Action orb tooltip or sheet.
    public let title: String
    /// Optional concise summary shown in Settings and hover tips.
    public let subtitle: String?
    /// Filled SF Symbol displayed inside the drop orb.
    public let systemImage: String
    /// Uniform Type Identifier strings this action accepts (for example
    /// `["public.image", "public.pdf"]`). Empty accepts any file.
    public let supportedUTTypes: [String]
    /// Whether the action can process multiple dropped files in one batch.
    public let acceptsMultipleFiles: Bool
    /// Optional sRGB hex tint for the drop orb highlight.
    public let tintHex: String?
    /// When `true`, hovering a drag over this action tile on the collapsed
    /// notch briefly dwells and morphs the shelf open onto the droplet's shelf
    /// widget so the user can drop directly onto it.
    public let prefersExpandedShelfOnDwell: Bool

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case subtitle
        case systemImage
        case supportedUTTypes
        case acceptsMultipleFiles
        case tintHex
        case prefersExpandedShelfOnDwell
    }

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        supportedUTTypes: [String] = [],
        acceptsMultipleFiles: Bool = true,
        tintHex: String? = nil,
        prefersExpandedShelfOnDwell: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.supportedUTTypes = supportedUTTypes
        self.acceptsMultipleFiles = acceptsMultipleFiles
        self.tintHex = tintHex
        self.prefersExpandedShelfOnDwell = prefersExpandedShelfOnDwell
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle)
        self.systemImage = try container.decode(String.self, forKey: .systemImage)
        self.supportedUTTypes = try container.decodeIfPresent([String].self, forKey: .supportedUTTypes) ?? []
        self.acceptsMultipleFiles = try container.decodeIfPresent(Bool.self, forKey: .acceptsMultipleFiles) ?? true
        self.tintHex = try container.decodeIfPresent(String.self, forKey: .tintHex)
        self.prefersExpandedShelfOnDwell = try container.decodeIfPresent(
            Bool.self,
            forKey: .prefersExpandedShelfOnDwell
        ) ?? false
    }
}

/// Execution context passed to
/// ``FileTrayActionProviding/performFileTrayAction(_:context:)`` (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletFileTrayActionContext: Sendable {
    /// Identifier of the invoked Quick Action.
    public let actionID: String
    /// File URLs dropped onto the Quick Action orb.
    public let files: [URL]
    /// Web links (URL + optional title) dropped onto the Quick Action orb.
    public let links: [DropletDroppedLink]
    /// `true` when invoked from the Floating File Tray, `false` from the Notch Shelf.
    public let isFloatingTray: Bool
    /// Reports live progress (`0.0...1.0`) and optional short status text back
    /// to the host orb or HUD while work is running.
    public let reportProgress: @MainActor @Sendable (_ fraction: Double, _ status: String?) -> Void

    public init(
        actionID: String,
        files: [URL],
        links: [DropletDroppedLink] = [],
        isFloatingTray: Bool = true,
        reportProgress: @escaping @MainActor @Sendable (_ fraction: Double, _ status: String?) -> Void = { _, _ in }
    ) {
        self.actionID = actionID
        self.files = files
        self.links = links
        self.isFloatingTray = isFloatingTray
        self.reportProgress = reportProgress
    }
}

/// Result returned by ``FileTrayActionProviding/performFileTrayAction(_:context:)``
/// (1.35.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from DroppyKit 1.35.0.
public enum DropletFileTrayActionOutcome: Hashable, Sendable {
    /// Action succeeded with an optional status message.
    case completed(message: String? = nil)
    /// Replace the input files in the File Tray with the returned modified files.
    case replacedFiles([URL], message: String? = nil)
    /// Keep the original files and append the newly produced files to the File Tray.
    case appendedFiles([URL], message: String? = nil)
    /// Copy the resulting text (for example a share URL) to the pasteboard.
    case copiedText(String, message: String? = nil)
    /// The operation was cancelled cleanly.
    case cancelled
    /// The operation failed with a user-readable explanation.
    case failed(String)
}

/// Adopt to contribute custom Quick Action drop orbs to Droppy's Floating File
/// Tray and Notch Shelf (1.35.0).
///
/// Declare the `file-tray-actions` capability
/// (``DropletPermission/fileTrayActions``) and `kit.minAPI` `1.35.0`.
///
/// - Note: Maturity: Supported. Available from DroppyKit 1.35.0.
@MainActor public protocol FileTrayActionProviding: Droplet {
    /// Quick Actions offered by this droplet.
    var fileTrayActions: [DropletFileTrayAction] { get }

    /// Optional fine-grained filter called before highlighting an orb for a
    /// drag payload. Defaults to `true`.
    func canPerformFileTrayAction(_ actionID: String, for files: [URL]) -> Bool

    /// Runs the Quick Action on the dropped files.
    func performFileTrayAction(
        _ actionID: String,
        context: DropletFileTrayActionContext
    ) async -> DropletFileTrayActionOutcome
}

public extension FileTrayActionProviding {
    func canPerformFileTrayAction(_ actionID: String, for files: [URL]) -> Bool {
        !files.isEmpty
    }
}

// MARK: - 2. Clipboard Actions

/// Snapshot of one entry in Droppy's Clipboard history passed to
/// ``ClipboardActionProviding`` (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletClipboardItem: Identifiable, Hashable, Codable, Sendable {
    /// Content category of a clipboard history item.
    ///
    /// Non-frozen: switch with `@unknown default`.
    public enum Kind: String, Codable, Hashable, Sendable, CaseIterable {
        case text
        case url
        case image
        case file
        case color
        case other
    }

    public let id: String
    public let kind: Kind
    public let text: String?
    public let fileURLs: [URL]
    public let sourceAppBundleID: String?
    public let capturedAt: Date
    public let isPinned: Bool
    public let isFavorite: Bool

    public init(
        id: String,
        kind: Kind,
        text: String? = nil,
        fileURLs: [URL] = [],
        sourceAppBundleID: String? = nil,
        capturedAt: Date = Date(),
        isPinned: Bool = false,
        isFavorite: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.fileURLs = fileURLs
        self.sourceAppBundleID = sourceAppBundleID
        self.capturedAt = capturedAt
        self.isPinned = isPinned
        self.isFavorite = isFavorite
    }
}

/// One custom action offered on entries in Droppy's Clipboard panel (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletClipboardAction: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String
    /// Item kinds this action applies to. Empty matches every kind.
    public let supportedKinds: [DropletClipboardItem.Kind]
    public let shortcutHint: String?
    public let isDestructive: Bool

    public init(
        id: String,
        title: String,
        systemImage: String,
        supportedKinds: [DropletClipboardItem.Kind] = [.text],
        shortcutHint: String? = nil,
        isDestructive: Bool = false
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.supportedKinds = supportedKinds
        self.shortcutHint = shortcutHint
        self.isDestructive = isDestructive
    }
}

/// Result returned by
/// ``ClipboardActionProviding/performClipboardAction(_:on:)`` (1.35.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from DroppyKit 1.35.0.
public enum DropletClipboardActionOutcome: Hashable, Sendable {
    /// Copy the transformed text to the pasteboard.
    case copy(String)
    /// Paste the transformed text into the previously active app.
    case paste(String)
    /// Update the clipboard entry's stored text in place.
    case replaceEntry(String)
    /// Show a brief status toast.
    case toast(String)
    /// Completed with no further host action.
    case done
    /// Action failed with a user-readable message.
    case failed(String)
}

/// Adopt to contribute custom actions (formatting, translation, upload,
/// redaction) directly onto entries in Droppy's Clipboard panel (1.35.0).
///
/// Declare the `clipboard-actions` capability
/// (``DropletPermission/clipboardActions``) and `kit.minAPI` `1.35.0`.
///
/// - Note: Maturity: Supported. Available from DroppyKit 1.35.0.
@MainActor public protocol ClipboardActionProviding: Droplet {
    /// Actions offered by this droplet in the Clipboard action menu.
    var clipboardActions: [DropletClipboardAction] { get }

    /// Optional per-item predicate; defaults to matching
    /// ``DropletClipboardAction/supportedKinds``.
    func canPerformClipboardAction(_ actionID: String, on item: DropletClipboardItem) -> Bool

    /// Runs the selected action against `item`.
    func performClipboardAction(
        _ actionID: String,
        on item: DropletClipboardItem
    ) async -> DropletClipboardActionOutcome
}

public extension ClipboardActionProviding {
    func canPerformClipboardAction(_ actionID: String, on item: DropletClipboardItem) -> Bool {
        guard let action = clipboardActions.first(where: { $0.id == actionID }) else {
            return false
        }
        return action.supportedKinds.isEmpty || action.supportedKinds.contains(item.kind)
    }
}

// MARK: - 3. Transform Pipeline Actions

/// One custom file operation contributed to Droppy's Transform pipeline
/// (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletTransformOperation: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let summary: String
    public let systemImage: String
    /// Accepted Uniform Type Identifier strings. Empty accepts any file.
    public let supportedUTTypes: [String]
    /// Short description of the output produced (for example `"WebP"` or `"ZIP"`).
    public let outputDescription: String?
    /// Whether multiple files can be passed together in one batch call.
    public let acceptsBatch: Bool

    public init(
        id: String,
        title: String,
        summary: String,
        systemImage: String,
        supportedUTTypes: [String] = [],
        outputDescription: String? = nil,
        acceptsBatch: Bool = true
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.systemImage = systemImage
        self.supportedUTTypes = supportedUTTypes
        self.outputDescription = outputDescription
        self.acceptsBatch = acceptsBatch
    }
}

/// Output returned by
/// ``TransformActionProviding/performTransformOperation(_:inputs:outputDirectory:reportProgress:)``
/// (1.35.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from DroppyKit 1.35.0.
public enum DropletTransformResult: Hashable, Sendable {
    /// Produced one or more output files in `outputDirectory`.
    case produced([URL], summary: String? = nil)
    /// Completed without creating new files.
    case noChange(String? = nil)
    /// Cancelled before completion.
    case cancelled
    /// Failed with a user-readable explanation.
    case failed(String)
}

/// Adopt to contribute custom file conversions, optimizers, or packers to
/// Droppy's Transform pipeline (1.35.0).
///
/// Declare the `transform-actions` capability
/// (``DropletPermission/transformActions``) and `kit.minAPI` `1.35.0`.
///
/// - Note: Maturity: Supported. Available from DroppyKit 1.35.0.
@MainActor public protocol TransformActionProviding: Droplet {
    /// Operations offered inside Droppy's Transform UI and Settings grid.
    var transformOperations: [DropletTransformOperation] { get }

    /// Runs `operationID` on `inputs`, writing outputs under `outputDirectory`.
    func performTransformOperation(
        _ operationID: String,
        inputs: [URL],
        outputDirectory: URL,
        reportProgress: @escaping @MainActor @Sendable (_ fraction: Double, _ status: String?) -> Void
    ) async -> DropletTransformResult
}

// MARK: - 4. Interactive Lock Screen Card Widgets

/// Visual footprint of a Lock Screen widget contributed by a droplet (1.35.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from DroppyKit 1.35.0.
public enum DropletLockScreenWidgetSize: String, Codable, Hashable, Sendable, CaseIterable {
    /// Compact glanceable pill or square gauge.
    case compact
    /// Rich multi-line Lock Screen card widget.
    case card
}

/// Static descriptor for one Lock Screen card widget (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletLockScreenWidgetDescriptor: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let supportedSizes: [DropletLockScreenWidgetSize]
    public let defaultSize: DropletLockScreenWidgetSize
    /// Minimum refresh interval requested while the Lock Screen is visible.
    /// Clamped by the host to preserve battery (`>= 1` second).
    public let minimumRefreshInterval: TimeInterval

    public init(
        id: String,
        title: String,
        systemImage: String,
        supportedSizes: [DropletLockScreenWidgetSize] = [.compact, .card],
        defaultSize: DropletLockScreenWidgetSize = .card,
        minimumRefreshInterval: TimeInterval = 15
    ) {
        let normalized = supportedSizes.isEmpty ? [defaultSize] : supportedSizes
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.supportedSizes = normalized
        self.defaultSize = normalized.contains(defaultSize) ? defaultSize : normalized[0]
        self.minimumRefreshInterval = max(1, minimumRefreshInterval)
    }
}

/// Render context passed to
/// ``LockScreenWidgetProviding/makeLockScreenWidgetView(_:context:)`` (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletLockScreenWidgetContext: Hashable, Sendable {
    public let widgetID: String
    public let size: DropletLockScreenWidgetSize
    /// `true` while the display is dimmed or in reduced-activity mode.
    public let isDimmed: Bool
    /// `true` when rendered inside Settings previews or the harness.
    public let isPreview: Bool

    public init(
        widgetID: String,
        size: DropletLockScreenWidgetSize,
        isDimmed: Bool = false,
        isPreview: Bool = false
    ) {
        self.widgetID = widgetID
        self.size = size
        self.isDimmed = isDimmed
        self.isPreview = isPreview
    }
}

/// Adopt to contribute glanceable compact or rich card widgets to Droppy's
/// Lock Screen surface beyond single-line ``LockScreenStatusProviding`` strips
/// (1.35.0).
///
/// Requires the `lock-screen` capability (``DropletPermission/lockScreen``) and
/// `kit.minAPI` `1.35.0`.
///
/// - Note: Maturity: Supported. Available from DroppyKit 1.35.0.
@MainActor public protocol LockScreenWidgetProviding: Droplet {
    /// Lock Screen widgets registered by this droplet.
    var lockScreenWidgets: [DropletLockScreenWidgetDescriptor] { get }

    /// Builds the Lock Screen widget view for `widgetID`.
    func makeLockScreenWidgetView(
        _ widgetID: String,
        context: DropletLockScreenWidgetContext
    ) -> AnyView
}

// MARK: - 5. Rich HUD Progress & Action Card Templates

/// Progress visualization style for ``DropletHUDProgressTemplate`` (1.35.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from DroppyKit 1.35.0.
public enum DropletHUDProgressStyle: String, Codable, Hashable, Sendable, CaseIterable {
    /// Circular progress ring around the leading symbol.
    case ring
    /// Linear progress bar paired with percentage readout.
    case linear
}

/// Zero-boilerplate template for live progress HUDs (downloads, uploads,
/// exports, timers) rendered through Droppy's host-owned HUD surface (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletHUDProgressTemplate: Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let systemImage: String
    public let progress: Double
    public let style: DropletHUDProgressStyle
    public let trailingText: String?
    public let tint: Color?
    public let priority: DropletHUDPriority
    public let duration: TimeInterval?
    public let actions: [DropletHUDAction]

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        systemImage: String = "arrow.down.circle.fill",
        progress: Double,
        style: DropletHUDProgressStyle = .ring,
        trailingText: String? = nil,
        tint: Color? = nil,
        priority: DropletHUDPriority = .normal,
        duration: TimeInterval? = nil,
        actions: [DropletHUDAction] = []
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.progress = progress.isFinite ? min(1, max(0, progress)) : 0
        self.style = style
        self.trailingText = trailingText
        self.tint = tint
        self.priority = priority
        self.duration = duration
        self.actions = Array(actions.prefix(2))
    }

    /// Builds a host-laid-out ``DropletHUDRequest`` ready to pass to
    /// `host.hud.present(_:)`.
    public func makeRequest(isExpanded: Bool = true) -> DropletHUDRequest {
        let percent = "\(Int((progress * 100).rounded()))%"
        let resolvedTrailing = trailingText ?? percent
        let symbolName = DroppyFilledSymbol.name(systemImage)
        let accent = tint ?? AdaptiveColors.selectionBlueAuto
        let cardMessage: String? = {
            switch style {
            case .ring:
                return subtitle
            case .linear:
                let barSlots = 10
                let filled = Int((progress * Double(barSlots)).rounded())
                let bar = String(repeating: "━", count: filled) + String(repeating: "─", count: max(0, barSlots - filled))
                if let subtitle, !subtitle.isEmpty {
                    return "\(subtitle) · \(bar)"
                }
                return bar
            }
        }()

        let card = DropletHUDCard(
            title: title,
            message: cardMessage,
            art: nil,
            systemImage: symbolName,
            tint: accent,
            progress: style == .ring ? progress : nil,
            trailingText: resolvedTrailing,
            actions: actions
        )

        return DropletHUDRequest(
            id: id,
            duration: duration,
            priority: priority,
            accessibilityLabel: "\(title), \(resolvedTrailing)",
            card: card,
            isExpanded: isExpanded
        ) {
            Image(systemName: symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
                .symbolVariant(.fill)
        } trailing: {
            Text(verbatim: resolvedTrailing)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
        }
    }
}

/// Zero-boilerplate template for confirmation and quick-action HUD cards
/// (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletHUDActionCardTemplate: Sendable {
    public let id: String
    public let title: String
    public let message: String?
    public let systemImage: String
    public let tint: Color?
    public let trailingText: String?
    public let actions: [DropletHUDAction]
    public let priority: DropletHUDPriority
    public let duration: TimeInterval?

    public init(
        id: String,
        title: String,
        message: String? = nil,
        systemImage: String = "checkmark.circle.fill",
        tint: Color? = nil,
        trailingText: String? = nil,
        actions: [DropletHUDAction] = [],
        priority: DropletHUDPriority = .normal,
        duration: TimeInterval? = 5.0
    ) {
        self.id = id
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.tint = tint
        self.trailingText = trailingText
        self.actions = Array(actions.prefix(2))
        self.priority = priority
        self.duration = duration
    }

    /// Builds a host-laid-out ``DropletHUDRequest`` ready to pass to
    /// `host.hud.present(_:)`.
    public func makeRequest(isExpanded: Bool = true) -> DropletHUDRequest {
        let symbolName = DroppyFilledSymbol.name(systemImage)
        let accent = tint ?? AdaptiveColors.selectionBlueAuto
        let trailingLabel = trailingText ?? title
        let card = DropletHUDCard(
            title: title,
            message: message,
            art: nil,
            systemImage: symbolName,
            tint: accent,
            progress: nil,
            trailingText: trailingText,
            actions: actions
        )

        return DropletHUDRequest(
            id: id,
            duration: duration,
            priority: priority,
            accessibilityLabel: message.map { "\(title). \($0)" } ?? title,
            card: card,
            isExpanded: isExpanded
        ) {
            Image(systemName: symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
                .symbolVariant(.fill)
        } trailing: {
            Text(verbatim: trailingLabel)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
                .lineLimit(1)
        }
    }
}

/// Live-updating HUD handle that updates a single HUD request in place without
/// queueing duplicates (1.35.0).
///
/// Available from DroppyKit 1.35.0.
@MainActor
public final class DropletHUDProgressHandle {
    public let id: String
    private let hudService: any DropletHUDService
    private var title: String
    private var systemImage: String
    private var style: DropletHUDProgressStyle
    private var tint: Color?
    private var priority: DropletHUDPriority

    public init(
        id: String,
        hudService: any DropletHUDService,
        title: String,
        systemImage: String = "arrow.down.circle.fill",
        style: DropletHUDProgressStyle = .ring,
        tint: Color? = nil,
        priority: DropletHUDPriority = .normal
    ) {
        self.id = id
        self.hudService = hudService
        self.title = title
        self.systemImage = systemImage
        self.style = style
        self.tint = tint
        self.priority = priority
    }

    /// Updates progress (`0.0...1.0`) and optional text in place.
    @discardableResult
    public func update(
        progress: Double,
        subtitle: String? = nil,
        trailingText: String? = nil,
        title: String? = nil,
        actions: [DropletHUDAction] = []
    ) -> Bool {
        if let title { self.title = title }
        let template = DropletHUDProgressTemplate(
            id: id,
            title: self.title,
            subtitle: subtitle,
            systemImage: systemImage,
            progress: progress,
            style: style,
            trailingText: trailingText,
            tint: tint,
            priority: priority,
            duration: nil,
            actions: actions
        )
        return hudService.present(template.makeRequest(isExpanded: true))
    }

    /// Transitions the HUD into a completion state and dismisses after `dismissAfter`.
    @discardableResult
    public func complete(
        title: String? = nil,
        message: String? = nil,
        systemImage: String = "checkmark.circle.fill",
        tint: Color = .green,
        actions: [DropletHUDAction] = [],
        dismissAfter: TimeInterval = 3.0
    ) -> Bool {
        let template = DropletHUDActionCardTemplate(
            id: id,
            title: title ?? self.title,
            message: message,
            systemImage: systemImage,
            tint: tint,
            actions: actions,
            priority: priority,
            duration: dismissAfter
        )
        return hudService.present(template.makeRequest(isExpanded: true))
    }

    /// Transitions the HUD into an error state and dismisses after `dismissAfter`.
    @discardableResult
    public func fail(
        title: String? = nil,
        message: String,
        dismissAfter: TimeInterval = 4.0
    ) -> Bool {
        let template = DropletHUDActionCardTemplate(
            id: id,
            title: title ?? self.title,
            message: message,
            systemImage: "exclamationmark.triangle.fill",
            tint: .red,
            priority: priority,
            duration: dismissAfter
        )
        return hudService.present(template.makeRequest(isExpanded: true))
    }

    /// Dismisses the HUD immediately.
    public func dismiss() {
        hudService.dismiss(id: id)
    }
}

// MARK: - 6. Grouped Global Shortcuts (extending ShortcutsProviding)

/// One rebindable shortcut binding inside a ``DropletShortcutGroup`` (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletShortcutBinding: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let defaultShortcut: DropletKeyboardShortcut?
    public let currentShortcut: @MainActor @Sendable () -> DropletKeyboardShortcut?
    public let setShortcut: @MainActor @Sendable (DropletKeyboardShortcut?) -> Void
    public let reset: (@MainActor @Sendable () -> Void)?

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        defaultShortcut: DropletKeyboardShortcut? = nil,
        currentShortcut: @escaping @MainActor @Sendable () -> DropletKeyboardShortcut?,
        setShortcut: @escaping @MainActor @Sendable (DropletKeyboardShortcut?) -> Void,
        reset: (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.defaultShortcut = defaultShortcut
        self.currentShortcut = currentShortcut
        self.setShortcut = setShortcut
        self.reset = reset
    }

    /// Converts this binding into a ``DropletShortcutEntry`` consumed by
    /// Droppy's Shortcuts Settings page (``ShortcutsProviding``).
    public func asShortcutEntry(group: String? = nil) -> DropletShortcutEntry {
        let fallbackReset: (@MainActor () -> Void)? = {
            if let reset {
                return { reset() }
            }
            if let defaultShortcut {
                return { setShortcut(defaultShortcut) }
            }
            return nil
        }()

        return DropletShortcutEntry(
            id: id,
            title: title,
            subtitle: subtitle,
            group: group,
            shortcut: { currentShortcut() },
            setShortcut: { setShortcut($0) },
            reset: fallbackReset
        )
    }
}

/// Named group of shortcuts surfaced inside Droppy's Shortcuts Settings page
/// with conflict detection and user remapping (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletShortcutGroup: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let systemImage: String?
    public let bindings: [DropletShortcutBinding]

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        bindings: [DropletShortcutBinding]
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.bindings = bindings
    }

    /// Flattens this group into ``DropletShortcutEntry`` rows for
    /// ``ShortcutsProviding``.
    public var shortcutEntries: [DropletShortcutEntry] {
        bindings.map { $0.asShortcutEntry(group: title) }
    }
}

/// Convenience extension to turn a list of ``DropletShortcutGroup`` values into
/// ``DropletShortcutEntry`` rows for ``ShortcutsProviding``.
public extension Array where Element == DropletShortcutGroup {
    var shortcutEntries: [DropletShortcutEntry] {
        flatMap(\.shortcutEntries)
    }
}

/// Convenience protocol extending ``ShortcutsProviding`` with structured
/// ``DropletShortcutGroup`` declarations (1.35.0).
///
/// Droplets conforming to ``ShortcutGroupsProviding`` automatically satisfy
/// ``ShortcutsProviding/shortcutEntries`` with zero extra glue.
///
/// - Note: Maturity: Supported. Available from DroppyKit 1.35.0.
@MainActor public protocol ShortcutGroupsProviding: ShortcutsProviding {
    /// Ordered shortcut groups surfaced on Droppy's Shortcuts Settings page.
    var shortcutGroups: [DropletShortcutGroup] { get }
}

public extension ShortcutGroupsProviding {
    var shortcutEntries: [DropletShortcutEntry] {
        shortcutGroups.shortcutEntries
    }
}

// MARK: - 7. iPhone Companion Widget Feed

/// One remote quick action shown on a droplet's live card inside Droppy for
/// iPhone (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletCompanionWidgetAction: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let isDestructive: Bool

    public init(
        id: String,
        title: String,
        systemImage: String,
        isDestructive: Bool = false
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.isDestructive = isDestructive
    }
}

/// Lightweight structured widget snapshot synced over `DroppySyncKit` to
/// Droppy for iPhone (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletCompanionWidgetSnapshot: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let value: String
    public let subtitle: String?
    public let systemImage: String
    /// Optional progress fraction clamped to `0.0...1.0`.
    public let progress: Double?
    /// Optional sRGB hex tint (for example `"#1219ED"`).
    public let accentHex: String?
    /// Up to two quick actions tappable from Droppy for iPhone.
    public let actions: [DropletCompanionWidgetAction]
    public let updatedAt: Date

    public init(
        id: String,
        title: String,
        value: String,
        subtitle: String? = nil,
        systemImage: String,
        progress: Double? = nil,
        accentHex: String? = nil,
        actions: [DropletCompanionWidgetAction] = [],
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.value = value
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.progress = progress.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        self.accentHex = accentHex
        self.actions = Array(actions.prefix(2))
        self.updatedAt = updatedAt
    }
}

/// Adopt to publish lightweight structured widget snapshots and 1-2 quick
/// actions to Droppy for iPhone over `DroppySyncKit` (1.35.0).
///
/// Declare the `companion-widgets` capability
/// (``DropletPermission/companionWidgets``) and `kit.minAPI` `1.35.0`.
///
/// - Note: Maturity: Supported. Available from DroppyKit 1.35.0.
@MainActor public protocol CompanionWidgetProviding: Droplet {
    /// Current Companion widget snapshot, or `nil` when nothing should appear
    /// on iPhone. Publish on the main actor.
    var companionWidgetSnapshot: AnyPublisher<DropletCompanionWidgetSnapshot?, Never> { get }

    /// Handles a quick action tapped by the user in Droppy for iPhone.
    func performCompanionWidgetAction(_ actionID: String) async
}

public extension CompanionWidgetProviding {
    func performCompanionWidgetAction(_ actionID: String) async {}
}
