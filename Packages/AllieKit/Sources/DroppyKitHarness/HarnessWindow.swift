//
//  HarnessWindow.swift
//  DroppyKitHarness
//
//  The harness window: Droppy's Settings panel, with your droplet in it.
//

import SwiftUI
import Combine
import DroppyKit

// MARK: - Pages

enum HarnessPage: String, CaseIterable, Identifiable {
    case overview
    case simulators
    case shelfWidget
    case liveActivity
    case commandCenter
    case thunderstorm
    case desktopBackdrop
    case lockScreen
    case hud
    case expandedSurface
    case settingsPane
    case menuBar
    case powerUps
    case hostAI
    case mcpTools
    case mediaPlayer
    case capabilities
    case preferences
    case activity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .simulators: return "Simulators"
        case .shelfWidget: return "Shelf widgets"
        case .liveActivity: return "Live activity"
        case .commandCenter: return "Command Center"
        case .thunderstorm: return "Thunderstorm"
        case .desktopBackdrop: return "Desktop backdrop"
        case .lockScreen: return "Lock screen"
        case .hud: return "HUD"
        case .expandedSurface: return "Expanded surface"
        case .settingsPane: return "Settings pane"
        case .menuBar: return "Menu bar"
        case .powerUps: return "Power-ups"
        case .hostAI: return "Host AI"
        case .mcpTools: return "MCP tools"
        case .mediaPlayer: return "Media player"
        case .capabilities: return "Capabilities"
        case .preferences: return "Stored values"
        case .activity: return "Activity"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "chevron.left.forwardslash.chevron.right"
        case .simulators: return "macwindow.on.rectangle"
        case .shelfWidget: return "rectangle.split.2x1.fill"
        case .liveActivity: return "bolt.fill"
        case .commandCenter: return "square.grid.2x2.fill"
        case .thunderstorm: return "bolt.circle.fill"
        case .desktopBackdrop: return "photo.fill.on.rectangle.fill"
        case .lockScreen: return "lock.fill"
        case .hud: return "bell.badge.fill"
        case .expandedSurface: return "rectangle.expand.vertical"
        case .settingsPane: return "gearshape.fill"
        case .menuBar: return "menubar.rectangle"
        case .powerUps: return "puzzlepiece.extension.fill"
        case .hostAI: return "cpu.fill"
        case .mcpTools: return "hammer.fill"
        case .mediaPlayer: return "music.note"
        case .capabilities: return "checkmark.shield.fill"
        case .preferences: return "externaldrive.fill"
        case .activity: return "list.bullet.rectangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .overview: return HarnessClearSkyPalette.ultramarine
        case .simulators: return .indigo
        case .shelfWidget: return HarnessClearSkyPalette.ultramarine
        case .liveActivity: return .blue
        case .commandCenter: return HarnessClearSkyPalette.ultramarine
        case .thunderstorm: return .indigo
        case .desktopBackdrop: return .teal
        case .lockScreen: return .blue
        case .hud: return .indigo
        case .expandedSurface: return .purple
        case .settingsPane: return .gray
        case .menuBar: return .pink
        case .powerUps: return .purple
        case .hostAI: return HarnessClearSkyPalette.ultramarine
        case .mcpTools: return .orange
        case .mediaPlayer: return .pink
        case .capabilities: return HarnessClearSkyPalette.ultramarine
        case .preferences: return .green
        case .activity: return .orange
        }
    }

    /// Per-glyph nudge onto its visual centroid.
    var iconOpticalOffset: CGSize {
        switch self {
        case .lockScreen: return CGSize(width: 0, height: -0.5)
        case .preferences: return CGSize(width: 0, height: -0.5)
        case .menuBar: return CGSize(width: 0, height: -0.5)
        case .settingsPane: return CGSize(width: 0, height: -0.25)
        default: return .zero
        }
    }

    /// Per-glyph size multiplier.
    var iconOpticalScale: CGFloat {
        switch self {
        case .capabilities: return 1.06
        case .settingsPane: return 1.06
        default: return 1.0
        }
    }

    /// The surface this page renders, when it maps to a manifest surface.
    var surface: DropletSurface? {
        switch self {
        case .shelfWidget: return .shelfWidget
        case .liveActivity: return .liveActivity
        case .expandedSurface: return .expandedSurface
        case .settingsPane: return .settingsPane
        case .lockScreen: return .lockScreenStatus
        case .menuBar: return .menuBarExtra
        default: return nil
        }
    }

    /// Whether this page represents an optional droplet surface or integration
    /// protocol whose sidebar row should show a live green active indicator.
    var showsActiveDot: Bool {
        switch self {
        case .shelfWidget, .liveActivity, .commandCenter, .thunderstorm,
             .desktopBackdrop, .lockScreen, .hud, .expandedSurface,
             .settingsPane, .menuBar, .powerUps, .hostAI, .mcpTools, .mediaPlayer:
            return true
        case .overview, .simulators, .capabilities, .preferences, .activity:
            return false
        }
    }

    @MainActor
    func isImplemented(in session: HarnessSession) -> Bool {
        switch self {
        case .overview, .simulators, .capabilities, .preferences, .activity:
            return true
        case .shelfWidget:
            return session.droplet is any ShelfWidgetProviding
        case .liveActivity:
            return session.droplet is any LiveActivityProviding
        case .commandCenter:
            return session.droplet is any CommandCenterTileProviding
        case .thunderstorm:
            return session.droplet is any ThunderstormProviding
        case .desktopBackdrop:
            return session.recorder.grantedCapabilities.contains(.desktopBackdrop)
                || session.workspace.desktopBackdrop.hasProvider
                || !session.workspace.desktopBackdrop.activeContentByDisplay.isEmpty
        case .lockScreen:
            return (session.droplet is any LockScreenStatusProviding)
                || (session.droplet is any LockScreenWidgetProviding)
        case .hud:
            return (session.droplet is any HUDPresenting)
                || session.recorder.grantedCapabilities.contains(.hud)
                || session.recorder.currentHUD != nil
        case .expandedSurface:
            return session.droplet is any ExpandedSurfaceProviding
        case .settingsPane:
            return session.droplet is any SettingsPaneProviding
        case .menuBar:
            return session.droplet is any MenuBarExtraProviding
        case .powerUps:
            return (session.droplet is any FileTrayActionProviding)
                || (session.droplet is any ClipboardActionProviding)
                || (session.droplet is any TransformActionProviding)
                || (session.droplet is any LockScreenWidgetProviding)
                || (session.droplet is any ShortcutGroupsProviding)
                || (session.droplet is any ShortcutsProviding)
                || (session.droplet is any CompanionWidgetProviding)
        case .hostAI:
            return session.recorder.grantedCapabilities.contains(.ai)
                || !session.workspace.ai.recordedRequests.isEmpty
        case .mcpTools:
            return session.droplet is any MCPToolProviding
        case .mediaPlayer:
            return session.droplet is any MediaPlayerIntegrating
        }
    }
}

// MARK: - Window

extension HarnessPage {
    /// The page named by `--page <name>` on the command line, if any.
    ///
    /// Matching is on the case name (`shelfWidget`) or its kebab form
    /// (`shelf-widget`), so `swift run WorldClockHarness --page shelf-widget`
    /// opens straight onto the widget. It exists because the surface you are
    /// working on is rarely the one the harness opens on, and because it makes
    /// a screenshot of one surface a single command.
    static var launchArgument: HarnessPage? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--page"), index + 1 < arguments.count else {
            return nil
        }
        let requested = arguments[index + 1].lowercased()
        return allCases.first { page in
            page.rawValue.lowercased() == requested || page.kebabName == requested
        }
    }

    /// The case name in kebab case, which is how it is spelled on the command
    /// line and in the manifest's `surfaces`.
    var kebabName: String {
        rawValue.reduce(into: "") { result, character in
            if character.isUppercase {
                result.append("-")
                result.append(Character(character.lowercased()))
            } else {
                result.append(character)
            }
        }
    }
}

struct HarnessWindow: View {
    /// The page to open on. Defaults to `--page`, then Overview.
    var initialPage: HarnessPage = HarnessPage.launchArgument ?? .overview

    @EnvironmentObject private var session: HarnessSession
    @EnvironmentObject private var recorder: HarnessRecorder
    @State private var selection: HarnessPage
    @State private var search = ""
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// Pages visited before this one, newest last.
    @State private var history: [HarnessPage] = []
    /// Pages stepped back from, so Forward can return to them.
    @State private var forwardHistory: [HarnessPage] = []

    init(initialPage: HarnessPage = HarnessPage.launchArgument ?? .overview) {
        self.initialPage = initialPage
        _selection = State(initialValue: initialPage)
    }

    private static let topTilePages: [HarnessPage] = [
        .overview, .simulators, .capabilities, .activity
    ]

    private static let surfacePages: [HarnessPage] = [
        .shelfWidget, .liveActivity, .commandCenter, .thunderstorm,
        .desktopBackdrop, .lockScreen, .hud, .expandedSurface,
        .settingsPane, .menuBar
    ]

    private static let hostServicePages: [HarnessPage] = [
        .powerUps, .hostAI, .mcpTools, .mediaPlayer, .preferences
    ]

    private var filteredPages: [HarnessPage] {
        guard !search.isEmpty else { return HarnessPage.allCases }
        return HarnessPage.allCases.filter {
            $0.title.localizedCaseInsensitiveContains(search)
        }
    }

