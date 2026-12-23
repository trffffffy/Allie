import DroppyKit
//
//  ThunderstormExtensionRuntime.swift
//  Droppy
//
//  What extensions run on, installed only when someone turns extensions on:
//
//  - Node.js. A Node 18 or newer already on the Mac is used as it is;
//    otherwise the current LTS build for this Mac's architecture comes from
//    nodejs.org, checked against the release's published SHA-256 sums.
//  - React and its reconciler, the only packages extensions leave for the
//    host to provide, fetched from the npm registry and checked against the
//    registry's SHA-512 integrity values.
//  - The host script (`ThunderstormExtensionHostScript`) and the utilities
//    an extension may expect next to it (`ThunderstormExtensionUtilsScript`,
//    used only when its bundle does not bring its own).
//
//  Everything lives under `~/Library/Application Support/Droppy/Thunderstorm/
//  Extensions/Runtime`, and Remove takes all of it away again.
//

import Combine
import CryptoKit
import Foundation
import OSLog

@MainActor
final class ThunderstormExtensionRuntime: ObservableObject {
    static let shared = ThunderstormExtensionRuntime()

    enum State: Equatable {
        case notInstalled
        case installing(String)
        case ready
        case failed(String)
    }

    @Published private(set) var state: State = .notInstalled
    /// The Node the runtime runs, once known.
    @Published private(set) var nodeURL: URL?
    /// "Node 24.21.0 (downloaded)" or "Node 22.3.0 (/opt/homebrew/bin/node)".
    @Published private(set) var nodeDescription: String?
    /// "22.3.0", once known.
    @Published private(set) var nodeVersion: String?

    private let log = Logger(subsystem: "app.getdroppy.Droppy", category: "thunderstorm-extensions")

    /// React 18 is what extensions are built against; the reconciler and
    /// scheduler are the versions that ship with it.
    private static let packages: [(name: String, version: String)] = [
        ("react", "18.3.1"),
        ("react-reconciler", "0.29.2"),
        ("scheduler", "0.23.2"),
        ("loose-envify", "1.4.0"),
        ("js-tokens", "4.0.0"),
    ]

    private init() {
        refreshState()
    }

    // MARK: - Paths

    nonisolated static var baseDirectory: URL {
        ThunderstormLibrary.storageDirectory.appendingPathComponent("Extensions", isDirectory: true)
    }

    nonisolated static var runtimeDirectory: URL {
        baseDirectory.appendingPathComponent("Runtime", isDirectory: true)
    }

    nonisolated static var modulesDirectory: URL {
        runtimeDirectory.appendingPathComponent("modules", isDirectory: true)
    }

    nonisolated static var hostScriptURL: URL {
        runtimeDirectory.appendingPathComponent("host.js")
    }

    nonisolated static var utilsScriptURL: URL {
        runtimeDirectory.appendingPathComponent("raycast-utils.js")
    }

    /// Flags Node is started with. Node 20.10 to 22.3 has `WebSocket` behind
    /// a flag; from 22.4 it is on by default, and older versions refuse the
    /// flag, so it is passed only where it exists and is still needed.
    var nodeOptions: [String] {
        guard let nodeVersion else { return [] }
        let parts = nodeVersion.split(separator: ".").compactMap { Int($0) }
        let major = parts.first ?? 0
        let minor = parts.count > 1 ? parts[1] : 0
        let needsFlag = (major == 20 && minor >= 10) || major == 21 || (major == 22 && minor < 4)
        return needsFlag ? ["--experimental-websocket"] : []
    }

    nonisolated private static var downloadedNodeDirectory: URL {
        runtimeDirectory.appendingPathComponent("node", isDirectory: true)
    }

    nonisolated private static var markerURL: URL {
        runtimeDirectory.appendingPathComponent("runtime.json")
    }

    private struct Marker: Codable {
        var nodePath: String
        var nodeVersion: String
        var downloaded: Bool
        var hostScriptVersion: Int
    }

    // MARK: - State

    var isReady: Bool { state == .ready }

    func refreshState() {
        guard let marker = loadMarker(),
              FileManager.default.isExecutableFile(atPath: marker.nodePath),
              modulesInstalled else {
            if case .installing = state { return }
            state = .notInstalled
            nodeURL = nil
            nodeDescription = nil
            nodeVersion = nil
            return
        }
        do {
            try writeHostScriptIfNeeded()
            publishReady(marker)
        } catch {
            state = .failed(error.localizedDescription)
            nodeURL = nil
            nodeDescription = nil
            nodeVersion = nil
        }
    }

    private var modulesInstalled: Bool {
        Self.packages.allSatisfy { package in
            FileManager.default.fileExists(atPath: Self.modulesDirectory
                .appendingPathComponent("node_modules/\(package.name)/package.json").path)
        }
    }

