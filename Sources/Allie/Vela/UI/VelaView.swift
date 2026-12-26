import DroppyKit
import AppKit
import SwiftUI

/// The launcher: a 750-point panel with 26-point corners, a 44-point header floating over
/// the list, single-line rows on 24-point icons, a 52-point bottom bar that
/// is nothing but a glass menu circle and a glass action capsule, and an
/// edge dissolve that ghosts rows as they pass beneath the bars. The surface
/// underneath is Droppy's own Dynamic Glass. See `ThunderstormStyle`.
///
/// Every key is decided in one place, the local key monitor
/// (`handleKeyDown`), in a fixed order: an input method composing text keeps
/// every key; then the argument bar; then an open menu; then the chords that
/// work everywhere (⌘W, ⌘, ⌘Esc, ⌘K); then a pushed screen, a running
/// command, and finally the launcher's own list. Nothing is handled through
/// SwiftUI key presses or hidden key-equivalent buttons, which needed the
/// field focused and matched characters rather than keys.
struct ThunderstormView: View {
    @ObservedObject var model: ThunderstormSearchModel
    @ObservedObject var palette: ThunderstormPaletteState
    /// Closes the panel; `true` makes the next open start over.
    let onClose: (_ resetting: Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(ThunderstormPaletteSettings.transparencyKey) private var backgroundTransparency = ThunderstormPaletteSettings.defaultTransparency
    @AppStorage(ThunderstormPaletteSettings.velaLookKey) private var velaLookRaw = ThunderstormPaletteSettings.VelaLook.spotlight.rawValue
    @AppStorage(ThunderstormPaletteSettings.openWithKey) private var openWithRaw = ThunderstormPaletteSettings.OpenWith.singleClick.rawValue
    @FocusState private var isSearchFieldFocused: Bool
    /// What the key and change handlers remember between events and nothing
    /// draws: kept in a box, so writing it (on every keystroke, every step)
    /// never re-renders the launcher. See `ThunderstormLauncherMemory`.
    @State private var memory = ThunderstormLauncherMemory()
    private var isResultNavigationActive: Bool {
        get { memory.isResultNavigationActive }
        nonmutating set { memory.isResultNavigationActive = newValue }
    }
    /// Set by the up/down arrow handlers and consumed by the one selection
    /// observer that scrolls, so a step can be told apart from a jump. Cleared
    /// there, on the very next runloop turn: the selection write is deferred by
    /// exactly one turn and nothing else can set a selection in between.
    private var isSteppingSelectionWithKeys: Bool {
        get { memory.isSteppingSelectionWithKeys }
        nonmutating set { memory.isSteppingSelectionWithKeys = newValue }
    }
    @State private var renameText = ""
    @State private var renameTargetResultID: String?
    @State private var keyMonitor = LocalEventMonitorHandle()
    /// Where the list's scroll requests go. Asked only when the list should
    /// scroll, so a mouse selection never yanks it, and asking re-renders
    /// nothing (`ThunderstormScrollChannel`).
    @State private var scroller = ThunderstormScrollChannel()
    /// Which in-window menu is up: the ⌘K actions for a row, the footer's
    /// app menu, a command's dropdown, or the compact bar's other
    /// favourites. At most one.
    @State private var shownMenu: ShownMenu?
    /// Held, not observed: the menu observes it, the key handlers read it.
    /// See `ThunderstormMenuState`.
    @State private var menuState = ThunderstormMenuState()
    /// The root search's text and highlight, kept while a screen is above it
    /// and put back when the root shows again.
    private var rootQuery: String {
        get { memory.rootQuery }
        nonmutating set { memory.rootQuery = newValue }
    }
    private var rootSelection: String? {
        get { memory.rootSelection }
        nonmutating set { memory.rootSelection = newValue }
    }
    /// A highlight to put back once the root's rows for `query` arrive.
    private var pendingRootSelection: ThunderstormLauncherMemory.PendingSelection? {
        get { memory.pendingRootSelection }
        nonmutating set { memory.pendingRootSelection = newValue }
    }
    /// The list's rows as drawn, rebuilt only when the results, their
    /// sections or the entries' aliases change (`ThunderstormLauncherRowsCache`).
    @State private var rowsCache = ThunderstormLauncherRowsCache()
    /// What a row does when clicked, right-clicked, dragged or renamed, held
    /// by reference so the rows can compare equal (`ThunderstormResultRowActions`).
    @State private var rowActions = ThunderstormResultRowActions()
    /// What the footer's controls do, held the same way (`ThunderstormFooterBar`).
    @State private var footerActions = ThunderstormFooterActions()

    private enum ShownMenu: Equatable {
        case actions(String)
        case app
        /// A command's search bar dropdown (⌘P).
        case dropdown
        /// The compact bar's favourites past the first five.
        case favorites

        /// Menus with a filter field (`ThunderstormActionMenu.isSearchable`).
        var isSearchable: Bool {
            switch self {
            case .actions, .dropdown: return true
            case .app, .favorites: return false
            }
        }
    }

    var body: some View {
        observingPalette(
            observingModel(
                GeometryReader { proxy in
                    thunderstormSurface(in: proxy.size)
                }
                .frame(width: ThunderstormLayout.windowWidth)
            )
        )
        .onAppear {
            installKeyMonitorIfNeeded()
            focusSearchField()
            isResultNavigationActive = false
        }
        .onDisappear {
            memory.focusTask?.cancel()
            removeKeyMonitor()
            dismissMenus()
        }
    }

    /// The search model's changes the view answers.
    private func observingModel(_ content: some View) -> some View {
        content
            .onChange(of: model.extensionScreenKey) { _, _ in
                focusSearchFieldForCommand()
            }
            // A command's ⌘K submenu opened or closed: the menu opens again
            // on the new level (`ThunderstormExtensionMenu`).
            .onReceive(NotificationCenter.default.publisher(for: ThunderstormExtensionMenu.reopenRequest)) { _ in
                guard model.extensionSession != nil else { return }
                menuState.reset()
                setOpenMenu(.actions("extension"))
            }
            // The launcher started over (as it closed, so the hidden panel
            // already shows the next open): everything starts over, the
            // root's memory too. The open itself puts the keyboard in the
            // field (`palette.presentations`).
            .onChange(of: model.presentationToken) { _, _ in
                dismissMenus()
                if renameTargetResultID != nil { renameTargetResultID = nil }
                isResultNavigationActive = false
                scroller.request(.resetToTop)
                rootQuery = ""
                rootSelection = nil
                pendingRootSelection = nil
            }
            // A keystroke starts a new list at its origin; the rows that answer
            // it arrive a beat later and rest there too.
            .onChange(of: model.query) { _, query in
                isSteppingSelectionWithKeys = false
                scroller.request(.resetToTop)
                dismissMenus()
                if !(model.isBrowsingFolder && model.query.isEmpty) {
                    isResultNavigationActive = false
                }
                if let pending = pendingRootSelection, pending.query != query {
                    pendingRootSelection = nil
                }
                noteRootState()
                openArgumentsForTypedKeyword(query)
            }
            // Keyboard nav keeps the highlight inside the band between the bars,
            // on whichever list is up; a mouse selection targets a visible row
            // and never scrolls (`thunderstormKeepsSelectionInView`).
            .onChange(of: model.selectedItemID) { _, selectedItemID in
                ThunderstormQuickLook.shared.follow(model.selectedResult?.url)
                noteRootState()
                guard selectedItemID != nil, isSteppingSelectionWithKeys else { return }
                isSteppingSelectionWithKeys = false
                scroller.request(.revealSelection)
                // VoiceOver hears the row the arrow keys moved to, as
                // Spotlight speaks its highlighted result. The trailing label
                // is worked out now (a meeting's countdown included), and a
                // part with no words leaves no stray comma.
                if NSWorkspace.shared.isVoiceOverEnabled, let result = model.selectedResult {
                    ThunderstormAccessibility.announce(
                        [result.title, result.trailingLabel]
                            .filter { !$0.isEmpty }
                            .joined(separator: ", ")
                    )
                }
            }
            .onChange(of: model.resultsRevision) { _, _ in
                applyPendingRootSelection()
            }
            // Into a subfolder or back to its parent: the listing opens at its
            // top. The filter is already empty there, so no query change
            // resets it, and a later results wave never does (it would throw
            // a scrolled list back to the top).
            .onChange(of: model.browserFolderURL) { _, _ in
                isSteppingSelectionWithKeys = false
                scroller.request(.resetToTop)
            }
            .onChange(of: model.activeIntegrationID) { _, id in
                ThunderstormDiagnostics.log(
                    "activeIntegrationID=\(id ?? "nil") showsResults=\(model.showsResults) library=\(model.isPresentingDropletsLibrary) items=\(model.dropletLibraryItems.count) height=\(Int(model.panelHeight))"
                )
                dismissMenus()
                isResultNavigationActive = model.isPresentingDropletsLibrary
                isSteppingSelectionWithKeys = false
                scroller.request(.resetToTop)
            }
            .onChange(of: model.activeWebPresentationID) { _, _ in
                dismissMenus()
                isResultNavigationActive = false
            }
            .onChange(of: model.renameRequest) { _, request in
                guard let request else { return }
                renameText = request.initialName
                renameTargetResultID = request.resultID
                model.renameRequest = nil
            }
    }

    /// The palette's changes the view answers.
    private func observingPalette(_ content: some View) -> some View {
        content
            // Every open, fresh or resumed, lands in the search field. A
            // signal rather than published state: an open no longer pays a
            // launcher body pass for a token nothing draws. The controller
            // hands AppKit the field once the panel is key; this brings
            // SwiftUI's focus along.
            .onReceive(palette.presentations) { _ in
                dismissMenus()
                isResultNavigationActive = false
                focusSearchField()
            }
            .onChange(of: palette.focusToken) { _, _ in
                focusSearchFieldForCommand()
            }
            .onChange(of: palette.screens.count) { _, _ in
                dismissMenus()
                isSteppingSelectionWithKeys = false
                scroller.request(.resetToTop)
            }
            .onChange(of: isOnRootScreen) { _, isOnRoot in
                if isOnRoot { restoreRootState() }
            }
    }

    private func thunderstormSurface(in size: CGSize) -> some View {
        let surfaceHeight = resolvedSurfaceHeight(in: size)

        return ZStack(alignment: .top) {
            surfaceChrome(height: surfaceHeight)
            surfaceContent(height: surfaceHeight)
        }
        // The surface hangs from the top of the window, which the controller
        // places at the launcher's resting line on the screen. Only the
        // bottom edge moves between the compact bar and the panel.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Search payloads can arrive several times within the normal shelf
        // spring's settling window. Keep that high-frequency path short so
        // the surface catches the latest results instead of visibly chasing
        // obsolete intermediate heights. Other Thunderstorm presentations
        // retain the shelf container motion they already use.
        .animation(isIslandLook ? .spring(response: 0.34, dampingFraction: 0.80) : surfaceHeightAnimation, value: surfaceHeight)
        // Arrives and leaves at the search bar with a slight scale about the
        // bar's centre while the window fades, the way the system's own
        // search field comes and goes. That scale is Core Animation's, on
        // the panel's container layer (`ThunderstormArrivalContainerView`):
        // nothing here re-renders or lays out for it.
    }

    private var isIslandLook: Bool {
        velaLookRaw == ThunderstormPaletteSettings.VelaLook.island.rawValue
    }

    private func surfaceChrome(height: CGFloat) -> some View {
        let headerHeight = ThunderstormLayout.collapsedHeight
        let isExpanded = isExpandedSurface(for: height)
        let cardGap: CGFloat = 12

        return Group {
            if isIslandLook {
                // Island Look: detached black-melting-to-glass search capsule floating at the top,
                // plus a separate rounded translucent results card below it when expanded.
                VStack(spacing: isExpanded ? cardGap : 0) {
                    ZStack {
                        DroppyFloatingSurface(cornerRadius: headerHeight / 2, smokeScale: surfaceSmokeScale)
                        LinearGradient(
                            colors: [.black.opacity(0.92), .black.opacity(0.55), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .clipShape(Capsule())
                        .allowsHitTesting(false)
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                            .allowsHitTesting(false)
                    }
                    .frame(width: ThunderstormLayout.width, height: headerHeight)
                    .droppyFloatingSurfaceShadow(cornerRadius: headerHeight / 2)

                    if isExpanded && height > headerHeight + cardGap {
                        ZStack {
                            DroppyFloatingSurface(cornerRadius: 28, smokeScale: surfaceSmokeScale)
                            if surfaceDensity > 0 {
                                RoundedRectangle(cornerRadius: 28, style: .continuous)
                                    .fill(colorScheme == .dark ? Color.black : Color.white)
                                    .opacity(surfaceDensity)
                                    .allowsHitTesting(false)
                            }
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.9)
                                .allowsHitTesting(false)
                        }
                        .frame(width: ThunderstormLayout.width, height: max(0, height - headerHeight - cardGap))
                        .droppyFloatingSurfaceShadow(cornerRadius: 28)
                    }
                }
                .frame(width: ThunderstormLayout.width, height: height, alignment: .top)
            } else {
                // Classic Spotlight Look
                DroppyFloatingSurface(cornerRadius: ThunderstormStyle.Corner.window, smokeScale: surfaceSmokeScale)
                .overlay {
                    if surfaceDensity > 0 {
                        RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.window, style: .continuous)
                            .fill(colorScheme == .dark ? Color.black : Color.white)
                            .opacity(surfaceDensity)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: ThunderstormLayout.width)
                .frame(height: height, alignment: .top)
                .droppyFloatingSurfaceShadow(cornerRadius: ThunderstormStyle.Corner.window)
            }
        }
        .padding(.horizontal, ThunderstormLayout.animationOverflowHorizontalPadding)
        .padding(.vertical, ThunderstormLayout.animationOverflowVerticalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// "Background clarity" above its default lets the desktop through
    /// (`DroppyFloatingSurface.smokeScale`), down to a floor that keeps text
    /// legible.
    ///
    /// Over glass only the smoke, tint and melt thin out: the glass itself
    /// stays whole and keeps reading as a surface, so the floor is low.
    /// Black and the opaque panel (Black, transparency off, low battery
    /// mode) draw no glass, so the scale fades their fill itself: they keep
    /// the floor the faded surface always had, never a 10 % panel behind
    /// the text.
    private var surfaceSmokeScale: CGFloat {
        let transparency = min(max(backgroundTransparency, 0), 1)
        guard transparency > ThunderstormPaletteSettings.defaultTransparency else { return 1 }
        let over = transparency - ThunderstormPaletteSettings.defaultTransparency
        let rendersGlass = DroppySurfaceAppearance.shared.floatingMaterial(in: colorScheme).rendersGlass
        return CGFloat(rendersGlass ? max(0.1, 1 - over * 1.8) : max(0.55, 1 - over * 0.9))
    }

    /// Below its default, a veil of the appearance's own colour.
    private var surfaceDensity: Double {
        let transparency = min(max(backgroundTransparency, 0), 1)
        guard transparency < ThunderstormPaletteSettings.defaultTransparency else { return 0 }
        return (ThunderstormPaletteSettings.defaultTransparency - transparency) * 1.6
    }

    private func surfaceContent(height: CGFloat) -> some View {
        let isExpanded = isExpandedSurface(for: height)

        return Group {
            if showsBody(isExpanded: isExpanded) {
                bodySurface
                    .id(resultsPresentationKey)
            } else {
                // The compact bar's strip under the row.
                ZStack { searchBarGrip }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // One header position, so focus survives every mode swap: the field
        // is never inside a branch that could tear its editor down.
        .safeAreaInset(edge: .top, spacing: 0) { header(isExpanded: isExpanded) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isExpanded, showsBody(isExpanded: isExpanded) {
                bottomBar
            }
        }
        // Never conditionally mounted: unmounting strands SwiftUI's hover
        // target and eats clicks. Hit-tested only while a menu is up, when a
        // press anywhere else dismisses it, the way a native menu's does.
        .overlay {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in dismissMenus() })
                .allowsHitTesting(shownMenu != nil)
        }
        .overlay(alignment: .bottomLeading) {
            if shownMenu == .app {
                ThunderstormActionMenu(
                    items: model.appMenuItems,
                    state: menuState,
                    attachment: .bottomLeading,
                    width: ThunderstormStyle.Metric.footerMenuWidth
                ) { index in
                    activateMenuItem(at: index)
                }
                .padding(ThunderstormStyle.Metric.menuMargin)
                .transition(menuTransition(anchor: .bottomLeading))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let actionsMenu {
                ThunderstormActionMenu(
                    header: actionsMenu.header,
                    items: actionsMenu.items,
                    state: menuState,
                    attachment: .bottomTrailing,
                    isSearchable: true
                ) { index in
                    activateMenuItem(at: index)
                }
                .padding(ThunderstormStyle.Metric.menuMargin)
                .transition(menuTransition(anchor: .bottomTrailing))
            }
        }
        .overlay(alignment: .topTrailing) {
            if shownMenu == .dropdown || shownMenu == .favorites {
                ThunderstormActionMenu(
                    items: shownMenu == .dropdown ? dropdownMenuItems : favoritesMenuItems,
                    state: menuState,
                    attachment: .topTrailing,
                    width: ThunderstormStyle.Metric.footerMenuWidth,
                    isSearchable: shownMenu == .dropdown
                ) { index in
                    activateMenuItem(at: index)
                }
                .padding(.top, ThunderstormStyle.Metric.searchRowInset + ThunderstormStyle.Metric.searchRowHeight)
                .padding(.trailing, ThunderstormStyle.Metric.menuMargin)
                .transition(menuTransition(anchor: .topTrailing))
            }
        }
        .animation(menuMotion, value: shownMenu)
        .frame(width: ThunderstormLayout.width)
        .frame(height: height, alignment: .top)
        .padding(.horizontal, ThunderstormLayout.animationOverflowHorizontalPadding)
        .padding(.vertical, ThunderstormLayout.animationOverflowVerticalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .mask {
            surfaceMask(for: height)
        }
    }

    /// Whether anything shows under the bar: a pushed screen, the list, or
    /// (with room for it) what the argument bar puts there.
    private func showsBody(isExpanded: Bool) -> Bool {
        if palette.argumentBar != nil { return isExpanded }
        return palette.topScreen != nil || model.showsResults
    }

    /// A menu grows out of the corner it hangs off and fades in with it,
    /// then shrinks back into that corner on the way out: the reference
    /// launcher's menu panel motion, one curve each way.
    private func menuTransition(anchor: UnitPoint) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .opacity.combined(with: .scale(scale: 0.94, anchor: anchor))
    }

    private var menuMotion: Animation? {
        if reduceMotion { return nil }
        return shownMenu == nil
            ? .timingCurve(0.4, 0, 1, 1, duration: ThunderstormStyle.Motion.menuOut)
            : .timingCurve(0.2, 0.7, 0.2, 1, duration: ThunderstormStyle.Motion.menuIn)
    }

    private func surfaceMask(for height: CGFloat) -> some View {
        let isExpanded = isExpandedSurface(for: height)
        let bleed = isExpanded ? ThunderstormLayout.animationMaskBleed : 0

        return RoundedRectangle(
            cornerRadius: ThunderstormStyle.Corner.window + bleed,
            style: .continuous
        )
            .inset(by: -bleed)
            .frame(width: ThunderstormLayout.width)
            .frame(height: height, alignment: .top)
            .padding(.horizontal, ThunderstormLayout.animationOverflowHorizontalPadding)
            .padding(.vertical, ThunderstormLayout.animationOverflowVerticalPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Screens

    /// True when a sub-screen is up, so the header slot shows the back chevron.
    private var isSubScreen: Bool {
        palette.topScreen != nil || model.extensionSession != nil || model.isPresentingIntegration
            || model.isPresentingWebResult || model.isBrowsingFolder
    }

    /// The root search, with nothing above it (not even the argument bar).
    private var isOnRootScreen: Bool {
        !isSubScreen && palette.argumentBar == nil
    }

    /// How many screens deep the launcher is, for the back button's dots.
    private var screenDepth: Int {
        var depth = palette.screens.count
        if let session = model.extensionSession { depth += session.depth }
        if model.isPresentingIntegration { depth += 1 }
        if model.isPresentingWebResult { depth += 1 }
        if model.isBrowsingFolder { depth += 1 }
        if palette.argumentBar != nil { depth += 1 }
        return depth
    }

    /// The screen on top was opened on its own by a hotkey, and this is it.
    private var isAtStandaloneBase: Bool {
        guard let standalone = palette.standalone else { return false }
        return standalone.signature == ThunderstormPaletteState.signature(palette: palette, model: model)
    }

    // MARK: - Header

    /// A margin or gap of the search bar, which is also a grip that moves
    /// the launcher.
    private func searchRowSideColumn(width: CGFloat) -> some View {
        ThunderstormWindowDragRegion().frame(width: width)
    }

    /// The bar's other empty stretches (the strips above and, on the
    /// compact bar, below the row, and the search glyph) grip the launcher
    /// too. The field's stretch away from the typed text does as well, from
    /// the panel (`ThunderstormPanel.dragLauncher(with:)`).
    private var searchBarGrip: some View {
        ThunderstormWindowDragRegion()
    }

    private func header(isExpanded: Bool) -> some View {
        HStack(alignment: .center, spacing: 0) {
            // Matches the list rows and section headers' own indent below.
            searchRowSideColumn(width: ThunderstormStyle.Gap.standard * 2)
            // Every sub-screen leaves the same way, so the slot reads the
            // same on all of them.
            if isSubScreen || palette.argumentBar != nil {
                ThunderstormHeaderBackButton(depth: screenDepth, action: headerBack)
                    .notchButtonTransition()
            } else {
                Image(systemName: "magnifyingglass")
                    .font(ThunderstormStyle.Fonts.searchGlyph)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(width: ThunderstormStyle.Metric.searchGlyphSlot)
                    .contentTransition(.symbolEffect(.replace))
                    .overlay { searchBarGrip }
            }
            searchRowSideColumn(width: ThunderstormStyle.Gap.standard)

            if let bar = palette.argumentBar {
                ThunderstormArgumentBarView(state: bar)
                    .notchElementTransition()
            } else {
                headerChips
                searchField
                if let session = model.extensionSession, palette.topScreen == nil {
                    // The command's dropdown ends its search bar, where a
                    // command's own search bar keeps it.
                    ThunderstormExtensionHeaderDropdown(session: session, isOpen: shownMenu == .dropdown) {
                        toggleDropdownMenu()
                    }
                }
            }

            if showsFavoritesStrip {
                ThunderstormFavoritesStrip(
                    favorites: palette.favorites,
                    isOverflowOpen: shownMenu == .favorites,
                    onOpen: { favorite in openFavorite(favorite) },
                    onOverflow: { toggleFavoritesMenu() }
                )
                .transition(.opacity)
                searchRowSideColumn(width: ThunderstormStyle.Gap.standard)
            }

            if !isExpanded, let status = shownStatus {
                // On the compact bar the pill takes the trailing end.
                statusPill(status)
                    .transition(.opacity)
            } else {
                trailingAccessory
            }
            searchRowSideColumn(width: ThunderstormStyle.Gap.standard * 2)
        }
        // Identical metrics in both states, so typing can't move the search bar.
        .frame(height: ThunderstormStyle.Metric.searchRowHeight)
        .padding(.top, ThunderstormStyle.Metric.searchRowInset)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) {
            searchBarGrip
                .frame(height: ThunderstormStyle.Metric.searchRowInset)
        }
        .animation(DroppyAnimation.blurReplace, value: searchFieldMotionKey)
    }

    /// The chips before the field: a folder scope, a running command's name,
    /// a pushed screen's name.
    @ViewBuilder
    private var headerChips: some View {
        if let screen = palette.topScreen {
            modeChip(title: screen.title, symbolName: screen.symbolName)
                .notchElementTransition()
            searchRowSideColumn(width: ThunderstormStyle.Gap.standard)
        } else {
            if let scopeTitle = model.activeFolderScopeTitle,
               let scopePath = model.activeFolderScopePath {
                scopeChip(title: scopeTitle, path: scopePath)
                    .notchElementTransition()
                searchRowSideColumn(width: ThunderstormStyle.Gap.standard)
            }

            if let session = model.extensionSession {
                // The command's name where the mode chip sits, as a command
                // names itself in its own search bar.
                extensionChip(title: session.title)
                    .notchElementTransition()
                searchRowSideColumn(width: ThunderstormStyle.Gap.standard)
            }
        }
    }

    /// The compact bar's favourites: compact, nothing typed, nothing above
    /// the root, and the setting on.
    private var showsFavoritesStrip: Bool {
        ThunderstormWindowMode.isCompact
            && ThunderstormPaletteSettings.showsFavoritesStrip
            && !palette.favorites.isEmpty
            && isOnRootScreen
            && model.query.isEmpty
            && !model.showsResults
    }

    /// The field's binding drops same-value writes. AppKit's text field
    /// commits its (unchanged) text back through the binding when the header
    /// re-lays out around it, and the model treats EVERY assignment to
    /// `query` as a query change: that commit dismissed a sub-screen 25ms
    /// after it opened, which is how tapping Droplets looked like nothing.
    /// The model's own `setQuery` paths keep their same-value semantics.
    /// While a pushed screen is on top, the field is that screen's.
    private var queryBinding: Binding<String> {
        if let screen = palette.topScreen {
            return Binding(
                get: { screen.query },
                set: { newValue in
                    guard newValue != screen.query else { return }
                    screen.query = newValue
                }
            )
        }
        return Binding(
            get: { model.query },
            set: { newValue in
                guard newValue != model.query else { return }
                model.query = newValue
            }
        )
    }

    /// What the field holds, whoever owns it.
    private var activeQuery: String {
        palette.topScreen?.query ?? model.query
    }

    private var activePlaceholder: String {
        palette.topScreen?.searchPlaceholder ?? model.searchPlaceholder
    }

    /// A command's form or detail page, and a screen with no search, have no
    /// search bar: the field steps aside and the keys go to the screen.
    private var isSearchFieldEnabled: Bool {
        if let screen = palette.topScreen { return screen.usesSearchField }
        return model.extensionSession?.searchesInHeader ?? true
    }

    /// The one search field. Empty, its prompt is drawn underneath in the
    /// tertiary ink; the field itself never branches on the query, which
    /// would tear its editor down mid-keystroke. Its keys are the key
    /// monitor's (`handleKeyDown`).
    private var searchField: some View {
        TextField("", text: queryBinding)
            .textFieldStyle(.plain)
            .font(ThunderstormStyle.Fonts.query)
            .tint(ThunderstormStyle.Ink.primary)
            .focused($isSearchFieldFocused)
            .disabled(!isSearchFieldEnabled)
            .frame(maxHeight: .infinity)
            .background(alignment: .leading) {
                if activeQuery.isEmpty {
                    Text(verbatim: activePlaceholder)
                        .font(ThunderstormStyle.Fonts.query)
                        .foregroundStyle(ThunderstormStyle.Ink.tertiary)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel(Text(verbatim: activePlaceholder))
            .onTapGesture {
                dismissMenus()
                isResultNavigationActive = false
            }
    }

    private var trailingAccessory: some View {
        ZStack {
            if model.isSearching, palette.topScreen == nil, palette.argumentBar == nil {
                ProgressView()
                    .controlSize(.small)
                    .tint(.secondary)
                    .transition(.opacity)
            } else if showsClearButton {
                Button(action: clearQuery) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: ThunderstormStyle.scaled(16), weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    Text(
                        verbatim: activeQuery.isEmpty
                            ? String(localized: "Clear current state")
                            : String(localized: "Clear search")
                    )
                )
                .transition(DroppyAnimation.notchSurfaceSwapTransition(for: nil))
            }
        }
        .frame(width: ThunderstormStyle.scaled(18), height: ThunderstormStyle.scaled(18))
    }

    private var showsClearButton: Bool {
        if palette.argumentBar != nil { return false }
        if let screen = palette.topScreen { return screen.usesSearchField && !screen.query.isEmpty }
        return model.showsTrailingClearButton
    }

    /// The pill on screen: what the search model just said about an entry
    /// (hidden, alias set, ranking reset), with its Undo, else the
    /// launcher's own status.
    private var shownStatus: ThunderstormStatusMessage? {
        if let feedback = model.entryFeedback {
            return ThunderstormStatusMessage(
                id: feedback.id,
                kind: .success,
                title: feedback.message,
                actionTitle: feedback.undoTitle,
                customSymbolName: feedback.symbolName
            )
        }
        return palette.status
    }

    private func statusPill(_ status: ThunderstormStatusMessage) -> some View {
        ThunderstormStatusPill(message: status) {
            if status.id == model.entryFeedback?.id {
                model.undoEntryFeedback()
                return
            }
            let action = status.action
            palette.dismissStatus()
            action?()
        }
    }

    // MARK: - Bottom bar

    /// Whether the footer offers a primary action right now: a highlighted
    /// row of any kind, or a surface whose Return does something on its own.
    private var hasPrimaryAction: Bool {
        if palette.argumentBar != nil { return true }
        if let screen = palette.topScreen { return screen.primaryAction != nil }
        if let session = model.extensionSession { return session.primaryAction != nil }
        if model.isInEmojiMode { return model.emojiResults.indices.contains(model.emojiSelectionIndex) }
        if model.isPresentingWebResult || (model.isPresentingIntegration && !model.isPresentingDropletsLibrary) { return false }
        if model.isPresentingDropletsLibrary { return model.selectedDropletLibraryItem != nil }
        return model.selectedResult != nil
    }

    private var primaryActionTitle: String? {
        if let bar = palette.argumentBar { return bar.request.actionTitle ?? String(localized: "Run") }
        if let screen = palette.topScreen { return screen.primaryAction?.title ?? String(localized: "Open") }
        return model.primaryActionTitle
    }

    private var hasActions: Bool {
        if palette.argumentBar != nil { return false }
        if let screen = palette.topScreen { return !screen.actions.isEmpty }
        return model.selectedResultHasActions
    }

    /// The footer: a screen's own (`ThunderstormScreen.makeFooter`, the AI
    /// chat's composer), or the launcher's controls.
    @ViewBuilder
    private var bottomBar: some View {
        if let footer = palette.topScreen?.makeFooter() {
            let _ = configureFooterActions()
            ThunderstormScreenFooter(content: footer, status: shownStatus, actions: footerActions)
        } else {
            controlsBar
        }
    }

    /// The launcher's controls, as one value worked out once per launcher
    /// pass: each flag above reads the highlighted row, and the footer used
    /// to read each of them twice. It draws again only when what it shows
    /// changed (`ThunderstormFooterBar`).
    private var controlsBar: some View {
        let _ = configureFooterActions()
        let primaryTitle: String? = hasPrimaryAction ? primaryActionTitle : nil
        let keyCaps: [String]?
        if palette.argumentBar == nil, palette.topScreen == nil,
           let session = model.extensionSession, session.primaryKeyCaps.count > 1 {
            keyCaps = session.primaryKeyCaps
        } else {
            keyCaps = nil
        }
        return ThunderstormFooterBar(
            primaryTitle: primaryTitle,
            primaryKeyCaps: keyCaps,
            hasActions: primaryTitle != nil && hasActions,
            status: shownStatus,
            actions: footerActions
        )
        .equatable()
    }

    /// Points the footer's controls at this launcher: plain assignments to a
    /// reference the footer holds, so nothing re-renders for it.
    private func configureFooterActions() {
        footerActions.openAppMenu = { toggleAppMenu() }
        footerActions.runPrimary = { runSelectedResult() }
        footerActions.toggleActions = { toggleActionsMenu() }
        footerActions.statusAction = { status in
            if status.id == model.entryFeedback?.id {
                model.undoEntryFeedback()
                return
            }
            let action = status.action
            palette.dismissStatus()
            action?()
        }
    }

    private func runSelectedResult() {
        if palette.argumentBar != nil {
            runArgumentBar()
            return
        }
        if let screen = palette.topScreen {
            screen.primaryAction?.action()
            return
        }
        if let session = model.extensionSession {
            if let primary = session.primaryAction { session.perform(primary) }
            return
        }
        submit()
    }

    // MARK: - Menus

    /// The open ⌘K menu's header and rows, for whichever list is up: a
    /// pushed screen, a running command, a search result, or a droplet in
    /// the droplet list. Nil once the row it belonged to is gone.
    private var actionsMenu: (header: String, items: [ThunderstormMenuItem])? {
        guard case .actions(let id) = shownMenu else { return nil }
        if let screen = palette.topScreen {
            return (screen.actionsTitle ?? screen.title, screen.actions)
        }
        if let session = model.extensionSession {
            let header = session.selectedItem?.string("title") ?? session.title
            return (header, model.extensionActionMenuItems())
        }
        if model.isPresentingDropletsLibrary {
            guard let item = model.dropletLibraryItems.first(where: { $0.id == id }) else { return nil }
            return (item.title, model.actionMenuItems(forLibraryItem: item))
        }
        guard let result = model.results.first(where: { $0.id == id }) else { return nil }
        return (result.title, resultActionItems(for: result))
    }

    /// A row's ⌘K actions, with Open going the launcher's way: an entry that
    /// takes values asks for them first.
    private func resultActionItems(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        model.actionMenuItems(for: result).map { item in
            guard item.id == "open" else { return item }
            return item.replacingAction { openResult(result) }
        }
    }

    /// The rows of the menu that is up, as drawn: a searchable menu's
    /// filter applied.
    private var openMenuItems: [ThunderstormMenuItem] {
        let items: [ThunderstormMenuItem]
        switch shownMenu {
        case .app: items = model.appMenuItems
        case .actions: items = actionsMenu?.items ?? []
        case .dropdown: items = dropdownMenuItems
        case .favorites: items = favoritesMenuItems
        case nil: items = []
        }
        guard shownMenu?.isSearchable == true else { return items }
        return ThunderstormMenuFilter.apply(items, query: menuState.filter)
    }

    /// The command's dropdown values, the chosen one ticked, grouped by its
    /// sections.
    private var dropdownMenuItems: [ThunderstormMenuItem] {
        guard let session = model.extensionSession, let dropdown = session.searchBarDropdown else { return [] }
        var items: [ThunderstormMenuItem] = []
        var startsSection = false
        func add(_ node: ThunderstormExtensionNode) {
            for child in node.content {
                if child.type == "dropdown-section" {
                    startsSection = !items.isEmpty
                    add(child)
                    startsSection = true
                } else if child.type == "dropdown-item", let value = child.string("value") {
                    let isChosen = value == session.dropdownValue
                    items.append(ThunderstormMenuItem(
                        id: "dropdown:" + value,
                        title: child.string("title") ?? value,
                        symbolName: isChosen ? "checkmark" : "",
                        startsSection: startsSection
                    ) { [weak session] in
                        session?.selectDropdownValue(value)
                    })
                    startsSection = false
                }
            }
        }
        add(dropdown)
        return items
    }

    /// The compact bar's favourites that did not fit on it.
    private var favoritesMenuItems: [ThunderstormMenuItem] {
        palette.favorites.dropFirst(ThunderstormFavoritesStripLoader.visibleCount).map { favorite in
            ThunderstormMenuItem(
                id: "favorite:" + favorite.id,
                title: favorite.title,
                symbolName: favorite.symbolName ?? favorite.kind.symbolName
            ) {
                openFavorite(favorite)
            }
        }
    }

    private func toggleDropdownMenu() {
        if shownMenu == .dropdown {
            dismissMenus()
            return
        }
        guard let session = model.extensionSession, session.searchBarDropdown != nil else { return }
        menuState.reset()
        // Opens on the chosen value.
        if let chosen = dropdownMenuItems.firstIndex(where: { $0.symbolName == "checkmark" }) {
            menuState.select(chosen, byPointer: false)
        }
        setOpenMenu(.dropdown)
    }

    private func toggleFavoritesMenu() {
        if shownMenu == .favorites {
            dismissMenus()
            return
        }
        menuState.reset()
        setOpenMenu(.favorites)
    }

    private func toggleActionsMenu() {
        if case .actions = shownMenu {
            dismissMenus()
            return
        }
        guard hasActions else { return }
        if palette.topScreen != nil {
            menuState.reset()
            setOpenMenu(.actions("screen"))
            return
        }
        if let session = model.extensionSession {
            // ⌘K opens on the panel's first level, not a submenu left open.
            session.resetSubmenu()
            menuState.reset()
            setOpenMenu(.actions("extension"))
            return
        }
        if model.isPresentingDropletsLibrary {
            guard let item = model.selectedDropletLibraryItem else { return }
            openActions(forItemID: item.id)
            return
        }
        guard let selected = model.selectedResult else { return }
        openActions(forItemID: selected.id)
    }

    private func openActions(for result: ThunderstormSearchResult) {
        openActions(forItemID: result.id)
    }

    /// Opens the ⌘K menu on a row of whichever list is up, selecting it first.
    private func openActions(forItemID id: String) {
        isResultNavigationActive = true
        model.selectItem(withID: id)
        menuState.reset()
        setOpenMenu(.actions(id))
    }

    private func toggleAppMenu() {
        if shownMenu == .app {
            dismissMenus()
        } else {
            menuState.reset()
            setOpenMenu(.app)
        }
    }

    /// One writer for `shownMenu`, so the panel's input freeze and the hover
    /// arming always agree with what is on screen. A menu opened by click
    /// lands under the pointer, which chose no row of it, so it opens
    /// disarmed. A searchable menu takes the keyboard into its filter, and
    /// gives it back to the search field when it closes.
    private func setOpenMenu(_ menu: ShownMenu?) {
        let wasSearchable = shownMenu?.isSearchable == true
        shownMenu = menu
        ThunderstormPointerState.shared.menuOpen = menu != nil
        if menu != nil {
            ThunderstormPointerState.shared.disarmHoverHighlight(pointerAt: NSEvent.mouseLocation, reason: "menuOpen")
        } else if wasSearchable {
            palette.requestFocus()
        }
    }

    private func dismissMenus() {
        guard shownMenu != nil else { return }
        setOpenMenu(nil)
    }

    @discardableResult
    private func closeMenusIfNeeded() -> Bool {
        guard shownMenu != nil else { return false }
        setOpenMenu(nil)
        return true
    }

    private func moveMenuSelection(by delta: Int) {
        let items = openMenuItems
        guard !items.isEmpty else { return }
        var index = menuState.selection
        for _ in 0..<items.count {
            index = (index + delta + items.count) % items.count
            if items[index].isEnabled { break }
        }
        menuState.select(index, byPointer: false)
    }

    private func activateMenuItem(at index: Int) {
        let items = openMenuItems
        ThunderstormDiagnostics.log(
            "menu activate index=\(index) rows=\(items.count) menu=\(String(describing: shownMenu)) id=\(items.indices.contains(index) ? items[index].id : "-") enabled=\(items.indices.contains(index) ? items[index].isEnabled : false)"
        )
        guard items.indices.contains(index), items[index].isEnabled else { return }
        let item = items[index]
        dismissMenus()
        perform(item)
    }

    /// Runs a menu row, from the menu or by its chord, and confirms the ones
    /// that have nothing else to show for themselves.
    private func perform(_ item: ThunderstormMenuItem) {
        let subject = model.selectedResult
        item.action()
        confirmSilentAction(id: item.id, subject: subject)
    }

    /// The status pill after an action that changes nothing on screen.
    private func confirmSilentAction(id: String, subject: ThunderstormSearchResult?) {
        guard palette.topScreen == nil, model.extensionSession == nil else { return }
        switch id {
        case "copyPath":
            ThunderstormStatus.success(String(localized: "Path copied"))
        case "copyName":
            ThunderstormStatus.success(String(localized: "Name copied"))
        case "duplicate":
            ThunderstormStatus.success(String(localized: "Duplicated"))
        case "favorite":
            guard let subject else { return }
            ThunderstormStatus.success(
                model.isFavorite(subject)
                    ? String(localized: "Added to Favorites")
                    : String(localized: "Removed from Favorites")
            )
        default:
            break
        }
    }

    // MARK: - Geometry

    private func isExpandedSurface(for height: CGFloat) -> Bool {
        height > (ThunderstormLayout.collapsedHeight + 0.5)
    }

    private func resolvedSurfaceHeight(in size: CGSize) -> CGFloat {
        let available = max(
            ThunderstormLayout.collapsedHeight,
            size.height - (ThunderstormLayout.animationOverflowVerticalPadding * 2)
        )
        // The surface height follows the MODEL inside a fixed window, so
        // SwiftUI springs animate every grow/shrink and the window itself
        // never resizes (per-frame setFrame churn was the typing stutter). A
        // pushed screen or the argument bar's options set their own
        // (`ThunderstormPaletteState.surfaceHeight`).
        let wanted = palette.surfaceHeight(modelHeight: model.panelHeight)
        return min(max(ThunderstormLayout.collapsedHeight, wanted), available)
    }

    private var resultsPresentationKey: String {
        if palette.argumentBar != nil {
            return "arguments"
        }
        if let screen = palette.topScreen {
            return "screen:\(screen.id)#\(palette.screens.count)"
        }
        if let activeWebPresentationID = model.activeWebPresentationID {
            return "web:\(activeWebPresentationID)"
        }
        if let activeIntegrationID = model.activeIntegrationID {
            return "integration:\(activeIntegrationID)"
        }
        return "search"
    }

    // MARK: - Body surfaces

    @ViewBuilder
    private var bodySurface: some View {
        if let bar = palette.argumentBar {
            if bar.showsOptions {
                ThunderstormArgumentOptionsList(state: bar)
                    .padding(.horizontal, ThunderstormStyle.Gap.standard)
            } else {
                ThunderstormArgumentHint(request: bar.request)
            }
        } else if let screen = palette.topScreen {
            screen.makeBody()
        } else if let session = model.extensionSession {
            ThunderstormExtensionSurface(
                session: session,
                onOpenActions: {
                    isResultNavigationActive = true
                    menuState.reset()
                    setOpenMenu(.actions("extension"))
                }
            )
            .environmentObject(model.surfaceArrival)
        } else if model.isInEmojiMode {
            ThunderstormEmojiSurface(
                layout: model.emojiLayout,
                selectedIndex: model.emojiSelectionIndex,
                navigationTick: model.emojiNavigationTick,
                onHover: { index in model.emojiSelect(index: index) },
                onPick: { emoji in model.commitEmoji(emoji) },
                onTagsChanged: { model.reloadEmojiResultsAfterTagChange() }
            )
            .padding(.horizontal, ThunderstormStyle.Metric.emojiGridMargin - ThunderstormStyle.Gap.tight)
        } else if model.isPresentingDropletsLibrary {
            ThunderstormDropletsLibraryView(
                items: model.dropletLibraryItems,
                selectedItemID: model.selectedItemID,
                scroll: scroller,
                onRefreshItems: {
                    model.refreshDropletLibraryItems()
                },
                onOpen: { item in
                    dismissMenus()
                    isSteppingSelectionWithKeys = false
                    isResultNavigationActive = true
                    model.presentIntegration(id: "settings:\(item.extensionType.rawValue)")
                },
                onActions: { item in
                    openActions(forItemID: item.id)
                }
            )
        } else if let activeWebPresentation = model.activeWebPresentation {
            ThunderstormWebResultSurface(presentation: activeWebPresentation)
                .padding(.horizontal, ThunderstormStyle.Gap.standard)
        } else if let activeIntegrationDescriptor = model.activeIntegrationDescriptor {
            ThunderstormIntegrationSurface(
                descriptor: activeIntegrationDescriptor,
                relatedDescriptor: activeIntegrationDescriptor.relatedDescriptorID.flatMap { ThunderstormIntegrationCatalog.shared.descriptor(for: $0) },
                onOpenDescriptor: { descriptorID in
                    model.presentIntegration(id: descriptorID)
                },
                onMeasuredHeightChange: { height in
                    model.updateMeasuredHeightForActiveIntegration(
                        height,
                        integrationID: activeIntegrationDescriptor.id
                    )
                }
            )
        } else {
            searchResultsSurface
        }
    }

    // MARK: - Search results

    /// The status line when the list has nothing to show: the model's own
    /// verdict, or the first-open beat where the idle listing is still
    /// waiting on the application index.
    private var emptyListText: String? {
        if let statusText { return statusText }
        if model.isShowingIdleListing, model.results.isEmpty {
            return String(localized: "Indexing applications…")
        }
        return nil
    }

    private var searchResultsSurface: some View {
        Group {
            if let emptyListText {
                ThunderstormEmptyResults(
                    text: emptyListText,
                    isSearching: model.isSearching || (model.isShowingIdleListing && model.results.isEmpty),
                    symbolName: model.hasActiveFolderScope ? "folder" : "magnifyingglass"
                )
                .transition(.opacity)
            } else {
                let rows = rowsCache.rows(for: model)
                let _ = configureRowActions()
                // An equatable value: a body pass of the launcher that leaves
                // the list's own inputs alone (a keystroke before its rows
                // arrive, the footer, a status pill) skips the list entirely,
                // and inside it only the rows whose own values changed draw.
                ThunderstormResultsList(
                    rows: rows.rows,
                    rowsRevision: rows.revision,
                    selectedID: model.selectedItemID,
                    firstResultID: model.results.first?.id,
                    scroller: scroller,
                    renamingID: renameTargetResultID,
                    opensOnDoubleClick: opensOnDoubleClick,
                    entryRevision: model.entryRevision,
                    actions: rowActions,
                    renameText: $renameText
                )
                .equatable()
            }
        }
        .onChange(of: model.resultsRevision) { _, _ in
            // A menu belongs to one row; if the wave dropped that row the
            // menu has nothing to act on.
            if let id = openMenuResultID, !model.results.contains(where: { $0.id == id }) {
                dismissMenus()
            }
            // Query and presentation changes already reset the viewport.
            // A later search wave only replaces rows: scrolling does not
            // claim the selection, so using selection ownership here sent
            // a manually scrolled list back to the top as providers replied.
        }
        .onChange(of: model.selectedItemID) { _, selectedItemID in
            guard let selectedItemID else { return }
            if let id = openMenuResultID, id != selectedItemID {
                dismissMenus()
            }
        }
    }

    private var openMenuResultID: String? {
        guard case .actions(let id) = shownMenu else { return nil }
        return id
    }

    /// Points the rows' actions at this launcher. Plain assignments to a
    /// reference the rows hold, so nothing re-renders for it.
    private func configureRowActions() {
        rowActions.open = { result in openResult(result) }
        rowActions.select = { result in
            dismissMenus()
            isResultNavigationActive = true
            model.selectItem(withID: result.id)
        }
        rowActions.openActions = { result in openActions(for: result) }
        rowActions.beginDrag = { result in
            isResultNavigationActive = true
            model.selectItem(withID: result.id)
        }
        rowActions.endRename = { renameTargetResultID = nil }
        rowActions.saveRename = { result in
            let newName = renameText
            renameTargetResultID = nil
            model.rename(result: result, to: newName)
        }
    }

    private var opensOnDoubleClick: Bool {
        openWithRaw == ThunderstormPaletteSettings.OpenWith.doubleClick.rawValue
    }

    private var statusText: String? {
        let text = model.statusText
        return text.isEmpty ? nil : text
    }

    // MARK: - Motion

    private var searchFieldMotionKey: String {
        [
            palette.argumentBar != nil ? "arguments" : "no-arguments",
            palette.topScreen.map { "screen:\($0.id)#\(palette.screens.count)" } ?? "no-screen",
            model.isPresentingIntegration ? "integration" : "no-integration",
            model.isPresentingWebResult ? "web" : "no-web",
            model.isBrowsingFolder ? "browsing" : "not-browsing",
            model.activeFolderScopeTitle ?? "",
            model.isSearching ? "searching" : "idle",
            model.showsTrailingClearButton ? "clear" : "no-clear"
        ]
        .joined(separator: "|")
    }

    private var canReturnFromFolderBrowsingUsingDelete: Bool {
        model.isBrowsingFolder &&
        model.query.isEmpty &&
        !model.isPresentingIntegration
    }

    private var usesSearchResultsMotion: Bool {
        palette.topScreen == nil &&
        palette.argumentBar == nil &&
        !model.isInEmojiMode &&
        !model.isPresentingIntegration &&
        !model.isPresentingWebResult
    }

    private var resultsSurfaceMotion: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.14)
    }

    private var surfaceHeightAnimation: Animation? {
        if usesSearchResultsMotion {
            return resultsSurfaceMotion
        }
        return reduceMotion ? nil : DroppyAnimation.shelfSurfaceContainer(for: nil)
    }

    // MARK: - Header chips

    private func scopeChip(title: String, path: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title)
                .font(ThunderstormStyle.Fonts.chip)
                .lineLimit(1)

            Text(verbatim: path)
                .font(.system(size: ThunderstormStyle.scaled(10), weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, ThunderstormStyle.Gap.relaxed)
        .padding(.vertical, ThunderstormStyle.Gap.tight)
        .background(
            RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.footerButton, style: .continuous)
                .fill(ThunderstormStyle.Ink.controlFill)
        )
    }

    /// A running command's chip: its name, and the stage extensions are at.
    private func extensionChip(title: String) -> some View {
        HStack(spacing: ThunderstormStyle.Gap.snug) {
            Image(systemName: "puzzlepiece.extension")
                .font(ThunderstormStyle.Fonts.chipGlyph)

            // The language picker's alpha mark: two spaces, italic, secondary.
            Text(DroppyAppLanguage.optionLabel(title, markedAlpha: true))
                .font(ThunderstormStyle.Fonts.chip)
                .lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, ThunderstormStyle.Gap.relaxed)
        .padding(.vertical, ThunderstormStyle.Gap.snug)
        .background(
            RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.footerButton, style: .continuous)
                .fill(ThunderstormStyle.Ink.controlFill)
        )
        .fixedSize()
    }

    private func modeChip(title: String, symbolName: String) -> some View {
        HStack(spacing: ThunderstormStyle.Gap.snug) {
            Image(systemName: symbolName)
                .font(ThunderstormStyle.Fonts.chipGlyph)

            Text(verbatim: title)
                .font(ThunderstormStyle.Fonts.chip)
                .lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, ThunderstormStyle.Gap.relaxed)
        .padding(.vertical, ThunderstormStyle.Gap.snug)
        .background(
            RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.footerButton, style: .continuous)
                .fill(ThunderstormStyle.Ink.controlFill)
        )
    }

    // MARK: - Actions

    private func clearQuery() {
        dismissMenus()
        isResultNavigationActive = false
        if let screen = palette.topScreen {
            screen.query = ""
            return
        }
        model.clearActiveInput()
    }

    /// Opens a row the launcher's way: an entry that takes values asks for
    /// them in the argument bar first. A number key or a hotkey is habit,
    /// not a choice among matches, so it does not teach the ranking.
    private func openResult(_ result: ThunderstormSearchResult, teachesRanking: Bool = true) {
        dismissMenus()
        isSteppingSelectionWithKeys = false
        if presentArgumentsIfNeeded(for: result, teachesRanking: teachesRanking) { return }
        model.open(result: result, teachesRanking: teachesRanking)
    }

    /// Return on the root list, a folder or the droplet list.
    private func submit() {
        if model.isInEmojiMode {
            model.commitSelectedEmoji()
            return
        }
        if !model.isPresentingDropletsLibrary,
           !model.isPresentingIntegration, !model.isPresentingWebResult,
           let selected = model.selectedResult,
           presentArgumentsIfNeeded(for: selected) {
            return
        }
        model.openSelectedResult()
    }

    /// A compact-bar favourite: opened as its row would be (by ⌘1 to ⌘5
    /// without teaching the ranking).
    private func openFavorite(_ favorite: ThunderstormSearchResult, teachesRanking: Bool = true) {
        openResult(favorite, teachesRanking: teachesRanking)
    }

    // MARK: - Argument bar

    @discardableResult
    private func presentArgumentsIfNeeded(for result: ThunderstormSearchResult, teachesRanking: Bool = true) -> Bool {
        guard let request = ThunderstormArguments.request(for: result) else { return false }
        dismissMenus()
        palette.presentArguments(
            request,
            restoreQuery: model.query.trimmingCharacters(in: .whitespaces),
            standalone: false,
            teachesRanking: teachesRanking
        )
        return true
    }

    /// An alias or keyword and a space, on the root search: that entry's
    /// argument bar, waiting for the rest.
    private func openArgumentsForTypedKeyword(_ query: String) {
        guard isOnRootScreen, !model.isInEmojiMode,
              query.hasSuffix(" "), !query.hasSuffix("  ") else { return }
        if let entry = model.aliasArgumentEntry, entry.remainder.isEmpty,
           let request = ThunderstormArguments.request(forEntryID: entry.entryID) {
            palette.presentArguments(request, restoreQuery: entry.alias, standalone: false)
            return
        }
        let keyword = query.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty, !keyword.contains(" "),
              let request = ThunderstormArguments.request(forKeyword: keyword) else { return }
        palette.presentArguments(request, restoreQuery: keyword, standalone: false)
    }

    /// What is typed in root search, read as an entry that takes values: an
    /// alias with what follows it ("g cats"), or an alias or keyword alone.
    /// What follows fills the first field.
    private func typedArgumentMatch() -> (request: ThunderstormArgumentRequest, prefill: String, restoreQuery: String)? {
        if let entry = model.aliasArgumentEntry,
           let request = ThunderstormArguments.request(forEntryID: entry.entryID) {
            return (request, entry.remainder, entry.alias)
        }
        let typed = model.query.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return nil }
        if !typed.contains(" ") {
            guard let request = ThunderstormArguments.request(forKeyword: typed) else { return nil }
            return (request, "", typed)
        }
        guard let match = ThunderstormArguments.request(forTypedText: typed) else { return nil }
        return (match.request, match.prefill, String(typed.prefix { $0 != " " }))
    }

    /// The bar's Return, once every required field is filled.
    private func runArgumentBar() {
        guard let bar = palette.argumentBar else { return }
        // A required field is still empty: the keyboard goes there instead.
        if bar.revealMissingRequired() { return }
        let request = bar.request
        let values = bar.values
        let perform = request.perform
        let restoreQuery = bar.restoreQuery
        if bar.teachesRanking {
            ThunderstormUsageStore.shared.recordSelection(
                for: ThunderstormSearchResult.UsageIdentifier.command(request.commandID)
            )
        }
        palette.dismissArguments()
        switch request.completion {
        case .closesPanel:
            if !model.query.isEmpty, model.query != restoreQuery { model.query = restoreQuery }
            ThunderstormWindowController.shared.dismissForExternalAction {
                perform(values)
            }
        case .keepsPanelOpen:
            perform(values)
        }
    }

    /// Leaves the bar for the search it came from, or, opened on its own,
    /// closes the panel.
    private func leaveArgumentBar() {
        guard let bar = palette.argumentBar else { return }
        if bar.isStandalone {
            palette.dismissArguments()
            onClose(true)
            return
        }
        let restoreQuery = bar.restoreQuery
        palette.dismissArguments()
        if model.query != restoreQuery {
            model.query = restoreQuery
        }
    }

    // MARK: - Root memory

    /// The root's text and highlight, recorded while the root is what shows.
    private func noteRootState() {
        guard isOnRootScreen else { return }
        rootQuery = model.query
        rootSelection = model.selectedItemID
    }

    /// Back on the root from a screen above it: its text and highlight
    /// return. A screen that cleared the field (a folder, a command) is what
    /// makes this needed; one that left it alone changes nothing here.
    private func restoreRootState() {
        if let rootSelection {
            pendingRootSelection = ThunderstormLauncherMemory.PendingSelection(query: rootQuery, id: rootSelection)
        }
        if model.query.isEmpty, !rootQuery.isEmpty {
            model.query = rootQuery
        } else if model.query.isEmpty, model.results.isEmpty, !ThunderstormWindowMode.isCompact {
            // A folder left the list empty: the idle listing again.
            model.handleQueryChange(from: "")
        }
        applyPendingRootSelection()
    }

    private func applyPendingRootSelection() {
        guard let pending = pendingRootSelection,
              pending.query == model.query,
              model.results.contains(where: { $0.id == pending.id }) else { return }
        pendingRootSelection = nil
        if model.selectedItemID != pending.id {
            model.selectItem(withID: pending.id)
        }
    }

    // MARK: - Moving between screens

    /// The header's back button.
    private func headerBack() {
        if palette.argumentBar != nil {
            leaveArgumentBar()
        } else {
            goBack()
        }
    }

    /// One screen back. A level inside the screen on top (a detail pane
    /// opened from its list) steps back first, also on a screen opened on its
    /// own by its hotkey; at that screen's base, it closes the panel instead
    /// of revealing the root.
    private func goBack() {
        dismissMenus()
        if let screen = palette.topScreen, screen.goBack() {
            isResultNavigationActive = true
            return
        }
        if isAtStandaloneBase {
            onClose(true)
            return
        }
        isResultNavigationActive = true
        if palette.topScreen != nil {
            palette.pop()
        } else if model.extensionSession != nil {
            model.extensionGoBack()
        } else if model.isPresentingWebResult {
            model.dismissWebResult()
        } else if model.isPresentingIntegration {
            model.dismissIntegration()
        } else {
            model.goToParentFolder()
        }
    }

    /// ⌘Esc: the root search, empty, from any depth.
    private func returnToRoot() {
        dismissMenus()
        palette.clearStandalone()
        palette.dismissArguments()
        palette.popAll()
        rootQuery = ""
        rootSelection = nil
        pendingRootSelection = nil
        if model.extensionSession != nil { model.closeExtensionSession() }
        if model.isPresentingWebResult { model.dismissWebResult() }
        var integrationSteps = 0
        while model.isPresentingIntegration, integrationSteps < 32 {
            model.dismissIntegration()
            integrationSteps += 1
        }
        if model.isBrowsingFolder {
            if !model.query.isEmpty { model.query = "" }
            model.clearActiveInput()
        }
        if !model.query.isEmpty { model.query = "" }
        isResultNavigationActive = false
        palette.requestFocus()
    }

    /// ⌘, : Thunderstorm's settings, in the launcher.
    private func openThunderstormSettings() {
        dismissMenus()
        palette.dismissArguments()
        palette.popAll()
        palette.clearStandalone()
        if model.extensionSession != nil { model.closeExtensionSession() }
        model.presentIntegration(id: "settings:thunderstorm")
    }

    /// Escape: a menu, a screen's own overlay (Search Files' filter menu) or
    /// the rename closes first; then, with "Go back, then close", the typed
    /// text clears, then a screen goes back, then the panel closes. With
    /// "Close and reset" it closes at once and the next open starts over.
    private func handleEscape() {
        if closeMenusIfNeeded() { return }
        if let screen = palette.topScreen, screen.dismissOverlay() { return }
        if renameTargetResultID != nil {
            renameTargetResultID = nil
            return
        }
        if ThunderstormPaletteSettings.escapeBehavior == .closeAndReset {
            onClose(true)
            return
        }
        isResultNavigationActive = false
        if model.isInEmojiMode {
            model.clearEmojiTriggerFromQuery()
            return
        }
        if let screen = palette.topScreen {
            if screen.usesSearchField, !screen.query.isEmpty {
                screen.query = ""
            } else {
                goBack()
            }
            return
        }
        if let session = model.extensionSession {
            if session.searchesInHeader, !model.query.isEmpty {
                model.query = ""
            } else {
                goBack()
            }
            return
        }
        // The field filters the root and a folder; on a droplet's page or a
        // web page it holds the root's text, which stays.
        let fieldFiltersThisScreen = !model.isPresentingIntegration
            && !model.isPresentingWebResult
        if fieldFiltersThisScreen, !model.query.isEmpty {
            model.query = ""
            return
        }
        if isSubScreen {
            goBack()
        } else {
            onClose(false)
        }
    }

    /// The Tab cycle: in emoji mode Tab inserts the emoji; text typed in
    /// root search goes to an alias's argument bar, else to the first mode
    /// that takes text (a new AI chat); otherwise Tab and ⇧Tab cycle root
    /// search and the enabled modes (`ThunderstormTabModes`).
    private func handleTab(backward: Bool) -> Bool {
        if model.isInEmojiMode {
            if !backward { model.commitSelectedEmoji() }
            return true
        }
        if let screen = palette.topScreen {
            guard let modeID = screen.tabModeID else { return true }
            cycleTabMode(from: modeID, backward: backward)
            return true
        }
        guard !isSubScreen else { return false }
        let typed = model.query.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty {
            if let match = typedArgumentMatch() {
                palette.presentArguments(match.request, prefill: match.prefill, restoreQuery: match.restoreQuery, standalone: false)
                return true
            }
            if !backward, let mode = ThunderstormTabModes.enabled.first(where: \.acceptsTypedText) {
                openTabMode(mode, typedText: typed)
            }
            return true
        }
        cycleTabMode(from: nil, backward: backward)
        return true
    }

    private func cycleTabMode(from currentID: String?, backward: Bool) {
        let modes = ThunderstormTabModes.enabled
        // Root is position 0, each mode the one after.
        let positions = modes.count + 1
        guard positions > 1 else { return }
        let current = currentID.flatMap { id in modes.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        let next = (current + (backward ? -1 : 1) + positions) % positions
        if next == 0 {
            if palette.topScreen?.tabModeID != nil { palette.pop() }
        } else {
            openTabMode(modes[next - 1], typedText: nil)
        }
    }

    private func openTabMode(_ mode: ThunderstormTabMode, typedText: String?) {
        dismissMenus()
        let screen = mode.make(typedText)
        screen.tabModeID = mode.id
        if palette.topScreen?.tabModeID != nil {
            palette.replaceTop(with: screen)
        } else {
            palette.push(screen)
        }
    }

    /// → on the list: into a folder, a web result, a droplet's settings, or
    /// the next emoji or grid cell.
    private func handleRightArrow() -> Bool {
        if let session = model.extensionSession {
            guard session.screen?.type == "grid" else { return false }
            isResultNavigationActive = true
            session.moveSelection(by: 1)
            return true
        }
        if model.isInEmojiMode {
            isResultNavigationActive = true
            model.emojiMoveSelection(by: 1)
            return true
        }
        if model.isPresentingDropletsLibrary {
            guard model.selectedDropletLibraryItem != nil else { return false }
            isResultNavigationActive = true
            model.openSelectedDropletLibrarySettings()
            return true
        }

        guard !model.isPresentingIntegration,
              !model.isPresentingWebResult else { return false }

        guard let selectedResult = model.selectedResult else { return false }

        // → previews a web row in the panel, whatever Return is set to.
        if selectedResult.kind == .web, selectedResult.url != nil {
            isResultNavigationActive = true
            model.previewWebResult(selectedResult)
            return true
        }

        guard selectedResult.supportsBrowseInPlace else { return false }

        isResultNavigationActive = true
        model.browse(result: selectedResult)
        return true
    }

    /// ← on the list: the previous emoji, out of a web result, the droplet
    /// list or a folder, or out of the list back to the caret.
    private func handleLeftArrow() -> Bool {
        if model.isInEmojiMode {
            isResultNavigationActive = true
            model.emojiMoveSelection(by: -1)
            return true
        }
        if model.isPresentingWebResult {
            isResultNavigationActive = true
            model.dismissWebResult()
            return true
        }
        if model.isPresentingDropletsLibrary {
            isResultNavigationActive = true
            model.dismissIntegration()
            return true
        }
        if model.isBrowsingFolder && model.query.isEmpty {
            isResultNavigationActive = true
            model.goToParentFolder()
            return true
        }
        guard !model.isPresentingIntegration, isResultNavigationActive else { return false }
        isResultNavigationActive = false
        return true
    }

    /// ↓ and ↑ (and ⌃N, ⌃P) through whichever list is up.
    private func handleVerticalStep(_ step: Int) -> Bool {
        if model.isInEmojiMode {
            isResultNavigationActive = true
            model.emojiMoveSelectionRow(by: step)
            return true
        }
        // ↓ on the empty compact bar opens the list under it.
        if step > 0, ThunderstormWindowMode.isCompact, isOnRootScreen,
           model.query.isEmpty, !model.showsResults {
            ThunderstormWindowMode.beginTemporaryExpansion()
            isResultNavigationActive = true
            model.handleQueryChange(from: "")
            return true
        }
        guard (!model.isPresentingIntegration || model.isPresentingDropletsLibrary),
              !model.isPresentingWebResult else { return false }
        isResultNavigationActive = true
        isSteppingSelectionWithKeys = true
        if step > 0 {
            model.selectNextResult()
        } else {
            model.selectPreviousResult()
        }
        return true
    }

    // MARK: - Keys

    private func installKeyMonitorIfNeeded() {
        guard !keyMonitor.isInstalled else { return }

        // The token lives in a `LocalEventMonitorHandle`, never in `Any?`
        // state: this handler captures the view struct, and a token stored in
        // a @State box formed box -> token -> block -> view copy -> box, which
        // `savedValues` kept alive past removal. Every Thunderstorm session
        // leaked one full view copy that way (René's leaks run, 15.0.8).
        keyMonitor.install(matching: .keyDown, handler: NotchWindowController.makeMainThreadLocalEventMonitorHandler { [self] event in
            guard model.isHostWindowVisible else { return event }
            guard let hostWindow = model.currentHostWindow else { return event }
            guard event.window === hostWindow, hostWindow.isVisible else { return event }
            return handleKeyDown(event, in: hostWindow) ? nil : event
        })
    }

    private func removeKeyMonitor() {
        keyMonitor.remove()
    }

    /// Every key the launcher's window receives, before the window routes
    /// it. True when the launcher used it.
    private func handleKeyDown(_ event: NSEvent, in hostWindow: NSWindow) -> Bool {
        // A key used up here never reaches the panel's `sendEvent`, and
        // arrowing through the list is still the user at work: an idle
        // listing update waits for them (`offerIdleListingWhileVisible`).
        (hostWindow as? ThunderstormPanel)?.noteInput()

        // An input method composing text keeps every key: the arrows,
        // Return, Escape and Delete belong to the composition.
        if let editor = hostWindow.firstResponder as? NSTextView, editor.hasMarkedText() { return false }

        // Everywhere: close, settings, back to the root.
        if ThunderstormKeyChord.closePanel.matches(event) {
            onClose(false)
            return true
        }
        if ThunderstormKeyChord.settings.matches(event) {
            openThunderstormSettings()
            return true
        }
        if ThunderstormKeyChord.backToRoot.matches(event) {
            returnToRoot()
            return true
        }

        if let bar = palette.argumentBar {
            switch bar.handle(event) {
            case .handled:
                return true
            case .passThrough:
                return false
            case .submit:
                runArgumentBar()
                return true
            case .leave:
                leaveArgumentBar()
                return true
            }
        }

        // An open menu, then a command's screen, take their keys before
        // the window routes them. They work wherever the keyboard is (the
        // search field, a form's field, nothing at all) and never wait
        // for SwiftUI's focus to catch up with a screen that just
        // changed, which is where ↓ used to go missing on a command.
        if shownMenu != nil {
            return handleMenuKey(event)
        }

        if ThunderstormKeyChord.actions.matches(event) {
            toggleActionsMenu()
            return true
        }

        if let screen = palette.topScreen {
            return handleScreenKey(event, screen: screen, in: hostWindow)
        }

        if let session = model.extensionSession {
            if handleExtensionKey(event, session: session, in: hostWindow) { return true }
            return runActionChord(event, allowsOption: true)
        }

        return handleLauncherKey(event, in: hostWindow)
    }

    /// Whether the search field holds the keyboard, or nothing does. A
    /// field of a droplet's page (or a form) holding it keeps its keys.
    private func searchFieldOwnsKeys(in hostWindow: NSWindow) -> Bool {
        if (hostWindow as? ThunderstormPanel)?.isSearchFieldEditing == true { return true }
        return !(hostWindow.firstResponder is NSText)
    }

    /// The caret sits at the end of what is typed (or nothing is typed).
    private func caretIsAtEnd(in hostWindow: NSWindow) -> Bool {
        guard let editor = hostWindow.firstResponder as? NSTextView, editor.isFieldEditor else { return true }
        let selection = editor.selectedRange()
        return selection.length == 0 && selection.location == (editor.string as NSString).length
    }

    /// ⌘1 to ⌘0, by the number row.
    private func quickOpenSlot(for event: NSEvent) -> Int? {
        (0..<ThunderstormSearchModel.quickOpenSlotCount).first { ThunderstormKeyChord.quickOpen(slot: $0).matches(event) }
    }

    /// The highlighted row's ⌘K actions, for its chords.
    private var currentActionItems: [ThunderstormMenuItem] {
        if palette.argumentBar != nil { return [] }
        if let screen = palette.topScreen { return screen.actions }
        // A command's chords reach the actions inside its submenus too.
        if let session = model.extensionSession { return ThunderstormExtensionMenu.chordItems(for: session) }
        if model.isPresentingDropletsLibrary {
            return model.selectedDropletLibraryItem.map { model.actionMenuItems(forLibraryItem: $0) } ?? []
        }
        guard !model.isInEmojiMode, !model.isPresentingIntegration,
              !model.isPresentingWebResult,
              let selected = model.selectedResult else { return [] }
        return resultActionItems(for: selected)
    }

    /// An action's chord, pressed with its row highlighted: the action
    /// runs without the menu. Only chords with ⌘ or ⌃ (and a command's own
    /// ⌥ chords, as its actions declare them), and never one the search
    /// field edits text with.
    private func runActionChord(_ event: NSEvent, allowsOption: Bool = false) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let hasCommandOrControl = modifiers.contains(.command) || modifiers.contains(.control)
        guard hasCommandOrControl || (allowsOption && modifiers.contains(.option)) else { return false }
        for item in currentActionItems where item.isEnabled {
            guard let chord = item.chord, chord.matches(event) else { continue }
            if hasCommandOrControl {
                guard chord.isDispatchable else { continue }
            } else if ThunderstormKeyChord.reservedForText.contains(chord) {
                continue
            }
            dismissMenus()
            perform(item)
            return true
        }
        return false
    }

    /// An open menu: ↑ ↓ move through it, ↵ runs the highlighted row, ⎋
    /// closes it, a row's chord runs that row, and the key that opened it
    /// (⌘K, ⌘P) closes it again. Typing goes to its filter field.
    private func handleMenuKey(_ event: NSEvent) -> Bool {
        if ThunderstormKeyChord.dropdown.matches(event), shownMenu == .dropdown {
            dismissMenus()
            return true
        }
        if ThunderstormKeyChord.actions.matches(event) {
            if case .actions = shownMenu {
                dismissMenus()
            } else {
                toggleActionsMenu()
            }
            return true
        }
        if ThunderstormKeyChord.nextRow.matches(event) {
            moveMenuSelection(by: 1)
            return true
        }
        if ThunderstormKeyChord.previousRow.matches(event) {
            moveMenuSelection(by: -1)
            return true
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.contains(.command) || modifiers.contains(.control),
           let index = openMenuItems.firstIndex(where: { $0.isEnabled && ($0.chord?.isDispatchable ?? false) && ($0.chord?.matches(event) ?? false) }) {
            activateMenuItem(at: index)
            return true
        }
        guard modifiers.isEmpty else { return false }
        switch event.keyCode {
        case 125:
            moveMenuSelection(by: 1)
        case 126:
            moveMenuSelection(by: -1)
        case 36, 76:
            activateMenuItem(at: menuState.selection)
        case 53:
            dismissMenus()
        default:
            return false
        }
        return true
    }

    /// A pushed screen: it sees its keys first; then Escape, Delete on an
    /// empty field, ⌘[, Return, Tab and the chords of its actions.
    private func handleScreenKey(_ event: NSEvent, screen: ThunderstormScreen, in hostWindow: NSWindow) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53, modifiers.isEmpty {
            handleEscape()
            return true
        }
        if screen.handleKey(event) { return true }
        if ThunderstormKeyChord.previousScreen.matches(event) {
            goBack()
            return true
        }
        let fieldOwnsKeys = searchFieldOwnsKeys(in: hostWindow)
        if (event.keyCode == 51 || event.keyCode == 117), modifiers.isEmpty, fieldOwnsKeys,
           !screen.usesSearchField || screen.query.isEmpty {
            // A held Delete that has just emptied the search stops there:
            // going back takes a fresh press (`handleDeleteOnEmptyField`).
            if !event.isARepeat { goBack() }
            return true
        }
        if event.keyCode == 48, modifiers.isEmpty || modifiers == [.shift] {
            return handleTab(backward: modifiers.contains(.shift))
        }
        if (event.keyCode == 36 || event.keyCode == 76), modifiers.isEmpty, fieldOwnsKeys,
           let primary = screen.primaryAction {
            primary.action()
            return true
        }
        return runActionChord(event)
    }

    /// A command's screen. ↑ ↓ (⌃N ⌃P) move through its rows (a grid's
    /// rows, a page's text, a form's fields, as Tab does), ← → (⌃B ⌃F)
    /// through a grid, ↵ runs the first action and ⌘↵ the second (a form
    /// submits on both), ⎋ clears the search and then steps back, as ⌘[,
    /// ← and Delete on an empty search do, and ⌘P opens the search bar's
    /// dropdown.
    private func handleExtensionKey(_ event: NSEvent, session: ThunderstormExtensionSession, in hostWindow: NSWindow) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let type = session.screen?.type
        var keyCode = event.keyCode
        var effectiveModifiers = modifiers
        // The Emacs keys move as the arrows do.
        if ThunderstormKeyChord.nextRow.matches(event) { keyCode = 125; effectiveModifiers = [] }
        else if ThunderstormKeyChord.previousRow.matches(event) { keyCode = 126; effectiveModifiers = [] }
        else if type == "grid", ThunderstormKeyChord.forwardInGrid.matches(event) { keyCode = 124; effectiveModifiers = [] }
        else if type == "grid", ThunderstormKeyChord.backwardInGrid.matches(event) { keyCode = 123; effectiveModifiers = [] }
        switch (keyCode, effectiveModifiers) {
        case (125, []), (126, []):
            let step = keyCode == 125 ? 1 : -1
            switch type {
            case "list":
                stepExtensionSelection(session, by: step)
            case "grid":
                stepExtensionSelection(session, by: step * max(session.gridColumns, 1))
            case "detail":
                session.scrollDetail(by: CGFloat(step) * 56)
            case "form":
                guard !session.isEditingTextArea else { return false }
                session.moveFormFocus(by: step)
            default:
                return false
            }
            return true
        case (123, []), (124, []):
            if type == "grid" {
                stepExtensionSelection(session, by: keyCode == 124 ? 1 : -1)
                return true
            }
            // ← on an empty search bar steps back; otherwise the caret's.
            guard keyCode == 123, session.searchesInHeader, model.query.isEmpty else { return false }
            goBack()
            return true
        case (51, []), (117, []):
            guard session.searchesInHeader, model.query.isEmpty, searchFieldOwnsKeys(in: hostWindow) else { return false }
            goBack()
            return true
        case (36, []), (76, []):
            if type == "form", session.isEditingTextArea { return false }
            if let primary = session.primaryAction { session.perform(primary) }
            return true
        case (36, [.command]), (76, [.command]):
            if type == "form" {
                if let primary = session.primaryAction { session.perform(primary) }
            } else if let secondary = session.secondaryAction {
                session.perform(secondary)
            }
            return true
        case (48, []), (48, [.shift]):
            guard type == "form" else { return true }
            session.moveFormFocus(by: modifiers.contains(.shift) ? -1 : 1)
            return true
        case (53, []):
            handleEscape()
            return true
        case (33, [.command]):
            goBack()
            return true
        case (35, [.command]):
            guard session.searchBarDropdown != nil else { return false }
            toggleDropdownMenu()
            return true
        default:
            return false
        }
    }

