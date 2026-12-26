import DroppyKit
//
//  ThunderstormSystemProviders.swift
//  Droppy
//
//  The user's Apple Shortcuts, run from Thunderstorm. The other things it
//  finds on the Mac itself live beside it: open windows
//  (`ThunderstormWindowSwitcher.swift`), the menus of the app behind the
//  launcher (`ThunderstormMenuSearch.swift`), the keyboard input sources
//  (`ThunderstormInputSources.swift`) and the dictionary
//  (`ThunderstormDictionary.swift`).
//

import AppKit
import Foundation

// MARK: - Apple Shortcuts

/// Every shortcut in the Shortcuts app, run from Thunderstorm. The list comes
/// from the `shortcuts` command line tool macOS ships, refreshed in the
/// background at most once a minute.
@MainActor
final class ThunderstormAppleShortcutsProvider: ThunderstormLibraryProvider {
    static let shared = ThunderstormAppleShortcutsProvider()
    let commandPrefix = "shortcut"

    private var names: [String] = []
    private var loadedAt: Date?
    private var isLoading = false

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        refreshIfStale()
        return names.map { name in
            ThunderstormCommandDescriptor(
                id: "shortcut:\(name)",
                title: name,
                subtitle: String(localized: "Shortcut"),
                detail: String(localized: "Run this shortcut"),
                symbolName: "square.2.layers.3d",
                keywords: ["shortcut", "shortcuts"],
                rankingBias: 30
            )
        }
    }

    func queryResults(for query: String) -> [ThunderstormSearchResult] {
        // "Shortcut name text": run it with the text as its input.
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let lower = trimmed.lowercased()
        return names.compactMap { name in
            guard lower.hasPrefix(name.lowercased() + " ") else { return nil }
            let input = String(trimmed.dropFirst(name.count)).trimmingCharacters(in: .whitespaces)
            guard !input.isEmpty else { return nil }
            let encoded = input.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? input
            return .libraryCommand(
                id: "shortcut:\(name)|\(encoded)",
                title: "\(name): \(input)",
                subtitle: String(localized: "Shortcut"),
                symbolName: "square.2.layers.3d",
                score: 2400
            )
        }
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        let parts = payload(of: commandID).split(separator: "|", maxSplits: 1).map(String.init)
        let name = parts[0]
        let input = parts.count > 1 ? (parts[1].removingPercentEncoding ?? parts[1]) : nil
        return {
            Task.detached(priority: .userInitiated) {
                Self.run(name: name, input: input)
            }
        }
    }

    private func refreshIfStale() {
        if let loadedAt, Date().timeIntervalSince(loadedAt) < 60 { return }
        guard !isLoading else { return }
        isLoading = true
        Task.detached(priority: .utility) {
            let names = Self.listShortcuts()
            await MainActor.run {
                let provider = ThunderstormAppleShortcutsProvider.shared
                provider.isLoading = false
                provider.loadedAt = Date()
                if provider.names != names {
                    provider.names = names
                    ThunderstormLibrary.notifyChanged()
                }
            }
        }
    }

    nonisolated private static func listShortcuts() -> [String] {
        let output = runTool(["list"])
        return output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    nonisolated private static func run(name: String, input: String?) {
        guard let input else {
            _ = runTool(["run", name])
            return
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("thunderstorm-shortcut-input-\(UUID().uuidString).txt")
        try? input.write(to: file, atomically: true, encoding: .utf8)
        _ = runTool(["run", name, "--input-path", file.path])
        try? FileManager.default.removeItem(at: file)
    }

    nonisolated private static func runTool(_ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
