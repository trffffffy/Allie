import DroppyKit
//
//  ThunderstormExtensionBackground.swift
//  Droppy
//
//  No-view commands that run on their own: on the interval their manifest
//  declares, once background refresh is on for them (running the command
//  once turns it on, as does the switch on its extension's page), and when
//  another command or a link launches them in the background.
//
//  - Never more often than once a minute, whatever the manifest asks.
//  - A run that fails waits longer before the next one, doubling up to a
//    day, and a run that works puts the interval back.
//  - A background run has no window: it never shows a toast or a HUD,
//    never asks, never opens anything (`ThunderstormExtensionSession` in
//    `.detached`). A subtitle it sets shows beside the command's name.
//  - Only while Thunderstorm and extensions are on and the command is.
//

import AppKit
import Combine
import Foundation
import OSLog

@MainActor
final class ThunderstormExtensionBackground: ObservableObject {
    static let shared = ThunderstormExtensionBackground()

    struct RunState: Codable, Equatable {
        var failures = 0
        var lastRun: Date?
        var nextRun: Date?
        var lastError: String?
    }

    /// What each scheduled command did last, by "extension/command".
    @Published private(set) var states: [String: RunState] = [:]

    private static let file = ThunderstormJSONFile<[String: RunState]>(name: "ExtensionBackground.json")
    /// The longest a failing command waits.
    private static let longestWait: TimeInterval = 86_400
    /// A background run that has not finished by now is stopped. A menu bar
    /// command's session gets the same limit (`ThunderstormExtensionMenuBar`).
    static let runLimit: TimeInterval = 120

    private var running: [String: ThunderstormExtensionSession] = [:]
    private var timers: [String: Timer] = [:]
    private var scheduledRuns = Set<String>()
    private var observers: [NSObjectProtocol] = []
    private var isStarted = false
    private let log = Logger(subsystem: "app.getdroppy.Droppy", category: "thunderstorm-extensions")

    private init() {
        states = Self.file.load() ?? [:]
    }

    static func key(_ extensionID: String, _ commandName: String) -> String {
        extensionID + "/" + commandName
    }

    // MARK: - Lifecycle

