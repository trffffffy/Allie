import AppKit
import AVFoundation
import Foundation

protocol LockScreenSoundPlaying: AnyObject {
    func playLock()
    func playUnlock()
}

final class InactiveLockScreenSoundPlayer: LockScreenSoundPlaying {
    func playLock() {}
    func playUnlock() {}
}

/// Plays the lock/unlock chimes (copied from DynamicNotch) or a user-chosen audio file.
final class LockScreenSoundPlayer: LockScreenSoundPlaying {
    enum Asset: String {
        case lock = "DynamicNotch_lock"
        case unlock = "DynamicNotch_unlock"

        var candidates: [(name: String, ext: String)] {
            switch self {
            case .lock: [("lock", "aiff"), ("DynamicNotch_lock", "caf")]
            case .unlock: [("unlock", "aiff"), ("DynamicNotch_unlock", "caf")]
            }
        }
    }

    private let bundle: Bundle
    private var players: [Asset: AVAudioPlayer] = [:]
    private var customPlayers: [Asset: AVAudioPlayer] = [:]
    private var customPlayerURLs: [Asset: URL] = [:]

    init(bundle: Bundle = .main) {
        self.bundle = bundle
    }

    func playLock() { play(.lock) }
    func playUnlock() { play(.unlock) }

    private func play(_ asset: Asset) {
        guard let player = customPlayerIfAvailable(for: asset) ?? player(for: asset) else { return }
        player.stop()
        player.currentTime = 0
        player.prepareToPlay()
        player.play()
    }

    private func settings() -> LockScreenSettings { AppSettings.shared.lockScreenSettings }

    private func player(for asset: Asset) -> AVAudioPlayer? {
        if let cached = players[asset] { return cached }
        guard let url = soundURL(for: asset) else { return nil }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.prepareToPlay()
            players[asset] = player
            return player
        } catch {
            return nil
        }
    }

    private func customPlayerIfAvailable(for asset: Asset) -> AVAudioPlayer? {
        guard let url = customSoundURL(for: asset) else {
            customPlayers[asset] = nil
            customPlayerURLs[asset] = nil
            return nil
        }
        if customPlayerURLs[asset] == url, let cached = customPlayers[asset] { return cached }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.prepareToPlay()
            customPlayers[asset] = player
            customPlayerURLs[asset] = url
            return player
        } catch {
            customPlayers[asset] = nil
            customPlayerURLs[asset] = nil
            return nil
        }
    }

    private func customSoundURL(for asset: Asset) -> URL? {
        let kind: LockScreenCustomSoundKind = asset == .lock ? .lock : .unlock
        guard let path = settings().customSoundPath(for: kind) else { return nil }
        let url = URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func soundURL(for asset: Asset) -> URL? {
        let subdirectories: [String?] = [nil, "Sounds", "Resources", "Resources/Sounds"]
        for candidate in asset.candidates {
            for subdirectory in subdirectories {
                if let url = bundle.url(forResource: candidate.name, withExtension: candidate.ext, subdirectory: subdirectory) {
                    return url
                }
            }
            let fileName = "\(candidate.name).\(candidate.ext)"
            var urls: [URL] = []
            if let executable = bundle.executableURL?.deletingLastPathComponent() {
                urls.append(executable.appendingPathComponent("Sounds/\(fileName)"))
                urls.append(executable.appendingPathComponent(fileName))
                urls.append(executable.appendingPathComponent("../Resources/Sounds/\(fileName)"))
                urls.append(executable.appendingPathComponent("../../../Resources/Sounds/\(fileName)"))
            }
            if let resourceURL = bundle.resourceURL {
                urls.append(resourceURL.appendingPathComponent("Sounds/\(fileName)"))
                urls.append(resourceURL.appendingPathComponent(fileName))
            }
            urls.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Resources/Sounds/\(fileName)"))
            for url in urls where FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }
}