    private func stepExtensionSelection(_ session: ThunderstormExtensionSession, by offset: Int) {
        guard let type = session.screen?.type, type == "list" || type == "grid" else { return }
        isResultNavigationActive = true
        isSteppingSelectionWithKeys = true
        session.moveSelection(by: offset)
    }

    /// The launcher's own screens: the root list, a folder, a droplet's
    /// page, a web result, the droplet list, the emoji grid.
    private func handleLauncherKey(_ event: NSEvent, in hostWindow: NSWindow) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let fieldOwnsKeys = searchFieldOwnsKeys(in: hostWindow)

        // Escape answers wherever the keyboard is: a droplet page's own
        // field holding it still leaves the page.
        if event.keyCode == 53, modifiers.isEmpty {
            handleEscape()
            return true
        }

        if ThunderstormKeyChord.previousScreen.matches(event), isSubScreen {
            goBack()
            return true
        }

        // ⌘1 to ⌘0: the first ten rows, or on the empty compact bar its
        // favourites.
        if let slot = quickOpenSlot(for: event) {
            if showsFavoritesStrip {
                guard slot < ThunderstormFavoritesStripLoader.visibleCount, palette.favorites.indices.contains(slot) else { return true }
                openFavorite(palette.favorites[slot], teachesRanking: false)
                return true
            }
            if let result = model.quickOpenResult(at: slot) {
                openResult(result, teachesRanking: false)
                return true
            }
            return false
        }

