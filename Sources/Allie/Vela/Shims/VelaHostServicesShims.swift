import AppKit
import CoreAudio
import DroppyKit
import IOKit.pwr_mgt
import SwiftUI

// MARK: - Media & Audio bridges

@MainActor
final class MusicManager: ObservableObject {
    static let shared = MusicManager()

    var controller: MediaController?

    private init() {}

    var isPlaying: Bool { controller?.isPlaying ?? false }
    var title: String { controller?.title ?? "" }
    var artist: String { controller?.artist ?? "" }
    var album: String { controller?.album ?? "" }
    var hasMedia: Bool { controller?.hasMedia ?? false }

    func togglePlay() {
        controller?.togglePlayPause()
    }

    func nextTrack() {
        controller?.next()
    }

    func previousTrack() {
        controller?.previous()
    }
}

struct VolumeChangeResult: Equatable, Sendable {
    var volume: Float
    var isMuted: Bool
}

@MainActor
final class VolumeManager: ObservableObject {
    static let shared = VolumeManager()

    private let audio = AudioOutputController()
    private var lastNonZeroVolume: Float = 0.5

    var rawVolume: Float {
        readVolume()
    }

    var isMuted: Bool {
        rawVolume <= 0.001
    }

    private init() {}

    func setAbsolute(_ level: Float) -> VolumeChangeResult {
        let clamped = max(0, min(1, level))
        if clamped > 0.001 {
            lastNonZeroVolume = clamped
        }
        writeVolume(clamped)
        return VolumeChangeResult(volume: clamped, isMuted: clamped <= 0.001)
    }

    func toggleMute() -> VolumeChangeResult {
        let current = readVolume()
        if current > 0.001 {
            lastNonZeroVolume = current
            writeVolume(0)
            return VolumeChangeResult(volume: 0, isMuted: true)
        } else {
            let restore = max(0.1, lastNonZeroVolume)
            writeVolume(restore)
            return VolumeChangeResult(volume: restore, isMuted: false)
        }
    }

    func presentHUDPreview() {
        let vol = readVolume()
        HUDManager.shared.show(
            title: isMuted ? "Muted" : "Volume",
            subtitle: "\(Int((vol * 100).rounded()))%",
            symbol: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        )
    }

    private func readVolume() -> Float {
        var devAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &devAddress, 0, nil, &size, &deviceID
        ) == noErr, deviceID != 0 else {
            return 0.5
        }
        var volAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Float = 0
        var volSize = UInt32(MemoryLayout<Float>.size)
        if AudioObjectGetPropertyData(deviceID, &volAddress, 0, nil, &volSize, &value) == noErr {
            return max(0, min(1, value))
        }
        volAddress.mElement = 1
        if AudioObjectGetPropertyData(deviceID, &volAddress, 0, nil, &volSize, &value) == noErr {
            return max(0, min(1, value))
        }
        return 0.5
    }

    private func writeVolume(_ level: Float) {
        let clamped = max(0, min(1, level))
        var devAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &devAddress, 0, nil, &size, &deviceID
        ) == noErr, deviceID != 0 else {
            return
        }
        var value = clamped
        let volSize = UInt32(MemoryLayout<Float>.size)
        var volAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectSetPropertyData(deviceID, &volAddress, 0, nil, volSize, &value) != noErr {
            volAddress.mElement = 1
            _ = AudioObjectSetPropertyData(deviceID, &volAddress, 0, nil, volSize, &value)
            volAddress.mElement = 2
            _ = AudioObjectSetPropertyData(deviceID, &volAddress, 0, nil, volSize, &value)
        }
    }
}

@MainActor
final class AudioControlManager: ObservableObject {
    static let shared = AudioControlManager()
    static var isDropletEnabled: Bool { shared.isEnabled }
    @Published var isEnabled = true
    private init() {}
}

@MainActor
final class MicrophoneMuteManager: ObservableObject {
    static let shared = MicrophoneMuteManager()
    @Published var isMuted: Bool = false

    private init() {
        isMuted = readMuteState()
    }

    func toggleMute() {
        let next = !readMuteState()
        writeMuteState(next)
        isMuted = readMuteState()
    }

