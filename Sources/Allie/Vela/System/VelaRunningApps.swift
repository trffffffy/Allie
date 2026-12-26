import DroppyKit
//
//  ThunderstormRunningApps.swift
//  Droppy
//
//  Which applications are running, by bundle path: read once with one walk
//  of the running processes, then kept current by watching NSWorkspace's
//  list of running applications. Asking a process for its bundle URL is a
//  Launch Services round trip that AppKit does not cache for every process,
//  so a walk per search or per open was the expensive way to answer a
//  question that changes only when an app starts or quits. Kept current,
//  only a process that just started is ever asked.
//
//  The list is watched through key-value observing, not the launch and quit
//  notifications: those are never posted for menu bar apps (`LSUIElement`)
//  or background apps, so one of those quitting stayed "running" for good
//  (its row kept its dot, ⌘K kept offering Quit).
//
//  The launcher's rows draw their running dot from here, each through its
//  own small object (`ThunderstormRunningFlag`), so an app launching or
//  quitting redraws that one dot and leaves the list alone.
//

import AppKit
import Combine

/// Whether one application is running, for the one row dot that draws it.
@MainActor
final class ThunderstormRunningFlag: ObservableObject {
    @Published fileprivate(set) var isRunning: Bool

    fileprivate init(isRunning: Bool) {
        self.isRunning = isRunning
    }
}

@MainActor
final class ThunderstormRunningApps {
    static let shared = ThunderstormRunningApps()

    /// Each running process's bundle path. Nil until first asked for.
    private var pathsByPID: [pid_t: String]?
    /// Running processes that have no bundle path, so each is asked once.
    private var pathlessPIDs: Set<pid_t> = []
    private var cachedPaths: Set<String>?
    private var flags: [String: ThunderstormRunningFlag] = [:]
    private var runningApplicationsObservation: NSKeyValueObservation?

    private init() {}

    /// An off droplet has no process-list observation or cached running state.
    func stop() {
        runningApplicationsObservation?.invalidate()
        runningApplicationsObservation = nil
        pathsByPID = nil
        pathlessPIDs.removeAll()
        cachedPaths = nil
        for flag in flags.values where flag.isRunning { flag.isRunning = false }
    }

    /// Every running application's standardized bundle path.
    var paths: Set<String> {
        guard ThunderstormWindowController.isOn else { return [] }
        if let cachedPaths { return cachedPaths }
        let paths = Set(seededPathsByPID().values)
        cachedPaths = paths
        return paths
    }

    /// The standardized bundle path of a running process, if it has one.
    func path(forProcess pid: pid_t) -> String? {
        seededPathsByPID()[pid]
    }

    /// The flag a row's dot observes for the application at `path`.
    func flag(forPath path: String) -> ThunderstormRunningFlag {
        _ = seededPathsByPID()
        if let flag = flags[path] { return flag }
        let flag = ThunderstormRunningFlag(isRunning: paths.contains(path))
        flags[path] = flag
        return flag
    }

    /// The one walk, the first time anything asks. The list is watched from
    /// the same moment, so nothing that starts after it is missed.
    private func seededPathsByPID() -> [pid_t: String] {
        guard ThunderstormWindowController.isOn else { return [:] }
        if let pathsByPID { return pathsByPID }
        if runningApplicationsObservation == nil {
            runningApplicationsObservation = Self.observeRunningApplications()
        }
        pathsByPID = [:]
        reconcile()
        return pathsByPID ?? [:]
    }

