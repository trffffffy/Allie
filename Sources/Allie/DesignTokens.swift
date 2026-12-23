import AppKit
import Observation
import SwiftUI

// MARK: - Design tokens

/// Every spacing, radius, font size and color the redesigned island uses. Animation values live in
/// `Motion` (Metrics.swift), not here.
enum DesignTokens {
    enum Spacing {
        static let outer: CGFloat = 22                     // island edge → content
        static let card: CGFloat = 12                        // between cards / widgets
        static let section: CGFloat = 12                     // header/pills → body (4pt grid)
        static let tight: CGFloat = 4
        static let loose: CGFloat = 16
        static let cardInner: CGFloat = 12                   // single root padding per widget
        static let header: CGFloat = 34                      // top bar height on grid pages
    }

    enum Radius {
        static let outer: CGFloat = 36
        static let card: CGFloat = 20
        static let media: CGFloat = 16
        static let tile: CGFloat = 14
        static let small: CGFloat = 10
        static let pill: CGFloat = 999
    }

    enum Size {
        // Switcher
        static let dockItem: CGFloat = 42
        static let dockIcon: CGFloat = 17
        // Circular icon buttons (header toggles, expand, edit actions)
        static let circleButton: CGFloat = 34
        static let editActionButton: CGFloat = 44
        // Clipboard
        static let clipboardCardWidth: CGFloat = 200
        static let clipboardCardExpandedWidth: CGFloat = 280
        static let clipboardCardHeight: CGFloat = 240
        static let clipboardPillHeight: CGFloat = 34
        static let clipboardSourceIcon: CGFloat = 16
        static let clipboardLinkIcon: CGFloat = 44
        static let clipboardPageHeight: CGFloat = clipboardPillHeight + Spacing.section + clipboardCardHeight
        // Shared apps / extensions / folder grid (fixed cell metrics; width never depends on label)
        static let appIcon: CGFloat = 58
        static let appCellWidth: CGFloat = 92
        static let appColumnGap: CGFloat = 10
        static let appRowGap: CGFloat = 14
        static let appLabelHeight: CGFloat = 30
        static let appRowHeight: CGFloat = 58 + 6 + 30      // icon + gap + two label lines = 94
        static let appMaxVisibleColumns: Int = 5
        static let appRows: Int = 2
        // Home widget shelf (1 row of 7 columns of 88pt + 10pt gaps = 676pt content / 720pt body)
        static let widgetColumnWidth: CGFloat = 88
        static let widgetColumnGap: CGFloat = 10
        static let widgetRowHeight: CGFloat = 156
        static let widgetMinRowHeight: CGFloat = 148
        static let widgetHeaderHeight: CGFloat = 26
        static let widgetEditPillsHeight: CGFloat = 38
        static let widgetMinContentWidth: CGFloat = 284      // 3 cols: 3*88 + 2*10
        static let widgetEditMinContentWidth: CGFloat = 676  // 7 cols: 7*88 + 6*10 -> 720pt body >= 700pt
        static let widgetShelfHeight: CGFloat = 86
        static let widgetShelfIcon: CGFloat = 56             // 56–64pt shelf icons
        static let widgetShelfItemWidth: CGFloat = 68
        static let widgetShelfSpacing: CGFloat = 8
        static let widgetPickerIcon: CGFloat = 58
        static let widgetResizeHandle: CGFloat = 24
        static let removeBadge: CGFloat = 22
        static let appWidgetIcon: CGFloat = 44
        static let folderMiniIcon: CGFloat = 20
        static let widgetTime: CGFloat = 28
        // Timer
        static let timerRulerHeight: CGFloat = 46
        static let timerControl: CGFloat = 34
        static let timerStartWidth: CGFloat = 76
        static let timerStartHeight: CGFloat = 32
        // Home widgets inner metrics
        static let musicArtMedium: CGFloat = 50
        static let musicArtLarge: CGFloat = 54
        static let musicControlAlone: CGFloat = 30
        static let musicControlShared: CGFloat = 28
        static let musicControlSmall: CGFloat = 24
        static let weatherTempSmall: CGFloat = 34
        static let weatherTemp: CGFloat = 38
        static let systemBarHeight: CGFloat = 6
    }

