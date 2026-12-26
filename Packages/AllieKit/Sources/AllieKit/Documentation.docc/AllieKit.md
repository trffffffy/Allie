# ``AllieKit``

Build Droplets for Allie with SwiftUI.

## Overview

![AllieKit: custom widgets, live activities and HUDs in Allie, the Dynamic Island and shelf for Mac.](AllieKit-Cover)

A **Droplet** is an extension that lives inside Allie. It draws on the same
surfaces Allie's own features do (the notch, the shelf, the lock screen), and
it is written in SwiftUI, against this SDK.

Droplets are native code running in Allie's process, so the Store is
review-and-sign: you build against AllieKit, open a merge request on the
Store repository ([gitlab.com/allieformac1/droplets](https://gitlab.com/allieformac1/droplets),
one folder per droplet), and the merged commit is built, signed and
published by its pipeline. No droplet ships without someone having read it.
By default, Allie runs an unsigned one, such as the droplet you are building,
after the person whose Mac it is approves that exact build, and asks them
again each time Allie opens. **Don't ask again for local droplets** turns off
these questions for all local builds, including new and changed ones. Turn
**Ask before running local droplets** back on in Settings, Droplet Store, Local
droplets to restore the questions. Bundle validity checks still apply.

### The surfaces you can build

| Surface | What it is | Protocol |
| --- | --- | --- |
| Shelf widget | A card on the expanded shelf, alone or sharing the row | ``ShelfWidgetProviding`` |
| Live activity | A compact row beside the notch, plus its expanded detail | ``LiveActivityProviding`` |
| Expanded surface | A takeover on the notch, for something that needs the room | ``ExpandedSurfaceProviding`` |
| Settings pane | Your droplet's own page inside Allie's Settings | ``SettingsPaneProviding`` |
| HUD | A transient message on the notch | ``HUDPresenting`` |
| Notification | A row in Allie's banner stack, from data (1.23.0) | ``DropletNotificationService`` |
| Lock screen row | One line on Allie's lock surface | ``LockScreenStatusProviding`` |
| Menu bar extra | A tile in Allie's Command Center, the panel under its menu bar icon | ``MenuBarExtraProviding`` |
| URLs | `allie://droplet/<id>/…`, the reply channel for an app you drive | ``DropletURLHandling`` |
| Tools for AI apps | Actions Claude, Cursor or Codex can run through Allie's MCP server | ``MCPToolProviding`` |
| Music player | Hook a third-party music app into Allie's Music widget, Liquid Player, Lock Screen, Lyrics, and Companion | ``MediaPlayerIntegrating`` |
| Desktop backdrop | Live looping video or SwiftUI view behind desktop icons (1.33.0) | ``DropletDesktopBackdropService`` |
| Host AI | Stream responses from Allie's configured AI models and CLI subscriptions (1.34.0) | ``DropletAIService`` |
| Vela | Root commands, live search results, inspector previews, Cmd+K actions, and `/slash` commands (1.35.0) | ``VelaProviding`` |
| Command Center tiles | Multi-size tiles (1x1 through 4x2), `.islandCompact` side widgets, detail popovers, and menu bar status (1.35.0) | ``CommandCenterTileProviding`` |
| File Tray, Clipboard & Transform | Drop orbs, clipboard actions, and custom Transform pipeline operations (1.35.0) | ``FileTrayActionProviding`` |
| Lock Screen cards & iPhone Companion | Rich Lock Screen widget cards and live iPhone Companion snapshots (1.35.0) | ``LockScreenWidgetProviding`` |

You pick the ones you need. A droplet that only draws a shelf widget is a
perfectly good droplet.

### What a droplet is made of

- A **Swift package** that builds a dynamic library and links AllieKit.
- A `droplet.json` **manifest**, see ``DropletManifest``, naming the droplet,
  the surfaces it provides, the capabilities it needs, and who made it.
- An **Icon Composer document** named in `icon`. Jordy designs it for every
  Store droplet; your package carries a placeholder. See <doc:Icons>.
- A **creator avatar**, also required, which is the round mark beside your
  droplet's name in the Store. See ``DropletCreatorAvatar``.

### Trying it without installing anything

`AllieKitHarness` opens your droplet in Allie's Settings panel, the real one,
built from the app's own source, with a page per surface, a switch per
capability, and a running list of everything your droplet asks the host to do.
It never touches the system, so it runs happily alongside Allie itself.

```swift
import AllieKit
import AllieKitHarness

@main
struct WorldClockHarness: DropletHarnessApp {
    static func makeDroplet() -> any Droplet { WorldClockDroplet() }
}
```

### Building it with a coding agent

Most droplets will be written with Claude Code, Codex or Cursor at the
keyboard, and the SDK is built for that. Every scaffold carries the brief an
agent reads before it starts, and the AllieKit MCP server hands it the whole
loop as tools: the build, the checks, pictures of every surface it can look at,
a JSON verdict, and an install into Allie Playground that says whether the
bundle loaded. See <doc:BuildWithCodingAgents>.

## Topics

### Start here

- <doc:AddSPM>
- <doc:CreateYourFirstDroplet>
- <doc:BuildWithCodingAgents>

### Building a droplet

- <doc:DropletSetup>
- <doc:DesignGuidelines>
- <doc:Rules>
- <doc:GoodCitizen>
- <doc:ShelfWidgets>
- <doc:LiveActivities>
- <doc:HUDsAndNotifications>
- <doc:ExpandedSurfaces>
- <doc:SettingsPanes>
- <doc:Launchers>
- <doc:MCPTools>
- <doc:MediaPlayerIntegration>
- <doc:DesktopBackdrops>
- <doc:HostAI>
- <doc:VelaIntegration>
- <doc:CommandCenterTiles>
- <doc:RepositoryUpdates>
- <doc:HostSupport>

### Artwork

- <doc:Icons>
- ``DroppyIconStyle``
- ``DroppyIconStyleObserver``
- ``DroppySystemIconRenderer``
- ``DropletIconRenderer``

### Testing

- <doc:Harness>
- <doc:Playground>

### Publishing

- <doc:Submitting>

### Entry point

- ``Droplet``
- ``DropletPrincipal``
- ``DropletID``
- ``DropletHost``
- ``DropletURLHandling``
- ``DropletURLRequest``

### Manifest

- ``DropletManifest``
- ``DropletCreator``
- ``DropletSource``
- ``DropletSurface``
- ``DropletKitRequirement``
- ``DropletPermission``

### Host services

- ``DropletPreferencesService``
- ``DropletEnvironmentService``
- ``DropletNotchGeometry``
- ``DropletDisplayCutout``
- ``DropletHUDService``
- ``DropletNotificationService``
- ``DropletShelfService``
- ``DropletLiveActivityService``
- ``DropletNotchSurfaceService``
- ``DropletShortcutsService``
- ``DropletWorkspaceService``
- ``DropletFeedbackService``
- ``DropletPermissionsService``
- ``DropletInstallStateService``
- ``DropletLogService``
- ``DropletLauncherService``
- ``DropletDesktopBackdropService``
- ``DropletAIService``
- ``DropletVelaService``
- ``DropletCommandCenterService``

### Design system

- ``DroppySpacing``
- ``DroppyRadius``
- ``DroppyOpacity``
- ``AdaptiveColors``
- ``DroppyAnimation``
- ``DroppyTransition``
- ``DroppyLiveActivityMetrics``
- ``DroppyCompactClock``
- ``DroppyWashCircleButtonStyle``
- ``DroppyWashPillButtonStyle``
- ``DroppyWashTone``
- ``DropletSettingsPane``
- ``DropletSettingsSection``
- ``DropletSettingsCard``
- ``DropletControlRow``
- ``DropletToggleRow``
- ``DropletStackedRow``
- ``DropletSliderRow``

### Widget building blocks

- ``ShelfWidgetCompositionProviding``
- ``ShelfWidgetLayout``
- ``ShelfWidgetModeSize``
- ``ShelfWidgetHeaderTraits``
- ``DroppyWidgetMetrics``
- ``DroppyWidgetTextStyle``
- ``DroppyWashButtonStyle``
- ``DropletWidgetComposition``
- ``ShelfWidgetScaffold``
- ``ShelfWidgetHeader``
- ``ShelfWidgetValueRow``
- ``ShelfWidgetRows``
- ``ShelfWidgetControlRow``
- ``ShelfWidgetRing``
- ``ShelfWidgetReadout``
- ``ShelfWidgetEmptyState``
- ``DroppyShelfTextField``
- ``DroppyShelfSearchField``
- ``DroppyWidgetTimeline``
- ``DropletText``

### Versioning

- ``AllieKitBuild``
- ``SemanticVersion``
- ``DropletCompatibilityVerdict``