    private var topTileItems: [HarnessSidebarTileItem] {
        let activeSurfaceCount = Self.surfacePages.filter { $0.isImplemented(in: session) }.count
        let simulatorCount = [
            HarnessPage.shelfWidget, .commandCenter, .thunderstorm, .desktopBackdrop
        ].filter { $0.isImplemented(in: session) }.count

        return [
            HarnessSidebarTileItem(page: .overview, count: activeSurfaceCount),
            HarnessSidebarTileItem(page: .simulators, count: max(simulatorCount, 4)),
            HarnessSidebarTileItem(page: .capabilities, count: recorder.grantedCapabilities.count),
            HarnessSidebarTileItem(page: .activity, count: recorder.effects.count + recorder.logLines.count)
        ]
    }

    /// Live `DropletSettingsPageOpener` injected into every droplet Settings
    /// pane and subpage so `DropletSettingsPageLink` rows navigate in Harness.
    private var settingsPageOpener: DropletSettingsPageOpener {
        DropletSettingsPageOpener { pageID, title in
            _ = session.host.workspace.openSettingsPage(pageID, title: title)
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 224, ideal: 248, max: 300)
                .searchable(text: $search, placement: .sidebar, prompt: "Search surfaces")
        } detail: {
            detailPane
                .background(HarnessClearSkyPalette.windowPaper.ignoresSafeArea())
        }
        .navigationSplitViewStyle(.balanced)
        .background(HarnessClearSkyPalette.windowPaper.ignoresSafeArea())
        .preferredColorScheme(session.appearanceMode.colorScheme)
        .tint(HarnessClearSkyPalette.ultramarine)
        .symbolVariant(.fill)
        .onChange(of: recorder.settingsOpenRequests) { _, _ in
            select(.settingsPane)
        }
        .onChange(of: recorder.commandCenterOpenRequests) { _, _ in
            select(.commandCenter)
        }
        .onChange(of: recorder.thunderstormOpenRequests) { _, _ in
            select(.thunderstorm)
        }
        .onChange(of: recorder.shortcutsOpenRequests) { _, _ in
            select(.powerUps)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if search.isEmpty {
                        HarnessSidebarTileGrid(
                            items: topTileItems,
                            selection: selection,
                            onSelect: select
                        )

                        sidebarSection(title: nil, pages: Self.surfacePages)
                        sidebarSection(title: "Host services", pages: Self.hostServicePages)
                    } else {
                        let matches = filteredPages
                        if matches.isEmpty {
                            Text(verbatim: "No matching surfaces")
                                .font(.system(size: 12.5))
                                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                                .padding(.horizontal, 10)
                                .padding(.top, 12)
                        } else {
                            sidebarSection(title: "Matches", pages: matches)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }

            statusFooter
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func sidebarSection(title: String?, pages: [HarnessPage]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title, !title.isEmpty {
                Text(verbatim: title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
            }

            ForEach(pages) { page in
                HarnessSidebarRow(
                    page: page,
                    isSelected: selection == page,
                    isImplemented: page.isImplemented(in: session)
                ) {
                    select(page)
                }
            }
        }
    }

    /// Activation state and the kit version, pinned below the row list.
    private var statusFooter: some View {
        VStack(alignment: .leading, spacing: DroppySpacing.xs) {
            HStack(spacing: DroppySpacing.xsm) {
                Circle()
                    .fill(session.isActive ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(verbatim: session.isActive ? "Active" : "Inactive")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                Spacer(minLength: 0)
                Button {
                    session.reactivate()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(verbatim: "Reload")
                            .font(.system(size: 11, weight: .medium))
                    }
                }
                .buttonStyle(DroppyQuietButtonStyle(size: .small))
            }
            Text(verbatim: "DroppyKit \(DroppyKitBuild.apiVersion.description) · ABI \(DroppyKitBuild.abi)")
                .font(.system(size: 10.5))
                .foregroundStyle(AdaptiveColors.secondaryTextAuto.opacity(0.75))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    // MARK: - Detail Pane

    private var detailPane: some View {
        ZStack(alignment: .top) {
            scrollingContent

            HarnessTopBar(
                canGoBack: canGoBack,
                canGoForward: !forwardHistory.isEmpty,
                onBack: { goBack() },
                onForward: { goForward() }
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var canGoBack: Bool {
        if selection == .settingsPane && !recorder.settingsSubpageStack.isEmpty {
            return true
        }
        return !history.isEmpty
    }

    @ViewBuilder
    private var scrollingContent: some View {
        if selection == .settingsPane,
           let activeSubpage = recorder.settingsSubpageStack.last,
           let pagesProvider = session.droplet as? any SettingsPagesProviding {
            HarnessSettingsSubpageHost(
                provider: pagesProvider,
                subpage: activeSubpage,
                opener: settingsPageOpener,
                onBack: { _ = session.host.workspace.goBackInSettings() }
            )
        } else if #available(macOS 15.0, *),
                  selection == .settingsPane,
                  let provider = session.droplet as? any SettingsPaneProviding {
            let pane = provider.makeSettingsPane(
                context: SettingsPaneContext(
                    presentation: .harness,
                    preferredContentWidth: DroppySettingsLayoutMetrics.pageContentReadableMaxWidth
                )
            )
            Group(subviews: pane) { subviews in
                if subviews.first?.containerValues.dropletSettingsPaneIsNative == true {
                    HarnessSettingsFormPage(pane: pane, opener: settingsPageOpener)
                } else {
                    legacyScrollingContent
                }
            }
        } else {
            legacyScrollingContent
        }
    }

    private var legacyScrollingContent: some View {
        ScrollView {
            VStack(spacing: DroppySpacing.lg) {
                switch selection {
                case .overview: HarnessOverviewPage()
                case .simulators: HarnessSimulatorsOverviewPage(onNavigate: select)
                case .shelfWidget: HarnessShelfWidgetPage()
                case .liveActivity: HarnessLiveActivityPage()
                case .commandCenter: HarnessCommandCenterPage()
                case .thunderstorm: HarnessThunderstormPage()
                case .desktopBackdrop: HarnessDesktopBackdropPage()
                case .lockScreen: HarnessLockScreenPage()
                case .hud: HarnessHUDPage()
                case .expandedSurface: HarnessExpandedSurfacePage()
                case .settingsPane: HarnessSettingsPage(opener: settingsPageOpener)
                case .menuBar: HarnessMenuBarPage()
                case .powerUps: HarnessPowerUpsPage()
                case .hostAI: HarnessHostAIPage()
                case .mcpTools: HarnessMCPToolsPage()
                case .mediaPlayer: HarnessMediaPlayerPage()
                case .capabilities: HarnessCapabilitiesPage()
                case .preferences: HarnessPreferencesPage()
                case .activity: HarnessActivityPage()
                }
            }
            .settingsContentColumn(maxWidth: DroppySettingsLayoutMetrics.pageContentReadableMaxWidth)
            .padding(.horizontal, DroppySettingsLayoutMetrics.pageHorizontalInset)
            .padding(.top, 64)
            .padding(.bottom, DroppySpacing.huge)
        }
        .scrollIndicators(.never)
    }

    // MARK: Navigation history

    private func select(_ page: HarnessPage) {
        if page == .settingsPane && selection == .settingsPane && !recorder.settingsSubpageStack.isEmpty {
            recorder.settingsSubpageStack.removeAll()
            return
        }
        guard page != selection else { return }
        history.append(selection)
        forwardHistory.removeAll()
        selection = page
    }

    private func goBack() {
        if selection == .settingsPane && !recorder.settingsSubpageStack.isEmpty {
            _ = session.host.workspace.goBackInSettings()
            return
        }
        guard let previous = history.popLast() else { return }
        forwardHistory.append(selection)
        selection = previous
    }

    private func goForward() {
        guard let next = forwardHistory.popLast() else { return }
        history.append(selection)
        selection = next
    }
}

private struct HarnessSidebarRow: View {
    let page: HarnessPage
    let isSelected: Bool
    let isImplemented: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            HStack(spacing: 9) {
                HarnessCategoryIcon(
                    symbol: page.systemImage,
                    tint: page.tint,
                    size: 20,
                    cornerRadius: 5,
                    opticalOffset: page.iconOpticalOffset,
                    opticalScale: page.iconOpticalScale
                )

                Text(verbatim: page.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if page.showsActiveDot && isImplemented {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 29)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                shape.fill(
                    isSelected
                        ? HarnessClearSkyPalette.sidebarSelectionFill
                        : (isHovered ? HarnessClearSkyPalette.sidebarHoverFill : .clear)
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .opacity(isImplemented ? 1 : 0.48)
        .onHover { hovering in
            withAnimation(DroppyAnimation.hoverQuick) {
                isHovered = hovering
            }
        }
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Overview

struct HarnessOverviewPage: View {
    @EnvironmentObject private var session: HarnessSession

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            // The droplet's own page opener, exactly as Droppy draws it on the
            // droplet's Store detail page: real icon, name, one-line summary,
            // and the creator capsule beside the summary.
            SettingsHeroHeader(
                title: session.manifest?.name ?? type(of: session.droplet).id.rawValue,
                subtitle: session.manifest?.summary ?? "No droplet.json found",
                creatorBadge: session.manifest.map { "By \($0.creator.name)" }
            ) { size, radius in
                HarnessDropletIcon(image: session.iconImage, size: size, cornerRadius: radius)
            }

            if let problem = session.iconProblem {
                HarnessSectionHeader("Icon")
                DropletSettingsCard {
                    DropletStackedRow(title: session.manifest?.icon ?? "Icon", infoTip: problem) { EmptyView() }
                }
            }

            if let problem = session.manifestProblem {
                HarnessSectionHeader("Manifest")
                DropletSettingsCard {
                    DropletStackedRow(title: "droplet.json", infoTip: problem) { EmptyView() }
                }
            }

            if let error = session.activationError {
                HarnessSectionHeader("Activation failed")
                DropletSettingsCard {
                    DropletStackedRow(title: "activate(host:) threw", infoTip: error) { EmptyView() }
                }
            }

            surfacesCard
            identityCard
            iconStylesCard
            displayCard
            closedStage
        }
    }

    /// The three shapes at rest, the camera island's the pill itself.
    private var closedStage: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("At rest")
            HarnessClosedStage(geometry: session.environment.notchGeometry)
        }
    }

    /// The built icon in the six styles macOS 26 draws app icons in, the way
    /// Droppy draws it in the user's style. The page header above is the
    /// flat preview of the document; this is the compiled icon.
    private var iconStylesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Icon styles")
            DropletSettingsCard {
                if !session.iconRenditions.isEmpty {
                    DropletStackedRow(
                        title: session.iconRenditionsSource ?? "Built icon",
                        infoTip: "Droppy draws your compiled icon in the user's icon style (System Settings, Appearance), with no code from you. Tinted uses your own tint, or the Automatic blue. Give each layer dark and tinted fills in Icon Composer to shape these."
                    ) {
                        HarnessIconStylesStrip(renditions: session.iconRenditions)
                    }
                } else {
                    DropletControlRow(
                        title: "Six styles",
                        infoTip: session.iconRenditionsNote ?? "Drawing the six styles."
                    ) {
                        HarnessPill(
                            text: session.iconRenditionsNote == nil ? "Drawing" : "Not drawn",
                            tone: .neutral
                        )
                    }
                }
            }
        }
    }

    private var surfacesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Surfaces")
            DropletSettingsCard {
                ForEach(Array(DropletSurface.allCases.enumerated()), id: \.element) { index, surface in
                    if index > 0 { DropletSettingsDivider() }
                    let implemented = session.implementedSurfaces.contains(surface)
                    let declared = session.manifest?.surfaces.contains(surface) ?? false
                    DropletControlRow(
                        title: surface.rawValue,
                        infoTip: subtitle(implemented: implemented, declared: declared)
                    ) {
                        HarnessPill(
                            text: pillText(implemented: implemented, declared: declared),
                            tone: tone(implemented: implemented, declared: declared)
                        )
                    }
                }
            }
        }
    }

    private func subtitle(implemented: Bool, declared: Bool) -> String? {
        switch (implemented, declared) {
        case (true, false): return "Implemented, but not listed in droplet.json; the app will never ask for it."
        case (false, true): return "Listed in droplet.json, but the droplet does not conform to its protocol."
        default: return nil
        }
    }

    private func pillText(implemented: Bool, declared: Bool) -> String {
        switch (implemented, declared) {
        case (true, true): return "Provided"
        case (true, false): return "Undeclared"
        case (false, true): return "Missing"
        case (false, false): return "Not provided"
        }
    }

    private func tone(implemented: Bool, declared: Bool) -> HarnessPill.Tone {
        switch (implemented, declared) {
        case (true, true): return .good
        case (true, false): return .warning
        case (false, true): return .bad
        case (false, false): return .neutral
        }
    }

    private var identityCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Identity")
            DropletSettingsCard {
                DropletControlRow(title: "Droplet id") {
                    DropletValuePill(text: type(of: session.droplet).id.rawValue)
                }
                if let manifest = session.manifest {
                    DropletSettingsDivider()
                    DropletControlRow(title: "Version") {
                        DropletValuePill(text: manifest.version.description)
                    }
                    DropletSettingsDivider()
                    DropletControlRow(title: "Creator") {
                        // The Store's own chip, with the droplet's real avatar
                        // rather than a monogram: seeing the mark that will sit
                        // beside your name is the point of loading it.
                        HarnessCreatorChip(
                            name: manifest.creator.name,
                            kind: manifest.creator.kind,
                            avatar: session.creatorAvatar
                        )
                    }
                    DropletSettingsDivider()
                    DropletControlRow(title: "Icon") {
                        DropletValuePill(text: manifest.icon)
                    }
                    DropletSettingsDivider()
                    DropletControlRow(title: "Minimum Droppy") {
                        DropletValuePill(text: manifest.minAppVersion)
                    }
                }
            }
        }
    }

    /// The simulated display's numbers, in one pill.
    private var geometrySummary: String {
        let geometry = session.environment.notchGeometry
        func points(_ value: CGFloat) -> String {
            value.rounded() == value ? "\(Int(value))" : String(format: "%.1f", value)
        }
        let size = "\(points(geometry.closedWidth)) × \(points(geometry.closedHeight))pt"
        let row = "row \(points(geometry.compactRowHeight))pt"
        guard geometry.cutout == .cameraIsland else { return "\(size), \(row)" }
        return "\(size), \(points(geometry.cutoutTopInset))pt down, \(row)"
    }

    private var displayCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Simulated display")
            DropletSettingsCard {
                DropletGroupedPickerRow(
                    title: "Display",
                    subtitle: "What host.environment.notchGeometry reports: a notch, the island on a display without one, or the camera island of the MacBook Pro with an OLED display (a 58 × 31pt pill 8.5pt below the edge). Every stage draws all three."
                ) {
                    Picker("Display", selection: Binding(
                        get: { HarnessSimulatedDisplay(session.environment.notchGeometry) },
                        set: { session.environment.setGeometry($0.geometry) }
                    )) {
                        ForEach(HarnessSimulatedDisplay.allCases) { display in
                            Text(verbatim: display.title).tag(display)
                        }
                    }
                    .pickerStyle(.menu)
                }
                DropletSettingsDivider()
                DropletControlRow(
                    title: "Geometry",
                    infoTip: "closedWidth × closedHeight, cutoutTopInset (the gap between the screen's top edge and the cutout) and compactRowHeight (the compact row's and a HUD strip's height, what DroppyLiveActivityMetrics.rowHeight(on:) returns), DroppyKit 1.22.0."
                ) {
                    DropletValuePill(text: geometrySummary)
                }
                DropletSettingsDivider()
                DropletToggleRow(
                    title: "Droplet enabled",
                    subtitle: "Mirrors the switch on the droplet's page in Droppy.",
                    isOn: Binding(
                        get: { session.installState.state.isEnabled },
                        set: { isOn in
                            session.installState.setState(
                                DropletInstallState(
                                    isEnabled: isOn,
                                    activeWidgetIDs: session.installState.state.activeWidgetIDs
                                )
                            )
                        }
                    )
                )
            }
        }
    }
}

