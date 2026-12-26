# Design Guidelines

How to make a droplet look like part of Droppy rather than a guest in it.

## Overview

Droppy's surfaces are dark, dense, and small. A droplet that ignores that reads
as a foreign window bolted onto the notch, and that is the most common reason a
submission is sent back for design rather than for code.

Everything below is available as a token or a component. Use them: a hardcoded
number is a number that stops matching the next time Droppy's styling moves,
whereas a token follows it.

### Surfaces are dark

Notch and shelf surfaces are dark chrome, always. Foreground colours come from
``DroppyKit/AdaptiveColors``:

```swift
Text(title).foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
Text(detail).foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
Text(hint).foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
```

Do not put your widget in a card. The shelf's black is the background:
almost every one of Droppy's own widgets lays its content directly on the
shell, with no fill and no border around it, and a droplet should do the same.
Droppy paints nothing behind a widget either, so there is no card to match; a
fill or an outline around the whole widget is exactly what makes a droplet
look like it came from somewhere else. ``DroppyKit/AdaptiveColors/notchSurfaceCardFill``
is for a surface inside the widget that has to read as raised, a tile or a
chip, never a frame around it.

### Let Droppy lay the widget out

From DroppyKit 1.23.0 most of the rules below are Droppy's to keep, not
yours. A widget that adopts ``DroppyKit/ShelfWidgetCompositionProviding``
supplies content only: Droppy pads it once, fills and clips the card, blocks
a second entrance and takes no clicks mid-spring. Build that content from
``DroppyKit/ShelfWidgetScaffold``, ``DroppyKit/ShelfWidgetHeader``,
``DroppyKit/ShelfWidgetRows`` and the other building blocks, and every number
(spacing, control sizes, the header row, the type scale) comes from
``DroppyKit/DroppyWidgetMetrics``, the same table Droppy's own widgets read.
Text takes a role, never a point size:

```swift
Text(city).droppyWidgetText(.title)
Text(time).droppyWidgetText(.figure)
```

`.header`, `.title`, `.body`, `.secondary`, `.caption` and `.figure`, sized
for the mount (alone, in a row, in a row of three or four) and inked in the
user's Widget Text colour where it applies. A plain `Button` inside such a
widget is already the wash at the right size (a classic widget's keeps the
style it set). The rules below are what those blocks
do for you, and what a widget on the classic
``DroppyKit/ShelfWidgetProviding/makeWidgetView(_:context:)`` still does by
hand. See <doc:ShelfWidgets>.

### Lay the widget out like Droppy's

Droppy's own widgets share one layout, and a droplet that follows it reads as
one of them. The rules, in the order they are usually broken:

- **Fill the rectangle.** The root view takes the full width and height the
  shelf hands it: `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)`.
  Content that floats in the middle of an otherwise empty rectangle, or hugs
  one corner of it, is the surest sign of a widget that was not built for
  the shelf.
- **One padding, and the host gives you the number.**
  `.padding(context.contentInsets)` at the root, once, and nothing on top of
  it. The host clips a widget at a rounded card corner, and
  ``DroppyKit/ShelfWidgetContext/contentInsets`` is the clearance for it:
  **8** on every edge alone under a notch, where the card takes the notch
  shell's concentric 24pt corner (a square glyph needs about 7 to clear it),
  and the host draws that unwrapped
  card 8pt past its slot on every edge, so after your one padding the content lands
  on the shell's 16pt line, exactly where every built-in widget's content
  sits. There is no droplet gap to make up for. A solo card filling the Dynamic
  Island takes **0**: no card corner clips it, the island shell does, so
  every widget on it sits flush to its rectangle and the island keeps one
  even gap around all of them. A widget in a grouped row takes **0 on every
  edge** too, on either shape (1.21.0): the host clips a grouped card square
  so its rows land on the row's lines beside Droppy's own (next rule). A widget wrapped around
  the camera (below) takes **0 on every edge**: the host clips a wrapped
  card square, so no corner arc can shave a control, and its row starts at
  the card's top edge with its controls on the card's sides, where Droppy's
  own wrapped rows sit. Artwork that fills a wrapped card rounds itself, as
  on a solo island card. The shelf's chrome already owns the rest: it keeps
  every card 17.5pt from the shell's walls and floor (16 plus the 1.5pt slot
  inset), clears the cutout, and opens the 32pt shoulders. A widget that pads
  again, or adds a corner inset of its own, doubles the gap and sits 8pt in
  from where Droppy's own rows sit. On every placement the one padding puts
  a droplet's first and last rows on the same lines as the built-in widgets
  beside it, and keeps its corner content whole.
