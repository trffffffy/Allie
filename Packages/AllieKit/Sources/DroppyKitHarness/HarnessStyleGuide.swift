//
//  HarnessStyleGuide.swift
//  DroppyKitHarness
//
//  The 1.21.0 and 1.22.0 style, drawn where a droplet's author looks: the
//  notch wrap resolved the way Droppy resolves it, the wash controls every
//  widget's buttons are (their sizes and the choice pills 1.22.0), and the
//  droplet's built icon in the six icon styles.
//

import AppKit
import SwiftUI
import DroppyKit

// MARK: - Notch wrap, the host's way

/// Where a solo widget that opted in to the notch wrap lands on a notched
/// shelf or on the camera island, and what it is told.
///
/// Mirrors Droppy's `NotchShelfView.soloNotchWrap` for a droplet's widget and
/// `DropletShelfWidgetView`'s hand-off: the card rises to the gap between the
/// shell's side wall and the card (17.5pt on the Regular shelf), its header
/// row is at least the declared height and tall enough that what follows it
/// clears the cutout's floor by 4pt, each band runs from the card's edge to
/// the drawn notch, and the droplet gets both numbers inside its
/// `contentInsets`, which is 0 on every edge while wrapped: Droppy clips a
/// wrapped card square, so nothing has a corner arc to clear.
///
/// On the camera island (`NotchWingWrap.geometry` with no shoulder) the
/// island's walls are the shell's edges, so the card rises to the island's
/// own 14 + 1.5 below the shell's top, which is the pill's; the cutout is the
/// pill plus the 6pt Droppy keeps on each side of it, 70pt; the floor to
/// clear is the pill's, 31pt down; and the shell is the island's, never
/// narrower than its 405pt minimum.
struct HarnessNotchWrapGeometry {
    /// What the droplet reads in `context.notchWrap`.
    let wrap: ShelfWidgetNotchWrap
    /// The widget's rectangle while wrapped: the classic one, taller by what
    /// the wrapped row adds over the declared header height.
    let cardSize: CGSize
    /// The shell's insets around the card: the host's edge insets with the
    /// wrapped row's top, plus the slot inset on every edge.
    let shellInsets: EdgeInsets

    /// How far under the cutout's floor the content after a droplet's
    /// wrapped row starts: Droppy's one clearance.
    static let floorClearance: CGFloat = DropletCutoutWrap.clearanceUnderCutout

    /// The insets a wrapped context hands the droplet, read from the SDK so
    /// the harness and the host can never disagree.
    static let wrappedContentInsets: EdgeInsets = ShelfWidgetContext(
        availableSize: .zero,
        isPaired: false,
        placement: .solo,
        isCompact: false,
        isShelfTransitioning: false,
        isPreview: false,
        surface: .builtInNotch,
        usesIslandCurvature: false,
        usesAdaptiveForegrounds: false,
        notchWrap: ShelfWidgetNotchWrap(headerHeight: 0, bandWidth: 0)
    ).contentInsets

    /// The verdict for one widget: the geometry, or why the host keeps the
    /// classic layout.
    enum Resolution {
        case wrapped(HarnessNotchWrapGeometry)
        case classic(reason: String)
    }

