import DroppyKit
//
//  ThunderstormSpaces.swift
//  Droppy
//
//  Previous Space and Next Space, off until switched on in Thunderstorm's
//  Window management settings.
//
//  macOS has no public way to switch Spaces, and Droppy ships no private
//  call that could crash on the next release. These commands press the
//  shortcut Mission Control already answers to, "Move left a space" and
//  "Move right a space", the way the user set them in System Settings,
//  Keyboard, Keyboard Shortcuts, Mission Control (⌃← and ⌃→ unless
//  changed). When that shortcut is switched off there, the command says so
//  and offers the settings page instead of doing nothing. The switch plays
//  macOS's own Space animation (a fade with Reduce Motion on).
//
//  Moving a window to another Space is not offered: the only public route
//  is holding a synthetic click on the window's title bar while switching,
//  which moves the pointer and fails on windows without a standard title
//  bar.
//

import AppKit
import Carbon.HIToolbox
import Foundation

@MainActor
enum ThunderstormSpaces {
    /// One of Mission Control's shortcuts, as System Settings holds it.
    struct Shortcut: Sendable, Equatable {
        let keyCode: CGKeyCode
        let flags: CGEventFlags
        let isEnabled: Bool
    }

    /// "Move left a space" and "Move right a space" in
    /// `com.apple.symbolichotkeys`.
    nonisolated private static let moveLeftID = 79
    nonisolated private static let moveRightID = 81
    /// Control plus the function bit macOS stores for arrow keys.
    nonisolated private static let defaultMask: UInt64 = 0x840000

    /// The shortcut for moving one Space left (`forward` false) or right.
    /// Synchronizes another app's preferences domain: Settings reads it off
    /// the main thread.
    nonisolated static func shortcut(forward: Bool) -> Shortcut {
        let id = forward ? moveRightID : moveLeftID
        let fallback = Shortcut(
            keyCode: CGKeyCode(forward ? kVK_RightArrow : kVK_LeftArrow),
            flags: CGEventFlags(rawValue: defaultMask),
            isEnabled: true
        )
        var table: [String: Any]?
        let domain = "com.apple.symbolichotkeys" as CFString
        // Another app's preferences domain: fenced, like every foreign read.
        let completed = DroppyExceptionFence.guarding("ThunderstormSpaces.read") {
            CFPreferencesAppSynchronize(domain)
            table = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain) as? [String: Any]
        }
        guard completed, let entry = table?[String(id)] as? [String: Any] else { return fallback }
        if let flag = entry["enabled"] as? NSNumber, !flag.boolValue {
            return Shortcut(keyCode: fallback.keyCode, flags: fallback.flags, isEnabled: false)
        }
        guard let value = entry["value"] as? [String: Any],
              let parameters = value["parameters"] as? [Any],
              parameters.count >= 3,
              let keyCode = (parameters[1] as? NSNumber)?.intValue,
              let mask = (parameters[2] as? NSNumber)?.uint64Value else { return fallback }
        // 65535 is "no key".
        guard keyCode != 65535, let key = CGKeyCode(exactly: keyCode) else {
            return Shortcut(keyCode: fallback.keyCode, flags: fallback.flags, isEnabled: false)
        }
        return Shortcut(keyCode: key, flags: CGEventFlags(rawValue: mask), isEnabled: true)
    }

    /// Whether both shortcuts are on, for Settings. Blocking (see
    /// `shortcut(forward:)`): never from a view's body.
    nonisolated static var areShortcutsEnabled: Bool {
        shortcut(forward: false).isEnabled && shortcut(forward: true).isEnabled
    }

    static func switchSpace(forward: Bool) {
        guard ThunderstormWindowSettings.spacesEnabled else { return }
        guard ThunderstormWindowAccess.isGranted() else { return }
        let missionControl = Self.shortcut(forward: forward)
        guard missionControl.isEnabled else {
            ThunderstormStatus.failure(forward
                ? String(localized: "Turn on Move right a space in Keyboard Shortcuts, Mission Control.")
                : String(localized: "Turn on Move left a space in Keyboard Shortcuts, Mission Control.")) {
                openMissionControlShortcuts()
            }
            return
        }
        post(missionControl)
    }

    static func openMissionControlShortcuts() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?KeyboardShortcuts") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Presses the shortcut once. A private event source, so keys the
    /// user is still holding (the hotkey that ran this) do not join it.
    private static func post(_ shortcut: Shortcut) {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: false) else {
            ThunderstormStatus.failure(String(localized: "The Space could not be switched."))
            return
        }
        source.localEventsSuppressionInterval = 0
        // Keep the bits a real arrow key carries (function, keypad) and add
        // the shortcut's modifiers.
        down.flags = down.flags.union(shortcut.flags)
        up.flags = up.flags.union(shortcut.flags)
        let relevant = NSEvent.ModifierFlags(rawValue: UInt(shortcut.flags.rawValue))
            .intersection([.command, .option, .control, .shift])
        GlobalHotKey.suppressTriggers(keyCode: Int(shortcut.keyCode), modifiers: relevant.rawValue, for: 0.6)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
