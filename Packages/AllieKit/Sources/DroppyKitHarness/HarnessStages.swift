//
//  HarnessStages.swift
//  DroppyKitHarness
//
//  The simulated Droppy surfaces a droplet's views are rendered into.
//
//  Every stage draws the app's OWN silhouette, `DroppyNotchShellShape`,
//  mirrored by hand from `NotchShape`, 
//  at the app's own radii and widths. A rounded rectangle would have been
//  easier and would have got wrong the two things a widget actually sits
//  against: the outward wings at the top and the 40pt bottom corners.
//
//  And every surface is shown in EVERY display mode, always, because they are
//  genuinely different shapes and a droplet that only ever looked right on one
//  is the most common thing to ship. On a MacBook the surface is cut out of the
//  screen's top edge and its top corners flare outward into it; on an iMac, a
//  Mac mini or any external display the same content is a floating pill with
//  air all round it; on the MacBook Pro with the camera island it is that
//  pill again, sitting on the camera, with the content split around it.
//
//  What the stages deliberately do NOT simulate is motion: Droppy's open and
//  close springs are the app's, not the SDK's, and a harness that guessed at
//  them would teach the wrong timing.
//

import SwiftUI
import DroppyKit

// MARK: - Display mode

/// The three shapes every Droppy surface takes.
enum HarnessDisplayMode: String, CaseIterable, Identifiable {
    /// A MacBook with a notch: the surface is part of the screen's top edge.
    case notch
    /// A display without a camera cutout: the surface floats below the menu
    /// bar.
    case island
    /// The MacBook Pro with an OLED display: the island sits on the camera
    /// pill a few points below the edge, and compact content splits into
    /// wings around the pill as it does around a notch.
    case cameraIsland

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notch: return "Notch"
        case .island: return "Dynamic Island"
        case .cameraIsland: return "Camera island"
        }
    }

    /// Whether the shell is the island's convex capsule, the camera island
    /// included. A widget is clipped by the island there, not by a card.
    var usesIslandShell: Bool { self != .notch }

    /// The surface family a droplet is told it is on in this mode. The
    /// camera island is the island in the SDK's vocabulary; its geometry's
    /// `cutout` is what tells it apart.
    var surfaceKind: DropletSurfaceKind {
        self == .notch ? .builtInNotch : .dynamicIsland
    }
}

// MARK: - The camera island the stages draw

/// The camera island's numbers, as Droppy resolves them on the 16-inch
/// MacBook Pro (`Droppy/App/Notch/CameraIslandGeometry.swift`, its
/// `Calibration`): a 58 x 31 pt pill 8.5 pt below the screen's top edge,
/// 6 pt of clearance on each side, so a 70 pt cutout. The pill comes from the
/// simulated display when the Overview's display is the camera island, so a
/// droplet reading `notchGeometry` and the stage agree.
struct HarnessCameraIsland: Equatable {
    let width: CGFloat
    let height: CGFloat
    let topInset: CGFloat

    /// The 16-inch's pill (`DroppyShellMetrics.cameraIslandWidth` and the
    /// two beside it).
    static let reference = HarnessCameraIsland(
        width: DroppyShellMetrics.cameraIslandWidth,
        height: DroppyShellMetrics.cameraIslandHeight,
        topInset: DroppyShellMetrics.cameraIslandTopInset
    )

    /// The menu bar on that Mac is 40 pt tall, with the pill inside it
    /// (`safeAreaInsets.top` 40 in `CameraIslandGeometry.Calibration`'s
    /// provenance), where a notched 16-inch's is 37.
    static let menuBarHeight: CGFloat = 40

    /// The width content leaves free around the pill: the pill plus
    /// `DroppyShellMetrics.cameraIslandContentClearance` on each side.
    var cutoutWidth: CGFloat { width + 2 * DroppyShellMetrics.cameraIslandContentClearance }

    /// The pill the simulated display reports, or the 16-inch's.
    init(geometry: DropletNotchGeometry) {
        if geometry.cutout == .cameraIsland {
            self.init(width: geometry.closedWidth, height: geometry.closedHeight, topInset: geometry.cutoutTopInset)
        } else {
            self = .reference
        }
    }

    init(width: CGFloat, height: CGFloat, topInset: CGFloat) {
        self.width = width
        self.height = height
        self.topInset = topInset
    }
}

extension DropletNotchGeometry {
    /// The notch the notch stages draw: the simulated display's own, or the
    /// harness's notched display when the simulated display is the camera
    /// island, whose `closedWidth` is the pill.
    @MainActor var harnessNotchWidth: CGFloat {
        cutout == .cameraIsland ? HarnessEnvironmentService.notchedDisplay.closedWidth : closedWidth
    }
}

// MARK: - The desktop behind a surface

/// A slice of the screen a surface is drawn on.
///
/// The gradient is the only decoration in the harness and it earns its place:
/// a black shell on a dark ground has no edge, and the whole point of notch
/// mode is that the shell is cut out of the screen rather than laid on it.
private struct HarnessDesktop<Content: View>: View {
    /// Screen left below the surface, so the shell reads as hanging INTO a
    /// display rather than as a shape with a gradient behind it.
    var extraHeight: CGFloat = DroppySpacing.xxl
    /// The menu bar's height on the Mac being drawn.
    var menuBarHeight: CGFloat = DroppyLiveActivityMetrics.rowHeight
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            // Full width, always. The surface is centred in a screen; a
            // gradient cropped to the surface's own bounds is a border, and a
            // border teaches nothing about where the shell sits.
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(.bottom, extraHeight)
            .background {
                LinearGradient(
                    colors: [
                        Color(red: 0.28, green: 0.31, blue: 0.39),
                        Color(red: 0.13, green: 0.14, blue: 0.18)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                // A menu bar's worth of darkening at the very top, so the
                // screen's edge reads as an edge and the wings have something
                // to curve into.
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.black.opacity(0.28))
                        .frame(height: menuBarHeight)
                        .blendMode(.multiply)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous))
    }
}

// MARK: - The frame every stage shares

/// The ground a droplet's surface is previewed on.
///
/// One frame everywhere, because what a reader is looking at is THEIR view: the
/// harness around it has to be quiet, identical, and obviously not part of what
/// they made. Four differently-tinted panels with four caption styles read as
/// design; one reads as a backdrop.
struct HarnessStageFrame<Content: View>: View {
    var caption: String?
    var verticalPadding: CGFloat = DroppySpacing.xxl
    @ViewBuilder var content: () -> Content

    /// Adaptive Clear Sky stage ground so previews read cleanly in both Light
    /// and Dark Mode while keeping simulated black hardware shells distinct.
    static var ground: Color { HarnessClearSkyPalette.wellFill }

    var body: some View {
        VStack(spacing: DroppySpacing.md) {
            content()
            if let caption {
                HarnessStageCaption(text: caption)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, verticalPadding)
        .padding(.horizontal, DroppySpacing.lg)
        .background {
            RoundedRectangle(cornerRadius: DroppyRadius.xl, style: .continuous)
                .fill(Self.ground)
        }
    }
}

/// The measurement under a stage. Monospaced digits in a quiet pill, so a
/// column of stages has its numbers lined up and none competes with the surface
/// above it.
struct HarnessStageCaption: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            .padding(.horizontal, DroppySpacing.sm)
            .padding(.vertical, DroppySpacing.xs)
            .background { Capsule(style: .continuous).fill(AdaptiveColors.overlayAuto(0.06)) }
    }
}

