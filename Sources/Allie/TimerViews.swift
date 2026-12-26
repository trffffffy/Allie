import SwiftUI

/// The Timer page. Top switch between Timer and Pomodoro (Focus / Break); ruler + controls below.
struct TimerSection: View {
    let model: IslandModel
    let timer: NotchTimer

    var body: some View {
        let width = max(300, model.openContentWidth - 2 * Metrics.padding)
        Group {
            if timer.isActive {
                TimerRunningExpanded(timer: timer)
                    .frame(width: width, height: model.openContentHeight)
            } else {
                TimerFace(timer: timer, width: width,
                          rulerRegionID: "timer-tab-ruler", showModeHeader: true)
                    .frame(width: width, height: model.openContentHeight, alignment: .topLeading)
            }
        }
    }

    /// "1:00" countdown formatting shared by the timer tab and both timer faces.
    static func format(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600, minutes = total % 3600 / 60, secs = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }

    /// "25 min", "1 hr, 30 min", in the user's language.
    static func lengthText(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

/// The shared timer surface matching `Refrence-Widget-Home`:
/// - Top pills: Timer | Pomodoro (and Focus | Break when in Pomodoro). In compact Home widget,
///   Focus | Break (or Timer) pills sit centered above the ruler.
/// - Middle: tactile orange/gray scrubbing ruler.
/// - Bottom: circular wash transport/sound/reset controls leading, bold orange time trailing.
struct TimerFace: View {
    let timer: NotchTimer
    let width: CGFloat
    var rulerHeight: CGFloat = DesignTokens.Size.timerRulerHeight
    var rulerRegionID: String? = nil
    var showModeHeader: Bool = false

    private var isRunning: Bool {
        if case .running = timer.state { return true }
        return false
    }

    private var isIdle: Bool { timer.state == .idle }
    private var compact: Bool { width < 220 }
    private var controlSide: CGFloat { compact ? 26 : DesignTokens.Size.timerControl }
    private var controlSpacing: CGFloat { compact ? 5 : 8 }
    private var rowHeight: CGFloat { compact ? 30 : 38 }
    private var soundEnabled: Bool { AppSettings.shared.timerSettings.playCompletionSound }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            modeBar

            ZStack {
                TimerRuler(timer: timer, width: width, isEnabled: isIdle)
                    .frame(width: width, height: rulerHeight)
                if !isIdle {
                    if isRunning {
                        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                            progressStrip
                        }
                    } else {
                        progressStrip
                    }
                }
            }
            .frame(height: rulerHeight)
            .allowsHitTesting(isIdle)
            .modifier(TimerRulerRegion(id: rulerRegionID))

            Spacer(minLength: 0)

            HStack(spacing: controlSpacing) {
                control(isRunning ? "pause.fill" : "play.fill",
                        tint: DesignTokens.Palette.orange,
                        filledActive: true) {
                    switch timer.state {
                    case .idle:
                        timer.settlePicker()
                        withAnimation(.snappy(duration: 0.3)) { timer.start(minutes: timer.pickedMinutes) }
                    case .running: timer.pause()
                    case .paused: timer.resume()
                    case .finished: timer.repeatLast()
                    }
                }
                .accessibilityLabel(isRunning ? "Pause timer" : "Start timer")

                control(soundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                        tint: soundEnabled ? DesignTokens.Palette.orange : DesignTokens.Palette.textSecondary,
                        filledActive: soundEnabled) {
                    AppSettings.shared.timerSettings.playCompletionSound.toggle()
                }
                .accessibilityLabel(soundEnabled ? "Mute completion chime" : "Enable completion chime")

                control("gobackward",
                        tint: DesignTokens.Palette.textPrimary.opacity(isIdle ? 0.4 : 0.85),
                        filledActive: false) {
                    withAnimation(.snappy(duration: 0.3)) { timer.stop() }
                }
                .disabled(isIdle)
                .accessibilityLabel("Reset timer")

                Spacer(minLength: 0)

                Group {
                    if isRunning {
                        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                            timerReadout
                        }
                    } else {
                        timerReadout
                    }
                }
                .frame(maxWidth: width * (compact ? 0.46 : 0.5), alignment: .trailing)
            }
            .frame(height: rowHeight)
        }
    }

    private var progressStrip: some View {
        let progress = currentProgress
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule().fill(DesignTokens.Palette.orange.opacity(0.85))
                    .frame(width: max(3, geo.size.width * progress))
            }
        }
        .frame(height: 3)
        .offset(y: rulerHeight / 2 + 4)
    }

    private var timerReadout: some View {
        Text(timeText)
            .font(compact
                  ? .system(size: 22, weight: .bold, design: .rounded).monospacedDigit()
                  : .system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(DesignTokens.Palette.orange)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .contentTransition(.numericText())
    }

    @ViewBuilder
    private var modeBar: some View {
        HStack(spacing: 6) {
            if showModeHeader {
                modePill("Timer", active: timer.mode == .timer, accent: DesignTokens.Palette.orange) {
                    withAnimation(.snappy(duration: 0.25)) { timer.setMode(.timer) }
                }
                modePill("Pomodoro", active: timer.mode == .pomodoro, accent: DesignTokens.Palette.orange) {
                    withAnimation(.snappy(duration: 0.25)) { timer.setMode(.pomodoro) }
                }
                if timer.mode == .pomodoro {
                    Spacer(minLength: 4)
                    modePill("Focus", active: timer.pomodoroPhase == .focus, accent: DesignTokens.Palette.orange) {
                        withAnimation(.snappy(duration: 0.25)) { timer.setPomodoroPhase(.focus) }
                    }
                    modePill("Break", active: timer.pomodoroPhase == .break, accent: DesignTokens.Palette.positive) {
                        withAnimation(.snappy(duration: 0.25)) { timer.setPomodoroPhase(.break) }
                    }
                } else {
                    Spacer(minLength: 0)
                }
            } else {
                Spacer(minLength: 0)
                if timer.mode == .timer {
                    modePill("Timer", active: true, accent: DesignTokens.Palette.orange) {
                        withAnimation(.snappy(duration: 0.25)) { timer.setMode(.pomodoro) }
                    }
                    modePill("Pomodoro", active: false, accent: DesignTokens.Palette.orange) {
                        withAnimation(.snappy(duration: 0.25)) { timer.setMode(.pomodoro) }
                    }
                } else {
                    modePill("Focus", active: timer.pomodoroPhase == .focus, accent: DesignTokens.Palette.orange) {
                        withAnimation(.snappy(duration: 0.25)) { timer.setPomodoroPhase(.focus) }
                    }
                    modePill("Break", active: timer.pomodoroPhase == .break, accent: DesignTokens.Palette.positive) {
                        withAnimation(.snappy(duration: 0.25)) { timer.setPomodoroPhase(.break) }
                    }
                    Button {
                        withAnimation(.snappy(duration: 0.25)) { timer.setMode(.timer) }
                    } label: {
                        Image(systemName: "timer")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(DesignTokens.Palette.textSecondary)
                            .frame(width: 22, height: 22)
                            .background(DesignTokens.Palette.controlWash, in: Circle())
                    }
                    .buttonStyle(FlatWashButtonStyle())
                    .help("Switch to standard Timer")
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 24)
    }

    private func modePill(_ title: String, active: Bool, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
                .foregroundStyle(active ? accent : DesignTokens.Palette.textSecondary)
                .padding(.horizontal, compact ? 8 : 11)
                .frame(height: 22)
                .background(active ? accent.opacity(0.22) : DesignTokens.Palette.controlWash, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(FlatWashButtonStyle())
    }

    private var currentProgress: Double {
        switch timer.state {
        case .running(let end):
            guard timer.duration > 0 else { return 0 }
            let remaining = max(0, end.timeIntervalSinceNow)
            return min(max(1 - remaining / timer.duration, 0), 1)
        case .paused(let remaining):
            guard timer.duration > 0 else { return 0 }
            return min(max(1 - remaining / timer.duration, 0), 1)
        case .finished: return 1
        case .idle: return 0
        }
    }

    private var timeText: String {
        switch timer.state {
        case .idle:
            return TimerSection.format(TimeInterval(timer.pickedMinutes * 60))
        case .running(let end):
            return TimerSection.format(max(0, end.timeIntervalSinceNow))
        case .paused(let remaining):
            return TimerSection.format(remaining)
        case .finished:
            return "0:00"
        }
    }

    private func control(_ symbol: String, tint: Color, filledActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: compact ? 11 : 12.5, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: controlSide, height: controlSide)
                .background(filledActive ? tint.opacity(0.24) : DesignTokens.Palette.controlWash, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(FlatWashButtonStyle())
    }
}

/// Registers only the timer ruler's frame as a scroll region that scrubs instead of page-switching.
private struct TimerRulerRegion: ViewModifier {
    let id: String?

    func body(content: Content) -> some View {
        if let id {
            content.scrollRegion(id, kind: .timerRuler)
        } else {
            content
        }
    }
}

/// The timer in the closed notch: an orange timer and the live countdown, as on iPhone; a ringing
/// bell when it's done.
struct TimerCompact: View {
    @Environment(\.notchGeometry) private var geometry
    let timer: NotchTimer

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: timer.state == .finished ? "bell.fill" : "timer")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(DesignTokens.Palette.orange)
                .accessibilityHidden(true)
            Spacer(minLength: 6)
            countdown
                .font(.system(size: 13.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(DesignTokens.Palette.orange)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, geometry.compactInset + 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Timer, \(accessibilityTime)")
    }

    @ViewBuilder private var countdown: some View {
        switch timer.state {
        case .running(let end):
            Text(timerInterval: Date()...max(end, Date()), countsDown: true)
        case .paused(let remaining): Text(TimerSection.format(remaining))
        case .finished:
            Text("0:00")
        case .idle:
            EmptyView()
        }
    }

    private var accessibilityTime: String {
        switch timer.state {
        case .running(let end): TimerSection.format(end.timeIntervalSinceNow)
        case .paused(let remaining): TimerSection.format(remaining)
        case .finished: "0:00"
        case .idle: ""
        }
    }
}

/// The running face matches the iPhone timer island: transport controls on the left and a large
/// orange countdown on the right. Its content height feeds the open-island layout size.
private struct TimerRunningExpanded: View {
    let timer: NotchTimer

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggle) {
                Image(systemName: primarySymbol)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(DesignTokens.Palette.orange.opacity(0.7), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(primaryLabel)

            Button { timer.stop() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 42, height: 42)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop timer")

            Spacer(minLength: 12)
            countdown
                .font(.system(size: 32, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(DesignTokens.Palette.orange)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    private func toggle() {
        switch timer.state {
        case .running: timer.pause()
        case .paused: timer.resume()
        case .finished: timer.repeatLast()
        case .idle: break
        }
    }

    private var primarySymbol: String {
        switch timer.state {
        case .running: "pause.fill"
        case .paused: "play.fill"
        case .finished: "bell.fill"
        case .idle: "play.fill"
        }
    }

    private var primaryLabel: String {
        switch timer.state {
        case .running: "Pause timer"
        case .paused: "Resume timer"
        case .finished: "Restart timer"
        case .idle: "Start timer"
        }
    }

    @ViewBuilder private var countdown: some View {
        switch timer.state {
        case .running(let end):
            Text(timerInterval: Date()...max(end, Date()), countsDown: true)
        case .paused(let remaining):
            Text(TimerSection.format(remaining))
        case .finished:
            Text("0:00")
        case .idle:
            Text("")
        }
    }
}

/// The length picker: a ruler with a tick per minute (taller, labeled ticks every five) that slides
/// under a fixed white line with an orange pointer. Drag it, scroll over it, or click a tick; it
/// settles on a whole minute, with a haptic click as each minute passes the line. The chosen stretch
/// (before the pointer) is orange, the rest gray.
struct TimerRuler: View {
    let timer: NotchTimer
    var width: CGFloat = Metrics.timerRuler.width
    var isEnabled: Bool = true

    static let spacing: CGFloat = 8

    var body: some View {
        RulerTicks(value: timer.pickerMinutes)
            .frame(width: width)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard isEnabled else { return }
                        if timer.dragOrigin == nil { timer.dragOrigin = timer.pickerMinutes }
                        guard let origin = timer.dragOrigin, abs(drag.translation.width) >= 3 else { return }
                        let before = timer.pickedMinutes
                        timer.pickerMinutes = origin
                        timer.movePicker(by: -Double(drag.translation.width / Self.spacing))
                        if timer.pickedMinutes != before { Haptics.tick() }
                    }
                    .onEnded { drag in
                        guard isEnabled else { timer.dragOrigin = nil; return }
                        let origin = timer.dragOrigin ?? timer.pickerMinutes
                        timer.dragOrigin = nil
                        withAnimation(.snappy(duration: 0.35)) {
                            if abs(drag.translation.width) < 3 {
                                timer.pickerMinutes = origin
                                timer.movePicker(by: Double((drag.location.x - width / 2) / Self.spacing))
                                Haptics.tick()
                            }
                            timer.settlePicker()
                        }
                    },
                including: isEnabled ? .all : .none
            )
            .allowsHitTesting(isEnabled)
    }
}

/// The ruler's drawing, animatable so it glides when the value settles or jumps. Like a dial under a
/// loupe, ticks swell and brighten as they near the line, and thin out and fade toward the ends.
private struct RulerTicks: View, Animatable {
    var value: Double

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    /// How far either side of the line ticks are magnified.
    private static let loupe: CGFloat = 30

    var body: some View {
        Canvas { context, size in
            let spacing = TimerRuler.spacing
            let mid = size.width / 2
            let baseline = size.height - 20
            let visible = Int((mid / spacing).rounded(.up)) + 1
            let first = max(NotchTimer.minuteRange.lowerBound, Int(value) - visible)
            let last = min(NotchTimer.minuteRange.upperBound, Int(value) + visible)
            guard first <= last else { return }
            for minute in first...last {
                let x = mid + CGFloat(Double(minute) - value) * spacing
                let edge = min(max(min(x, size.width - x) / (size.width * 0.2), 0), 1)
                let fade = edge * edge * (3 - 2 * edge)
                guard fade > 0.01 else { continue }
                let distance = abs(x - mid) / Self.loupe
                let near = exp(-distance * distance)
                let major = minute % 5 == 0
                let tickWidth: CGFloat = major ? 2 : 1.5
                let height = (major ? 16 : 9) + 9 * near
                let beforePointer = Double(minute) <= value + 0.5
                let opacity = beforePointer ? 0.72 + 0.28 * near : (major ? 0.42 : 0.22) + 0.35 * near
                let tick = Path(roundedRect: CGRect(x: x - tickWidth / 2, y: baseline - height, width: tickWidth, height: height),
                                cornerRadius: tickWidth / 2)
                context.fill(tick, with: .color((beforePointer ? Color.orange : Color.gray).opacity(opacity * fade)))
                if major {
                    let label = Text("\(minute)")
                        .font(.system(size: 10, weight: near > 0.5 ? .semibold : .medium).monospacedDigit())
                        .foregroundStyle((beforePointer ? Color.orange : Color.white).opacity((0.5 + 0.5 * near) * fade))
                    context.draw(label, at: CGPoint(x: x, y: baseline + 10))
                }
            }
            // White center line and orange pointer triangle below it.
            let lineHeight = max(12, min(34, baseline - 6))
            let line = Path(roundedRect: CGRect(x: mid - 1, y: baseline - lineHeight, width: 2, height: lineHeight), cornerRadius: 1)
            context.fill(line, with: .color(.white))
            var triangle = Path()
            triangle.move(to: CGPoint(x: mid, y: baseline + 6))
            triangle.addLine(to: CGPoint(x: mid - 4.5, y: baseline - 1))
            triangle.addLine(to: CGPoint(x: mid + 4.5, y: baseline - 1))
            triangle.closeSubpath()
            context.fill(triangle, with: .color(DesignTokens.Palette.orange))
        }
    }
}

enum Haptics {
    /// A light click, as on a detent, if haptics are on in Settings.
    static func tick() {
        guard AppSettings.shared.haptics else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

/// A capsule button in the open notch, positioned by its center in content coordinates, brightening
/// under the pointer.
struct NotchCapsuleButton<Label: View>: View {
    let model: IslandModel
    let center: CGPoint
    let size: CGSize
    let fill: Color
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        let hovered = model.pointer.map { pointer in
            CGRect(x: center.x - size.width / 2 + Metrics.padding, y: center.y - size.height / 2 + model.geometry.contentTop,
                   width: size.width, height: size.height).contains(pointer)
        } ?? false
        Button(action: action) {
            label
                .frame(width: size.width, height: size.height)
                .background(Capsule().fill(fill))
                .overlay(Capsule().fill(.white.opacity(hovered ? 0.08 : 0)))
                .contentShape(Capsule())
                .animation(.easeOut(duration: 0.15), value: hovered)
        }
        .buttonStyle(PressScaleStyle())
        .position(center)
    }
}

/// A round button in the open notch, positioned by its center in content coordinates, brightening
/// under the pointer.
struct NotchRoundButton<Label: View>: View {
    let model: IslandModel
    let center: CGPoint
    let diameter: CGFloat
    let fill: Color
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        let hovered = model.isHovering(CGPoint(x: center.x + Metrics.padding, y: center.y + model.geometry.contentTop),
                                       radius: diameter / 2)
        Button(action: action) {
            label
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(fill))
                .overlay(Circle().fill(.white.opacity(hovered ? 0.08 : 0)))
                .contentShape(Circle())
                .animation(.easeOut(duration: 0.15), value: hovered)
        }
        .buttonStyle(PressScaleStyle())
        .position(center)
    }
}