    private func loadMarker() -> Marker? {
        guard let data = try? Data(contentsOf: Self.markerURL) else { return nil }
        return try? JSONDecoder().decode(Marker.self, from: data)
    }

    private func publishReady(_ marker: Marker) {
        nodeURL = URL(fileURLWithPath: marker.nodePath)
        nodeVersion = marker.nodeVersion
        nodeDescription = marker.downloaded
            ? String(localized: "Node \(marker.nodeVersion), installed by Allie")
            : String(localized: "Node \(marker.nodeVersion) at \(marker.nodePath)")
        state = .ready
    }

    private func saveMarker(_ marker: Marker) throws {
        let data = try JSONEncoder().encode(marker)
        try data.write(to: Self.markerURL, options: .atomic)
    }

    private func writeHostScriptIfNeeded() throws {
        try FileManager.default.createDirectory(at: Self.runtimeDirectory, withIntermediateDirectories: true)
        for (source, url) in [
            (ThunderstormExtensionHostScript.source, Self.hostScriptURL),
            (ThunderstormExtensionUtilsScript.source, Self.utilsScriptURL),
        ] {
            let data = Data(source.utf8)
            if let existing = try? Data(contentsOf: url), existing == data { continue }
            try data.write(to: url, options: .atomic)
        }
    }

    // MARK: - Install

