import DroppyKit
//
//  ThunderstormInfoView.swift
//  Droppy
//
//  Thunderstorm extension info sheet with shortcut and mode configuration
//

import SwiftUI
import AppKit

@MainActor
struct ThunderstormInfoView: View {
    private let settingsAnchorID = extensionDetailSettingsAnchorID(for: "thunderstorm")
    @Environment(\.settingsNativeForm) private var isNativeForm
    @AppStorage(ThunderstormWindowMode.compactKey)
    private var compactWindow = false

    var installCount: Int?


    var body: some View {
        if isNativeForm {
            nativeBody
        } else {
            fullDetailBody
        }
    }

    /// The page as Form sections, the shape `ExtensionInfoView.nativeBody`
    /// set: the hero is the header of an empty first section (which draws no
    /// card), the showcase follows, then the switches people reach for (with
    /// the anchor the Store row's gear lands on) and one link per category,
    /// each opening its own page, the way DropClip's page is laid out.
    ///
    /// The zero-size footer is load-bearing: without one the grouped Form
    /// takes the next section's header as this section's footer and draws it
    /// in the footer style (probe g-hero).
    private var nativeBody: some View {
        Group {
            Section {
                EmptyView()
            } header: {
                headerSection
                    .frame(maxWidth: .infinity)
            } footer: {
                Color.clear
                    .frame(height: 0)
            }

            settingsSection
                .id(settingsAnchorID)

            ThunderstormSettingsCategoryLinks()
        }
        .droppyExtensionDetailContainer(defaultWidth: 450, cornerRadius: DroppyRadius.xl)
    }

    /// The same page for the hosts that are not a Form: Thunderstorm's own
    /// detail surface in the launcher, where a category link opens its page
    /// in the Settings window.
    private var fullDetailBody: some View {
        VStack(spacing: 0) {
            headerSection

            ExtensionDetailHeaderDivider()

            ExtensionDetailBodyContainer(defaultMaxHeight: 460) {
                VStack(spacing: DroppySettingsLayoutMetrics.sectionSpacing) {

                    settingsSection
                        .id(settingsAnchorID)

                    ThunderstormSettingsCategoryLinks()
                }
                .padding(.horizontal, DroppySettingsLayoutMetrics.pageHorizontalInset)
                .padding(.vertical, DroppySettingsLayoutMetrics.pageVerticalInset)
            }
        }
        .droppyExtensionDetailContainer(defaultWidth: 450, cornerRadius: DroppyRadius.xl)
    }

    private var headerSection: some View {
        ExtensionDetailHeader(
            subtitle: String(localized: "A full Spotlight replacement"),
            installCount: installCount,
            analyticsDisabled: AnalyticsService.shared.isDisabled,
            categoryLabel: String(localized: "Productivity"),
            categoryColor: ExtensionType.thunderstorm.categoryColor,
            subtitleColor: AdaptiveColors.secondaryTextAuto
        ) {
            ExtensionType.thunderstorm.iconView(size: 64, cornerRadius: DroppyRadius.large)
        }
    }

    // MARK: - Settings Sections

    /// The switches people reach for, in one headerless card above the
    /// categories, as DropClip's page opens.
    private var settingsSection: some View {
        DropletSettingsCard {
            ShortcutsSettingsLinkRow(sectionID: "shortcuts-thunderstorm")
            settingsCompactVisualPickerRow(
                title: String(localized: "Window"),
                infoTip: String(localized: "Open as the search bar alone, with results appearing once you type."),
                localizesTitle: false,
                localizesInfoTip: false
            ) {
                ForEach([false, true], id: \.self) { compact in
                    SettingsHUDPreviewCard(
                        title: compact ? String(localized: "Compact") : String(localized: "Expanded"),
                        localizesTitle: false,
                        isSelected: compactWindow == compact,
                        usesCompactThumb: true,
                        visualBackdrop: .preview,
                        allowsOfflineSnapshot: false,
                        action: { compactWindow = compact }
                    ) { _ in
                        LauncherWindowTileArt(isCompact: compact)
                    }
                }
            }
            .settingsSearchAnchor("droplet-thunderstorm-window")
            // "Return copies clipboard items" lives on the Clipboard page.
        }
    }

}

