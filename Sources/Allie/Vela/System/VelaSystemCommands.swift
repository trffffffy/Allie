import DroppyKit
//
//  ThunderstormSystemCommands.swift
//  Droppy
//
//  The Mac's own commands in the launcher: power and lock, quitting every
//  app, the screen saver and the desktop, media keys and the volume, the
//  Trash, appearance, Finder's hidden files, Bluetooth, Wi-Fi, the
//  microphone, notifications, uninstalling an app, and keeping the Mac
//  awake through the Stay Awake droplet.
//
//  Each is a real entry with a stable id (`system.<name>`, and
//  `caffeine.<name>` for the droplet's), so it takes an alias, a hotkey, a
//  favourite, and its own switch on the Search results page. The command
//  catalog lists them (`ThunderstormCommandCatalog.systemCommandDescriptors`)
//  and runs them through `action(for:)` and `runInLauncher(_:)`.
//
//  What asks first: restart, shut down, log out, quit all and force quit,
//  each in the glass dialog over the launcher (`ThunderstormConfirmation`).
//  Return confirms, Escape cancels, and a Cancel leaves the launcher exactly
//  as it was. Empty Trash asks too (always, whatever Finder's own warning
//  says), but the launcher closes first and the question is the shared one
//  in `SystemQuickToggleRunner`, so a Cancel there leaves the launcher
//  closed.
//
//  Dark Mode and hidden files are titled for the change Return makes now
//  ("Turn Off Dark Mode"), like the desktop icons switch. Their ids and
//  their old "Toggle" names as search words stay, so aliases, hotkeys and
//  favourites keep working. The quick-toggle provider tells the catalog to
//  rebuild when either state moves (`ThunderstormQuickToggleProvider`).
//

import AppKit
import Foundation

// MARK: - Asking first

/// A question a command asks before it runs.
struct ThunderstormConfirmationQuestion: Sendable {
    let title: String
    let message: String
    let actionTitle: String
    var isDestructive = false
    var symbolName: String?
}

@MainActor
enum ThunderstormConfirmation {
    private static var isAsking = false

    /// A question is on screen, the launcher's or anyone's.
    static var isQuestionUp: Bool {
        isAsking || DroppyNativeAlert.isAsking
    }

    /// Asks `question` in the glass dialog and runs `perform` on yes. Return
    /// confirms and Escape cancels. With the launcher up the dialog sits over
    /// it and the launcher stays as it was (its text, highlight and screen),
    /// so a Cancel goes straight back to it. One question at a time: a
    /// hotkey held down, or pressed again while it is up, asks nothing more.
    static func ask(_ question: ThunderstormConfirmationQuestion, then perform: @escaping @MainActor () -> Void) {
        guard !isQuestionUp else { return }
        isAsking = true
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = question.title
        alert.informativeText = question.message
        alert.droppySymbol = question.symbolName
        alert.addButton(withTitle: question.actionTitle).hasDestructiveAction = question.isDestructive
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        let controller = ThunderstormWindowController.shared
        let owner = controller.isVisible && !controller.isClosing ? controller.window : nil
        DroppyNativeAlert.present(alert, for: owner) { response in
            isAsking = false
            guard response == .alertFirstButtonReturn else { return }
            perform()
        }
    }

    /// Runs `action` with the launcher out of the way: after it has faded
    /// out when it is up, at once when it is not.
    static func closeLauncher(then action: @escaping @MainActor @Sendable () -> Void) {
        let controller = ThunderstormWindowController.shared
        if controller.isVisible, !controller.isClosing {
            controller.dismissForExternalAction(action)
        } else {
            action()
        }
    }
}

// MARK: - The commands

struct ThunderstormSystemCommand {
    enum Flow {
        /// Runs once the launcher is out of the way.
        case closesLauncher
        /// Runs with the launcher up: it asks first, or opens something
        /// inside the launcher, and closes it itself when it goes ahead.
        case inLauncher
    }

    let id: String
    let title: String
    var subtitle = String(localized: "System")
    let detail: String
    let symbolName: String
    let keywords: [String]
    var rankingBias: Double = 16
    var flow: Flow = .closesLauncher
    let run: @MainActor @Sendable () -> Void

