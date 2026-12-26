//
//  SettingsPaneProviding.swift
//  DroppyKit
//

import SwiftUI

/// Where a settings pane is being presented.
public enum SettingsPanePresentation: Sendable {
    /// The droplet's detail page inside the Droplets shop.
    case dropletDetail
    /// Embedded inside another settings surface (for example a shelf widget's
    /// full settings sheet). Panes should omit their own page chrome here.
    case embedded
    /// A development harness outside Droppy.
    case harness
}

/// Context passed to ``SettingsPaneProviding/makeSettingsPane(context:)``.
public struct SettingsPaneContext: Sendable {
    /// The surface presenting the pane.
    public let presentation: SettingsPanePresentation

    /// Width the host lays the pane out at, when known. Panes should fill the
    /// proposed width and never hardcode their own.
    public let preferredContentWidth: CGFloat?

    /// Creates a context. Constructed by hosts, read by droplets.
    public init(presentation: SettingsPanePresentation, preferredContentWidth: CGFloat? = nil) {
        self.presentation = presentation
        self.preferredContentWidth = preferredContentWidth
    }
}

/// One entry the host's settings search can surface for a droplet.
public struct SettingsSearchEntry: Sendable {
    /// User-visible title, sentence case.
    public let title: String

    /// Extra match keywords beyond the title words.
    public let keywords: [String]

    /// Optional anchor the pane can scroll to when opened from search.
    ///
    /// Not honoured yet: Droppy has no modifier your pane's rows can wear
    /// it with, so a search result opens your droplet's page at its top.
    public let anchorID: String?

    /// Creates a search entry.
    public init(title: String, keywords: [String] = [], anchorID: String? = nil) {
        self.title = title
        self.keywords = keywords
        self.anchorID = anchorID
    }
}

/// Adopt to contribute a settings pane to the Droplets shop detail page and to
/// embedded settings surfaces.
///
/// Root a pane in ``DropletSettingsPane`` and build it from the DroppyKit
/// settings kit (``DropletSettingsCard``, ``DropletToggleRow``,
/// ``settingsUnifiedPickerRow(title:subtitle:icon:iconColor:options:accessibilityLabel:groupPosition:isEnabled:isSelected:action:content:)``
/// and friends) so it renders as the native grouped form Droppy's own
/// settings pages are built from. See <doc:SettingsPanes>.
///
/// - Important: Droppy draws the top of your droplet's page itself: your icon,
///   your name, your summary and the maker badge. Start the pane with its
///   first setting. Never open it with a card, hero or title carrying your
///   icon or your name: it shows twice. The Droplet Store's validator refuses
///   a pane that does.
///
/// - Note: Maturity: Stable. Covered by the 1.0 compatibility promise.
///   Host support: mounted. Your pane is the body of your droplet's own
///   page in Droppy's Settings, under the same hero and chrome one of
///   Droppy's own gets. See <doc:HostSupport>.
@MainActor public protocol SettingsPaneProviding: Droplet {
    /// Builds the settings pane. Called on demand; may be called multiple
    /// times per session, so return a fresh view each time and keep state in
    /// the droplet, not the view.
    func makeSettingsPane(context: SettingsPaneContext) -> AnyView

    /// Entries for the host's settings search. Defaults to none.
    var settingsSearchEntries: [SettingsSearchEntry] { get }
}

public extension SettingsPaneProviding {
    var settingsSearchEntries: [SettingsSearchEntry] { [] }
}
