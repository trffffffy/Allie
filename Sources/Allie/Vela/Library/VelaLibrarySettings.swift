import AllieKit
//
//  VelaLibrarySettings.swift
//  Droppy
//
//  Vela's library pages in Settings: quicklinks, snippets, the
//  script commands and notes folders (the Backup page is in
//  `VelaLibraryBackupPages.swift`). Each is one of
//  Vela's own pages (`VelaSettingsPages`), built from native
//  Form sections: the page's title says what it is, so a section carries
//  only its explanation. A quicklink or snippet opens on a page of its own,
//  where every edit is saved as it is made.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Scripts and notes

struct VelaFoldersPage: View {
    @State private var notesFolder = VelaMarkdownNotesProvider.shared.folder

    var body: some View {
        // Shell commands and script commands
        // (`VelaShellCommandsSettings.swift`).
        VelaScriptsAndCommandsSections()
        Section {
            LabeledContent {
                HStack(spacing: 8) {
                    if notesFolder != nil {
                        Button(String(localized: "Stop using")) {
                            VelaMarkdownNotesProvider.shared.setFolder(nil) { reload() }
                        }
                    }
                    Button(String(localized: "Choose…")) {
                        if let url = Self.chooseFolder() {
                            VelaMarkdownNotesProvider.shared.setFolder(url) { reload() }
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
        notesFolder = VelaMarkdownNotesProvider.shared.folder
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
struct VelaFooterButton: View {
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
