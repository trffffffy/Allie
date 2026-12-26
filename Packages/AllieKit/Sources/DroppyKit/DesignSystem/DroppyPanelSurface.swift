//
//  DroppyPanelSurface.swift
//  DroppyKit
//
//  The surface a droplet's own floating panel sits on, drawn by the host,
//  and the activation that panel needs to track the pointer.
//

import AppKit
import SwiftUI

/// Droppy's own launcher surface, for a droplet that draws a floating panel
/// of its own: a launcher, a palette, a picker.
///
/// It is the surface Droppy's launcher sits on, and it follows the user's
/// Theming preference: Droppy's Dynamic Glass (black melting into Liquid
/// Glass) or Droppy's glass. Put it behind the panel's content and clip the
/// content to the same corner radius:
///
/// ```swift
/// content
///     .background(DroppyPanelSurface(cornerRadius: 26))
///     .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
/// ```
///
/// Outside Droppy (the harness, a preview) it is the system's regular
/// material in the same shape. Since 1.12.0.
public struct DroppyPanelSurface: View {
    public let cornerRadius: CGFloat

    public init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        if let provider = DroppyKitSurfaceBridge.panelSurfaceProvider {
            provider(cornerRadius)
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.regularMaterial)
        }
    }
}

/// Where ``DroppyPanelSurface`` gets the host's own surface.
///
/// Same shape and same reasoning as ``DroppyKitThemeBridge``: the first
/// installation wins, so a droplet loaded after launch cannot replace it.
public enum DroppyKitSurfaceBridge {
    /// The host's launcher surface for a corner radius. `nil` outside Droppy.
    @MainActor public private(set) static var panelSurfaceProvider: ((CGFloat) -> AnyView)?

    /// Installs the host's surface. **Host processes only**, once, at launch,
    /// before any droplet is loaded.
    ///
    /// - Returns: `true` when this call installed it, `false` when one was
    ///   already installed and nothing changed.
    @MainActor
    @discardableResult
    public static func installPanelSurfaceProvider(_ provider: @escaping (CGFloat) -> AnyView) -> Bool {
        guard panelSurfaceProvider == nil else { return false }
        panelSurfaceProvider = provider
        return true
    }
}

/// Droppy made the active app while a droplet's own floating panel is up, and
/// the foreground handed back when it closes (DroppyKit 1.15.0).
///
/// Droppy runs as a background app, and AppKit delivers mouse moves to a
/// non-activating panel of an app that is not active only now and then: a
/// launcher's rows light up late, or not at all, as the pointer sweeps them,
/// and snap into place the moment Droppy's Settings window happens to be the
/// active one. Begin one right after ordering the panel front, finish it
/// right before ordering the panel out:
///
/// ```swift
/// panel.makeKeyAndOrderFront(nil)
/// activation = DroppyPanelActivation.begin(for: panel, returningTo: previousApp)
/// // ...
/// activation?.finish()
/// panel.orderOut(nil)
/// ```
///
/// It is the session Droppy's own launcher used: the panel becomes key and
/// main, Droppy becomes active, any ordinary Droppy window that was behind
/// another app stays behind it, and `finish()` yields the foreground back to
/// `returningTo` unless the user moved into another Droppy window meanwhile.
/// `nil` outside Droppy (the harness, a host older than 1.15.0).
@MainActor
public final class DroppyPanelActivation {
    private let finishAction: @MainActor () -> Void
    private var isFinished = false

    /// Creates one. Constructed by hosts.
    public init(finish: @escaping @MainActor () -> Void) {
        self.finishAction = finish
    }

    /// Makes Droppy the active app for `panel`, handing the foreground back
    /// to `application` (the app the panel was summoned over) on `finish()`.
    public static func begin(
        for panel: NSWindow, returningTo application: NSRunningApplication?
    ) -> DroppyPanelActivation? {
        DroppyKitSurfaceBridge.panelActivationProvider?(panel, application)
    }

    /// Hands the foreground back. Once; later calls do nothing.
    public func finish() {
        guard !isFinished else { return }
        isFinished = true
        finishAction()
    }
}