- **Artwork that is the widget is the one exception, and it is not a card.**
  The no-card rule (Surfaces are dark, above) still stands: do not put your widget in
  a card, and give its root no background, fill, outline or rounded box. The
  exception is only for artwork that IS the widget's content, a picture
  filling the whole tile, like the keyboard a keyboard-cleaning widget shows
  or the condition sky Droppy's own Weather card is painted with. That
  picture shows the tile's edge, so the content over it pads
  ``DroppyKit/DroppySpacing/mdl`` on every edge in place of
  `contentInsets`, and the picture goes after the padding
  (`.padding(DroppySpacing.mdl).frame(maxWidth: .infinity, maxHeight: .infinity).background { artwork }`)
  so it still fills the tile to its rounded edge. On a solo island card no
  card corner clips it, so round it there yourself at
  ``DroppyKit/DroppyShellMetrics/shelfFullBleedCornerRadius``, as the
  Weather card does. A fill, a gradient or a rounded box drawn to hold
  ordinary content is a card, which that rule forbids, not this exception.
- **No unused space.** A rectangle taller than its content is empty shelf
  the user looks at. Declare the height the content needs through
  ``DroppyKit/ShelfWidgetContentHeight`` instead of leaving air, and use
  `Spacer(minLength: 0)` only to push a bottom row to the bottom, never to
  fill a height you did not need.
- **The declared height includes the insets.** Since DroppyKit 1.20.1
  (Droppy 16.0.1, Playground 1.0.27) `contentInsets` is 8 on every edge of a
  card alone under the notch, where it used to be 0, so a `.fixed(150)`
  widget has 134 points for its content there (from 1.21.0 a grouped row and
  a row wrapped around the camera get 0, clipped square). A widget sized exactly to its
  content before 1.20.1 now clips its last row: declare the content's height
  plus the insets. Pad with `context.contentInsets` and never with a number of
  your own: the inset differs by slot and by host (0 for a solo card on the
  island; 0 under the notch and 12 alone on the island before Droppy 16.0.1),
  so any fixed padding is wrong somewhere.
- **Leading text, trailing numbers.** Titles and labels sit at the leading
  edge; a value beside a label sits at the trailing edge with
  `.monospacedDigit()` so it does not jitter. A row is an `HStack` that spans
  the full width, with a `Spacer(minLength: DroppySpacing.md)` between the
  two, never two texts with a fixed gap.
- **The header is a row.** A 12pt medium symbol and a 12pt semibold title in
  ``DroppyKit/AdaptiveColors/notchSurfaceSecondaryText``, ``DroppyKit/DroppySpacing/xsm``
  apart, then ``DroppyKit/DroppySpacing/sm`` down to the content. A control that
  acts on the whole widget sits at the trailing end of that row. On a Mac
  with a notch or the camera island that row is the one that wraps around
  the camera.
- **Rhythm on the 4pt grid.** ``DroppyKit/DroppySpacing`` steps between rows and
  nothing else; no 5, no 13.
- **Solo and paired are compositions.** The paired rectangle has room for
  one number, not for a shorter list. Branch on `context.isCompact`, see
  <doc:ShelfWidgets>.