    /// Formed outside the main actor, so the observation's callout carries
    /// no executor check. AppKit changes the list on the main run loop; a
    /// change reported from anywhere else hops there first.
    ///
    /// The list changes on every app and helper launch or quit anywhere on
    /// the Mac, and each change used to re-walk the whole list (bridging
    /// every `NSRunningApplication` and reading `isTerminated` on each), so a
    /// Mac busy with builds or agents paid that walk a few times a second
    /// while Droppy sat idle. The change itself already says which apps came
    /// and went, so an insertion or a removal applies just those; anything
    /// else, or a change that does not carry its objects, still reconciles
    /// in full.
    nonisolated private static func observeRunningApplications() -> NSKeyValueObservation {
        NSWorkspace.shared.observe(\.runningApplications, options: [.old, .new]) { _, change in
            let delta: RunningApplicationsDelta
            switch change.kind {
            case .insertion:
                if let inserted = change.newValue {
                    delta = .launched(inserted.map(\.processIdentifier))
                } else {
                    delta = .unknown
                }
            case .removal:
                if let removed = change.oldValue {
                    delta = .quit(removed.map(\.processIdentifier))
                } else {
                    delta = .unknown
                }
            default:
                delta = .unknown
            }
            if Thread.isMainThread {
                withMainThreadIsolation { ThunderstormRunningApps.shared.apply(delta) }
            } else {
                DispatchQueue.main.async {
                    withMainThreadIsolation { ThunderstormRunningApps.shared.apply(delta) }
                }
            }
        }
    }

    /// What one change of the running-application list says happened, as
    /// process identifiers (Sendable, unlike the apps themselves).
    private enum RunningApplicationsDelta: Sendable {
        case launched([pid_t])
        case quit([pid_t])
        case unknown
    }

    /// Applies one list change. Only a process not seen before is asked for
    /// its bundle path, exactly as `reconcile()` does.
    private func apply(_ delta: RunningApplicationsDelta) {
        guard var paths = pathsByPID else { return }
        var changed = Set<String>()
        switch delta {
        case .unknown:
            reconcile()
            return
        case .quit(let pids):
            for pid in pids {
                pathlessPIDs.remove(pid)
                if let path = paths.removeValue(forKey: pid) {
                    changed.insert(path)
                }
            }
        case .launched(let pids):
            for pid in pids where paths[pid] == nil && !pathlessPIDs.contains(pid) {
                guard let application = NSRunningApplication(processIdentifier: pid),
                      !application.isTerminated else { continue }
                if let path = application.bundleURL?.standardizedFileURL.path {
                    paths[pid] = path
                    changed.insert(path)
                } else {
                    pathlessPIDs.insert(pid)
                }
            }
        }
        guard !changed.isEmpty else { return }
        commit(paths, changed: changed)
    }

    /// Brings the paths in line with the processes running now. Only a
    /// process not seen before is asked for its bundle path; everything else
    /// is process identifiers, which AppKit already holds.
    private func reconcile() {
        guard var paths = pathsByPID else { return }
        var running = Set<pid_t>()
        var changed = Set<String>()
        for application in NSWorkspace.shared.runningApplications where !application.isTerminated {
            let pid = application.processIdentifier
            running.insert(pid)
            guard paths[pid] == nil, !pathlessPIDs.contains(pid) else { continue }
            if let path = application.bundleURL?.standardizedFileURL.path {
                paths[pid] = path
                changed.insert(path)
            } else {
                pathlessPIDs.insert(pid)
            }
        }
        let gone = paths.filter { !running.contains($0.key) }
        for (pid, path) in gone {
            paths.removeValue(forKey: pid)
            changed.insert(path)
        }
        pathlessPIDs.formIntersection(running)
        guard !changed.isEmpty else { return }
        commit(paths, changed: changed)
    }

    /// Stores the new paths and updates the dots of the bundles that changed.
    private func commit(_ paths: [pid_t: String], changed: Set<String>) {
        pathsByPID = paths
        cachedPaths = nil
        // Another copy of the same bundle may still run.
        let runningPaths = Set(paths.values)
        for path in changed {
            guard let flag = flags[path] else { continue }
            let isRunning = runningPaths.contains(path)
            if flag.isRunning != isRunning { flag.isRunning = isRunning }
        }
    }
}
