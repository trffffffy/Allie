import AppKit
import DroppyKit
import ImageIO
import ServiceManagement
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, pages, activities, nowPlaying, stage, lockScreen, notifications, calendar, shelf, timer, hud, systemStatus, downloads, bluetooth, featurePage, vela, shortcuts, permissions, extensions, about

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .pages: "Pages"
        case .activities: "Activities"
        case .nowPlaying: "Now Playing"
        case .stage: "Stage"
        case .lockScreen: "Lock Screen"
        case .notifications: "Notifications"
        case .calendar: "Calendar"
        case .shelf: "Shelf"
        case .timer: "Timer"
        case .hud: "HUD"
        case .systemStatus: "System Status"
        case .downloads: "Downloads"
        case .bluetooth: "Bluetooth"
        case .featurePage: "Features"
        case .vela: "Vela"
        case .shortcuts: "Shortcuts"
        case .permissions: "Permissions"
        case .extensions: "Wings"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "macbook"
        case .pages: "square.stack.fill"
        case .activities: "bolt.fill"
        case .nowPlaying: "waveform"
        case .stage: "music.note.tv.fill"
        case .lockScreen: "lock.fill"
        case .notifications: "bell.badge.fill"
        case .calendar: "calendar"
        case .shelf: "tray.full.fill"
        case .timer: "timer"
        case .hud: "sun.max.fill"
        case .systemStatus: "cpu.fill"
        case .downloads: "arrow.down.circle.fill"
        case .bluetooth: "wave.3.right.circle.fill"
        case .featurePage: "square.grid.2x2.fill"
        case .vela: "sparkles"
        case .shortcuts: "keyboard"
        case .permissions: "hand.raised.fill"
        case .extensions: "puzzlepiece.extension.fill"
        case .about: "info"
        }
    }

    var subtitle: String {
        switch self {
        case .general: "Choose how Allie opens and stays available."
        case .appearance: "Shape the notch for each display and choose when it appears."
        case .pages: "Arrange the pages and controls in your Floating Dock."
        case .activities: "Choose which live activities Allie can show."
        case .nowPlaying: "Set up music controls and playback details."
        case .stage: "Echo companion with synced lyrics, desktop player, scrobbling, and fullscreen artwork."
        case .lockScreen: "Control Dynamic Island and Stage Lock Screen overlays, sounds, and clock."
        case .notifications: "Choose which alerts appear in Allie."
        case .calendar: "Connect your calendar and choose which events appear."
        case .shelf: "Choose what to keep in the Shelf and how it behaves."
        case .timer: "Set default timer duration, alerts, and compact notch display."
        case .hud: "Preview and choose which system changes appear in Allie."
        case .systemStatus: "Choose Minimal or Detailed look and CPU overheat alerts."
        case .downloads: "Configure download progress rings and speed indicators."
        case .bluetooth: "Show connected Bluetooth devices and battery rings."
        case .featurePage: "Choose what appears on the Features page and customize its layout."
        case .vela: "Search apps, files, settings and the web from one keyboard-first launcher."
        case .shortcuts: "Set keyboard shortcuts for built-in features and extensions."
        case .permissions: "See what Allie and your installed extensions can access on this Mac."
        case .extensions: "Browse, install, and manage AllieKit Wings from GitHub."
        case .about: "Version information, credits, and ways to get help."
        }
    }

    var searchTerms: String {
        switch self {
        case .general: "launch login hover open click haptic menu bar"
        case .appearance: "notch island display width height size visibility fullscreen lock screen"
        case .pages: "dock floating position size page order swipe preview"
        case .activities: "timer reminders weather focus now playing live"
        case .nowPlaying: "music audio player artwork controls progress lyrics words songs synchronized lrclib"
        case .stage: "stage echo musique spotify apple music lyrics lastfm scrobble desktop player glass bar fullscreen artwork webhooks"
        case .lockScreen: "lock screen loginwindow clock blur wallpaper sounds lyrics overlay"
        case .notifications: "alerts banners focus modes permissions"
        case .calendar: "events schedule access permissions"
        case .shelf: "tray files clipboard drag drop"
        case .timer: "timer countdown alarm duration sound"
        case .hud: "sound volume brightness display keyboard backlight hud"
        case .systemStatus: "cpu ram memory disk battery network temp overheat busy"
        case .downloads: "download progress ring speed"
        case .bluetooth: "bluetooth airpods battery connection"
        case .featurePage: "features extensions labels icons size customization"
        case .vela: "vela launcher search spotlight quicklinks snippets scripts clipboard calculator conversions files windows ai web"
        case .shortcuts: "keyboard hotkeys bindings shortcuts extensions features record"
        case .permissions: "privacy access accessibility screen recording microphone calendar reminders location extensions"
        case .extensions: "wings extensions addons marketplace github plugins store alliekit"
        case .about: "version support help credits license"
        }
    }

    var isPrimary: Bool { [.general, .appearance, .pages, .activities].contains(self) }
}

@Observable
final class SettingsNavigation {
    private struct Location: Equatable {
        var pane: SettingsPane
        var extensionID: String?
        var extensionPageID: String?
        var extensionPageTitle: String?
        var velaPageID: String?
        var velaPageTitle: String?
    }

    private var location = Location(pane: .general)
    private var backStack: [Location] = []
    private var forwardStack: [Location] = []

    var pane: SettingsPane { location.pane }
    var extensionID: String? { location.extensionID }
    /// Current sub-page within an extension's settings, if any.
    var extensionPageID: String? { location.extensionPageID }
    var extensionPageTitle: String? { location.extensionPageTitle }
    /// Current sub-page within Vela's settings, if any.
    var velaPageID: String? { location.velaPageID }
    var velaPageTitle: String? { location.velaPageTitle }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func select(_ pane: SettingsPane) {
        navigate(to: Location(pane: pane))
    }

    func openExtension(_ id: String) {
        navigate(to: Location(pane: .extensions, extensionID: id))
    }

    /// Push an extension sub-page onto the back stack.
    func pushExtensionPage(pageID: String, title: String) {
        guard location.pane == .extensions, let extID = location.extensionID else { return }
        navigate(to: Location(pane: .extensions, extensionID: extID,
                              extensionPageID: pageID, extensionPageTitle: title))
    }

    /// Pop the current extension sub-page (back to the extension's root settings).
    func popExtensionPage() {
        guard location.extensionPageID != nil else { return }
        goBack()
    }

    /// Open a Vela settings sub-page (and select Vela as the pane).
    func openVelaPage(pageID: String, title: String?) {
        navigate(to: Location(pane: .vela, velaPageID: pageID, velaPageTitle: title))
    }

    /// Pop the current Vela settings sub-page (back to Vela's root settings).
    func popVelaPage() {
        guard location.velaPageID != nil else { return }
        goBack()
    }

    private func navigate(to next: Location) {
        guard next != location else { return }
        backStack.append(location)
        location = next
        forwardStack.removeAll()
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(location)
        location = previous
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(location)
        location = next
    }
}

/// A standalone Settings window: sidebar of panes, each a grouped form, like System Settings.
/// Allie normally has no Dock icon; it takes one while this window is open so it can be found.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let settings: AppSettings
    private let shelf: ShelfStore
    private let calendar: CalendarMonitor
    let navigation = SettingsNavigation()
    fileprivate var window: NSWindow?
    private var normalWindowWidth: CGFloat?
    private var lastWasVela = false
    /// Set by AppDelegate: replays the first-run tour from About.
    var onShowOnboarding: (() -> Void)?

    init(settings: AppSettings, shelf: ShelfStore, calendar: CalendarMonitor) {
        self.settings = settings
        self.shelf = shelf
        self.calendar = calendar
    }

    func showExtensionShortcuts(_ dropletID: String) {
        if window == nil {
            show(.extensions)
        } else {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
        }
        if navigation.extensionID != dropletID {
            navigation.openExtension(dropletID)
        }
        ExtensionShortcutPrompt.shared.present(for: dropletID)
    }

    func show(_ pane: SettingsPane? = nil) {
        if let pane { navigation.select(pane) }
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(settings: settings, navigation: navigation, shelf: shelf,
                                                                  calendar: calendar, onShowOnboarding: onShowOnboarding))
            host.safeAreaRegions = []
            let window = NSWindow(contentViewController: host)
            window.title = navigation.pane.title
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.appearance = NSAppearance(named: .darkAqua)
            window.setContentSize(SettingsDesign.defaultWindowSize)
            window.contentMinSize = SettingsDesign.minimumWindowSize
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("AllieSettings")
            self.window = window
            // Like System Settings, the window is titled after the pane on show.
            // When entering Vela, smoothly extend the right edge so Vela's inner
            // category list and settings content both have room; reverse on exit.
            lastWasVela = (navigation.pane == .vela)
            if lastWasVela {
                normalWindowWidth = window.frame.width
                applyVelaWindowWidth(isVela: true, animated: false)
            }
            trackChanges { [weak self] in
                guard let self, let window = self.window else { return }
                let pane = self.navigation.pane
                window.title = pane.title
                let isVela = (pane == .vela)
                if isVela != self.lastWasVela {
                    self.lastWasVela = isVela
                    self.applyVelaWindowWidth(isVela: isVela, animated: true)
                }
            }
        }
        settings.refreshLaunchAtLogin()
        calendar.refreshAccess()
        NotificationWatcher.shared.refreshTrust()
        FocusMonitor.shared.update()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func applyVelaWindowWidth(isVela: Bool, animated: Bool) {
        guard let window else { return }
        let frame = window.frame
        let available = (window.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let targetWidth: CGFloat
        if isVela {
            if normalWindowWidth == nil {
                normalWindowWidth = frame.width
            }
            let maxAllowed = max(frame.width, available.maxX - frame.origin.x - 16)
            targetWidth = min(SettingsDesign.velaWindowWidth, maxAllowed)
        } else {
            let restored = normalWindowWidth ?? SettingsDesign.defaultWindowSize.width
            normalWindowWidth = nil
            targetWidth = max(SettingsDesign.minimumWindowSize.width, min(restored, available.width - 32))
        }
        guard abs(targetWidth - frame.width) > 1 else { return }
        // Keep origin (left edge + bottom edge) fixed so only the right side extends/retracts.
        let targetFrame = NSRect(x: frame.origin.x, y: frame.origin.y, width: targetWidth, height: frame.height)
        window.contentMinSize = isVela
            ? NSSize(width: min(SettingsDesign.velaMinimumWindowWidth, targetWidth), height: SettingsDesign.minimumWindowSize.height)
            : SettingsDesign.minimumWindowSize
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animated && !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.26
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                context.allowsImplicitAnimation = true
                window.animator().setFrame(targetFrame, display: true)
            }
        } else {
            window.setFrame(targetFrame, display: true)
        }
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

// MARK: Views

struct SettingsView: View {
    @Bindable var settings: AppSettings
    let navigation: SettingsNavigation
    let shelf: ShelfStore
    let calendar: CalendarMonitor
    let onShowOnboarding: (() -> Void)?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searchText = ""
    @State private var sidebarVisible = true
    @State private var extensions = ExtensionManager.shared
    @State private var shortcutPrompt = ExtensionShortcutPrompt.shared
    @State private var extensionRefreshID = 0

    private let appPanes: [SettingsPane] = [.general, .appearance, .pages, .featurePage, .extensions]
    private let featurePanes: [SettingsPane] = [.vela, .activities, .nowPlaying, .stage, .lockScreen, .shelf, .timer, .hud, .systemStatus, .downloads, .bluetooth, .calendar, .notifications]
    private let utilityPanes: [SettingsPane] = [.shortcuts, .permissions, .about]

    private var presentation: SettingsPresentation { settings.settingsPresentation }
    private var query: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matchingPanes: [SettingsPane] {
        let panes = appPanes + featurePanes + utilityPanes
        guard !query.isEmpty else { return panes }
        return panes.filter { "\($0.title) \($0.subtitle) \($0.searchTerms)".localizedCaseInsensitiveContains(query) }
    }
    private var solid: Bool { settings.solidSettingsBackground || reduceTransparency }

