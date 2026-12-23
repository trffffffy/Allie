import DroppyKit
//
//  ThunderstormBootstrap.swift
//  Droppy
//
//  The one place every launcher feature registers itself: its screens
//  (`ThunderstormScreens`), list sections (`ThunderstormEntrySections`), Tab
//  modes (`ThunderstormTabModes`), argument resolvers (`ThunderstormArguments`)
//  and row actions (`ThunderstormRowActions`). It runs once, before the first
//  search model or hotkey needs any of them, and running it again does
//  nothing.
//

import Foundation

@MainActor
enum ThunderstormBootstrap {
    private static var didRun = false

    static func run() {
        guard !didRun else { return }
        didRun = true

        // One line per feature, each on its own line with a blank line
        // around it, so features built side by side merge without touching
        // each other's lines.

        // Hotkeys, triggers and deeplinks
        ThunderstormHotkeysFeature.register()

        // Apps and system actions
        ThunderstormSystemCommands.register()

        // Fallbacks and web
        ThunderstormFallbacks.registerBuiltIns()

        // Quicklinks and snippets
        ThunderstormLibraryActions.register()

        // Script and shell commands
        ThunderstormShellCommandsFeature.register()

        // Clipboard
        ThunderstormClipboardFeature.register()

        // File search
        ThunderstormFileSearchFeature.register()

        // Window management, layouts and workspaces
        ThunderstormWindowsFeature.register()

        // Navigation
        ThunderstormNavigationFeature.register()

        // Calculator, conversions and colours
        ThunderstormCalculatorFeature.register()

        // Notes and emoji
        ThunderstormNotesFeature.register()

        // Calendar, meetings and camera
        ThunderstormMeetingsFeature.register()

        // Extensions
        ThunderstormExtensionsFeature.register()

        // AI chat
        ThunderstormAIFeature.register()

        // AI quick actions and translation
        ThunderstormQuickActionsFeature.register()

        // Backup, import and sync
        ThunderstormBackupFeature.register()
    }
}
