//
//  SettingsPagesProviding.swift
//  DroppyKit
//
//  Pages of a droplet's own under its page in Droppy's Settings (1.13.0).
//
//  A droplet with more settings than one page holds opens the rest the way
//  System Settings opens its own: a row with a tile, a title and a chevron,
//  and a click that takes the whole Settings pane to the next page, with the
//  page's name in the toolbar and Back returning to the droplet. The page is
//  in Droppy's Settings window, not a window of the droplet's own, so it has
//  Droppy's sidebar, toolbar, history and search beside it.
//

import AppKit
import SwiftUI

/// Adopt to give your droplet's Settings page pages of its own
/// (DroppyKit 1.13.0).
///
/// Your ``SettingsPaneProviding`` pane is the droplet's page. Put a
/// ``DropletSettingsPageLink`` in it for each page, and build that page
/// here when the user opens it. Root each page in ``DropletSettingsPage``.
///
/// ```swift
/// func makeSettingsPage(id: String, context: SettingsPaneContext) -> AnyView? {
///     switch id {
///     case "clocks": return AnyView(ClocksPage())
///     default: return nil
///     }
/// }
/// ```
///
/// A page can link to further pages the same way. Return `nil` for an id you
/// do not know; the host then goes back to your droplet's page.
///
/// - Note: Maturity: Supported. Host support: mounted since Droppy 15.3.
///   A host older than 1.13.0 never asks, and draws a link as a disabled
///   row, so declare `minAPI` 1.13.0. See <doc:HostSupport>.
@MainActor public protocol SettingsPagesProviding: SettingsPaneProviding {
    /// Builds the page `id` names. Called each time the page opens, so
    /// return a fresh view and keep state in the droplet.
    func makeSettingsPage(id: String, context: SettingsPaneContext) -> AnyView?

    /// The controls of the page `id` names, for the trailing end of Droppy's
    /// Settings toolbar (DroppyKit 1.18.0).
    ///
    /// What a page does as a whole (add an item to its list, its own on/off
    /// switch, a search over it, a menu of what can be done to it) belongs
    /// where Droppy's own pages keep theirs: in Liquid Glass pills at the
    /// right of the toolbar, on the page title's line. Built from
    /// ``DropletSettingsToolbarButton``, ``DropletSettingsToolbarMenu``,
    /// ``DropletSettingsToolbarSwitch`` and
    /// ``DropletSettingsToolbarSearchField`` in an `HStack` spaced
    /// ``DropletSettingsToolbarMetrics/pillSpacing``, each one Droppy's own
    /// pill. Never draw such a bar on the page itself: it stands still while
    /// the page scrolls under it, where nothing else in Settings does.
    ///
    /// Called whenever Droppy's toolbar redraws, so keep the state in an
    /// object the page and these controls both observe, never in the view
    /// you return. Keep it narrow: a text pill or two and a switch. A cluster
    /// the toolbar cannot hold beside the page title goes into AppKit's
    /// overflow menu whole. The default returns `nil`: no controls.
    func makeSettingsPageToolbar(id: String, context: SettingsPaneContext) -> AnyView?
}

public extension SettingsPagesProviding {
    /// No controls in the toolbar for any page.
    func makeSettingsPageToolbar(id: String, context: SettingsPaneContext) -> AnyView? {
        nil
    }
}

// MARK: - Opening a page

/// How a ``DropletSettingsPageLink`` asks the host for a page
/// (DroppyKit 1.13.0).
///
/// The host puts one in the environment of your pane and of every page it
/// opens. Read it through `@Environment(\.dropletSettingsPageOpener)` only
/// for a control that is not a link row; a ``DropletSettingsPageLink`` does
/// this for you. `nil` outside Droppy (the harness, a host older than
/// 1.13.0).
public struct DropletSettingsPageOpener: Sendable {
    private let action: @MainActor @Sendable (_ pageID: String, _ title: String) -> Void
    private let hostTile: (@MainActor @Sendable (_ pageID: String) -> AnyView?)?
    private let tileSized: (@MainActor @Sendable (_ pageID: String, _ size: CGFloat) -> AnyView?)?

