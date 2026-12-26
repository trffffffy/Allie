import DroppyKit
//
//  ThunderstormWindowCommands.swift
//  Droppy
//
//  Window management in the launcher: halves, quarters, thirds, two
//  thirds, three quarters, maximize and its kin, make larger and smaller,
//  nudges, Restore, display moves, full screen and (when switched on)
//  Spaces. Every command is an entry with a stable id, so it takes an
//  alias, a hotkey, a favourite and a deeplink like any other.
//
//  One engine, two front ends. The Window Snap droplet and these commands
//  move windows through the same engine (`WindowSnapEngine` and the
//  `engine…` methods of `WindowSnapManager`), so Restore undoes either one
//  and both ease with Window Snap's animation. The commands only need
//  Accessibility, asked the first time one runs, and are here whether or
//  not the droplet is on. The ids are Window Snap's own
//  (`windowSnap.leftHalf`), so a favourite, hotkey or alias set on one of
//  its commands before carries over, and a command is never listed twice.
//
//  On repeat (the same command again on the same window, still where the
//  last one put it): nothing, cycle sizes (a half to two thirds to a
//  third; a quarter turns to the next corner; a third to the next third),
//  or move to the next display. A gap of 0 to 64 points goes between
//  windows: a full gap at the screen's edge, half a gap against a
//  neighbour. A window in full screen leaves it first; a minimized window
//  or a sheet is never the target; Stage Manager's strip stays clear.
//

import AppKit
import ApplicationServices
import Foundation

// MARK: - Settings

enum ThunderstormWindowSettings {
    static let repeatKey = "thunderstormWindowRepeat"
    static let gapKey = "thunderstormWindowGap"
    static let spacesKey = "thunderstormWindowSpaces"

    enum RepeatBehaviour: String, CaseIterable, Identifiable, Sendable {
        case nothing
        case cycleSizes
        case moveDisplays

        var id: String { rawValue }

        var title: String {
            switch self {
            case .nothing: return String(localized: "Nothing")
            case .cycleSizes: return String(localized: "Cycle sizes")
            case .moveDisplays: return String(localized: "Move to next display")
            }
        }
    }

    static var repeatBehaviour: RepeatBehaviour {
        RepeatBehaviour(rawValue: UserDefaults.standard.string(forKey: repeatKey) ?? "") ?? .cycleSizes
    }

    /// The gap between windows, in points.
    static var gap: CGFloat {
        CGFloat(min(max(UserDefaults.standard.double(forKey: gapKey), 0), 64))
    }

    /// Whether the Spaces commands are listed. Off until switched on.
    static var spacesEnabled: Bool {
        UserDefaults.standard.bool(forKey: spacesKey)
    }
}

// MARK: - The commands

enum ThunderstormWindowCommand: String, CaseIterable, Sendable {
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    /// The first third: the left one on a landscape display, the top one
    /// on a portrait display. Kept under Window Snap's id.
    case leftThird
    case centerThird
    /// The last third.
    case rightThird
    case leftTwoThirds
    case centerTwoThirds
    case rightTwoThirds
    case firstThreeQuarters
    case lastThreeQuarters
    case maximize
    case almostMaximize
    case reasonableSize
    case center
    case maximizeHeight
    case maximizeWidth
    case makeLarger
    case makeSmaller
    case nudgeLeft
    case nudgeRight
    case nudgeUp
    case nudgeDown
    case restore
    case nextDisplay
    case previousDisplay
    case moveToLeftDisplay
    case moveToRightDisplay
    case moveToDisplay1
    case moveToDisplay2
    case moveToDisplay3
    case leftHalfDisplay2
    case rightHalfDisplay2
    case maximizeDisplay2
    case toggleFullScreen
    case previousSpace
    case nextSpace

    static let idPrefix = "windowSnap."

    var commandID: String { Self.idPrefix + rawValue }

    init?(commandID: String) {
        guard commandID.hasPrefix(Self.idPrefix) else { return nil }
        self.init(rawValue: String(commandID.dropFirst(Self.idPrefix.count)))
    }

    /// Window Snap's own action for this command, when it has one: its
    /// shortcut shows on the row while the droplet is on.
    var snapAction: SnapAction? { SnapAction(rawValue: rawValue) }

    enum DisplayMove: Sendable {
        case next
        case previous
        case left
        case right
        /// By its place in macOS's list: 0 is the main display.
        case index(Int)
    }

