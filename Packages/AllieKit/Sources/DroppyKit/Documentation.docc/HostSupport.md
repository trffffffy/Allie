# Host support

Which of DroppyKit's surfaces the shipping Droppy actually mounts, and what
happens when you reach for one it does not.

## Overview

Every protocol in this SDK has a stable shape. That is not the same as every
protocol having a host behind it. Droppy adopts these surfaces one at a time,
and this page is the record of where that has got to, so you can decide what to
build before you build it rather than after. It names a Droppy version because
the answer moves: a column here is what that release mounts, and a later one
never mounts less.

Droppy 16.0.1 and Playground 1.0.27 embed DroppyKit 1.20.1. This includes
1.19.0's confirmation dialogs, dynamic shelf layout invalidations,
host-specific callback URLs and 1.20.1's widget insets: one even gap on the
Dynamic Island, and corner clearance under the 18pt card corner in
``DroppyKit/ShelfWidgetContext/contentInsets``. Update the host before
installing a droplet whose `kit.minAPI` requires these versions. A newer SDK
package alone does not update the framework embedded in an installed app.
The Droppy betas 16.1.2-beta.1 through 16.2.0-beta.4 embed DroppyKit 1.21.0,
a version the public SDK repository never tagged: the notch wrap under a
notch, the wash circle and pill, the icon style, tools for AI apps and, from
16.1.2-beta.5, Droppy's own floating player,
``DroppyKit/DroppyNowPlayingPlayer`` (weak-link it and check for it, as its
page says). DroppyKit 1.22.0, the first public tag after 1.20.1 (the camera
island's geometry, ``DroppyKit/DropletNotchGeometry/cutout``, the compact
row's real height, the rest of the wash family and
``DroppyKit/ShelfWidgetNotchWrapRow``), arrives with the next Droppy and
Playground release; a droplet that declares it is refused by every host
before that one, those betas included.

The rule the host follows is the same everywhere: **a surface Droppy cannot
mount refuses, and says so.** It never silently succeeds. A refused call returns
`false` or `nil` and writes one line into Droppy's log naming what it refused
and why, which you can read with:

```bash
log stream --predicate 'subsystem == "app.getdroppy.Droppy" AND category == "droplets"'
```

The same line works for Droppy Playground, which logs under Droppy's
subsystem.

A droplet that believes it put something on screen behaves worse than one that
knows it did not, which is why nothing here fails open.

## The matrix

