import DroppyKit
//
//  ThunderstormPanelCommands.swift
//  Droppy
//
//  Library commands that work inside the launcher. Return on a command
//  normally closes the panel and then runs it on the app behind (open a
//  link, paste a snippet). A command that opens a screen of its own
//  ("Search Quicklinks", "Create Snippet") runs with the panel up instead,
//  so the screen slides in rather than the panel closing and coming back.
//
//  A library provider adopts `ThunderstormPanelCommandProviding` and answers
//  for its in-panel commands; `ThunderstormSearchModel.open(result:)` asks
//  before it closes the panel. The provider's ordinary `action(for:)` stays
//  the way the same command runs from outside the launcher (a hotkey, a
//  droplet launcher), where it should open the panel on its own.
//

import Foundation

@MainActor
protocol ThunderstormPanelCommandProviding: ThunderstormLibraryProvider {
    /// What Return does with the launcher up, or nil for a command that
    /// closes the panel first like any other.
    func panelAction(for commandID: String) -> (@MainActor () -> Void)?
}

@MainActor
enum ThunderstormPanelCommands {
    /// The in-panel action of `commandID`, if its provider has one.
    static func action(for commandID: String) -> (@MainActor () -> Void)? {
        guard let provider = ThunderstormLibrary.provider(for: commandID) as? ThunderstormPanelCommandProviding else {
            return nil
        }
        return provider.panelAction(for: commandID)
    }
}