    enum Fonts {
        static let pageTitle = Font.system(size: 15, weight: .semibold)
        static let sectionTitle = Font.system(size: 14, weight: .semibold)
        static let body = Font.system(size: 14, weight: .regular)
        static let bodyMedium = Font.system(size: 14, weight: .medium)
        static let secondary = Font.system(size: 12.5, weight: .regular)
        static let secondaryMedium = Font.system(size: 12.5, weight: .medium)
        static let semibold = Font.system(size: 12.5, weight: .semibold)
        static let caption = Font.system(size: 11.5, weight: .medium)
        static let pill = Font.system(size: 14, weight: .semibold)
        static let icon = Font.system(size: 14, weight: .semibold)
        static let clipboardText = Font.system(size: 16.5, weight: .medium)
        static let clipboardCode = Font.system(size: 14, weight: .medium, design: .monospaced)
        static let clipboardHex = Font.system(size: 15, weight: .semibold, design: .monospaced)
        /// Grid label under app/extensions/shelf icons: 12pt, up to 2 lines, centered, tail-truncated.
        static let appLabel = Font.system(size: 12, weight: .medium)
        static let shelfLabel = Font.system(size: 12, weight: .medium)
        static let emptyTitle = Font.system(size: 15, weight: .semibold)
        static let emptyBody = Font.system(size: 13, weight: .regular)
        static let widgetHeader = Font.system(size: 12, weight: .semibold)
        static let widgetTitle = Font.system(size: 15, weight: .semibold)
        static let widgetBody = Font.system(size: 13, weight: .regular)
        static let widgetSecondary = Font.system(size: 12, weight: .regular)
        static let widgetCaption = Font.system(size: 11, weight: .medium)
        static let widgetFigure = Font.system(size: 32, weight: .semibold, design: .rounded)
        static let widgetTime = Font.system(size: 30, weight: .semibold, design: .rounded)
    }

    static let layoutDebug = ProcessInfo.processInfo.environment["ALLIE_DEBUG_LAYOUT"] != nil

    enum Palette {
        /// Card background: white at 7% on the black island (only for raised inner tiles, never widget boxes).
        static let card = Color.white.opacity(0.07)
        static let cardBorder = Color.white.opacity(0.06)
        static let cardHover = Color.white.opacity(0.11)
        static let pill = Color.white.opacity(0.10)
        static let control = Color.white.opacity(0.12)
        static let controlWash = Color.white.opacity(0.12)
        static let accent = Color(red: 0.30, green: 0.34, blue: 0.86)        // selected clipboard pill
        static let actionBlue = Color(red: 0.16, green: 0.42, blue: 0.96)    // confirm / checkmarks
        static let positive = Color(red: 0.24, green: 0.82, blue: 0.55)      // green status dot
        static let orange = Color(red: 1.0, green: 0.58, blue: 0.16)         // timer
        static let danger = Color(red: 0.93, green: 0.25, blue: 0.24)        // remove badge
        static let textPrimary = Color.white.opacity(0.94)
        static let textSecondary = Color.white.opacity(0.58)
        static let textTertiary = Color.white.opacity(0.38)
    }
}

// MARK: - Content-hugging island sizing

/// One source of truth for every island state's natural size. Views and data report their natural
/// content size; `IslandMetrics` only clamps it between a min, a max and the display's width.
enum IslandState: String, CaseIterable {
    case collapsed, home, homeEditing, homeFolder, clipboard, scratchpad, apps, extensionCatalog,
         shelf, calendar, reminders, weather, timer, system, voiceMemos, lyrics, page
}

enum IslandMetrics {
    /// Never force a width: clamp preferred content sizes between these bounds (content size excludes
    /// the island's horizontal padding of `DesignTokens.Spacing.outer` on each side).
    static let hitSlop: CGFloat = 14
    /// Hover close debounce (round 1 rule kept).
    static let collapseDelay: TimeInterval = 0.3
    static let collapsedHeight: CGFloat = 32
    /// Total horizontal margin kept free on the display (40pt each side).
    static let screenHorizontalMargin: CGFloat = 80
    /// Island body never grows wider than this, even on very large displays.
    static let maximumBodyWidth: CGFloat = 760
    /// Smallest body width we ever produce.
    static let minimumBodyWidth: CGFloat = 300
    /// Nominal open body width used for legacy page-drag math (views use natural sizes instead).
    static let openWidth: CGFloat = 740

    static var horizontalPadding: CGFloat { DesignTokens.Spacing.outer }

    /// Content width available for a given body width.
    static func contentWidth(forBodyWidth bodyWidth: CGFloat) -> CGFloat {
        max(0, bodyWidth - 2 * horizontalPadding)
    }

    /// Largest body width the display allows (visibleFrame width minus margins, capped at 760).
    static func maxBodyWidth(availableWidth: CGFloat) -> CGFloat {
        let cap = max(availableWidth - screenHorizontalMargin, minimumBodyWidth)
        return max(minimumBodyWidth, min(maximumBodyWidth, cap))
    }