    enum Behaviour: Sendable {
        /// A region of the display the window is on.
        case region
        /// A region of a given display, by its place in macOS's list.
        case regionOnDisplay(Int)
        case reasonableSize
        case center
        case maximizeHeight
        case maximizeWidth
        case resize(grow: Bool)
        /// A nudge, in twentieths of the usable area.
        case nudge(dx: CGFloat, dy: CGFloat)
        case restore
        case display(DisplayMove)
        case fullScreen
        case space(forward: Bool)
    }

    var behaviour: Behaviour {
        switch self {
        case .reasonableSize: return .reasonableSize
        case .center: return .center
        case .maximizeHeight: return .maximizeHeight
        case .maximizeWidth: return .maximizeWidth
        case .makeLarger: return .resize(grow: true)
        case .makeSmaller: return .resize(grow: false)
        case .nudgeLeft: return .nudge(dx: -1, dy: 0)
        case .nudgeRight: return .nudge(dx: 1, dy: 0)
        case .nudgeUp: return .nudge(dx: 0, dy: -1)
        case .nudgeDown: return .nudge(dx: 0, dy: 1)
        case .restore: return .restore
        case .nextDisplay: return .display(.next)
        case .previousDisplay: return .display(.previous)
        case .moveToLeftDisplay: return .display(.left)
        case .moveToRightDisplay: return .display(.right)
        case .moveToDisplay1: return .display(.index(0))
        case .moveToDisplay2: return .display(.index(1))
        case .moveToDisplay3: return .display(.index(2))
        case .leftHalfDisplay2, .rightHalfDisplay2, .maximizeDisplay2: return .regionOnDisplay(1)
        case .toggleFullScreen: return .fullScreen
        case .previousSpace: return .space(forward: false)
        case .nextSpace: return .space(forward: true)
        default: return .region
        }
    }

    /// The region, as a share of the usable area. Thirds, two thirds and
    /// three quarters run along the display's long side.
    func unitRect(isPortrait: Bool) -> ThunderstormUnitRect? {
        func along(_ start: Double, _ length: Double) -> ThunderstormUnitRect {
            isPortrait
                ? ThunderstormUnitRect(x: 0, y: start, width: 1, height: length)
                : ThunderstormUnitRect(x: start, y: 0, width: length, height: 1)
        }
        switch self {
        case .leftHalf, .leftHalfDisplay2: return ThunderstormUnitRect(x: 0, y: 0, width: 0.5, height: 1)
        case .rightHalf, .rightHalfDisplay2: return ThunderstormUnitRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .topHalf: return ThunderstormUnitRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottomHalf: return ThunderstormUnitRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .topLeft: return ThunderstormUnitRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: return ThunderstormUnitRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: return ThunderstormUnitRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: return ThunderstormUnitRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .leftThird: return along(0, 1.0 / 3)
        case .centerThird: return along(1.0 / 3, 1.0 / 3)
        case .rightThird: return along(2.0 / 3, 1.0 / 3)
        case .leftTwoThirds: return along(0, 2.0 / 3)
        case .centerTwoThirds: return along(1.0 / 6, 2.0 / 3)
        case .rightTwoThirds: return along(1.0 / 3, 2.0 / 3)
        case .firstThreeQuarters: return along(0, 0.75)
        case .lastThreeQuarters: return along(0.25, 0.75)
        case .maximize, .maximizeDisplay2: return .full
        case .almostMaximize: return ThunderstormUnitRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        default: return nil
        }
    }

    /// The commands a repeat steps through, starting with this one.
    var cycle: [ThunderstormWindowCommand] {
        switch self {
        case .leftHalf: return [.leftHalf, .leftTwoThirds, .leftThird]
        case .rightHalf: return [.rightHalf, .rightTwoThirds, .rightThird]
        case .topLeft: return [.topLeft, .topRight, .bottomRight, .bottomLeft]
        case .topRight: return [.topRight, .bottomRight, .bottomLeft, .topLeft]
        case .bottomRight: return [.bottomRight, .bottomLeft, .topLeft, .topRight]
        case .bottomLeft: return [.bottomLeft, .topLeft, .topRight, .bottomRight]
        case .leftThird: return [.leftThird, .centerThird, .rightThird]
        case .centerThird: return [.centerThird, .rightThird, .leftThird]
        case .rightThird: return [.rightThird, .leftThird, .centerThird]
        case .leftTwoThirds: return [.leftTwoThirds, .centerTwoThirds, .rightTwoThirds]
        case .centerTwoThirds: return [.centerTwoThirds, .rightTwoThirds, .leftTwoThirds]
        case .rightTwoThirds: return [.rightTwoThirds, .leftTwoThirds, .centerTwoThirds]
        case .firstThreeQuarters: return [.firstThreeQuarters, .lastThreeQuarters]
        case .lastThreeQuarters: return [.lastThreeQuarters, .firstThreeQuarters]
        default: return [self]
        }
    }