    /// From `ThunderstormBootstrap`: schedules what should run, and follows
    /// every switch that changes it.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        for name in [
            ThunderstormExtensionConfiguration.didChange,
            ThunderstormLibrary.didChange,
            .extensionStateChanged,
            // A lapsed license stops background runs; a restored one brings
            // them back (`isAllowedToRun`).
            .licensedFeatureGateDidChange,
        ] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                withMainThreadIsolation { ThunderstormExtensionBackground.shared.sync() }
            })
        }
        sync()
    }

    /// Whether background runs may happen at all: Thunderstorm on, which
    /// reads the license gate too (`ThunderstormWindowController.isOn`), and
    /// extensions on.
    private var isAllowedToRun: Bool {
        ThunderstormWindowController.isOn && ThunderstormExtensionConfiguration.shared.isEnabled
    }

    /// The commands that should run in the background now, scheduled; the
    /// others not.
    func sync() {
        var wanted: [String: (ThunderstormInstalledExtension, ThunderstormExtensionManifest.Command, TimeInterval)] = [:]
        let configuration = ThunderstormExtensionConfiguration.shared
        if isAllowedToRun {
            for installedExtension in ThunderstormExtensionStore.shared.installed {
                for command in installedExtension.manifest.commands where (command.mode ?? "view") == "no-view" {
                    guard let interval = command.intervalSeconds,
                          configuration.isCommandEnabled(installedExtension, command),
                          configuration.runsInBackground(installedExtension.id, command.name) else { continue }
                    wanted[Self.key(installedExtension.id, command.name)] = (installedExtension, command, interval)
                }
            }
        }
        for key in Array(timers.keys) where wanted[key] == nil {
            timers.removeValue(forKey: key)?.invalidate()
        }
        for key in Array(running.keys) {
            guard let session = running[key] else { continue }
            if !isAllowedToRun
                || !configuration.isCommandEnabled(session.installedExtension, session.command)
                || (scheduledRuns.contains(key) && wanted[key] == nil) {
                running.removeValue(forKey: key)
                scheduledRuns.remove(key)
                session.stop(immediately: true)
            }
        }
        for (key, entry) in wanted where timers[key] == nil && running[key] == nil {
            schedule(key, entry.0, entry.1, interval: entry.2)
        }
    }

    // MARK: - Running

    /// Runs a no-view command once in the background (`launchCommand`, a
    /// link). A run already under way is not started twice.
    func run(
        _ installedExtension: ThunderstormInstalledExtension,
        _ command: ThunderstormExtensionManifest.Command,
        options: ThunderstormExtensionLaunchOptions = ThunderstormExtensionLaunchOptions(launchType: .background)
    ) {
        let key = Self.key(installedExtension.id, command.name)
        guard running[key] == nil, ThunderstormExtensionRuntime.shared.isReady else { return }
        var options = options
        options.launchType = .background
        let session = ThunderstormExtensionSession(installedExtension: installedExtension, command: command, presentation: .detached)
        running[key] = session
        session.onFinish = { [weak self, weak session] succeeded in
            self?.finished(key, session: session, succeeded: succeeded)
        }
        session.start(options)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.runLimit) { [weak self, weak session] in
            guard let self, let session, self.running[key] === session else { return }
            session.stop(immediately: true)
        }
    }

    /// A user ran a command with an interval: from now on it also runs in
    /// the background.
    func noteUserRun(_ installedExtension: ThunderstormInstalledExtension, _ command: ThunderstormExtensionManifest.Command) {
        guard (command.mode ?? "view") == "no-view", command.intervalSeconds != nil else { return }
        let configuration = ThunderstormExtensionConfiguration.shared
        guard configuration.settings(installedExtension.id, command.name).runsInBackground == nil else { return }
        configuration.setRunsInBackground(true, installedExtension.id, command.name)
    }

    /// Forgets an extension's runs (uninstalled).
    func forget(_ extensionID: String) {
        let prefix = extensionID + "/"
        for key in Array(timers.keys) where key.hasPrefix(prefix) {
            timers.removeValue(forKey: key)?.invalidate()
        }
        for key in Array(running.keys) where key.hasPrefix(prefix) {
            scheduledRuns.remove(key)
            running.removeValue(forKey: key)?.stop(immediately: true)
        }
        let before = states.count
        states = states.filter { !$0.key.hasPrefix(prefix) }
        if states.count != before { Self.file.save(states) }
    }

    private func schedule(
        _ key: String,
        _ installedExtension: ThunderstormInstalledExtension,
        _ command: ThunderstormExtensionManifest.Command,
        interval: TimeInterval
    ) {
        let now = Date()
        let due = states[key]?.nextRun ?? now.addingTimeInterval(min(interval, 60))
        let fireDate = max(due, now.addingTimeInterval(5))
        let extensionID = installedExtension.id
        let commandName = command.name
        let timer = Timer(fire: fireDate, interval: 0, repeats: false) { _ in
            withMainThreadIsolation {
                ThunderstormExtensionBackground.shared.fire(key, extensionID: extensionID, commandName: commandName)
            }
        }
        timer.tolerance = min(interval * 0.1, 30)
        RunLoop.main.add(timer, forMode: .common)
        timers[key] = timer
    }

    private func fire(_ key: String, extensionID: String, commandName: String) {
        timers[key] = nil
        // Off since this was scheduled, by a path that posts nothing (a
        // lapsed license): nothing runs, and nothing is planned again.
        guard isAllowedToRun else {
            sync()
            return
        }
        guard let installedExtension = ThunderstormExtensionStore.shared.installedExtension(id: extensionID),
              let command = installedExtension.manifest.commands.first(where: { $0.name == commandName }) else { return }
        if ThunderstormExtensionRuntime.shared.isReady {
            run(installedExtension, command)
            if running[key] != nil { scheduledRuns.insert(key) }
        }
        // The next one is planned when this one ends; one that could not
        // start waits its interval.
        if running[key] == nil, let interval = command.intervalSeconds {
            var state = states[key] ?? RunState()
            state.nextRun = Date().addingTimeInterval(interval)
            store(state, for: key)
            sync()
        }
    }

    private func finished(_ key: String, session: ThunderstormExtensionSession?, succeeded: Bool) {
        guard let session, running[key] === session else { return }
        running[key] = nil
        scheduledRuns.remove(key)
        var state = states[key] ?? RunState()
        state.lastRun = Date()
        let payload = key.split(separator: "/", maxSplits: 1).map(String.init)
        let interval: TimeInterval = {
            guard payload.count == 2,
                  let installedExtension = ThunderstormExtensionStore.shared.installedExtension(id: payload[0]),
                  let command = installedExtension.manifest.commands.first(where: { $0.name == payload[1] }) else { return 3600 }
            return command.intervalSeconds ?? 3600
        }()
        if succeeded {
            state.failures = 0
            state.lastError = nil
            state.nextRun = Date().addingTimeInterval(interval)
        } else {
            state.failures += 1
            state.lastError = session.failure
            let wait = min(interval * pow(2, Double(state.failures)), Self.longestWait)
            state.nextRun = Date().addingTimeInterval(wait)
            log.error("Background run of \(key, privacy: .public) failed (\(state.failures) in a row)")
        }
        store(state, for: key)
        timers.removeValue(forKey: key)?.invalidate()
        sync()
    }

    private func store(_ state: RunState, for key: String) {
        states[key] = state
        Self.file.save(states)
    }
}