/// The displays the Overview can simulate, each the geometry Droppy reports
/// on it.
enum HarnessSimulatedDisplay: String, CaseIterable, Identifiable {
    case notch
    case island
    case cameraIsland

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notch: return "Notch"
        case .island: return "Dynamic Island"
        case .cameraIsland: return "Camera island"
        }
    }

    var shortTitle: String {
        switch self {
        case .notch: return "Notch"
        case .island: return "Island"
        case .cameraIsland: return "Camera island"
        }
    }

    @MainActor
    var geometry: DropletNotchGeometry {
        switch self {
        case .notch: return HarnessEnvironmentService.notchedDisplay
        case .island: return HarnessEnvironmentService.islandDisplay
        case .cameraIsland: return HarnessEnvironmentService.cameraIslandDisplay
        }
    }

    init(_ geometry: DropletNotchGeometry) {
        switch geometry.cutout {
        case .none: self = .island
        case .cameraIsland: self = .cameraIsland
        case .notch: self = .notch
        @unknown default: self = .notch
        }
    }
}

// MARK: - Shelf widgets

struct HarnessShelfWidgetPage: View {
    @EnvironmentObject private var session: HarnessSession
    @State private var selectedID: ShelfWidgetID?

    private var descriptors: [ShelfWidgetDescriptor] { session.widgetDescriptors }

    private var current: ShelfWidgetDescriptor? {
        descriptors.first { $0.id == selectedID } ?? descriptors.first
    }

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            SettingsHeroHeader(
                title: "Shelf widgets",
                subtitle: "Solo is the standalone canvas, wrapped around the camera when it opts in. Paired is a share of the row."
            ) { size, radius in
                HarnessHeroIcon(symbol: "rectangle.split.2x1.fill", tint: .indigo, size: size, cornerRadius: radius)
            }

            if descriptors.isEmpty {
                HarnessMissingSurface(
                    surface: "shelf widgets",
                    protocolName: "ShelfWidgetProviding",
                    manifestValue: "shelf-widget"
                )
            } else {
                if descriptors.count > 1 {
                    picker
                }
                if let descriptor = current {
                    soloStage(descriptor)
                    if descriptor.layoutTraits.notchWrap != nil {
                        wrappedStage(descriptor)
                    }
                    pairedStage(descriptor)
                    traitsCard(descriptor)
                }
            }

