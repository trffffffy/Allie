# Droplet Setup

The lifecycle, the host, and the capabilities a droplet runs under.

## Overview

A droplet is created once per Droppy launch and activated when it is installed,
enabled, and not removed. It runs **in-process, on the main actor**, and shares
fate with the app.

That is why the Store is review-and-sign rather than open loading: a droplet has
Droppy's permissions, so a droplet is read before it is published.

### Lifecycle

``DroppyKit/Droplet/activate(host:)`` is called once, after the host's own managers are
up. Store the host: there is no global accessor, and if you did not keep it you
cannot reach it. Keep activation fast; the host runs it under a watchdog.

Throwing marks the droplet failed for the session. The user sees it as
unavailable on its Store page, with the error.

``DroppyKit/Droplet/deactivate()`` is called when the user disables or removes the
droplet. Tear down everything: timers, observers, windows, registered shortcuts.
After it returns the droplet must be inert.

``DroppyKit/Droplet/prepareForRemoval()`` is a veto. Return `false` to cancel a removal
that would leave something in a bad state (a transfer in flight, an unsaved
document). It defaults to `true`.

### The host

``DroppyKit/DropletHost`` is the whole surface. Every service is present whether or not
you may use it; the *effect* is gated. A call you lack the capability for
returns `false` or `nil` and is logged, so a missing grant never crashes.

```swift
func activate(host: DropletHost) throws {
    self.host = host
    if host.isGranted(.globalShortcuts) {
        host.shortcuts.register(id: "toggle", title: "Toggle World Clock", defaultShortcut: nil) {
            // …
        }
    }
}
```

Check ``DroppyKit/DropletHost/isGranted(_:)`` to hide an affordance you cannot honour,
not as a substitute for handling refusal, since capabilities can be revoked while
you run.

### Capabilities

Declare what you need in `droplet.json`. The user sees the list before
installing, so ask for what you use and nothing more. A long list is the single
most common reason a submission is sent back.

| Capability | Grants |
| --- | --- |
| `hud` | Presenting transient HUDs on the notch |
| `shelf-read` | Observing the shelf's state |
| `shelf-write` | Opening and closing the shelf |
| `expanded-surface` | Presenting takeover surfaces |
| `global-shortcuts` | Registering shortcuts the user can rebind |
| `clipboard-read` / `clipboard-write` | Reading and writing the pasteboard |
| `network-client` | Outbound network requests |
| `menu-bar` | A menu bar extra |
| `lock-screen` | A row or card widget on the lock surface |
| `ai` | Streaming responses from Droppy's configured AI providers and models |
| `thunderstorm` | Commands, live search, previews, actions, and `/slash` commands in Thunderstorm |
| `command-center` | Multi-size tiles, detail popovers, and live menu bar status in Command Center |
| `file-tray-actions` | Custom Quick Action drop orbs in File Tray and Notch Shelf |
| `clipboard-actions` | Custom actions on Clipboard history items |
| `transform-actions` | Custom file operations inside Droppy's Transform pipeline |
| `companion-widgets` | Live structured widget snapshots and quick actions in Droppy for iPhone |

The full list is ``DroppyKit/DropletPermission``.

### Storage

``DroppyKit/DropletPreferencesService`` namespaces every key to
`droplet.<your-id>.<key>`, so two droplets can both store `"interval"` without
colliding and neither can read the other's. That namespacing is why
``DroppyKit/DropletID`` forbids `.`: without the rule, droplet `a` writing `b.c` and
droplet `a.b` writing `c` are the same key.

Settings survive disable, re-enable, update, and removal. A user who removes and
reinstalls finds their configuration intact.

For files, ``DroppyKit/DropletEnvironmentService/containerDirectory`` is a private
per-droplet directory that persists across updates.

### Logging

Use ``DroppyKit/DropletLogService``, never `print`. A droplet runs inside an installed
app, and `print` from there goes nowhere a user or a reviewer can find.

```swift
host.log.info("activated for \(zone)")
```

## See Also

- ``DroppyKit/DropletHost``
- ``DroppyKit/DropletPermission``
- <doc:DesignGuidelines>
