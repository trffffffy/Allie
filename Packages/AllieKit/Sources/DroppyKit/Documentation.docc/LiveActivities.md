# Live Activities

The compact row beside the notch, and the detail behind it.

## Overview

A live activity is Droppy's version of the Dynamic Island: a compact status that
stays visible while something is happening, in the wings either side of the
notch, or inside a floating island on a display without one. On the MacBook
Pro with the camera island it is the island again, with wings: a capsule as
tall as the camera pill, your two accessories either side of the pill, the way
the iPhone's compact live activities sit either side of its camera.

Only one droplet holds the compact seat at a time, and it never overlaps
Droppy's own activities or another droplet's. You publish a state; the host
decides who wins, where it goes and how it moves, with the same code and the
same springs it uses for its own.

### Publishing state

``DroppyKit/LiveActivityProviding/liveActivityState`` is a publisher. Emit a
``DroppyKit/LiveActivityState`` while you have something to say, and `nil` to stand down.

```swift
extension TeaTimerDroplet: LiveActivityProviding {
    public var liveActivityState: AnyPublisher<LiveActivityState?, Never> {
        activitySubject.eraseToAnyPublisher()
    }

    private func publishActivity() {
        activitySubject.send(
            LiveActivityState(
                priority: .countdown,
                kind: .timer,
                accessibilityTitle: "Tea timer",
                accessibilityValue: { [weak timer] in timer?.remainingText ?? "" }
            )
        )
    }
}
```

That is the whole state for DroppyKit 1.23.0 and later (`minAPI` 1.23.0):

- **`priority`** is a band, ``DroppyKit/DropletLiveActivityPriority``, never a
  number. See Priority bands below.
- **`kind`** says what the activity is about, so Droppy never shows two of the
  same thing. See One activity per kind below.
- **`accessibilityTitle`** names what the row shows. It does not tick.
- **`accessibilityValue`** is what the row reads now, as a closure the host
  calls when it needs it: VoiceOver reads it once a second while the row is up,
  and the stale check below reads it too. A counter that changes every second
  goes here, so the state you publish never changes for it.

Publish when the presentation changes (the band, the kind, the width, the
flags, the widget a tap opens) and leave the ticking to your views. The host
compares what you publish with the last state; a change of only the title or of
a raw number inside its band is applied in place, without re-arbitrating the
seat or redrawing the notch around it. Publish `nil` the moment your task ends.

### Priority bands

``DroppyKit/DropletLiveActivityPriority`` has five bands on the 0...1000 scale
the host compares, lowest first:

| Band | Value | For |
|---|---|---|
| `ambient` | 100 | Something that is simply true: a status, a clock, a price |
| `status` | 300 | A state the user chose and wants in view: a mode, a connection |
| `progress` | 500 | Work that runs and ends: a build, an upload, a sync |
| `countdown` | 700 | Time running out: a timer, a departure, a deadline |
| `attention` | 900 | Something to act on now: a failed build, a timer that rang |

Droppy compares bands, not numbers. Two activities in one band tie, whatever
numbers they published, and the tie goes to the activity whose presentation
changed most recently, never to the alphabetical id. A raw `priority:` from an
older droplet is read as the band it falls in, 200 points per band (100 is
`ambient`, 300 `status`, 500 `progress`), and anything outside 0...1000 as the
nearest end. No band takes the seat from Droppy's own activities.

Pick the band that says what the row is. Moving up a band to win is the one
thing the bands exist to stop, and a droplet that sits in `attention` while
nothing needs attention is a droplet users turn off.

### One activity per kind

Droppy has live activities of its own: Now Playing, the Pomodoro and Stay Awake
timers, the calendar ring, the download ring, recording, screen recording,
calls, the AI coding chip and TermiNotch. ``DroppyKit/DropletLiveActivityKind``
names each, and `custom` (the default) is everything else.

