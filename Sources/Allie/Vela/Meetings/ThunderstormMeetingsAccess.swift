import DroppyKit
//
//  ThunderstormMeetingsAccess.swift
//  Droppy
//
//  Asking before reading anything, and joining.
//
//  Meetings starts off. The first time someone turns it on (the switch in
//  Settings, or "Join Next Meeting" and "Show Today's Meetings" from the
//  launcher), Droppy says in its own glass dialog what it reads and why,
//  and only then does macOS ask for the calendars. A refusal made earlier
//  goes to System Settings with Droppy's permission guide
//  (`OnboardingPermissionDriver`). The camera is asked for the same way,
//  the first time the camera shows.
//
//  Auto-join opens a meeting as it starts: straight in, after a question
//  in the glass dialog, or after a look at the camera, as Settings says.
//  Droppy raises those questions on its own, so Return and Escape both
//  answer the safe "Not now" (`DroppyNativeAlert.askWithSafeDefault`).
//  Nobody can answer a locked Mac or a dark display, so auto-join waits
//  for the person to come back (within its grace after the start), and a
//  question it asked goes away unanswered once that grace is over, the
//  meeting has ended, or the Mac locks (`ThunderstormAutoJoinQuestion`). A
//  meeting that has ended is never opened, whatever was answered.
//

import AppKit
import AVFoundation
import EventKit
import Foundation

@MainActor
enum ThunderstormMeetingsAccess {
    /// Whether anything can be read: the Mac's calendars, or Google
    /// Calendar connected in Droppy.
    static var canRead: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
            || GoogleCalendarAuthManager.shared.isConnected
    }

    /// Makes sure Meetings is on and can read, asking whatever has not been
    /// asked. True when it is ready.
    static func ensureOn() async -> Bool {
        if ThunderstormMeetingsSettings.isEnabled {
            if canRead { return true }
            if await requestCalendarAccess() { return true }
            ThunderstormStatus.failure(
                String(localized: "Vela can't read your calendars"),
                openSettings: { openCalendarSettings() }
            )
            return false
        }
        return await turnOn()
    }

    /// Turns Meetings on: Droppy's explanation first, then macOS's question.
    @discardableResult
    static func turnOn() async -> Bool {
        let agreed = await DroppyNativeAlert.confirm(
            title: String(localized: "Show your meetings in Vela?"),
            message: String(localized: "Vela reads the calendars on this Mac to list your meetings and their call links. Nothing leaves your Mac."),
            actionButtonTitle: String(localized: "Continue"),
            style: .informational,
            symbol: "calendar",
            cancelButtonTitle: String(localized: "Not now")
        )
        guard agreed else { return false }
        let granted = await requestCalendarAccess()
        guard granted || GoogleCalendarAuthManager.shared.isConnected else {
            ThunderstormStatus.failure(
                String(localized: "Vela can't read your calendars"),
                openSettings: { openCalendarSettings() }
            )
            return false
        }
        ThunderstormMeetingsSettings.isEnabled = true
        ThunderstormMeetings.shared.reload()
        return true
    }

    /// macOS's calendar question, or System Settings when it was refused
    /// before. True once the calendars can be read.
    static func requestCalendarAccess() async -> Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            return true
        case .notDetermined, .writeOnly:
            let store = EKEventStore()
            let granted: Bool = await withOneShotContinuation { continuation in
                SystemPermissionPromptGate.begin(.calendars)
                store.requestFullAccessToEvents { granted, _ in
                    SystemPermissionPromptGate.end(.calendars)
                    continuation.resume(returning: granted)
                }
            }
            // The request needs its store alive until it answers.
            withExtendedLifetime(store) {}
            NotificationCenter.default.post(
                name: OnboardingPermissionDriver.capabilityDidChangeNotification,
                object: PermissionCapabilityKind.calendars.rawValue
            )
            return granted || EKEventStore.authorizationStatus(for: .event) == .fullAccess
        default:
            openCalendarSettings()
            return false
        }
    }

    /// macOS's camera question the first time; false when it was refused.
    static func requestCameraAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            let granted: Bool = await withOneShotContinuation { continuation in
                SystemPermissionPromptGate.begin(.camera)
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    SystemPermissionPromptGate.end(.camera)
                    continuation.resume(returning: granted)
                }
            }
            NotificationCenter.default.post(
                name: OnboardingPermissionDriver.capabilityDidChangeNotification,
                object: PermissionCapabilityKind.camera.rawValue
            )
            return granted
        default:
            return false
        }
    }

    /// System Settings' Calendars page, with Droppy's guide beside it.
    static func openCalendarSettings() {
        OnboardingPermissionDriver.triggerGrant(for: .calendars, sourceFrameInScreen: .zero)
    }

    /// System Settings' Camera page, with Droppy's guide beside it.
    static func openCameraSettings() {
        OnboardingPermissionDriver.triggerGrant(for: .camera, sourceFrameInScreen: .zero)
    }
}