        // A hover the emoji grid has not handed over yet (it waits for the
        // pointer to rest) is the selection every key below acts on.
        if model.isInEmojiMode {
            ThunderstormEmojiPointerSelection.shared.commit(to: model)
        }

        // ⌃N ⌃P step like ↓ ↑; ⌃F ⌃B like → ← in the emoji grid.
        if ThunderstormKeyChord.nextRow.matches(event), fieldOwnsKeys {
            return handleVerticalStep(1)
        }
        if ThunderstormKeyChord.previousRow.matches(event), fieldOwnsKeys {
            return handleVerticalStep(-1)
        }
        if model.isInEmojiMode, ThunderstormKeyChord.forwardInGrid.matches(event) {
            return handleRightArrow()
        }
        if model.isInEmojiMode, ThunderstormKeyChord.backwardInGrid.matches(event) {
            return handleLeftArrow()
        }
        // The emoji grid's ⌘↵ and ⌥↵ (`ThunderstormEmojiActions`).
        if model.isInEmojiMode, ThunderstormEmojiActions.handleKey(event, model: model) {
            return true
        }

        if runActionChord(event) { return true }

        // The rest are the list's keys, and only while the search field (or
        // nothing) holds the keyboard.
        guard fieldOwnsKeys else { return false }
        // Arrows may carry the function and keypad flags; only the editing
        // modifiers make an arrow something else.
        switch event.keyCode {
        case 125 where modifiers.isEmpty:
            return handleVerticalStep(1)
        case 126 where modifiers.isEmpty:
            return handleVerticalStep(-1)
        case 124 where modifiers.isEmpty:
            // Keep ordinary caret movement inside the query; at its end, →
            // enters the highlighted row.
            if model.isInEmojiMode || model.isPresentingDropletsLibrary { return handleRightArrow() }
            guard caretIsAtEnd(in: hostWindow) else { return false }
            return handleRightArrow()
        case 123 where modifiers.isEmpty:
            return handleLeftArrow()
        case 36 where modifiers.isEmpty || modifiers == [.shift],
             76 where modifiers.isEmpty || modifiers == [.shift]:
            submit()
            return true
        case 48 where modifiers.isEmpty || modifiers == [.shift]:
            return handleTab(backward: modifiers.contains(.shift))
        case 49 where modifiers.isEmpty:
            return handleSpaceOnEmptyRoot()
        case 51 where modifiers.isEmpty, 117 where modifiers.isEmpty:
            return handleDeleteOnEmptyField(isRepeat: event.isARepeat)
        default:
            return false
        }
    }

    /// Space on the empty root search opens Search Files.
    private func handleSpaceOnEmptyRoot() -> Bool {
        guard isOnRootScreen, model.query.isEmpty, !model.isInEmojiMode else { return false }
        dismissMenus()
        palette.push(ThunderstormFileSearchScreen())
        return true
    }

    /// Delete on an empty field goes back a screen, on every screen. Only a
    /// fresh press does: Delete held to clear the search repeats about 30
    /// times a second, so the repeat right after the last character went
    /// used to leave the screen, or walk up a folder per repeat, before the
    /// key could be let go. The repeats are swallowed instead.
    private func handleDeleteOnEmptyField(isRepeat: Bool) -> Bool {
        if canReturnFromFolderBrowsingUsingDelete {
            guard !isRepeat else { return true }
            isResultNavigationActive = true
            model.goToParentFolder()
            return true
        }
        guard model.query.isEmpty, isSubScreen else { return false }
        guard !isRepeat else { return true }
        goBack()
        return true
    }

    // MARK: - Focus

    /// A command's list or grid, a pushed screen with a search, and the
    /// launcher's own search, type into the search field: it takes the
    /// keyboard back whenever one arrives, after a form that had it
    /// disabled too. A form puts it in its first field itself, and the
    /// argument bar keeps it in its own fields.
    private func focusSearchFieldForCommand() {
        guard palette.argumentBar == nil, shownMenu == nil, isSearchFieldEnabled else { return }
        DispatchQueue.main.async {
            guard palette.argumentBar == nil, shownMenu == nil else { return }
            (model.currentHostWindow as? ThunderstormPanel)?.focusSearchField()
            isSearchFieldFocused = true
        }
    }

    /// Its token and task live in `memory`: as `@State` each write cost a
    /// launcher body pass on every open for values no body reads.
    private func focusSearchField() {
        memory.focusTask?.cancel()
        let token = UUID()
        memory.focusRequestToken = token

        memory.focusTask = Task { @MainActor in
            let delays: [UInt64] = [12_000_000, 120_000_000, 260_000_000]
            for delay in delays {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled, memory.focusRequestToken == token else { return }
                // The argument bar and an open menu keep the keyboard in
                // their own fields.
                guard palette.argumentBar == nil, shownMenu == nil else { return }
                // So does a screen with no search field (a command's form, a
                // detail page, the AI chat's composer): writing focus to the
                // stepped-aside field raced the screen's own field for the
                // last word on every open. A push or pop asks again through
                // `focusSearchFieldForCommand`, which has the same guard.
                guard isSearchFieldEnabled else { return }
                // SwiftUI and AppKit agree the field has the keyboard: this
                // pass has nothing to do. When they disagree the write still
                // happens (the arrow keys read this state), and it can no
                // longer select what is typed: the panel keeps a running edit
                // as it is (`ThunderstormPanel.makeFirstResponder`).
                let panel = model.currentHostWindow as? ThunderstormPanel
                let isEditing = panel?.isSearchFieldEditing == true
                if isSearchFieldFocused, isEditing { continue }
                ThunderstormDiagnostics.log("focus retry swiftUI=\(isSearchFieldFocused) editing=\(isEditing)")
                if isSearchFieldFocused {
                    // SwiftUI already names the field, so writing true again
                    // changes nothing, while AppKit has not started its edit:
                    // typing then showed no caret and ⌘A and Escape beeped
                    // (Trench 773f5d76). Hand AppKit the field directly.
                    panel?.focusSearchField()
                }
                isSearchFieldFocused = true
            }
        }
    }
}

