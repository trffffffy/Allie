import DroppyKit
//
//  ThunderstormSystemActions.swift
//  Droppy
//
//  What the Mac's own commands do when Thunderstorm runs them: power and
//  lock, eject, quitting apps, the desktop, opening the Trash, media keys
//  and the volume. The commands themselves (titles, ids, which ones ask
//  first) are `ThunderstormSystemCommands`; the launcher's own switches
//  (Bluetooth, Wi-Fi and the rest) are `ThunderstormSystemToggles`, and Dark
//  Mode, hidden files, Empty Trash and the screen saver are Droppy's shared
//  `SystemQuickToggleRunner`.
//

import AppKit
import Foundation

enum ThunderstormSystemActions {
    // MARK: Power

    /// What System Events is asked to do.
    enum PowerCommand: String, Sendable {
        case sleep = "sleep"
        case restart = "restart"
        case shutDown = "shut down"
        case logOut = "log out"

        /// The pill when it did not happen for a reason other than macOS
        /// refusing Droppy (that one names the Automation switch).
        var failureReason: String {
            switch self {
            case .sleep: return String(localized: "Your Mac could not go to sleep.")
            case .restart: return String(localized: "Your Mac could not restart.")
            case .shutDown: return String(localized: "Your Mac could not shut down.")
            case .logOut: return String(localized: "Your Mac could not log you out.")
            }
        }
    }

    /// Sleep, fire and forget, for the Action Ring.
    static func sleep() { runSystemEvents(PowerCommand.sleep.rawValue) }

    /// The launcher's power commands. They go through System Events, so a
    /// Mac where the user once refused "Droppy wants to control System
    /// Events" would otherwise do nothing after Restart was confirmed: the
    /// pill now says why and opens the Automation switch. An app or the user
    /// cancelling the restart (-128), and the event timing out while apps
    /// quit and ask to save (-1712), are not failures, so no pill shows.
    @MainActor
    static func perform(_ command: PowerCommand) {
        Task { @MainActor in
            let outcome = await runAppleScript("tell application \"System Events\" to \(command.rawValue)")
            guard let error = outcome.errorNumber, error != -128, error != -1712 else { return }
            reportFailure(outcome, controlling: "System Events", otherwise: command.failureReason)
        }
    }

