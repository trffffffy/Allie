import DroppyKit
import AppKit
import Combine
import SwiftUI

/// The droplet list inside the launcher: every droplet Droppy ships, the
/// installed ones first, drawn as launcher rows and scrolled by the same
/// machinery as the results (origin anchor, selection following, thin
/// scrollbar, edge dissolve). A click or Return opens the droplet's settings
/// page; the row's actions menu (right click, ⌘K) installs or removes it.
struct ThunderstormDropletsLibraryView: View {
    private static let coalescedRefreshDelayNanoseconds: UInt64 = 80_000_000

    let items: [ThunderstormDropletLibraryItem]
    let selectedItemID: String?
    /// Asked only when the list should scroll, so a click never yanks it
    /// (`ThunderstormScrollChannel`).
    let scroll: ThunderstormScrollChannel
    let onRefreshItems: () -> Void
    let onOpen: (ThunderstormDropletLibraryItem) -> Void
    let onActions: (ThunderstormDropletLibraryItem) -> Void

    @ObservedObject private var installer = ThunderstormDropletInstaller.shared
    /// Observed so an install's progress text repaints the row as it moves.
    @ObservedObject private var aiInstallManager = AIInstallManager.shared
    @ObservedObject private var ffmpegInstallManager = FFmpegInstallManager.shared
    @State private var refreshTask: Task<Void, Never>?
    @State private var lastRemovedFlagsFingerprint: String?

    /// One flat list of headers and rows, so the lazy stack diffs by identity
    /// and headers never consume a selection index.
    private enum Row: Identifiable {
        case header(String, isFirst: Bool)
        case droplet(ThunderstormDropletLibraryItem)

        var id: String {
            switch self {
            case .header(let title, _): return "header-" + title
            case .droplet(let item): return item.id
            }
        }
    }

    private var rows: [Row] {
        let installed = items.filter(\.isInstalled)
        let available = items.filter { !$0.isInstalled }
        var rows: [Row] = []
        if !installed.isEmpty {
            rows.append(.header(String(localized: "Installed"), isFirst: true))
            rows.append(contentsOf: installed.map(Row.droplet))
        }
        if !available.isEmpty {
            rows.append(.header(String(localized: "Available"), isFirst: rows.isEmpty))
            rows.append(contentsOf: available.map(Row.droplet))
        }
        return rows
    }

    @State private var manager = ExtensionManager.shared
    @State private var selectedExtension: StoreExtensionItem?
    @State private var pushedPage: (id: String, title: String)?
    @State private var filterText: String = ""

