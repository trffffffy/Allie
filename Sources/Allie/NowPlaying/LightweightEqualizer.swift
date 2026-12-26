import AppKit
import SwiftUI

/// A lightweight six-bar Now Playing equalizer drawn entirely with Core Animation layers, so the
/// compositor animates it without redrawing SwiftUI at 30–60fps. Bars morph into dots when paused.
struct LightweightNowPlayingEqualizerView: NSViewRepresentable {
    let isPlaying: Bool
    let colors: [NSColor]
    var barHeight: CGFloat = 16
    var barWidth: CGFloat = 2
    var cornerRadius: CGFloat? = nil

    init(isPlaying: Bool, colors: [NSColor], barHeight: CGFloat = 16, barWidth: CGFloat = 2,
         cornerRadius: CGFloat? = nil) {
        self.isPlaying = isPlaying
        self.colors = colors
        self.barHeight = barHeight
        self.barWidth = barWidth
        self.cornerRadius = cornerRadius
    }

    init(isPlaying: Bool, color: NSColor, barHeight: CGFloat = 16, barWidth: CGFloat = 2,
         cornerRadius: CGFloat? = nil) {
        self.init(isPlaying: isPlaying, colors: [color], barHeight: barHeight,
                  barWidth: barWidth, cornerRadius: cornerRadius)
    }

    static var intrinsicWidth: (CGFloat, CGFloat) -> CGFloat = { width, _ in
        CGFloat(6) * width + CGFloat(5) * 1.8
    }

    func makeNSView(context: Context) -> LightweightEqualizerNSView {
        let view = LightweightEqualizerNSView()
        view.setBarHeight(barHeight)
        view.setBarWidth(barWidth)
        view.setCornerRadius(cornerRadius)
        view.setColors(colors)
        view.setPlaying(isPlaying)
        return view
    }

    func updateNSView(_ nsView: LightweightEqualizerNSView, context: Context) {
        nsView.setBarHeight(barHeight)
        nsView.setBarWidth(barWidth)
        nsView.setCornerRadius(cornerRadius)
        nsView.setColors(colors)
        nsView.setPlaying(isPlaying)
    }

    static func dismantleNSView(_ nsView: LightweightEqualizerNSView, coordinator: ()) {
        nsView.stop()
    }
}

final class LightweightEqualizerNSView: NSView {
    private enum Metrics {
        static let barCount = 6
        static let barSpacing: CGFloat = 1.8
        static let defaultHeight: CGFloat = 16
        static let defaultBarWidth: CGFloat = 2
        static let minimumScale: CGFloat = 0.32
        static let baseDuration: TimeInterval = 0.32
        static let transitionDuration: TimeInterval = 0.2
    }

    private let gradientLayer = CAGradientLayer()
    private let maskContainerLayer = CALayer()
    private var barLayers: [CALayer] = []
    private var isAnimating = false
    private var isPlaying = false
    private var barColors: [NSColor] = [.white]
    private var barHeight: CGFloat = Metrics.defaultHeight
    private var barWidth: CGFloat = Metrics.defaultBarWidth
    private var customCornerRadius: CGFloat?
    private var windowObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var isScreenAsleep = false

    override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(Metrics.barCount) * barWidth + CGFloat(Metrics.barCount - 1) * Metrics.barSpacing,
               height: barHeight)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    deinit {
        removeWindowObservers()
        removeWorkspaceObservers()
        stop()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        maskContainerLayer.frame = bounds
        CATransaction.commit()
        layoutBars()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureWindowObservers()
        syncAnimationState()
    }

    func setPlaying(_ playing: Bool) {
        guard isPlaying != playing else { return }
        isPlaying = playing
        syncAnimationState()
    }

    func setColor(_ color: NSColor) { setColors([color]) }

    func setColors(_ colors: [NSColor]) {
        guard barColors.count != colors.count
            || zip(barColors, colors).contains(where: { !$0.0.isEqual($0.1) }) else { return }
        barColors = colors
        let cgColors: [CGColor]
        if colors.isEmpty {
            cgColors = [NSColor.white.cgColor, NSColor.white.cgColor]
        } else if colors.count == 1 {
            cgColors = [colors[0].cgColor, colors[0].cgColor]
        } else {
            cgColors = colors.map(\.cgColor)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.colors = cgColors
        CATransaction.commit()
    }

    func setBarHeight(_ height: CGFloat) {
        let resolved = max(height, barWidth)
        guard abs(barHeight - resolved) > 0.001 else { return }
        barHeight = resolved
        invalidateIntrinsicContentSize()
        layoutBars()
        if isAnimating {
            restartWaveAnimations()
        } else if !isPlaying {
            resetBars()
        }
    }

    func setCornerRadius(_ radius: CGFloat?) {
        guard customCornerRadius != radius else { return }
        customCornerRadius = radius
        updateBarCornerRadius()
    }

    func setBarWidth(_ width: CGFloat) {
        let resolved = max(width, 1)
        guard abs(barWidth - resolved) > 0.001 else { return }
        barWidth = resolved
        updateBarCornerRadius()
        invalidateIntrinsicContentSize()
        layoutBars()
        if isAnimating {
            restartWaveAnimations()
        } else if !isPlaying {
            resetBars()
        }
    }

    private func updateBarCornerRadius() {
        if isPlaying {
            let radius = customCornerRadius ?? (barWidth / 2)
            barLayers.forEach {
                $0.cornerRadius = radius
                $0.cornerCurve = .continuous
            }
        } else {
            let radius = barWidth / 2
            barLayers.forEach {
                $0.cornerRadius = radius
                $0.cornerCurve = .circular
            }
        }
    }

    func stop(animated: Bool = false) {
        guard isAnimating || isPlaying else {
            resetBars(animated: animated)
            return
        }
        isAnimating = false
        resetBars(animated: animated)
    }
}

