import AppKit
import Observation
import SwiftUI

enum GlassMaterialStyle: String, CaseIterable, Identifiable, Codable {
    case dynamicGlass
    case liquidGlass
    case black

    var id: Self { self }
    var title: String {
        switch self {
        case .dynamicGlass: "Dynamic Glass"
        case .liquidGlass: "Liquid Glass"
        case .black: "Black"
        }
    }

    static var defaultForCurrentOS: GlassMaterialStyle {
        if #available(macOS 26.0, *) { return .dynamicGlass }
        return .black
    }

    var isSupportedOnCurrentOS: Bool {
        if self == .black { return true }
        if #available(macOS 26.0, *) { return true }
        return false
    }
}

enum GlassTintMode: String, CaseIterable, Identifiable, Codable {
    case clear
    case tinted

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

enum GlassPreset: String, CaseIterable, Identifiable, Codable {
    case `default`
    case moreGlass
    case moreBlack
    case subtle
    case custom

    var id: Self { self }
    var title: String {
        switch self {
        case .default: "Default"
        case .moreGlass: "More Glass"
        case .moreBlack: "More Black"
        case .subtle: "Subtle"
        case .custom: "Custom"
        }
    }
}

struct GlassTransitionConfiguration: Codable, Equatable {
    var softness: Double = 0.55
    var gradientWidth: Double = 0.35
    var intensity: Double = 0.75
    var edgeBlending: Double = 0.50
    var glassTransparency: Double = 0.85
}

struct DynamicGlassConfiguration: Codable, Equatable {
    var materialStyle: GlassMaterialStyle = .defaultForCurrentOS
    /// Melt point (0...1 from top to bottom where solid black finishes melting into clear glass).
    var blackToGlassRatio: Double = 0.66
    var transition: GlassTransitionConfiguration = .init()
    var tintMode: GlassTintMode = .clear
    var accentColorHex: String = "#F5A623"
    var tintIntensity: Double = 0.25
    var glassStrength: Double = 0.66
    var highlightIntensity: Double = 0.35
    var glassClarity: Double = 0.85
    /// Stored under its original key for settings compatibility; now selects Apple's public clear
    /// or regular glass style instead of changing private backdrop filters.
    var experimentalRefraction: Bool = true

    var widthScale: Double = 1.0
    var heightScale: Double = 1.0
    var cornerRadiusOffset: Double = 0.0
    var horizontalOffset: Double = 0.0
    var verticalOffset: Double = 0.0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        materialStyle = try c.decodeIfPresent(GlassMaterialStyle.self, forKey: .materialStyle) ?? .defaultForCurrentOS
        blackToGlassRatio = try c.decodeIfPresent(Double.self, forKey: .blackToGlassRatio) ?? 0.66
        transition = try c.decodeIfPresent(GlassTransitionConfiguration.self, forKey: .transition) ?? .init()
        tintMode = try c.decodeIfPresent(GlassTintMode.self, forKey: .tintMode) ?? .clear
        accentColorHex = try c.decodeIfPresent(String.self, forKey: .accentColorHex) ?? "#F5A623"
        tintIntensity = try c.decodeIfPresent(Double.self, forKey: .tintIntensity) ?? 0.25
        glassStrength = try c.decodeIfPresent(Double.self, forKey: .glassStrength) ?? 0.66
        highlightIntensity = try c.decodeIfPresent(Double.self, forKey: .highlightIntensity) ?? 0.35
        glassClarity = try c.decodeIfPresent(Double.self, forKey: .glassClarity) ?? 0.85
        experimentalRefraction = try c.decodeIfPresent(Bool.self, forKey: .experimentalRefraction) ?? true
        widthScale = try c.decodeIfPresent(Double.self, forKey: .widthScale) ?? 1.0
        heightScale = try c.decodeIfPresent(Double.self, forKey: .heightScale) ?? 1.0
        cornerRadiusOffset = try c.decodeIfPresent(Double.self, forKey: .cornerRadiusOffset) ?? 0.0
        horizontalOffset = try c.decodeIfPresent(Double.self, forKey: .horizontalOffset) ?? 0.0
        verticalOffset = try c.decodeIfPresent(Double.self, forKey: .verticalOffset) ?? 0.0
    }