| Surface | Protocol | Droppy 15.3 |
| --- | --- | --- |
| Preferences | ``DroppyKit/DropletPreferencesService`` | Mounted |
| Environment | ``DroppyKit/DropletEnvironmentService`` | Mounted |
| Logging | ``DroppyKit/DropletLogService`` | Mounted |
| Install state | ``DroppyKit/DropletInstallStateService`` | Mounted |
| Workspace | ``DroppyKit/DropletWorkspaceService`` | Mounted |
| Feedback | ``DroppyKit/DropletFeedbackService`` | Mounted |
| Permissions | ``DroppyKit/DropletPermissionsService`` | Mounted |
| Global shortcuts | ``DroppyKit/DropletShortcutsService`` | Mounted |
| Mini HUD | ``DroppyKit/DropletHUDService`` | Mounted |
| HUD strips and cards from data | ``DroppyKit/DropletHUDStrip``, ``DroppyKit/DropletHUDCard`` | Mounted (DroppyKit 1.23.0) |
| Notifications | ``DroppyKit/DropletNotificationService`` | Mounted (DroppyKit 1.23.0) |
| Shelf open and close | ``DroppyKit/DropletShelfService`` | Mounted |
| Live activity seat | ``DroppyKit/DropletLiveActivityService`` | Mounted |
| Live activities | ``DroppyKit/LiveActivityProviding`` | Mounted |
| Lock screen rows | ``DroppyKit/LockScreenStatusProviding`` | Mounted |
| Menu bar extras | ``DroppyKit/MenuBarExtraProviding`` | Mounted |
| Shelf widgets | ``DroppyKit/ShelfWidgetProviding`` | Mounted |
| Host-owned widget box | ``DroppyKit/ShelfWidgetCompositionProviding`` | Mounted (DroppyKit 1.23.0): padded, filled, clipped, transition-blocked and hit-gated by the host; unstyled buttons are the wash |
| Single and split heights | ``DroppyKit/ShelfWidgetModeSize`` | Honoured (DroppyKit 1.23.0); a `.fitting(range:)` height is measured on the shelf and kept per droplet version |
| Widget environment | ``SwiftUI/EnvironmentValues/dropletWidgetLayout``, ``SwiftUI/EnvironmentValues/dropletWidgetIsVisible``, ``SwiftUI/EnvironmentValues/dropletShelfWidgetTextColor`` | Written at every widget mount, a droplet's built against an older DroppyKit too |
| Expanded surfaces | ``DroppyKit/ExpandedSurfaceProviding`` | Mounted |
| Settings panes | ``DroppyKit/SettingsPaneProviding`` | Mounted |
| Settings pages | ``DroppyKit/SettingsPagesProviding`` | Mounted (DroppyKit 1.13.0) |
| Settings page toolbar | ``DroppyKit/SettingsPagesProviding/makeSettingsPageToolbar(id:context:)`` | Mounted (DroppyKit 1.18.0) |
| URLs (`droppy://droplet/<id>/…`) | ``DroppyKit/DropletURLHandling`` | Mounted (DroppyKit 1.11.0) |
| Launcher bridge | ``DroppyKit/DropletLauncherService`` | Mounted (DroppyKit 1.12.0) |
| Desktop backdrops | ``DroppyKit/DropletDesktopBackdropService`` | Mounted (DroppyKit 1.33.0) |
| Host AI | ``DroppyKit/DropletAIService`` | Mounted (DroppyKit 1.34.0) |
| Thunderstorm integration | ``DroppyKit/ThunderstormProviding``, ``DroppyKit/DropletThunderstormService`` | Mounted (DroppyKit 1.35.0) |
| Command Center tiles | ``DroppyKit/CommandCenterTileProviding``, ``DroppyKit/DropletCommandCenterService`` | Mounted (DroppyKit 1.35.0) |
| File Tray Quick Actions | ``DroppyKit/FileTrayActionProviding`` | Mounted (DroppyKit 1.35.0) |
| Clipboard actions | ``DroppyKit/ClipboardActionProviding`` | Mounted (DroppyKit 1.35.0) |
| Transform actions | ``DroppyKit/TransformActionProviding`` | Mounted (DroppyKit 1.35.0) |
| Lock Screen card widgets | ``DroppyKit/LockScreenWidgetProviding`` | Mounted (DroppyKit 1.35.0) |
| Grouped shortcuts | ``DroppyKit/ShortcutGroupsProviding`` | Mounted (DroppyKit 1.35.0) |
| iPhone Companion widgets | ``DroppyKit/CompanionWidgetProviding`` | Mounted (DroppyKit 1.35.0) |
| Minimum macOS (`minMacOS`) | ``DroppyKit/DropletManifest/minMacOS`` | Enforced (DroppyKit 1.12.0) |

## Getting a droplet onto a Mac

Droppy loads every droplet it finds under

```
~/Library/Application Support/Droppy/Droplets/<droplet-id>/<Name>.droplet
```

at launch, one directory per droplet, named for the id in its manifest. The
folder, the bundle identifier and the manifest id are cross-checked against each
other, so a renamed folder is refused rather than loaded under the wrong
identity.

That is where the Store puts an accepted droplet too. Switching a Community
row on downloads the signed bundle from the catalogue, checks its hash and
signature, copies it into that folder and loads it; the
`droppy://extension/<id>` deep link on getdroppy.app opens the same row inside
Droppy, and a newer published version is offered as an update when the
catalogue refreshes. Before the first droplet from another maker is installed,
Droppy tells the user once that such droplets can be unreliable. In Droppy
Playground the folder is `~/Library/Application Support/Droppy Playground/Droplets/`.

