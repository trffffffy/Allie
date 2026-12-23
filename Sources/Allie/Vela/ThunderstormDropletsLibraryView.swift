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

    var body: some View {
        Group {
            if items.isEmpty {
                ThunderstormEmptyResults(text: String(localized: "No droplets"), symbolName: "drop")
            } else {
                list
            }
        }
        .onAppear {
            ThunderstormDiagnostics.log("library view appeared items=\(items.count) selection=\(selectedItemID ?? "nil")")
            installer.checkInstallationStatus()
            scheduleRefresh(immediate: true)
        }
        .onDisappear {
            ThunderstormDiagnostics.log("library view disappeared")
        }
        .onDisappear {
            refreshTask?.cancel()
        }
        .onReceive(NotificationCenter.default.publisher(for: .extensionStateChanged)) { _ in
            scheduleRefresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            let fingerprint = items.map { "\($0.extensionType.rawValue):\($0.isInstalled)" }.joined(separator: "|")
                + "|removed:" + ExtensionType.allCases.map { String(ExtensionType.removedDefaultsKey(for: $0)) + "=" + String(UserDefaults.standard.bool(forKey: ExtensionType.removedDefaultsKey(for: $0))) }.joined(separator: ",")
            guard fingerprint != lastRemovedFlagsFingerprint else { return }
            lastRemovedFlagsFingerprint = fingerprint
            scheduleRefresh()
        }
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