/// The label above one half of a two-mode stage.
///
/// Carries the mode's content insets as well as its name in clean Apple
/// sentence case (never uppercase eyebrows).
private struct HarnessModeLabel: View {
    let mode: HarnessDisplayMode
    /// The insets the stage below applies inside the shell, or `nil` for a
    /// stage that draws its content edge to edge. Passed rather than derived:
    /// the shelf and an expanded HUD clear the cutout by different amounts,
    /// and a label that recomputed one of them would sometimes be wrong.
    var insets: EdgeInsets?
    /// A solo widget's stage: the caption names the clearance under the
    /// cutout, where Droppy starts a solo widget that does not wrap.
    var isSolo: Bool = false

    var body: some View {
        HStack(spacing: DroppySpacing.xs) {
            Text(verbatim: mode.title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            if let insets {
                Text(verbatim: note(for: insets))
                    .font(.system(size: 11, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto.opacity(0.75))
            }
        }
    }

    private func note(for insets: EdgeInsets) -> String {
        if isSolo, mode != .island {
            let wall = mode == .notch
                ? max(0, insets.leading - DroppyShellMetrics.expandedNotchTopRadius)
                : insets.leading
            let perimeter = Int(wall) == Int(insets.bottom)
                ? "\(Int(wall))pt walls/floor"
                : "\(Int(wall))pt walls, \(Int(insets.bottom))pt floor"
            let cutout = mode == .notch ? "camera" : "camera pill"
            return "· \(perimeter), \(Int(DropletCutoutWrap.clearanceUnderCutout))pt under the \(cutout)"
        }
        switch mode {
        case .notch:
            return "· \(Int(insets.top))pt under the camera, \(Int(insets.leading))pt shoulders"
        case .island:
            return "· \(Int(insets.top))pt all round"
        case .cameraIsland:
            return "· \(Int(insets.top))pt under the camera pill, \(Int(insets.leading))pt walls"
        }
    }
}

/// Every display mode, one after the other.
///
/// Stacked rather than side by side: an expanded shelf is 500pt and two of them
/// do not fit the content column, and a preview that has been scaled down is
/// not a preview of anything.
private struct HarnessModePair<Content: View>: View {
    /// The insets the stage below applies, per mode, or `nil` when it applies
    /// none.
    var insets: ((HarnessDisplayMode) -> EdgeInsets)?
    /// Whether the stage is a solo widget's, whose caption names the
    /// clearance under the cutout rather than the row inset.
    var isSolo: Bool = false
    @ViewBuilder var content: (HarnessDisplayMode) -> Content

    var body: some View {
        VStack(spacing: DroppySpacing.xl) {
            ForEach(HarnessDisplayMode.allCases) { mode in
                VStack(spacing: DroppySpacing.sm) {
                    HarnessModeLabel(mode: mode, insets: insets?(mode), isSolo: isSolo)
                    content(mode)
                }
            }
        }
    }
}

// MARK: - Shell shapes

/// Which of Droppy's shells a stage is drawing.
///
/// The shell is not one shape held at different sizes. Opening it re-radiuses
/// both ends: the wings go 9 -> 32 and the bottom 12 -> 40, and an expanded HUD
/// lands between the two. Drawing every state with one silhouette is what made
/// the first pass at these previews read as "not how the notch looks".
enum HarnessShellState {
    /// The at-rest cutout, traced to the hardware.
    case closed
    /// A HUD hanging under the notch: hardware shoulders, softer bottom.
    case hudStrip
    /// A HUD's card: opened shoulders, and a bottom between the strip's and
    /// the shelf's.
    case hudCard
    /// The shelf, fully open.
    case shelf

    var isClosed: Bool { self == .closed || self == .hudStrip }

    var notchTopRadius: CGFloat {
        switch self {
        case .closed, .hudStrip: return DroppyShellMetrics.closedNotchTopRadius()
        case .hudCard, .shelf: return DroppyShellMetrics.expandedNotchTopRadius
        }
    }

    var notchBottomRadius: CGFloat {
        switch self {
        // A compact toast traces the hardware curve, same as the closed
        // notch. The softer 18pt belongs to the media-key HUD and the hover
        // drawers, which are not surfaces a droplet builds.
        case .closed, .hudStrip: return DroppyShellMetrics.closedNotchBottomRadius()
        case .hudCard: return DroppyShellMetrics.expandedHUDBottomRadius
        case .shelf: return DroppyShellMetrics.expandedShelfCornerRadius
        }
    }

    var islandRadius: CGFloat {
        switch self {
        case .closed: return DroppyShellMetrics.closedIslandCornerRadius
        // A compact row is a capsule 2 points taller than the pill; SwiftUI
        // holds a corner to half the shorter side, so this is its half
        // height whatever the row's height on the display in hand.
        case .hudStrip: return 1_000
        case .hudCard, .shelf: return DroppyShellMetrics.expandedIslandCornerRadius
        }
    }
}

/// The shell, in whichever shape this mode and this state use.
private struct HarnessShell<Content: View>: View {
    let mode: HarnessDisplayMode
    /// Which shell this is. The default is the shelf because most stages draw
    /// one; every compact stage says otherwise.
    var state: HarnessShellState = .shelf
    /// The closed notch's width, so the housing can be drawn where it is. `nil`
    /// on a stage that has no cutout to clear.
    var cutoutWidth: CGFloat?
    /// Whether the housing is drawn solid over the content, the way the
    /// camera hides whatever is drawn under it. Only the wrapped shelf stage
    /// puts content beside the housing, so only it needs the truth: a row
    /// that strays under the camera loses that part, here as on a MacBook.
    var housingHidesContent: Bool = false
    /// The camera pill a camera-island shell is drawn on.
    var cameraIsland: HarnessCameraIsland = .reference
    @ViewBuilder var content: () -> Content

    /// The camera island's pill, at the shell's top centre: the island's top
    /// IS the pill's, so the pill fills a compact capsule from top to bottom
    /// and sits at the top of every expanded one. Outlined only, as harness
    /// chrome, like the notch's housing; solid where content runs beside it
    /// (the wrapped shelf), with the clearance Droppy keeps around it
    /// marked, so a band that strays into it shows.
    @ViewBuilder
    private var cameraPill: some View {
        let pill = Capsule(style: .continuous)
        ZStack {
            if housingHidesContent {
                pill
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
                    .frame(width: cameraIsland.cutoutWidth, height: cameraIsland.height)
                pill
                    .fill(Color.black)
                    .overlay { pill.strokeBorder(Color.white.opacity(0.16), lineWidth: 1) }
                    .frame(width: cameraIsland.width, height: cameraIsland.height)
            } else {
                pill
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
                    .frame(width: cameraIsland.width, height: cameraIsland.height)
            }
        }
        .allowsHitTesting(false)
    }

    /// Where the camera housing sits, drawn only in notch mode and only as
    /// harness chrome.
    ///
    /// Droppy paints nothing here, the shell is black and so is the housing,
    /// which is exactly why it needs marking in a preview. Without it the top
    /// reserve is 47pt of unexplained black and the obvious conclusion is that
    /// the harness has a layout bug.
    @ViewBuilder
    private var housing: some View {
        if let cutoutWidth {
            let shape = UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: DroppyShellMetrics.closedNotchBottomRadius(),
                bottomTrailingRadius: DroppyShellMetrics.closedNotchBottomRadius(),
                topTrailingRadius: 0,
                style: .continuous
            )
            Group {
                if housingHidesContent {
                    // Solid, like the hardware, and outlined a little
                    // brighter than the guide on the other stages so the
                    // edge a wrapped row has to stay out of is easy to find.
                    shape
                        .fill(Color.black)
                        .overlay { shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 1) }
                } else {
                    shape.strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
                }
            }
            .frame(width: cutoutWidth, height: DroppyShellMetrics.physicalNotchHeight)
            .allowsHitTesting(false)
        }
    }

