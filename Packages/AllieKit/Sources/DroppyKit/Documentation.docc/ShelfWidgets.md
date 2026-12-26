# Shelf Widgets

Cards on the expanded shelf, in both the solo and paired layouts.

## Overview

The shelf is Droppy's expanded surface below the notch. A widget is a card on
it. The shelf owns one layout algorithm and widgets supply parameters to it, so
the numbers you give in ``DroppyKit/ShelfWidgetLayoutTraits`` are what the shelf lays out
with: there is no per-widget special case in the host.

### Declaring a widget

```swift
extension WorldClockDroplet: ShelfWidgetProviding {
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        [
            ShelfWidgetDescriptor(
                id: "clocks",
                title: "World Clock",
                systemImage: "globe",
                layoutTraits: ShelfWidgetLayoutTraits(
                    preferredSoloWidth: 420,
                    preferredPairedWidth: 210,
                    contentHeight: .fixed(128),
                    // Alone on a Mac with a notch, the header row rises
                    // beside the camera. See "Wrapping around the camera".
                    notchWrap: ShelfWidgetNotchWrapTraits(headerHeight: 34, besideExtent: 64)
                ),
                searchKeywords: ["time", "timezone"]
            )
        ]
    }
}
```

`widgetDescriptors` is read when the droplet starts and every time it
broadcasts a state change (see below), so keep it stable, cheap and free of
side effects.

> Important: `preferredSoloWidth` and `preferredPairedWidth` are both required.
> They are typed as optional for binary compatibility only; a current host
> refuses a descriptor that omits either. `nil` does not select a fallback.

### Let Droppy own the box

From DroppyKit 1.23.0 a widget supplies only its content, and Droppy does the
rest. Adopt ``DroppyKit/ShelfWidgetCompositionProviding``, declare each
composition's size, and build the content from the widget building blocks:

```swift
extension WorldClockDroplet: ShelfWidgetCompositionProviding {
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        [
            ShelfWidgetDescriptor(
                id: "clocks",
                title: "World Clock",
                systemImage: "globe",
                layoutTraits: ShelfWidgetLayoutTraits(
                    // CONTENT heights: Droppy adds its own insets on top.
                    single: ShelfWidgetModeSize(width: 420, contentHeight: 132),
                    split: ShelfWidgetModeSize(width: 210, contentHeight: 72),
                    // The widget starts with ShelfWidgetHeader, so its row
                    // may wrap beside the camera wherever it fits.
                    header: .standard
                )
            )
        ]
    }

    public func makeWidgetContent(_ id: ShelfWidgetID, layout: ShelfWidgetLayout) -> AnyView {
        AnyView(ClocksWidget(model: model))
    }
}

struct ClocksWidget: View {
    @ObservedObject var model: ClocksModel

    var body: some View {
        ShelfWidgetScaffold("World Clock", systemImage: "globe") {
            Button("Seconds", systemImage: "clock") { model.showsSeconds.toggle() }
                .labelStyle(.iconOnly)
        } content: {
            DropletWidgetComposition {
                ShelfWidgetRows(model.clocks) { clock in
                    ShelfWidgetValueRow(clock.city, value: clock.time)
                }
            } split: {
                ShelfWidgetReadout(model.clocks.first?.time ?? "")
            }
        }
    }
}
```

What Droppy does around that content, so it can never be forgotten, doubled
or overridden:

- **Padding.** The clearance its clip needs, once: 8 alone under a notch,
  none in a row, beside the camera or alone on the island. The content is
  laid out in what is left, ``DroppyKit/ShelfWidgetLayout/contentSize``.
- **Filling and clipping.** The content fills the card with zero minimums,
  so a varying list never grows it, and the card is clipped, on the island
  too.
- **No second entrance.** The shelf animates the card in; a `.transition` or
  `withAnimation` on the same transaction lands instantly instead of playing
  a second entrance over it, and nothing animates while the shelf springs.
- **No clicks mid-spring**, and no `allowsHitTesting` of your own.
- **The mount's look.** Unstyled `Text` takes the type scale's body font, and
  every `Button` that sets no style is Droppy's wash at the mount's size: a
  symbol on the disc, words on the pill (``DroppyKit/DroppyWashButtonStyle``).
  A popover the widget opens keeps native controls. Only a
  ``DroppyKit/ShelfWidgetCompositionProviding`` widget is styled this way: a
  widget on ``DroppyKit/ShelfWidgetProviding/makeWidgetView(_:context:)`` keeps
  every style it set, and a `Button` it left unstyled stays the system's, so
  give it the wash yourself (`droppykit lint` warns about a `Button` with no
  style in a widget file).