    private var allItems: [StoreExtensionItem] {
        var byID = Dictionary(uniqueKeysWithValues: manager.catalog.map { ($0.id, $0) })
        for (id, loaded) in manager.loadedExtensions where byID[id] == nil {
            byID[id] = loaded.manifest
        }
        let sorted = Array(byID.values).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return sorted }
        return sorted.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.allieSummary.localizedCaseInsensitiveContains(q)
                || $0.category.localizedCaseInsensitiveContains(q)
        }
    }

    private var installedItems: [StoreExtensionItem] {
        allItems.filter { manager.loadedExtensions[$0.id] != nil }
    }

    private var availableItems: [StoreExtensionItem] {
        allItems.filter { manager.loadedExtensions[$0.id] == nil }
    }

    var body: some View {
        Group {
            if let ext = selectedExtension {
                extensionDetailView(ext)
            } else {
                extensionsListView
            }
        }
        .onAppear {
            manager.refreshInstalledFromDisk()
            if manager.catalog.isEmpty {
                Task { await manager.refreshCatalog() }
            }
        }
    }

    private var extensionsListView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Filter extensions…", text: $filterText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                    if !filterText.isEmpty {
                        Button { filterText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 4)
                    Button {
                        Task { await manager.refreshCatalog() }
                    } label: {
                        Image(systemName: manager.isFetchingCatalog ? "arrow.triangle.2.circlepath.circle" : "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Refresh catalog")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.07)))
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 4)

                if installedItems.isEmpty && availableItems.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "puzzlepiece.extension")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(manager.isFetchingCatalog ? "Loading extensions…" : "No extensions found")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                        if let err = manager.lastError, !err.isEmpty {
                            Text(err)
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                } else {
                    if !installedItems.isEmpty {
                        sectionHeader("Installed", count: installedItems.count)
                        ForEach(installedItems) { item in
                            extensionRow(item, isInstalled: true)
                        }
                    }
                    if !availableItems.isEmpty {
                        sectionHeader("Not Installed", count: availableItems.count)
                        ForEach(availableItems) { item in
                            extensionRow(item, isInstalled: false)
                        }
                    }
                }
            }
            .padding(.bottom, 14)
        }
        .thunderstormEdgeDissolve()
        .thunderstormSlimScrollbar()
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            Text("\(count)")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.white.opacity(0.08)))
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }

    private func extensionRow(_ item: StoreExtensionItem, isInstalled: Bool) -> some View {
        let isInstalling = manager.installingIDs.contains(item.id)
        return HStack(spacing: 12) {
            extensionIcon(for: item, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("v\(item.version)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                Text(item.allieSummary.isEmpty ? item.category : item.allieSummary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if isInstalling {
                ProgressView(value: manager.downloadProgress[item.id] ?? 0)
                    .progressViewStyle(.linear)
                    .frame(width: 64)
            } else if isInstalled {
                Text("Installed")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.green.opacity(0.14)))
            } else {
                Button("Install") {
                    Task { await manager.install(item) }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color(red: 0.17, green: 0.13, blue: 0.09))
                .padding(.horizontal, 11)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color(red: 0.96, green: 0.65, blue: 0.14)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
        .padding(.horizontal, 12)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture {
            pushedPage = nil
            selectedExtension = item
        }
    }

    @ViewBuilder
    private func extensionDetailView(_ item: StoreExtensionItem) -> some View {
        let loaded = manager.loadedExtensions[item.id]
        let isInstalling = manager.installingIDs.contains(item.id)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    if pushedPage != nil {
                        pushedPage = nil
                    } else {
                        selectedExtension = nil
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text(pushedPage != nil ? item.name : "Extensions")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)

                extensionIcon(for: item, size: 28)

                VStack(alignment: .leading, spacing: 1) {
                    Text(pushedPage?.title ?? item.name)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text("v\(item.version) · \(item.category)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if isInstalling {
                    ProgressView().controlSize(.small)
                } else if loaded != nil {
                    Button("Uninstall") {
                        manager.uninstall(item)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.red.opacity(0.14)))
                } else {
                    Button("Install") {
                        Task { await manager.install(item) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.17, green: 0.13, blue: 0.09))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color(red: 0.96, green: 0.65, blue: 0.14)))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.15)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let loaded {
                        let opener = DropletSettingsPageOpener { pageID, title in
                            pushedPage = (pageID, title)
                        }
                        if let page = pushedPage,
                           let provider = loaded.droplet as? any SettingsPagesProviding,
                           let subview = provider.makeSettingsPage(id: page.id, context: SettingsPaneContext(presentation: .embedded)) {
                            subview
                                .environment(\.dropletSettingsPageOpener, opener)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
                        } else if let provider = loaded.droplet as? any SettingsPaneProviding {
                            provider.makeSettingsPane(context: SettingsPaneContext(presentation: .embedded))
                                .environment(\.dropletSettingsPageOpener, opener)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.allieDescription.isEmpty ? item.allieSummary : item.allieDescription)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                Text("This extension does not provide additional settings.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("About")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(item.allieDescription.isEmpty ? item.allieSummary : item.allieDescription)
                                .font(.system(size: 13))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            if !item.capabilities.isEmpty {
                                Divider().opacity(0.12)
                                Text("Capabilities")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Text(item.capabilities.joined(separator: " · "))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.tertiary)
                            }
                            if let err = manager.lastError, !err.isEmpty {
                                Text(err)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.orange)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
                    }
                }
                .padding(14)
            }
            .thunderstormSlimScrollbar()
        }
    }

    private func extensionIcon(for item: StoreExtensionItem, size: CGFloat) -> some View {
        Group {
            if let img = manager.iconImage(for: item) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "puzzlepiece.extension.fill")
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.18)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }

    private var list: some View {
        let rows = rows
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        switch row {
                        case .header(let title, let isFirst):
                            ThunderstormSectionHeader(title: title, isFirst: isFirst)
                        case .droplet(let item):
                            ThunderstormDropletLibraryRow(
                                item: item,
                                subtitle: installer.subtitle(for: item),
                                isSelected: item.id == selectedItemID,
                                isProcessing: installer.isProcessing(item)
                            )
                            .frame(height: ThunderstormLayout.resultsRowHeight)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .onTapGesture { onOpen(item) }
                            .thunderstormRightClick { onActions(item) }
                            .thunderstormMeasuresSelection(item.id == selectedItemID)
                            .id(item.id)
                        }
                    }
                }
                .padding(.horizontal, ThunderstormStyle.Gap.standard)
                .padding(.top, ThunderstormStyle.Gap.tight)
                .padding(.bottom, ThunderstormStyle.Gap.standard)
                .thunderstormSuppressesSystemScrollers()
            }
            .thunderstormEdgeDissolve()
            .thunderstormSlimScrollbar()
            // Snap to the origin on the first row so its header shows too.
            .thunderstormKeepsSelectionInView(
                scroll,
                selectedID: selectedItemID,
                isFirstRow: selectedItemID != nil && selectedItemID == items.first?.id,
                proxy: proxy
            )
        }
    }

    private func scheduleRefresh(immediate: Bool = false) {
        refreshTask?.cancel()
        refreshTask = Task { @MainActor in
            if !immediate {
                try? await Task.sleep(nanoseconds: Self.coalescedRefreshDelayNanoseconds)
            }

            guard !Task.isCancelled else { return }
            onRefreshItems()
        }
    }
}