    var body: some View {
        HStack(spacing: 0) {
            if sidebarVisible {
                sidebar
                    .frame(width: SettingsDesign.sidebarWidth)
                    .background {
                        SettingsMaterialBackground(sidebar: true, presentation: presentation, solid: solid)
                    }
                Rectangle().fill(Color.primary.opacity(0.10)).frame(width: 1)
            }
            VStack(spacing: 0) {
                toolbar
                if navigation.pane == .about {
                    AboutPane(navigation: navigation, onShowOnboarding: onShowOnboarding)
                } else {
                    paneContent
                }
            }
            .frame(minWidth: SettingsDesign.minimumContentWidth, maxWidth: .infinity, maxHeight: .infinity)
            .background {
                SettingsMaterialBackground(sidebar: false, presentation: presentation, solid: solid)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(presentation.accent)
        .environment(\.colorScheme, .dark)
        .environment(settings)
        .environment(navigation)
        .sheet(isPresented: Binding(get: { shortcutPrompt.extensionID != nil },
                                    set: { if !$0 { shortcutPrompt.dismiss() } }),
               onDismiss: { extensionRefreshID &+= 1 }) {
            if let extensionID = shortcutPrompt.extensionID {
                ExtensionShortcutRecorderSheet(extensionID: extensionID, manager: extensions,
                                               onClose: { shortcutPrompt.dismiss() })
                    .environment(settings)
                    .environment(\.colorScheme, .dark)
            }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            // Leave room for the native window controls.
            HStack {
                Spacer().frame(width: SettingsDesign.trafficLightSpace)
                Spacer(minLength: 0)
                sidebarToggle
            }
            .padding(.trailing, SettingsDesign.sidebarInset)
            .frame(height: SettingsDesign.toolbarHeight)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search settings", text: $searchText)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Search settings")
                if !searchText.isEmpty {
                    Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: SettingsDesign.searchHeight)
            .background(Color.primary.opacity(0.065), in: Capsule())
            .padding(.horizontal, SettingsDesign.sidebarInset)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if query.isEmpty {
                        ForEach(appPanes) { sidebarRow($0) }
                        Color.clear.frame(height: 8)
                        ForEach(featurePanes) { sidebarRow($0) }
                        if !extensions.installedExtensions.isEmpty {
                            sidebarHeading("Installed extensions")
                            ForEach(extensions.installedExtensions) { item in
                                Button { navigation.openExtension(item.id) } label: {
                                    HStack(spacing: 8) {
                                        ExtensionSettingsIcon(item: item.manifest, manager: extensions, size: 22)
                                        Text(item.manifest.name).lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .font(.system(size: 14))
                                    .padding(.horizontal, 8)
                                    .frame(height: 32)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(navigation.extensionID == item.id ? Color.white.opacity(0.13) : .clear,
                                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .modifier(SettingsHoverFeedback())
                                    .foregroundStyle(SettingsDesign.primaryText)
                                }.buttonStyle(.plain)
                            }
                        }
                        Color.clear.frame(height: 8)
                        ForEach(utilityPanes) { sidebarRow($0) }
                    } else if matchingPanes.isEmpty {
                        ContentUnavailableView.search(text: query)
                    } else {
                        ForEach(matchingPanes) { sidebarRow($0) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var sidebarToggle: some View {
        Button {
            withAnimation(presentation.animation(reduceMotion: reduceMotion)) { sidebarVisible.toggle() }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 28)
        }
        .buttonStyle(.plain)
        .background(Color.primary.opacity(0.065), in: Circle())
        .help(sidebarVisible ? "Hide sidebar" : "Show sidebar")
        .accessibilityLabel(sidebarVisible ? "Hide sidebar" : "Show sidebar")
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            if !sidebarVisible { sidebarToggle }
            HStack(spacing: 0) {
                Button(action: navigation.goBack) {
                    Image(systemName: "chevron.left").frame(width: 30, height: 26)
                }
                .disabled(!navigation.canGoBack)
                .accessibilityLabel("Back")
                Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 15)
                Button(action: navigation.goForward) {
                    Image(systemName: "chevron.right").frame(width: 30, height: 26)
                }
                .disabled(!navigation.canGoForward)
                .accessibilityLabel("Forward")
            }
            .buttonStyle(.plain)
            .background {
                SettingsControlMaterial(presentation: presentation, solid: solid)
            }
            Spacer()
            if navigation.pane == .extensions,
               let extID = navigation.extensionID,
               let pageID = navigation.extensionPageID,
               let provider = extensions.loadedExtensions[extID]?.droplet as? any SettingsPagesProviding,
               let controls = provider.makeSettingsPageToolbar(id: pageID, context: SettingsPaneContext(presentation: .embedded)) {
                controls
            }
        }
        .padding(.horizontal, SettingsDesign.pageInset)
        .frame(height: SettingsDesign.toolbarHeight)
    }

    private var paneContent: some View {
        Group {
            switch navigation.pane {
            case .general: GeneralPane(settings: settings)
            case .appearance: AppearancePane(settings: settings)
            case .pages: PagesPane(settings: settings, calendar: calendar)
            case .activities: ActivitiesPane(settings: settings)
            case .nowPlaying: NowPlayingPane(settings: settings)
            case .stage: StagePane(settings: settings)
            case .lockScreen: LockScreenPane(settings: settings)
            case .notifications: NotificationsPane(settings: settings, watcher: .shared)
            case .calendar: CalendarPane(settings: settings, calendar: calendar)
            case .shelf: ShelfPane(settings: settings, shelf: shelf)
            case .timer: TimerPane(settings: settings)
            case .hud: HUDPane(settings: settings)
            case .systemStatus: SystemStatusPane(settings: settings)
            case .downloads: DownloadsPane(settings: settings)
            case .bluetooth: BluetoothPane(settings: settings)
            case .featurePage: FeaturePagePane(settings: settings)
            case .vela: VelaSettingsPane()
            case .shortcuts: ShortcutsPane()
            case .permissions: PermissionsPane()
            case .extensions: ExtensionsPane(navigation: navigation)
            case .about: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(navigation.pane == .extensions
            ? "\(navigation.extensionID ?? "extensions-list")-\(navigation.extensionPageID ?? "root")-\(extensionRefreshID)"
            : navigation.pane.rawValue)
        .transition(.opacity)
        .animation(presentation.animation(reduceMotion: reduceMotion), value: navigation.pane)
    }

    private func sidebarHeading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(SettingsDesign.secondaryText)
            .padding(.leading, 8)
            .padding(.top, 14)
            .padding(.bottom, 4)
    }

    private func sidebarRow(_ pane: SettingsPane) -> some View {
        SettingsNavigationRow(pane: pane, isSelected: navigation.pane == pane && navigation.extensionID == nil) {
            navigation.select(pane)
            if !query.isEmpty { searchText = "" }
        }
    }
}

/// Use the system glass renderer on Tahoe and the standard visual effect material on earlier macOS.
private struct SettingsWindowMaterial: NSViewRepresentable {
    var sidebar: Bool
    var presentation: SettingsPresentation

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 0
            glass.style = .regular
            glass.contentView = NSView()
            configure(glass)
            return glass
        }
        let view = NSVisualEffectView()
        view.material = sidebar ? .sidebar : .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView {
            configure(glass)
        }
    }

    @available(macOS 26.0, *)
    private func configure(_ glass: NSGlassEffectView) {
        let strength = min(max(presentation.tintStrength, 0), 1)
        // Warm glass picks up the desktop behind the window. Purple remains the
        // interaction accent, so the material stays consistent on every pane.
        let amber = NSColor(calibratedRed: 0.66, green: 0.43, blue: 0.23, alpha: 1)
        glass.tintColor = amber.withAlphaComponent(strength * (sidebar ? 0.8 : 0.5))
    }
}

private struct SettingsMaterialBackground: View {
    var sidebar: Bool
    var presentation: SettingsPresentation
    var solid: Bool

    var body: some View {
        let base = sidebar ? SettingsDesign.sidebar : SettingsDesign.window
        let intensity = min(max(presentation.glassIntensity, 0), 1)
        ZStack {
            if !solid && intensity > 0 {
                SettingsWindowMaterial(sidebar: sidebar, presentation: presentation)
                    .opacity(intensity)
            }
            base.opacity(solid ? 1 : 1 - intensity * (sidebar ? 0.57 : 0.34))
        }
        .allowsHitTesting(false)
    }
}

/// Native glass is reserved for the floating navigation control.
private struct SettingsControlMaterial: View {
    var presentation: SettingsPresentation
    var solid: Bool
    var body: some View {
        let shape = Capsule()
        if !solid, #available(macOS 26.0, *) {
            shape.fill(.clear)
                .glassEffect(.regular.tint(presentation.accent.opacity(min(max(presentation.tintStrength, 0), 1))), in: shape)
                .opacity(min(max(presentation.glassIntensity, 0), 1))
                .background(Color.primary.opacity(0.055), in: shape)
        } else {
            shape.fill(Color.primary.opacity(0.065))
        }
    }
}

/// Shared sizing, type, and color tokens for the Settings window.
private enum SettingsDesign {
    static var defaultWindowSize: NSSize {
        let available = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1200, height: 900)
        return NSSize(width: min(760, available.width - 32), height: min(680, available.height - 24))
    }
    static let minimumWindowSize = NSSize(width: 700, height: 510)
    static let velaWindowWidth: CGFloat = 1120
    static let velaMinimumWindowWidth: CGFloat = 960
    static let sidebarWidth: CGFloat = 190
    static let minimumContentWidth: CGFloat = 480
    static let contentWidth: CGFloat = 610
    static let pageInset: CGFloat = 20
    static let toolbarHeight: CGFloat = 38
    static let trafficLightSpace: CGFloat = 76
    static let sidebarInset: CGFloat = 12
    static let navigationIconSize: CGFloat = 22
    static let rowCornerRadius: CGFloat = 8
    static let searchHeight: CGFloat = 30
    static let spaceSmall: CGFloat = 8
    static let spaceMedium: CGFloat = 12
    static let spaceLarge: CGFloat = 24
    static let pageIconSize: CGFloat = 64
    static let iconCornerRadius: CGFloat = 14
    static let tileCornerRadius: CGFloat = 12

    static let pageTitle = Font.system(size: 22, weight: .semibold)
    static let pageSubtitle = Font.system(size: 13)
    static let window = Color(red: 0.075, green: 0.060, blue: 0.047)
    static let sidebar = Color(red: 0.23, green: 0.17, blue: 0.115)
    static let surface = Color.white.opacity(0.045)
    static let primaryText = Color(red: 0.96, green: 0.93, blue: 0.88)
    static let secondaryText = Color(red: 0.73, green: 0.68, blue: 0.62)
    static let border = Color.primary.opacity(0.12)
    static let hover = Color(hex: "#9864EB") ?? .purple


}

private struct SettingsHoverFeedback: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSettings.self) private var settings
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .background(SettingsDesign.hover.opacity(hovered ? 0.13 : 0),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { hovered = $0 }
            .animation(settings.settingsPresentation.animation(reduceMotion: reduceMotion), value: hovered)
    }
}

