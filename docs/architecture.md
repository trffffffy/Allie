# Allie architecture

Allie is a macOS application built with SwiftPM, SwiftUI, and AppKit. The app combines a notch or floating island, a widget shelf, settings, and the Vela launcher.

## Main areas

| Location | Responsibility |
| --- | --- |
| `Sources/Allie/IslandModel.swift` | Island state and feature coordination |
| `Sources/Allie/IslandPanelController.swift` | macOS panel placement and presentation |
| `Sources/Allie/IslandViews.swift` | Island and dock SwiftUI views |
| `Sources/Allie/DesignTokens.swift` | Shared visual tokens |
| `Sources/Allie/AppSettings.swift`, `SettingsWindow.swift` | Preferences and settings UI |
| `Sources/Allie/NotchTimer.swift` | Timer and Pomodoro state |
| `Sources/Allie/ClipboardFeatureView.swift`, `ClipboardVelaBridge.swift` | Clipboard storage, presentation, and launcher integration |
| `Sources/Allie/Vela/`, `VelaIntegration.swift` | Launcher screens, search, and app integration |
| `Sources/Allie/ExtensionManager.swift`, `ExtensionHostServices.swift` | Extension lifecycle and host services |
| `Sources/Allie/Musique/`, `Sources/MusiqueBridge/` | Embedded Echo (Musique) engine and Objective-C ScriptingBridge wrappers |
| `Sources/Allie/LockScreen/` | Lock Screen manager, panel, settings, and sounds |
| `Sources/Allie/LiveActivity/` | Live Activity center, detached minimal bubbles, and metaball bridge |
| `Sources/Allie/Converter/` | Built-in File Converter used from the Shelf toolbar |
| `Packages/AllieKit/` | Embedded local `AllieKit` & `DroppyKit` Swift package |
| `Resources/`, `Helper/` | App assets and the Objective-C media helper |

## Build flow

`Package.swift` references the embedded local package at `Packages/AllieKit` (providing `AllieKit` and `DroppyKit`). SwiftPM builds the application and tests cleanly from a fresh clone. For the universal bundle, `build.sh` uses `scripts/build-sdk-framework.sh` to assemble the SDK framework for both architectures and combines the application slices with the app resources.

## Working on large files

Start with the type that owns the behavior. Extract cohesive views or models into their own files when changing that area; keep file-private helpers with their owner. Preserve behavior and add focused tests before moving state across model boundaries. SwiftPM discovers Swift files under `Sources/Allie` automatically.

## Third-party boundaries

The extension store is a runtime feature. The SDK is a build dependency with separate terms; the presence of a store does not establish permission to redistribute an SDK or an extension. See [third-party notices](../THIRD_PARTY_NOTICES.md).
