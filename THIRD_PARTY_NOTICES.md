# Third-Party Notices

This file documents third-party projects, dependencies, and community extensions associated with Allie.

Each third-party component remains governed by its own license. Nothing in this file relicenses third-party code, transfers ownership, or overrides original license terms.

---

## 1. Integrated / Referenced Code in This Repository

### Thunderstorm (`Sources/Allie/Vela/`)
- **Project:** [Thunderstorm](https://gitlab.com/droppyformac1/thunderstorm)
- **Original Author:** [Jordy Spruit](https://getdroppy.app)
- **Upstream License:** GNU GPL v3.0 with **Commons Clause 1.0** (`https://gitlab.com/droppyformac1/thunderstorm/-/blob/main/LICENSE`)

> **Important License Notice & Audit Status:**
> This repository currently contains adapted/integrated source files under `Sources/Allie/Vela/` carrying Thunderstorm filenames (e.g., `ThunderstormSearchModel.swift`, `ThunderstormView.swift`, `ThunderstormSearchService.swift`, `ThunderstormWindowController.swift`, `ThunderstormExtensionSession.swift`).
>
> Because Thunderstorm's upstream license combines GPL v3.0 with the **Commons Clause 1.0** restriction, **it is NOT equivalent to an unrestricted `GPL-3.0-only` license**. Original Allie code is intended under `GPL-3.0-only`, while any code derived from Thunderstorm remains subject to its upstream terms and requires full legal/licensing review and attribution reconciliation.
>
> All rights to Thunderstorm remain with its original author and contributors.

---

## 2. Build Dependencies (Not Redistributed Here)

### DroppyKit / AllieKit SDK
- `Package.swift` references the embedded local SDK package at `Packages/AllieKit` (providing `AllieKit` and `DroppyKit`).
- The upstream DroppyKit SDK is **not bundled in this repository** and carries its own separate license terms. Contributors must supply an authorized SDK source via `scripts/bootstrap.sh` (see [CONTRIBUTING.md](CONTRIBUTING.md)).

---

## 3. Droppy Community Droplets (External Extensions)

The community extensions listed below are independently maintained third-party projects published in the official [Droppy Droplet Store](https://gitlab.com/droppyformac1/droplets). Their source code is **not** included in this repository. Each extension retains its own declared license (note that several are **Proprietary**).

| Droplet | Original Author | Source Repository | Declared License |
| --- | --- | --- | --- |
| AI Stats | [@userbolly](https://gitlab.com/userbolly) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/ai-receipt) | MIT |
| Batteries | [@AkhilTChandran](https://gitlab.com/AkhilTChandran) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/batteries) | MIT |
| Breather | [@AkhilTChandran](https://gitlab.com/AkhilTChandran) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/breather) | MIT |
| Calculator | [Droppy](https://getdroppy.app) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/calculator) | MIT |
| CmdX | [@smnaveen96](https://gitlab.com/smnaveen96) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/cmdx) | MIT |
| Devly | [@aarush67](https://gitlab.com/aarush67) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/devly) | Proprietary |
| DockDoor | [@ejbills](https://github.com/ejbills) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/dockdoor) | GPL-3.0-only |
| DropClip | [Droppy](https://getdroppy.app) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/dropclip) | MIT AND Apache-2.0 |
| Fringe | [@DinanathDash](https://gitlab.com/DinanathDash) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/fringe) | MIT |
| Keys | [@michaelwiseman](https://github.com/michaelwiseman) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/keys) | MIT |
| KeyWipe | [@DinanathDash](https://gitlab.com/DinanathDash) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/keywipe) | MIT |
| Magnify | [@LiquidStudios](https://gitlab.com/LiquidStudios) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/magnify) | MIT |
| Marks | [Droppy](https://getdroppy.app) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/marks) | MIT |
| MissionKeys | [@smnaveen96](https://gitlab.com/smnaveen96) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/missionkeys) | MIT |
| OpenRouter Usage | [@mannycast](https://gitlab.com/mannycast) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/openrouter-usage) | MIT |
| Pixpaw | [@Josakcat](https://gitlab.com/Josakcat) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/pixpaw) | MIT |
| Plane Tasks | [@malumsz](https://github.com/malumsz) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/plane-tasks) | MIT |
| Sales | [Droppy](https://getdroppy.app) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/sales) | Proprietary |
| Stocks & Crypto | [@AkhilTChandran](https://gitlab.com/AkhilTChandran) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/stocks) | MIT |
| Teleprompter | [Droppy](https://getdroppy.app) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/teleprompter) | Proprietary |
| Thaw | [Toni Förster / @thaw-app](https://github.com/thaw-app/Thaw) | [Source](https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/thaw) | Proprietary |

*Declared licenses reflect each Droplet manifest's `source.license` field at the time of writing. Always consult each extension's original repository for exact terms.*

---

## Special Thanks

- **Jordy Spruit** — creator of Droppy, Thunderstorm, and DroppyKit.
- **All Droplet creators** and the open-source macOS developer community.

Third-party names, trademarks, and copyrights remain the property of their respective owners.
