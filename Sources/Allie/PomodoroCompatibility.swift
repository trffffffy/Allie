import Foundation

/// Compatibility facade for Pomodorolog's built-in Pomodoro reader.
///
/// Pomodorolog locates a live `PomodoroManager` object in Allie's process by
/// scanning globals for an instance of `_TtC5Allie15PomodoroManager` and then
/// reads these stored fields with `Mirror`. This class mirrors those field
/// names and is kept in sync from Allie's own `NotchTimer`.
final class PomodoroManager: NSObject {
    enum RunMode: String {
        case countdown
        case stopwatch
    }

    enum SessionKind: String {
        case focus
        case `break`
    }

    enum TimerProvenance: String {
        case local
        case appleClock
    }

    struct Selection {
        var sectionID: String
        var minutes: Int
    }

    struct Section {
        var id: String
        var name: String
        var colorHex: String
    }

    private var _isActive = false
    private var _isPaused = false
    private var _isOvertime = false
    private var _runMode: RunMode = .countdown
    private var _sessionKind: SessionKind = .focus
    private var _timerProvenance: TimerProvenance = .local
    private var _activeSelection: Selection?
    private var _selectedSectionID = "focus"
    private var _selectedMinutes = 25
    private var _remainingSeconds = 0
    private var _totalDurationSeconds: Double = 1500
    private var _endTime: Date?
    private var _pausedRemainingSeconds: Int?
    private var _pausedOvertimeSeconds: Int?
    private var _stopwatchStartTime: Date?
    private var _stopwatchPausedElapsedSeconds: Int?
    private var _completedSessions = 0
    private var _focusTitle: String?
    private var _nativeTimerID: String?
    private var _nativeTimerTitle: String?
    private var _nativeTimerDeadline: Date?
    private var _sections: [Section] = [
        Section(id: "focus", name: "Focus", colorHex: "#FF453A"),
        Section(id: "break", name: "Break", colorHex: "#30D158")
    ]

    func sync(from timer: NotchTimer) {
        let now = Date()
        let isPomodoro = timer.mode == .pomodoro
        let phase: SessionKind = timer.pomodoroPhase == .focus ? .focus : .break
        _runMode = .countdown
        _timerProvenance = .local
        _sessionKind = phase
        _selectedSectionID = phase.rawValue
        _selectedMinutes = phase == .focus ? timer.focusMinutes : timer.breakMinutes
        _completedSessions = timer.completedPomodoros
        _sections = [
            Section(id: "focus", name: "Focus", colorHex: "#FF453A"),
            Section(id: "break", name: "Break", colorHex: "#30D158")
        ]
        _focusTitle = nil
        _nativeTimerID = nil
        _nativeTimerTitle = nil
        _nativeTimerDeadline = nil
        _stopwatchStartTime = nil
        _stopwatchPausedElapsedSeconds = nil
        _pausedOvertimeSeconds = nil

        guard isPomodoro, timer.state != .idle else {
            _isActive = false
            _isPaused = false
            _isOvertime = false
            _activeSelection = nil
            _endTime = nil
            _pausedRemainingSeconds = nil
            _remainingSeconds = 0
            _totalDurationSeconds = Double(_selectedMinutes * 60)
            return
        }

        _isActive = true
        _activeSelection = Selection(sectionID: phase.rawValue,
                                     minutes: max(1, Int((timer.duration / 60).rounded())))
        switch timer.state {
        case .running(let end):
            _isPaused = false
            _isOvertime = false
            _endTime = end
            _pausedRemainingSeconds = nil
            _remainingSeconds = max(0, Int(end.timeIntervalSince(now).rounded(.up)))
            _totalDurationSeconds = timer.duration
        case .paused(let remaining):
            _isPaused = true
            _isOvertime = false
            _endTime = nil
            _remainingSeconds = max(0, Int(remaining.rounded(.up)))
            _pausedRemainingSeconds = _remainingSeconds
            _totalDurationSeconds = timer.duration
        case .finished:
            _isPaused = false
            _isOvertime = true
            _endTime = nil
            _pausedRemainingSeconds = nil
            _remainingSeconds = 0
            _totalDurationSeconds = timer.duration
        case .idle:
            _isActive = false
            _isPaused = false
            _isOvertime = false
            _activeSelection = nil
            _endTime = nil
            _pausedRemainingSeconds = nil
            _remainingSeconds = 0
            _totalDurationSeconds = Double(_selectedMinutes * 60)
        }
    }
}

/// Global kept alive for the lifetime of the process so Pomodorolog's scanner
/// finds a pointer to `PomodoroManager` in Allie's data sections.
let pomodoroCompatibilityManager = PomodoroManager()
