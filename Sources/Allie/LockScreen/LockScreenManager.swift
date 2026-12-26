import AppKit
import Foundation
import Observation

enum LockScreenEvent: Equatable {
    case started, stopped
}

/// Coordinates the lock screen presentation: lock/unlock transitions (with the same timing as
/// DynamicNotch's engine), lock chimes, and unlock-by-Touch-ID hand-off.
@MainActor
@Observable
final class LockScreenManager {
    static let shared = LockScreenManager()
    static let didChange = Notification.Name("Allie.LockScreenManager.didChange")

    private(set) var isLocked = false
    private(set) var isPreparingLock = false
    private(set) var isLockIdle = true
    private(set) var didUnlockWithBiometric = false
    var event: LockScreenEvent?

    var isTransitioning: Bool { isLocked || isPreparingLock || !isLockIdle }
    var isShowingLockPresentation: Bool { isLocked || isPreparingLock }

    @ObservationIgnored private let soundPlayer: LockScreenSoundPlaying
    @ObservationIgnored private let unlockCollapseDelay: TimeInterval = 0.82
    @ObservationIgnored private let idleResetDelay: TimeInterval = 0.82
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var unlockWorkItem: DispatchWorkItem?
    @ObservationIgnored private var hasStarted = false

    init(soundPlayer: LockScreenSoundPlaying? = nil) {
        self.soundPlayer = soundPlayer ?? LockScreenSoundPlayer()
    }

    func startMonitoring() {
        guard !hasStarted else { return }
        hasStarted = true

        let distributed = DistributedNotificationCenter.default()
        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply(lockState: true) }
        })
        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply(lockState: false) }
        })

        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleSessionDidResignActive() }
        })
        observers.append(workspace.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleSessionDidBecomeActive() }
        })
    }

    func stopMonitoring() {
        guard hasStarted else { return }
        hasStarted = false
        unlockWorkItem?.cancel()
        unlockWorkItem = nil
        let distributed = DistributedNotificationCenter.default()
        let workspace = NSWorkspace.shared.notificationCenter
        observers.forEach {
            distributed.removeObserver($0)
            workspace.removeObserver($0)
        }
        observers.removeAll()
    }

    /// Called by the notch when the sensor reports a fingerprint match on the lock screen: the
    /// unlock sound is skipped and the presentation collapses straight away.
    func handleBiometricUnlock() {
        didUnlockWithBiometric = true
        unlockWorkItem?.cancel()
        unlockWorkItem = nil
        isPreparingLock = false
        isLocked = false
        isLockIdle = false
        event = .stopped
        notifyChanged()

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isLockIdle = true
            self.notifyChanged()
        }
        unlockWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.25, execute: work)
    }

    /// Mirrors the lock screen state even if the distributed notifications were missed (e.g. the
    /// panel controller's own observers fired first).
    func noteLocked() { apply(lockState: true) }
    func noteUnlocked(byBiometric: Bool) {
        if byBiometric { handleBiometricUnlock() } else { apply(lockState: false) }
    }

    private func handleSessionDidResignActive() {
        didUnlockWithBiometric = false
        guard !isLocked else { return }
        unlockWorkItem?.cancel()
        unlockWorkItem = nil
        isPreparingLock = true
        isLockIdle = false
        notifyChanged()
    }

    private func handleSessionDidBecomeActive() {
        if isLocked {
            apply(lockState: false)
            return
        }
        if isPreparingLock {
            isPreparingLock = false
            notifyChanged()
        }
        guard unlockWorkItem == nil else { return }
        if !isLockIdle {
            isLockIdle = true
            notifyChanged()
        }
    }

    private func apply(lockState locked: Bool) {
        guard isLocked != locked else { return }
        unlockWorkItem?.cancel()
        unlockWorkItem = nil

        if locked {
            didUnlockWithBiometric = false
            if AppSettings.shared.lockScreenSettings.isSoundEnabled { soundPlayer.playLock() }
            isPreparingLock = false
            isLocked = true
            isLockIdle = false
            event = .started
            notifyChanged()
            return
        }

        if didUnlockWithBiometric {
            isLocked = false
            isPreparingLock = false
            if unlockWorkItem == nil { isLockIdle = true }
            event = .stopped
            notifyChanged()
            return
        }

        if AppSettings.shared.lockScreenSettings.isSoundEnabled { soundPlayer.playUnlock() }
        isLocked = false
        isPreparingLock = false
        isLockIdle = false
        notifyChanged()

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.event = .stopped
            self.isLockIdle = true
            self.notifyChanged()
        }
        unlockWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(unlockCollapseDelay, idleResetDelay), execute: work)
    }

    private func notifyChanged() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