    static func maxContentWidth(availableWidth: CGFloat) -> CGFloat {
        contentWidth(forBodyWidth: maxBodyWidth(availableWidth: availableWidth))
    }

    /// Minimum natural content size per state.
    static func minContentSize(for state: IslandState) -> CGSize {
        switch state {
        case .collapsed: return CGSize(width: 0, height: 0)
        case .home: return CGSize(width: DesignTokens.Size.widgetMinContentWidth, height: DesignTokens.Size.widgetRowHeight)
        case .homeEditing:
            let editHeight = DesignTokens.Size.widgetEditPillsHeight + DesignTokens.Spacing.section
                + DesignTokens.Size.widgetRowHeight + DesignTokens.Spacing.section
                + DesignTokens.Size.widgetShelfHeight
            return CGSize(width: DesignTokens.Size.widgetEditMinContentWidth, height: editHeight)
        case .homeFolder: return CGSize(width: 184, height: 120)
        case .clipboard: return CGSize(width: 560, height: DesignTokens.Size.clipboardPageHeight)
        case .scratchpad: return CGSize(width: 420, height: 224)
        case .apps, .extensionCatalog: return CGSize(width: 2 * DesignTokens.Size.appCellWidth + DesignTokens.Size.appColumnGap,
                                                     height: DesignTokens.Spacing.header + DesignTokens.Spacing.section + DesignTokens.Size.appRowHeight)
        case .shelf: return CGSize(width: 300, height: 110)
        case .calendar: return CGSize(width: 360, height: 190)
        case .reminders: return CGSize(width: 380, height: 210)
        case .weather: return CGSize(width: 420, height: 190)
        case .timer: return CGSize(width: 420, height: 72)
        case .system: return CGSize(width: 340, height: 160)
        case .voiceMemos: return CGSize(width: 380, height: 270)
        case .lyrics: return CGSize(width: 420, height: 260)
        case .page: return CGSize(width: 380, height: 200)
        }
    }

    /// Maximum natural content size per state (screen clamping is applied on top of this).
    static func maxContentSize(for state: IslandState) -> CGSize {
        switch state {
        case .collapsed: return CGSize(width: 0, height: 0)
        case .home: return CGSize(width: CGFloat.greatestFiniteMagnitude, height: 900)
        case .homeEditing: return CGSize(width: CGFloat.greatestFiniteMagnitude, height: 1000)
        case .homeFolder: return CGSize(width: 5 * DesignTokens.Size.appCellWidth + 4 * DesignTokens.Size.appColumnGap, height: 330)
        case .clipboard: return CGSize(width: 696, height: DesignTokens.Size.clipboardPageHeight)
        case .scratchpad: return CGSize(width: 520, height: 224)
        case .apps, .extensionCatalog:
            let cols = DesignTokens.Size.appMaxVisibleColumns
            let width = CGFloat(cols) * DesignTokens.Size.appCellWidth + CGFloat(cols - 1) * DesignTokens.Size.appColumnGap
            let height = DesignTokens.Spacing.header + DesignTokens.Spacing.section + 2 * DesignTokens.Size.appRowHeight + DesignTokens.Size.appRowGap
            return CGSize(width: width, height: height)
        case .shelf: return CGSize(width: 640, height: 300)
        case .calendar: return CGSize(width: 520, height: 230)
        case .reminders: return CGSize(width: 560, height: 240)
        case .weather: return CGSize(width: 600, height: 230)
        case .timer: return CGSize(width: 500, height: 174)
        case .system: return CGSize(width: 520, height: 200)
        case .voiceMemos: return CGSize(width: 560, height: 380)
        case .lyrics: return CGSize(width: 696, height: 380)
        case .page: return CGSize(width: 560, height: 260)
        }
    }

    /// Clamp the preferred (natural) content size to its state's min/max and the display width.
    /// Height never exceeds the state's max; width is additionally capped by the display minus margins.
    static func clampedContentSize(_ preferred: CGSize, for state: IslandState, availableWidth: CGFloat) -> CGSize {
        let minSize = minContentSize(for: state)
        let maxSize = maxContentSize(for: state)
        let widthCap = min(maxSize.width, maxContentWidth(availableWidth: availableWidth))
        let width = min(max(preferred.width, min(minSize.width, widthCap)), widthCap)
        let height = min(max(preferred.height, minSize.height), maxSize.height)
        return CGSize(width: max(1, width), height: max(1, height))
    }

