import DroppyKit
import AppKit
@preconcurrency import Combine
import Foundation
import SwiftUI

@MainActor
final class ThunderstormSearchModel: ObservableObject {
    private static let folderRefreshDelayNanoseconds: UInt64 = 24_000_000
    /// Where a typed path on this Mac's own disks is looked up. Serial, so a
    /// burst of keystrokes is one lookup at a time.
    private static let localPathContextQueue = DispatchQueue(
        label: "iordv.Droppy.thunderstorm-path-context.local",
        qos: .userInitiated
    )
    /// Where a typed path on a network share or any other mount that is not
    /// local is looked up. A stalled server parks this queue's thread for as
    /// long as it takes to answer, so it gets a queue of its own: ~/Desktop
    /// never waits behind it.
    private static let remotePathContextQueue = DispatchQueue(
        label: "iordv.Droppy.thunderstorm-path-context.remote",
        qos: .userInitiated
    )
    /// How long a lookup on a mount that is not local may take before the
    /// launcher gives up on it.
    private static let remotePathLookupDeadline: TimeInterval = 3
    /// How long the panel is allowed to say it is searching before it gives the
    /// surface back. Comfortably past a slow cold search, far short of "stuck".
    private static let searchWatchdogNanoseconds: UInt64 = 6_000_000_000
    /// How long a wave may run before the header admits it is still
    /// searching. The application index answers well inside this, so
    /// ordinary typing never sees the spinner mount and unmount on every
    /// keystroke (and never replays the header's motion for it); only a
    /// wave that is genuinely waiting on Spotlight shows one.
    private static let searchIndicatorGraceNanoseconds: UInt64 = 250_000_000
    private static let panelHeightChangeTolerance: CGFloat = 0.5

    /// Where the model runs. The launcher is the only host left: the
    /// clipboard window that once hosted it has its own views.
    enum HostContext {
        case thunderstorm
    }

    private struct IntegrationNavigationState {
        let id: String
        let selectedItemID: String?
    }

    @Published var query = "" {
        didSet {
            // While an extension command is on screen, the field is its
            // search bar.
            if let extensionSession {
                extensionSession.setSearchText(query)
                return
            }
            scheduleQueryChange(from: oldValue)
        }
    }
    /// An extension command running inside the launcher, while one is
    /// (`ThunderstormExtensionSession`).
    @Published private(set) var extensionSession: ThunderstormExtensionSession? {
        didSet {
            // The header and footer read the command's screen, which the
            // launcher view does not observe; this forwards the changes
            // that move them, and only those.
            extensionChromeObserver = extensionSession?.$chromeRevision
                .dropFirst()
                .sink { [weak self] _ in self?.objectWillChange.send() }
        }
    }
    private var extensionChromeObserver: AnyCancellable?

    /// Changes with each screen a command shows, and when it ends.
    var extensionScreenKey: String? {
        extensionSession.map { "\($0.id)/\($0.depth)/\($0.screen?.type ?? "-")" }
    }
    /// Always search: the clipboard is a screen of its own now
    /// (`ThunderstormClipboardScreen`). Kept for the checks that read it.
    @Published private(set) var mode: ThunderstormMode = .search
    @Published private(set) var results: [ThunderstormSearchResult] = [] {
        didSet { resultsRevision &+= 1 }
    }

    /// Bumped on every change to `results`, and nothing else.
    ///
    /// A folder listing is uncapped — browsing into a folder with a few
    /// thousand entries publishes a few thousand rows, where every other
    /// producer stops at 20 or 40. Any view modifier keyed on the array itself
    /// therefore paid a full comparison or a full `map` on EVERY body pass,
    /// including passes triggered by a hover or an arrow key that changed
    /// nothing about the list. Keying on this counter is the same signal at
    /// O(1). Deliberately not `@Published`: `results` already publishes, so a
    /// second announcement would only double the view updates.
    private(set) var resultsRevision: UInt64 = 0
    @Published private(set) var dropletLibraryItems: [ThunderstormDropletLibraryItem] = []
    @Published private(set) var selectedItemID: String? {
        // Fallbacks and web: a highlighted web search may look up its answer.
        didSet { if selectedItemID != oldValue { scheduleGooglePreviewEnrichmentIfNeeded() } }
    }
    @Published private(set) var browserFolderURL: URL?
    @Published private(set) var activeIntegrationID: String?
    @Published private(set) var activeWebPresentation: ThunderstormWebPresentation?
    @Published private(set) var isSearching = false
    @Published private(set) var panelHeight: CGFloat = ThunderstormLayout.collapsedHeight
    /// The surface's arrival, observed only by extension loading bars so
    /// their timelines pause while a preserved session is hidden. The arrival
    /// scale remains Core Animation's (`ThunderstormArrivalContainerView`).
    let surfaceArrival = ThunderstormSurfaceArrival()
    /// False from the moment the launcher is ordered in until its arrival
    /// starts, and again as it leaves
    /// (`ThunderstormWindowController.animateSurfaceIn`).
    var isSurfaceShown: Bool {
        get { surfaceArrival.isShown }
        set { if surfaceArrival.isShown != newValue { surfaceArrival.isShown = newValue } }
    }
    /// Changes when the launcher starts over (as it closes, or when "Return
    /// to root search" runs out), so the view drops its own state with it.
    @Published private(set) var presentationToken = UUID()
    /// Whether the launcher is on screen (or opening). Nothing draws it, so
    /// it does not publish.
    private(set) var isPresentationActive = false
    /// True while `results` is the idle listing (favourites, then every
    /// application) rather than a ranked answer to a typed query. The view
    /// groups the rows under section headers only in that state.
    @Published private(set) var isShowingIdleListing = false
    /// How many leading rows of the idle listing are pinned favourites.
    @Published private(set) var idleFavoriteCount = 0
    /// The last idle listing built, kept across opens so the next open paints
    /// it in the same frame the panel appears and refreshes behind it.
    /// Without it every open showed "Indexing applications…" for the beat
    /// the actor hop and the alphabetic sort took.
    private var cachedIdleListing: IdleListing?
    /// When `cachedIdleListing` was built; nil marks it out of date.
    private var idleListingBuiltAt: Date?
    /// The rebuild under way (`scheduleIdleListingRefresh`). One at a time:
    /// a newer signal replaces it.
    private var idleListingRefreshTask: Task<Void, Never>?
    /// How old a listing may be before an open catches it up with the clock
    /// (a meeting card, suggestions). Everything else that changes it is a
    /// signal that rebuilds it at once.
    private static let idleListingStaleInterval: TimeInterval = 60
    /// Bumped whenever an alias, a hidden entry, a section or an exclusion
    /// changes, so rows that draw an alias or a hotkey redraw for it.
    private(set) var entryRevision: UInt64 = 0

    /// A result wave parked until the frame it landed in is over
    /// (`applySearchWave`).
    private var pendingWave: (results: [ThunderstormSearchResult], isFinal: Bool, generation: UUID)?
    private var isWaveFlushScheduled = false
    private var lastWaveAppliedAt: UInt64 = 0
    /// Waves closer together than this land as one: one list update a frame.
    private static let waveCoalescingNanoseconds: UInt64 = 16_000_000

    /// Built off the main actor, so it crosses back in one piece.
    private struct IdleListing: Sendable {
        let results: [ThunderstormSearchResult]
        let favoriteCount: Int
        let sections: [ThunderstormListSection]
    }

    /// The idle listing's headings (Favourites, Suggestions, Applications and
    /// the sections the user added), while it is up.
    private var idleSections: [ThunderstormListSection] = []
    /// A newer idle listing that changes no row's place, waiting for the
    /// user to rest before it goes on screen (`offerIdleListingWhileVisible`).
    private var pendingVisibleIdleListing: IdleListing?
    private var pendingVisibleIdleListingTask: Task<Void, Never>?
    /// How long the pointer, the wheel and the keyboard stay still before an
    /// idle listing updates under them.
    private static let visibleIdleListingQuietSeconds: TimeInterval = 0.5
    /// When the launcher itself last changed an entry for the user (⇧⌘H, an
    /// alias, the pill's Undo), by `ProcessInfo.systemUptime`. The store's
    /// change notification that follows is that user's own doing, and goes
    /// on screen at once; any other (a meeting's moment, Settings) never
    /// moves a row under them (`refreshForEntryChange`).
    private var launcherEntryEditUptime: TimeInterval?
    /// How long after a launcher edit its change notification still counts
    /// as the user's: the notifications arrive on the next main-queue turn.
    private static let launcherEntryEditWindow: TimeInterval = 1
    /// The headings of a search that named a section ("Snippets"): the
    /// section above the rest of what the query found.
    private var composedSections: [ThunderstormListSection]?
    /// The section the typed query names, with its rows, for the waves of
    /// the search under way.
    private var namedSection: (id: String, title: String, rows: [ThunderstormSearchResult])?

    /// A short confirmation after an entry was hidden, shown again, given an
    /// alias or had its ranking reset, with an undo while it shows. The view
    /// draws it as the launcher's status pill and calls `undoEntryFeedback()`.
    @Published private(set) var entryFeedback: ThunderstormEntryFeedback?
    private var entryFeedbackUndo: (@MainActor () -> Void)?
    private var entryFeedbackTask: Task<Void, Never>?
    private static let entryFeedbackNanoseconds: UInt64 = 4_000_000_000
    private var entryObservers: Set<AnyCancellable> = []
    /// A rename the actions menu asked for; the view presents the popover.
    @Published var renameRequest: ThunderstormRenameRequest?

    /// In-panel emoji picker (launcher only): when the query starts with the
    /// configured trigger, Thunderstorm shows an emoji grid instead of search
    /// results. Picking types the emoji into the app you came from.
    @Published private(set) var emojiLayout = ThunderstormEmojiGridLayout(sections: [], columns: emojiColumns)
    @Published private(set) var emojiSelectionIndex = 0
    /// Bumped only by keyboard navigation so the grid scrolls to follow arrow
    /// keys but never auto-scrolls on open, typing, or hover.
    @Published private(set) var emojiNavigationTick = 0
    static var emojiColumns: Int { EmojiPickerPreferences.columns }
    private static let emojiVisibleRows = 4

    var emojiResults: [ThunderstormEmoji] { emojiLayout.flat }

    private let searchService = ThunderstormSearchService()
    private let commandCatalog = ThunderstormCommandCatalog.shared
    private let integrationCatalog = ThunderstormIntegrationCatalog.shared
    private let webIntentEngine = ThunderstormWebIntentEngine.shared
    private let googleSearchPreviewService = ThunderstormGoogleSearchPreviewService.shared
    private let usageStore = ThunderstormUsageStore.shared
    private var browserFolderStack: [URL] = []
    /// Why the last folder listing came back empty, so the status line can say
    /// "empty", "nothing matches" and "could not be read" as three different
    /// things. `nil` whenever the listing has rows or no folder is scoped.
    @Published private var folderListingEmptiness: ThunderstormFolderListingEmptiness?
    private var integrationNavigationStack: [IntegrationNavigationState] = []
    private var searchGeneration = UUID()
    /// The wave that put the "Searching your Mac…" affordance up, if one is up.
    /// The spinner has no clear-it-later owner otherwise: it is raised on the
    /// keystroke and lowered by whichever payload comes back, so any path that
    /// returns without a payload leaves it lit until the panel is rebuilt.
    /// Stamping it means a superseded wave can neither hold it nor relight it,
    /// and the watchdog below can tell "still searching" from "left behind".
    private var searchingGeneration: UUID?
    private var searchWatchdogTask: Task<Void, Never>?
    private var searchIndicatorGraceTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private var googlePreviewTask: Task<Void, Never>?
    private var queryChangeGeneration = 0
    private var extensionStateObserver: AnyCancellable?
    private var activeIntegrationMeasuredHeight: CGFloat?
    /// The query text the user last moved the highlight under, by arrow key or
    /// click. Search results arrive in waves and every wave re-ranks the list,
    /// so the highlight normally follows the ranking; while this still matches
    /// what is typed, it belongs to the user instead and no wave may move it.
    /// Anchoring it to the query means typing anything hands it back
    /// automatically, with no reset site left to forget.
    private var manualSelectionQuery: String?
    /// The query showing when late rows arrived (`refreshForLateLibraryResults`),
    /// its highlight, and the rows on screen then. While that query is still
    /// typed, a row that only came with the late rows never takes the
    /// highlight; the ranking may still move it among the earlier rows.
    private var lateRowsHighlight: (query: String, selectedID: String, earlierIDs: Set<String>)?
    /// The current query's folder scope, resolved once off the main thread.
    /// Both the view and its listing use this result without filesystem work.
    @Published private(set) var resolvedPathContextValue: ThunderstormPathContext?
    private var pathContextTask: Task<Void, Never>?
    /// The mounts a typed path stalled on and the pill already said so: one
    /// pill per stalled mount, until a lookup on it answers again.
    private var reportedStalledMounts: Set<String> = []
    private let hostContext: HostContext

    var isHostWindowVisible: Bool {
        hostWindow?.isVisible == true
    }

    var currentHostWindow: NSWindow? {
        hostWindow
    }

    private var hostWindow: NSWindow? {
        ThunderstormWindowController.shared.window
    }

    private func closeHostWindow() {
        ThunderstormWindowController.shared.close()
    }