    /// Creates an opener. Constructed by hosts.
    public init(_ action: @escaping @MainActor @Sendable (_ pageID: String, _ title: String) -> Void) {
        self.action = action
        self.hostTile = nil
        self.tileSized = nil
    }

    /// Creates an opener that also draws the tile of some of the droplet's
    /// links in the host's own icon (DroppyKit 1.21.0). **Hosts only.**
    ///
    /// `tile` returns the host's tile for the link to a page id, drawn at
    /// ``DropletSettingsPageLink/tileSize``, or `nil` to keep the tile the
    /// droplet draws. Droppy uses it to give a Store droplet's links its
    /// Settings icons, which follow the user's icon style, while that
    /// droplet's bundle still ships flat tiles: a link's body is the host's
    /// framework, so the droplet needs no rebuild.
    public init(
        _ action: @escaping @MainActor @Sendable (_ pageID: String, _ title: String) -> Void,
        tile: @escaping @MainActor @Sendable (_ pageID: String) -> AnyView?
    ) {
        self.action = action
        self.hostTile = tile
        self.tileSized = nil
    }

    /// Creates an opener that draws the host's adaptive Settings icon for a
    /// droplet's page at a caller-requested point size (such as 28pt for link
    /// rows and 42pt for subpage headers). **Hosts only.**
    public init(
        _ action: @escaping @MainActor @Sendable (_ pageID: String, _ title: String) -> Void,
        tileSized: @escaping @MainActor @Sendable (_ pageID: String, _ size: CGFloat) -> AnyView?
    ) {
        self.action = action
        self.hostTile = nil
        self.tileSized = tileSized
    }

    /// Opens the page `id` names, under `title` in the toolbar.
    @MainActor public func callAsFunction(page id: String, title: String) {
        action(id, title)
    }

    /// The host's tile for the link to the page `id` names, or `nil` when
    /// the link draws its own (DroppyKit 1.21.0).
    @MainActor public func tile(forPage id: String) -> AnyView? {
        tileSized?(id, DropletSettingsPageLink<EmptyView>.tileSize) ?? hostTile?(id)
    }

    /// The host's adaptive icon for the page `id` names at `size` points, or
    /// `nil` when the host does not supply an icon for that page.
    @MainActor public func tile(forPage id: String, size: CGFloat) -> AnyView? {
        if let tileSized {
            return tileSized(id, size)
        }
        guard size == DropletSettingsPageLink<EmptyView>.tileSize else { return nil }
        return hostTile?(id)
    }
}

private struct DropletSettingsPageOpenerKey: EnvironmentKey {
    static let defaultValue: DropletSettingsPageOpener? = nil
}

public extension EnvironmentValues {
    /// The host's way to open one of your droplet's own Settings pages.
    /// See ``DropletSettingsPageOpener``.
    var dropletSettingsPageOpener: DropletSettingsPageOpener? {
        get { self[DropletSettingsPageOpenerKey.self] }
        set { self[DropletSettingsPageOpenerKey.self] = newValue }
    }
}

// MARK: - The link row

/// A row that opens one of your droplet's own Settings pages
/// (DroppyKit 1.13.0).
///
/// Drawn the way Droppy's Settings draws a door to another page, which is
/// the way System Settings draws one: a 28pt tile, the title over a
/// secondary subtitle, and a chevron on the trailing edge. The whole row is
/// the button, and a press dims it like a native row. Give every link in a
/// card a tile, or none of them.
///
/// ```swift
/// DropletSettingsCard {
///     DropletSettingsPageLink(
///         "Clocks", subtitle: "Which cities, in which order.",
///         page: "clocks", icon: clocksIcon
///     )
/// }
/// ```
///
/// Use a rendered icon file for the tile, like Droppy's own pages do: an
/// Icon Composer export at 56 by 56 pixels, with its squircle. The page
/// opens through ``SettingsPagesProviding/makeSettingsPage(id:context:)``.
/// Since 1.21.0 the host may draw its own icon in place of your tile for a
/// page it knows (``DropletSettingsPageOpener/tile(forPage:)``).
public struct DropletSettingsPageLink<Tile: View>: View {
    /// The edge of a link's tile, in points.
    public static var tileSize: CGFloat { 28 }