While you are developing, `droppykit build` writes the bundle into `.build/`
unsigned, and Droppy runs that too. On Droppy's Store page, under **Local
droplets**, drop the bundle or the droplet's folder, or click to choose either.
A droplet runs inside Droppy with Droppy's permissions. By default, Droppy asks
before running a build it did not sign, and that answer lasts until Droppy
quits. Each time Droppy opens it asks again, once, in one question that names
every switched-on droplet it did not sign. These approvals stay in memory;
release Droppy never reads persistent per-build approvals. A droplet signed by
Droppy, which is every droplet the Store delivers, never asks.

Choose **Don't ask again for local droplets** to stop approval questions for
all local builds, including new and changed ones, across restarts. This is
broad permission to run local code with Droppy's permissions, stored in your
settings, not an authenticated approval of each build. Turn **Ask before
running local droplets** back on under Settings, Droplet Store, Local droplets to
restore the questions for future loads and launches. Code that already loaded
keeps running until Droppy quits.

The approval covers everything inside the bundle, its code and its resources
alike, because a droplet can run a file it reads from its own bundle. While
approval questions are enabled, a bundle changed on disk after you approved it
is refused until you approve it again, so keep anything your droplet writes
out of its bundle. Even with questions disabled, a build that loads a
library from outside the bundle (anything other than the system's own
libraries and the DroppyKit that Droppy ships), or that holds a symbolic link
with an absolute target, is refused rather than approved. A rebuild of a
droplet that has already run since Droppy started is installed, but the earlier
build keeps running until you restart Droppy, because macOS cannot unload code
a running app has loaded. Adding the build that is already running again needs
no restart.

Droppy Playground, the free separate app, takes the same bundle onto the same
surfaces without asking, so it is where somebody without Droppy tries one; see
<doc:Playground>. Use the harness for the edit-run loop (see <doc:Harness>).

### What "mounted" means

Your droplet's call reaches Droppy's own surface and the user sees the result.
A refusal from a mounted surface is a real refusal (a missing capability, a
higher band already owning the notch), never a missing implementation.

### How the compact seat is awarded

Droppy's own activities (media, timers, recordings, meetings, the calendar
ring) are arbitrated among themselves. A droplet's activity never takes the
notch from one of them on its own: it holds the compact seat when none of them
want the notch, and its wings stand down the instant one does. Among droplets, the
highest band (``DroppyKit/LiveActivityState/priorityBand``) wins, and a tie in
one band goes to the activity whose presentation changed most recently (a
Droppy that embeds DroppyKit 1.23.0; before, the highest raw priority, then the
lexically smaller id). An activity whose ``DroppyKit/LiveActivityState/kind``
one of Droppy's own live activities holds the notch with is not seated at all
(`duplicatesBuiltIn`), and a `progress`, `countdown` or `attention` row of a
droplet declaring DroppyKit 1.23.0 that has said the same thing for
``DroppyKit/DroppyLiveActivityMetrics/staleInterval`` stands down (`stale`)
until it changes.

Standing down is not disappearing when your state sets
``DroppyKit/LiveActivityState/joinsPersistentActivitySet`` and the user has
switched on "Show beside Droppy's activities" on your droplet's page, a switch
Droppy owns and draws once your droplet has asked, off until the user turns it
on: while one of
Droppy's activities owns the notch, yours rides the round companion pill beside
it, after Droppy's own companions, drawn by
``DroppyKit/LiveActivityProviding/makeCompanionCompact(context:)``. The context's
`slotSize` is the square Droppy's own companions draw their mark in, with the
same padding around it; the host scales a larger mark down to it and clips to
it, so draw for that square, not for a wing. A mark that declares
``DroppyKit/DropletCompanionMarkShape/ring`` through
``DroppyKit/LiveActivityProviding/companionMarkShape`` is held to the circle
of the context's ``DroppyKit/CompactLiveActivityContext/ringDiameter``
instead, the size of Droppy's own companion rings (a Droppy that embeds
DroppyKit 1.32.0). The pill behaves like Droppy's own: a tap opens the shelf on
your widget (``DroppyKit/LiveActivityState/expandedWidgetID``, or your first
widget) and moves your activity into the notch when the shelf closes, and a
horizontal flick swaps it with the activity that owns the notch, which then
rides the pill until it is flicked back.

