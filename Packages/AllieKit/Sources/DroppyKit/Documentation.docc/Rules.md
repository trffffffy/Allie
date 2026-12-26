# Rules

What a droplet never does inside Droppy, why, and how to ask for an exception.

## Overview

A droplet is native code in Droppy's process. Its windows are Droppy's
windows, its event taps run on Droppy's Accessibility trust, its preferences
land in Droppy's own, and when it crashes, Droppy crashes. Nothing sandboxes
one from the other, which is what lets a droplet draw real SwiftUI on the
notch, and also why the few rules on this page are not taste: each one is a
way a droplet breaks Droppy, another droplet or the user's Mac, and each one
already reached the Store at least once.

You never discover them in review. `droppykit lint` checks every rule here,
on the sources, the manifest, `Package.swift` and the built bundle's imported
symbols, and names the file, the line and the DroppyKit API to use instead.
`droppykit validate` ends with it, `droppykit submit` runs it before anything
is pushed, and the Store's pipeline runs the same file, from the DroppyKit
commit the Store pins. The rule id in each heading is the one the lint
prints.

```bash
droppykit lint
```

### No windows of your own over the notch

`own-window`, `host-windows`

Do not create an `NSWindow` or `NSPanel`, subclass one, or set a window
level.

Droppy's notch, shelf, HUDs, live activities and lock screen are windows at
levels Droppy chose, and Droppy decides which of them shows when: one HUD at
a time, out of the way of a file drag, handed over cleanly at the lock
screen, per display, never over a full-screen app. A panel of your own is in
none of that. It covers the camera and the HUD under it, takes the clicks
meant for the shelf, stays up over the lock screen and on the wrong display,
and keeps running after the droplet is switched off. Two droplets that each
bring one fight each other too.

Use what Droppy draws instead:

- An expanded surface (``DroppyKit/ExpandedSurfaceProviding``, presented with
  ``DroppyKit/DropletNotchSurfaceService/presentExpandedSurface(_:)``) for
  anything that needs the room.
- A desktop backdrop (``DroppyKit/DropletDesktopBackdropService`` via
  ``DroppyKit/DropletHost/desktopBackdrop`` with the `desktop-backdrop`
  capability, DroppyKit 1.33.0) for live wallpapers or SwiftUI views behind
  desktop icons.
- A HUD (``DroppyKit/DropletHUDService``) for a moment, a live activity for
  something running, a shelf widget for something to look at, and your
  settings page for everything else.
- The system's own dialogs, an `NSOpenPanel`, an `NSSavePanel`, an `NSAlert`,
  are fine, as long as you leave their level alone.

Droppy's own windows (`NSApp.windows`) are not an API either. They change in
every release; ``DroppyKit/DropletEnvironmentService/notchGeometry`` says
what the notch is, and ``DroppyKit/DropletNotchSurfaceService`` what is on it.

### No menu bar items of your own

`own-status-item`

Never create an `NSStatusItem`. Droppy shows one icon in the menu bar, the
Command Center, and a droplet's menu bar extra is a tile there:
``DroppyKit/MenuBarExtraProviding`` with the `menu-bar` capability.

The menu bar is the scarcest room on a Mac. On a notched Mac an item past the
camera is simply not drawn, and Droppy can neither order, hide nor remove an
item it did not create, so a droplet's own item outlives the droplet being
switched off. A tile goes with the droplet, and the user arranges it with
the others.

### No private API

`private-api`, `dynamic-lookup`

No `dlopen` of a private framework, no `CGS…` or `SLS…` call, no
`@_silgen_name` or `@_spi`, no swizzling (`method_exchangeImplementations`,
`class_replaceMethod`). Looking a class or a selector up by name
(`NSClassFromString`, `NSSelectorFromString`) is a warning, because it gets
past every check the compiler and review make.

Private API changes without notice in any macOS update, a point release
included, and when it does, the call crashes inside Droppy, for everyone who
installed the droplet, before anyone could ship a fix. It is
also exactly the code a reviewer cannot judge. Use the public API, or the
DroppyKit service that does the job; when there is neither, that is a
missing API, and the way to say so is below.

### Never write Droppy's defaults

`host-defaults`, `global-preferences`