**Single and split are separate sizes.** `single` and `split` each have a
width and a content height, so the single composition can be much bigger than
the split one, and a grouped row is never handed "the single height less 16".
A content height is ``DroppyKit/ShelfWidgetModeHeight/content(_:)`` or
``DroppyKit/ShelfWidgetModeHeight/fitting(range:)``: Droppy measures the
content's ideal height at the settled content width (a `VStack` of its rows
with no height proposed; a `Spacer` counts as nothing) and sizes the card to
it within the range, once for the split composition and once for the single
one, wrapped and classic apart. Only the shelf measures, never a Command Center
card or a preview. The first time it opens at the lower bound and grows on
its own spring; the numbers are kept per droplet version, so after that it
opens at the right height, and an update measures afresh.

**The mode, never a width.** ``DroppyKit/ShelfWidgetLayout/mode`` is
`.single`, `.singleWrapped(_:)` or `.split(_:)`, and
``DroppyKit/ShelfWidgetLayout/density`` is `.regular`, `.compact` or `.tight`
(a row of three or four whose cards are narrower than
``DroppyKit/DroppyWidgetMetrics/tightCardWidth``), Droppy's own answer to "how
much room". ``DroppyKit/DropletWidgetComposition`` draws the composition the
mount is.

**The metrics are Droppy's.** ``DroppyKit/ShelfWidgetLayout/metrics`` is
``DroppyKit/DroppyWidgetMetrics``, the table Droppy's own Pomodoro, Stay Awake
and System Stats read: row, section and control spacing, the control sizes,
the header row, the type scale (`.droppyWidgetText(.title)`), the ring and
the readout. Never write 34, 28, 10 or 8.

| | Alone | In a row | A row of three or four |
|---|---|---|---|
| Row spacing | 8 | 6 | 4 |
| Section spacing | 10 | 8 | 8 |
| Control | 34 | 28 | 24 |
| Header control | 28 | 28 | 24 |
| Last control row | 34 | 28 | 28 |
| Header row | 34 | 28 | 24 |
| Figure | 30 | 22 | 18 |

**The building blocks** each read the mount, so none takes a size:

- ``DroppyKit/ShelfWidgetScaffold``: the header, the content and an optional
  last row of controls on the card's bottom line. Alone the content hangs
  from the header; in a row it sits on the bottom line and the room a taller
  neighbour gives opens above it.
- ``DroppyKit/ShelfWidgetHeader``: the symbol, the title and the header's
  controls, wrapped beside the camera by itself whenever Droppy offers it,
  which it does only for traits that declare `header: .standard` (the default
  is `nil`, no wrap). A widget that declares a header and does not draw this
  one while wrapped is not wrapped again: Droppy checks, so nothing of yours
  can land under the camera.
- ``DroppyKit/ShelfWidgetValueRow``: leading label, trailing value in
  monospaced figures.
