import DroppyKit
//
//  ThunderstormLibrarySettings.swift
//  Droppy
//
//  Thunderstorm's library pages in Settings: quicklinks, snippets, the
//  script commands and notes folders (the Backup page is in
//  `ThunderstormLibraryBackupPages.swift`). Each is one of
//  Thunderstorm's own pages (`ThunderstormSettingsPages`), built from native
//  Form sections: the page's title says what it is, so a section carries
//  only its explanation. A quicklink or snippet opens on a page of its own,
//  where every edit is saved as it is made.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Scripts and notes

struct ThunderstormFoldersPage: View {
    @State private var notesFolder = ThunderstormMarkdownNotesProvider.shared.folder

    var body: some View {
        // Shell commands and script commands
        // (`ThunderstormShellCommandsSettings.swift`).
        ThunderstormScriptsAndCommandsSections()
        Section {
            LabeledContent {
                HStack(spacing: 8) {
                    if notesFolder != nil {
                        Button(String(localized: "Stop using")) {
                            ThunderstormMarkdownNotesProvider.shared.setFolder(nil) { reload() }
                        }
                    }
                    Button(String(localized: "Choose…")) {
                        if let url = Self.chooseFolder() {
                            ThunderstormMarkdownNotesProvider.shared.setFolder(url) { reload() }
                        }
                    }
                }
            } label: {
                Text("Notes folder")
                Text(verbatim: notesFolder?.lastPathComponent ?? String(localized: "None"))
            }
        } header: {
            settingsSectionNote("Search and make Markdown notes in a folder you choose.")
        }
    }

    private func reload() {
        notesFolder = ThunderstormMarkdownNotesProvider.shared.folder
    }

    static func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }
}

// MARK: - Pieces

/// A button under a card, on its trailing edge: where System Settings puts
/// the button that acts on the list above it.
struct ThunderstormFooterButton: View {
    let title: String
    var role: ButtonRole? = nil
    let action: () -> Void

    var body: some View {
        HStack {
            Spacer()
            Button(title, role: role, action: action)
                .buttonStyle(.bordered)
        }
        // The same two numbers every footer button in Settings carries:
        // 10pt under the card, flush with its trailing edge.
        .padding(.top, 10)
        .padding(.trailing, -10)
    }
}
