import DroppyKit
import AppKit

/// Where the launcher rests on screen.
///
/// By default the whole launcher panel is centred in the usable part of the
/// screen (its visible frame: below the menu bar, clear of the Dock). The
/// full panel is what gets centred, not the bar: the surface hangs from its
/// top edge and grows downward, so the compact bar sits where the panel's top
/// will be and never moves once results arrive.
///
/// It opens on the screen with the pointer, or on the main display (the one
/// with the menu bar), as Settings, Thunderstorm, General says.
///
/// Dragging the search bar puts the launcher anywhere else, and that spot is
/// remembered for that display, as a share of its visible frame, so it lands
/// in the same place at another resolution. A display without a spot of its
/// own (or one that is not connected) uses the centre. Recenter clears the
/// display's spot. While dragging, the bar snaps to the horizontal centre and
/// to the default height, with a guide line and a tick.
enum ThunderstormPlacement {
    /// Spots by display, keyed by the display's UUID.
    static let perDisplayKey = "thunderstormPlacementByDisplay"
    /// The single spot of earlier versions. Read once, as the main display's.
    static let customKey = "thunderstormCustomPlacement"

    /// Room kept between the panel's bottom and the visible frame's.
    static let screenEdgeMargin: CGFloat = 8

    /// How close to a guide the bar has to come to snap onto it.
    static let snapDistance: CGFloat = 10

    /// The surface's horizontal centre and top edge, in screen points.
    struct Anchor: Equatable {
        var midX: CGFloat
        var top: CGFloat
    }

    // MARK: Which screen

    /// The screen the launcher opens on.
    @MainActor
    static func targetScreen() -> NSScreen? {
        switch ThunderstormPaletteSettings.openOn {
        case .mainDisplay:
            // The first screen is the one with the menu bar.
            return NSScreen.screens.first ?? NSScreen.main
        case .pointerScreen:
            let mouseLocation = NSEvent.mouseLocation
            return NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens.first
        }
    }

    /// True once the launcher has been dragged away from the centre of the
    /// screen it opens on.
    @MainActor
    static var isCustom: Bool {
        guard let screen = targetScreen() else { return false }
        return storedFractions(for: screen) != nil
    }

    // MARK: Anchors

    /// Where the surface rests on `screen`.
    @MainActor
    static func anchor(on screen: NSScreen) -> Anchor {
        let visibleFrame = screen.visibleFrame
        guard let fractions = storedFractions(for: screen) else {
            return centred(in: visibleFrame)
        }
        return clamped(
            Anchor(
                midX: visibleFrame.minX + fractions.midX * visibleFrame.width,
                top: visibleFrame.maxY - fractions.top * visibleFrame.height
            ),
            in: visibleFrame
        )
    }

    /// The launcher panel centred in the visible frame.
    static func centred(in visibleFrame: NSRect) -> Anchor {
        clamped(
            Anchor(
                midX: visibleFrame.midX,
                top: visibleFrame.midY + ThunderstormLayout.expandedHeight / 2
            ),
            in: visibleFrame
        )
    }

    /// Keeps the whole launcher panel on the visible frame: the bar never
    /// goes under the menu bar or off a side, and there is always room below
    /// it for the panel to open.
    static func clamped(_ anchor: Anchor, in visibleFrame: NSRect) -> Anchor {
        let halfWidth = ThunderstormLayout.width / 2
        let leftmost = visibleFrame.minX + halfWidth
        let rightmost = visibleFrame.maxX - halfWidth
        let midX = leftmost <= rightmost
            ? min(max(anchor.midX, leftmost), rightmost)
            : visibleFrame.midX

        let lowest = visibleFrame.minY + ThunderstormLayout.expandedHeight + screenEdgeMargin
        let top = lowest <= visibleFrame.maxY
            ? min(max(anchor.top, lowest), visibleFrame.maxY)
            : visibleFrame.maxY
        return Anchor(midX: midX, top: top)
    }