- ``DroppyKit/ShelfWidgetRows``: as many whole rows as fit, then "N more";
  never a half-cut row, never a scroll view that hides the overflow (alone it
  may scroll, `scrollsWhenSingle`, with Droppy's edge fade).
- ``DroppyKit/ShelfWidgetControlRow``: wash discs at the mount's size; the
  ones that do not fit fold into a More disc.
- ``DroppyKit/ShelfWidgetRing``, ``DroppyKit/ShelfWidgetReadout``,
  ``DroppyKit/ShelfWidgetEmptyState``, ``DroppyKit/DroppyShelfTextField``, and
  ``DroppyKit/DroppyShelfSearchField`` (1.35.0, the canonical recessed capsule
  shelf search box; never freestyle search chrome or pair a raw
  `.roundedBorder` box with a separate close button).
- ``DroppyKit/DroppyWidgetTimeline``: a `TimelineView` that stops while the
  widget is not on screen (``SwiftUI/EnvironmentValues/dropletWidgetIsVisible``)
  and while the shelf springs.
- `.droppyScrollEdgeFade(.vertical)`, `.droppyWidgetDropTarget(isTargeted:)`
  and `.onDropletKeyPress(_:)`.

A widget still on ``DroppyKit/ShelfWidgetProviding/makeWidgetView(_:context:)``
can use every block after a rebuild: Droppy writes the same
``DroppyKit/ShelfWidgetLayout`` into its environment, and
``DroppyKit/ShelfWidgetContext/layout`` derives it from the context.

**Your own words.** `String(dropletLocalized:)` and ``DroppyKit/DropletText``
read your droplet's own String Catalog in the language Droppy is drawn in,
then Droppy's catalog, then your catalog's development language. The building
blocks' titles (the header, an empty state, a control) are looked up the same
way. Put a `Localizable.xcstrings` in `Sources/<Product>/`, list it under the
target's `exclude:` in `Package.swift`, and `droppykit build` compiles it into
the bundle.

**Your own settings.** `host.preferences.userDefaults` is your droplet's own
`UserDefaults` suite, never Droppy's, and `host.preferences.removeAll()` clears
it. `@AppStorage` keeps reading `UserDefaults.standard` until you say
otherwise, and Droppy never switches it for you. Opt in at the root of every
view you hand Droppy (the widget, the settings pane, its pages and toolbar,
the live activity's accessories, a takeover), so they all read one store:

```swift
ClocksWidget(model: model)
    .defaultAppStorage(host.preferences.userDefaults)
```

Never write `UserDefaults.standard`: inside Droppy that is Droppy's own
settings. A droplet with settings already saved there copies each key over
once (read it there, write it here, remove it there) before it opts in.

### Changing what you offer

The list is not fixed at activation. Droppy reads `widgetDescriptors` again:

- when the droplet starts, stops, is updated or is removed;
- after the droplet broadcasts a state change: its `objectWillChange` fires
  (when the droplet is an `ObservableObject`, as every `droppykit new`
  scaffold is), one of its keys in ``DroppyKit/DropletPreferencesService``
  changes, an `@Observable` property read during the previous read changes
  (when the droplet is not an `ObservableObject`), or
  ``DroppyKit/DropletInstallStateService/statePublisher`` fires;
- when the droplet calls `host.shelf.invalidateLayout(for:)`, or a
  ``DroppyKit/ShelfWidgetDynamicLayoutProviding`` droplet's invalidation
  publisher emits.

A burst of broadcasts costs one read, at most about four a second, and a read
that changed nothing changes nothing on screen. What did change is applied
live, without a relaunch:

- a widget id you start declaring appears in the shelf's widget picker, the
  Custom Shelf editor, Settings and search;
- an id you stop declaring leaves the shelf. Droppy keeps the user's placement
  of it, so it returns to the same slot when you declare it again;
- a changed title or symbol shows wherever the widget is listed;
- a changed width or height re-lays the open shelf out on its own spring.

So a widget that has nothing to show until the user configures the droplet can
be left out of the list until then, rather than drawn empty:

```swift
public var widgetDescriptors: [ShelfWidgetDescriptor] {
    guard host?.preferences.value(forKey: "apiKey", as: String.self) != nil else { return [] }
    return [clocksDescriptor]
}
```

Writing the key through `host.preferences` is the broadcast. Droppy listens to
the droplet object, so state that lives in another object reaches it only
through one of the broadcasts above: forward that object's `objectWillChange` to
the droplet's own, or store the value in preferences. (`@Observable` state is
heard wherever it lives, but only for a droplet that is not itself an
`ObservableObject`.) Return the same descriptor for the same state, because
Droppy compares each read with the last one to decide what to update.

The widget's view is yours to keep current. A broadcast re-reads descriptors;
it does not rebuild a mounted view whose descriptor is unchanged. Droppy 16.0.1
and earlier read the list only when the droplet started, stopped, was updated or
was removed, and when it called `invalidateLayout(for:)`.

### Solo and paired

**Solo**: the widget is alone on the shelf and gets the wide standalone canvas.
`placement` is `.solo`, `isPaired` and `isCompact` are `false`.

**Paired**: two to four widgets share a row. Each gets its settled slot width,
`isPaired` and `isCompact` are `true`, and `placement` is `.leading`,
`.middle`, or `.trailing`.

These are different compositions. Solo has room for a row per item; paired has
room for one number. Branch on `context.isCompact`:

```swift
var body: some View {
    VStack(alignment: .leading, spacing: DroppySpacing.sm) {
        header
        if context.isCompact {
            // The room a taller row gives you opens here, so the last row
            // ends on the row's bottom line beside its neighbours.
            Spacer(minLength: 0)
            compactBody
        } else {
            fullBody
            Spacer(minLength: 0)
        }
    }
    .padding(context.contentInsets)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
}
```

The padding, the full-size frame and the header row are the layout every
Droppy widget shares; <doc:DesignGuidelines> spells the rules out, and its
controls. ``DroppyKit/ShelfWidgetContext/contentInsets`` is the clearance for the
rounded corner the host clips the rectangle with: 8 on every edge alone under
a notch (the notch shell's concentric 24pt corner, 18 before 1.26.0), 0 for a solo card filling the island (the camera
island's included), which the island shell clips instead so the island keeps
one even gap, 0 on every edge in a grouped row, and 0 while the widget is
wrapped around the camera; under a notch the host clips those last two
square.

**A row shares its lines** (1.21.0). Every widget in a row starts its first
row on the row's top line and ends its last row on the bottom line, 17.5pt
over the shell's floor, and keeps the same gap to the divider, so Droppy
clips a grouped card square and hands it zero insets: your rectangle's edges
are those lines. The row is as tall as its tallest widget, so yours may be
given more height than it declared; the composition above puts that room
between the header and the last row instead of under it. The shelf's chrome has already inset the rectangle, so pad nothing else
on top of it, and never a corner inset of your own. The root gets no card: no
background, fill, outline or rounded box. The one exception, artwork that is
itself the widget's content and fills the tile, is in <doc:DesignGuidelines>.

Every control the widget draws is the flat wash of Droppy's Pomodoro and Stay
Awake (DroppyKit 1.21.0): ``DroppyKit/DroppyWashCircleButtonStyle`` for a
symbol, ``DroppyKit/DroppyWashPillButtonStyle`` for a label, `.neutral` for
everything but the one action the widget is for. Keep every control in a header
or action row on one height family (``DroppyKit/DroppyWidgetMetrics/headerControlSize``
in headers, ``DroppyKit/DroppyWashSize/row`` inside rows) and give adjacent SF
Symbols uniform square optical frames so neighbouring glyphs read as equal size.
Use pure flat wash fills (``DroppyKit/AdaptiveColors/notchSurfaceCardFill`` and
`DroppyWash*ButtonStyle`) with no `.stroke` or `.strokeBorder` at rest or on
hover, and never scale tiles or controls outward on hover (`scaleEffect > 1.0`)
inside a shelf widget or `ScrollView`: shelf slots clip flush to 16pt walls, so
outward hover scale slices off tile edges (use wash fill lift on hover and
inward press scale `<= 1.0`, such as `0.96` to `0.97`, only). A control in the header row
is 28pt wherever the row is, wrapped beside the camera or the notch or the
classic row alone on the shelf, so a header's buttons are one size on every Mac
(``DroppyKit/ShelfWidgetContext/headerWashControlSize``, DroppyKit 1.29.0,
compiled into the droplet so it runs on any host with the wash). In the body
and the last row a control is 34pt alone and 28pt in a row or beside the
camera (``DroppyKit/ShelfWidgetContext/washControlSize``), 24pt inside a list
row (``DroppyKit/DroppyWashSize``):

```swift
Button { refresh() } label: { Image(systemName: "arrow.clockwise") }
    .buttonStyle(DroppyWashCircleButtonStyle(
        diameter: context.washControlSize,
        tone: .neutral,
        usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
    ))
```

A two- or three-way switch is Pomodoro's Focus / Break pills,
``DroppyKit/DroppyWashChoiceButtonStyle``, 24pt and
``DroppyKit/DroppyWashChoiceButtonStyle/spacing`` apart, never a segmented
`Picker` or two buttons trading the accent and quiet styles (DroppyKit
1.22.0):

```swift
HStack(spacing: DroppyWashChoiceButtonStyle.spacing) {
    ForEach(Range.allCases) { range in
        Button(range.title) { selection = range }
            .buttonStyle(DroppyWashChoiceButtonStyle(
                isSelected: selection == range,
                accent: .green,
                usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
            ))
    }
}
```

A widget's options sit behind ``DroppyKit/DropletOptionsButton`` (DroppyKit
1.30.0), the wash disc that morphs into Droppy's Liquid menu, never a SwiftUI
`Menu`; a row or a card takes a right-click menu with
`dropletContextMenu(_:attachment:items:)` (<doc:DesignGuidelines>, "Menus,
dropdowns, dialogs and popovers are Droppy's"):

```swift
DropletOptionsButton("Range options") {
    [
        DropletLiquidMenuItem(title: "Refresh", systemImage: "arrow.clockwise") { refresh() },
        DropletLiquidMenuItem(title: "Settings…", systemImage: "gearshape.fill") { _ = host.workspace.openSettings() },
    ]
}
```

A widget with controls takes no clicks while the shelf springs open or
closed, the way Droppy's own do: `.allowsHitTesting(!context.isShelfTransitioning)`
at the root.

Never branch on a width comparison. The same width means different things on a
notch and on an island, and a threshold that works today breaks when a widget is
added beside yours.

### The numbers are the widget's rectangle

Every number in ``DroppyKit/ShelfWidgetLayoutTraits`` describes the **widget's rectangle**: the
area your view draws in, in points at the Regular shelf size. That is the size
``DroppyKit/ShelfWidgetContext/availableSize`` reports back, and the size the harness renders.
The shelf adds its own chrome around it (a 1.5pt slot inset on every edge, the
side insets, the cutout clearance on a notch and under the camera island's
pill), and the Enlarged shelf size
scales the rectangle with everything else. ``DroppyKit/DroppyShellMetrics`` carries the
chrome, if you ever need it; you rarely do. The SDK's metric names call this
rectangle the card, and that is the only sense in which there is one.

**There is no card drawn around it.** Droppy paints nothing behind a widget,
and almost every one of Droppy's own widgets lays its content straight onto
the shelf's black, with no fill and no border. Do the same: no background on
your root view, no outline, no rounded box. The harness draws a faint hairline
where the rectangle ends so you can see it; Droppy draws nothing there.

The World Clock above is a 420 × 128 rectangle alone and 210 × 128 in a
row. Its solo shell on a notch is 420 + 3 + 96 = 519 points wide; the shelf
does not care, it opens to whatever the widget needs.

One floor: the shell never opens narrower than
``DroppyKit/DroppyShellMetrics/shelfMinimumWidth(usesNotchStyle:)`` (451 on a notch, 405 as an
island, the camera island's included), and a solo card fills whatever slot
that leaves. A card that declares less than
``DroppyKit/DroppyShellMetrics/shelfMinimumSoloCardWidth(usesNotchStyle:)`` (352 on a
notch, 370 as an island) is stretched to it, and the harness shows you the
stretched size. Declare a solo width at or above the floor and lay out to
`context.availableSize.width` rather than to the number you declared.

A widget whose content is a row of like items (battery rings, chips, tiles)
lets the shelf hug the row. The solo width is read from `widgetDescriptors`
like every other trait, so declare the width the items on screen need, up to
the most you want the shelf to widen for, and let the floor above stretch it
for a few. Lay the row out at one gap between items, centred in whatever
card you get, never spread across it; when the items do not fit the card
(more than your cap, or a narrow slot in a row) put the same row in a
horizontal `ScrollView` and fade only the edge that has more. Ask the host to
read the new width when the item count crosses a step, the same way as a
content-adaptive height below:

```swift
var soloWidth: CGFloat {
    let shown = CGFloat(min(max(items.count, 1), 5))
    let row = shown * itemWidth + (shown - 1) * gap
    return max(row + 2 * DroppySpacing.sm, // the solo notch insets
               DroppyShellMetrics.shelfMinimumSoloCardWidth(usesNotchStyle: true))
}

// After the model changes: one read when the width moved, none otherwise.
if soloWidth != declaredSoloWidth {
    declaredSoloWidth = soloWidth
    host.shelf.invalidateLayout(for: "items")
}
```

Every symbol here is in DroppyKit 1.3.0, so this hugs on every Droppy that
reads `widgetDescriptors` again on `invalidateLayout(for:)`, Droppy 16.0.1
included. The Store's Batteries droplet works this way.

### Height

``DroppyKit/ShelfWidgetContentHeight`` is `.standard` or `.fixed(_:)`, and it is the
rectangle's height. `.standard` is ``DroppyKit/DroppyShellMetrics/shelfWidgetStandardContentHeight``,
93 points, the strip every widget gets when it says nothing; anything with a
second row wants `.fixed`. `.fixed` is clamped to
``DroppyKit/DroppyShellMetrics/shelfWidgetFixedContentHeightRange`` (48 through 480), and the
harness marks a clamped height in red. The height includes `contentInsets`: content
sized to fit exactly budgets 16pt for it alone under a notch, and a height
computed in
``DroppyKit/ShelfWidgetDynamicLayoutProviding/currentLayoutTraits(for:)``, which
gets no context, budgets the 16 too. Alone under a notch the host draws the card
those 8pt past its slot on every edge, so the content inside them sits on the
shell's inset, exactly where every built-in card's content sits; alone on the
island, which hands it no insets, the card is the height less the 16.

A grouped row honours the same height as the solo widget, less the 16pt the
corner insets take alone under a notch (a grouped card has none). If your
compact composition needs less, it still gets that height, and a taller
widget beside it can give it more; there is one number, so declare the one
both compositions fit in and let one `Spacer` take what is left.

From DroppyKit 1.23.0 there are two numbers:
``DroppyKit/ShelfWidgetLayoutTraits/init(single:split:splitMinimumWidth:pairWeight:header:)``
takes a content height per composition, the insets are Droppy's to add, and a
height can be measured instead (`.fitting(range:)`). See "Let Droppy own the
box" above.

For **content-adaptive** sizing, a height that depends on the data and not just
the type, change what `widgetDescriptors` returns. When the change comes with one
of the broadcasts listed under "Changing what you offer" above, that is all it
takes. When it does not, tell the host to re-read it:

```swift
host.shelf.invalidateLayout(for: "clocks")
```

The host re-reads your descriptors and resizes the open shelf on its own
spring when the height changed. Change the height when your model crosses a
size threshold, not on every keystroke. A widget that re-measures continuously
is a shelf that never settles.

### Keeping the shelf open

The shelf closes a moment after the pointer leaves it and on any click outside
it. That is right for a widget the user reaches into and wrong for one they
watch from across the screen: a teleprompter reading out, a countdown, a live
transcript. While that work runs, hold the shelf open (`shelf-write`, DroppyKit
1.5.0):

```swift
host.shelf.setHoldsOpen(true)   // the script starts
host.shelf.setHoldsOpen(false)  // it stops, finishes or is paused for good
```

The hold counts only while one of your widgets is on the expanded shelf, so it
cannot pin the user's other widgets open, and a shelf reopened onto your widget
while the work still runs is held again without you doing anything. It also
keeps the shelf up over a full-screen app. The user can still close it: while a
hold counts Droppy draws its floating close button under the shelf, a swipe up
and the shelf shortcut still work, and so does
``DroppyKit/DropletShelfService/close()``. Your widget should still offer its
own way to stop. Release the hold the moment the work ends; Droppy releases it
for you when the droplet deactivates.

### Setting up from the widget

A widget that has nothing to show until the user configures it can send them
straight to its settings pane. The "Set up" button calls
``DroppyKit/DropletWorkspaceService/openSettings()`` (DroppyKit 1.5.0), which
opens Droppy's Settings on your droplet's own page:

```swift
Button("Set up") { host.workspace.openSettings() }
```

Ask for permissions there, not from the shelf: a system alert raised while the
shelf is open is drawn underneath it. Through
``DroppyKit/DropletPermissionsService`` Droppy moves the notch out of the way,
and answers `.unavailable` for `microphone` or `speech-recognition` on a build
that cannot prompt for them rather than ending the process.

### Focus

``DroppyKit/ShelfWidgetFocusPolicy/keyboardFocusable`` tells the shelf your widget's
primary surface is a text field the user types into. When that widget opens
alone, the shelf makes its panel key after the view mounts, so the cursor lands
without an extra click. For a field that appears after the widget is already
visible (a menu that turns into a name field), call
``DroppyKit/DropletShelfService/requestKeyboardFocus()`` when the field appears:

```swift
TextField("Name", text: $name)
    .onAppear { host.shelf.requestKeyboardFocus() }
```

The request is refused unless one of your widgets is on the expanded shelf and
declared keyboard-focusable, and it returns whether the panel became key. Once
granted, the panel stays eligible for the keyboard for as long as that widget is
on the shelf, including while your droplet's page is open in Settings, which is
where the notch panel otherwise yields the keyboard to the Settings window.
Do not call `makeKey()` on the window yourself, and do not poll `canBecomeKey`:
the host decides both. Non-typing widgets never steal focus.

### Prewarming

``DroppyKit/ShelfWidgetPrewarmPolicy/never`` opts out of being built before it is shown.
Use it when construction is expensive or has side effects; the default is to
allow prewarming, which makes the shelf open feel instant.

### Every notch shape

`context.usesIslandCurvature` is `true` only for a solo card filling a floating
island, the one card the host does not clip at a card corner (the island shell
clips it); a solo card under a hardware notch is clipped at its 24pt concentric
corner (``DroppyKit/DroppyShellMetrics/shelfSoloNotchCardCornerRadius``),
and a grouped row on either shape is clipped square.
`context.surface` says which shape the shelf is. `context.usesAdaptiveForegrounds`
asks you to let the host tint your foregrounds.

The camera island of the MacBook Pro with an OLED display (DroppyKit 1.22.0)
is the island:
`context.surface` is `.dynamicIsland` and a solo card has `usesIslandCurvature`,
with the island's 405pt minimum shell and its 16pt walls. What differs is the
top: the island sits on the camera pill, so the shelf's row starts under the
pill plus 10, 41 points down on the 16-inch
(``DroppyKit/DroppyShellMetrics/shelfContentInsets(cameraIslandHeight:)``), and a widget
that wraps rises beside the pill. Nothing in a widget changes for it: the host
moves the rectangle, and `host.environment.notchGeometry.cutout` says
``DroppyKit/DropletDisplayCutout/cameraIsland`` for anything that needs to know.

### Wrapping around the camera

On a Mac with a notch, a widget that has the shelf to itself can rise into the
two bands beside the camera, the way Droppy's own Notes, Pomodoro and Calendar
do: its header row splits, one half left of the notch and one right of it, and
the rest starts under the camera, so the open shelf is shorter. The camera
island wraps the same way around its camera pill (DroppyKit 1.22.0). It is
opt-in (DroppyKit 1.21.0) and nothing changes for a widget that does not ask.

Declare the classic header row's height, inside `contentInsets`, and how far
the wider of its two halves reaches from the card's edge (where the wrapped
row starts; a wrapped context's insets are zero), control labels included, in
``DroppyKit/ShelfWidgetLayoutTraits/notchWrap``:

```swift
ShelfWidgetLayoutTraits(
    preferredSoloWidth: 460,
    preferredPairedWidth: 230,
    contentHeight: .fixed(220),
    notchWrap: ShelfWidgetNotchWrapTraits(headerHeight: 34, besideExtent: 64)
)
```

From DroppyKit 1.26.0, Droppy decides with the one rule every surface of its
own follows, built-in and droplet alike: the row wraps when
``DroppyKit/DropletCutoutWrap/fitsBesideCutout(surfaceWidth:cutoutWidth:besideExtent:)``
says your extent fits beside the cutout, 5 points clear of it
(``DroppyKit/DropletCutoutWrap/clearanceUnderCutout``), at the card's own
width with the card centred on the cutout; otherwise the classic row starts 5 points under the cutout's floor and
no band is left empty. The card is never widened to make room. A MacBook's
notch is about three and a half times the camera pill, so the same row often
wraps on the camera island and hangs under the notch. Declare what the halves
need to show whole: a row whose control loses its label in the band declares
the extent with the label, and hangs under the notch with it, instead of
wrapping without it. A title may still shorten. Hosts before 1.26.0 wrap
when the band beside the cutout is at least the larger of your number and
64 points, with no clearance kept. `besideExtent:` is 1.26.0's name for 1.21.0's
`minimumBandWidth:` (and `besideExtent` the property's): both are compiled
into the droplet and use the 1.21.0 members, so they need no newer host and
no availability check.

A droplet that must keep loading on hosts before 1.22.0 can still wrap
(DroppyKit 1.24.3): import DroppyKit with `@_weakLinked`, keep `kit.minAPI`,
and only when `DroppyKitBuild.apiVersion >= SemanticVersion(1, 22, 0)` (the
host's own DroppyKit answers at run time) both build the traits with
`notchWrap:` and draw ``DroppyKit/ShelfWidgetNotchWrapRow``; keep the classic
traits and header otherwise. Never declare the traits outside that check: a
host without the row would crash, and one with only the 1.21.0 traits would
wrap a header you still draw classically.

Better still, take the whole header from Droppy (DroppyKit 1.25.0): when
`DroppyKitBuild.apiVersion >= SemanticVersion(1, 23, 0)`, draw the widget in
``DroppyKit/DropletWidgetBox`` with ``DroppyKit/ShelfWidgetHeader`` on top
and declare `header: .standard` in the 1.23.0 traits initializer (it sets
the wrap and per-mode heights and lets the host check the header is drawn),
or, keeping the classic initializer, `notchWrap:` from
``DroppyKit/ShelfWidgetHeaderTraits/standard``.
The header's height, type, controls, gap and wrap then come from the
Droppy the widget runs in, so a later change to Droppy's widgets reaches
yours without a release of your own. Without the wrap, a solo widget's header on the camera
island sits under the pill with a band of empty shell above it, where
Droppy's own widgets put theirs beside the pill.

When the host wraps the mount, `context.notchWrap` is a
``DroppyKit/ShelfWidgetNotchWrap``: the row's height, each band's usable width,
and the `cutoutWidth` reserved between them, all
inside `contentInsets`, whose top is then zero, so the row starts at the
card's top edge exactly where Droppy's own wrapped rows do. Keep applying
`.padding(context.contentInsets)` once at the root and never offset the row
yourself. Put the title in the leading band and the
header's control in the trailing one (``DroppyKit/ShelfWidgetNotchWrapRow``
clips both bands so wide content cannot leak under the camera), never anything
in between, and start the rest of the widget under the row. Widgets built with
``DroppyKit/ShelfWidgetHeader``, ``DroppyKit/ShelfWidgetScaffold``, or
``DroppyKit/ShelfWidgetStageScaffold`` are wrapped automatically by Droppy even
if `notchWrap` was omitted from ``DroppyKit/ShelfWidgetLayoutTraits`` (passing
`header:` or `notchWrap:` still lets the Harness preview the wrapped stages
directly). Solo mounts wrap by default, and grouped mounts whose width straddles
the cutout with enough band width also receive `context.notchWrap`. When it is
`nil` (a non-straddling grouped row, the Dynamic Island on a display without a
camera cutout, an external display, halves too wide for the bands, or an older Droppy host)
draw the classic header. Use ``DroppyKit/ShelfWidgetStageScaffold`` for artwork
or drop-stage widgets that lift a full-height leading stage beside the cutout
while keeping trailing text and actions clear below it. The host
grows the rectangle by what the wrapped row adds over the height you declared,
so your fixed height stays the classic one.

The view, with the classic header as the fallback.
``DroppyKit/ShelfWidgetNotchWrapRow`` (DroppyKit 1.22.0) is Droppy's own wrapped row (its
`NotchWingRow`): each half pinned to its band, nothing in the middle, the row
`wrap.headerHeight` tall. The control is the wash disc at
`context.headerWashControlSize`, 28pt in the band and in the classic row
alike (DroppyKit 1.29.0; `washControlSize` drew it 34pt in the classic row,
bigger under a notch than beside the camera):

```swift
VStack(alignment: .leading, spacing: DroppySpacing.sm) {
    if let wrap = context.notchWrap {
        ShelfWidgetNotchWrapRow(wrap) {
            // The title drops its words before it reaches the camera.
            ViewThatFits(in: .horizontal) {
                Label("Notes", systemImage: "note.text")
                Image(systemName: "note.text")
            }
        } trailing: {
            addButton(diameter: context.headerWashControlSize)
        }
    } else {
        HStack {
            Label("Notes", systemImage: "note.text")
            Spacer(minLength: 0)
            addButton(diameter: context.headerWashControlSize)
        }
    }
    list
}
.padding(context.contentInsets)
.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
```

Keep the two halves short. A band on the Regular shelf is about 60 to 120
points beside a notch, depending on your solo width and the Mac's notch, and
a title should shrink or drop secondary text before it reaches the band's
end. The band already stops 5 points short of the cutout; never pad toward it
again. The wrap needs a real camera cutout:
on a display without one the Notch shape draws no cutout to wrap around, so
the host keeps the classic layout there.

On the camera island the bands are wider, since the pill is narrow: the
host keeps the same 5 points clear on each side of the 58pt pill on the
16-inch, so a 374pt card on the 405pt island shell has bands of about 150
points, against about 75 beside a notch. The row starts 16 points under the
island's top, which stands 2.5 points above the pill's, and what follows it
clears the pill's floor, 33.5 points under the island's top for the 31pt pill. The context is an island
card's there (`.dynamicIsland`, `usesIslandCurvature`, the island shell its
clip) and still carries `notchWrap`; read the wrap, never the surface.

The harness's Shelf widgets page draws the wrapped stage for a widget that
declares it, under a notch and on the camera island, at the host's numbers,
with the camera housing or the pill drawn solid over it.

## See Also

- ``DroppyKit/ShelfWidgetProviding``
- ``DroppyKit/ShelfWidgetDescriptor``
- ``DroppyKit/ShelfWidgetLayoutTraits``
- ``DroppyKit/ShelfWidgetContext``
- ``DroppyKit/ShelfWidgetNotchWrapTraits``
- ``DroppyKit/ShelfWidgetNotchWrap``
- ``DroppyKit/ShelfWidgetNotchWrapRow``
- ``DroppyKit/ShelfWidgetHeader``
- ``DroppyKit/ShelfWidgetScaffold``
- ``DroppyKit/ShelfWidgetStageScaffold``
- ``DroppyKit/DroppyWashCircleButtonStyle``
- ``DroppyKit/DroppyWashPillButtonStyle``
- ``DroppyKit/DroppyWashChoiceButtonStyle``
- ``DroppyKit/DroppyWashSize``
- ``DroppyKit/ShelfWidgetCompositionProviding``
- ``DroppyKit/ShelfWidgetLayout``
- ``DroppyKit/ShelfWidgetModeSize``
- ``DroppyKit/ShelfWidgetHeaderTraits``
- ``DroppyKit/DroppyWidgetMetrics``
- ``DroppyKit/ShelfWidgetScaffold``
- ``DroppyKit/ShelfWidgetHeader``
- ``DroppyKit/ShelfWidgetRows``
- ``DroppyKit/DroppyWashButtonStyle``
- ``DroppyKit/DroppyShelfSearchField``
- <doc:DesignGuidelines>