While one of Droppy's own activities of your kind holds the notch (music
playing or a paused track whose row is still up, a timer pinned to the notch,
a call, a recording), yours is not drawn at all, neither the row nor a
companion pill beside it, and your seat reads
``DroppyKit/DropletLiveActivitySeat/none(_:)`` with
``DroppyKit/DropletLiveActivityYieldReason/duplicatesBuiltIn``. Droppy's own
wins, the notch hands over on Droppy's own motion, and your row comes back by
itself when Droppy's ends. One of Droppy's that paints nothing at rest (a
paused track whose row has hidden, a timer that only shows on hover) does not
keep your row off a bare notch, but your activity never rides a companion
pill beside it. A droplet that plays podcasts declares `nowPlaying`
and never shows a second Now Playing beside Droppy's; a flight tracker is
`custom` and is compared with nothing.

Declare a kind only when your activity really is one. It never wins you
anything: a declared kind only ever stands down.

### The compact presentation

Two builders, one per wing. Each gets a ``DroppyKit/CompactLiveActivityContext``
(DroppyKit 1.23.0):

```swift
public func makeCompactLeading(context: CompactLiveActivityContext) -> AnyView {
    AnyView(
        Image(systemName: "cup.and.saucer")
            .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .medium))
            .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
    )
}

public func makeCompactTrailing(context: CompactLiveActivityContext) -> AnyView {
    AnyView(
        DroppyCompactClock { now in
            Text(timer.remaining(at: now))
                .font(.system(size: DroppyLiveActivityMetrics.labelFontSize, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
        }
    )
}
```

- `context.slotSize` is the part of the wing your accessory may fill, inside
  the padding the host applies at the wing's outer edge, by the row's height.
  On an island, where both accessories share one row, each gets half of it. The
  host clips to it.
- `context.compactShell` says how the row is laid out on the display it is
  mounted on: wings around a notch, one island row, or wings around the camera
  pill.
- `context.roundEndShift(diameter:)` (DroppyKit 1.27.0) seats a ring, a dot
  or a round glyph at your accessory's outer end in the row's round end, as
  far from the end as from the top and bottom, where Droppy's own rings sit:
  `.offset(x: -context.roundEndShift(diameter: 14))` on the leading
  accessory, `.offset(x: context.roundEndShift(diameter: 14))` on the
  trailing one. Glyphs and text stay where the slot puts them. It is
  compiled into your droplet and returns 0 on a host before 1.27.0, so it
  needs no check of its own: weak-link DroppyKit
  (`@_weakLinked import DroppyKit`) and keep your `kit.minAPI`.
- `context.presentation.phase` is ``DroppyKit/LiveActivityPresentationPhase``:
  `entering` while the host reveals the row, `steady` at rest, `leaving` while
  it takes the row away. The same value reaches your views live as
  `EnvironmentValues.dropletCompactPresentation`.

The zero-argument `makeCompactLeading()` and `makeCompactTrailing()` keep
working: the context factories' defaults call them, so a droplet built before
1.23.0 draws exactly what it drew. A droplet that implements the context
factories can leave the zero-argument ones out.

The space is small: 70pt per wing at rest, 120pt when the row is interactive.
Use `monospacedDigit()` on anything that ticks, or the row jitters as digits
change width.

### Sizing wings to content

A compact activity whose content needs narrower or wider wings than 70 points asks for it with
``DroppyKit/CompactLiveActivityPresentationMetadata/preferredWidth``:

```swift
LiveActivityState(
    priority: .countdown,
    kind: .timer,
    accessibilityTitle: "Tea timer",
    compactPresentation: CompactLiveActivityPresentationMetadata(
        id: "tea",
        accessibilityLabel: "Tea timer",
        accessibilityValue: "",
        preferredWidth: 84
    )
)
```

The host rounds it up to a 4-point step and holds it to 28...120 points per
wing (on the island, one centred row of 126...310, the camera island's width
for the same wings), and it only grows while the activity
stays published, so the shell never twitches as digits narrow. The companion
pill beside your row and the click zone around it move with it. With no
preferred width, `isInteractive` picks 120 or 70, as it always did (a Droppy
that embeds DroppyKit 1.23.0; before, the field was not read).

### A clock the host drives

``DroppyKit/DroppyCompactClock`` is the only timer a compact view needs. It
ticks on whole seconds (or any interval down to a thirtieth of a second) while
the row is up and at rest, and holds still while the host reveals the row,
takes it away, moves the notch for a shelf spring or conceals the notch, which
is exactly how Droppy's own compact rows tick. A `Timer`, a `Timer.publish`
sink, a `repeatForever` animation or a `TimelineView(.animation)` of your own
keeps running while nobody can see the row, at whatever rate you gave it.

