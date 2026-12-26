//
//  DropletModernSettingsKit.swift
//  DroppyKit
//
//  Modern macOS 27 Settings Form parity building blocks for droplets (1.35.0):
//  hero headers, centered 36pt Liquid Glass top bars, visual picker tiles,
//  4-column tactile toggle tile grids, and Settings Search anchor focus.
//

import AppKit
import SwiftUI

// MARK: - 1. Hero Header

/// Centered, chrome-free settings page opener matching Droppy's own
/// `SettingsHeroHeader` (`64pt` icon tile, `24pt` bold title, `13pt` secondary
/// subtitle, optional badge pill) (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletSettingsHeroHeader<Icon: View>: View {
    public static var iconSize: CGFloat { 64 }
    public static var iconCornerRadius: CGFloat { 16 }

    public let title: String
    public let subtitle: String
    public let badge: String?
    private let icon: Icon

    /// Creates a hero header with a custom icon builder receiving the exact
    /// tile size (`64pt`) and continuous corner radius (`16pt`).
    public init(
        title: String,
        subtitle: String,
        badge: String? = nil,
        @ViewBuilder icon: (_ size: CGFloat, _ cornerRadius: CGFloat) -> Icon
    ) {
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.icon = icon(Self.iconSize, Self.iconCornerRadius)
    }

    public var body: some View {
        VStack(spacing: 12) {
            icon

            VStack(spacing: 5) {
                Text(verbatim: title)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .multilineTextAlignment(.center)

                if !subtitle.isEmpty || badge != nil {
                    HStack(spacing: 8) {
                        if !subtitle.isEmpty {
                            Text(verbatim: subtitle)
                                .font(.system(size: 13, weight: .regular))
                                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                                .multilineTextAlignment(.center)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        if let badge, !badge.isEmpty {
                            Text(verbatim: badge)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(AdaptiveColors.overlayAuto(0.08))
                                )
                        }
                    }
                    .frame(maxWidth: 420)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 22)
        .padding(.horizontal, 24)
        .accessibilityAddTraits(.isHeader)
    }
}

public extension DropletSettingsHeroHeader where Icon == AnyView {
    /// Convenience initializer rendering a filled SF Symbol inside a soft
    /// rounded-square hero badge.
    init(
        title: String,
        subtitle: String,
        systemImage: String,
        tint: Color = AdaptiveColors.selectionBlueAuto,
        badge: String? = nil
    ) {
        self.init(title: title, subtitle: subtitle, badge: badge) { size, cornerRadius in
            AnyView(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(tint.opacity(0.16))
                    Image(systemName: DroppyFilledSymbol.name(systemImage))
                        .font(.system(size: size * 0.44, weight: .semibold))
                        .foregroundStyle(tint)
                        .symbolVariant(.fill)
                }
                .frame(width: size, height: size)
            )
        }
    }
}

// MARK: - 2. Centered Liquid Glass Top Bar

/// Centered `36pt` floating Liquid Glass capsule container matching Droppy's
/// `SettingsTopBar` (1.35.0).
///
/// Place ``DropletSettingsTopBarButton`` items, ``DropletSettingsTopBarDivider``
/// dividers, or compact controls inside. On macOS 26+ this draws native Liquid
/// Glass (or delegates to the host's toolbar pill surface); on macOS 14-25 it
/// falls back cleanly to a regular material capsule.
///
/// Available from DroppyKit 1.35.0.
public struct DropletSettingsTopBar<Content: View>: View {
    public static var barHeight: CGFloat { 36 }
    public static var toolDiameter: CGFloat { 28 }
    public static var horizontalInset: CGFloat { 4 }

    private let content: Content
    @Environment(\.droppyGlassControlsFlat) private var prefersFlat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        let inner = HStack(spacing: 4) {
            content
        }
        .padding(.horizontal, Self.horizontalInset)
        .frame(height: Self.barHeight)
        .symbolVariant(.fill)
        let usesFlat = prefersFlat || reduceTransparency || DroppyKitFlatButtonsObserver.shared.useFlatButtons

        HStack {
            Spacer(minLength: 0)
            if let provider = DroppyKitSurfaceBridge.settingsToolbarPillProvider {
                provider(AnyView(inner))
            } else if usesFlat {
                inner
                    .background(
                        Capsule(style: .continuous)
                            .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                    )
            } else if #available(macOS 26.0, *) {
                inner
                    .glassEffect(.regular, in: Capsule(style: .continuous))
            } else {
                inner
                    .background(Capsule(style: .continuous).fill(.regularMaterial))
            }
            Spacer(minLength: 0)
        }
    }
}

/// Hairline vertical divider (`1pt x 16pt`) separating groups inside
/// ``DropletSettingsTopBar`` (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletSettingsTopBarDivider: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .fill(AdaptiveColors.subtleBorderAuto)
            .frame(width: 1, height: 16)
            .padding(.horizontal, 2)
            .accessibilityHidden(true)
    }
}