    private let title: String
    private let subtitle: String?
    private let pageID: String
    private let tile: Tile

    @Environment(\.dropletSettingsPageOpener) private var opener

    /// Creates a link whose tile you draw.
    public init(
        _ title: String,
        subtitle: String? = nil,
        page id: String,
        @ViewBuilder tile: () -> Tile
    ) {
        self.title = title
        self.subtitle = subtitle
        self.pageID = id
        self.tile = tile()
    }

    public var body: some View {
        Button {
            opener?(page: pageID, title: DropletStrings.localized(title))
        } label: {
            HStack(alignment: .center, spacing: DroppySpacing.md) {
                Group {
                    // The host's own icon for this page when it has one
                    // (DroppyKit 1.21.0), the droplet's tile otherwise.
                    if let hostTile = opener?.tile(forPage: pageID) {
                        hostTile
                    } else {
                        tile
                    }
                }
                .frame(width: Self.tileSize, height: Self.tileSize)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .layoutPriority(1)

                Spacer(minLength: 12)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(DropletSettingsPageLinkRowHoverModifier(isEnabled: opener != nil))
        .disabled(opener == nil)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(title))
        .accessibilityHint(Text(subtitle ?? ""))
        .accessibilityAddTraits(.isButton)
    }
}

/// Full-row `.quinary` hover highlight for ``DropletSettingsPageLink`` inside a
/// native grouped Form (`DropletSettingsPane` or `DropletSettingsPage`).
/// No-op when DroppyKit's internal `settingsNativeForm` is false, so host-side
/// wrappers inside Droppy's own `SettingsFormPage` never double-paint.
private struct DropletSettingsPageLinkRowHoverModifier: ViewModifier {
    let isEnabled: Bool
    @Environment(\.settingsNativeForm) private var nativeForm
    @Environment(\.isEnabled) private var environmentEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private static let separatorHeight: CGFloat = 1

    func body(content: Content) -> some View {
        if nativeForm {
            let isHighlighted = isEnabled && environmentEnabled && isHovered
            content
                .contentShape(DropletSettingsFormRowShape())
                .background {
                    Rectangle()
                        .fill(.quinary)
                        .padding(.horizontal, -DroppySettingsLayoutMetrics.rowPadding)
                        .padding(
                            .vertical,
                            -(DroppySettingsLayoutMetrics.rowPadding + Self.separatorHeight)
                        )
                        .opacity(isHighlighted ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHighlighted)
                        .allowsHitTesting(false)
                }
                .onHover { hovering in
                    guard hovering != isHovered else { return }
                    isHovered = hovering
                }
                .onDisappear {
                    isHovered = false
                }
        } else {
            content
        }
    }
}

/// A native grouped-Form row's full hit shape out to the card edges and
/// halfway into the 1pt separators.
private struct DropletSettingsFormRowShape: Shape {
    private static let separatorHeight: CGFloat = 1

    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(
            dx: -DroppySettingsLayoutMetrics.rowPadding,
            dy: -(DroppySettingsLayoutMetrics.rowPadding + Self.separatorHeight / 2)
        ))
    }
}

public extension DropletSettingsPageLink where Tile == DropletSettingsPageIcon {
    /// Creates a link whose tile is an icon image, drawn at 28 points.
    init(_ title: String, subtitle: String? = nil, page id: String, icon: NSImage?) {
        self.init(title, subtitle: subtitle, page: id) {
            DropletSettingsPageIcon(image: icon)
        }
    }
}

/// A link row's tile from an image: the image at the tile's size, with high
/// quality interpolation, or nothing when there is none (DroppyKit 1.13.0).
public struct DropletSettingsPageIcon: View {
    private let image: NSImage?

    /// Creates a tile from an image.
    public init(image: NSImage?) {
        self.image = image
    }

    public var body: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .aspectRatio(contentMode: .fit)
        } else {
            Color.clear
        }
    }
}

// MARK: - The page root