On the camera island (``DroppyKit/DropletDisplayCutout/cameraIsland`` in
`host.environment.notchGeometry.cutout`, DroppyKit 1.22.0) the wings are the
same 70 and 120 points, either side of the camera pill and the 6 points Droppy
keeps clear of it (70 points on the 16-inch), and the row is 33 points instead
of 37, 2 points taller than the pill, Apple's compact activity, padded 11.5
points at its outer ends
(``DroppyKit/DroppyLiveActivityMetrics/islandContentInset``) whatever the
glyph's height, as on every island. The host splits your two accessories around the
pill itself, so nothing changes in a droplet that leaves its accessories their
natural size.

The row is the shell's own height on every display, not 37 points: the
measured notch (32 on a MacBook Air, more or less after the user's height
calibration), the camera pill, the island's height with the user's offset,
or the menu bar's height for a notch drawn on a display without a camera.
``DroppyKit/DropletNotchGeometry/compactRowHeight`` carries it (DroppyKit
1.22.0), and ``DroppyKit/DropletNotchGeometry/compactShell`` says how the row
is laid out there: wings around a notch, one island row, or wings around the
camera pill. The host pads and centres your accessories in that row itself.
A view that frames itself to a height reads
``DroppyKit/DroppyLiveActivityMetrics/rowHeight(on:)``, never
``DroppyKit/DroppyLiveActivityMetrics/rowHeight``, and one that draws its own
compact picture (a settings preview of the row) takes its padding from the
same two facts:

```swift
let geometry = host.environment.notchGeometry
// The row's outer ends: the notch's padding, or Apple's 11.5 on an island.
let endPadding = geometry.compactShell.usesNotchStyle
    ? DroppyLiveActivityMetrics.symmetricPadding(
        iconSize: DroppyLiveActivityMetrics.iconSize,
        notchHeight: DroppyLiveActivityMetrics.rowHeight(on: geometry),
        usesNotchStyle: true
    )
    : DroppyLiveActivityMetrics.islandContentInset
```

### Hover and the shelf

A droplet's live activity is a compact row and nothing else, exactly like
Droppy's own media, AI coding and File Tray activities. Hovering it or
clicking it does what hovering or clicking any of Droppy's activities does:
it opens the shelf, where your shelf widget is. The row hides while the shelf
is open and comes back when it closes.

``DroppyKit/LiveActivityProviding/makeExpanded(context:)`` is not mounted by
Droppy. It stays a requirement so droplets already built keep loading, but no
card grows out of the row. Controls that must stay reachable, Stop and Start
above all, belong in a shelf widget.

### How content appears

Every motion around your row is Droppy's own, run by the same code that runs
for Droppy's activities: the row unfolds out of the notch edge when it takes
the seat, the shelf opens and closes on its own springs, and the row returns
the way Droppy's own activities return after the shelf closes. You hand the
host views; the views take no entrance transition of their own.

The host enforces it (a Droppy that embeds DroppyKit 1.23.0, for droplets built
against any version). While the row is `entering` or `leaving`, every change
that reaches your views lands without an animation: a `.transition` on the
view you return lands at once instead of playing over the host's reveal, a
`repeatForever` started in `onAppear` starts without its animation and never
spins, and your own `.animation(_:value:)` modifiers stand aside. Animate
continuous motion from ``DroppyKit/DroppyCompactClock`` instead, which pauses
when nobody can see it.

What you do animate is what changes inside the row while it is up (`steady`),
such as a glyph that flips in a wing. Use ``DroppyKit/DroppyTransition``,
which carries Droppy's own curves:

```swift
Image(systemName: isCleaning ? "stop.fill" : "keyboard")
    .id(isCleaning)
    .transition(DroppyTransition.compactContent)
```

`DroppyTransition` is 1.8.0 API, so a droplet that uses it declares `minAPI`
1.8.0.

### Seats

``DroppyKit/DropletLiveActivityService/seat`` reports what you currently hold:

