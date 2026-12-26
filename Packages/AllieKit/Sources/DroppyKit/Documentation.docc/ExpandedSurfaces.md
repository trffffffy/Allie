# Expanded Surfaces

A takeover on the notch, for something that needs the whole shelf.

## Overview

An expanded surface replaces the shelf's normal contents with yours: a picker, a
form, a full view of something a widget can only summarise. It is the biggest
thing a droplet can put on screen, and the one that most needs restraint:
while it is up, the user cannot see anything else Droppy would have shown.

Requires the `expanded-surface` capability.

### Declaring one

```swift
extension WorldClockDroplet: ExpandedSurfaceProviding {
    public var expandedSurfaces: [ExpandedSurfaceDescriptor] {
        [
            ExpandedSurfaceDescriptor(
                id: "clocks-detail",
                title: "World Clock",
                systemImage: "globe",
                suppresses: [.shelfWidgets, .autoCollapse]
            )
        ]
    }
}
```

### What it suppresses

``DroppyKit/ExpandedSurfaceHostSuppression`` is the host chrome your surface turns off
while it is presented. Ask for the least you need:

| Option | Turns off |
| --- | --- |
| `shelfWidgets` | The normal widget row |
| `favoritesBar` | The favourites strip |
| `floatingNavLane` | The floating navigation lane |
| `notificationBanners` | Nothing: Droppy never honours it from a droplet. Banners never draw over the open shelf; they wait for it to close |
| `autoCollapse` | The shelf closing on its own |
| `outsideClickDismissal` | Clicking away closing it |
| `swipeGestures` | Swipe-to-close |

`takeover` is the full set. Reach for it only when a stray click really would
lose the user's work: suppressing `outsideClickDismissal` means the obvious way
out stops working, and a surface that traps someone is worse than one that
closes early.

### Sizing

```swift
public func expandedSurfaceSize(
    _ id: ExpandedSurfaceID,
    fitting proposal: ExpandedSurfaceSizeProposal
) -> CGSize? {
    CGSize(width: proposal.standardSize.width, height: CGFloat(clocks.count) * 44 + 64)
}
```

Return `nil` to take `proposal.standardSize`. The proposal also carries
`maximumSize`, the surface kind, and the display, so a surface can be shorter on
a small screen.

The shelf asks on its layout passes, and again while your surface is up each
time the droplet broadcasts a state change: its `objectWillChange` fires (when
the droplet is an `ObservableObject`), one of its keys in
``DroppyKit/DropletPreferencesService`` changes, an `@Observable` property read
during the previous call changes (when it is not), or
``DroppyKit/DropletInstallStateService/statePublisher`` fires. That ask repeats
the shelf's last proposal, and the shelf re-lays itself out only when your
answer changed, so a surface that grows (the clock list above gaining a row)
resizes the shelf without you doing anything else. A burst of broadcasts costs
one call, at most about four a second.

Droppy hears the droplet object, not the provider. When the provider is a
separate object, a session the droplet owns, forward its `objectWillChange` to
the droplet's own, or store the value in preferences. (`@Observable` state is
heard wherever it lives, but only for a droplet that is not itself an
`ObservableObject`.) Droppy 16.0.1 and earlier asked only on layout passes the
shelf made for its own reasons, so a surface that grew stayed at its old size
until something else moved the shelf.

### Changing a surface while it is up

``DroppyKit/ExpandedSurfaceProviding/expandedSurfaces`` is read when you
present, to find the descriptor for the id you asked for. A presentation keeps
that descriptor until it is dismissed, its suppressions above all: dropping
`autoCollapse` halfway through would close the shelf under the user, and adding
`outsideClickDismissal` would take away the way out they were using. A changed
descriptor applies on the next presentation.