/// The root of one of your droplet's own Settings pages (DroppyKit 1.13.0).
///
/// The whole page, not a part of one: the grouped `Form` every page of
/// Droppy's Settings is, scrolling on its own, with your sections in it.
/// Build it from the same kit a ``DropletSettingsPane`` is built from, and
/// put sections and cards straight inside it, never a stack.
///
/// ```swift
/// DropletSettingsPage {
///     DropletSettingsSection {
///         settingsSectionHeader("Cities")
///     } content: {
///         DropletSettingsCard { ... }
///     }
/// }
/// ```
///
/// A page whose own views are a SwiftUI `Form` with `.formStyle(.grouped)`
/// already is one; return it as it is.
public struct DropletSettingsPage<Content: View>: View {
    private let content: Content

    /// Creates a page from its sections and cards.
    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        if #available(macOS 15.0, *) {
            Form {
                Group { content }
                    .buttonStyle(DropletSettingsButtonStyle())
            }
            .formStyle(.grouped)
            .buttonStyle(DropletSettingsButtonStyle())
            .scrollIndicators(.never)
            .environment(\.settingsNativeForm, true)
        } else {
            // Before macOS 15 the kit's rows draw their own cards, so the page
            // is the stack they were designed for.
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: DroppySpacing.xl) {
                    content
                }
                .padding(DroppySpacing.xl)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .buttonStyle(DropletSettingsButtonStyle())
            .scrollIndicators(.never)
        }
    }
}

// MARK: - The page's toolbar (1.18.0)

/// The numbers Droppy draws its Settings toolbar pills with
/// (DroppyKit 1.18.0).
///
/// What the current Droppy draws: read them rather than copy them, and a
/// page's pills follow the next Droppy that draws differently.
public enum DropletSettingsToolbarMetrics {
    /// A pill's height: the native toolbar's control height.
    public static let pillHeight: CGFloat = 36
    /// The line a pill's content sits on, centred in ``pillHeight``.
    public static let pillContentHeight: CGFloat = 28
    /// The air between a pill's content and its ends.
    public static let pillHorizontalPadding: CGFloat = 14
    /// The gap between two pills of one page.
    public static let pillSpacing: CGFloat = 8
    /// A glyph's point size in a pill.
    public static let glyphSize: CGFloat = 11
    /// A title's point size in a pill.
    public static let titleSize: CGFloat = 12
}

public extension View {
    /// Lays a toolbar pill's content out the way Droppy's own pills are:
    /// ``DropletSettingsToolbarMetrics/pillHorizontalPadding`` at either
    /// end, a 28pt line centred in the 36pt pill, and the whole capsule as
    /// the hit shape (DroppyKit 1.18.0).
    ///
    /// Apply it inside the control, to a button's label, so a click anywhere
    /// on the glass lands. The kit's own toolbar controls already do.
    func dropletSettingsToolbarPillContent(
        horizontalPadding: CGFloat = DropletSettingsToolbarMetrics.pillHorizontalPadding
    ) -> some View {
        self
            .padding(.horizontal, horizontalPadding)
            .frame(height: DropletSettingsToolbarMetrics.pillContentHeight)
            .padding(
                .vertical,
                (DropletSettingsToolbarMetrics.pillHeight - DropletSettingsToolbarMetrics.pillContentHeight) / 2
            )
            .contentShape(Capsule(style: .continuous))
    }
}

/// Droppy's Liquid Glass pill for the Settings toolbar, drawn by the host
/// (DroppyKit 1.18.0).
///
/// The capsule every control at the right of Droppy's Settings toolbar sits
/// in: a feature's switch, Droppy Sync, Extra seats. Put one control in it,
/// laid out with ``SwiftUI/View/dropletSettingsToolbarPillContent(horizontalPadding:)``
/// inside that control. ``DropletSettingsToolbarButton``,
/// ``DropletSettingsToolbarMenu``, ``DropletSettingsToolbarSwitch`` and
/// ``DropletSettingsToolbarSearchField`` are this pill already. Outside
/// Droppy (the harness) it is the system's glass in the same shape.
public struct DropletSettingsToolbarPill<Content: View>: View {
    private let content: Content
    @Environment(\.droppyGlassControlsFlat) private var prefersFlat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    /// Creates a pill around a control.
    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        let usesFlat = prefersFlat || reduceTransparency || DroppyKitFlatButtonsObserver.shared.useFlatButtons
        if let provider = DroppyKitSurfaceBridge.settingsToolbarPillProvider {
            provider(AnyView(content))
        } else if usesFlat {
            content
                .background(
                    Capsule(style: .continuous)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                )
        } else if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: Capsule(style: .continuous))
        } else {
            content
                .background(Capsule(style: .continuous).fill(.regularMaterial))
        }
    }
}

