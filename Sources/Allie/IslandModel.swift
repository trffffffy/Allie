import Foundation
import Observation
import AllieKit
import SwiftUI

/// The iPhone-style lock sequence: the shackle closes as the screen locks, and opens on unlock
/// before the notch returns to normal.
enum LockPhase {
    case unlocked, locking, locked, unlocking

    var showsOpenShackle: Bool { self == .locking || self == .unlocking }
}

/// Where a file drag is hovering while the notch shows its drop targets.
enum DropTarget {
    case shelf, airDrop
}

enum HomePlayerPanel: Equatable {
    case queue
    case devices
}

/// The open notch's pages, swiped between with two fingers.
enum NotchSection: String, CaseIterable, Identifiable {
    case player, calendar, reminders, weather, timer, system, clipboard, scratchpad, shelf, voiceMemos, lyrics, features

    /// The live feature pages. Features itself is the fixed final dock page and is not a feature tile.
    static let featurePages: [NotchSection] = [
        .player, .calendar, .reminders, .weather, .timer, .system, .clipboard, .scratchpad, .shelf, .voiceMemos, .lyrics
    ]

    var id: Self { self }

    var title: String {
        switch self {
        case .player: "Home"
        case .calendar: "Calendar"
        case .reminders: "Reminders"
        case .weather: "Weather"
        case .timer: "Timer"
        case .system: "System"
        case .clipboard: "Smart Clipboard"
        case .scratchpad: "Scratchpad"
        case .shelf: "Shelf"
        case .voiceMemos: "Voice Memos"
        case .lyrics: "Lyrics"
        case .features: "Features"
        }
    }

    var symbol: String {
        switch self {
        case .player: "house.fill"
        case .calendar: "calendar"
        case .reminders: "checklist"
        case .weather: "cloud.sun.fill"
        case .timer: "timer"
        case .system: "gauge.with.dots.needle.67percent"
        case .clipboard: "clipboard"
        case .scratchpad: "note.text"
        case .shelf: "tray.full.fill"
        case .voiceMemos: "waveform"
        case .lyrics: "quote.bubble"
        case .features: "square.grid.2x2.fill"
        }
    }

    /// Simple SF Symbols used by the floating dock.
    var dockSymbol: String {
        switch self {
        case .player: "house.fill"
        case .calendar: "calendar"
        case .reminders: "checklist"
        case .weather: "cloud.sun.fill"
        case .timer: "timer"
        case .system: "slider.horizontal.3"
        case .clipboard: "clipboard"
        case .scratchpad: "note.text"
        case .shelf: "tray.fill"
        case .voiceMemos: "waveform"
        case .lyrics: "quote.bubble"
        case .features: "square.grid.2x2.fill"
        }
    }

    /// The pages in your order: Now Playing always, the others when they're turned on.
    static func available(calendarAccess: Bool) -> [NotchSection] {
        let settings = AppSettings.shared
        return settings.pageOrder.filter { page in
            switch page {
            case .player: true
            case .calendar: settings.calendarPage && calendarAccess
            case .reminders: settings.remindersPage && RemindersMonitor.shared.hasAccess
            case .weather: settings.weatherPage
            case .timer: settings.timerPage
            case .system: settings.systemPage
            case .clipboard, .scratchpad, .voiceMemos, .lyrics: true
            case .shelf: settings.shelfEnabled
            case .features: false
            }
        }
    }

    /// Three configurable destinations followed by the permanent Features page.
    static func dockPages(calendarAccess: Bool) -> [NotchSection] {
        let enabled = available(calendarAccess: calendarAccess)
        let configured = AppSettings.shared.dockPageOrder.filter(enabled.contains)
        return configured + [.features]
    }
}

enum ReplyPhase: Equatable {
    case none, typing, sent
}

/// Touch ID on the lock screen: the fingerprint resting, reading a finger, then matched.
enum LockFinger: Equatable {
    case resting, reading, matched
}

/// A Touch ID prompt mirrored in the notch: waiting for a finger, then accepted.
enum TouchIDPhase: Equatable {
    case waiting, accepted
}

enum NotificationAction {
    case open, reply, send
    case action(String)
}

/// The compact live activity an extension currently owns, as the notch draws it.
struct ExtensionLiveActivityPresentation {
    let dropletID: String
    let title: String
    let leading: AnyView
    let trailing: AnyView
    var expandedWidgetID: String? = nil
}