    var accentColor: Color {
        Color(hex: accentColorHex) ?? Color(red: 0xF5 / 255, green: 0xA6 / 255, blue: 0x23 / 255)
    }
}

struct PillDockAppearanceConfiguration: Codable, Equatable {
    var followGlobalStyle: Bool = true
}

struct GlassAppearanceConfiguration: Codable, Equatable {
    var dynamicGlass: DynamicGlassConfiguration = .init()
    var pillDock: PillDockAppearanceConfiguration = .init()
    var preset: GlassPreset = .default

    static func preset(_ preset: GlassPreset) -> DynamicGlassConfiguration {
        var cfg = DynamicGlassConfiguration()
        switch preset {
        case .default, .custom:
            return cfg
        case .moreGlass:
            cfg.blackToGlassRatio = 0.45
            cfg.glassStrength = 0.45
            return cfg
        case .moreBlack:
            cfg.blackToGlassRatio = 0.85
            cfg.glassStrength = 0.85
            return cfg
        case .subtle:
            cfg.blackToGlassRatio = 0.78
            cfg.glassStrength = 0.78
            return cfg
        }
    }
}

/// Observes Reduce Transparency and Low Power Mode to force solid Black cleanly when active.
@MainActor
@Observable
final class GlassEnvironmentObserver {
    static let shared = GlassEnvironmentObserver()

    private(set) var reduceTransparency: Bool
    private(set) var lowPowerMode: Bool
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        observers.append(
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        )
        observers.append(
            NotificationCenter.default.addObserver(
                forName: .NSProcessInfoPowerStateDidChange,
                object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        )
    }

    func refresh() {
        reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var forcedBlackReason: String? {
        if #unavailable(macOS 26.0) { return "Requires macOS 26." }
        if reduceTransparency { return "Glass is off while Reduce Transparency is enabled." }
        if lowPowerMode { return "Glass is off while Low Power Mode is enabled." }
        return nil
    }

    func effectiveStyle(for stored: GlassMaterialStyle) -> GlassMaterialStyle {
        guard stored.isSupportedOnCurrentOS else { return .black }
        if reduceTransparency || lowPowerMode { return .black }
        return stored
    }
}

/// Shared coordinator for Dynamic Glass and Pill Dock appearance.
enum GlassAppearanceCoordinator {
    static func applyPreset(_ preset: GlassPreset, to config: inout GlassAppearanceConfiguration) {
        config.preset = preset
        if preset != .custom {
            var next = GlassAppearanceConfiguration.preset(preset)
            next.accentColorHex = config.dynamicGlass.accentColorHex
            next.tintMode = config.dynamicGlass.tintMode
            next.glassClarity = config.dynamicGlass.glassClarity
            next.experimentalRefraction = config.dynamicGlass.experimentalRefraction
            config.dynamicGlass = next
        }
    }
}

/// Persistent native `NSGlassEffectView` (macOS 26+) backing view.
struct NativeGlassBackdropView: NSViewRepresentable {
    var isClearStyle: Bool
    var glassClarity: Double = 0.85

    func makeNSView(context: Context) -> NativeGlassHostView {
        let host = NativeGlassHostView(frame: .zero)
        host.isClearStyle = isClearStyle
        host.glassClarity = glassClarity
        return host
    }

    func updateNSView(_ nsView: NativeGlassHostView, context: Context) {
        nsView.isClearStyle = isClearStyle
        nsView.glassClarity = glassClarity
    }
}

/// Native Dynamic Glass surface for Notch, Dynamic Island, and Live Preview.
/// Layer stack (bottom to top):
/// 1. Apple's persistent `NSGlassEffectView` material.
/// 2. Black melt gradient (solid black over camera/notch row, easing to exact `0` alpha at `meltLevel`).
/// 3. Minimal smoke scrim modulated by `glassClarity` (clear at high clarity, readable over light windows).
struct DynamicGlassBackground<S: Shape>: View {
    let shape: S
    let config: DynamicGlassConfiguration
    var isExpanded: Bool = true
    var notchRowFraction: CGFloat = 0.16

    @State private var env = GlassEnvironmentObserver.shared