In a droplet, `UserDefaults.standard` (and `UserDefaults()`, and
`@AppStorage` without a `store`) is Droppy's own preferences. A write there
can collide with a key of Droppy's or another droplet's, survives the droplet
being removed, and leaks into the settings Droppy lists and resets. Reading
Droppy's keys is no better: they are not an API and change without notice.
Writing the global domain (`NSGlobalDomain`, `kCFPreferencesAnyApplication`)
changes the setting for every app on the Mac.

- ``DroppyKit/DropletPreferencesService`` (`host.preferences`) for your own
  values: namespaced to your droplet, and it tells Droppy to re-read what you
  offer when one changes.
- `host.preferences.userDefaults` (DroppyKit 1.23.0) when a library or
  `@AppStorage` needs a `UserDefaults`: the droplet's own suite, which Droppy
  names and ``DroppyKit/DropletPreferencesService/removeAll()`` clears. Hand it
  to `.defaultAppStorage(_:)` at the root of every view you give Droppy, and a
  plain `@AppStorage` there reads it.
- The Keychain for secrets (<doc:GoodCitizen>, "Secrets go in the Keychain").

### No global taps, no synthetic input

`event-tap`, `synthetic-input`, `global-monitor`

No `CGEvent` tap, no posted `CGEvent`, and, as a warning, no
`NSEvent.addGlobalMonitorForEvents` or `addLocalMonitorForEvents`.

A tap sees every key and click on the Mac through the Accessibility and Input
Monitoring permission the user gave Droppy, not your droplet. A tap that
consumes events swallows keys from every app, and one that answers slowly
stalls typing everywhere until macOS switches it off. A posted event types or
clicks into whatever app is in front, in Droppy's name. A monitor in Droppy's
process sees every event Droppy gets, for every surface, not only yours.

- ``DroppyKit/DropletShortcutsService`` (`host.shortcuts`, with the
  `global-shortcuts` capability) for a hotkey: no tap at all, and the user can
  change it on Droppy's Shortcuts page.
- A gesture on your own view for anything inside it.

A droplet that cannot exist without a tap (a Dock replacement, say) asks for
an exception, and then runs the tap on its own thread
(<doc:GoodCitizen>, "Keyboard event taps get their own thread").

### Leave Now Playing to Droppy

`now-playing`

No `MPNowPlayingInfoCenter`, no `MPRemoteCommandCenter`. Droppy shows what is
playing and owns the media keys; a droplet that publishes Now Playing info or
takes the remote commands silences the user's own player. Show what is
playing with ``DroppyKit/DroppyNowPlayingPlayer``, Droppy's own player.

### No administrator rights, and processes with a deadline

`admin-privileges`, `process`

Nothing asks for an administrator password: no `with administrator
privileges`, no `sudo`, no `AuthorizationExecuteWithPrivileges` or
`SMJobBless`. The prompt would carry Droppy's name for code Droppy did not
write.

Starting a process (`Process`, `posix_spawn`, `NSAppleScript`, `osascript`)
is allowed and is a warning, because it is where droplets hang: run it the
way <doc:GoodCitizen> shows, with a termination handler, output read while
it runs, a deadline and the whole process group stopped on the deadline and in
``DroppyKit/Droplet/deactivate()``.

### Live activities and HUDs take their turn

`la-priority`, `hud-priority`, `hud-duration`

- A live activity's priority is a band, not a bid:
  `DropletLiveActivityPriority` (`.ambient`, `.status`, `.progress`,
  `.countdown`, `.attention`, DroppyKit 1.23.0; see <doc:LiveActivities>). Droppy compares
  bands, so a raw number only hides what the row is, and one outside 0...1000
  only ties with the top of it.
- `.high` on a HUD is for the direct answer to something the user just did, a
  button or a shortcut. Anything that happens on its own is `.normal`.
- A HUD without a duration stays until something takes it down, so the
  droplet that presents one calls
  ``DroppyKit/DropletHUDService/dismiss(id:)`` when its moment is over.

### The host owns a widget's box

`widget-insets`, `widget-fixed-frame`, `widget-width-branch`, `widget-card`,
`widget-padding`, `wash-only`, `wash-size`, `widget-segmented`,
`no-entrance`, `repeat-forever`, `settings-glass`