    var descriptor: ThunderstormCommandDescriptor {
        ThunderstormCommandDescriptor(
            id: id,
            title: title,
            subtitle: subtitle,
            detail: detail,
            symbolName: symbolName,
            keywords: keywords,
            rankingBias: rankingBias
        )
    }
}

@MainActor
enum ThunderstormSystemCommands {
    /// The registered screen that lists apps to uninstall.
    static let uninstallerScreenID = "uninstaller"
    static let keepAwakeForID = "caffeine.keepAwakeFor"

    /// Every command available right now, in the launcher's order.
    static func all() -> [ThunderstormSystemCommand] {
        var commands = power() + apps() + screen() + media() + volume() + trash() + switches()
        if isStayAwakeAvailable {
            commands += stayAwake()
        }
        return commands
    }

    static func command(for id: String) -> ThunderstormSystemCommand? {
        guard id.hasPrefix("system.") || id.hasPrefix("caffeine.") else { return nil }
        return all().first { $0.id == id }
    }

    static func descriptors() -> [ThunderstormCommandDescriptor] {
        all().map(\.descriptor)
    }

    /// The command's action for a hotkey, a link or a droplet's launcher:
    /// the launcher is already out of the way or never was up, and a
    /// command that asks first asks on its own.
    static func action(for id: String) -> (@MainActor @Sendable () -> Void)? {
        command(for: id)?.run
    }

    /// Runs a command chosen in the launcher that wants the launcher up
    /// while it starts (it asks first, or opens a screen). False for the
    /// rest, which the catalog runs once the launcher has stepped aside.
    static func runInLauncher(_ id: String) -> Bool {
        if id.hasPrefix("uninstall:") {
            ThunderstormUninstaller.review(appAt: URL(fileURLWithPath: String(id.dropFirst("uninstall:".count))))
            return true
        }
        guard let found = command(for: id), case .inLauncher = found.flow else { return false }
        found.run()
        return true
    }

    // MARK: Power

    private static func power() -> [ThunderstormSystemCommand] {
        [
            ThunderstormSystemCommand(
                id: "system.lock",
                title: String(localized: "Lock Screen"),
                detail: String(localized: "Lock the screen and require your password"),
                symbolName: "lock.fill",
                keywords: aliases(["lock", "lock screen", "lock mac", "screen lock", "secure"]),
                rankingBias: 20,
                run: { ThunderstormSystemActions.lockScreen() }
            ),
            ThunderstormSystemCommand(
                id: "system.sleep",
                title: String(localized: "Sleep"),
                detail: String(localized: "Put your Mac to sleep"),
                symbolName: "moon.fill",
                keywords: aliases(["sleep", "go to sleep", "sleep mac", "suspend"]),
                rankingBias: 20,
                run: { ThunderstormSystemActions.perform(.sleep) }
            ),
            ThunderstormSystemCommand(
                id: "system.logout",
                title: String(localized: "Log Out"),
                detail: String(localized: "Log out of your macOS account"),
                symbolName: "rectangle.portrait.and.arrow.right",
                keywords: aliases(["log out", "logout", "sign out", "signout"]),
                rankingBias: 18,
                flow: .inLauncher,
                run: {
                    ThunderstormConfirmation.ask(ThunderstormConfirmationQuestion(
                        title: String(localized: "Log out of your account?"),
                        message: String(localized: "Open apps are asked to quit first."),
                        actionTitle: String(localized: "Log Out"),
                        symbolName: "rectangle.portrait.and.arrow.right"
                    )) {
                        ThunderstormConfirmation.closeLauncher { ThunderstormSystemActions.perform(.logOut) }
                    }
                }
            ),
            ThunderstormSystemCommand(
                id: "system.restart",
                title: String(localized: "Restart"),
                detail: String(localized: "Restart your Mac"),
                symbolName: "arrow.clockwise.circle.fill",
                keywords: aliases(["restart", "reboot", "restart mac", "reboot mac"]),
                rankingBias: 18,
                flow: .inLauncher,
                run: {
                    ThunderstormConfirmation.ask(ThunderstormConfirmationQuestion(
                        title: String(localized: "Restart your Mac?"),
                        message: String(localized: "Open apps are asked to quit first."),
                        actionTitle: String(localized: "Restart"),
                        symbolName: "arrow.clockwise"
                    )) {
                        ThunderstormConfirmation.closeLauncher { ThunderstormSystemActions.perform(.restart) }
                    }
                }
            ),
            ThunderstormSystemCommand(
                id: "system.shutdown",
                title: String(localized: "Shut Down"),
                detail: String(localized: "Shut down your Mac"),
                symbolName: "power",
                keywords: aliases(["shut down", "shutdown", "power off", "poweroff", "turn off"]),
                rankingBias: 18,
                flow: .inLauncher,
                run: {
                    ThunderstormConfirmation.ask(ThunderstormConfirmationQuestion(
                        title: String(localized: "Shut down your Mac?"),
                        message: String(localized: "Open apps are asked to quit first."),
                        actionTitle: String(localized: "Shut Down"),
                        symbolName: "power"
                    )) {
                        ThunderstormConfirmation.closeLauncher { ThunderstormSystemActions.perform(.shutDown) }
                    }
                }
            ),
        ]
    }