    /// Resolves the wrap for a solo card of `classicCardSize` around a
    /// cutout `cutoutWidth` wide and `cutoutHeight` tall in `mode`, at the
    /// Regular size: under a notch, its housing; on the camera island, the
    /// bare pill and its height (Droppy's one rule keeps the clearance).
    static func resolve(
        traits: ShelfWidgetNotchWrapTraits,
        classicCardSize: CGSize,
        mode: HarnessDisplayMode,
        cutoutWidth: CGFloat,
        cutoutHeight: CGFloat
    ) -> Resolution {
        let slot = DroppyShellMetrics.shelfWidgetSlotInset
        let edge: EdgeInsets
        // How far the shell's wall stands in from its frame at the top: the
        // opened 32pt shoulder on a notch, nothing on the camera island,
        // whose island walls are the frame's edges.
        let shoulder: CGFloat
        switch mode {
        case .notch:
            edge = DroppyShellMetrics.shelfContentInsets(usesNotchStyle: true, notchHeight: cutoutHeight)
            shoulder = DroppyShellMetrics.expandedNotchTopRadius
        case .cameraIsland:
            edge = DroppyShellMetrics.shelfContentInsets(cameraIslandHeight: cutoutHeight)
            shoulder = 0
        case .island:
            return .classic(reason: "The island on a display without a camera cutout has nothing to wrap around.")
        }
        let side = wrappedContentInsets.leading
        let top = wrappedContentInsets.top

        // The gap from the shell's straight wall to the card, past the
        // shoulder; the wrapped card sits the same distance below the
        // shell's top edge.
        let cardTop = edge.leading + slot - shoulder
        guard cardTop > 0 else { return .classic(reason: "The shell leaves no gap above the card.") }

        let shellWidth = max(
            classicCardSize.width + slot * 2 + edge.leading + edge.trailing,
            DroppyShellMetrics.shelfMinimumWidth(usesNotchStyle: mode == .notch)
        )
        // Each half's room, from the card's edge to the one clearance short of
        // the bare cutout: the band the host hands down.
        let hostBand = DropletCutoutWrap.bandBesideCutout(surfaceWidth: shellWidth, cutoutWidth: cutoutWidth)
            - edge.leading - slot
        // Droppy's one wrap rule, as the host calls it
        // (`NotchWingWrap.geometry`): the wall inset, the slot and the
        // declared extent must fit beside the bare cutout,
        // `DropletCutoutWrap.clearanceUnderCutout` clear of it, at the shell's
        // own width.
        let minimumBand = side + traits.besideExtent
        guard DropletCutoutWrap.fitsBesideCutout(
            surfaceWidth: shellWidth,
            cutoutWidth: cutoutWidth,
            besideExtent: edge.leading + slot + minimumBand
        ) else {
            let room = hostBand - side
            return .classic(
                reason: "Beside the camera there is \(Int(room))pt for each half, under the \(Int(minimumBand - side))pt the row declares, so Droppy keeps the classic header just under the cutout."
            )
        }

        let headerHeight = max(
            top + traits.headerHeight,
            (cutoutHeight + floorClearance - cardTop).rounded(.up)
        )
        let growth = max(0, headerHeight - top - traits.headerHeight)
        let rowTopInset = max(0, cardTop - slot)
        return .wrapped(
            HarnessNotchWrapGeometry(
                wrap: ShelfWidgetNotchWrap(
                    headerHeight: headerHeight - top,
                    bandWidth: hostBand.rounded(.down) - side
                ),
                cardSize: CGSize(width: classicCardSize.width, height: classicCardSize.height + growth),
                shellInsets: EdgeInsets(
                    top: rowTopInset + slot,
                    leading: edge.leading + slot,
                    bottom: edge.bottom + slot,
                    trailing: edge.trailing + slot
                )
            )
        )
    }
}

// MARK: - The wash controls

/// Every control a widget draws, on the shelf's black: the neutral and the
/// accent disc at the three sizes Droppy uses (`DroppyWashSize`), the pill at
/// two, and a two-way choice in Pomodoro's Focus / Break pills, each named by
/// the style that draws it. A reference, not a widget: the buttons do
/// nothing but move the choice.
struct HarnessWashControlsReference: View {
    /// An accent for the samples. Any colour works; this one is Pomodoro's
    /// kind of orange, so the accent reads as the one action.
    private let accent = Color.orange
    /// The sizes, largest first, from the kit rather than written out.
    private let sizes = [DroppyWashSize.solo, DroppyWashSize.paired, DroppyWashSize.row]
    /// The choice samples' selection, so a click moves the chosen pill.
    @State private var choice = 0

