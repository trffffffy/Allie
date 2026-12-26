import SwiftUI

/// Detached minimal Live Activity bubble shown beside the closed notch/island when multiple
/// activities run simultaneously, paired with DynamicNotch's liquid metaball bridge.
struct LiveActivityMinimalBubbleView: View {
    let activity: NotchLiveActivity
    let baseSize: CGFloat
    let onFocus: () -> Void
    let onMotionChanged: (_ extraWidth: CGFloat, _ shiftX: CGFloat, _ scale: CGFloat) -> Void

    @State private var dragShiftX: CGFloat = 0
    @State private var extraWidth: CGFloat = 0
    @State private var pressScale: CGFloat = 1.0
    @State private var holdTask: Task<Void, Never>?
    @State private var hoverTask: Task<Void, Never>?

    private var settings: LiveActivitySettings { AppSettings.shared.liveActivitySettings }

    var body: some View {
        let width = max(baseSize, baseSize + extraWidth)
        let cornerRadius = min(width, baseSize) * 0.5

        ZStack {
            Capsule(style: .continuous)
                .fill(.black)

            Capsule(style: .continuous)
                .strokeBorder(activity.tint.opacity(0.45), lineWidth: 1.5)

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
                .symbolEffect(.pulse.byLayer, options: .repeating, isActive: activity.progress != nil)
        }
        .frame(width: width, height: baseSize)
        .scaleEffect(pressScale, anchor: .center)
        .offset(x: dragShiftX)
        .shadow(color: .black.opacity(0.24), radius: 8, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .onHover { hovering in
            hoverTask?.cancel()
            guard hovering, settings.hoverExpands else { return }
            hoverTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 180_000_000)
                guard !Task.isCancelled else { return }
                onFocus()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if holdTask == nil && settings.holdExpands {
                        let holdNs = UInt64(settings.clampedHoldDuration * 1_000_000_000)
                        holdTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: holdNs)
                            guard !Task.isCancelled else { return }
                            onFocus()
                        }
                    }

                    let tx = value.translation.width
                    if settings.swipeStretch {
                        let maxShift = CGFloat(settings.clampedSwipeShift)
                        // Negative translation pulls the bubble toward the main capsule.
                        let clampedShift = max(-maxShift, min(maxShift * 0.5, tx * 0.45))
                        let stretch = min(14, abs(tx) * 0.22)
                        dragShiftX = clampedShift
                        extraWidth = stretch
                        pressScale = tx < -6 ? 1.06 : 0.96
                        onMotionChanged(stretch, clampedShift, pressScale)
                    } else {
                        pressScale = 0.94
                        onMotionChanged(0, 0, pressScale)
                    }
                }
                .onEnded { value in
                    holdTask?.cancel()
                    holdTask = nil
                    let tx = value.translation.width
                    let isTap = hypot(value.translation.width, value.translation.height) <= 8
                    let mergedLeft = tx <= -CGFloat(max(10, settings.clampedSwipeShift * 0.7))

                    withAnimation(Motion.compact) {
                        dragShiftX = 0
                        extraWidth = 0
                        pressScale = 1.0
                    }
                    onMotionChanged(0, 0, 1.0)

                    if mergedLeft || (isTap && settings.clickExpands) {
                        onFocus()
                    }
                }
        )
        .onDisappear {
            holdTask?.cancel()
            hoverTask?.cancel()
            onMotionChanged(0, 0, 1.0)
        }
        .help(activity.subtitle.isEmpty ? activity.title : "\(activity.title) — \(activity.subtitle)")
    }
}

/// Liquid metaball bridge rendered behind the closed notch/island when a detached minimal bubble
/// is pulled close to the main capsule (ported from DynamicNotch's `metaballBridgeView`).
struct LiveActivityMetaballBridge: View {
    let mainSize: CGSize
    let mainShape: NotchShape
    let circleSize: CGFloat
    let extraWidth: CGFloat
    let shiftX: CGFloat
    let spacing: CGFloat

    var body: some View {
        let bleed: CGFloat = 24
        let mainRect = CGRect(x: bleed, y: bleed, width: mainSize.width, height: mainSize.height)
        let bubbleW = circleSize + extraWidth
        let bubbleH = circleSize
        let bubbleCenterX = bleed + mainSize.width + circleSize + spacing + shiftX - (bubbleW * 0.5)
        let bubbleCenterY = bleed + mainSize.height * 0.5
        let bubbleRect = CGRect(
            x: bubbleCenterX - bubbleW * 0.5,
            y: bubbleCenterY - bubbleH * 0.5,
            width: bubbleW,
            height: bubbleH
        )
        let gap = bubbleRect.minX - mainRect.maxX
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
            .frame(width: mainSize.width + circleSize + spacing + bleed * 2,
                   height: max(mainSize.height, circleSize) + bleed * 2)
            .offset(x: -bleed, y: -bleed)
            .allowsHitTesting(false)
        }
    }
}