public extension DroppyKitSurfaceBridge {
    /// The host's activation for a droplet's panel. `nil` outside Droppy.
    @MainActor private(set) static var panelActivationProvider:
        ((NSWindow, NSRunningApplication?) -> DroppyPanelActivation)?

    /// Installs the host's panel activation. **Host processes only**, once,
    /// at launch, before any droplet is loaded (DroppyKit 1.15.0).
    ///
    /// - Returns: `true` when this call installed it, `false` when one was
    ///   already installed and nothing changed.
    @MainActor
    @discardableResult
    static func installPanelActivationProvider(
        _ provider: @escaping (NSWindow, NSRunningApplication?) -> DroppyPanelActivation
    ) -> Bool {
        guard panelActivationProvider == nil else { return false }
        panelActivationProvider = provider
        return true
    }

    /// The host's Liquid Menu button builder. `nil` outside Droppy (the
    /// harness, previews), where callers fall back to native `Menu` / `NSMenu`.
    @MainActor private(set) static var liquidMenuButtonProvider:
        (@MainActor (DropletLiquidMenuButtonConfiguration) -> AnyView)?

    /// Installs the host's Liquid Menu button builder. **Host processes only**,
    /// once, at launch, before any droplet is loaded.
    ///
    /// - Returns: `true` when this call installed it, `false` when one was
    ///   already installed and nothing changed.
    @MainActor
    @discardableResult
    static func installLiquidMenuButtonProvider(
        _ provider: @escaping @MainActor (DropletLiquidMenuButtonConfiguration) -> AnyView
    ) -> Bool {
        guard liquidMenuButtonProvider == nil else { return false }
        liquidMenuButtonProvider = provider
        return true
    }
}

// MARK: - Host-injected Liquid Menu bridge

/// Which corner of a trigger control a droplet's Liquid Menu attaches to.
/// The menu covers the trigger and grows away from that corner: the top
/// corners open downward (a control at the top of a surface, a toolbar), the
/// bottom corners open upward (a control at the foot of a surface).
/// Vertical edges flip automatically when the preferred direction does not fit
/// inside the screen's visible frame.
public enum DropletLiquidMenuAttachment: Equatable, Sendable {
    case automatic
    case topTrailing
    case topLeading
    case bottomTrailing
    case bottomLeading
}

/// What a Liquid Menu row shows in its leading slot (DroppyKit 1.30.0).
///
/// Every row of a Droppy menu carries one so options stay easy to scan: an SF
/// Symbol for an action or an option, an image for a thing that has its own
/// picture (an app's icon, a colour swatch, a pet), or characters for a
/// language's flag. The chosen row says so with
/// ``DropletLiquidMenuItem/isSelected`` (a checkmark at the trailing edge),
/// never with its icon.
public enum DropletLiquidMenuIcon {
    /// Nothing; the row keeps the leading column empty when others use it.
    case none
    /// An SF Symbol, drawn filled where the symbol has a filled variant, in
    /// the menu's glyph ink.
    case symbol(String)
    /// A template image is tinted like a symbol; any other image (an app's
    /// icon, a swatch) is drawn as it is.
    case image(NSImage)
    /// Characters drawn in colour by the text system: a language's flag.
    case emoji(String)
}

/// One row of a droplet's Liquid Menu.
///
/// Inside Droppy, ``DroppyKitSurfaceBridge/liquidMenuButtonProvider`` maps
/// each item 1-to-1 onto Droppy's own `DroppyLiquidMenu`; outside Droppy (the
/// harness, previews), ``DroppyKitLiquidMenuButton`` falls back to native
/// SwiftUI `Menu`.
///
/// Give every row a symbol (``systemImage``, or ``icon`` from 1.30.0), mark
/// the chosen option with ``isSelected``, a row that deletes with
/// ``isDestructive``, and nest a submenu in ``children``.
public struct DropletLiquidMenuItem: Identifiable {
    public let id: String
    public let title: String
    public let systemImage: String?
    public let isSelected: Bool
    public let beginsGroup: Bool
    public let groupTitle: String?
    public let isDestructive: Bool
    public let isEnabled: Bool
    public let children: [DropletLiquidMenuItem]?
    public let action: @MainActor () -> Void
    /// The row's leading picture (DroppyKit 1.30.0). Items made with the
    /// 1.28.0 initializer carry their ``systemImage`` here as a symbol.
    public let icon: DropletLiquidMenuIcon
    /// Keycaps at the row's trailing edge (DroppyKit 1.30.0), one key per
    /// element: `["⌘", "K"]`. `nil` draws none.
    public let shortcut: [String]?

