# Host AI

Stream text from every AI provider and model the user configured in Droppy Settings, without managing API keys or spawning CLI tools yourself.

## Overview

Droppy manages on-device Apple Intelligence, cloud provider keys in the Keychain, custom OpenAI-compatible servers, and signed-in command-line AI tools under **Settings, Thunderstorm, AI**. Through ``DropletHost/ai``, any droplet with the `ai` capability (``DropletPermission/ai``) can inspect available models and stream replies while Droppy handles authentication, cancellation, and account usage tracking.

Host-bridged AI works whenever Droppy is licensed and AI is turned on in Settings, even if the user switched off the Thunderstorm launcher panel.

Available from DroppyKit 1.34.0: declare `kit.minAPI` `1.34.0` and the `ai` capability in `droplet.json`.

## Reading available models and state

Read ``DropletAIService/state`` for a live snapshot of host support, enabled status, tool discovery, models, and default selections, and subscribe to ``DropletAIService/stateDidChange`` to react when the user toggles AI, adds a provider key, or finishes CLI tool discovery:

```swift
let aiState = host.ai.state
if aiState.isReady {
    // Populate a picker from aiState.models or use aiState.defaultModelID.
}
```

Call ``DropletAIService/refresh()`` to nudge stale provider model catalogs and command-line tool discovery. If AI is off or no provider is configured, call ``DropletAIService/openSettings()`` to jump straight to **Settings, Thunderstorm, AI**.

## Streaming a reply

Build a ``DropletAIRequest`` with conversation ``DropletAIMessage`` turns (or the single-prompt convenience initializer) and iterate ``DropletAIService/stream(_:)``:

```swift
let request = DropletAIRequest(
    prompt: selectedText,
    systemPrompt: "Fix the grammar. Return the corrected text only.",
    modelID: "quick"
)

var output = ""
for try await delta in host.ai.stream(request) {
    output += delta
}
```

`modelID` accepts:

- `nil` or `"default"` for the user's default model.
- `"quick"` for the user's quick-question model (falling back to the default model).
- Any explicit `"providerID/modelID"` identifier from ``DropletAIState/models``.

Cancel the iterating `Task` to abort the underlying provider request cleanly. If you want the full trimmed response in one call, use ``DropletAIService/complete(_:)``.

## Handling errors

``DropletAIService/stream(_:)`` throws ``DropletAIError``:

- ``DropletAIError/unavailable(_:)`` when the host is older than 1.34.0, the droplet lacks the `ai` capability, or command-line tools are still being discovered.
- ``DropletAIError/disabled(_:)`` when AI is switched off in Settings or requires an active license.
- ``DropletAIError/noModel(_:)`` when no usable model matches the request.
- ``DropletAIError/provider(_:)`` when the provider rejects or fails the request.
- ``DropletAIError/cancelled`` when the request is cancelled.

## Testing in DroppyKitHarness

`DroppyKitHarness` provides `HarnessAIService` on `HarnessWorkspaceService` (`host.ai`), simulating models, state updates, and streaming replies in memory without network calls or CLI processes. Use `setEnabled(_:statusMessage:)`, `setModels(_:defaultModelID:quickModelID:)`, `setDiscoveringTools(_:statusMessage:)`, and `streamHandler` to exercise every state.

## Topics

### Service and types

- ``DropletAIService``
- ``DropletAIHosting``
- ``DropletAIState``
- ``DropletAIModel``
- ``DropletAIMessage``
- ``DropletAIRequest``
- ``DropletAIError``
