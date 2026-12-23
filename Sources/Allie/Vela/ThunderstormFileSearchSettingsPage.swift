import DroppyKit
//
//  ThunderstormFileSearchSettingsPage.swift
//  Droppy
//
//  Settings, Thunderstorm, File search: the folders Search Files looks in
//  (home, cloud storage and iCloud Drive until changed; an empty list finds
//  nothing), what it leaves out (names, wildcards and paths, the list root
//  search shares), and what it reads besides names: file contents from the
//  Mac's own index, and text recognized in images and PDFs. A category
//  page of Thunderstorm's droplet page (`ThunderstormSettingsPages`), so a
//  native Form: a `Group` of sections.
//

import AppKit
import SwiftUI

struct ThunderstormFileSearchSettingsPage: View {
    /// The first searched folder's row; the empty list's row when there is
    /// none (the two never show together).
    static let foldersAnchor = ThunderstormFileSearchFeature.settingsAnchor

    var body: some View {
        Group {
            ThunderstormFileScopesSection()
            ThunderstormFileExclusionsSection()
            ThunderstormFileContentsSection()
        }
    }
}

// MARK: - Searched folders

private struct ThunderstormFileScopesSection: View {
    @State private var scopes = ThunderstormFileScopes.current()
    @State private var isCustomized = ThunderstormFileScopes.isCustomized

    var body: some View {
        Section {
            if scopes.isEmpty {
                DropletControlRow(
                    title: String(localized: "No folders are searched."),
                    localizesTitle: false
                ) {
                    EmptyView()
                }
                .settingsSearchAnchor(ThunderstormFileSearchSettingsPage.foldersAnchor)
            } else {
                ForEach(Array(scopes.enumerated()), id: \.element) { index, path in
                    scopeRow(path)
                        .settingsSearchAnchorIfPresent(index == 0 ? "droplet-thunderstorm-searched-folders" : nil)
                }
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Searched folders")
                settingsSectionNote("Where Search Files looks.")
            }
            .onReceive(NotificationCenter.default.publisher(for: ThunderstormFileScopes.didChange)) { _ in
                scopes = ThunderstormFileScopes.current()
                isCustomized = ThunderstormFileScopes.isCustomized
            }
        } footer: {
            settingsFooterButtonBar {
                if isCustomized {
                    Button(String(localized: "Restore defaults")) {
                        ThunderstormFileScopes.restoreDefaults()
                    }
                }
                Button(String(localized: "Add folder…")) {
                    if let url = ThunderstormFoldersPage.chooseFolder() {
                        ThunderstormFileScopes.add(url)
                    }
                }
            }
        }
    }

    private func scopeRow(_ path: String) -> some View {
        LabeledContent {
            Button {
                ThunderstormFileScopes.remove(path)
            } label: {
                Image(systemName: "minus")
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.bordered)
            .help(String(localized: "Remove"))
            .accessibilityLabel(Text("Remove"))
        } label: {
            Text(verbatim: Self.title(for: path))
            Text(verbatim: path)
        }
    }

    /// The folder's name as Finder shows it.
    private static func title(for path: String) -> String {
        let expanded = ThunderstormSearchScopePaths.expandedPath(path)
        if path == "~/Library/CloudStorage" { return String(localized: "Cloud storage") }
        return FileManager.default.displayName(atPath: expanded)
    }
}

// MARK: - Contents

private struct ThunderstormFileContentsSection: View {
    @ObservedObject private var settings = ThunderstormFileSearchSettings.shared
    @ObservedObject private var status = ThunderstormFileTextIndexStatus.shared

    var body: some View {
        Section {
            DropletSettingsCard {
                DropletToggleRow(
                    title: String(localized: "Search file contents"),
                    subtitle: String(localized: "Words inside documents match too, from the Mac's own index."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $settings.searchesContents
                )
                .settingsSearchAnchor("droplet-thunderstorm-file-contents")

                DropletToggleRow(
                    title: String(localized: "Recognize text in images and PDFs"),
                    subtitle: String(localized: "Read on this Mac in the background, for search only."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $settings.recognizesText
                )
                .settingsSearchAnchor("droplet-thunderstorm-recognized-text")

                if settings.recognizesText {
                    DropletControlRow(
                        title: String(localized: "Recognized text"),
                        localizesTitle: false
                    ) {
                        HStack(spacing: 8) {
                            Text(verbatim: statusText)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Button(settings.isRecognitionPaused ? String(localized: "Resume") : String(localized: "Pause")) {
                                settings.isRecognitionPaused.toggle()
                            }
                        }
                    }
                }
            }
            .settingsSectionOwnsCard()
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Contents")
                settingsSectionNote("What a search reads besides names.")
            }
            .onAppear {
                ThunderstormFileTextIndex.refreshStatus()
            }
        } footer: {
            if settings.recognizesText {
                settingsSectionNote("Images up to 20 MB and PDFs up to 20 pages, read only while the Mac is on power.")
                    .padding(.top, 6)
            }
        }
    }

    /// "120 recognized · 34 to go", or why it is not reading.
    private var statusText: String {
        let recognized = String(localized: "\(status.recognizedCount) recognized")
        let state: String
        if settings.isRecognitionPaused {
            state = String(localized: "Paused")
        } else if status.isWaitingForPower {
            state = String(localized: "Waiting for power")
        } else if status.isWorking, status.remainingCount > 0 {
            state = String(localized: "\(status.remainingCount) to go")
        } else if status.isWorking {
            state = String(localized: "Searching…")
        } else {
            state = String(localized: "Up to date")
        }
        return recognized + " · " + state
    }
}
