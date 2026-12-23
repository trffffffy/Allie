import DroppyKit
import AppKit
import SwiftUI

/// The same single-model effort card as Droppy Code's composer.
struct ThunderstormAIEffortSliderCard: View {
    let model: ThunderstormAIModel
    @Binding var effort: ThunderstormAIReasoningEffort
    @Binding var fastMode: Bool
    let onTitleTap: () -> Void
    let onReset: () -> Void

    @State private var isTitleHovering = false

    private var efforts: [ThunderstormAIReasoningEffort] { model.reasoningEfforts }

    private var resolvedIndex: Int {
        if let index = efforts.firstIndex(of: effort) { return index }
        if let defaultEffort = model.defaultReasoningEffort,
           let index = efforts.firstIndex(of: defaultEffort) { return index }
        return efforts.firstIndex(of: .medium) ?? 0
    }

    private var isMaxEffort: Bool {
        efforts.count > 1 && resolvedIndex == efforts.count - 1
    }

    private var title: String {
        guard !efforts.isEmpty else { return String(localized: "Standard") }
        return efforts[resolvedIndex].title
    }

    private var isFast: Bool { model.supportsFastMode && fastMode }
    private var brand: ThunderstormAIEffortBrand { ThunderstormAIEffortBrand(providerID: model.ref.providerID) }

    private var titleStyle: AnyShapeStyle {
        switch (isMaxEffort, isFast) {
        case (true, true): return AnyShapeStyle(LinearGradient(colors: [brand.titleColor, ThunderstormAIEffortPalette.fast], startPoint: .leading, endPoint: .trailing))
        case (true, false): return brand.title
        case (false, true): return AnyShapeStyle(ThunderstormAIEffortPalette.fast)
        case (false, false): return AnyShapeStyle(ThunderstormAIEffortPalette.title)
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                HStack {
                    if model.supportsFastMode {
                        ThunderstormAIFastModeButton(isOn: $fastMode)
                    }
                    Spacer()
                    ThunderstormAIEffortRoundIconButton(symbol: "arrow.counterclockwise", help: String(localized: "Reset to default"), action: onReset)
                }
                VStack(spacing: 2) {
                    Button(action: onTitleTap) {
                        HStack(spacing: 4) {
                            Text(verbatim: title)
                                .font(.system(.title2, weight: .medium))
                                .contentTransition(.numericText())
                            Image(systemName: "chevron.right")
                                .font(.system(.callout, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .foregroundStyle(titleStyle)
                        .animation(.smooth(duration: 0.3), value: isMaxEffort)
                        .animation(.smooth(duration: 0.3), value: isFast)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isTitleHovering ? Color.primary.opacity(0.08) : Color.clear)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.15)) { isTitleHovering = hovering }
                    }
                    .help(String(localized: "Choose a model"))
                    .accessibilityLabel(Text("Choose a model, \(title)"))

                    HStack(spacing: 5) {
                        ThunderstormAIModelIcon(model: model, size: 12)
                        Text(verbatim: model.shortName)
                            .font(.system(.body))
                            .foregroundStyle(Color.primary.opacity(0.7))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .minimumScaleFactor(0.85)
                    }
                }
                .padding(.horizontal, 44)
            }

            if efforts.isEmpty {
                Text("This model has one reasoning level.")
                    .font(.system(.callout))
                    .foregroundStyle(.secondary)
                    .frame(height: ThunderstormAIEffortSlider.thumbSize)
            } else {
                ThunderstormAIEffortSlider(
                    count: efforts.count,
                    index: Binding(
                        get: { resolvedIndex },
                        set: { index in
                            withAnimation(.snappy(duration: 0.2)) { effort = efforts[index] }
                        }
                    ),
                    fastMode: isFast,
                    brand: brand,
                    accessibilityTitle: title
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 16)
    }
}

private struct ThunderstormAIFastModeButton: View {
    @Binding var isOn: Bool
    @State private var isHovering = false

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { isOn.toggle() }
        } label: {
            Image(systemName: isOn ? "bolt.fill" : "bolt")
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(isOn ? Color.yellow : Color.secondary)
                .symbolEffect(.bounce, value: isOn)
                .frame(width: 30, height: 30)
                .background {
                    Circle().fill(isOn ? Color.yellow.opacity(0.18) : Color.primary.opacity(isHovering ? 0.1 : 0.06))
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(isOn ? "Fast mode is on" : "Fast mode")
        .accessibilityLabel(Text("Fast mode"))
        .accessibilityValue(Text(isOn ? "On" : "Off"))
    }
}

private struct ThunderstormAIEffortRoundIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(.body, weight: .medium))
                .foregroundStyle(Color.secondary)
                .frame(width: 30, height: 30)
                .background { Circle().fill(isHovering ? Color.primary.opacity(0.1) : Color.clear) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { isHovering = hovering }
        }
        .help(help)
        .accessibilityLabel(Text(help))
    }
}

