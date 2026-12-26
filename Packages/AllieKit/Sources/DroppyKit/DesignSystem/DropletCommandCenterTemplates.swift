//
//  DropletCommandCenterTemplates.swift
//  DroppyKit
//
//  Five native Apple-grade Command Center house tile templates matching
//  Droppy's `CommandCenterDesign` (1.35.0): flat wash platters, zero card
//  borders, filled SF Symbols, adaptive Light/Dark Mode, and 0.96 press scale.
//

import AppKit
import SwiftUI

// MARK: - Shared visual constants & platter chrome

private enum CommandCenterTemplateMetrics {
    static let tileCornerRadius: CGFloat = 18
    static let tileInset: CGFloat = 10
    static let glyphDisc: CGFloat = 34
    static let compactGlyphDisc: CGFloat = 28
    static let glyphGap: CGFloat = 8
    static let symbolColumn: CGFloat = 16
    static let symbolGap: CGFloat = 6
    static let listRowHeight: CGFloat = 26
    static let listRowSpacing: CGFloat = 2
    static let listRowInset: CGFloat = 6
    static let listRowCornerRadius: CGFloat = 14
    static let listHeaderHeight: CGFloat = 24
    static let listHeaderGap: CGFloat = 6
    static let meterHeight: CGFloat = 5
    static let pressScale: CGFloat = 0.96
}

private enum CommandCenterTemplatePalette {
    static func platterFill(colorScheme: ColorScheme, isPressed: Bool = false) -> Color {
        if colorScheme == .dark {
            return Color.white.opacity(isPressed ? 0.13 : 0.095)
        }
        return Color.black.opacity(isPressed ? 0.085 : 0.055)
    }

    static func discIdleFill(colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
    }

    static var trackFill: Color {
        AdaptiveColors.overlayAuto(0.12)
    }

    static var rowHoverFill: Color {
        AdaptiveColors.overlayAuto(0.08)
    }

    static var rowPressedFill: Color {
        AdaptiveColors.overlayAuto(0.12)
    }

    static var secondaryInk: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) == .aqua
                ? NSColor.black.withAlphaComponent(0.6)
                : .secondaryLabelColor
        })
    }
}

private struct CommandCenterTilePlatterButtonStyle: ButtonStyle {
    let isEditing: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && !isEditing && isEnabled
        let shape = RoundedRectangle(
            cornerRadius: CommandCenterTemplateMetrics.tileCornerRadius,
            style: .continuous
        )
        configuration.label
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(CommandCenterTemplateMetrics.tileInset)
            .background(
                shape.fill(
                    CommandCenterTemplatePalette.platterFill(
                        colorScheme: colorScheme,
                        isPressed: pressed
                    )
                )
            )
            .clipShape(shape)
            .contentShape(shape)
            .scaleEffect(pressed ? CommandCenterTemplateMetrics.pressScale : 1)
            .opacity(isEnabled ? 1 : 0.52)
            .animation(.easeOut(duration: 0.12), value: pressed)
    }
}

private struct CommandCenterPlatterSurface<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(
            cornerRadius: CommandCenterTemplateMetrics.tileCornerRadius,
            style: .continuous
        )
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(CommandCenterTemplateMetrics.tileInset)
            .background(shape.fill(CommandCenterTemplatePalette.platterFill(colorScheme: colorScheme)))
            .clipShape(shape)
            .opacity(isEnabled ? 1 : 0.52)
    }
}

private struct CommandCenterGlyphDisc: View {
    let systemImage: String
    let isActive: Bool
    let accentColor: Color
    var diameter: CGFloat = CommandCenterTemplateMetrics.glyphDisc

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    private var glyphSize: CGFloat {
        DroppyWashSize.glyph(forDiameter: diameter)
    }