    static func openExternalURL(
        _ url: URL,
        isApplication: Bool,
        addsToRecentDocuments: Bool
    ) {
        if addsToRecentDocuments {
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        }

        if isApplication {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.promptsUserIfNeeded = true
            NSWorkspace.shared.openApplication(
                at: url,
                configuration: configuration,
                completionHandler: nil
            )
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    private func deferViewStateMutation(_ mutation: @escaping @MainActor (ThunderstormSearchModel) -> Void) {
        RunLoop.main.perform { [weak self] in
            guard let self else { return }
            withMainThreadIsolation {
                mutation(self)
            }
        }
    }

    private func deferViewUpdateAction(_ action: @escaping @MainActor (ThunderstormSearchModel) -> Void) {
        RunLoop.main.perform { [weak self] in
            guard let self else { return }
            withMainThreadIsolation {
                action(self)
            }
        }
    }

    private func scheduleQueryChange(from previousQuery: String) {
        queryChangeGeneration += 1
        let generation = queryChangeGeneration

        RunLoop.main.perform { [weak self] in
            guard let self else { return }
            withMainThreadIsolation {
                self.applyScheduledQueryChange(generation: generation, previousQuery: previousQuery)
            }
        }
    }

    @MainActor
    private func applyScheduledQueryChange(generation: Int, previousQuery: String) {
        guard queryChangeGeneration == generation else { return }
        handleQueryChange(from: previousQuery)
    }

    init(hostContext: HostContext = .thunderstorm) {
        self.hostContext = hostContext
        ThunderstormBootstrap.run()

        extensionStateObserver = NotificationCenter.default.publisher(for: .extensionStateChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                ThunderstormIntegrationCatalog.shared.invalidateCache()
                self.refreshForExtensionStateChange()
            }

        ThunderstormExtensionCommandProvider.shared.launch = { [weak self] installedExtension, command, options in
            self?.openExtensionCommand(installedExtension, command, options: options)
        }
        // An alias, a hidden entry, a section or an exclusion changed
        // (here or in Settings): what is on screen is re-run.
        for name in [
            ThunderstormEntryStore.didChange,
            ThunderstormIdleListPreferences.didChange,
            ThunderstormFileExclusions.didChange,
        ] {
            NotificationCenter.default.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    guard let self else { return }
                    self.entryRevision &+= 1
                    self.refreshForEntryChange(userInitiated: self.isLaunchersOwnEntryChange)
                }
                .store(in: &entryObservers)
        }
        // The idle listing goes out of date when what it shows changes: an
        // application installed, removed, launched or quit (its running
        // dot), or the application folders changed. The close or the next
        // open catches it up (`idleListingInputsChanged`).
        searchService.onApplicationsChanged = { [weak self] in
            self?.idleListingInputsChanged(afterNanoseconds: 500_000_000)
        }
        NotificationCenter.default.publisher(for: ThunderstormAppScopes.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.idleListingInputsChanged(afterNanoseconds: 1_000_000_000) }
            .store(in: &entryObservers)
    }

    var selectedResult: ThunderstormSearchResult? {
        guard let selectedItemID else { return nil }
        return results.first(where: { $0.id == selectedItemID })
    }

    var selectedDropletLibraryItem: ThunderstormDropletLibraryItem? {
        guard let selectedItemID else { return nil }
        return dropletLibraryItems.first(where: { $0.id == selectedItemID })
    }

    var activeIntegrationDescriptor: ThunderstormIntegrationDescriptor? {
        guard let activeIntegrationID else { return nil }
        return integrationCatalog.descriptor(for: activeIntegrationID)
    }

    var activeWebPresentationID: String? {
        activeWebPresentation?.id
    }

    var isPresentingIntegration: Bool {
        activeIntegrationID != nil
    }

    var isPresentingWebResult: Bool {
        activeWebPresentation != nil
    }

    var isPresentingDropletsLibrary: Bool {
        activeIntegrationDescriptor?.builtInSettingsKind == .dropletsLibrary
    }

    var showsTrailingClearButton: Bool {
        !query.isEmpty
    }

    var isBrowsingFolder: Bool {
        browserFolderURL != nil
    }

    var showsResults: Bool {
        // An empty query shows the idle listing (favourites, then every
        // application) in the full panel.
        if !ThunderstormWindowMode.isCompact,
           trimmedQuery.isEmpty,
           !isInEmojiMode,
           !isPresentingIntegration,
           !isPresentingWebResult,
           !isBrowsingFolder {
            return true
        }
        return extensionSession != nil || isPresentingIntegration || isPresentingWebResult || isBrowsingFolder || !trimmedQuery.isEmpty || isSearching || !results.isEmpty
    }

    /// The footer's primary action for the highlighted row, or the launcher's
    /// default verb while nothing is highlighted. Nil on a row Return does
    /// nothing on (a calculator row with no answer), so the footer offers
    /// no action there.
    var primaryActionTitle: String? {
        if let extensionSession {
            return extensionSession.primaryAction?.title ?? String(localized: "Open")
        }
        if isPresentingDropletsLibrary {
            return String(localized: "Open Droplet")
        }
        if isInEmojiMode {
            return String(localized: "Insert Emoji")
        }
        if let selectedResult {
            return selectedResult.isUnansweredUtility ? nil : selectedResult.openVerb
        }
        return String(localized: "Open Application")
    }

    /// Whether the footer offers an Actions menu for the highlighted row.
    ///
    /// A search row's menu always leads with its Open (`actionMenuItems`),
    /// so any highlighted row has one. Building the whole menu to find that
    /// out cost forty localized titles, thirty closures, every registered
    /// row action and, for an app, walks of the running processes, on every
    /// body pass of the launcher.
    var selectedResultHasActions: Bool {
        if let extensionSession {
            return !extensionSession.actions.isEmpty
        }
        if isPresentingDropletsLibrary {
            return selectedDropletLibraryItem != nil
        }
        guard !isInEmojiMode, !isPresentingIntegration,
              !isPresentingWebResult else { return false }
        return selectedResult != nil
    }

    var hasActiveFolderScope: Bool {
        activeFolderScopeURL != nil
    }

    var activeFolderScopeTitle: String? {
        guard let scopeURL = activeFolderScopeURL else { return nil }
        let name = scopeURL.lastPathComponent
        return name.isEmpty ? compactPath(scopeURL) : name
    }

    var activeFolderScopePath: String? {
        activeFolderScopeURL.map(compactPath)
    }

    var searchPlaceholder: String {
        if let extensionSession {
            return extensionSession.searchPlaceholder
        }
        if isBrowsingFolder {
            return String(localized: "Filter this folder…")
        }
        return String(localized: "Search your Mac")
    }

    var isIdleSearchState: Bool {
        mode == .search && !isBrowsingFolder && !isPresentingIntegration && !isPresentingWebResult && trimmedQuery.isEmpty
    }

    var statusText: String {
        if isPresentingIntegration || isPresentingWebResult {
            return ""
        }

        if isSearching && results.isEmpty {
            return hasActiveFolderScope
                ? String(localized: "Searching this folder…")
                : String(localized: "Searching your Mac…")
        }
        if trimmedQuery.isEmpty && !isBrowsingFolder {
            return ""
        }
        if results.isEmpty {
            guard hasActiveFolderScope else { return String(localized: "No matches found.") }
            // One sentence used to cover all three, so a folder Droppy was
            // refused access to looked exactly like an empty one.
            switch folderListingEmptiness {
            case .unreadable:
                return String(
                    localized: "Allie couldn't read this folder. Give it Full Disk Access in System Settings, Privacy & Security."
                )
            case .empty:
                return String(localized: "This folder is empty.")
            case .filteredOut, .none:
                return String(localized: "Nothing in this folder matches.")
            }
        }
        return ""
    }

    /// Warm the Spotlight-backed index ahead of the first presentation so
    /// the first typed character searches against a hot index.
    func prewarmSearchIndex() {
        searchService.warmIndex()
        prewarmIdleListing()
        // In-panel emoji mode builds its grid from the shared catalog; load it
        // off-main here so typing the emoji trigger never forces the decode on
        // the keystroke.
        ThunderstormEmojiCatalogWarmer.warmIfNeeded()
    }

    /// The launcher is about to show. The close already put everything where
    /// a fresh open starts (`releaseForHiddenState`), so this normally
    /// changes nothing and publishes nothing: the open orders in a panel
    /// that already shows its rows. Only what changed while it was hidden
    /// (the compact setting, a first open) is put right here.
    func prepareForPresentation() {
        isPresentationActive = true
        searchService.cancelSuspension()
        settleIntoFreshState()
    }

    /// The panel has arrived. What an open refreshes runs now, after the
    /// fade-in instead of inside the turn that starts it: the warm-ups ran
    /// on every open and shared that turn with the panel's first frame, and
    /// the fade (a main-thread animation of the window's alpha) waited for
    /// all of it. The panel was built and warmed ahead of the first open
    /// (`prewarmIfNeeded`), so a search typed during the fade still finds
    /// everything.
    func presentationDidArrive() {
        guard isPresentationActive else { return }
        searchService.warmIndex()
        ThunderstormEmojiCatalogWarmer.warmIfNeeded()
        // Clipboard entries are among what a search finds.
        ClipboardManager.shared.bootstrapIfNeeded()
    }

    /// The panel was just built, hidden, ahead of its first open: it settles
    /// into what that open shows (the idle listing arrives behind it), so the
    /// first open publishes nothing either.
    func prepareHiddenFirstOpen() {
        guard !isPresentationActive else { return }
        settleIntoFreshState()
        ThunderstormWindowController.shared.settleHiddenPanelLayout()
    }

    /// Builds the idle listing ahead of the first open, so even that one
    /// paints rows rather than a status line.
    func prewarmIdleListing() {
        guard hostContext == .thunderstorm, cachedIdleListing == nil else { return }
        scheduleIdleListingRefresh()
    }

    /// The empty launcher: any card a package put above everything (a
    /// meeting about to start), the favourites in pinned order, a handful of
    /// suggestions, every application alphabetically, then the sections the
    /// user added on the Search results page. Each entry shows once, in the
    /// first of those it belongs to. Hidden entries keep their favourite but
    /// leave every other section.
    ///
    /// Three passes, so the main actor does only what needs its stores and
    /// catalogs. The application rows are made off it (`allApplications`).
    /// On it: the cards, the favourites, the suggestions and the optional
    /// sections, a few dozen rows. Off it again: indexing several hundred
    /// applications by entry id, the hidden filter, sorting the optional
    /// sections and putting every section together.
    private static func buildIdleListing(searchService: ThunderstormSearchService) async -> IdleListing {
        let applications = await searchService.allApplications()
        let favorites = ThunderstormFavoritesStore.shared
        favorites.prune()
        let hiddenEntryIDs = ThunderstormEntryStore.shared.hiddenEntryIDs

        let index = await Task.detached(priority: .userInitiated) {
            ThunderstormIdleApplicationIndex(applications: applications, hiddenEntryIDs: hiddenEntryIDs)
        }.value

        // The rows that need the main actor's stores, all small.
        let leading = ThunderstormEntrySections.idleLeadingSections().map {
            ThunderstormIdleSectionInput(id: $0.id, title: $0.title, rows: $0.rows)
        }
        let favoriteRows = favorites.keys.compactMap {
            ThunderstormEntryResolver.row(for: $0, applications: index.byEntryID)
        }
        let suggestionRows: [ThunderstormSearchResult]?
        if ThunderstormIdleListPreferences.showsSuggestions {
            // Entries already above (a card, a favourite) are not suggested.
            var shown = Set<String>()
            for row in leading.flatMap(\.rows) + favoriteRows {
                if let entryID = row.entryID { shown.insert(entryID) }
            }
            suggestionRows = ThunderstormSuggestions.rows(excluding: shown, applications: index.byRowID)
        } else {
            suggestionRows = nil
        }
        var optional: [ThunderstormIdleSectionInput] = []
        let shownSections = ThunderstormIdleListPreferences.sectionIDs
        let sources = ThunderstormSearchSources.shared
        let store = ThunderstormEntryStore.shared
        for section in ThunderstormEntrySections.idleOptional where shownSections.contains(section.id) {
            guard sources.allows(section.owner) else { continue }
            // `ThunderstormEntrySections.listedRows`, with its sort left for
            // the pass off the main actor.
            let rows = await section.rows(searchService)
            var seen = Set<String>()
            let listed = sources.filter(rows).filter { row in
                guard seen.insert(row.id).inserted else { return false }
                guard let entryID = row.entryID else { return true }
                return !store.isHidden(entryID)
            }
            optional.append(ThunderstormIdleSectionInput(
                id: section.id,
                title: section.title(),
                rows: listed,
                sortsByTitle: !section.keepsOrder
            ))
        }

        let titles = ThunderstormIdleSectionTitles(
            favorites: String(localized: "Favorites"),
            suggestions: String(localized: "Suggestions"),
            applications: String(localized: "Applications")
        )
        let optionalSections = optional
        return await Task.detached(priority: .userInitiated) {
            Self.assembleIdleListing(
                leading: leading,
                favorites: favoriteRows,
                suggestions: suggestionRows,
                applications: index.visibleApplications,
                optional: optionalSections,
                titles: titles
            )
        }.value
    }

    /// Puts the sections together in order, each row once, in the first
    /// section it belongs to. Runs off the main actor.
    nonisolated private static func assembleIdleListing(
        leading: [ThunderstormIdleSectionInput],
        favorites: [ThunderstormSearchResult],
        suggestions: [ThunderstormSearchResult]?,
        applications: [ThunderstormSearchResult],
        optional: [ThunderstormIdleSectionInput],
        titles: ThunderstormIdleSectionTitles
    ) -> IdleListing {
        var results: [ThunderstormSearchResult] = []
        var sections: [ThunderstormListSection] = []
        var usedRowIDs = Set<String>()
        results.reserveCapacity(applications.count + favorites.count + 16)

        func appendSection(id: String, title: String, rows: [ThunderstormSearchResult]) {
            let fresh = rows.filter { usedRowIDs.insert($0.id).inserted }
            guard !fresh.isEmpty else { return }
            sections.append(ThunderstormListSection(id: id, title: title, range: results.count..<(results.count + fresh.count)))
            results += fresh
        }

        for card in leading {
            appendSection(id: card.id, title: card.title, rows: card.rows)
        }
        let favoritesStart = results.count
        appendSection(id: "favorites", title: titles.favorites, rows: favorites)
        let favoriteCount = results.count - favoritesStart
        if let suggestions {
            appendSection(id: "suggestions", title: titles.suggestions, rows: suggestions)
        }
        appendSection(id: "applications", title: titles.applications, rows: applications)
        for section in optional {
            let rows = section.sortsByTitle
                ? section.rows.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                : section.rows
            appendSection(id: section.id, title: section.title, rows: rows)
        }
        return IdleListing(results: results, favoriteCount: favoriteCount, sections: sections)
    }

    /// Puts a built idle listing on screen. The highlight stays on the row it
    /// was on; when that row left (an unpinned command), it takes the row now
    /// in its place, or the first. `selectingFirst` puts it on the first row,
    /// where a fresh open has it.
    private func applyIdleListing(_ listing: IdleListing, keepingPosition: Bool, selectingFirst: Bool = false) {
        let previousIndex = results.firstIndex { $0.id == selectedItemID }
        if idleFavoriteCount != listing.favoriteCount { idleFavoriteCount = listing.favoriteCount }
        idleSections = listing.sections
        if !isShowingIdleListing { isShowingIdleListing = true }
        if results != listing.results {
            #if DEBUG
            ThunderstormScrollDiagnostics.shared.log(
                "idle listing replaced rows \(results.count)->\(listing.results.count) "
                    + "visible=\(isPresentationActive) keepingPosition=\(keepingPosition) "
                    + "since=\(ThunderstormScrollDiagnostics.shared.sinceOpen)"
            )
            #endif
            results = listing.results
        }
        if selectingFirst {
            let first = listing.results.first?.id
            if selectedItemID != first { selectedItemID = first }
        } else if selectedItemID == nil || !listing.results.contains(where: { $0.id == selectedItemID }) {
            let replacement: String?
            if keepingPosition, let previousIndex, !listing.results.isEmpty {
                replacement = listing.results[min(previousIndex, listing.results.count - 1)].id
            } else {
                replacement = listing.results.first?.id
            }
            if selectedItemID != replacement { selectedItemID = replacement }
        }
        updatePanelHeight()
    }

    private func storeIdleListing(_ listing: IdleListing) {
        cachedIdleListing = listing
        idleListingBuiltAt = Date()
        // Every row of it draws its icon on its first frame, scrolled to or not.
        ThunderstormIconProvider.shared.prewarmRowIcons(for: listing.results)
    }

    /// The launcher closed, or "Return to root search" ran out: it settles
    /// into what the next open shows, now, while it is hidden. Nothing is
    /// left for the open to change, rebuild or lay out.
    func releaseForHiddenState() {
        isPresentationActive = false
        // A hidden launcher runs no extension screen; the command gets its
        // moment to finish what it started.
        if let extensionSession {
            extensionSession.stop()
            self.extensionSession = nil
        }
        searchService.suspend()
        // The panel is gone; stop paying for an inline answer nobody will see,
        // and stop sending the abandoned query on to google.com.
        googleSearchPreviewService.cancelActiveLookup()
        settleIntoFreshState()
        presentationToken = UUID()
        ThunderstormWindowController.shared.settleHiddenPanelLayout()
        // What was just opened moves the suggestions and launches an app:
        // catch the listing up once the close has finished its own work.
        scheduleIdleListingRefresh(afterNanoseconds: 400_000_000)
    }

    /// What a fresh open shows: nothing typed, no folder, droplet page or web
    /// result, and (unless the bar is compact) the idle listing with its
    /// first row highlighted, scrolled to its top by the view. Every write
    /// is skipped when the value is already there, so settling an already
    /// settled launcher publishes nothing.
    private func settleIntoFreshState() {
        debounceTask?.cancel()
        debounceTask = nil
        pendingWave = nil
        searchGeneration = UUID()
        searchService.cancel()
        googlePreviewTask?.cancel()
        googlePreviewTask = nil
        if browserFolderURL != nil { browserFolderURL = nil }
        browserFolderStack.removeAll()
        if activeIntegrationID != nil { activeIntegrationID = nil }
        if activeWebPresentation != nil { activeWebPresentation = nil }
        integrationNavigationStack.removeAll()
        activeIntegrationMeasuredHeight = nil
        if !dropletLibraryItems.isEmpty { dropletLibraryItems = [] }
        clearResolvedPathContextValue()
        releaseSelectionToRanking()
        lateRowsHighlight = nil
        endSearchIndicator()
        composedSections = nil
        namedSection = nil
        // The cached listing below is at least as new.
        cancelPendingVisibleIdleListing()
        dismissEntryFeedback()
        if renameRequest != nil { renameRequest = nil }
        if !emojiLayout.isEmpty {
            emojiLayout = ThunderstormEmojiGridLayout(sections: [], columns: Self.emojiColumns)
        }
        if !query.isEmpty {
            query = ""
            // Everything the change would do is done here.
            queryChangeGeneration += 1
        }

        if ThunderstormWindowMode.isCompact {
            // Compact: an empty field is just the bar.
            if isShowingIdleListing { isShowingIdleListing = false }
            if idleFavoriteCount != 0 { idleFavoriteCount = 0 }
            idleSections = []
            if !results.isEmpty { results = [] }
            if selectedItemID != nil { selectedItemID = nil }
        } else if let cached = cachedIdleListing {
            applyIdleListing(cached, keepingPosition: false, selectingFirst: true)
        } else {
            // The very first open, before the first listing is built: the
            // status line says it is coming, and the build puts it up.
            if !isShowingIdleListing { isShowingIdleListing = true }
            if idleFavoriteCount != 0 { idleFavoriteCount = 0 }
            idleSections = []
            if !results.isEmpty { results = [] }
            if selectedItemID != nil { selectedItemID = nil }
            if idleListingRefreshTask == nil { scheduleIdleListingRefresh() }
        }
        updatePanelHeight()
    }

    // MARK: - Idle listing upkeep

    /// Rebuilds the idle listing and puts it on screen when the idle listing
    /// is what shows (open, or hidden and waiting for the next open). The
    /// application rows are made off the main thread
    /// (`ThunderstormSearchService.allApplications`). A newer request
    /// replaces one still waiting.
    private func scheduleIdleListingRefresh(afterNanoseconds delay: UInt64 = 0) {
        guard hostContext == .thunderstorm else { return }
        idleListingRefreshTask?.cancel()
        let searchService = self.searchService
        idleListingRefreshTask = Task { [weak self, searchService] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled else { return }
            }
            let listing = await Self.buildIdleListing(searchService: searchService)
            guard let self, !Task.isCancelled else { return }
            self.idleListingRefreshTask = nil
            self.storeIdleListing(listing)
            self.applyIdleListingIfShowing(listing)
        }
    }

