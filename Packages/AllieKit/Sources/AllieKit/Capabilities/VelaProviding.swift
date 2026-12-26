//
//  VelaProviding.swift
//  AllieKit
//
//  First-class Vela launcher integration for droplets (1.35.0).
//
//  Droplets adopting `VelaProviding` plug directly into Droppy's
//  Vela launcher: root commands, instant and async ranked search
//  results, rich right-hand inspector previews, Cmd+K Liquid Menu actions,
//  fallback search actions, and /slash commands shared with Vela AI.
//

import AppKit
import Foundation
import SwiftUI

// MARK: - Icons & commands

/// How Vela renders an icon beside a droplet's result or command
/// (1.35.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from AllieKit 1.35.0.
public enum DropletVelaIcon: Hashable, Sendable {
    /// An SF Symbol rendered in Vela's filled symbol style.
    case symbol(String)
    /// Encoded image data (PNG or JPEG) such as an avatar, favicon, or cover.
    case image(Data)
    /// The droplet's own compiled icon from its bundle.
    case dropletIcon
}

/// A static root command a droplet registers with Vela (1.35.0).
///
/// Vela indexes these commands locally so users can invoke them
/// immediately by title, keyword, or alias, and optionally pass an inline
/// argument.
///
/// Available from AllieKit 1.35.0.
public struct DropletVelaCommand: Identifiable, Hashable, Codable, Sendable {
    /// Stable identifier unique within the droplet.
    public let id: String
    /// Sentence-case command title shown in the results list.
    public let title: String
    /// Optional secondary line describing what the command acts on.
    public let subtitle: String?
    /// Additional search terms indexed for fuzzy matching without being shown.
    public let keywords: [String]
    /// Optional short keyword trigger or alias (for example `"gh"` or `"lin"`).
    public let alias: String?
    /// SF Symbol name drawn beside the command.
    public let systemImage: String
    /// Optional placeholder shown when the command accepts an inline argument.
    public let argumentPlaceholder: String?
    /// Optional section heading. Defaults to the droplet's display name.
    public let section: String?
    /// Optional trailing keyboard shortcut hint (for example `"Cmd+Shift+L"`).
    public let shortcutHint: String?
    /// Whether the user can pin this command in Vela.
    public let isPinnedEligible: Bool

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        keywords: [String] = [],
        alias: String? = nil,
        systemImage: String = "bolt.fill",
        argumentPlaceholder: String? = nil,
        section: String? = nil,
        shortcutHint: String? = nil,
        isPinnedEligible: Bool = true
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.keywords = keywords
        self.alias = alias
        self.systemImage = systemImage
        self.argumentPlaceholder = argumentPlaceholder
        self.section = section
        self.shortcutHint = shortcutHint
        self.isPinnedEligible = isPinnedEligible
    }
}

// MARK: - Search & results

/// Query metadata passed to
/// ``VelaProviding/searchVela(query:context:)`` (1.35.0).
///
/// Available from AllieKit 1.35.0.
public struct DropletVelaSearchContext: Hashable, Sendable {
    /// Raw text currently typed in Vela's search field.
    public let rawQuery: String
    /// Lowercased, whitespace-trimmed query ready for matching.
    public let normalizedQuery: String
    /// Active scope identifier or slash-command chip, or `nil` for global search.
    public let activeScope: String?
    /// Suggested upper bound on results to return for this search pass.
    public let maxResults: Int

    /// `true` when the user has not typed a query yet.
    public var isEmptyQuery: Bool {
        normalizedQuery.isEmpty
    }

    public init(
        rawQuery: String,
        normalizedQuery: String? = nil,
        activeScope: String? = nil,
        maxResults: Int = 20
    ) {
        self.rawQuery = rawQuery
        self.normalizedQuery = normalizedQuery
            ?? rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.activeScope = activeScope
        self.maxResults = max(1, maxResults)
    }
}

