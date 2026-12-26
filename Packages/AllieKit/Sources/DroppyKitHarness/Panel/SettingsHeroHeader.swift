import SwiftUI
import DroppyKit

/// Layout constants for the one settings page opener. Non-generic on purpose so
/// call sites can read `SettingsHeroHeaderMetrics.iconSize` without naming a
/// generic parameter.
enum SettingsHeroHeaderMetrics {
    /// Icon tile side. Droplet icons, the Store storefront badge and the
    /// Permissions seal all render at this size.
    static let iconSize: CGFloat = 64
    /// Continuous corner radius of that tile.
    static let iconCornerRadius: CGFloat = 16
    /// Icon to text-block gap.
    static let iconToTextSpacing: CGFloat = 12
    /// Title to subtitle gap.
    static let titleToSubtitleSpacing: CGFloat = 5
    static let titleFontSize: CGFloat = 24
    static let subtitleFontSize: CGFloat = 13
    /// Subtitle wrap width. Keeps a long line from spanning a wide pane.
    static let subtitleMaxWidth: CGFloat = 420
    static let bottomPadding: CGFloat = 22
    static let horizontalPadding: CGFloat = 24

    // Creator badge ("By …") — a small translucent capsule sitting to the
    // RIGHT of the description, on the same line.
    static let creatorBadgeFontSize: CGFloat = 11
    static let creatorBadgeHorizontalPadding: CGFloat = 10
    static let creatorBadgeVerticalPadding: CGFloat = 4
    static let creatorBadgeSpacing: CGFloat = 8
    /// Gap between a wrapped description and the line under it that carries
    /// the info glyph and the creator badge.
    static let wrappedMetaRowSpacing: CGFloat = 6
}

/// The page opener every settings page with a hero renders: icon over title
/// over a one-line description, centered and chrome free.
///
/// THERE IS EXACTLY ONE OF THESE. Droplet detail pages
/// (`ExtensionDetailHeader.inlineHero`), the Store catalog
/// (`ExtensionsShopView.storeHeader`) and Permissions
/// (`SettingsPermissionsPage.hero`) all render through this view, and
/// `scripts/tests/settings_hero_header_shared_component_contract.test.mjs`
/// fails if any of them grows a private lookalike instead. The three used to be
/// three hand-copied VStacks; the first spacing tweak to one of them would have
/// silently drifted the other two.
///
/// The icon slot is a builder that receives the tile size and corner radius, so
/// no call site restates those numbers.
///
/// Callers keep ownership of what surrounds the hero, such as the search anchor
/// on droplet pages. In the app the page title is the window's own toolbar
/// title (`settingsNativeTitleSource`). The DroppyKit harness, which still
/// draws a sticky chrome with a compact title, adds `settingsMorphHeroAnchor`
/// to its copy of this view through scripts/sync_droppykit.sh.
struct SettingsHeroHeader<Icon: View>: View {
    let title: String
    let subtitle: String
    /// Optional attribution (e.g. "By Anurag") rendered as a small translucent
    /// capsule to the right of the description. Nil on pages with no creator.
    var creatorBadge: String? = nil
    /// The droplet's info glyph, at the end of the description: hover it for
    /// what the droplet does. It used to sit in the page's toolbar beside the
    /// Get / Delete pill (Jordy, 2026-09-23: move it under the name).
    var info: AnyView? = nil
    private let icon: Icon

    init(
        title: String,
        subtitle: String,
        creatorBadge: String? = nil,
        info: AnyView? = nil,
        @ViewBuilder icon: (_ size: CGFloat, _ cornerRadius: CGFloat) -> Icon
    ) {
        self.title = title
        self.subtitle = subtitle
        self.creatorBadge = creatorBadge
        self.info = info
        self.icon = icon(
            SettingsHeroHeaderMetrics.iconSize,
            SettingsHeroHeaderMetrics.iconCornerRadius
        )
    }

    var body: some View {
        VStack(spacing: SettingsHeroHeaderMetrics.iconToTextSpacing) {
            icon

            VStack(spacing: SettingsHeroHeaderMetrics.titleToSubtitleSpacing) {
                Text(verbatim: title)
                    .font(.system(size: SettingsHeroHeaderMetrics.titleFontSize, weight: .bold))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)

                // One line when the description, its info glyph and the badge
                // fit side by side. When they do not, the description wraps on
                // its own, centered, and the glyph and badge share one centered
                // line under it. Beside a wrapped block the glyph clung to the
                // block's right edge at the last line's baseline and the badge
                // floated at the block's vertical middle, so neither lined up
                // with the text or with each other (Dinanath's Thump page,
                // 2026-09-24).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: SettingsHeroHeaderMetrics.creatorBadgeSpacing) {
                        HStack(alignment: .lastTextBaseline, spacing: 4) {
                            subtitleText
                                .lineLimit(1)
                                .fixedSize()

                            if let info {
                                info
                            }
                        }

                        if let creatorBadge {
                            creatorBadgeView(creatorBadge)
                        }
                    }

                    VStack(spacing: SettingsHeroHeaderMetrics.wrappedMetaRowSpacing) {
                        subtitleText
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)

                        if info != nil || creatorBadge != nil {
                            HStack(spacing: SettingsHeroHeaderMetrics.creatorBadgeSpacing) {
                                if let info {
                                    info
                                }
                                if let creatorBadge {
                                    creatorBadgeView(creatorBadge)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: SettingsHeroHeaderMetrics.subtitleMaxWidth)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, SettingsHeroHeaderMetrics.bottomPadding)
        .padding(.horizontal, SettingsHeroHeaderMetrics.horizontalPadding)
        .settingsMorphHeroAnchor(title: title)
        .accessibilityAddTraits(.isHeader)
    }

    private var subtitleText: some View {
        Text(verbatim: subtitle)
            .font(.system(size: SettingsHeroHeaderMetrics.subtitleFontSize, weight: .regular))
            // Semantic secondary, NOT primary with an alpha literal:
            // `.opacity()` multiplies against a semantic color that
            // already carries alpha, so a literal here would land at
            // roughly half the intended value.
            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
    }

    private func creatorBadgeView(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: SettingsHeroHeaderMetrics.creatorBadgeFontSize, weight: .semibold))
            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            .padding(.horizontal, SettingsHeroHeaderMetrics.creatorBadgeHorizontalPadding)
            .padding(.vertical, SettingsHeroHeaderMetrics.creatorBadgeVerticalPadding)
            .background(
                Capsule().fill(AdaptiveColors.overlayAuto(0.10))
            )
    }
}