    var body: some View {
        switch mode {
        case .notch:
            let shape = DroppyNotchShellShape(
                topCornerRadius: state.notchTopRadius,
                bottomRadius: state.notchBottomRadius
            )
            HarnessDesktop(extraHeight: state.isClosed ? DroppySpacing.xxxl : DroppySpacing.xxl) {
                content()
                    // The notch window is pinned dark in Droppy, whatever the
                    // system is set to; the glass control reads the surface's
                    // scheme for its contrast backing, so without this a disc
                    // on the shell drew the light-mode white backing.
                    .environment(\.colorScheme, .dark)
                    .background { shape.fill(Color.black) }
                    .overlay(alignment: .top) { housing }
                    .clipShape(shape)
                    // Flush with the screen's top edge. That is not a detail:
                    // the two upper corners curve OUTWARD into the edge, and a
                    // shell with air above it has nothing to curve into.
                    .fixedSize()
            }
        case .island:
            let shape = RoundedRectangle(cornerRadius: state.islandRadius, style: .continuous)
            HarnessDesktop(extraHeight: state.isClosed ? DroppySpacing.xxxl : DroppySpacing.xxl) {
                content()
                    .environment(\.colorScheme, .dark)
                    .background { shape.fill(Color.black) }
                    .clipShape(shape)
                    .background {
                        if state != .closed {
                            HarnessIslandOutline(cornerRadius: state.islandRadius)
                        }
                    }
                    .fixedSize()
                    // Tucked under the screen's edge, not floating in the
                    // middle of it: the camera island's 8.5pt gap, which every
                    // island display takes. The gap is the whole difference
                    // between the two modes, and it is small.
                    .padding(.top, DroppyShellMetrics.islandTopMargin)
            }
        case .cameraIsland:
            // The island, on the camera pill: at rest and compact a capsule
            // exactly as tall as the pill, open the island's own corners.
            let shape = RoundedRectangle(
                cornerRadius: state.isClosed ? cameraIsland.height / 2 : state.islandRadius,
                style: .continuous
            )
            HarnessDesktop(
                extraHeight: state.isClosed ? DroppySpacing.xxxl : DroppySpacing.xxl,
                menuBarHeight: HarnessCameraIsland.menuBarHeight
            ) {
                content()
                    .environment(\.colorScheme, .dark)
                    .background { shape.fill(Color.black) }
                    .overlay(alignment: .top) { cameraPill }
                    .clipShape(shape)
                    .background {
                        if state != .closed {
                            HarnessIslandOutline(
                                cornerRadius: state.isClosed ? cameraIsland.height / 2 : state.islandRadius
                            )
                        }
                    }
                    .fixedSize()
                    // The pill's own gap below the screen's edge, which no
                    // Island position slider moves: the island is the pill.
                    .padding(.top, cameraIsland.topInset)
            }
        }
    }
}

/// Apple's outline around an island surface, as Droppy draws it
/// (`DynamicIslandOutline` in the app): a band
/// ``HarnessIslandOutline/width`` wide just outside the shell, the lighter of
/// the backdrop and #1D1D1D (#2C2C2C under Increase Contrast), so it reads
/// over black and disappears over anything lighter. Every island surface
/// wears it, the compact rows, cards, shelf and pills; never the idle pill
/// and never a notch. Droppy samples the real backdrop behind its window; the
/// harness lightens over its own desktop, which is what it is drawn on.
private struct HarnessIslandOutline: View {
    /// Droppy's `DynamicIslandGeometry.outlineWidth`.
    static let width: CGFloat = 2

    /// The shell's own corner; the band is concentric with it.
    var cornerRadius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        // Droppy's `outlineWhiteOpacity` (29/255) and its Increase Contrast
        // floor (44/255), as grey levels for the lighten blend.
        let level: Double = contrast == .increased ? 44.0 / 255.0 : 29.0 / 255.0
        RoundedRectangle(cornerRadius: cornerRadius + Self.width, style: .continuous)
            .fill(Color(white: level))
            .padding(-Self.width)
            .blendMode(.lighten)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A stage's measurement in points: whole numbers bare, the camera island's
/// half points (8.5) kept.
func harnessPoints(_ value: CGFloat) -> String {
    value.rounded() == value ? "\(Int(value))pt" : String(format: "%.1fpt", value)
}

// MARK: - Closed stage

/// The surface at rest, with nothing on it: the closed notch traced around
/// the housing, the idle island under the screen's edge, and on the camera
/// island the island that IS the camera pill, at its own gap below the edge.
/// Nothing a droplet draws, but the shape every other stage grows out of.
struct HarnessClosedStage: View {
    let geometry: DropletNotchGeometry

    /// Droppy's idle island at the default calibration, mirrored from
    /// `Droppy/App/Notch/NotchLayoutConstants.swift`
    /// (`idleDynamicIslandTargetWidth` and `dynamicIslandBaseHeight`): the
    /// camera pill's own 58 x 31, which every island display now idles at.
    static let idleIslandSize = CGSize(width: 58, height: 31)

    private var notchWidth: CGFloat { geometry.harnessNotchWidth }
    private var cameraIsland: HarnessCameraIsland { HarnessCameraIsland(geometry: geometry) }

    private var caption: String {
        let island = cameraIsland
        return "notch \(Int(notchWidth))pt wide  ·  island \(Int(Self.idleIslandSize.width)) × \(Int(Self.idleIslandSize.height))pt, \(harnessPoints(DroppyShellMetrics.islandTopMargin)) down  ·  camera island \(harnessPoints(island.width)) × \(harnessPoints(island.height)), \(harnessPoints(island.topInset)) down"
    }

    var body: some View {
        HarnessStageFrame(caption: caption, verticalPadding: DroppySpacing.lg) {
            HarnessModePair { mode in
                HarnessShell(
                    mode: mode,
                    state: .closed,
                    cutoutWidth: mode == .notch ? notchWidth : nil,
                    cameraIsland: cameraIsland
                ) {
                    Color.clear.frame(width: size(for: mode).width, height: size(for: mode).height)
                }
            }
        }
    }