    func toggle() {
        toggleMute()
    }

    private func defaultInputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID) == noErr,
              deviceID != 0 else { return nil }
        return deviceID
    }

    private func readMuteState() -> Bool {
        guard let device = defaultInputDevice() else { return isMuted }
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(device, &muteAddr, 0, nil, &size, &muted) == noErr {
            return muted != 0
        }
        return isMuted
    }

    private func writeMuteState(_ muted: Bool) {
        guard let device = defaultInputDevice() else { return }
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectSetPropertyData(device, &muteAddr, 0, nil, size, &value) != noErr {
            muteAddr.mElement = 1
            _ = AudioObjectSetPropertyData(device, &muteAddr, 0, nil, size, &value)
        }
    }
}

// MARK: - Island / Shelf state bridges

struct DroppedItem: Identifiable, Hashable, Sendable {
    let id: UUID
    let url: URL
    var name: String { url.lastPathComponent }
    var isDirectory: Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    init(id: UUID = UUID(), url: URL) {
        self.id = id
        self.url = url
    }

    func copyToClipboard() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([url as NSURL])
    }
}

@MainActor
final class DroppyState: ObservableObject {
    static let shared = DroppyState()

    @Published var shelfItems: [DroppedItem] = []
    @Published var basketItems: [DroppedItem] = []
    @Published var shelfPowerFolders: [DroppedItem] = []

    private init() {}

    func isExpanded(for _: CGDirectDisplayID? = nil) -> Bool {
        false
    }

    func addItems(from urls: [URL]) {
        for url in urls where !shelfItems.contains(where: { $0.url == url }) {
            shelfItems.append(DroppedItem(url: url))
        }
    }
}

@MainActor
final class NotchWindowController {
    static let shared = NotchWindowController()
    private init() {}

    static func makeMainThreadEventMonitorHandler(_ handler: @escaping @MainActor (NSEvent) -> Void) -> (NSEvent) -> Void {
        { event in
            DispatchQueue.main.async {
                handler(event)
            }
        }
    }

    static func makeMainThreadLocalEventMonitorHandler(_ handler: @escaping @MainActor (NSEvent) -> NSEvent?) -> (NSEvent) -> NSEvent? {
        { event in
            if Thread.isMainThread {
                return MainActor.assumeIsolated { handler(event) }
            }
            return event
        }
    }
}

@MainActor
final class DragMonitor: ObservableObject {
    static let shared = DragMonitor()
    @Published var isDragging = false
    @Published var dragLocation: NSPoint = .zero

    private init() {}

    func forceSetDragging(_ dragging: Bool, location: NSPoint) {
        isDragging = dragging
        dragLocation = location
    }
}

@MainActor
final class FloatingBasketWindowController {
    static let shared = FloatingBasketWindowController()
    private init() {}

    static func addItemsFromExternalSource(_ urls: [URL]) {
        DroppyState.shared.addItems(from: urls)
    }
}

@MainActor
final class DroppyStatusItemController {
    static let shared = DroppyStatusItemController()
    var commandSourceApplication: NSRunningApplication? = nil
    private init() {}
}

// MARK: - HUD & Notification HUD bridges

@MainActor
final class HUDManager: ObservableObject {
    static let shared = HUDManager()

    @Published var activePresentationSignature: String? = nil
    @Published var outgoingClosingPresentationSignature: String? = nil

    private init() {}

    func show(title: String, subtitle: String? = nil, symbol: String = "info.circle") {
        let sig = "\(title)|\(subtitle ?? "")"
        activePresentationSignature = sig
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            if self.activePresentationSignature == sig {
                self.activePresentationSignature = nil
            }
        }
    }
}

@MainActor
final class NotificationHUDManager: ObservableObject {
    static let shared = NotificationHUDManager()
    @Published var isMonitoring = false

    private init() {}

    func startMonitoring() {
        isMonitoring = true
    }

    func showDueSoonNotification(
        title: String,
        subtitle: String = "",
        body _: String? = nil,
        playChime _: Bool = false,
        onOpen _: (() -> Void)? = nil
    ) {
        HUDManager.shared.show(title: title, subtitle: subtitle, symbol: "bell.badge.fill")
    }
}

