# HUDs and notifications

Put a moment of status in the notch, or a message in Droppy's banner stack,
and let Droppy take care of everything around it.

## Overview

A droplet has three ways to interrupt the user, and Droppy owns the rules for
all three, so no droplet's alert can overlap, cut off or erase another one,
Droppy's own included:

| You want | Use | What it is |
| --- | --- | --- |
| A moment of status: "Copied", a level, a ring that fills | ``DropletHUDService`` (`host.hud`) | A strip in the notch that may grow into a card |
| A message for the user: an alert, a reminder, a failure | ``DropletNotificationService`` (`host.notifications`, 1.23.0) | A row in Droppy's banner stack |
| The shelf, opened onto your widget or taken over | ``DropletShelfService/open(revealing:)``, ``DropletNotchSurfaceService/presentExpandedSurface(_:)`` | The expanded shelf |

The rule of thumb: if the user would want to read it later, it is a
notification. If it only makes sense right now, it is a HUD. If it runs for
minutes, it is a live activity (see <doc:LiveActivities>).

Everything on this page is enforced by Droppy itself, for every installed
droplet, whatever DroppyKit it was built with. The 1.23.0 APIs below add the
data-only shapes; the queue, the bounds and the gate apply to every droplet
without a rebuild.

## HUDs: one fair queue

Droppy keeps one queue for every droplet HUD in front of its own HUD manager,
the one that runs the battery, Caps Lock and Wi-Fi HUDs. A droplet HUD gets
the notch when the manager's droplet slot is free, and enters on the same
close-then-successor beat every Droppy HUD uses.

- **First in, first out within a band.** A HUD with another id waits its
  turn, whoever presented the one on screen, your own droplet included. The
  same id updates in place, on screen or waiting.