// MARK: - Handler memory

/// The launcher view's memory between key presses and changes that nothing
/// draws (`ThunderstormView.memory`). A reference held in `@State`, so the
/// handlers write it freely: a plain `@State` for each of these re-rendered
/// the whole launcher on every keystroke for values no body reads.
@MainActor
private final class ThunderstormLauncherMemory {
    struct PendingSelection: Equatable {
        let query: String
        let id: String
    }

    var isResultNavigationActive = false
    var isSteppingSelectionWithKeys = false
    var rootQuery = ""
    var rootSelection: String?
    var pendingRootSelection: PendingSelection?
    /// The focus retries under way (`ThunderstormView.focusSearchField`),
    /// and the request they answer.
    var focusTask: Task<Void, Never>?
    var focusRequestToken = UUID()
}

// MARK: - Footer

/// What the footer's controls do, pointed at the launcher on every pass
/// (`ThunderstormView.configureFooterActions`) and held by reference, so the
/// footer's value compares equal while what it shows stays the same.
@MainActor
final class ThunderstormFooterActions {
    var openAppMenu: () -> Void = {}
    var runPrimary: () -> Void = {}
    var toggleActions: () -> Void = {}
    var statusAction: (ThunderstormStatusMessage) -> Void = { _ in }
}

/// The footer: floating controls, no bar. The app menu circle, the primary
/// action and the Actions toggle in one glass capsule, and the status pill in
/// the middle. The edge dissolve ghosts the rows passing beneath. An
/// equatable value of what it shows, so a launcher pass that changes none of
/// it skips it.
private struct ThunderstormFooterBar: View, Equatable {
    /// The primary action's verb, or nil when Return does nothing here.
    let primaryTitle: String?
    /// A command's own keys for its primary action, when it has more than
    /// Return.
    let primaryKeyCaps: [String]?
    let hasActions: Bool
    let status: ThunderstormStatusMessage?
    let actions: ThunderstormFooterActions

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.primaryTitle == rhs.primaryTitle
            && lhs.primaryKeyCaps == rhs.primaryKeyCaps
            && lhs.hasActions == rhs.hasActions
            && lhs.status == rhs.status
            && lhs.actions === rhs.actions
    }

    var body: some View {
        ThunderstormFooterLayout(gap: ThunderstormStyle.Gap.standard) {
            ThunderstormMenuCircleButton { actions.openAppMenu() }
                .layoutValue(key: ThunderstormFooterSlot.self, value: .leading)
            if let primaryTitle {
                actionGroup(primaryTitle: primaryTitle)
                    .layoutValue(key: ThunderstormFooterSlot.self, value: .trailing)
            }
            // The status pill takes the footer's middle, above the rest.
            if let status {
                ThunderstormStatusPill(message: status, fitsOfferedWidth: true) {
                    actions.statusAction(status)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .layoutValue(key: ThunderstormFooterSlot.self, value: .middle)
            }
        }
        .padding(.horizontal, ThunderstormStyle.Gap.standard)
        .frame(height: ThunderstormStyle.Metric.footerHeight)
        .frame(maxWidth: .infinity)
        .animation(DroppyAnimation.hoverQuick, value: primaryTitle != nil)
        .animation(DroppyAnimation.hoverQuick, value: hasActions)
        .animation(DroppyAnimation.hoverQuick, value: status)
    }

    /// The primary action and the Actions toggle sharing one glass capsule.
    private func actionGroup(primaryTitle: String) -> some View {
        HStack(spacing: 2) {
            ThunderstormBarButton(action: { actions.runPrimary() }) {
                HStack(spacing: ThunderstormStyle.Gap.snug) {
                    Text(verbatim: primaryTitle)
                        .font(ThunderstormStyle.Fonts.footer)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let primaryKeyCaps {
                        ThunderstormKeyCaps(caps: primaryKeyCaps)
                    } else {
                        ThunderstormKeyCap(text: "↵")
                    }
                }
            }
            if hasActions {
                ThunderstormBarButton(action: { actions.toggleActions() }) {
                    HStack(spacing: ThunderstormStyle.Gap.snug) {
                        Text(verbatim: String(localized: "Actions"))
                            .font(ThunderstormStyle.Fonts.footer)
                            .foregroundStyle(ThunderstormStyle.Ink.secondary)
                        ThunderstormKeyCaps(caps: ["⌘", "K"])
                    }
                }
            }
        }
        .padding(ThunderstormStyle.Gap.tight)
        .thunderstormFrostedGlass(in: Capsule())
    }
}