    var body: some View {
        let resolvedFill: Color = isActive
            ? accentColor
            : CommandCenterTemplatePalette.discIdleFill(colorScheme: colorScheme)
        let resolvedInk: Color = isActive
            ? DroppyGlassControl.ink(for: .solid(accentColor), colorScheme: colorScheme, isEnabled: isEnabled)
            : AdaptiveColors.primaryTextAuto

        ZStack {
            Circle()
                .fill(resolvedFill)
            Image(systemName: DroppyFilledSymbol.name(systemImage))
                .font(.system(size: glyphSize, weight: .semibold))
                .foregroundStyle(resolvedInk)
                .symbolVariant(.fill)
        }
        .frame(width: diameter, height: diameter)
        .animation(.easeInOut(duration: 0.1), value: isActive)
    }
}

// MARK: - 1. Toggle Tile

/// Native Command Center toggle tile with a solid highlight disc when active,
/// flat wash platter, zero border, and `0.96` press scale (1.35.0).
///
/// Adapts automatically across `.small`, `.wide`, `.tall`, `.large`, `.banner`,
/// `.hero`, and `.islandCompact` render targets.
///
/// Available from DroppyKit 1.35.0.
public struct DropletCommandCenterToggleTile: View {
    public let title: String
    public let subtitle: String?
    public let systemImage: String
    public let isOn: Bool
    public let accentColor: Color
    public let target: DropletCommandCenterTileRenderTarget
    public let isEditing: Bool
    public let action: @MainActor @Sendable () -> Void

    public init(
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        isOn: Bool,
        accentColor: Color = AdaptiveColors.selectionBlueAuto,
        target: DropletCommandCenterTileRenderTarget = .tile(.wide),
        isEditing: Bool = false,
        action: @escaping @MainActor @Sendable () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.isOn = isOn
        self.accentColor = accentColor
        self.target = target
        self.isEditing = isEditing
        self.action = action
    }