@Observable
final class IslandModel {
    /// The display this notch is on.
    var geometry = NotchGeometry.main
    var isExpanded = false
    var lockPhase: LockPhase = .unlocked
    /// The fingerprint beside the padlock, on Macs with Touch ID.
    var lockFinger: LockFinger?
    /// Bumped each time the sensor can't read a finger on the lock screen.
    var lockMisses = 0
    /// Music was paused from the lock screen: keep its controls there until unlock.
    var lockMusicKept = false
    /// Files are being dragged near the notch: it shows drop targets instead of its usual content.
    var isDropping = false
    var dropTarget: DropTarget?
    var section: NotchSection = .player
    /// The shared timer's activity controls whether its page shows the compact running face or the
    /// idle duration picker. Mirrored by the panel controller so sizing follows the same lifecycle.
    var timerIsActive = false
    /// A feature opened from the Features grid; the dock stays on Features while it is shown.
    var featureSelection: NotchSection?
    /// An extension opened from Features or the marketplace.
    var featureExtensionID: String?
    /// Content height selected from the extension manifest when its page is opened.
    var featureExtensionContentHeight = Metrics.sectionHeight
    var isExtensionCatalogOpen = false
    /// An extension temporarily owns the expanded island through AllieKit's expanded-surface API.
    var expandedSurfaceMount: AllieExpandedSurfaceMount?
    /// True while the host's open or close spring is in flight.
    var isHostShelfTransitioning = false
    /// The transparent panel grows only while a larger extension surface is mounted.
    var panelSize = Metrics.window
    /// Width of the display's visible area, kept current by the panel controller, used to clamp
    /// the adaptive island width to (screen visibleFrame width - 80).
    var availableScreenWidth: CGFloat = 1600
    /// Home's widget shelf is in edit mode: the island holds open until Cancel/Confirm.
    var isEditingWidgets = false
    /// An extension asked the host to keep Home open (DropletShelfService.setHoldsOpen).
    var isHeldOpenForExtension = false
    /// The extension widget a droplet asked Home to reveal.
    var focusedWidgetID: String?
    /// The compact live activity an extension currently owns.
    var extensionLiveActivity: ExtensionLiveActivityPresentation?
    /// All live activities (Allie features, extensions, temporary results), mirrored from
    /// `LiveActivityCenter`; secondary ones become detached minimal bubbles.
    var liveActivities: [NotchLiveActivity] = []
    var dismissedLiveActivityIDs: Set<String> = []
    var temporaryLiveActivity: NotchLiveActivity?
    /// Pulled into the main capsule by clicking/holding/dragging its minimal bubble.
    var focusedLiveActivityID: String?
    /// Sticky side assignments so secondary bubbles never swap sides needlessly.
    var lastRightBubbleID: String?
    var lastLeftBubbleID: String?
    /// Horizontal stretch (points) of the minimal bubble while dragged; negative is toward the notch.
    var bubbleDragOffset: CGFloat = 0
    /// 0...1 proximity used by the metaball bridge while a bubble is pulled into the capsule.
    var bubbleMergeProgress: Double = 0
    /// Set by the panel controller: a bubble asks to expand the notch on its activity.
    @ObservationIgnored var onRequestExpand: ((String) -> Void)?
    /// Lock screen status entries published by extensions.
    var extensionLockStatus: [LockScreenStatusEntry] = []
    /// The folder widget opened inside Home (folder contents page); back returns to Home.
    var openHomeFolderID: UUID?
    /// The shelf store used to size the Shelf page to its content (set by the panel controller).
    @ObservationIgnored weak var shelfStore: ShelfStore?

    /// Which adaptive layout the open island should use right now.
    @MainActor var islandState: IslandState {
        switch section {
        case .player:
            if WidgetShelfStore.shared.isCustomizing { return .homeEditing }
            if openHomeFolderID != nil { return .homeFolder }
            return .home
        case .features:
            if let selection = featureSelection { return state(for: selection) }
            if isExtensionCatalogOpen { return .extensionCatalog }
            if featureExtensionID != nil { return .page }
            return .apps
        case .clipboard: return .clipboard
        case .scratchpad: return .scratchpad
        case .shelf: return .shelf
        case .calendar: return .calendar
        case .reminders: return .reminders
        case .weather: return .weather
        case .timer: return .timer
        case .system: return .system
        case .voiceMemos: return .voiceMemos
        case .lyrics: return .lyrics
        }
    }