    /// A rebuilt listing goes on screen only while the idle listing is what
    /// the launcher shows. Hidden, it is the fresh open's, so the highlight
    /// goes back to the first row and the hidden panel lays it out now.
    /// Open, it never moves a row under the user (`offerIdleListingWhileVisible`).
    private func applyIdleListingIfShowing(_ listing: IdleListing) {
        guard isShowingIdleListing, !ThunderstormWindowMode.isCompact, trimmedQuery.isEmpty,
              extensionSession == nil, browserFolderURL == nil, !isInEmojiMode,
              !isPresentingIntegration, !isPresentingWebResult else { return }
        if isPresentationActive {
            offerIdleListingWhileVisible(listing)
        } else {
            applyIdleListing(listing, keepingPosition: false, selectingFirst: true)
            ThunderstormWindowController.shared.settleHiddenPanelLayout()
        }
    }

    /// A newer idle listing while the launcher is up. Rows that would come,
    /// go or change places under the pointer wait for the next open: the
    /// listing is already cached, so the hidden panel shows it then. Only an
    /// update that keeps every row and its place (a title, a time) goes on
    /// screen, and only once the pointer, the wheel and the keyboard have
    /// been still for half a second. With nothing on screen yet (the very
    /// first listing), there is nothing to move and it goes up at once.
    private func offerIdleListingWhileVisible(_ listing: IdleListing) {
        if results.isEmpty {
            cancelPendingVisibleIdleListing()
            applyIdleListing(listing, keepingPosition: true)
            return
        }
        guard listing.results != results || listing.sections != idleSections
                || listing.favoriteCount != idleFavoriteCount else { return }
        guard keepsEveryRowInPlace(listing) else {
            #if DEBUG
            ThunderstormScrollDiagnostics.shared.log(
                "idle listing kept for the next open: rows would move \(results.count)->\(listing.results.count)"
            )
            #endif
            return
        }
        pendingVisibleIdleListing = listing
        guard pendingVisibleIdleListingTask == nil else { return }
        pendingVisibleIdleListingTask = Task { @MainActor [weak self] in
            var wait = Self.visibleIdleListingQuietSeconds
                - ThunderstormWindowController.shared.secondsSinceLastPanelInput
            while wait > 0 {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000) + 5_000_000)
                guard !Task.isCancelled else { return }
                wait = Self.visibleIdleListingQuietSeconds
                    - ThunderstormWindowController.shared.secondsSinceLastPanelInput
            }
            guard let self, !Task.isCancelled else { return }
            self.pendingVisibleIdleListingTask = nil
            self.applyPendingVisibleIdleListing()
        }
    }

    private func applyPendingVisibleIdleListing() {
        guard let listing = pendingVisibleIdleListing else { return }
        pendingVisibleIdleListing = nil
        guard isPresentationActive, isShowingIdleListing, !ThunderstormWindowMode.isCompact,
              trimmedQuery.isEmpty, extensionSession == nil, browserFolderURL == nil,
              !isInEmojiMode, !isPresentingIntegration, !isPresentingWebResult,
              keepsEveryRowInPlace(listing) else { return }
        applyIdleListing(listing, keepingPosition: true)
    }

    private func cancelPendingVisibleIdleListing() {
        pendingVisibleIdleListingTask?.cancel()
        pendingVisibleIdleListingTask = nil
        pendingVisibleIdleListing = nil
    }

    /// The same rows as on screen, by id, in the same order, under the same
    /// headings over the same rows. The list draws a heading between two
    /// sections, so a boundary that moves (or a heading that comes or goes)
    /// shifts every row below it even when the rows themselves stay. A
    /// heading's title may change.
    private func keepsEveryRowInPlace(_ listing: IdleListing) -> Bool {
        guard listing.favoriteCount == idleFavoriteCount,
              listing.results.count == results.count,
              listing.sections.count == idleSections.count else { return false }
        for (current, next) in zip(idleSections, listing.sections)
        where current.id != next.id || current.range != next.range {
            return false
        }
        for index in results.indices where results[index].id != listing.results[index].id {
            return false
        }
        return true
    }

    /// Something the idle listing shows changed: an application installed
    /// or removed, the application folders, a droplet switched on or off.
    /// Hidden, the listing the next open shows is rebuilt now (these are
    /// rare; an app launching or quitting is not one of them, its dot follows
    /// by itself). Open, a rebuild would move the list under the user; the
    /// close catches it up.
    private func idleListingInputsChanged(afterNanoseconds delay: UInt64) {
        guard hostContext == .thunderstorm else { return }
        idleListingBuiltAt = nil
        if !isPresentationActive {
            scheduleIdleListingRefresh(afterNanoseconds: delay)
        }
    }

    /// Clears what is typed; with nothing typed, steps out of a web result,
    /// a folder or a droplet's page.
    func clearActiveInput() {
        guard query.isEmpty else {
            query = ""
            return
        }
        if isPresentingWebResult {
            dismissWebResult()
            return
        }
        if isBrowsingFolder {
            exitFolderBrowsing()
            return
        }
        dismissIntegration()
    }

    // MARK: - Emoji mode

    private var emojiPickerEnabledPref: Bool {
        EmojiPickerPreferences.isEnabled && !ExtensionType.emojiPicker.isRemoved
            && EmojiPickerPreferences.textTriggerEnabled
    }

    private var emojiTriggerString: String {
        ThunderstormEmojiPickerController.sanitizeTrigger(
            UserDefaults.standard.string(forKey: AppPreferenceKey.thunderstormEmojiTrigger)
                ?? PreferenceDefault.thunderstormEmojiTrigger
        )
    }

    /// True when the launcher query is in emoji-picker mode: feature enabled,
    /// plain search mode with no other surface up, and the query begins with the
    /// configured trigger.
    var isInEmojiMode: Bool {
        guard hostContext == .thunderstorm,
              emojiPickerEnabledPref,
              mode == .search,
              activeIntegrationID == nil,
              activeWebPresentation == nil,
              browserFolderURL == nil else { return false }
        let trigger = emojiTriggerString
        return !trigger.isEmpty && query.hasPrefix(trigger)
    }

    private var emojiFilterText: String {
        let trigger = emojiTriggerString
        guard query.hasPrefix(trigger) else { return "" }
        return String(query.dropFirst(trigger.count))
    }

    /// Rebuilds emoji search results after custom labels change.
    func reloadEmojiResultsAfterTagChange() {
        refreshEmojiResults()
    }

    private func refreshEmojiResults() {
        let filter = emojiFilterText.trimmingCharacters(in: .whitespaces)
        let sections = filter.isEmpty
            ? ThunderstormEmojiGrid.idleSections(columns: Self.emojiColumns)
            : ThunderstormEmojiGrid.searchSections(filter)
        emojiLayout = ThunderstormEmojiGridLayout(sections: sections, columns: Self.emojiColumns)
        emojiSelectionIndex = 0
    }

    func emojiMoveSelection(by delta: Int) {
        guard !emojiLayout.isEmpty else { return }
        emojiSelectionIndex = min(max(0, emojiSelectionIndex + delta), emojiLayout.count - 1)
        emojiNavigationTick &+= 1
    }

    func emojiMoveSelectionRow(by rows: Int) {
        guard !emojiLayout.isEmpty else { return }
        emojiSelectionIndex = emojiLayout.index(from: emojiSelectionIndex, movingRows: rows)
        emojiNavigationTick &+= 1
    }

    func emojiSelect(index: Int) {
        guard emojiLayout.flat.indices.contains(index), index != emojiSelectionIndex else { return }
        emojiSelectionIndex = index
    }

    /// Exit emoji mode without closing Thunderstorm (Escape from the trigger query).
    func clearEmojiTriggerFromQuery() {
        guard isInEmojiMode else { return }
        query = ""
        emojiLayout = ThunderstormEmojiGridLayout(sections: [], columns: Self.emojiColumns)
        emojiSelectionIndex = 0
        updatePanelHeight()
    }

    /// Closes Thunderstorm, restores the app you came from, and types the
    /// selected emoji into it (Raycast-style).
    func commitSelectedEmoji() {
        guard isInEmojiMode, let emoji = emojiLayout.emoji(at: emojiSelectionIndex) else { return }
        ThunderstormWindowController.shared.dismissForExternalAction {
            ThunderstormEmojiPickerController.shared.typeEmoji(emoji)
        }
    }

    func commitEmoji(_ emoji: ThunderstormEmoji) {
        ThunderstormWindowController.shared.dismissForExternalAction {
            ThunderstormEmojiPickerController.shared.typeEmoji(emoji)
        }
    }

    func handleQueryChange(from previousQuery: String) {
        ThunderstormDiagnostics.log(
            "handleQueryChange from=\(previousQuery.count)chars to=\(query.count)chars same=\(previousQuery == query) integration=\(activeIntegrationID ?? "nil")"
        )
        debounceTask?.cancel()
        googlePreviewTask?.cancel()
        googlePreviewTask = nil
        pendingWave = nil
        searchGeneration = UUID()
        // Every write below is skipped when the value is already there: each
        // published write re-renders the launcher, equal value or not, and
        // this runs on every keystroke.
        if activeIntegrationID != nil { activeIntegrationID = nil }
        if activeWebPresentation != nil { activeWebPresentation = nil }
        integrationNavigationStack.removeAll()
        activeIntegrationMeasuredHeight = nil
        if !dropletLibraryItems.isEmpty { dropletLibraryItems = [] }
        composedSections = nil
        namedSection = nil
        cancelPendingVisibleIdleListing()
        // A path typed on keeps its folder chip until the next lookup answers:
        // clearing it on every keystroke took the chip away and put it back,
        // and the field jumped by its width with each key.
        if isTypingFolderPath {
            pathContextTask?.cancel()
            pathContextTask = nil
        } else {
            clearResolvedPathContextValue()
        }

        // Emoji mode takes over the launcher surface when the query begins with
        // the trigger — show the emoji grid instead of running a search.
        if isInEmojiMode {
            clearResolvedPathContextValue()
            searchService.cancel()
            endSearchIndicator()
            if !results.isEmpty { results = [] }
            if selectedItemID != nil { selectedItemID = nil }
            refreshEmojiResults()
            updatePanelHeight()
            return
        } else if !emojiLayout.isEmpty {
            emojiLayout = ThunderstormEmojiGridLayout(sections: [], columns: Self.emojiColumns)
        }

        // "/" alone shows nothing yet: a path is on its way.
        if query == "/" {
            clearResolvedPathContextValue()
            searchService.cancel()
            endSearchIndicator()
            if !results.isEmpty { results = [] }
            if selectedItemID != nil { selectedItemID = nil }
            updatePanelHeight()
            return
        }

        if browserFolderURL != nil {
            searchService.cancel()
            scheduleFolderResultsRefresh()
            return
        }

        if isTypingFolderPath {
            resolveTypedPath(from: previousQuery)
            return
        }

        scheduleGlobalResultsRefresh(from: previousQuery)
    }

    /// The field holds a path ("/Volumes/…", "~/Desk") on the root search.
    private var isTypingFolderPath: Bool {
        guard browserFolderURL == nil else { return false }
        let trimmed = trimmedQuery
        return trimmed.hasPrefix("/") || trimmed.hasPrefix("~")
    }

    private func scheduleGlobalResultsRefresh(from previousQuery: String) {
        // Calculator, conversions and colours: an operator typed first,
        // right after an answer was copied, carries on from that answer.
        if hostContext == .thunderstorm,
           let carried = ThunderstormCalculatorSession.carryOver(query: query, previousQuery: previousQuery) {
            query = carried
            return
        }

        guard !trimmedQuery.isEmpty else {
            searchService.cancel()
            endSearchIndicator()
            if ThunderstormWindowMode.isCompact {
                // Compact: an empty field is just the bar.
                if isShowingIdleListing { isShowingIdleListing = false }
                if idleFavoriteCount != 0 { idleFavoriteCount = 0 }
                if !results.isEmpty { results = [] }
                if selectedItemID != nil { selectedItemID = nil }
                updatePanelHeight()
            } else {
                loadIdleListing()
            }
            return
        }

        let currentGeneration = UUID()
        let searchText = trimmedQuery
        let searchService = self.searchService
        searchGeneration = currentGeneration
        beginSearchIndicator(for: currentGeneration)
        // "Snippets", "System Settings": the whole section, under its heading.
        let sectionID = hostContext == .thunderstorm ? ThunderstormEntrySections.section(named: searchText)?.id : nil
        if isShowingIdleListing {
            // The idle rows stay on screen until the first ranked wave
            // replaces them, so the list narrows in place: dropping them here
            // painted an empty list for every first keystroke. Only the
            // grouping goes.
            isShowingIdleListing = false
            idleFavoriteCount = 0
        }

        // Empty → typed: expand synchronously so `showsResults` does not
        // paint into the collapsed bar while the debounced search is still
        // in flight. The panel is one fixed height, so this is the only
        // retarget the search ever needs.
        if hostContext == .thunderstorm,
           previousQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            setPanelHeight(ThunderstormLayout.expandedHeight)
        }

        debounceTask = Task { [weak self, searchService] in
            try? await Task.sleep(nanoseconds: 30_000_000)
            guard !Task.isCancelled else { return }
            if let sectionID, let section = ThunderstormEntrySections.all.first(where: { $0.id == sectionID }) {
                let rows = await ThunderstormEntrySections.listedRows(of: section, service: searchService)
                guard let self, !Task.isCancelled, self.searchGeneration == currentGeneration else { return }
                self.namedSection = (section.id, section.title(), rows)
            }
            let results = await searchService.searchGlobally(text: searchText) { earlyResults in
                guard let self, !Task.isCancelled else { return }
                guard self.searchGeneration == currentGeneration else { return }
                // Every stage lands the same way: the list diffs by row
                // identity on the view's short curve, so an enrichment only
                // moves the rows it changes.
                self.applySearchWave(earlyResults, isFinal: false, generation: currentGeneration)
            }
            guard let self, !Task.isCancelled else { return }
            guard self.searchGeneration == currentGeneration else { return }
            self.applySearchWave(results, isFinal: true, generation: currentGeneration)
        }
    }

    /// One wave of a search. The stages often land a few milliseconds apart;
    /// each one applied on its own re-rendered the list once more for a
    /// picture nobody saw. A wave that lands within a frame of the last one
    /// waits for that frame to end and replaces any wave already waiting, so
    /// the list updates at most once a frame and always ends on the last.
    private func applySearchWave(_ ranked: [ThunderstormSearchResult], isFinal: Bool, generation: UUID) {
        let now = DispatchTime.now().uptimeNanoseconds
        let sinceLast = now &- lastWaveAppliedAt
        if pendingWave == nil, sinceLast >= Self.waveCoalescingNanoseconds {
            lastWaveAppliedAt = now
            applySearchResults(ranked, isFinal: isFinal)
            if isFinal { scheduleGooglePreviewEnrichmentIfNeeded() }
            return
        }
        pendingWave = (ranked, isFinal || (pendingWave?.isFinal ?? false), generation)
        guard !isWaveFlushScheduled else { return }
        isWaveFlushScheduled = true
        let wait = Self.waveCoalescingNanoseconds - min(sinceLast, Self.waveCoalescingNanoseconds)
        DispatchQueue.main.asyncAfter(deadline: .now() + .nanoseconds(Int(wait))) { [weak self] in
            self?.flushPendingWave()
        }
    }

    private func flushPendingWave() {
        isWaveFlushScheduled = false
        guard let wave = pendingWave else { return }
        pendingWave = nil
        guard wave.generation == searchGeneration else { return }
        lastWaveAppliedAt = DispatchTime.now().uptimeNanoseconds
        applySearchResults(wave.results, isFinal: wave.isFinal)
        if wave.isFinal { scheduleGooglePreviewEnrichmentIfNeeded() }
    }

    /// The idle listing: pinned favourites first, then every installed
    /// application alphabetically. Loaded whenever the launcher shows with
    /// nothing typed. The alphabet never reorders as the user launches things
    /// (a list that reorders as you use it is unscannable), and the first
    /// row is highlighted so Return opens something straight away.
    private func loadIdleListing() {
        let searchService = self.searchService
        let currentGeneration = UUID()
        searchGeneration = currentGeneration

        debounceTask?.cancel()
        googlePreviewTask?.cancel()
        googlePreviewTask = nil
        // The listing the signals keep current goes up in this same update;
        // it is rebuilt only when it has gone out of date.
        let showsCachedListing = cachedIdleListing != nil
        if let cached = cachedIdleListing {
            applyIdleListing(cached, keepingPosition: false)
            if let builtAt = idleListingBuiltAt,
               Date().timeIntervalSince(builtAt) < Self.idleListingStaleInterval {
                return
            }
        }
        if !isShowingIdleListing { isShowingIdleListing = true }
        debounceTask = Task { [weak self, searchService] in
            let built = await Self.buildIdleListing(searchService: searchService)
            guard let self, !Task.isCancelled else { return }
            // Worth keeping even when this open has moved on: the next open
            // paints it.
            self.storeIdleListing(built)
            guard self.searchGeneration == currentGeneration else { return }
            guard self.trimmedQuery.isEmpty, self.browserFolderURL == nil,
                  !self.isInEmojiMode, !self.isPresentingIntegration else { return }
            if showsCachedListing, self.isPresentationActive {
                // The cached listing is on screen and may be in use: the
                // newer one never moves its rows.
                self.offerIdleListingWhileVisible(built)
            } else {
                self.applyIdleListing(built, keepingPosition: false)
            }
        }
    }

    /// Re-reads the favourites into the idle listing after a pin, unpin or
    /// reorder, keeping the highlight on the row that was acted on. The
    /// user's own change (`userInitiated`: a pin, an unpin, a reorder, a
    /// hide from the launcher) goes on screen at once: it is what they asked
    /// for. Any other (a meeting card's moment, a section switched in
    /// Settings) is offered like any newer listing: it goes up only if it
    /// moves no row, else the next open shows it
    /// (`offerIdleListingWhileVisible`).
    func refreshIdleListingAfterFavoritesChange(userInitiated: Bool = true) {
        guard isShowingIdleListing else { return }
        if userInitiated { cancelPendingVisibleIdleListing() }
        let searchService = self.searchService
        let generation = searchGeneration
        Task { [weak self, searchService] in
            let listing = await Self.buildIdleListing(searchService: searchService)
            guard let self else { return }
            self.storeIdleListing(listing)
            guard self.searchGeneration == generation, self.isShowingIdleListing, self.trimmedQuery.isEmpty else { return }
            if userInitiated {
                self.applyIdleListing(listing, keepingPosition: true)
            } else {
                self.applyIdleListingIfShowing(listing)
            }
        }
    }

    /// Rebuilds the listing the next open paints first, after a pin made
    /// from search results, so that open does not show the old one.
    private func refreshCachedIdleListing() {
        guard hostContext == .thunderstorm else { return }
        idleListingInputsChanged(afterNanoseconds: 0)
    }

    // MARK: - Favourites

    func isFavorite(_ result: ThunderstormSearchResult) -> Bool {
        ThunderstormFavoritesStore.shared.isFavorite(result)
    }

    /// Whether `result` can be pinned to the top of the idle listing: any
    /// entry (`ThunderstormEntryID`), an application, a System Settings page,
    /// a command, a droplet's page. Files and folders cannot, nor rows that
    /// only exist for one query.
    func canFavorite(_ result: ThunderstormSearchResult) -> Bool {
        result.entryID != nil
    }

    func toggleFavorite(_ result: ThunderstormSearchResult) {
        guard canFavorite(result) else { return }
        ThunderstormFavoritesStore.shared.toggle(result)
        HapticFeedback.tap()
        if isShowingIdleListing {
            refreshIdleListingAfterFavoritesChange()
        } else {
            refreshCachedIdleListing()
        }
    }

    func moveFavorite(_ result: ThunderstormSearchResult, by delta: Int) {
        ThunderstormFavoritesStore.shared.move(result, by: delta, visibleOrder: visibleFavoriteKeys)
        refreshIdleListingAfterFavoritesChange()
    }

    /// The favourites on screen in the idle listing, top to bottom, by the
    /// key each is pinned under. Empty when the idle listing is not up.
    private var visibleFavoriteKeys: [String] {
        guard isShowingIdleListing,
              let section = idleSections.first(where: { $0.id == "favorites" }) else { return [] }
        let range = section.range.clamped(to: results.indices)
        var keys: [String] = []
        for result in results[range] {
            if let key = ThunderstormFavoritesStore.key(of: result) {
                keys.append(key)
            }
        }
        return keys
    }

    // MARK: - Sections

    /// The headings over the list, for the view: the idle listing's sections,
    /// a named section above what a query found, a folder's name, or one
    /// "Results" heading. Ranges index `results`.
    var listSections: [ThunderstormListSection] {
        guard !results.isEmpty else { return [] }
        let all = 0..<results.count
        if isShowingIdleListing {
            return idleSections.compactMap { Self.clamped($0, to: all) }
        }
        if isBrowsingFolder, let folder = browserFolderURL {
            return [ThunderstormListSection(id: "folder", title: folder.lastPathComponent, range: all)]
        }
        if let composedSections, resolvedPathContextValue == nil {
            return composedSections.compactMap { Self.clamped($0, to: all) }
        }
        return [ThunderstormListSection(id: "results", title: String(localized: "Results"), range: all)]
    }

    private static func clamped(_ section: ThunderstormListSection, to all: Range<Int>) -> ThunderstormListSection? {
        let range = section.range.clamped(to: all)
        guard !range.isEmpty else { return nil }
        return ThunderstormListSection(id: section.id, title: section.title, range: range)
    }

    /// A query that names a section lists that section first, under its
    /// heading, then the rest of what the query found. A row whose own name
    /// is exactly what was typed (the System Settings app, for "System
    /// Settings") stays on top, as the top hit.
    private func composeNamedSection(
        _ ranked: [ThunderstormSearchResult]
    ) -> (results: [ThunderstormSearchResult], sections: [ThunderstormListSection]?) {
        guard let namedSection, !namedSection.rows.isEmpty else { return (ranked, nil) }
        let sectionIDs = Set(namedSection.rows.map(\.id))
        let normalizedQuery = ThunderstormStringUtilities.normalized(trimmedQuery)
        var top: [ThunderstormSearchResult] = []
        var rest: [ThunderstormSearchResult] = []
        for row in ranked where !sectionIDs.contains(row.id) {
            if ThunderstormStringUtilities.normalized(row.title) == normalizedQuery {
                top.append(row)
            } else {
                rest.append(row)
            }
        }
        var sections: [ThunderstormListSection] = []
        var start = 0
        if !top.isEmpty {
            sections.append(ThunderstormListSection(id: "top", title: String(localized: "Top hit"), range: 0..<top.count))
            start = top.count
        }
        sections.append(ThunderstormListSection(
            id: "section:" + namedSection.id,
            title: namedSection.title,
            range: start..<(start + namedSection.rows.count)
        ))
        start += namedSection.rows.count
        if !rest.isEmpty {
            sections.append(ThunderstormListSection(id: "results", title: String(localized: "Results"), range: start..<(start + rest.count)))
        }
        return (top + namedSection.rows + rest, sections)
    }

    // MARK: - Entry actions

    /// "alias text": the entry the query opens with by its alias and a
    /// space, and what was typed after it. For the argument bar, which takes
    /// over from there (Space or Tab after an alias).
    var aliasArgumentEntry: (entryID: String, alias: String, remainder: String)? {
        guard hostContext == .thunderstorm, mode == .search, extensionSession == nil else { return nil }
        return ThunderstormEntryStore.shared.aliasArgument(in: query)
    }

    /// The alias a row shows after its title.
    func alias(for result: ThunderstormSearchResult) -> String? {
        result.entryID.flatMap { ThunderstormEntryStore.shared.alias(for: $0) }
    }

    func isHiddenFromSearch(_ result: ThunderstormSearchResult) -> Bool {
        result.entryID.map { ThunderstormEntryStore.shared.isHidden($0) } ?? false
    }

    /// ⇧⌘H: out of search, or back in. The entry's favourite, alias and
    /// hotkey keep working while it is hidden.
    func toggleHiddenFromSearch(_ result: ThunderstormSearchResult) {
        guard let entryID = result.entryID else { return }
        let store = ThunderstormEntryStore.shared
        let hides = !store.isHidden(entryID)
        let title = result.title
        noteLauncherEntryEdit()
        store.setHidden(hides, for: entryID, title: title)
        HapticFeedback.tap()
        showEntryFeedback(
            ThunderstormEntryFeedback(
                message: hides
                    ? String(localized: "Hidden from search")
                    : String(localized: "Shown in search again"),
                symbolName: hides ? "eye.slash" : "eye",
                undoTitle: String(localized: "Undo")
            )
        ) {
            ThunderstormEntryStore.shared.setHidden(!hides, for: entryID, title: title)
        }
    }

    /// ⌘K "Set Alias…": a glass dialog with one field. Empty removes the
    /// alias; one another entry has asks before moving it here.
    func presentAliasEditor(for result: ThunderstormSearchResult) {
        guard let entryID = result.entryID else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Alias for \(result.title)")
        alert.informativeText = String(localized: "Type it to put this first. Leave it empty to remove it.")
        alert.alertStyle = .informational
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = ThunderstormEntryStore.shared.alias(for: entryID) ?? ""
        field.placeholderString = String(localized: "Alias")
        field.lineBreakMode = .byTruncatingTail
        alert.accessoryView = field

        let title = result.title
        DroppyNativeAlert.present(alert, for: hostWindow) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.assignAlias(field.stringValue, to: entryID, title: title)
        }
    }

    private func assignAlias(_ alias: String, to entryID: String, title: String, takingOver: Bool = false) {
        let store = ThunderstormEntryStore.shared
        let previous = store.alias(for: entryID) ?? ""
        noteLauncherEntryEdit()
        switch store.setAlias(alias, for: entryID, title: title, takingOver: takingOver) {
        case .conflict(let owner):
            let cleaned = ThunderstormEntryStore.sanitizedAlias(alias)
            let ownerTitle = ThunderstormEntryResolver.title(for: owner)
            Task { @MainActor [weak self] in
                let moves = await DroppyNativeAlert.confirm(
                    title: String(localized: "\(ownerTitle) already uses “\(cleaned)”"),
                    message: String(localized: "Move the alias to \(title)?"),
                    actionButtonTitle: String(localized: "Move"),
                    style: .informational
                )
                guard moves else { return }
                self?.assignAlias(cleaned, to: entryID, title: title, takingOver: true)
            }
        case .assigned:
            let cleaned = ThunderstormEntryStore.sanitizedAlias(alias)
            HapticFeedback.tap()
            showEntryFeedback(
                ThunderstormEntryFeedback(
                    message: String(localized: "Alias set to “\(cleaned)”"),
                    symbolName: "character.textbox",
                    undoTitle: String(localized: "Undo")
                )
            ) {
                ThunderstormEntryStore.shared.setAlias(previous, for: entryID, title: title)
            }
        case .removed:
            showEntryFeedback(
                ThunderstormEntryFeedback(
                    message: String(localized: "Alias removed"),
                    symbolName: "character.textbox",
                    undoTitle: String(localized: "Undo")
                )
            ) {
                ThunderstormEntryStore.shared.setAlias(previous, for: entryID, title: title)
            }
        case .unchanged:
            break
        }
    }

    /// Whether the launcher learned anything about this row to forget.
    func hasLearnedRanking(for result: ThunderstormSearchResult) -> Bool {
        usageStore.hasLearned(for: result.learnedRankingIdentifiers)
    }

    /// ⌘K "Reset Ranking": forgets how often and after which queries this
    /// row was opened.
    func resetRanking(for result: ThunderstormSearchResult) {
        usageStore.forget(identifiers: result.learnedRankingIdentifiers)
        showEntryFeedback(
            ThunderstormEntryFeedback(
                message: String(localized: "Ranking reset"),
                symbolName: "arrow.counterclockwise",
                undoTitle: nil
            )
        )
        refreshForEntryChange(userInitiated: true)
    }

    /// The pill's Undo.
    func undoEntryFeedback() {
        let undo = entryFeedbackUndo
        dismissEntryFeedback()
        if undo != nil { noteLauncherEntryEdit() }
        undo?()
    }

    /// The launcher is about to change an entry for the user: the change
    /// notification that follows is theirs (`isLaunchersOwnEntryChange`).
    private func noteLauncherEntryEdit() {
        launcherEntryEditUptime = ProcessInfo.processInfo.systemUptime
    }

    /// Whether the entry change being answered is one the launcher just made
    /// for the user, rather than one from elsewhere.
    private var isLaunchersOwnEntryChange: Bool {
        guard let launcherEntryEditUptime else { return false }
        return ProcessInfo.processInfo.systemUptime - launcherEntryEditUptime < Self.launcherEntryEditWindow
    }

    func dismissEntryFeedback() {
        entryFeedbackTask?.cancel()
        entryFeedbackTask = nil
        entryFeedbackUndo = nil
        if entryFeedback != nil { entryFeedback = nil }
    }

    private func showEntryFeedback(_ feedback: ThunderstormEntryFeedback, undo: (@MainActor () -> Void)? = nil) {
        entryFeedbackTask?.cancel()
        entryFeedback = feedback
        ThunderstormAccessibility.announce(feedback.message)
        entryFeedbackUndo = feedback.undoTitle == nil ? nil : undo
        entryFeedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.entryFeedbackNanoseconds)
            guard let self, !Task.isCancelled, self.entryFeedback?.id == feedback.id else { return }
            self.entryFeedbackTask = nil
            self.entryFeedbackUndo = nil
            self.entryFeedback = nil
        }
    }

    /// An alias, a hidden entry, a section or an exclusion changed: the idle
    /// listing is rebuilt, or the query searched again, unless something
    /// other than the list is on screen. `userInitiated` is the user's own
    /// change, made in the launcher; anything else never moves a visible
    /// idle listing's rows (`refreshIdleListingAfterFavoritesChange`).
    private func refreshForEntryChange(userInitiated: Bool) {
        guard hostContext == .thunderstorm else { return }
        guard isPresentationActive else {
            // Hidden: the listing the next open shows is rebuilt now.
            scheduleIdleListingRefresh()
            return
        }
        // Out of date for the next time the field empties.
        idleListingBuiltAt = nil
        guard extensionSession == nil,
              mode == .search, !isInEmojiMode, !isPresentingIntegration, !isPresentingWebResult,
              browserFolderURL == nil else { return }
        if isShowingIdleListing {
            refreshIdleListingAfterFavoritesChange(userInitiated: userInitiated)
        } else if !trimmedQuery.isEmpty, resolvedPathContextValue == nil {
            handleQueryChange(from: query)
        }
    }

    /// A library provider whose rows arrive after the query ran (notes
    /// searched in full off the main thread, a menu bar or window read)
    /// asks for the query again, under the same guards as an entry change.
    /// The highlight stays on the row it is on: rows that arrive late join
    /// the list without taking it, as long as that row is still there.
    ///
    /// Never for a typed path: no library row answers one, and searching
    /// again would restart the path's lookup, behind a share that may be
    /// stalled.
    func refreshForLateLibraryResults() {
        guard !isTypingFolderPath else { return }
        if let selectedItemID, !isShowingIdleListing, !trimmedQuery.isEmpty {
            lateRowsHighlight = (query, selectedItemID, Set(results.map(\.id)))
        }
        refreshForEntryChange(userInitiated: false)
    }

    // MARK: - Actions menu

    /// Every action the ⌘K menu offers for `result`, in menu order. The
    /// primary action leads, file actions follow, and the destructive ones
    /// close the list.
    func actionMenuItems(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        var items: [ThunderstormMenuItem] = []
        let primarySymbol: String = result.kind == .app || result.kind == .command
            ? "list.dash.header.rectangle"
            : "list.bullet.rectangle"
        items.append(ThunderstormMenuItem(
            id: "open",
            title: result.openVerb,
            symbolName: primarySymbol,
            shortcut: ["↵"]
        ) { [weak self] in
            self?.deferViewUpdateAction { $0.open(result: result) }
        })
        if result.supportsBrowseInPlace {
            items.append(ThunderstormMenuItem(
                id: "browse",
                title: String(localized: "Browse Folder"),
                symbolName: "arrow.right",
                shortcut: ["→"]
            ) { [weak self] in
                self?.browse(result: result)
            })
        }
        if let url = result.url, url.isFileURL {
            items.append(ThunderstormMenuItem(
                id: "reveal",
                title: String(localized: "Show in Finder"),
                symbolName: "folder",
                shortcut: ["⌘", "↵"]
            ) { [weak self] in
                self?.revealInFinder(result: result)
            })
            items.append(ThunderstormMenuItem(
                id: "copyPath",
                title: String(localized: "Copy Path"),
                symbolName: "link"
            ) { [weak self] in
                self?.copyPath(of: result)
            })
            items.append(ThunderstormMenuItem(
                id: "quickLook",
                title: String(localized: "Quick Look"),
                symbolName: "eye",
                shortcut: ["⌘", "Y"]
            ) {
                ThunderstormQuickLook.shared.toggle(url)
            })
            items.append(ThunderstormMenuItem(
                id: "copyName",
                title: String(localized: "Copy Name"),
                symbolName: "character.cursor.ibeam"
            ) {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(url.lastPathComponent, forType: .string)
                HapticFeedback.copy()
            })
        }
        items += ThunderstormRowActions.items(at: .primary, for: result, model: self)
        if canFavorite(result) {
            let isFavorite = isFavorite(result)
            items.append(ThunderstormMenuItem(
                id: "favorite",
                title: isFavorite
                    ? String(localized: "Remove from Favorites")
                    : String(localized: "Add to Favorites"),
                symbolName: isFavorite ? "star.slash" : "star",
                startsSection: true,
                shortcut: ["⇧", "⌘", "F"]
            ) { [weak self] in
                self?.toggleFavorite(result)
            })
            let visibleFavorites = visibleFavoriteKeys
            if let key = ThunderstormFavoritesStore.key(of: result),
               let index = visibleFavorites.firstIndex(of: key) {
                if index > 0 {
                    items.append(ThunderstormMenuItem(
                        id: "favoriteUp",
                        title: String(localized: "Move Favorite Up"),
                        symbolName: "arrow.up",
                        shortcut: ["⌥", "⌘", "↑"]
                    ) { [weak self] in
                        self?.moveFavorite(result, by: -1)
                    })
                }
                if index < visibleFavorites.count - 1 {
                    items.append(ThunderstormMenuItem(
                        id: "favoriteDown",
                        title: String(localized: "Move Favorite Down"),
                        symbolName: "arrow.down",
                        shortcut: ["⌥", "⌘", "↓"]
                    ) { [weak self] in
                        self?.moveFavorite(result, by: 1)
                    })
                }
            }
        }
        if let entryID = result.entryID {
            let store = ThunderstormEntryStore.shared
            items.append(ThunderstormMenuItem(
                id: "alias",
                title: store.alias(for: entryID) == nil
                    ? String(localized: "Set Alias…")
                    : String(localized: "Change Alias…"),
                symbolName: "character.textbox",
                startsSection: !canFavorite(result)
            ) { [weak self] in
                self?.presentAliasEditor(for: result)
            })
            let isHidden = store.isHidden(entryID)
            items.append(ThunderstormMenuItem(
                id: "hide",
                title: isHidden
                    ? String(localized: "Show in Search")
                    : String(localized: "Hide from Search"),
                symbolName: isHidden ? "eye" : "eye.slash",
                shortcut: ["⇧", "⌘", "H"]
            ) { [weak self] in
                self?.toggleHiddenFromSearch(result)
            })
        }
        if hasLearnedRanking(for: result) {
            items.append(ThunderstormMenuItem(
                id: "resetRanking",
                title: String(localized: "Reset Ranking"),
                symbolName: "arrow.counterclockwise",
                startsSection: result.entryID == nil
            ) { [weak self] in
                self?.resetRanking(for: result)
            })
        }
        items += ThunderstormRowActions.items(at: .entry, for: result, model: self)
        if result.supportsSecondaryActions {
            for (offset, action) in ThunderstormResultAction.allCases.enumerated() {
                items.append(ThunderstormMenuItem(
                    id: "action:\(action.rawValue)",
                    title: action.menuTitle,
                    symbolName: action.symbolName,
                    startsSection: offset == 0
                ) { [weak self] in
                    self?.perform(action, on: result)
                })
            }
            if let url = result.url, url.isFileURL {
                items.append(ThunderstormMenuItem(
                    id: "duplicate",
                    title: String(localized: "Duplicate"),
                    symbolName: "plus.square.on.square",
                    startsSection: true
                ) { [weak self] in
                    self?.duplicate(result: result)
                })
                items.append(ThunderstormMenuItem(
                    id: "rename",
                    title: String(localized: "Rename…"),
                    symbolName: "pencil"
                ) { [weak self] in
                    self?.renameRequest = ThunderstormRenameRequest(
                        resultID: result.id,
                        initialName: url.lastPathComponent
                    )
                })
                items.append(ThunderstormMenuItem(
                    id: "compress",
                    title: String(localized: "Compress"),
                    symbolName: "doc.zipper"
                ) { [weak self] in
                    self?.compress(result: result)
                })
                // Convert, compress, resize and the rest, in Transform's
                // window, with the file already in it.
                items.append(ThunderstormMenuItem(
                    id: "transform",
                    title: "Transform…",
                    symbolName: TransformSymbol.name
                ) { [weak self] in
                    self?.closeHostWindow()
                    TransformWindowController.shared.present(urls: [url])
                })
                items.append(ThunderstormMenuItem(
                    id: "trash",
                    title: String(localized: "Move to Trash"),
                    symbolName: "trash",
                    startsSection: true,
                    isDestructive: true
                ) { [weak self] in
                    self?.moveToTrash(result: result)
                })
            }
        }
        items += ThunderstormRowActions.items(at: .secondary, for: result, model: self)
        if result.quitBundleIdentifier != nil {
            items.append(ThunderstormMenuItem(
                id: "quit",
                title: String(localized: "Quit Application"),
                symbolName: "power",
                startsSection: true,
                isDestructive: true
            ) { [weak self] in
                self?.deferViewUpdateAction { $0.open(result: result) }
            })
        }
        items += ThunderstormRowActions.items(at: .destructive, for: result, model: self)
        let suppressed = ThunderstormRowActions.suppressedIDs(for: result)
        if !suppressed.isEmpty {
            items.removeAll { suppressed.contains($0.id) }
        }
        return items
    }

    /// The footer menu circle's rows: the launcher's own places.
    /// The footer's app menu: the droplet list, then the two settings rows,
    /// then Recenter once the launcher has been dragged away from the centre.
    /// The emoji picker is not here; it has its own trigger in the field.
    var appMenuItems: [ThunderstormMenuItem] {
        var items: [ThunderstormMenuItem] = []
        items.append(ThunderstormMenuItem(
            id: "droplets",
            title: String(localized: "Droplets"),
            symbolName: "drop"
        ) { [weak self] in
            self?.presentDropletsLibrary()
        })
        items.append(ThunderstormMenuItem(
            id: "thunderstormSettings",
            title: String(localized: "Vela Settings…"),
            symbolName: "slider.horizontal.3",
            startsSection: true
        ) { [weak self] in
            self?.presentIntegration(id: "settings:thunderstorm")
        })
        items.append(ThunderstormMenuItem(
            id: "droppySettings",
            title: String(localized: "Allie Settings…"),
            symbolName: "gearshape"
        ) { [weak self] in
            // The same door the "Droppy Settings" search result opens: the
            // Settings window itself, with the launcher out of the way.
            guard let self else { return }
            AppDelegate.openVelaSettings()
            self.closeHostWindow()
        })
        // Only once the launcher has been dragged somewhere else.
        if hostContext == .thunderstorm, ThunderstormPlacement.isCustom {
            items.append(ThunderstormMenuItem(
                id: "recenter",
                title: String(localized: "Recenter"),
                symbolName: "rectangle.center.inset.filled",
                startsSection: true
            ) {
                ThunderstormWindowController.shared.recenter()
            })
        }
        return items
    }

    /// The droplet list as a sub-screen of the launcher, the same screen the
    /// "Show All Droplets" result opens.
    func presentDropletsLibrary() {
        presentIntegration(id: "builtin-settings:droplets-library")
    }

    /// The ⌘K actions for a row of the droplet list: open its settings,
    /// then install or remove it.
    func actionMenuItems(forLibraryItem item: ThunderstormDropletLibraryItem) -> [ThunderstormMenuItem] {
        let installer = ThunderstormDropletInstaller.shared
        var items: [ThunderstormMenuItem] = []
        items.append(ThunderstormMenuItem(
            id: "openSettings",
            title: String(localized: "Open Droplet"),
            symbolName: "list.bullet.rectangle",
            shortcut: ["↵"]
        ) { [weak self] in
            self?.presentIntegration(id: "settings:\(item.extensionType.rawValue)")
        })
        items.append(ThunderstormMenuItem(
            id: item.isInstalled ? "remove" : "install",
            title: item.isInstalled ? String(localized: "Remove Droplet") : String(localized: "Install Droplet"),
            symbolName: item.isInstalled ? "trash" : "arrow.down.circle",
            startsSection: true,
            isDestructive: item.isInstalled,
            isEnabled: !installer.areActionsLocked
        ) {
            Task { await installer.toggleInstallation(for: item) }
        })
        return items
    }

    func copyPath(of result: ThunderstormSearchResult) {
        guard let url = result.url, url.isFileURL else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.path, forType: .string)
        HapticFeedback.copy()
    }

    /// The answer line under a web search row (Fallbacks and web): only for
    /// the highlighted row, never for rows nobody reached, and only while
    /// "Answers as you type" is on (`ThunderstormWebSettings`), so by
    /// default nothing typed leaves the Mac until a web row is opened.
    /// Runs again whenever the highlight moves and after the last wave.
    private func scheduleGooglePreviewEnrichmentIfNeeded() {
        googlePreviewTask?.cancel()
        googlePreviewTask = nil

        guard ThunderstormWebSettings.looksUpAnswersWhileTyping,
              !isShowingIdleListing,
              browserFolderURL == nil, resolvedPathContextValue == nil,
              let googleResult = selectedResult,
              let googleQuery = webIntentEngine.googleSearchQuery(for: googleResult) else {
            return
        }

        let searchText = trimmedQuery
        let generation = searchGeneration
        let normalizedQuery = ThunderstormStringUtilities.normalized(googleQuery)
            .lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)

        googlePreviewTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // A highlight only passing through on its way down the list
            // sends nothing; one already answered shows at once.
            if self.googleSearchPreviewService.cachedPreview(for: googleQuery) == nil {
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
            }
            let preview = await self.googleSearchPreviewService.preview(for: googleQuery)
            guard !Task.isCancelled,
                  let preview,
                  self.searchGeneration == generation,
                  self.trimmedQuery == searchText else {
                return
            }

            self.applyGooglePreview(preview, normalizedQuery: normalizedQuery)
        }
    }

    private func applyGooglePreview(
        _ preview: ThunderstormGoogleSearchPreviewService.Preview,
        normalizedQuery: String
    ) {
        guard let resultIndex = results.firstIndex(where: {
            webIntentEngine.matchesGoogleSearchResult($0, normalizedQuery: normalizedQuery)
        }) else {
            return
        }

        let summaryLine = summarizedGooglePreviewLine(from: preview)
        guard summaryLine.isEmpty == false,
              results[resultIndex].subtitle != summaryLine else {
            return
        }

        results[resultIndex] = results[resultIndex].replacing(subtitle: summaryLine)
    }

    private func summarizedGooglePreviewLine(
        from preview: ThunderstormGoogleSearchPreviewService.Preview
    ) -> String {
        let headline = preview.headline.trimmingCharacters(in: .whitespacesAndNewlines)
        let snippet = preview.snippet.trimmingCharacters(in: .whitespacesAndNewlines)

        let combined: String
        if headline.isEmpty {
            combined = snippet
        } else if snippet.isEmpty || snippet.localizedCaseInsensitiveContains(headline) {
            combined = headline
        } else {
            combined = "\(headline) — \(snippet)"
        }

        guard combined.isEmpty == false else { return "" }
        guard combined.count > 150 else { return combined }

        let cutoffIndex = combined.index(combined.startIndex, offsetBy: 147)
        return String(combined[..<cutoffIndex]).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }

    func selectNextResult() {
        guard !isPresentingIntegration || isPresentingDropletsLibrary else { return }
        moveSelection(by: 1)
    }

    func selectPreviousResult() {
        guard !isPresentingIntegration || isPresentingDropletsLibrary else { return }
        moveSelection(by: -1)
    }

    /// One arrow-key step through the visible rows.
    ///
    /// This used to go through `activeItemIDs()`, which materializes an id for
    /// every row. Inside a folder that is one array allocation plus one string
    /// retain per file, per keypress — a few thousand of each while holding an
    /// arrow key down a large folder, all on the main thread between the press
    /// and the highlight moving. The step only ever needs a count, an index and
    /// one id, so it now reads those directly off whichever list is on screen.
    private func moveSelection(by offset: Int) {
        let count = activeItemCount
        guard count > 0 else { return }

        let targetIndex: Int
        if let selectedItemID, let currentIndex = activeItemIndex(of: selectedItemID) {
            targetIndex = min(max(currentIndex + offset, 0), count - 1)
        } else {
            // No highlight to step from: both directions land on the first row,
            // exactly as the id-array version did.
            targetIndex = 0
        }

        guard let targetItemID = activeItemID(at: targetIndex) else { return }
        deferViewStateMutation {
            $0.claimSelectionForUser()
            // Held at either end of the list, every repeat lands on the row
            // already highlighted: a published write of the same value still
            // re-renders the whole launcher, so it is skipped.
            if $0.selectedItemID != targetItemID { $0.selectedItemID = targetItemID }
        }
    }

    func selectItem(withID id: String) {
        deferViewStateMutation {
            $0.claimSelectionForUser()
            if $0.selectedItemID != id { $0.selectedItemID = id }
        }
    }

    // MARK: - Quick open (⌘1 to ⌘0)

    /// How many rows answer to a number key: ⌘1 through ⌘9, then ⌘0 for
    /// the tenth, the way the Dock and Safari's tabs count.
    static let quickOpenSlotCount = 10

    /// The key that opens a slot, counted from zero: "1" to "9", then "0".
    static func quickOpenKey(for slot: Int) -> Character {
        slot == 9 ? "0" : Character(String(slot + 1))
    }

    /// The search result a number key opens: one of the first ten rows of
    /// the list on screen. Nil while another surface has taken the list's
    /// place (the emoji grid, a web result, an integration, the droplet
    /// library), since its rows are not these.
    func quickOpenResult(at slot: Int) -> ThunderstormSearchResult? {
        guard mode == .search,
              !isInEmojiMode,
              !isPresentingIntegration,
              !isPresentingWebResult,
              results.indices.contains(slot) else { return nil }
        return results[slot]
    }

    /// Whether any number key does something right now.
    var hasQuickOpenTargets: Bool {
        quickOpenResult(at: 0) != nil
    }

    /// The tag a search row wears, "⌘1" to "⌘0", for the first ten rows.
    func quickOpenHint(forResultID id: String) -> String? {
        guard let slot = results.prefix(Self.quickOpenSlotCount).firstIndex(where: { $0.id == id }),
              quickOpenResult(at: slot) != nil else { return nil }
        return "⌘" + String(Self.quickOpenKey(for: slot))
    }

    /// ⌘1 to ⌘0: open the row in that slot straight away, whatever is
    /// selected, exactly as Return would open it once selected.
    func quickOpen(slot: Int) {
        guard let result = quickOpenResult(at: slot) else { return }
        // A number key is muscle memory for a position, not a choice
        // among matches: it does not teach the ranking.
        deferViewUpdateAction { $0.open(result: result, teachesRanking: false) }
    }

    func openSelectedResult() {
        if isPresentingDropletsLibrary {
            openSelectedDropletLibrarySettings()
            return
        }

        guard !isPresentingWebResult else { return }
        guard !isPresentingIntegration else { return }

        guard let selectedResult else { return }
        deferViewUpdateAction { $0.open(result: selectedResult) }
    }

    func open(result: ThunderstormSearchResult, teachesRanking: Bool = true) {
        // A calculator row with no answer to copy: nothing to open, nothing
        // to learn, and the launcher stays as it is.
        if result.isUnansweredUtility {
            HapticFeedback.error()
            return
        }
        // Fallback rows, the Open in Browser row and web rows set to open
        // the browser (Fallbacks and web) teach and open on their own.
        if ThunderstormFallbacks.open(result, in: self, teachesRanking: teachesRanking) { return }
        if teachesRanking {
            usageStore.recordSelection(for: result.id, query: trimmedQuery.isEmpty ? nil : trimmedQuery)
        }

        // Clipboard in the launcher: Return on a clipboard entry pastes it,
        // or copies it with "Return copies clipboard items" on, whatever
        // kind of entry it is (a text entry used to be copied as an answer).
        if case .clipboard(let id) = result.dropletItemKind {
            ThunderstormClipboardActions.performReturn(onItemID: id)
            return
        }

        if let utilityCopyText = result.utilityCopyText {
            ThunderstormCalculatorHistory.shared.record(expression: trimmedQuery, answer: utilityCopyText)
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(utilityCopyText, forType: .string)
            HapticFeedback.copy()
            closeHostWindow()
            return
        }

        if let dropletItemKind = result.dropletItemKind {
            switch dropletItemKind {
            case .clipboard:
                // Answered above.
                return
            case .ocr(let id):
                if let item = OCRHistoryStore.shared.items.first(where: { $0.id == id }) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.plainText, forType: .string)
                    HapticFeedback.copy()
                    closeHostWindow()
                    return
                }
            case .voiceRecording(let url):
                ThunderstormWindowController.shared.dismissForExternalAction {
                    NSWorkspace.shared.open(url)
                }
                return
            case .voiceTranscript(let text):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                HapticFeedback.copy()
                closeHostWindow()
                return
            case .note(let id):
                QuickNotesManager.shared.openNote(id: id)
                presentIntegration(id: "widget:notes")
                return
            case .obsidianNote(let id):
                ObsidianVaultNotesManager.shared.openNoteID = id
                presentIntegration(id: "widget:obsidian")
                return
            // Opens the Tasks and Calendar surface and nothing else. This used
            // to toggle the task's completion on the way in, which marked the
            // real Apple Reminder complete (or reopened a completed one) for
            // anyone who pressed Return on a task just to look at it, twice in
            // a row flipping it back with no explanation — under a row whose
            // action label reads "Open".
            case .task:
                presentIntegration(id: "widget:tasksCalendar")
                return
            case .calendarEvent:
                presentIntegration(id: "widget:tasksCalendar")
                return
            case .shelfItem(let url):
                ThunderstormWindowController.shared.dismissForExternalAction {
                    Self.openExternalURL(url, isApplication: false, addsToRecentDocuments: true)
                }
                return
            case .dropletAction(let raw):
                if let extensionType = ExtensionType(rawValue: raw) {
                    ThunderstormExtensionDetailFactory.performPrimaryAction(for: extensionType)
                }
                closeHostWindow()
                return
            }
        }

        if result.kind == .web, let url = result.url {
            presentWebResult(
                ThunderstormWebPresentation(
                    id: result.id,
                    initialURL: url,
                    initialTitle: result.title,
                    query: webIntentEngine.googleSearchQuery(for: result)
                )
            )
            return
        }

        if let integrationID = result.integrationID {
            if integrationCatalog.descriptor(for: integrationID)?.builtInSettingsKind == .droppyApp {
                AppDelegate.openVelaSettings()
                closeHostWindow()
                return
            }

            presentIntegration(id: integrationID)
            return
        }

        if let settingsSearchEntryID = result.settingsSearchEntryID,
           let category = ThunderstormSettingsPages.category(forSearchAnchor: settingsSearchEntryID) {
            AppDelegate.openVelaSettingsPage(pageID: category.id, title: category.title)
            closeHostWindow()
            return
        }

        if let quitBundleIdentifier = result.quitBundleIdentifier {
            NSRunningApplication.runningApplications(withBundleIdentifier: quitBundleIdentifier)
                .forEach { $0.terminate() }
            closeHostWindow()
            return
        }

        if let commandID = result.commandID {
            // A pinned quicklink or script that takes an argument waits for
            // it, as its hotkey does, instead of running with nothing. Opened
            // by its whole alias, it waits behind the alias ("g " then the
            // search), which the entry pass turns into its argument row.
            if isShowingIdleListing,
               let prefill = ThunderstormCommandHotkeys.shared.argumentPrefill(for: commandID) {
                query = prefill
                return
            }
            if let entryID = result.entryID,
               let alias = ThunderstormEntryStore.shared.alias(for: entryID),
               ThunderstormStringUtilities.normalized(alias) == ThunderstormStringUtilities.normalized(trimmedQuery),
               ThunderstormCommandHotkeys.shared.argumentPrefill(for: commandID) != nil {
                query = alias + " "
                return
            }
            // A library command that opens a screen of its own runs with the
            // panel up (`ThunderstormPanelCommands`).
            if let inPanel = ThunderstormPanelCommands.action(for: commandID) {
                inPanel()
                return
            }
            if let (installedExtension, command) = ThunderstormExtensionCommandProvider.shared.resolve(commandID) {
                openExtensionCommand(installedExtension, command)
                return
            }
            guard commandCatalog.execute(commandID: commandID) else { return }
            return
        }

        switch result.command {
        case .openDroppySettings:
            AppDelegate.openVelaSettings()
        case .none:
            guard let url = result.url else { return }
            let isApplication = result.kind == .app
            let addsToRecentDocuments = url.isFileURL
                && result.kind != .app
                && result.kind != .settings

            // Fully retire the always-on-top launcher before asking Launch
            // Services to open the target. Gatekeeper owns any first-open
            // confirmation and can now present it in front of Droppy.
            ThunderstormWindowController.shared.dismissForExternalAction {
                Self.openExternalURL(
                    url,
                    isApplication: isApplication,
                    addsToRecentDocuments: addsToRecentDocuments
                )
            }
            return
        }

        closeHostWindow()
    }

    func browse(result: ThunderstormSearchResult) {
        deferViewStateMutation { model in
            model.performBrowse(result: result)
        }
    }

    private func performBrowse(result: ThunderstormSearchResult) {
        guard !isPresentingWebResult,
              !isPresentingIntegration,
              result.supportsBrowseInPlace,
              let url = result.url else { return }

        let standardizedURL = url.standardizedFileURL
        guard browserFolderURL != standardizedURL else { return }
        if let browserFolderURL {
            let currentFolderURL = browserFolderURL.standardizedFileURL
            if currentFolderURL != standardizedURL {
                browserFolderStack.append(currentFolderURL)
            }
        } else {
            browserFolderStack.removeAll()
        }

        browserFolderURL = standardizedURL
        // This already runs outside the view update. Clear the filter before
        // starting the listing and invalidate its queued query callback so
        // entering a folder produces one unfiltered read, not two racing reads.
        query = ""
        queryChangeGeneration += 1
        clearResolvedPathContextValue()
        releaseSelectionToRanking()
        selectedItemID = nil
        debounceTask?.cancel()
        searchService.cancel()
        googlePreviewTask?.cancel()
        googlePreviewTask = nil
        searchGeneration = UUID()
        endSearchIndicator()
        scheduleFolderResultsRefresh(immediate: true)
    }

    func perform(_ action: ThunderstormResultAction, on result: ThunderstormSearchResult) {
        guard result.supportsSecondaryActions, let url = result.url else { return }

        switch action {
        case .addToBasket:
            FloatingBasketWindowController.addItemsFromExternalSource([url])
        case .addToShelf:
            DroppyState.shared.addItems(from: [url])
        case .copyToClipboard:
            DroppedItem(url: url).copyToClipboard()
            HapticFeedback.copy()
        }

        closeHostWindow()
    }

    func revealInFinder(result: ThunderstormSearchResult) {
        guard let url = result.url, url.isFileURL else { return }
        usageStore.recordSelection(for: result.id)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        closeHostWindow()
    }

    /// A zip beside the original, the way Finder's Compress names it.
    func compress(result: ThunderstormSearchResult) {
        guard let url = result.url, url.isFileURL else { return }
        let proposed = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".zip")
        let destination = FileManager.default.fileExists(atPath: proposed.path)
            ? FileManager.default.uniqueDestinationURL(for: proposed)
            : proposed
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", url.path, destination.path]
        process.terminationHandler = { [weak self] finished in
            let succeeded = finished.terminationStatus == 0
            DispatchQueue.main.async {
                guard let self else { return }
                guard succeeded else {
                    NSSound.beep()
                    return
                }
                self.selectedItemID = "url:\(destination.standardizedFileURL.path)"
                self.scheduleFolderResultsRefresh(immediate: true)
            }
        }
        do {
            try process.run()
        } catch {
            NSSound.beep()
        }
    }

    /// Recoverable from the Trash, so no confirmation, like Finder's ⌘⌫;
    /// the pill that confirms it puts it back (`ThunderstormFileOperations`).
    func moveToTrash(result: ThunderstormSearchResult) {
        guard let url = result.url, url.isFileURL else { return }
        NSWorkspace.shared.recycle([url]) { [weak self] trashedURLs, error in
            let trashedURL = trashedURLs[url]
            DispatchQueue.main.async {
                guard let self else { return }
                if error != nil {
                    NSSound.beep()
                    return
                }
                self.results.removeAll { $0.id == result.id }
                self.scheduleFolderResultsRefresh(immediate: true)
                ThunderstormFileOperations.offerUndo(trashed: trashedURL, original: url) { [weak self] in
                    self?.scheduleFolderResultsRefresh(immediate: true)
                }
            }
        }
    }

    func duplicate(result: ThunderstormSearchResult) {
        guard let url = result.url, url.isFileURL else { return }

        let destination = FileManager.default.uniqueDestinationURL(for: url)
        do {
            try FileManager.default.copyItem(at: url, to: destination)
        } catch {
            NSSound.beep()
            return
        }

        // Pre-select the copy so the animated list insertion lands focused on it.
        selectedItemID = "url:\(destination.standardizedFileURL.path)"
        HapticFeedback.copy()
        scheduleFolderResultsRefresh(immediate: true)
    }

    func rename(result: ThunderstormSearchResult, to newName: String) {
        guard let url = result.url, url.isFileURL else { return }
        completeRename(of: url, to: newName)
    }

    private func completeRename(of url: URL, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..",
              !trimmed.contains("/"), !trimmed.contains(":") else { return }

        // Preserve the original extension when the user types a bare name,
        // matching the shelf's rename behavior.
        var finalName = trimmed
        let originalExtension = url.pathExtension
        if !originalExtension.isEmpty,
           (finalName as NSString).pathExtension.isEmpty {
            finalName += ".\(originalExtension)"
        }
        guard finalName != url.lastPathComponent else { return }

        let proposed = url.deletingLastPathComponent().appendingPathComponent(finalName)
        let destination = FileManager.default.uniqueDestinationURL(for: proposed)
        do {
            try FileManager.default.moveItem(at: url, to: destination)
        } catch {
            NSSound.beep()
            return
        }

        selectedItemID = "url:\(destination.standardizedFileURL.path)"
        scheduleFolderResultsRefresh(immediate: true)
    }

    func refreshDropletLibraryItems() {
        guard isPresentingDropletsLibrary else { return }

        let previousSelectionID = selectedItemID
        let updatedItems = makeDropletLibraryItems()
        let resolvedSelectionID: String?

        if let previousSelectionID,
           updatedItems.contains(where: { $0.id == previousSelectionID }) {
            resolvedSelectionID = previousSelectionID
        } else {
            resolvedSelectionID = updatedItems.first?.id
        }

        guard updatedItems != dropletLibraryItems || resolvedSelectionID != selectedItemID else {
            return
        }

        dropletLibraryItems = updatedItems
        selectedItemID = resolvedSelectionID
        updatePanelHeight()
        ThunderstormDiagnostics.log("library refreshed items=\(updatedItems.count) selection=\(resolvedSelectionID ?? "nil")")
    }

    func openSelectedDropletLibrarySettings() {
        guard let selectedDropletLibraryItem else { return }
        presentIntegration(id: "settings:\(selectedDropletLibraryItem.extensionType.rawValue)")
    }

    func presentWebResult(_ presentation: ThunderstormWebPresentation) {
        activeWebPresentation = presentation
        activeIntegrationID = nil
        integrationNavigationStack.removeAll()
        activeIntegrationMeasuredHeight = nil
        dropletLibraryItems = []
        updatePanelHeight()
    }

    func dismissWebResult() {
        guard activeWebPresentation != nil else { return }
        activeWebPresentation = nil
        reselectAfterResultsUpdate()
        updatePanelHeight()
    }

    // MARK: - Extension commands

    /// Runs an installed extension's command inside the launcher, with the
    /// arguments, context and fallback text `options` carries. A command
    /// that still needs its runtime or a required preference opens its page
    /// in Settings instead; a menu bar command goes to the menu bar.
    func openExtensionCommand(
        _ installedExtension: ThunderstormInstalledExtension,
        _ command: ThunderstormExtensionManifest.Command,
        options: ThunderstormExtensionLaunchOptions = ThunderstormExtensionLaunchOptions()
    ) {
        guard hostContext == .thunderstorm else { return }
        if let refusal = ThunderstormExtensionLauncher.refusal(for: installedExtension, command) {
            ThunderstormExtensionLauncher.report(refusal)
            return
        }
        if (command.mode ?? "view") == "menu-bar" {
            closeHostWindow()
            ThunderstormExtensionLauncher.launch(installedExtension, command, options: options)
            return
        }
        let needsSetup = !ThunderstormExtensionRuntime.shared.isReady
            || !ThunderstormExtensionPreferences.missingRequired(for: installedExtension, command: command).isEmpty
        if needsSetup {
            closeHostWindow()
            AppDelegate.openVelaSettingsPage(
                pageID: ThunderstormSettingsPages.extensionPage(installedExtension.id),
                title: installedExtension.title
            )
            return
        }

        extensionSession?.stop()
        let session = ThunderstormExtensionSession(installedExtension: installedExtension, command: command)
        adoptExtensionSession(session)
        // The fallback text is the command's search text from the start.
        if let text = options.fallbackText, !text.isEmpty { query = text }
        // Opening it from the list already taught the ranking
        // (`open(result:)`); a hotkey or a deeplink must not.
        session.start(options)
    }

    /// Puts a command on screen: a new one, or one coming back after it let
    /// go of the launcher for a while (a sign-in in the browser).
    func adoptExtensionSession(_ session: ThunderstormExtensionSession) {
        guard hostContext == .thunderstorm, extensionSession !== session else { return }
        if let current = extensionSession { current.stop() }
        session.onEnd = { [weak self, weak session] ending in
            guard let self, let session, self.extensionSession === session else { return }
            switch ending {
            case .closeWindow:
                self.closeExtensionSession()
                self.closeHostWindow()
            case .popToRoot:
                self.closeExtensionSession()
            }
        }
        // The command set its own search text (`clearSearchBar`, a
        // controlled search bar): the field follows.
        session.onSearchTextReset = { [weak self, weak session] in
            guard let self, let session, self.extensionSession === session,
                  self.query != session.searchText else { return }
            self.query = session.searchText
        }

        activeIntegrationID = nil
        activeWebPresentation = nil
        integrationNavigationStack.removeAll()
        // Cleared before the session is set, so the empty field is not sent
        // to the command as a search.
        if !query.isEmpty { query = "" }
        extensionSession = session
        // One coming back keeps what was typed into it.
        if !session.searchText.isEmpty { query = session.searchText }
        updatePanelHeight()
    }

    /// Leaves the running command for Thunderstorm's own search.
    func closeExtensionSession() {
        guard let session = extensionSession else { return }
        session.stop()
        extensionSession = nil
        if !query.isEmpty {
            query = ""
        } else {
            handleQueryChange(from: "")
        }
        updatePanelHeight()
    }

    /// Escape and ← on an empty field: the command's previous screen, then
    /// Thunderstorm's search.
    func extensionGoBack() {
        guard let session = extensionSession else { return }
        if !session.pop() {
            closeExtensionSession()
        }
    }

    /// The ⌘K menu for the command's highlighted row
    /// (`ThunderstormExtensionMenu.items(for:)`).
    func extensionActionMenuItems() -> [ThunderstormMenuItem] {
        guard let session = extensionSession else { return [] }
        return ThunderstormExtensionMenu.items(for: session)
    }

    func presentIntegration(id: String) {
        let known = integrationCatalog.descriptor(for: id) != nil
        ThunderstormDiagnostics.log("presentIntegration id=\(id) known=\(known) current=\(activeIntegrationID ?? "nil") query=\(query.count)chars")
        guard known else { return }

        if let activeIntegrationID, activeIntegrationID != id {
            if integrationNavigationStack.last?.id == id {
                integrationNavigationStack.removeLast()
            } else {
                integrationNavigationStack.append(
                    IntegrationNavigationState(
                        id: activeIntegrationID,
                        selectedItemID: isPresentingDropletsLibrary ? selectedItemID : nil
                    )
                )
            }
        } else if activeIntegrationID == nil {
            integrationNavigationStack.removeAll()
        }

        activeIntegrationID = id
        activeWebPresentation = nil
        activeIntegrationMeasuredHeight = nil

        if isPresentingDropletsLibrary {
            refreshDropletLibraryItems()
        } else {
            dropletLibraryItems = []
            selectedItemID = nil
            updatePanelHeight()
        }
    }

    func dismissIntegration() {
        guard activeIntegrationID != nil else { return }
        activeIntegrationMeasuredHeight = nil

        if let previousState = integrationNavigationStack.popLast(),
           integrationCatalog.descriptor(for: previousState.id) != nil {
            activeIntegrationID = previousState.id
            selectedItemID = previousState.selectedItemID

            if isPresentingDropletsLibrary {
                refreshDropletLibraryItems()
            } else {
                dropletLibraryItems = []
                updatePanelHeight()
            }
            return
        }

        activeIntegrationID = nil
        dropletLibraryItems = []
        reselectAfterResultsUpdate()
        updatePanelHeight()
    }

    func updateMeasuredHeightForActiveIntegration(_ height: CGFloat, integrationID: String) {
        guard activeIntegrationID == integrationID else { return }
        guard let activeIntegrationDescriptor, activeIntegrationDescriptor.usesMeasuredThunderstormHeight else { return }

        let resolvedHeight = max(120, ceil(height))
        guard activeIntegrationMeasuredHeight != resolvedHeight else { return }

        activeIntegrationMeasuredHeight = resolvedHeight
        updatePanelHeight()
    }

    func goToParentFolder() {
        deferViewStateMutation { model in
            model.performGoToParentFolder()
        }
    }

    private func performGoToParentFolder() {
        guard browserFolderURL != nil else { return }
        debounceTask?.cancel()
        searchGeneration = UUID()
        endSearchIndicator()

        if let previousFolderURL = browserFolderStack.popLast() {
            self.browserFolderURL = previousFolderURL
            query = ""
            queryChangeGeneration += 1
            releaseSelectionToRanking()
            selectedItemID = nil
            scheduleFolderResultsRefresh(immediate: true)
            return
        }

        exitFolderBrowsing()
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The header only reads the resolved snapshot. A stalled network mount
    /// cannot start filesystem work from a view's body or a list refresh.
    private var activeFolderScopeURL: URL? {
        browserFolderURL ?? resolvedPathContextValue?.folderURL
    }

    private func scheduleFolderResultsRefresh(immediate: Bool = false) {
        debounceTask?.cancel()
        let currentGeneration = UUID()
        searchGeneration = currentGeneration
        let requestedQuery = query
        let folderURL = browserFolderURL ?? resolvedPathContextValue?.folderURL
        let folderQuery = browserFolderURL != nil ? trimmedQuery : resolvedPathContextValue?.filter ?? ""
        if folderURL != nil {
            if isShowingIdleListing { isShowingIdleListing = false }
            if idleFavoriteCount != 0 { idleFavoriteCount = 0 }
        }

        debounceTask = Task { @MainActor [weak self] in
            if !immediate {
                try? await Task.sleep(nanoseconds: Self.folderRefreshDelayNanoseconds)
            }
            guard let self, !Task.isCancelled else { return }
            guard self.searchGeneration == currentGeneration, self.query == requestedQuery else { return }
            // Keep loading and completion ordered within this task. A separate
            // run-loop callback could otherwise relight the spinner after a
            // fast listing had already finished.
            self.beginSearchIndicator(for: currentGeneration)
            self.updatePanelHeight()

            guard let folderURL else {
                self.folderListingEmptiness = nil
                if !self.results.isEmpty {
                    self.results = []
                }
                self.selectedItemID = nil
                self.endSearchIndicator()
                self.updatePanelHeight()
                return
            }

            let listing = await self.searchService.browse(folder: folderURL, matching: folderQuery)
            guard !Task.isCancelled else { return }
            guard self.searchGeneration == currentGeneration, self.query == requestedQuery else { return }

            // Record emptiness against the filter this listing actually used.
            self.folderListingEmptiness = listing.emptiness(hasFilter: !folderQuery.isEmpty)
            if self.results != listing.results {
                self.results = listing.results
            }
            self.reselectAfterResultsUpdate()
            self.endSearchIndicator()
            self.updatePanelHeight()
        }
    }

    private func refreshForExtensionStateChange() {
        // A droplet switched on or off moves its pinned pages in or out.
        idleListingInputsChanged(afterNanoseconds: 300_000_000)
        if isPresentingDropletsLibrary {
            refreshDropletLibraryItems()
            return
        }

        if isPresentingIntegration {
            if activeIntegrationDescriptor == nil {
                activeIntegrationID = nil
                dropletLibraryItems = []
                reselectAfterResultsUpdate()
                updatePanelHeight()
            } else {
                updatePanelHeight()
            }
            return
        }

        if isPresentingWebResult {
            updatePanelHeight()
            return
        }

        if browserFolderURL != nil {
            scheduleFolderResultsRefresh(immediate: true)
            return
        }

        guard !trimmedQuery.isEmpty else { return }
        handleQueryChange(from: query)
    }

    private func exitFolderBrowsing() {
        debounceTask?.cancel()
        searchGeneration = UUID()
        browserFolderURL = nil
        browserFolderStack.removeAll()
        clearResolvedPathContextValue()
        folderListingEmptiness = nil
        results = []
        selectedItemID = nil
        endSearchIndicator()
        updatePanelHeight()
    }

    /// Raises the searching affordance on behalf of one search wave, and arms
    /// the watchdog that guarantees it comes back down.
    private func beginSearchIndicator(for generation: UUID) {
        searchingGeneration = generation
        searchIndicatorGraceTask?.cancel()
        if !isSearching {
            searchIndicatorGraceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: Self.searchIndicatorGraceNanoseconds)
                guard let self, !Task.isCancelled else { return }
                guard self.searchingGeneration == generation, !self.isSearching else { return }
                self.isSearching = true
            }
        }

        searchWatchdogTask?.cancel()
        searchWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.searchWatchdogNanoseconds)
            guard let self, !Task.isCancelled else { return }
            // Only this wave's own spinner. A newer wave owns it by then and is
            // running its own watchdog.
            guard self.searchingGeneration == generation else { return }
            // Spotlight, a stalled mount or a wedged daemon can all take longer
            // than anyone will wait. Hand the panel back to whatever rows did
            // arrive rather than spinning over them.
            self.endSearchIndicator()
            self.updatePanelHeight()
        }
    }

    /// Lowers it, from any path — a payload, a mode change, a teardown, or the
    /// watchdog. Idempotent, so the paths that already stack stay correct.
    private func endSearchIndicator() {
        searchingGeneration = nil
        searchIndicatorGraceTask?.cancel()
        searchIndicatorGraceTask = nil
        searchWatchdogTask?.cancel()
        searchWatchdogTask = nil
        if isSearching {
            isSearching = false
        }
    }

    /// Applies a search-stage payload. The rows are set plainly: the view
    /// animates the diff by row identity (new rows blur in, gone rows fade,
    /// the rest hold still), so an enrichment wave never replays the list.
    private func applySearchResults(
        _ ranked: [ThunderstormSearchResult],
        isFinal: Bool
    ) {
        // Fallbacks and web: the fallback rows end every launcher search.
        let composed = composeNamedSection(
            hostContext == .thunderstorm ? ThunderstormFallbacks.appending(to: ranked, query: trimmedQuery) : ranked
        )
        let newResults = composed.results
        composedSections = composed.sections
        if results != newResults {
            results = newResults
        }
        // Clear the searching affordance on the first real paint — Spotlight
        // enrichment (when it still runs) is silent and must not keep the
        // spinner up after rows are already visible.
        if isFinal || !newResults.isEmpty {
            endSearchIndicator()
        }
        reselectAfterResultsUpdate()
        updatePanelHeight()
    }

    /// Who owns the highlight right now: the ranking, or the user.
    private var selectionOwner: ThunderstormSelectionPolicy.SelectionOwner {
        manualSelectionQuery == query ? .user : .ranking
    }

    var isSelectionUserDriven: Bool {
        manualSelectionQuery == query
    }

    /// Hands the highlight to the user for the query he has typed. Called from
    /// every explicit move (arrow keys, clicking a row) so that later result
    /// waves stop re-ranking underneath him.
    private func claimSelectionForUser() {
        manualSelectionQuery = query
    }

    /// Gives the highlight back to the ranking.
    private func releaseSelectionToRanking() {
        manualSelectionQuery = nil
    }

    private func reselectAfterResultsUpdate() {
        guard (!isPresentingIntegration || isPresentingDropletsLibrary),
              !isPresentingWebResult else { return }

        let candidateIDs = activeItemIDs()
        let owner = selectionOwner
        var selection = ThunderstormSelectionPolicy.selection(
            candidateIDs: candidateIDs,
            currentSelectionID: selectedItemID,
            owner: owner
        )
        if let held = lateRowsHighlight {
            if held.query != query {
                lateRowsHighlight = nil
            } else if owner == .ranking, let ranked = selection,
                      !held.earlierIDs.contains(ranked), candidateIDs.contains(held.selectedID) {
                selection = held.selectedID
            }
        }
        if selectedItemID != selection { selectedItemID = selection }
    }

    /// Kept as an array because the selection policy takes one, and
    /// `reselectAfterResultsUpdate` runs once per results wave rather than per
    /// keystroke. Arrow-key stepping goes through the index accessors below
    /// instead, which build nothing.
    private func activeItemIDs() -> [String] {
        switch activeItemList {
        case .none:
            return []
        case .dropletLibrary:
            return dropletLibraryItems.map(\.id)
        case .results:
            return results.map(\.id)
        }
    }

    /// Which list the arrow keys and the selection policy are walking.
    private enum ActiveItemList {
        case none
        case dropletLibrary
        case results
    }

    private var activeItemList: ActiveItemList {
        guard (!isPresentingIntegration || isPresentingDropletsLibrary),
              !isPresentingWebResult else { return .none }
        if isPresentingDropletsLibrary { return .dropletLibrary }
        return .results
    }

    private var activeItemCount: Int {
        switch activeItemList {
        case .none: return 0
        case .dropletLibrary: return dropletLibraryItems.count
        case .results: return results.count
        }
    }

    private func activeItemID(at index: Int) -> String? {
        switch activeItemList {
        case .none:
            return nil
        case .dropletLibrary:
            return dropletLibraryItems.indices.contains(index) ? dropletLibraryItems[index].id : nil
        case .results:
            return results.indices.contains(index) ? results[index].id : nil
        }
    }

    private func activeItemIndex(of id: String) -> Int? {
        switch activeItemList {
        case .none:
            return nil
        case .dropletLibrary:
            return dropletLibraryItems.firstIndex { $0.id == id }
        case .results:
            return results.firstIndex { $0.id == id }
        }
    }

    private func updatePanelHeight() {
        guard showsResults else {
            setPanelHeight(ThunderstormLayout.collapsedHeight)
            return
        }

        // Every list-shaped surface (search results, the idle listing, a
        // folder, the droplet library, the emoji grid) fills the fixed panel
        // and scrolls under the floating bars. Only a surface with a fixed
        // body of its own sizes the panel to that body.
        if activeWebPresentation != nil {
            setPanelHeight(ThunderstormLayout.fixedBodySurfaceHeight(ThunderstormLayout.webResultBodyHeight))
            return
        }

        if let activeIntegrationDescriptor,
           activeIntegrationDescriptor.builtInSettingsKind != .dropletsLibrary {
            let integrationBodyHeight: CGFloat
            if activeIntegrationDescriptor.usesMeasuredThunderstormHeight,
               let activeIntegrationMeasuredHeight {
                integrationBodyHeight = activeIntegrationMeasuredHeight
            } else {
                integrationBodyHeight = activeIntegrationDescriptor.preferredBodyHeight
            }
            setPanelHeight(ThunderstormLayout.fixedBodySurfaceHeight(integrationBodyHeight))
            return
        }

        setPanelHeight(ThunderstormLayout.expandedHeight)
    }

    private func makeDropletLibraryItems() -> [ThunderstormDropletLibraryItem] {
        ExtensionType.allCases
            .filter { extensionType in
                extensionType != .finderServices &&
                ExtensionRegistry.shared.definition(for: extensionType.rawValue) != nil
            }
            .map { extensionType in
                ThunderstormDropletLibraryItem(
                    extensionType: extensionType,
                    isInstalled: extensionType.isInstalledInSystem && !extensionType.isRemoved
                )
            }
            .sorted { lhs, rhs in
                if lhs.isInstalled != rhs.isInstalled {
                    return lhs.isInstalled && !rhs.isInstalled
                }

                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
    }

    private func setQuery(_ newValue: String) {
        deferViewStateMutation { model in
            model.query = newValue
        }
    }

    private func setPanelHeight(_ newHeight: CGFloat) {
        guard abs(panelHeight - newHeight) > Self.panelHeightChangeTolerance else { return }
        deferViewStateMutation { model in
            guard abs(model.panelHeight - newHeight) > Self.panelHeightChangeTolerance else { return }
            model.panelHeight = newHeight
        }
    }

    private func compactPath(_ url: URL) -> String {
        ThunderstormStringUtilities.compactPath(url)
    }

    private func clearResolvedPathContextValue() {
        pathContextTask?.cancel()
        pathContextTask = nil
        if resolvedPathContextValue != nil {
            resolvedPathContextValue = nil
        }
    }

    /// One owner resolves a typed path, publishes its scope, then starts the
    /// matching listing. Blocking filesystem calls use their own serial queue
    /// so a stalled mount cannot occupy the main actor or cooperative pool.
    ///
    /// Which queue is decided from the kernel's mount table, without touching
    /// the path (`ThunderstormMountTable`): a path on this Mac's own disks
    /// never waits behind a network share that stopped answering, and a
    /// lookup on a share gives up after `remotePathLookupDeadline`.
    private func resolveTypedPath(from previousQuery: String) {
        pathContextTask?.cancel()
        searchService.cancel()
        let requestedQuery = query
        let currentQuery = trimmedQuery
        let generation = searchGeneration
        if isShowingIdleListing { isShowingIdleListing = false }
        if idleFavoriteCount != 0 { idleFavoriteCount = 0 }
        beginSearchIndicator(for: generation)
        updatePanelHeight()

        let mount = ThunderstormMountTable.mount(
            containing: NSString(string: currentQuery).expandingTildeInPath
        )
        let lane: ThunderstormPathLookupActivity.Lane = mount.isLocal ? .local : .remote
        let queue = mount.isLocal ? Self.localPathContextQueue : Self.remotePathContextQueue
        let deadline = mount.isLocal
            ? TimeInterval(Self.searchWatchdogNanoseconds) / 1_000_000_000
            : Self.remotePathLookupDeadline
        // Set once the queue reaches this lookup: a deadline that passed
        // before then only means an earlier lookup still holds the queue.
        let reached = ThunderstormLookupReached()

        pathContextTask = Task { @MainActor [weak self] in
            // The outer optional means cancellation or timeout. A completed
            // lookup may itself return nil, meaning this is no folder path.
            let outcome: ThunderstormPathContext?? = await withOffPoolBlockingOperation(
                on: queue,
                deadline: deadline
            ) {
                reached.mark()
                // Noted for the lookups queued behind this one: a share
                // that stops answering parks the queue right here.
                let activity = ThunderstormPathLookupActivity.shared
                activity.begin(lane, mountPoint: mount.mountPoint)
                defer { activity.end(lane) }
                return Self.resolvePathContext(for: currentQuery)
            }

            guard let self, !Task.isCancelled,
                  self.searchGeneration == generation, self.query == requestedQuery,
                  self.browserFolderURL == nil else { return }
            self.pathContextTask = nil
            guard let resolved = outcome else {
                // The spinner stops either way, and a scope already on
                // screen stays. With none, the rows still up are the idle
                // listing or an earlier search, drawn flat now as if they
                // answered the path: none of them does.
                self.endSearchIndicator()
                if self.resolvedPathContextValue == nil {
                    if !self.results.isEmpty { self.results = [] }
                    if self.selectedItemID != nil { self.selectedItemID = nil }
                }
                self.updatePanelHeight()
                // The mount that stopped answering: this lookup's own, when
                // it got as far as asking, else the one the lookup it waited
                // behind has been stuck on for as long. Typing on past a
                // share's name cancels the lookup that reached it, so most
                // stalls are only ever seen from behind. One pill per mount.
                let stalledMount: String? = reached.isMarked
                    ? mount.mountPoint
                    : ThunderstormPathLookupActivity.shared.stalledMount(on: lane, forAtLeast: deadline)
                guard let stalledMount,
                      self.reportedStalledMounts.insert(stalledMount).inserted else { return }
                let controller = ThunderstormWindowController.shared
                if controller.isVisible, !controller.isClosing {
                    // A pill, not an alarm: no error haptic for a slow share.
                    ThunderstormStatus.show(ThunderstormStatusMessage(
                        kind: .failure,
                        title: String(localized: "Folder lookup timed out.")
                    ))
                }
                return
            }
            self.reportedStalledMounts.remove(mount.mountPoint)
            if self.resolvedPathContextValue?.folderURL != resolved?.folderURL
                || self.resolvedPathContextValue?.filter != resolved?.filter {
                self.resolvedPathContextValue = resolved
            }
            if resolved != nil {
                self.scheduleFolderResultsRefresh()
            } else {
                self.scheduleGlobalResultsRefresh(from: previousQuery)
            }
        }
    }

    /// Also the launcher bridge's: a typed path lists its folder in a launcher droplet too.
    nonisolated static func resolvePathContext(for query: String) -> ThunderstormPathContext? {
        let expandedPath = NSString(string: query).expandingTildeInPath
        let candidateURL = URL(fileURLWithPath: expandedPath)
        var isDirectory: ObjCBool = false

        if FileManager.default.fileExists(atPath: candidateURL.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return ThunderstormPathContext(folderURL: candidateURL, filter: "")
        }

        let parentURL = candidateURL.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: parentURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return nil
        }

        return ThunderstormPathContext(folderURL: parentURL, filter: candidateURL.lastPathComponent)
    }
}

