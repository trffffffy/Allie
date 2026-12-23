import DroppyKit
//
//  ThunderstormSystemToggles.swift
//  Droppy
//
//  The Mac's switches the launcher flips itself: Stage Manager, Bluetooth,
//  Wi-Fi, the microphone, and the notifications on screen. Each says what it
//  changed in the status line, and each asks for the permission it needs the
//  first time it is used, never before: Bluetooth, and Accessibility
//  (dismissing notifications).
//
//  Dark Mode, hidden files, desktop icons, Empty Trash, the screen saver and
//  display sleep are Droppy's shared quick toggles (`SystemQuickToggle`,
//  `SystemQuickToggleRunner`), the same ones the Action Ring flips, so they
//  are not here.
//

import AppKit
import ApplicationServices
import CoreAudio
import CoreBluetooth
import CoreWLAN
import Foundation

@MainActor
enum ThunderstormSystemToggles {
    // MARK: - Stage Manager

    /// Stage Manager on or off, the setting Control Center's switch writes.
    static func toggleStageManager() {
        let domain = "com.apple.WindowManager" as CFString
        let key = "GloballyEnabled" as CFString
        let isOn = !boolPreference(key, domain: domain, default: false)
        CFPreferencesSetAppValue(key, NSNumber(value: isOn), domain)
        guard CFPreferencesAppSynchronize(domain) else {
            ThunderstormStatus.failure(String(localized: "Stage Manager could not be changed."))
            return
        }
        ThunderstormStatus.success(isOn ? String(localized: "Stage Manager on") : String(localized: "Stage Manager off"))
    }

    private static func boolPreference(_ key: CFString, domain: CFString, default defaultValue: Bool) -> Bool {
        let value = CFPreferencesCopyAppValue(key, domain)
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String { return ["1", "yes", "true"].contains(string.lowercased()) }
        return defaultValue
    }

    // MARK: - Bluetooth

    /// Bluetooth on or off. The first use asks for Bluetooth access (Droppy
    /// already declares why) and switches once it is given.
    static func toggleBluetooth() {
        switch CBManager.authorization {
        case .allowedAlways:
            switchBluetooth()
        case .notDetermined:
            waitForBluetoothAccess()
            BluetoothPermissionRequester.shared.request()
        case .denied, .restricted:
            bluetoothAccessMissing()
        @unknown default:
            bluetoothAccessMissing()
        }
    }

    private static var bluetoothAccessObserver: NSObjectProtocol?
    /// Which wait the minute-long timeout belongs to.
    private static var bluetoothWaitGeneration = 0