/// A screen's own footer (`ThunderstormScreen.makeFooter`): its content
/// across the footer at the insets the launcher's controls keep (the menu
/// circle sat 8 points from the bottom and the leading edge), at least the
/// footer's height and growing upward past it. The status pill floats just
/// above it, over the screen, since the footer keeps no middle free for it.
private struct ThunderstormScreenFooter: View {
    let content: AnyView
    let status: ThunderstormStatusMessage?
    let actions: ThunderstormFooterActions

    var body: some View {
        let height = ThunderstormStyle.Metric.footerHeight
        content
            .padding(.horizontal, ThunderstormStyle.Gap.standard)
            .padding(.vertical, (height - ThunderstormStyle.Metric.footerCircle) / 2)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .bottom)
            .overlay(alignment: .top) {
                if let status {
                    ThunderstormStatusPill(message: status) {
                        actions.statusAction(status)
                    }
                    .alignmentGuide(.top) { $0[.bottom] + ThunderstormStyle.Gap.standard }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .animation(DroppyAnimation.hoverQuick, value: status)
    }
}

/// Where a footer control sits (`ThunderstormFooterLayout`).
private enum ThunderstormFooterSlot: LayoutValueKey {
    enum Slot {
        case leading
        case middle
        case trailing
    }

    static let defaultValue: Slot = .leading
}

/// The footer's places: the menu circle at the leading edge, the primary
/// action and Actions at the trailing edge, and the status pill centred on
/// the footer. A pill too wide for the centre (a German or Russian message
/// with its Undo) used to run over the action buttons, glass over glass; it
/// now slides toward the leading side just far enough to keep `gap` clear
/// of both controls, and narrows, its message truncating, only when even
/// the whole room between them is too small.
private struct ThunderstormFooterLayout: Layout {
    /// The room kept between the pill and the control beside it.
    var gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        // The width and height on offer (the footer's frame sets both), or
        // what the controls need side by side when asked for an ideal size.
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
            ?? sizes.reduce(CGFloat(0)) { $0 + $1.width }
        let height = proposal.height.flatMap { $0.isFinite ? $0 : nil }
            ?? (sizes.map(\.height).max() ?? 0)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var roomStart = bounds.minX
        var roomEnd = bounds.maxX
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            switch subview[ThunderstormFooterSlot.self] {
            case .leading:
                subview.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size))
                roomStart = max(roomStart, bounds.minX + size.width + gap)
            case .trailing:
                subview.place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: ProposedViewSize(size))
                roomEnd = min(roomEnd, bounds.maxX - size.width - gap)
            case .middle:
                break
            }
        }
        let room = max(0, roomEnd - roomStart)
        for subview in subviews where subview[ThunderstormFooterSlot.self] == .middle {
            let ideal = subview.sizeThatFits(.unspecified)
            let width = min(ideal.width, room)
            let centred = bounds.midX - width / 2
            let x = min(max(centred, roomStart), roomStart + room - width)
            subview.place(
                at: CGPoint(x: x, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: width, height: ideal.height)
            )
        }
    }
}

