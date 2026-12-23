import DroppyKit
//
//  ThunderstormExtensionUpdates.swift
//  Droppy
//
//  Updates for extensions installed from the store: a check against the
//  store's current listing of each one (at launch, every six hours and when
//  the Extensions page opens), what changed (the extension's own changelog),
//  and Update, Update All, or automatic updates when that switch is on.
//  Only extensions from the store update this way; an imported, linked or
//  source-built one keeps its own way.
//

import AppKit
import Combine
import Foundation
import OSLog

@MainActor
final class ThunderstormExtensionUpdates: ObservableObject {
    static let shared = ThunderstormExtensionUpdates()

    /// The newer listing of each installed extension that has one, by
    /// installed id.
    @Published private(set) var available: [String: ThunderstormStoreListing] = [:]
    @Published private(set) var isChecking = false
    @Published private(set) var updating: Set<String> = []
    @Published private(set) var lastChecked: Date?

    private var timer: Timer?
    private var changelogs: [String: String] = [:]
    private let log = Logger(subsystem: "app.getdroppy.Droppy", category: "thunderstorm-extensions")

    private init() {}

    /// From `ThunderstormBootstrap`: a first check a minute after launch,
    /// then every six hours.
    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 6 * 3600, repeats: true) { _ in
            Task { @MainActor in
                await ThunderstormExtensionUpdates.shared.checkAndApply()
            }
        }
        timer.tolerance = 600
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            await ThunderstormExtensionUpdates.shared.checkAndApply()
        }
    }

    private func checkAndApply() async {
        // Nothing asks the store, let alone installs, while Thunderstorm is
        // off or Droppy unlicensed (`isOn` reads both): the timer outlives them.
        guard ThunderstormWindowController.isOn,
              ThunderstormExtensionConfiguration.shared.isEnabled,
              !ThunderstormExtensionStore.shared.installed.isEmpty else { return }
        await check()
        if ThunderstormExtensionConfiguration.shared.updatesAutomatically {
            await updateAll()
        }
    }

    /// Asks the store about every extension installed from it.
    func check() async {
        guard !isChecking else { return }
        isChecking = true
        defer {
            isChecking = false
            lastChecked = Date()
        }
        var found: [String: ThunderstormStoreListing] = [:]
        for installedExtension in ThunderstormExtensionStore.shared.installed where !installedExtension.isDevelopment {
            guard let installedListing = installedExtension.listing,
                  let current = try? await ThunderstormExtensionStore.shared.currentListing(for: installedListing),
                  installedListing.isOlder(than: current) else { continue }
            found[installedExtension.id] = current
        }
        available = found
    }

    /// What changed, from the extension's changelog: the newest entries.
    func changelog(for listing: ThunderstormStoreListing) async -> String? {
        if let cached = changelogs[listing.id] { return cached }
        guard let url = listing.changelogURL,
              let fetched = try? await URLSession.shared.data(from: url),
              (fetched.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let text = String(decoding: fetched.0, as: UTF8.self)
        // The newest few sections are enough to read before updating.
        var kept: [Substring] = []
        var sections = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("## ") {
                sections += 1
                if sections > 3 { break }
            }
            kept.append(line)
        }
        let summary = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        changelogs[listing.id] = summary
        return summary
    }

    func update(_ installedExtension: ThunderstormInstalledExtension) async {
        guard let listing = available[installedExtension.id], !updating.contains(installedExtension.id) else { return }
        updating.insert(installedExtension.id)
        defer { updating.remove(installedExtension.id) }
        await ThunderstormExtensionStore.shared.install(listing)
        if ThunderstormExtensionStore.shared.lastError == nil {
            available[installedExtension.id] = nil
            log.notice("Updated extension \(installedExtension.id, privacy: .public)")
        }
    }

    func updateAll() async {
        for installedExtension in ThunderstormExtensionStore.shared.installed where available[installedExtension.id] != nil {
            await update(installedExtension)
        }
    }
}
