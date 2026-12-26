import DroppyKit
//
//  ThunderstormScreen.swift
//  Droppy
//
//  The launcher's screen stack, as packages see it. A package that needs a
//  screen of its own (the clipboard, file search, an AI chat, a browser of
//  quicklinks) subclasses `ThunderstormScreen`, registers it under an id, and
//  pushes it; it never edits ThunderstormView. The launcher draws the
//  screen's body under its own header and footer, gives it the search field,
//  its ⌘K actions and its keys, and keeps Escape, Delete, ⌘Esc, the back
//  button and the stack's memory the same on every screen:
//
//  - Escape clears what is typed, then goes back a screen, then closes.
//  - Delete on an empty field goes back a screen.
//  - ⌘Esc goes back to the root search from any depth.
//  - A screen keeps its text while another is above it, and gets it back.
//  - A screen opened by its own hotkey opens on its own: Escape closes the
//    panel rather than revealing the root, and the hotkey closes it again.
//
//  Screens are drawn above whatever the launcher itself shows (an extension's
//  command, a folder, a droplet's page), so the stack composes with those.
//

import AppKit
import Combine
import SwiftUI

/// One pushed screen. Subclass it and override what the screen needs.
///
/// The launcher observes the top screen: publish through `@Published`
/// properties (or call `objectWillChange.send()`), and the header and footer
/// follow. They redraw only when what they show changed (title, symbol,
/// placeholder, query, primary action, whether there are actions, the
/// height), so the body must observe the screen itself.
@MainActor
class ThunderstormScreen: ObservableObject, Identifiable {
    /// The id it is registered under (`ThunderstormScreens.register`), which
    /// is also what a hotkey or a deeplink opens it by.
    let id: String
    /// What the header names it, beside the back button.
    @Published var title: String
    @Published var symbolName: String
    /// The prompt in the empty search field.
    @Published var searchPlaceholder: String
    /// The search field's text while this screen is on top. Kept while
    /// another screen is above it, so coming back restores it.
    @Published var query: String = "" {
        didSet {
            guard query != oldValue else { return }
            queryDidChange(query)
        }
    }

    /// Set by the stack when a Tab mode opened this screen (`ThunderstormTabModes`).
    var tabModeID: String?

    init(id: String, title: String, symbolName: String, searchPlaceholder: String? = nil) {
        self.id = id
        self.title = title
        self.symbolName = symbolName
        self.searchPlaceholder = searchPlaceholder ?? String(localized: "Search…")
    }

    // MARK: Override points

    /// False for a screen with no search of its own (a form, a page): the
    /// field steps aside, and Escape and Delete go back at once.
    var usesSearchField: Bool { true }

    /// The surface height this screen wants, header and footer included, or
    /// nil for the full panel.
    var preferredSurfaceHeight: CGFloat? { nil }

    /// The screen under the header.
    func makeBody() -> AnyView { AnyView(EmptyView()) }

    /// What the footer shows in place of the launcher's own controls (the
    /// menu circle, the primary action and Actions), or nil to keep them.
    /// It spans the footer at the controls' insets, at least the footer's
    /// height and growing upward as it needs; the status pill shows above
    /// it. Build it from a view that observes the screen itself.
    func makeFooter() -> AnyView? { nil }

    /// The search field changed.
    func queryDidChange(_ query: String) {}

    /// Keys the screen handles itself, before the launcher's own (the
    /// arrows through its list, Return on its row, its own chords). Return
    /// true for a key it used. Escape, Delete on an empty field, ⌘K, ⌘Esc,
    /// ⌘W and ⌘, are the launcher's and never reach here, and neither does
    /// a key while a menu or the argument bar is up.
    func handleKey(_ event: NSEvent) -> Bool { false }

    /// What Return and the footer's primary button do.
    var primaryAction: ThunderstormMenuItem? { nil }

    /// The ⌘K menu: every action, each with its chord if it has one. The
    /// launcher runs a chord straight from the list.
    var actions: [ThunderstormMenuItem] { [] }

    /// The ⌘K menu's title (the highlighted row's name).
    var actionsTitle: String? { nil }

    /// A level inside the screen to step back out of first (a detail pane
    /// opened from its list). Return true when it stepped back. The back
    /// button, ← and Delete on an empty field ask this before anything else,
    /// also on a screen opened on its own by its hotkey.
    func goBack() -> Bool { false }

    /// Something the screen shows above its own content (a filter menu, a
    /// popover) that Escape closes before anything else: before the typed
    /// text clears, before the screen goes back, and before the panel
    /// closes, whatever Escape is set to. Return true when it closed one.
    func dismissOverlay() -> Bool { false }

    func didAppear() {}
    func willDisappear() {}
}

/// Screens by id, so a hotkey, a deeplink or a Tab mode can open one.
@MainActor
enum ThunderstormScreens {
    private static var factories: [String: @MainActor () -> ThunderstormScreen] = [:]

    static func register(id: String, make: @escaping @MainActor () -> ThunderstormScreen) {
        factories[id] = make
    }

    static func make(id: String) -> ThunderstormScreen? {
        factories[id]?()
    }

    static func isRegistered(_ id: String) -> Bool {
        factories[id] != nil
    }
}

/// The modes Tab cycles through: root search, then each enabled mode in
/// order (an AI chat, the clipboard…), then back to root. ⇧Tab goes the
/// other way. With text typed in root search, Tab hands it to the first
/// enabled mode that takes typed text (a new AI chat).
struct ThunderstormTabMode {
    /// The screen it opens, by its registry id.
    let id: String
    /// Smaller first. AI chat is 10, the clipboard 20.
    let order: Int
    /// Whether it takes text typed in root search.
    let acceptsTypedText: Bool
    let isEnabled: @MainActor () -> Bool
    /// The screen, given the text typed in root search when it takes it.
    let make: @MainActor (_ typedText: String?) -> ThunderstormScreen
}

@MainActor
enum ThunderstormTabModes {
    private(set) static var all: [ThunderstormTabMode] = []

    static func register(_ mode: ThunderstormTabMode) {
        all.removeAll { $0.id == mode.id }
        all.append(mode)
        all.sort { $0.order < $1.order }
    }

    static var enabled: [ThunderstormTabMode] {
        all.filter { $0.isEnabled() }
    }
}