/// Installs and removes droplets on the list's behalf. An object rather than
/// view state so the row's actions menu, which the launcher builds outside
/// the list, reaches the same in-flight state the rows draw their progress
/// from. One droplet at a time: a second request waits for the first.
@MainActor
final class ThunderstormDropletInstaller: ObservableObject {
    static let shared = ThunderstormDropletInstaller()

    private enum DropletActionKind {
        case install
        case uninstall
    }

    @Published private(set) var activeActionExtensionID: String?
    @Published private var activeActionKind: DropletActionKind?

    private let aiInstallManager = AIInstallManager.shared
    private let ffmpegInstallManager = FFmpegInstallManager.shared

    private init() {}

    func checkInstallationStatus() {
        aiInstallManager.checkInstallationStatus()
        ffmpegInstallManager.checkInstallationStatus()
    }

    func subtitle(for item: ThunderstormDropletLibraryItem) -> String {
        if item.extensionType == .aiBackgroundRemoval {
            if aiInstallManager.isInstalling {
                return aiInstallManager.installProgressDetail.isEmpty ? aiInstallManager.installProgress : aiInstallManager.installProgressDetail
            }

            if let installError = aiInstallManager.installError, !installError.isEmpty {
                return installError
            }
        }

        if item.extensionType == .ffmpegVideoCompression {
            if ffmpegInstallManager.isInstalling {
                return ffmpegInstallManager.installProgress
            }

            if let installError = ffmpegInstallManager.installError, !installError.isEmpty {
                return installError
            }
        }

        if activeActionExtensionID == item.extensionType.rawValue {
            switch activeActionKind {
            case .install:
                return String(localized: "Setting up droplet…")
            case .uninstall:
                return String(localized: "Removing droplet…")
            case .none:
                return item.subtitle
            }
        }

        return item.subtitle
    }

    func isProcessing(_ item: ThunderstormDropletLibraryItem) -> Bool {
        if item.extensionType == .aiBackgroundRemoval {
            return aiInstallManager.isInstalling || activeActionExtensionID == item.extensionType.rawValue
        }

        if item.extensionType == .ffmpegVideoCompression {
            return ffmpegInstallManager.isInstalling || activeActionExtensionID == item.extensionType.rawValue
        }

        return activeActionExtensionID == item.extensionType.rawValue
    }

    var areActionsLocked: Bool {
        activeActionExtensionID != nil || aiInstallManager.isInstalling || ffmpegInstallManager.isInstalling
    }

    func toggleInstallation(for item: ThunderstormDropletLibraryItem) async {
        guard !areActionsLocked || activeActionExtensionID == item.extensionType.rawValue else { return }

        activeActionExtensionID = item.extensionType.rawValue
        activeActionKind = item.isInstalled ? .uninstall : .install

        defer {
            activeActionExtensionID = nil
            activeActionKind = nil
            // The list refreshes off this, the way it does for any state change.
            NotificationCenter.default.post(name: .extensionStateChanged, object: item.extensionType)
        }

        if item.isInstalled {
            await uninstall(item.extensionType)
        } else {
            await install(item.extensionType)
        }
    }

