import XCTest
@testable import Allie

final class LockScreenAndLyricsTests: XCTestCase {
    func testLyricsParseSyncedTimestamps() {
        let lrc = """
        [00:12.50] First line
        [00:25.125] Second line
        [01:05] Third line
        """
        let lines = LockScreenLyricsLogic.parse(lrc)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0].text, "First line")
        XCTAssertEqual(lines[0].time ?? -1, 12.5, accuracy: 0.001)
        XCTAssertEqual(lines[1].time ?? -1, 25.125, accuracy: 0.001)
        XCTAssertEqual(lines[2].time ?? -1, 65.0, accuracy: 0.001)
    }

    func testLyricsParsePlainAndArabicText() {
        let plain = """
        [00:10.00] يا ليل يا عين
        Plain chorus line
        """
        let lines = LockScreenLyricsLogic.parse(plain)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].text, "يا ليل يا عين")
        XCTAssertEqual(lines[0].time ?? -1, 10.0, accuracy: 0.001)
        XCTAssertEqual(lines[1].text, "Plain chorus line")
        XCTAssertNil(lines[1].time)
    }

    func testLyricsActiveLineTiming() {
        let lines = [
            LockLyricLine(id: 0, time: 0, text: "Intro"),
            LockLyricLine(id: 1, time: 10, text: "Verse 1"),
            LockLyricLine(id: 2, time: 20, text: "Chorus"),
        ]
        XCTAssertEqual(LockScreenLyricsLogic.activeLineIndex(in: lines, at: 0, lookahead: 0), 0)
        XCTAssertEqual(LockScreenLyricsLogic.activeLineIndex(in: lines, at: 9.85, lookahead: 0.18), 1)
        XCTAssertEqual(LockScreenLyricsLogic.activeLineIndex(in: lines, at: 25, lookahead: 0), 2)
        XCTAssertEqual(LockScreenLyricsLogic.activeLineIndex(in: [], at: 5), 0)
    }

    @MainActor
    func testLyricsCacheStoreAndEviction() {
        let cache = LockScreenLyricsCache(maxEntries: 2)
        let sample = [LockLyricLine(id: 0, time: 1, text: "Line")]
        cache.store(sample, for: "track-a")
        cache.store(sample, for: "track-b")
        XCTAssertEqual(cache.count, 2)
        XCTAssertNotNil(cache.lines(for: "track-a"))

        // Adding a 3rd entry clears the bounded cache.
        cache.store(sample, for: "track-c")
        XCTAssertEqual(cache.count, 1)
        XCTAssertNotNil(cache.lines(for: "track-c"))
        cache.clear()
        XCTAssertEqual(cache.count, 0)
    }

    @MainActor
    func testLockScreenManagerTransitions() {
        final class MockSoundPlayer: LockScreenSoundPlaying {
            var locks = 0
            var unlocks = 0
            func playLock() { locks += 1 }
            func playUnlock() { unlocks += 1 }
        }

        let sounds = MockSoundPlayer()
        let manager = LockScreenManager(soundPlayer: sounds)
        let previousSoundSetting = AppSettings.shared.lockScreenSettings.isSoundEnabled
        AppSettings.shared.lockScreenSettings.isSoundEnabled = true
        defer { AppSettings.shared.lockScreenSettings.isSoundEnabled = previousSoundSetting }

        manager.noteLocked()
        XCTAssertTrue(manager.isLocked)
        XCTAssertEqual(manager.event, .started)
        XCTAssertEqual(sounds.locks, 1)

        // Duplicate lock event must not replay sound.
        manager.noteLocked()
        XCTAssertEqual(sounds.locks, 1)

        // Unlock via biometric skips unlock chime.
        manager.noteUnlocked(byBiometric: true)
        XCTAssertFalse(manager.isLocked)
        XCTAssertTrue(manager.didUnlockWithBiometric)
        XCTAssertEqual(sounds.unlocks, 0)
    }

    @MainActor
    func testMediaControllerElapsedClamping() {
        let media = MediaController()
        media.loadSample(title: "Test Track", artist: "Artist", duration: 100, elapsed: 120, playing: false)
        XCTAssertEqual(media.elapsed(at: .now), 100, accuracy: 0.01)
        media.loadSample(title: "Test Track", artist: "Artist", duration: 100, elapsed: -5, playing: false)
        XCTAssertEqual(media.elapsed(at: .now), 0, accuracy: 0.01)
    }
}
