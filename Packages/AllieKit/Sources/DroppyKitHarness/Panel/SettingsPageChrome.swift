//
//  SettingsPageChrome.swift
//  DroppyKit
//
//  The sticky chrome every Settings page wears: the glass navigation capsule,
//  the morphing compact title, the scroll-fading top veil, and the insets the
//  first card clears.
//
//  Copied from Droppy's `SettingsPageHeaderMorph`. Kept in step by
//  `scripts/sync_droppykit_tokens.sh`, which fails when the two drift.
//
//  It is here for the same reason the sidebar is: without it a droplet's page
//  starts hard against the top of the sheet, with no chrome row and none of
//  the 72pt inset the host reserves. That reads as a different panel even when
//  every card below is identical.
//

import SwiftUI
import DroppyKit

// MARK: - Metrics

/// The chrome bar's geometry. One source of truth for every Settings page.
public enum DroppySettingsPageHeaderMetrics {
    /// Height of the masked glass veil at the pane's top edge.
    public static let veilHeight: CGFloat = 72

    /// Symmetrical inset from the detail sheet's edge to the chrome capsules.
    /// Leading and trailing must share this exact value or they drift per page.
    public static let chromeHorizontalPadding: CGFloat = 14
    /// Top inset of the sticky chrome row.
    public static let chromeTopPadding: CGFloat = 12
    /// Inner content height shared by every chrome capsule.
    public static let chromeCapsuleContentHeight: CGFloat = 28
    /// Vertical pad inside every chrome capsule.
    public static let chromeCapsuleVerticalPadding: CGFloat = 4
    /// Horizontal pad for a text or icon chrome pill.
    public static let chromeCapsuleHorizontalPadding: CGFloat = 14
    /// Tight inner pad for an icon-only capsule.
    public static let chromeIconCapsuleInnerHorizontalPadding: CGFloat = 3
    /// Hairline divider height inside a grouped capsule.
    public static let chromeDividerHeight: CGFloat = 14

    /// Total chrome capsule height. Use this for footprint maths; never invent
    /// a per-page height.
    public static var chromeCapsuleHeight: CGFloat {
        chromeCapsuleContentHeight + (chromeCapsuleVerticalPadding * 2)
    }

    /// The sticky chrome's footprint. The first content clears this.
    public static var chromeOccupiedHeight: CGFloat {
        chromeTopPadding + chromeCapsuleHeight
    }

    /// Open breath under the chrome before the first content.
    public static let contentBreathBelowChrome: CGFloat = 28

    /// Scroll padding above the first card, so every page matches and none can
    /// drift.
    public static var contentTopInset: CGFloat {
        chromeOccupiedHeight + contentBreathBelowChrome
    }

    /// A page with no large hero: the compact title appears quickly.
    public static let scrollTitleStartOffset: CGFloat = 10
    public static let scrollTitleEndOffset: CGFloat = 44
    /// A page with a large in-content hero.
    public static let heroCollapseStartOffset: CGFloat = 48
    public static let heroCollapseEndOffset: CGFloat = 100
    /// Progress is quantized so imperceptible scroll frames invalidate nothing.
    public static let progressQuantum: CGFloat = 0.02

    /// Collapse progress for a scroll offset.
    public static func progress(forTravel travel: CGFloat, usesContentHero: Bool) -> CGFloat {
        let start = usesContentHero ? heroCollapseStartOffset : scrollTitleStartOffset
        let end = usesContentHero ? heroCollapseEndOffset : scrollTitleEndOffset
        guard end > start else { return travel > start ? 1 : 0 }
        let raw = (travel - start) / (end - start)
        let clamped = min(max(raw, 0), 1)
        // Quantized here, at the source, which is what keeps the value stable
        // across scroll frames instead of invalidating on every pixel.
        return (clamped / progressQuantum).rounded() * progressQuantum
    }
}

// MARK: - Glass helpers

/// The Liquid Glass capsule every settings chrome control wears.
@ViewBuilder
public func droppySettingsChromeGlassCapsule<Content: View>(
    @ViewBuilder content: () -> Content
) -> some View {
    if #available(macOS 26.0, *) {
        content()
            .glassEffect(.regular.interactive(), in: Capsule(style: .continuous))
    } else {
        content()
            .background(Capsule(style: .continuous).fill(.ultraThinMaterial))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(AdaptiveColors.overlayAuto(0.14), lineWidth: 0.5)
            }
    }
}