``DroppyKit/DropletLiveActivityService`` tells you which seat you hold, and the
reasons are exact: ``DroppyKit/DropletLiveActivitySeat/compact`` while your row
is mounted on a display (any unmount, whatever caused it, reads
`surfaceSuppressed`), ``DroppyKit/DropletLiveActivitySeat/secondary`` while your
pill is, `outranked` when another droplet's priority beat yours, `surfaceSuppressed`
while Droppy's own surfaces own the notch and no pill is up,
`duplicatesBuiltIn` and `stale` as above, `idle` when you
published nothing, or the reason you passed to
``DroppyKit/DropletLiveActivityService/yield(reason:)``, which takes your row
off the notch until your publisher emits a state that differs from the last
one (a Droppy that embeds DroppyKit 1.22.0; before, only the seat changed).
The row is compact only, like Droppy's own activities: hovering or clicking
it opens the shelf, on your widget
(``DroppyKit/LiveActivityState/expandedWidgetID``, or your first) when the
click lands on your row whether or not you join the persistent set (DroppyKit
1.22.0; before, a row outside the set opened the plain shelf), and
``DroppyKit/LiveActivityProviding/makeExpanded(context:)`` is not mounted.
The row takes no clicks of its own, so a control drawn in it is a picture;
opening the shelf hides the row, and controls belong in a shelf widget. An
activity that does not join the persistent set is drawn whenever the notch is
otherwise bare, not only on hover; it stands down while Droppy's own surfaces
hold the notch.
The activity has to be declared under `surfaces` in `droplet.json`; a droplet that conforms without
declaring it is not mounted, and the harness says so.

### Drawing against the right shell

The shell is not one shape at two sizes. Opening it re-radiuses both ends, and
the content insets differ by mode by more than the width of most controls:

| | Compact (closed notch, strip) | Card (expanded HUD) | Expanded shelf | Island | Camera island |
| --- | --- | --- | --- | --- | --- |
| Top shoulders | 9, outward | 32 | 32 | n/a | n/a |
| Bottom corners | 12 | 32 | 40 | half the pill closed (15.5), 32 open | half the pill closed (15.5), 32 open |
| Width on a notch | cutout + 70 a side | cutout + 120 a side | content + insets | 70 + 70 a side / 70 + 120 a side (210 / 310) | 70 + 70 a side / 70 + 120 a side (the measured pill on another display) |
| Content inset, top | n/a | 37 | 51.5 | 16 | 33.5 card, 48 shelf |
| Content inset, sides | 22 | 48 | 46.5 | 11.5 compact, 16 open | 11.5 compact, 16 open |

The 37 and 51.5 are the camera housing plus, for the shelf, the one 14.5pt
inset to the widget row (16 to the card). On the camera island the expanded
shell starts 2.5 points above the pill, so the pill's floor is 33.5 points
under its top. The open island's 32 is Apple's corner; the user can pick
Droppy's rounder 44 in Theming, which ``DroppyKit/DropletNotchGeometry/cornerRadius``
reports. Content
drawn across that band on a notched Mac is not clipped and logs nothing: it is
simply behind the housing, and only on the machines that have one.

The camera island column (a Droppy that embeds DroppyKit 1.22.0) is the
MacBook Pro with an OLED display, whose
camera sits in a 58 × 31pt pill 8.5pt below the screen's edge on the 16-inch.
Droppy is always the island there, and the island sits on the pill: at rest it
is the pill, a compact row or a strip is a capsule 2 points taller than it, 33
rather than 37 (it grows upward, same floor), with the content in wings either
side of the pill and the 6pt kept clear on each side (the 70), and every card
and shelf starts 2.5 points above the pill's top and keeps it at its top centre
(the 33.5 and 48).

The island column is every other island display since the Droppy that embeds
DroppyKit 1.24.0: an external display, a MacBook without a notch, an iMac, or a
notched Mac set to the island. Droppy draws it with the camera island's numbers
around a virtual pill: at rest a 58 × 31pt pill 8.5pt below the screen's edge
(``DroppyKit/DroppyShellMetrics/islandTopMargin``; it was a 130 × 35pt pill
4pt down), a compact row 2 points taller, both accessories in one centred row
as wide as the camera island's for the same wings, 210 at rest and 310
interactive (``DroppyKit/DroppyLiveActivityMetrics/islandRowWidth(forWingWidth:)``;
it was 150 and 240), and cards 310 wide. Nothing to declare: the host lays a
droplet's row, strip and card out at these widths, and the metrics a droplet
reads come from the framework the host embeds.

