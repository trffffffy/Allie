//
//  HarnessThunderstormPage.swift
//  DroppyKitHarness
//
//  Live simulator for DroppyKit 1.35.0 Thunderstorm integration
//  (`ThunderstormProviding` and `host.thunderstorm`): native search field,
//  instant + async ranked search results, 44/56 split custom preview pane,
//  Cmd+K Liquid Menu actions, fallback actions, slash commands, and outcome
//  inspection.
//

import AppKit
import SwiftUI
import DroppyKit

struct HarnessThunderstormPage: View {
    @EnvironmentObject private var session: HarnessSession
    @EnvironmentObject private var recorder: HarnessRecorder

    @Environment(\.colorScheme) private var colorScheme

    @State private var query = ""
    @State private var activeScope: String? = nil
    @State private var searchResults: [DropletThunderstormResult] = []
    @State private var selectedResultID: String? = nil
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var showActionsMenu = false
    @State private var detailView: AnyView? = nil
    @State private var lastOutcomeMessage: String? = nil
    @State private var lastOutcomeTone: HarnessPill.Tone = .neutral

    private var provider: (any ThunderstormProviding)? {
        session.droplet as? any ThunderstormProviding
    }

    private var service: HarnessThunderstormService {
        session.workspace.thunderstorm
    }

    private var commands: [DropletThunderstormCommand] {
        provider?.thunderstormCommands ?? []
    }

    private var slashCommands: [DropletThunderstormSlashCommand] {
        provider?.thunderstormSlashCommands ?? []
    }

    /// Merges matching static commands with live async search results, ranked by relevance.
    private var displayedResults: [DropletThunderstormResult] {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let commandResults: [DropletThunderstormResult] = commands.compactMap { command in
            let matches: Bool
            if normalized.isEmpty {
                matches = true
            } else {
                let haystack = ([command.title, command.subtitle ?? "", command.alias ?? ""] + command.keywords)
                    .joined(separator: " ")
                    .lowercased()
                matches = haystack.contains(normalized)
            }
            guard matches else { return nil }
            return DropletThunderstormResult(
                id: command.id,
                title: command.title,
                subtitle: command.subtitle,
                section: command.section ?? session.manifest?.name,
                icon: .symbol(command.systemImage),
                relevance: normalized.isEmpty ? 0.6 : 0.85,
                badges: command.alias.map { [$0] } ?? [],
                shortcutHint: command.shortcutHint,
                hasPreview: false,
                isPinnedEligible: command.isPinnedEligible
            )
        }

        let liveIDs = Set(searchResults.map(\.id))
        let uniqueCommands = commandResults.filter { !liveIDs.contains($0.id) }
        return (searchResults + uniqueCommands).sorted { $0.relevance > $1.relevance }
    }

    private var selectedResult: DropletThunderstormResult? {
        displayedResults.first { $0.id == selectedResultID } ?? displayedResults.first
    }

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            DropletSettingsHeroHeader(
                title: "Thunderstorm",
                subtitle: "Live search, 44/56 split preview pane, Cmd+K actions, fallback queries, and /slash commands.",
                badge: "DroppyKit 1.35"
            ) { size, radius in
                HarnessCategoryIcon(
                    symbol: "bolt.circle.fill",
                    tint: .indigo,
                    size: size,
                    cornerRadius: radius
                )
            }