    @MainActor
    private func state(for page: NotchSection) -> IslandState {
        switch page {
        case .player:
            if WidgetShelfStore.shared.isCustomizing { return .homeEditing }
            if openHomeFolderID != nil { return .homeFolder }
            return .home
        case .calendar: return .calendar
        case .reminders: return .reminders
        case .weather: return .weather
        case .timer: return .timer
        case .system: return .system
        case .clipboard: return .clipboard
        case .scratchpad: return .scratchpad
        case .shelf: return .shelf
        case .features: return .apps
        case .voiceMemos: return .voiceMemos
        case .lyrics: return .lyrics
        }
    }

    private func appGridContentSize(count: Int) -> CGSize {
        let cell = DesignTokens.Size.appCellWidth
        let colGap = DesignTokens.Size.appColumnGap
        let rowH = DesignTokens.Size.appRowHeight
        let rowGap = DesignTokens.Size.appRowGap
        let columns = min(DesignTokens.Size.appMaxVisibleColumns, max(1, (count + 1) / 2))
        let rows = DesignTokens.Size.appRows
        let width = CGFloat(columns) * cell + CGFloat(max(0, columns - 1)) * colGap
        let height = DesignTokens.Spacing.header + DesignTokens.Spacing.section
            + CGFloat(rows) * rowH + CGFloat(max(0, rows - 1)) * rowGap
        return CGSize(width: width, height: height)
    }

    /// The natural (content-hugging) content size each state reports from its real data. Sizes are
    /// in content points: width excludes the island's horizontal padding, height excludes contentTop
    /// and the bottom padding.
    @MainActor func naturalContentSize(for state: IslandState) -> CGSize {
        let colW = DesignTokens.Size.widgetColumnWidth
        let colGap = DesignTokens.Size.widgetColumnGap
        let rowH = DesignTokens.Size.widgetRowHeight
        let appCell = DesignTokens.Size.appCellWidth
        let appColGap = DesignTokens.Size.appColumnGap
        let appRowH = DesignTokens.Size.appRowHeight
        let appRowGap = DesignTokens.Size.appRowGap

        switch state {
        case .collapsed:
            return .zero
        case .home:
            let store = WidgetShelfStore.shared
            if store.items.isEmpty {
                return CGSize(width: DesignTokens.Size.widgetMinContentWidth, height: rowH)
            }
            let rows = store.rowLayout()
            let used = max(1, rows.used)
            let width = max(DesignTokens.Size.widgetMinContentWidth,
                            CGFloat(used) * colW + CGFloat(used - 1) * colGap)
            let count = max(1, rows.rows.count)
            let gridHeight = CGFloat(count) * rowH + CGFloat(count - 1) * colGap
            let panelHeight: CGFloat = homePlayerPanel != nil && !store.isCustomizing
                ? 12 + (homePlayerPanel == .devices ? 154 : 122) : 0
            let height = gridHeight + panelHeight
            return CGSize(width: width, height: height)
        case .homeEditing:
            let store = WidgetShelfStore.shared
            let rows = store.rowLayout()
            let used = max(WidgetShelfStore.maxColumns, rows.used)
            let width = max(DesignTokens.Size.widgetEditMinContentWidth,
                            CGFloat(used) * colW + CGFloat(used - 1) * colGap)
            let count = max(1, rows.rows.count)
            let height = DesignTokens.Size.widgetEditPillsHeight + DesignTokens.Spacing.section
                + CGFloat(count) * rowH + CGFloat(count - 1) * colGap + DesignTokens.Spacing.section
                + DesignTokens.Size.widgetShelfHeight
            return CGSize(width: width, height: height)
        case .homeFolder:
            let count = WidgetShelfStore.shared.folder(for: openHomeFolderID)?.items.count ?? 0
            let columns = min(DesignTokens.Size.appMaxVisibleColumns, max(1, (count + 1) / 2))
            let rows = DesignTokens.Size.appRows
            let width = max(CGFloat(columns) * appCell + CGFloat(max(0, columns - 1)) * appColGap, 184)
            let height = DesignTokens.Spacing.header + DesignTokens.Spacing.section
                + CGFloat(rows) * appRowH + CGFloat(max(0, rows - 1)) * appRowGap
            return CGSize(width: width, height: height)
        case .apps:
            let count = LaunchpadCatalog.visibleEntries().count
                + (AppSettings.shared.showExtensionsInFeaturePage ? 1 : 0)
            return appGridContentSize(count: count)
        case .extensionCatalog:
            return appGridContentSize(count: ExtensionManager.shared.catalog.count)
        case .clipboard:
            return CGSize(width: 696, height: DesignTokens.Size.clipboardPageHeight)
        case .scratchpad:
            return CGSize(width: 520, height: 224)
        case .timer:
            return CGSize(width: 440, height: timerIsActive ? 76 : 174)
        case .shelf:
            let count = shelfStore?.items.count ?? 0
            if count == 0 { return CGSize(width: 380, height: 116) }
            let columns = min(5, max(3, count))
            let rows = min(2, (count + 4) / 5)
            let width = CGFloat(columns) * Metrics.shelfTileWidth
                + CGFloat(columns - 1) * Metrics.shelfSpacing
            let height = 36 + CGFloat(rows) * Metrics.shelfTileHeight
                + CGFloat(max(0, rows - 1)) * 8
            return CGSize(width: width, height: height)
        case .calendar:
            return CGSize(width: 400, height: 200)
        case .reminders:
            return CGSize(width: 420, height: 220)
        case .weather:
            return CGSize(width: 480, height: 200)
        case .system:
            return CGSize(width: 400, height: 170)
        case .voiceMemos:
            return CGSize(width: 460, height: 320)
        case .lyrics:
            return CGSize(width: 520, height: 340)
        case .page:
            return CGSize(width: 460, height: featureExtensionContentHeight)
        }
    }