    /// Switches once the answer to the Bluetooth question lands; gives up
    /// after a minute without one.
    private static func waitForBluetoothAccess() {
        if let bluetoothAccessObserver {
            NotificationCenter.default.removeObserver(bluetoothAccessObserver)
        }
        bluetoothAccessObserver = NotificationCenter.default.addObserver(
            forName: BluetoothPermissionRequester.authorizationDidChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                let authorization = CBManager.authorization
                guard authorization != .notDetermined else { return }
                ThunderstormSystemToggles.stopWaitingForBluetoothAccess()
                if authorization == .allowedAlways {
                    ThunderstormSystemToggles.switchBluetooth()
                } else {
                    ThunderstormSystemToggles.bluetoothAccessMissing()
                }
            }
        }
        bluetoothWaitGeneration += 1
        let generation = bluetoothWaitGeneration
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(60))
            guard generation == bluetoothWaitGeneration else { return }
            stopWaitingForBluetoothAccess()
        }
    }

    private static func stopWaitingForBluetoothAccess() {
        guard let bluetoothAccessObserver else { return }
        NotificationCenter.default.removeObserver(bluetoothAccessObserver)
        self.bluetoothAccessObserver = nil
    }

    private static func bluetoothAccessMissing() {
        ThunderstormStatus.failure(String(localized: "Allie needs Bluetooth access.")) {
            ThunderstormSystemActions.openPrivacySettings("Privacy_Bluetooth")
        }
    }

    private static func switchBluetooth() {
        guard let power = BluetoothPower.load() else {
            bluetoothCannotSwitch()
            return
        }
        let turnsOn = power.get() == 0
        power.set(turnsOn ? 1 : 0)
        // The setter answers nothing, and a macOS that ignores it (a policy,
        // a missing entitlement) would otherwise get a pill saying the
        // opposite of the truth. The controller takes a moment to power up
        // or down, so the state is read again a few times before it counts
        // as refused.
        Task { @MainActor in
            for _ in 0..<3 {
                try? await Task.sleep(for: .milliseconds(400))
                guard let state = BluetoothPower.load()?.get() else { break }
                if (state != 0) == turnsOn {
                    ThunderstormStatus.success(turnsOn ? String(localized: "Bluetooth on") : String(localized: "Bluetooth off"))
                    return
                }
            }
            bluetoothCannotSwitch()
        }
    }

    /// The switch is not reachable, or did not move: Bluetooth settings
    /// instead, where the user can flip it.
    private static func bluetoothCannotSwitch() {
        ThunderstormStatus.failure(String(localized: "Bluetooth can't be switched from here.")) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// The Bluetooth controller's power switch. IOBluetooth exports it
    /// without declaring it in its headers, so it is looked up at run time,
    /// like the lock command's entry point; nil when this macOS lacks it.
    private nonisolated struct BluetoothPower {
        typealias Getter = @convention(c) () -> Int32
        typealias Setter = @convention(c) (Int32) -> Void

        let get: Getter
        let set: Setter

        static func load() -> BluetoothPower? {
            guard let handle = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_NOW),
                  let getSymbol = dlsym(handle, "IOBluetoothPreferenceGetControllerPowerState"),
                  let setSymbol = dlsym(handle, "IOBluetoothPreferenceSetControllerPowerState") else {
                return nil
            }
            // The framework stays loaded for the life of the process, so the
            // two functions stay valid.
            return BluetoothPower(
                get: unsafeBitCast(getSymbol, to: Getter.self),
                set: unsafeBitCast(setSymbol, to: Setter.self)
            )
        }
    }

    // MARK: - Wi-Fi

    static func toggleWiFi() {
        guard let interface = CWWiFiClient.shared().interface() else {
            ThunderstormStatus.failure(String(localized: "This Mac has no Wi-Fi."))
            return
        }
        let turnsOn = !interface.powerOn()
        do {
            try interface.setPower(turnsOn)
            ThunderstormStatus.success(turnsOn ? String(localized: "Wi-Fi on") : String(localized: "Wi-Fi off"))
        } catch {
            ThunderstormStatus.failure(String(localized: "Wi-Fi could not be switched."))
        }
    }

    // MARK: - Microphone

    /// Mutes the Mac's microphone or turns it back on. With Audio Control on,
    /// this is its "Mute all microphones": every input, held muted while a
    /// meeting app tries to raise it, restored exactly, with the notch
    /// indicator. Otherwise the default input: an input with no mute of its
    /// own is turned all the way down instead, and back up to where it was.
    static func toggleMicrophone() {
        if AudioControlManager.isDropletEnabled {
            let microphones = MicrophoneMuteManager.shared
            microphones.toggle()
            ThunderstormStatus.show(ThunderstormStatusMessage(
                kind: .success,
                title: microphones.isMuted ? String(localized: "Microphones muted") : String(localized: "Microphones on"),
                customSymbolName: microphones.isMuted ? "mic.slash.fill" : "mic.fill"
            ))
            return
        }
        guard let device = MicrophoneInput.defaultDevice() else {
            ThunderstormStatus.failure(String(localized: "No microphone is connected."))
            return
        }
        guard let isMuted = MicrophoneInput.toggle(device) else {
            ThunderstormStatus.failure(String(localized: "This microphone can't be muted from here."))
            return
        }
        ThunderstormStatus.show(ThunderstormStatusMessage(
            kind: .success,
            title: isMuted ? String(localized: "Microphone muted") : String(localized: "Microphone on"),
            customSymbolName: isMuted ? "mic.slash.fill" : "mic.fill"
        ))
    }

    private nonisolated enum MicrophoneInput {
        /// Where the level before a volume-only mute is kept, so a relaunch
        /// in between still brings it back.
        static let levelBeforeMuteKey = "thunderstormMicrophoneLevelBeforeMute"

        static func defaultDevice() -> AudioObjectID? {
            var device = AudioObjectID(kAudioObjectUnknown)
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var size = UInt32(MemoryLayout<AudioObjectID>.size)
            let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
            guard status == noErr, device != kAudioObjectUnknown else { return nil }
            return device
        }

        /// Flips the input's mute, or its level when it has no mute. The new
        /// state, or nil when neither can be written.
        static func toggle(_ device: AudioObjectID) -> Bool? {
            var muteAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            if isSettable(device, &muteAddress) {
                var muted: UInt32 = 0
                var size = UInt32(MemoryLayout<UInt32>.size)
                guard AudioObjectGetPropertyData(device, &muteAddress, 0, nil, &size, &muted) == noErr else { return nil }
                var next: UInt32 = muted == 0 ? 1 : 0
                guard AudioObjectSetPropertyData(device, &muteAddress, 0, nil, size, &next) == noErr else { return nil }
                return next == 1
            }

            var levelAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            guard isSettable(device, &levelAddress) else { return nil }
            var level: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            guard AudioObjectGetPropertyData(device, &levelAddress, 0, nil, &size, &level) == noErr else { return nil }
            let defaults = UserDefaults.standard
            var next: Float32
            if level > 0.001 {
                defaults.set(Double(level), forKey: levelBeforeMuteKey)
                next = 0
            } else {
                let stored = defaults.object(forKey: levelBeforeMuteKey) as? Double ?? 0.75
                next = Float32(max(0.05, min(1, stored)))
            }
            guard AudioObjectSetPropertyData(device, &levelAddress, 0, nil, size, &next) == noErr else { return nil }
            return next <= 0.001
        }

        private static func isSettable(_ device: AudioObjectID, _ address: inout AudioObjectPropertyAddress) -> Bool {
            guard AudioObjectHasProperty(device, &address) else { return false }
            var settable: DarwinBoolean = false
            return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
        }
    }

    // MARK: - Notifications

    /// Closes the notifications on screen: banners, alerts and stacks, as
    /// their own Close and Clear All do. Needs Accessibility, asked for the
    /// first time this runs.
    static func dismissNotifications() {
        guard AXIsProcessTrusted() else {
            let asked = PermissionManager.shared.requestAccessibility(context: .userInitiated)
            if !asked {
                ThunderstormStatus.failure(String(localized: "Allie needs Accessibility to dismiss notifications.")) {
                    PermissionManager.shared.openAccessibilitySettings()
                }
            }
            return
        }
        guard let host = NSRunningApplication.runningApplications(
            withBundleIdentifier: NotificationDismissal.hostBundleIdentifier
        ).first else {
            ThunderstormStatus.neutral(String(localized: "No notifications on screen"))
            return
        }
        let hostPID = host.processIdentifier
        Task { @MainActor in
            let dismissed = await NotificationDismissal.dismissAll(hostPID: hostPID)
            if dismissed > 0 {
                ThunderstormStatus.success(String(localized: "Notifications dismissed"))
            } else {
                ThunderstormStatus.neutral(String(localized: "No notifications on screen"))
            }
        }
    }

    /// Walks Notification Center's interface for cards that offer Close or
    /// Clear All, and uses them. Every step is a message to another process
    /// that can wait half a second, so each pass runs on navigation's own
    /// queue (`ThunderstormNavigationWork`), never on the main thread or the
    /// cooperative pool, and the pause between passes is a task sleep that
    /// holds no thread.
    private nonisolated enum NotificationDismissal {
        static let hostBundleIdentifier = "com.apple.notificationcenterui"

        /// The action names a card's Close and a stack's Clear All carry,
        /// in Notification Center's own language and in English.
        struct ActionNames: Sendable {
            let close: Set<String>
            let clearAll: Set<String>
        }

        /// What one pass found and closed.
        struct Pass: Sendable {
            let found: Int
            let dismissed: Int
        }

        static func actionNames() -> ActionNames {
            let bundle = Bundle(path: "/System/Library/CoreServices/NotificationCenter.app")
            func names(for key: String) -> Set<String> {
                var names: Set<String> = ["Name:" + key]
                if let localized = bundle?.localizedString(forKey: key, value: key, table: "Localizable") {
                    names.insert("Name:" + localized)
                }
                return names
            }
            return ActionNames(close: names(for: "Close"), clearAll: names(for: "Clear All"))
        }

        /// Closing a stack can show the next one: a few passes, with a
        /// moment between them for Notification Center to redraw.
        static func dismissAll(hostPID: pid_t) async -> Int {
            let names = await ThunderstormNavigationWork.run { actionNames() }
            var dismissed = 0
            for pass in 0..<4 {
                if pass > 0 {
                    try? await Task.sleep(for: .milliseconds(200))
                }
                let result = await ThunderstormNavigationWork.run { dismissPass(hostPID: hostPID, names: names) }
                dismissed += result.dismissed
                guard result.found > 0 else { break }
            }
            return dismissed
        }

        /// One pass: every Close and Clear All on screen, used. Blocking.
        private static func dismissPass(hostPID: pid_t, names: ActionNames) -> Pass {
            let application = AXUIElementCreateApplication(hostPID)
            AXUIElementSetMessagingTimeout(application, 0.5)
            var targets: [(element: AXUIElement, action: String)] = []
            var budget = 600
            collect(application, depth: 0, names: names, budget: &budget, into: &targets)
            var dismissed = 0
            for target in targets.reversed() {
                let result = AXUIElementPerformAction(target.element, target.action as CFString)
                if result == .success || result == .cannotComplete { dismissed += 1 }
            }
            return Pass(found: targets.count, dismissed: dismissed)
        }

        private static func collect(
            _ element: AXUIElement,
            depth: Int,
            names: ActionNames,
            budget: inout Int,
            into targets: inout [(element: AXUIElement, action: String)]
        ) {
            guard depth <= 12, budget > 0 else { return }
            budget -= 1

            var actionNames: CFArray?
            if AXUIElementCopyActionNames(element, &actionNames) == .success,
               let actions = actionNames as? [String] {
                func label(_ action: String) -> String {
                    action.components(separatedBy: "\n").first ?? action
                }
                // A stack's Clear All before its cards' Close.
                if let action = actions.first(where: { names.clearAll.contains(label($0)) })
                    ?? actions.first(where: { names.close.contains(label($0)) }) {
                    targets.append((element, action))
                    return
                }
            }

            var children: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
                  let elements = children as? [AXUIElement] else { return }
            for child in elements {
                collect(child, depth: depth + 1, names: names, budget: &budget, into: &targets)
            }
        }
    }
}