- **Bands order the queue.** `.high` goes before `.normal`, `.normal` before
  `.low`. A higher band takes the notch from a lower one only after that one
  has been on screen for a second (Droppy's own shortest HUD), never from
  under the pointer, and the HUD it displaced comes back afterwards with the
  time it had left.
- **`.high` follows the user.** Droppy honours `.high` only right after a
  user action addressed to your droplet: a click inside its widget, HUD card
  or takeover, one of its shortcuts, a click on one of its notifications.
  A click on anything else (Droppy's own widget, another droplet's beside
  yours) and a key press do not count. Presented from a timer or a network
  reply, it queues as `.normal`.
- **A HUD with no duration takes turns.** After a second on screen it gives
  the notch to a timed HUD of its own band, which would otherwise wait out
  minutes behind it, and comes back when that one is done. Two HUDs with no
  duration wait for each other first in, first out.
- **Droppy's own HUDs come first.** A notification banner, a media key or a
  system HUD takes the notch from a droplet HUD, and the droplet HUD comes
  back after it for the time it had left. Locking the Mac ends it.
- **Nothing runs unseen.** While a meeting, a screen recording, a Droppy
  Cloud upload or AirPods hold the notch, or the shelf is open on that
  display, a droplet HUD waits instead of running its clock where nobody can
  see it. One that is up when such a surface arrives steps back into the
  queue.

### Bounds

| Bound | Value |
| --- | --- |
| Time on screen | 30 seconds at most, counted from when the HUD first appeared (time displaced included, time under the open shelf not), for any duration including `nil`. A card the pointer is on stays until the pointer leaves. Presenting the id again is refused until you dismiss it. |
| Time waiting | The HUD's own duration, at least 4 seconds; 30 seconds for a `nil` one. Past it the HUD is dropped, also when it was waiting behind one of Droppy's own HUDs. Nothing is shown while the Mac is locked. |
| New HUDs | 6 a minute per droplet. Updates of a HUD on screen or waiting are free. |
| Waiting at once | 3 per droplet. |
| Shelf | A new HUD is refused while the shelf is open on that display. A HUD with no duration that is already up outlasts the shelf and comes back when it closes; a timed one is retired. |

`present(_:)` answers `false` for a refusal and `true` for a HUD that is on
screen or waiting. A refusal is not an error: the moment has passed, so do not
retry it in a loop.

### Strips the host lays out

A strip sits in the closed notch, and on a MacBook the middle of it is the
camera. Hand Droppy the two halves and it lays them out the way it lays out its
own HUDs and your live activity row: at the outer edges of the two wings
around a notch or the camera island, at the ends of one row on the floating
island, each half clipped to its own space.

A droplet that must keep loading on hosts before 1.23.0 can still use them
(DroppyKit 1.24.2): import DroppyKit with `@_weakLinked`, keep `kit.minAPI` at
its old value, and present the template request only when
`#_hasSymbol(DropletHUDCard.self)` is true, with the free-form request it drew
before as the fallback. That one check covers the strip, the card, its
actions and both template initializers; `droppykit validate` names them as
optional instead of raising the API you need.

```swift
host.hud.present(DropletHUDRequest(
    id: "copied",
    accessibilityLabel: "Link copied"
) {
    Image(systemName: "link")
} trailing: {
    Text("Copied")
})
```

Size what you put in each half with ``DroppyLiveActivityMetrics``, as you would
a live activity accessory. Never measure the cutout, and never draw anything
meant for the middle.

### Cards from data

A card is what Droppy's own low-battery and No Internet HUDs grow into. Hand it
a ``DropletHUDCard`` and Droppy draws it in exactly their layout, type, insets
and height: without actions the battery card (the symbol or a progress ring
leading, the title over a message beside it), with up to two
``DropletHUDAction`` buttons the No Internet card. Both card shapes share
Droppy's cutout-wrapping geometry automatically. Since the Droppy that
embeds DroppyKit 1.24.0 the battery card is Droppy's one island alert card
on every Mac: 310 points wide on every island, the text running under the
camera pill with the message up to four lines, and the same card under the
notch on a notched Mac. From the Droppy that draws its alerts as
the island pill, a card without actions is that pill: the art leading, the
title as a short bold tagline, ONE grey line of message, an optional value
at the trailing end (``DropletHUDCard/trailingText``), and a picture of your
own in the art slot through ``DropletHUDArt``; on a notched Mac it is the
same pill under the notch, as wide as the island's, its art beside the notch
and its lines just below it.

```swift
host.hud.present(DropletHUDRequest(
    id: "export",
    duration: 6,
    accessibilityLabel: "Export finished",
    card: DropletHUDCard(
        title: "Export finished",
        message: "Saved to Downloads.",
        systemImage: "checkmark.circle.fill",
        tint: .green,
        actions: [
            DropletHUDAction(title: "Show", isPrimary: true) { revealExport() }
        ]
    ),
    isExpanded: true
) {
    Image(systemName: "checkmark.circle.fill")
} trailing: {
    Text("Exported")
})
```

Re-present with the same id and `isExpanded` flipped to morph between the strip
and the card on Droppy's own spring. A click on a card's button counts as a user
action addressed to your droplet.

The free-form initializers keep working. Use them only for something the
templates cannot say, and then follow <doc:DesignGuidelines>.

## Notifications: Droppy's banner stack

A ``DropletNotification`` is data: a title, a body, an optional SF Symbol and
up to two buttons. Droppy draws it as a row in the same banner it uses for
Messages, Mail and every other app, with your droplet's name and icon.

```swift
let posted = host.notifications.post(DropletNotification(
    id: "price-\(symbol)",
    threadID: "prices",
    title: "\(symbol) crossed \(target)",
    body: "Now \(price).",
    actions: [DropletNotificationAction(id: "open", title: "Open chart")]
))
```

What you get without writing any of it:

- **The queue.** A banner waits behind whatever holds the notch, a system HUD,
  another banner, an open shelf, and comes out of the notch once it is free.
  Several arriving together stack as rows under one banner.
- **Threads.** Posts with the same `threadID` fold into one row with a count,
  the newest message on it, the way a conversation does.
- **Replacement.** Posting again with the same `id` updates that notification
  in place, on screen or waiting.
- **The user's rules.** Focus silences it like every app's banners, "Show
  previews" hides its body, the shelf's notification filter applies, and your
  droplet's page in Settings carries a **Show notifications** switch the user
  can turn off.
- **Bounds.** 10 new notifications a minute per droplet.
- **This Mac only.** A droplet's notifications are not mirrored to the paired
  iPhone.

Listen to ``DropletNotificationService/events`` for what happened:
`.shown`, `.opened` (the user clicked the row), `.action` (a button, by the id
you gave it) and `.dismissed` (also for one that left the queue unseen).
Events arrive on the main actor on the turn after the banner changed, never in
the middle of it, so posting or withdrawing from the handler is safe. A click and a button are user actions addressed to your droplet,
so a `.high` HUD or a shelf open you make in answer is honoured at once.

```swift
cancellable = host.notifications.events.sink { [weak self] event in
    if case .action(let id, "open") = event { self?.openChart(for: id) }
}
```

Notifications need the `notch-banner` capability and `minAPI` 1.23.0.
``DropletNotificationService/withdraw(id:)`` takes one away; Droppy takes all of
a droplet's away when it is switched off.

## Opening the shelf from code

``DropletShelfService/open(revealing:)`` and a takeover presented with
`opensShelf` go through one gate:

- **Right after a user action** addressed to your droplet (a click inside
  its widget, HUD card or takeover, its shortcut): at once.
- **While the user is working:** refused. The pointer on the open shelf,
  typing in it, another droplet's takeover on it, a file drag, a reply being
  written in a banner. A timer can never swap the shelf away from what the
  user is looking at.
- **While a notification banner is up:** after it. The call returns `true`;
  the open is dropped if the banner is still up 15 seconds later.

Takeovers are one per display. Yours replaces your own; another droplet's is
replaced only right after a user action addressed to yours, and presenting on
one display never touches another display's. Droppy never honours
``ExpandedSurfaceHostSuppression/notificationBanners`` from a droplet: banners
do not draw over the open shelf anyway, they wait for it to close.

## Topics

### HUDs

- ``DropletHUDService``
- ``DropletHUDRequest``
- ``DropletHUDPriority``
- ``DropletHUDStrip``
- ``DropletHUDCard``
- ``DropletHUDAction``

### Notifications

- ``DropletNotificationService``
- ``DropletNotification``
- ``DropletNotificationAction``
- ``DropletNotificationEvent``
- ``DropletNotificationHosting``

### Related

- <doc:LiveActivities>
- <doc:ExpandedSurfaces>
- <doc:HostSupport>