    /// Height available to a page's content inside the open island body for a body height.
    static func contentHeight(fromBodyHeight bodyHeight: CGFloat, geometry: NotchGeometry) -> CGFloat {
        max(40, bodyHeight - geometry.contentTop - Metrics.openBottomPadding)
    }
}

@MainActor
enum LayoutDebugLog {
    private static var lastSizes: [String: CGSize] = [:]

    static func record(_ label: String, size: CGSize) {
        guard DesignTokens.layoutDebug else { return }
        let prior = lastSizes[label]
        guard prior == nil || abs(prior!.width - size.width) > 0.5 || abs(prior!.height - size.height) > 0.5 else { return }
        lastSizes[label] = size
        NSLog("[AllieLayout] %@ %.1f x %.1f pt", label, size.width, size.height)
    }

    static func requirement(_ label: String, given: CGFloat, needed: CGFloat) {
        guard DesignTokens.layoutDebug else { return }
        NSLog("[AllieLayout] %@ given=%.1f needed=%.1f slack=%.1f pt", label, given, needed, given - needed)
    }
}

private struct LayoutDebugProbe: ViewModifier {
    let label: String
    let color: Color

    func body(content: Content) -> some View {
        if DesignTokens.layoutDebug {
            content.overlay {
                GeometryReader { geometry in
                    ZStack(alignment: .topLeading) {
                        Rectangle().stroke(color, lineWidth: 1)
                        Text("\(label)  \(Int(geometry.size.width))×\(Int(geometry.size.height))")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(color)
                            .padding(2)
                            .background(.black.opacity(0.85))
                    }
                    .onAppear { LayoutDebugLog.record(label, size: geometry.size) }
                    .onChange(of: geometry.size) { _, size in LayoutDebugLog.record(label, size: size) }
                }
                .allowsHitTesting(false)
            }
        } else {
            content
        }
    }
}

extension View {
    func layoutDebugProbe(_ label: String, color: Color) -> some View {
        modifier(LayoutDebugProbe(label: label, color: color))
    }
}

// MARK: - Reduce Motion

/// Mirrors `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` and keeps up with changes.
/// When reduced, `withIslandAnimation` performs changes without animation and views drop their
/// implicit animations and cushion effects.
@MainActor
@Observable
final class ReduceMotionObserver {
    static let shared = ReduceMotionObserver()

    private(set) var isReduced: Bool
    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        isReduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        let next = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if next != isReduced { isReduced = next }
    }
}

/// Runs a state change through the shared animation, or instantly when Reduce Motion is on.
@MainActor
@discardableResult
func withIslandAnimation<Result>(_ animation: Animation? = Motion.open, _ body: () throws -> Result) rethrows -> Result {
    let reduced = ReduceMotionObserver.shared.isReduced
    return try withAnimation(reduced ? nil : animation, body)
}

/// A cushion press/hover: gives by a pixel or two, never bounces, and is flat under Reduce Motion.
struct CushionButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.97
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var environmentReduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let reduced = environmentReduceMotion || ReduceMotionObserver.shared.isReduced
        configuration.label
            .scaleEffect(reduced ? 1 : (configuration.isPressed ? pressedScale : (hovering ? 0.99 : 1)))
            .animation(reduced ? nil : Motion.cushion, value: configuration.isPressed)
            .animation(reduced ? nil : Motion.cushion, value: hovering)
            .onHover { hovering = $0 }
    }
}

/// Flat control wash press: 0.94 scale with no hover outline or glass.
struct FlatWashButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.94
    @Environment(\.accessibilityReduceMotion) private var environmentReduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let reduced = environmentReduceMotion || ReduceMotionObserver.shared.isReduced
        configuration.label
            .scaleEffect(reduced ? 1 : (configuration.isPressed ? pressedScale : 1))
            .animation(reduced ? nil : Motion.cushion, value: configuration.isPressed)
    }
}

/// Hover cushion without button behavior (for cards and tiles).
struct CushionHoverModifier: ViewModifier {
    var hoverScale: CGFloat = 0.992
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var environmentReduceMotion

    func body(content: Content) -> some View {
        let reduced = environmentReduceMotion || ReduceMotionObserver.shared.isReduced
        content
            .scaleEffect(reduced || !hovering ? 1 : hoverScale)
            .animation(reduced ? nil : Motion.cushion, value: hovering)
            .onHover { hovering = $0 }
    }
}

extension View {
    func cushionHover(scale: CGFloat = 0.992) -> some View {
        modifier(CushionHoverModifier(hoverScale: scale))
    }
}