    /// The vertical halves cycle by height: half, two thirds, a third.
    func cycleRect(step: Int, isPortrait: Bool) -> ThunderstormUnitRect? {
        switch self {
        case .topHalf:
            let heights = [0.5, 2.0 / 3, 1.0 / 3]
            return ThunderstormUnitRect(x: 0, y: 0, width: 1, height: heights[step % 3])
        case .bottomHalf:
            let heights = [0.5, 2.0 / 3, 1.0 / 3]
            let height = heights[step % 3]
            return ThunderstormUnitRect(x: 0, y: 1 - height, width: 1, height: height)
        default:
            let steps = cycle
            return steps[step % steps.count].unitRect(isPortrait: isPortrait)
        }
    }

    var cycleLength: Int {
        switch self {
        case .topHalf, .bottomHalf: return 3
        default: return cycle.count
        }
    }

    /// Whether the command is offered with this many displays.
    func isAvailable(displayCount: Int, spacesEnabled: Bool) -> Bool {
        switch self {
        case .nextDisplay, .previousDisplay, .moveToLeftDisplay, .moveToRightDisplay,
             .moveToDisplay1, .moveToDisplay2, .leftHalfDisplay2, .rightHalfDisplay2, .maximizeDisplay2:
            return displayCount > 1
        case .moveToDisplay3:
            return displayCount > 2
        case .previousSpace, .nextSpace:
            return spacesEnabled
        default:
            return true
        }
    }

    // MARK: Words

    var title: String {
        switch self {
        case .leftHalf: return String(localized: "Left Half")
        case .rightHalf: return String(localized: "Right Half")
        case .topHalf: return String(localized: "Top Half")
        case .bottomHalf: return String(localized: "Bottom Half")
        case .topLeft: return String(localized: "Top Left")
        case .topRight: return String(localized: "Top Right")
        case .bottomLeft: return String(localized: "Bottom Left")
        case .bottomRight: return String(localized: "Bottom Right")
        case .leftThird: return String(localized: "First Third")
        case .centerThird: return String(localized: "Center Third")
        case .rightThird: return String(localized: "Last Third")
        case .leftTwoThirds: return String(localized: "First Two Thirds")
        case .centerTwoThirds: return String(localized: "Center Two Thirds")
        case .rightTwoThirds: return String(localized: "Last Two Thirds")
        case .firstThreeQuarters: return String(localized: "First Three Quarters")
        case .lastThreeQuarters: return String(localized: "Last Three Quarters")
        case .maximize: return String(localized: "Maximize")
        case .almostMaximize: return String(localized: "Almost Maximize")
        case .reasonableSize: return String(localized: "Reasonable Size")
        case .center: return String(localized: "Center")
        case .maximizeHeight: return String(localized: "Maximize Height")
        case .maximizeWidth: return String(localized: "Maximize Width")
        case .makeLarger: return String(localized: "Make Larger")
        case .makeSmaller: return String(localized: "Make Smaller")
        case .nudgeLeft: return String(localized: "Nudge Left")
        case .nudgeRight: return String(localized: "Nudge Right")
        case .nudgeUp: return String(localized: "Nudge Up")
        case .nudgeDown: return String(localized: "Nudge Down")
        case .restore: return String(localized: "Restore")
        case .nextDisplay: return String(localized: "Next Display")
        case .previousDisplay: return String(localized: "Previous Display")
        case .moveToLeftDisplay: return String(localized: "Move to \(String(localized: "Left Display"))")
        case .moveToRightDisplay: return String(localized: "Move to \(String(localized: "Right Display"))")
        case .moveToDisplay1: return String(localized: "Move to \(String(localized: "Display 1"))")
        case .moveToDisplay2: return String(localized: "Move to \(String(localized: "Display 2"))")
        case .moveToDisplay3: return String(localized: "Move to \(String(localized: "Display 3"))")
        case .leftHalfDisplay2: return String(localized: "Left ½ Display 2")
        case .rightHalfDisplay2: return String(localized: "Right ½ Display 2")
        case .maximizeDisplay2: return String(localized: "Max Display 2")
        case .toggleFullScreen: return String(localized: "Toggle Full Screen")
        case .previousSpace: return String(localized: "Previous Space")
        case .nextSpace: return String(localized: "Next Space")
        }
    }