    var body: some View {
        HarnessStageFrame(caption: "28 in every header row  ·  34 alone, 28 paired or beside the camera in the body  ·  24 in a list row or a choice  ·  context.headerWashControlSize and washControlSize pick one") {
            VStack(alignment: .leading, spacing: DroppySpacing.lg) {
                sampleRow(
                    api: "DroppyWashCircleButtonStyle(diameter:)",
                    note: ".neutral, every control but one"
                ) {
                    ForEach(sizes, id: \.self) { size in
                        sample(size) {
                            Button {} label: { Image(systemName: "arrow.clockwise") }
                                .buttonStyle(DroppyWashCircleButtonStyle(diameter: size, tone: .neutral))
                        }
                    }
                }
                sampleRow(
                    api: "DroppyWashCircleButtonStyle(diameter:tone: .accent(color))",
                    note: "the one action the widget is for"
                ) {
                    ForEach(sizes, id: \.self) { size in
                        sample(size) {
                            Button {} label: { Image(systemName: "play.fill") }
                                .buttonStyle(DroppyWashCircleButtonStyle(diameter: size, tone: .accent(accent)))
                        }
                    }
                }
                sampleRow(
                    api: "DroppyWashPillButtonStyle(height:tone:)",
                    note: "a label, neutral or the accent"
                ) {
                    ForEach([CGFloat(34), 28], id: \.self) { size in
                        sample(size) {
                            Button("Set up") {}
                                .buttonStyle(DroppyWashPillButtonStyle(height: size, tone: .neutral))
                        }
                    }
                    ForEach([CGFloat(34), 28], id: \.self) { size in
                        sample(size) {
                            Button("Start") {}
                                .buttonStyle(DroppyWashPillButtonStyle(height: size, tone: .accent(accent)))
                        }
                    }
                }
                sampleRow(
                    api: "DroppyWashChoiceButtonStyle(isSelected:accent:)",
                    note: "a two- or three-way switch, never a segmented picker"
                ) {
                    sample(DroppyWashChoiceButtonStyle.height) {
                        HStack(spacing: DroppyWashChoiceButtonStyle.spacing) {
                            ForEach(Array(["Focus", "Break"].enumerated()), id: \.offset) { index, title in
                                Button(title) { choice = index }
                                    .buttonStyle(DroppyWashChoiceButtonStyle(isSelected: choice == index, accent: accent))
                            }
                        }
                    }
                    sample(DroppyWashChoiceButtonStyle.height) {
                        HStack(spacing: DroppyWashChoiceButtonStyle.spacing) {
                            ForEach(Array(["timer", "cup.and.saucer"].enumerated()), id: \.offset) { index, symbol in
                                Button { choice = index } label: { Image(systemName: symbol) }
                                    .buttonStyle(DroppyWashChoiceButtonStyle(
                                        isSelected: choice == index,
                                        accent: accent,
                                        isIconOnly: true
                                    ))
                            }
                        }
                    }
                }
            }
            .padding(DroppySpacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: DroppyShellMetrics.expandedShelfCornerRadius, style: .continuous)
                    .fill(Color.black)
            }
            // The notch window is pinned dark in Droppy, whatever the system
            // is set to, and so is every stage in the harness.
            .environment(\.colorScheme, .dark)
            .droppyFlatGlassControls()
        }
    }

    private func sampleRow<Samples: View>(
        api: String,
        note: String,
        @ViewBuilder samples: () -> Samples
    ) -> some View {
        VStack(alignment: .leading, spacing: DroppySpacing.sm) {
            HStack(alignment: .bottom, spacing: DroppySpacing.lg) {
                samples()
            }
            HStack(spacing: DroppySpacing.xsm) {
                Text(verbatim: api)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.7))
                Text(verbatim: note)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.38))
            }
        }
    }

    private func sample<Control: View>(_ size: CGFloat, @ViewBuilder control: () -> Control) -> some View {
        VStack(spacing: DroppySpacing.xs) {
            control()
            Text(verbatim: "\(Int(size))")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.38))
        }
    }
}

// MARK: - The six icon styles

/// One rendition of the droplet's built icon.
struct HarnessIconRendition: Identifiable {
    let style: DroppyIconStyle
    let image: CGImage

    var id: String { style.cacheKey }

    /// The style's name, as System Settings lists the choices.
    var title: String {
        switch style.renditionName {
        case "default": return "Default"
        case "dark": return "Dark"
        case "clear-light": return "Clear light"
        case "clear-dark": return "Clear dark"
        case "tinted-light": return "Tinted light"
        case "tinted-dark": return "Tinted dark"
        default: return style.renditionName
        }
    }
}

/// The renderer's output, carried off the render task. `CGImage` is
/// immutable, so handing it across is safe.
nonisolated final class HarnessRenderedIcons: @unchecked Sendable {
    let images: [CGImage?]

    init(_ images: [CGImage?]) {
        self.images = images
    }
}

/// The six renditions in a row, each on a plate of its own appearance, so
/// a clear or tinted icon reads the way it does on a light or dark desktop.
struct HarnessIconStylesStrip: View {
    let renditions: [HarnessIconRendition]

    static let iconSize: CGFloat = 52

    var body: some View {
        HStack(alignment: .top, spacing: DroppySpacing.md) {
            ForEach(renditions) { rendition in
                VStack(spacing: DroppySpacing.xsm) {
                    Image(decorative: rendition.image, scale: 2)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: Self.iconSize, height: Self.iconSize)
                        .padding(DroppySpacing.smd)
                        .background {
                            RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous)
                                .fill(rendition.style.appearance == .dark
                                    ? Color(white: 0.13)
                                    : Color(white: 0.9))
                        }
                    Text(verbatim: rendition.title)
                        .font(.system(size: 11))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        .lineLimit(1)
                }
            }
        }
    }
}