    public var body: some View {
        switch target {
        case .islandCompact:
            Button {
                guard !isEditing else { return }
                action()
            } label: {
                HStack(spacing: CommandCenterTemplateMetrics.symbolGap) {
                    CommandCenterGlyphDisc(
                        systemImage: systemImage,
                        isActive: isOn,
                        accentColor: accentColor,
                        diameter: CommandCenterTemplateMetrics.compactGlyphDisc
                    )
                    Text(verbatim: title)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
            .symbolVariant(.fill)

        case .tile(let size):
            Button {
                guard !isEditing else { return }
                action()
            } label: {
                tileContent(for: size)
            }
            .buttonStyle(CommandCenterTilePlatterButtonStyle(isEditing: isEditing))
            .symbolVariant(.fill)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }

    @ViewBuilder
    private func tileContent(for size: DropletCommandCenterTileSize) -> some View {
        switch size {
        case .small:
            VStack(spacing: 4) {
                CommandCenterGlyphDisc(
                    systemImage: systemImage,
                    isActive: isOn,
                    accentColor: accentColor,
                    diameter: isEditing ? 24 : CommandCenterTemplateMetrics.glyphDisc
                )
                if isEditing {
                    Text(verbatim: title)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)

        case .tall:
            VStack(alignment: .center, spacing: CommandCenterTemplateMetrics.glyphGap) {
                CommandCenterGlyphDisc(
                    systemImage: systemImage,
                    isActive: isOn,
                    accentColor: accentColor,
                    diameter: CommandCenterTemplateMetrics.compactGlyphDisc
                )
                Spacer(minLength: 4)
                VStack(spacing: 2) {
                    Text(verbatim: title)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    if let subtitle, !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .large, .hero:
            VStack(alignment: .leading, spacing: CommandCenterTemplateMetrics.glyphGap) {
                HStack {
                    CommandCenterGlyphDisc(
                        systemImage: systemImage,
                        isActive: isOn,
                        accentColor: accentColor
                    )
                    Spacer(minLength: 0)
                    Text(verbatim: isOn ? "On" : "Off")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                }
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                        .lineLimit(2)
                    if let subtitle, !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)

        case .wide, .banner:
            HStack(spacing: CommandCenterTemplateMetrics.glyphGap) {
                CommandCenterGlyphDisc(
                    systemImage: systemImage,
                    isActive: isOn,
                    accentColor: accentColor
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                        .lineLimit(2)
                    if let subtitle, !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

// MARK: - 2. Slider Tile

/// Interactive flat-wash horizontal or vertical scrubber tile matching
/// Droppy's Command Center sliders (1.35.0).
///
/// Renders horizontally for `.wide`, `.banner`, `.large`, and `.hero`, and
/// vertically for `.tall`.
///
/// Available from DroppyKit 1.35.0.
public struct DropletCommandCenterSliderTile: View {
    public let title: String
    public let systemImage: String
    @Binding public var value: Double
    public let range: ClosedRange<Double>
    public let valueLabel: String?
    public let accentColor: Color
    public let target: DropletCommandCenterTileRenderTarget
    public let isEditing: Bool
    public let onEditingChanged: (@MainActor @Sendable (Bool) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var isDragging = false

    public init(
        title: String,
        systemImage: String,
        value: Binding<Double>,
        in range: ClosedRange<Double> = 0...1,
        valueLabel: String? = nil,
        accentColor: Color = AdaptiveColors.selectionBlueAuto,
        target: DropletCommandCenterTileRenderTarget = .tile(.wide),
        isEditing: Bool = false,
        onEditingChanged: (@MainActor @Sendable (Bool) -> Void)? = nil
    ) {
        self.title = title
        self.systemImage = systemImage
        self._value = value
        self.range = range
        self.valueLabel = valueLabel
        self.accentColor = accentColor
        self.target = target
        self.isEditing = isEditing
        self.onEditingChanged = onEditingChanged
    }

    private var normalizedFraction: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return min(1, max(0, (value - range.lowerBound) / span))
    }

    private var displayValue: String {
        if let valueLabel { return valueLabel }
        return "\(Int((normalizedFraction * 100).rounded()))%"
    }

    private var isVertical: Bool {
        if case .tile(.tall) = target { return true }
        return false
    }

    public var body: some View {
        CommandCenterPlatterSurface {
            if isVertical {
                verticalLayout
            } else {
                horizontalLayout
            }
        }
        .symbolVariant(.fill)
    }

    private var horizontalLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: CommandCenterTemplateMetrics.symbolGap) {
                Image(systemName: DroppyFilledSymbol.name(systemImage))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .frame(width: CommandCenterTemplateMetrics.symbolColumn, alignment: .center)
                Text(verbatim: title)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(verbatim: displayValue)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let height = max(18, min(26, proxy.size.height))
                let fillWidth = max(height, width * CGFloat(normalizedFraction))
                let capsule = Capsule(style: .continuous)

                ZStack(alignment: .leading) {
                    capsule
                        .fill(CommandCenterTemplatePalette.trackFill)
                    capsule
                        .fill(accentColor)
                        .frame(width: fillWidth)
                }
                .frame(height: height)
                .clipShape(capsule)
                .contentShape(capsule)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            guard !isEditing else { return }
                            if !isDragging {
                                isDragging = true
                                onEditingChanged?(true)
                            }
                            let fraction = min(1, max(0, Double(gesture.location.x / width)))
                            value = range.lowerBound + fraction * (range.upperBound - range.lowerBound)
                        }
                        .onEnded { _ in
                            if isDragging {
                                isDragging = false
                                onEditingChanged?(false)
                            }
                        }
                )
            }
            .frame(height: 24)
        }
    }

    private var verticalLayout: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let height = max(1, proxy.size.height)
                let fillHeight = max(20, height * CGFloat(normalizedFraction))
                let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

                ZStack(alignment: .bottom) {
                    shape.fill(CommandCenterTemplatePalette.trackFill)
                    shape
                        .fill(accentColor)
                        .frame(height: fillHeight)
                    Image(systemName: DroppyFilledSymbol.name(systemImage))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(
                            normalizedFraction > 0.25
                                ? DroppyGlassControl.ink(for: .solid(accentColor), colorScheme: colorScheme)
                                : AdaptiveColors.primaryTextAuto
                        )
                        .padding(.bottom, 8)
                }
                .clipShape(shape)
                .contentShape(shape)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            guard !isEditing else { return }
                            if !isDragging {
                                isDragging = true
                                onEditingChanged?(true)
                            }
                            let fraction = 1 - min(1, max(0, Double(gesture.location.y / height)))
                            value = range.lowerBound + fraction * (range.upperBound - range.lowerBound)
                        }
                        .onEnded { _ in
                            if isDragging {
                                isDragging = false
                                onEditingChanged?(false)
                            }
                        }
                )
            }

            Text(verbatim: displayValue)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                .lineLimit(1)
        }
    }
}

// MARK: - 3. Metric Tile

/// Live readout Command Center tile with monospaced rounded value typography
/// and an optional progress meter or sparkline (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletCommandCenterMetricTile: View {
    public let title: String
    public let value: String
    public let unit: String?
    public let subtitle: String?
    public let systemImage: String
    public let progress: Double?
    public let sparkline: [Double]
    public let accentColor: Color
    public let target: DropletCommandCenterTileRenderTarget
    public let isEditing: Bool
    public let action: (@MainActor @Sendable () -> Void)?