// MARK: - Result list

/// One flat list of headers and rows, so the lazy stack diffs by identity
/// and headers never consume a selection index. A result row carries what
/// it draws beside the result: its ⌘ slot and its alias.
private enum ThunderstormLauncherListRow: Identifiable, Equatable {
    /// A heading, keyed by its section's id: titles can repeat.
    case header(id: String, title: String, isFirst: Bool)
    case result(ThunderstormSearchResult, slotKey: String?, alias: String?)

    var id: String {
        switch self {
        case .header(let id, _, _): return "header:" + id
        case .result(let result, _, _): return result.id
        }
    }
}

/// The list as drawn: each of the model's sections (`listSections`) under
/// its heading, rows no section covers following without one. Built again
/// only when the results, their sections or the entries change; every other
/// body pass of the launcher reuses it, and `revision` says when it changed.
@MainActor
private final class ThunderstormLauncherRowsCache {
    private struct Key: Equatable {
        let resultsRevision: UInt64
        let entryRevision: UInt64
        let sections: [ThunderstormListSection]
    }

    private var key: Key?
    private var rows: [ThunderstormLauncherListRow] = []
    private var revision: UInt64 = 0

    func rows(for model: ThunderstormSearchModel) -> (rows: [ThunderstormLauncherListRow], revision: UInt64) {
        let sections = model.listSections
        let key = Key(resultsRevision: model.resultsRevision, entryRevision: model.entryRevision, sections: sections)
        if key != self.key {
            self.key = key
            rows = Self.build(model: model, sections: sections)
            revision &+= 1
        }
        return (rows, revision)
    }

