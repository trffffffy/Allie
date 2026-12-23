import os

/// Unified-log channels. Read them with:
/// `log show --last 10m --info --predicate 'subsystem == "com.allie.app"'`
enum Log {
    /// File drags to the notch: detection, the drop targets, and what was dropped.
    static let drag = Logger(subsystem: "com.allie.app", category: "drag")
    static let device = Logger(subsystem: "com.allie.app", category: "device")
    static let notify = Logger(subsystem: "com.allie.app", category: "notifications")
    /// Live activities: Caps Lock, drives.
    static let activity = Logger(subsystem: "com.allie.app", category: "activity")
    /// Hiding for fullscreen apps, and the lock screen.
    static let presence = Logger(subsystem: "com.allie.app", category: "presence")
}
