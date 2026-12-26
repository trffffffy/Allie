import AppKit
import Observation
import ServiceManagement

enum NotchHeightMode: String, CaseIterable, Identifiable {
    /// The hardware notch where there is one, otherwise the menu bar.
    case automatic
    case custom

    var id: Self { self }
}

enum NotchStyle: String, CaseIterable, Identifiable, Codable {
    /// Hanging from the top edge, like the camera housing.
    case notch
    /// Floating just below the top edge, rounded all round, like iPhone's Dynamic Island.
    case island

    var id: Self { self }
    var title: String { self == .notch ? "Notch" : "Island" }
}

enum NotchWidth: String, CaseIterable, Identifiable {
    case narrow, standard, wide

    var id: Self { self }
    var title: String { rawValue.capitalized }
    var scale: CGFloat { [.narrow: 0.85, .standard: 1, .wide: 1.15][self]! }
}

/// Where alerts (charging, headphones, Caps Lock, drives, Focus) and notifications appear.
enum AlertDisplay: String, CaseIterable, Identifiable {
    /// The display with the pointer.
    case active
    case main

    var id: Self { self }
    var title: String { self == .active ? "The display you're using" : "The main display" }
}

/// How one display shows the notch, remembered by display so it's the same when it's plugged in again.
struct DisplayPreference: Codable, Equatable {
    var shown = true
    var style: NotchStyle
}

enum HoverDelay: String, CaseIterable, Identifiable {
    case instant, short, long

    var id: Self { self }
    var title: String {
        switch self {
        case .instant: "Instant"
        case .short: "Short"
        case .long: "Long"
        }
    }
    var seconds: TimeInterval {
        switch self {
        case .instant: 0.05
        case .short: 0.2
        case .long: 0.5
        }
    }
}

enum WaveformColor: String, CaseIterable, Identifiable {
    case artwork, white

    var id: Self { self }
    var title: String { self == .artwork ? "Album Artwork" : "White" }
}

/// Every user preference, saved to UserDefaults the moment it changes and read live by the notch.
@Observable
final class AppSettings {
    static let shared = AppSettings()

    // General
    var hasCompletedOnboarding = Store.bool(.hasCompletedOnboarding, default: false) {
        didSet { Store.set(hasCompletedOnboarding, .hasCompletedOnboarding) }
    }
    var showMenuBarIcon = Store.bool(.menuBarIcon, default: true) { didSet { Store.set(showMenuBarIcon, .menuBarIcon) } }
    var showSnowParticles = Store.bool(.showSnowParticles, default: true) { didSet { Store.set(showSnowParticles, .showSnowParticles) } }
    var autoCheckForUpdates = Store.bool(.autoCheckForUpdates, default: true) { didSet { Store.set(autoCheckForUpdates, .autoCheckForUpdates) } }
    var musiqueEnabled = Store.bool(.musiqueEnabled, default: false) { didSet { Store.set(musiqueEnabled, .musiqueEnabled) } }
    var openOnHover = Store.bool(.openOnHover, default: true) { didSet { Store.set(openOnHover, .openOnHover) } }
    var hoverDelay = Store.value(.hoverDelay, default: HoverDelay.short) { didSet { Store.set(hoverDelay.rawValue, .hoverDelay) } }
    var haptics = Store.bool(.haptics, default: true) { didSet { Store.set(haptics, .haptics) } }
    var solidSettingsBackground = Store.bool(.solidSettingsBackground, default: false) {
        didSet { Store.set(solidSettingsBackground, .solidSettingsBackground) }
    }
    var settingsPresentation: SettingsPresentation = Store.decoded(.settingsPresentation) ?? .init() {
        didSet { Store.encode(settingsPresentation, .settingsPresentation) }
    }