            if let provider {
                thunderstormLauncherStage(provider: provider)
                slashCommandsCard
                hostServiceCard
            } else {
                HarnessMissingSurface(
                    surface: "Thunderstorm provider",
                    protocolName: "ThunderstormProviding",
                    manifestValue: "thunderstorm (capability)"
                )
                hostServiceCard
            }
        }
        .onAppear {
            runSearch()
        }
        .onDisappear {
            searchTask?.cancel()
        }
        .onChange(of: query) { _, newValue in
            service.setQuery(newValue, scope: activeScope)
            runSearch()
        }
        .onChange(of: activeScope) { _, newScope in
            service.setQuery(query, scope: newScope)
            runSearch()
        }
        .onChange(of: recorder.thunderstormOpenRequests) { _, _ in
            query = service.currentQuery
            activeScope = service.currentScope
            runSearch()
        }
    }

    // MARK: - Thunderstorm Split Launcher Simulator

    private func thunderstormLauncherStage(provider: any ThunderstormProviding) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader(
                "Launcher simulator",
                trailing: isSearching ? "searching" : "\(displayedResults.count) result(s)"
            )

            VStack(spacing: 12) {
                // Top search bar + scope chips
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        if let activeScope {
                            Button {
                                self.activeScope = nil
                            } label: {
                                HStack(spacing: 4) {
                                    Text(verbatim: "/\(activeScope)")
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                }
                            }
                            .buttonStyle(DroppyAccentButtonStyle(size: .small))
                        }

                        TextField(
                            activeScopePlaceholder ?? "Search commands and live results...",
                            text: $query
                        )
                        .dropletGlassTextField()
                        .onSubmit {
                            if let selected = selectedResult {
                                performAction(provider: provider, resultID: selected.id, actionID: nil)
                            }
                        }

                        Button("Run") {
                            runSearch()
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))
                    }

                    if !slashCommands.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                Button("All") {
                                    activeScope = nil
                                }
                                .buttonStyle(
                                    activeScope == nil
                                        ? AnyButtonStyleBox(DroppyAccentButtonStyle(size: .small))
                                        : AnyButtonStyleBox(DroppyQuietButtonStyle(size: .small))
                                )

                                ForEach(slashCommands) { slash in
                                    Button {
                                        activeScope = (activeScope == slash.command) ? nil : slash.command
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: slash.systemImage)
                                                .font(.system(size: 11, weight: .semibold))
                                            Text(verbatim: "/\(slash.command)")
                                        }
                                    }
                                    .buttonStyle(
                                        activeScope == slash.command
                                            ? AnyButtonStyleBox(DroppyAccentButtonStyle(size: .small))
                                            : AnyButtonStyleBox(DroppyQuietButtonStyle(size: .small))
                                    )
                                }
                            }
                        }
                    }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(HarnessClearSkyPalette.cardFill)
                )

                // 44 / 56 Split View
                HStack(alignment: .top, spacing: 12) {
                    resultsColumn(provider: provider)
                        .frame(maxWidth: .infinity)
                        .layoutPriority(0.44)

                    previewColumn(provider: provider)
                        .frame(maxWidth: .infinity)
                        .layoutPriority(0.56)
                }
                .frame(minHeight: 320)

                // Footer bar with primary action, Cmd+K actions trigger, and outcome toast
                footerBar(provider: provider)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(HarnessClearSkyPalette.wellFill)
            )
        }
    }

    private func resultsColumn(provider: any ThunderstormProviding) -> some View {
        let results = displayedResults
        let fallbacks = results.isEmpty ? provider.thunderstormFallbackActions(for: query) : []

        return ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if !results.isEmpty {
                    ForEach(results) { result in
                        resultRow(result, isSelected: selectedResult?.id == result.id) {
                            selectedResultID = result.id
                            detailView = nil
                            showActionsMenu = false
                        } onDoubleClick: {
                            performAction(provider: provider, resultID: result.id, actionID: nil)
                        }
                    }
                } else if !fallbacks.isEmpty {
                    Text(verbatim: "Fallback actions")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        .padding(.horizontal, 8)
                        .padding(.top, 4)

                    ForEach(fallbacks) { action in
                        Button {
                            performAction(provider: provider, resultID: "__fallback__", actionID: action.id)
                        } label: {
                            HStack(spacing: 8) {
                                if let symbol = action.systemImage {
                                    Image(systemName: symbol)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(AdaptiveColors.selectionBlueAuto)
                                }
                                Text(verbatim: action.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                                Spacer(minLength: 0)
                                if let shortcut = action.shortcutHint {
                                    Text(verbatim: shortcut)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(HarnessClearSkyPalette.cardFill)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!action.isEnabled)
                    }
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        Text(verbatim: query.isEmpty ? "No commands returned" : "No results for \"\(query)\"")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                }
            }
            .padding(8)
        }
        .frame(maxHeight: 360)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(HarnessClearSkyPalette.cardFill)
        )
    }

    private func resultRow(
        _ result: DropletThunderstormResult,
        isSelected: Bool,
        onSelect: @escaping () -> Void,
        onDoubleClick: @escaping () -> Void
    ) -> some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                resultIcon(result.icon)

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: result.title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                        .lineLimit(1)

                    if let subtitle = result.subtitle, !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                ForEach(result.badges.prefix(2), id: \.self) { badge in
                    Text(verbatim: badge)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule(style: .continuous).fill(AdaptiveColors.overlayAuto(0.08)))
                }

                if let shortcut = result.shortcutHint, !shortcut.isEmpty {
                    Text(verbatim: shortcut)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? HarnessClearSkyPalette.sidebarSelectionFill : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded(onDoubleClick))
    }

    @ViewBuilder
    private func resultIcon(_ icon: DropletThunderstormIcon) -> some View {
        switch icon {
        case .symbol(let name):
            HarnessCategoryIcon(symbol: name, tint: HarnessClearSkyPalette.ultramarine, size: 26, cornerRadius: 7)
        case .image(let data):
            if let nsImage = NSImage(data: data) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: 26, height: 26)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            } else {
                HarnessCategoryIcon(symbol: "photo.fill", tint: .secondary, size: 26, cornerRadius: 7)
            }
        case .dropletIcon:
            HarnessDropletIcon(image: session.iconImage, size: 26, cornerRadius: 7)
        @unknown default:
            HarnessDropletIcon(image: session.iconImage, size: 26, cornerRadius: 7)
        }
    }

    private func previewColumn(provider: any ThunderstormProviding) -> some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 10) {
                if let detailView {
                    HStack {
                        Button("Back to preview") {
                            self.detailView = nil
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))
                        Spacer(minLength: 0)
                        HarnessPill(text: "Presented detail", tone: .good)
                    }
                    detailView
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if let selected = selectedResult {
                    let previewContext = DropletThunderstormPreviewContext(
                        query: query,
                        resultID: selected.id,
                        width: 360,
                        colorScheme: colorScheme
                    )
                    if let customPreview = provider.makeThunderstormPreview(for: selected.id, context: previewContext) {
                        customPreview
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else {
                        defaultPreview(for: selected)
                    }
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        Text(verbatim: "Select a result to inspect its right-hand preview pane.")
                            .font(.system(size: 12))
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 320, maxHeight: 360, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(HarnessClearSkyPalette.cardFill)
            )

            if showActionsMenu, let selected = selectedResult {
                actionsMenuOverlay(provider: provider, result: selected)
                    .padding(12)
            }
        }
    }

    private func defaultPreview(for result: DropletThunderstormResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                resultIcon(result.icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: result.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    if let subtitle = result.subtitle {
                        Text(verbatim: subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    }
                }
            }

            DropletSettingsDivider()

            VStack(alignment: .leading, spacing: 6) {
                previewMetaRow("Result ID", result.id)
                previewMetaRow("Relevance", String(format: "%.2f", result.relevance))
                previewMetaRow("Custom preview", result.hasPreview ? "Declared (returned nil)" : "Default card")
                previewMetaRow("Pin eligible", result.isPinnedEligible ? "Yes" : "No")
                if !result.metadata.isEmpty {
                    ForEach(result.metadata.keys.sorted(), id: \.self) { key in
                        previewMetaRow(key, result.metadata[key] ?? "")
                    }
                }
            }

            Spacer(minLength: 0)
        }
    }

    private func previewMetaRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(verbatim: label)
                .font(.system(size: 11.5))
                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                .lineLimit(1)
        }
    }

    private func actionsMenuOverlay(
        provider: any ThunderstormProviding,
        result: DropletThunderstormResult
    ) -> some View {
        let actions = provider.thunderstormActions(for: result.id)

        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: "Actions (Cmd+K)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                Spacer(minLength: 0)
                Button {
                    showActionsMenu = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)

            if actions.isEmpty {
                Text(verbatim: "No secondary actions for this result.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    .padding(8)
            } else {
                ForEach(actions) { action in
                    Button {
                        showActionsMenu = false
                        performAction(provider: provider, resultID: result.id, actionID: action.id)
                    } label: {
                        HStack(spacing: 8) {
                            if let symbol = action.systemImage {
                                Image(systemName: symbol)
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            Text(verbatim: action.title)
                                .font(.system(size: 12.5, weight: .medium))
                            Spacer(minLength: 8)
                            if let hint = action.shortcutHint {
                                Text(verbatim: hint)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                            }
                        }
                        .foregroundStyle(action.isDestructive ? Color.red : AdaptiveColors.primaryTextAuto)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(AdaptiveColors.overlayAuto(0.06))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!action.isEnabled)
                }
            }
        }
        .padding(8)
        .frame(width: 240)
        .background(DroppyPanelSurface(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: Color.black.opacity(0.28), radius: 16, x: 0, y: 8)
    }

    private func footerBar(provider: any ThunderstormProviding) -> some View {
        HStack(spacing: 10) {
            if let toast = lastOutcomeMessage ?? service.statusMessage {
                HarnessPill(text: toast, tone: lastOutcomeTone)
            } else {
                Text(verbatim: session.manifest?.name ?? "Thunderstorm")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            }

            Spacer(minLength: 0)

            if let selected = selectedResult {
                Button("Run primary") {
                    performAction(provider: provider, resultID: selected.id, actionID: nil)
                }
                .buttonStyle(DroppyAccentButtonStyle(size: .small))

                Button("Actions (Cmd+K)") {
                    withAnimation(DroppyAnimation.hoverQuick) {
                        showActionsMenu.toggle()
                    }
                }
                .buttonStyle(DroppyQuietButtonStyle(size: .small))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(HarnessClearSkyPalette.cardFill)
        )
    }

    // MARK: - Slash Commands & Host Service Cards

    @ViewBuilder
    private var slashCommandsCard: some View {
        if !slashCommands.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HarnessSectionHeader("Slash commands & Thunderstorm AI chips")
                DropletSettingsCard {
                    ForEach(Array(slashCommands.enumerated()), id: \.element.id) { index, slash in
                        if index > 0 { DropletSettingsDivider() }
                        DropletControlRow(
                            title: "/\(slash.command) · \(slash.title)",
                            infoTip: slash.subtitle
                        ) {
                            HStack(spacing: 6) {
                                HarnessPill(
                                    text: slash.availableInAI ? "Thunderstorm + AI" : "Launcher only",
                                    tone: slash.availableInAI ? .good : .neutral
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    private var hostServiceCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Host service (host.thunderstorm)")
            DropletSettingsCard {
                DropletControlRow(title: "Launcher state") {
                    HarnessPill(
                        text: service.isOpen ? "Open" : "Dismissed",
                        tone: service.isOpen ? .good : .neutral
                    )
                }
                DropletSettingsDivider()
                DropletControlRow(title: "Result invalidations") {
                    DropletValuePill(text: "\(service.invalidationCount)")
                }
                DropletSettingsDivider()
                DropletStackedRow(title: "Mock actions") {
                    HStack(spacing: 8) {
                        Button(service.isOpen ? "Simulate dismiss" : "Simulate open") {
                            service.setOpen(!service.isOpen)
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))

                        Button("Invalidate results") {
                            session.host.thunderstorm.invalidateResults()
                            runSearch()
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))
                    }
                }
            }
        }
    }

    // MARK: - Execution

    private var activeScopePlaceholder: String? {
        guard let activeScope else { return nil }
        return slashCommands.first(where: { $0.command == activeScope })?.argumentPlaceholder
    }

    private func runSearch() {
        searchTask?.cancel()
        guard let provider else {
            searchResults = []
            return
        }
        let currentQuery = query
        let scope = activeScope
        isSearching = true
        searchTask = Task { @MainActor in
            let context = DropletThunderstormSearchContext(
                rawQuery: currentQuery,
                activeScope: scope,
                maxResults: 24
            )
            let results = await provider.searchThunderstorm(query: currentQuery, context: context)
            guard !Task.isCancelled else { return }
            self.searchResults = results
            self.isSearching = false
            if self.selectedResultID == nil || !self.displayedResults.contains(where: { $0.id == self.selectedResultID }) {
                self.selectedResultID = self.displayedResults.first?.id
            }
        }
    }

    private func performAction(
        provider: any ThunderstormProviding,
        resultID: String,
        actionID: String?
    ) {
        let context = DropletThunderstormActionContext(
            query: query,
            activeScope: activeScope,
            modifierFlags: NSEvent.modifierFlags
        )
        Task { @MainActor in
            let outcome = await provider.performThunderstormAction(
                resultID: resultID,
                actionID: actionID,
                context: context
            )
            handleOutcome(outcome)
        }
    }

    private func handleOutcome(_ outcome: DropletThunderstormOutcome) {
        switch outcome {
        case .dismiss:
            service.setOpen(false)
            lastOutcomeMessage = "Outcome: dismiss"
            lastOutcomeTone = .neutral
        case .stay:
            lastOutcomeMessage = "Outcome: stay open"
            lastOutcomeTone = .neutral
        case .copy(let text):
            let preview = text.count > 36 ? String(text.prefix(36)) + "..." : text
            lastOutcomeMessage = "Copied: \(preview)"
            lastOutcomeTone = .good
        case .paste(let text):
            let preview = text.count > 36 ? String(text.prefix(36)) + "..." : text
            lastOutcomeMessage = "Pasted: \(preview)"
            lastOutcomeTone = .good
        case .presentDetail(let view):
            detailView = view
            lastOutcomeMessage = "Outcome: presented detail view"
            lastOutcomeTone = .good
        case .openSettings(let pageID):
            if let pageID, !pageID.isEmpty {
                _ = session.host.workspace.openSettingsPage(pageID, title: pageID)
            } else {
                _ = session.host.workspace.openSettings()
            }
            lastOutcomeMessage = "Opened settings" + (pageID.map { " (\($0))" } ?? "")
            lastOutcomeTone = .good
        case .toast(let message):
            lastOutcomeMessage = message
            lastOutcomeTone = .good
        case .failed(let reason):
            lastOutcomeMessage = "Failed: \(reason)"
            lastOutcomeTone = .bad
        @unknown default:
            lastOutcomeMessage = "Outcome received"
            lastOutcomeTone = .neutral
        }
    }
}