/// A thick capsule track with a dot per level, filled up to a large glass knob that snaps to each level.
private struct ThunderstormAIEffortSlider: View {
    static let trackHeight: CGFloat = 34
    static let thumbSize: CGFloat = 42

    let count: Int
    @Binding var index: Int
    /// Fast mode on, for a model that has it. Colours the fill gold with
    /// speed streaks; at maximum effort it fuses with the brand's particles.
    var fastMode = false
    /// The colours maximum effort wears: the provider's brand.
    var brand: ThunderstormAIEffortBrand = .purple
    let accessibilityTitle: String

    @State private var dragX: CGFloat?
    @AppStorage("performanceMode") private var performanceMode = false

    private var look: ThunderstormAIEffortTrackLook {
        let isMax = count > 1 && index == count - 1
        let kind: ThunderstormAIEffortTrackLook.Kind = switch (isMax, fastMode) {
        case (true, true): .fusion
        case (true, false): .supercharged
        case (false, true): .fast
        case (false, false): .plain
        }
        return ThunderstormAIEffortTrackLook(kind: kind, brand: brand)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            // The lens is wider than the track: stop centres sit a lens radius in
            // from each end so the whole knob stays visible at the extremes and
            // the fill ends flush with its far edge.
            let inset = Self.thumbSize / 2
            let midY = proxy.size.height / 2
            let step = count > 1 ? (width - inset * 2) / CGFloat(count - 1) : 0
            let restingX = inset + CGFloat(index) * step
            let x = min(max(dragX ?? restingX, inset), width - inset)
            let look = look

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.1))
                    .frame(width: width, height: Self.trackHeight)
                Capsule(style: .continuous)
                    .fill(look.fill)
                    .frame(width: x + inset, height: Self.trackHeight)
                    .overlay(alignment: .leading) {
                        if !performanceMode && look.kind != .plain {
                            ThunderstormAIEffortTrackEffect(look: look)
                                .frame(width: x + inset, height: Self.trackHeight)
                                .clipShape(Capsule(style: .continuous))
                                .transition(.opacity)
                                .id(look.effectIdentity)
                        }
                    }
                ForEach(0..<count, id: \.self) { stop in
                    let stopX = inset + CGFloat(stop) * step
                    Circle()
                        .fill(stopX <= x ? look.stopColor : Color.primary.opacity(0.32))
                        .frame(width: 5, height: 5)
                        .position(x: stopX, y: midY)
                }
                // The knob is a Liquid Glass lens: it refracts the fill's edge, the stops and
                // the particles as it slides over them, lit white just enough to read as the
                // knob on the dark track. The charged fills keep their glow under it: a blurred
                // disc beneath the lens rather than a shadow on it, because a shadow that
                // changes colour and radius on glass makes the lens flash as the look changes.
                ZStack {
                    if !performanceMode {
                        Circle()
                            .fill(look.glow)
                            .blur(radius: look.kind == .plain ? 4 : 8)
                            .offset(y: 1)
                    }
                    if !performanceMode, #available(macOS 26.0, *) {
                        Circle()
                            .fill(.clear)
                            .glassEffect(.regular.tint(Color.white.opacity(look.isLightFill ? 0.55 : 0.32)).interactive(), in: Circle())
                            // On a white fill the lens needs an edge to read against it.
                            .overlay {
                                Circle().strokeBorder(Color.black.opacity(look.isLightFill ? 0.14 : 0), lineWidth: 1)
                            }
                    } else {
                        Circle()
                            .fill(Color(nsColor: .controlColor))
                            .overlay {
                                Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
                            }
                    }
                }
                .frame(width: Self.thumbSize, height: Self.thumbSize)
                .scaleEffect(dragX == nil ? 1 : 1.06)
                .position(x: x, y: midY)
            }
            .frame(width: width, height: proxy.size.height, alignment: .leading)
            .animation(.smooth(duration: 0.3), value: look)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragX == nil {
                            withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) { dragX = value.location.x }
                        } else {
                            dragX = value.location.x
                        }
                        let nearest = nearestStop(to: value.location.x, inset: inset, step: step)
                        if nearest != index {
                            index = nearest
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                        }
                    }
                    .onEnded { _ in
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) { dragX = nil }
                    }
            )
        }
        .frame(height: Self.thumbSize)
        .accessibilityElement()
        .accessibilityLabel(Text("Reasoning effort"))
        .accessibilityValue(Text(verbatim: accessibilityTitle))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: index = min(count - 1, index + 1)
            case .decrement: index = max(0, index - 1)
            @unknown default: break
            }
        }
    }

    private func nearestStop(to x: CGFloat, inset: CGFloat, step: CGFloat) -> Int {
        guard count > 1, step > 0 else { return 0 }
        return min(count - 1, max(0, Int(((x - inset) / step).rounded())))
    }
}

