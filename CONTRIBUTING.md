# Contributing to Allie

Thanks for helping improve Allie. Start with the [architecture guide](docs/architecture.md) and check existing issues before opening a new one.

## Development setup

Requirements: macOS 15 or later, Xcode with Swift 6.2 or later, and Git. `AllieKit` is embedded locally at `Packages/AllieKit`, so no external SDK bootstrap is needed:

```bash
swift build
swift test
```

To build the universal app on either an Intel or Apple Silicon Mac:

```bash
./build.sh
```

The output is `build/Allie.app` and `build/Allie.zip`. The DMG packaging entry point is `./build-dmg.sh --build`.

For CI, GitHub Actions runs `swift build`, `swift test`, and `scripts/build-sdk-framework.sh` directly on Apple Silicon and Intel runners.

## Code conventions

- Follow the existing Swift and SwiftUI style; use AppKit where the macOS integration needs it.
- Keep UI state with its owning model and keep views focused on presentation.
- Use the existing design tokens for visual changes.
- Add focused tests for behavior changes. Avoid changing unrelated files.
- Respect the separate licenses of third-party code and assets.

## Issues and pull requests

Use the issue templates for bugs, feature requests, or compatibility reports. Include the Allie and macOS versions, hardware, and reproduction steps. For a pull request, describe the behavior changed, the checks run, and any limitations. Keep each change focused and update documentation when behavior changes.