@MainActor
enum ThunderstormMeetingJoiner {
    /// "Join Next Meeting": the meeting whose card is up, else the next one.
    static func joinNext() async {
        guard await ThunderstormMeetingsAccess.ensureOn() else { return }
        var meeting = ThunderstormMeetings.shared.nextToJoin()
        if meeting == nil {
            // Just turned on: the first read may still be on its way.
            try? await Task.sleep(for: .milliseconds(700))
            meeting = ThunderstormMeetings.shared.nextToJoin()
        }
        guard let meeting else {
            ThunderstormStatus.neutral(String(localized: "No meetings coming up"))
            return
        }
        ThunderstormMeetingLinks.join(meeting)
    }

    /// Whether nobody can be at the Mac to answer: the session is locked,
    /// or the displays sleep. Auto-join waits while this holds.
    static var isUnattended: Bool {
        LockScreenSessionLockProbe.isSessionLocked() == true
            || CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    /// Auto-join, as `meeting` starts.
    static func autoJoin(_ meeting: ThunderstormMeeting) async {
        guard ThunderstormAutoJoinQuestion.canStillAsk(meeting) else { return }
        // The camera check replaces the question: the preview is where the
        // person decides.
        if ThunderstormMeetingsSettings.checksCamera,
           AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
            if await ThunderstormCameraCheck.ask(before: meeting) {
                joinIfNotOver(meeting)
            }
            return
        }
        if ThunderstormMeetingsSettings.autoJoinAsks {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = String(localized: "\(meeting.title) is starting")
            alert.informativeText = meeting.service?.name.map { String(localized: "Join it now with \($0)?") }
                ?? String(localized: "Join it now?")
            alert.droppySymbol = "video.fill"
            alert.addButton(withTitle: String(localized: "Join Meeting"))
            alert.addButton(withTitle: String(localized: "Not now"))
            let response = await ThunderstormAutoJoinQuestion.ask(alert, for: meeting)
            guard response == .alertFirstButtonReturn else { return }
        }
        joinIfNotOver(meeting)
    }

    /// Opens the meeting unless it has ended meanwhile: a question answered
    /// at the last moment never opens a call that is over.
    private static func joinIfNotOver(_ meeting: ThunderstormMeeting) {
        guard Date() < meeting.end, !isUnattended else { return }
        ThunderstormMeetingLinks.join(meeting)
    }
}

/// Auto-join's questions (the plain one and the camera check), which Droppy
/// raises on its own as a meeting starts, so nobody may be there to answer.
/// Each is taken back unanswered (as "Not now") once it is too late to join
/// on time, auto-join's grace after the start or the meeting's end,
/// whichever comes first, and the moment the Mac locks or its displays go to
/// sleep. The camera check's camera stops with it, so its light never stays
/// on over an empty desk, and no stale question waits on the next unlock.
@MainActor
enum ThunderstormAutoJoinQuestion {
    /// The questions up now.
    private static var asking: [NSAlert] = []
    /// Lock and display sleep, followed only while a question is up.
    private static var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    /// When a question about `meeting` is taken back.
    static func deadline(for meeting: ThunderstormMeeting) -> Date {
        min(meeting.start.addingTimeInterval(ThunderstormMeetings.autoJoinGrace), meeting.end)
    }

    /// Whether `meeting` can still be asked about.
    static func canStillAsk(_ meeting: ThunderstormMeeting) -> Bool {
        Date() < deadline(for: meeting) && !ThunderstormMeetingJoiner.isUnattended
    }

    /// Asks `alert` with the safe answer on Return and Escape, and takes it
    /// back at `deadline(for:)`, on lock or on display sleep.
    static func ask(_ alert: NSAlert, for meeting: ThunderstormMeeting) async -> NSApplication.ModalResponse {
        let delay = deadline(for: meeting).timeIntervalSinceNow
        guard delay > 0, !ThunderstormMeetingJoiner.isUnattended else { return .cancel }
        asking.append(alert)
        startWatching()
        let timeout = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            DroppyNativeAlert.withdraw(alert)
        }
        let response = await DroppyNativeAlert.askWithSafeDefault(alert)
        timeout.cancel()
        asking.removeAll { $0 === alert }
        if asking.isEmpty { stopWatching() }
        return response
    }

    private static func withdrawAll() {
        for alert in asking {
            DroppyNativeAlert.withdraw(alert)
        }
    }

    private static func startWatching() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                withMainThreadIsolation {
                    ThunderstormAutoJoinQuestion.withdrawAll()
                }
            }
            observers.append((workspace, token))
        }
        let distributed = DistributedNotificationCenter.default()
        let token = distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                ThunderstormAutoJoinQuestion.withdrawAll()
            }
        }
        observers.append((distributed, token))
    }

    private static func stopWatching() {
        for observer in observers {
            observer.center.removeObserver(observer.token)
        }
        observers = []
    }
}