private extension LightweightEqualizerNSView {
    struct BarWaveProfile {
        let durationMultiplier: Double
        let values: [CGFloat]

        var keyTimes: [NSNumber] {
            let count = values.count
            guard count > 1 else { return [0.0, 1.0] }
            return (0..<count).map { NSNumber(value: Double($0) / Double(count - 1)) }
        }
    }

    static let barProfiles: [BarWaveProfile] = [
        BarWaveProfile(durationMultiplier: 1.15, values: [0.10, 0.85, 0.25, 0.98, 0.15, 0.70, 0.10]),
        BarWaveProfile(durationMultiplier: 0.88, values: [0.30, 0.95, 0.12, 0.65, 0.40, 1.00, 0.30]),
        BarWaveProfile(durationMultiplier: 1.28, values: [0.08, 0.75, 0.35, 1.00, 0.20, 0.60, 0.40, 0.90, 0.08]),
        BarWaveProfile(durationMultiplier: 0.98, values: [0.22, 0.98, 0.18, 0.70, 0.35, 0.85, 0.22]),
        BarWaveProfile(durationMultiplier: 0.78, values: [0.15, 0.80, 0.10, 0.95, 0.30, 0.65, 0.15]),
        BarWaveProfile(durationMultiplier: 1.08, values: [0.12, 0.65, 0.38, 0.92, 0.10, 0.80, 0.45, 0.98, 0.12])
    ]

    func setup() {
        wantsLayer = true
        layer?.masksToBounds = false
        gradientLayer.startPoint = CGPoint(x: 0, y: 0.5)
        gradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.addSublayer(gradientLayer)
        maskContainerLayer.frame = bounds
        gradientLayer.mask = maskContainerLayer
        createBars()
        configureWorkspaceObservers()
    }

    func createBars() {
        guard barLayers.isEmpty else { return }
        for _ in 0..<Metrics.barCount {
            let bar = CALayer()
            bar.backgroundColor = NSColor.white.cgColor
            bar.masksToBounds = true
            bar.allowsGroupOpacity = false
            bar.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            maskContainerLayer.addSublayer(bar)
            barLayers.append(bar)
        }
        updateBarCornerRadius()
        layoutBars()
    }

    func layoutBars() {
        guard !barLayers.isEmpty else { return }
        let totalWidth = intrinsicContentSize.width
        let originX = max((bounds.width - totalWidth) / 2, 0)
        let centerY = bounds.midY

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isPlaying {
            let radius = customCornerRadius ?? (barWidth / 2)
            for (index, bar) in barLayers.enumerated() {
                let x = originX + CGFloat(index) * (barWidth + Metrics.barSpacing)
                bar.bounds = CGRect(x: 0, y: 0, width: barWidth, height: barHeight)
                bar.position = CGPoint(x: x + barWidth / 2, y: centerY)
                bar.cornerRadius = radius
                bar.cornerCurve = .continuous
                if !isAnimating { bar.transform = CATransform3DIdentity }
            }
        } else {
            let dot = barWidth
            for (index, bar) in barLayers.enumerated() {
                let x = originX + CGFloat(index) * (barWidth + Metrics.barSpacing)
                bar.bounds = CGRect(x: 0, y: 0, width: dot, height: dot)
                bar.position = CGPoint(x: x + barWidth / 2, y: centerY)
                bar.cornerRadius = dot / 2
                bar.cornerCurve = .circular
                bar.transform = CATransform3DIdentity
            }
        }
        CATransaction.commit()
    }