    // MARK: Apps

    private static func apps() -> [ThunderstormSystemCommand] {
        [
            ThunderstormSystemCommand(
                id: "system.quitAll",
                title: String(localized: "Quit All Apps"),
                detail: String(localized: "Quit every app except Finder and Allie"),
                symbolName: "xmark.app.fill",
                keywords: aliases(["quit all", "close all apps", "quit everything"]),
                flow: .inLauncher,
                run: { quitAllAsking() }
            ),
            ThunderstormSystemCommand(
                id: "system.hideAllApps",
                title: String(localized: "Hide All Apps"),
                detail: String(localized: "Hide the windows of every app"),
                symbolName: "eye.slash",
                keywords: aliases(["hide all", "hide apps", "hide windows"]),
                run: { ThunderstormSystemActions.hideAllApplications() }
            ),
            ThunderstormSystemCommand(
                id: "system.uninstallApp",
                title: String(localized: "Uninstall App…"),
                detail: String(localized: "Remove an app and its leftover files"),
                symbolName: "trash.square",
                keywords: aliases(["uninstall", "remove app", "delete app"]),
                flow: .inLauncher,
                run: { ThunderstormUninstaller.chooseApp() }
            ),
            ThunderstormSystemCommand(
                id: "system.ejectAll",
                title: String(localized: "Eject All Disks"),
                detail: String(localized: "Eject every disk and network drive"),
                symbolName: "eject.circle.fill",
                keywords: aliases(["eject all", "unmount"]),
                // Starts with the launcher up so that, with nothing mounted,
                // it can say so there, as Quit All Apps does.
                flow: .inLauncher,
                run: { ejectAllOrSayNothingToEject() }
            ),
        ]
    }

    /// The search lists Eject All Disks whatever is mounted, so Return on it
    /// with no disk to eject used to close the launcher and do nothing at
    /// all. Now the launcher stays and the pill says why; a hotkey or a link
    /// gets the same message in the notch.
    private static func ejectAllOrSayNothingToEject() {
        guard !ThunderstormSystemActions.ejectableVolumes().isEmpty else {
            // The Command Center disks tile's own words for the same state,
            // already translated.
            ThunderstormStatus.neutral(String(
                localized: "No external disks",
                comment: "Command Center disks tile: nothing is mounted"
            ))
            return
        }
        ThunderstormConfirmation.closeLauncher {
            ThunderstormSystemActions.ejectAllVolumes()
        }
    }

    private static func quitAllAsking() {
        guard !ThunderstormSystemActions.appsToQuitAll().isEmpty else {
            ThunderstormStatus.neutral(String(localized: "No apps to quit"))
            return
        }
        ThunderstormConfirmation.ask(ThunderstormConfirmationQuestion(
            title: String(localized: "Quit all apps?"),
            message: String(localized: "Every open app quits except Finder and Allie. Apps with unsaved changes ask first."),
            actionTitle: String(localized: "Quit All"),
            symbolName: "xmark.app"
        )) {
            ThunderstormConfirmation.closeLauncher {
                _ = ThunderstormSystemActions.quitAllApplications()
            }
        }
    }

    // MARK: Screen