struct ThunderstormPathContext: Sendable {
    let folderURL: URL
    let filter: String
}

// MARK: - Idle listing building blocks

/// Every application row of the idle listing, indexed off the main actor:
/// by entry id (for the favourites), by row id (for the suggestions), and
/// the ones not hidden from search, in the index's alphabetical order. An
/// application row's entry id needs no catalog, so its stored candidate is
/// the entry id.
private struct ThunderstormIdleApplicationIndex: Sendable {
    let byEntryID: [String: ThunderstormSearchResult]
    let byRowID: [String: ThunderstormSearchResult]
    let visibleApplications: [ThunderstormSearchResult]

    init(applications: [ThunderstormSearchResult], hiddenEntryIDs: Set<String>) {
        var byEntryID: [String: ThunderstormSearchResult] = [:]
        var byRowID: [String: ThunderstormSearchResult] = [:]
        byEntryID.reserveCapacity(applications.count)
        byRowID.reserveCapacity(applications.count)
        var visible: [ThunderstormSearchResult] = []
        visible.reserveCapacity(applications.count)
        for app in applications {
            if let entryID = app.entryIDCandidate, byEntryID[entryID] == nil { byEntryID[entryID] = app }
            byRowID[app.id] = app
            if let entryID = app.entryIDCandidate, hiddenEntryIDs.contains(entryID) { continue }
            visible.append(app)
        }
        self.byEntryID = byEntryID
        self.byRowID = byRowID
        self.visibleApplications = visible
    }
}