private enum ThunderstormAIEffortPalette {
    static var title: Color { .accentColor }
    static let supercharged = Color(red: 0.74, green: 0.55, blue: 1.0)
    static let superchargedFill = Color(red: 0.55, green: 0.34, blue: 0.97)
    static let fast = Color(red: 1.0, green: 0.84, blue: 0.36)
    static let fastFill = Color(red: 0.93, green: 0.66, blue: 0.13)
}

/// Maximum effort wears the provider's own brand, just as in Droppy Code.
private enum ThunderstormAIEffortBrand: Hashable {
    case claude
    case gemini
    case silver
    case purple

    init(providerID: String) {
        let provider = providerID.lowercased()
        if provider.contains("claude") || provider == "anthropic" {
            self = .claude
        } else if provider.contains("gemini") || provider == "google" {
            self = .gemini
        } else if provider.contains("codex") || provider == "openai" {
            self = .silver
        } else {
            self = .purple
        }
    }

    var titleColor: Color {
        switch self {
        case .claude: Color(red: 0.93, green: 0.58, blue: 0.44)
        case .gemini: Color(red: 0.61, green: 0.45, blue: 0.80)
        case .silver: .primary
        case .purple: ThunderstormAIEffortPalette.supercharged
        }
    }

    var title: AnyShapeStyle {
        switch self {
        case .gemini: AnyShapeStyle(LinearGradient(colors: Self.geminiColors, startPoint: .leading, endPoint: .trailing))
        default: AnyShapeStyle(titleColor)
        }
    }

    var fill: AnyShapeStyle {
        switch self {
        case .claude: AnyShapeStyle(Color(red: 0.80, green: 0.42, blue: 0.28))
        case .gemini: AnyShapeStyle(LinearGradient(colors: Self.geminiColors, startPoint: .leading, endPoint: .trailing))
        case .silver: AnyShapeStyle(LinearGradient(
            colors: [Color.white, Color(red: 0.88, green: 0.88, blue: 0.91)],
            startPoint: .leading, endPoint: .trailing
        ))
        case .purple: AnyShapeStyle(ThunderstormAIEffortPalette.superchargedFill)
        }
    }

    var fillColor: Color {
        switch self {
        case .claude: Color(red: 0.80, green: 0.42, blue: 0.28)
        case .gemini: Color(red: 0.56, green: 0.45, blue: 0.80)
        case .silver: Color(red: 0.92, green: 0.92, blue: 0.94)
        case .purple: ThunderstormAIEffortPalette.superchargedFill
        }
    }

    var spark: Color { self == .silver ? .black : .white }
    var isLight: Bool { self == .silver }
    var glow: Color { self == .silver ? .black.opacity(0.35) : fillColor.opacity(0.6) }

    static let geminiColors = [
        Color(red: 0.26, green: 0.52, blue: 0.96),
        Color(red: 0.61, green: 0.45, blue: 0.80),
        Color(red: 0.85, green: 0.40, blue: 0.44),
    ]
}

/// The single-model fill and effects follow the same four looks as Droppy Code.
private struct ThunderstormAIEffortTrackLook: Hashable {
    enum Kind: Hashable {
        case plain
        case supercharged
        case fast
        case fusion
    }

    var kind: Kind
    var brand: ThunderstormAIEffortBrand

    var fill: AnyShapeStyle {
        switch kind {
        case .plain: return AnyShapeStyle(Color.accentColor)
        case .supercharged: return brand.fill
        case .fast: return AnyShapeStyle(ThunderstormAIEffortPalette.fastFill)
        case .fusion: return AnyShapeStyle(LinearGradient(
            colors: [brand.fillColor, brand.fillColor, ThunderstormAIEffortPalette.fastFill],
            startPoint: .leading, endPoint: .trailing
        ))
        }
    }

    var glow: Color {
        switch kind {
        case .plain: return .black.opacity(0.28)
        case .supercharged: return brand.glow
        case .fast: return ThunderstormAIEffortPalette.fastFill.opacity(0.7)
        case .fusion: return ThunderstormAIEffortPalette.fast.opacity(0.75)
        }
    }

