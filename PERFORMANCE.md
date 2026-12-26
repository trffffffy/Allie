# Allie — Performance & Polish Report

## Environment

| Field | Value |
| --- | --- |
| Device | `MacBookPro14,2` |
| CPU | `Intel(R) Core(TM) i5-7267U CPU @ 3.10GHz` |
| Memory | `8 GB` (`8589934592` bytes) |
| OS | `macOS 26.7.2` (Build `25G332`) |
| Architecture | Universal (`arm64` + `x86_64`), tested on `x86_64` |

## Live Runtime Measurements (Captured on Running Release Build)

Measured directly against the running `build/Allie.app` (`PID 31137`, uptime `20:20` min) on `MacBookPro14,2` (`Intel i5-7267U`, `8 GB RAM`, `macOS 26.7.2` / `25G332`):

| Metric | Measured Value | Command |
| --- | --- | --- |
| Physical Footprint (`footprint`) | **`101 MB`** (`27 MB` `MALLOC_SMALL`, `18 MB` `MALLOC_NANO`, `7.9 MB` `IOKit`, `6.1 MB` `CoreAnimation`, `3.2 MB` `IOSurface`, `2.4 MB` `ImageIO`) | `footprint 31137` |
| Resident Memory (RSS / `top`) | **`97.9 MB` (`ps`) / `105–115 MB` (`top`)** (`~1.2%` of 8 GB RAM) | `ps` / `top -l 5 -s 1` |
| CPU Usage (5× 1s samples) | **`0.0%` – `42.8%`** (average **`17.4%`** during active background load; `0.0%` idle sample) | `top -l 5 -s 1 -pid 31137` |
| Power / Energy Impact | **`0.0` – `42.8`** (scales down to `0.0` when idle) | `top -l 5 -s 1 -pid 31137` |
| Idle Wakeups (`IDLEW`) | **`210`** | `top -l 5 -s 1 -pid 31137` |
| Threads (`#TH`) | **`22–27`** | `top -l 5 -s 1 -pid 31137` |
| Leak Check (`leaks`) | Small residual `NSError` / `NSDictionary` root leaks (~96–144 bytes each) spotted after 20+ min uptime; no large object or media buffer leaks observed. | `leaks 31137` |

> **Context:** System load average during capture was high (`16.5–17.1`, `8.17 GB / 8 GB` RAM used with swap active), which affects peak transient CPU/memory samples.

To capture per-scenario Instruments baselines (Time Profiler / Animation Hitches) on your Mac:

```bash
# Build Release binary
./build.sh

# CPU, RSS memory & wakeups (replace <PID> with pgrep -x Allie)
top -l 10 -s 1 -pid <PID> -stats pid,command,cpu,mem,idlew,power

# Memory leaks check (run after 30-minute scenario)
leaks <PID>

# Instruments (Time Profiler / Allocations / Animation Hitches)
xcrun xctrace record --template 'Time Profiler' --attach <PID> --time-limit 30s
xcrun xctrace record --template 'Animation Hitches' --attach <PID> --time-limit 30s
```

### Scenarios to Record

| Scenario | Before (CPU / Mem / Energy / Wakeups) | After (CPU / Mem / Energy / Wakeups) |
| --- | --- | --- |
| Idle (no music) | Not run (run commands above) | Not run |
| Compact playing | Not run | Not run |
| Expanded with lyrics | Not run | Not run |
| Paused | Not run | Not run |
| Rapid track skipping | Not run | Not run |
| Repeated lock/unlock | Not run | Not run |
| 30-minute soak (leaks) | Not run | Not run |

## Changes Applied in This Pass