- **A row shares its lines.** Two to four widgets in a row share one top
  line, one bottom line and one gap to the divider (1.21.0). Your first row
  starts on the rectangle's top edge, your last row ends on its bottom edge
  (17.5pt over the shell's floor), and nothing pads either. A row is as tall
  as its tallest widget, so yours may get more height than it declared: the
  header stays on top, the last row (a control row, a legend, the figures)
  goes to the bottom, and one `Spacer(minLength: 0)` between them takes the
  rest. Never centre the composition in the leftover, and never leave the
  leftover under your last row: either way your rows stop lining up with
  the widget beside you. A control row at either end is **28pt**, Droppy's
  paired wash, so its centre lines up with the control row beside it. An
  empty state (a message and its one action) puts the action on the bottom
  line too.

The World Clock example is that layout, wrapped around the camera where the
host wraps it (next section) and classic everywhere else:

```swift
var body: some View {
    VStack(alignment: .leading, spacing: DroppySpacing.sm) {
        if let wrap = context.notchWrap {
            // Beside the camera: the title in the left band, the control in
            // the right one, nothing in between.
            ShelfWidgetNotchWrapRow(wrap) {
                title
            } trailing: {
                secondsButton
            }
        } else {
            HStack(spacing: DroppySpacing.xsm) {
                title
                Spacer(minLength: 0)
                if !context.isCompact { secondsButton }
            }
        }

        ForEach(clocks) { clock in
            HStack {
                Text(clock.label)
                    .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                Spacer(minLength: DroppySpacing.md)
                Text(time(clock))
                    .monospacedDigit()
                    .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
            }
        }
        Spacer(minLength: 0)
    }
    .padding(context.contentInsets)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
}

private var title: some View {
    HStack(spacing: DroppySpacing.xsm) {
        Image(systemName: "globe").font(.system(size: 12, weight: .medium))
        Text("World Clock").font(.system(size: 12, weight: .semibold))
    }
    .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
}

/// A header control: 28 beside the camera and in the classic row alike.
private var secondsButton: some View {
    Button { showsSeconds.toggle() } label: { Image(systemName: "clock") }
        .buttonStyle(DroppyWashCircleButtonStyle(
            diameter: context.headerWashControlSize,
            usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
        ))
}
```

### Wrap the row around the camera where it fits

On a MacBook with a notch, Droppy's own widgets do not leave the two bands
beside the camera empty. Notes, Pomodoro, Stay Awake, the Calendar and System
Stats lift their top row into them, one half left of the notch and one half
right of it, and start everything else under the camera, so the open shelf is
shorter by about the row's height. On the MacBook Pro with the camera island
they do the same around the camera pill at the island's top centre. A
droplet's widget does the same wherever its row fits (DroppyKit 1.21.0 under
a notch, 1.22.0 on the camera island):

- **Opt in with the traits.** Declare the classic header row's height, inside
  `contentInsets`, and how far its wider half reaches from the card's edge
  (where the wrapped row starts), control labels included:
  `ShelfWidgetLayoutTraits(..., notchWrap: ShelfWidgetNotchWrapTraits(headerHeight: 34, besideExtent: 64))`.
  From DroppyKit 1.26.0 the host wraps the row when that fits beside the
  cutout at the card's own width, by the one rule every surface of Droppy's
  own follows
  (``DroppyKit/DropletCutoutWrap/fitsBesideCutout(surfaceWidth:cutoutWidth:besideExtent:)``,
  5pt clear of the cutout), and otherwise starts it 5pt under the cutout's
  floor (hosts before 1.26.0: when the band is at least the larger of your
  number and 64 points). A row whose controls only fit by dropping their labels declares
  the extent with them: it then wraps on the camera island and hangs whole
  under a MacBook's notch, about three and a half times as wide. A title may
  still shorten.
  (`besideExtent:` is 1.26.0's name for 1.21.0's `minimumBandWidth:`; it is
  compiled into the droplet, so it needs no newer host and no check.)
- **Read the context, never the Mac.** ``DroppyKit/ShelfWidgetContext/notchWrap``
  is set only when the host really wrapped the mount: the widget is alone on
  the built-in shelf of a Mac with a notch or the camera island, at the
  Regular size, and the bands are at least as wide as you asked. Everywhere
  else (a grouped row, the Dynamic Island on a display without a camera
  cutout, an external display, a Droppy older than 1.21.0) it is `nil`; draw
  the classic layout then. On the camera island (DroppyKit 1.22.0) the
  context reads `.dynamicIsland` with `usesIslandCurvature` and still carries
  the wrap.
- **Split the row, do not move it.** Draw it with
  ``DroppyKit/ShelfWidgetNotchWrapRow`` (DroppyKit 1.22.0), Droppy's own
  wrapped row: the leading
  half pinned to the left band, the trailing half to the right one, the row
  `wrap.headerHeight` tall with both halves vertically centred in it. `contentInsets` is 0 on every edge
  while you are wrapped, so after the one root padding the row already
  starts at the card's top edge, beside the camera, and its halves sit on
  the card's sides. Never add an offset, a top padding or a
  negative inset of your own.
- **Nothing in the middle.** The space between the bands is under the camera
  housing, or the camera pill and the 6pt Droppy keeps clear either side of
  it. A title that does not fit its band drops its words and keeps its glyph
  (`ViewThatFits`), it never runs under the camera.
- **Everything else starts under the row.** The host makes `headerHeight`
  tall enough that what follows it clears the camera, and grows your
  rectangle by whatever the wrapped row adds over the height you declared, so
  your fixed height stays the classic one.

The harness draws the wrapped stage beside the classic one, under a notch and
on the camera island, with the housing or the pill drawn solid over it, so a
half that strays under the camera shows. See <doc:ShelfWidgets> for the full
API.