    /// Clamped content size for the current state (min/max + display width via `IslandMetrics`).
    @MainActor var openContentSize: CGSize {
        let state = islandState
        let preferred = naturalContentSize(for: state)
        return IslandMetrics.clampedContentSize(preferred, for: state, availableWidth: availableScreenWidth)
    }

    /// Body width of the open island: hugged content width plus its horizontal padding.
    @MainActor var openContentWidth: CGFloat {
        openContentSize.width + 2 * IslandMetrics.horizontalPadding
    }

    /// Content height inside the open island body for the current state.
    @MainActor var openContentHeight: CGFloat {
        openContentSize.height
    }
    var hudPresentation: IslandHUDPresentation?
    var featureExtensionFromCatalog = false
    /// The dock follows the page nearest the center during a swipe, before that page is committed.
    var pagePreview: NotchSection?
    /// A brief battery event (plugged in, low battery) shown over the closed notch.
    var batteryAlert: BatteryAlert?
    /// Headphones or a speaker that just connected, shown over the closed notch.
    var deviceAlert: DeviceAlert?
    /// A quick status (Caps Lock) over the closed notch.
    var statusAlert: StatusAlert?
    /// A drive that just connected (with Eject) or was ejected.
    var driveAlert: DriveAlert?
    /// The Mac is asking for Touch ID.
    var touchID: TouchIDPhase?
    /// Bumped each time the sensor can't read a finger, so the fingerprint shakes.
    var touchIDMisses = 0
    /// Eject on the drive banner.
    @ObservationIgnored var onEjectDrive: (() -> Void)?
    /// A notification that just arrived, shown below the notch.
    var notification: NotchNotification?
    /// Replying to it from the notch: typing, then sent.
    var replyPhase: ReplyPhase = .none
    /// What's in the reply box, mirrored from the system's.
    var replyText = ""
    /// How far a two-finger swipe up has pushed the notification back into the notch.
    var notificationLift: CGFloat = 0
    /// The notification's buttons: open it, start a reply, send the reply.
    @ObservationIgnored var onNotificationAction: ((NotificationAction) -> Void)?
    /// A calendar event about to start (or just started), shown over the closed notch.
    var upcomingEvent: UpcomingEvent?
    /// Called with files dropped on a target; set by the panel controller, which owns the shelf.
    @ObservationIgnored var onDropFiles: (([URL], DropTarget) -> Void)?
    /// How far the pages have been dragged by a two-finger swipe in progress.
    var pageDrag: CGFloat = 0
    /// The page dots are showing: during a swipe, and for a moment as the notch opens.
    var pageDotsVisible = false
    /// Where the progress bar is being dragged to (0...1), or nil when not scrubbing.
    var scrubFraction: Double?
    /// Bumped on each skip so the skip buttons replay their bounce.
    var nextTaps = 0
    var previousTaps = 0
    /// True while the output-device menu is up, so the notch stays open underneath it.
    var isMenuOpen = false
    /// Inline player panels expand below Home, inside the island.
    var homePlayerPanel: HomePlayerPanel?
    /// A field in the notch has the keyboard (adding a reminder); the notch stays open meanwhile.
    var isTyping = false
    var typedText = ""
    /// Starts (true) or ends (false) typing; the panel takes the keyboard only meanwhile.
    @ObservationIgnored var onTyping: ((Bool) -> Void)?
    /// The panel controller follows the expanded island when Home's content changes size.
    @ObservationIgnored var onOpenLayoutChange: (() -> Void)?
    /// Pointer position in the expanded player's coordinates, or nil when it's elsewhere.
    /// Tracked by the panel controller because hover tracking areas don't fire in a never-key panel.
    var pointer: CGPoint?

