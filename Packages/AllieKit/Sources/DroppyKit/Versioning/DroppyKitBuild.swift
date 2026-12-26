//
//  DroppyKitBuild.swift
//  DroppyKit
//
//  NAMED `DroppyKitBuild`, AND NOT `DroppyKitBuild`.
//
//  A type called `<ModuleName>Version` is dropped from the symbol graph:
//  the emitter filters that shape because Clang generates
//  `<Module>VersionNumber` and `<Module>VersionString` for framework
//  targets, and those are noise. The filter cannot tell them from a real
//  declaration. Verified against this exact source: renaming the same enum
//  makes it appear, and every other type in the file was present throughout.
//
//  Nothing warns. The type compiles, links, and works; it simply has no
//  documentation page, and a Topics entry pointing at it fails to resolve.
//

import Foundation

/// Version constants of this DroppyKit build.
public enum DroppyKitBuild {
    /// The binary interface generation this DroppyKit was built as.
    public static let abi: Int = 1

    /// The additive API version of this DroppyKit.
    ///
    /// This is the version the repository is tagged at, and the two move
    /// together even when a release adds no API. A tag and a constant that
    /// disagree is the sort of thing nobody notices until they are debugging a
    /// handshake, at which point it is the first thing they distrust.
    ///
    /// 1.0.1 stated `@Sendable` on the main-actor closure parameters that were
    /// relying on it being inferred. A host compiled with approachable
    /// concurrency (SE-0434) already treats a global-actor-isolated function
    /// type as `@Sendable`, while this module's interface is emitted without
    /// that feature, so the two spellings of the same type disagreed across
    /// the module boundary and Droppy could not conform to its own services.
    ///
    /// 1.0.2 was documentation: the pages no longer described an install flow
    /// and an auto-update the host does not have.
    ///
    /// 1.1.0 adds the HUD's second shape. A droplet's HUD can now be a card as
    /// well as a strip, the shape Droppy's own low-battery and AirPods HUDs
    /// grow into, through a new ``DropletHUDRequest`` initializer. Additive:
    /// the original initializer keeps its symbol, so every droplet compiled
    /// against 1.0.x links unchanged.
    ///
    /// 1.1.2 fixes the harness's `--shots` mode, which resolved a relative
    /// directory against the bundled app's working directory and reported
    /// success after writing nothing. No API change.
    ///
    /// 1.2.0 is the coding-agent release: every scaffold carries the brief an
    /// agent reads and the MCP wiring for Claude Code, Codex and Cursor
    /// (`droppykit agent`), the SDK ships an MCP server (`droppykit mcp`), and
    /// the harness writes a JSON verdict (`--report`) beside the shots, which
    /// now render synchronously. No API change: a droplet that declares
    /// `minAPI` 1.1.0 still uses everything it did.
    ///
    /// 1.2.1 makes `droppykit build` work on the toolchain Xcode 26 ships:
    /// SwiftPM's native engine writes one object per source file and no
    /// `<Module>.o`, and 1.2.0 looked only for the latter. Adds `droppykit
    /// version` and `droppykit update`. No API change.
    ///
    /// 1.5.0 is for widgets the user watches rather than touches. A droplet
    /// can hold the expanded shelf open while its widget is on it
    /// (``DropletShelfService/setHoldsOpen(_:)``), open its own Settings page
    /// from a widget button (``DropletWorkspaceService/openSettings()``), and
    /// ask the host for speech recognition through the new
    /// `speech-recognition` capability. Additive: every new requirement has a
    /// default, so a host or harness built against 1.4 still conforms.
    ///
    /// 1.6.0 gives a widget the host's own inset for its slot
    /// (``ShelfWidgetContext/contentInsets``), which is zero under a notch.
    /// Every guide until now told a droplet to pad `DroppySpacing.mdl` on all
    /// four edges, and Droppy's own widgets pad nothing there, so a droplet sat
    /// 14pt lower and narrower than the built-in beside it. Additive: one
    /// computed property on a struct droplets only read.
    ///
    /// 1.6.1 gives ``DropletSliderRow`` Droppy's own slider: the hosted
    /// `NSSlider` with no tick marks, a value pill you can click and type
    /// into, and arrow keys on the row. It used to build SwiftUI's `Slider`,
    /// which draws a tick per step and re-renders on every scroll frame. No
    /// API change.
    ///
    /// 1.6.2 ships the COMPILED icon in the bundle. `droppykit build` runs the
    /// same `actool` Xcode runs on an app's icon, so a droplet carries the real
    /// macOS icon - squircle, material, specular edge, shadow - and Droppy
    /// draws that instead of the flat preview this SDK renders from the
    /// document. No API change; rebuild a droplet to get it.
    ///
    /// 1.6.3 stops requiring `source.commit`. A manifest cannot name the
    /// commit that contains it, so the field accepted any string, was never
    /// consumed, and could not be accurate by definition. The submission
    /// carries the commit. ``DropletSource/commit`` stays as a property and is
    /// empty when the manifest omits it, with a new initializer that leaves it
    /// out; an old manifest still decodes.
    /// 1.7.0 closes the category. ``DropletCategory`` names the three Store
    /// sections a droplet can appear under, and `validate(submission:)`
    /// refuses anything else instead of letting the host file it under
    /// Productivity with no error on any surface. `minAppVersion` is checked
    /// numeric-dotted for the same reason `version` already was: every
    /// comparison in the system reads components as integers, so a tagged
    /// value claims a release it is not. Additive in symbols; the two checks
    /// are a validation tightening, and a manifest that named a section the
    /// Store does not have was already being filed somewhere else.
    ///
    /// 1.7.1 tells the truth about live activities and draws the compiled
    /// icon flush. The guides now say the expanded surface is a hover card
    /// (not a shelf open), droplets hold compact or none (never the companion
    /// pill), and interactive state stays stable with `nil` only at the true
    /// end; `validate-droplet.sh` warns on a glass control in the live row
    /// and on a card sized off the host metrics. `DropletIconRenderer` trims
    /// the transparent border `actool` bakes around the squircle, so an
    /// external droplet fills the widget frame like a built-in. No API
    /// change; rebuild a droplet to get the icon.
    ///
    /// 1.8.0 says how content appears. A host on 1.8.0 animates a live
    /// activity's accessories, its hover card and a HUD's strip and card onto
    /// the notch and off it exactly as Droppy's own: the card grows out of the
    /// notch with the shell and folds back into it, and the compact content
    /// unfolds again with a blur once the card has gone. Before, a droplet's
    /// two layouts traded places in one frame. Adds ``DroppyTransition``
    /// (`compactContent`, `compactLeading`, `compactTrailing`, `element`,
    /// `expandedContent`), the host's own transitions for content a droplet
    /// swaps while a surface is up, and ``DroppyAnimation/notchOpen`` and
    /// ``DroppyAnimation/notchClose``. Additive; the host motion needs no
    /// rebuild, the new API needs `minAPI` 1.8.0.
    ///
    /// 1.8.1 makes droplet surfaces behave exactly like Droppy's own. A live
    /// activity is compact only and mounted like Droppy's own chips: hovering
    /// or clicking it opens the shelf, and `makeExpanded` is not mounted (the
    /// requirement stays for ABI). A HUD is mounted exactly like Droppy's
    /// battery HUD. The motion 1.8.0 described for a hover card no longer
    /// exists; the guides, the agent brief and the validator say so. No API
    /// change.
    ///
    /// 1.9.0 makes a droplet's settings pane native. Droppy's Settings pages
    /// are the grouped `Form` System Settings is built from, and a pane
    /// rooted in the new ``DropletSettingsPane`` joins it: every kit row
    /// renders as the Form's own row, with no card, divider or row metric
    /// drawn by hand. Adds ``DropletSettingsPane``, ``DropletSettingsSection``
    /// and `ContainerValues.dropletSettingsPaneIsNative` (macOS 15+). A pane
    /// rooted in a `VStack` of cards is pixel-unchanged. Additive; the new
    /// root needs `minAPI` 1.9.0.
    ///
    /// 1.10.0 makes shelf keyboard focus real for external widgets. A
    /// `keyboardFocusable` widget is promoted when it opens alone, and
    /// ``DropletShelfService/requestKeyboardFocus()`` asks for the same
    /// promotion when its field appears later; a granted request keeps the
    /// panel eligible for the keyboard while the widget is on the shelf,
    /// Settings window or not. A droplet calling the method needs
    /// `minAPI` 1.10.0.
    ///
    /// 1.11.0 is the Droplet Store repository release. Droplets are
    /// published from gitlab.com/droppyformac1/droplets, one folder each,
    /// and `droppykit submit` opens the merge request that puts one there.
    /// Two additions in the SDK itself: ``DropletURLHandling``, through which
    /// a droplet receives `droppy://droplet/<id>/…` URLs (the reply channel
    /// a droplet that drives another app needs), and ``DropletCreator/gitlab``,
    /// the maker's GitLab username the repository's `CODEOWNERS` is
    /// generated from. Additive: a droplet adopting either declares
    /// `minAPI` 1.11.0, every other droplet links unchanged.
    ///
    /// 1.12.0 is the launcher release. ``DropletLauncherService``, on
    /// ``DropletHost/launcher`` behind the `launcher` capability, offers a
    /// droplet that draws a launcher Droppy's commands, droplets, settings and
    /// content (clipboard history, notes, OCR, recordings, tasks, the shelf,
    /// web answers), to list with its own search and run through the host.
    /// ``DropletManifest/minMacOS`` names the oldest macOS a droplet runs on,
    /// which the bundle carries as `LSMinimumSystemVersion`: the Store leaves
    /// it off an older Mac's shelf and the loader refuses it there.
    /// ``DroppyPanelSurface`` is Droppy's launcher surface, Dynamic Glass
    /// included, for a droplet's own floating panel. Additive: a droplet
    /// reading `host.launcher` or drawing the surface declares `minAPI` 1.12.0.
    ///
    /// 1.13.0 gives a droplet's Settings page pages of its own.
    /// ``SettingsPagesProviding`` builds them, ``DropletSettingsPageLink`` is
    /// the row that opens one inside Droppy's Settings window (Droppy's
    /// toolbar, history and sidebar beside it), ``DropletSettingsPage`` is a
    /// page's grouped-Form root, and
    /// ``DropletWorkspaceService/openSettingsPage(_:title:)`` opens one
    /// directly. Additive: a droplet adopting them declares `minAPI` 1.13.0.
    ///
    /// 1.14.0 lends a droplet Droppy's own shortcut recorder:
    /// ``DroppyShortcutRecorder`` is the native button and recording bubble
    /// every shortcut in Droppy's Settings records through, drawn by the host,
    /// for a shortcut the droplet keeps itself. Additive: a droplet drawing it
    /// declares `minAPI` 1.14.0.
    ///
    /// 1.15.0 makes Droppy the active app while a droplet's floating panel is
    /// up: ``DroppyPanelActivation``, begun after the panel is ordered front
    /// and finished before it is ordered out, so the panel gets every mouse
    /// move (hover) and the foreground goes back to the app it was summoned
    /// over. Additive: a droplet using it declares `minAPI` 1.15.0.
    ///
    /// 1.16.0 puts a droplet's own shortcuts on Droppy's Shortcuts page, the
    /// one place every shortcut in Droppy is set: ``ShortcutsProviding``
    /// lists them as ``DropletShortcutEntry`` rows that Droppy records with
    /// its own recorder, and ``DropletWorkspaceService/openShortcuts()``
    /// opens the page on the droplet's section. Shortcuts registered through
    /// ``DropletShortcutsService`` are listed there too, as that service has
    /// always promised. Additive: a droplet adopting them declares `minAPI`
    /// 1.16.0.
    ///
    /// 1.16.1 adds no API. `droppykit build` reads which DroppyKit API a
    /// built droplet calls and refuses a `kit.minAPI` older than the newest
    /// of it, which passed the handshake on an older host and died at dyld.
    ///
    /// 1.17.0 lets a droplet's own Settings page finish by itself:
    /// ``DropletWorkspaceService/goBackInSettings()`` steps Droppy's Settings
    /// back the way the toolbar's Back does, for an editor's Save or a
    /// picker's pick. And `droppykit build` links every target of the
    /// droplet's own package that its product depends on, not only the
    /// product's own, so a droplet can carry a vendored library as a target
    /// of its own (DropClip keeps OpenSelection and its core that way).
    /// Every `String` DroppyKit draws (row titles, info tips, options, page
    /// links) is looked up in Droppy's own string catalog first, so a
    /// droplet's page reads in Droppy's language where Droppy has its words;
    /// that is the host's DroppyKit, so it reaches droplets built against any
    /// earlier version too. Additive: a droplet going back declares `minAPI`
    /// 1.17.0.
    ///
    /// 1.17.1 adds no API. Every pop-up in a settings row sits on the
    /// trailing edge, sized to its content, the way System Settings draws
    /// one: the kit's own picker rows are the Form's pop-up row, and a
    /// droplet's own `Picker` in `DropletControlRow` or
    /// `DropletGroupedPickerRow` hugs its content instead of filling a
    /// column with its title and chevrons centred. That is the host's
    /// DroppyKit, so droplets built against earlier versions get it too.
    ///
    /// 1.18.0 puts a droplet page's own controls in Droppy's Settings
    /// toolbar: ``SettingsPagesProviding/makeSettingsPageToolbar(id:context:)``
    /// (a new requirement with a default of none) returns them for the page
    /// on screen, and the host draws them at the right of the toolbar, where
    /// Droppy's own pages keep theirs, instead of a bar the page scrolls
    /// under. ``DropletSettingsToolbarButton``, ``DropletSettingsToolbarMenu``,
    /// ``DropletSettingsToolbarSwitch`` and ``DropletSettingsToolbarSearchField``
    /// are Droppy's Liquid Glass pills (``DropletSettingsToolbarPill``, drawn
    /// by the host through `DroppyKitSurfaceBridge`), laid out on
    /// ``DropletSettingsToolbarMetrics``. DropClip's pages use it. Additive;
    /// a droplet adopting it declares `minAPI` 1.18.0.
    ///
    /// 1.19.0 adds ``DropletConfirmationDialog``. Droplets ask a question
    /// through the host's own glass popup and act only on explicit confirmation.
    ///
    /// 1.20.0 adds host-specific droplet callback URLs, including Playground.
    /// Dynamic widget traits and invalidations are consumed by both hosts and
    /// the harness. Failed activation is cleaned up before reporting refusal.
    ///
    /// 1.20.1 adds no API and changes ``ShelfWidgetContext/contentInsets`` in
    /// two places. The Dynamic Island keeps one even gap: a solo widget there
    /// is no longer clipped at its card, the island shell is the clip, so the
    /// inset is zero for it (it was 12) and a droplet sits flush to its
    /// rectangle beside Droppy's own widgets;
    /// ``DroppyShellMetrics/shelfFullBleedCornerRadius`` is concentric with
    /// the island at the card's distance (26.5, was 34), and the harness draws
    /// a solo island card unclipped. Everywhere the host still clips the card
    /// at its continuous 18pt corner (every card under a notch, every grouped
    /// row on either shape), the inset is 8 (``DroppySpacing/sm``) on every
    /// edge, where it was zero and a header's symbol lost its corner to the
    /// clip; the corner needs 5.25, so 8 leaves 2.75 of margin. The numbers
    /// come from the running Droppy, so every droplet that pads with it gets
    /// both on Droppy 16.0.1 without a rebuild, and keeps zero and 12 on
    /// 16.0.0 and earlier. Under the 18pt corner it gives up parity with
    /// Droppy's own widgets, which draw flush and clear the corner element by
    /// element: a droplet's content sits 8pt in from the edge there. A
    /// `.fixed` or dynamic height loses 16pt to it under the 18pt corner and
    /// none alone on the island, and a context built with the 1.0 initializer
    /// (which never sets `usesIslandCurvature`) reads 8. The harness hands
    /// each stage the flags the host gives it, where it used to take them from
    /// the Mac it ran on.
    ///
    /// 1.21.0 adds the notch wrap: ``ShelfWidgetNotchWrapTraits``, declared in
    /// ``ShelfWidgetLayoutTraits/notchWrap`` through a new initializer, and
    /// ``ShelfWidgetNotchWrap`` in ``ShelfWidgetContext/notchWrap``. A solo
    /// widget under a notch that opts in gets its header row split across the
    /// bands beside the camera, like Droppy's own Notes and Pomodoro. Additive:
    /// a widget that does not opt in, and every context built with the older
    /// initializers, reads `nil` and keeps the classic layout. It also adds
    /// the timer wash, ``DroppyWashCircleButtonStyle`` and
    /// ``DroppyWashPillButtonStyle`` with ``DroppyWashTone``: the flat-wash
    /// controls of Droppy's own Pomodoro and Stay Awake. A droplet adopting
    /// either declares `minAPI` 1.21.0. With them the design rule changes:
    /// every control a widget draws on the shelf is the wash (34pt alone,
    /// 28pt paired or in the row wrapped beside the camera, 24pt in a list
    /// row), and the Liquid Glass styles stay for the droplets that use them
    /// and for controls floating over content outside a widget.
    ///
    /// 1.21.0 lines a grouped row up: ``ShelfWidgetContext/contentInsets`` is
    /// zero on every edge in a row of two to four widgets and the host clips
    /// the card square and hands it the declared height less those 16pt, so
    /// a droplet's first row starts on the row's top line and its last ends
    /// on the bottom line, where Droppy's own widgets' do. It was 8, which put
    /// a droplet's header 8pt under the built-in beside it. The number comes
    /// from the running Droppy, so every droplet gets it without a rebuild.
    ///
    /// 1.21.0 draws icons in the user's icon style. macOS 26 lets a user
    /// draw every app icon Default, Clear or Tinted, light or dark, in a
    /// tint of their choosing, and the Dock follows it live.
    /// ``DroppyIconStyle`` is that choice, ``DroppyIconStyleObserver`` keeps
    /// it current (a SwiftUI body that reads `style` redraws when it
    /// changes), `EnvironmentValues.droppyIconStyle` pins one for previews,
    /// ``DroppySystemIconRenderer`` draws a bundle's icon in any style
    /// through the system's own renderer, with the compiled icon's real
    /// Liquid Glass, and ``DropletIconRenderer/icon(inBundleAt:style:pixelSize:)``
    /// does it for an installed droplet. A droplet's own icon needs no
    /// change: the host on 1.21.0 draws it in the user's style from the
    /// `Assets.car` `droppykit build` has written since 1.6.2. Additive; a
    /// droplet reading the style declares `minAPI` 1.21.0.
    ///
    /// 1.21.0 also lets a droplet offer typed actions to AI apps through
    /// Droppy's MCP server: ``MCPToolProviding`` lists ``DropletMCPTool``
    /// values and runs one call with its arguments as JSON text. Droppy lists
    /// them once the user switches on its MCP droplet and allows droplets on
    /// that page, and asks before every call to a destructive one. Additive;
    /// a droplet adopting it declares `minAPI` 1.21.0.
    ///
    /// 1.21.0 also hands droplets Droppy's own floating player:
    /// ``DroppyNowPlayingPlayer`` is the real player, showing what is
    /// playing, laid out at the size and corner radius of the droplet's own
    /// cards when it asks (`init(size:cornerRadius:)`), with
    /// ``DroppyNowPlayingPlayer/size`` `nil` where the host draws none.
    /// Additive; a droplet using it declares `minAPI` 1.21.0, or
    /// weak-links it and checks for it first.
    ///
    /// 1.21.0 was never tagged in the public SDK repository. The Droppy
    /// betas 16.1.2-beta.1 through 16.2.0-beta.4 embed it and report it, so
    /// its surface is exactly what 16.2.0-beta.4 exports; the betas before
    /// 16.1.2-beta.5 lack the floating player, which is why a droplet
    /// weak-links it. The first public tag after 1.20.1 is 1.22.0.
    ///
    /// 1.22.0 adds the camera island of the MacBook Pro with an OLED display,
    /// whose camera sits in a pill a few points below the screen's edge:
    /// ``DropletDisplayCutout``, ``DropletNotchGeometry/cutout`` and
    /// ``DropletNotchGeometry/cutoutTopInset`` through a new
    /// ``DropletNotchGeometry`` initializer, the pill's typical numbers on
    /// ``DroppyShellMetrics`` (``DroppyShellMetrics/cameraIslandWidth``,
    /// ``DroppyShellMetrics/cameraIslandHeight``,
    /// ``DroppyShellMetrics/cameraIslandTopInset``,
    /// ``DroppyShellMetrics/cameraIslandContentClearance``,
    /// ``DroppyShellMetrics/cameraIslandCutoutWidth``) and its insets
    /// (`shelfContentInsets(cameraIslandHeight:)`,
    /// `expandedHUDContentInsets(cameraIslandHeight:)`). The notch wrap
    /// reaches it: the 1.21.0 ``ShelfWidgetContext`` initializer that carries
    /// `notchWrap` keeps it on an island card now. It adds the compact row's
    /// real height and shell, ``DropletNotchGeometry/compactRowHeight`` and
    /// ``DropletNotchGeometry/compactShell`` (``DropletCompactShell``), set by
    /// a second new initializer and read through
    /// ``DroppyLiveActivityMetrics/rowHeight(on:)``. It completes the wash
    /// family: ``DroppyWashSize`` and ``ShelfWidgetContext/washControlSize``,
    /// ``DroppyWashChoiceButtonStyle`` (Pomodoro's Focus / Break pills), the
    /// stretched ``DroppyWashPillButtonStyle`` initializer with `fillsWidth`,
    /// and `droppyWashCircle(diameter:tone:glyphSize:usesAdaptiveForegrounds:)`
    /// for a `Menu`'s label. And it adds ``ShelfWidgetNotchWrapRow``, the
    /// wrapped row Droppy's own widgets draw. Additive; a droplet using any
    /// of it declares `minAPI` 1.22.0. The host that embeds it also sizes a
    /// HUD strip to the compact row, takes the row off the notch on
    /// `yield(reason:)` until the droplet publishes a different state, and
    /// opens a droplet's widget on a click on its row whether or not the
    /// state joins the persistent set, for every droplet whatever it was
    /// built against.
    ///
    /// 1.23.0 makes a droplet's turn on the notch a request the host
    /// answers. HUDs: ``DropletHUDStrip`` and ``DropletHUDCard`` (with
    /// ``DropletHUDAction``) through new ``DropletHUDRequest`` initializers,
    /// laid out by Droppy in the layout of its own compact HUDs and its
    /// battery and No Internet cards, and queued fairly by band behind
    /// Droppy's own. Notifications: ``DropletNotificationService`` at
    /// `host.notifications` posts a ``DropletNotification`` (with
    /// ``DropletNotificationAction``, answered as a
    /// ``DropletNotificationEvent``) into Droppy's own banner stack, behind
    /// a host-owned Show notifications switch. Live activities: a
    /// ``DropletLiveActivityPriority`` band and a ``DropletLiveActivityKind``
    /// on ``LiveActivityState`` (`kind`, `accessibilityValue`,
    /// `priorityBand`, two initializers), so bands compare and one of
    /// Droppy's own kinds stands a droplet's down; the presentation phase
    /// (``LiveActivityPresentationPhase``, `pausesLiveContent`,
    /// `EnvironmentValues.dropletCompactPresentation`),
    /// `makeCompactLeading(context:)` / `makeCompactTrailing(context:)`
    /// with defaults, ``DroppyCompactClock`` for what moves, the
    /// `duplicatesBuiltIn` and `stale` yield reasons and the metrics that go
    /// with them (`preferredWidthStep`, `staleInterval`,
    /// `compactClockMinimumInterval`, `wingWidth(for:)`,
    /// `islandRowWidth(forWingWidth:)`). `joinsPersistentActivitySet` is
    /// only a request: the user answers it with a host-owned switch on the
    /// droplet's page, off by default. Widgets: the host owns the box.
    /// ``ShelfWidgetCompositionProviding`` returns content only from
    /// `makeWidgetContent(_:layout:)` and ``DropletWidgetBox`` pads, fills,
    /// clips and styles it; `ShelfWidgetLayoutTraits(single:split:...)`
    /// sizes each composition with a ``ShelfWidgetModeSize`` and declares a
    /// ``ShelfWidgetHeaderTraits`` row; ``ShelfWidgetLayout`` and
    /// ``DroppyWidgetMetrics`` (with ``DroppyWidgetTextStyle``) are the one
    /// metrics table Droppy's own widgets read; and the building blocks are
    /// ``ShelfWidgetScaffold``, ``ShelfWidgetHeader``, ``ShelfWidgetValueRow``,
    /// ``ShelfWidgetRows``, ``ShelfWidgetControlRow``, ``ShelfWidgetRing``,
    /// ``DroppyRingArc``, ``ShelfWidgetReadout``, ``ShelfWidgetEmptyState``,
    /// ``DroppyShelfTextField``, ``DroppyWidgetTimeline``,
    /// ``DropletWidgetComposition`` and ``DroppyWashButtonStyle``, with
    /// ``DropletText`` and `String(dropletLocalized:)` for the droplet's own
    /// String Catalog and `DropletPreferencesService.userDefaults` for its
    /// own `@AppStorage`. The island constants on ``DroppyShellMetrics``
    /// follow Apple's own island on the MacBook Pro: a 58pt camera pill
    /// (70pt cutout), a 30pt expanded corner, 14pt shelf and 15.5pt HUD
    /// insets. `droppykit lint` names, at `file:line`, the DroppyKit API to
    /// use for everything review would send back, `droppykit validate` ends
    /// with it and `droppykit submit` runs it first. Additive; a droplet
    /// using any of the new API declares `minAPI` 1.23.0. The host that
    /// embeds it also queues, caps and attributes every droplet's HUDs, gates
    /// its shelf opens and gives every widget mount the wash, the type scale
    /// and the hit gate, for every droplet whatever it was built against.
    ///
    /// 1.24.0 measures the island on the real Mac (Apple's own island on the
    /// 16-inch MacBook Pro, 2026-11-12) and gives every expanded surface one
    /// inset, and draws the island on every display without a camera with
    /// the camera island's numbers (2026-11-13). It adds the camera wrap to
    /// expanded surfaces: ``ExpandedSurfaceDescriptor``'s `notchWrap` and
    /// `header` initializers, ``ExpandedSurfaceContext/notchWrap``,
    /// ``ExpandedSurfaceBox`` and ``ShelfWidgetStageScaffold``, plus
    /// ``ShelfWidgetNotchWrap/cutoutWidth`` and
    /// ``ShelfWidgetLayout/isWrapped``; a droplet using them declares
    /// `minAPI` 1.24.0. The rest are values, no symbol changes:
    /// ``DroppyShellMetrics``'s
    /// `expandedIslandCornerRadius` 32 (was 30), `closedIslandCornerRadius`
    /// 15.5, the 31pt pill's capsule (was 18), `islandTopMargin` 8.5, the
    /// camera pill's gap (was 4), `expandedHUDBottomRadius` 32 (was 28),
    /// `shelfFullBleedCornerRadius` 16 (was 14.5); the island's shelf inset
    /// 14.5 and HUD inset 16 (were 14 and 15.5), and the notch shelf's walls,
    /// floor and gap under the cutout take the same 14.5 to the row (16 to
    /// the card) where they kept 48, 16 and 10; on the camera island the
    /// expanded shell starts 2.5 above the pill, so
    /// `expandedHUDContentInsets(cameraIslandHeight:)` reserves 2.5 plus the
    /// pill and `shelfContentInsets(cameraIslandHeight:)` 2.5 plus the pill
    /// plus 14.5; ``DroppyLiveActivityMetrics/islandContentInset`` 11.5 (was
    /// 12), ``DroppyLiveActivityMetrics/compactIslandWidth`` 210 and
    /// ``DroppyLiveActivityMetrics/interactiveIslandWidth`` 310 (were 150 and
    /// 240), the island row the 70pt cutout plus two wings like the camera
    /// island's (``DroppyLiveActivityMetrics/islandRowWidth(forWingWidth:)``),
    /// and a geometry made without a compact row reads the camera
    /// island's row 2 points taller than its pill. The host's own values
    /// (``DropletNotchGeometry/cornerRadius`` 32 on the island,
    /// ``DropletNotchGeometry/compactRowHeight``) carry the same numbers to
    /// every droplet, whatever it was built against. A droplet needs no new
    /// `minAPI` for the values.
    ///
    /// 1.24.1 is the build check, no API change. A droplet whose conformance
    /// was built against a newer SDK lists that protocol's newer defaulted
    /// requirements in its witness table (a live activity built against
    /// 1.23.0 or later names `makeCompactLeading(context:)` and
    /// `makeCompactTrailing(context:)`), which raised the API it seemed to
    /// need to 1.23.0 although it calls neither. Weakly imported, such a
    /// method descriptor and its default implementation are null on an older
    /// host and the Swift runtime skips the witness, so
    /// `Scripts/api-ledger.sh check` no longer counts the pair against
    /// `kit.minAPI` while every call to the default sits in a protocol
    /// witness thunk; a direct call, a call through the requirement, or a
    /// strong import still counts.
    ///
    /// 1.24.2 is the build check again, no API change: the HUD templates
    /// (``DropletHUDStrip``, ``DropletHUDCard``, ``DropletHUDAction`` and the
    /// two ``DropletHUDRequest`` initializers that take them) are optional
    /// API, so a droplet that weak-links DroppyKit and checks
    /// `#_hasSymbol(DropletHUDCard.self)` draws Droppy's own HUD layouts on a
    /// host that has them and its free-form HUD on one that does not,
    /// without raising `kit.minAPI`. `Scripts/api-optional.txt` takes a
    /// release range for a member of an older type, so the request's older
    /// initializers still count.
    ///
    /// 1.24.3 is the build check, no API change: the camera wrap is optional
    /// API too. A shelf widget's header beside the notch or the camera pill
    /// (``ShelfWidgetNotchWrapTraits``, ``ShelfWidgetContext/notchWrap``,
    /// ``ShelfWidgetNotchWrapRow``, guarded by
    /// `DroppyKitBuild.apiVersion >= SemanticVersion(1, 22, 0)`), and an
    /// expanded surface wrapped the same way (``ExpandedSurfaceBox`` and the
    /// descriptor and context members that carry the wrap, guarded by
    /// `>= SemanticVersion(1, 24, 0)`); both types are generic, so the
    /// host's version is the guard, read at run time. Without the wrap a widget's
    /// header sits under the camera island's pill with a band of empty shell
    /// above it, where Droppy's own widgets put their header beside the pill.
    ///
    /// 1.25.0 is Droppy's island notification pill for droplets: a card
    /// without actions is drawn as the pill every alert of Droppy's own is,
    /// from Droppy's own single source, and ``DropletHUDCard`` gains its own
    /// leading art (``DropletHUDArt``, a picture with an optional badge) and
    /// a trailing value (``DropletHUDCard/trailingText``). Additive; optional
    /// API behind `#_hasSymbol(DropletHUDArt.self)`.
    ///
    /// 1.26.0 is Droppy's one wrap rule for droplets. ``DropletCutoutWrap``
    /// is the function every surface of Droppy's own decides with, whether
    /// content rides beside the notch or the camera pill or starts 5 points
    /// under it (``DropletCutoutWrap/clearanceUnderCutout``); the host calls
    /// the same function for a droplet's widget. The wrap traits say what
    /// the rule needs in its words: ``ShelfWidgetNotchWrapTraits/besideExtent``
    /// and ``ShelfWidgetHeaderTraits/besideExtent``, how far the wider half
    /// reaches from the card's edge, compiled into the droplet with their
    /// initializers so they need no newer host. `minimumBandWidth` is
    /// soft-deprecated in their favour and keeps working. A widget's card
    /// alone under a notch takes the notch shell's concentric 24pt corner
    /// (``DroppyShellMetrics/shelfSoloNotchCardCornerRadius``), as Droppy's
    /// own do. Additive; optional API behind
    /// `#_hasSymbol(DropletCutoutWrap.self)`.
    ///
    /// 1.26.1 is the harness, no API change: a solo widget that does not
    /// wrap the cutout starts the one clearance under the notch or the
    /// camera pill (``DropletCutoutWrap/clearanceUnderCutout``), as Droppy
    /// draws it, instead of the shelf's row inset with a band of empty
    /// shell above it.
    ///
    /// 1.26.2 is the harness again, no API change: a grouped row that does
    /// not wrap starts the same clearance under the cutout.
    ///
    /// 1.27.0 seats round elements in the compact row's round end:
    /// `CompactLiveActivityContext.roundEndShift(diameter:)` says how far to
    /// move a ring, a dot or a round glyph at an accessory's outer end so it
    /// keeps as much space to the end as above and below, where Droppy's own
    /// rings sit. It is compiled into the droplet and
    /// returns 0 on an older host; the host passes the round end through a
    /// new, separate context initializer.
    ///
    /// 1.28.0 adds optical glass and rendering modes, Liquid Menu hosting,
    /// native segmented controls, and circle button style initializers.
    ///
    /// 1.29.0 gives a widget's header row one control size on every Mac:
    /// 28pt, wrapped beside the camera or the notch or in the classic row
    /// under a notch and on an island without a camera. Before, the classic
    /// row alone on the shelf drew 34pt discs, so a header's buttons were
    /// bigger under a notch than on the island.
    /// ``DroppyWidgetMetrics/headerControlSize`` is 28 alone too, the classic
    /// row keeps its 34pt height (``DroppyWidgetMetrics/headerHeight``) with
    /// the controls centred in it, so nothing under it moves; that is the
    /// host's framework, so every ``ShelfWidgetHeader``, scaffold and widget
    /// that reads the metrics gets it without a rebuild. New, compiled into
    /// the droplet over the 1.22.0 wash (`@_alwaysEmitIntoClient`, no newer
    /// host; only their property descriptors are exported):
    /// ``DroppyWashSize/header`` and
    /// ``ShelfWidgetContext/headerWashControlSize``, the size for a header
    /// control a droplet sizes itself. ``ShelfWidgetContext/washControlSize``
    /// is unchanged and stays the body's and the last row's.
    ///
    /// 1.30.0 puts every droplet's options on Droppy's own menus:
    /// ``DropletOptionsButton`` (the "..." disc that
    /// morphs into the Liquid menu, wash on the shelf and native glass
    /// elsewhere), `dropletContextMenu(_:attachment:items:)` for rows and
    /// cards, ``DropletLiquidMenuPicker`` for a dropdown anywhere,
    /// `dropletPopover(isPresented:attachment:acceptsKeyboardInput:content:)`
    /// on the shared glass surface, ``DropletGlassTabBar`` (Droppy's one
    /// sliding glass bar), the modal-free
    /// ``DropletConfirmationDialog/confirm(title:message:confirmTitle:symbol:isDestructive:cancelTitle:)``,
    /// and ``DropletLiquidMenuItem/icon`` and ``DropletLiquidMenuItem/shortcut``
    /// for rows with an image, a flag or keycaps. The host's own: the
    /// segmented switches are macOS's segmented control with its hover and
    /// sliding bubble, a plain `Button` in a composition widget is the wash
    /// again where it drew as a grey native button (the fallback no longer
    /// reads `\.isPresented`), and a header control in a narrow row is 24pt
    /// through ``ShelfWidgetContext/headerWashControlSize``.
    ///
    /// 1.31.0 lets a droplet integrate a third-party music player directly
    /// into Droppy's built-in Music widget, Floating Liquid Player, Lock
    /// Screen Expanded Stage, Lyrics, and Companion app:
    /// ``MediaPlayerIntegrating`` pairs a ``DropletMediaPlayerDescriptor``
    /// (claimed bundle identifiers, ``DropletMediaCapabilities``, favorite
    /// style, optional accent color) with a live ``DropletMediaPlayerState``
    /// publisher (`isFavorite`, `isShuffleEnabled`, `repeatMode`,
    /// ``DropletMediaQueueItem`` rows, artwork URL, and optional
    /// ``DropletMediaNowPlaying`` feed), plus default-implemented hooks for
    /// favorite, shuffle, repeat, Playing Next jump/promote, custom
    /// ``DropletMediaTransportCommand`` handling, and ``DropletMediaLyrics``
    /// lookups. Additive; a droplet adopting it declares `minAPI` 1.31.0.
    ///
    /// 1.32.0 lets a companion mark say it is a ring: a droplet returns
    /// ``DropletCompanionMarkShape/ring`` from
    /// ``LiveActivityProviding/companionMarkShape`` and draws the ring at
    /// ``CompactLiveActivityContext/ringDiameter``, and Droppy holds the mark
    /// to that circle (24pt beside the built-in notch, its own companion
    /// rings' size) instead of the 19pt artwork square. Optional API: the
    /// requirement is defaulted and the diameter is compiled into the
    /// droplet, so a droplet that weak-links DroppyKit keeps its `minAPI`.
    ///
    /// 1.33.0 adds host-owned desktop backdrops behind the desktop icons:
    /// ``DropletDesktopBackdropService`` at ``DropletHost/desktopBackdrop``
    /// behind the `desktop-backdrop` capability (``DropletPermission/desktopBackdrop``),
    /// carried on ``DropletWorkspaceService`` through
    /// ``DropletDesktopBackdropHosting`` so ``DropletHost`` stays ABI-1
    /// unchanged. Supports muted looping local video
    /// (``DropletDesktopBackdropVideo``) and live SwiftUI views
    /// (``DropletDesktopBackdropContent/view(id:isTransparent:posterURL:makeContent:)``)
    /// with per-display targeting (``DropletDesktopBackdropTarget``), a
    /// provider/reload workflow (`registerProvider(_:)` / `requestReload(on:)`),
    /// static poster sync to the real macOS desktop wallpaper, single-owner
    /// selection in Droppy Settings, centralized power/occlusion pausing
    /// (``DropletDesktopBackdropPauseReason``), and a configurable frame rate
    /// cap defaulting to 30 FPS exposed in ``DropletDesktopBackdropContext``,
    /// ``DropletDesktopBackdropState``, and `EnvironmentValues`. Additive; a
    /// droplet adopting it declares `minAPI` 1.33.0.
    ///
    /// 1.34.0 adds host-bridged AI for droplets: ``DropletAIService`` at
    /// ``DropletHost/ai`` behind the `ai` capability (``DropletPermission/ai``),
    /// carried on ``DropletWorkspaceService`` through ``DropletAIHosting`` so
    /// ``DropletHost`` stays ABI-1 unchanged. Exposes the host's configured
    /// models (``DropletAIModel``), live availability state
    /// (``DropletAIState``), streaming text generation
    /// (``DropletAIMessage``, ``DropletAIRequest``, ``DropletAIError``), and
    /// ``DropletAIService/openSettings()``, letting droplets use every
    /// connected on-device, API, custom server, and CLI subscription provider
    /// configured in Droppy Settings even when the Thunderstorm launcher is
    /// turned off. Additive; a droplet adopting it declares `minAPI` 1.34.0.
    ///
    /// 1.35.0 adds first-class Thunderstorm integration, multi-size Command
    /// Center tiles with house templates, macOS 27 Settings Form parity
    /// components, and authoring power-ups while keeping ``DropletHost``
    /// ABI-1 unchanged:
    /// - **Thunderstorm** (`thunderstorm` capability, ``ThunderstormProviding``,
    ///   ``DropletThunderstormService`` at ``DropletHost/thunderstorm`` via
    ///   ``DropletThunderstormHosting``): root commands, instant/async ranked
    ///   search results, right-hand inspector previews, Cmd+K Liquid Menu
    ///   actions, fallback actions, and `/slash` commands shared with
    ///   Thunderstorm AI.
    /// - **Command Center** (`command-center` capability,
    ///   ``CommandCenterTileProviding``, ``DropletCommandCenterService`` at
    ///   ``DropletHost/commandCenter`` via ``DropletCommandCenterHosting``):
    ///   1x1 through 4x2 tiles plus `.islandCompact` side widgets, Liquid Glass
    ///   detail popovers, <= 1 Hz menu bar live status, and five native house
    ///   tile templates (``DropletCommandCenterToggleTile``,
    ///   ``DropletCommandCenterSliderTile``, ``DropletCommandCenterMetricTile``,
    ///   ``DropletCommandCenterActionTile``, ``DropletCommandCenterListTile``).
    /// - **Modern Settings Form parity**: ``DropletSettingsHeroHeader``,
    ///   ``DropletSettingsTopBar`` (with ``DropletSettingsTopBarButton`` and
    ///   ``DropletSettingsTopBarDivider``), ``DropletSettingsPickerTile``,
    ///   ``DropletSettingsToggleTileGrid``, and
    ///   `.dropletSettingsSearchAnchor(_:)`.
    /// - **Authoring power-ups**: ``FileTrayActionProviding``
    ///   (`file-tray-actions`), ``ClipboardActionProviding``
    ///   (`clipboard-actions`), ``TransformActionProviding``
    ///   (`transform-actions`), ``LockScreenWidgetProviding``,
    ///   ``DropletHUDProgressTemplate``, ``DropletHUDActionCardTemplate``,
    ///   ``DropletHUDProgressHandle``, ``DropletShortcutGroup`` /
    ///   ``DropletShortcutBinding`` / ``ShortcutGroupsProviding``, and
    ///   ``CompanionWidgetProviding`` (`companion-widgets`).
    /// Additive; a droplet adopting any 1.35.0 API declares `minAPI` 1.35.0.
    public static let apiVersion: SemanticVersion = SemanticVersion(1, 35, 0)

    /// The ABI generations a host built against this DroppyKit should
    /// advertise: this generation plus the one before it, once one exists.
    ///
    /// The handshake has always taken a range so a host can hold the previous
    /// generation through a transition, and the shipping host has always
    /// advertised `abi...abi`, which is one generation. That mismatch is
    /// invisible while ABI is 1 and becomes load-bearing on the day ABI
    /// becomes 2, which is the day it is too late to notice. Hosts advertise
    /// this constant instead of building their own range, so the policy
    /// arrives with the bump rather than after it.
    ///
    /// At ABI 1 this is `1...1`, because there is no earlier generation to
    /// hold. At ABI 2 it becomes `1...2` with no host change.
    public static let supportedABIRange: ClosedRange<Int> = max(1, abi - 1)...abi
}