/// One live result returned to Vela's results list (1.35.0).
///
/// Available from AllieKit 1.35.0.
public struct DropletVelaResult: Identifiable, Hashable, Sendable {
    /// Stable identifier passed back to previews and action callbacks.
    public let id: String
    /// Primary row title.
    public let title: String
    /// Optional secondary line beneath or beside ``title``.
    public let subtitle: String?
    /// Optional section header. Defaults to the droplet's display name.
    public let section: String?
    /// Leading icon drawn in the row.
    public let icon: DropletVelaIcon
    /// Relevance score used to rank results across providers (higher is better;
    /// `0.0` through `1.0` recommended).
    public let relevance: Double
    /// Compact metadata badges or scope chips shown on the row.
    public let badges: [String]
    /// Optional trailing shortcut hint shown beside the row.
    public let shortcutHint: String?
    /// Set to `true` when ``VelaProviding/makeVelaPreview(for:context:)``
    /// provides a right-hand inspector preview for this result.
    public let hasPreview: Bool
    /// Whether the user can pin this result in Vela.
    public let isPinnedEligible: Bool
    /// Optional string metadata carried alongside the result.
    public let metadata: [String: String]

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        section: String? = nil,
        icon: DropletVelaIcon = .dropletIcon,
        relevance: Double = 0.5,
        badges: [String] = [],
        shortcutHint: String? = nil,
        hasPreview: Bool = false,
        isPinnedEligible: Bool = false,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.section = section
        self.icon = icon
        self.relevance = relevance
        self.badges = badges
        self.shortcutHint = shortcutHint
        self.hasPreview = hasPreview
        self.isPinnedEligible = isPinnedEligible
        self.metadata = metadata
    }
}

// MARK: - Preview & actions

/// Layout and query context passed to
/// ``VelaProviding/makeVelaPreview(for:context:)`` (1.35.0).
///
/// Available from AllieKit 1.35.0.
public struct DropletVelaPreviewContext: Hashable, Sendable {
    /// Query that produced the highlighted result.
    public let query: String
    /// Identifier of the highlighted result.
    public let resultID: String
    /// Available width of Vela's right-hand inspector column, in points.
    public let width: CGFloat
    /// Active appearance of the Vela surface.
    public let colorScheme: ColorScheme

    public init(
        query: String,
        resultID: String,
        width: CGFloat = 340,
        colorScheme: ColorScheme = .dark
    ) {
        self.query = query
        self.resultID = resultID
        self.width = width
        self.colorScheme = colorScheme
    }
}

/// One action shown in Vela's Cmd+K Liquid Menu or fallback list
/// (1.35.0).
///
/// Available from AllieKit 1.35.0.
public struct DropletVelaAction: Identifiable, Hashable, Codable, Sendable {
    /// Stable action identifier passed to
    /// ``VelaProviding/performVelaAction(resultID:actionID:context:)``.
    public let id: String
    /// Sentence-case menu title.
    public let title: String
    /// Optional SF Symbol name drawn beside the title.
    public let systemImage: String?
    /// Optional keyboard chord hint displayed at the trailing edge.
    public let shortcutHint: String?
    /// Optional group label used to separate related menu items.
    public let group: String?
    /// Highlights the item as destructive in Vela's action menu.
    public let isDestructive: Bool
    /// Whether the action can currently be triggered.
    public let isEnabled: Bool

    public init(
        id: String,
        title: String,
        systemImage: String? = nil,
        shortcutHint: String? = nil,
        group: String? = nil,
        isDestructive: Bool = false,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.shortcutHint = shortcutHint
        self.group = group
        self.isDestructive = isDestructive
        self.isEnabled = isEnabled
    }
}

/// Invocation context passed to
/// ``VelaProviding/performVelaAction(resultID:actionID:context:)``
/// (1.35.0).
///
/// Available from AllieKit 1.35.0.
public struct DropletVelaActionContext: Hashable, Sendable {
    /// Query text active when the user invoked the action.
    public let query: String
    /// Active scope identifier or slash command, or `nil` for global search.
    public let activeScope: String?
    /// Raw `NSEvent.ModifierFlags` value held during invocation.
    public let modifierFlagsRawValue: UInt

    /// Modifier flags held when the user triggered the action.
    public var modifierFlags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifierFlagsRawValue)
    }

    public init(
        query: String,
        activeScope: String? = nil,
        modifierFlags: NSEvent.ModifierFlags = []
    ) {
        self.query = query
        self.activeScope = activeScope
        self.modifierFlagsRawValue = modifierFlags.rawValue
    }
}

