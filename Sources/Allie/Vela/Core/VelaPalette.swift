import DroppyKit
//
//  ThunderstormPalette.swift
//  Droppy
//
//  The launcher shell's own state, apart from the search model: the stack of
//  pushed screens, the argument bar, the status pill, the compact bar's
//  favourites, and whether the screen on top was opened on its own by a
//  hotkey. The window controller owns one and hands it to the view; packages
//  reach it through the controller (`ThunderstormWindowController.palette`).
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class ThunderstormPaletteState: ObservableObject {
    /// Pushed screens, bottom to top, above whatever the launcher shows.
    @Published private(set) var screens: [ThunderstormScreen] = [] {
        didSet { observeTopScreen() }
    }
    /// The argument bar, while an entry is waiting for values.
    @Published private(set) var argumentBar: ThunderstormArgumentBarState? {
        didSet { observeArgumentBar() }
    }
    /// The status pill on screen.
    @Published private(set) var status: ThunderstormStatusMessage?
    /// The compact bar's favourites, read when the launcher opens.
    @Published private(set) var favorites: [ThunderstormSearchResult] = []
    /// Sends with every open (a fresh one or a resumed one). A signal, not
    /// published state: the launcher observes the palette, and a published
    /// token made every open pay a full launcher body pass, inside the
    /// open's first layout, for a value nothing draws.
    let presentations = PassthroughSubject<Void, Never>()
    /// Changes whenever the search field should take the keyboard back.
    @Published private(set) var focusToken = UUID()
    /// A screen opened on its own by its hotkey: Escape there closes the
    /// panel, and the hotkey closes it again.
    struct Standalone: Equatable {
        /// What opened it (its hotkey's entry id).
        let key: String
        /// The screen it opened (`ThunderstormPaletteState.signature`).
        let signature: String
    }

    private(set) var standalone: Standalone?

    private var topScreenObserver: AnyCancellable?
    /// What the chrome last drew from the top screen.
    private var topScreenChrome: ThunderstormScreenChrome?
    private var topScreenChromeCheckScheduled = false
    private var argumentBarObserver: AnyCancellable?
    /// What the chrome last drew from the argument bar.
    private var argumentBarChrome: ThunderstormArgumentBarChrome?
    private var argumentBarChromeCheckScheduled = false
    private var statusDismissal: Task<Void, Never>?

    var topScreen: ThunderstormScreen? { screens.last }

    // MARK: - Screens

    func push(_ screen: ThunderstormScreen) {
        argumentBar = nil
        screens.append(screen)
        screen.didAppear()
        requestFocus()
    }

    /// Takes the top screen off. False when there was none.
    @discardableResult
    func pop() -> Bool {
        guard let top = screens.popLast() else { return false }
        top.willDisappear()
        requestFocus()
        return true
    }

    func popAll() {
        while pop() {}
    }

    /// Swaps the top screen for `screen` (one Tab mode for the next).
    func replaceTop(with screen: ThunderstormScreen) {
        if let top = screens.popLast() { top.willDisappear() }
        push(screen)
    }

    // MARK: - Argument bar

    func presentArguments(
        _ request: ThunderstormArgumentRequest,
        prefill: String? = nil,
        restoreQuery: String,
        standalone: Bool,
        teachesRanking: Bool? = nil
    ) {
        argumentBar = ThunderstormArgumentBarState(
            request: request,
            prefill: prefill,
            restoreQuery: restoreQuery,
            isStandalone: standalone,
            teachesRanking: teachesRanking
        )
    }

    func dismissArguments() {
        guard argumentBar != nil else { return }
        argumentBar = nil
        requestFocus()
    }

    // MARK: - Status

    func post(_ message: ThunderstormStatusMessage) {
        statusDismissal?.cancel()
        status = message
        let id = message.id
        let duration = message.duration
        statusDismissal = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled, let self, self.status?.id == id else { return }
            self.status = nil
        }
    }

    func dismissStatus() {
        statusDismissal?.cancel()
        statusDismissal = nil
        status = nil
    }

    // MARK: - Standalone screens

    func markStandalone(key: String, signature: String) {
        standalone = Standalone(key: key, signature: signature)
    }

    func clearStandalone() {
        standalone = nil
    }

    /// Which screen is up, as one string: the top pushed screen, else the
    /// command, droplet page, web page or folder the launcher shows, else
    /// the root.
    static func signature(palette: ThunderstormPaletteState, model: ThunderstormSearchModel) -> String {
        if let screen = palette.topScreen { return "screen:\(screen.id)#\(palette.screens.count)" }
        if let session = model.extensionSession { return "extension:\(session.id.uuidString)/\(session.depth)" }
        if let integrationID = model.activeIntegrationID { return "integration:\(integrationID)" }
        if let webID = model.activeWebPresentationID { return "web:\(webID)" }
        if model.isBrowsingFolder { return "folder:\(model.browserFolderURL?.path ?? "")" }
        return "root"
    }

    // MARK: - Favourites

    func reloadFavorites() {
        let loaded = ThunderstormFavoritesStripLoader.load()
        if loaded.map(\.id) != favorites.map(\.id) {
            favorites = loaded
        }
    }

    // MARK: - Opening and closing

    /// A fresh open: no screens, no bar, nothing pinned standalone.
    func reset() {
        popAll()
        argumentBar = nil
        standalone = nil
        dismissStatus()
    }

    /// The launcher is on screen again (fresh or resumed).
    func beginPresentation() {
        if ThunderstormWindowMode.isCompact, ThunderstormPaletteSettings.showsFavoritesStrip {
            reloadFavorites()
        } else if !favorites.isEmpty {
            favorites = []
        }
        presentations.send()
    }

    func requestFocus() {
        focusToken = UUID()
    }

    // MARK: - Surface height

    /// The surface's height for what the palette shows, given the height the
    /// search model asks for. The view draws it and the window controller
    /// hit-tests outside clicks against it, so the two always agree.
    func surfaceHeight(modelHeight: CGFloat) -> CGFloat {
        if let screen = topScreen {
            return screen.preferredSurfaceHeight ?? ThunderstormLayout.expandedHeight
        }
        if let bar = argumentBar, bar.showsOptions {
            let collapsed = ThunderstormLayout.collapsedHeight
            let list = ThunderstormArgumentOptionsList.height(for: bar.visibleOptions.count)
            return max(modelHeight, collapsed + list)
        }
        return modelHeight
    }

    // MARK: - Observation

    /// The view draws its header, footer, glass and masks from a handful of
    /// the top screen's properties. Forwarding every change of the screen
    /// (a selection step, a listing refresh) re-rendered the whole launcher;
    /// the screen's own body observes the screen directly and redraws
    /// alone. So only a change of what the chrome reads reaches the view.
    private func observeTopScreen() {
        topScreenChromeCheckScheduled = false
        guard let screen = topScreen else {
            topScreenObserver = nil
            topScreenChrome = nil
            return
        }
        topScreenChrome = ThunderstormScreenChrome(screen)
        topScreenObserver = screen.objectWillChange
            .sink { [weak self] _ in self?.scheduleTopScreenChromeCheck() }
    }

    /// `objectWillChange` fires before the change lands, so the snapshot is
    /// taken once the change is in: one check per run loop turn, still ahead
    /// of the frame that draws it.
    private func scheduleTopScreenChromeCheck() {
        guard !topScreenChromeCheckScheduled else { return }
        topScreenChromeCheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            withMainThreadIsolation {
                self?.checkTopScreenChrome()
            }
        }
    }

    private func checkTopScreenChrome() {
        guard topScreenChromeCheckScheduled else { return }
        topScreenChromeCheckScheduled = false
        guard let screen = topScreen else { return }
        let chrome = ThunderstormScreenChrome(screen)
        guard chrome != topScreenChrome else { return }
        topScreenChrome = chrome
        objectWillChange.send()
    }

    /// The bar draws itself (`ThunderstormArgumentBarView` and its options
    /// list observe it); the launcher only follows its dropdown, which moves
    /// the surface's height. Typing and the highlight stay in the bar.
    private func observeArgumentBar() {
        argumentBarChromeCheckScheduled = false
        guard let bar = argumentBar else {
            argumentBarObserver = nil
            argumentBarChrome = nil
            return
        }
        argumentBarChrome = ThunderstormArgumentBarChrome(bar)
        argumentBarObserver = bar.objectWillChange
            .sink { [weak self] _ in self?.scheduleArgumentBarChromeCheck() }
    }

    private func scheduleArgumentBarChromeCheck() {
        guard !argumentBarChromeCheckScheduled else { return }
        argumentBarChromeCheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            withMainThreadIsolation {
                self?.checkArgumentBarChrome()
            }
        }
    }

    private func checkArgumentBarChrome() {
        guard argumentBarChromeCheckScheduled else { return }
        argumentBarChromeCheckScheduled = false
        guard let bar = argumentBar else { return }
        let chrome = ThunderstormArgumentBarChrome(bar)
        guard chrome != argumentBarChrome else { return }
        argumentBarChrome = chrome
        objectWillChange.send()
    }
}