    // Notch
    // Appearance
    var hideWhenIdle = Store.bool(.hideWhenIdle, default: false) { didSet { Store.set(hideWhenIdle, .hideWhenIdle) } }
    var glassAppearance: GlassAppearanceConfiguration = Store.decoded(.glassAppearance) ?? GlassAppearanceConfiguration() {
        didSet { Store.encode(glassAppearance, .glassAppearance) }
    }
    var hudSettings: HUDSettings = Store.decoded(.hudSettings) ?? HUDSettings() {
        didSet { Store.encode(hudSettings, .hudSettings) }
    }
    var systemStatusSettings: SystemStatusSettings = Store.decoded(.systemStatusSettings) ?? SystemStatusSettings() {
        didSet { Store.encode(systemStatusSettings, .systemStatusSettings) }
    }
    var downloadsSettings: DownloadsSettings = Store.decoded(.downloadsSettings) ?? DownloadsSettings() {
        didSet { Store.encode(downloadsSettings, .downloadsSettings) }
    }
    var bluetoothSettings: BluetoothSettings = Store.decoded(.bluetoothSettings) ?? BluetoothSettings() {
        didSet { Store.encode(bluetoothSettings, .bluetoothSettings) }
    }
    var timerSettings: TimerSettings = Store.decoded(.timerSettings) ?? TimerSettings() {
        didSet { Store.encode(timerSettings, .timerSettings) }
    }
    var lockScreenSettings: LockScreenSettings = Store.decoded(.lockScreenSettings) ?? LockScreenSettings() {
        didSet { Store.encode(lockScreenSettings, .lockScreenSettings) }
    }
    var liveActivitySettings: LiveActivitySettings = Store.decoded(.liveActivitySettings) ?? LiveActivitySettings() {
        didSet { Store.encode(liveActivitySettings, .liveActivitySettings) }
    }
    var launchpadEntries: [LaunchpadEntry] = Store.decoded(.launchpadEntries) ?? [] {
        didSet { Store.encode(launchpadEntries, .launchpadEntries) }
    }
    var showExtensionsInFeaturePage = Store.bool(.showExtensionsInFeaturePage, default: true) {
        didSet { Store.set(showExtensionsInFeaturePage, .showExtensionsInFeaturePage) }
    }
    var showFeatureLabels = Store.bool(.showFeatureLabels, default: true) {
        didSet { Store.set(showFeatureLabels, .showFeatureLabels) }
    }
    private var featureIconScaleValue = Metrics.normalizedFeatureIconScale(Store.double(.featureIconScale, default: 1))
    var featureIconScale: Double {
        get { featureIconScaleValue }
        set {
            let normalized = Metrics.normalizedFeatureIconScale(newValue)
            guard normalized != featureIconScaleValue else { return }
            featureIconScaleValue = normalized
            Store.set(normalized, .featureIconScale)
        }
    }
    var notchWidth = Store.value(.notchWidth, default: NotchWidth.standard) {
        didSet { Store.set(notchWidth.rawValue, .notchWidth) }
    }
    var alertDisplay = Store.value(.alertDisplay, default: AlertDisplay.active) {
        didSet { Store.set(alertDisplay.rawValue, .alertDisplay) }
    }
    /// The pages in the order they're swiped through; every page is listed, turned on or not.
    var pageOrder: [NotchSection] = {
        let saved = (UserDefaults.standard.stringArray(forKey: Store.Key.pageOrder.rawValue) ?? [])
            .compactMap(NotchSection.init).filter(NotchSection.featurePages.contains)
        return saved + NotchSection.featurePages.filter { !saved.contains($0) }
    }() {
        didSet { Store.set(pageOrder.map(\.rawValue), .pageOrder) }
    }

    /// User-selected dock destinations. Features is permanent and added after these three slots.
    var dockPageOrder: [NotchSection] = {
        let saved = UserDefaults.standard.stringArray(forKey: Store.Key.dockPageOrder.rawValue)
        let pages = saved?.compactMap(NotchSection.init) ?? [.player, .shelf, .timer]
        return AppSettings.uniqueDockPages(pages)
    }() {
        didSet {
            let normalized = AppSettings.uniqueDockPages(dockPageOrder)
            if normalized != dockPageOrder { dockPageOrder = normalized }
            Store.set(normalized.map(\.rawValue), .dockPageOrder)
        }
    }
    /// Scale and panel-local position of the floating dock. The backing values keep normalization
    /// out of `didSet`, which would recurse through Observation's synthesized setter.
    private var dockScaleValue = Metrics.normalizedDockScale(Store.double(.dockScale, default: 1))
    private var dockOffsetXValue = Metrics.normalizedDockOffsetX(Store.double(.dockOffsetX, default: 0))
    private var dockOffsetYValue = Metrics.normalizedDockOffsetY(Store.double(.dockOffsetY, default: 0))

    var dockScale: Double {
        get { dockScaleValue }
        set {
            let normalized = Metrics.normalizedDockScale(newValue)
            guard normalized != dockScaleValue else { return }
            dockScaleValue = normalized
            Store.set(normalized, .dockScale)
        }
    }

    var dockOffsetX: Double {
        get { dockOffsetXValue }
        set {
            let normalized = Metrics.normalizedDockOffsetX(newValue)
            guard normalized != dockOffsetXValue else { return }
            dockOffsetXValue = normalized
            Store.set(normalized, .dockOffsetX)
        }
    }