- ``DroppyKit/DropletLiveActivitySeat/compact``: the primary seat, while your
  row is actually mounted on a display. Whenever the host takes the row's views
  down, for any reason, you hear `none(.surfaceSuppressed)`.
- ``DroppyKit/DropletLiveActivitySeat/secondary``: your activity rides the
  round companion pill beside one of Droppy's own, drawn by
  `makeCompanionCompact(context:)`. Only an activity whose state sets
  `joinsPersistentActivitySet`, and whose user allowed it (see The companion
  pair), is seated there, after Droppy's own companions. Draw for the
  context's `slotSize`, the square Droppy's own companions draw their mark in:
  a glyph or a few characters, never your wing's layout; a progress ring
  declares itself and takes `ringDiameter` (see The companion pair). Anything
  larger is scaled down to it and clipped. A flick or a tap on the pill
  promotes your activity to `compact`, as with Droppy's own companions, and
  the activity it displaced takes the pill. On the camera island the same
  pill also carries an activity that held the island when Apple's own pill
  takes it (the microphone, camera or screen recording capsule macOS draws
  beside the camera): Droppy's island becomes that capsule's body and the
  activity buds out beside it, then merges back when Apple's pill goes
  (a Droppy that embeds DroppyKit 1.24.0). It rides there under the same
  rule as beside Droppy's own: only when the state sets
  `joinsPersistentActivitySet` and the user allowed it; otherwise it stands
  down with `none(.surfaceSuppressed)` until Apple's pill goes.
- ``DroppyKit/DropletLiveActivitySeat/none(_:)``: with a reason. Droplets see
  `idle` when they publish nil, `outranked` when another droplet wins,
  `surfaceSuppressed` while Droppy's own surfaces own the notch (media, timer,
  recording, meeting, HUD up, shelf open), `duplicatesBuiltIn` while one of
  Droppy's own activities of your kind holds the notch, and `stale` after half
  an hour of saying the same thing (below). `pairFull`, `displayIneligible`, and
  `userDisabled` are defined for future use and are not awarded to droplets
  today.

``DroppyKit/LiveActivityProviding/liveActivitySeatDidChange(_:)`` tells you when it moves.
Use it to stop work nobody can see. Losing the seat is normal, not an error.
A droplet holds compact only when none of Droppy's own activities want the
notch; when media plays it moves to the companion pill (or stands down, if it
does not join the persistent set), and when the shelf opens it stands down.

To stand down before your publisher catches up:

```swift
host.liveActivity.yield(reason: .idle)
```

The row leaves the notch at once, your seat reads `none` with the reason you
gave, and the activity stays down until your publisher emits a state that
differs from the last one, or `nil` and then a state again. Re-sending the
same state, as a publisher that ticks every second does, keeps it down (a
Droppy that embeds DroppyKit 1.22.0; before, only the reported seat changed
while the row stayed up).

### Stale rows stand down

A row about something that moves, in the `progress`, `countdown` or
`attention` band, that says the same thing for
``DroppyKit/DroppyLiveActivityMetrics/staleInterval`` (30 minutes) stands
down, seat `none(.stale)`, until it changes. Its clock restarts whenever you
publish a state that differs from the last one, and whenever your
`accessibilityValue` reads differently when the host checks (once a minute
while it is down). A countdown or a build that moves stays up on its own; an
"attention" row nobody attends to steps aside after half an hour. Give a live
row an `accessibilityValue` that says what changes (the time left, the time
elapsed), and it never goes stale while it is live.

The rule binds a droplet that declares DroppyKit 1.23.0 or later (`minAPI`),
the release that gives it `accessibilityValue` to stay fresh with. `ambient`
and `status` rows are static by nature (a mode, a connection, a total) and
stay as long as they are published, and so does every activity of a droplet
built against an older DroppyKit.

### Interactive rows

Set `isInteractive` on the state when your row needs the wider wings, 120
points instead of 70, for content that does not fit the resting row. The row
takes no clicks of its own, like every row of Droppy's: a click anywhere on it
opens the shelf (see Hover and the shelf), so a control drawn there is only a
picture of one. ``DroppyKit/DroppyLiveActivityControlStyle`` draws the 24pt
circular glyph Droppy's own media row shows; never a glass button style in
this row, which is island chrome. The controls a user presses belong in your
shelf widget.