            controlsReference
        }
    }

    /// The controls every widget draws, at their sizes, named by the style
    /// that draws each one (DroppyKit 1.21.0; the sizes and the choice pills
    /// 1.22.0).
    private var controlsReference: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Controls inside a widget")
            HarnessWashControlsReference()
        }
    }

    /// The camera pill the camera-island stages draw: the simulated
    /// display's when it is the camera island, the 16-inch's otherwise.
    private var cameraIsland: HarnessCameraIsland {
        HarnessCameraIsland(geometry: session.environment.notchGeometry)
    }

    /// The notch the notch stages draw.
    private var notchWidth: CGFloat {
        session.environment.notchGeometry.harnessNotchWidth
    }

    /// The solo widget wrapped around the camera, exactly as Droppy wraps it
    /// under this simulated notch and on the camera island, or why Droppy
    /// would keep the classic header there.
    @ViewBuilder
    private func wrappedStage(_ descriptor: ShelfWidgetDescriptor) -> some View {
        if let traits = descriptor.layoutTraits.notchWrap {
            VStack(alignment: .leading, spacing: DroppySpacing.md) {
                HarnessSectionHeader("Solo, wrapped around the camera")
                ForEach([HarnessDisplayMode.notch, .cameraIsland]) { mode in
                    wrappedStage(descriptor, traits: traits, mode: mode)
                }
            }
        }
    }

    @ViewBuilder
    private func wrappedStage(
        _ descriptor: ShelfWidgetDescriptor,
        traits: ShelfWidgetNotchWrapTraits,
        mode: HarnessDisplayMode
    ) -> some View {
        let content = soloContentSize(descriptor, mode: mode)
        // The bare cutout, as the host passes it to Droppy's one wrap rule:
        // the housing under a notch, the pill itself on the camera island;
        // the rule keeps its own clearance.
        let cutoutWidth = mode == .notch ? notchWidth : cameraIsland.width
        let cutoutHeight = mode == .notch ? DroppyShellMetrics.physicalNotchHeight : cameraIsland.height
        switch HarnessNotchWrapGeometry.resolve(
            traits: traits,
            classicCardSize: content,
            mode: mode,
            cutoutWidth: cutoutWidth,
            cutoutHeight: cutoutHeight
        ) {
        case .wrapped(let geometry):
            HarnessWrappedShelfStage(
                caption: "wrapped  ·  \(Int(geometry.cardSize.width)) × \(Int(geometry.cardSize.height))  ·  classic \(Int(content.width)) × \(Int(content.height)) below it",
                mode: mode,
                geometry: geometry,
                cutoutWidth: notchWidth,
                cameraIsland: cameraIsland
            ) {
                wrappedWidgetView(descriptor, geometry: geometry, mode: mode)
                    // Droppy clips a wrapped card square under a notch: no
                    // 18pt corner arc for a control in a corner to lose. On
                    // the camera island the island shell is the clip, as for
                    // every solo island card.
                    .harnessShelfCard(
                        size: geometry.cardSize,
                        cornerRadius: mode == .notch ? 0 : DroppyShellMetrics.shelfFullBleedCornerRadius,
                        clips: mode == .notch
                    )
            }
        case .classic(let reason):
            DropletSettingsCard {
                DropletControlRow(title: "\(mode.title): classic header", infoTip: reason) {
                    HarnessPill(text: "Not wrapped", tone: .warning)
                }
            }
        }
    }

    /// The widget as the host mounts it wrapped: solo, with the bands in
    /// `notchWrap`, through the 1.21.0 context initializer. Under a notch
    /// the notch's context; on the camera island an island card's, which
    /// carries the wrap there.
    @ViewBuilder
    private func wrappedWidgetView(
        _ descriptor: ShelfWidgetDescriptor,
        geometry: HarnessNotchWrapGeometry,
        mode: HarnessDisplayMode
    ) -> some View {
        if let provider = session.droplet as? any ShelfWidgetProviding {
            provider.makeWidgetView(
                descriptor.id,
                context: ShelfWidgetContext(
                    availableSize: geometry.cardSize,
                    isPaired: false,
                    placement: .solo,
                    isCompact: false,
                    isShelfTransitioning: false,
                    isPreview: false,
                    surface: mode.surfaceKind,
                    usesIslandCurvature: mode.usesIslandShell,
                    usesAdaptiveForegrounds: false,
                    notchWrap: geometry.wrap
                )
            )
        }
    }

    private var picker: some View {
        HStack(spacing: DroppySpacing.sm) {
            ForEach(descriptors, id: \.id) { descriptor in
                Button {
                    selectedID = descriptor.id
                } label: {
                    Text(descriptor.title).font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(
                    (current?.id == descriptor.id)
                        ? AnyButtonStyleBox(DroppyAccentButtonStyle(size: .small))
                        : AnyButtonStyleBox(DroppyQuietButtonStyle(size: .small))
                )
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func soloStage(_ descriptor: ShelfWidgetDescriptor) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Solo")
            HarnessShelfStage(
                caption: soloCaption(descriptor),
                cutoutWidth: notchWidth,
                cameraIsland: cameraIsland,
                isSolo: true,
                hangsUnderCutout: true
            ) { mode in
                let size = soloCardSize(descriptor, mode: mode)
                widgetView(descriptor, size: size, placement: .solo, mode: mode)
                    // A solo card on an island, the camera island's
                    // included, is clipped by the island itself, exactly as
                    // the host draws it; the guide follows the island's curve
                    // at the card's distance.
                    .harnessShelfCard(
                        size: size,
                        cornerRadius: mode.usesIslandShell
                            ? DroppyShellMetrics.shelfFullBleedCornerRadius
                            : DroppyShellMetrics.shelfSoloNotchCardCornerRadius,
                        clips: !mode.usesIslandShell
                    )
            }
        }
    }

    @ViewBuilder
    private func pairedStage(_ descriptor: ShelfWidgetDescriptor) -> some View {
        let size = pairedSize(descriptor)
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Paired")
            HarnessShelfStage(
                caption: "\(Int(size.width)) × \(Int(size.height)) each",
                cutoutWidth: notchWidth,
                cameraIsland: cameraIsland,
                hangsUnderCutout: true
            ) { mode in
                // Two cards with the shelf's ground between them, not one card
                // holding two widgets: on the real shelf a paired row is two
                // separate cards, and filling the gap black makes them read as
                // one widget with a seam. The gap is the host's own.
                //
                // Square, like the host's grouped cards since 1.21.0: a row
                // hands its droplets zero `contentInsets`, so their rows sit
                // on the row's top line and floor beside Droppy's own.
                HStack(spacing: DroppyShellMetrics.shelfGroupedCardSpacing) {
                    widgetView(descriptor, size: size, placement: .leading, mode: mode)
                        .harnessShelfCard(size: size, cornerRadius: 0)
                    widgetView(descriptor, size: size, placement: .trailing, mode: mode)
                        .harnessShelfCard(size: size, cornerRadius: 0)
                }
            }
        }
    }

    /// The widget's usable solo content size in each mode, in one line: the
    /// same number when the declared width clears both shells' floors, both
    /// when it does not.
    private func soloCaption(_ descriptor: ShelfWidgetDescriptor) -> String {
        let notch = soloContentSize(descriptor, mode: .notch)
        let island = soloContentSize(descriptor, mode: .island)
        let height = Int(notch.height)
        // A widget that wraps shows its classic header here: what an older
        // Droppy, a display without a notch or a too-narrow band draws.
        let prefix = descriptor.layoutTraits.notchWrap == nil ? "" : "classic  ·  "
        if Int(notch.width) == Int(island.width) {
            return "\(prefix)\(Int(notch.width)) × \(height)"
        }
        // The camera island's shell is the island's, so its card is too.
        return "\(prefix)\(Int(notch.width)) × \(height) on a notch  ·  \(Int(island.width)) × \(height) as an island and on the camera island"
    }

    /// The widget as the host mounts it in `mode`. The flags follow the stage
    /// being drawn, not this Mac: a solo card on the island is the one card
    /// the host leaves unclipped (the island shell clips it), so only that
    /// card gets `usesIslandCurvature` and a zero `contentInsets`; a grouped
    /// card is clipped square and gets zero too; a solo card under a notch,
    /// clipped at its 24pt concentric corner, gets 8. The camera island is
    /// the island here: `.dynamicIsland`, and island curvature alone.
    @ViewBuilder
    private func widgetView(
        _ descriptor: ShelfWidgetDescriptor,
        size: CGSize,
        placement: ShelfWidgetPlacement,
        mode: HarnessDisplayMode
    ) -> some View {
        if let provider = session.droplet as? any ShelfWidgetProviding {
            provider.makeWidgetView(
                descriptor.id,
                context: ShelfWidgetContext(
                    availableSize: size,
                    isPaired: placement.isPaired,
                    placement: placement,
                    isCompact: placement.isPaired,
                    isShelfTransitioning: false,
                    isPreview: false,
                    surface: mode.surfaceKind,
                    usesIslandCurvature: mode.usesIslandShell && placement == .solo,
                    usesAdaptiveForegrounds: false
                )
            )
        }
    }

    /// The solo widget's usable content rectangle in `mode`: its declared
    /// width, floored to the shell's minimum solo slot width (the shell never
    /// shrinks around a narrow card), and its content height
    /// (`DropletWidgetLayout.soloContentHeight`).
    private func soloContentSize(_ descriptor: ShelfWidgetDescriptor, mode: HarnessDisplayMode) -> CGSize {
        let declared = descriptor.layoutTraits.preferredSoloWidth ?? 420
        let floor = DroppyShellMetrics.shelfMinimumSoloCardWidth(usesNotchStyle: mode == .notch)
        return CGSize(width: max(declared, floor), height: soloContentHeight(descriptor))
    }

    /// The content height a solo widget occupies inside its slot, before any
    /// solo notch card outset (`DropletWidgetLayout.soloContentHeight`).
    private func soloContentHeight(_ descriptor: ShelfWidgetDescriptor) -> CGFloat {
        if let single = descriptor.layoutTraits.single {
            return single.initialContentHeight
        }
        switch descriptor.layoutTraits.contentHeight {
        case .standard:
            return DroppyShellMetrics.shelfWidgetStandardContentHeight
        case .fixed:
            let insets = ShelfWidgetContext(availableSize: .zero, surface: .builtInNotch).contentInsets
            let budget = insets.top + insets.bottom
            let clamped = height(descriptor)
            return max(DroppyShellMetrics.shelfWidgetFixedContentHeightRange.lowerBound - budget, clamped - budget)
        }
    }

    /// The card rectangle handed to a solo widget in `mode`.
    ///
    /// Alone under a notch, Droppy draws the card `soloCardOutset` (8pt) past
    /// its slot on all four edges (`ShelfWidgetContentCard.isSoloNotchDropletCard`
    /// + `DropletShelfWidgetView.availableSize`) so `DropletWidgetBox`'s 8pt
    /// `contentInsets` cancel out to 16pt from the visible vertical walls and
    /// bottom floor and 5pt under the notch floor, preserving the full usable
    /// `soloContentSize`. On the island and camera island `contentInsets` is
    /// zero, so the card equals `soloContentSize`.
    private func soloCardSize(_ descriptor: ShelfWidgetDescriptor, mode: HarnessDisplayMode) -> CGSize {
        let content = soloContentSize(descriptor, mode: mode)
        let outset = mode.soloCardOutset
        return CGSize(
            width: content.width + outset.leading + outset.trailing,
            height: content.height + outset.top + outset.bottom
        )
    }

    /// A grouped card: the declared height less the 16pt it budgets for the
    /// corner insets, which a row does not spend (1.21.0), the way the host
    /// sizes it.
    private func pairedSize(_ descriptor: ShelfWidgetDescriptor) -> CGSize {
        // Per-mode traits (DroppyKit 1.23.0): the split composition's own
        // width and content height, which a grouped card takes with no
        // insets, as the host sizes it. A fitting height shows its lower
        // bound, where the shelf opens before it has measured.
        if let split = descriptor.layoutTraits.split {
            return CGSize(width: split.width, height: split.initialContentHeight)
        }
        let height = height(descriptor)
        let budget: CGFloat
        switch descriptor.layoutTraits.contentHeight {
        case .standard:
            budget = 0
        case .fixed:
            let insets = ShelfWidgetContext(availableSize: .zero, surface: .builtInNotch).contentInsets
            budget = insets.top + insets.bottom
        }
        return CGSize(
            width: descriptor.layoutTraits.preferredPairedWidth ?? 210,
            height: max(DroppyShellMetrics.shelfWidgetFixedContentHeightRange.lowerBound - budget, height - budget)
        )
    }

    /// The card height the host lays the widget out at: the shelf's standard
    /// card, or the declared height clamped exactly as the host clamps it.
    private func height(_ descriptor: ShelfWidgetDescriptor) -> CGFloat {
        switch descriptor.layoutTraits.contentHeight {
        case .standard:
            return DroppyShellMetrics.shelfWidgetStandardContentHeight
        case .fixed(let value):
            let range = DroppyShellMetrics.shelfWidgetFixedContentHeightRange
            return min(max(value, range.lowerBound), range.upperBound)
        }
    }

    private func isHeightClamped(_ descriptor: ShelfWidgetDescriptor) -> Bool {
        guard case .fixed(let value) = descriptor.layoutTraits.contentHeight else { return false }
        return !DroppyShellMetrics.shelfWidgetFixedContentHeightRange.contains(value)
    }

    private func heightNote(_ descriptor: ShelfWidgetDescriptor) -> String? {
        let range = DroppyShellMetrics.shelfWidgetFixedContentHeightRange
        switch descriptor.layoutTraits.contentHeight {
        case .standard:
            return "The shelf's standard height, \(Int(DroppyShellMetrics.shelfWidgetStandardContentHeight))pt at the Regular size. Declare .fixed for anything taller than a strip."
        case .fixed(let value):
            guard !range.contains(value) else { return nil }
            return "\(Int(value))pt is outside \(Int(range.lowerBound))...\(Int(range.upperBound)); Droppy clamps it to \(Int(height(descriptor)))pt."
        }
    }

    private func traitsCard(_ descriptor: ShelfWidgetDescriptor) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Layout traits")
            DropletSettingsCard {
                DropletControlRow(title: "Widget id") {
                    DropletValuePill(text: descriptor.id.rawValue)
                }
                DropletSettingsDivider()
                DropletControlRow(
                    title: "Solo width",
                    infoTip: descriptor.layoutTraits.preferredSoloWidth == nil
                        ? "Not set. Droppy refuses a descriptor without an explicit solo width."
                        : nil
                ) {
                    HarnessPill(
                        text: descriptor.layoutTraits.preferredSoloWidth.map { "\(Int($0))pt" } ?? "missing",
                        tone: descriptor.layoutTraits.preferredSoloWidth == nil ? .bad : .neutral
                    )
                }
                DropletSettingsDivider()
                DropletControlRow(
                    title: "Paired width",
                    infoTip: descriptor.layoutTraits.preferredPairedWidth == nil
                        ? "Not set. Droppy refuses a descriptor without an explicit paired width."
                        : nil
                ) {
                    HarnessPill(
                        text: descriptor.layoutTraits.preferredPairedWidth.map { "\(Int($0))pt" } ?? "missing",
                        tone: descriptor.layoutTraits.preferredPairedWidth == nil ? .bad : .neutral
                    )
                }
                DropletSettingsDivider()
                DropletControlRow(title: "Height", infoTip: heightNote(descriptor)) {
                    HarnessPill(
                        text: "\(Int(height(descriptor)))pt",
                        tone: isHeightClamped(descriptor) ? .bad : .neutral
                    )
                }
                DropletSettingsDivider()
                DropletControlRow(
                    title: "Notch wrap",
                    infoTip: descriptor.layoutTraits.notchWrap == nil
                        ? "Not declared. Widgets that render ShelfWidgetHeader, ShelfWidgetScaffold, or ShelfWidgetStageScaffold wrap around the cutout automatically in Droppy, or declare header: / ShelfWidgetNotchWrapTraits directly for explicit harness sizing."
                        : "The classic header row's height and the narrowest band its halves fit in, inside contentInsets."
                ) {
                    HarnessPill(
                        text: descriptor.layoutTraits.notchWrap.map {
                            "row \(Int($0.headerHeight))pt, halves reach \(Int($0.besideExtent))pt"
                        } ?? "not declared",
                        tone: .neutral
                    )
                }
            }
        }
    }
}