    var detail: String {
        switch self {
        case .reasonableSize: return String(localized: "Give the frontmost window a comfortable size in the middle")
        case .center: return String(localized: "Move the frontmost window to the middle, keeping its size")
        case .maximizeHeight: return String(localized: "Stretch the frontmost window from top to bottom")
        case .maximizeWidth: return String(localized: "Stretch the frontmost window from side to side")
        case .makeLarger: return String(localized: "Grow the frontmost window a little")
        case .makeSmaller: return String(localized: "Shrink the frontmost window a little")
        case .nudgeLeft, .nudgeRight, .nudgeUp, .nudgeDown:
            return String(localized: "Move the frontmost window a little")
        case .restore: return String(localized: "Put the frontmost window back where it was")
        case .nextDisplay, .previousDisplay, .moveToLeftDisplay, .moveToRightDisplay,
             .moveToDisplay1, .moveToDisplay2, .moveToDisplay3:
            return String(localized: "Move the frontmost window to another display")
        case .toggleFullScreen: return String(localized: "Enter or leave full screen")
        case .previousSpace, .nextSpace: return String(localized: "Switch Spaces with your Mission Control shortcut")
        default: return String(localized: "Move the frontmost window to \(title)")
        }
    }

    var symbolName: String {
        switch self {
        case .leftHalf, .leftHalfDisplay2: return "rectangle.lefthalf.filled"
        case .rightHalf, .rightHalfDisplay2: return "rectangle.righthalf.filled"
        case .topHalf: return "rectangle.tophalf.filled"
        case .bottomHalf: return "rectangle.bottomhalf.filled"
        case .topLeft: return "rectangle.inset.topleft.filled"
        case .topRight: return "rectangle.inset.topright.filled"
        case .bottomLeft: return "rectangle.inset.bottomleft.filled"
        case .bottomRight: return "rectangle.inset.bottomright.filled"
        case .leftThird, .centerThird, .rightThird: return "rectangle.split.3x1"
        case .leftTwoThirds, .centerTwoThirds, .rightTwoThirds, .firstThreeQuarters, .lastThreeQuarters:
            return "rectangle.leadinghalf.inset.filled"
        case .maximize, .almostMaximize, .maximizeDisplay2: return "arrow.up.backward.and.arrow.down.forward"
        case .reasonableSize, .center: return "rectangle.center.inset.filled"
        case .maximizeHeight: return "arrow.up.and.down"
        case .maximizeWidth: return "arrow.left.and.right"
        case .makeLarger: return "plus.rectangle"
        case .makeSmaller: return "minus.rectangle"
        case .nudgeLeft: return "arrow.left"
        case .nudgeRight: return "arrow.right"
        case .nudgeUp: return "arrow.up"
        case .nudgeDown: return "arrow.down"
        case .restore: return "arrow.uturn.backward"
        case .nextDisplay, .moveToRightDisplay: return "arrow.right.to.line"
        case .previousDisplay, .moveToLeftDisplay: return "arrow.left.to.line"
        case .moveToDisplay1: return "1.circle"
        case .moveToDisplay2: return "2.circle"
        case .moveToDisplay3: return "3.circle"
        case .toggleFullScreen: return "arrow.up.left.and.arrow.down.right"
        case .previousSpace: return "chevron.left.2"
        case .nextSpace: return "chevron.right.2"
        }
    }

