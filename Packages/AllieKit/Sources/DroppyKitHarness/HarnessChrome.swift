//
//  HarnessChrome.swift
//  DroppyKitHarness
//
//  The few pieces of furniture the harness adds on top of DroppyKit's own
//  settings components.
//
//  Everything that also exists in Droppy's Settings panel - the sidebar row,
//  the search capsule, the page opener, the section header, the cards and rows
//  - comes from ``DroppyKit`` and is mirrored from the host by
//  `scripts/sync_droppykit_tokens.sh`. Only what has no counterpart in the app
//  lives here: verdict pills and the empty state for a surface the droplet does
//  not provide.
//
//  The rule for this file: if you are about to write a number that also exists
//  in the host, it belongs in DroppyKit's design system instead, or the harness
//  goes back to being a careful guess at the real panel.
//

import SwiftUI
import DroppyKit

// MARK: - Status pill

/// A small tinted pill carrying a verdict: "Provided", "Missing", "Undeclared".
///
/// Sentence case, no border, separated from the row by fill contrast only -
/// Droppy's design language throughout.
struct HarnessPill: View {
    enum Tone {
        case neutral, good, warning, bad

        var background: Color {
            switch self {
            case .neutral: return AdaptiveColors.overlayAuto(0.09)
            case .good: return Color.green.opacity(0.18)
            case .warning: return Color.orange.opacity(0.20)
            case .bad: return Color.red.opacity(0.20)
            }
        }

        var foreground: Color {
            switch self {
            case .neutral: return AdaptiveColors.secondaryTextAuto
            case .good: return Color.green
            case .warning: return Color.orange
            case .bad: return Color.red
            }
        }
    }

    let text: String
    var tone: Tone = .neutral

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(tone.foreground)
            .padding(.horizontal, DroppySpacing.sm)
            .padding(.vertical, 3)
            .background { Capsule(style: .continuous).fill(tone.background) }
    }
}

// MARK: - Empty state

/// Shown on a surface page when the droplet does not provide that surface.
///
/// It names the protocol to conform to and the manifest value to add, because
/// "this droplet has no live activity" is only useful next to "conform to
/// `LiveActivityProviding`".
struct HarnessMissingSurface: View {
    let surface: String
    let protocolName: String
    let manifestValue: String

    var body: some View {
        VStack(spacing: DroppySpacing.md) {
            Image(systemName: "square.dashed")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            Text(verbatim: "This droplet provides no \(surface).")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(AdaptiveColors.primaryTextAuto)
            VStack(spacing: DroppySpacing.xs) {
                Text(verbatim: "Conform to \(protocolName), then add")
                Text(verbatim: "\"\(manifestValue)\" to surfaces in droplet.json.")
            }
            .font(.system(size: 12))
            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DroppySpacing.huge)
    }
}

// MARK: - Hero icon slots

/// The hero icon for a harness page: the same gradient squircle the sidebar
/// uses, at hero size.
///
/// Droppy's own pages put a real app icon here. A harness page is not a
/// droplet, so it wears the section tile instead, scaled through
/// ``DroppySettingsSidebarIconBadge``'s size parameters rather than through a
/// second copy of the recipe.
struct HarnessHeroIcon: View {
    let symbol: String
    let tint: Color
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        HarnessCategoryIcon(
            symbol: symbol,
            tint: tint,
            size: size,
            cornerRadius: cornerRadius
        )
    }
}

/// The droplet's own icon, rendered from its Icon Composer document when the
/// harness could rasterise one, and from the document's first layer otherwise.
struct HarnessDropletIcon: View {
    let image: NSImage?
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(AdaptiveColors.overlayAuto(0.10))
                    .overlay {
                        Image(systemName: "drop.fill")
                            .font(.system(size: size * 0.4, weight: .medium))
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Creator chip

/// The rounded creator mark plus name, as the Store draws it.
///
/// The avatar is clipped to a circle here, which is why a droplet ships a
/// square image with no rounding of its own - see ``DropletCreatorAvatar``.
struct HarnessCreatorChip: View {
    let name: String
    let kind: DropletCreator.Kind
    let avatar: NSImage?

    var body: some View {
        HStack(spacing: DroppySpacing.xsm) {
            Group {
                if let avatar {
                    Image(nsImage: avatar).resizable().interpolation(.high).scaledToFill()
                } else {
                    Circle()
                        .fill(AdaptiveColors.overlayAuto(0.12))
                        .overlay {
                            Text(verbatim: String(name.prefix(1)))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        }
                }
            }
            .frame(width: DropletCreatorAvatar.renderedSize, height: DropletCreatorAvatar.renderedSize)
            .clipShape(Circle())

            Text(verbatim: name)
                .font(.system(size: 12))
                .foregroundStyle(AdaptiveColors.primaryTextAuto)

            HarnessPill(
                text: kind == .droppy ? "By Droppy" : "Community",
                tone: kind == .droppy ? .good : .neutral
            )
        }
    }
}