Every island surface on a solid black shell wears Apple's outline, a 2pt ring
just outside the shell that reads #1D1D1D over black and disappears over
anything lighter, the compact rows, the cards, the shelf and the companion
pills included; never the idle pill, never a notch, and never a glass finish,
whose own rim is its edge. The host draws it, outside your rectangle. Draw no
border, ring or shadow of your own around island content: it would double the
edge. The host reports it in
``DroppyKit/DropletNotchGeometry``: `cutout` ``DroppyKit/DropletDisplayCutout/cameraIsland``,
`closedWidth` and `closedHeight` the pill, `cutoutTopInset` its gap, and
`isHardwareNotch` true; ``DroppyKit/ShelfWidgetContext/surface`` is
`.dynamicIsland`.

A shelf widget's rectangle sits inside those insets with a 1.5pt slot gutter on
every edge, so the numbers ``DroppyKit/ShelfWidgetLayoutTraits`` declares are the widget's
and the shell is derived from them:

| | Notch | Island | Camera island |
| --- | --- | --- | --- |
| Solo shell | widget width + 3 + 93, never under 451 | widget width + 3 + 29, never under 405 | as the island |
| Smallest solo widget | 355 | 373 | 373 |
| Standard height | 93 | 93 | 93 |
| Fixed height | 48 through 480, then + 3 gutter | same | same |
| Background | none: content sits on the shell, like Droppy's own widgets | same | same |
| Clip corner | 18 alone; square in a row or wrapped | square in a row; alone, none (the island shell clips it) | as the island, wrapped included |
| Content inset (``DroppyKit/ShelfWidgetContext/contentInsets``) | 8 alone; 0 in a row or wrapped | 0 | 0 |
| Grouped card height | declared height − 16 | declared height − 16 | declared height − 16 |
| Notch wrap (``DroppyKit/ShelfWidgetContext/notchWrap``) | alone, opted in, a real notch, bands wide enough | never | alone, opted in, bands beside the 70pt cutout wide enough |

A takeover is sized the same way: ``DroppyKit/ExpandedSurfaceSizeProposal`` and
``DroppyKit/ExpandedSurfaceContext/availableSize`` are the content area, and the host adds
the same chrome around it.

``DroppyKit/DroppyShellMetrics`` carries every number above, derived the way the
host derives them, and ``DroppyKit/DroppyNotchShellShape`` is the silhouette
itself. ``DroppyKit/DroppyLiveActivityMetrics/symmetricPadding(iconSize:notchHeight:usesNotchStyle:)``
is the padding of a notch's compact wings, 22 for a 13pt glyph on a 37pt notch,
because the concave shoulder carves into the drawable area, and the vertical
gap on an island (10 for a 13pt glyph in the 33pt row), whose convex capsule
needs no shoulder. On both islands, the floating one and the camera island,
the host pads the row's outer ends with
``DroppyKit/DroppyLiveActivityMetrics/islandContentInset``, Apple's 11.5,
whatever the glyph's height.

You rarely need these directly (the host insets your view for you), but a
compact accessory that adds padding of its own lands somewhere different in each
mode. A shelf widget keeps clear of its clip corner with
``DroppyKit/ShelfWidgetContext/contentInsets``, which is the clearance for
whichever corner the host is drawing (none on a solo island card, which the
island shell clips), so it needs a radius only to round artwork of its own on
that card, at ``DroppyKit/DroppyShellMetrics/shelfFullBleedCornerRadius``.

### The HUD's two shapes