Publish one stable state and keep it stable: a fixed band and a fixed
`isInteractive`, with what ticks in `accessibilityValue` and your views.
Flapping a band or a flag resizes the shell, re-arbitrates the seat and drops
hover. Publish `nil` only when the task truly ends, never to represent an idle
toggle. Start and Stop belong in your shelf widget, which exists whether or
not the row is published.

### The companion pair

Droppy's own activities pair as island plus detached pill, and a droplet's
may join them: while one of Droppy's activities owns the island, yours rides
the round companion pill beside it (seat `secondary`), drawn by
``DroppyKit/LiveActivityProviding/makeCompanionCompact(context:)`` for the
square in `context.slotSize`. Return a mark for that square, a glyph or a
ring; the default reuses your leading wing, which is usually too wide and is
scaled down to fit.

A progress ring is the one mark drawn larger than that square, as Droppy's own
Pomodoro, High Alert and calendar rings are: return
``DroppyKit/DropletCompanionMarkShape/ring`` from
``DroppyKit/LiveActivityProviding/companionMarkShape`` and draw the ring at
``DroppyKit/CompactLiveActivityContext/ringDiameter`` (24 points beside the
built-in notch, where the square is 19). Droppy then holds your mark to that
circle and clips it round. Anything the mark shows instead of the ring stays
sized for `slotSize`, so a glyph or a logo is the size of every other
companion's; keep its corners inside the circle (four fifths of the square,
as Droppy's own logos ink, is never clipped). What sits inside the ring is
yours to size with the ring. A host before DroppyKit 1.32.0 never asks for the
shape and holds every mark to the square, where `ringDiameter` reads the
square's side, so the same code draws the ring there as before.

Riding beside someone else's music or timer is a claim on their notch, so it
is the user's decision, not yours. Set `joinsPersistentActivitySet` to ask.
Once your droplet has asked, Droppy draws a "Show beside Droppy's activities"
switch on its Settings page, off until the user turns it on (a Droppy that
embeds DroppyKit 1.23.0). The answer is kept by Droppy, outside your
droplet's preferences, so neither `host.preferences` nor a reset of your
settings reads or changes it. Until the user turns it on, and
always for an activity that does not ask, there is no pill: the row is drawn
while the notch is otherwise bare and stands down, seat `none`, while Droppy's
own surfaces hold it. Never draw a switch of your own for it; nothing you
publish turns it on.

``DroppyKit/LiveActivityProviding/makeCompanionDetail(context:)`` is not
called: Droppy's companion pill grows on hover without an accordion. Design
the compact row and the mark to be complete on their own.

### Adopting 1.23.0

A droplet built against an older DroppyKit gets the host's guardrails without
a rebuild: band comparison and the tie rule, the kind check (as `custom`), the
companion switch, `preferredWidth`, the neutralised entrance and exit, and the
truthful seat. The stale limit is the one rule that waits for `minAPI` 1.23.0.
To use the new API, declare `minAPI` 1.23.0 and:

1. Publish `LiveActivityState(priority: <band>, kind: <kind>, ...)` instead of
   a raw number.
2. Move anything that ticks out of `accessibilityTitle` into
   `accessibilityValue` and your views.
3. Implement `makeCompactLeading(context:)` and `makeCompactTrailing(context:)`,
   lay out for `context.slotSize`, and drive motion from
   ``DroppyKit/DroppyCompactClock``.
4. Remove any `.transition`, `repeatForever` or timer of your own from the
   compact views, and any switch of your own for riding beside Droppy's
   activities.

## See Also

- ``DroppyKit/LiveActivityProviding``
- ``DroppyKit/LiveActivityState``
- ``DroppyKit/DropletLiveActivityPriority``
- ``DroppyKit/DropletLiveActivityKind``
- ``DroppyKit/CompactLiveActivityContext``
- ``DroppyKit/DroppyCompactClock``
- ``DroppyKit/DropletLiveActivitySeat``
- ``DroppyKit/DroppyLiveActivityMetrics``