/// A pill's face: the glyph, then the title, in Droppy's pill type.
private struct DropletSettingsToolbarFace: View {
    let title: String?
    let systemImage: String?
    var showsChevron = false

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: DropletSettingsToolbarMetrics.glyphSize, weight: .semibold))
            }
            if let title {
                Text(title)
                    .font(.system(size: DropletSettingsToolbarMetrics.titleSize, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.primary)
        .opacity(isEnabled ? 1 : 0.45)
    }
}

/// The side air of a pill: a glyph alone sits in a circle, a title in a
/// capsule.
private func dropletToolbarPillPadding(iconOnly: Bool) -> CGFloat {
    iconOnly
        ? (DropletSettingsToolbarMetrics.pillHeight - DropletSettingsToolbarMetrics.pillContentHeight) / 2
        : DropletSettingsToolbarMetrics.pillHorizontalPadding
}

/// One action of a page, as a pill in Droppy's Settings toolbar
/// (DroppyKit 1.18.0): "New item", "Add application".
///
/// ```swift
/// DropletSettingsToolbarButton("New prompt", systemImage: "plus") {
///     model.addPrompt()
/// }
/// ```
///
/// Sentence case, like every title in Droppy's Settings, and looked up in
/// Droppy's catalog the way row titles are. A glyph alone
/// (``init(_:iconOnly:action:)``) is a round pill, with the title as its
/// tooltip and what VoiceOver says.
public struct DropletSettingsToolbarButton: View {
    private let title: String
    private let systemImage: String?
    private let iconOnly: Bool
    private let action: @MainActor () -> Void

    /// A pill with a title, and `systemImage` before it when you name one.
    public init(_ title: String, systemImage: String? = nil, action: @escaping @MainActor () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.iconOnly = false
        self.action = action
    }

    /// A round pill with `systemImage` alone; `title` is its tooltip and
    /// accessibility label.
    public init(_ title: String, iconOnly systemImage: String, action: @escaping @MainActor () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.iconOnly = true
        self.action = action
    }

    public var body: some View {
        DropletSettingsToolbarPill {
            Button {
                action()
            } label: {
                DropletSettingsToolbarFace(title: iconOnly ? nil : title, systemImage: systemImage)
                    .frame(minWidth: iconOnly ? DropletSettingsToolbarMetrics.pillContentHeight : nil)
                    .dropletSettingsToolbarPillContent(horizontalPadding: dropletToolbarPillPadding(iconOnly: iconOnly))
            }
            .buttonStyle(.plain)
        }
        .fixedSize()
        .help(Text(title))
        .accessibilityLabel(Text(title))
    }
}

/// One row of a ``DropletSettingsToolbarMenu`` (DroppyKit 1.18.0): an
/// action, a separator, or a small section title.
public struct DropletSettingsToolbarMenuItem {
    enum Kind {
        case action
        case separator
        case header
    }

    let kind: Kind
    /// The row's title, looked up in Droppy's catalog.
    public let title: String
    /// An SF Symbol before the title.
    public let systemImage: String?
    /// A checkmark beside it, for the current choice of a list.
    public let isOn: Bool
    /// `false` dims the row and refuses it.
    public let isEnabled: Bool
    /// Red, for what removes or deletes.
    public let isDestructive: Bool
    let action: (@MainActor () -> Void)?

    /// An action row.
    public init(
        _ title: String,
        systemImage: String? = nil,
        isOn: Bool = false,
        isEnabled: Bool = true,
        isDestructive: Bool = false,
        action: @escaping @MainActor () -> Void
    ) {
        self.kind = .action
        self.title = title
        self.systemImage = systemImage
        self.isOn = isOn
        self.isEnabled = isEnabled
        self.isDestructive = isDestructive
        self.action = action
    }