    /// Installs everything extensions need. Safe to call again: what is
    /// already in place is kept.
    func install() async {
        if case .installing = state { return }
        state = .installing(String(localized: "Looking for Node…"))
        do {
            try FileManager.default.createDirectory(at: Self.runtimeDirectory, withIntermediateDirectories: true)
            let node = try await resolveNode()
            state = .installing(String(localized: "Installing React…"))
            try await installPackages()
            let marker = Marker(
                nodePath: node.url.path,
                nodeVersion: node.version,
                downloaded: node.downloaded,
                hostScriptVersion: ThunderstormExtensionHostScript.version
            )
            try writeHostScriptIfNeeded()
            try saveMarker(marker)
            publishReady(marker)
            log.notice("Extension runtime ready: node \(node.version, privacy: .public)")
        } catch {
            log.error("Extension runtime install failed: \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
        }
    }

    /// Removes the runtime. Installed extensions stay; they need it again.
    func remove() {
        try? FileManager.default.removeItem(at: Self.runtimeDirectory)
        state = .notInstalled
        nodeURL = nil
        nodeDescription = nil
        nodeVersion = nil
    }

    // MARK: - Node

    private struct ResolvedNode {
        let url: URL
        let version: String
        let downloaded: Bool
    }

    private func resolveNode() async throws -> ResolvedNode {
        if let existing = await Self.findInstalledNode() {
            return existing
        }
        state = .installing(String(localized: "Downloading Node…"))
        return try await downloadNode()
    }

    /// A Node 18 or newer already on this Mac.
    nonisolated private static func findInstalledNode() async -> ResolvedNode? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var candidates = [
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            home + "/.local/bin/node",
            home + "/.volta/bin/node",
            "/usr/bin/node",
        ]
        let nvm = URL(fileURLWithPath: home + "/.nvm/versions/node")
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvm.path) {
            candidates += versions.sorted().reversed().map { nvm.path + "/" + $0 + "/bin/node" }
        }
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            guard let version = await nodeVersion(at: path), majorVersion(of: version) >= 18 else { continue }
            return ResolvedNode(url: URL(fileURLWithPath: path), version: version, downloaded: false)
        }
        return nil
    }

    nonisolated private static func nodeVersion(at path: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = ["--version"]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    process.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(returning: text.hasPrefix("v") ? String(text.dropFirst()) : (text.isEmpty ? nil : text))
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    nonisolated private static func majorVersion(of version: String) -> Int {
        Int(version.split(separator: ".").first ?? "") ?? 0
    }

    private func downloadNode() async throws -> ResolvedNode {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x64"
        #endif
        let (indexData, _) = try await URLSession.shared.data(from: URL(string: "https://nodejs.org/dist/index.json")!)
        guard let releases = try JSONSerialization.jsonObject(with: indexData) as? [[String: Any]],
              let release = releases.first(where: { release in
                  let isLTS = (release["lts"] as? String) != nil
                  let files = release["files"] as? [String] ?? []
                  return isLTS && files.contains("osx-\(architecture)-tar")
              }),
              let tag = release["version"] as? String else {
            throw RuntimeError.message(String(localized: "Could not find a Node.js release for this Mac."))
        }
        let name = "node-\(tag)-darwin-\(architecture)"
        let base = URL(string: "https://nodejs.org/dist/\(tag)/")!
        let (sumsData, _) = try await URLSession.shared.data(from: base.appendingPathComponent("SHASUMS256.txt"))
        let sums = String(decoding: sumsData, as: UTF8.self)
        guard let expected = sums.split(separator: "\n")
            .first(where: { $0.hasSuffix(" \(name).tar.gz") })?
            .split(separator: " ").first.map(String.init) else {
            throw RuntimeError.message(String(localized: "Node.js did not publish a checksum for this download."))
        }

        state = .installing(String(localized: "Downloading Node \(tag)…"))
        let (archive, _) = try await URLSession.shared.download(from: base.appendingPathComponent("\(name).tar.gz"))
        defer { try? FileManager.default.removeItem(at: archive) }
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == expected else {
            throw RuntimeError.message(String(localized: "The Node.js download did not match its checksum."))
        }

        state = .installing(String(localized: "Unpacking Node…"))
        let staged = Self.runtimeDirectory.appendingPathComponent(".node-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staged) }
        try await Self.run("/usr/bin/tar", ["-xzf", archive.path, "-C", staged.path, "--strip-components", "1"])
        let node = staged.appendingPathComponent("bin/node")
        guard FileManager.default.isExecutableFile(atPath: node.path) else {
            throw RuntimeError.message(String(localized: "The Node.js download could not be unpacked."))
        }
        try Task.checkCancellation()
        try Self.publishDirectory(staged, at: Self.downloadedNodeDirectory)
        return ResolvedNode(url: Self.downloadedNodeDirectory.appendingPathComponent("bin/node"), version: String(tag.dropFirst()), downloaded: true)
    }

    // MARK: - Packages

    private func installPackages() async throws {
        let nodeModules = Self.modulesDirectory.appendingPathComponent("node_modules", isDirectory: true)
        try FileManager.default.createDirectory(at: nodeModules, withIntermediateDirectories: true)
        for package in Self.packages {
            try Task.checkCancellation()
            let destination = nodeModules.appendingPathComponent(package.name, isDirectory: true)
            // A manifest can be the first file tar extracted before a failure.
            // Only a receipt written after successful extraction is reusable.
            let receipt = destination.appendingPathComponent(".droppy-install-complete")
            if (try? String(contentsOf: receipt, encoding: .utf8)) == package.version,
               Self.packageMatches(destination, name: package.name, version: package.version) {
                continue
            }
            let metadataURL = URL(string: "https://registry.npmjs.org/\(package.name)/\(package.version)")!
            let (metadataData, _) = try await URLSession.shared.data(from: metadataURL)
            guard let metadata = try JSONSerialization.jsonObject(with: metadataData) as? [String: Any],
                  let dist = metadata["dist"] as? [String: Any],
                  let tarball = (dist["tarball"] as? String).flatMap(URL.init(string:)),
                  let integrity = dist["integrity"] as? String,
                  integrity.hasPrefix("sha512-") else {
                throw RuntimeError.message(String(localized: "Could not find \(package.name) on npm."))
            }
            let (archive, _) = try await URLSession.shared.download(from: tarball)
            defer { try? FileManager.default.removeItem(at: archive) }
            let data = try Data(contentsOf: archive)
            let digest = Data(SHA512.hash(data: data)).base64EncodedString()
            guard "sha512-" + digest == integrity else {
                throw RuntimeError.message(String(localized: "\(package.name) did not match its checksum."))
            }
            let staged = nodeModules.appendingPathComponent(".\(package.name)-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: staged) }
            try await Self.run("/usr/bin/tar", ["-xzf", archive.path, "-C", staged.path, "--strip-components", "1"])
            guard Self.packageMatches(staged, name: package.name, version: package.version) else {
                throw RuntimeError.message(String(localized: "The \(package.name) download could not be unpacked."))
            }
            try Task.checkCancellation()
            try Data(package.version.utf8).write(to: staged.appendingPathComponent(".droppy-install-complete"), options: .atomic)
            try Self.publishDirectory(staged, at: destination)
        }
    }

    nonisolated private static func packageMatches(_ directory: URL, name: String, version: String) -> Bool {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("package.json")),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["name"] as? String == name && object["version"] as? String == version
    }

    /// Stage next to the destination so publishing never exposes half an archive.
    nonisolated private static func publishDirectory(_ staged: URL, at destination: URL) throws {
        let files = FileManager.default
        if files.fileExists(atPath: destination.path) {
            _ = try files.replaceItemAt(destination, withItemAt: staged)
        } else {
            try files.moveItem(at: staged, to: destination)
        }
    }

    // MARK: - Helpers

    enum RuntimeError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self {
            case .message(let message): return message
            }
        }
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = arguments
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    process.waitUntilExit()
                    if process.terminationStatus == 0 {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: RuntimeError.message(String(localized: "Unpacking failed.")))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