    // MARK: Snapping while dragging

    struct Snap: Equatable {
        var anchor: Anchor
        /// On the vertical guide through the centre.
        var centredHorizontally: Bool
        /// On the horizontal guide at the default height.
        var atDefaultHeight: Bool
    }

    /// Pulls a dragged anchor onto the guides it comes near.
    static func snap(_ anchor: Anchor, in visibleFrame: NSRect) -> Snap {
        let centre = centred(in: visibleFrame)
        var snapped = anchor
        let onCentre = abs(anchor.midX - centre.midX) <= snapDistance
        let onHeight = abs(anchor.top - centre.top) <= snapDistance
        if onCentre { snapped.midX = centre.midX }
        if onHeight { snapped.top = centre.top }
        return Snap(anchor: snapped, centredHorizontally: onCentre, atDefaultHeight: onHeight)
    }

    // MARK: Keeping a spot

    /// Takes the spot the launcher was dropped at on `screen`: pulled back
    /// inside its visible frame, and kept, unless it landed on the centre,
    /// which clears the spot. Returns where the launcher should settle.
    @MainActor
    static func settle(droppedAt dropped: Anchor, on screen: NSScreen) -> Anchor {
        let visibleFrame = screen.visibleFrame
        let anchor = clamped(dropped, in: visibleFrame)
        let centre = centred(in: visibleFrame)
        if abs(anchor.midX - centre.midX) < 0.5, abs(anchor.top - centre.top) < 0.5 {
            reset(on: screen)
            return centre
        }
        guard visibleFrame.width > 0, visibleFrame.height > 0, let key = displayKey(of: screen) else { return anchor }
        var stored = storedSpots()
        stored[key] = [
            "midX": Double((anchor.midX - visibleFrame.minX) / visibleFrame.width),
            "top": Double((visibleFrame.maxY - anchor.top) / visibleFrame.height),
        ]
        UserDefaults.standard.set(stored, forKey: perDisplayKey)
        return anchor
    }

    /// Back to the centre on `screen`.
    @MainActor
    static func reset(on screen: NSScreen) {
        guard let key = displayKey(of: screen) else { return }
        var stored = storedSpots()
        guard stored.removeValue(forKey: key) != nil else { return }
        UserDefaults.standard.set(stored, forKey: perDisplayKey)
    }

    // MARK: Storage

    @MainActor
    private static func storedSpots() -> [String: [String: Double]] {
        migrateLegacySpotIfNeeded()
        return UserDefaults.standard.dictionary(forKey: perDisplayKey) as? [String: [String: Double]] ?? [:]
    }

    @MainActor
    private static func storedFractions(for screen: NSScreen) -> (midX: CGFloat, top: CGFloat)? {
        guard let key = displayKey(of: screen),
              let stored = storedSpots()[key],
              let midX = stored["midX"],
              let top = stored["top"],
              (0...1).contains(midX),
              (0...1).contains(top) else {
            return nil
        }
        return (CGFloat(midX), CGFloat(top))
    }

    /// The one spot earlier versions kept becomes the main display's.
    @MainActor
    private static func migrateLegacySpotIfNeeded() {
        let defaults = UserDefaults.standard
        guard let legacy = defaults.dictionary(forKey: customKey) else { return }
        defaults.removeObject(forKey: customKey)
        guard defaults.dictionary(forKey: perDisplayKey) == nil,
              let main = NSScreen.screens.first,
              let key = displayKey(of: main),
              let midX = legacy["midX"] as? Double,
              let top = legacy["top"] as? Double else { return }
        defaults.set([key: ["midX": midX, "top": top]], forKey: perDisplayKey)
    }

    /// A display's lasting identity: its UUID, which survives reconnecting
    /// and rearranging, where the display number does not.
    @MainActor
    private static func displayKey(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let displayID = CGDirectDisplayID(number.uint32Value)
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }
}