    private static func screen() -> [ThunderstormSystemCommand] {
        let isDark = SystemQuickToggle.darkMode.isOn
        return [
            ThunderstormSystemCommand(
                id: "system.screenSaver",
                title: String(localized: "Start Screen Saver"),
                detail: String(localized: "Start the screen saver"),
                symbolName: "sparkles.tv",
                keywords: aliases(["screen saver", "screensaver"]),
                run: { SystemQuickToggleRunner.perform(.screenSaver) }
            ),
            ThunderstormSystemCommand(
                id: "system.showDesktop",
                title: String(localized: "Show Desktop"),
                detail: String(localized: "Move every window aside to show the desktop"),
                symbolName: "menubar.dock.rectangle",
                keywords: aliases(["desktop", "show desktop"]),
                run: { ThunderstormSystemActions.showDesktop() }
            ),
            ThunderstormSystemCommand(
                id: "system.toggleDarkMode",
                title: SystemQuickToggle.darkMode.commandTitle(isOn: isDark),
                detail: SystemQuickToggle.darkMode.commandDetail(isOn: isDark),
                symbolName: "circle.lefthalf.filled",
                keywords: aliases(["dark mode", "light mode", "appearance", "theme", "Toggle Dark Mode"]),
                run: { SystemQuickToggleRunner.perform(.darkMode) }
            ),
            ThunderstormSystemCommand(
                id: "system.toggleStageManager",
                title: String(localized: "Toggle Stage Manager"),
                detail: String(localized: "Turn Stage Manager on or off"),
                symbolName: "squares.leading.rectangle",
                keywords: aliases(["stage manager", "stage"]),
                run: { ThunderstormSystemToggles.toggleStageManager() }
            ),
            ThunderstormSystemCommand(
                id: "system.dismissNotifications",
                title: String(localized: "Dismiss Notifications"),
                detail: String(localized: "Close the notifications on screen"),
                symbolName: "bell.slash",
                keywords: aliases(["clear notifications", "close notifications", "notifications"]),
                run: { ThunderstormSystemToggles.dismissNotifications() }
            ),
        ]
    }

    // MARK: Media and volume

    private static func media() -> [ThunderstormSystemCommand] {
        [
            ThunderstormSystemCommand(
                id: "system.playPause",
                title: String(localized: "Play or Pause"),
                detail: String(localized: "Play or pause what is playing"),
                symbolName: "playpause.fill",
                keywords: aliases(["play", "pause", "music", "media"]),
                run: { ThunderstormSystemActions.playPause() }
            ),
            ThunderstormSystemCommand(
                id: "system.nextTrack",
                title: String(localized: "Next Track"),
                detail: String(localized: "Skip to the next track"),
                symbolName: "forward.fill",
                keywords: aliases(["next", "skip", "next song"]),
                run: { ThunderstormSystemActions.nextTrack() }
            ),
            ThunderstormSystemCommand(
                id: "system.previousTrack",
                title: String(localized: "Previous Track"),
                detail: String(localized: "Go back to the previous track"),
                symbolName: "backward.fill",
                keywords: aliases(["previous", "previous song"]),
                run: { ThunderstormSystemActions.previousTrack() }
            ),
        ]
    }

    private static func volume() -> [ThunderstormSystemCommand] {
        var commands = [
            ThunderstormSystemCommand(
                id: "system.toggleMute",
                title: String(localized: "Toggle Mute"),
                detail: String(localized: "Mute or unmute the sound"),
                symbolName: "speaker.slash.fill",
                keywords: aliases(["mute", "unmute", "sound off"]),
                run: { ThunderstormSystemActions.toggleMute() }
            ),
            ThunderstormSystemCommand(
                id: "system.volumeUp",
                title: String(localized: "Volume Up"),
                detail: String(localized: "Turn the volume up by five percent"),
                symbolName: "speaker.plus.fill",
                keywords: aliases(["louder", "volume up", "increase volume"]),
                run: { ThunderstormSystemActions.changeVolume(by: ThunderstormSystemActions.volumeStep) }
            ),
            ThunderstormSystemCommand(
                id: "system.volumeDown",
                title: String(localized: "Volume Down"),
                detail: String(localized: "Turn the volume down by five percent"),
                symbolName: "speaker.minus.fill",
                keywords: aliases(["quieter", "volume down", "decrease volume"]),
                run: { ThunderstormSystemActions.changeVolume(by: -ThunderstormSystemActions.volumeStep) }
            ),
        ]
        let volumeWord = String(localized: "volume")
        for level in [0, 25, 50, 75, 100] {
            let fraction = Float(level) / 100
            let percent = ThunderstormSystemActions.percentText(fraction)
            commands.append(ThunderstormSystemCommand(
                id: "system.volume\(level)",
                title: String(localized: "Set Volume to \(percent)"),
                detail: String(localized: "Set the output volume"),
                symbolName: level == 0 ? "speaker.fill" : "speaker.wave.2.fill",
                keywords: deduplicated(["\(volumeWord) \(level)", "volume \(level)", percent, "\(level)%"]),
                rankingBias: 14,
                run: { ThunderstormSystemActions.setVolume(fraction) }
            ))
        }
        return commands
    }