    var isLightFill: Bool { kind == .supercharged && brand.isLight }
    var stopColor: Color { isLightFill ? .black.opacity(0.35) : .white.opacity(0.6) }
    var spark: Color { kind == .supercharged || kind == .fusion ? brand.spark : .white }
    var effectIdentity: Self { self }
}

/// The track's animation, one small Canvas drawn only while the slider needs it.
///
/// Maximum effort: particles drifting through the fill toward the knob, each with its own height,
/// size, speed and shimmer, fading at the ends. Fast mode: speed streaks zipping toward the knob
/// and a lightning bolt flashing now and then. Both together layer the two, over a fill that runs
/// from purple into gold, with a glossy sheen sweeping across. 30fps, 60 when streaks move.
///
/// Each particle's and streak's traits are fixed by its index, so they are worked out once
/// per fill width (`Traits`) and every frame is arithmetic and fills; six `sin` per element
/// per frame was most of what a frame cost.
private struct ThunderstormAIEffortTrackEffect: View {
    let look: ThunderstormAIEffortTrackLook
    @AppStorage("performanceMode") private var performanceMode = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var startedAt = Date.now
    @State private var traits = TraitCache()

    var body: some View {
        if performanceMode {
            EmptyView()
        } else {
            let kind = look.kind
            let spark = look.spark
            let paused = reduceMotion || scenePhase != .active
            TimelineView(.animation(minimumInterval: 1.0 / (kind == .supercharged ? 30 : 60), paused: paused)) { timeline in
                let time = timeline.date.timeIntervalSince(startedAt)
                Canvas { context, size in
                    guard size.width > 8 else { return }
                    let traits = traits.traits(width: Double(size.width))
                    if kind == .supercharged || kind == .fusion {
                        Self.drawParticles(context, size: size, time: time, color: spark, particles: traits.particles)
                    }
                    if kind == .fast || kind == .fusion {
                        Self.drawStreaks(context, size: size, time: time, streaks: traits.streaks)
                        Self.drawBolts(context, size: size, time: time)
                    }
                    if kind == .fusion {
                        Self.drawSheen(context, size: size, time: time, color: spark)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    struct Particle: Equatable {
        var height: Double
        var speed: Double
        var radius: Double
        /// Where along the span the particle starts, 0..<1.
        var start: Double
        var brightness: Double
        var shimmerRate: Double
    }

    struct Streak: Equatable {
        var length: Double
        var speed: Double
        var thickness: Double
        var start: Double
        var height: Double
        var brightness: Double
    }

    struct Traits: Equatable {
        var particles: [Particle]
        var streaks: [Streak]

        /// The traits for a fill of this width: as many particles as one per five points and
        /// streaks as one per fourteen, each element's traits the same at every width.
        static func build(width: Double) -> Traits {
            let particles = (0..<max(10, Int(width / 5))).map { index -> Particle in
                let seed = Double(index)
                return Particle(
                    height: random(seed, 1), speed: 12 + 28 * random(seed, 2), radius: 0.7 + 1.1 * random(seed, 3),
                    start: random(seed, 4), brightness: 0.22 + 0.5 * random(seed, 5), shimmerRate: 2 + 3 * random(seed, 6)
                )
            }
            let streaks = (0..<max(5, Int(width / 14))).map { index -> Streak in
                let seed = Double(index) + 100
                return Streak(
                    length: 10 + 20 * random(seed, 1), speed: 110 + 190 * random(seed, 2), thickness: 1.1 + 1.1 * random(seed, 3),
                    start: random(seed, 4), height: 0.2 + 0.6 * random(seed, 5), brightness: 0.35 + 0.55 * random(seed, 6)
                )
            }
            return Traits(particles: particles, streaks: streaks)
        }
    }

    /// The traits of the width last drawn. A reference the canvas closure updates in
    /// place: the width changes only while the knob is dragged, and a frame at the same
    /// width reuses what the last one built.
    final class TraitCache {
        private var width = -1.0
        private var built = Traits(particles: [], streaks: [])

        func traits(width: Double) -> Traits {
            if width != self.width {
                self.width = width
                built = Traits.build(width: width)
            }
            return built
        }
    }

    private static func drawParticles(_ context: GraphicsContext, size: CGSize, time: TimeInterval, color: Color, particles: [Particle]) {
        let span = Double(size.width) + 8
        for (index, particle) in particles.enumerated() {
            let x = (particle.start * span + time * particle.speed).truncatingRemainder(dividingBy: span) - 4
            let y = Double(size.height) * (0.16 + 0.68 * particle.height)
            let shimmer = 0.6 + 0.4 * sin(time * particle.shimmerRate + Double(index))
            let opacity = particle.brightness * shimmer * edgeFade(x, width: Double(size.width))
            guard opacity > 0.01 else { continue }
            let radius = particle.radius
            context.fill(
                Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                with: .color(color.opacity(opacity))
            )
        }
    }

    /// Thin streaks racing toward the knob, bright at the head and fading down the tail.
    private static func drawStreaks(_ context: GraphicsContext, size: CGSize, time: TimeInterval, streaks: [Streak]) {
        let width = Double(size.width)
        for streak in streaks {
            let length = streak.length
            let thickness = streak.thickness
            let span = width + length + 12
            let x = (streak.start * span + time * streak.speed).truncatingRemainder(dividingBy: span) - length - 6
            let y = Double(size.height) * streak.height
            let brightness = streak.brightness * edgeFade(x + length, width: width)
            guard brightness > 0.02 else { continue }
            let rect = CGRect(x: x, y: y - thickness / 2, width: length, height: thickness)
            context.fill(
                Path(roundedRect: rect, cornerRadius: thickness / 2),
                with: .linearGradient(
                    Gradient(colors: [.white.opacity(0), .white.opacity(brightness)]),
                    startPoint: CGPoint(x: rect.minX, y: rect.midY),
                    endPoint: CGPoint(x: rect.maxX, y: rect.midY)
                )
            )
        }
    }

    /// Two lightning bolts on their own beats: each flashes for a quarter second every second
    /// or two, somewhere new along the fill, as a glowing zigzag.
    private static func drawBolts(_ context: GraphicsContext, size: CGSize, time: TimeInterval) {
        let width = Double(size.width)
        let height = Double(size.height)
        for slot in 0..<2 {
            let seed = Double(slot) + 200
            let period = 1.4 + 0.9 * random(seed, 1)
            let offset = random(seed, 2) * period
            let cycle = ((time + offset) / period).rounded(.down)
            let phase = (time + offset) - cycle * period
            let flash = 0.26
            guard phase < flash else { continue }
            let intensity = sin(phase / flash * .pi)
            let cycleSeed = seed + cycle * 7.31
            let x = 12 + (width - 24) * random(cycleSeed, 3)
            guard x > 6, x < width - 6 else { continue }
            let lean = 3.0 + 3.0 * random(cycleSeed, 4)
            var bolt = Path()
            bolt.move(to: CGPoint(x: x + lean, y: 3))
            bolt.addLine(to: CGPoint(x: x - lean * 0.4, y: height * 0.42))
            bolt.addLine(to: CGPoint(x: x + lean * 0.5, y: height * 0.5))
            bolt.addLine(to: CGPoint(x: x - lean, y: height - 3))
            var glow = context
            glow.addFilter(.blur(radius: 3))
            glow.stroke(bolt, with: .color(ThunderstormAIEffortPalette.fast.opacity(0.9 * intensity)), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            context.stroke(bolt, with: .color(.white.opacity(intensity)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }

    /// A slanted band of light sweeping the whole fill every few seconds.
    private static func drawSheen(_ context: GraphicsContext, size: CGSize, time: TimeInterval, color: Color) {
        let width = Double(size.width)
        let height = Double(size.height)
        let band = 46.0
        let period = 2.8
        let progress = (time / period).truncatingRemainder(dividingBy: 1)
        let x = -band + (width + band * 2) * progress
        var path = Path()
        path.move(to: CGPoint(x: x + 10, y: 0))
        path.addLine(to: CGPoint(x: x + band + 10, y: 0))
        path.addLine(to: CGPoint(x: x + band, y: height))
        path.addLine(to: CGPoint(x: x, y: height))
        path.closeSubpath()
        context.fill(
            path,
            with: .linearGradient(
                Gradient(colors: [color.opacity(0), color.opacity(0.22), color.opacity(0)]),
                startPoint: CGPoint(x: x, y: 0),
                endPoint: CGPoint(x: x + band + 10, y: 0)
            )
        )
    }

    /// Fades a point out over the last 14 points at either end of the fill.
    private static func edgeFade(_ x: Double, width: Double) -> Double {
        min(1, max(0, x / 14), max(0, (width - x) / 14))
    }

    /// A stable pseudo-random value in 0..<1 for an element and one of its traits.
    nonisolated static func random(_ index: Double, _ trait: Double) -> Double {
        let value = sin(index * 12.9898 + trait * 78.233) * 43758.5453
        return value - value.rounded(.down)
    }
}