    private init(kind: Kind, title: String) {
        self.kind = kind
        self.title = title
        self.systemImage = nil
        self.isOn = false
        self.isEnabled = false
        self.isDestructive = false
        self.action = nil
    }

    /// A line between two groups of rows.
    public static var separator: DropletSettingsToolbarMenuItem {
        DropletSettingsToolbarMenuItem(kind: .separator, title: "")
    }

    /// A small title over the rows under it, never chosen: "Sort by".
    public static func header(_ title: String) -> DropletSettingsToolbarMenuItem {
        DropletSettingsToolbarMenuItem(kind: .header, title: title)
    }
}

/// A pill in Droppy's Settings toolbar that opens a menu (DroppyKit 1.18.0):
/// "Add" with what can be added, a sort order, or what can be done to the
/// page's subject as a whole.
///
/// ```swift
/// DropletSettingsToolbarMenu("More", iconOnly: "ellipsis", items: [
///     DropletSettingsToolbarMenuItem("Duplicate", systemImage: "plus.square.on.square") { model.duplicate() },
///     .separator,
///     DropletSettingsToolbarMenuItem("Delete", systemImage: "trash", isDestructive: true) { model.delete() },
/// ])
/// ```
///
/// The menu is AppKit's own, with its keyboard, checkmarks and section
/// titles, and opens under the pill.
public struct DropletSettingsToolbarMenu: View {
    private let title: String
    private let systemImage: String?
    private let iconOnly: Bool
    private let items: [DropletSettingsToolbarMenuItem]

    @State private var presenter = DropletSettingsToolbarMenuPresenter()

    /// A pill with a title, `systemImage` before it when you name one, and a
    /// chevron after it.
    public init(_ title: String, systemImage: String? = nil, items: [DropletSettingsToolbarMenuItem]) {
        self.title = title
        self.systemImage = systemImage
        self.iconOnly = false
        self.items = items
    }

    /// A round pill with `systemImage` alone; `title` is its tooltip and
    /// accessibility label.
    public init(_ title: String, iconOnly systemImage: String, items: [DropletSettingsToolbarMenuItem]) {
        self.title = title
        self.systemImage = systemImage
        self.iconOnly = true
        self.items = items
    }

    public var body: some View {
        let face = DropletSettingsToolbarFace(
            title: iconOnly ? nil : title,
            systemImage: systemImage,
            showsChevron: !iconOnly
        )
        .frame(minWidth: iconOnly ? DropletSettingsToolbarMetrics.pillContentHeight : nil)
        .dropletSettingsToolbarPillContent(horizontalPadding: dropletToolbarPillPadding(iconOnly: iconOnly))

        Group {
            if let makeLiquidMenuButton = DroppyKitSurfaceBridge.liquidMenuButtonProvider {
                makeLiquidMenuButton(
                    DropletLiquidMenuButtonConfiguration(
                        title: DropletStrings.localized(title),
                        // The pill sits in the toolbar at the top of the
                        // window: the menu hangs down from the pill's top
                        // trailing corner. The host's bottom attachments grow
                        // upward, for controls at the foot of a surface.
                        attachment: .topTrailing,
                        items: { Self.liquidMenuItems(from: items) },
                        label: {
                            AnyView(DropletSettingsToolbarPill { face })
                        }
                    )
                )
            } else {
                DropletSettingsToolbarPill {
                    Button {
                        presenter.present(items)
                    } label: {
                        face
                    }
                    .buttonStyle(.plain)
                    .background { DropletSettingsToolbarMenuAnchor(presenter: presenter) }
                }
            }
        }
        .fixedSize()
        .help(Text(title))
        .accessibilityLabel(Text(title))
    }