/// Tactile `28pt` tool button designed to live inside ``DropletSettingsTopBar``
/// (1.35.0).
///
/// Renders as a circular icon-only button when `title` is `nil`, or a labeled
/// capsule pill when `title` is provided.
///
/// Available from DroppyKit 1.35.0.
public struct DropletSettingsTopBarButton: View {
    public let title: String?
    public let systemImage: String?
    public let isActive: Bool
    public let action: @MainActor @Sendable () -> Void

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    public init(
        title: String? = nil,
        systemImage: String? = nil,
        isActive: Bool = false,
        action: @escaping @MainActor @Sendable () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isActive = isActive
        self.action = action
    }

    private var hasTitle: Bool {
        guard let title else { return false }
        return !title.isEmpty
    }

    public var body: some View {
        Button {
            action()
        } label: {
            HStack(spacing: 5) {
                if let systemImage, !systemImage.isEmpty {
                    Image(systemName: DroppyFilledSymbol.name(systemImage))
                        .font(.system(size: hasTitle ? 13 : 14.5, weight: .semibold))
                        .symbolVariant(.fill)
                }
                if let title, !title.isEmpty {
                    Text(verbatim: title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .foregroundStyle(isActive ? AdaptiveColors.selectionBlueAuto : AdaptiveColors.primaryTextAuto)
            .padding(.horizontal, hasTitle ? 11 : 0)
            .frame(minWidth: DropletSettingsTopBar<EmptyView>.toolDiameter)
            .frame(height: DropletSettingsTopBar<EmptyView>.toolDiameter)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isActive
                            ? AdaptiveColors.selectionBlueAuto.opacity(0.16)
                            : (isHovered ? AdaptiveColors.overlayAuto(0.10) : .clear)
                    )
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

// MARK: - 3. Visual Picker Tile

/// Visual selection tile matching Droppy's `PickerTile` family (`100x48`
/// standard or `72x48` dense, `6pt` continuous corners, crisp accent selection
/// ring, and sentence-case caption underneath) (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletSettingsPickerTile<Thumbnail: View>: View {
    public static var standardSize: CGSize { CGSize(width: 100, height: 48) }
    public static var denseSize: CGSize { CGSize(width: 72, height: 48) }
    public static var cornerRadius: CGFloat { 6 }

    public let title: String
    public let isSelected: Bool
    public let isDense: Bool
    public let action: @MainActor @Sendable () -> Void
    private let thumbnail: Thumbnail

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    public init(
        title: String,
        isSelected: Bool,
        isDense: Bool = false,
        action: @escaping @MainActor @Sendable () -> Void,
        @ViewBuilder thumbnail: () -> Thumbnail
    ) {
        self.title = title
        self.isSelected = isSelected
        self.isDense = isDense
        self.action = action
        self.thumbnail = thumbnail()
    }

    private var tileSize: CGSize {
        isDense ? Self.denseSize : Self.standardSize
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)

        Button {
            action()
        } label: {
            VStack(spacing: 6) {
                thumbnail
                    .frame(width: tileSize.width, height: tileSize.height)
                    .background(
                        shape.fill(
                            colorScheme == .dark
                                ? Color.white.opacity(isHovered ? 0.09 : 0.06)
                                : Color.black.opacity(isHovered ? 0.06 : 0.04)
                        )
                    )
                    .clipShape(shape)
                    .overlay(
                        shape.strokeBorder(
                            isSelected
                                ? AdaptiveColors.selectionBlueAuto
                                : AdaptiveColors.overlayAuto(isHovered ? 0.18 : 0.08),
                            lineWidth: isSelected ? 2 : 0.5
                        )
                    )

                Text(verbatim: title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(
                        SettingsSelectionChrome.onSurfaceLabelColor(
                            isSelected: isSelected,
                            isEnabled: isEnabled
                        )
                    )
                    .lineLimit(1)
                    .frame(width: tileSize.width)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PickerTilePressButtonStyle())
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct PickerTilePressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 4. 4-Column Tactile Toggle Tile Grid

/// One toggleable capability or option item displayed inside
/// ``DropletSettingsToggleTileGrid`` (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletSettingsToggleTileItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let systemImage: String
    public let isEnabled: Bool

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        isEnabled: Bool
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.isEnabled = isEnabled
    }
}

/// Four-column tactile toggle tile grid matching Droppy's Transform operations
/// grid (1.35.0).
///
/// Renders filled SF Symbol icon badges, active accent wash fills, and an
/// optional section header with an `"X of Y enabled"` monospaced counter.
///
/// Available from DroppyKit 1.35.0.
public struct DropletSettingsToggleTileGrid: View {
    public let title: String?
    public let items: [DropletSettingsToggleTileItem]
    public let columns: Int
    public let showsEnabledCount: Bool
    public let onToggle: @MainActor @Sendable (String) -> Void

    public init(
        title: String? = nil,
        items: [DropletSettingsToggleTileItem],
        columns: Int = 4,
        showsEnabledCount: Bool = true,
        onToggle: @escaping @MainActor @Sendable (String) -> Void
    ) {
        self.title = title
        self.items = items
        self.columns = max(1, columns)
        self.showsEnabledCount = showsEnabledCount
        self.onToggle = onToggle
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: DroppySpacing.sm), count: columns)
    }

    private var enabledCount: Int {
        items.filter(\.isEnabled).count
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DroppySettingsLayoutMetrics.sectionHeaderSpacing) {
            if let title, !title.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: DroppySpacing.sm) {
                    settingsSectionHeader(LocalizedStringKey(title))
                    Spacer(minLength: DroppySpacing.sm)
                    if showsEnabledCount {
                        Text(verbatim: "\(enabledCount) of \(items.count) enabled")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                            .lineLimit(1)
                    }
                }
            }

            LazyVGrid(columns: gridColumns, spacing: DroppySpacing.sm) {
                ForEach(items) { item in
                    ToggleTileButton(item: item) {
                        onToggle(item.id)
                    }
                }
            }
        }
        .symbolVariant(.fill)
    }
}

