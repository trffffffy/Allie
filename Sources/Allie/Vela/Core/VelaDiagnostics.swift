import DroppyKit
//
//  ThunderstormDiagnostics.swift
//  Droppy
//
//  A field-runnable record of the launcher's input pipeline: when the pointer
//  arms and disarms the hover highlight and why, when a row actually lights,
//  and what each menu activation did on the way to a screen. Every probe is a
//  transition, never a per-move sample, so an armed session costs a handful
//  of lines per interaction.
//
//  ARM IT with:
//      defaults write iordv.Droppy DroppyThunderstormDiag -bool YES
//  (dev builds: the domain is `iordv.DroppyDev`, and DEBUG builds are always
//  armed so a live test needs no setup.)
//
//  READ IT BACK at:
//      ~/Library/Logs/Droppy/thunderstorm-diagnostics.log
//
//  Same sink and same reasoning as `NotchLifecycleDiagnostics`: NSLog hands
//  its composed line to os_log as one dynamic string, which the unified log
//  redacts whole, so a plain file under the user's own home is the record.
//
//  Privacy: event types, point distances, millisecond latencies and result
//  ids (bundle paths of applications on this Mac). No query text, no typed
//  characters, no window titles.
//

import AppKit
import Foundation

enum ThunderstormDiagnostics {

    static let enabled: Bool = {
        #if DEBUG
        return true
        #else
        return UserDefaults.standard.bool(forKey: "DroppyThunderstormDiag")
            || ProcessInfo.processInfo.environment["DROPPY_THUNDERSTORM_DIAG"] == "1"
        #endif
    }()

    static let fileName = "thunderstorm-diagnostics.log"

    private static let sink: DiagnosticFileLog? = {
        guard enabled else { return nil }
        let log = DiagnosticFileLog(
            fileName: fileName,
            label: "iordv.Droppy.thunderstorm-hover-diagnostics"
        )
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        log.append(
            "=== session start version=\(version) build=\(build) "
            + "pid=\(ProcessInfo.processInfo.processIdentifier) ==="
        )
        return log
    }()

    @inline(__always)
    static func log(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        sink?.append(message())
    }

    /// Converts an AppKit event timestamp for transition records such as
    /// button presses. Mouse movement itself stays off the file-log path.
    static func latencyMilliseconds(of event: NSEvent) -> Int {
        Int(((ProcessInfo.processInfo.systemUptime - event.timestamp) * 1000).rounded())
    }
}