### Controls inside a widget are the flat wash

Every control a widget draws on the shelf is the flat wash of Droppy's own
Pomodoro and Stay Awake (DroppyKit 1.21.0): a white wash, a semibold glyph and
a 0.94 press, no glass, no hover, no outline.

- ``DroppyKit/DroppyWashCircleButtonStyle`` for a symbol and
  ``DroppyKit/DroppyWashPillButtonStyle`` for a label.
- ``DroppyKit/DroppyWashTone/neutral`` for everything but the one action the
  widget is for, which takes `.accent(color)`: Start Timer, Record, Send.
- **28pt in the header row, wherever it is**: wrapped beside the camera or
  the notch, the classic row under a notch or on an island without a camera,
  alone or in a row (Stay Awake's wrapped control). A header's buttons are
  never bigger under a notch than on the island:
  ``DroppyKit/ShelfWidgetContext/headerWashControlSize`` (DroppyKit 1.29.0,
  compiled into the droplet, so no newer host) or
  ``DroppyKit/DroppyWashSize/header``. In the body and the last row
  **34pt** alone on the shelf, **28pt** beside another widget or wrapped
  beside the camera, ``DroppyKit/ShelfWidgetContext/washControlSize``
  (DroppyKit 1.22.0). **24pt** for a small choice or a control inside a list
  row: ``DroppyKit/DroppyWashSize``.
- **A switch is Pomodoro's Focus / Break pills.** A two- or three-way choice
  on the shelf is ``DroppyKit/DroppyWashChoiceButtonStyle`` (DroppyKit
  1.22.0): 24pt pills
  ``DroppyKit/DroppyWashChoiceButtonStyle/spacing`` (6pt) apart, the chosen
  one in the widget's colour, a 24pt disc for a symbol where the words do not
  fit. Never a segmented `Picker`, a slider with a glass thumb, or two
  buttons trading the accent and quiet styles. A boolean is one disc that
  takes the accent while it is on.
- **A menu's disc is the same disc, and its menu is Droppy's.** The "..."
  button is ``DroppyKit/DropletOptionsButton`` (DroppyKit 1.30.0): the wash
  disc at the mount's size, morphing into Droppy's Liquid menu. Never a
  SwiftUI `Menu`, whose menu is the system's (see "Menus, dropdowns, dialogs
  and popovers are Droppy's" below). On a host before 1.30.0,
  ``DroppyKit/DroppyKitLiquidMenuButton`` (1.28.0) with
  ``DroppyKit/DroppyKitLiquidMenuCircleTrigger`` draws the same disc.
- **A stretched pill fills its row.** Stay Awake's wrapped Start fills the row
  it was given (DroppyKit 1.22.0):
  `DroppyWashPillButtonStyle(height:tone:fillsWidth: true, usesAdaptiveForegrounds:)`.
- **Uniform heights and optical symbol frames.** Keep every control in a header
  or action row on the same height family:
  ``DroppyKit/DroppyWidgetMetrics/headerControlSize`` (``DroppyKit/DroppyWashSize/header``,
  28pt) in headers, ``DroppyKit/DroppyWashSize/row`` (24pt) inside rows, and
  never mix mismatched pill and disc heights side by side. Fit SF Symbols in
  adjacent controls into uniform square optical frames (for example
  `.frame(width: 14, height: 14)` with `.imageScale(.medium)`) so wider and
  taller glyphs read as equal visual size.
- **Native shelf search.** Use ``DroppyKit/DroppyShelfSearchField`` (DroppyKit
  1.35.0) for the canonical recessed capsule search box on the shelf, with its
  built-in leading magnifier, inline clear button, Return submit and Escape
  cancel. Never freestyle search chrome or place a raw `.roundedBorder`
  `TextField` with a separate close disc next to it on the shelf.
- **No clicks mid-spring.** Droppy's own widgets with controls take no clicks
  while the shelf springs open or closed:
  `.allowsHitTesting(!context.isShelfTransitioning)` at the root.
- Pass ``DroppyKit/ShelfWidgetContext/usesAdaptiveForegrounds`` as
  `usesAdaptiveForegrounds`, so the wash follows the host's transparent notch.
- One family per widget. Never wash and glass in one widget, and never a
  bordered chip, a white button or a wash of your own.
- **Wash without raising `minAPI`.** The wash family up to its 1.22.0
  members is optional API (DroppyKit 1.24.0, `Scripts/api-optional.txt`):
  import DroppyKit with `@_weakLinked`, keep `kit.minAPI` at its old value,
  and guard every use with ONE check, `#_hasSymbol(DroppyWashSize.self)`,
  with the style you drew before as the fallback. ``DroppyKit/DroppyWashSize``
  arrived in 1.22.0, so a host that has it has every optional member; never
  guard on the circle, the pill or the tone alone, which the 16.1.2 to
  16.2.0 betas shipped without their 1.22.0 members. Your droplet keeps
  installing on Droppy 16.0.1 (DroppyKit 1.20.1) and draws the wash on every
  Droppy that has it; `droppykit validate` names each weakly imported wash
  symbol as optional instead of raising the API you need. Not optional, so
  still a `minAPI` of their own: ``DroppyKit/ShelfWidgetContext/washControlSize``
  (1.22.0), `droppyWashControlSize`, `DroppyWashButtonStyle`,
  `DroppyWashSize.choiceSpacing` (use `DroppyWashChoiceButtonStyle.spacing`)
  and the scaffolds' `tone` parameters (1.23.0). Swap the whole widget at
  once, so it is never half wash and half glass.

```swift
Button("Start") { start() }
    .buttonStyle(DroppyWashPillButtonStyle(
        height: context.isCompact ? 28 : 34,
        tone: .accent(.orange),
        usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
    ))

Button { reset() } label: { Image(systemName: "arrow.counterclockwise") }
    .buttonStyle(DroppyWashCircleButtonStyle(
        diameter: context.isCompact ? 28 : 34,
        usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
    ))
```

The same disc on a droplet that keeps its old `kit.minAPI`:

```swift
@_weakLinked import DroppyKit

func resetButton(_ context: ShelfWidgetContext, reset: @escaping () -> Void) -> AnyView {
    let button = Button(action: reset) { Image(systemName: "arrow.counterclockwise") }
    // One guard for the whole family: DroppyWashSize arrived in 1.22.0.
    if #_hasSymbol(DroppyWashSize.self) {
        return AnyView(button.buttonStyle(DroppyWashCircleButtonStyle(
            diameter: context.isCompact ? DroppyWashSize.paired : DroppyWashSize.solo,
            usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
        )))
    }
    // A host without the wash: the style the widget drew before.
    return AnyView(button.buttonStyle(DroppyCircleButtonStyle()))
}
```

Three things are not this rule's buttons:

- **Content that is the widget.** A grid of chips that are the things the
  widget controls (a room's lights, the keys of a keyboard) is the widget's
  content and keeps the look of its content.
- **The live activity row.** It is Dynamic Island chrome, and its 24pt
  controls keep ``DroppyKit/DroppyLiveActivityControlStyle``.
- **Settings panes.** Plain `Button(...)` controls inside
  ``DroppyKit/DropletSettingsPane``, ``DroppyKit/DropletSettingsPage``,
  ``DroppyKit/DropletSettingsSection``, ``DroppyKit/DropletSettingsCard``,
  ``DroppyKit/DropletControlRow``, and ``DroppyKit/DropletStackedRow`` inherit
  ``DroppyKit/DropletSettingsButtonStyle`` automatically; use
  `.dropletSettingsButton(prominent: true)` for a primary CTA, `.borderless`
  for an inline action, `role: .destructive` for destructive actions, and
  `Toggle` with `.switch`. Never apply explicit `.buttonStyle(.bordered)` or
  `.buttonStyle(.borderedProminent)` in Settings panes or pages, because they
  override ``DroppyKit/DropletSettingsButtonStyle`` and render flat grey AppKit
  rectangles. A choice is DroppyKit's pop-up row (`settingsUnifiedPickerRow`
  with `settingsUnifiedSegmentLabel(icon:title:isSelected:)` labels), which
  opens Droppy's Liquid menu like every Droppy dropdown, never a SwiftUI
  `Picker` with the menu style or a `Menu`. Do not wrap Settings controls in
  shelf glass styles, capsule fills, custom borders, or hover scaling.

The Liquid Glass styles (``DroppyKit/DroppyCircleButtonStyle``,
``DroppyKit/DroppyQuietButtonStyle``, ``DroppyKit/DroppyAccentButtonStyle`` and
``DroppyKit/DroppyGlassButtonStyle``) stay in the SDK and keep working for every
droplet that already uses them. Use them for a control floating over content
outside a widget, like the shelf's floating close button, not for a new
widget's controls.

### Menus, dropdowns, dialogs and popovers are Droppy's

Every option button, dropdown and context menu in Droppy morphs into one
menu, the Liquid menu, and every popup is Droppy's glass so external droplets
match Droppy's own menus and options everywhere. A droplet gets the same menus
through DroppyKit, never through SwiftUI's or AppKit's own:

| Instead of | Use |
| --- | --- |
| A `Menu` behind a "..." or symbol button | ``DroppyKit/DropletOptionsButton`` (1.30.0) |
| Any other `Menu` | ``DroppyKit/DroppyKitLiquidMenuButton`` (1.28.0) with your label |
| `.contextMenu`, an `NSMenu` on a right-click | `dropletContextMenu(_:attachment:items:)` (1.30.0) |
| `Picker` with the menu style, `NSPopUpButton` | `settingsUnifiedPickerRow` in a settings pane; ``DroppyKit/DropletLiquidMenuPicker`` (1.30.0) anywhere else |
| `.confirmationDialog`, an `NSAlert` asking yes or no | ``DroppyKit/DropletConfirmationDialog/confirm(title:message:confirmTitle:symbol:isDestructive:cancelTitle:)`` (1.30.0) |
| `.popover`, `NSPopover`, a `.sheet` from a widget | `dropletPopover(isPresented:attachment:acceptsKeyboardInput:content:)` (1.30.0) |
| A segmented `Picker` that switches sections | ``DroppyKit/DropletGlassTabBar`` (1.30.0); a `Picker` with `droppyNativeSegmentedPickerStyle(size:tint:)` for words in a settings row |

The rows are ``DroppyKit/DropletLiquidMenuItem``s, and they read the way
Droppy's own do:

- **A symbol on every row**, in front of the title: `systemImage:`, or
  `icon:` (1.30.0) for an app's icon, a swatch or a language's flag. A menu
  of bare words is hard to read at a glance.
- **The chosen option says so with `isSelected`**: Droppy draws its
  checkmark at the row's trailing edge. Never a checkmark symbol as the icon.
- **A row that deletes is `isDestructive`**, in Droppy's one red, and asks
  first with ``DroppyKit/DropletConfirmationDialog`` when it cannot be
  undone.
- **A submenu is `children`**; it slides in inside the same glass.
- Sentence case, a verb for an action ("Rename", "Remove clock"), the
  option's name for a choice.

Droppy draws the rest: the morph out of the button, the keyboard (arrows,
Return, Escape, typing to select), VoiceOver, no scroll indicators, filled
glyphs, and on the shelf a menu that opens away from the notch or the
island. Leave `attachment` at `.automatic` unless the control sits in a
corner of its own surface. In the harness and in previews each of these
falls back to SwiftUI's own menu, context menu, popover and pop-up, so the
widget still works there.

```swift
ShelfWidgetHeader("World clock", systemImage: "globe") {
    DropletOptionsButton("Clock options") {
        [
            DropletLiquidMenuItem(title: "Show seconds", systemImage: "clock.fill", isSelected: showsSeconds) {
                showsSeconds.toggle()
            },
            DropletLiquidMenuItem(title: "Format", systemImage: "textformat", children: [
                DropletLiquidMenuItem(title: "12-hour", systemImage: "sun.max.fill", isSelected: !uses24Hour) { uses24Hour = false },
                DropletLiquidMenuItem(title: "24-hour", systemImage: "moon.fill", isSelected: uses24Hour) { uses24Hour = true },
            ]),
            DropletLiquidMenuItem(title: "Remove clock", systemImage: "trash.fill", beginsGroup: true, isDestructive: true) {
                remove()
            },
        ]
    }
}
```

A droplet that keeps loading on hosts before 1.30.0 keeps its `kit.minAPI`
and its native menus until it moves to 1.30.0; the Droplet Store asks for
these calls from a droplet's first version that declares 1.30.0.

### Spacing and radius

``DroppyKit/DroppySpacing`` is a 4pt grid; ``DroppyKit/DroppyRadius`` is a tiered scale. Pair every
radius with `style: .continuous`, because a circular corner beside Droppy's
continuous ones is visible.

```swift
RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous)
    .padding(DroppySpacing.smd)
```

### No outlines, no outward hover scale, no gradients, sentence case

Droppy's design language is flat solid surfaces separated by fill contrast:

- **No borders or outlines** on shelf controls, tiles, cards, buttons or search
  fields. Use pure flat wash fills only
  (``DroppyKit/AdaptiveColors/notchSurfaceCardFill`` and the
  `DroppyWash*ButtonStyle` family), and NEVER draw `.stroke` or `.strokeBorder`
  at rest or on hover.
- **No outward hover scale (`scaleEffect > 1.0`)** on tiles or controls inside
  a shelf widget or `ScrollView`. Shelf slots and scroll containers clip flush
  to 16pt walls, so scaling outward on hover slices off tile edges. Use a wash
  fill lift on hover and an inward press scale (`<= 1.0`, for example
  `0.96` to `0.97`) only.
- **No gradients**, with one exception the SDK already owns: the Settings
  sidebar's icon tiles.
- **Sentence case everywhere.** Never ALL-CAPS labels, including small ones.
- **No decorative dots** inside chips or tags. Plain tinted text pills.

### Live activity chrome, not cards

A live activity is mini-HUD chrome. ``DroppyKit/DroppyLiveActivityMetrics`` carries the
real numbers: a 37pt row, 13pt glyphs, 12pt labels, 6pt content spacing, and
24pt circular controls. Use them rather than measuring from a screenshot.

### Settings panes use the settings components

A droplet's settings pane is rendered inside Droppy's own Settings window, in
the grouped form every native page is built from. Root it in
``DroppyKit/DropletSettingsPane`` and build it from ``DroppyKit/DropletSettingsCard``
and its rows, and every row is the Form's own row, so it matches every native
page, including after Droppy's styling changes, because those components are
kept in step with the app.

```swift
DropletSettingsPane {
    DropletSettingsCard {
        DropletToggleRow(title: "Show seconds", subtitle: "Ticks every second.", isOn: $showsSeconds)
        DropletControlRow(title: "Clocks") { DropletValuePill(text: "\(count)") }
    }
}
```

### Solo and paired are different layouts

A shelf widget alone gets the wide standalone canvas; sharing the row it gets a
slice. These are different compositions, not one view at two widths. Switch on
`context.isCompact`, never on a width comparison (see <doc:ShelfWidgets>).

### Every notch shape

`context.surface` is `.builtInNotch` on a MacBook with a notch and
`.dynamicIsland` on a display without one, where Droppy draws a floating island
instead. Content that assumes wings either side of a cut-out has nowhere to go
in an island. The MacBook Pro with an OLED display is the third shape: a small
camera pill a few points below the screen's edge instead of a notch
(``DroppyKit/DropletDisplayCutout/cameraIsland`` in
``DroppyKit/DropletNotchGeometry/cutout``, DroppyKit 1.22.0). Droppy is always
the island there, so `context.surface` reads `.dynamicIsland`, but the island
sits on the pill and its compact content is split into wings around it, the
way it is around a notch. The harness draws every surface in all three shapes
and its Overview switches the display a droplet reads.

### The physical notch is cleared for you, except on a strip

On a MacBook the camera housing sits inside every one of these surfaces, and
the host keeps your content out of it. You do not pad for it, and padding for
it anyway doubles the gap. The camera island's pill is cleared the same way:

- **Shelf widget and takeover.** The shelf's row starts the cutout's height
  plus 10 below the screen edge and 48 in from each opened shoulder, then
  the 1.5pt slot inset; your rectangle begins there. The widget context's
  `contentInsets` inside that rectangle clears the rectangle's own rounded
  corner, not the notch: 8 against the solo card's 24pt corner, and 0 for a solo
  island card, which the island shell clips. A solo widget that opted in to
  the wrap is the one that rises beside the camera instead: the host moves
  its rectangle up to 16pt below the shell's top edge, hands it the bands in
  `context.notchWrap`, and still keeps everything under the row clear of
  the housing. On the camera island the row starts 14.5 under the pill's
  floor, which sits 2.5 + the pill's height under the island's top
  (``DroppyKit/DroppyShellMetrics/shelfContentInsets(cameraIslandHeight:)``),
  14.5 + 1.5 in from the island's walls, and a wrapped widget rises to 16pt
  below the island's top, beside the pill.
- **HUD card and expanded live activity.** The card's content is inset by
  the cutout's height at the top and 48 at the sides, 16 all round on an
  island (``DroppyKit/DroppyShellMetrics/expandedHUDContentInsets(usesNotchStyle:notchHeight:)``),
  and 2.5 + the pill's height at the top and 16 elsewhere on the camera island
  (``DroppyKit/DroppyShellMetrics/expandedHUDContentInsets(cameraIslandHeight:)``).
- **Compact live activity.** You hand the host two accessories and it places
  them in the two wings beside the housing, or beside the camera pill on the
  camera island, in a capsule 2 points taller than the pill; nothing you draw can end
  up under it. Never give an accessory a frame of the notch's height: read
  ``DroppyKit/DroppyLiveActivityMetrics/rowHeight(on:)`` (DroppyKit 1.22.0).

The one exception is a free-form **HUD strip**, and since 1.23.0 it need not be
one: hand the host the strip's two halves
(`DropletHUDRequest(id:accessibilityLabel:leading:trailing:)`) and it places them
in the wings itself (see <doc:HUDsAndNotifications>). A free-form strip is
different. The host gives a strip the whole width
of the closed notch plus its wings, with the compact family's 22pt symmetric
padding on a notch, 12 on an island and 9 in the camera island's 31pt pill,
and cannot split one view into two wings: on a MacBook the middle of that
width IS the camera housing, or the camera pill. Lay the strip out with its
content at the two outer edges and nothing in the middle, the way Droppy's own
caps-lock and Wi-Fi strips are, and never centre it.
``DroppyKit/DropletEnvironmentService/notchGeometry`` (`host.environment.notchGeometry`)
carries `closedWidth`, the housing's or the pill's width, `isHardwareNotch`,
true for both, and since 1.22.0 `cutout` and `cutoutTopInset`; the harness
draws the housing's outline, or the pill's, over the strip so a centred strip
shows its mistake. The World Clock example's strip is the pattern: the glyph
at the far left, the time at the far right, which is right on the camera
island unchanged.

### Motion

Use ``DroppyKit/DroppyAnimation``'s presets. Do not invent springs: Droppy's open and
close timings are the app's, and a droplet animating on its own curve inside a
host spring reads as lag.

Every motion around a view you hand the host is Droppy's own, run by the same
code as Droppy's own surfaces: a live activity row and a HUD appear, grow and
close exactly like Droppy's. Never put an entrance transition on those views,
or it plays twice. For content you swap while a surface is up, use
``DroppyKit/DroppyTransition``: the same transitions, the same blur and the same
springs (see <doc:LiveActivities>).

### Icons follow the user's icon style

macOS 26 draws every app icon Default, Clear or Tinted, light or dark, in the
tint the user picked (System Settings, Appearance, Icon and widget style), and
Droppy draws droplet icons the same way. **Your droplet's own icon needs no
change**: a Droppy that embeds DroppyKit 1.21.0 draws it in the user's style,
with the real Liquid Glass, from the compiled icon `droppykit build` has put in
every bundle since 1.6.2. What you control is how it looks in the five styles
that are not Default, through the `dark` and `tinted` specializations in Icon
Composer; see <doc:Icons>.

A view of your own that draws artwork in the same style reads it the way the
host's icons do, a pinned style first and the user's otherwise:

```swift
@Environment(\.droppyIconStyle) private var pinned

var body: some View {
    let style = pinned ?? DroppyIconStyleObserver.shared.style
    // style.variant: .default, .clear or .tinted
    // style.appearance: .light or .dark; style.tint: the tint colour
    ...
}
```

Reading `DroppyIconStyleObserver.shared.style` from a body redraws the view
when the user changes the style. It needs `minAPI` 1.21.0; on macOS 14 and 15
it is always Default, in the interface's light or dark. The harness's Overview
draws your built icon in all six styles.

### Accessibility

Every live activity carries an accessibility title and every HUD an
accessibility label: they are required parameters, not options, because a
surface this small is one a screen reader user cannot fall back on reading.

## See Also

- ``DroppyKit/AdaptiveColors``
- ``DroppyKit/DroppySpacing``
- ``DroppyKit/DroppyWashCircleButtonStyle``
- ``DroppyKit/DroppyWashPillButtonStyle``
- ``DroppyKit/DroppyWashChoiceButtonStyle``
- ``DroppyKit/DroppyWashTone``
- ``DroppyKit/DroppyWashSize``
- ``DroppyKit/DroppyShelfSearchField``
- ``DroppyKit/ShelfWidgetNotchWrapTraits``
- ``DroppyKit/ShelfWidgetNotchWrap``
- ``DroppyKit/ShelfWidgetNotchWrapRow``
- ``DroppyKit/DropletNotchGeometry``
- ``DroppyKit/DroppyShellMetrics``
- ``DroppyKit/DroppyIconStyle``
- ``DroppyKit/DroppyLiveActivityMetrics``
- <doc:ShelfWidgets>
- <doc:Icons>
- <doc:SettingsPanes>
- <doc:GoodCitizen>