/// What the launcher's chrome reads off the top screen: the header's chip and
/// field, the footer's buttons, the surface's height, and, while a menu is
/// up, the ⌘K menu's rows.
private struct ThunderstormScreenChrome: Equatable {
    struct MenuRow: Equatable {
        let id: String
        let title: String
        let symbolName: String
        let beginsGroup: Bool
        let shortcut: [String]?
        let isDestructive: Bool
        let isEnabled: Bool
    }

    let title: String
    let symbolName: String
    let searchPlaceholder: String
    let query: String
    let usesSearchField: Bool
    let preferredSurfaceHeight: CGFloat?
    let primaryActionTitle: String?
    let hasPrimaryAction: Bool
    let hasActions: Bool
    /// Only while a launcher menu is open: the ⌘K menu redraws from these.
    /// With every menu closed, a selection step that changes the
    /// highlighted row's actions leaves the chrome alone.
    let menuTitle: String?
    let menuRows: [MenuRow]?

    @MainActor
    init(_ screen: ThunderstormScreen) {
        title = screen.title
        symbolName = screen.symbolName
        searchPlaceholder = screen.searchPlaceholder
        query = screen.query
        usesSearchField = screen.usesSearchField
        preferredSurfaceHeight = screen.preferredSurfaceHeight
        let primary = screen.primaryAction
        hasPrimaryAction = primary != nil
        primaryActionTitle = primary?.title
        let actions = screen.actions
        hasActions = !actions.isEmpty
        if ThunderstormPointerState.shared.menuOpen {
            menuTitle = screen.actionsTitle
            menuRows = actions.map {
                MenuRow(
                    id: $0.id,
                    title: $0.title,
                    symbolName: $0.symbolName,
                    beginsGroup: $0.beginsGroup,
                    shortcut: $0.shortcut,
                    isDestructive: $0.isDestructive,
                    isEnabled: $0.isEnabled
                )
            }
        } else {
            menuTitle = nil
            menuRows = nil
        }
    }
}

/// What the launcher reads off the argument bar: whether its options list
/// is up, and how many rows it has (the surface's height).
private struct ThunderstormArgumentBarChrome: Equatable {
    let showsOptions: Bool
    let optionCount: Int

    @MainActor
    init(_ bar: ThunderstormArgumentBarState) {
        showsOptions = bar.showsOptions
        optionCount = bar.showsOptions ? bar.visibleOptions.count : 0
    }
}