    /// The closed shell's frame. A notch's top wings flare outward past the
    /// housing by the closed shoulder on each side, so its body is exactly
    /// the housing; the camera island's is exactly the pill.
    private func size(for mode: HarnessDisplayMode) -> CGSize {
        switch mode {
        case .notch:
            return CGSize(
                width: notchWidth + 2 * DroppyShellMetrics.closedNotchTopRadius(),
                height: DroppyShellMetrics.physicalNotchHeight
            )
        case .island:
            return Self.idleIslandSize
        case .cameraIsland:
            return CGSize(width: cameraIsland.width, height: cameraIsland.height)
        }
    }
}

// MARK: - Compact stage

/// The at-rest surface: a live activity's two accessories, or a mini HUD across
/// the whole strip.
/// One compact row as the stage draws it, for a context built per row
/// (DroppyKit 1.27.0): the mode, the row's height and width, each wing's
/// width, and the padding the host applies at the row's outer ends.
struct HarnessCompactRow {
    let mode: HarnessDisplayMode
    let height: CGFloat
    let width: CGFloat
    let wingWidth: CGFloat
    let edgeInset: CGFloat

    /// The compact row's height on both islands: the shell's own, 2 points
    /// taller than the 31pt pill (host `compactShellHeight`, 33; the droplet
    /// row follows it since host main efd5c5d332).
    static let islandHeight: CGFloat = DroppyShellMetrics.cameraIslandHeight + 2

    /// Every island family keeps Apple's compact end inset at its ends,
    /// whatever the glyph's height (host `symmetricPadding(for:)`, the kit's
    /// `DroppyLiveActivityMetrics.islandContentInset`, 11.5).
    static let islandEndInset: CGFloat = DroppyLiveActivityMetrics.islandContentInset
}

struct HarnessNotchStage<Leading: View, Trailing: View>: View {
    let geometry: DropletNotchGeometry
    let isInteractive: Bool
    /// Whether the content spans the whole surface instead of sitting in the
    /// two wings. A live activity is two accessories with the camera housing
    /// between them; a HUD is one surface across the strip, which is how
    /// Droppy's own caps-lock and Wi-Fi HUDs are laid out.
    var spansStrip: Bool = false
    /// The card's content height when an expanded HUD is showing. `nil` keeps
    /// the at-rest row height.
    var spanHeight: CGFloat?
    /// Builds the content from the width the mode being drawn actually gives
    /// it, for a surface the host hands a width to.
    ///
    /// The two modes are not the same size, so a view built once and shown
    /// twice is wrong in at least one of them: content laid out for a 344pt
    /// notch card and centred in a 208pt island card loses 68pt off each end,
    /// silently. Used instead of `leading` when present.
    var spanBuilder: ((HarnessDisplayMode, CGFloat) -> AnyView)?
    /// Each wing's width when the live activity names one
    /// (`DroppyLiveActivityMetrics.wingWidth(for:)`, DroppyKit 1.23.0), so the
    /// stage draws the wing Droppy gives a `preferredWidth`. `nil` keeps the
    /// width `isInteractive` picks.
    var wingWidthOverride: CGFloat? = nil
    /// Builds a compact accessory for the row being drawn, so each row gets
    /// its own context (DroppyKit 1.27.0, the round end differs per shape).
    /// Used instead of `leading` / `trailing` when present.
    var compactLeading: ((HarnessCompactRow) -> AnyView)? = nil
    var compactTrailing: ((HarnessCompactRow) -> AnyView)? = nil
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    private var wingWidth: CGFloat {
        if let wingWidthOverride { return wingWidthOverride }
        return isInteractive
            ? DroppyLiveActivityMetrics.interactiveNotchWingWidth
            : DroppyLiveActivityMetrics.compactNotchWingWidth
    }

    /// The island row as Droppy draws it on a display with no camera: the
    /// same wings either side of a virtual cutout the camera island's size
    /// (``DroppyShellMetrics/cameraIslandCutoutWidth``, 70), so the row is
    /// one width on every island display (210 at rest, 310 interactive).
    /// It used to be the SDK's 150 / 240 island widths.
    private var islandWidth: CGFloat {
        DroppyShellMetrics.cameraIslandCutoutWidth + wingWidth * 2
    }

    /// The notch the notch stage draws (the simulated display's, or the
    /// harness's notched display while the simulated display is the camera
    /// island) and the camera island's pill.
    private var notchWidth: CGFloat { geometry.harnessNotchWidth }
    private var cameraIsland: HarnessCameraIsland { HarnessCameraIsland(geometry: geometry) }

    private var notchSurfaceWidth: CGFloat {
        notchWidth + wingWidth * 2
    }

    /// The camera island's row: the notch's wings around the camera's
    /// cutout, as Droppy lays out every compact HUD there
    /// (`CompactHUDShellFamily.islandWings`).
    private var cameraIslandSurfaceWidth: CGFloat {
        cameraIsland.cutoutWidth + wingWidth * 2
    }

    private var isExpanded: Bool { spanHeight != nil }

    private func surfaceWidth(for mode: HarnessDisplayMode) -> CGFloat {
        switch mode {
        case .notch: return notchSurfaceWidth
        case .island: return islandWidth
        case .cameraIsland: return cameraIslandSurfaceWidth
        }
    }

    /// The compact row's height, the host's compact shell per mode: the
    /// notch's own under a notch, 33 on both islands, 2 points taller than
    /// the pill (`DroppyLiveActivityMetrics.rowHeight(on:)`).
    private func rowHeight(for mode: HarnessDisplayMode) -> CGFloat {
        mode == .notch ? DroppyLiveActivityMetrics.rowHeight : HarnessCompactRow.islandHeight
    }

    /// A card's insets in its shell, the host's per mode: past the cutout and
    /// the opened shoulders on a notch, 16 all round on the island, and the
    /// pill above with the island's walls on the camera island.
    private func cardInsets(for mode: HarnessDisplayMode) -> EdgeInsets {
        switch mode {
        case .notch: return DroppyShellMetrics.expandedHUDContentInsets(usesNotchStyle: true)
        case .island: return DroppyShellMetrics.expandedHUDContentInsets(usesNotchStyle: false)
        case .cameraIsland: return DroppyShellMetrics.expandedHUDContentInsets(cameraIslandHeight: cameraIsland.height)
        }
    }

    /// The host's symmetric padding at the row's outer edges: the shoulder's
    /// compensation on a notch, the island's bare gap on both islands, the
    /// camera island's in the pill's height.
    private func edgeInset(for mode: HarnessDisplayMode) -> CGFloat {
        guard mode == .notch else { return HarnessCompactRow.islandEndInset }
        return DroppyLiveActivityMetrics.symmetricPadding(
            iconSize: DroppyLiveActivityMetrics.iconSize,
            notchHeight: rowHeight(for: mode),
            usesNotchStyle: true
        )
    }

