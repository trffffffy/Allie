<div align="center">

<img src="Resources/icon-512@2x.png" width="112" height="112" alt="Allie App Icon" />

# Allie

**A calm, native Dynamic Island & keyboard-first launcher for macOS.**

[![Download Latest](https://img.shields.io/badge/Download-Latest%20Release-F5A623?style=flat-square&logo=apple&logoColor=1C1916&labelColor=25211D)](https://github.com/trffffffy/Allie/releases/latest)
![macOS](https://img.shields.io/badge/macOS-15%2B%20(Liquid%20Glass%2026%2B)-1C1916?style=flat-square)
![Universal](https://img.shields.io/badge/Universal-arm64%20%2B%20x86__64-25211D?style=flat-square)
![Version](https://img.shields.io/badge/version-1.10-25211D?style=flat-square)

[Download](https://github.com/trffffffy/Allie/releases/latest) • [Features](docs/features.md) • [Comparison](docs/comparison.md) • [Gallery](ALLIE_PHOTOS.md) • [Privacy & Performance](docs/privacy-and-performance.md) • [FAQ](docs/faq.md) • [Report a Bug](https://github.com/trffffffy/Allie/issues/new/choose)

</div>

---

<div align="center">
  <table>
    <tr>
      <td align="center">
        <img src="Resources/Screenshots/Shelf.gif" width="400" alt="Allie Smart File Shelf" />
        <br /><sub><strong>Smart File Shelf</strong></sub>
      </td>
      <td align="center">
        <img src="Resources/Screenshots/Widget-Shelf.gif" width="400" alt="Allie Dynamic Island & Widget Shelf" />
        <br /><sub><strong>Dynamic Glass &amp; Widget Shelf</strong></sub>
      </td>
    </tr>
  </table>
</div>

---

## Highlights

- **Dynamic Island & Notch UI** — Works on notched and non-notched Macs. Solid black when idle; native **Liquid Glass / Dynamic Glass** on macOS 26+ when expanded.
- **Now Playing & Lyrics** — 3D flip artwork reveal with adaptive brightness, dynamic lightweight equalizer, instant progress scrubbing, output switching, and synced **Lyrics** with exponential backoff retry.
- **Minimal Live Activity Bubbles & Metaball Merge** — Secondary live activities detach into a trailing bubble with a liquid metaball bridge when dragging toward the main capsule.
- **Smart File Shelf, Converter & Clipboard** — Drag-and-drop shelf with AirDrop, Zip/Unzip, built-in **File Converter** beside Zip for single selections, categorized clipboard history, and Scratchpad notes.
- **Widget Shelf & HUDs** — Resizable Music, Calendar, Timer/Pomodoro, System Stats, and Clipboard widgets, plus custom Volume/Brightness/Backlight HUDs.
- **Stage (Musique Engine)** — Toggleable full Musique companion inside **Settings → Stage**: Apple Music, Spotify & Web Scrobbler sync, word-by-word lyrics, menu bar Dynamic Island pill, desktop card / Liquid Glass bar, fullscreen artwork, Last.fm scrobbling, history, and webhooks.
- **Lock Screen** — Dedicated **Settings → Lock Screen** pane with lock/unlock sounds, Live Activity status, full-screen Now Playing panel, synced lyrics, and the optional Stage Lock Screen overlay with Liquid Glass clock.
- **Vela Launcher (`⌥ Option + Space`)** — Fast search, calculator, system toggles, screenshots, color picker, quick notes, Obsidian vault, and emoji picker. Switch between **Spotlight Look** and **Island Look** inside **Vela → General**.
- **Wings Store (AllieKit)** — Install or import compatible **Wings** add-ons in **Settings → Wings**; installed Wings work offline.

> Read the full list in **[docs/features.md](docs/features.md)**, see how Allie compares in **[docs/comparison.md](docs/comparison.md)**, and browse screenshots in **[ALLIE_PHOTOS.md](ALLIE_PHOTOS.md)**.

---

## Install

1. Download the build for your Mac from **[Releases](https://github.com/trffffffy/Allie/releases/latest)** (`macOS 15+`):
   - **Apple Silicon** (M1/M2/M3/M4): `Allie-<version>-AppleSilicon.dmg`
   - **Intel**: `Allie-<version>-Intel.dmg`
   - *(Allie's built-in auto-updater automatically downloads the matching architecture for your Mac.)*
2. Drag **Allie.app** to **Applications**.
3. Current releases are ad-hoc signed. If Gatekeeper blocks launch, remove only the quarantine flag:

```bash
xattr -d com.apple.quarantine /Applications/Allie.app
```

---

## Building from Source

`AllieKit` is embedded locally at `Packages/AllieKit`, so a fresh clone builds with zero external setup:

```bash
swift build
swift test
```

Release app & DMG (separate per-architecture builds or universal):

```bash
# Intel only (smaller & faster to build on Intel Macs)
./build-dmg.sh --build --arch x86_64

# Apple Silicon only
./build-dmg.sh --build --arch arm64

# Universal (both architectures in one DMG)
./build-dmg.sh --build
```

See **[CONTRIBUTING.md](CONTRIBUTING.md)** and **[docs/architecture.md](docs/architecture.md)** for full development details.

---

## Documentation

| Document | Description |
| --- | --- |
| [docs/features.md](docs/features.md) | Complete list of Built-in features & Wings |
| [docs/comparison.md](docs/comparison.md) | Built-in feature comparison vs other Mac notch apps |
| [ALLIE_PHOTOS.md](ALLIE_PHOTOS.md) | Screenshots & demo videos |
| [docs/privacy-and-performance.md](docs/privacy-and-performance.md) | Resource usage & external network connections |
| [docs/faq.md](docs/faq.md) | Gatekeeper, Intel support, AllieKit, shortcuts |
| [docs/architecture.md](docs/architecture.md) | Repository layout & contributor architecture notes |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Setup, conventions, CI, and pull requests |
| [SECURITY.md](SECURITY.md) | Private vulnerability reporting |

---

## License & Credits

Original Allie code is intended under **`GPL-3.0-only`** — see [LICENSE](LICENSE).

Third-party code, build dependencies, and ecosystem projects (including **Thunderstorm**, **DroppyKit**, and community droplets) remain under their own licenses. See **[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)** for important licensing details and audit notes.

Special thanks to **Jordy Spruit**, all community droplet creators, and the open-source macOS community.