    public init(
        id: String? = nil,
        title: String,
        systemImage: String? = nil,
        isSelected: Bool = false,
        beginsGroup: Bool = false,
        groupTitle: String? = nil,
        isDestructive: Bool = false,
        isEnabled: Bool = true,
        children: [DropletLiquidMenuItem]? = nil,
        action: @escaping @MainActor () -> Void = {}
    ) {
        self.id = id ?? "\(title)|\(systemImage ?? "")"
        self.title = title
        self.systemImage = systemImage
        self.isSelected = isSelected
        self.beginsGroup = beginsGroup
        self.groupTitle = groupTitle
        self.isDestructive = isDestructive
        self.isEnabled = isEnabled
        self.children = children
        self.action = action
        if let systemImage, !systemImage.isEmpty {
            self.icon = .symbol(systemImage)
        } else {
            self.icon = .none
        }
        self.shortcut = nil
    }

    /// A row with any leading picture and optional keycaps (DroppyKit
    /// 1.30.0): an app's icon, a swatch or a flag where a symbol cannot say
    /// what the option is.
    ///
    /// ```swift
    /// DropletLiquidMenuItem(title: "Deutsch", icon: .emoji("🇩🇪"), isSelected: language == "de") {
    ///     language = "de"
    /// }
    /// DropletLiquidMenuItem(title: "Search", icon: .symbol("magnifyingglass"), shortcut: ["⌘", "F"]) {
    ///     search()
    /// }
    /// ```
    public init(
        id: String? = nil,
        title: String,
        icon: DropletLiquidMenuIcon,
        shortcut: [String]? = nil,
        isSelected: Bool = false,
        beginsGroup: Bool = false,
        groupTitle: String? = nil,
        isDestructive: Bool = false,
        isEnabled: Bool = true,
        children: [DropletLiquidMenuItem]? = nil,
        action: @escaping @MainActor () -> Void = {}
    ) {
        let symbolName: String?
        if case .symbol(let name) = icon, !name.isEmpty {
            symbolName = name
        } else {
            symbolName = nil
        }
        self.id = id ?? "\(title)|\(symbolName ?? "")"
        self.title = title
        self.systemImage = symbolName
        self.isSelected = isSelected
        self.beginsGroup = beginsGroup
        self.groupTitle = groupTitle
        self.isDestructive = isDestructive
        self.isEnabled = isEnabled
        self.children = children
        self.action = action
        self.icon = icon
        self.shortcut = shortcut
    }
}

// MARK: - Host presenters for menus and popovers (DroppyKit 1.30.0)

public extension DroppyKitSurfaceBridge {
    /// The host's Liquid Menu presenter for a menu opened from a view rather
    /// than a button: a right-click (``SwiftUI/View/dropletContextMenu(_:attachment:items:)``).
    /// `nil` outside Droppy, where the SDK falls back to SwiftUI's context
    /// menu.
    @MainActor private(set) static var liquidMenuPresenterProvider:
        (@MainActor (DropletLiquidMenuRequest) -> Void)?

    /// Installs the host's menu presenter. **Host processes only**, once, at
    /// launch, before any droplet is loaded (DroppyKit 1.30.0).
    ///
    /// - Returns: `true` when this call installed it, `false` when one was
    ///   already installed and nothing changed.
    @MainActor
    @discardableResult
    static func installLiquidMenuPresenterProvider(
        _ provider: @escaping @MainActor (DropletLiquidMenuRequest) -> Void
    ) -> Bool {
        guard liquidMenuPresenterProvider == nil else { return false }
        liquidMenuPresenterProvider = provider
        return true
    }

    /// The host's popover on the shared Liquid Glass surface, the panel every
    /// Droppy menu and chooser morphs out of
    /// (``SwiftUI/View/dropletPopover(isPresented:attachment:acceptsKeyboardInput:content:)``).
    /// `nil` outside Droppy, where the SDK falls back to SwiftUI's popover.
    @MainActor private(set) static var liquidPopoverProvider:
        (@MainActor (DropletLiquidPopoverRequest) -> DropletLiquidPresentation?)?