    var dockOffsetY: Double {
        get { dockOffsetYValue }
        set {
            let normalized = Metrics.normalizedDockOffsetY(newValue)
            guard normalized != dockOffsetYValue else { return }
            dockOffsetYValue = normalized
            Store.set(normalized, .dockOffsetY)
        }
    }
    /// The style for a display that hasn't been set up in Settings yet.
    var notchStyle = Store.value(.notchStyle, default: NotchStyle.notch) {
        didSet { Store.set(notchStyle.rawValue, .notchStyle) }
    }
    /// Each display's choices, by its lasting ID (see `NSScreen.displayKey`).
    var displayPreferences: [String: DisplayPreference] = Store.decoded(.displays) ?? [:] {
        didSet { Store.encode(displayPreferences, .displays) }
    }

    /// A display's choices: what was set for it, or shown in the default style.
    func preference(for display: String) -> DisplayPreference {
        displayPreferences[display] ?? DisplayPreference(style: notchStyle)
    }

    func updatePreference(for display: String, _ change: (inout DisplayPreference) -> Void) {
        var preference = preference(for: display)
        change(&preference)
        displayPreferences[display] = preference
    }
    var notchHeightMode = Store.value(.notchHeightMode, default: NotchHeightMode.automatic) {
        didSet { Store.set(notchHeightMode.rawValue, .notchHeightMode) }
    }
    var customNotchHeight = Store.double(.customNotchHeight, default: 32) { didSet { Store.set(customNotchHeight, .customNotchHeight) } }
    var hideInFullscreen = Store.bool(.hideInFullscreen, default: true) { didSet { Store.set(hideInFullscreen, .hideInFullscreen) } }
    var showOnLockScreen = Store.bool(.showOnLockScreen, default: true) { didSet { Store.set(showOnLockScreen, .showOnLockScreen) } }
    var lockScreenMusic = Store.bool(.lockScreenMusic, default: true) { didSet { Store.set(lockScreenMusic, .lockScreenMusic) } }

    // Battery
    var chargingActivity = Store.bool(.chargingActivity, default: true) { didSet { Store.set(chargingActivity, .chargingActivity) } }
    var lowBatteryActivity = Store.bool(.lowBatteryActivity, default: true) { didSet { Store.set(lowBatteryActivity, .lowBatteryActivity) } }

    // Notifications
    var notifications = Store.bool(.notifications, default: false) { didSet { Store.set(notifications, .notifications) } }

    // More activities
    var capsLockActivity = Store.bool(.capsLockActivity, default: true) { didSet { Store.set(capsLockActivity, .capsLockActivity) } }
    var driveActivity = Store.bool(.driveActivity, default: true) { didSet { Store.set(driveActivity, .driveActivity) } }
    var touchIDActivity = Store.bool(.touchIDActivity, default: true) { didSet { Store.set(touchIDActivity, .touchIDActivity) } }
    /// Coding agents (once connected): working in the closed notch, and when they need you or finish.
    var agentActivity = Store.bool(.agentActivity, default: true) { didSet { Store.set(agentActivity, .agentActivity) } }
    /// Off until asked for: it needs Full Disk Access.
    var focusActivity = Store.bool(.focusActivity, default: false) { didSet { Store.set(focusActivity, .focusActivity) } }

    // Audio
    var deviceActivity = Store.bool(.deviceActivity, default: true) { didSet { Store.set(deviceActivity, .deviceActivity) } }

    // Calendar
    var calendarActivity = Store.bool(.calendarActivity, default: false) { didSet { Store.set(calendarActivity, .calendarActivity) } }
    var calendarPage = Store.bool(.calendarPage, default: false) { didSet { Store.set(calendarPage, .calendarPage) } }
    var remindersPage = Store.bool(.remindersPage, default: false) { didSet { Store.set(remindersPage, .remindersPage) } }
    /// Off until turned on: the only page that goes online (Open-Meteo).
    var weatherPage = Store.bool(.weatherPage, default: false) { didSet { Store.set(weatherPage, .weatherPage) } }
    /// A city to show the weather for, instead of the Mac's location.
    var weatherCity: WeatherCity? = Store.decoded(.weatherCity) {
        didSet {
            if let weatherCity { Store.encode(weatherCity, .weatherCity) } else { UserDefaults.standard.removeObject(forKey: Store.Key.weatherCity.rawValue) }
        }
    }