A HUD can be a strip or a card. A strip is the at-rest shape: the width of the
notch plus a wing either side, no interaction, clicks falling through to
whatever is underneath. A card is what Droppy's own low-battery and AirPods
HUDs grow into: the interactive width, a title, a description, controls. On
the camera island the strip is the 70pt cutout plus a wing either side, as
tall as the pill, and the card keeps the pill above its content. A strip is
always the compact row's height on its display
(``DroppyKit/DropletNotchGeometry/compactRowHeight``): the notch, the pill,
the island with the user's offset, or the menu bar's height on a notch drawn
without a camera. A Droppy before the one that embeds DroppyKit 1.22.0 sized
a droplet's strip from the camera cutout instead, which is 0 on a display
without one and the camera housing under a notched Mac set to the island.

Both are the same HUD. Re-present with the SAME id and `isExpanded: true`, and
the host morphs the strip into the card on its own spring; a second request with
an id already on screen replaces the first in place rather than queueing behind
it. A request with another id waits its turn in Droppy's HUD queue, whichever
droplet presented the one on screen. See ``DroppyKit/DropletHUDRequest`` and
<doc:HUDsAndNotifications>, which also covers the strip and the card drawn from
data (1.23.0).

A droplet HUD is mounted exactly like Droppy's own battery HUD and runs through
the same HUD manager, so its appearance, the strip-to-card morph and its close
are Droppy's own motion. Neither view you hand the host takes an entrance
transition of its own. Content you swap inside a strip or a card that is
already up uses ``DroppyKit/DroppyTransition``.

### Keeping a menu bar extra current

Droppy shows every droplet's menu bar extra as a tile in its Command Center,
the panel under Droppy's one menu bar icon, and owns that tile, so a droplet
never creates an `NSStatusItem` of its own: Droppy cannot order, hide or
remove an item it did not create, and one a droplet's teardown misses stays in
the menu bar until Droppy quits. Return the extra from
``DroppyKit/MenuBarExtraProviding/makeMenuBarExtra()`` instead, and `nil`
while there should be none. The first time a droplet offers an extra, Droppy
puts its tile on a Command Center page; a press opens the extra's content as
a detail over the page.

Droppy calls it again when the droplet starts, stops, is updated or is
removed, each time the content opens, and after the droplet broadcasts a
state change: its `objectWillChange` fires, one of its preference keys
changes, an `@Observable` property it read changes, or
``DroppyKit/DropletInstallStateService/statePublisher`` fires. A burst of
broadcasts costs one call, at most about four a second, and the tile is
redrawn only when the symbol or the title changed. The content is built each
time it opens, and a detail that is open when the droplet stops lets go of
the droplet's views at once. Droppy 16.0.1 and earlier read the extra only
when the droplet started, stopped, was updated or was removed, and Droppy
before the Command Center showed it as a status item of its own.

### Keeping widgets and expanded surfaces current

The same broadcasts reach the shelf. A state change is any of these: the
droplet's `objectWillChange` fires (when it is an `ObservableObject`), one of
its preference keys changes, an `@Observable` property read during the previous
call changes (when it is not an `ObservableObject`), or
``DroppyKit/DropletInstallStateService/statePublisher`` fires. A burst costs
one read, at most about four a second, and a read that changed nothing changes
nothing on screen.

- **Shelf widgets.** Droppy reads
  ``DroppyKit/ShelfWidgetProviding/widgetDescriptors`` when the droplet starts,
  stops, is updated or is removed, after every state change, and on
  ``DroppyKit/DropletShelfService/invalidateLayout(for:)``. A widget the
  droplet starts declaring appears in the widget picker and Settings; one it
  stops declaring leaves the shelf with the user's placement kept, so it
  returns to the same slot; a new title, symbol, width or height applies at
  once. See <doc:ShelfWidgets>.
- **Expanded surfaces.** While a surface is up, Droppy asks
  ``DroppyKit/ExpandedSurfaceProviding/expandedSurfaceSize(_:fitting:)`` again
  after every state change, with the shelf's last proposal, and re-lays the
  shelf out when the answer changed. The descriptor, its suppressions
  included, is read when the surface is presented and kept until it is
  dismissed, so a change applies on the next presentation. A broadcast never
  dismisses a surface. See <doc:ExpandedSurfaces>.

Droppy hears the droplet object. State held by another object, a model or a
session the droplet owns, reaches it only by forwarding that object's
`objectWillChange` to the droplet's own, or by being stored in preferences;
`@Observable` state is heard wherever it lives, but only for a droplet that is
not itself an `ObservableObject`.