/// What Vela should do after running a droplet's action (1.35.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from AllieKit 1.35.0.
public enum DropletVelaOutcome {
    /// Close Vela immediately.
    case dismiss
    /// Keep Vela open (for toggles, quick copies, or multi-step flows).
    case stay
    /// Copy the text to the system pasteboard and dismiss.
    case copy(String)
    /// Paste the text into the previously active app and dismiss.
    case paste(String)
    /// Push a detail view inside Vela's panel.
    case presentDetail(AnyView)
    /// Open Droppy Settings on the droplet's page, or an optional subpage id.
    case openSettings(pageID: String?)
    /// Show a brief status toast in Vela's footer.
    case toast(String)
    /// Report a readable error message without dismissing.
    case failed(String)
}

/// A `/slash` command or scope chip contributed to Vela and
/// Vela AI (1.35.0).
///
/// Available from AllieKit 1.35.0.
public struct DropletVelaSlashCommand: Identifiable, Hashable, Codable, Sendable {
    /// Stable identifier unique within the droplet.
    public let id: String
    /// Slash token without the leading `/` (for example `"linear"` or `"docs"`).
    public let command: String
    /// Sentence-case title shown in the slash command picker.
    public let title: String
    /// Optional short description shown beneath the title.
    public let subtitle: String?
    /// SF Symbol shown on the scope chip and picker row.
    public let systemImage: String
    /// Optional placeholder shown in the search field once the chip is active.
    public let argumentPlaceholder: String?
    /// Whether this slash command is also surfaced inside Vela AI.
    public let availableInAI: Bool

    public init(
        id: String,
        command: String,
        title: String,
        subtitle: String? = nil,
        systemImage: String = "command",
        argumentPlaceholder: String? = nil,
        availableInAI: Bool = true
    ) {
        self.id = id
        self.command = command.hasPrefix("/") ? String(command.dropFirst()) : command
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.argumentPlaceholder = argumentPlaceholder
        self.availableInAI = availableInAI
    }
}

// MARK: - Capability protocol

/// Adopt to contribute commands, live search results, inspector previews,
/// Cmd+K actions, fallback actions, and `/slash` commands directly into
/// Droppy's Vela launcher (1.35.0).
///
/// Every requirement has a clean default implementation, so a droplet only
/// implements the pieces it needs. Declare the `vela` capability
/// (``DropletPermission/vela``) and `kit.minAPI` `1.35.0` in
/// `droplet.json`.
///
/// - Note: Maturity: Supported. Available from AllieKit 1.35.0.
@MainActor public protocol VelaProviding: Droplet {
    /// Static root commands, aliases, custom keyword triggers, and argument specs.
    var velaCommands: [DropletVelaCommand] { get }

    /// Live search results (instant and async ranked). Cancelled automatically
    /// on new keystrokes.
    func searchVela(
        query: String,
        context: DropletVelaSearchContext
    ) async -> [DropletVelaResult]

    /// Optional rich right-hand inspector/preview pane matching Vela's
    /// split layout.
    func makeVelaPreview(
        for resultID: String,
        context: DropletVelaPreviewContext
    ) -> AnyView?

    /// Multi-action Cmd+K Liquid Menu items with keyboard chords, groups, and
    /// destructive flags.
    func velaActions(for resultID: String) -> [DropletVelaAction]

    /// Executes the primary (`actionID == nil`) or secondary Cmd+K action.
    ///
    /// When invoked from a fallback action returned by
    /// ``velaFallbackActions(for:)``, Vela passes
    /// `resultID == "__fallback__"` and supplies the active search text in
    /// `context.query`.
    func performVelaAction(
        resultID: String,
        actionID: String?,
        context: DropletVelaActionContext
    ) async -> DropletVelaOutcome

    /// Custom fallback actions offered when no primary results match (for
    /// example, "Search Linear for...").
    ///
    /// Selecting a fallback action invokes
    /// ``performVelaAction(resultID:actionID:context:)`` with
    /// `resultID == "__fallback__"`, `actionID` set to the chosen action's
    /// ``DropletVelaAction/id``, and the user's search text in
    /// `context.query`.
    func velaFallbackActions(for query: String) -> [DropletVelaAction]

