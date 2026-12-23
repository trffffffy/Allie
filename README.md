<div align="center">

<img src="Resources/icon-512@2x.png" width="128" height="128" alt="Allie App Icon" />

# Allie

**A calm, fast, native Dynamic Island & keyboard-first launcher built for your Mac — and for your comfort.**

Made with ❤️ by **Marwan**

![Platform](https://img.shields.io/badge/macOS-15%2B%20(Liquid%20Glass%20on%2026%2B)-1C1916?style=flat-square&logo=apple&logoColor=F7F3EC)
![Architecture](https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-F5A623?style=flat-square&labelColor=25211D)
![Version](https://img.shields.io/badge/version-1.10-25211D?style=flat-square)
![License](https://img.shields.io/badge/license-GPL--3.0--only-F5A623?style=flat-square&labelColor=25211D)

[Features](#features) • [Lightweight](#lightweight--resource-usage) • [Comparison](#comparison) • [Gallery (`ALLIE_PHOTOS.md`)](ALLIE_PHOTOS.md) • [Building](#building-from-source) • [License](#license--credits)

</div>

---

<div align="center">
  <table>
    <tr>
      <td align="center">
        <img src="Resources/Screenshots/allie-idle.jpg" width="420" alt="Allie Dynamic Island Idle" />
        <br />
        <sub><strong>Quiet Solid Black (Idle)</strong></sub>
      </td>
      <td align="center">
        <img src="Resources/Screenshots/allie-expanded.jpg" width="420" alt="Allie Dynamic Island Expanded" />
        <br />
        <sub><strong>Dynamic Glass (Expanded)</strong></sub>
      </td>
    </tr>
  </table>
</div>

---

## Why Allie?

I built **Allie** with one simple goal in mind: **make your Mac feel effortless, calmer, and genuinely enjoyable to use every single day.**

Everything you reach for dozens of times a day — music, timers, clipboard history, files, notes, system stats, weather, quick actions, and a keyboard-first launcher — lives softly inside your notch (or a sleek floating island) so you can stay in flow without cluttering your screen or chasing windows.

No bloat. No noise. Just thoughtful macOS software crafted with care.

---

## Lightweight & Resource Usage

> **Built to stay invisible in Activity Monitor — not fight for your battery.**

Allie is engineered as a **100% native macOS app** (Swift, SwiftUI, and AppKit) — **no Electron, no Chromium, no background web views, and no screen-capture loops.**

| Area | How Allie keeps usage ultra-low |
| --- | --- |
| **Idle CPU** | Timers and `TimelineView` loops are paused when hidden or not running (Timer, Pomodoro, Music progress, and System Stats only tick when actively visible/running). |
| **Memory** | Bounded `NSCache` limits for decoded clipboard images (`40` items / `32 MB`) and cached app/thumbnail icons so memory never balloons. |
| **Energy & Battery** | Coalesced timer tolerances (`tolerance` set on poll/fullscreen/sync timers), respects macOS **Low Power Mode**, and pauses glass effects automatically when needed. |
| **Graphics** | Uses **native Apple Liquid Glass** (`NSGlassEffectView` on macOS 26+) — zero custom Metal glass shaders, zero desktop screenshot sampling, and solid black when idle. |
| **Binary Footprint** | Release DMG strips debug symbols (`strip -S -x`) and compresses with **LZMA (`ULMO`)** while staying a full **Universal (`arm64` + `x86_64`)** binary. |
| **On-Device Privacy** | Clipboard, Quick Notes, and OCR run locally on your Mac with zero cloud polling. |

---

## Features

Every feature below is labeled as **`Built-in`** (ready out of the box) or **`Extension`** (optional add-on you install from the Extensions store).

### Dynamic Island & Visual System
- **Adaptive Dynamic Island & Notch** `Built-in` — Works on both notched MacBooks and non-notched Macs, staying quiet solid black when idle and smoothly expanding when you interact.
- **Dynamic Glass & Liquid Glass (macOS 26+)** `Built-in` — Supports **Dynamic Glass** (black melting into clear glass), **Liquid Glass**, and **Black**, applied only when expanded. Respects Reduce Transparency, Reduce Motion, and Low Power Mode.
- **Floating Pill Dock** `Built-in` — Compact, synchronized glass switcher pill that follows your Dynamic Glass style (or switches to solid mode independently via *Follow the style*).
- **Universal Binary** `Built-in` — Native support for **both Apple Silicon (`arm64`) and Intel (`x86_64`)** Macs.

### Customizable Widget Shelf & Home
- **Resizable Live Widgets** `Built-in` — Drag, reorder, and resize widgets across a flexible column grid directly in Edit mode.
- **Built-in Widgets** `Built-in` — **Music**, **Calendar**, **Timer & Pomodoro**, **System Stats**, **Clipboard**, plus **App** tiles.

### Everyday Productivity
- **Smart File Shelf** `Built-in` — Drag files to the notch to keep them handy, AirDrop them, `⌘ + Click` to multi-select and Zip (with optional auto-delete), and double-click `.zip` archives to unzip (with optional auto-delete).
- **Now Playing & Audio** `Built-in` — Live playback controls, artwork-matched waveform colors, progress scrubber, elapsed/remaining time, and audio output device switching.
- **Categorized Clipboard History** `Built-in` — Smart filters for **Clipboard**, **Colors**, **Links**, **Images**, **Code**, **Work**, and **Ideas**, with cached thumbnails and quick actions.
- **Scratchpad** `Built-in` — Built-in quick notes editor with bold, italic, underline, lists, alignment, and interactive checkboxes.
- **Timer & Pomodoro** `Built-in` — Interactive snapping ruler scrubber, Focus/Break Pomodoro modes, and synced live countdown inside the notch.
- **Calendar & Reminders** `Built-in` — Upcoming events from EventKit, one-click meeting links (Zoom / Google Meet / Teams), and interactive reminders.

### System & HUDs
- **Custom HUDs** `Built-in` — Clean, native-feeling HUDs for **Volume**, **Display Brightness**, and **Keyboard Backlight** (where supported by hardware), with multiple visual styles.
- **System Status & Alerts** `Built-in` — Minimal or Detailed views for CPU, Memory, Disk, Battery, and Network, plus thermal/overheat alerts.
- **Downloads Tracking** `Built-in` — Live download progress status inside the island.
- **Bluetooth Connection Status** `Built-in` — Quick glance when headphones or accessories connect.
- **Notifications** `Built-in` — Subtle notch presentation for incoming alerts.

### Vela — Integrated Keyboard-First Launcher (`⌥ Option + Space`)
- **Unified Search** `Built-in` — Apps, Spotlight files, aliases, favorites, web searches, quicklinks, and snippets.
- **Calculator & Conversions** `Built-in` — Instant math, unit conversions, and currency conversions.
- **System Commands & Toggles** `Built-in` — Dark Mode, Desktop Icons, Hidden Files, Sleep Displays, Screen Saver, Empty Trash, Volume & Microphone Mute (`CoreAudio`), and **Stay Awake** (`IOPMAssertion`).
- **Capture & Color Picker** `Built-in` — Interactive screenshots (`screencapture`) and HEX color sampling (`NSColorSampler`).
- **Quick Notes & Obsidian Vault** `Built-in` — Local JSON quick notes plus Markdown vault indexing and `obsidian://` opening.
- **Emoji Picker** `Built-in` — Built-in categorized emoji catalog with instant search and paste.
- **Vela Settings & Terminal** `Built-in` — Run shell commands, AppleScript, and configure Vela inside Allie's expanding Settings window (`Settings → Features → Vela`).

### Extensions Ecosystem (AllieKit / DroppyKit)
- **Extensions Store & Local Importer** `Built-in` — Browse, install, or import local `.droplet` extensions directly from **Settings → Extensions**. Compatible extensions automatically appear on the Island's **Features** page and expose their own Settings pages when needed.

Optional community extensions available via the store:

- `Extension` **AI Stats** · **Batteries** · **Breather** · **Brew Manager** · **Calculator** · **CmdX** · **Devly** · **DockDoor** · **DropClip** · **Fringe** · **Groop** · **Keys** · **KeyWipe** · **Magnify** · **Marks** · **MissionKeys** · **OpenChamber** · **OpenRouter Usage** · **Pixpaw** · **Plane Tasks** · **PomodoroLog** · **Sales** · **Stocks & Crypto** · **Teleprompter** · **Thaw**

> See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for original authors, repositories, and licenses of third-party community droplets.

---

## Comparison

A fair, side-by-side comparison of **Built-in features only** across Allie and popular macOS notch, shelf, and island apps (including paid options).

> Legend: `✅` Built-in · `⚠️` Partial / Add-on / Limited · `❌` Not built-in

| Built-in Feature | **Allie** | **Droppy** | **DynamicLake** | **NotchNook** | **BoringNotch** | **Alcove** |
| --- | :---: | :---: | :---: | :---: | :---: | :---: |
| **Price** | Free | Paid / Trial | Paid | Paid | Free | Paid |
| **Open Source** | ✅ GPL-3.0 | ❌ | ❌ | ❌ | ✅ GPL-3.0 | ❌ |
| **Universal (Apple Silicon + Intel)** | ✅ | ✅ | ⚠️ | ✅ | ✅ | ⚠️ |
| **Dynamic Island / Notch UI** | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| **Dynamic Glass / Liquid Glass** | ✅ (Expanded only) | ✅ | ⚠️ | ⚠️ | ❌ | ⚠️ |
| **Now Playing Controls** | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| **Custom Volume / Brightness HUDs** | ✅ | ✅ | ✅ | ⚠️ | ✅ | ✅ |
| **Smart File Shelf + AirDrop** | ✅ | ✅ | ⚠️ | ✅ | ✅ | ❌ |
| **Multi-Select Zip / Double-Click Unzip** | ✅ | ⚠️ | ❌ | ❌ | ❌ | ❌ |
| **Customizable Resizable Widget Shelf** | ✅ | ✅ | ⚠️ | ⚠️ | ❌ | ❌ |
| **Categorized Clipboard History** | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Built-in Scratchpad / Notes** | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Timer & Pomodoro (Ruler Scrubber)** | ✅ | ✅ | ⚠️ | ⚠️ | ❌ | ❌ |
| **Calendar & Reminders** | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| **System Stats + Overheat Alerts** | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Bluetooth Connection Status** | ✅ | ✅ | ✅ | ❌ | ⚠️ | ✅ |
| **Download Progress Tracking** | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Keyboard Launcher (Vela)** | ✅ (`⌥Space`) | ✅ (Thunderstorm) | ❌ | ❌ | ❌ | ❌ |
| **Built-in Extensions System** | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Non-Notched Mac Support** | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |

*Feature availability for third-party apps reflects publicly known capabilities at the time of writing and may change with future releases.*

---

## Previews & Gallery

See **[ALLIE_PHOTOS.md](ALLIE_PHOTOS.md)** for the full visual showcase with screenshots, explanations, and demo videos!

| Now Playing | Scratchpad | Timer & Pomodoro |
| :---: | :---: | :---: |
| <img src="Resources/Screenshots/01-music.png" width="280" alt="Allie Now Playing" /> | <img src="Resources/Screenshots/02-scratchpad.png" width="280" alt="Allie Scratchpad" /> | <img src="Resources/Screenshots/03-timer.png" width="280" alt="Allie Timer" /> |

| Idle Island | Expanded Island |
| :---: | :---: |
| <img src="Resources/Screenshots/allie-idle.jpg" width="380" alt="Allie Idle Island" /> | <img src="Resources/Screenshots/allie-expanded.jpg" width="380" alt="Allie Expanded Island" /> |

---

## Shortcuts

| Action | Default Shortcut |
| --- | --- |
| Open **Vela** Launcher | `⌥ Option + Space` |
| Customize shortcuts | **Settings → Shortcuts** |

> **Tip:** Open **Settings → Features → Vela** to configure Vela's appearance, search sources, clipboard, window management, snippets, quicklinks, AI, and backups. The Settings window smoothly expands to the right to give Vela extra breathing room.

---

## Requirements

- **macOS 15.0 or later** (macOS 26+ enables native Liquid Glass / Dynamic Glass).
- **Universal support:** Apple Silicon (`arm64`) **and** Intel (`x86_64`).
- Optional permissions (requested only when you use the feature):
  - **Accessibility** — Window snapping and menu/input features.
  - **Calendars & Reminders** — Upcoming events and to-dos.
  - **Location** — Local weather widget.
  - **Microphone / Camera** — Only when an extension uses them.

---

## Building from Source

### Debug build (SwiftPM)
```bash
swift build
```

### Universal Release App (`build/Allie.app`)
```bash
./build.sh
```

### Styled, Compressed Release DMG (`build/Allie-1.10.dmg`)
```bash
./build-dmg.sh --build --shrink-wallpapers
```

If you already built `build/Allie.app`:
```bash
./build-dmg.sh --shrink-wallpapers
```

---

## Project Layout

```text
Allie/
├── Sources/Allie/          # Main macOS app (Dynamic Island, Settings, Shelf, HUDs)
│   └── Vela/               # Integrated Vela launcher & shims
├── Resources/              # Icons, Screenshots, Wallpapers, Onboarding media, DMG assets
├── Helper/                 # Native Objective-C media helper
├── build.sh                # Universal (x86_64 + arm64) release builder
├── build-dmg.sh            # Compact LZMA-compressed styled DMG packager
├── ALLIE_PHOTOS.md         # Full visual tour (screenshots & demo videos)
├── LICENSE                 # GPL-3.0-only license & acknowledgements
└── THIRD_PARTY_NOTICES.md  # Credits & licenses for ecosystem projects
```

---

## License & Credits

Allie is licensed under the **GNU General Public License v3.0 only (`GPL-3.0-only`)** — see [LICENSE](LICENSE) for full details.

Third-party projects, community droplets, and ecosystem acknowledgements are documented in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Special thanks to **Jordy Spruit** (creator of Droppy & Thunderstorm), all community droplet authors, and the open-source macOS developer community.

---

<div align="center">

Made with ❤️ by **Marwan** for a calmer, better Mac experience.

If Allie made your day even a little bit easier, consider giving the repo a ⭐

</div>
