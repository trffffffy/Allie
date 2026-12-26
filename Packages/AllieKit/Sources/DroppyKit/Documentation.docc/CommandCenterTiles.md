# Command Center Tiles

Contribute native multi-size tiles (1x1 through 4x2), `.islandCompact` side widgets, Liquid Glass detail popovers, and optional menu bar status readouts to Droppy's Command Center.

## Overview

Adopt ``CommandCenterTileProviding`` on your droplet and declare the `command-center` capability (``DropletPermission/commandCenter``) plus `kit.minAPI` `1.35.0` in `droplet.json`.

Droplet tiles plug straight into Droppy's `CommandCenterTileRegistry`, supporting Edit Mode drag-reorder, resize handle stepping across `supportedSizes`, per-tile persisted `options`, and automatic JSON layout preservation across restarts and updates.

## Declaring tiles and rendering views

List each tile in ``CommandCenterTileProviding/commandCenterTiles`` and build its SwiftUI view in ``CommandCenterTileProviding/makeCommandCenterTileView(_:context:)`` using DroppyKit's house tile templates:

```swift
extension FocusDroplet: CommandCenterTileProviding {
    var commandCenterTiles: [DropletCommandCenterTileDescriptor] {
        [
            DropletCommandCenterTileDescriptor(
                id: "focus-toggle",
                title: "Focus mode",
                subtitle: "Silence distractions",
                systemImage: "moon.fill",
                supportedSizes: [.small, .wide, .large],
                defaultSize: .wide,
                supportsIslandCompact: true,
                supportsDetailPopover: true
            )
        ]
    }

    func makeCommandCenterTileView(
        _ tileID: DropletCommandCenterTileID,
        context: DropletCommandCenterTileContext
    ) -> AnyView {
        AnyView(
            DropletCommandCenterToggleTile(
                title: "Focus mode",
                subtitle: isActive ? "Active" : "Off",
                systemImage: "moon.fill",
                isOn: isActive,
                target: context.target,
                isEditing: context.isEditing
            ) {
                toggleFocus()
            }
        )
    }
}
```

Always obey `context.isEditing` (disable tap side effects while rearranging), `context.isLive` (pause polling when hidden), and `context.isPreview` (render representative data inside the tile gallery).

## House tile templates

DroppyKit ships five native Apple-grade tile templates matching Droppy's `CommandCenterDesign` (flat wash platters, zero card borders, filled SF Symbols, adaptive Light/Dark Mode, `0.96` press scale):

- ``DropletCommandCenterToggleTile``: solid highlight disc on active, cross-fading state.
- ``DropletCommandCenterSliderTile``: interactive horizontal (`.wide`, `.banner`, `.large`, `.hero`) or vertical (`.tall`) scrubber.
- ``DropletCommandCenterMetricTile``: monospaced rounded readout with optional progress bar or sparkline.
- ``DropletCommandCenterActionTile``: quick action tile with optional disclosure indicator.
- ``DropletCommandCenterListTile``: compact header and concentric `14pt` row hover highlights with ``DropletCommandCenterListItem`` rows.

## Detail popovers and live menu bar status

Implement ``CommandCenterTileProviding/makeCommandCenterDetailPopover(_:context:)`` to open a Liquid Glass detail sheet over Command Center when the user expands your tile (or calls `context.openDetail()`). Publish a ``DropletCommandCenterLiveStatus`` at 1 Hz or slower through ``CommandCenterTileProviding/commandCenterLiveStatus`` to display a compact readout beside Droppy's menu bar icon.

## Controlling Command Center

Use ``DropletHost/commandCenter`` (``DropletCommandCenterService``) to open or dismiss the panel, trigger ``DropletCommandCenterService/reloadTiles()`` when your tile descriptors change, open a specific tile's detail popover, or invalidate live status.

## Topics

### Protocol and service

- ``CommandCenterTileProviding``
- ``DropletCommandCenterService``
- ``DropletCommandCenterHosting``
- ``DropletUnavailableCommandCenterService``

### Descriptors and contexts

- ``DropletCommandCenterTileID``
- ``DropletCommandCenterTileSize``
- ``DropletCommandCenterTileRenderTarget``
- ``DropletCommandCenterTileDescriptor``
- ``DropletCommandCenterTileContext``
- ``DropletCommandCenterDetailContext``
- ``DropletCommandCenterLiveStatus``

### House tile templates

- ``DropletCommandCenterToggleTile``
- ``DropletCommandCenterSliderTile``
- ``DropletCommandCenterMetricTile``
- ``DropletCommandCenterActionTile``
- ``DropletCommandCenterListTile``
- ``DropletCommandCenterListItem``