    private func install(_ extensionType: ExtensionType) async {
        // Same hinge-sensor refusal as the shared enable flow. This library
        // keeps its own install path rather than calling
        // `droppyRunExtensionEnable`, so it asks the same helper directly
        // instead of growing a second answer.
        if extensionType == .macDuo, await MacDuoManager.refuseActivationIfUnsupported() {
            NotificationCenter.default.post(name: .extensionStateChanged, object: extensionType)
            return
        }
        if extensionType == .aiBackgroundRemoval {
            // The shared enable flow is the one setup for this droplet: it
            // downloads the model and switches the droplet on only once the
            // model is in place. Flipping the removed flag first, as below,
            // left the droplet on with no model whenever the download failed.
            await droppyRunExtensionEnable(extensionType)
            return
        }
        extensionType.setRemoved(false)

        switch extensionType {
        case .ffmpegVideoCompression:
            await ffmpegInstallManager.installFFmpeg()
        case .alfred:
            AlfredExtension.installWorkflow()
        case .finder, .finderServices:
            openFinderServicesSettings()
        case .spotify:
            // `startAuthentication()` is the OAuth leg only; on its own it does
            // nothing visible because Spotify control runs through scripting
            // setup. Route the button at the same primary action the shop uses.
            SpotifyExtension.performPrimaryAction()
        case .appleMusic:
            AppleMusicController.shared.refreshState()
        default:
            setEnabledPreference(true, for: extensionType)
            startExtensionIfNeeded(extensionType)
        }

        switch extensionType {
        case .alfred, .finder, .finderServices, .spotify:
            break
        default:
            AnalyticsService.shared.trackExtensionActivation(extensionId: extensionType.rawValue)
        }
        if extensionType == .todo {
            // Both the removed flag and the enabled preference are settled by
            // now; the ring's EventKit polling keys off both.
            CalendarEventProgressManager.shared.reconcileEnabled()
        }
        NotificationCenter.default.post(name: .extensionStateChanged, object: extensionType)
    }

    private func uninstall(_ extensionType: ExtensionType) async {
        switch extensionType {
        case .aiBackgroundRemoval:
            await aiInstallManager.uninstallTransparentBackground()
        default:
            // Video Target Size deliberately does NOT run `brew uninstall
            // ffmpeg` here: turning the droplet off must not rip a shared
            // Homebrew formula out from under everything else on the Mac.
            // FFmpegInstallManager.cleanup() (reached via prepareForRemoval)
            // documents that same policy, and re-adding the droplet costs
            // nothing because installFFmpeg() early-returns when the binary
            // is already present.
            guard extensionType.prepareForRemoval() else { return }
        }

        setEnabledPreference(false, for: extensionType)
        extensionType.setRemoved(true)
        if extensionType == .todo {
            CalendarEventProgressManager.shared.reconcileEnabled()
        }
        NotificationCenter.default.post(name: .extensionStateChanged, object: extensionType)
    }

    private func startExtensionIfNeeded(_ extensionType: ExtensionType) {
        switch extensionType {
        case .terminalNotch:
            // cleanup() empties the in-memory session mirror but keeps the
            // stored sessions; re-enabling has to read them back.
            TerminalNotchManager.shared.loadSessions()
        case .todo:
            ToDoManager.shared.bootstrapIfNeeded()
        case .windowSnap:
            WindowSnapManager.shared.loadAndStartMonitoring()
        case .elementCapture:
            ElementCaptureManager.shared.loadAndStartMonitoring()
        case .emojiPicker:
            ThunderstormEmojiPickerController.shared.reloadConfiguration()
        case .macDuo:
            MacDuoManager.shared.refreshForCurrentPreferences()
        case .windowSwitcher:
            WindowSwitcherManager.shared.refresh()
        case .mcp:
            DroppyMCPController.shared.setEnabled(true)
        case .ring:
            RingManager.shared.loadAndStartMonitoring()
        case .camera:
            CameraManager.shared.refreshAvailableDevices()
        case .notificationHUD:
            NotificationHUDManager.shared.startMonitoring()
        case .thaw:
            Task { await ThawInstallManager.shared.refresh() }
        case .meetingControls:
            MeetingControlsManager.shared.start()
        case .thunderstorm:
            ThunderstormWindowController.shared.startBackgroundServices()
        case .betterMice:
            BetterMiceManager.shared.refreshForCurrentPreferences()
        case .spotify:
            SpotifyController.shared.refreshState()
        case .appleMusic:
            AppleMusicController.shared.refreshState()
        default:
            break
        }
    }

    /// Delegates to the ONE shared enable/disable preference writer.
    ///
    /// This was a third independent copy of the per-droplet flag mapping, and
    /// it had already drifted from the other two: it cleared the presence flag
    /// for Notifications, Caffeine, Pomodoro, Calendar, Better Mice, Meeting
    /// Controls, Notes and Obsidian, so turning one of those off here made the
    /// user set it up again, while the droplet page deliberately preserved it.
    /// It also had no arm at all for Droppy Cloud, Agents, Mechey, OCR or
    /// Element Capture, so switching those on from this library wrote nothing.
    ///
    /// The mapping now lives in `ExtensionType.activationPreferences`.
    private func setEnabledPreference(_ isEnabled: Bool, for extensionType: ExtensionType) {
        droppySetExtensionEnabledPreference(extensionType, isEnabled)
    }
}