/// The circle twin of ``droppySettingsChromeGlassCapsule(content:)`` - same
/// recipe, round silhouette.
@ViewBuilder
public func droppySettingsChromeGlassCircle<Content: View>(
    @ViewBuilder content: () -> Content
) -> some View {
    if #available(macOS 26.0, *) {
        content()
            .glassEffect(.regular.interactive(), in: Circle())
    } else {
        content()
            .background(Circle().fill(.ultraThinMaterial))
            .overlay {
                Circle().strokeBorder(AdaptiveColors.overlayAuto(0.14), lineWidth: 0.5)
            }
    }
}

// MARK: - Top veil

/// The appearance-adaptive scrim over the detail sheet's top edge.
///
/// Nearly invisible at rest, ramping to a glass wash as the page scrolls, and
/// masked to a gradient so it never shows a hard cut-off line. The scrim tracks
/// appearance - black over the dark sheet, white over the light one; a
/// hard-coded black wash makes light mode look dirty.
public struct DroppySettingsPaneTopVeil: View {
    private let progress: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    public init(progress: CGFloat) {
        self.progress = progress
    }

    public var body: some View {
        let veilOpacity = 0.08 + 0.92 * Double(progress)
        let isDark = colorScheme == .dark
        let scrimOpacity = isDark
            ? (0.42 + 0.28 * Double(progress))
            : (0.48 + 0.30 * Double(progress))

        ZStack {
            if #available(macOS 26.0, *) {
                Rectangle().fill(.clear).glassEffect(.regular, in: Rectangle())
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }

            Rectangle().fill((isDark ? Color.black : Color.white).opacity(scrimOpacity))
        }
        .opacity(veilOpacity)
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.38),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .frame(height: DroppySettingsPageHeaderMetrics.veilHeight)
        .allowsHitTesting(false)
    }
}

// MARK: - Navigation

/// Whether the chrome's back and forward arrows are live.
public struct DroppySettingsChromeNavigation: Equatable {
    public var canGoBack: Bool
    public var canGoForward: Bool

    public init(canGoBack: Bool = false, canGoForward: Bool = false) {
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
    }

    /// Both arrows dimmed.
    public static let disabled = DroppySettingsChromeNavigation()
}

/// One arrow inside the navigation capsule.
struct DroppySettingsChromeNavButton: View {
    let systemName: String
    let enabled: Bool
    let accessibilityTitle: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(
                    AdaptiveColors.primaryTextAuto.opacity(enabled ? (isHovering ? 1.0 : 0.92) : 0.32)
                )
                .frame(
                    width: DroppySettingsPageHeaderMetrics.chromeCapsuleContentHeight,
                    height: DroppySettingsPageHeaderMetrics.chromeCapsuleContentHeight
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering in
            withAnimation(DroppyAnimation.hoverQuick) { isHovering = hovering }
        }
        .help(Text(verbatim: accessibilityTitle))
        .accessibilityLabel(Text(verbatim: accessibilityTitle))
    }
}

// MARK: - Sticky chrome

/// The sticky top chrome: a glass navigation capsule on the leading edge, the
/// compact page title that morphs in as the hero scrolls away, and an optional
/// trailing accessory.
public struct DroppySettingsStickyChrome<Accessory: View>: View {
    private let title: String
    private let progress: CGFloat
    private let navigation: DroppySettingsChromeNavigation
    private let onBack: () -> Void
    private let onForward: () -> Void
    private let accessory: Accessory

    public init(
        title: String,
        progress: CGFloat,
        navigation: DroppySettingsChromeNavigation = .disabled,
        onBack: @escaping () -> Void = {},
        onForward: @escaping () -> Void = {},
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.progress = progress
        self.navigation = navigation
        self.onBack = onBack
        self.onForward = onForward
        self.accessory = accessory()
    }