    // Pages
    var timerPage = Store.bool(.timerPage, default: true) { didSet { Store.set(timerPage, .timerPage) } }
    var systemPage = Store.bool(.systemPage, default: false) { didSet { Store.set(systemPage, .systemPage) } }
    var calendarLeadMinutes = Store.int(.calendarLead, default: 10) { didSet { Store.set(calendarLeadMinutes, .calendarLead) } }

    // Now Playing
    var showMusicWhenClosed = Store.bool(.musicWhenClosed, default: true) { didSet { Store.set(showMusicWhenClosed, .musicWhenClosed) } }
    var waveformColor = Store.value(.waveformColor, default: WaveformColor.artwork) {
        didSet { Store.set(waveformColor.rawValue, .waveformColor) }
    }

    // Shelf
    var shelfEnabled = Store.bool(.shelf, default: true) { didSet { Store.set(shelfEnabled, .shelf) } }
    var airDropTarget = Store.bool(.airDropTarget, default: true) { didSet { Store.set(airDropTarget, .airDropTarget) } }
    var deleteAfterZip = Store.bool(.deleteAfterZip, default: false) { didSet { Store.set(deleteAfterZip, .deleteAfterZip) } }
    var deleteAfterUnzip = Store.bool(.deleteAfterUnzip, default: false) { didSet { Store.set(deleteAfterUnzip, .deleteAfterUnzip) } }

    // MARK: Launch at login (lives with the system, not in UserDefaults)

    private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    /// The system wants the user to approve Allie in System Settings → General → Login Items.
    private(set) var launchAtLoginNeedsApproval = SMAppService.mainApp.status == .requiresApproval
    private(set) var launchAtLoginError: String?

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        refreshLaunchAtLogin()
    }

    func refreshLaunchAtLogin() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        launchAtLoginNeedsApproval = status == .requiresApproval
    }

    private static func uniqueDockPages(_ pages: [NotchSection]) -> [NotchSection] {
        var unique: [NotchSection] = []
        for page in pages where NotchSection.featurePages.contains(page) && !unique.contains(page) {
            unique.append(page)
        }
        return Array(unique.prefix(3))
    }
}

/// UserDefaults keys and typed reads.
enum Store {
    enum Key: String {
        case hasCompletedOnboarding
        case menuBarIcon, showSnowParticles, autoCheckForUpdates, musiqueEnabled, openOnHover, hoverDelay, haptics, solidSettingsBackground, settingsPresentation
        case notchStyle, displays, hideWhenIdle, notchWidth, alertDisplay, pageOrder, dockPageOrder, dockScale, dockOffsetX, dockOffsetY, notchHeightMode, customNotchHeight, glassAppearance, hudSettings, systemStatusSettings, downloadsSettings, bluetoothSettings, timerSettings, lockScreenSettings, liveActivitySettings, launchpadEntries
        case showExtensionsInFeaturePage, showFeatureLabels, featureIconScale
        case hideInFullscreen, showOnLockScreen, lockScreenMusic, musicWhenClosed, waveformColor, shelf, airDropTarget, deleteAfterZip, deleteAfterUnzip
        case chargingActivity, lowBatteryActivity, deviceActivity, capsLockActivity, driveActivity, touchIDActivity, agentActivity, focusActivity, notifications, calendarActivity, calendarLead, calendarPage, remindersPage, weatherPage, weatherCity, timerPage, systemPage
    }

    static func bool(_ key: Key, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key.rawValue) as? Bool ?? value
    }

    static func int(_ key: Key, default value: Int) -> Int {
        UserDefaults.standard.object(forKey: key.rawValue) as? Int ?? value
    }

    static func double(_ key: Key, default value: Double) -> Double {
        UserDefaults.standard.object(forKey: key.rawValue) as? Double ?? value
    }

    static func value<T: RawRepresentable>(_ key: Key, default value: T) -> T where T.RawValue == String {
        UserDefaults.standard.string(forKey: key.rawValue).flatMap(T.init(rawValue:)) ?? value
    }

    static func set(_ value: Any, _ key: Key) {
        UserDefaults.standard.set(value, forKey: key.rawValue)
    }

    static func decoded<T: Decodable>(_ key: Key) -> T? {
        UserDefaults.standard.data(forKey: key.rawValue).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    static func encode<T: Encodable>(_ value: T, _ key: Key) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key.rawValue) }
    }
}

/// Runs `apply` now and again whenever anything it read from an observable object changes.
func trackChanges(_ apply: @escaping () -> Void) {
    withObservationTracking(apply) {
        DispatchQueue.main.async { trackChanges(apply) }
    }
}
