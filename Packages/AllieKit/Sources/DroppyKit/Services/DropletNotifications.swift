//
//  DropletNotifications.swift
//  DroppyKit
//
//  Notifications a droplet posts into Droppy's own banner stack (1.23.0).
//
//  A HUD is a moment of status in the notch: "Copied", a volume level, a
//  download ring. A notification is a message for the user: a price alert, a
//  break reminder, a build that failed. Until 1.23.0 a droplet had only the
//  HUD for both, so every alert was a HUD card that replaced, or was replaced
//  by, every other one. A notification is data instead, and it joins the
//  banner stack Droppy draws for Messages, Mail and every other app: its rows,
//  its counts, its queue, its Focus rules and its motion.
//

import Combine
import Foundation

/// One button under a droplet notification (1.23.0).
///
/// Available from DroppyKit 1.23.0.
public struct DropletNotificationAction: Sendable, Equatable, Identifiable {
    /// Stable id, unique within the notification. Comes back in
    /// ``DropletNotificationEvent/action(id:actionID:)``.
    public let id: String
    /// The button's title, sentence case, a word or two.
    public let title: String

    /// Creates an action.
    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

/// A notification a droplet posts into Droppy's banner stack (1.23.0).
///
/// Data only: Droppy draws the row with its own banner layout, avatar, type
/// and buttons, exactly as it draws a notification from any app. The leading
/// image is your droplet's icon unless you name an SF Symbol, which Droppy
/// draws on a tile in the icon's place.
///
/// Available from DroppyKit 1.23.0.
public struct DropletNotification: Sendable, Equatable {
    /// Stable id. Posting again with the same id replaces the notification
    /// in place, on screen or waiting, the way a follow-up message updates
    /// its row.
    public let id: String
    /// Groups notifications into one row: a second notification with the
    /// same thread replaces the row's message and raises its count, the way
    /// Droppy stacks a conversation. `nil` keeps every notification its own
    /// row.
    public let threadID: String?
    /// The row's title, one line.
    public let title: String
    /// The message under the title, or `nil`. Hidden when the user turned off
    /// notification previews.
    public let body: String?
    /// An SF Symbol to draw in the icon's place, or `nil` for your droplet's
    /// icon.
    public let systemImage: String?
    /// Up to two buttons under the row. Droppy draws the first two and
    /// ignores the rest. A click comes back as
    /// ``DropletNotificationEvent/action(id:actionID:)`` and takes the row
    /// away.
    public let actions: [DropletNotificationAction]

    /// Creates a notification.
    public init(
        id: String,
        threadID: String? = nil,
        title: String,
        body: String? = nil,
        systemImage: String? = nil,
        actions: [DropletNotificationAction] = []
    ) {
        self.id = id
        self.threadID = threadID
        self.title = title
        self.body = body
        self.systemImage = systemImage
        self.actions = Array(actions.prefix(2))
    }
}

/// What happened to a notification a droplet posted (1.23.0).
///
/// Available from DroppyKit 1.23.0.
public enum DropletNotificationEvent: Sendable, Equatable {
    /// The notification's row came on screen.
    case shown(id: String)
    /// The user clicked the row itself. The banner closes.
    case opened(id: String)
    /// The user clicked one of the row's buttons. The row leaves.
    case action(id: String, actionID: String)
    /// The row left the screen for any other reason: its time ran out, the
    /// user swiped it away, a newer post took its row, or you withdrew it.
    case dismissed(id: String)
}

/// Posts notifications into Droppy's own banner stack (1.23.0).
///
/// Requires the `notch-banner` capability. Read it as
/// ``DropletHost/notifications``.
///
/// What Droppy does with a post, so you do not have to:
///
/// - It waits its turn. Banners queue first in, first out behind whatever
///   holds the notch (a system HUD, another banner, an open shelf), and
///   several arriving together stack as rows under one banner.
/// - It respects the user. Focus silences it the way it silences every app's
///   banners, "Show previews" hides its body, and the user can turn your
///   droplet's notifications off on its page in Settings.
/// - It is bounded. A handful of new posts a minute; past that, posts are
///   refused until the minute is up.
///
/// Available from DroppyKit 1.23.0: declare `minAPI` 1.23.0.
@MainActor public protocol DropletNotificationService: AnyObject {
    /// Posts a notification. Returns `false` when Droppy refused it: the
    /// droplet lacks `notch-banner`, the user turned its notifications off,
    /// Focus is silencing banners, or it is over its budget. `true` means it
    /// is on screen or waiting in the queue.
    @discardableResult
    func post(_ notification: DropletNotification) -> Bool

    /// Takes one of this droplet's notifications away, on screen or waiting.
    /// Does nothing for an id that is neither.
    func withdraw(id: String)

    /// Takes every one of this droplet's notifications away.
    func withdrawAll()

    /// What happened to this droplet's notifications, on the main actor.
    var events: AnyPublisher<DropletNotificationEvent, Never> { get }
}

/// Adopted by a host's HUD service when the host carries droplet
/// notifications (1.23.0). Droplets never adopt it; read
/// ``DropletHost/notifications`` instead.
///
/// Available from DroppyKit 1.23.0.
@MainActor public protocol DropletNotificationHosting: AnyObject {
    /// The notification service for the droplet this HUD service belongs to.
    var dropletNotifications: any DropletNotificationService { get }
}

public extension DropletHost {
    /// Notifications in Droppy's banner stack. Requires `notch-banner`.
    ///
    /// On a host that does not carry droplet notifications, every post is
    /// refused.
    ///
    /// Available from DroppyKit 1.23.0: declare `minAPI` 1.23.0.
    var notifications: any DropletNotificationService {
        (hud as? any DropletNotificationHosting)?.dropletNotifications
            ?? DropletUnavailableNotificationService.shared
    }
}

/// What ``DropletHost/notifications`` returns on a host without them.
@MainActor
final class DropletUnavailableNotificationService: DropletNotificationService {
    static let shared = DropletUnavailableNotificationService()

    @discardableResult
    func post(_ notification: DropletNotification) -> Bool { false }
    func withdraw(id: String) {}
    func withdrawAll() {}
    var events: AnyPublisher<DropletNotificationEvent, Never> {
        Empty(completeImmediately: false).eraseToAnyPublisher()
    }
}
