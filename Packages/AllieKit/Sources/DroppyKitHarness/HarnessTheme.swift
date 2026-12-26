//
//  HarnessTheme.swift
//  DroppyKitHarness
//
//  Clear Sky macOS 27 appearance tokens, crisp icon badges, equal-height 2x2
//  sidebar tiles, and the centered floating Liquid Glass top bar for the
//  modernized DroppyKitHarness shell.
//

import AppKit
import SwiftUI
import DroppyKit

// MARK: - Appearance mode

/// Appearance mode toggled directly from the harness's centered Liquid Glass
/// top bar so droplet authors can verify Light, Dark, and System Auto surfaces.
public enum HarnessAppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public var systemImage: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    public var next: HarnessAppearanceMode {
        switch self {
        case .system: return .light
        case .light: return .dark
        case .dark: return .system
        }
    }
}

// MARK: - Clear Sky palette

/// Clear Sky window paper, card surfaces, and calibrated sidebar selection
/// matching Droppy's macOS 27 Settings language in both Light and Dark Mode.
enum HarnessClearSkyPalette {
    /// Brand ultramarine accent (#1219ED).
    static let ultramarine = Color(red: 18 / 255, green: 25 / 255, blue: 237 / 255)
    static let ultramarineSoft = Color(red: 125 / 255, green: 136 / 255, blue: 255 / 255)

    /// Clear Sky window paper: #F5F6FA in Light Mode, #16161B in Dark Mode.
    static let windowPaperNSColor = NSColor(name: "HarnessClearSky.windowPaper") { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            return NSColor(srgbRed: 22 / 255, green: 22 / 255, blue: 27 / 255, alpha: 1)
        }
        return NSColor(srgbRed: 245 / 255, green: 246 / 255, blue: 250 / 255, alpha: 1)
    }

    static let windowPaper = Color(nsColor: windowPaperNSColor)

    /// Elevated surface fill for simulator panels and overview cards (no borders).
    static let cardFill = Color(nsColor: NSColor(name: "HarnessClearSky.cardFill") { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            return NSColor(srgbRed: 30 / 255, green: 31 / 255, blue: 41 / 255, alpha: 1)
        }
        return NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    })

    /// Recessed inner well fill for previews, code blocks, and live panes.
    static let wellFill = Color(nsColor: NSColor(name: "HarnessClearSky.wellFill") { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            return NSColor(srgbRed: 21 / 255, green: 22 / 255, blue: 33 / 255, alpha: 1)
        }
        return NSColor(srgbRed: 238 / 255, green: 240 / 255, blue: 250 / 255, alpha: 1)
    })

    /// Unselected top sidebar tile fill matching Droppy's macOS 27 sidebar tiles.
    static let sidebarTileFill = Color(nsColor: NSColor(name: "HarnessClearSky.sidebarTile") { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            return NSColor.white.withAlphaComponent(0.075)
        }
        return NSColor.black.withAlphaComponent(0.05)
    })

    /// Calibrated grey sidebar selection pill (13.5% white Dark / 9.5% black Light),
    /// matching Droppy's `DroppySidebarSelection.fill`.
    static let sidebarSelectionFill = Color(nsColor: NSColor(name: "HarnessClearSky.sidebarSelection") { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            return NSColor.white.withAlphaComponent(0.135)
        }
        return NSColor.black.withAlphaComponent(0.095)
    })

    /// Subtle hover wash over sidebar tiles and rows.
    static let sidebarHoverFill = Color(nsColor: NSColor(name: "HarnessClearSky.sidebarHover") { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            return NSColor.white.withAlphaComponent(0.065)
        }
        return NSColor.black.withAlphaComponent(0.05)
    })

    /// Parses `#RRGGBB` or `#RRGGBBAA` hex strings into SwiftUI `Color`.
    static func color(hex: String?) -> Color? {
        guard let hex else { return nil }
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6 || cleaned.count == 8,
              let value = UInt64(cleaned, radix: 16) else {
            return nil
        }
        if cleaned.count == 6 {
            let r = Double((value >> 16) & 0xFF) / 255
            let g = Double((value >> 8) & 0xFF) / 255
            let b = Double(value & 0xFF) / 255
            return Color(red: r, green: g, blue: b)
        }
        let r = Double((value >> 24) & 0xFF) / 255
        let g = Double((value >> 16) & 0xFF) / 255
        let b = Double((value >> 8) & 0xFF) / 255
        let a = Double(value & 0xFF) / 255
        return Color(red: r, green: g, blue: b, opacity: a)
    }
}

// MARK: - macOS 27 Category Icon Tile

/// Clean macOS 27 continuous-squircle icon badge carrying a filled SF Symbol.
/// Used across sidebar rows, top 2x2 tiles, and page hero headers so every
/// Harness surface shares one sharp, borderless visual system.
struct HarnessCategoryIcon: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 22
    var cornerRadius: CGFloat? = nil
    var opticalOffset: CGSize = .zero
    var opticalScale: CGFloat = 1.0
    var isCircular: Bool = false

    private var resolvedCornerRadius: CGFloat {
        cornerRadius ?? (size * 0.254).rounded()
    }

    private var symbolSize: CGFloat {
        (size * 0.52 * opticalScale)
    }

    var body: some View {
        let gradient = LinearGradient(
            colors: [tint.lightened(by: 0.12), tint.darkened(by: 0.14)],
            startPoint: .top,
            endPoint: .bottom
        )

        ZStack {
            if isCircular {
                Circle()
                    .fill(gradient)
                    .overlay(
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.24), .clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                            .blendMode(.softLight)
                    )
            } else {
                let shape = RoundedRectangle(cornerRadius: resolvedCornerRadius, style: .continuous)
                shape
                    .fill(gradient)
                    .overlay(
                        shape
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.22), .clear],
                                    startPoint: .top,
                                    endPoint: UnitPoint(x: 0.5, y: 0.62)
                                )
                            )
                            .blendMode(.softLight)
                    )
            }

            Image(systemName: symbol)
                .font(.system(size: symbolSize, weight: .semibold))
                .symbolVariant(.fill)
                .foregroundStyle(.white)
                .offset(x: opticalOffset.width, y: opticalOffset.height)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Equal-Height 2x2 Sidebar Tiles