    public var body: some View {
        HStack(spacing: DroppySpacing.smd) {
            navigationCapsule

            // The compact title fades in on the same progress the hero fades
            // out on, and is left-aligned beside the capsule so the morph
            // travels vertically rather than sideways.
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                .lineLimit(1)
                .opacity(Double(progress))
                .allowsHitTesting(false)

            Spacer(minLength: DroppySpacing.sm)

            accessory
        }
        .padding(.horizontal, DroppySettingsPageHeaderMetrics.chromeHorizontalPadding)
        .padding(.top, DroppySettingsPageHeaderMetrics.chromeTopPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var navigationCapsule: some View {
        droppySettingsChromeGlassCapsule {
            HStack(spacing: 0) {
                DroppySettingsChromeNavButton(
                    systemName: "chevron.left",
                    enabled: navigation.canGoBack,
                    accessibilityTitle: "Back",
                    action: onBack
                )

                Rectangle()
                    .fill(AdaptiveColors.overlayAuto(0.14))
                    .frame(width: 1, height: DroppySettingsPageHeaderMetrics.chromeDividerHeight)

                DroppySettingsChromeNavButton(
                    systemName: "chevron.right",
                    enabled: navigation.canGoForward,
                    accessibilityTitle: "Forward",
                    action: onForward
                )
            }
            .padding(.horizontal, DroppySettingsPageHeaderMetrics.chromeIconCapsuleInnerHorizontalPadding)
            .padding(.vertical, DroppySettingsPageHeaderMetrics.chromeCapsuleVerticalPadding)
        }
    }
}

public extension DroppySettingsStickyChrome where Accessory == EmptyView {
    /// A chrome row with no trailing accessory.
    init(
        title: String,
        progress: CGFloat,
        navigation: DroppySettingsChromeNavigation = .disabled,
        onBack: @escaping () -> Void = {},
        onForward: @escaping () -> Void = {}
    ) {
        self.init(
            title: title,
            progress: progress,
            navigation: navigation,
            onBack: onBack,
            onForward: onForward
        ) { EmptyView() }
    }
}

// MARK: - Scroll progress

/// Reports how far a settings page has scrolled, so the chrome's title can
/// morph in as the hero leaves.
///
/// Attach ``View/droppySettingsScrollProgress(usesContentHero:onChange:)`` to
/// the scrolled content and feed the value to
/// ``DroppySettingsStickyChrome`` and ``DroppySettingsPaneTopVeil``.
private struct DroppySettingsScrollProgressKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// A zero-height marker placed at the very top of a settings page's scrolled
/// content, which reports how far the page has travelled.
///
/// It has to be a marker rather than a measurement of the whole content: the
/// content's own frame starts at the top inset, not at zero, so measuring it
/// reports the page as already scrolled and the compact title is visible before
/// the user has touched the wheel.
public struct DroppySettingsScrollAnchor: View {
    private let usesContentHero: Bool

    /// - Parameter usesContentHero: `true` for a page with a large in-content
    ///   hero, which starts collapsing later.
    public init(usesContentHero: Bool = true) {
        self.usesContentHero = usesContentHero
    }

    public var body: some View {
        GeometryReader { proxy in
            let travel = -proxy.frame(in: .named(DroppySettingsScrollSpace.name)).minY
            Color.clear.preference(
                key: DroppySettingsScrollProgressKey.self,
                value: DroppySettingsPageHeaderMetrics.progress(
                    forTravel: travel,
                    usesContentHero: usesContentHero
                )
            )
        }
        .frame(height: 0)
    }
}

public extension View {
    /// Receives the collapse progress published by ``DroppySettingsScrollAnchor``.
    ///
    /// Apply to the `ScrollView` or anything above it.
    func droppySettingsScrollProgress(onChange: @escaping (CGFloat) -> Void) -> some View {
        onPreferenceChange(DroppySettingsScrollProgressKey.self) { progress in
            onChange(progress)
        }
    }

    /// Names the coordinate space the scroll progress is measured in. Apply to
    /// the `ScrollView`.
    func droppySettingsScrollSpace() -> some View {
        coordinateSpace(name: DroppySettingsScrollSpace.name)
    }
}

enum DroppySettingsScrollSpace {
    static let name = "droppykit.settings.scroll"
}
