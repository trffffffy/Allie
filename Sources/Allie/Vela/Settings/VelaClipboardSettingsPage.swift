import DroppyKit
//
//  ThunderstormClipboardSettingsPage.swift
//  Droppy
//
//  Settings, Thunderstorm, Clipboard: what Return does on a clipboard entry,
//  whether search reads the text in images and PDFs, where the hotkeys of
//  Clipboard History and Paste One by One are set, and the way to
//  Droppy's own clipboard settings (how long entries are kept, the apps left
//  out, password managers). A category page of Thunderstorm's droplet page
//  (`ThunderstormSettingsPages`), so a native Form: a `Group` of sections.
//

import SwiftUI

struct ThunderstormClipboardSettingsPage: View {
    static let returnCopiesAnchor = "droplet-thunderstorm-return-copies"
    static let recognizedTextAnchor = "droplet-thunderstorm-clipboard-text"
    static let historySettingsAnchor = "droplet-thunderstorm-clipboard-history"

    @AppStorage(ThunderstormWindowMode.returnCopiesKey)
    private var returnCopiesClipboardItems = false
    @AppStorage(ThunderstormClipboardTextIndex.enabledKey)
    private var searchesRecognizedText = false

    var body: some View {
        Group {
            DropletSettingsCard {
                DropletToggleRow(
                    title: String(localized: "Return copies clipboard items"),
                    subtitle: String(localized: "Copy the entry instead of pasting it."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $returnCopiesClipboardItems
                )
                .settingsSearchAnchor(Self.returnCopiesAnchor)
                DropletToggleRow(
                    title: String(localized: "Find clips by their text"),
                    subtitle: String(localized: "Read on this Mac, in the background, to find items by it."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: Binding(
                        get: { searchesRecognizedText },
                        set: { ThunderstormClipboardTextIndex.shared.setEnabled($0) }
                    )
                )
                .settingsSearchAnchor(Self.recognizedTextAnchor)
            }

            DropletSettingsCard {
                ShortcutsSettingsLinkRow(
                    sectionID: ThunderstormHotkeyCatalog.sectionID,
                    entryID: ThunderstormHotkeyCatalog.anchorID(
                        forEntryID: ThunderstormEntryID.command(ThunderstormClipboardCommands.pasteSequentiallyCommandID)
                    ),
                    subtitle: String(localized: "Give Paste One by One a hotkey, then press it again for each older clip.")
                )
                DropletToggleRow(
                    title: String(localized: "Capture clipboard history"),
                    subtitle: String(localized: "Keep copied items available in Allie and Vela."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: Binding(
                        get: { ClipboardStore.shared.isCapturing },
                        set: { ClipboardStore.shared.setCaptureEnabled($0) }
                    )
                )
                .settingsSearchAnchor(Self.historySettingsAnchor)
                DropletControlRow(
                    title: String(localized: "Clipboard history"),
                    subtitle: "\(ClipboardStore.shared.entries.count) / \(ClipboardStore.maximumItems) items stored by Allie.",
                    localizesTitle: false,
                    localizesInfoTip: false
                ) {
                    Button(String(localized: "Clear Unpinned"), role: .destructive) {
                        ClipboardStore.shared.clearUnpinned()
                    }
                    .disabled(ClipboardManager.shared.unkeptHistoryCount == 0)
                }
            }
        }
    }
}