struct HarnessSidebarTileItem: Identifiable {
    let page: HarnessPage
    let count: Int

    var id: String { page.id }
}

/// Equal-height 2x2 tile grid at the top of the Harness sidebar, matching
/// Droppy's `SettingsSidebarTiles` (Overview, Simulators, Capabilities, Activity).
struct HarnessSidebarTileGrid: View {
    let items: [HarnessSidebarTileItem]
    let selection: HarnessPage
    let onSelect: (HarnessPage) -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(items) { item in
                HarnessSidebarTileButton(
                    page: item.page,
                    count: item.count,
                    isSelected: selection == item.page
                ) {
                    onSelect(item.page)
                }
            }
        }
    }
}

private struct HarnessSidebarTileButton: View {
    let page: HarnessPage
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 4) {
                    HarnessCategoryIcon(
                        symbol: page.systemImage,
                        tint: page.tint,
                        size: 24,
                        opticalOffset: page.iconOpticalOffset,
                        opticalScale: page.iconOpticalScale,
                        isCircular: true
                    )

                    Spacer(minLength: 0)

                    if count > 0 {
                        Text(verbatim: "\(count)")
                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                            .lineLimit(1)
                    }
                }

                Text(verbatim: page.title)
                    .font(.system(size: 13, weight: isSelected ? .bold : .regular))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
            .background(
                shape.fill(HarnessClearSkyPalette.sidebarTileFill)
                    .overlay(shape.fill(isSelected ? HarnessClearSkyPalette.sidebarSelectionFill : .clear))
                    .overlay(shape.fill(!isSelected && isHovered ? HarnessClearSkyPalette.sidebarHoverFill : .clear))
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(DroppyAnimation.hoverQuick) {
                isHovered = hovering
            }
        }
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Centered Floating Liquid Glass Top Bar

/// Headerless centered floating `36pt` Liquid Glass top bar built directly on
/// DroppyKit 1.35.0's `DropletSettingsTopBar`: display shape switcher,
/// Light/Dark/System appearance toggle, live/paused + FPS toggle, and reload.
struct HarnessTopBar: View {
    @EnvironmentObject private var session: HarnessSession
    let canGoBack: Bool
    let canGoForward: Bool
    let onBack: @MainActor @Sendable () -> Void
    let onForward: @MainActor @Sendable () -> Void

    private var currentDisplay: HarnessSimulatedDisplay {
        HarnessSimulatedDisplay(session.environment.notchGeometry)
    }

    private var backdropState: DropletDesktopBackdropState {
        session.workspace.desktopBackdrop.state
    }

    private var isBackdropPaused: Bool {
        backdropState.isPaused
    }

    var body: some View {
        DropletSettingsTopBar {
            if canGoBack || canGoForward {
                DropletSettingsTopBarButton(
                    systemImage: "chevron.left",
                    isActive: false,
                    action: onBack
                )
                .disabled(!canGoBack)
                .help("Back")

                DropletSettingsTopBarButton(
                    systemImage: "chevron.right",
                    isActive: false,
                    action: onForward
                )
                .disabled(!canGoForward)
                .help("Forward")

                DropletSettingsTopBarDivider()
            }

            ForEach(HarnessSimulatedDisplay.allCases) { display in
                DropletSettingsTopBarButton(
                    title: display.shortTitle,
                    isActive: currentDisplay == display
                ) {
                    session.environment.setGeometry(display.geometry)
                }
            }

            DropletSettingsTopBarDivider()

            DropletSettingsTopBarButton(
                systemImage: session.appearanceMode.systemImage,
                isActive: session.appearanceMode != .system
            ) {
                session.appearanceMode = session.appearanceMode.next
            }
            .help("Appearance: \(session.appearanceMode.title) (click to switch)")

            DropletSettingsTopBarDivider()

            DropletSettingsTopBarButton(
                title: isBackdropPaused ? "Paused" : "Live · \(backdropState.frameRateCap) fps",
                systemImage: isBackdropPaused ? "pause.fill" : "play.fill",
                isActive: !isBackdropPaused
            ) {
                var reasons = backdropState.globalPauseReasons
                if reasons.contains(.userPaused) {
                    reasons.remove(.userPaused)
                } else {
                    reasons.insert(.userPaused)
                }
                session.workspace.desktopBackdrop.setGlobalPauseReasons(reasons)
            }
            .help(isBackdropPaused ? "Resume simulated live backdrop" : "Pause simulated live backdrop")

            DropletSettingsTopBarButton(
                systemImage: "arrow.clockwise",
                isActive: false
            ) {
                session.reactivate()
            }
            .help("Reactivate droplet")
        }
        .padding(.top, 12)
        .padding(.horizontal, 16)
    }
}