    func syncAnimationState() {
        guard isInVisibleWindow, isPlaying else {
            stop(animated: true)
            return
        }
        start()
    }

    func start() {
        guard !isAnimating else { return }
        isAnimating = true
        let radius = customCornerRadius ?? (barWidth / 2)
        let minScale = minimumPlayingScale

        CATransaction.begin()
        CATransaction.setAnimationDuration(Metrics.transitionDuration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        for (index, bar) in barLayers.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: barWidth, height: barHeight)
            bar.cornerRadius = radius
            bar.cornerCurve = .continuous
            bar.transform = CATransform3DIdentity
            let animation = makeWaveAnimation(forBarIndex: index, minScale: minScale, layer: bar)
            bar.add(animation, forKey: "allie.equalizer.scaleY")
        }
        CATransaction.commit()
    }

    func restartWaveAnimations() {
        guard isAnimating else { return }
        let minScale = minimumPlayingScale
        for (index, bar) in barLayers.enumerated() {
            let animation = makeWaveAnimation(forBarIndex: index, minScale: minScale, layer: bar)
            bar.add(animation, forKey: "allie.equalizer.scaleY")
        }
    }

    func resetBars(animated: Bool = false) {
        let dot = barWidth
        let radius = dot / 2
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(Metrics.transitionDuration)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        for bar in barLayers {
            let currentScale: CGFloat
            if animated, let presentation = bar.presentation() {
                currentScale = (presentation.value(forKeyPath: "transform.scale.y") as? CGFloat) ?? 1
            } else {
                currentScale = 1
            }
            bar.removeAnimation(forKey: "allie.equalizer.scaleY")
            if animated && abs(currentScale - 1) > 0.01 {
                let shrink = CABasicAnimation(keyPath: "transform.scale.y")
                shrink.fromValue = currentScale
                shrink.toValue = 1
                shrink.duration = Metrics.transitionDuration
                shrink.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                bar.add(shrink, forKey: "allie.equalizer.scaleY")
            }
            bar.transform = CATransform3DIdentity
            bar.bounds = CGRect(x: 0, y: 0, width: dot, height: dot)
            bar.cornerRadius = radius
            bar.cornerCurve = .circular
        }
        CATransaction.commit()
    }

    func makeWaveAnimation(forBarIndex index: Int, minScale: CGFloat, layer: CALayer) -> CAKeyframeAnimation {
        let profile = Self.barProfiles[index % Self.barProfiles.count]
        let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
        let scaleRange = max(1.0 - minScale, 0.05)
        animation.values = profile.values.map { NSNumber(value: Double(minScale + scaleRange * $0)) }
        animation.keyTimes = profile.keyTimes
        animation.calculationMode = .cubic
        animation.duration = Metrics.baseDuration * profile.durationMultiplier
        animation.repeatCount = .greatestFiniteMagnitude
        animation.isRemovedOnCompletion = false
        let currentTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        animation.beginTime = currentTime - Double(index) * 0.07
        if #available(macOS 13.0, *) {
            let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 30,
                                                                 maximum: lowPower ? 60 : 120,
                                                                 preferred: lowPower ? 30 : 60)
        }
        return animation
    }

    var minimumPlayingScale: CGFloat {
        let minHeightScale = (barWidth * 1.5) / max(barHeight, 1)
        return min(max(Metrics.minimumScale, minHeightScale), 0.95)
    }

    var isInVisibleWindow: Bool {
        guard !isScreenAsleep else { return false }
        guard let window, window.isVisible else { return false }
        return window.occlusionState.contains(.visible)
    }

    func configureWindowObservers() {
        removeWindowObservers()
        guard let window else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.willCloseNotification
        ]
        windowObservers = names.map { name in
            center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.syncAnimationState()
            }
        }
    }

    func removeWindowObservers() {
        let center = NotificationCenter.default
        windowObservers.forEach(center.removeObserver)
        windowObservers.removeAll()
    }

    func configureWorkspaceObservers() {
        removeWorkspaceObservers()
        let ws = NSWorkspace.shared.notificationCenter
        let sleep = ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.isScreenAsleep = true
            self?.syncAnimationState()
        }
        let wake = ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.isScreenAsleep = false
            self?.syncAnimationState()
        }
        let power = NotificationCenter.default.addObserver(forName: Notification.Name("NSProcessInfoPowerStateDidChangeNotification"),
                                                           object: nil, queue: .main) { [weak self] _ in
            self?.restartWaveAnimations()
        }
        workspaceObservers = [sleep, wake, power]
    }

    func removeWorkspaceObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { obs in
            ws.removeObserver(obs)
            NotificationCenter.default.removeObserver(obs)
        }
        workspaceObservers.removeAll()
    }
}