private struct SettingsNavigationRow: View {
    let pane: SettingsPane
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: SettingsDesign.spaceSmall) {
                SettingsIcon(pane: pane, side: SettingsDesign.navigationIconSize)
                Text(pane.title)
                    .font(.system(size: 14, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(SettingsDesign.primaryText)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 32)
            .padding(.horizontal, 8)
            .background {
                RoundedRectangle(cornerRadius: SettingsDesign.rowCornerRadius, style: .continuous)
                    .fill(isSelected ? Color.white.opacity(0.13) : SettingsDesign.hover.opacity(isHovered ? 0.20 : 0))
            }
            .foregroundStyle(SettingsDesign.primaryText)
            .contentShape(RoundedRectangle(cornerRadius: SettingsDesign.rowCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(settings.settingsPresentation.animation(reduceMotion: reduceMotion), value: isSelected)
        .animation(settings.settingsPresentation.animation(reduceMotion: reduceMotion), value: isHovered)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A scrolling page of native controls, grouped into the same cards across panes.
struct SettingsPage<Content: View>: View {
    @Environment(SettingsNavigation.self) private var navigation
    @Environment(AppSettings.self) private var settings
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: settings.settingsPresentation.density.sectionSpacing) {
                if navigation.pane != .general { SettingsPageHeader(navigation: navigation) }
                content
            }
            .frame(maxWidth: SettingsDesign.contentWidth, alignment: .leading)
            .padding(.horizontal, SettingsDesign.pageInset)
            .padding(.top, 12)
            .padding(.bottom, SettingsDesign.spaceLarge)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.top)
        .toggleStyle(SettingsToggleStyle())
        .buttonStyle(.bordered)
    }
}

private struct SettingsPageHeader: View {
    let navigation: SettingsNavigation
    @State private var manager = ExtensionManager.shared

    private var item: StoreExtensionItem? {
        guard let id = navigation.extensionID else { return nil }
        return manager.catalog.first { $0.id == id } ?? manager.loadedExtensions[id]?.manifest
    }

    var body: some View {
        HStack(alignment: .center, spacing: 13) {
            if let item {
                ExtensionSettingsIcon(item: item, manager: manager, size: 36)
            } else {
                SettingsIcon(pane: navigation.pane, side: 36)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item?.name ?? navigation.pane.title)
                    .font(SettingsDesign.pageTitle)
                    .foregroundStyle(SettingsDesign.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text(item?.allieSummary ?? navigation.pane.subtitle)
                    .font(SettingsDesign.pageSubtitle)
                    .foregroundStyle(SettingsDesign.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
        .padding(.bottom, 2)
    }
}

private struct SettingsToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 12) {
            configuration.label
            Spacer(minLength: 12)
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}

/// Keeps headings and explanatory text outside the card; controls retain their native styles.
struct SettingsSection<Content: View, Header: View, Footer: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let header: Header
    @ViewBuilder let footer: Footer
    @Environment(AppSettings.self) private var settings

    init(content: Content, header: Header, footer: Footer) {
        self.content = content
        self.header = header
        self.footer = footer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if Header.self != EmptyView.self {
                header
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SettingsDesign.primaryText)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                rows
            }
            .background(SettingsDesign.surface, in: RoundedRectangle(cornerRadius: SettingsDesign.tileCornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: SettingsDesign.tileCornerRadius, style: .continuous)
                .strokeBorder(SettingsDesign.border.opacity(0.65), lineWidth: 0.5).allowsHitTesting(false))
            if Footer.self != EmptyView.self {
                footer
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var rows: some View {
        if #available(macOS 15.2, *) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    styledRow(row, divider: row.id != rows.last?.id)
                }
            }
        } else {
            ForEach(subviews: content) { row in styledRow(row, divider: true) }
        }
    }

    private func styledRow(_ row: Subview, divider: Bool) -> some View {
        row
            .font(.system(size: 14))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, settings.settingsPresentation.density.rowPadding)
            .overlay(alignment: .bottom) {
                if divider {
                    Rectangle().fill(Color.primary.opacity(0.10))
                        .frame(height: 0.5)
                        .padding(.horizontal, 16)
                }
            }
    }
}

extension SettingsSection where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.init(content: content(), header: EmptyView(), footer: EmptyView())
    }
}

extension SettingsSection where Header == Text, Footer == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content(), header: Text(title), footer: EmptyView())
    }
}

extension SettingsSection where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content(), header: header(), footer: EmptyView())
    }
}

extension SettingsSection where Header == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content(), header: EmptyView(), footer: footer())
    }
}

extension SettingsSection {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.init(content: content(), header: header(), footer: footer())
    }
}

/// BentoKit artwork for each settings destination, rendered into the app bundle's Resources.
private struct SettingsIcon: View {
    let pane: SettingsPane
    var side: CGFloat = 20

