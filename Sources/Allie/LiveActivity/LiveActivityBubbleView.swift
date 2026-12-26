import SwiftUI

/// Detached minimal Live Activity bubble shown beside the closed notch/island when multiple
/// activities run simultaneously, paired with a liquid metaball bridge on either side.
struct LiveActivityMinimalBubbleView: View {
    let activity: NotchLiveActivity
    let baseSize: CGFloat
    var side: LiveActivityBubbleSide = .trailing
    let onFocus: () -> Void
    let onMotionChanged: (_ extraWidth: CGFloat, _ shiftX: CGFloat, _ scale: CGFloat) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragShiftX: CGFloat = 0
    @State private var extraWidth: CGFloat = 0
    @State private var pressScale: CGFloat = 1.0
    @State private var isDragging = false
    @State private var hoverTask: Task<Void, Never>?

    private var settings: LiveActivitySettings { AppSettings.shared.liveActivitySettings }
    /// Sign pointing from the bubble toward the main capsule: trailing drags left (-1), leading drags right (+1).
    private var towardIslandSign: CGFloat { side == .trailing ? -1 : 1 }

    var body: some View {
        let width = max(baseSize, baseSize + extraWidth)
        let cornerRadius = min(width, baseSize) * 0.5

        ZStack {
            Capsule(style: .continuous)
                .fill(.black)

            Capsule(style: .continuous)
                .strokeBorder(activity.tint.opacity(0.42), lineWidth: 1.4)

            if let progress = activity.progress {
                Circle()
                    .trim(from: 0, to: min(1, max(0, progress)))
                    .stroke(activity.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(4)
            }

            Image(systemName: activity.symbol)
                .font(.system(size: max(11, baseSize * 0.42), weight: .semibold))
                .foregroundStyle(activity.tint)
                .symbolEffect(.pulse.byLayer, options: .repeating,
                              isActive: !reduceMotion && activity.progress != nil)
        }
        .frame(width: width, height: baseSize)
        .scaleEffect(pressScale, anchor: .center)
        .offset(x: dragShiftX)
        .shadow(color: .black.opacity(0.24), radius: 8, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .onHover { hovering in
            hoverTask?.cancel()
            guard hovering, !isDragging, settings.hoverExpands else { return }
            hoverTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 180_000_000)
                guard !Task.isCancelled, !isDragging else { return }
                onFocus()
            }
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    isDragging = true
                    hoverTask?.cancel()
                    hoverTask = nil

                    let tx = value.translation.width
                    let toward = tx * towardIslandSign
                    if settings.swipeStretch {
                        let maxShift = CGFloat(settings.clampedSwipeShift)
                        let clampedToward = max(-maxShift * 0.5, min(maxShift, toward * 0.45))
                        let shift = clampedToward * towardIslandSign
                        let stretch = min(14, abs(tx) * 0.22)
                        dragShiftX = shift
                        extraWidth = stretch
                        pressScale = toward > 6 ? 1.06 : 0.96
                        onMotionChanged(stretch, shift, pressScale)
                    } else {
                        pressScale = 0.94
                        onMotionChanged(0, 0, pressScale)
                    }
                }
                .onEnded { value in
                    isDragging = false
                    hoverTask?.cancel()
                    hoverTask = nil
                    let toward = value.translation.width * towardIslandSign
                    let isTap = hypot(value.translation.width, value.translation.height) <= 8
                    let merged = toward >= CGFloat(max(10, settings.clampedSwipeShift * 0.7))

                    if reduceMotion {
                        dragShiftX = 0
                        extraWidth = 0
                        pressScale = 1.0
                    } else {
                        withAnimation(Motion.compact) {
                            dragShiftX = 0
                            extraWidth = 0
                            pressScale = 1.0
                        }
                    }
                    onMotionChanged(0, 0, 1.0)

                    if merged || (isTap && settings.clickExpands) {
                        onFocus()
                    }
                }
        )
        .onDisappear {
            isDragging = false
            hoverTask?.cancel()
            onMotionChanged(0, 0, 1.0)
        }
        .accessibilityLabel(activity.title)
        .accessibilityHint("Click to show in the main island")
        .help(activity.subtitle.isEmpty ? activity.title : "\(activity.title) — \(activity.subtitle)")
    }
}

/// Liquid metaball bridge rendered behind the closed notch/island when a detached minimal bubble
/// is pulled close to the main capsule on either the leading (left) or trailing (right) side.
struct LiveActivityMetaballBridge: View {
    let mainSize: CGSize
    let mainShape: NotchShape
    let circleSize: CGFloat
    let extraWidth: CGFloat
    let shiftX: CGFloat
    let spacing: CGFloat
    var side: LiveActivityBubbleSide = .trailing

    var body: some View {
        let bleed: CGFloat = 24
        let totalW = mainSize.width + circleSize + spacing + bleed * 2
        let mainOriginX: CGFloat = side == .trailing ? bleed : (bleed + circleSize + spacing)
        let mainRect = CGRect(x: mainOriginX, y: bleed, width: mainSize.width, height: mainSize.height)
        let bubbleW = circleSize + extraWidth
        let bubbleH = circleSize
        let bubbleCenterX: CGFloat = side == .trailing
            ? (mainRect.maxX + spacing + circleSize * 0.5 + shiftX)
            : (mainRect.minX - spacing - circleSize * 0.5 + shiftX)
        let bubbleCenterY = bleed + mainSize.height * 0.5
        let bubbleRect = CGRect(
            x: bubbleCenterX - bubbleW * 0.5,
            y: bubbleCenterY - bubbleH * 0.5,
            width: bubbleW,
            height: bubbleH
        )
        let gap: CGFloat = side == .trailing
            ? (bubbleRect.minX - mainRect.maxX)
            : (mainRect.minX - bubbleRect.maxX)
        let mergeRange: CGFloat = 10.0
        let proximity = max(0, min(1, (mergeRange - gap) / mergeRange))

        if proximity > 0 {
            let blurRadius = 10.0 * pow(proximity, 0.45)
            Canvas { context, _ in
                context.addFilter(.alphaThreshold(min: 0.5, color: .black))
                context.addFilter(.blur(radius: blurRadius))
                context.drawLayer { layer in
                    layer.fill(mainShape.path(in: mainRect), with: .color(.black))
                    layer.fill(
                        Capsule(style: .continuous).path(in: bubbleRect),
                        with: .color(.black)
                    )
                }
            }
            .frame(width: totalW, height: max(mainSize.height, circleSize) + bleed * 2)
            .offset(x: side == .trailing ? -bleed : -(bleed + circleSize + spacing), y: -bleed)
            .allowsHitTesting(false)
        }
    }
}

/// Compact main-island view for generic `LiveActivityCenter` activities (e.g. File Converter).
struct LiveActivityCompact: View {
    @Environment(\.notchGeometry) var geometry
    let activity: NotchLiveActivity

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: activity.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(activity.tint)
                .frame(width: 18)

            Spacer(minLength: 4)

            if let progress = activity.progress {
                Text("\(Int((min(max(progress, 0), 1) * 100).rounded()))%")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(activity.tint)
            } else if !activity.subtitle.isEmpty {
                Text(activity.subtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, geometry.compactInset + 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
