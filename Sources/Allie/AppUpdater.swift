import AppKit
import Foundation
import Observation

/// Checks GitHub Releases (`https://github.com/trffffffy/Allie`) for newer versions,
/// downloads the release DMG/ZIP, and updates the running app cleanly.
@Observable
@MainActor
final class AppUpdater {
    static let shared = AppUpdater()

    static let repoURL = URL(string: "https://github.com/trffffffy/Allie")!
    private static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/trffffffy/Allie/releases/latest")!
    private static let releasesPageURL = URL(string: "https://github.com/trffffffy/Allie/releases/latest")!

    struct ReleaseAsset: Decodable, Sendable {
        let name: String
        let browserDownloadURL: URL
        let size: Int64

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
            case size
        }
    }

    struct GitHubRelease: Decodable, Sendable {
        let tagName: String
        let name: String?
        let body: String?
        let htmlURL: URL
        let prerelease: Bool
        let draft: Bool
        let assets: [ReleaseAsset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
            case body
            case htmlURL = "html_url"
            case prerelease
            case draft
            case assets
        }
    }

    struct UpdateInfo: Equatable, Sendable {
        let version: String
        let title: String
        let notes: String
        let htmlURL: URL
        let downloadURL: URL?
        let assetName: String?
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate(version: String)
        case available(UpdateInfo)
        case downloading(progress: Double)
        case installing
        case failed(String)
    }

    var state: State = .idle
    var lastChecked: Date?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var statusText: String {
        switch state {
        case .idle:
            return "Current version: \(currentVersion)"
        case .checking:
            return "Checking GitHub Releases…"
        case .upToDate(let version):
            return "You're up to date (v\(version))."
        case .available(let info):
            return "Allie v\(info.version) is available (you have v\(currentVersion))."
        case .downloading(let progress):
            return "Downloading update… \(Int(progress * 100))%"
        case .installing:
            return "Installing update and relaunching…"
        case .failed(let message):
            return message
        }
    }

    var availableUpdate: UpdateInfo? {
        if case .available(let info) = state { return info }
        return nil
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: true
        default: false
        }
    }

    private init() {}

    func checkForUpdates(silent: Bool = false) async {
        guard !isBusy else { return }
        state = .checking
        do {
            var request = URLRequest(url: Self.latestReleaseAPIURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Allie/\(currentVersion)", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            if http.statusCode == 404 {
                lastChecked = Date()
                state = .upToDate(version: currentVersion)
                return
            }
            guard http.statusCode == 200 else {
                throw NSError(domain: "AllieUpdater", code: http.statusCode,
                              userInfo: [NSLocalizedDescriptionKey: "GitHub returned HTTP \(http.statusCode)."])
            }

            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            lastChecked = Date()
            guard !release.draft, !release.prerelease else {
                state = .upToDate(version: currentVersion)
                return
            }

            let remoteVersion = Self.normalizeVersion(release.tagName)
            guard Self.isNewerVersion(remoteVersion, than: currentVersion) else {
                state = .upToDate(version: currentVersion)
                if !silent {
                    presentUpToDateAlert(version: currentVersion)
                }
                return
            }

            let bestAsset = Self.selectBestAsset(from: release.assets, for: Self.currentArchitecture)
            let info = UpdateInfo(
                version: remoteVersion,
                title: release.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? release.name!
                    : "Allie \(remoteVersion)",
                notes: release.body ?? "",
                htmlURL: release.htmlURL,
                downloadURL: bestAsset?.browserDownloadURL,
                assetName: bestAsset?.name
            )
            state = .available(info)
            presentUpdateAvailableAlert(info)
        } catch {
            if silent {
                state = .idle
            } else {
                state = .failed("Could not check for updates: \(error.localizedDescription)")
            }
        }
    }

    func openReleasesPage() {
        let url = availableUpdate?.htmlURL ?? Self.releasesPageURL
        NSWorkspace.shared.open(url)
    }

    func downloadAndInstall(_ info: UpdateInfo) async {
        guard let downloadURL = info.downloadURL else {
            NSWorkspace.shared.open(info.htmlURL)
            return
        }
        guard !isBusy else { return }

        state = .downloading(progress: 0)
        do {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("AllieUpdate-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let fileName = info.assetName ?? downloadURL.lastPathComponent
            let destURL = tempDir.appendingPathComponent(fileName)

            let delegate = DownloadProgressDelegate { [weak self] progress in
                Task { @MainActor in
                    self?.state = .downloading(progress: progress)
                }
            }
            let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }

            let (downloadedURL, response) = try await session.download(from: downloadURL)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw NSError(domain: "AllieUpdater", code: -1,
                              userInfo: [NSLocalizedDescriptionKey: "Failed to download the release file."])
            }
            try? FileManager.default.removeItem(at: destURL)
            try FileManager.default.moveItem(at: downloadedURL, to: destURL)

            state = .installing
            if destURL.pathExtension.lowercased() == "dmg" {
                try installFromDMG(destURL, version: info.version)
            } else if destURL.pathExtension.lowercased() == "zip" {
                try installFromZIP(destURL, in: tempDir, version: info.version)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([destURL])
                state = .available(info)
            }
        } catch {
            state = .failed("Update failed: \(error.localizedDescription)")
        }
    }

    private func installFromDMG(_ dmgURL: URL, version: String) throws {
        let mountPoint = FileManager.default.temporaryDirectory
            .appendingPathComponent("AllieMount-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)

        let attach = Process()
        attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        attach.arguments = ["attach", dmgURL.path, "-nobrowse", "-readonly", "-mountpoint", mountPoint.path]
        try attach.run()
        attach.waitUntilExit()
        guard attach.terminationStatus == 0 else {
            throw NSError(domain: "AllieUpdater", code: Int(attach.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "Could not mount the downloaded disk image."])
        }

        let appInDMG = mountPoint.appendingPathComponent("Allie.app")
        guard FileManager.default.fileExists(atPath: appInDMG.path) else {
            detachDMG(at: mountPoint)
            NSWorkspace.shared.open(dmgURL)
            state = .upToDate(version: version)
            return
        }

        let currentAppURL = Bundle.main.bundleURL
        guard currentAppURL.pathExtension == "app",
              FileManager.default.isWritableFile(atPath: currentAppURL.deletingLastPathComponent().path) else {
            detachDMG(at: mountPoint)
            NSWorkspace.shared.open(dmgURL)
            state = .idle
            return
        }

        launchRelaunchInstaller(sourceApp: appInDMG, targetApp: currentAppURL, dmgMount: mountPoint)
    }

    private func installFromZIP(_ zipURL: URL, in tempDir: URL, version: String) throws {
        let extractDir = tempDir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-xk", zipURL.path, extractDir.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else {
            throw NSError(domain: "AllieUpdater", code: Int(unzip.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "Could not extract the downloaded archive."])
        }

        let appInZIP = extractDir.appendingPathComponent("Allie.app")
        let currentAppURL = Bundle.main.bundleURL
        guard FileManager.default.fileExists(atPath: appInZIP.path),
              currentAppURL.pathExtension == "app",
              FileManager.default.isWritableFile(atPath: currentAppURL.deletingLastPathComponent().path) else {
            NSWorkspace.shared.activateFileViewerSelecting([zipURL])
            state = .idle
            return
        }

        launchRelaunchInstaller(sourceApp: appInZIP, targetApp: currentAppURL, dmgMount: nil)
    }

    private func launchRelaunchInstaller(sourceApp: URL, targetApp: URL, dmgMount: URL?) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let detachCmd = dmgMount.map { "/usr/bin/hdiutil detach \(Self.shellQuote($0.path)) -force >/dev/null 2>&1 || true" } ?? ""
        let script = """
        #!/bin/bash
        set -euo pipefail
        for _ in $(seq 1 50); do
            if ! kill -0 \(pid) 2>/dev/null; then break; fi
            sleep 0.1
        done
        /bin/rm -rf \(Self.shellQuote(targetApp.path))
        /usr/bin/ditto \(Self.shellQuote(sourceApp.path)) \(Self.shellQuote(targetApp.path))
        /usr/bin/xattr -cr \(Self.shellQuote(targetApp.path)) >/dev/null 2>&1 || true
        \(detachCmd)
        /usr/bin/open -n \(Self.shellQuote(targetApp.path))
        """
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("allie-install-\(UUID().uuidString).sh")
        try? script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let runner = Process()
        runner.executableURL = URL(fileURLWithPath: "/bin/bash")
        runner.arguments = [scriptURL.path]
        try? runner.run()
        NSApp.terminate(nil)
    }

    private func detachDMG(at mountPoint: URL) {
        let detach = Process()
        detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        detach.arguments = ["detach", mountPoint.path, "-force"]
        try? detach.run()
        detach.waitUntilExit()
    }

    private func presentUpdateAvailableAlert(_ info: UpdateInfo) {
        let alert = NSAlert()
        alert.messageText = "Allie \(info.version) is available"
        var body = "You are currently running version \(currentVersion)."
        let trimmedNotes = info.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNotes.isEmpty {
            let preview = String(trimmedNotes.prefix(400))
            body += "\n\n\(preview)"
        }
        alert.informativeText = body
        alert.alertStyle = .informational
        alert.addButton(withTitle: info.downloadURL != nil ? "Download & Install" : "Open Release")
        alert.addButton(withTitle: "Later")
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            Task { await downloadAndInstall(info) }
        }
    }

    private func presentUpToDateAlert(version: String) {
        let alert = NSAlert()
        alert.messageText = "You're up to date"
        alert.informativeText = "Allie \(version) is the latest release on GitHub."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    static var currentArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    /// Selects the best release asset for the given architecture (`arm64` or `x86_64`):
    /// prefers an architecture-matching DMG, then a universal DMG, then matching/universal ZIP.
    static func selectBestAsset(from assets: [ReleaseAsset], for arch: String) -> ReleaseAsset? {
        let lowerArch = arch.lowercased()
        let isArm64 = (lowerArch == "arm64" || lowerArch == "silicon" || lowerArch == "apple-silicon")

        let preferredTokens = isArm64
            ? ["applesilicon", "apple-silicon", "apple_silicon", "silicon", "arm64"]
            : ["intel", "x86_64", "x86-64", "x64"]
        let otherTokens = isArm64
            ? ["intel", "x86_64", "x86-64", "x64"]
            : ["applesilicon", "apple-silicon", "apple_silicon", "silicon", "arm64"]

        func matches(_ name: String, tokens: [String]) -> Bool {
            tokens.contains { name.contains($0) }
        }

        func pick(ext: String) -> ReleaseAsset? {
            let candidates = assets.filter { $0.name.lowercased().hasSuffix(ext) }
            if let exact = candidates.first(where: { matches($0.name.lowercased(), tokens: preferredTokens) }) {
                return exact
            }
            if let universal = candidates.first(where: { !matches($0.name.lowercased(), tokens: otherTokens) }) {
                return universal
            }
            return nil
        }

        return pick(ext: ".dmg") ?? pick(ext: ".zip")
    }

    static func normalizeVersion(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        return trimmed
    }

    static func isNewerVersion(_ remote: String, than current: String) -> Bool {
        let rParts = normalizeVersion(remote).split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let cParts = normalizeVersion(current).split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let count = max(rParts.count, cParts.count)
        for index in 0..<count {
            let r = index < rParts.count ? rParts[index] : 0
            let c = index < cParts.count ? cParts[index] : 0
            if r != c { return r > c }
        }
        return false
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }
}

private final class DownloadProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let onProgress: @Sendable (Double) -> Void

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let ratio = min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress(ratio)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}
}