// MARK: - Weather & System stats droplet state

enum WeatherDropletState {
    @MainActor static func isActive() -> Bool { true }
}

enum SystemStatsDropletState {
    @MainActor static func isActive() -> Bool { true }
}

// MARK: - Notes, ToDo & Obsidian

struct QuickNote: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var title: String
    var body: String
    var updatedAt: Date = Date()
    var content: String { body }
    var derivedTitle: String { title }
    var derivedPreview: String { body }
    var isBlank: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

@MainActor
final class QuickNotesManager: ObservableObject {
    static let shared = QuickNotesManager()
    @Published var notes: [QuickNote] = []

    private var storageURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Allie", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("quick_notes.json")
    }

    private init() {
        load()
    }

    func openNote(_ note: QuickNote) {
        if !notes.contains(where: { $0.id == note.id }) {
            notes.insert(note, at: 0)
            save()
        }
    }

    func openNote(id: UUID) {
        guard let note = notes.first(where: { $0.id == id }) else { return }
        openNote(note)
    }

    func saveNote(_ note: QuickNote) {
        var updated = note
        updated.updatedAt = Date()
        if let idx = notes.firstIndex(where: { $0.id == note.id }) {
            notes[idx] = updated
        } else {
            notes.insert(updated, at: 0)
        }
        save()
    }

    func deleteNote(id: UUID) {
        notes.removeAll { $0.id == id }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([QuickNote].self, from: data) else { return }
        notes = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(notes) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }
}

enum ExternalToDoSource: String, Codable, Sendable {
    case reminders
    case calendar
}

struct ToDoItem: Identifiable, Codable, Hashable, Sendable {
    enum Priority: String, Codable, CaseIterable, Sendable {
        case low
        case normal
        case high

        var localizedTitle: String {
            switch self {
            case .low: return "Low"
            case .normal: return "Normal"
            case .high: return "High"
            }
        }
    }

    var id: UUID = UUID()
    var title: String
    var isCompleted: Bool = false
    var dueDate: Date? = nil
    var priority: Priority = .normal
    var externalSource: ExternalToDoSource? = nil
}

@MainActor
final class ToDoManager: ObservableObject {
    static let shared = ToDoManager()
    @Published var items: [ToDoItem] = []
    @Published var quickOpenShortcut: VelaSavedShortcut? = nil

    private init() {}

    func bootstrapIfNeeded() {}
    func triggerQuickOpenFromThunderstorm() {}

    func addItem(_ title: String, priority: ToDoItem.Priority = .normal, dueDate: Date? = nil) {
        let item = ToDoItem(title: title, isCompleted: false, dueDate: dueDate, priority: priority)
        items.append(item)
        RemindersMonitor.shared.add(title)
    }

    func addItem(title: String, priority: ToDoItem.Priority = .normal, dueDate: Date? = nil) {
        addItem(title, priority: priority, dueDate: dueDate)
    }

    func refreshFromReminders() {
        items = RemindersMonitor.shared.items.map {
            ToDoItem(id: UUID(), title: $0.title, isCompleted: false, dueDate: $0.due)
        }
    }
}

