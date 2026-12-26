# Desktop backdrops

Render live looping videos or SwiftUI views behind desktop icons without creating your own desktop window.

## Overview

A desktop wallpaper droplet never creates an `NSWindow` at the desktop window level. Instead, Droppy owns one borderless, click-through window per screen right behind the desktop icons (`CGWindowLevelForKey(.desktopWindow) + 1`), enforces a single active wallpaper droplet chosen by the user in Settings, keeps the real macOS desktop wallpaper synced to a static poster image, and centralizes power and occlusion pausing plus a configurable frame rate cap.

Available from DroppyKit 1.33.0: declare `kit.minAPI` `1.33.0` and the `desktop-backdrop` capability (``DropletPermission/desktopBackdrop``) in `droplet.json`.

## Presenting a looping video wallpaper

Hand Droppy a local `file://` video URL and an optional local `posterURL` through ``DropletHost/desktopBackdrop``:

```swift
let video = DropletDesktopBackdropVideo(
    url: wallpaperVideoURL,
    scaling: .fill,
    playbackRate: 1.0,
    posterURL: wallpaperPosterURL
)
host.desktopBackdrop.set(.video(video), on: .all)
```

Droppy handles playback centrally:

- Video playback is always muted (`isMuted = true`) and never prevents display sleep.
- Supplying `posterURL` draws the static frame underneath the video layer (zero blank flash while decoding) and syncs it to the real macOS desktop wallpaper via `NSWorkspace.shared.setDesktopImageURL(_:for:options:)`, so Mission Control, Spaces, and the Lock Screen stay visually consistent even when Droppy is not running.
- If `posterURL` is `nil`, Droppy extracts and caches frame 0 off the main thread for both the underlay and macOS wallpaper sync.

## Presenting a live SwiftUI view

Use `.view(id:isTransparent:posterURL:makeContent:)` (or the `.swiftUI(id:isTransparent:posterURL:makeContent:)` helper) for shaders, live weather, clocks, or procedural artwork:

```swift
host.desktopBackdrop.set(
    .swiftUI(id: "weather-scene", isTransparent: false, posterURL: fallbackPosterURL) { context in
        WeatherBackdropView(
            display: context.display,
            isPaused: context.isPaused,
            frameRateCap: context.frameRateCap
        )
    },
    on: .all
)
```

Keep the same `id` across state or pause updates so SwiftUI preserves `@State` inside your view. Droppy injects live pause state, pause reasons, display geometry, and the user's frame rate cap into both the ``DropletDesktopBackdropContext`` argument and SwiftUI `EnvironmentValues`:

- `EnvironmentValues.droppyDesktopBackdropIsPaused`
- `EnvironmentValues.droppyDesktopBackdropPauseReasons`
- `EnvironmentValues.droppyDesktopBackdropDisplay`
- `EnvironmentValues.droppyDesktopBackdropFrameRateCap` (defaults to `30` FPS)
- `EnvironmentValues.droppyDesktopBackdropContext`

Respect `isPaused` and `frameRateCap` in your `TimelineView` or shader clocks so your view uses zero GPU when Droppy pauses it.

## Provider and reload workflow

Instead of pushing manually on every display connect or Settings switch, register a per-display provider and call ``DropletDesktopBackdropService/requestReload(on:)`` whenever your droplet's selected wallpaper or state changes:

```swift
host.desktopBackdrop.registerProvider { [weak self] display in
    guard let self else { return nil }
    return self.makeBackdropContent(for: display)
}

// Later, when the user picks a new scene or weather changes:
host.desktopBackdrop.requestReload(on: .all)
```

Droppy automatically invokes your provider when displays connect or resize and when the user selects your droplet in Settings, Theming, Desktop wallpaper. Returning `nil` for a display clears that display's backdrop.

## Ownership and Settings

Only one droplet owns the desktop wallpaper at a time, chosen by the user under **Settings, Theming, Desktop wallpaper** (which appears only when at least one installed droplet declares `desktop-backdrop`):

- When no wallpaper droplet has been explicitly chosen yet, the first droplet with `desktop-backdrop` that sets a backdrop or registers a provider claims ownership automatically.
- If the user selected another droplet or **None**, mutating calls return `false` and ``DropletDesktopBackdropState/isOwner`` is `false`. Subscribe to ``DropletDesktopBackdropService/stateDidChange`` to react when the user switches ownership to or away from your droplet.
- When the droplet is disabled, removed, or deactivated, Droppy tears down all of its backdrop windows immediately.

## Power management and frame rate cap

While no backdrop is active, Droppy's power coordinator stays completely stopped (zero timers, zero observers). While a backdrop is active, Droppy pauses playback and flips `isPaused` to `true` when:

- The screen locks, displays sleep, or the Mac goes to sleep.
- System thermal pressure reaches serious or critical.
- The Mac runs on battery (when "Pause on battery" is enabled in Settings).
- macOS Low Power Mode or Droppy Low Battery Mode is active (enabled by default).
- A full-screen app or opaque windows cover a display's desktop (per-display, with instant pause and a 0.5-second resume hysteresis; enabled by default).

Users also pick a frame rate cap (`15`, `24`, `30`, or `60` FPS, defaulting to `30` FPS). Droppy applies the cap to high-FPS video playback safely (falling back automatically if a codec does not support composition) and delivers it to SwiftUI views through `frameRateCap`.

## Testing in DroppyKitHarness

`DroppyKitHarness` provides `HarnessDesktopBackdropService` on `HarnessWorkspaceService` (`host.desktopBackdrop`), recording `set`, `clear`, `registerProvider`, and `requestReload` calls in `HarnessRecorder` without touching real macOS desktop windows or wallpapers. Use its simulation helpers (`setDisplays(_:)`, `setIsOwner(_:)`, `setGlobalPauseReasons(_:)`, `setPauseReasons(_:forDisplay:)`, `setFrameRateCap(_:)`) to verify multi-display, ownership, pause, and FPS cap behavior.

## Topics

### Service and types

- ``DropletDesktopBackdropService``
- ``DropletDesktopBackdropHosting``
- ``DropletDesktopBackdropContent``
- ``DropletDesktopBackdropVideo``
- ``DropletDesktopBackdropContext``
- ``DropletDesktopBackdropState``
- ``DropletDesktopDisplay``
- ``DropletDesktopBackdropTarget``
- ``DropletDesktopBackdropScaling``
- ``DropletDesktopBackdropPauseReason``