    public init(
        title: String,
        value: String,
        unit: String? = nil,
        subtitle: String? = nil,
        systemImage: String,
        progress: Double? = nil,
        sparkline: [Double] = [],
        accentColor: Color = AdaptiveColors.selectionBlueAuto,
        target: DropletCommandCenterTileRenderTarget = .tile(.large),
        isEditing: Bool = false,
        action: (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.title = title
        self.value = value
        self.unit = unit
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.progress = progress.map { min(1, max(0, $0)) }
        self.sparkline = sparkline
        self.accentColor = accentColor
        self.target = target
        self.isEditing = isEditing
        self.action = action
    }

    private var valueFontSize: CGFloat {
        switch target {
        case .islandCompact:
            return 13
        case .tile(let size):
            switch size {
            case .small, .wide, .banner: return 20
            case .tall: return 22
            case .large, .hero: return 28
            }
        }
    }

    public var body: some View {
        switch target {
        case .islandCompact:
            HStack(spacing: CommandCenterTemplateMetrics.symbolGap) {
                Image(systemName: DroppyFilledSymbol.name(systemImage))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(verbatim: unit.map { "\(value)\($0)" } ?? value)
                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .lineLimit(1)
            }
            .symbolVariant(.fill)

        case .tile:
            if let action {
                Button {
                    guard !isEditing else { return }
                    action()
                } label: {
                    metricBody
                }
                .buttonStyle(CommandCenterTilePlatterButtonStyle(isEditing: isEditing))
                .symbolVariant(.fill)
            } else {
                CommandCenterPlatterSurface {
                    metricBody
                }
                .symbolVariant(.fill)
            }
        }
    }

    private var metricBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: CommandCenterTemplateMetrics.symbolGap) {
                Image(systemName: DroppyFilledSymbol.name(systemImage))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(accentColor)
                    .frame(width: CommandCenterTemplateMetrics.symbolColumn, alignment: .center)
                Text(verbatim: title)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: 15)

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: value)
                    .font(.system(size: valueFontSize, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let unit, !unit.isEmpty {
                    Text(verbatim: unit)
                        .font(.system(size: max(11, valueFontSize * 0.5), weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            if sparkline.count >= 2 {
                MetricSparklineView(values: sparkline, accentColor: accentColor)
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
            } else if let progress {
                GeometryReader { proxy in
                    let capsule = Capsule(style: .continuous)
                    ZStack(alignment: .leading) {
                        capsule.fill(CommandCenterTemplatePalette.trackFill)
                        capsule
                            .fill(accentColor)
                            .frame(width: max(CommandCenterTemplateMetrics.meterHeight, proxy.size.width * CGFloat(progress)))
                    }
                }
                .frame(height: CommandCenterTemplateMetrics.meterHeight)
            }

            if let subtitle, !subtitle.isEmpty {
                Text(verbatim: subtitle)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct MetricSparklineView: View {
    let values: [Double]
    let accentColor: Color

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let minVal = values.min() ?? 0
            let maxVal = values.max() ?? 1
            let span = max(0.0001, maxVal - minVal)
            let step = width / CGFloat(max(1, values.count - 1))

            Path { path in
                for (index, raw) in values.enumerated() {
                    let x = CGFloat(index) * step
                    let normalized = CGFloat((raw - minVal) / span)
                    let y = height - (normalized * (height - 4)) - 2
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(
                accentColor,
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            )
        }
    }
}

// MARK: - 4. Action Tile

/// Quick-action Command Center tile with optional disclosure indicator for
/// opening a detail popover (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletCommandCenterActionTile: View {
    public let title: String
    public let subtitle: String?
    public let systemImage: String
    public let accentColor: Color?
    public let showsDisclosure: Bool
    public let target: DropletCommandCenterTileRenderTarget
    public let isEditing: Bool
    public let action: @MainActor @Sendable () -> Void

    public init(
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        accentColor: Color? = nil,
        showsDisclosure: Bool = false,
        target: DropletCommandCenterTileRenderTarget = .tile(.wide),
        isEditing: Bool = false,
        action: @escaping @MainActor @Sendable () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.accentColor = accentColor
        self.showsDisclosure = showsDisclosure
        self.target = target
        self.isEditing = isEditing
        self.action = action
    }

    public var body: some View {
        switch target {
        case .islandCompact:
            Button {
                guard !isEditing else { return }
                action()
            } label: {
                HStack(spacing: CommandCenterTemplateMetrics.symbolGap) {
                    CommandCenterGlyphDisc(
                        systemImage: systemImage,
                        isActive: accentColor != nil,
                        accentColor: accentColor ?? AdaptiveColors.selectionBlueAuto,
                        diameter: CommandCenterTemplateMetrics.compactGlyphDisc
                    )
                    Text(verbatim: title)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .symbolVariant(.fill)

        case .tile(let size):
            Button {
                guard !isEditing else { return }
                action()
            } label: {
                tileContent(for: size)
            }
            .buttonStyle(CommandCenterTilePlatterButtonStyle(isEditing: isEditing))
            .symbolVariant(.fill)
        }
    }

    @ViewBuilder
    private func tileContent(for size: DropletCommandCenterTileSize) -> some View {
        let hasTint = accentColor != nil
        let resolvedAccent = accentColor ?? AdaptiveColors.selectionBlueAuto

        switch size {
        case .small:
            VStack(spacing: 4) {
                CommandCenterGlyphDisc(
                    systemImage: systemImage,
                    isActive: hasTint,
                    accentColor: resolvedAccent,
                    diameter: isEditing ? 24 : CommandCenterTemplateMetrics.glyphDisc
                )
                if isEditing {
                    Text(verbatim: title)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)

        case .tall:
            VStack(spacing: CommandCenterTemplateMetrics.glyphGap) {
                CommandCenterGlyphDisc(
                    systemImage: systemImage,
                    isActive: hasTint,
                    accentColor: resolvedAccent,
                    diameter: CommandCenterTemplateMetrics.compactGlyphDisc
                )
                Spacer(minLength: 4)
                Text(verbatim: title)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        default:
            HStack(spacing: CommandCenterTemplateMetrics.glyphGap) {
                CommandCenterGlyphDisc(
                    systemImage: systemImage,
                    isActive: hasTint,
                    accentColor: resolvedAccent
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                        .lineLimit(2)
                    if let subtitle, !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if showsDisclosure {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

// MARK: - 5. List Tile

/// One row item rendered inside ``DropletCommandCenterListTile`` (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletCommandCenterListItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let trailingText: String?
    public let systemImage: String?
    public let isSelected: Bool

    public init(
        id: String,
        title: String,
        trailingText: String? = nil,
        systemImage: String? = nil,
        isSelected: Bool = false
    ) {
        self.id = id
        self.title = title
        self.trailingText = trailingText
        self.systemImage = systemImage
        self.isSelected = isSelected
    }
}

/// Interactive list tile with a compact header and concentric `14pt` row hover
/// highlights matching Droppy's Command Center lists (1.35.0).
///
/// Available from DroppyKit 1.35.0.
public struct DropletCommandCenterListTile: View {
    public let title: String
    public let systemImage: String
    public let items: [DropletCommandCenterListItem]
    public let emptyText: String
    public let accentColor: Color
    public let isEditing: Bool
    public let onSelect: @MainActor @Sendable (String) -> Void
    public let onHeaderAction: (@MainActor @Sendable () -> Void)?
    public let headerActionSymbol: String?

    public init(
        title: String,
        systemImage: String,
        items: [DropletCommandCenterListItem],
        emptyText: String = "Nothing here yet",
        accentColor: Color = AdaptiveColors.selectionBlueAuto,
        isEditing: Bool = false,
        headerActionSymbol: String? = nil,
        onHeaderAction: (@MainActor @Sendable () -> Void)? = nil,
        onSelect: @escaping @MainActor @Sendable (String) -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.items = items
        self.emptyText = emptyText
        self.accentColor = accentColor
        self.isEditing = isEditing
        self.headerActionSymbol = headerActionSymbol
        self.onHeaderAction = onHeaderAction
        self.onSelect = onSelect
    }

    public var body: some View {
        CommandCenterPlatterSurface {
            VStack(alignment: .leading, spacing: CommandCenterTemplateMetrics.listHeaderGap) {
                HStack(spacing: CommandCenterTemplateMetrics.symbolGap) {
                    Image(systemName: DroppyFilledSymbol.name(systemImage))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(accentColor)
                        .frame(width: CommandCenterTemplateMetrics.symbolColumn, alignment: .center)
                    Text(verbatim: title)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let headerActionSymbol, let onHeaderAction {
                        Button {
                            guard !isEditing else { return }
                            onHeaderAction()
                        } label: {
                            Image(systemName: DroppyFilledSymbol.name(headerActionSymbol))
                        }
                        .buttonStyle(
                            DroppyWashCircleButtonStyle(
                                diameter: CommandCenterTemplateMetrics.listHeaderHeight,
                                tone: .neutral,
                                usesAdaptiveForegrounds: true
                            )
                        )
                    }
                }
                .frame(height: CommandCenterTemplateMetrics.listHeaderHeight)

                if items.isEmpty {
                    Text(verbatim: emptyText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    VStack(spacing: CommandCenterTemplateMetrics.listRowSpacing) {
                        ForEach(items) { item in
                            CommandCenterListRowButton(
                                item: item,
                                accentColor: accentColor,
                                isEditing: isEditing
                            ) {
                                onSelect(item.id)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .symbolVariant(.fill)
    }
}

private struct CommandCenterListRowButton: View {
    let item: DropletCommandCenterListItem
    let accentColor: Color
    let isEditing: Bool
    let action: @MainActor @Sendable () -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            guard !isEditing else { return }
            action()
        } label: {
            HStack(spacing: CommandCenterTemplateMetrics.symbolGap) {
                if let systemImage = item.systemImage {
                    Image(systemName: DroppyFilledSymbol.name(systemImage))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(item.isSelected ? accentColor : CommandCenterTemplatePalette.secondaryInk)
                        .frame(width: CommandCenterTemplateMetrics.symbolColumn, alignment: .center)
                }
                Text(verbatim: item.title)
                    .font(.system(size: 12, weight: item.isSelected ? .semibold : .medium).monospacedDigit())
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if let trailingText = item.trailingText, !trailingText.isEmpty {
                    Text(verbatim: trailingText)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(CommandCenterTemplatePalette.secondaryInk)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, CommandCenterTemplateMetrics.listRowInset)
            .frame(maxWidth: .infinity)
            .frame(height: CommandCenterTemplateMetrics.listRowHeight)
            .background(
                RoundedRectangle(
                    cornerRadius: CommandCenterTemplateMetrics.listRowCornerRadius,
                    style: .continuous
                )
                .fill(
                    item.isSelected
                        ? CommandCenterTemplatePalette.rowPressedFill
                        : (isHovered && !isEditing ? CommandCenterTemplatePalette.rowHoverFill : .clear)
                )
            )
            .padding(.horizontal, -CommandCenterTemplateMetrics.listRowInset)
            .contentShape(
                RoundedRectangle(
                    cornerRadius: CommandCenterTemplateMetrics.listRowCornerRadius,
                    style: .continuous
                )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