@MainActor
final class ObsidianVaultNotesManager: ObservableObject {
    struct VaultNote: Identifiable, Hashable, Sendable {
        var id: String
        var title: String
        var url: URL
        var modifiedAt: Date = Date()
        var updatedAt: Date { modifiedAt }
        var relativePath: String { url.lastPathComponent }
        var content: String = ""
        var derivedTitle: String { title }
        var derivedPreview: String { content }
        var isBlank: Bool { title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static let shared = ObsidianVaultNotesManager()
    @Published var vaultURL: URL? = nil {
        didSet {
            UserDefaults.standard.set(vaultURL?.path, forKey: "allie.obsidian.vaultPath")
            scanVault()
        }
    }
    @Published var notes: [VaultNote] = []
    @Published var openNoteID: String? = nil

    private init() {
        if let saved = UserDefaults.standard.string(forKey: "allie.obsidian.vaultPath"),
           FileManager.default.fileExists(atPath: saved) {
            vaultURL = URL(fileURLWithPath: saved, isDirectory: true)
            scanVault()
        }
    }

    func scanVault() {
        guard let vaultURL else {
            notes = []
            return
        }
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: vaultURL,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return }
        var found: [VaultNote] = []
        for case let fileURL as URL in enumerator where fileURL.pathExtension.lowercased() == "md" {
            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey])
            let preview = (try? String(contentsOf: fileURL, encoding: .utf8)).map { String($0.prefix(240)) } ?? ""
            found.append(VaultNote(
                id: fileURL.path,
                title: fileURL.deletingPathExtension().lastPathComponent,
                url: fileURL,
                modifiedAt: values?.contentModificationDate ?? Date(),
                content: preview
            ))
            if found.count >= 500 { break }
        }
        notes = found.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    func openInObsidian(_ note: VaultNote) {
        guard let vaultURL else {
            NSWorkspace.shared.open(note.url)
            return
        }
        var comps = URLComponents(string: "obsidian://open")
        comps?.queryItems = [
            URLQueryItem(name: "vault", value: vaultURL.lastPathComponent),
            URLQueryItem(name: "file", value: note.url.lastPathComponent),
        ]
        if let url = comps?.url {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open(note.url)
        }
    }
}

// MARK: - Caffeine / Stay Awake (real IOPMAssertion!)

enum CaffeineMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case displayOnly
    case systemOnly
    case both

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .displayOnly: return "Keep display awake"
        case .systemOnly: return "Keep system awake"
        case .both: return "Keep display & system awake"
        }
    }
}

struct CaffeineDuration: Identifiable, Hashable, Sendable {
    let id: String
    let displayName: String
    let seconds: TimeInterval?

    static let indefinite = CaffeineDuration(id: "indefinite", displayName: "Indefinitely", seconds: nil)

    static let minutePresets: [CaffeineDuration] = [
        CaffeineDuration(id: "15m", displayName: "15 minutes", seconds: 15 * 60),
        CaffeineDuration(id: "30m", displayName: "30 minutes", seconds: 30 * 60),
        CaffeineDuration(id: "45m", displayName: "45 minutes", seconds: 45 * 60),
    ]

    static let hourPresets: [CaffeineDuration] = [
        CaffeineDuration(id: "1h", displayName: "1 hour", seconds: 3600),
        CaffeineDuration(id: "2h", displayName: "2 hours", seconds: 7200),
        CaffeineDuration(id: "4h", displayName: "4 hours", seconds: 14400),
    ]
}

@MainActor
final class CaffeineManager: ObservableObject {
    static let shared = CaffeineManager()

    @Published private(set) var isActive: Bool = false
    @Published private(set) var currentMode: CaffeineMode = .displayOnly
    private var assertionID: IOPMAssertionID = 0
    private var expiryTask: Task<Void, Never>?

    private init() {}

    func activate(duration: CaffeineDuration, mode: CaffeineMode) async -> Bool {
        deactivate()
        let type: CFString = (mode == .systemOnly)
            ? kIOPMAssertionTypePreventUserIdleSystemSleep as CFString
            : kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString
        var id: IOPMAssertionID = 0
        let status = IOPMAssertionCreateWithName(
            type,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Allie Stay Awake" as CFString,
            &id
        )
        guard status == kIOReturnSuccess else { return false }
        assertionID = id
        currentMode = mode
        isActive = true
        if let seconds = duration.seconds {
            expiryTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                if !Task.isCancelled {
                    self?.deactivate()
                }
            }
        }
        return true
    }

    func deactivate() {
        expiryTask?.cancel()
        expiryTask = nil
        if assertionID != 0 {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
        }
        isActive = false
    }

    func deactivateWithAuthorization() async -> Bool {
        deactivate()
        return true
    }
}

// MARK: - Permissions, Input & System helpers

enum PermissionCapabilityKind: String, CaseIterable, Sendable {
    case accessibility
    case inputMonitoring
    case screenRecording
    case microphone
    case calendar
    case calendars
    case reminders
    case fullDiskAccess
    case bluetooth
    case camera
}

