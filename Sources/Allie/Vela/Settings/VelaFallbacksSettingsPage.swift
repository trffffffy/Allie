import DroppyKit
//
//  ThunderstormFallbacksSettingsPage.swift
//  Droppy
//
//  Settings, Thunderstorm, Fallbacks and web: the fallbacks a search ends
//  with (a switch and an order each, `ThunderstormFallbacks`), whether the
//  one picked most moves up, and how web rows behave: what Return does, and
//  what a web search may send before it is opened. A category page of
//  Thunderstorm's droplet page (`ThunderstormSettingsPages`), so a native
//  Form: a `Group` of sections.
//

import SwiftUI

struct ThunderstormFallbacksSettingsPage: View {
    static let fallbacksAnchor = "droplet-thunderstorm-fallbacks"
    static let learningAnchor = "droplet-thunderstorm-fallback-learning"
    static let webReturnAnchor = "droplet-thunderstorm-web-return"
    static let answersAnchor = "droplet-thunderstorm-web-answers"
    static let googlePageAnchor = "droplet-thunderstorm-google-page"

    @ObservedObject private var settings = ThunderstormFallbackSettings.shared
    @ObservedObject private var learning = ThunderstormFallbackLearning.shared
    // What decides which fallbacks are listed: the quicklinks, and the
    // search sources the fallbacks' features answer to.
    @ObservedObject private var quicklinks = ThunderstormQuicklinkStore.shared
    @ObservedObject private var sources = ThunderstormSearchSources.shared

    @AppStorage(ThunderstormWebSettings.returnActionKey)
    private var returnActionRaw = ThunderstormWebSettings.ReturnAction.previewInPanel.rawValue
    @AppStorage(ThunderstormWebSettings.answersWhileTypingKey)
    private var answersWhileTyping = false
    @AppStorage(ThunderstormWebSettings.googleResultsPageKey)
    private var readsGoogleResultsPage = false

    var body: some View {
        Group {
            fallbacksSection
            learningSection
            webSection
        }
    }

    // MARK: - Fallbacks

    private var fallbacksSection: some View {
        let listed = ThunderstormFallbacks.listed
        let listedIDs = listed.map(\.id)
        return DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Fallbacks")
                settingsSectionNote("Offered at the end of every search, in this order.")
            }
        } content: {
            DropletSettingsCard {
                if listed.isEmpty {
                    DropletControlRow(
                        title: String(localized: "No fallbacks are available right now."),
                        localizesTitle: false
                    ) {
                        EmptyView()
                    }
                    .settingsSearchAnchor(Self.fallbacksAnchor)
                } else {
                    ForEach(Array(listed.enumerated()), id: \.element.id) { index, fallback in
                        fallbackRow(fallback, index: index, listedIDs: listedIDs)
                            .settingsSearchAnchorIfPresent(index == 0 ? Self.fallbacksAnchor : nil)
                    }
                }
            }
        }
    }

    /// One fallback: its glyph and name, up and down, and its switch.
    private func fallbackRow(_ fallback: ThunderstormFallback, index: Int, listedIDs: [String]) -> some View {
        let name = fallback.name()
        return DropletControlRow(
            title: name,
            icon: fallback.symbolName(),
            infoTip: fallback.detail?(),
            localizesTitle: false,
            localizesInfoTip: false
        ) {
            HStack(spacing: 4) {
                moveButton(
                    symbol: "chevron.up",
                    label: String(localized: "Move up"),
                    isEnabled: index > 0
                ) {
                    settings.move(fallback.id, by: -1, among: listedIDs)
                }
                moveButton(
                    symbol: "chevron.down",
                    label: String(localized: "Move down"),
                    isEnabled: index < listedIDs.count - 1
                ) {
                    settings.move(fallback.id, by: 1, among: listedIDs)
                }
                Toggle("", isOn: Binding(
                    get: { settings.isOn(fallback) },
                    set: { settings.setOn($0, for: fallback) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .settingsRowSwitchSize()
                .accessibilityLabel(Text(verbatim: name))
                .padding(.leading, 6)
            }
        }
    }

    private func moveButton(
        symbol: String,
        label: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!isEnabled)
        .help(label)
        .accessibilityLabel(Text(verbatim: label))
    }

    // MARK: - Learning

    private var learningSection: some View {
        Section {
            DropletSettingsCard {
                DropletToggleRow(
                    title: String(localized: "Learn from your picks"),
                    subtitle: String(localized: "The fallback you pick most for similar searches moves up."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $settings.learnsFromPicks
                )
                .settingsSearchAnchor(Self.learningAnchor)
            }
            .settingsSectionOwnsCard()
        } footer: {
            settingsFooterButtonBar {
                Button(String(localized: "Forget learned order…")) {
                    confirmForget()
                }
                .disabled(learning.isEmpty)
            }
        }
    }

    private func confirmForget() {
        Task { @MainActor in
            let forgets = await DroppyNativeAlert.confirm(
                title: String(localized: "Forget the learned order?"),
                message: String(localized: "Fallbacks go back to the order you set."),
                actionButtonTitle: String(localized: "Forget"),
                destructive: true
            )
            guard forgets else { return }
            ThunderstormFallbackLearning.shared.reset()
        }
    }

    // MARK: - Web

    private var webSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Web results")
                settingsSectionNote("What Return does on a web search, and what it sends.")
            }
        } content: {
            DropletSettingsCard {
                settingsUnifiedPickerRow(
                    title: String(localized: "Return on a web row"),
                    subtitle: String(localized: "Preview it in the launcher or open the browser; ⌘Return does the other."),
                    options: ThunderstormWebSettings.ReturnAction.allCases,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .top,
                    isSelected: { $0.rawValue == returnActionRaw },
                    action: { returnActionRaw = $0.rawValue },
                    content: { option, _, _ in
                        SettingsPickerLabel(title: option.title, localizesTitle: false)
                    }
                )
                .settingsSearchAnchor(Self.webReturnAnchor)

                DropletToggleRow(
                    title: String(localized: "Answers as you type"),
                    subtitle: String(localized: "Sends the highlighted web search to answer services before you open it."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $answersWhileTyping
                )
                .settingsSearchAnchor(Self.answersAnchor)

                DropletToggleRow(
                    title: String(localized: "Answers from Google's results page"),
                    subtitle: String(localized: "Loads Google out of sight when the answer services have nothing."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $readsGoogleResultsPage
                )
                .settingsSearchAnchor(Self.googlePageAnchor)
            }
        }
    }
}
