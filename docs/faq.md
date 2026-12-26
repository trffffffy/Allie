# Frequently Asked Questions

### Why does macOS show a warning when opening Allie?
Release builds currently use **ad-hoc signing** rather than an Apple Developer ID certificate and notarization. Until notarized builds are available, remove only the quarantine flag from the app bundle:

```bash
xattr -d com.apple.quarantine /Applications/Allie.app
```

> Avoid `xattr -cr`, as it removes all extended attributes rather than just the Gatekeeper quarantine flag.

### Does Allie work on Intel Macs?
Yes. Release builds are **Universal (`arm64` + `x86_64`)** and require **macOS 15.0 or later**. Native Liquid Glass / Dynamic Glass activates automatically on **macOS 26+**.

### What is the difference between the Wings Store and AllieKit?
- **Wings Store** is available now inside **Settings → Wings** for browsing, installing, and importing compatible Wings (`.droplet`) bundles offline.
- **AllieKit** is the planned standalone SDK for third-party developers and is not yet publicly released in this repository.

### How do I open Vela?
Press `⌥ Option + Space`. You can customize shortcuts in **Settings → Shortcuts**, and configure Vela inside **Settings → Features → Vela**.

### Can I run `swift build` on a fresh clone without extra setup?
Yes. `Package.swift` now embeds `AllieKit` locally at `Packages/AllieKit`, so you can clone the repository and run `swift build` and `swift test` directly. See [CONTRIBUTING.md](../CONTRIBUTING.md) for details.
