# Vela Integration

Contribute commands, instant and async ranked search results, rich inspector previews, Cmd+K Liquid Menu actions, fallback search actions, and `/slash` commands directly into Allie's Vela launcher.

## Overview

Adopt ``VelaProviding`` on your droplet and declare the `vela` capability (``DropletPermission/vela``) plus `kit.minAPI` `1.35.0` in `droplet.json`. Every protocol requirement has a clean default implementation, so a droplet only implements the parts it needs.

Unlike ``DropletLauncherService`` (which lets a droplet build its own separate launcher), ``VelaProviding`` puts your droplet natively inside Allie's built-in Vela Spotlight launcher and Vela AI.

## Commands and live search

Return static commands from ``VelaProviding/velaCommands`` so Vela can match them immediately by title, keyword, or alias. Implement ``VelaProviding/searchVela(query:context:)`` to return live, ranked ``DropletVelaResult`` rows:

```swift
extension IssuesDroplet: VelaProviding {
    var velaCommands: [DropletVelaCommand] {
        [
            DropletVelaCommand(
                id: "new-issue",
                title: "New issue",
                subtitle: "Create a draft issue",
                keywords: ["bug", "ticket"],
                alias: "new",
                systemImage: "plus.circle.fill"
            )
        ]
    }

    func searchVela(
        query: String,
        context: DropletVelaSearchContext
    ) async -> [DropletVelaResult] {
        guard !context.isEmptyQuery else { return [] }
        return matchingIssues(for: context.normalizedQuery).map { issue in
            DropletVelaResult(
                id: issue.id,
                title: issue.title,
                subtitle: issue.identifier,
                icon: .symbol("circle.inset.filled"),
                relevance: 0.9,
                badges: [issue.status],
                hasPreview: true
            )
        }
    }
}
```

Vela cancels in-flight async search tasks automatically whenever the user types the next keystroke. Check `Task.isCancelled` around network or disk work so stale queries drop immediately.

## Rich previews and Cmd+K actions

Set `hasPreview: true` on a ``DropletVelaResult`` and return a SwiftUI view from ``VelaProviding/makeVelaPreview(for:context:)`` to populate Vela's right-hand split inspector.

Return secondary actions from ``VelaProviding/velaActions(for:)`` to populate Vela's Cmd+K Liquid Menu with optional keyboard chords, section groups, and destructive styling. Handle both Return (`actionID == nil`) and secondary actions in ``VelaProviding/performVelaAction(resultID:actionID:context:)``, returning a ``DropletVelaOutcome`` (`.dismiss`, `.stay`, `.copy`, `.paste`, `.presentDetail`, `.openSettings`, `.toast`, or `.failed`).

## Slash commands and Vela AI

Declare ``DropletVelaSlashCommand`` values in ``VelaProviding/velaSlashCommands`` to offer scope chips in Vela and slash tools inside Vela AI (`availableInAI: true`).

## Driving Vela from your droplet

Read ``DropletHost/vela`` (``DropletVelaService``) to open Vela pre-filled with a query or scope, dismiss it, call ``DropletVelaService/invalidateResults()`` when your backing data changes, or post a brief footer status via ``DropletVelaService/presentStatus(_:)``.

## Topics

### Protocol and service

- ``VelaProviding``
- ``DropletVelaService``
- ``DropletVelaHosting``
- ``DropletUnavailableVelaService``

### Models

- ``DropletVelaCommand``
- ``DropletVelaSearchContext``
- ``DropletVelaResult``
- ``DropletVelaIcon``
- ``DropletVelaPreviewContext``
- ``DropletVelaAction``
- ``DropletVelaActionContext``
- ``DropletVelaOutcome``
- ``DropletVelaSlashCommand``
