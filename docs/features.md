# Allie Features

Every feature below is labeled **`Built-in`** (ready out of the box) or **`Extension`** (optional add-on installed from **Settings → Extensions**).

## Dynamic Island & Visual System
- **Adaptive Dynamic Island & Notch** `Built-in` — Works on both notched MacBooks and non-notched Macs, staying solid black when idle and smoothly expanding on interaction.
- **Dynamic Glass & Liquid Glass (macOS 26+)** `Built-in` — Choose **Dynamic Glass** (black melting into clear glass), **Liquid Glass**, or **Black**, applied only when expanded. Respects Reduce Transparency, Reduce Motion, and Low Power Mode.
- **Floating Pill Dock** `Built-in` — Compact glass switcher pill that follows your Dynamic Glass style (or switches to solid mode via *Follow the style*).
- **Minimal Live Activity Bubbles & Metaball Merge** `Built-in` — Secondary activities appear in a detached trailing bubble next to the main capsule, with a liquid metaball bridge while dragging to merge.
- **Universal Binary** `Built-in` — Native **Apple Silicon (`arm64`) and Intel (`x86_64`)** support.

## Customizable Widget Shelf & Home
- **Resizable Live Widgets** `Built-in` — Drag, reorder, and resize widgets across a flexible column grid in Edit mode.
- **Built-in Widgets** `Built-in` — **Music**, **Calendar**, **Timer & Pomodoro**, **System Stats**, **Clipboard**, plus **App** tiles.

## Everyday Productivity
- **Smart File Shelf & File Converter** `Built-in` — Drag files to the notch, AirDrop them, `⌘ + Click` to multi-select and Zip (optional auto-delete), double-click `.zip` archives to unzip, and convert single-selected images, documents, audio, or video right from the top toolbar.
- **Now Playing & Lyrics** `Built-in` — Live playback controls, 3D flip artwork reveal with adaptive brightness, lightweight dynamic equalizer, instant progress scrubbing, audio output switching, and synced **Lyrics** with exponential backoff retry.
- **Stage (Musique Engine)** `Built-in` — Toggle on/off in **Settings → Stage**. Full Musique companion for Apple Music, Spotify, and Web Scrobbler with word-by-word lyrics, menu bar Dynamic Island pill, desktop player (Artwork Card or Liquid Glass Bar), fullscreen motion artwork, Last.fm scrobbling, SQLite listening history, webhooks, and optional debug dashboard.
- **Lock Screen** `Built-in` — Dedicated **Settings → Lock Screen** pane combining the Dynamic Island Lock Screen engine (lock/unlock sounds, Live Activity status, full-screen Now Playing panel, synced lyrics) and the optional Stage Lock Screen overlay (Liquid Glass clock, blur, animated artwork, multi-display support).
- **Categorized Clipboard History** `Built-in` — Smart filters for **Clipboard**, **Colors**, **Links**, **Images**, **Code**, **Work**, and **Ideas**, with cached thumbnails and quick actions.
- **Scratchpad** `Built-in` — Quick notes editor with bold, italic, underline, lists, alignment, and interactive checkboxes.
- **Timer & Pomodoro** `Built-in` — Interactive snapping ruler scrubber, Focus/Break modes, and live countdown inside the notch.
- **Calendar & Reminders** `Built-in` — Upcoming EventKit events, one-click meeting links (Zoom / Google Meet / Teams), and interactive reminders.

## System & HUDs
- **Custom HUDs** `Built-in` — **Volume**, **Display Brightness**, and **Keyboard Backlight** (where supported by hardware), with multiple styles.
- **System Status & Alerts** `Built-in` — Minimal or Detailed views for CPU, Memory, Disk, Battery, and Network, plus thermal/overheat alerts.
- **Downloads Tracking** `Built-in` — Live download progress inside the island.
- **Bluetooth Connection Status** `Built-in` — Quick glance when headphones or accessories connect.
- **Notifications** `Built-in` — Subtle notch presentation for incoming alerts.

## Vela — Integrated Keyboard-First Launcher (`⌥ Option + Space`)
- **Unified Search** `Built-in` — Apps, Spotlight files, aliases, favorites, web searches, quicklinks, and snippets.
- **Calculator & Conversions** `Built-in` — Instant math, unit conversions, and currency conversions.
- **System Commands & Toggles** `Built-in` — Dark Mode, Desktop Icons, Hidden Files, Sleep Displays, Screen Saver, Empty Trash, Volume & Mic Mute (`CoreAudio`), and **Stay Awake** (`IOPMAssertion`).
- **Capture & Color Picker** `Built-in` — Interactive screenshots (`screencapture`) and HEX color sampling (`NSColorSampler`).
- **Quick Notes & Obsidian Vault** `Built-in` — Local JSON quick notes plus Markdown vault indexing and `obsidian://` opening.
- **Emoji Picker** `Built-in` — Categorized emoji catalog with instant search and paste.
- **Settings & Terminal** `Built-in` — Shell commands, AppleScript, and configuration inside **Settings → Features → Vela**.

## Wings Store & AllieKit SDK
- **Wings Store (Available Now)** `Built-in` — Browse, install, or import local **Wings** (`.droplet`) bundles in **Settings → Wings**. Installed Wings work offline and appear automatically on the Island's **Features** page.
- **AllieKit SDK (Embedded)** `Built-in` — Included locally at `Packages/AllieKit` (with `DroppyKit` compatibility) so the repo builds cleanly with `swift build`.

Optional community extensions available via the store include:

- `Extension` **AI Stats** · **Batteries** · **Breather** · **Brew Manager** · **Calculator** · **CmdX** · **Devly** · **DockDoor** · **DropClip** · **Fringe** · **Groop** · **Keys** · **KeyWipe** · **Magnify** · **Marks** · **MissionKeys** · **OpenChamber** · **OpenRouter Usage** · **Pixpaw** · **Plane Tasks** · **PomodoroLog** · **Sales** · **Stocks & Crypto** · **Teleprompter** · **Thaw**

See [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) for original authors, source repositories, and licenses.
