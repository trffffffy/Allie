//
//  DropletLauncherService.swift
//  DroppyKit
//
//  Droppy's own commands, settings, droplets and content, offered to a
//  droplet that draws a launcher. The launcher lists and ranks the items
//  with its own search, runs them through the host, and shows the surfaces
//  some of them open inside its own window.
//

import Combine
import Foundation
import SwiftUI

// MARK: - Items

/// One thing Droppy offers a launcher: a command, a settings page, a
/// droplet, a note, a clipboard entry, a web answer.
///
/// Items are value snapshots. The `id` is stable for as long as the thing it
/// names exists, so a launcher can key favorites, aliases and learned
/// ranking on it; hand it back to ``DropletLauncherService/perform(itemID:actionID:query:)``
/// to run it.
public struct DropletLauncherItem: Identifiable, Hashable, Sendable {
    /// What kind of thing the item is, for grouping and for the verb a
    /// launcher shows beside it. Non-frozen: treat an unknown kind like
    /// ``command``.
    public enum Kind: String, Hashable, Sendable, CaseIterable {
        /// Something Droppy does: record, capture, open a surface.
        case command
        /// A page or a setting in Droppy's Settings.
        case setting
        /// A droplet, installed or on the Store's shelf.
        case droplet
        /// A droplet's own surface, shown in the launcher.
        case surface
        /// Something the user made in Droppy: a note, a task, an OCR result,
        /// a recording.
        case content
        /// A Droppy clipboard history entry.
        case clipboard
        /// A file on Droppy's shelf or in a File Tray.
        case shelf
        /// A web search or a web answer.
        case web
    }

    public let id: String
    public let kind: Kind
    public let title: String
    /// The second line, when the title alone does not say what it acts on.
    public let subtitle: String?
    /// The section a launcher files it under, for example "Droppy" or "Notes".
    public let section: String
    public let icon: DropletLauncherIcon
    /// Found by, never shown: other names, and for content the text it matched.
    public let keywords: [String]
    /// How well the item answers the query it came back for, as the host
    /// scored it; higher is better. Zero for catalog items.
    public let relevance: Double
    /// What can be done with it. The first action is the primary one.
    public let actions: [DropletLauncherAction]
    /// A short label at the row's trailing edge, for example "Droplet".
    public let accessoryText: String?

    public init(
        id: String,
        kind: Kind,
        title: String,
        subtitle: String? = nil,
        section: String,
        icon: DropletLauncherIcon,
        keywords: [String] = [],
        relevance: Double = 0,
        actions: [DropletLauncherAction],
        accessoryText: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.section = section
        self.icon = icon
        self.keywords = keywords
        self.relevance = relevance
        self.actions = actions
        self.accessoryText = accessoryText
    }

    /// The action Return runs.
    public var primaryAction: DropletLauncherAction? { actions.first }
}

/// How a launcher draws an item's icon.
public enum DropletLauncherIcon: Hashable, Sendable {
    /// An SF Symbol, drawn in the launcher's own symbol style.
    case symbol(String)
    /// The Finder icon of a file, folder or app.
    case file(URL)
    /// Image data (PNG), for a droplet's own icon or a thumbnail.
    case image(Data)
}

/// Something that can be done with an item.
public struct DropletLauncherAction: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String?
    public let isDestructive: Bool

    public init(id: String, title: String, systemImage: String? = nil, isDestructive: Bool = false) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.isDestructive = isDestructive
    }
}

/// What the launcher does after the host ran an action.
public enum DropletLauncherOutcome: Hashable, Sendable {
    /// Done: close the launcher.
    case dismiss
    /// Done, and the launcher stays up (a toggle, a copy the user may repeat).
    case stay
    /// Show ``DropletLauncherService/makeDetailView(itemID:context:)`` for
    /// the item inside the launcher.
    case presentDetail
    /// Nothing ran; the message says why, in a sentence.
    case failed(String)
}

/// What a detail surface is given by the launcher that shows it.
@MainActor
public struct DropletLauncherDetailContext {
    /// Closes the launcher, for a surface whose work is done.
    public let dismiss: @MainActor () -> Void
    /// The width the launcher lays the surface out at.
    public let width: CGFloat

    public init(width: CGFloat, dismiss: @escaping @MainActor () -> Void) {
        self.width = width
        self.dismiss = dismiss
    }
}

// MARK: - Service

/// Droppy's commands, settings, droplets and content, for a droplet that
/// draws a launcher.
///
/// The ``catalog`` is what Droppy lists without a query; index it with your
/// own search and it gains everything your launcher does for its own items.
/// ``search(_:)`` answers a typed query with what only Droppy can search:
/// clipboard history, notes, tasks, OCR results, the shelf and the web.
///
/// Requires the `launcher` capability. Without it, ``isAvailable`` is
/// `false`, the catalog is empty and nothing runs.
///
/// **Supported** since DroppyKit 1.12.0, Droppy 15.3: declare `minAPI` 1.12.0.
@MainActor public protocol DropletLauncherService: AnyObject {
    /// Whether this host offers anything at all.
    var isAvailable: Bool { get }

    /// Everything Droppy lists without a query.
    var catalog: [DropletLauncherItem] { get }

    /// Fires when ``catalog`` changed: a droplet was installed, a setting
    /// switched a command off.
    var catalogDidChange: AnyPublisher<Void, Never> { get }

    /// Content matching a typed query, best first. Returns quickly and never
    /// throws; an empty or cancelled query answers `[]`.
    func search(_ query: String) async -> [DropletLauncherItem]

    /// Runs an action on an item. `actionID` `nil` is the primary action.
    /// `query` is what was typed, for a web search that carries it.
    @discardableResult
    func perform(itemID: String, actionID: String?, query: String) -> DropletLauncherOutcome

    /// The surface an item opens inside the launcher, after
    /// ``perform(itemID:actionID:query:)`` answered
    /// ``DropletLauncherOutcome/presentDetail``.
    func makeDetailView(itemID: String, context: DropletLauncherDetailContext) -> AnyView?
}

/// The service a host without a launcher bridge, or a droplet without the
/// `launcher` capability, is given.
@MainActor
public final class DropletUnavailableLauncherService: DropletLauncherService {
    public init() {}

    public var isAvailable: Bool { false }
    public var catalog: [DropletLauncherItem] { [] }
    public var catalogDidChange: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    public func search(_ query: String) async -> [DropletLauncherItem] { [] }

    @discardableResult
    public func perform(itemID: String, actionID: String?, query: String) -> DropletLauncherOutcome {
        .failed("This version of Droppy has nothing to run.")
    }

    public func makeDetailView(itemID: String, context: DropletLauncherDetailContext) -> AnyView? { nil }
}