    /// Locks the screen immediately via login.framework's lock entry point, the
    /// same path the Lock Screen menu item uses.
    static func lockScreen() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW) else {
            return
        }
        guard let symbol = dlsym(handle, "SACLockScreenImmediate") else {
            dlclose(handle)
            return
        }
        typealias LockFunction = @convention(c) () -> Int32
        let lock = unsafeBitCast(symbol, to: LockFunction.self)
        _ = lock()
        dlclose(handle)
    }

    // MARK: Devices / apps

    /// Resource keys needed to decide whether a mounted volume can be ejected.
    /// Shared with `ThunderstormSearchService` so the eject list and the
    /// "Eject All" action always agree on which volumes qualify.
    static let ejectableVolumeKeys: [URLResourceKey] = [
        .volumeIsRemovableKey,
        .volumeIsEjectableKey,
        .volumeIsInternalKey,
        .volumeIsLocalKey,
        .volumeNameKey
    ]

    /// A network share (SMB/AFP/NFS/WebDAV). These report neither removable nor
    /// ejectable, so they need their own check. Missing values are treated as
    /// local so an unknown volume is never mistaken for a network drive.
    static func isNetworkVolume(_ values: URLResourceValues?) -> Bool {
        values?.volumeIsLocal == false
    }

    /// Whether a mounted volume should be offered for ejection: a removable,
    /// non-internal disk (USB stick, SD card, mounted disk image) or a network
    /// share, which Finder also ejects.
    static func isEjectableVolume(_ values: URLResourceValues?) -> Bool {
        let isRemovable = (values?.volumeIsRemovable ?? false) || (values?.volumeIsEjectable ?? false)
        let isInternal = values?.volumeIsInternal ?? false
        return (isRemovable && !isInternal) || isNetworkVolume(values)
    }

    /// Unmounts (and, for physical media, ejects) a single volume. Runs off the
    /// main thread because the unmount can block while the volume flushes.
    static func eject(_ url: URL) {
        DispatchQueue.global(qos: .userInitiated).async {
            unmountVolume(at: url)
        }
    }

    /// The apps "Quit All Applications" quits: every regular (Dock-visible)
    /// app except Droppy itself and Finder, which the Mac keeps running.
    static func appsToQuitAll() -> [NSRunningApplication] {
        let ownProcessIdentifier = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.filter { application in
            application.activationPolicy == .regular
                && application.processIdentifier != ownProcessIdentifier
                && application.bundleIdentifier != finderBundleIdentifier
                && !application.isTerminated
        }
    }

    /// Quits every app `appsToQuitAll` names, using the same graceful
    /// `terminate()` path as the single-app quit command so apps with unsaved
    /// work still get their save prompt. Finder and Allie stay.
    @discardableResult
    static func quitAllApplications() -> Int {
        let applications = appsToQuitAll()
        applications.forEach { $0.terminate() }
        return applications.count
    }

    /// Every mounted volume `isEjectableVolume` offers, in mount order. The
    /// eject list, Eject All Disks and its "nothing to eject" answer all read
    /// this one list, so they never disagree about what is mounted.
    static func ejectableVolumes() -> [URL] {
        (FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: ejectableVolumeKeys,
            options: [.skipHiddenVolumes]
        ) ?? []).filter { url in
            isEjectableVolume(try? url.resourceValues(forKeys: Set(ejectableVolumeKeys)))
        }
    }

    /// Unmounts and ejects every ejectable volume — removable disks, mounted
    /// disk images, and network shares. Runs off the main thread because each
    /// unmount can block while the volume flushes.
    static func ejectAllVolumes() {
        let volumes = ejectableVolumes()

        guard !volumes.isEmpty else { return }

        DispatchQueue.global(qos: .userInitiated).async {
            for url in volumes {
                unmountVolume(at: url)
            }
        }
    }

    /// Ejects removable media (and disk images) via NSWorkspace, but unmounts
    /// network shares via FileManager — `unmountAndEjectDevice` is for physical
    /// devices and doesn't reliably eject network drives.
    private static func unmountVolume(at url: URL) {
        let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey])
        if isNetworkVolume(values) {
            FileManager.default.unmountVolume(at: url, options: []) { _ in }
        } else {
            try? NSWorkspace.shared.unmountAndEjectDevice(at: url)
        }
    }

    // MARK: Screen

    /// Moves every window aside to show the desktop, as the Show Desktop key
    /// does. Mission Control does it when started with the argument 1, so no
    /// keystroke (and no Accessibility) is involved.
    @MainActor
    static func showDesktop() {
        let candidates = [
            "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control",
            "/Applications/Mission Control.app/Contents/MacOS/Mission Control",
        ]
        guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            ThunderstormStatus.failure(String(localized: "Show Desktop is not available on this Mac."))
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["1"]
        do {
            try process.run()
        } catch {
            ThunderstormStatus.failure(String(localized: "Show Desktop is not available on this Mac."))
        }
    }

    /// Hides every app's windows, Finder's included, so only the desktop is
    /// left. Droppy's own panels are not apps' windows and stay as they are.
    static func hideAllApplications() {
        let ownProcessIdentifier = ProcessInfo.processInfo.processIdentifier
        for application in NSWorkspace.shared.runningApplications
        where application.activationPolicy == .regular
            && application.processIdentifier != ownProcessIdentifier
            && !application.isHidden {
            application.hide()
        }
    }

    // MARK: Trash

    static var trashURL: URL {
        FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash", isDirectory: true)
    }

    /// Opens the Trash in Finder.
    static func openTrash() {
        NSWorkspace.shared.open(trashURL)
        NSRunningApplication.runningApplications(withBundleIdentifier: finderBundleIdentifier)
            .first?
            .activate(options: [])
    }

    // MARK: Finder

    static let finderBundleIdentifier = "com.apple.finder"

    /// Finder's Get Info window for `url`, in front.
    static func showInfoInFinder(for url: URL) async -> ThunderstormAppleScriptOutcome {
        let path = appleScriptLiteral(url.standardizedFileURL.path)
        return await runAppleScript("""
        tell application "Finder"
            activate
            open information window of (POSIX file \(path) as alias)
        end tell
        """)
    }

    // MARK: Media

    /// Play or pause whatever Droppy's media controls drive.
    @MainActor
    static func playPause() {
        MusicManager.shared.togglePlay()
    }

    @MainActor
    static func nextTrack() {
        MusicManager.shared.nextTrack()
    }

    @MainActor
    static func previousTrack() {
        MusicManager.shared.previousTrack()
    }

    // MARK: Volume

    /// One volume step from the launcher: five percent.
    static let volumeStep: Float = 0.05

    /// Raises or lowers the output by `delta` (0.05 is five percent). Raising
    /// a muted output unmutes it, as the volume key does; lowering a muted
    /// one leaves it muted.
    @MainActor
    static func changeVolume(by delta: Float) {
        let manager = VolumeManager.shared
        if delta < 0, manager.isMuted {
            manager.presentHUDPreview()
            showVolumeFeedback(volume: manager.rawVolume, isMuted: true)
            return
        }
        let base = manager.isMuted ? 0 : manager.rawVolume
        // Snap to the five percent grid, so 37 percent goes up to 40 and 40
        // goes to 45. The small margin absorbs float error at a grid point.
        let position = base / volumeStep
        let steps = delta > 0
            ? (position + 0.01).rounded(.down) + 1
            : (position - 0.01).rounded(.up) - 1
        let target = max(0, min(1, steps * volumeStep))
        let result = manager.setAbsolute(target)
        showVolumeFeedback(volume: result.volume, isMuted: result.isMuted)
    }

    /// Sets the output to `level` (0 to 1). Zero mutes.
    @MainActor
    static func setVolume(_ level: Float) {
        let result = VolumeManager.shared.setAbsolute(max(0, min(1, level)))
        showVolumeFeedback(volume: result.volume, isMuted: result.isMuted)
    }

    @MainActor
    static func toggleMute() {
        let result = VolumeManager.shared.toggleMute()
        showVolumeFeedback(volume: result.volume, isMuted: result.isMuted)
    }

    /// The level, or "Muted", shows in Droppy's own volume HUD, which the
    /// change above has just raised. With that HUD switched off in Droppy's
    /// settings the launcher's status line says it instead.
    @MainActor
    private static func showVolumeFeedback(volume: Float, isMuted: Bool) {
        let defaults = UserDefaults.standard
        let hudShows = defaults.preference(AppPreferenceKey.enableHUDReplacement, default: PreferenceDefault.enableHUDReplacement)
            && defaults.preference(AppPreferenceKey.enableVolumeHUDReplacement, default: PreferenceDefault.enableVolumeHUDReplacement)
        guard !hudShows else { return }
        if isMuted || volume <= 0.001 {
            ThunderstormStatus.show(ThunderstormStatusMessage(
                kind: .success,
                title: String(localized: "Muted"),
                customSymbolName: "speaker.slash.fill"
            ))
        } else {
            ThunderstormStatus.show(ThunderstormStatusMessage(
                kind: .success,
                title: String(localized: "Volume \(percentText(volume))"),
                customSymbolName: "speaker.wave.2.fill"
            ))
        }
    }

    /// "25%", written the way the Mac's language writes a percentage.
    static func percentText(_ level: Float) -> String {
        Double(level).formatted(.percent.precision(.fractionLength(0)))
    }

    // MARK: - AppleScript

    /// Runs `source` off the main thread and hands back what it returned.
    static func runAppleScript(_ source: String) async -> ThunderstormAppleScriptOutcome {
        await withOneShotContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = AppleScriptRuntime.execute { () -> ThunderstormAppleScriptOutcome in
                    var error: NSDictionary?
                    let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
                    if let error {
                        let number = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? -1
                        return ThunderstormAppleScriptOutcome(output: nil, errorNumber: number)
                    }
                    return ThunderstormAppleScriptOutcome(output: result?.stringValue, errorNumber: nil)
                }
                continuation.resume(returning: outcome)
            }
        }
    }

    /// A string as an AppleScript literal, quotes and backslashes escaped.
    static func appleScriptLiteral(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    /// The pill for an AppleScript that failed: the Automation switch when
    /// macOS refused Droppy, the plain reason otherwise.
    @MainActor
    static func reportFailure(_ outcome: ThunderstormAppleScriptOutcome, controlling appName: String, otherwise reason: String) {
        if outcome.isNotPermitted {
            ThunderstormStatus.failure(
                String(localized: "Allie needs permission to control \(appName).")
            ) {
                openPrivacySettings("Privacy_Automation")
            }
        } else {
            ThunderstormStatus.failure(reason)
        }
    }

    /// A pane of Privacy & Security in System Settings.
    static func openPrivacySettings(_ anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Helpers

    private static func runSystemEvents(_ command: String) {
        let source = "tell application \"System Events\" to \(command)"
        DispatchQueue.global(qos: .userInitiated).async {
            AppleScriptRuntime.execute {
                var error: NSDictionary?
                NSAppleScript(source: source)?.executeAndReturnError(&error)
            }
        }
    }
}

/// What an AppleScript run by the launcher answered.
struct ThunderstormAppleScriptOutcome: Sendable {
    let output: String?
    /// The script's error number, nil when it ran.
    let errorNumber: Int?

    var succeeded: Bool { errorNumber == nil }

    /// macOS refused to let Droppy send Apple events to that app (Privacy &
    /// Security, Automation): errAEEventNotPermitted.
    var isNotPermitted: Bool { errorNumber == -1743 }
}