    /// Other names to find the command by, in English and the app's
    /// language where the catalog already has them.
    var keywords: [String] {
        var words = Self.aliases(["window", "window management", "window snap"])
        switch self {
        case .leftHalf: words += Self.aliases(["left half"]) + ["left", "left side"]
        case .rightHalf: words += Self.aliases(["right half"]) + ["right", "right side"]
        case .topHalf: words += Self.aliases(["upper half"]) + ["top"]
        case .bottomHalf: words += Self.aliases(["lower half"]) + ["bottom"]
        case .topLeft, .topRight, .bottomLeft, .bottomRight: words += ["quarter", "corner"]
        case .leftThird: words += Self.aliases(["thirds"]) + ["left third", "top third", "first third"]
        case .centerThird: words += Self.aliases(["thirds", "center"]) + ["middle third"]
        case .rightThird: words += Self.aliases(["thirds"]) + ["right third", "bottom third", "last third"]
        case .leftTwoThirds: words += Self.aliases(["two thirds"]) + ["left two thirds", "left 2/3"]
        case .centerTwoThirds: words += Self.aliases(["two thirds", "center"]) + ["center 2/3"]
        case .rightTwoThirds: words += Self.aliases(["two thirds"]) + ["right two thirds", "right 2/3"]
        case .firstThreeQuarters, .lastThreeQuarters: words += ["three quarters", "3/4"]
        case .maximize: words += Self.aliases(["maximize", "maximize window"]) + ["fill", "zoom"]
        case .almostMaximize: words += Self.aliases(["maximize"]) + ["almost full"]
        case .reasonableSize: words += ["reasonable", "comfortable size", "medium"]
        case .center: words += Self.aliases(["center"]) + ["centre", "middle"]
        case .maximizeHeight: words += ["full height", "stretch"]
        case .maximizeWidth: words += ["full width", "stretch"]
        case .makeLarger: words += Self.aliases(["resize windows"]) + ["bigger", "grow", "larger"]
        case .makeSmaller: words += Self.aliases(["resize windows", "smaller"]) + ["shrink"]
        case .nudgeLeft, .nudgeRight, .nudgeUp, .nudgeDown: words += Self.aliases(["move windows"]) + ["nudge", "move"]
        case .restore: words += Self.aliases(["restore window"]) + ["undo", "original size"]
        case .nextDisplay, .moveToRightDisplay: words += Self.aliases(["next display", "move to right display"]) + ["monitor", "screen"]
        case .previousDisplay, .moveToLeftDisplay: words += Self.aliases(["previous display", "move to left display"]) + ["monitor", "screen"]
        case .moveToDisplay1: words += Self.aliases(["display 1"])
        case .moveToDisplay2: words += Self.aliases(["display 2"])
        case .moveToDisplay3: words += Self.aliases(["display 3"])
        case .leftHalfDisplay2: words += Self.aliases(["left half display 2"])
        case .rightHalfDisplay2: words += Self.aliases(["right half display 2"])
        case .maximizeDisplay2: words += Self.aliases(["maximize display 2", "max display 2"])
        case .toggleFullScreen: words += Self.aliases(["full screen"]) + ["fullscreen"]
        case .previousSpace, .nextSpace: words += Self.aliases(["spaces", "space"]) + ["desktop", "mission control"]
        }
        var seen = Set<String>()
        return words.filter { word in
            let normalized = ThunderstormStringUtilities.normalized(word)
            return !normalized.isEmpty && seen.insert(normalized).inserted
        }
    }

    private static func aliases(_ resources: [LocalizedStringResource]) -> [String] {
        resources.map { String(localized: $0) } + resources.map(\.key)
    }
}

// MARK: - Running

@MainActor
enum ThunderstormWindowCommands {
    /// The last command run, for repeats.
    private struct LastRun {
        let command: ThunderstormWindowCommand
        let window: WindowSnapWindow
        let frame: CGRect
        let step: Int
        let displayID: String
    }

    /// The make larger and smaller steps on one window, so each undoes the
    /// other exactly, even where an edge stopped one of them.
    private struct ResizeHistory {
        let window: WindowSnapWindow
        var steps: [(grew: Bool, before: CGRect)]
        var result: CGRect
    }

    private static var lastRun: LastRun?
    private static var resizeHistory: ResizeHistory?

    // MARK: Catalog

    /// The commands for the command catalog, in the launcher's order.
    static func descriptors() -> [ThunderstormCommandDescriptor] {
        let displayCount = NSScreen.screens.count
        let spacesEnabled = ThunderstormWindowSettings.spacesEnabled
        let snapIsOn = !ExtensionType.windowSnap.isRemoved
        var descriptors: [ThunderstormCommandDescriptor] = []
        for (index, command) in ThunderstormWindowCommand.allCases.enumerated()
        where command.isAvailable(displayCount: displayCount, spacesEnabled: spacesEnabled) {
            descriptors.append(ThunderstormCommandDescriptor(
                id: command.commandID,
                title: command.title,
                subtitle: subtitle(for: command, snapIsOn: snapIsOn),
                detail: command.detail,
                symbolName: command.symbolName,
                keywords: command.keywords,
                rankingBias: 30 - Double(index) * 0.5
            ))
        }
        return descriptors
    }