/// One section of the idle listing as gathered on the main actor.
private struct ThunderstormIdleSectionInput: Sendable {
    let id: String
    let title: String
    let rows: [ThunderstormSearchResult]
    /// Sorted alphabetically when put together, off the main actor.
    var sortsByTitle = false
}

/// The built-in sections' headings, read in the app's language on the main
/// actor.
private struct ThunderstormIdleSectionTitles: Sendable {
    let favorites: String
    let suggestions: String
    let applications: String
}

/// Which mount a path is on, read from the kernel's mount table as it
/// stands. `getfsstat` with `MNT_NOWAIT` answers from what the kernel
/// already holds and never asks a file system, so a network share that
/// stopped answering cannot hold it up, and the path itself is never
/// touched.
enum ThunderstormMountTable {
    struct Mount: Sendable, Equatable {
        /// Where the mount is attached ("/", "/Volumes/Share").
        let mountPoint: String
        /// On a disk of this Mac (`MNT_LOCAL`), rather than a share.
        let isLocal: Bool
    }

    /// The deepest mount whose mount point contains `path`. Assumes the
    /// root's when the table cannot be read.
    static func mount(containing path: String) -> Mount {
        let fallback = Mount(mountPoint: "/", isLocal: true)
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return fallback }
        // Spelled as a type annotation: in an expression, `[statfs]` names
        // the statfs(2) function, not the struct.
        var entries: [statfs] = Array(repeating: statfs(), count: Int(count))
        let filled = entries.withUnsafeMutableBufferPointer { buffer -> Int32 in
            getfsstat(buffer.baseAddress, Int32(buffer.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        }
        guard filled > 0 else { return fallback }

        var best: Mount?
        var bestLength = -1
        for index in 0..<min(Int(filled), entries.count) {
            let mountPoint = withUnsafeBytes(of: &entries[index].f_mntonname) { raw -> String in
                guard let base = raw.baseAddress else { return "" }
                return String(cString: base.assumingMemoryBound(to: CChar.self))
            }
            guard !mountPoint.isEmpty else { continue }
            let contains = mountPoint == "/"
                || path == mountPoint
                || path.hasPrefix(mountPoint + "/")
            let length = mountPoint.utf8.count
            guard contains, length > bestLength else { continue }
            bestLength = length
            best = Mount(
                mountPoint: mountPoint,
                isLocal: entries[index].f_flags & UInt32(MNT_LOCAL) != 0
            )
        }
        return best ?? fallback
    }
}

/// Whether a queued lookup was reached: set by the lookup itself, read by
/// the caller once the deadline passed, to tell "this path is stuck" from
/// "this path waited behind one that is".
final class ThunderstormLookupReached: @unchecked Sendable {
    private let lock = NSLock()
    private var reached = false