    private static func liquidMenuItems(
        from items: [DropletSettingsToolbarMenuItem]
    ) -> [DropletLiquidMenuItem] {
        var result: [DropletLiquidMenuItem] = []
        result.reserveCapacity(items.count)
        var pendingBeginsGroup = false
        var pendingGroupTitle: String?

        for (index, item) in items.enumerated() {
            switch item.kind {
            case .separator:
                pendingBeginsGroup = true
            case .header:
                pendingGroupTitle = DropletStrings.localized(item.title)
                if !result.isEmpty {
                    pendingBeginsGroup = true
                }
            case .action:
                let localizedTitle = DropletStrings.localized(item.title)
                result.append(
                    DropletLiquidMenuItem(
                        id: "droplet-toolbar-\(index)-\(localizedTitle)",
                        title: localizedTitle,
                        systemImage: item.systemImage,
                        isSelected: item.isOn,
                        beginsGroup: pendingBeginsGroup && !result.isEmpty,
                        groupTitle: pendingGroupTitle,
                        isDestructive: item.isDestructive,
                        isEnabled: item.isEnabled,
                        action: { item.action?() }
                    )
                )
                pendingBeginsGroup = false
                pendingGroupTitle = nil
            }
        }
        return result
    }
}

/// Pops a toolbar menu's `NSMenu` under its pill.
@MainActor
final class DropletSettingsToolbarMenuPresenter {
    /// The view behind the pill (`DropletSettingsToolbarMenuAnchor`).
    weak var anchor: NSView?

    /// Runs one row's action. Held by the row's `representedObject`, so it
    /// lives exactly as long as the menu.
    @MainActor
    private final class Handler: NSObject {
        let run: @MainActor () -> Void

        init(_ run: @escaping @MainActor () -> Void) {
            self.run = run
        }

        // A distinct name keeps #selector from resolving NSObject.perform(_:).
        @objc func invokeMenuAction(_ sender: NSMenuItem) {
            run()
        }
    }

    /// The menu `present` built, until the deferred block opens it.
    private var pendingMenu: NSMenu?

    func present(_ items: [DropletSettingsToolbarMenuItem]) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in items {
            menu.addItem(makeItem(item))
        }
        pendingMenu = menu
        // One turn later, so the pill's press paints before the menu's
        // tracking loop takes the run loop. A default-mode run-loop block,
        // never a main-queue one: tracking started inside a main-queue block
        // held the main queue for as long as the menu was open, so Droppy's
        // notch, its timers and the hang watchdog's own ping waited behind a
        // droplet's toolbar menu (crash inbox 7217c5e7: 13 s). The block
        // takes the menu, so two quick presses open it once, not twice in a
        // row.
        DropletMainRunLoop.performInDefaultMode { [weak self] in
            guard let self, let menu = self.pendingMenu else { return }
            self.pendingMenu = nil
            // A toolbar item's view is not always in a window (AppKit can
            // host it in a viewer of its own), and `popUp(positioning:at:in:)`
            // asserts on a view that has none: open at the pointer then.
            if let anchor = self.anchor, anchor.window != nil {
                let below = anchor.isFlipped ? anchor.bounds.height + 4 : -4
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: below), in: anchor)
            } else if let window = NSApp.keyWindow ?? NSApp.mainWindow,
                      let content = window.contentView {
                let point = content.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                menu.popUp(positioning: nil, at: point, in: content)
            }
        }
    }

    private func makeItem(_ item: DropletSettingsToolbarMenuItem) -> NSMenuItem {
        switch item.kind {
        case .separator:
            return .separator()
        case .header:
            return .sectionHeader(title: DropletStrings.localized(item.title))
        case .action:
            let title = DropletStrings.localized(item.title)
            let menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            if let action = item.action {
                let handler = Handler(action)
                menuItem.target = handler
                menuItem.action = #selector(Handler.invokeMenuAction(_:))
                menuItem.representedObject = handler
            }
            menuItem.isEnabled = item.isEnabled
            menuItem.state = item.isOn ? .on : .off
            if let systemImage = item.systemImage {
                // Filled, like the rest of Droppy's glyphs.
                menuItem.image = DroppyFilledSymbol.image(systemImage)
            }
            if item.isDestructive {
                menuItem.attributedTitle = NSAttributedString(
                    string: title,
                    attributes: [
                        .foregroundColor: NSColor.systemRed,
                        .font: NSFont.menuFont(ofSize: 0),
                    ]
                )
            }
            return menuItem
        }
    }
}

/// The view a toolbar menu opens under: the pill's own frame.
private struct DropletSettingsToolbarMenuAnchor: NSViewRepresentable {
    let presenter: DropletSettingsToolbarMenuPresenter

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        presenter.anchor = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        presenter.anchor = view
    }
}