    private static func subtitle(for command: ThunderstormWindowCommand, snapIsOn: Bool) -> String {
        if snapIsOn, let action = command.snapAction,
           let shortcut = WindowSnapManager.shared.shortcut(for: action) {
            let productTitle = "Window Snap"
            return String(localized: "\(productTitle) • \(shortcut.description)")
        }
        return String(localized: "Window management")
    }

    static func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        guard let command = ThunderstormWindowCommand(commandID: commandID) else { return nil }
        return { ThunderstormWindowCommands.run(command) }
    }

    // MARK: Running

    static func run(_ command: ThunderstormWindowCommand) {
        if case .space(let forward) = command.behaviour {
            ThunderstormSpaces.switchSpace(forward: forward)
            return
        }
        guard ThunderstormWindowAccess.isGranted() else { return }
        guard let pid = WindowSnapManager.shared.engineTargetPID,
              pid != ProcessInfo.processInfo.processIdentifier else {
            ThunderstormStatus.neutral(String(localized: "No window to move"))
            return
        }
        Task { @MainActor in
            await perform(command, pid: pid)
        }
    }

    private static func perform(_ command: ThunderstormWindowCommand, pid: pid_t) async {
        guard let window = await ThunderstormWindowWork.run({ WindowSnapEngine.focusedWindow(of: pid) }) else {
            ThunderstormStatus.neutral(String(localized: "No window to move"))
            return
        }

        if case .fullScreen = command.behaviour {
            await ThunderstormWindowWork.run {
                WindowSnapEngine.setFullScreen(window, !WindowSnapEngine.isFullScreen(window.element))
            }
            return
        }

        // A command pressed again while the last move still eases (0.12 to
        // 0.2 s) would read a frame partway there: the repeat would not be
        // seen and Make Larger would grow from the in-between frame. While
        // Window Snap is animating this window, its destination is the
        // window's frame. Asked before and after the read, because the move
        // can land while the read is off the main thread.
        let snap = WindowSnapManager.shared
        let animatingTo = snap.engineAnimationTarget(for: window)
        guard let liveFrame = await frameLeavingFullScreen(window) else {
            ThunderstormStatus.neutral(String(localized: "No window to move"))
            return
        }
        let frame = snap.engineAnimationTarget(for: window) ?? animatingTo ?? liveFrame
        let displays = ThunderstormDisplays.current()
        guard let display = ThunderstormWindowGeometry.display(containing: frame, in: displays) else { return }

        if case .restore = command.behaviour {
            restore(window, displays: displays)
            return
        }

        guard let plan = target(for: command, window: window, frame: frame, display: display, displays: displays) else {
            return
        }
        WindowSnapManager.shared.engineMove(window, to: plan.frame)
        lastRun = LastRun(command: command, window: window, frame: plan.frame, step: plan.step, displayID: plan.displayID)
    }

    /// The window's frame, once it has left full screen if it was there.
    private static func frameLeavingFullScreen(_ window: WindowSnapWindow) async -> CGRect? {
        let isFullScreen = await ThunderstormWindowWork.run { WindowSnapEngine.isFullScreen(window.element) }
        if isFullScreen {
            await ThunderstormWindowWork.run { WindowSnapEngine.setFullScreen(window, false) }
            for _ in 0..<30 {
                try? await Task.sleep(for: .milliseconds(100))
                let still = await ThunderstormWindowWork.run { WindowSnapEngine.isFullScreen(window.element) }
                if !still { break }
            }
            // The Space slides away after the attribute flips.
            try? await Task.sleep(for: .milliseconds(700))
        }
        return await ThunderstormWindowWork.run { WindowSnapEngine.frame(of: window.element) }
    }

    private static func restore(_ window: WindowSnapWindow, displays: [ThunderstormDisplay]) {
        let manager = WindowSnapManager.shared
        guard let saved = manager.engineSavedFrame(for: window),
              displays.contains(where: { $0.frame.intersects(saved) }) else {
            ThunderstormStatus.neutral(String(localized: "Nothing to restore"))
            return
        }
        manager.engineRestore(window, to: saved)
        lastRun = nil
        resizeHistory = nil
    }

    private struct Plan {
        let frame: CGRect
        let step: Int
        let displayID: String
    }

    private static func target(
        for command: ThunderstormWindowCommand,
        window: WindowSnapWindow,
        frame: CGRect,
        display: ThunderstormDisplay,
        displays: [ThunderstormDisplay]
    ) -> Plan? {
        let gap = ThunderstormWindowSettings.gap
        // A repeat: the same command on the same window, still where the
        // last one put it.
        let previous = lastRun.flatMap { last in
            last.command == command && last.window == window && ThunderstormWindowGeometry.isSame(last.frame, frame) ? last : nil
        }

        switch command.behaviour {
        case .region:
            var step = 0
            var targetDisplay = display
            if let previous {
                switch ThunderstormWindowSettings.repeatBehaviour {
                case .nothing:
                    break
                case .cycleSizes:
                    step = (previous.step + 1) % max(command.cycleLength, 1)
                case .moveDisplays:
                    targetDisplay = neighbour(of: displays.first { $0.id == previous.displayID } ?? display, in: displays, forward: true)
                }
            }
            guard let unit = command.cycleRect(step: step, isPortrait: targetDisplay.isPortrait) else { return nil }
            let area = targetDisplay.visibleFrame
            var rect = unit.rect(in: area)
            if command != .almostMaximize {
                rect = ThunderstormWindowGeometry.applyingGap(rect, in: area, gap: gap)
            }
            return Plan(frame: rect, step: step, displayID: targetDisplay.id)

        case .regionOnDisplay(let index):
            let ordered = NSScreen.screens.compactMap { ThunderstormDisplays.identifier(of: $0) }
            guard ordered.indices.contains(index),
                  let targetDisplay = displays.first(where: { $0.id == ordered[index] }),
                  let unit = command.unitRect(isPortrait: targetDisplay.isPortrait) else {
                ThunderstormStatus.neutral(String(localized: "Needs more than one display"))
                return nil
            }
            let area = targetDisplay.visibleFrame
            let rect = ThunderstormWindowGeometry.applyingGap(unit.rect(in: area), in: area, gap: gap)
            return Plan(frame: rect, step: 0, displayID: targetDisplay.id)

        case .reasonableSize:
            let area = display.visibleFrame
            let width = min(max(area.width * 0.6, min(900, area.width)), 1600, area.width)
            let height = min(max(area.height * 0.6, min(620, area.height)), 1100, area.height)
            let rect = CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height).integral
            return Plan(frame: rect, step: 0, displayID: display.id)

        case .center:
            let area = display.visibleFrame
            let width = min(frame.width, area.width)
            let height = min(frame.height, area.height)
            let rect = CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height).integral
            return Plan(frame: rect, step: 0, displayID: display.id)

        case .maximizeHeight:
            let area = display.visibleFrame.insetBy(dx: 0, dy: gap)
            let rect = CGRect(x: frame.minX, y: area.minY, width: frame.width, height: area.height)
            return Plan(frame: rect, step: 0, displayID: display.id)

        case .maximizeWidth:
            let area = display.visibleFrame.insetBy(dx: gap, dy: 0)
            let rect = CGRect(x: area.minX, y: frame.minY, width: area.width, height: frame.height)
            return Plan(frame: rect, step: 0, displayID: display.id)

        case .resize(let grow):
            return resized(window, frame: frame, grow: grow, display: display)

        case .nudge(let dx, let dy):
            let area = display.visibleFrame
            let moved = frame.offsetBy(dx: dx * area.width / 20, dy: dy * area.height / 20)
            return Plan(frame: ThunderstormWindowGeometry.clamped(moved, to: area).integral, step: 0, displayID: display.id)

        case .display(let move):
            guard displays.count > 1 else {
                ThunderstormStatus.neutral(String(localized: "Needs more than one display"))
                return nil
            }
            let targetDisplay: ThunderstormDisplay
            switch move {
            case .next:
                targetDisplay = neighbour(of: display, in: displays, forward: true)
            case .previous:
                targetDisplay = neighbour(of: display, in: displays, forward: false)
            case .left:
                guard let left = displays.filter({ $0.frame.midX < display.frame.midX }).max(by: { $0.frame.midX < $1.frame.midX }) else {
                    ThunderstormStatus.neutral(String(localized: "No display there"))
                    return nil
                }
                targetDisplay = left
            case .right:
                guard let right = displays.filter({ $0.frame.midX > display.frame.midX }).min(by: { $0.frame.midX < $1.frame.midX }) else {
                    ThunderstormStatus.neutral(String(localized: "No display there"))
                    return nil
                }
                targetDisplay = right
            case .index(let index):
                let ordered = NSScreen.screens.compactMap { ThunderstormDisplays.identifier(of: $0) }
                guard ordered.indices.contains(index), let found = displays.first(where: { $0.id == ordered[index] }) else {
                    ThunderstormStatus.neutral(String(localized: "No display there"))
                    return nil
                }
                targetDisplay = found
            }
            guard targetDisplay.id != display.id else { return nil }
            // A window a region command put somewhere keeps that region.
            if let last = lastRun, last.window == window, ThunderstormWindowGeometry.isSame(last.frame, frame),
               case .region = last.command.behaviour,
               let unit = last.command.cycleRect(step: last.step, isPortrait: targetDisplay.isPortrait) {
                let area = targetDisplay.visibleFrame
                var rect = unit.rect(in: area)
                if last.command != .almostMaximize {
                    rect = ThunderstormWindowGeometry.applyingGap(rect, in: area, gap: gap)
                }
                lastRun = LastRun(command: last.command, window: window, frame: rect, step: last.step, displayID: targetDisplay.id)
                return Plan(frame: rect, step: last.step, displayID: targetDisplay.id)
            }
            let rect = ThunderstormWindowGeometry.carried(frame, from: display, to: targetDisplay).integral
            return Plan(frame: rect, step: 0, displayID: targetDisplay.id)

        case .restore, .fullScreen, .space:
            return nil
        }
    }

    /// The next or previous display in order, round the end.
    private static func neighbour(of display: ThunderstormDisplay, in displays: [ThunderstormDisplay], forward: Bool) -> ThunderstormDisplay {
        guard let index = displays.firstIndex(where: { $0.id == display.id }), displays.count > 1 else { return display }
        let next = (index + (forward ? 1 : -1) + displays.count) % displays.count
        return displays[next]
    }

    /// Make larger and smaller: a twentieth of the usable area on each
    /// axis, about the window's middle. Each undoes the other exactly.
    private static func resized(_ window: WindowSnapWindow, frame: CGRect, grow: Bool, display: ThunderstormDisplay) -> Plan? {
        let area = display.visibleFrame
        if var history = resizeHistory, history.window == window,
           ThunderstormWindowGeometry.isSame(history.result, frame),
           let last = history.steps.last, last.grew != grow {
            history.steps.removeLast()
            history.result = last.before
            resizeHistory = history.steps.isEmpty ? nil : history
            return Plan(frame: last.before, step: 0, displayID: display.id)
        }
        let dx = area.width / 20
        let dy = area.height / 20
        var next: CGRect
        if grow {
            next = frame.insetBy(dx: -dx / 2, dy: -dy / 2)
            next = ThunderstormWindowGeometry.clamped(next, to: area)
        } else {
            let width = max(frame.width - dx, min(320, frame.width))
            let height = max(frame.height - dy, min(220, frame.height))
            next = CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
        }
        next = next.integral
        guard !ThunderstormWindowGeometry.isSame(next, frame, tolerance: 1) else {
            ThunderstormStatus.neutral(grow
                ? String(localized: "The window is as large as it gets")
                : String(localized: "The window is as small as it gets"))
            return nil
        }
        var history = ResizeHistory(window: window, steps: [], result: frame)
        if let existing = resizeHistory, existing.window == window,
           ThunderstormWindowGeometry.isSame(existing.result, frame) {
            history = existing
        }
        history.steps.append((grew: grow, before: frame))
        history.result = next
        resizeHistory = history
        return Plan(frame: next, step: 0, displayID: display.id)
    }
}

// MARK: - Accessibility

/// The one permission window management needs, asked the first time a
/// command needs it.
@MainActor
enum ThunderstormWindowAccess {
    /// True when Droppy may move windows. Otherwise asks macOS once, or,
    /// once macOS has asked, says where it is granted.
    static func isGranted() -> Bool {
        guard !AXIsProcessTrusted() else { return true }
        let asked = PermissionManager.shared.requestAccessibility(context: .userInitiated)
        if !asked {
            ThunderstormStatus.failure(String(localized: "Allie needs Accessibility access to move and resize windows.")) {
                PermissionManager.shared.openAccessibilitySettings()
            }
        }
        return false
    }
}