private struct ToggleTileButton: View {
    let item: DropletSettingsToggleTileItem
    let onToggle: @MainActor @Sendable () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var cardFill: Color {
        if item.isEnabled {
            return AdaptiveColors.selectionBlueAuto.opacity(
                colorScheme == .dark
                    ? (isHovered ? 0.22 : 0.16)
                    : (isHovered ? 0.15 : 0.11)
            )
        }
        if colorScheme == .dark {
            return Color.white.opacity(isHovered ? 0.08 : 0.045)
        }
        return Color.black.opacity(isHovered ? 0.06 : 0.035)
    }

    private var badgeFill: Color {
        if item.isEnabled {
            return AdaptiveColors.selectionBlueAuto.opacity(colorScheme == .dark ? 0.24 : 0.15)
        }
        return colorScheme == .dark
            ? Color.white.opacity(0.06)
            : Color.black.opacity(0.055)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DroppyRadius.ms, style: .continuous)

        Button {
            onToggle()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: DroppyRadius.small, style: .continuous)
                        .fill(badgeFill)
                    Image(systemName: DroppyFilledSymbol.name(item.systemImage))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(
                            item.isEnabled
                                ? AdaptiveColors.selectionBlueAuto
                                : Color(nsColor: .tertiaryLabelColor)
                        )
                        .symbolVariant(.fill)
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(
                            item.isEnabled
                                ? AdaptiveColors.primaryTextAuto
                                : AdaptiveColors.secondaryTextAuto
                        )
                        .lineLimit(1)

                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(
                                item.isEnabled
                                    ? AdaptiveColors.secondaryTextAuto
                                    : Color(nsColor: .tertiaryLabelColor)
                            )
                            .lineLimit(2)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(cardFill))
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(PickerTilePressButtonStyle())
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityAddTraits(item.isEnabled ? .isSelected : [])
    }
}

// MARK: - 5. Settings Search Anchor

private struct DropletSettingsHighlightedSearchAnchorKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

public extension EnvironmentValues {
    /// Active Settings Search anchor identifier highlighted by the host
    /// (1.35.0). Read automatically by `.dropletSettingsSearchAnchor(_:)`.
    var dropletSettingsHighlightedSearchAnchor: String? {
        get { self[DropletSettingsHighlightedSearchAnchorKey.self] }
        set { self[DropletSettingsHighlightedSearchAnchorKey.self] = newValue }
    }
}

private struct DropletSettingsSearchAnchorModifier: ViewModifier {
    let id: String
    @Environment(\.dropletSettingsHighlightedSearchAnchor) private var highlightedAnchor

    private var isHighlighted: Bool {
        highlightedAnchor == id
    }

    func body(content: Content) -> some View {
        content
            .id(id)
            .background(
                RoundedRectangle(cornerRadius: DroppyRadius.small, style: .continuous)
                    .fill(isHighlighted ? AdaptiveColors.selectionBlueAuto.opacity(0.14) : .clear)
                    .animation(.easeInOut(duration: 0.25), value: isHighlighted)
            )
    }
}

public extension View {
    /// Registers a stable Settings Search anchor on a droplet settings row,
    /// section, or control so Droppy's Settings Search can scroll directly to
    /// it and highlight it in place (1.35.0).
    ///
    /// Available from DroppyKit 1.35.0.
    func dropletSettingsSearchAnchor(_ id: String) -> some View {
        modifier(DropletSettingsSearchAnchorModifier(id: id))
    }
}