Droppy 16.0.1 and earlier read widget descriptors only when the droplet
started, stopped, was updated or was removed, or called
`invalidateLayout(for:)`, and asked a surface's size only on layout passes the
shelf made for its own reasons.

### Install state

``DroppyKit/DropletInstallState/activeWidgetIDs`` lists the droplet's widgets
on the user's Custom Shelf, and only widgets the droplet currently declares. A
widget the user adds in the shelf editor joins at once; one they remove there
leaves when they click Done, since a Cancel puts it back.
``DroppyKit/DropletInstallStateService/statePublisher`` sends a change when the
user places or removes one, never a value equal to the last.
``DroppyKit/DropletInstallState/isEnabled`` is `true` while the droplet runs
and turns `false` just before the user switches the droplet off or removes it.
An update to the droplet is not a switch-off and sends nothing.

A change is also a state change the shelf follows, so it brings one read of
the droplet's widgets, menu bar extra and expanded surface. A read that
changes no widget changes no placement, so it sends nothing further.

Droppy 16.0.1 and earlier never send a change: `isEnabled` stays `true` and
`activeWidgetIDs` stays empty.

### Menus, dropdowns, dialogs and popovers

A Droppy that embeds DroppyKit 1.30.0 draws them all itself:
``DroppyKit/DropletOptionsButton`` and ``DroppyKit/DroppyKitLiquidMenuButton``
morph into its Liquid menu, `dropletContextMenu(_:attachment:items:)` opens
the same menu at the pointer, ``DroppyKit/DropletLiquidMenuPicker`` and the
settings picker rows open it from their pop-up face,
`dropletPopover(isPresented:attachment:acceptsKeyboardInput:content:)` is its
shared glass panel, ``DroppyKit/DropletGlassTabBar`` is its own sliding bar,
and ``DroppyKit/DropletConfirmationDialog/confirm(title:message:confirmTitle:symbol:isDestructive:cancelTitle:)``
its glass dialog without a modal session. On the shelf a menu opens away
from the notch or the island. The keyboard, VoiceOver, the trailing
checkmark and the filled glyphs are the host's, so they follow Droppy's
changes without a rebuild.

A Droppy that embeds DroppyKit 1.28.0 or 1.29.0 draws
`DroppyKitLiquidMenuButton` and the settings picker rows on the Liquid menu
and refuses a droplet that declares 1.30.0. In the
harness and in previews there is no host: each falls back to SwiftUI's
`Menu`, `.contextMenu` and `.popover`, AppKit's pop-up, and a confirmation
that answers `false`.

## Developing against them

The harness renders every one of these: shelf widgets in both the solo and
grouped compositions, expanded surfaces at their real sizes, live activities in
both seats, HUDs in both shapes, and settings panes in Droppy's own Settings
chrome. A droplet that looks right in the harness looks right in Droppy, because
the harness draws with the same design system and the same metrics the app does.
See <doc:Harness>.

What the harness does not simulate is arbitration: which droplet wins the
compact seat, what happens when a HUD arrives while Droppy's own owns the notch
or waits in the HUD queue, what the shelf does when the user collapses it under
a takeover. The harness lists every notification a droplet posts in its effects
log and answers `.shown` at once. Those are host
decisions, and the honest way to develop against them is to handle a refusal
rather than to assume one never comes.

## Checking from inside a droplet

Nothing in the SDK reports "is this surface mounted", deliberately: a droplet
that branches on host capability ages badly, because the branch is still there
long after the capability arrives. Handle a refusal instead, that code stays
correct in both worlds:

```swift
if !host.hud.present(request) {
    // Not an error. The surface was taken, or this Droppy does not
    // mount it. Either way the moment has passed; do not retry.
    host.log.debug("HUD not shown")
}
```

Use ``DroppyKit/DropletHost/isGranted(_:)`` to hide affordances for a capability the user
did not grant. That is a different question from whether the host mounts the
surface, and it is the one worth asking in your own UI.

## Topics

### Related

- <doc:Harness>
- <doc:DesignGuidelines>
- <doc:Submitting>