    /// Installs the host's popover presenter. **Host processes only**, once,
    /// at launch, before any droplet is loaded (DroppyKit 1.30.0).
    ///
    /// - Returns: `true` when this call installed it, `false` when one was
    ///   already installed and nothing changed.
    @MainActor
    @discardableResult
    static func installLiquidPopoverProvider(
        _ provider: @escaping @MainActor (DropletLiquidPopoverRequest) -> DropletLiquidPresentation?
    ) -> Bool {
        guard liquidPopoverProvider == nil else { return false }
        liquidPopoverProvider = provider
        return true
    }
}

/// What a droplet's popover asks the host for (DroppyKit 1.30.0). Built by
/// ``SwiftUI/View/dropletPopover(isPresented:attachment:acceptsKeyboardInput:content:)``;
/// hosts read it.
@MainActor
public struct DropletLiquidPopoverRequest {
    /// The view the glass grows out of.
    public let anchorView: NSView
    /// The corner of the anchor it attaches to; `.automatic` lets the host
    /// decide (away from the notch or island on the shelf).
    public let attachment: DropletLiquidMenuAttachment
    /// The popover holds a text field: the glass takes the keyboard while it
    /// is open.
    public let acceptsKeyboardInput: Bool
    /// The content, built when the glass opens. The host measures it.
    public let content: @MainActor () -> AnyView
    /// Called once when the glass has closed, whoever closed it.
    public let onClose: @MainActor () -> Void

    public init(
        anchorView: NSView,
        attachment: DropletLiquidMenuAttachment = .automatic,
        acceptsKeyboardInput: Bool = false,
        content: @escaping @MainActor () -> AnyView,
        onClose: @escaping @MainActor () -> Void = {}
    ) {
        self.anchorView = anchorView
        self.attachment = attachment
        self.acceptsKeyboardInput = acceptsKeyboardInput
        self.content = content
        self.onClose = onClose
    }
}

/// An open host presentation a droplet can close (DroppyKit 1.30.0). Hosts
/// make it; it keeps what it presents alive until it is dismissed.
@MainActor
public final class DropletLiquidPresentation {
    private let dismissAction: @MainActor () -> Void
    private var isDismissed = false

    /// Creates one. Constructed by hosts.
    public init(dismiss: @escaping @MainActor () -> Void) {
        self.dismissAction = dismiss
    }

    /// Closes it. Once; later calls do nothing.
    public func dismiss() {
        guard !isDismissed else { return }
        isDismissed = true
        dismissAction()
    }
}

/// Parameters handed to ``DroppyKitSurfaceBridge/liquidMenuButtonProvider`` to
/// construct the host's morphing Liquid Menu trigger button around a droplet's
/// label and lazy item builder.
public struct DropletLiquidMenuButtonConfiguration {
    public let title: String
    public let attachment: DropletLiquidMenuAttachment
    public let maxHeight: CGFloat?
    public let items: @MainActor () -> [DropletLiquidMenuItem]
    public let onClose: @MainActor () -> Void
    public let label: @MainActor () -> AnyView

    public init(
        title: String = "",
        attachment: DropletLiquidMenuAttachment = .automatic,
        maxHeight: CGFloat? = nil,
        items: @escaping @MainActor () -> [DropletLiquidMenuItem],
        onClose: @escaping @MainActor () -> Void = {},
        label: @escaping @MainActor () -> AnyView
    ) {
        self.title = title
        self.attachment = attachment
        self.maxHeight = maxHeight
        self.items = items
        self.onClose = onClose
        self.label = label
    }
}

// MARK: - Liquid Glass scroll edges (DroppyKit 1.35.0)

/// Shared layout metrics for
/// ``SwiftUI/View/droppyGlassScrollEdges(topRoom:bottomRoom:topBlocksHitTesting:bottomBlocksHitTesting:)``
/// and ``SwiftUI/View/droppyGlassScrollEdgeRoom(_:height:)`` (DroppyKit 1.35.0).
public enum DroppyGlassScrollEdgeMetrics {
    /// Resting content clearance past a floating bar's room.
    public static let runIn: CGFloat = 8
    /// Default band room (points) for a floating popover or Liquid Menu edge
    /// without a pinned bar.
    public static let popoverEdgeRoom: CGFloat = 14
}