    private static func build(
        model: ThunderstormSearchModel,
        sections: [ThunderstormListSection]
    ) -> [ThunderstormLauncherListRow] {
        let results = model.results
        guard !results.isEmpty else { return [] }
        func row(_ index: Int) -> ThunderstormLauncherListRow {
            let result = results[index]
            // "1" to "0" for the first ten rows.
            let slotKey = index < ThunderstormSearchModel.quickOpenSlotCount
                ? model.quickOpenHint(forResultID: result.id).map { String($0.dropFirst()) }
                : nil
            return .result(result, slotKey: slotKey, alias: model.alias(for: result))
        }
        var rows: [ThunderstormLauncherListRow] = []
        rows.reserveCapacity(results.count + sections.count)
        var covered = 0
        for section in sections {
            let range = section.range.clamped(to: results.indices)
            guard !range.isEmpty, range.lowerBound >= covered else { continue }
            if range.lowerBound > covered {
                rows.append(contentsOf: (covered..<range.lowerBound).map(row))
            }
            rows.append(.header(id: section.id, title: section.title, isFirst: rows.isEmpty))
            rows.append(contentsOf: range.map(row))
            covered = range.upperBound
        }
        if covered < results.count {
            rows.append(contentsOf: (covered..<results.count).map(row))
        }
        return rows
    }
}