A shelf widget sits in a box Droppy sizes, pads, clips and animates, alone, in
a row, wrapped around the camera and at every shelf size, so the widget pads
once with `context.contentInsets` (or lets the 1.23.0 scaffold pad), fills the
box, branches on the mode rather than a width, draws no card of its own, and
uses Droppy's wash controls. Nothing Droppy mounts plays an entrance of its
own or animates forever. Shelf controls, tiles and search fields use pure flat
wash fills (``DroppyKit/AdaptiveColors/notchSurfaceCardFill`` /
`DroppyWash*ButtonStyle`) with no `.stroke` or `.strokeBorder` at rest or on
hover; never scale tiles or controls outward on hover (`scaleEffect > 1.0`)
inside a shelf widget or `ScrollView` because 16pt slot walls clip the edges
(use wash fill lift and inward press `<= 1.0`, e.g. `0.96-0.97`); keep uniform
heights (`headerControlSize`, `row`) and square optical SF Symbol frames across
every header or action row; and use ``DroppyKit/DroppyShelfSearchField``
(1.35.0) for shelf search instead of custom search chrome or `.roundedBorder`
boxes with separate close buttons. The reasons, with pictures, are in
<doc:DesignGuidelines> and <doc:ShelfWidgets>.

### The manifest, the package and the folder

`manifest-code`, `entry-point`, `package-pin`, `min-app-version`,
`min-macos`, `license`, `creator-name`, `tests`, `submission-files`,
`scaffold-leftovers`, `own-icon`

These are the Store's rules, read before you push. They cannot be waived:

- `Droplet.id` equals the manifest's `id`; `surfaces` lists exactly what the
  droplet conforms to.
- An expanded surface is presented from somewhere: a widget, a shortcut, a
  launcher entry or a `droppy://droplet/<id>/` route.
- `Package.swift` requires DroppyKit `from:` exactly `kit.minAPI`; nothing
  else. `droppykit update --raise` moves both.
- `minAppVersion` is at least the first Droppy that ships `kit.minAPI`
  (COMPATIBILITY.md), and `platforms` is no newer than `minMacOS`.
- An open source `source.license` comes with a `LICENSE` file.
- A community droplet's `creator.name` is its maker's, never Droppy's.
- No tests under `Sources/`, and nothing in the merge request the Store does
  not take.
- The scaffold's placeholders are replaced, all but the icon, and the icon is
  Jordy's (<doc:Icons>).

### The harness is not a test mode

`harness-branch`

``DroppyKit/DropletEnvironmentService/isHarness`` is for diagnostics. A
droplet that draws demo data or skips work in the harness shows review
something it does not ship. Put sample data in the harness target.

## Asking for an exception

Some droplets cannot exist without one of these rules bending: a Dock
replacement draws its own panels and watches the pointer, a clipboard tool
pastes for the user. That is what an exception is for, and asking is a
normal part of submitting, not a mark against the droplet.

1. **Ask early.** Before you build around it, open an issue in the Store
   repository (or say so at the top of your merge request): what the
   droplet does, which rule, why no DroppyKit API does the job, and what the
   user sees and switches on. Often the answer is an API that already exists
   or one DroppyKit should grow, and then nobody needs an exception.
2. **Waive it where it happens.** In the source, on the line or on its own
   line just above it:

   ```swift
   // droppykit-lint: allow event-tap: listen-only, on its own thread, agreed in droplets#142
   let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                               options: .listenOnly, eventsOfInterest: mask,
                               callback: callback, userInfo: nil)
   ```

   `allow-file <rule>: <why>` waives a rule for the whole file, for a file
   that is the exception (a panel controller, say). The reason is required:
   the lint refuses a waiver without one, and reports one that no longer
   waives anything.
3. **Review reads every waiver.** The lint prints them, `droppykit submit`
   lists them in the merge request's Lint section, and the pipeline prints
   them again. A maintainer agrees by merging; a waiver nobody agreed to
   comes back as a review comment.
4. **It is still off until the user turns it on,** and it stops in
   ``DroppyKit/Droplet/deactivate()`` (<doc:GoodCitizen>).

An exception covers that droplet and that use. A new use is a new
conversation, and a waiver copied into a new droplet starts it again.

If you build with a coding agent: an agent never adds a waiver on its own.
A waiver is a decision a person makes with a maintainer, and the DroppyKit
MCP server's instructions say so.

## See Also

- <doc:GoodCitizen>
- <doc:DesignGuidelines>
- <doc:Submitting>
- <doc:Icons>
