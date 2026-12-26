import AllieKit
//
//  VelaClipboardSettingsPage.swift
//  Droppy
//
//  Settings, Vela, Clipboard: what Return does on a clipboard entry,
//  whether search reads the text in images and PDFs, where the hotkeys of
//  Clipboard History and Paste One by One are set, and the way to
//  Droppy's own clipboard settings (how long entries are kept, the apps left
//  out, password managers). A category page of Vela's droplet page
//  (`VelaSettingsPages`), so a native Form: a `Group` of sections.
//

import SwiftUI

struct VelaClipboardSettingsPage: View {
    static let returnCopiesAnchor = "droplet-vela-return-copies"
    static let recognizedTextAnchor = "droplet-vela-clipboard-text"
    static let historySettingsAnchor = "droplet-vela-clipboard-history"

    @AppStorage(VelaWindowMode.returnCopiesKey)
    private var returnCopiesClipboardItems = false
    @AppStorage(VelaClipboardTextIndex.enabledKey)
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
                        set: { VelaClipboardTextIndex.shared.setEnabled($0) }
                    )
                )
                .settingsSearchAnchor(Self.recognizedTextAnchor)
            }

            DropletSettingsCard {
                ShortcutsSettingsLinkRow(
                    sectionID: VelaHotkeyCatalog.sectionID,
                    entryID: VelaHotkeyCatalog.anchorID(
                        forEntryID: VelaEntryID.command(VelaClipboardCommands.pasteSequentiallyCommandID)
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