    /// Size the open panel for the selected feature. Grid and marketplace pages hug their visible
    /// columns/rows; individual feature pages use their own content-hugging height.
    @MainActor var featureContentHeight: CGFloat {
        guard section == .features else { return openContentHeight }
        if let mount = expandedSurfaceMount {
            return mount.size.height
        }
        if let selection = featureSelection {
            let state = state(for: selection)
            return IslandMetrics.clampedContentSize(naturalContentSize(for: state), for: state,
                                                    availableWidth: availableScreenWidth).height
        }
        if featureExtensionID != nil {
            return IslandMetrics.clampedContentSize(naturalContentSize(for: .page), for: .page,
                                                    availableWidth: availableScreenWidth).height
        }
        return IslandMetrics.clampedContentSize(naturalContentSize(for: .apps), for: .apps,
                                                availableWidth: availableScreenWidth).height
    }

    /// Opens an app/extension key the way tapping it in the Apps grid does: built-in pages switch
    /// the island to that page's window, extensions open their own window under Features, and the
    /// Extensions tile opens the Extensions window.
    @MainActor func openAppKey(_ key: String) {
        openHomeFolderID = nil
        if key == LaunchpadKeys.extensionsStore {
            section = .features
            featureSelection = nil
            featureExtensionID = nil
            featureExtensionContentHeight = Metrics.sectionHeight
            featureExtensionFromCatalog = false
            isExtensionCatalogOpen = true
            return
        }
        if let page = NotchSection(rawValue: key), page != .features {
            // Same destination as tapping the tile in the Apps grid: the page opens inside the
            // Features app window (not the dock pager), so it works even if the page is not a dock tab.
            section = .features
            featureSelection = page
            isExtensionCatalogOpen = false
            featureExtensionID = nil
            featureExtensionFromCatalog = false
            return
        }
        if let id = LaunchpadKeys.extensionID(for: key) {
            section = .features
            featureSelection = nil
            isExtensionCatalogOpen = false
            featureExtensionFromCatalog = false
            let item = ExtensionManager.shared.installedItems.first { $0.id == id }
            featureExtensionContentHeight = (item?.hasSettingsPane ?? false)
                ? Metrics.featureSectionHeight : Metrics.sectionHeight
            featureExtensionID = id
        }
    }

    func isHovering(_ center: CGPoint, radius: CGFloat) -> Bool {
        guard let pointer else { return false }
        return hypot(pointer.x - center.x, pointer.y - center.y) <= radius
    }
}

@Observable
@MainActor
final class AllieExpandedSurfaceMount {
    let dropletID: String
    let descriptor: ExpandedSurfaceDescriptor
    let provider: any ExpandedSurfaceProviding
    let presentation: ExpandedSurfacePresentation
    let surfaceKind: DropletSurfaceKind
    let autoCollapseGrace: TimeInterval
    var size: CGSize
    private let onDismiss: (ExpandedSurfaceDismissalReason) -> Void
    private var hasDismissed = false

    init(dropletID: String, descriptor: ExpandedSurfaceDescriptor,
         provider: any ExpandedSurfaceProviding, presentation: ExpandedSurfacePresentation,
         surfaceKind: DropletSurfaceKind, size: CGSize, autoCollapseGrace: TimeInterval,
         onDismiss: @escaping (ExpandedSurfaceDismissalReason) -> Void) {
        self.dropletID = dropletID
        self.descriptor = descriptor
        self.provider = provider
        self.presentation = presentation
        self.surfaceKind = surfaceKind
        self.autoCollapseGrace = autoCollapseGrace
        self.size = size
        self.onDismiss = onDismiss
    }

    func finishDismissal(_ reason: ExpandedSurfaceDismissalReason) {
        guard !hasDismissed else { return }
        hasDismissed = true
        provider.expandedSurfaceDidDismiss(descriptor.id, presentation: presentation, reason: reason)
        onDismiss(reason)
    }
}
