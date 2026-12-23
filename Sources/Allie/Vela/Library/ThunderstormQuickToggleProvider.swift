import DroppyKit
//
//  ThunderstormQuickToggleProvider.swift
//  Droppy
//
//  The Mac's quick switches the launcher's own system commands do not cover,
//  as launcher commands: desktop icons and display sleep. Each is a command
//  like any other (found by name, pinnable, ranked by use), titled for the
//  change Return makes now: "Show Desktop Icons" while they are hidden.
//  Dark Mode, hidden files, Empty Trash and the screen saver are already
//  system commands (`ThunderstormSystemCommands`), which run the same
//  `SystemQuickToggleRunner`, so they are not listed twice.
//
//  The catalog caches its commands, so this provider tells it to rebuild
//  whenever a switch's state moves: a theme change, Finder coming back from
//  a restart, a switch Droppy flipped itself. A change none of those announce
//  is caught by the first search of the launcher's next open: the state is
//  read from the preferences once per open, never on every keystroke. All of
//  it is notifications; nothing polls.
//

import AppKit
import Combine
import Foundation

@MainActor
final class ThunderstormQuickToggleProvider: ThunderstormLibraryProvider {
    static let shared = ThunderstormQuickToggleProvider()
    let commandPrefix = "systemToggle"

    /// The switches listed here; the rest are system commands.
    static let toggles: [SystemQuickToggle] = [.desktopIcons, .sleepDisplays]

    /// The states the catalog's cached commands were titled for. Nil until
    /// the catalog asks, and again once it has been told to rebuild.
    private var describedState: SystemQuickToggle.Snapshot?
    private var observers: [NSObjectProtocol] = []
    private var presentationObserver: AnyCancellable?
    /// Set when the launcher opens; the first search after it reads the
    /// switches' state once.
    private var needsStateCheck = true

    private init() {
        presentationObserver = ThunderstormWindowController.shared.palette.presentations
            .sink { _ in ThunderstormQuickToggleProvider.shared.needsStateCheck = true }
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                ThunderstormQuickToggleProvider.shared.rebuildIfStateMoved()
            }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { notification in
            let launched = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard launched?.bundleIdentifier == SystemQuickToggleState.finderBundleIdentifier else { return }
            withMainThreadIsolation {
                ThunderstormQuickToggleProvider.shared.rebuildIfStateMoved()
            }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: SystemQuickToggle.stateDidChange,
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                ThunderstormQuickToggleProvider.shared.rebuildIfStateMoved()
            }
        })
    }

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        let state = SystemQuickToggle.Snapshot.current
        describedState = state
        var descriptors: [ThunderstormCommandDescriptor] = []
        for toggle in Self.toggles where toggle.isAvailable {
            let isOn = state.isOn(toggle)
            descriptors.append(
                ThunderstormCommandDescriptor(
                    id: "\(commandPrefix):\(toggle.rawValue)",
                    title: toggle.commandTitle(isOn: isOn),
                    subtitle: String(localized: "System"),
                    detail: toggle.commandDetail(isOn: isOn),
                    symbolName: toggle.symbolName(isOn: isOn),
                    keywords: toggle.searchKeywords,
                    rankingBias: 20
                )
            )
        }
        return descriptors
    }

    /// No rows of its own for a query. Asked before the catalog reads its
    /// cached commands, which makes it the place to notice a state change no
    /// notification announced, so this search already names the right change.
    /// Once per open: reading the state is three preference reads, one of
    /// them Finder's, too much for every keystroke.
    func queryResults(for query: String) -> [ThunderstormSearchResult] {
        if needsStateCheck {
            needsStateCheck = false
            rebuildIfStateMoved()
        }
        return []
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        guard let toggle = SystemQuickToggle(rawValue: payload(of: commandID)),
              Self.toggles.contains(toggle) else { return nil }
        return {
            SystemQuickToggleRunner.perform(toggle)
        }
    }

    private func rebuildIfStateMoved() {
        guard let describedState, describedState != .current else { return }
        self.describedState = nil
        ThunderstormLibrary.notifyChanged()
    }
}