    private func compactRow(for mode: HarnessDisplayMode) -> HarnessCompactRow {
        HarnessCompactRow(
            mode: mode,
            height: rowHeight(for: mode),
            width: surfaceWidth(for: mode),
            wingWidth: wingWidth,
            edgeInset: edgeInset(for: mode)
        )
    }

    @ViewBuilder
    private func leadingAccessory(for mode: HarnessDisplayMode) -> some View {
        if let compactLeading { compactLeading(compactRow(for: mode)) } else { leading() }
    }

    @ViewBuilder
    private func trailingAccessory(for mode: HarnessDisplayMode) -> some View {
        if let compactTrailing { compactTrailing(compactRow(for: mode)) } else { trailing() }
    }

    private var caption: String {
        let cameraIslandShape = isExpanded
            ? "\(Int(cameraIslandSurfaceWidth))pt on the camera island"
            : "\(Int(cameraIslandSurfaceWidth)) × \(harnessPoints(rowHeight(for: .cameraIsland))) on the camera island"
        return "\(Int(notchSurfaceWidth))pt on a notch  ·  \(Int(islandWidth))pt as an island  ·  \(cameraIslandShape)"
    }

    var body: some View {
        HarnessStageFrame(
            caption: caption,
            verticalPadding: DroppySpacing.lg
        ) {
            HarnessModePair(
                insets: isExpanded ? { cardInsets(for: $0) } : nil
            ) { mode in
                HarnessShell(
                    mode: mode,
                    state: isExpanded ? .hudCard : .hudStrip,
                    cutoutWidth: isExpanded && mode == .notch ? notchWidth : nil,
                    cameraIsland: cameraIsland
                ) {
                    surface(for: mode)
                }
            }
        }
    }

    @ViewBuilder
    private func surface(for mode: HarnessDisplayMode) -> some View {
        let width = surfaceWidth(for: mode)
        let height = rowHeight(for: mode)
        if let spanHeight {
            // A card, inset inside its shell exactly as the host insets the
            // battery card: past the cutout at the top and past the opened
            // 32pt shoulders at the sides. Drawn edge to edge, a card's top row
            // sits under the camera housing. On the camera island the card
            // keeps the pill above its content and the island's walls.
            let insets = cardInsets(for: mode)
            let contentWidth = max(0, width - insets.leading - insets.trailing)
            Group {
                if let spanBuilder {
                    spanBuilder(mode, contentWidth)
                } else {
                    leading()
                }
            }
            .frame(width: contentWidth, height: spanHeight)
            .padding(insets)
        } else if spansStrip {
            // A strip gets the compact family's symmetric padding and nothing
            // else: the host cannot split one view into two wings, so the
            // droplet is shown the cutout and lays out around it.
            let inset = edgeInset(for: mode)
            Group {
                if let spanBuilder {
                    spanBuilder(mode, max(0, width - inset * 2))
                } else {
                    leading()
                }
            }
            .frame(width: max(0, width - inset * 2), height: height)
            .padding(.horizontal, inset)
            .overlay(alignment: .top) {
                if mode == .notch {
                    // Where the housing is. The strip is one view across the
                    // whole width and the middle of it is not visible on a
                    // notched Mac; the outline is the only way to see that.
                    // The camera island's shell draws its own pill.
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0,
                        bottomLeadingRadius: DroppyShellMetrics.closedNotchBottomRadius(),
                        bottomTrailingRadius: DroppyShellMetrics.closedNotchBottomRadius(),
                        topTrailingRadius: 0,
                        style: .continuous
                    )
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
                    .frame(width: notchWidth, height: height)
                    .allowsHitTesting(false)
                }
            }
        } else {
            // The host's own symmetric padding, which differs by mode: the
            // concave notch shoulder carves into the drawable area at the
            // outer edges and the island's convex capsule does not. Hardcoding
            // one of the two put compact content 10pt into the shoulder curve
            // on every MacBook.
            let inset = edgeInset(for: mode)
            switch mode {
            case .notch, .cameraIsland:
                // The camera island splits its row around the camera like a
                // notch: an island's convex ends, a notch's two wings.
                let cutout = mode == .notch ? notchWidth : cameraIsland.cutoutWidth
                HStack(spacing: 0) {
                    // Content sits at the OUTER edge of each wing, past the
                    // symmetric padding, with the cutout empty between them.
                    // That is how every compact surface in Droppy is laid out
                    // (`CapsLockHUDView`, `PomodoroHUDView`): the wings read
                    // as two ends of one strip, not as two things pressed
                    // against the camera.
                    leadingAccessory(for: mode)
                        .frame(
                            width: max(0, wingWidth - inset),
                            height: height,
                            alignment: .leading
                        )
                        .padding(.leading, inset)
                    // The camera housing, or the pill and the room kept
                    // around it. Content never enters it, that is what the
                    // wings are for, and it is the one constraint island
                    // mode does not have.
                    Color.clear
                        .frame(width: cutout, height: height)
                    trailingAccessory(for: mode)
                        .frame(
                            width: max(0, wingWidth - inset),
                            height: height,
                            alignment: .trailing
                        )
                        .padding(.trailing, inset)
                }
                .frame(width: width, height: height)
            case .island:
                HStack(spacing: DroppyLiveActivityMetrics.contentSpacing) {
                    leadingAccessory(for: mode)
                    Spacer(minLength: 0)
                    trailingAccessory(for: mode)
                }
                .padding(.horizontal, inset)
                .frame(width: width, height: height)
            }
        }
    }
}

// MARK: - Shelf stage

/// The expanded shelf, showing one widget alone or a row of widgets.
///
/// Solo and grouped are genuinely different layouts, not one view at two
/// widths, so a droplet that only ever looked right solo shows its grouped
/// problem here rather than in somebody's shelf.
struct HarnessShelfStage<Content: View>: View {
    let caption: String
    /// Whether this surface lives on the notch at all. The lock screen and a
    /// menu bar extra do not, so they are drawn without a shell.
    var showsNotch: Bool = true
    /// The closed notch's width on the simulated display, so notch mode can
    /// mark where the camera housing sits inside the shell.
    var cutoutWidth: CGFloat?
    /// The camera pill the camera-island shelf is drawn on.
    var cameraIsland: HarnessCameraIsland = .reference
    /// A solo widget's stage: its card hands the droplet the solo
    /// contentInsets under a notch.
    var isSolo: Bool = false
    /// Under a cutout, Droppy starts a solo widget or a row that does not
    /// wrap the one clearance under the cutout's floor instead of the
    /// shelf's row inset (host `soloUnwrappedUnderCutoutRowTopInset`,
    /// `unwrappedRowUnderCutoutTopInset`).
    var hangsUnderCutout: Bool = false
    /// Builds the row for the mode being drawn. The modes hand a solo card
    /// different widths (the shell's minimum differs) and clip it at
    /// different corners, so one view shown in each is wrong in one of them.
    @ViewBuilder var content: (HarnessDisplayMode) -> Content