    // MARK: Trash

    private static func trash() -> [ThunderstormSystemCommand] {
        [
            ThunderstormSystemCommand(
                id: "system.openTrash",
                title: String(localized: "Open Trash"),
                detail: String(localized: "Show the Trash in Finder"),
                symbolName: "trash",
                keywords: aliases(["trash", "bin"]),
                run: { ThunderstormSystemActions.openTrash() }
            ),
            ThunderstormSystemCommand(
                id: "system.emptyTrash",
                title: String(localized: "Empty Trash"),
                detail: String(localized: "Permanently delete what is in the Trash"),
                symbolName: "trash.slash",
                keywords: aliases(["empty trash", "empty bin", "clear trash"]),
                // The launcher steps aside; the glass dialog always asks
                // first, with what is in the Trash, and never deletes for
                // good without that question (`SystemQuickToggleRunner`).
                run: { SystemQuickToggleRunner.perform(.emptyTrash) }
            ),
        ]
    }

    // MARK: Switches

    private static func switches() -> [ThunderstormSystemCommand] {
        let showsHiddenFiles = SystemQuickToggle.hiddenFiles.isOn
        return [
            ThunderstormSystemCommand(
                id: "system.toggleHiddenFiles",
                title: SystemQuickToggle.hiddenFiles.commandTitle(isOn: showsHiddenFiles),
                detail: SystemQuickToggle.hiddenFiles.commandDetail(isOn: showsHiddenFiles),
                symbolName: "eye.trianglebadge.exclamationmark",
                keywords: aliases(["hidden files", "show hidden files", "dotfiles", "Toggle Hidden Files"]),
                run: { SystemQuickToggleRunner.perform(.hiddenFiles) }
            ),
            ThunderstormSystemCommand(
                id: "system.toggleBluetooth",
                title: String(localized: "Toggle Bluetooth"),
                detail: String(localized: "Turn Bluetooth on or off"),
                symbolName: "dot.radiowaves.left.and.right",
                keywords: aliases(["bluetooth"]),
                run: { ThunderstormSystemToggles.toggleBluetooth() }
            ),
            ThunderstormSystemCommand(
                id: "system.toggleWiFi",
                title: String(localized: "Toggle Wi-Fi"),
                detail: String(localized: "Turn Wi-Fi on or off"),
                symbolName: "wifi",
                keywords: aliases(["wifi", "wi-fi", "wireless"]),
                run: { ThunderstormSystemToggles.toggleWiFi() }
            ),
            ThunderstormSystemCommand(
                id: "system.toggleMicrophone",
                title: String(localized: "Toggle Microphone"),
                detail: String(localized: "Mute or unmute your microphone"),
                symbolName: "mic.slash.fill",
                keywords: aliases(["mic", "microphone", "mute microphone"]),
                run: { ThunderstormSystemToggles.toggleMicrophone() }
            ),
        ]
    }

    // MARK: Stay Awake

    /// The Stay Awake droplet is installed and not removed.
    private static var isStayAwakeAvailable: Bool {
        !ExtensionType.caffeine.isRemoved && ExtensionType.caffeine.isInstalledInSystem
    }

    private static func stayAwake() -> [ThunderstormSystemCommand] {
        [
            ThunderstormSystemCommand(
                id: "caffeine.toggle",
                title: String(localized: "Keep Mac Awake"),
                subtitle: String(localized: "Stay Awake"),
                detail: String(localized: "Turn Stay Awake on or off"),
                symbolName: "cup.and.saucer.fill",
                keywords: aliases(["awake", "keep awake", "caffeine", "prevent sleep"]),
                run: { toggleStayAwake() }
            ),
            ThunderstormSystemCommand(
                id: keepAwakeForID,
                title: String(localized: "Keep Mac Awake for…"),
                subtitle: String(localized: "Stay Awake"),
                detail: String(localized: "Keep your Mac awake for a set time"),
                symbolName: "timer",
                keywords: aliases(["awake for", "keep awake for", "caffeine"]),
                run: {
                    // A hotkey or a link without a time: the panel asks.
                    guard let request = keepAwakeRequest() else { return }
                    ThunderstormWindowController.shared.presentArguments(request, standalone: true)
                }
            ),
        ]
    }