    /// Optional `/slash` commands and scope chips for Vela and
    /// Vela AI.
    var velaSlashCommands: [DropletVelaSlashCommand] { get }
}

public extension VelaProviding {
    var velaCommands: [DropletVelaCommand] { [] }

    func searchVela(
        query: String,
        context: DropletVelaSearchContext
    ) async -> [DropletVelaResult] {
        []
    }

    func makeVelaPreview(
        for resultID: String,
        context: DropletVelaPreviewContext
    ) -> AnyView? {
        nil
    }

    func velaActions(for resultID: String) -> [DropletVelaAction] {
        []
    }

    func performVelaAction(
        resultID: String,
        actionID: String?,
        context: DropletVelaActionContext
    ) async -> DropletVelaOutcome {
        .dismiss
    }

    func velaFallbackActions(for query: String) -> [DropletVelaAction] {
        []
    }

    var velaSlashCommands: [DropletVelaSlashCommand] { [] }
}

// MARK: - Host service

/// Lets a droplet open, dismiss, invalidate results in, or post brief status
/// feedback to Droppy's Vela launcher (1.35.0).
///
/// Requires the `vela` capability (``DropletPermission/vela``).
/// Read it as ``DropletHost/vela``.
///
/// Available from AllieKit 1.35.0: declare `kit.minAPI` `1.35.0`.
@MainActor public protocol DropletVelaService: AnyObject {
    /// `true` when the running host supports Vela droplet integration
    /// (AllieKit 1.35.0 or newer).
    var isSupportedByHost: Bool { get }

    /// `true` while the Vela window is currently visible.
    var isOpen: Bool { get }

    /// Opens Vela, optionally pre-populating a query string and active
    /// scope chip.
    @discardableResult
    func open(query: String?, scope: String?) -> Bool

    /// Dismisses Vela if it is currently open.
    func dismiss()

    /// Tells Vela to re-index static commands and re-run the active
    /// query if Vela is open.
    func invalidateResults()

    /// Displays a transient status message in Vela's footer.
    func presentStatus(_ message: String)
}

public extension DropletVelaService {
    /// Opens Vela with no pre-populated query or scope.
    @discardableResult
    func open() -> Bool {
        open(query: nil, scope: nil)
    }

    /// Opens Vela pre-populated with `query`.
    @discardableResult
    func open(query: String?) -> Bool {
        open(query: query, scope: nil)
    }

    /// Opens Vela scoped to `scope`.
    @discardableResult
    func open(scope: String?) -> Bool {
        open(query: nil, scope: scope)
    }
}

/// Adopted by a host's workspace service when the host carries Vela
/// droplet integration (1.35.0). Droplets never adopt it; read
/// ``DropletHost/vela`` instead.
///
/// Available from AllieKit 1.35.0.
@MainActor public protocol DropletVelaHosting: AnyObject {
    /// The Vela service for the droplet this workspace service belongs to.
    var dropletVela: any DropletVelaService { get }
}

public extension DropletHost {
    /// Controls and invalidation hooks for Droppy's Vela launcher.
    /// Requires the `vela` capability (``DropletPermission/vela``).
    ///
    /// On a host older than 1.35.0, ``DropletVelaService/isSupportedByHost``
    /// is `false` and calls no-op safely.
    ///
    /// Available from AllieKit 1.35.0: declare `kit.minAPI` `1.35.0`.
    var vela: any DropletVelaService {
        (workspace as? any DropletVelaHosting)?.dropletVela
            ?? DropletUnavailableVelaService.shared
    }
}

/// What ``DropletHost/vela`` returns on a host without Vela
/// droplet integration (1.35.0).
@MainActor
public final class DropletUnavailableVelaService: DropletVelaService {
    public static let shared = DropletUnavailableVelaService()

    public init() {}

    public var isSupportedByHost: Bool { false }
    public var isOpen: Bool { false }

    @discardableResult
    public func open(query: String?, scope: String?) -> Bool { false }

    public func dismiss() {}
    public func invalidateResults() {}
    public func presentStatus(_ message: String) {}
}
