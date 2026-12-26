import AllieKit
//
//  VelaBootstrap.swift
//  Droppy
//
//  The one place every launcher feature registers itself: its screens
//  (`VelaScreens`), list sections (`VelaEntrySections`), Tab
//  modes (`VelaTabModes`), argument resolvers (`VelaArguments`)
//  and row actions (`VelaRowActions`). It runs once, before the first
//  search model or hotkey needs any of them, and running it again does
//  nothing.
//

import Foundation

@MainActor
enum VelaBootstrap {
    private static var didRun = false

    static func run() {
        guard !didRun else { return }
        didRun = true

        // One line per feature, each on its own line with a blank line
        // around it, so features built side by side merge without touching
        // each other's lines.

        // Hotkeys, triggers and deeplinks
        VelaHotkeysFeature.register()

        // Apps and system actions
        VelaSystemCommands.register()

        // Fallbacks and web
        VelaFallbacks.registerBuiltIns()

        // Quicklinks and snippets
        VelaLibraryActions.register()

        // Script and shell commands
        VelaShellCommandsFeature.register()

        // Clipboard
        VelaClipboardFeature.register()

        // File search
        VelaFileSearchFeature.register()

        // Window management, layouts and workspaces
        VelaWindowsFeature.register()

        // Navigation
        VelaNavigationFeature.register()

        // Calculator, conversions and colours
        VelaCalculatorFeature.register()

        // Notes and emoji
        VelaNotesFeature.register()

        // Calendar, meetings and camera
        VelaMeetingsFeature.register()

        // Extensions
        VelaExtensionsFeature.register()

        // AI chat
        VelaAIFeature.register()

        // AI quick actions and translation
        VelaQuickActionsFeature.register()

        // Backup, import and sync
        VelaBackupFeature.register()
    }
}