/// Parameters handed to ``DroppyKitSurfaceBridge/glassScrollEdgesProvider`` to
/// apply Droppy's scroll-gated variable-blur Liquid Glass scroll edges around
/// a droplet's scrollable view (DroppyKit 1.35.0).
@MainActor
public struct DroppyGlassScrollEdgesConfiguration {
    public let topRoom: CGFloat
    public let bottomRoom: CGFloat
    public let topBlocksHitTesting: Bool
    public let bottomBlocksHitTesting: Bool
    public let content: AnyView

    public init(
        topRoom: CGFloat = DroppyGlassScrollEdgeMetrics.popoverEdgeRoom,
        bottomRoom: CGFloat = DroppyGlassScrollEdgeMetrics.popoverEdgeRoom,
        topBlocksHitTesting: Bool = false,
        bottomBlocksHitTesting: Bool = false,
        content: AnyView
    ) {
        self.topRoom = topRoom
        self.bottomRoom = bottomRoom
        self.topBlocksHitTesting = topBlocksHitTesting
        self.bottomBlocksHitTesting = bottomBlocksHitTesting
        self.content = content
    }
}

public extension DroppyKitSurfaceBridge {
    /// The host's variable-blur Liquid Glass scroll-edge wrapper for floating
    /// popovers, previews, and droplet panels (DroppyKit 1.35.0). `nil` outside
    /// Droppy (the harness, previews), where callers fall back to
    /// ``SwiftUI/View/droppyScrollEdgeFade(_:fadeLength:)``.
    @MainActor private(set) static var glassScrollEdgesProvider:
        (@MainActor (DroppyGlassScrollEdgesConfiguration) -> AnyView)?

    /// Installs the host's Liquid Glass scroll-edge wrapper. **Host processes
    /// only**, once, at launch, before any droplet is loaded (DroppyKit 1.35.0).
    ///
    /// - Returns: `true` when this call installed it, `false` when one was
    ///   already installed and nothing changed.
    @MainActor
    @discardableResult
    static func installGlassScrollEdgesProvider(
        _ provider: @escaping @MainActor (DroppyGlassScrollEdgesConfiguration) -> AnyView
    ) -> Bool {
        guard glassScrollEdgesProvider == nil else { return false }
        glassScrollEdgesProvider = provider
        return true
    }
}

public extension View {
    /// Adds an invisible non-hit-testing safe-area inset of `height` points
    /// along `edge` so a scrollable view keeps resting clearance under a
    /// floating bar or glass scroll edge (DroppyKit 1.35.0).
    func droppyGlassScrollEdgeRoom(_ edge: VerticalEdge, height: CGFloat) -> some View {
        safeAreaInset(edge: edge, spacing: 0) {
            Color.clear
                .frame(height: max(0, height))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Scroll-gated progressive Liquid Glass blur at the top and/or bottom
    /// edges of a vertical `ScrollView` inside Droppy, falling back cleanly to
    /// ``droppyScrollEdgeFade(_:fadeLength:)`` outside the host
    /// (DroppyKit 1.35.0).
    @ViewBuilder
    func droppyGlassScrollEdges(
        topRoom: CGFloat = DroppyGlassScrollEdgeMetrics.popoverEdgeRoom,
        bottomRoom: CGFloat = DroppyGlassScrollEdgeMetrics.popoverEdgeRoom,
        topBlocksHitTesting: Bool = false,
        bottomBlocksHitTesting: Bool = false
    ) -> some View {
        if let provider = DroppyKitSurfaceBridge.glassScrollEdgesProvider {
            provider(
                DroppyGlassScrollEdgesConfiguration(
                    topRoom: topRoom,
                    bottomRoom: bottomRoom,
                    topBlocksHitTesting: topBlocksHitTesting,
                    bottomBlocksHitTesting: bottomBlocksHitTesting,
                    content: AnyView(self)
                )
            )
        } else {
            self.droppyScrollEdgeFade(.vertical)
        }
    }
}