/// What a result row does, keyed by the row's result rather than captured
/// per row: one object the launcher points at itself on every pass
/// (`ThunderstormView.configureRowActions`). Rows hold it by reference, so a
/// row's value stays equal across passes and only rows that changed redraw.
@MainActor
final class ThunderstormResultRowActions {
    var open: (ThunderstormSearchResult) -> Void = { _ in }
    /// A click with "Open with: Double click": selects without opening.
    var select: (ThunderstormSearchResult) -> Void = { _ in }
    var openActions: (ThunderstormSearchResult) -> Void = { _ in }
    var beginDrag: (ThunderstormSearchResult) -> Void = { _ in }
    var endRename: () -> Void = {}
    var saveRename: (ThunderstormSearchResult) -> Void = { _ in }
}

/// The launcher's result list. An equatable value: it draws again only when
/// its rows, the highlight, the rename or the click setting changed, never
/// for the rest of the launcher's state, and never for a scroll request
/// (those go through `scroller`, by reference).
private struct ThunderstormResultsList: View, Equatable {
    let rows: [ThunderstormLauncherListRow]
    let rowsRevision: UInt64
    let selectedID: String?
    let firstResultID: String?
    let scroller: ThunderstormScrollChannel
    let renamingID: String?
    let opensOnDoubleClick: Bool
    let entryRevision: UInt64
    let actions: ThunderstormResultRowActions
    let renameText: Binding<String>

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.rowsRevision == rhs.rowsRevision
            && lhs.selectedID == rhs.selectedID
            && lhs.firstResultID == rhs.firstResultID
            && lhs.scroller === rhs.scroller
            && lhs.renamingID == rhs.renamingID
            && lhs.opensOnDoubleClick == rhs.opensOnDoubleClick
            && lhs.entryRevision == rhs.entryRevision
            && lhs.actions === rhs.actions
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    // One view type per element, so the lazy stack can
                    // template the rows by id; ForEach's identity is the
                    // row's id, which `scrollTo` finds.
                    ForEach(rows) { row in
                        ThunderstormLauncherListRowView(
                            row: row,
                            isSelected: row.id == selectedID,
                            isRenaming: row.id == renamingID,
                            opensOnDoubleClick: opensOnDoubleClick,
                            entryRevision: entryRevision,
                            actions: actions,
                            renameText: renameText
                        )
                        .equatable()
                    }
                }
                .padding(.horizontal, ThunderstormStyle.Gap.standard)
                .padding(.top, ThunderstormStyle.Gap.tight)
                .padding(.bottom, ThunderstormStyle.Gap.standard)
                .thunderstormSuppressesSystemScrollers()
            }
            .thunderstormEdgeDissolve()
            .thunderstormSlimScrollbar()
            // Snap to the origin on the first row so its header shows too.
            .thunderstormKeepsSelectionInView(
                scroller,
                selectedID: selectedID,
                isFirstRow: selectedID != nil && selectedID == firstResultID,
                proxy: proxy
            )
        }
    }
}

/// One element of the list, a heading or a result, as a single view: the
/// row's own switch lives here rather than at the top of ForEach's content.
private struct ThunderstormLauncherListRowView: View, Equatable {
    let row: ThunderstormLauncherListRow
    let isSelected: Bool
    let isRenaming: Bool
    let opensOnDoubleClick: Bool
    let entryRevision: UInt64
    let actions: ThunderstormResultRowActions
    let renameText: Binding<String>

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row
            && lhs.isSelected == rhs.isSelected
            && lhs.isRenaming == rhs.isRenaming
            && lhs.opensOnDoubleClick == rhs.opensOnDoubleClick
            && lhs.entryRevision == rhs.entryRevision
            && lhs.actions === rhs.actions
    }

    var body: some View {
        switch row {
        case .header(_, let title, let isFirst):
            ThunderstormSectionHeader(title: title, isFirst: isFirst)
        case .result(let result, let slotKey, let alias):
            ThunderstormResultCell(
                result: result,
                isSelected: isSelected,
                slotKey: slotKey,
                alias: alias,
                entryRevision: entryRevision,
                isRenaming: isRenaming,
                opensOnDoubleClick: opensOnDoubleClick,
                actions: actions,
                renameText: renameText
            )
            .equatable()
            .frame(height: ThunderstormLayout.resultsRowHeight)
            .thunderstormMeasuresSelection(isSelected)
        }
    }
}

/// One result row with everything it answers to: a click, a double click,
/// a right click, a drag, and the rename popover. Its actions come from
/// `ThunderstormResultRowActions` by reference, so the value compares equal
/// until something the row draws changes.
private struct ThunderstormResultCell: View, Equatable {
    let result: ThunderstormSearchResult
    let isSelected: Bool
    let slotKey: String?
    let alias: String?
    let entryRevision: UInt64
    let isRenaming: Bool
    let opensOnDoubleClick: Bool
    let actions: ThunderstormResultRowActions
    let renameText: Binding<String>

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.result == rhs.result
            && lhs.isSelected == rhs.isSelected
            && lhs.slotKey == rhs.slotKey
            && lhs.alias == rhs.alias
            && lhs.entryRevision == rhs.entryRevision
            && lhs.isRenaming == rhs.isRenaming
            && lhs.opensOnDoubleClick == rhs.opensOnDoubleClick
            && lhs.actions === rhs.actions
    }

    var body: some View {
        let result = result
        let actions = actions
        let row = ThunderstormLauncherRow(
            result: result,
            isSelected: isSelected,
            slotKey: slotKey,
            alias: alias,
            entryRevision: entryRevision
        )
        .accessibilityElement(children: .combine)
        // The keyboard's highlight, which Return acts on, is the selection.
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            actions.open(result)
        }
        // A click opens the row, or with "Open with: Double click" selects
        // it and a double click opens it; the keyboard and the right button
        // are what choose without opening.
        .onTapGesture {
            if opensOnDoubleClick {
                actions.select(result)
            } else {
                actions.open(result)
            }
        }
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                guard opensOnDoubleClick else { return }
                actions.open(result)
            }
        )
        .thunderstormRightClick {
            actions.openActions(result)
        }
        .droppyPopover(
            isPresented: Binding(
                get: { isRenaming },
                set: { presented in
                    if !presented { actions.endRename() }
                }
            ),
            arrowEdge: .top,
            usesNativeChrome: true
        ) {
            DroppyRenamePopover(
                text: renameText.wrappedValue,
                title: String(localized: "Rename"),
                placeholder: result.url?.lastPathComponent ?? result.title,
                activatesOwningPanel: false,
                onSave: {
                    actions.saveRename(result)
                },
                onCancel: {
                    actions.endRename()
                }
            )
        }

        if ThunderstormClipboardService.canDrag(result) {
            row.onDrag {
                actions.beginDrag(result)
                // SwiftUI's drag puts its file types on the pasteboard only at
                // the drop, so Droppy's drag watcher is told up front and the
                // basket reveals on jiggle.
                DragMonitor.shared.forceSetDragging(true, location: NSEvent.mouseLocation)
                return ThunderstormClipboardService.dragItemProvider(for: result)!
            }
        } else {
            row
        }
    }
}