/// Erases a button style so two branches of a conditional can return one type.
struct AnyButtonStyleBox: ButtonStyle {
    private let make: (Configuration) -> AnyView

    init<S: ButtonStyle>(_ style: S) {
        make = { configuration in AnyView(style.makeBody(configuration: configuration)) }
    }

    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

// MARK: - Live activity

struct HarnessLiveActivityPage: View {
    @EnvironmentObject private var session: HarnessSession
    @EnvironmentObject private var recorder: HarnessRecorder

    private var provider: (any LiveActivityProviding)? {
        session.droplet as? any LiveActivityProviding
    }

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            SettingsHeroHeader(
                title: "Live activity",
                subtitle: "The compact row beside the notch, and its expanded detail."
            ) { size, radius in
                HarnessHeroIcon(symbol: "bolt.fill", tint: .orange, size: size, cornerRadius: radius)
            }

            if provider == nil {
                HarnessMissingSurface(
                    surface: "live activity",
                    protocolName: "LiveActivityProviding",
                    manifestValue: "live-activity"
                )
            } else {
                compactStage
                expandedStage
                stateCard
                seatCard
            }
        }
    }

    private var compactStage: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Compact")
            HarnessNotchStage(
                geometry: session.environment.notchGeometry,
                isInteractive: session.liveActivityState?.isInteractive ?? false,
                wingWidthOverride: session.liveActivityState.map(DroppyLiveActivityMetrics.wingWidth(for:)),
                compactLeading: { row in
                    AnyView(
                        provider?.makeCompactLeading(context: compactContext(for: row))
                            .environment(\.dropletCompactPresentation, .settled)
                    )
                },
                compactTrailing: { row in
                    AnyView(
                        provider?.makeCompactTrailing(context: compactContext(for: row))
                            .environment(\.dropletCompactPresentation, .settled)
                    )
                }
            ) {
                provider?.makeCompactLeading(context: compactContext)
                    .environment(\.dropletCompactPresentation, .settled)
            } trailing: {
                provider?.makeCompactTrailing(context: compactContext)
                    .environment(\.dropletCompactPresentation, .settled)
            }
        }
    }

    /// The context Droppy hands the context factories (DroppyKit 1.23.0),
    /// for the simulated display: its shell, the at-rest presentation, and
    /// the wing inside the host's outer padding by the row's height.
    private var compactContext: CompactLiveActivityContext {
        let geometry = session.environment.notchGeometry
        let shell = geometry.compactShell
        let rowHeight = DroppyLiveActivityMetrics.rowHeight(on: geometry)
        // The wing Droppy gives this state, `preferredWidth` included.
        let wing = session.liveActivityState.map(DroppyLiveActivityMetrics.wingWidth(for:))
            ?? DroppyLiveActivityMetrics.compactNotchWingWidth
        // The host's padding at the row's outer ends: the shoulder's
        // compensation under a notch, Apple's 11.5 on every island.
        let padding = shell.usesNotchStyle
            ? DroppyLiveActivityMetrics.symmetricPadding(
                iconSize: DroppyLiveActivityMetrics.iconSize,
                notchHeight: rowHeight,
                usesNotchStyle: true
            )
            : HarnessCompactRow.islandEndInset
        // The round end's centre, half the row in from its visible end and
        // past the notch's shoulder, from the slot's outer edge (DroppyKit
        // 1.27.0 `roundEndShift(diameter:)`).
        let shoulder = shell.usesNotchStyle ? DroppyShellMetrics.closedNotchTopRadius(height: rowHeight) : 0
        return CompactLiveActivityContext(
            surface: shell == .notchWings ? .builtInNotch : .dynamicIsland,
            seat: .compact,
            slotSize: CGSize(width: max(0, wing - padding), height: rowHeight),
            presentation: .settled,
            compactShell: shell,
            roundEndCentreFromSlotEdge: shoulder + rowHeight / 2 - padding
        )
    }

    /// The context for one row of the compact stage, built from the row as
    /// the stage draws it, the way the host builds it for the display it
    /// draws on (`DropletLiveActivitySurface.context(slot:)`): the slot inside
    /// the row's outer padding, and the round end's centre half the row in
    /// from its visible end, past a notch's shoulder (DroppyKit 1.27.0).
    private func compactContext(for row: HarnessCompactRow) -> CompactLiveActivityContext {
        let shell: DropletCompactShell
        switch row.mode {
        case .notch: shell = .notchWings
        case .island: shell = .islandCapsule
        case .cameraIsland: shell = .islandWings
        }
        let slotWidth = row.mode == .island
            ? (row.width - row.edgeInset * 2 - DroppyLiveActivityMetrics.contentSpacing) / 2
            : row.wingWidth - row.edgeInset
        let shoulder = row.mode == .notch ? DroppyShellMetrics.closedNotchTopRadius(height: row.height) : 0
        return CompactLiveActivityContext(
            surface: row.mode == .notch ? .builtInNotch : .dynamicIsland,
            seat: .compact,
            slotSize: CGSize(width: max(0, slotWidth), height: row.height),
            presentation: .settled,
            compactShell: shell,
            roundEndCentreFromSlotEdge: shoulder + row.height / 2 - row.edgeInset
        )
    }

    /// The card the compact activity grows into, drawn as the host draws it:
    /// the opened shell, inset past the cutout and the shoulders, at the
    /// standard card height. Built per mode, because the content width the
    /// host gives it differs by 136pt between a notch and an island.
    private var expandedStage: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Expanded")
            HarnessNotchStage(
                geometry: session.environment.notchGeometry,
                isInteractive: true,
                spansStrip: true,
                spanHeight: DroppyLiveActivityMetrics.cardContentHeight,
                spanBuilder: { mode, contentWidth in
                    AnyView(
                        provider?.makeExpanded(
                            context: LiveActivityContext(
                                surface: mode.surfaceKind,
                                availableWidth: contentWidth
                            )
                        )
                    )
                }
            ) {
                EmptyView()
            } trailing: {
                EmptyView()
            }
        }
    }

    private var stateCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Published state")
            DropletSettingsCard {
                if let state = session.liveActivityState {
                    DropletControlRow(title: "Priority") {
                        DropletValuePill(text: "\(state.priority), \(String(describing: state.priorityBand))")
                    }
                    DropletSettingsDivider()
                    DropletControlRow(title: "Kind") {
                        DropletValuePill(text: state.kind.rawValue)
                    }
                    DropletSettingsDivider()
                    DropletControlRow(title: "Beside Droppy's activities") {
                        HarnessPill(
                            text: state.joinsPersistentActivitySet ? "Asks, the user decides" : "No",
                            tone: .neutral
                        )
                    }
                    DropletSettingsDivider()
                    DropletControlRow(title: "Interactive") {
                        HarnessPill(text: state.isInteractive ? "Yes" : "No", tone: .neutral)
                    }
                    DropletSettingsDivider()
                    DropletControlRow(title: "Accessibility title") {
                        DropletValuePill(text: state.accessibilityTitle)
                    }
                } else {
                    DropletStackedRow(
                        title: "Publishing nil",
                        infoTip: "Droppy shows nothing while the state publisher emits nil. Emit a state to claim the seat."
                    ) { EmptyView() }
                }
            }
        }
    }

    private var seatCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Seat")
            DropletSettingsCard {
                DropletControlRow(title: "Current seat") {
                    HarnessPill(text: seatLabel, tone: recorder.liveActivitySeat.isPresented ? .good : .neutral)
                }
                DropletSettingsDivider()
                DropletStackedRow(
                    title: "Simulate",
                    infoTip: "Droppy awards droplets compact or none only. Secondary is Droppy's own pill; preview your companion layout here, but do not depend on holding it. Take the seat away to check what your droplet does when it loses."
                ) {
                    HStack(spacing: DroppySpacing.sm) {
                        Button("Compact") { session.pinSeat(.compact) }
                            .buttonStyle(DroppyQuietButtonStyle(size: .small))
                        Button("Secondary (preview)") { session.pinSeat(.secondary) }
                            .buttonStyle(DroppyQuietButtonStyle(size: .small))
                        Button("None") { session.pinSeat(.none(.surfaceSuppressed)) }
                            .buttonStyle(DroppyQuietButtonStyle(size: .small))
                    }
                }
            }
        }
    }

    private var seatLabel: String {
        switch recorder.liveActivitySeat {
        case .compact: return "Compact"
        case .secondary: return "Secondary"
        case .none(let reason): return "None (\(reason.rawValue))"
        }
    }
}