/// A page's own on/off switch, as a pill in Droppy's Settings toolbar
/// (DroppyKit 1.18.0), where every feature page of Droppy keeps its own.
///
/// `title` is what it switches, for VoiceOver and the tooltip:
/// "Enable Proofread". Put it last in the cluster.
public struct DropletSettingsToolbarSwitch: View {
    private let title: String
    @Binding private var isOn: Bool

    /// Creates a switch pill.
    public init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        self._isOn = isOn
    }

    public var body: some View {
        DropletSettingsToolbarPill {
            Toggle(isOn: $isOn) {
                Text(title)
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .fixedSize()
            .dropletSettingsToolbarPillContent()
        }
        .fixedSize()
        .help(Text(title))
    }
}

/// A search over the page, as a pill in Droppy's Settings toolbar
/// (DroppyKit 1.18.0).
///
/// Always open, the way the Store's search is: a magnifier, the field, and
/// a clear button while there is text. Escape clears it. `width` is the
/// field's; keep it narrow, since the toolbar also holds the page title.
///
/// Inside Droppy it is the system's own toolbar search, the very field the
/// Store's list shows: the host draws it and this view only hands it the
/// text and the prompt. The pill below is what a host without one draws.
public struct DropletSettingsToolbarSearchField: View {
    @Binding private var text: String
    private let prompt: String
    private let width: CGFloat

    /// Creates a search pill.
    public init(text: Binding<String>, prompt: String, width: CGFloat = 120) {
        self._text = text
        self.prompt = prompt
        self.width = width
    }

    public var body: some View {
        if let provider = DroppyKitSurfaceBridge.settingsToolbarSearchProvider {
            provider($text, DropletStrings.localized(prompt))
        } else {
            pill
        }
    }

    private var pill: some View {
        DropletSettingsToolbarPill {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: DropletSettingsToolbarMetrics.glyphSize, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField(DropletStrings.localized(prompt), text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: DropletSettingsToolbarMetrics.titleSize))
                    .frame(width: width)
                    .onExitCommand { text = "" }
                // Always laid out, so the pill keeps its width as text comes
                // and goes.
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: DropletSettingsToolbarMetrics.glyphSize))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .opacity(text.isEmpty ? 0 : 1)
                .disabled(text.isEmpty)
                .accessibilityLabel(Text("Clear"))
            }
            .dropletSettingsToolbarPillContent(horizontalPadding: 12)
        }
        .fixedSize()
    }
}

public extension DroppyKitSurfaceBridge {
    /// The host's own toolbar search, for ``DropletSettingsToolbarSearchField``.
    /// `nil` outside Droppy.
    @MainActor private(set) static var settingsToolbarSearchProvider: ((Binding<String>, String) -> AnyView)?

    /// Installs the host's Settings toolbar search: given the page's text and
    /// its prompt, the view that makes the host show its native search for
    /// them. **Host processes only**, once, at launch, before any droplet is
    /// loaded.
    ///
    /// - Returns: `true` when this call installed it, `false` when one was
    ///   already installed and nothing changed.
    @MainActor
    @discardableResult
    static func installSettingsToolbarSearchProvider(
        _ provider: @escaping (Binding<String>, String) -> AnyView
    ) -> Bool {
        guard settingsToolbarSearchProvider == nil else { return false }
        settingsToolbarSearchProvider = provider
        return true
    }

    /// The host's toolbar pill around a control. `nil` outside Droppy.
    @MainActor private(set) static var settingsToolbarPillProvider: ((AnyView) -> AnyView)?

    /// Installs the host's Settings toolbar pill. **Host processes only**,
    /// once, at launch, before any droplet is loaded (DroppyKit 1.18.0).
    ///
    /// - Returns: `true` when this call installed it, `false` when one was
    ///   already installed and nothing changed.
    @MainActor
    @discardableResult
    static func installSettingsToolbarPillProvider(_ provider: @escaping (AnyView) -> AnyView) -> Bool {
        guard settingsToolbarPillProvider == nil else { return false }
        settingsToolbarPillProvider = provider
        return true
    }
}