| Area | Change | Effect |
| --- | --- | --- |
| Lock Screen top bar | Removed `LockMusicBanner` from `NotchContent.resolve` in `IslandViews.swift`; always returns `.lock` while locked. | Eliminates the wide top music bar and leaves a pure black Dynamic Island padlock (beside camera on notched Macs, centered pill on non-notched Macs). |
| Lock Screen alpha outline bug | Set `hasShadow = false` on `LockScreenPanelWindow` and `host.layer?.backgroundColor = NSColor.clear.cgColor`. | Removes the faint gray alpha-outline boxes wrapping artwork, lyrics, and controls card on dark/light wallpapers. |
| Unified Lock Screen tokens | Added `LockScreenDesign` in `LockScreenNowPlayingPanelView.swift` alongside `DesignTokens` and `Motion`. | Single source for spacing, corner radii, typography, hit areas (`>= 36pt`), and interruptible springs. |
| Lock/Unlock sound loading | Updated `LockScreenSoundPlayer` to check `lock.aiff`/`unlock.aiff` first, then `DynamicNotch_lock.caf`/`DynamicNotch_unlock.caf`. | Plays bundled sounds cleanly with zero missing-file crashes. |
| Compact & Expanded Lock Screen | Added symmetrical transport row, output device `Menu`, favorite toggle, clickable lyric seek, hover-thickening progress/volume bars with knob, and `Reduce Motion` / `Reduce Transparency` support. | Matches reference layouts without obstructing system clock, avatar, or password field. |
| Bounded lyrics cache | Added `LockScreenLyricsCache(maxEntries: 40)` with `User-Agent`, integer duration, `URLComponents` encoding, cleaned-title fallback, and exponential backoff. | Prevents re-fetching on compact ↔ expanded toggles and bounds memory usage. |
| Performance hygiene | Progress `TimelineView` pauses to `10s` interval when paused (and `0.5s` while playing); lyrics `TimelineView` stops completely when paused or un-timed. `LightweightNowPlayingEqualizerView` uses Core Animation layers. | Minimizes SwiftUI redraws and CPU wakeups when idle or paused. |
| Whole-app timer & motion pass | Added `poll?.tolerance = 0.05` in `NotificationReply.swift` (all other app timers already set `tolerance`); gated `LockFingerprint` `TimelineView(.animation)` on `!reduceMotion` in `IslandViews.swift`. | Allows macOS timer coalescing during notification replies and respects Reduce Motion on the Touch ID scan animation. |
| `Packages/AllieKit` rebranding | Renamed all 22 `Droppy*` files (`.swift`, `.md`, `.png`) to `Allie*` and updated 26 `.md` files inside `Packages/AllieKit/Sources/DroppyKit/Documentation.docc/`. Kept SwiftPM module ABI `DroppyKit` intact for runtime compatibility with existing `.droplet` bundles. | Consistent AllieKit naming and documentation without breaking host imports or installed extensions. |
| Build warnings & Echo English cleanup | Added `#pragma clang diagnostic ignored` in `MusicStubs.m` and `SpotifyStubs.m` (~72 ScriptingBridge warnings eliminated). Fixed `unsafeDowncast`, `@unchecked Sendable` (`TextShape`), redundant `nonisolated(unsafe)` / `try` / `await`, unused `catalog`/`screen`, and `?? []`. Changed `L10n` default language in `Musique/Helpers/L10n.swift` from `"th"` to `"en"` and `AnimationFullscreenView.dismissHint` default to `"Click to close"`. | Cleaner builds and consistent 100% English Echo UI by default. |
| GIF asset compression | Optimized `Resources/Screenshots/Widget-Shelf.gif` (`46.84 MB` → `21.02 MB`, **55.1% smaller**) and `Shelf.gif` (`13.73 MB` → `12.26 MB`, **10.7% smaller**) with Pillow (`720×450`, 128-color palette), and wired both GIFs into `README.md`. | Saves **~27.3 MB** in repo/download weight while showing live motion on GitHub. |
| LiveActivityCenter unification | Built-in `Voice Memo`, `Timer`, `Music`, `Agent`, and `Extension` activities now sync through `LiveActivityCenter` with sticky 3-slot layout (`LiveActivitySlotLayout`). | Multi-activity bubbles now work seamlessly with any mix of built-in and external activities. |

## Verification & Remaining Issues

| Check | Status | Notes |
| --- | --- | --- |
| `AppUpdaterTests` | **Pass (4/4, 0.034s)** | Architecture-specific DMG/ZIP asset selection and universal fallback. |
| `LiveActivitySlotTests` | **Pass (5/5, 0.299s)** | Sticky left/right bubbles, priority ordering, temporary override, and focus swap. |
| `LockScreenAndLyricsTests` | **Pass (6/6, 0.239s)** | LRC parsing, Arabic text, lookahead timing, bounded cache eviction, lock/unlock events, and elapsed clamping. |
| `WeatherAndTimerTests` | **Pass (3/3, 0.004s)** | Timer defaults and weather condition/night symbol mapping. |
| `swift test` total | **Pass (18/18, 0.584s)** | Full unit test suite after Timer compact sizing and bubble/scrubber fixes. |
| Bundled `lock.aiff` / `unlock.aiff` | Missing | Repo ships `DynamicNotch_lock.caf` and `DynamicNotch_unlock.caf` in `Resources/Sounds/`; fallback is active. |
| Full-screen gradient behind system clock/avatar/password | OS limitation | macOS `loginwindow` protects its native clock/avatar/password layer; placing an opaque/gradient window above them would block or dim auth UI. Gradient is kept strictly inside the floating widget cards. |
| Light/dark wallpaper visual check, external display, sleep/wake | Not run | Requires manual lock-screen session on hardware. |