// MARK: - Expanded surface

struct HarnessExpandedSurfacePage: View {
    @EnvironmentObject private var session: HarnessSession
    @State private var selectedID: ExpandedSurfaceID?

    private var descriptors: [ExpandedSurfaceDescriptor] { session.expandedDescriptors }

    private var current: ExpandedSurfaceDescriptor? {
        descriptors.first { $0.id == selectedID } ?? descriptors.first
    }

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            SettingsHeroHeader(
                title: "Expanded surface",
                subtitle: "A takeover on the notch, and the host chrome it suppresses."
            ) { size, radius in
                HarnessHeroIcon(symbol: "rectangle.expand.vertical", tint: .purple, size: size, cornerRadius: radius)
            }

            if descriptors.isEmpty {
                HarnessMissingSurface(
                    surface: "expanded surfaces",
                    protocolName: "ExpandedSurfaceProviding",
                    manifestValue: "expanded-surface"
                )
            } else if let descriptor = current {
                stage(descriptor)
            }
        }
    }

    /// The visible frame of a 14-inch MacBook Pro, the display most droplets
    /// are written on, standing in for the real one the host derives its
    /// two-thirds ceiling from.
    private static let referenceVisibleFrame = CGSize(width: 1512, height: 945)

    /// What the host proposes when a surface expresses no preference: the
    /// content area of a solo card in the shelf's minimum shell, which is the
    /// same area a built-in takeover gets. Sizes are the CONTENT the droplet
    /// draws in; the host adds the shelf's chrome around them.
    static func standardTakeoverSize(usesNotchStyle: Bool) -> CGSize {
        CGSize(
            width: DroppyShellMetrics.shelfMinimumSoloCardWidth(usesNotchStyle: usesNotchStyle),
            height: DroppyShellMetrics.shelfWidgetStandardContentHeight
        )
    }

    /// Two thirds of the display less the shelf's chrome, the ceiling the
    /// host clamps a proposal to. A takeover is a shelf, not a window.
    static func maximumTakeoverSize(usesNotchStyle: Bool) -> CGSize {
        let insets = DroppyShellMetrics.shelfContentInsets(usesNotchStyle: usesNotchStyle)
        let gutter = DroppyShellMetrics.shelfWidgetSlotInset * 2
        let standard = standardTakeoverSize(usesNotchStyle: usesNotchStyle)
        return CGSize(
            width: max(
                standard.width,
                referenceVisibleFrame.width * 0.66 - insets.leading - insets.trailing - gutter
            ),
            height: max(
                standard.height,
                referenceVisibleFrame.height * 0.66 - insets.top - insets.bottom - gutter
            )
        )
    }

    @ViewBuilder
    private func stage(_ descriptor: ExpandedSurfaceDescriptor) -> some View {
        // The camera island is hardware, but its shell is the island's: only
        // a notch proposes the notch's sizes.
        let isNotch = session.environment.notchGeometry.cutout == .notch
        let proposal = ExpandedSurfaceSizeProposal(
            standardSize: Self.standardTakeoverSize(usesNotchStyle: isNotch),
            maximumSize: Self.maximumTakeoverSize(usesNotchStyle: isNotch),
            surface: isNotch ? .builtInNotch : .dynamicIsland,
            displayID: session.environment.notchGeometry.displayID
        )
        let provider = session.droplet as? any ExpandedSurfaceProviding
        let answered = provider?.expandedSurfaceSize(descriptor.id, fitting: proposal)
        // The host's clamp: never narrower than the standard card, never past
        // the ceiling, and a height the surface can draw.
        let size = CGSize(
            width: min(max(answered?.width ?? proposal.standardSize.width, proposal.standardSize.width), proposal.maximumSize.width),
            height: min(max(answered?.height ?? proposal.standardSize.height, 0), proposal.maximumSize.height)
        )
        let presentation = ExpandedSurfacePresentation(
            surfaceID: descriptor.id,
            dropletID: type(of: session.droplet).id,
            displayID: session.environment.notchGeometry.displayID
        )

        VStack(spacing: DroppySpacing.lg) {
            if let wrapTraits = descriptor.notchWrap {
                wrappedExpandedStage(descriptor, traits: wrapTraits, size: size, presentation: presentation, mode: .notch)
                wrappedExpandedStage(descriptor, traits: wrapTraits, size: size, presentation: presentation, mode: .cameraIsland)
            }

            HarnessExpandedStage(
                descriptor: descriptor,
                size: size,
                cutoutWidth: session.environment.notchGeometry.harnessNotchWidth,
                cameraIsland: HarnessCameraIsland(geometry: session.environment.notchGeometry)
            ) {
                let classicContext = ExpandedSurfaceContext(
                    availableSize: size,
                    surface: isNotch ? .builtInNotch : .dynamicIsland,
                    displayID: session.environment.notchGeometry.displayID,
                    presentation: presentation
                )
                provider?.makeExpandedSurfaceView(descriptor.id, context: classicContext)
                    .environment(\.dropletWidgetLayout, classicContext.shelfWidgetLayout())
            }
        }
    }

    @ViewBuilder
    private func wrappedExpandedStage(
        _ descriptor: ExpandedSurfaceDescriptor,
        traits: ShelfWidgetNotchWrapTraits,
        size: CGSize,
        presentation: ExpandedSurfacePresentation,
        mode: HarnessDisplayMode
    ) -> some View {
        let cameraIsland = HarnessCameraIsland(geometry: session.environment.notchGeometry)
        let notchWidth = session.environment.notchGeometry.harnessNotchWidth
        let cutoutWidth = mode == .notch ? notchWidth : cameraIsland.width
        let cutoutHeight = mode == .notch ? DroppyShellMetrics.physicalNotchHeight : cameraIsland.height
        switch HarnessNotchWrapGeometry.resolve(
            traits: traits,
            classicCardSize: size,
            mode: mode,
            cutoutWidth: cutoutWidth,
            cutoutHeight: cutoutHeight
        ) {
        case .wrapped(let geometry):
            let context = ExpandedSurfaceContext(
                availableSize: geometry.cardSize,
                surface: mode == .notch ? .builtInNotch : .dynamicIsland,
                displayID: session.environment.notchGeometry.displayID,
                presentation: presentation,
                notchWrap: geometry.wrap
            )
            HarnessWrappedShelfStage(
                caption: "wrapped  ·  \(Int(geometry.cardSize.width)) × \(Int(geometry.cardSize.height))  ·  classic \(Int(size.width)) × \(Int(size.height))",
                mode: mode,
                geometry: geometry,
                cutoutWidth: notchWidth,
                cameraIsland: cameraIsland
            ) {
                (session.droplet as? any ExpandedSurfaceProviding)?
                    .makeExpandedSurfaceView(descriptor.id, context: context)
                    .environment(\.dropletWidgetLayout, context.shelfWidgetLayout())
                    .harnessShelfCard(
                        size: geometry.cardSize,
                        cornerRadius: mode == .notch ? 0 : DroppyShellMetrics.shelfFullBleedCornerRadius,
                        clips: mode == .notch
                    )
            }
        case .classic(let reason):
            DropletSettingsCard {
                DropletControlRow(title: "\(mode.title): classic layout", infoTip: reason) {
                    HarnessPill(text: "not wrapped", tone: .neutral)
                }
            }
        }
    }
}