enum SystemPermissionPromptGate {
    static func canPrompt(for _: PermissionCapabilityKind) -> Bool { true }
    static func begin(_ _: PermissionCapabilityKind) -> Bool { true }
    static func end(_ _: PermissionCapabilityKind) {}
}

enum OnboardingPermissionDriver {
    static let capabilityDidChangeNotification = NSNotification.Name("allie.permission.capabilityDidChange")

    @MainActor
    static func openSettings(for kind: PermissionCapabilityKind) {
        switch kind {
        case .accessibility: AlliePermissionManager.shared.openAccessibilitySettings()
        case .inputMonitoring: AlliePermissionManager.shared.openInputMonitoringSettings()
        default:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @MainActor
    static func triggerGrant(for kind: PermissionCapabilityKind, sourceFrameInScreen _: CGRect = .zero, delay _: TimeInterval = .zero) {
        openSettings(for: kind)
    }

    @MainActor
    static func triggerGrant(_ kind: PermissionCapabilityKind, sourceFrameInScreen _: CGRect = .zero, delay _: TimeInterval = .zero) {
        openSettings(for: kind)
    }
}

final class BluetoothPermissionRequester: @unchecked Sendable {
    static let shared = BluetoothPermissionRequester()
    static let authorizationDidChangeNotification = NSNotification.Name("allie.bluetooth.authorizationDidChange")
    private init() {}
    static func ensureAuthorized() async -> Bool { true }
    func request() {}
}

enum FullDiskAccessProbe {
    struct ProbeResult: Sendable {
        var verdict: Status
    }

    enum Status: Sendable {
        case granted
        case denied
    }

    static func hasAccess() -> Bool {
        let testURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Safari/CloudTabs.db")
        return FileManager.default.isReadableFile(atPath: testURL.path)
    }

    static func probeInProcess() -> ProbeResult {
        ProbeResult(verdict: hasAccess() ? .granted : .denied)
    }
}

enum LockScreenSessionLockProbe {
    static func isLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    static func isSessionLocked() -> Bool {
        isLocked()
    }
}

enum KeyboardLayoutPasteShortcutResolver {
    static func pasteKeyCode() -> UInt16 { 9 } // 'v'
    static func currentPasteKeyCode() -> UInt16? { pasteKeyCode() }
}

enum AppleScriptRuntime {
    @discardableResult
    static func run(_ source: String) -> (output: String?, error: NSDictionary?) {
        var errorDict: NSDictionary?
        let script = NSAppleScript(source: source)
        let result = script?.executeAndReturnError(&errorDict)
        return (result?.stringValue, errorDict)
    }

    @discardableResult
    static func execute(_ source: String) -> (output: String?, error: NSDictionary?) {
        run(source)
    }

    @discardableResult
    static func execute<T>(_ work: () -> T) -> T {
        work()
    }
}

// MARK: - Wallpaper, Analytics & Misc shims

@MainActor
final class DesktopWallpaperService {
    static let shared = DesktopWallpaperService()
    private init() {}

    nonisolated func currentWallpaperURL(for screen: NSScreen? = nil) -> URL? {
        guard let screen else { return nil }
        return NSWorkspace.shared.desktopImageURL(for: screen)
    }

    nonisolated static func isStockSystemWallpaper(_ url: URL) -> Bool {
        url.path.hasPrefix("/System/Library/Desktop Pictures")
    }

    nonisolated static func decode(url: URL, maxDimension _: CGFloat) -> CGImage? {
        guard let image = NSImage(contentsOf: url) else { return nil }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}

@MainActor
final class ModernWallpaperStore: ObservableObject {
    static let shared = ModernWallpaperStore()
    nonisolated static func wallpaperURL(forDisplayUUID _: String) -> URL? {
        nil
    }
    @Published var currentURL: URL? = nil
    private init() {}
}

final class AnalyticsService: @unchecked Sendable {
    static let shared = AnalyticsService()
    var isDisabled: Bool = true
    private init() {}
    static func track(_ _: String, properties _: [String: Any] = [:]) {}
    func track(_ _: String, properties _: [String: Any] = [:]) {}
    func trackExtensionActivation(_ _: String) {}
    func trackExtensionActivation(extensionId _: String) {}
}

enum TransformSymbol {
    static let defaultName = "arrow.triangle.2.circlepath"
    static let name = "arrow.triangle.2.circlepath"
}

enum DroppyCloudSource {
    static var isAvailable: Bool { false }
    static let droppyCloud = DroppyCloudIconKey()
}

struct DroppyCloudIconKey: Hashable, Sendable {
    var catalogIconKey: String = "droppy-cloud"
}

@MainActor
final class TransformWindowController {
    static let shared = TransformWindowController()
    private init() {}
    func present(for _: URL? = nil) {}
    func present(urls _: [URL]) {}
}

enum ElementCaptureMode: String, CaseIterable, Sendable {
    case element
    case area
    case window
    case fullscreen
    case scrolling
    case colorPicker
    case allInOne
    case recording
    case watch

    var isAvailable: Bool { true }
    var icon: String { "viewfinder" }

    var displayName: String {
        switch self {
        case .element: return "Element"
        case .area: return "Area"
        case .window: return "Window"
        case .fullscreen: return "Fullscreen"
        case .scrolling: return "Scrolling"
        case .colorPicker: return "Color Picker"
        case .allInOne: return "All-in-One"
        case .recording: return "Recording"
        case .watch: return "Watch"
        }
    }
}

struct VoiceRecordingInfoItem: Identifiable, Hashable, Sendable {
    var id: UUID = UUID()
    var url: URL
    var createdAt: Date = Date()
    var title: String { url.deletingPathExtension().lastPathComponent }
    var durationString: String = "0:00"
}

struct OCRHistoryItem: Identifiable, Hashable, Sendable {
    struct Source: Hashable, Sendable {
        var title: String
    }

    var id: UUID = UUID()
    var text: String
    var plainText: String { text }
    var markdown: String { text }
    var source: Source = Source(title: "OCR")
    var createdAt: Date = Date()
    var date: Date { createdAt }
}

@MainActor
final class VoiceTranscribeTextInserter {
    static let shared = VoiceTranscribeTextInserter()
    private init() {}

    struct PasteboardSnapshot {
        let items: [[NSPasteboard.PasteboardType: Data]]
    }

    func insert(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    static func snapshotPasteboard(_ pasteboard: NSPasteboard = .general) -> PasteboardSnapshot {
        let items: [[NSPasteboard.PasteboardType: Data]] = (pasteboard.pasteboardItems ?? []).map { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            return dict
        }
        return PasteboardSnapshot(items: items)
    }

    static func restore(_ snapshot: PasteboardSnapshot, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        let pbItems: [NSPasteboardItem] = snapshot.items.map { dict in
            let item = NSPasteboardItem()
            for (type, data) in dict {
                item.setData(data, forType: type)
            }
            return item
        }
        if !pbItems.isEmpty {
            pasteboard.writeObjects(pbItems)
        }
    }
}

@MainActor
final class FFmpegInstallManager: ObservableObject {
    static let shared = FFmpegInstallManager()
    @Published var isInstalled: Bool = FileManager.default.fileExists(atPath: "/opt/homebrew/bin/ffmpeg")
        || FileManager.default.fileExists(atPath: "/usr/local/bin/ffmpeg")
    @Published var isInstalling: Bool = false
    @Published var installProgress: String = ""
    @Published var installError: String? = nil
    private init() {}

    func checkInstallationStatus() {}
    func installFFmpeg() async {}
}

@MainActor
final class AIInstallManager: ObservableObject {
    static let shared = AIInstallManager()
    @Published var isInstalled: Bool = false
    @Published var isInstalling: Bool = false
    @Published var installProgress: String = ""
    @Published var installProgressDetail: String = ""
    @Published var installError: String? = nil
    private init() {}

    func checkInstallationStatus() {}
    func uninstallTransparentBackground() async {}
}

enum LowBatteryMode {
    static let didChangeNotification = NSNotification.Name("allie.lowBatteryMode.didChange")
    static var isEnabled: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    static var isActiveNow: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
}