    /// The mode the droplet's own settings chose (Display, System only, Lid
    /// closed).
    private static var stayAwakeMode: CaffeineMode {
        let raw = UserDefaults.standard.string(forKey: AppPreferenceKey.caffeineMode) ?? PreferenceDefault.caffeineMode
        return CaffeineMode(rawValue: raw) ?? .displayOnly
    }

    private static func toggleStayAwake() {
        let mode = stayAwakeMode
        Task { @MainActor in
            let manager = CaffeineManager.shared
            if manager.isActive {
                _ = await manager.deactivateWithAuthorization()
            } else if !(await manager.activate(duration: .indefinite, mode: mode)) {
                ThunderstormStatus.failure(String(localized: "Stay Awake could not start."))
            }
        }
    }

    /// "Keep Mac Awake for…": a dropdown of the droplet's own durations.
    static func keepAwakeRequest() -> ThunderstormArgumentRequest? {
        guard isStayAwakeAvailable else { return nil }
        let durations = CaffeineDuration.minutePresets + CaffeineDuration.hourPresets
        let options = durations.map { ThunderstormArgument.Option(title: $0.displayName, value: $0.id) }
        let mode = stayAwakeMode
        return ThunderstormArgumentRequest(
            commandID: keepAwakeForID,
            title: String(localized: "Keep Mac Awake for…"),
            symbolName: "timer",
            arguments: [
                ThunderstormArgument(
                    id: "duration",
                    placeholder: String(localized: "Duration"),
                    // No preset: a hotkey or a link opens the bar to choose,
                    // rather than starting a time nobody picked.
                    kind: .dropdown(options)
                ),
            ],
            actionTitle: String(localized: "Keep Awake")
        ) { values in
            let chosen = values["duration"]
            guard let duration = (CaffeineDuration.minutePresets + CaffeineDuration.hourPresets)
                .first(where: { $0.id == chosen }) else { return }
            Task { @MainActor in
                if !(await CaffeineManager.shared.activate(duration: duration, mode: mode)) {
                    ThunderstormStatus.failure(String(localized: "Stay Awake could not start."))
                }
            }
        }
    }

    // MARK: - Registration

    /// Registers what apps and the Mac's commands add to the launcher: the
    /// app rows' ⌘K actions, the uninstaller's screens, the Stay Awake time
    /// field, and a group of their own on the Shortcuts page.
    static func register() {
        ThunderstormAppActions.register()
        ThunderstormUninstaller.register()
        ThunderstormArguments.registerResolver { result in
            guard result.commandID == keepAwakeForID else { return nil }
            return keepAwakeRequest()
        }
        // "Uninstall App…" from its hotkey or a link opens the chooser on its
        // own, and the hotkey pressed again closes it.
        ThunderstormEntryRunner.register(entryIDPrefix: ThunderstormEntryID.command("system.uninstallApp")) { _, run in
            if run.origin == .hotkey,
               !ThunderstormSearchSources.shared.allowsHotkey(forCommandID: "system.uninstallApp") {
                return false
            }
            ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormSystemCommands.uninstallerScreenID)
            return true
        }
        ThunderstormHotkeyCatalog.registerCommandGroup(
            prefix: "system.",
            id: "systemCommands",
            title: String(localized: "System commands"),
            order: 25
        )
    }

    // MARK: - Helpers

    /// A command's search words in the Mac's language and in English.
    private static func aliases(_ resources: [LocalizedStringResource]) -> [String] {
        deduplicated(resources.map { String(localized: $0) } + resources.map(\.key))
    }

    private static func deduplicated(_ aliases: [String]) -> [String] {
        var seen = Set<String>()
        return aliases.filter { alias in
            let normalized = ThunderstormStringUtilities.normalized(alias)
            return !normalized.isEmpty && seen.insert(normalized).inserted
        }
    }
}
