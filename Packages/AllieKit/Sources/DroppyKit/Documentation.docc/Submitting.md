# Submitting

Get your droplet into Droppy's Store.

## Overview

The Store is a repository: [gitlab.com/droppyformac1/droplets](https://gitlab.com/droppyformac1/droplets),
one folder per droplet. You open a merge request that adds your folder, a
maintainer reads the code and merges it, and the pipeline builds it, signs it
with Droppy's Developer ID and puts it on the shelf. Every Mac running Droppy
can install it within minutes of the merge, with no app release in between.
An update is the same thing again with a higher version.

### Why open source

A droplet is native code in Droppy's process, with Droppy's permissions. There
is no sandbox between the two, which is what lets a droplet draw real SwiftUI
on the notch instead of shipping a JSON description of a layout.

The price of that is review, and review means readable code. The merge request
*is* the review: what merges is what ships, from the commit that was read.

Your licence is yours. The SDK's licence covers the SDK; it claims nothing over
what you build with it. Name yours in `droplet.json` under `source.license`.

### Before you submit

```bash
droppykit validate
```

It runs the checks the Store's pipeline runs on `droplet.json`, the artwork
and the build, then `droppykit lint`. In that order:

- **The manifest**, by the rules of
  ``DroppyKit/DropletManifest/validate(submission:)``, mirrored in the script:
  the id is valid and lowercase, `name`, `summary` (60 characters at most),
  `category` (a Store section) and the version fields are well formed, every
  capability is one DroppyKit knows, and `creator` and `source` are filled in.
- **The icon name**: `icon` names an Icon Composer document, and the
  scaffold's placeholder, when there is one, is well formed. The Store's icon
  is Jordy's; see below.
- **The creator avatar**: a square PNG of at least 256×256 in `Assets/`, and
  every screenshot the manifest names is a PNG there.
- **The built bundle**, once `droppykit build` has made one: it links the
  resilient framework and carries no direct-access imports (see
  <doc:AddSPM>), `kit.minAPI` covers every DroppyKit symbol it imports, and it
  is universal.
- **Lint**, from the sources, the manifest, `Package.swift` and the built
  bundle's imported symbols, with `file:line` and the DroppyKit API to use
  instead for each finding: ``DroppyKit/Droplet/id`` equals the manifest's
  `id`, every declared surface has its conformance and every conformance is
  declared, `Package.swift`'s `from:` equals `kit.minAPI`, `minAppVersion` is
  at least the first Droppy that ships `kit.minAPI`, a `LICENSE` is there for
  an open source licence, nothing test-shaped is under `Sources/`, an
  expanded surface has a way in, and the rules in <doc:Rules> and the design
  guidelines are kept. The scaffold's placeholders are warnings here, so a
  fresh scaffold validates; `droppykit submit` lints with `--submit`, where
  they are errors.

The Info.plist needs no check: `droppykit build` writes it from
`droplet.json`, so the two cannot disagree.

```bash
droppykit lint            # the lint on its own: no build needed
droppykit lint --submit   # what droppykit submit runs
droppykit lint --json     # the same, for a script or a coding agent
```

The repository adds a few rules of its own, all in its
[CONTRIBUTING.md](https://gitlab.com/droppyformac1/droplets/-/blob/main/CONTRIBUTING.md):
the folder is named after the id, `source.repository` is your folder's page in
that repository, `creator.gitlab` is your GitLab username (it generates
`CODEOWNERS`, which is what gets you asked before someone else changes your
droplet), a community droplet's `creator.name` is yours and never Droppy's,
`CHANGELOG.md` starts with an entry for the version being submitted, the
version is raised, and `Package.swift` depends on DroppyKit alone, from
`kit.minAPI`, for no newer macOS than `minMacOS`. `droppykit submit` fills in
the first two for you, and its pipeline runs the same lint, from the DroppyKit
commit the repository pins.

**Replace everything the scaffold filled in, except the icon.** `droppykit
new` leaves placeholders so the package builds and validates from the first
minute, and a submission that still carries one is refused by the Store's
checks or sent back in review:

- `Assets/Creator.png`: your own mark, not the blue disc;
- `summary`, `description`, `category` and `creator` in `droplet.json`, and
  `id` while it can still change (it is permanent from the first publish);
- `CHANGELOG.md`: a first entry that says what the droplet does, never only
  "First release.";
- `README.md`: what the droplet does and how to use it, for the person
  deciding whether to install it, with no section for its developer (the
  older scaffold's "## Developing" is refused);
- `LICENSE`: your name in the copyright line, in place of "Your name".

The icon placeholder stays as `droppykit new` wrote it: Jordy makes the icon
(next section).

**Send only what the Store takes.** The folder holds what the repository's
CONTRIBUTING.md lists: `droplet.json`, `Package.swift`, `Sources/`, `Assets/`,
`CHANGELOG.md`, `README.md` and `LICENSE`, and the icon document once Jordy
has added it. No test target, no `*Tests.swift` or `import XCTest` under
`Sources/`, and no build-tool plugins, macros, binary targets, executables
besides the harness, or `unsafeFlags` in `Package.swift`. `droppykit submit`
leaves behind on its own: the icon, `.droppykit/`, your `.gitignore`,
`Package.resolved`, build products, shots, agent files, a `Tests/` or
`Scripts/` folder at the top, and every Markdown file at the top except
`README.md`, `CHANGELOG.md`, `NOTICE.md` and `PROVENANCE.md`. Keep tests and
tools of your own under `.droppykit/` or outside the package.

**Read the lint before a reviewer does.** `droppykit submit` writes what
`droppykit lint --submit` left (its warnings, and every waiver) into the
merge request's **Lint** section, so review starts from it. A finding you
believe is wrong for your droplet is a policy exception: see
<doc:Rules>, "Asking for an exception".

What it does **not** ask for is screenshots, though it welcomes them: name up
to eight PNGs in `Assets/` under `screenshots` and the Store shows them on
your droplet's page before it is installed.

### Jordy makes the icon

Do not make your droplet's icon. Jordy designs every Store droplet's icon
himself, in Icon Composer and in Droppy's current icon style, so each one
adapts properly to light, dark, clear and tinted icons and matches the rest of
the Store. Your merge request carries no icon: `droppykit submit` leaves the
scaffold's placeholder out, and the pipeline refuses an icon in anyone's
commit but Jordy's. If you have an idea for it, describe it in the merge
request's **Icon concept** section: a sentence, a reference sketch, or an SF
Symbol to start from. Jordy adds the icon before the droplet publishes. See
<doc:Icons>.

### Submitting

```bash
brew install glab && glab auth login    # once
droppykit submit
```

It forks the Store repository (once), copies your package into
`droplets/<id>/` (everything but the icon), generates `CODEOWNERS`, commits on
a branch `droplet/<id>-<version>`, pushes to your fork and opens the merge
request with the checklist filled in and an empty Icon concept section. Read
it over, tick what applies, add an icon idea if you have one, and it is
submitted. `droppykit submit --print` shows what it would do without doing it.

You can do the same by hand: fork
[the repository](https://gitlab.com/droppyformac1/droplets), add your folder
under `droplets/` without its `.icon` document, run `scripts/codeowners.py`,
and open a merge request against `main`. The pipeline validates the folder
the moment the merge request opens.

### Review

A maintainer reads the code and runs the droplet. What sends a merge request
back, most often first:

1. **Capabilities you do not use.** The user sees the list before installing.
   Ask for what you use and nothing else.
2. **Design that ignores the surface.** Light backgrounds on dark chrome,
   Title Case labels, borders, invented spacing. See <doc:DesignGuidelines>.
3. **Work that does not stop.** A timer or observer that survives
   ``DroppyKit/Droplet/deactivate()``. Swift cannot unload code, so it runs until Droppy
   relaunches.
4. **A live activity that never yields.** Holding the compact seat when there is
   nothing to show.
5. **A droplet that is not a good citizen.** Work while nothing is visible,
   blocking calls on the main actor, defaults that take something over, or
   secrets in preferences. See <doc:GoodCitizen>.

None of these are rejections. They come back as a comment on the merge
request, and a new commit on the same branch usually settles it.

### Publishing

Once merged, the pipeline builds the folder universal against the framework
Droppy actually ships and signs it with Droppy's Developer ID. It is not
notarized: Droppy downloads it itself and strips the quarantine flag before
loading, so there is no Gatekeeper pass for a notarization to satisfy.

The Store sorts droplets by maker, **All droplets / By Droppy / Community**,
and every row carries its creator's mark, so a published droplet is listed
beside your name and your avatar. The row's switch is the install: Droppy
downloads the signed bundle from the catalogue, checks its hash and signature,
copies it into

```
~/Library/Application Support/Droppy/Droplets/<your-id>/<YourDroplet>.droplet
```

and loads it, running the same admission checks described in
<doc:HostSupport>. Before the first droplet from another maker is installed,
Droppy tells the user once that such droplets can be unreliable. The
`droppy://extension/<your-id>` deep link on getdroppy.app opens your Store
page inside Droppy, the Source code row on that page opens your folder in
the repository, and a newer published version is offered as an update when
the catalogue refreshes, which it does every six hours and every time the
Store opens.

### Versions

`version` is `major.minor.patch`, numeric only. A pre-release tag cannot be
published: the fleet's catalogue decode is strict, and one undecodable entry
refuses the whole catalogue.

Raise it on every merge request. The pipeline publishes only folders whose
version is newer than the shelf's, and the Store compares versions to decide
who needs an update. The text under the newest `CHANGELOG.md` heading is what
the Update button shows.

## Your responsibility

Opening a merge request means accepting the Droplet developer terms (version
2026-09-17) at [getdroppy.app/droplet-developer-terms](https://getdroppy.app/droplet-developer-terms);
the merge request template says so and asks you to confirm it. You stay
responsible for your droplet: its bugs, and how it handles user data. Droppy
reviews the merged commit and signs the build, so someone has read the code
before it ships. That review and signature do not mean Droppy vouches for
the droplet or maintains it; it remains yours. Droppy shows users a one-time
notice that droplets from other makers can be unreliable before their first
Store community install or first local install.

## See Also

- <doc:Rules>
- ``DroppyKit/DropletManifest``
- ``DroppyKit/DropletSource``
- ``DroppyKit/DropletCreator``
- <doc:Icons>
- <doc:DesignGuidelines>
- <doc:GoodCitizen>
