import AppKit
import Observation

/// A countdown timer & Pomodoro focus/break timer. One wake-up at the end time; the countdown text
/// is drawn by the system (`Text(timerInterval:)`) or `TimelineView`, so running costs almost nothing.
@Observable
final class NotchTimer {
    enum Mode: String, CaseIterable, Identifiable {
        case timer
        case pomodoro

        var id: Self { self }
        var title: String {
            switch self {
            case .timer: "Timer"
            case .pomodoro: "Pomodoro"
            }
        }
    }

    enum PomodoroPhase: String, CaseIterable, Identifiable {
        case focus
        case `break`

        var id: Self { self }
        var title: String {
            switch self {
            case .focus: "Focus"
            case .break: "Break"
            }
        }
        var defaultMinutes: Int {
            switch self {
            case .focus: 25
            case .break: 5
            }
        }
    }

    enum State: Equatable {
        case idle
        case running(end: Date)
        case paused(remaining: TimeInterval)
        case finished
    }

    static let minuteRange = 1...180
    /// A finished timer stops ringing in the notch on its own after this long.
    static let finishedTimeout: TimeInterval = 60

    private(set) var state: State = .idle
    /// The length it was started with, for Repeat.
    private(set) var duration: TimeInterval = 0
    private(set) var completedPomodoros: Int = 0

    var mode: Mode = Mode(rawValue: UserDefaults.standard.string(forKey: "timerMode") ?? "timer") ?? .timer {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "timerMode")
            if state == .idle {
                applyIdleMinutesForCurrentMode()
            }
        }
    }

    var pomodoroPhase: PomodoroPhase = PomodoroPhase(rawValue: UserDefaults.standard.string(forKey: "pomodoroPhase") ?? "focus") ?? .focus {
        didSet {
            UserDefaults.standard.set(pomodoroPhase.rawValue, forKey: "pomodoroPhase")
            if mode == .pomodoro && state == .idle {
                pickerMinutes = Double(pomodoroPhase == .focus ? focusMinutes : breakMinutes)
            }
        }
    }

    var focusMinutes: Int = UserDefaults.standard.object(forKey: "pomodoroFocusMinutes") as? Int ?? 25 {
        didSet {
            let clamped = min(max(focusMinutes, 1), 120)
            if clamped != focusMinutes { focusMinutes = clamped; return }
            UserDefaults.standard.set(focusMinutes, forKey: "pomodoroFocusMinutes")
        }
    }

    var breakMinutes: Int = UserDefaults.standard.object(forKey: "pomodoroBreakMinutes") as? Int ?? 5 {
        didSet {
            let clamped = min(max(breakMinutes, 1), 60)
            if clamped != breakMinutes { breakMinutes = clamped; return }
            UserDefaults.standard.set(breakMinutes, forKey: "pomodoroBreakMinutes")
        }
    }

    /// Where the picker's ruler sits, in minutes. Fractional while it's being dragged or scrolled;
    /// settles on a whole minute, which is remembered for next time.
    var pickerMinutes: Double = Double(UserDefaults.standard.object(forKey: "timerMinutes") as? Int ?? 5)
    var pickedMinutes: Int {
        min(max(Int(pickerMinutes.rounded()), Self.minuteRange.lowerBound), Self.minuteRange.upperBound)
    }

    init() {
        applyIdleMinutesForCurrentMode()
    }

    private func applyIdleMinutesForCurrentMode() {
        switch mode {
        case .timer:
            pickerMinutes = Double(UserDefaults.standard.object(forKey: "timerMinutes") as? Int ?? 5)
        case .pomodoro:
            pickerMinutes = Double(pomodoroPhase == .focus ? focusMinutes : breakMinutes)
        }
    }

    func setMode(_ newMode: Mode) {
        guard mode != newMode else { return }
        if state != .idle { stop() }
        mode = newMode
    }

    func setPomodoroPhase(_ phase: PomodoroPhase) {
        if mode != .pomodoro { mode = .pomodoro }
        if pomodoroPhase != phase && state != .idle { stop() }
        pomodoroPhase = phase
    }

    /// Settles the picker on the nearest whole minute and remembers it for the active mode/phase.
    func settlePicker() {
        let minutes = pickedMinutes
        pickerMinutes = Double(minutes)
        switch mode {
        case .timer:
            UserDefaults.standard.set(minutes, forKey: "timerMinutes")
        case .pomodoro:
            if pomodoroPhase == .focus {
                focusMinutes = minutes
            } else {
                breakMinutes = minutes
            }
        }
    }

    /// Moves the picker by a number of minutes (fractional while dragging), within its range.
    func movePicker(by minutes: Double) {
        let lower = Double(Self.minuteRange.lowerBound), upper = Double(Self.minuteRange.upperBound)
        pickerMinutes = min(max(pickerMinutes + minutes, lower - 0.4), upper + 0.4)
    }

    /// Where the picker was when the current drag on the ruler began.
    @ObservationIgnored var dragOrigin: Double?

    @ObservationIgnored private var endTimer: Timer?
    @ObservationIgnored private var dismissTimer: Timer?

    var isActive: Bool { state != .idle }

    func start(minutes: Int) {
        start(seconds: TimeInterval(minutes * 60))
    }

    func start(seconds: TimeInterval) {
        duration = seconds
        run(for: seconds)
    }

    func pause() {
        guard case .running(let end) = state else { return }
        endTimer?.invalidate()
        state = .paused(remaining: max(end.timeIntervalSinceNow, 0))
    }

    func resume() {
        guard case .paused(let remaining) = state else { return }
        run(for: remaining)
    }

    func repeatLast() {
        if mode == .pomodoro {
            let nextMinutes = pomodoroPhase == .focus ? focusMinutes : breakMinutes
            start(minutes: nextMinutes)
        } else if duration > 0 {
            run(for: duration)
        }
    }

    func stop() {
        endTimer?.invalidate()
        dismissTimer?.invalidate()
        state = .idle
        applyIdleMinutesForCurrentMode()
    }

    private func run(for seconds: TimeInterval) {
        dismissTimer?.invalidate()
        endTimer?.invalidate()
        let end = Date().addingTimeInterval(seconds)
        state = .running(end: end)
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in self?.finish() }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        endTimer = timer
    }

    private func finish() {
        if AppSettings.shared.timerSettings.playCompletionSound {
            NSSound(named: "Glass")?.play()
        }
        if mode == .pomodoro {
            // Advance automatically to the next Pomodoro phase when Focus completes, or back to Focus.
            if pomodoroPhase == .focus {
                completedPomodoros += 1
                pomodoroPhase = .break
            } else {
                pomodoroPhase = .focus
            }
            state = .finished
            let timer = Timer(timeInterval: Self.finishedTimeout, repeats: false) { [weak self] _ in
                self?.stop()
            }
            RunLoop.main.add(timer, forMode: .common)
            dismissTimer = timer
        } else {
            state = .finished
            let timer = Timer(timeInterval: Self.finishedTimeout, repeats: false) { [weak self] _ in self?.stop() }
            RunLoop.main.add(timer, forMode: .common)
            dismissTimer = timer
        }
    }
}
