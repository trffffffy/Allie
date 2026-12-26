# Thunderstorm Integration

Contribute commands, instant and async ranked search results, rich inspector previews, Cmd+K Liquid Menu actions, fallback search actions, and `/slash` commands directly into Droppy's Thunderstorm launcher.

## Overview

Adopt ``ThunderstormProviding`` on your droplet and declare the `thunderstorm` capability (``DropletPermission/thunderstorm``) plus `kit.minAPI` `1.35.0` in `droplet.json`. Every protocol requirement has a clean default implementation, so a droplet only implements the parts it needs.

Unlike ``DropletLauncherService`` (which lets a droplet build its own separate launcher), ``ThunderstormProviding`` puts your droplet natively inside Droppy's built-in Thunderstorm Spotlight launcher and Thunderstorm AI.

## Commands and live search

Return static commands from ``ThunderstormProviding/thunderstormCommands`` so Thunderstorm can match them immediately by title, keyword, or alias. Implement ``ThunderstormProviding/searchThunderstorm(query:context:)`` to return live, ranked ``DropletThunderstormResult`` rows:

```swift
extension IssuesDroplet: ThunderstormProviding {
    var thunderstormCommands: [DropletThunderstormCommand] {
        [
            DropletThunderstormCommand(
                id: "new-issue",
                title: "New issue",
                subtitle: "Create a draft issue",
                keywords: ["bug", "ticket"],
                alias: "new",
                systemImage: "plus.circle.fill"
            )
        ]
    }

    func searchThunderstorm(
        query: String,
        context: DropletThunderstormSearchContext
    ) async -> [DropletThunderstormResult] {
        guard !context.isEmptyQuery else { return [] }
        return matchingIssues(for: context.normalizedQuery).map { issue in
            DropletThunderstormResult(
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

Thunderstorm cancels in-flight async search tasks automatically whenever the user types the next keystroke. Check `Task.isCancelled` around network or disk work so stale queries drop immediately.

## Rich previews and Cmd+K actions

Set `hasPreview: true` on a ``DropletThunderstormResult`` and return a SwiftUI view from ``ThunderstormProviding/makeThunderstormPreview(for:context:)`` to populate Thunderstorm's right-hand split inspector.

Return secondary actions from ``ThunderstormProviding/thunderstormActions(for:)`` to populate Thunderstorm's Cmd+K Liquid Menu with optional keyboard chords, section groups, and destructive styling. Handle both Return (`actionID == nil`) and secondary actions in ``ThunderstormProviding/performThunderstormAction(resultID:actionID:context:)``, returning a ``DropletThunderstormOutcome`` (`.dismiss`, `.stay`, `.copy`, `.paste`, `.presentDetail`, `.openSettings`, `.toast`, or `.failed`).

## Slash commands and Thunderstorm AI

Declare ``DropletThunderstormSlashCommand`` values in ``ThunderstormProviding/thunderstormSlashCommands`` to offer scope chips in Thunderstorm and slash tools inside Thunderstorm AI (`availableInAI: true`).

## Driving Thunderstorm from your droplet

Read ``DropletHost/thunderstorm`` (``DropletThunderstormService``) to open Thunderstorm pre-filled with a query or scope, dismiss it, call ``DropletThunderstormService/invalidateResults()`` when your backing data changes, or post a brief footer status via ``DropletThunderstormService/presentStatus(_:)``.

## Topics

### Protocol and service

- ``ThunderstormProviding``
- ``DropletThunderstormService``
- ``DropletThunderstormHosting``
- ``DropletUnavailableThunderstormService``

### Models

- ``DropletThunderstormCommand``
- ``DropletThunderstormSearchContext``
- ``DropletThunderstormResult``
- ``DropletThunderstormIcon``
- ``DropletThunderstormPreviewContext``
- ``DropletThunderstormAction``
- ``DropletThunderstormActionContext``
- ``DropletThunderstormOutcome``
- ``DropletThunderstormSlashCommand``