A broadcast never dismisses a presented surface. If
``DroppyKit/ExpandedSurfaceHosting/expandedSurfaceProvider`` starts returning
another object, the shelf draws from that one; if it returns `nil`, the shelf
draws an empty surface until the user closes it. When a session ends, call
``DroppyKit/DropletNotchSurfaceService/dismissExpandedSurface(_:)`` before you
take its provider away.

Every size here is the **content area**: what your view draws in, and what
``DroppyKit/ExpandedSurfaceContext/availableSize`` hands you back, clamped. The host adds the
shelf's own chrome around it (the side insets, the cutout clearance, the slot
gutter), so a 400-point-tall answer is a 400-point-tall surface, not a
400-point-tall shell with your bottom row behind the shell's edge. The standard
size is a solo widget card in the shelf's minimum shell (352 × 93 on a notch,
370 × 93 as an island and on the camera island, where the shelf also clears
the camera pill above the surface); the ceiling is two thirds of the display
less the chrome.

### Masking the camera cutout

When an expanded surface has a top header row or wing controls that can frame
the notch housing or Camera Island pill, pass `notchWrap:` or `header:` on
``DroppyKit/ExpandedSurfaceDescriptor``. On notched displays and Camera Islands,
the host supplies bands in ``DroppyKit/ExpandedSurfaceContext/notchWrap``
(`context.isWrapped == true`, always `nil` on external displays), or leaves
`notchWrap` `nil` when the surface sits below the cutout. Wrap your root view in
``DroppyKit/ExpandedSurfaceBox`` so ``DroppyKit/ShelfWidgetHeader``,
``DroppyKit/ShelfWidgetScaffold``, ``DroppyKit/ShelfWidgetStageScaffold``, and
Droppy wash controls receive ``DroppyKit/ExpandedSurfaceContext/shelfWidgetLayout(usesAdaptiveForegrounds:foreground:)``
automatically.

A droplet that keeps an older `kit.minAPI` can still wrap (DroppyKit 1.24.3):
import DroppyKit with `@_weakLinked` and use the `notchWrap:` descriptor and
``DroppyKit/ExpandedSurfaceBox`` only when
`DroppyKitBuild.apiVersion >= SemanticVersion(1, 24, 0)`, with the classic
layout as the fallback.

### Presenting and dismissing

```swift
let presentation = host.notchSurface.presentExpandedSurface(
    ExpandedSurfacePresentationRequest(surfaceID: "clocks-detail", opensShelf: true)
)
```

``DroppyKit/ExpandedSurfacePresentation`` identifies **the presentation, not the surface**,
and the difference matters. Tearing a takeover down runs after the close spring
settles, and by then the user may have summoned the same surface again; a
teardown keyed on the surface id would kill the fresh one. Capture the
presentation you started with and compare before acting on a delayed callback.

``DroppyKit/ExpandedSurfaceProviding/expandedSurfaceDidDismiss(_:presentation:reason:)``
is called once per presentation, for every reason including your own dismissal.
``DroppyKit/ExpandedSurfaceDismissalReason`` tells you which: the user collapsed the
shelf, another surface pre-empted yours, the display changed, the shelf was
turned off, or host policy ended it.

### When Droppy says no

A presentation that opens the shelf, or lands in a shelf that is already open,
goes through the gate every programmatic open does (see
<doc:HUDsAndNotifications>). Present from your shortcut's handler or a click on
your widget and it happens at once. From a timer, Droppy returns `nil` while the
user is working in the shelf (the pointer on it, typing, another droplet's
takeover on it), during a file drag or a notification reply, and opens the shelf
only once a notification banner has finished. One takeover per display: yours
replaces your own, another droplet's only right after the user acted on yours,
and a takeover on one display never touches another's.

## See Also

- ``DroppyKit/ExpandedSurfaceProviding``
- ``DroppyKit/ExpandedSurfaceDescriptor``
- ``DroppyKit/ExpandedSurfaceHostSuppression``
- ``DroppyKit/DropletNotchSurfaceService``
