# Privacy & Performance

## Resource Usage

Allie is built with **Swift, SwiftUI, and AppKit** (no Electron or Chromium).

| Area | Implementation |
| --- | --- |
| **Idle CPU** | Timer, Pomodoro, Music progress, and System Stats UI loops pause when hidden or inactive. |
| **Memory** | Bounded `NSCache` limits for decoded clipboard images (`40` items / `32 MB`) and cached icons. |
| **Battery & Motion** | Coalesced timer tolerances, respects macOS **Low Power Mode**, **Reduce Transparency**, and **Reduce Motion**. |
| **Graphics** | Uses native Apple Liquid Glass (`NSGlassEffectView` on macOS 26+) with no custom Metal glass shaders or desktop screenshot sampling. Solid black when idle. |
| **Binary Footprint** | Release DMG strips debug symbols (`strip -S -x`) and compresses with LZMA (`ULMO`) as a Universal (`arm64` + `x86_64`) binary. |

## Privacy & External Connections

Allie keeps your core workspace data local on your Mac:

- **Local by default**: Clipboard history, Quick Notes, Scratchpad, and extension caches are stored locally on disk.
- **Weather widget**: Connects to the weather API only when the Weather feature is enabled and requests Location permission only when you choose automatic location.
- **Lyrics**: Queries external lyrics services only when fetching lyrics for the currently playing track.
- **AI features (Vela)**: External AI providers are contacted only if you explicitly configure and invoke them.
- **Extensions Store**: Connects to GitHub to fetch the extension catalog and downloadable `.droplet` packages; installed extensions run locally and work offline.
- **Auto-Updates**: Checks `api.github.com/repos/trffffffy/Allie/releases/latest` only when automatic updates are enabled or when you click **Check for Updates…**.