    var body: some View {
        HarnessStageFrame(caption: caption) {
            if showsNotch {
                HarnessModePair(
                    insets: { $0.shelfSlotInsets(cameraIsland: cameraIsland, hangsUnderCutout: hangsUnderCutout) },
                    isSolo: hangsUnderCutout
                ) { mode in
                    HarnessShell(mode: mode, cutoutWidth: cutoutWidth, cameraIsland: cameraIsland) {
                        content(mode)
                            // The host's own insets (edge + 1.5pt slot): 16pt
                            // from the visible walls and floor on every shell
                            // (48pt from the notch bounding box past the 32pt
                            // shoulders), and 5pt under a cutout when
                            // unwrapped. Alone under a notch, the host draws
                            // the droplet card `soloCardOutset` (8pt) past its
                            // slot on all four edges so `contentInsets` (8pt)
                            // cancels back to those exact lines.
                            .padding(mode.shelfContentInsets(cameraIsland: cameraIsland, isSolo: isSolo, hangsUnderCutout: hangsUnderCutout))
                    }
                }
            } else {
                content(.notch)
            }
        }
    }
}

extension HarnessDisplayMode {
    /// The host's insets between the expanded shelf's outer frame and a widget
    /// slot's content rectangle (edge inset + 1.5pt slot inset) in this mode:
    /// 16pt from the visible walls and floor on every shell (48pt from the
    /// notch bounding box past the 32pt shoulders), and 5pt under the cutout's
    /// floor when unwrapped under a notch or camera pill.
    func shelfSlotInsets(
        cameraIsland: HarnessCameraIsland,
        hangsUnderCutout: Bool = false
    ) -> EdgeInsets {
        let slot = DroppyShellMetrics.shelfWidgetSlotInset
        let edge: EdgeInsets
        switch self {
        case .notch: edge = DroppyShellMetrics.shelfContentInsets(usesNotchStyle: true)
        case .island: edge = DroppyShellMetrics.shelfContentInsets(usesNotchStyle: false)
        case .cameraIsland: edge = DroppyShellMetrics.shelfContentInsets(cameraIslandHeight: cameraIsland.height)
        }
        var insets = EdgeInsets(
            top: edge.top + slot,
            leading: edge.leading + slot,
            bottom: edge.bottom + slot,
            trailing: edge.trailing + slot
        )
        if hangsUnderCutout, let top = soloFirstInkTop(cameraIsland: cameraIsland) {
            insets.top = top
        }
        return insets
    }

    /// The host's insets between the expanded shelf's outer frame and the
    /// rendered card frame in this mode.
    ///
    /// Matches ``shelfSlotInsets(cameraIsland:hangsUnderCutout:)`` everywhere
    /// except a solo droplet card under a notch, which Droppy draws
    /// ``soloCardOutset`` (8pt) past its slot on all four edges
    /// (`ShelfWidgetContentCard.isSoloNotchDropletCard` +
    /// `DropletWidgetLayout.soloNotchCardOutset`) so `DropletWidgetBox`'s 8pt
    /// `contentInsets` land the widget's ink back at 16pt from the visible
    /// vertical walls and bottom floor and 5pt under the notch floor.
    func shelfContentInsets(
        cameraIsland: HarnessCameraIsland,
        isSolo: Bool = false,
        hangsUnderCutout: Bool = false
    ) -> EdgeInsets {
        var insets = shelfSlotInsets(cameraIsland: cameraIsland, hangsUnderCutout: hangsUnderCutout)
        if isSolo {
            let outset = soloCardOutset
            insets.top = max(0, insets.top - outset.top)
            insets.leading = max(0, insets.leading - outset.leading)
            insets.bottom = max(0, insets.bottom - outset.bottom)
            insets.trailing = max(0, insets.trailing - outset.trailing)
        }
        return insets
    }

    /// Where Droppy puts a solo widget's first ink when the widget does not
    /// wrap the cutout (`NotchShelfView.soloUnwrappedUnderCutoutRowTopInset`):
    /// `DropletCutoutWrap.clearanceUnderCutout` under the cutout's floor,
    /// measured from the expanded shell's top. Nil on the island without a
    /// camera, which keeps its uniform 16pt inset.
    func soloFirstInkTop(cameraIsland: HarnessCameraIsland) -> CGFloat? {
        switch self {
        case .notch:
            return DroppyShellMetrics.physicalNotchHeight + DropletCutoutWrap.clearanceUnderCutout
        case .cameraIsland:
            return DroppyShellMetrics.expandedHUDContentInsets(cameraIslandHeight: cameraIsland.height).top
                + DropletCutoutWrap.clearanceUnderCutout
        case .island:
            return nil
        }
    }

    /// How far Droppy draws a solo droplet card past its slot on every edge in
    /// this mode (`DropletWidgetLayout.soloNotchCardOutset`): 8pt on all four
    /// sides alone under a notch, zero on the island and camera island.
    var soloCardOutset: EdgeInsets {
        switch self {
        case .notch:
            return ShelfWidgetContext(availableSize: .zero, surface: .builtInNotch).contentInsets
        case .island, .cameraIsland:
            return EdgeInsets()
        }
    }
}

/// A solo widget wrapped around the camera: the card rises to the host's
/// 16pt gap below the shell's top, its header row sits in the bands beside
/// the camera, and the camera is drawn solid over it, so a half of the row
/// that strays under it is cut off here exactly as it is on a MacBook. On a
/// notch the housing; on the camera island the pill, with the room Droppy
/// keeps clear around it outlined. The island on a display without a camera
/// never wraps.
///
/// The insets are the host's, slot inset included, so the bands drawn here
/// are the bands the numbers in `context.notchWrap` describe
/// (`NotchShelfView.soloNotchWrap` in Droppy).
struct HarnessWrappedShelfStage<Content: View>: View {
    let caption: String
    let mode: HarnessDisplayMode
    let geometry: HarnessNotchWrapGeometry
    /// The closed notch's width on the simulated display.
    let cutoutWidth: CGFloat
    /// The camera pill the camera-island shelf is drawn on.
    var cameraIsland: HarnessCameraIsland = .reference
    @ViewBuilder var content: () -> Content