    var body: some View {
        let effective = env.effectiveStyle(for: config.materialStyle)
        let showGlass = isExpanded && effective != .black
        let meltLevel = min(max(config.glassStrength, 0.20), 0.95)
        let clarity = min(max(config.glassClarity, 0), 1)
        let baseSmoke = 0.14 * (1.0 - clarity)   // 0.0 at 100% clarity -> 0.14 at 0% clarity
        let smokeAlpha = clarity >= 1 ? 0 : (config.tintMode == .tinted ? max(baseSmoke, 0.12) : baseSmoke)

        ZStack {
            // Base solid black when closed or when style is Black
            shape.fill(.black)
                .opacity(showGlass ? 0 : 1)

            // 1. Retuned glass / transparent backdrop, masked to exact island shape
            if #available(macOS 26.0, *) {
                NativeGlassBackdropView(
                    isClearStyle: config.experimentalRefraction,
                    glassClarity: clarity
                )
                .mask(shape)
                .opacity(showGlass ? 1 : 0)
            }

            // 2. Black melt gradient (reaches exact clear alpha = 0 at meltLevel)
            if effective == .dynamicGlass {
                shape.fill(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: max(0.08, meltLevel - 0.24)),
                            .init(color: .black.opacity(0.45), location: max(0.14, meltLevel - 0.08)),
                            .init(color: .black.opacity(0), location: min(0.96, meltLevel + 0.08)),
                            .init(color: .black.opacity(0), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .opacity(showGlass ? 1 : 0)
            } else if effective == .liquidGlass {
                shape.fill(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: max(0.05, notchRowFraction * 0.7)),
                            .init(color: .black.opacity(0), location: min(0.28, notchRowFraction + 0.06)),
                            .init(color: .black.opacity(0), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .opacity(showGlass ? 1 : 0)
            }

            // 3. Minimal smoke scrim + optional tint (no white opacity veils)
            shape.fill(.black.opacity(smokeAlpha))
                .opacity(showGlass ? 1 : 0)

            if config.tintMode == .tinted {
                shape.fill(config.accentColor.opacity(min(max(config.tintIntensity, 0), 1)))
                    .opacity(showGlass ? 1 : 0)
            }

            shape.stroke(
                .white.opacity(showGlass ? 0.16 : 0.12),
                lineWidth: 0.7
            )
        }
    }
}

/// Pill Dock background: dark smoked glass with reduced frosting glare so dock icons stay readable.
struct PillDockGlassBackground: View {
    let config: DynamicGlassConfiguration
    let followGlobalStyle: Bool
    @State private var env = GlassEnvironmentObserver.shared

    var body: some View {
        let pill = Capsule()
        let effective = env.effectiveStyle(for: config.materialStyle)

        let clarity = min(max(config.glassClarity, 0), 1)
        if !followGlobalStyle {
            pill.fill(Color(red: 0x1C / 255, green: 0x19 / 255, blue: 0x16 / 255))
                .overlay(pill.strokeBorder(.white.opacity(0.14), lineWidth: 0.7))
        } else if effective == .black {
            pill.fill(.black)
                .overlay(pill.strokeBorder(.white.opacity(0.14), lineWidth: 0.7))
        } else {
            ZStack {
                if #available(macOS 26.0, *) {
                    NativeGlassBackdropView(
                        isClearStyle: config.experimentalRefraction,
                        glassClarity: clarity
                    )
                    .mask(pill)
                } else {
                    pill.fill(.ultraThinMaterial)
                }

                // Tinted dark backdrop tones down Liquid Glass brightness so dock icons stay crisp and readable
                pill.fill(.black.opacity(config.tintMode == .tinted ? 0.68 : 0.60))
                if config.tintMode == .tinted {
                    pill.fill(config.accentColor.opacity(min(max(config.tintIntensity, 0), 1) * 0.85))
                }
                pill.strokeBorder(.white.opacity(0.18), lineWidth: 0.7)
            }
        }
    }
}

extension Color {
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255.0,
            green: Double((value >> 8) & 0xFF) / 255.0,
            blue: Double(value & 0xFF) / 255.0
        )
    }

    func toHex() -> String? {
        guard let ns = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(ns.redComponent * 255))
        let g = Int(round(ns.greenComponent * 255))
        let b = Int(round(ns.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