    var body: some View {
        Group {
            if let image = Self.icons[pane] {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image(systemName: pane.symbol)
                    .font(.system(size: side * 0.52, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(pane.iconColor.gradient, in: RoundedRectangle(cornerRadius: side * 0.24, style: .continuous))
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    private static let icons: [SettingsPane: NSImage] = {
        let mapping: [SettingsPane: (String, String, String)] = [
            .general: ("General", "webp", "SettingsIcons"),
            .appearance: ("Appearance", "webp", "SettingsIcons"),
            .pages: ("FeaturesPage", "webp", "SettingsIcons"),
            
            .activities: ("LiveActivity", "webp", "SettingsIcons"),
            .nowPlaying: ("Playing", "webp", "SettingsIcons"),
            .stage: ("Stage", "webp", "SettingsIcons"),
            .lockScreen: ("Lockscreen", "webp", "SettingsIcons"),
            .calendar: ("Calendar", "webp", "SettingsIcons"),
            .shelf: ("Shelf", "webp", "SettingsIcons"),
            .timer: ("Timer-Settings", "webp", "SettingsIcons"),
            .hud: ("Hud", "webp", "SettingsIcons"),
            .systemStatus: ("SystemsStats", "webp", "SettingsIcons"),
            .downloads: ("Downloads", "webp", "SettingsIcons"),
            .bluetooth: ("Bluetooth", "webp", "SettingsIcons"),
            .featurePage: ("FeaturesPage", "webp", "SettingsIcons"),
            .vela: ("Vela", "webp", "SettingsIcons"),
            .shortcuts: ("Shortcuts", "webp", "SettingsIcons"),
            .permissions: ("Permissiones", "webp", "SettingsIcons"),
            .extensions: ("Wings", "webp", "SettingsIcons"),
            .notifications: ("Notifications", "webp", "SettingsIcons"),
            .about: ("About", "webp", "SettingsIcons"),
        ]
        return Dictionary(uniqueKeysWithValues: SettingsPane.allCases.compactMap { pane in
            guard let (name, ext, dir) = mapping[pane],
                  let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: dir),
                  let image = NSImage(contentsOf: url) else { return nil }
            return (pane, image)
        })
    }()
}

private extension SettingsPane {
    var iconColor: Color {
        switch self {
        case .general, .pages: Color(red: 0.33, green: 0.38, blue: 0.49)
        case .appearance: .pink
        case .extensions, .activities: .purple
        case .nowPlaying, .timer: .orange
        case .stage: .pink
        case .lockScreen: .indigo
        case .notifications: .red
        case .calendar: .red
        case .shelf: .orange
        case .hud: .yellow
        case .systemStatus, .permissions: .green
        case .downloads, .bluetooth, .shortcuts: .blue
        case .featurePage: .indigo
        case .vela: .teal
        case .about: .teal
        }
    }
}

private struct GeneralPane: View {
    @Bindable var settings: AppSettings
    @State private var updater = AppUpdater.shared

    var body: some View {
        SettingsPage {
            SettingsSection {
                Toggle("Open at login", isOn: Binding(get: { settings.launchAtLogin },
                                                      set: { settings.setLaunchAtLogin($0) }))
                Toggle("Show in menu bar", isOn: $settings.showMenuBarIcon)
            } header: {
                Text("Startup & visibility")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if settings.launchAtLoginNeedsApproval {
                        HStack(spacing: 4) {
                            Text("Allie needs your approval to open at login.")
                            Button("Open Login Items…") { SMAppServiceSettings.open() }
                                .buttonStyle(.link)
                        }
                    } else if let error = settings.launchAtLoginError {
                        Text(error)
                    }
                    if !settings.showMenuBarIcon {
                        Text("To come back to Settings, open Allie again from your Applications folder.")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }

            SettingsSection {
                Toggle("Open when the pointer rests on the notch", isOn: $settings.openOnHover)
                LabeledContent("Delay") {
                    Picker("Delay", selection: $settings.hoverDelay) {
                        ForEach(HoverDelay.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .disabled(!settings.openOnHover)
                }
                Toggle("Haptic feedback when opening", isOn: $settings.haptics)
            } header: {
                Text("Opening")
            } footer: {
                Text(settings.openOnHover
                     ? "Haptic feedback is felt on Force Touch trackpads."
                     : "Click the notch to open it. Haptic feedback is felt on Force Touch trackpads.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            SettingsSection {
                Toggle("Show snow particles", isOn: $settings.showSnowParticles)
            } header: {
                Text("Effects")
            } footer: {
                Text("Gentle CoreAnimation snow overlay across your screen. Automatically paused when Reduce Motion is enabled.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            SettingsSection {
                Toggle("Automatically check for updates", isOn: $settings.autoCheckForUpdates)
                HStack(spacing: 10) {
                    Text(updater.statusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                    if let update = updater.availableUpdate {
                        Button(update.downloadURL != nil ? "Install v\(update.version)" : "Open Release") {
                            Task { await updater.downloadAndInstall(update) }
                        }
                        .disabled(updater.isBusy)
                    } else {
                        Button("Check for Updates…") {
                            Task { await updater.checkForUpdates(silent: false) }
                        }
                        .disabled(updater.isBusy)
                    }
                }
            } header: {
                Text("Updates")
            } footer: {
                HStack(spacing: 4) {
                    Text("Updates are checked directly from")
                    Button("GitHub Releases") { updater.openReleasesPage() }
                        .buttonStyle(.link)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct DynamicGlassSettingsSection: View {
    @Bindable var settings: AppSettings
    @State private var env = GlassEnvironmentObserver.shared
    @AppStorage("settingsPreviewWallpaper") private var wallpaper = SettingsWallpaper.portal

    private var config: Binding<DynamicGlassConfiguration> {
        $settings.glassAppearance.dynamicGlass
    }

    var body: some View {
        SettingsSection {
            livePreview

            Picker("Preview wallpaper", selection: $wallpaper) {
                ForEach(SettingsWallpaper.allCases) { wallpaper in
                    Text(wallpaper.title).tag(wallpaper)
                }
            }
            .pickerStyle(.menu)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Style")
                    Spacer()
                    Picker("Style", selection: config.materialStyle) {
                        ForEach(GlassMaterialStyle.allCases) { style in
                            Text(style.title)
                                .tag(style)
                                .selectionDisabled(!style.isSupportedOnCurrentOS)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 290)
                }
                if let reason = env.forcedBlackReason {
                    Text(reason)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if env.effectiveStyle(for: settings.glassAppearance.dynamicGlass.materialStyle) == .dynamicGlass {
                percentSlider("Glass level", value: config.glassStrength, range: 0.20...0.95)
            }

            if env.effectiveStyle(for: settings.glassAppearance.dynamicGlass.materialStyle) != .black {
                percentSlider("Glass clarity", value: config.glassClarity, range: 0.0...1.0)

                Picker("Tint", selection: config.tintMode) {
                    ForEach(GlassTintMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                if settings.glassAppearance.dynamicGlass.tintMode == .tinted {
                    percentSlider("Tint strength", value: config.tintIntensity)
                }

                ColorPicker("Highlight color", selection: Binding(
                    get: { settings.glassAppearance.dynamicGlass.accentColor },
                    set: { newColor in
                        if let hex = newColor.toHex() {
                            settings.glassAppearance.dynamicGlass.accentColorHex = hex
                        }
                    }
                ))

                Toggle(isOn: config.experimentalRefraction) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Clear Apple glass style")
                        Text("Uses Apple’s clear style; turn off for regular glass (macOS 26+).")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Reset to Default") {
                    settings.glassAppearance.dynamicGlass = DynamicGlassConfiguration()
                    settings.glassAppearance.preset = .default
                }
            }
        } header: {
            Text("Dynamic Glass")
        }
    }

    private var livePreview: some View {
        ZStack {
            SettingsPreviewBackground()

            VStack(spacing: 12) {
                let islandShape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(settings.glassAppearance.dynamicGlass.accentColor.gradient)
                        .frame(width: 34, height: 34)
                        .overlay(Image(systemName: "music.note").foregroundStyle(.white))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Last Christmas")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("Wham!")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.68))
                    }
                    Spacer()
                    Image(systemName: "waveform")
                        .foregroundStyle(settings.glassAppearance.dynamicGlass.accentColor)
                }
                .padding(.horizontal, 14)
                .frame(width: 280, height: 64)
                .background(DynamicGlassBackground(shape: islandShape, config: settings.glassAppearance.dynamicGlass))
                .clipShape(islandShape)

                FloatingDock(pages: [.features, .shelf, .player], selected: .features) { _ in }
                    .scaleEffect(0.82)
            }
            .padding(.vertical, 16)
        }
        .frame(height: 162)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func percentSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double> = 0...1) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range, step: 0.01)
                    .frame(maxWidth: 200)
                Text("\(Int(value.wrappedValue * 100))%")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }
}

private struct SettingsPresentationSection: View {
    @Bindable var settings: AppSettings
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SettingsSection("Settings appearance") {
            Picker("Density", selection: $settings.settingsPresentation.density) {
                ForEach(SettingsDensity.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            ColorPicker("Accent color", selection: Binding(
                get: { settings.settingsPresentation.accent },
                set: { color in
                    if let hex = color.toHex() { settings.settingsPresentation.accentHex = hex }
                }
            ))

            Toggle("Solid settings background", isOn: $settings.solidSettingsBackground)

            VStack(alignment: .leading, spacing: 12) {
                percentSlider("Tint strength", value: $settings.settingsPresentation.tintStrength)
                percentSlider("Glass intensity", value: $settings.settingsPresentation.glassIntensity)
            }
            .disabled(settings.solidSettingsBackground || reduceTransparency)

            if reduceTransparency {
                Text("Reduce Transparency is enabled in macOS Accessibility.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            DisclosureGroup("Motion") {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Transition style", selection: $settings.settingsPresentation.motionStyle) {
                        ForEach(SettingsMotionStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    LabeledContent("Animation speed") {
                        HStack {
                            Slider(value: $settings.settingsPresentation.motionSpeed, in: 0.5...1.5, step: 0.1)
                                .accessibilityLabel("Animation speed")
                            Text(settings.settingsPresentation.motionSpeed, format: .number.precision(.fractionLength(1)))
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: 220)
                    }
                }
                .padding(.top, 10)
                .disabled(reduceMotion)
                if reduceMotion {
                    Text("Reduce Motion is enabled in macOS Accessibility.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()
                Button("Reset settings appearance") {
                    settings.settingsPresentation = .init()
                    settings.solidSettingsBackground = false
                }
            }
        }
    }

    private func percentSlider(_ title: String, value: Binding<Double>) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: 0...1, step: 0.01)
                    .accessibilityLabel(title)
                Text("\(Int(value.wrappedValue * 100))%")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
            .frame(maxWidth: 220)
        }
    }
}

private struct AppearancePane: View {
    @Bindable var settings: AppSettings

    var body: some View {
        SettingsPage {
            SettingsPresentationSection(settings: settings)
            DynamicGlassSettingsSection(settings: settings)

            SettingsSection {
                ForEach(ConnectedDisplays.shared.all) { display in
                    DisplayRow(display: display, settings: settings)
                }
            } header: {
                Text("Displays")
            } footer: {
                Text("The notch hangs from the top of the screen; the island floats just below it, rounded all round, like iPhone's Dynamic Island. Displays with a camera notch always use the notch. Each display's notch opens on its own.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            SettingsSection {
                Picker("Width", selection: $settings.notchWidth) {
                    ForEach(NotchWidth.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Height", selection: $settings.notchHeightMode) {
                    Text("Automatic").tag(NotchHeightMode.automatic)
                    Text("Custom").tag(NotchHeightMode.custom)
                }
                if settings.notchHeightMode == .custom {
                    LabeledContent("Custom height") {
                        HStack {
                            Slider(value: $settings.customNotchHeight, in: 22...40, step: 1)
                                .frame(maxWidth: 220)
                            Text("\(Int(settings.customNotchHeight)) pt")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            } header: {
                Text("Size When Closed")
            } footer: {
                Text("A camera notch sets its own width. Taller than the menu bar, the closed notch covers the top edge of windows beneath it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            SettingsSection {
                Toggle("Hide when there's nothing to show", isOn: $settings.hideWhenIdle)
                Toggle("Hide when an app is full screen", isOn: $settings.hideInFullscreen)
            } header: {
                Text("Visibility")
            } footer: {
                Text("Lock Screen controls have moved to Settings → Lock Screen.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The pages, in the order they're swiped through: drag to reorder, switch off the ones you don't want.
private struct PagesPane: View {
    @Bindable var settings: AppSettings
    let calendar: CalendarMonitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dockPreviewSelection: NotchSection = .player

    private var dockPages: [NotchSection] { NotchSection.dockPages(calendarAccess: calendar.hasAccess) }
    private var addableDockPages: [NotchSection] {
        NotchSection.available(calendarAccess: calendar.hasAccess).filter { !settings.dockPageOrder.contains($0) }
    }

    var body: some View {
        SettingsPage {
            SettingsSection {
                ZStack {
                    SettingsPreviewBackground()
                    FloatingDock(pages: dockPages, selected: dockPreviewSelection) { page in
                        withAnimation(settings.settingsPresentation.animation(reduceMotion: reduceMotion)) { dockPreviewSelection = page }
                    }
                    .scaleEffect(CGFloat(settings.dockScale) * 0.65, anchor: .center)
                    .offset(x: CGFloat(settings.dockOffsetX) * 0.35,
                            y: CGFloat(settings.dockOffsetY) * 0.28)
                }
                .frame(height: 108)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel("Floating Dock preview")
                .onChange(of: dockPages) { _, pages in
                    if !pages.contains(dockPreviewSelection) { dockPreviewSelection = pages.first ?? .features }
                }

                dockSlider("Size", value: $settings.dockScale, range: Metrics.dockScaleRange, step: 0.01) {
                    "\(Int($0 * 100))%"
                }
                dockSlider("Horizontal position", value: $settings.dockOffsetX,
                           range: Metrics.dockOffsetXRange, step: 1) { "\(Int($0)) pt" }
                dockSlider("Vertical position", value: $settings.dockOffsetY,
                           range: Metrics.dockOffsetYRange, step: 1) { "\(Int($0)) pt" }

                Toggle(isOn: $settings.glassAppearance.pillDock.followGlobalStyle) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Follow the style")
                        Text("Automatically match the Pill Dock appearance to your selected Dynamic Glass style.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(settings.dockPageOrder) { page in
                    HStack {
                        Label(page.title, systemImage: page.dockSymbol)
                        Spacer()
                        Button(role: .destructive) {
                            settings.dockPageOrder.removeAll { $0 == page }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(page.title) from the dock")
                    }
                    .draggable(page.rawValue)
                    .dropDestination(for: String.self) { draggedPages, _ in
                        guard let rawValue = draggedPages.first,
                              let draggedPage = NotchSection(rawValue: rawValue) else { return false }
                        return moveDockPage(draggedPage, before: page)
                    }
                }

                Menu {
                    ForEach(addableDockPages) { page in
                        Button {
                            settings.dockPageOrder.append(page)
                        } label: {
                            Label(page.title, systemImage: page.dockSymbol)
                        }
                    }
                } label: {
                    Label("Add a page", systemImage: "plus")
                }
                .disabled(settings.dockPageOrder.count >= 3 || addableDockPages.isEmpty)
            } header: {
                HStack {
                    Text("Floating Dock")
                }
            } footer: {
                Text("Drag to reorder up to three dock pages. Features stays in the dock and opens the grid of every feature.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            SettingsSection {
                ForEach(settings.pageOrder) { page in
                    pageRow(page)
                        .draggable(page.rawValue)
                        .dropDestination(for: String.self) { values, _ in
                            guard let raw = values.first, let source = NotchSection(rawValue: raw),
                                  let from = settings.pageOrder.firstIndex(of: source),
                                  let to = settings.pageOrder.firstIndex(of: page), from != to else { return false }
                            settings.pageOrder.move(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
                            return true
                        }
                }
            } header: {
                Text("Pages")
            } footer: {
                Text("Drag pages to change their order. Swipe with two fingers on the open notch to move between them. With the Shelf on, you can also drag files to the notch.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if settings.weatherPage { WeatherLocationSection(settings: settings) }
        }
    }

    private func moveDockPage(_ draggedPage: NotchSection, before targetPage: NotchSection) -> Bool {
        guard let source = settings.dockPageOrder.firstIndex(of: draggedPage),
              let target = settings.dockPageOrder.firstIndex(of: targetPage), source != target else { return false }
        let destination = source < target ? target + 1 : target
        withAnimation(settings.settingsPresentation.animation(reduceMotion: reduceMotion)) {
            settings.dockPageOrder.move(fromOffsets: IndexSet(integer: source), toOffset: destination)
        }
        return true
    }

    private func dockSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double,
                            format: @escaping (Double) -> String) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value.wrappedValue))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(title)
                .accessibilityValue(format(value.wrappedValue))
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private func pageRow(_ page: NotchSection) -> some View {
        let label = Label { Text(page.title) } icon: { Image(systemName: page.symbol).foregroundStyle(.secondary).frame(width: 20) }
        switch page {
        case .player, .voiceMemos, .lyrics: LabeledContent { Text("Always on") } label: { label }
        case .clipboard, .scratchpad: LabeledContent { Text("Always on") } label: { label }
        case .calendar: CalendarAccessToggle(title: page.title, setting: \.calendarPage, settings: settings, calendar: calendar,
                                             symbol: page.symbol)
        case .reminders:
            Toggle(isOn: Binding(get: { settings.remindersPage && RemindersMonitor.shared.hasAccess }, set: { turnOn in
                guard turnOn else { return settings.remindersPage = false }
                if RemindersMonitor.shared.hasAccess {
                    settings.remindersPage = true
                } else {
                    RemindersMonitor.shared.requestAccess { granted in settings.remindersPage = granted }
                }
            })) { label }
        case .weather:
            Toggle(isOn: Binding(get: { settings.weatherPage }, set: { on in
                settings.weatherPage = on
                if on && settings.weatherCity == nil { WeatherMonitor.shared.requestLocation() }
            })) { label }
        case .timer: Toggle(isOn: $settings.timerPage) { label }
        case .system: Toggle(isOn: $settings.systemPage) { label }
        case .shelf: Toggle(isOn: $settings.shelfEnabled) { label }
        case .features: EmptyView()
        }
    }
}

private struct ActivitiesPane: View {
    @Bindable var settings: AppSettings

    var body: some View {
        SettingsPage {
            SettingsSection {
                Picker("Show alerts on", selection: $settings.alertDisplay) {
                    ForEach(AlertDisplay.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Alerts and notifications appear on one display: the one with the pointer, or always the main one.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            SettingsSection {
                Toggle("Minimal Live Activity bubbles", isOn: $settings.liveActivitySettings.showsMinimalBubbles)
                Toggle("Drag stretch & metaball merge", isOn: $settings.liveActivitySettings.swipeStretch)
                    .disabled(!settings.liveActivitySettings.showsMinimalBubbles)
                Toggle("Expand bubble on click", isOn: $settings.liveActivitySettings.clickExpands)
                    .disabled(!settings.liveActivitySettings.showsMinimalBubbles)
                Toggle("Expand bubble on hover", isOn: $settings.liveActivitySettings.hoverExpands)
                    .disabled(!settings.liveActivitySettings.showsMinimalBubbles)
            } header: {
                Text("Live Activity Bubbles")
            } footer: {
                Text("When multiple Live Activities run simultaneously, secondary activities appear as detached bubbles beside the notch. Drag a bubble toward the notch to merge it with the liquid metaball bridge.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if BatteryMonitor.hasBattery {
                SettingsSection {
                    Toggle("Show when charging starts", isOn: $settings.chargingActivity)
                    Toggle("Warn when the battery is low", isOn: $settings.lowBatteryActivity)
                } header: {
                    Text("Battery")
                } footer: {
                    Text("The notch shows your battery level for a few seconds when you plug in, and at 20% and 10% on battery.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            SettingsSection {
                Toggle("Show when headphones connect", isOn: $settings.deviceActivity)
            } header: {
                Text("Audio")
            } footer: {
                Text("When AirPods, other headphones or a speaker connect and start playing your sound, the notch shows them for a few seconds, with their battery level when they report one.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            AgentsSection(settings: settings)

            SettingsSection {
                Toggle("Show when the Mac asks for Touch ID", isOn: $settings.touchIDActivity)
            } header: {
                Text("Touch ID")
            } footer: {
                Text("When an app, a password or sudo asks for your fingerprint, the notch drops down with it, and shows a checkmark once your finger is accepted. On the lock screen, a fingerprint sits beside the padlock.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            SettingsSection {
                Toggle("Show when Caps Lock turns on or off", isOn: Binding(get: { settings.capsLockActivity }, set: { on in
                    settings.capsLockActivity = on
                    if on && !NotificationWatcher.shared.isTrusted { NotificationWatcher.shared.requestAccess() }
                }))
                Toggle("Show when a drive connects", isOn: $settings.driveActivity)
                Toggle("Show when a Focus turns on or off", isOn: Binding(get: { settings.focusActivity }, set: { on in
                    settings.focusActivity = on
                    if on && !FocusMonitor.shared.hasAccess { FocusMonitor.shared.openPrivacySettings() }
                }))
            } header: {
                Text("Keyboard, Drives and Focus")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if settings.focusActivity && !FocusMonitor.shared.hasAccess {
                        HStack(spacing: 4) {
                            Text("Seeing Focus needs Full Disk Access: drag Allie into the list, then reopen it.")
                            Button("Open Privacy Settings…") { FocusMonitor.shared.openPrivacySettings() }
                                .buttonStyle(.link)
                        }
                    }
                    if settings.capsLockActivity && !NotificationWatcher.shared.isTrusted {
                        Text("Seeing Caps Lock needs Accessibility access, in Privacy & Security.")
                    }
                    Text("A drive's banner has an Eject button, and tells you when it's safe to disconnect. Focus shows when it's turned on or off by hand.")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct NowPlayingPane: View {
    @Bindable var settings: AppSettings
    @AppStorage(LyricsPreferences.followPlaybackKey) private var followPlayback = true
    @AppStorage(LyricsPreferences.fontSizeKey) private var fontSize = 19.0

    var body: some View {
        SettingsPage {
            SettingsSection {
                Toggle("Show what's playing when closed", isOn: $settings.showMusicWhenClosed)
                Picker("Waveform color", selection: $settings.waveformColor) {
                    ForEach(WaveformColor.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Works with Music, Spotify, web browsers, and any app that appears in Now Playing in Control Center.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            SettingsSection("Lyrics display") {
                Toggle("Scroll with playback", isOn: $followPlayback)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Text size")
                        Spacer()
                        Text("\(Int(fontSize)) pt").foregroundStyle(.secondary).monospacedDigit()
                    }
                    Slider(value: $fontSize, in: 16...32, step: 1)
                        .accessibilityLabel("Lyrics text size")
                }
            }
        }
    }
}

private struct NotificationsPane: View {
    @Bindable var settings: AppSettings
    let watcher: NotificationWatcher

    var body: some View {
        SettingsPage {
            SettingsSection {
                Toggle("Show notifications in the notch", isOn: Binding(get: { settings.notifications }, set: { turnOn in
                    settings.notifications = turnOn
                    if turnOn && !watcher.isTrusted { watcher.requestAccess() }
                }))
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if settings.notifications && !watcher.isTrusted {
                        HStack(spacing: 4) {
                            Text("Allie needs Accessibility access to see notifications.")
                            Button("Open Privacy Settings…") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.link)
                        }
                    }
                    Text("Notifications appear below the notch instead of in the corner; click one to open it. They still collect in Notification Center as usual, and alerts that wait for you, like reminders, stay where they are. Allie reads them through Accessibility; nothing leaves your Mac.")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct CalendarPane: View {
    @Bindable var settings: AppSettings
    let calendar: CalendarMonitor

    private var accessRefused: Bool { [.denied, .restricted, .writeOnly].contains(calendar.access) }

    var body: some View {
        SettingsPage {
            SettingsSection {
                CalendarAccessToggle(title: "Show upcoming events", setting: \.calendarActivity,
                                     settings: settings, calendar: calendar)
                Picker("Show", selection: $settings.calendarLeadMinutes) {
                    Text("5 minutes before").tag(5)
                    Text("10 minutes before").tag(10)
                    Text("15 minutes before").tag(15)
                }
                .disabled(!(settings.calendarActivity && calendar.hasAccess))
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if accessRefused {
                        HStack(spacing: 4) {
                            Text("Allie doesn't have access to your calendars.")
                            Button("Open Privacy Settings…") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Calendars") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.link)
                        }
                    }
                    Text("A few minutes before an event starts, the notch shows its title and a countdown. All-day events and invitations you've declined aren't shown. The Calendar page is turned on in Notch → Pages.")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
    }
}

/// A toggle for a calendar feature; turning it on asks for Calendar access the first time.
/// One display: whether it shows the notch, and in which style (where there's a choice).
private struct DisplayRow: View {
    let display: DisplayInfo
    @Bindable var settings: AppSettings

    private var preference: DisplayPreference { settings.preference(for: display.key) }

    /// What the name doesn't say.
    private var caption: String {
        [display.isMain ? "Main display" : nil, display.hasCameraNotch ? "Camera notch" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        Toggle(isOn: Binding(get: { preference.shown },
                             set: { shown in settings.updatePreference(for: display.key) { $0.shown = shown } })) {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(display.name)
                    if !caption.isEmpty { Text(caption).font(.caption).foregroundStyle(.secondary) }
                }
            } icon: {
                Image(systemName: display.isBuiltIn ? "laptopcomputer" : "display")
            }
        }
        if preference.shown && !display.hasCameraNotch {
            Picker("Style", selection: Binding(get: { preference.style },
                                               set: { style in settings.updatePreference(for: display.key) { $0.style = style } })) {
                ForEach(NotchStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.leading, 28)
        }
    }
}

/// Where the Weather page's forecast is for: the Mac's location, or a city.
private struct WeatherLocationSection: View {
    @Bindable var settings: AppSettings
    @Bindable var form = WeatherForm()

    var body: some View {
        SettingsSection {
            Picker("Location", selection: Binding(get: { settings.weatherCity == nil }, set: { useHere in
                if useHere {
                    settings.weatherCity = nil
                    WeatherMonitor.shared.requestLocation()
                } else {
                    form.choosing = true
                }
            })) {
                Text("Current Location").tag(true)
                Text(settings.weatherCity?.name ?? "A City…").tag(false)
            }
            if form.choosing || settings.weatherCity != nil {
                HStack {
                    TextField("City", text: $form.city, prompt: Text(settings.weatherCity?.name ?? "Barcelona"))
                        .onSubmit(search)
                    Button("Use", action: search).disabled(form.city.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        } header: {
            Text("Weather")
        } footer: {
            Text(form.notFound
                 ? "No city by that name was found."
                 : "Forecasts come from Open-Meteo, free and without an account. Only a rounded location is sent, and only when the notch opens with a forecast more than 15 minutes old.")
                .font(.footnote)
                .foregroundStyle(form.notFound ? .red : .secondary)
        }
    }

    private func search() {
        let name = form.city.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        WeatherMonitor.shared.search(city: name) { found in
            form.notFound = !found
            if found { form.city = ""; form.choosing = false }
        }
    }
}

@Observable
final class WeatherForm {
    var city = ""
    var choosing = false
    var notFound = false
}

/// Coding agents: connecting Claude Code and Codex adds Allie's hook to their settings.
private struct AgentsSection: View {
    @Bindable var settings: AppSettings
    @Bindable var state = AgentsSectionState()

    var body: some View {
        SettingsSection {
            Toggle("Show coding agents", isOn: $settings.agentActivity)
            row("Claude Code", installed: AgentConnection.hasClaude, connected: state.claude) { connect in
                try AgentConnection.setClaude(connected: connect)
            }
            row("Codex", installed: AgentConnection.hasCodex, connected: state.codex) { connect in
                try AgentConnection.setCodex(connected: connect)
            }
        } header: {
            Text("Coding Agents")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let error = state.error { Text(error).foregroundStyle(.red) }
                Text("While Claude Code or Codex works, the notch shows the project and how long it's been going. It tells you when one needs your permission, and when it's done; click to go back to it. Connecting adds a small hook to the agent's settings, which Disconnect takes out again. Nothing leaves your Mac.")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func row(_ name: String, installed: Bool, connected: Bool, set: @escaping (Bool) throws -> Void) -> some View {
        LabeledContent(name) {
            if !installed && !connected {
                Text("Not installed").foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    if connected { Label("Connected", systemImage: "checkmark.circle.fill").labelStyle(.titleAndIcon).foregroundStyle(.green) }
                    Button(connected ? "Disconnect" : "Connect") {
                        do {
                            try set(!connected)
                            state.error = nil
                        } catch {
                            state.error = "Couldn't change \(name)'s settings: \(error.localizedDescription)"
                        }
                        state.reload()
                    }
                }
            }
        }
    }
}

@Observable
final class AgentsSectionState {
    var claude = AgentConnection.isClaudeConnected
    var codex = AgentConnection.isCodexConnected
    var error: String?

    func reload() {
        claude = AgentConnection.isClaudeConnected
        codex = AgentConnection.isCodexConnected
    }
}

private struct CalendarAccessToggle: View {
    let title: String
    let setting: ReferenceWritableKeyPath<AppSettings, Bool>
    let settings: AppSettings
    let calendar: CalendarMonitor
    var symbol: String?

    var body: some View {
        Toggle(isOn: Binding(get: { settings[keyPath: setting] && calendar.hasAccess }, set: { turnOn in
            guard turnOn else { return settings[keyPath: setting] = false }
            if calendar.hasAccess {
                settings[keyPath: setting] = true
            } else {
                calendar.requestAccess { granted in settings[keyPath: setting] = granted }
            }
        })) {
            if let symbol {
                Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 20) }
            } else {
                Text(title)
            }
        }
    }
}

private struct ShelfPane: View {
    @Bindable var settings: AppSettings
    let shelf: ShelfStore

    var body: some View {
        SettingsPage {
            SettingsSection {
                Toggle("AirDrop when dropping files", isOn: $settings.airDropTarget)
                    .disabled(!settings.shelfEnabled)
                Toggle("Delete selected items after zip", isOn: $settings.deleteAfterZip)
                    .disabled(!settings.shelfEnabled)
                Toggle("Delete zip file after unzip", isOn: $settings.deleteAfterUnzip)
                    .disabled(!settings.shelfEnabled)
            } footer: {
                Text(settings.shelfEnabled
                     ? "Drag files to the notch to keep them on the shelf for later, or to AirDrop them. Command-click items to zip them, or double-click a zip archive to extract it."
                     : "The Shelf is off. Turn it on in Notch → Pages.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            SettingsSection {
                LabeledContent("On the shelf") {
                    Text(shelf.items.count == 1 ? "1 file" : "\(shelf.items.count) files")
                        .monospacedDigit()
                }
                Button("Clear Shelf", role: .destructive) { shelf.clear() }
                    .disabled(shelf.isEmpty)
            }
        }
    }
}

private struct TimerPane: View {
    @Bindable var settings: AppSettings

    var body: some View {
        SettingsPage {
            SettingsSection("Timer") {
                Picker("Default duration", selection: $settings.timerSettings.defaultMinutes) {
                    ForEach([1, 3, 5, 10, 15, 25, 45, 60], id: \.self) { mins in
                        Text("\(mins) min").tag(mins)
                    }
                }
                Toggle("Play sound when timer finishes", isOn: $settings.timerSettings.playCompletionSound)
                Toggle("Show running timer in compact notch", isOn: $settings.timerSettings.showInCompactNotch)
            }
        }
    }
}

private struct HUDPane: View {
    @Bindable var settings: AppSettings
    @State private var previewEvent: HUDEvent = .volume(0.65)
    @State private var previewLevel: Double = 0.65

    var body: some View {
        SettingsPage {
            SettingsSection {
                HStack {
                    Spacer()
                    HUDView(event: previewEvent)
                    .frame(width: HUDView.panelSize.width, height: HUDView.panelSize.height)
                    .environment(\.colorScheme, .dark)
                    Spacer()
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))

                LabeledContent("Preview level") {
                    HStack {
                        Slider(value: $previewLevel, in: 0...1, step: 0.01)
                            .frame(maxWidth: 220)
                            .onChange(of: previewLevel) { _, v in
                                updatePreviewEvent(level: Float(v))
                            }
                        Text("\(Int(previewLevel * 100))%")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }

                Picker("Preview", selection: Binding(
                    get: {
                        switch previewEvent {
                        case .volume: return 0
                        case .brightness: return 1
                        case .keyboardBacklight: return 2
                        }
                    },
                    set: { (idx: Int) in
                        let level = Float(previewLevel)
                        switch idx {
                        case 0: previewEvent = .volume(level)
                        case 1: previewEvent = .brightness(level)
                        default: previewEvent = .keyboardBacklight(level)
                        }
                    }
                )) {
                    Text("Volume").tag(0)
                    Text("Brightness").tag(1)
                    Text("Keyboard").tag(2)
                }
                .pickerStyle(.segmented)

                Button("Show Preview in Island") {
                    AppDelegate.showHUDPreview(event: previewEvent)
                }
                .frame(maxWidth: .infinity, alignment: .center)
            } header: {
                Text("Island preview")
            }

            SettingsSection {
                Toggle("Sound changes", isOn: $settings.hudSettings.soundEnabled)
                Toggle("Display brightness", isOn: $settings.hudSettings.brightnessEnabled)
                Toggle("Keyboard backlight", isOn: $settings.hudSettings.keyboardBacklightEnabled)
            } header: {
                Text("Displayed in Allie")
            } footer: {
                Text("Allie displays these compact controls inside the Dynamic Island. Keyboard backlight controls are available on supported MacBook models.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func updatePreviewEvent(level: Float) {
        switch previewEvent {
        case .volume: previewEvent = .volume(level)
        case .brightness: previewEvent = .brightness(level)
        case .keyboardBacklight: previewEvent = .keyboardBacklight(level)
        }
    }
}

private struct SystemStatusPane: View {
    @Bindable var settings: AppSettings

    var body: some View {
        SettingsPage {
            SettingsSection {
                ZStack {
                    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                    if #available(macOS 26, *) {
                        shape.fill(.clear).glassEffect(.regular, in: shape)
                    } else {
                        shape.fill(.ultraThinMaterial)
                    }
                    SystemSection()
                        .padding(.vertical, 10)
                }
                .frame(height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            }

            SettingsSection("Look") {
                Picker("System Status Look", selection: $settings.systemStatusSettings.look) {
                    ForEach(SystemStatusLook.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                Text(settings.systemStatusSettings.look == .minimal
                     ? "Minimal shows CPU and RAM rings with live sparklines."
                     : "Detailed shows CPU, Memory, Disk, Battery, Network, and Temperature gauges.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            SettingsSection("CPU Overheat & Busy Alerts") {
                Toggle("Notify when CPU is overloaded", isOn: $settings.systemStatusSettings.cpuOverheatAlert)
                if settings.systemStatusSettings.cpuOverheatAlert {
                    LabeledContent("CPU threshold") {
                        HStack {
                            Slider(value: $settings.systemStatusSettings.cpuThresholdPercent, in: 70...98, step: 1)
                                .frame(maxWidth: 200)
                            Text("\(Int(settings.systemStatusSettings.cpuThresholdPercent))%")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }
}

private struct DownloadsPane: View {
    @Bindable var settings: AppSettings

    var body: some View {
        SettingsPage {
            SettingsSection("Downloads") {
                Toggle("Show Download Progress in Island", isOn: $settings.downloadsSettings.enabled)
                Toggle("Show circular progress ring", isOn: $settings.downloadsSettings.showProgressRing)
                    .disabled(!settings.downloadsSettings.enabled)
                Toggle("Show transfer speed", isOn: $settings.downloadsSettings.showSpeed)
                    .disabled(!settings.downloadsSettings.enabled)
            }
        }
    }
}

private struct BluetoothPane: View {
    @Bindable var settings: AppSettings

    var body: some View {
        SettingsPage {
            SettingsSection("Bluetooth Connection Status") {
                Toggle("Show Bluetooth connection alerts", isOn: $settings.bluetoothSettings.enabled)
                Toggle("Show battery ring indicator", isOn: $settings.bluetoothSettings.showBatteryRings)
                    .disabled(!settings.bluetoothSettings.enabled)
                Toggle("Show Left / Case / Right battery levels", isOn: $settings.bluetoothSettings.showDeviceLevels)
                    .disabled(!settings.bluetoothSettings.enabled)
            }
        }
    }
}

private struct FeaturePagePane: View {
    @Bindable var settings: AppSettings

    var body: some View {
        SettingsPage {
            SettingsSection {
                Toggle("Show installed extensions", isOn: $settings.showExtensionsInFeaturePage)
                Toggle("Show feature names", isOn: $settings.showFeatureLabels)

                VStack(spacing: 3) {
                    HStack {
                        Text("Icon size")
                        Spacer()
                        Text("\(Int(settings.featureIconScale * 100))%")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $settings.featureIconScale,
                           in: Metrics.featureIconScaleRange,
                           step: 0.05)
                        .accessibilityLabel("Feature icon size")
                }
            } header: {
                Text("Features page")
            } footer: {
                Text("Only installed extensions appear here. The Extensions feature opens the GitHub marketplace.")
            }
        }
    }
}

@MainActor
private struct ShortcutsPane: View {
    @State private var center = AllieShortcutCenter.shared

    var body: some View {
        SettingsPage {
            if center.entries.isEmpty {
                ContentUnavailableView("No shortcuts available", systemImage: "keyboard",
                                       description: Text("Built-in feature shortcuts and shortcuts requested by installed extensions appear here."))
            } else {
                ForEach(groupNames, id: \.self) { group in
                    SettingsSection(group) {
                        ForEach(center.entries.filter { $0.group == group }) { entry in
                            ShortcutBindingRow(binding: ShortcutBinding(entry: entry, center: center), center: center)
                        }
                    }
                }
            }
        }
    }

    private var groupNames: [String] {
        Array(Set(center.entries.map(\.group))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

@MainActor
private struct ShortcutBindingRow: View {
    let binding: ShortcutBinding
    let center: AllieShortcutCenter
    @State private var eventMonitor: Any?
    @State private var message: String?
    @State private var displayRevision = 0
    @Environment(AppSettings.self) private var settings

    private var shortcut: DropletKeyboardShortcut? {
        _ = displayRevision
        return binding.shortcut()
    }
    private var isRecording: Bool { center.recordingID == binding.id }

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: binding.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(binding.title).font(.system(size: 13, weight: .medium))
                if let subtitle = binding.subtitle {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button {
                message = nil
                if isRecording {
                    center.endRecording()
                } else {
                    center.beginRecording(for: binding.id)
                }
            } label: {
                HStack(spacing: 4) {
                    if isRecording {
                        Text("Press keys…")
                            .font(.system(size: 11, weight: .medium))
                    } else if let shortcut {
                        ForEach(Array(Self.keyCaps(shortcut).enumerated()), id: \.offset) { _, key in
                            Text(key)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(.primary)
                                .frame(minWidth: 22, minHeight: 23)
                                .padding(.horizontal, 3)
                                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(SettingsDesign.border))
                        }
                    } else if let displayTitle = binding.displayTitle?() {
                        Text(displayTitle)
                            .font(.system(size: 11, weight: .medium))
                    } else {
                        Text("Record Shortcut")
                            .font(.system(size: 11, weight: .medium))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(isRecording ? settings.settingsPresentation.accent.opacity(0.13) : SettingsDesign.surface,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SettingsDesign.border))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isRecording ? "Press a shortcut" : "Change shortcut for \(binding.title)")

            if shortcut != nil || binding.displayTitle?() != nil {
                Button("Reset") {
                    binding.reset()
                    displayRevision &+= 1
                    message = nil
                }
                .buttonStyle(.borderless)
                .help("Restore the default shortcut, or clear a custom shortcut")
            }
        }
        .padding(.vertical, 3)
        .overlay(alignment: .bottomLeading) {
            if let message {
                Text(message)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .offset(y: 15)
            }
        }
        .onAppear {
            if center.recordingID == binding.id, eventMonitor == nil {
                binding.onRecordingChanged(true)
                installRecorder()
            }
        }
        .onChange(of: center.recordingID) { oldValue, newValue in
            if oldValue != binding.id && newValue == binding.id {
                if eventMonitor == nil { binding.onRecordingChanged(true) }
                installRecorder()
            } else if oldValue == binding.id && newValue != binding.id {
                binding.onRecordingChanged(false)
                removeRecorder()
            }
        }
        .onDisappear {
            removeRecorder()
            if isRecording {
                binding.onRecordingChanged(false)
                center.endRecording(for: binding.id)
            }
        }
    }

    private func installRecorder() {
        removeRecorder()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard center.recordingID == binding.id else { return event }
            if event.keyCode == 53 {
                center.endRecording()
                return nil
            }
            if event.keyCode == 51 || event.keyCode == 117 {
                binding.setShortcut(nil)
                displayRevision &+= 1
                center.endRecording()
                return nil
            }
            let modifiers = event.modifierFlags.intersection([.control, .option, .shift, .command])
            guard !modifiers.isEmpty else {
                message = "Include at least one modifier key."
                NSSound.beep()
                return nil
            }
            let chord = DropletKeyboardShortcut(keyCode: event.keyCode, modifiers: modifiers.rawValue)
            guard !binding.isTaken(chord) else {
                message = "That shortcut is already assigned."
                NSSound.beep()
                return nil
            }
            binding.setShortcut(chord)
            displayRevision &+= 1
            center.endRecording()
            message = nil
            return nil
        }
    }

    private func removeRecorder() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
    }

    private static func keyCaps(_ shortcut: DropletKeyboardShortcut) -> [String] {
        let modifiers = NSEvent.ModifierFlags(rawValue: shortcut.modifiers)
        var caps: [String] = []
        if modifiers.contains(.control) { caps.append("⌃") }
        if modifiers.contains(.option) { caps.append("⌥") }
        if modifiers.contains(.shift) { caps.append("⇧") }
        if modifiers.contains(.command) { caps.append("⌘") }
        caps.append(keyName(shortcut.keyCode))
        return caps
    }

    private static func keyName(_ keyCode: UInt16) -> String {
        let special: [UInt16: String] = [
            36: "↩", 48: "Tab", 49: "Space", 51: "⌫", 53: "Esc", 115: "Home", 116: "⇞",
            117: "⌦", 119: "End", 121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑"
        ]
        if let value = special[keyCode] { return value }
        if (122...126).contains(keyCode) { return "F\(keyCode - 121)" }
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                        isARepeat: false, keyCode: keyCode),
           let character = event.charactersIgnoringModifiers?.uppercased(), !character.isEmpty {
            return character
        }
        return "Key \(keyCode)"
    }
}

@MainActor
private struct ShortcutBinding: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let symbol: String
    let shortcut: @MainActor () -> DropletKeyboardShortcut?
    let displayTitle: (@MainActor () -> String?)?
    let setShortcut: @MainActor (DropletKeyboardShortcut?) -> Void
    let isTaken: @MainActor (DropletKeyboardShortcut) -> Bool
    let onRecordingChanged: @MainActor (Bool) -> Void
    let reset: @MainActor () -> Void

    init(entry: AllieShortcut, center: AllieShortcutCenter) {
        id = entry.id
        title = entry.title
        subtitle = entry.subtitle
        symbol = entry.symbol
        shortcut = { center.shortcut(for: entry.id) }
        displayTitle = nil
        setShortcut = { center.setShortcut($0, for: entry.id) }
        isTaken = { center.isTaken($0, excluding: entry.id) }
        onRecordingChanged = { _ in }
        reset = { center.setShortcut(nil, for: entry.id) }
    }

    init(entry: DropletShortcutEntry, extensionID: String, peers: [DropletShortcutEntry],
         center: AllieShortcutCenter) {
        id = "extension.\(extensionID).provided.\(entry.id)"
        title = entry.title
        subtitle = entry.subtitle
        symbol = "puzzlepiece.extension.fill"
        shortcut = entry.shortcut
        displayTitle = entry.displayTitle
        setShortcut = entry.setShortcut
        isTaken = { chord in
            center.isTaken(chord, excluding: "extension.\(extensionID).provided.\(entry.id)") ||
                (entry.isTaken?(chord) ?? false) ||
                peers.contains { $0.id != entry.id && $0.shortcut() == chord }
        }
        onRecordingChanged = { isRecording in
            if let changed = entry.onRecordingChanged { changed(isRecording) }
        }
        reset = {
            if let reset = entry.reset { reset() }
            else { entry.setShortcut(nil) }
        }
    }
}

private struct PermissionsPane: View {
    @State private var manager = ExtensionManager.shared
    @State private var refreshID = 0

    private let appPermissions: [DropletPermission] = [
        "accessibility", "location", "calendars", "reminders", "full-disk-access-probe"
    ]

    var body: some View {
        SettingsPage {
            SettingsSection {
                Text("Allie asks macOS only when you use a feature that needs access. Permissions requested by an installed extension appear below after its package is verified and activated.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            SettingsSection("Allie") {
                ForEach(appPermissions, id: \.rawValue) { permission in
                    let status = AllieSystemPermissions.status(for: permission)
                    PermissionAccessRow(
                        title: Self.title(for: permission),
                        detail: Self.detail(for: permission),
                        status: status,
                        actionTitle: Self.actionTitle(for: permission, status: status),
                        action: { handle(permission, status: status) }
                    )
                }
            }

            SettingsSection("Installed Extension Permissions") {
                if manager.installedItems.isEmpty {
                    Text("Install an extension from GitHub to see the capabilities it declares here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(manager.installedItems) { item in
                        SettingsSection(item.name) {
                            ForEach(item.capabilities.sorted(), id: \.self) { rawValue in
                                capabilityRow(rawValue, item: item)
                            }
                        }
                    }
                }
            }
        }
        .id(refreshID)
        .onAppear { refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
    }

    @ViewBuilder
    private func capabilityRow(_ rawValue: String, item: StoreExtensionItem) -> some View {
        let permission = DropletPermission(rawValue: rawValue)
        let detail = item.capabilityReasons?[rawValue] ?? Self.detail(for: permission)
        if AllieSystemPermissions.isMacOSPermission(permission) {
            let status = AllieSystemPermissions.status(for: permission)
            PermissionAccessRow(
                title: Self.title(for: permission),
                detail: detail,
                status: status,
                actionTitle: Self.actionTitle(for: permission, status: status),
                action: { handleExtensionPermission(permission, item: item, status: status) }
            )
        } else {
            CapabilityDeclarationRow(
                title: Self.title(for: permission),
                detail: detail,
                isKnown: permission.isKnown
            )
        }
    }

    private func handleExtensionPermission(_ permission: DropletPermission, item: StoreExtensionItem, status: DropletPermissionStatus) {
        guard status != .granted else { return }
        if status == .denied || permission.rawValue == "apple-events" {
            manager.loadedExtensions[item.id]?.host.permissions.openSystemSettings(for: permission)
            return
        }
        guard let service = manager.loadedExtensions[item.id]?.host.permissions else { return }
        Task {
            _ = await service.request(permission)
            refreshPermissions()
        }
    }

    private func handle(_ permission: DropletPermission, status: DropletPermissionStatus) {
        if status == .denied {
            AllieSystemPermissions.openSettings(for: permission)
            return
        }
        if permission.rawValue == "accessibility" {
            NotificationWatcher.shared.requestAccess()
            refreshPermissions()
            return
        }
        if permission.rawValue == "full-disk-access-probe" {
            AllieSystemPermissions.openSettings(for: permission)
            return
        }
        Task {
            _ = await AllieSystemPermissions.request(permission)
            refreshPermissions()
        }
    }

    private func refreshPermissions() {
        NotificationWatcher.shared.refreshTrust()
        RemindersMonitor.shared.refresh()
        FocusMonitor.shared.update()
        refreshID &+= 1
    }

    private static func actionTitle(for permission: DropletPermission, status: DropletPermissionStatus) -> String? {
        switch status {
        case .granted, .unavailable: nil
        case .notDetermined: permission.rawValue == "apple-events" ? "Automation Settings" : "Allow"
        case .denied: "Open Settings"
        @unknown default: nil
        }
    }

    private static func title(for permission: DropletPermission) -> String {
        switch permission.rawValue {
        case "accessibility": "Accessibility"
        case "location": "Location"
        case "screen-capture": "Screen & System Audio Recording"
        case "microphone": "Microphone"
        case "camera": "Camera"
        case "speech-recognition": "Speech Recognition"
        case "contacts": "Contacts"
        case "calendars": "Calendars"
        case "reminders": "Reminders"
        case "full-disk-access-probe": "Full Disk Access"
        case "apple-events": "Automation"
        default: permission.rawValue
            .split(separator: "-")
            .map { $0.capitalized }
            .joined(separator: " ")
        }
    }

    private static func detail(for permission: DropletPermission) -> String {
        switch permission.rawValue {
        case "accessibility": "Reads Notification Center banners when you turn on notification display in Allie."
        case "location": "Shows local weather. You can choose a city in Settings instead of sharing your location."
        case "screen-capture": "Lets an extension inspect the screen for features such as window previews or magnification."
        case "microphone": "Lets an extension capture audio while you use a voice feature."
        case "camera": "Lets an extension use the camera for a feature you choose."
        case "speech-recognition": "Lets an extension transcribe speech after you start its voice feature."
        case "contacts": "Lets an extension read contacts for a feature that needs them."
        case "calendars": "Shows upcoming events in Allie and supports extensions that need calendar access."
        case "reminders": "Shows your reminders in Allie and supports extensions that need reminder access."
        case "full-disk-access-probe": "Optional. Allie uses this to read the current Focus mode."
        case "apple-events": "macOS manages Automation access separately for each app an extension controls."
        case "hud": "Present a system-style heads-up display through Allie."
        case "expanded-surface": "Show custom content in an expanded Dynamic Island surface."
        case "notch-surface": "Present content in the Dynamic Island."
        case "shelf-read": "Read items from Allie's Shelf."
        case "shelf-write": "Add or update items in Allie's Shelf."
        case "shelf-surface": "Control the Shelf surface, including focus and sizing."
        case "global-shortcuts": "Register keyboard shortcuts through Allie."
        case "network-client": "Connect to remote services."
        case "network-server": "Accept incoming network connections."
        case "downloads": "Download supporting files used by the extension."
        case "clipboard-read": "Read clipboard history through Allie's clipboard service."
        case "clipboard-write": "Change clipboard items through Allie's clipboard service."
        case "sound-playback": "Play sound cues through Allie."
        case "menu-bar": "Add a menu bar item through Allie."
        case "lock-screen": "Publish status information to the Lock Screen."
        case "media-read": "Read current Now Playing information."
        case "media-transport": "Control media playback."
        case "notch-banner": "Show a banner in Allie's Dynamic Island."
        case "catalog-read", "catalog-activate", "catalog-commands": "Interact with Allie's installed extension catalog and commands."
        case "entitlements-read": "Read whether an Allie feature is available."
        case "document-sessions": "Read or edit a document session provided by Allie."
        case "host-interaction-suppression": "Temporarily suppress an Allie interaction route."
        case "launcher": "Search and run Allie commands."
        case "desktop-backdrop": "Provide desktop background content through Allie."
        case "ai": "Use an AI provider configured in Allie."
        case "thunderstorm": "Add search results and actions to Allie's launcher."
        case "command-center": "Add tiles to Allie's Command Center."
        case "file-tray-actions": "Add actions to Allie's file tray."
        case "clipboard-actions": "Add actions to Allie's clipboard history."
        case "transform-actions": "Add file operations to Allie's transform tools."
        case "companion-widgets": "Publish widgets to Allie's iPhone companion."
        default: "This capability is declared by the extension package."
        }
    }
}

private struct PermissionAccessRow: View {
    let title: String
    let detail: String
    let status: DropletPermissionStatus
    let actionTitle: String?
    let action: () -> Void

    private var statusTitle: String {
        switch status {
        case .granted: "Allowed"
        case .notDetermined: "Not requested"
        case .denied: "Needs access"
        case .unavailable: "Unavailable"
        @unknown default: "Unknown"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 6) {
                Text(statusTitle)
                    .font(.caption)
                    .foregroundStyle(status == .granted ? Color.green : status == .denied ? Color.orange : Color.secondary)
                if let actionTitle {
                    Button(actionTitle, action: action)
                        .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 3)
    }
}

private struct CapabilityDeclarationRow: View {
    let title: String
    let detail: String
    let isKnown: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Text(isKnown ? "Declared" : "Unknown")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .help("AllieKit capability; macOS does not show a privacy permission prompt for this item.")
    }
}

private struct ExtensionsPane: View {
    let navigation: SettingsNavigation
    @State private var manager = ExtensionManager.shared
    @State private var search = ""
    @State private var installedOnly = false

    private var selectedItem: StoreExtensionItem? {
        guard let id = navigation.extensionID else { return nil }
        return manager.catalog.first { $0.id == id } ?? manager.loadedExtensions[id]?.manifest
    }

    private var items: [StoreExtensionItem] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return manager.catalog.filter {
            (!installedOnly || manager.installedIDs.contains($0.id)) &&
            (query.isEmpty || "\($0.name) \($0.allieSummary) \($0.category)".localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        if navigation.extensionID != nil, let item = selectedItem, let pageID = navigation.extensionPageID {
            extensionSubpage(item, pageID: pageID)
        } else {
            SettingsPage {
                if navigation.extensionID != nil {
                    if let item = selectedItem {
                        extensionDetail(item)
                    } else {
                        SettingsSection("Extension unavailable") {
                            Text("This extension is no longer in the catalog.")
                            Button("Back to Extensions") { navigation.select(.extensions) }
                        }
                    }
                } else {
                    listContent
                }
            }
        }
    }

    @ViewBuilder private var listContent: some View {
        SettingsSection {
            TextField("Search extensions", text: $search)
                .textFieldStyle(.roundedBorder)
            Picker("Show", selection: $installedOnly) {
                Text("All").tag(false)
                Text("Installed").tag(true)
            }
            .pickerStyle(.segmented)
        }
        SettingsSection(installedOnly ? "Installed Extensions" : "Extension Store") {
            if items.isEmpty {
                Text(manager.isFetchingCatalog ? "Loading extensions…" : "No extensions to show.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items) { item in
                    HStack(spacing: 12) {
                        ExtensionSettingsIcon(item: item, manager: manager, size: 36)
                        Button { navigation.openExtension(item.id) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name).font(.system(size: 14, weight: .semibold))
                                Text(item.allieSummary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if manager.installingIDs.contains(item.id) {
                            ProgressView().controlSize(.small)
                        } else if manager.installedIDs.contains(item.id) {
                            Button { navigation.openExtension(item.id) } label: {
                                Image(systemName: "chevron.right")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Settings for \(item.name)")
                        } else {
                            Button("Get") { Task { await manager.install(item) } }
                        }
                    }
                }
            }
        }
        SettingsSection("Catalog") {
            Button {
                Task { await manager.refreshCatalog() }
            } label: {
                Label(manager.isFetchingCatalog ? "Refreshing…" : "Refresh Catalog", systemImage: "arrow.clockwise")
            }
            .disabled(manager.isFetchingCatalog)
            Button("Open Extensions Folder") { manager.openExtensionsFolder() }
            Button("Import from This Mac…") { manager.importExtensionFromThisMac() }
            if let error = manager.lastError {
                Text(error).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder private func extensionSubpage(_ item: StoreExtensionItem, pageID: String) -> some View {
        let loaded = manager.loadedExtensions[item.id]
        let provider = loaded?.droplet as? any SettingsPagesProviding
        let opener: DropletSettingsPageOpener? = DropletSettingsPageOpener { page, title in
            navigation.pushExtensionPage(pageID: page, title: title)
        }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { navigation.popExtensionPage() } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                ExtensionSettingsIcon(item: item, manager: manager, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(navigation.extensionPageTitle ?? item.name)
                        .font(.system(size: 16, weight: .semibold))
                    Text(item.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, SettingsDesign.pageInset)
            .padding(.vertical, 10)
            if let provider,
               let page = provider.makeSettingsPage(id: pageID, context: SettingsPaneContext(presentation: .embedded)) {
                page
                    .environment(\.dropletSettingsPageOpener, opener)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("Page unavailable", systemImage: "exclamationmark.triangle")
            }
        }
    }

    @ViewBuilder private func extensionDetail(_ item: StoreExtensionItem) -> some View {
        let loaded = manager.loadedExtensions[item.id]
        SettingsSection {
            Button { navigation.select(.extensions) } label: {
                Label("Wings", systemImage: "chevron.left")
            }
            HStack(spacing: 12) {
                ExtensionSettingsIcon(item: item, manager: manager, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).font(.system(size: 19, weight: .semibold))
                    Text("v\(item.version) · \(item.category)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if manager.installingIDs.contains(item.id) {
                    ProgressView().controlSize(.small)
                } else if loaded != nil {
                    Button("Uninstall", role: .destructive) { manager.uninstall(item) }
                } else {
                    Button("Install") { Task { await manager.install(item) } }
                }
            }
        }
        if let loaded {
            ExtensionShortcutSettingsSection(
                extensionID: item.id,
                shortcutEntries: (loaded.droplet as? any ShortcutsProviding)?.shortcutEntries ?? []
            )
            if let provider = loaded.droplet as? any SettingsPaneProviding {
                let opener: DropletSettingsPageOpener? = DropletSettingsPageOpener { page, title in
                    navigation.pushExtensionPage(pageID: page, title: title)
                }
                provider.makeSettingsPane(context: SettingsPaneContext(presentation: .embedded))
                    .environment(\.dropletSettingsPageOpener, opener)
            } else {
                SettingsSection {
                    Text("This extension does not provide additional settings.")
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            SettingsSection {
                Text(item.description.isEmpty ? item.allieSummary : item.allieDescription)
                    .foregroundStyle(.secondary)
            }
        }
        if let error = manager.lastError {
            Text(error).foregroundStyle(.red)
        }
    }
}

private struct ExtensionSettingsIcon: View {
    let item: StoreExtensionItem
    let manager: ExtensionManager
    let size: CGFloat

    var body: some View {
        Group {
            if let image = manager.iconImage(for: item) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: "puzzlepiece.extension.fill")
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.22)
                    .foregroundStyle(.secondary)
                    .background(Color.primary.opacity(0.08))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
        .accessibilityHidden(true)
    }
}

@MainActor
private func extensionShortcutBindings(extensionID: String, shortcutEntries: [DropletShortcutEntry],
                                       center: AllieShortcutCenter) -> [ShortcutBinding] {
    let registered = center.entries
        .filter { $0.extensionID == extensionID }
        .map { ShortcutBinding(entry: $0, center: center) }
    let provided = shortcutEntries.map {
        ShortcutBinding(entry: $0, extensionID: extensionID, peers: shortcutEntries, center: center)
    }
    return registered + provided
}

@MainActor
private struct ExtensionShortcutSettingsSection: View {
    let extensionID: String
    let shortcutEntries: [DropletShortcutEntry]
    @State private var center = AllieShortcutCenter.shared

    private var bindings: [ShortcutBinding] {
        extensionShortcutBindings(extensionID: extensionID, shortcutEntries: shortcutEntries, center: center)
    }

    var body: some View {
        if !bindings.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Keyboard Shortcuts")
                    .font(.headline)
                ForEach(bindings) { binding in
                    ShortcutBindingRow(binding: binding, center: center)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsDesign.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SettingsDesign.border))
        }
    }
}

/// In-place shortcut recorder for an extension's settings page. Presented as a sheet from the
/// Settings window when the extension asks to open shortcuts; the extension's own page stays
/// right behind it, and each shortcut is recorded with a click + key press.
@MainActor
private struct ExtensionShortcutRecorderSheet: View {
    let extensionID: String
    let manager: ExtensionManager
    let onClose: () -> Void
    @State private var center = AllieShortcutCenter.shared

    private var item: StoreExtensionItem? {
        manager.catalog.first { $0.id == extensionID } ?? manager.loadedExtensions[extensionID]?.manifest
    }

    private var shortcutEntries: [DropletShortcutEntry] {
        (manager.loadedExtensions[extensionID]?.droplet as? any ShortcutsProviding)?.shortcutEntries ?? []
    }

    private var bindings: [ShortcutBinding] {
        extensionShortcutBindings(extensionID: extensionID, shortcutEntries: shortcutEntries, center: center)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                if let item {
                    ExtensionSettingsIcon(item: item, manager: manager, size: 40)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item?.name ?? "Extension")
                        .font(.system(size: 17, weight: .semibold))
                    Text("Keyboard shortcuts")
                        .font(.system(size: 12))
                        .foregroundStyle(SettingsDesign.secondaryText)
                }
                Spacer(minLength: 12)
                Button("Done", action: onClose)
                    .buttonStyle(.bordered)
            }

            Text(bindings.count > 1
                 ? "Click a shortcut and press the keys you want. Esc cancels, Delete clears."
                 : "Press the keys you want. Esc cancels, Delete clears.")
                .font(.system(size: 12))
                .foregroundStyle(SettingsDesign.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            if bindings.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("No shortcuts registered yet")
                        .font(.system(size: 13, weight: .medium))
                    Text("Enable the extension or turn on the feature that uses its shortcut, then try again.")
                        .font(.system(size: 12))
                        .foregroundStyle(SettingsDesign.secondaryText)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(bindings) { binding in
                        ShortcutBindingRow(binding: binding, center: center)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SettingsDesign.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SettingsDesign.border))
            }
        }
        .padding(22)
        .frame(width: 470)
        .onAppear {
            guard bindings.count == 1, let only = bindings.first else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                guard center.recordingID == nil else { return }
                center.beginRecording(for: only.id)
            }
        }
        .onDisappear {
            center.endRecording()
        }
    }
}

private struct AboutPane: View {
    let navigation: SettingsNavigation
    let onShowOnboarding: (() -> Void)?

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    }

    private var build: String? {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              !build.isEmpty, build != version else { return nil }
        return build
    }

    var body: some View {
        ScrollView {
            VStack(spacing: SettingsDesign.spaceLarge) {
                HStack(spacing: 14) {
                    HStack(spacing: 2) {
                        Button(action: navigation.goBack) {
                            Image(systemName: "chevron.left")
                                .frame(width: 30, height: 28)
                        }
                        .disabled(!navigation.canGoBack)
                        .accessibilityLabel("Back")
                        Button(action: navigation.goForward) {
                            Image(systemName: "chevron.right")
                                .frame(width: 30, height: 28)
                        }
                        .disabled(!navigation.canGoForward)
                        .accessibilityLabel("Forward")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 3)
                    .background(Color.primary.opacity(0.055), in: Capsule())
                    .overlay(Capsule().strokeBorder(SettingsDesign.border))

                    Spacer(minLength: 0)

                }

                VStack(spacing: SettingsDesign.spaceSmall) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: SettingsDesign.pageIconSize, height: SettingsDesign.pageIconSize)
                        .clipShape(RoundedRectangle(cornerRadius: SettingsDesign.iconCornerRadius, style: .continuous))
                    Text("Allie")
                        .font(SettingsDesign.pageTitle)
                        .foregroundStyle(SettingsDesign.primaryText)
                    Text("Your Mac’s notch, put to work.")
                        .font(SettingsDesign.pageSubtitle)
                        .foregroundStyle(SettingsDesign.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 2)
                .padding(.bottom, 2)

                SettingsInfoCard(title: "App Information") {
                    VStack(spacing: 0) {
                        AboutValueRow(title: "Made by", value: "Marwan Reyad")
                        Divider().overlay(SettingsDesign.border)
                        AboutValueRow(title: "Version", value: version)
                        if let build {
                            Divider().overlay(SettingsDesign.border)
                            AboutValueRow(title: "Build", value: build)
                        }
                        Divider().overlay(SettingsDesign.border)
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Updates")
                                    .font(.system(size: 13, weight: .medium))
                                Text("No update source is configured for this build.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(SettingsDesign.secondaryText)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(SettingsDesign.secondaryText)
                        }
                        .frame(minHeight: 50)
                        .padding(.horizontal, 14)
                    }
                }

                SettingsInfoCard(title: "Acknowledgements") {
                    VStack(spacing: 0) {
                        AcknowledgementRow(title: "SkyLightWindow", detail: "By Lakr Aream · MIT License")
                        Divider().overlay(SettingsDesign.border)
                        AcknowledgementRow(title: "mediaremote-adapter", detail: "Open-source MediaRemote access for macOS")
                    }
                }

                SettingsInfoCard(title: "Onboarding") {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Tour of Allie")
                                .font(.system(size: 13, weight: .medium))
                            Text("Walk through widgets, the shelf and gestures again.")
                                .font(.system(size: 12))
                                .foregroundStyle(SettingsDesign.secondaryText)
                        }
                        Spacer(minLength: 8)
                        Button {
                            onShowOnboarding?()
                        } label: {
                            Text("Replay")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(SettingsDesign.primaryText)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                                .overlay(Capsule().strokeBorder(SettingsDesign.border))
                        }
                        .buttonStyle(.plain)
                        .disabled(onShowOnboarding == nil)
                        .accessibilityLabel("Replay onboarding tour")
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 50)
                }

                Text("© 2026 Allie · Proprietary software")
                    .font(.system(size: 12))
                    .foregroundStyle(SettingsDesign.secondaryText)
                    .padding(.top, -5)
            }
            .frame(maxWidth: SettingsDesign.contentWidth)
            .padding(.horizontal, SettingsDesign.spaceLarge)
            .padding(.top, SettingsDesign.spaceMedium)
            .padding(.bottom, SettingsDesign.spaceLarge)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SettingsDesign.window)
    }
}

private struct SettingsInfoCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 3)

            content
                .background(SettingsDesign.surface, in: RoundedRectangle(cornerRadius: SettingsDesign.tileCornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: SettingsDesign.tileCornerRadius, style: .continuous)
                .strokeBorder(SettingsDesign.border.opacity(0.65), lineWidth: 0.5).allowsHitTesting(false))
                .overlay {
                    RoundedRectangle(cornerRadius: SettingsDesign.tileCornerRadius, style: .continuous)
                        .strokeBorder(SettingsDesign.border)
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AboutValueRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
            Spacer()
            Text(value)
                .font(.system(size: 13, design: .rounded).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(minHeight: 42)
        .padding(.horizontal, 14)
    }
}

private struct AcknowledgementRow: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
        }
        .frame(minHeight: 54)
        .padding(.horizontal, 14)
    }
}

/// Opens System Settings → General → Login Items.
enum SMAppServiceSettings {
    static func open() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// Debug aid: `ALLIE_SETTINGS_SNAPSHOT=<dir> Allie` renders every Settings pane, from a real window
/// placed off-screen, to <pane>.png and exits.
enum SettingsSnapshot {
    private static var controller: SettingsWindowController?

    static func run(settings: AppSettings, shelf: ShelfStore, calendar: CalendarMonitor) {
        let environment = ProcessInfo.processInfo.environment
        guard let directory = environment["ALLIE_SETTINGS_SNAPSHOT"] else { return }
        let size = environment["ALLIE_SETTINGS_SNAPSHOT_SIZE"] == "small"
            ? NSSize(width: 900, height: 650) : SettingsDesign.defaultWindowSize
        let appearance: NSAppearance? = switch environment["ALLIE_SETTINGS_SNAPSHOT_APPEARANCE"] {
        case "dark": NSAppearance(named: .darkAqua)
        case "light": NSAppearance(named: .aqua)
        default: nil
        }
        let controller = SettingsWindowController(settings: settings, shelf: shelf, calendar: calendar)
        self.controller = controller
        controller.renderPanes(to: URL(fileURLWithPath: directory), size: size, appearance: appearance) { exit(0) }
    }
}

extension SettingsWindowController {
    func renderPanes(to directory: URL, size: NSSize, appearance: NSAppearance?, done: @escaping () -> Void) {
        show(.general)
        window?.setContentSize(size)
        window?.appearance = appearance
        window?.center()
        window?.makeKeyAndOrderFront(nil)

        let panes = SettingsPane.allCases
        func capturePane(at index: Int) {
            guard index < panes.count, let window else {
                done()
                return
            }
            let pane = panes[index]
            navigation.select(pane)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                window.displayIfNeeded()
                window.contentView?.layoutSubtreeIfNeeded()
                window.contentView?.displayIfNeeded()

                guard let contentView = window.contentView,
                      let representation = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) else {
                    fputs("Could not capture the Allie Settings window for \(pane.rawValue).\\n", stderr)
                    exit(1)
                }
                contentView.cacheDisplay(in: contentView.bounds, to: representation)
                guard let data = representation.representation(using: .png, properties: [:]) else {
                    fputs("Could not encode the Allie Settings screenshot for \(pane.rawValue).\\n", stderr)
                    exit(1)
                }
                do {
                    try data.write(to: directory.appendingPathComponent("\(pane.rawValue).png"))
                } catch {
                    fputs("Could not save the Allie Settings screenshot for \(pane.rawValue): \(error)\\n", stderr)
                    exit(1)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    capturePane(at: index + 1)
                }
            }
        }
        capturePane(at: 0)
    }
}