// MARK: - Settings pane

struct HarnessSettingsPage: View {
    @EnvironmentObject private var session: HarnessSession
    let opener: DropletSettingsPageOpener

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            SettingsHeroHeader(
                title: "Settings pane",
                subtitle: "Exactly the column Droppy gives your droplet's page, with live Settings subpage navigation."
            ) { size, radius in
                HarnessHeroIcon(symbol: "gearshape.fill", tint: .gray, size: size, cornerRadius: radius)
            }

            if let provider = session.droplet as? any SettingsPaneProviding {
                HarnessSettingsStage {
                    provider.makeSettingsPane(
                        context: SettingsPaneContext(
                            presentation: .harness,
                            preferredContentWidth: DroppySettingsLayoutMetrics.pageContentReadableMaxWidth
                        )
                    )
                    .environment(\.dropletSettingsPageOpener, opener)
                }
            } else {
                HarnessMissingSurface(
                    surface: "settings pane",
                    protocolName: "SettingsPaneProviding",
                    manifestValue: "settings-pane"
                )
            }
        }
    }
}

/// Hosts one pushed `SettingsPagesProviding` subpage together with its live
/// `makeSettingsPageToolbar(id:context:)` preview and back navigation.
struct HarnessSettingsSubpageHost: View {
    let provider: any SettingsPagesProviding
    let subpage: HarnessSettingsSubpage
    let opener: DropletSettingsPageOpener
    let onBack: () -> Void

    private var paneContext: SettingsPaneContext {
        SettingsPaneContext(
            presentation: .harness,
            preferredContentWidth: DroppySettingsLayoutMetrics.pageContentReadableMaxWidth
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text(verbatim: "Back")
                    }
                }
                .buttonStyle(DroppyQuietButtonStyle(size: .small))

                Text(verbatim: subpage.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)

                Spacer(minLength: 8)

                if let toolbar = provider.makeSettingsPageToolbar(id: subpage.id, context: paneContext) {
                    toolbar
                }
            }
            .padding(.horizontal, DroppySettingsLayoutMetrics.pageHorizontalInset)
            .padding(.top, 64)
            .padding(.bottom, 10)
            .settingsContentColumn(maxWidth: DroppySettingsLayoutMetrics.pageContentReadableMaxWidth)

            if let pageView = provider.makeSettingsPage(id: subpage.id, context: paneContext) {
                pageView
                    .environment(\.dropletSettingsPageOpener, opener)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 8) {
                    Text(verbatim: "makeSettingsPage(id: \"\(subpage.id)\") returned nil.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    Button("Return to Settings pane", action: onBack)
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// The settings page for a pane built with ``DropletSettingsPane``: the
/// grouped Form Droppy's own Settings pages are built from, with live
/// `dropletSettingsPageOpener` navigation injected.
@available(macOS 15.0, *)
struct HarnessSettingsFormPage: View {
    let pane: AnyView
    let opener: DropletSettingsPageOpener

    var body: some View {
        Form {
            Section {
                EmptyView()
            } header: {
                SettingsHeroHeader(
                    title: "Settings pane",
                    subtitle: "Exactly the form Droppy gives your droplet's page, with live Settings subpage navigation."
                ) { size, radius in
                    HarnessHeroIcon(symbol: "gearshape.fill", tint: .gray, size: size, cornerRadius: radius)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            pane
                .environment(\.dropletSettingsPageOpener, opener)
        }
        .formStyle(.grouped)
        .buttonStyle(DropletSettingsButtonStyle())
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 64, for: .scrollContent)
        .contentMargins(.bottom, DroppySpacing.huge, for: .scrollContent)
        .scrollIndicators(.never)
    }
}

// MARK: - Lock screen

struct HarnessLockScreenPage: View {
    @EnvironmentObject private var session: HarnessSession
    @State private var isWidgetDimmed = false

    private var hasStatus: Bool { session.droplet is any LockScreenStatusProviding }
    private var widgetProvider: (any LockScreenWidgetProviding)? {
        session.droplet as? any LockScreenWidgetProviding
    }

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            SettingsHeroHeader(
                title: "Lock screen",
                subtitle: "Status strips (LockScreenStatusProviding) and interactive card widgets (LockScreenWidgetProviding)."
            ) { size, radius in
                HarnessHeroIcon(symbol: "lock.fill", tint: .teal, size: size, cornerRadius: radius)
            }

            if hasStatus {
                if let entry = session.lockScreenStatus {
                    HarnessLockScreenStage(entry: entry)
                    lockScreenDetails(entry)
                } else {
                    DropletSettingsCard {
                        DropletStackedRow(
                            title: "Publishing nil",
                            infoTip: "Nothing appears on the lock screen status strip while the publisher emits nil."
                        ) { EmptyView() }
                    }
                }
            }

            if let widgetProvider {
                VStack(alignment: .leading, spacing: DroppySpacing.md) {
                    HarnessSectionHeader("Lock Screen card widgets (1.35)")
                    DropletSettingsCard {
                        DropletToggleRow(
                            title: "Simulate dimmed display",
                            subtitle: "Passes isDimmed: true to makeLockScreenWidgetView(_:context:).",
                            isOn: $isWidgetDimmed
                        )
                    }
                    HarnessLockScreenWidgetStage(provider: widgetProvider, isDimmed: isWidgetDimmed)
                }
            }

            if !hasStatus && widgetProvider == nil {
                HarnessMissingSurface(
                    surface: "lock screen row or card widget",
                    protocolName: "LockScreenStatusProviding / LockScreenWidgetProviding",
                    manifestValue: "lock-screen-status"
                )
            }
        }
    }
}

extension HarnessLockScreenPage {
    /// What the droplet published, field by field.
    ///
    /// The chip above shows what the user sees; this shows what was sent. They
    /// come apart in one specific way worth catching: the rounded style falls
    /// back to `text` and `detail` when the rounded fields are nil, so an entry
    /// written for the horizontal style can render a ring whose centre holds
    /// something far too long for 22pt.
    @ViewBuilder
    func lockScreenDetails(_ entry: LockScreenStatusEntry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Published")
            DropletSettingsCard {
                DropletControlRow(title: "Identifier") {
                    DropletValuePill(text: entry.id)
                }
                DropletSettingsDivider()
                DropletControlRow(title: "Symbol") {
                    HStack(spacing: DroppySpacing.xs) {
                        Image(systemName: entry.systemImage)
                            .font(.system(size: 12, weight: .medium))
                        DropletValuePill(text: entry.systemImage)
                    }
                }
                DropletSettingsDivider()
                DropletControlRow(
                    title: "Ring",
                    infoTip: entry.progress == nil
                        ? "No progress, so the rounded style draws its idle arc."
                        : "The rounded style fills its ring to this fraction."
                ) {
                    HarnessPill(
                        text: entry.progress.map { "\(Int($0 * 100))%" } ?? "Idle arc",
                        tone: .neutral
                    )
                }
                DropletSettingsDivider()
                DropletControlRow(
                    title: "Ticks every second",
                    infoTip: entry.ticksEverySecond
                        ? "The host re-renders this row once a second while the display is awake. Only worth it for a value that actually changes that often."
                        : "The host re-renders on each publish. Right for anything that changes less often than once a second."
                ) {
                    HarnessPill(
                        text: entry.ticksEverySecond ? "Yes" : "No",
                        tone: entry.ticksEverySecond ? .warning : .good
                    )
                }
            }
        }
    }
}