    func mark() {
        lock.lock()
        reached = true
        lock.unlock()
    }

    var isMarked: Bool {
        lock.lock()
        defer { lock.unlock() }
        return reached
    }
}

/// The typed-path lookup each lookup queue is inside right now, and since
/// when: noted around the blocking call itself, on the queue. A lookup that
/// timed out only waiting reads here whether the one it waited behind is
/// stuck, and on which mount. Each queue is serial, so at most one lookup
/// per queue is ever inside its call.
final class ThunderstormPathLookupActivity: @unchecked Sendable {
    /// The two lookup queues: this Mac's own disks, and every other mount.
    enum Lane: Sendable {
        case local
        case remote
    }

    private struct Lookup {
        let mountPoint: String
        let since: TimeInterval
    }

    static let shared = ThunderstormPathLookupActivity()

    private let lock = NSLock()
    private var inside: [Lane: Lookup] = [:]

    func begin(_ lane: Lane, mountPoint: String) {
        let lookup = Lookup(mountPoint: mountPoint, since: ProcessInfo.processInfo.systemUptime)
        lock.lock()
        inside[lane] = lookup
        lock.unlock()
    }

    func end(_ lane: Lane) {
        lock.lock()
        inside[lane] = nil
        lock.unlock()
    }

    /// The mount the lane's lookup has been stuck on for at least
    /// `seconds`, or nil when nothing on it has been inside that long.
    func stalledMount(on lane: Lane, forAtLeast seconds: TimeInterval) -> String? {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        guard let lookup = inside[lane], now - lookup.since >= seconds else { return nil }
        return lookup.mountPoint
    }
}


/// A rename the actions menu asked for. The view owns the popover; the
/// model only says which row and what name to start from.
struct ThunderstormRenameRequest: Equatable {
    let resultID: String
    let initialName: String
}

/// Whether the launcher's surface is in (true) or arriving and leaving
/// (false). The scale itself is Core Animation's
/// (`ThunderstormArrivalContainerView`); loading bars use it to pause offscreen.
@MainActor
final class ThunderstormSurfaceArrival: ObservableObject {
    /// Starts out: the first open sets it out anyway before the window
    /// orders in, and this way that first open publishes nothing.
    @Published var isShown = false
}