    var body: some View {
        HarnessStageFrame(caption: caption) {
            VStack(spacing: DroppySpacing.sm) {
                HStack(spacing: DroppySpacing.xs) {
                    Text(verbatim: "\(mode.title), wrapped")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    Text(verbatim: "· row \(Self.points(geometry.wrap.headerHeight)) beside the camera, bands \(Self.points(geometry.wrap.bandWidth)), 0pt top inset")
                        .font(.system(size: 11, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto.opacity(0.75))
                }
                HarnessShell(
                    mode: mode,
                    cutoutWidth: mode == .notch ? cutoutWidth : nil,
                    housingHidesContent: true,
                    cameraIsland: cameraIsland
                ) {
                    content()
                        .padding(geometry.shellInsets)
                }
            }
        }
    }

    private static func points(_ value: CGFloat) -> String {
        value.rounded() == value ? "\(Int(value))pt" : String(format: "%.1fpt", value)
    }
}

extension View {
    /// Frames one widget at the rectangle the host hands it and clips it the
    /// way the host clips it. Nothing is painted behind it: Droppy draws no
    /// card around a widget, its own widgets sit straight on the shell, and a
    /// harness that drew one taught every droplet to expect a card that is
    /// not there (1.1.0 through 1.3.0 did, and the first droplets looked
    /// boxed in on the real shelf).
    ///
    /// A hairline at the rectangle's edge is the one thing the host does not
    /// draw. It is a guide, the same faint stroke the compact stage uses to
    /// mark the camera housing, so an author can see where the widget ends
    /// on a black shell; it is not part of the widget and not something to
    /// reproduce.
    ///
    /// Applied per widget, never around a row of them: on the real shelf two
    /// grouped widgets are two rectangles with the shell between them. The
    /// host clips a grouped widget at 18. A solo widget on an island is not
    /// clipped at its card at all (since 1.20.1): the island's own curve is
    /// the clip, so pass `clips: false` there; the guide then follows the
    /// island's curve at the card's distance
    /// (`DroppyShellMetrics.shelfFullBleedCornerRadius`).
    func harnessShelfCard(
        size: CGSize,
        cornerRadius: CGFloat = DroppyShellMetrics.shelfWidgetCornerRadius,
        clips: Bool = true
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let card = frame(width: size.width, height: size.height)
        return Group {
            if clips {
                card.clipShape(shape)
            } else {
                card
            }
        }
        .overlay {
            shape
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Expanded surface stage

/// A takeover on the notch: the shelf, at the size the droplet asked for, with
/// the host chrome it suppresses named beneath it.
struct HarnessExpandedStage<Content: View>: View {
    let descriptor: ExpandedSurfaceDescriptor
    let size: CGSize
    /// The closed notch's width on the simulated display.
    var cutoutWidth: CGFloat?
    /// The camera pill the camera-island takeover is drawn on.
    var cameraIsland: HarnessCameraIsland = .reference
    @ViewBuilder var content: () -> Content

    var body: some View {
        HarnessStageFrame(caption: "\(Int(size.width)) × \(Int(size.height)) content") {
            VStack(spacing: DroppySpacing.lg) {
                HarnessModePair(
                    insets: { $0.shelfContentInsets(cameraIsland: cameraIsland) }
                ) { mode in
                    HarnessShell(mode: mode, cutoutWidth: cutoutWidth, cameraIsland: cameraIsland) {
                        content()
                            .frame(width: size.width, height: size.height)
                            // A takeover rides the same padded row every shelf
                            // widget does (`shelfWidgetEdgeInsets` in the
                            // host), so it clears the camera housing on a notch
                            // exactly as they do, and the camera pill on the
                            // camera island. Drawn flush, a surface's top
                            // row looks fine here and is under the cutout on
                            // the machine most people run Droppy on.
                            .padding(mode.shelfContentInsets(cameraIsland: cameraIsland))
                    }
                }
                if !suppressionLabels.isEmpty {
                    suppressionChips
                }
            }
        }
    }

    /// What the host stands down while this surface is up, as chips rather than
    /// a sentence: the set is the descriptor's, and a reader is checking it
    /// against what they declared, which is a list.
    private var suppressionChips: some View {
        VStack(spacing: DroppySpacing.xsm) {
            Text("Suppressed while presented")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            HStack(spacing: DroppySpacing.xs) {
                ForEach(suppressionLabels, id: \.self) { label in
                    Text(verbatim: label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AdaptiveColors.primaryTextAuto.opacity(0.78))
                        .padding(.horizontal, DroppySpacing.sm)
                        .padding(.vertical, DroppySpacing.xs)
                        .background { Capsule(style: .continuous).fill(AdaptiveColors.overlayAuto(0.08)) }
                }
            }
            .frame(maxWidth: 520)
        }
    }

    private var suppressionLabels: [String] {
        var labels: [String] = []
        let suppresses = descriptor.suppresses
        if suppresses.contains(.shelfWidgets) { labels.append("shelf widgets") }
        if suppresses.contains(.favoritesBar) { labels.append("favorites bar") }
        if suppresses.contains(.floatingNavLane) { labels.append("floating nav lane") }
        // Droppy never honours this one for a droplet: banners wait in their
        // queue while the shelf is open instead (1.23.0).
        if suppresses.contains(.notificationBanners) { labels.append("notification banners (ignored by Droppy)") }
        if suppresses.contains(.autoCollapse) { labels.append("auto-collapse") }
        if suppresses.contains(.outsideClickDismissal) { labels.append("outside-click dismissal") }
        if suppresses.contains(.swipeGestures) { labels.append("swipe gestures") }
        return labels
    }
}

// MARK: - Lock screen stage

/// A droplet's lock screen chip, in both of the styles the host draws it in.
///
/// The chip has **no card**. Droppy's lock screen widgets float bare on the
/// wallpaper with nothing behind them but a 1pt content shadow, so the entry's
/// foreground is the only thing separating it from whatever the user's picture
/// happens to be. Drawing this on a dark slab, the way the first pass did, hid
/// exactly the failure a droplet author has to see: text that vanishes on a
/// bright wallpaper.
struct HarnessLockScreenStage: View {
    let entry: LockScreenStatusEntry

    var body: some View {
        HarnessStageFrame(caption: "Both styles, on a light wallpaper") {
            HStack(spacing: DroppySpacing.xxxl) {
                labelled("Horizontal") { horizontal }
                labelled("Rounded") { rounded }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DroppySpacing.xxl)
            .background {
                // Deliberately a LIGHT ground. The chips are white, and a
                // preview on a dark one is the flattering case; the wallpaper
                // that breaks them is a bright one, so that is the one the
                // harness shows.
                LinearGradient(
                    colors: [
                        Color(red: 0.82, green: 0.86, blue: 0.92),
                        Color(red: 0.62, green: 0.69, blue: 0.80)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous))
        }
    }

    @ViewBuilder
    private func labelled<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: DroppySpacing.sm) {
            content()
                // The host's own content shadow, which is most of what keeps a
                // white chip legible over a light picture.
                .shadow(color: Color.black.opacity(0.36), radius: 1.2, x: 0, y: 0.8)
            Text(verbatim: title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.48))
        }
    }

    /// Icon, value, and an optional detail on one line.
    private var horizontal: some View {
        HStack(spacing: 5) {
            Image(systemName: entry.systemImage)
                .font(.system(size: 13, weight: .semibold))
            Text(verbatim: entry.text)
                .font(.system(size: 13.5, weight: .semibold))
            if let detail = entry.detail, !detail.isEmpty {
                Text(verbatim: detail)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(Color.white.opacity(0.94))
        .fixedSize()
    }

    /// A ring with a value inside it and a caption underneath.
    ///
    /// This is the style `progress`, `roundedCenterText` and `roundedBottomText`
    /// exist for. An entry that fills none of them still renders, the ring
    /// draws its idle arc and the centre falls back to `text`, which is why
    /// both styles are always shown: the user picks the style, not the droplet.
    private var rounded: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.94 * 0.22), lineWidth: 2.4)
                    .frame(width: 30, height: 30)
                if let progress = entry.progress {
                    Circle()
                        .trim(from: 0, to: min(max(progress, 0.001), 1))
                        .stroke(Color.white.opacity(0.94), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 30, height: 30)
                } else {
                    Circle()
                        .trim(from: 0.1, to: 0.82)
                        .stroke(Color.white.opacity(0.94), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                        .rotationEffect(.degrees(116))
                        .frame(width: 30, height: 30)
                }
                Text(verbatim: entry.roundedCenterText ?? entry.text)
                    .font(.system(size: 10, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: 22)
            }
            if let caption = entry.roundedBottomText ?? entry.detail, !caption.isEmpty {
                Text(verbatim: caption)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(Color.white.opacity(0.94))
        .fixedSize()
    }
}

// MARK: - Command Center stage

/// A droplet's menu bar extra as Droppy shows it: a tile in the Command
/// Center, the panel under Droppy's one menu bar icon, and the detail a press
/// on that tile opens over the panel's page.
///
/// Drawn at the Command Center's own numbers (`CommandCenterMetrics` in
/// Droppy): a 352pt panel with 12pt margins, 76pt cells 8pt apart, tiles
/// concentric with the panel's 26pt corners, the 34pt wash disc for the
/// glyph and the 13/11 title pair. The host offers an extra at two sizes and
/// the user picks, so both are drawn: Small is the glyph alone, Medium adds
/// the title and the droplet's name.
///
/// The panel follows the system appearance, as Droppy's does, so a symbol or
/// a detail that assumed a dark background is unreadable here in Light Mode
/// exactly where it would be in Droppy. The detail is laid out the way the
/// host lays it out: the panel's width, and its own height, because the host
/// puts it in a scroll view. A view that fills the space it is given
/// collapses here as it would there.
struct HarnessCommandCenterStage<Content: View>: View {
    let title: String
    let systemImage: String
    /// The tile's second line: the droplet's name, unless the title already
    /// is that name ("World Clock" over "World Clock").
    let detail: String?
    @ViewBuilder var content: () -> Content

    private typealias Metrics = HarnessCommandCenterMetrics

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            HarnessStageFrame(caption: "Tile, Small and Medium") {
                desktop {
                    HStack(spacing: Metrics.gridSpacing) {
                        tile(width: Metrics.cellSide) { glyph }
                        tile(width: Metrics.cellSide * 2 + Metrics.gridSpacing) {
                            HStack(spacing: 10) {
                                glyph
                                label
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(Metrics.margin)
                }
            }
            HarnessStageFrame(caption: "Detail, at the panel's width and its own height") {
                desktop {
                    VStack(alignment: .leading, spacing: 8) {
                        detailHeader
                        content()
                            .frame(width: Metrics.panelWidth - Metrics.margin * 2, alignment: .topLeading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(Metrics.margin)
                }
            }
        }
    }

    /// The panel hanging under the menu bar at the right, where Droppy's
    /// icon opens it.
    ///
    /// The builder is evaluated here, once, and the view it built is what the
    /// desktop draws. `HarnessDesktop` keeps its content as a stored, escaping
    /// closure, and handing it a closure that calls the non-escaping `panel`
    /// does not compile ("escaping closure captures non-escaping parameter").
    private func desktop<Panel: View>(@ViewBuilder _ panel: () -> Panel) -> some View {
        let built = panel()
        return HarnessDesktop {
            HStack {
                Spacer(minLength: 0)
                built
                    .frame(width: Metrics.panelWidth, alignment: .topLeading)
                    .background(DroppyPanelSurface(cornerRadius: Metrics.panelCornerRadius))
                    .clipShape(RoundedRectangle(cornerRadius: Metrics.panelCornerRadius, style: .continuous))
                    .shadow(color: Color.black.opacity(0.35), radius: 22, x: 0, y: 10)
                    .padding(.trailing, DroppySpacing.xxl)
            }
            .padding(.top, DroppyLiveActivityMetrics.rowHeight + Metrics.menuBarGap)
        }
    }

    /// One tile: the flat platter every tile sits on, never glass of its own.
    private func tile<Face: View>(width: CGFloat, @ViewBuilder _ face: () -> Face) -> some View {
        face()
            .padding(Metrics.tileInset)
            .frame(width: width, height: Metrics.cellSide)
            .background(HarnessCommandCenterTileFill(cornerRadius: Metrics.tileCornerRadius))
    }

    /// The glyph on the shelf's neutral wash disc.
    private var glyph: some View {
        Image(systemName: systemImage)
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: Metrics.glyphSize, weight: .semibold))
            .foregroundStyle(AdaptiveColors.primaryTextAuto.opacity(0.7))
            .frame(width: Metrics.glyphDisc, height: Metrics.glyphDisc)
            .background(Circle().fill(AdaptiveColors.overlayAuto(0.15)))
            .accessibilityLabel(title)
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let detail, !detail.isEmpty {
                Text(verbatim: detail)
                    .font(.system(size: 11))
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    .lineLimit(1)
            }
        }
    }

    /// The detail's own header: Back, and the extra's title.
    private var detailHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.left")
                .font(.system(size: Metrics.controlGlyphSize, weight: .semibold))
                .foregroundStyle(AdaptiveColors.primaryTextAuto.opacity(0.7))
                .frame(width: Metrics.controlDisc, height: Metrics.controlDisc)
                .background(Circle().fill(AdaptiveColors.overlayAuto(0.15)))
                .accessibilityHidden(true)
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

/// The Command Center's numbers, mirrored from Droppy's `CommandCenterMetrics`.
/// Outside the generic stage, which cannot hold stored statics.
private enum HarnessCommandCenterMetrics {
    static let panelWidth: CGFloat = 352
    static let panelCornerRadius: CGFloat = 26
    /// The margin on every edge of the panel.
    static let margin: CGFloat = 12
    static let gridSpacing: CGFloat = 8
    /// One square cell: four across the panel, three gaps between them.
    static let cellSide: CGFloat = 76
    /// Concentric with the panel: its radius minus the margin.
    static var tileCornerRadius: CGFloat { panelCornerRadius - margin }
    static let tileInset: CGFloat = 10
    /// A tile's glyph disc and Pomodoro's glyph for it.
    static let glyphDisc: CGFloat = 34
    static let glyphSize: CGFloat = 14.5
    /// The header's controls, Back included, and their glyph.
    static let controlDisc: CGFloat = 24
    static let controlGlyphSize: CGFloat = 11
    /// The gap between the menu bar and the panel's top edge.
    static let menuBarGap: CGFloat = 6
}

/// A Command Center tile's platter: white in both appearances, light enough
/// to lift off dark glass and never a grey plate on light glass, a touch
/// stronger under Increase Contrast.
private struct HarnessCommandCenterTileFill: View {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.white.opacity((colorScheme == .dark ? 0.10 : 0.55) + (contrast == .increased ? 0.06 : 0)))
    }
}

// MARK: - Settings stage

/// A droplet's settings pane, inside the same content column Droppy gives it on
/// the droplet's detail page.
struct HarnessSettingsStage<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: DroppySettingsLayoutMetrics.pageContentReadableMaxWidth)
            .frame(maxWidth: .infinity)
    }
}