// MARK: - Menu bar

struct HarnessMenuBarPage: View {
    @EnvironmentObject private var session: HarnessSession

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            SettingsHeroHeader(
                title: "Menu bar",
                subtitle: "Your extra, as a tile in Droppy's Command Center."
            ) { size, radius in
                HarnessHeroIcon(symbol: "menubar.rectangle", tint: .pink, size: size, cornerRadius: radius)
            }

            if let provider = session.droplet as? any MenuBarExtraProviding,
               let descriptor = provider.makeMenuBarExtra() {
                VStack(alignment: .leading, spacing: 0) {
                    HarnessSectionHeader("Extra")
                    DropletSettingsCard {
                        DropletControlRow(title: descriptor.title) {
                            Image(systemName: descriptor.systemImage)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                        }
                    }
                }
                HarnessCommandCenterStage(
                    title: descriptor.title,
                    systemImage: descriptor.systemImage,
                    detail: tileDetail(title: descriptor.title)
                ) {
                    descriptor.makeContent()
                }
            } else {
                HarnessMissingSurface(
                    surface: "menu bar extra",
                    protocolName: "MenuBarExtraProviding",
                    manifestValue: "menu-bar-extra"
                )
            }
        }
    }

    /// The tile's second line, as Droppy writes it: the droplet's name,
    /// unless the extra's title already is that name.
    private func tileDetail(title: String) -> String? {
        guard let name = session.manifest?.name, !name.isEmpty else { return nil }
        return title.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame ? nil : name
    }
}

// MARK: - Capabilities

struct HarnessCapabilitiesPage: View {
    @EnvironmentObject private var session: HarnessSession
    @EnvironmentObject private var recorder: HarnessRecorder

    private var declared: [DropletPermission] { session.manifest?.capabilities ?? [] }

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            SettingsHeroHeader(
                title: "Capabilities",
                subtitle: "What the user sees before installing, and what the host gates on."
            ) { size, radius in
                HarnessHeroIcon(symbol: "key.fill", tint: .yellow, size: size, cornerRadius: radius)
            }

            VStack(alignment: .leading, spacing: 0) {
                HarnessSectionHeader("Declared in droplet.json")
                DropletSettingsCard {
                    if declared.isEmpty {
                        DropletStackedRow(
                            title: "None declared",
                            infoTip: "A droplet with no capabilities can still draw widgets; it just cannot reach the host."
                        ) { EmptyView() }
                    } else {
                        ForEach(Array(declared.enumerated()), id: \.element) { index, capability in
                            if index > 0 { DropletSettingsDivider() }
                            DropletToggleRow(
                                title: capability.rawValue,
                                subtitle: "",
                                isOn: Binding(
                                    get: { recorder.grantedCapabilities.contains(capability) },
                                    set: { session.setCapability(capability, granted: $0) }
                                )
                            )
                        }
                    }
                }
            }

            let undeclared = recorder.grantedCapabilities.subtracting(declared).sorted { $0.rawValue < $1.rawValue }
            if !undeclared.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    HarnessSectionHeader("Granted but not declared")
                    DropletSettingsCard {
                        ForEach(Array(undeclared.enumerated()), id: \.element) { index, capability in
                            if index > 0 { DropletSettingsDivider() }
                            DropletControlRow(
                                title: capability.rawValue,
                                infoTip: "Add this to capabilities in droplet.json, or the app will refuse it."
                            ) {
                                HarnessPill(text: "Undeclared", tone: .warning)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Stored values

struct HarnessPreferencesPage: View {
    @EnvironmentObject private var session: HarnessSession

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            SettingsHeroHeader(
                title: "Stored values",
                subtitle: "Everything the droplet has written, under its own namespace."
            ) { size, radius in
                HarnessHeroIcon(symbol: "externaldrive.fill", tint: .green, size: size, cornerRadius: radius)
            }

            VStack(alignment: .leading, spacing: 0) {
                HarnessSectionHeader("Preferences")
                DropletSettingsCard {
                    let keys = session.preferences.storedKeys
                    if keys.isEmpty {
                        DropletStackedRow(
                            title: "Nothing stored yet",
                            infoTip: "Values written through host.preferences appear here, with the key Droppy would really use."
                        ) { EmptyView() }
                    } else {
                        ForEach(Array(keys.enumerated()), id: \.element) { index, key in
                            if index > 0 { DropletSettingsDivider() }
                            DropletControlRow(title: key, infoTip: session.preferences.namespacedKey(key)) {
                                EmptyView()
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                HarnessSectionHeader("Container")
                DropletSettingsCard {
                    DropletStackedRow(
                        title: "Directory",
                        infoTip: session.environment.containerDirectory.path
                    ) { EmptyView() }
                }
            }
        }
    }
}

// MARK: - Activity

struct HarnessActivityPage: View {
    @EnvironmentObject private var recorder: HarnessRecorder

    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            SettingsHeroHeader(
                title: "Activity",
                subtitle: "Every host call and log line, in order."
            ) { size, radius in
                HarnessHeroIcon(symbol: "list.bullet.rectangle", tint: .cyan, size: size, cornerRadius: radius)
            }

            HStack {
                Spacer(minLength: 0)
                Button("Clear") { recorder.clear() }
                    .buttonStyle(DroppyQuietButtonStyle(size: .small))
            }

            VStack(alignment: .leading, spacing: 0) {
                HarnessSectionHeader("Host calls")
                DropletSettingsCard {
                    if recorder.effects.isEmpty {
                        DropletStackedRow(
                            title: "Nothing yet",
                            infoTip: "Calls your droplet makes through host services are listed here as they happen."
                        ) { EmptyView() }
                    } else {
                        ForEach(Array(recorder.effects.suffix(60).reversed().enumerated()), id: \.element.id) { index, effect in
                            if index > 0 { DropletSettingsDivider() }
                            DropletControlRow(title: effect.detail, infoTip: effect.service) {
                                Text(formatter.string(from: effect.date))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                            }
                            .opacity(effect.wasRefused ? 0.75 : 1)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                HarnessSectionHeader("Log")
                DropletSettingsCard {
                    if recorder.logLines.isEmpty {
                        DropletStackedRow(
                            title: "Nothing logged",
                            infoTip: "Write with host.log. Never print: print from an installed droplet goes nowhere."
                        ) { EmptyView() }
                    } else {
                        ForEach(Array(recorder.logLines.suffix(60).reversed().enumerated()), id: \.element.id) { index, line in
                            if index > 0 { DropletSettingsDivider() }
                            DropletControlRow(title: line.message, infoTip: nil) {
                                HarnessPill(text: label(line.level), tone: tone(line.level))
                            }
                        }
                    }
                }
            }
        }
    }

    private func label(_ level: DropletLogLevel) -> String {
        switch level {
        case .debug: return "debug"
        case .info: return "info"
        case .notice: return "notice"
        case .error: return "error"
        }
    }

    private func tone(_ level: DropletLogLevel) -> HarnessPill.Tone {
        switch level {
        case .debug, .info: return .neutral
        case .notice: return .warning
        case .error: return .bad
        }
    }
}
