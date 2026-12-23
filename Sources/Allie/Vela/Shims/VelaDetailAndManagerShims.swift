import AppKit
import AVFoundation
import CoreImage
import DroppyKit
import SwiftUI
import Vision

// MARK: - Helper environment & modifiers

private struct ExtensionDetailHeroTypeKey: EnvironmentKey {
    static let defaultValue: ExtensionType = .thunderstorm
}

extension EnvironmentValues {
    var extensionDetailHeroType: ExtensionType {
        get { self[ExtensionDetailHeroTypeKey.self] }
        set { self[ExtensionDetailHeroTypeKey.self] = newValue }
    }
}

extension ExtensionType {
    var categoryColor: Color {
        switch self {
        case .thunderstorm: return .orange
        case .weather: return .blue
        case .systemStats: return .green
        case .appleMusic, .spotify, .lyrics, .kaset: return .pink
        case .camera, .elementCapture, .ocr: return .purple
        default: return .accentColor
        }
    }

    func setRemoved(_ removed: Bool) {
        UserDefaults.standard.set(removed, forKey: Self.removedDefaultsKey(for: self))
    }

    func prepareForRemoval() -> Bool { true }
}

extension View {
    func droppySectionAccent(_ color: Color) -> some View {
        self.tint(color)
    }
}

// MARK: - Generic reusable extension info view

struct ExtensionInfoView: View {
    var extensionType: ExtensionType = .thunderstorm
    var title: String? = nil
    var subtitle: String? = nil

    init(extensionType: ExtensionType = .thunderstorm, title: String? = nil, subtitle: String? = nil, installCount _: Int? = nil, settingsSections _: AnyView? = nil) {
        self.extensionType = extensionType
        self.title = title
        self.subtitle = subtitle
    }

    init(_ _: Any? = nil, _ _: Any? = nil, _ _: Any? = nil) {
        self.extensionType = .thunderstorm
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: extensionType.icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(extensionType.categoryColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title ?? extensionType.title)
                        .font(.system(size: 15, weight: .semibold))
                    Text(subtitle ?? "Integrated with Allie")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Shelf widget preview views

struct ShelfWeatherCardView: View {
    var compactLayout: Bool = false
    var cornerRadius: CGFloat = 16
    var isHostShelfTransitioning: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Weather", systemImage: "cloud.sun.fill")
                .font(.system(size: 12, weight: .semibold))
            Text("Live forecast in Allie")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(10)
    }
}

struct MediaPlayerView: View {
    var musicManager: MusicManager? = nil
    var contentPaddingOverride: EdgeInsets = EdgeInsets()
    var useAdaptiveForegroundsForTransparentNotch: Bool = false
    var allowAmbientGestures: Bool = true
    var hostDisplayID: CGDirectDisplayID? = nil
    var allowsLyricsWidgetPresentation: Bool = false
    var animateContentEntry: Bool = true
    var showAlbumArt: Bool = true
    var showVisualizer: Bool = true
    var showTitle: Bool = true
    var prefersTightEmbeddedHeight: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(musicManager?.title.isEmpty == false ? (musicManager?.title ?? "") : "Now Playing", systemImage: "music.note")
                .font(.system(size: 12, weight: .semibold))
            if let artist = musicManager?.artist, !artist.isEmpty {
                Text(artist).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(10)
    }
}

struct SnapCameraNotchView: View {
    var manager: CameraManager? = nil
    var contentPaddingOverride: EdgeInsets = EdgeInsets()
    var widgetPreviewMode: Bool = false
    var prefersIntrinsicHeight: Bool = false
    var useAdaptiveForegroundsForTransparentNotch: Bool = false
    var body: some View {
        Label("Camera", systemImage: "camera.fill").padding(10)
    }
}

struct VoiceTranscribeShelfView: View {
    var compact: Bool = false
    var useAdaptiveForegroundsForTransparentNotch: Bool = false
    var body: some View {
        Label("Voice Transcribe", systemImage: "waveform").padding(10)
    }
}

struct SystemStatsShelfWidgetView: View {
    var compact: Bool = false
    var contentPaddingOverride: EdgeInsets = EdgeInsets()
    var useAdaptiveForegroundsForTransparentNotch: Bool = false
    var mountsLiveSampling: Bool = true
    var isHostShelfTransitioning: Bool = false
    var rendersOnGlassOverride: Bool = false

    var body: some View {
        let r = SystemSampler.shared.reading(at: Date())
        VStack(alignment: .leading, spacing: 4) {
            Label("System", systemImage: "gauge")
                .font(.system(size: 12, weight: .semibold))
            Text("CPU \(Int((r.cpu * 100).rounded()))% · RAM \(Int((r.memory * 100).rounded()))%")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(10)
    }
}

struct ShelfWidgetContentCard: View {
    var type: ShelfWidgetType = .files
    var compact: Bool = false
    var useAdaptiveForegroundsForTransparentNotch: Bool = false
    var showTasksCalendarSurfaceButtons: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(type.title, systemImage: type.symbolName)
                .font(.system(size: 12, weight: .semibold))
            Text(type.subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

// MARK: - Detail info / settings views

typealias AIInstallView = ExtensionInfoView
typealias WindowSnapInfoView = ExtensionInfoView
typealias ElementCaptureInfoView = ExtensionInfoView
typealias EmojiPickerInfoView = ExtensionInfoView
typealias MacDuoInfoView = ExtensionInfoView
typealias CleanerInfoView = ExtensionInfoView
typealias WindowSwitcherInfoView = ExtensionInfoView
typealias MCPInfoView = ExtensionInfoView
typealias RingInfoView = ExtensionInfoView
typealias VoiceTranscribeInfoView = ExtensionInfoView
typealias CameraInfoView = ExtensionInfoView
typealias BetterMiceInfoView = ExtensionInfoView
typealias ThawInfoView = ExtensionInfoView
typealias NotificationHUDInfoView = ExtensionInfoView
typealias CaffeineInfoView = ExtensionInfoView
typealias PomodoroInfoView = ExtensionInfoView
typealias TerminalNotchInfoView = ExtensionInfoView
typealias ToDoInfoView = ExtensionInfoView
typealias MeetingControlsInfoView = ExtensionInfoView
typealias QuickshareInfoView = ExtensionInfoView
typealias NotesInfoView = ExtensionInfoView
typealias ObsidianInfoView = ExtensionInfoView
typealias LocalSendInfoView = ExtensionInfoView
typealias WeatherDropletSettingsSection = ExtensionInfoView
typealias SystemStatsDropletSettingsSection = ExtensionInfoView
typealias AudioControlDropletSettingsSection = ExtensionInfoView
typealias OCRDropletSettingsSection = ExtensionInfoView
typealias AICodingHUDInfoView = ExtensionInfoView
typealias MecheyInfoView = ExtensionInfoView
typealias FinderServicesDropletSettingsSection = ExtensionInfoView
typealias AlfredDropletSettingsSection = ExtensionInfoView
typealias LyricsDropletSettingsSection = ExtensionInfoView
typealias SpotifyDropletSettingsSection = ExtensionInfoView
typealias AppleMusicDropletSettingsSection = ExtensionInfoView
typealias KasetDropletSettingsSection = ExtensionInfoView

// MARK: - Extension managers

@MainActor final class CameraManager: ObservableObject {
    static let shared = CameraManager()
    @Published var availableDevices: [AVCaptureDevice] = []
    private init() { refreshAvailableDevices() }
    func refreshAvailableDevices() {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external],
            mediaType: .video,
            position: .unspecified
        )
        availableDevices = session.devices
    }
}
@MainActor final class VoiceTranscribeManager: ObservableObject {
    static let shared = VoiceTranscribeManager()
    @Published var hasTranscript: Bool = false
    @Published var transcriptionResult: String = ""
    @Published var quickRecordShortcut: VelaSavedShortcut? = nil
    @Published var invisiRecordShortcut: VelaSavedShortcut? = nil
    private init() {}
    var syncRecordingsSnapshot: [VoiceRecordingInfoItem] { [] }
    func runQuickRecordFromThunderstorm() {}
    func runInvisiRecordFromThunderstorm() {}
}
@MainActor final class ElementCaptureManager: ObservableObject {
    static let shared = ElementCaptureManager()
    private init() {}
    func shortcut(for _: ElementCaptureMode) -> VelaSavedShortcut? { nil }
    func loadAndStartMonitoring() {}
    func startCaptureMode(_ mode: ElementCaptureMode) {
        switch mode {
        case .colorPicker:
            let sampler = NSColorSampler()
            sampler.show { color in
                guard let color = color?.usingColorSpace(.sRGB) else { return }
                let hex = String(
                    format: "#%02X%02X%02X",
                    Int((color.redComponent * 255).rounded()),
                    Int((color.greenComponent * 255).rounded()),
                    Int((color.blueComponent * 255).rounded())
                )
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(hex, forType: .string)
            }
        case .fullscreen:
            _ = try? Process.run(URL(fileURLWithPath: "/usr/sbin/screencapture"), arguments: ["-c"])
        case .window:
            _ = try? Process.run(URL(fileURLWithPath: "/usr/sbin/screencapture"), arguments: ["-i", "-w", "-c"])
        case .area, .element, .scrolling, .allInOne:
            _ = try? Process.run(URL(fileURLWithPath: "/usr/sbin/screencapture"), arguments: ["-i", "-s", "-c"])
        case .recording:
            _ = try? Process.run(URL(fileURLWithPath: "/usr/sbin/screencapture"), arguments: ["-v", "-i"])
        case .watch:
            _ = try? Process.run(URL(fileURLWithPath: "/usr/sbin/screencapture"), arguments: ["-i", "-c"])
        }
    }
    func startCaptureMode(mode: ElementCaptureMode) {
        startCaptureMode(mode)
    }
}
@MainActor final class RingManager: ObservableObject {
    static let shared = RingManager()
    @Published var shortcut: VelaSavedShortcut? = nil
    private init() {}
    func loadAndStartMonitoring() {}
    func present() {}
}
@MainActor final class AppleMusicController: ObservableObject {
    static let shared = AppleMusicController()
    @Published var isRunning: Bool = false
    @Published var trackTitle: String = ""
    @Published var trackArtist: String = ""
    private init() {}
    func refreshState() {
        let running = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.apple.Music" }
        isRunning = running
        guard running else {
            trackTitle = ""
            trackArtist = ""
            return
        }
        let result = AppleScriptRuntime.run("""
        tell application "Music"
            if player state is playing then
                return (name of current track) & "|||" & (artist of current track)
            end if
        end tell
        return ""
        """)
        if let parts = result.output?.components(separatedBy: "|||"), parts.count == 2 {
            trackTitle = parts[0]
            trackArtist = parts[1]
        }
    }
}
@MainActor final class SpotifyController: ObservableObject {
    static let shared = SpotifyController()
    @Published var isRunning: Bool = false
    @Published var trackTitle: String = ""
    @Published var trackArtist: String = ""
    private init() {}
    func refreshState() {
        let running = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.spotify.client" }
        isRunning = running
        guard running else {
            trackTitle = ""
            trackArtist = ""
            return
        }
        let result = AppleScriptRuntime.run("""
        tell application "Spotify"
            if player state is playing then
                return (name of current track) & "|||" & (artist of current track)
            end if
        end tell
        return ""
        """)
        if let parts = result.output?.components(separatedBy: "|||"), parts.count == 2 {
            trackTitle = parts[0]
            trackArtist = parts[1]
        }
    }
}
@MainActor final class MacDuoManager: ObservableObject {
    static let shared = MacDuoManager()
    private init() {}
    static func refuseActivationIfUnsupported() -> Bool { false }
    func refreshForCurrentPreferences() {}
}
@MainActor final class BackgroundRemovalManager: ObservableObject {
    static let shared = BackgroundRemovalManager()
    private init() {}

    func removeBackground(from image: NSImage) async -> NSImage? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return image }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            guard let observation = request.results?.first else { return image }
            let maskBuffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
            let ciInput = CIImage(cgImage: cgImage)
            let ciMask = CIImage(cvPixelBuffer: maskBuffer)
            guard let filter = CIFilter(name: "CIBlendWithMask") else { return image }
            filter.setValue(ciInput, forKey: kCIInputImageKey)
            filter.setValue(CIImage.empty(), forKey: kCIInputBackgroundImageKey)
            filter.setValue(ciMask, forKey: kCIInputMaskImageKey)
            guard let output = filter.outputImage else { return image }
            let context = CIContext()
            guard let outCG = context.createCGImage(output, from: ciInput.extent) else { return image }
            return NSImage(cgImage: outCG, size: image.size)
        } catch {
            return nil
        }
    }

    func removeBackground(from url: URL) async -> URL? {
        guard let image = NSImage(contentsOf: url),
              let processed = await removeBackground(from: image),
              let tiff = processed.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            return nil
        }
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("allie-nobg-\(UUID().uuidString).png")
        do {
            try png.write(to: outURL, options: .atomic)
            return outURL
        } catch {
            return nil
        }
    }
}
@MainActor final class QuickshareManagerWindowController: ObservableObject {
    static let shared = QuickshareManagerWindowController()
    private init() {}
    static func show() {}
}
@MainActor final class TerminalNotchManager: ObservableObject {
    static let shared = TerminalNotchManager()
    @Published var history: [String] = []
    private init() {}
    func loadSessions() {}

    func runCommand(_ command: String) async -> String {
        history.append(command)
        return await Task.detached(priority: .userInitiated) {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", command]
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
                process.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                return String(data: data, encoding: .utf8) ?? ""
            } catch {
                return error.localizedDescription
            }
        }.value
    }
}
@MainActor final class WindowSwitcherManager: ObservableObject {
    static let shared = WindowSwitcherManager()
    @Published var windowCount: Int = 0
    private init() {}
    func refresh() {
        let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = (CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]]) ?? []
        windowCount = list.filter { ($0[kCGWindowLayer as String] as? Int) == 0 }.count
    }
}
@MainActor final class DroppyMCPController: ObservableObject {
    static let shared = DroppyMCPController()
    private init() {}
    func setEnabled(_ _: Bool) {}
}
@MainActor final class ThawInstallManager: ObservableObject {
    static let shared = ThawInstallManager()
    private init() {}
    func refresh() {}
}
@MainActor final class MeetingControlsManager: ObservableObject {
    static let shared = MeetingControlsManager()
    private init() {}
    func start() {}
}
@MainActor final class BetterMiceManager: ObservableObject {
    static let shared = BetterMiceManager()
    private init() {}
    func refreshForCurrentPreferences() {}
}
@MainActor final class CalendarEventProgressManager: ObservableObject {
    static let shared = CalendarEventProgressManager()
    private init() {}
    func reconcileEnabled() {}
}

enum AlfredExtension {
    static func openSettings() {}
    static func installWorkflow() {}
}
enum SpotifyExtension {
    static func isInstalled() -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil }
    static func performPrimaryAction() {}
}
enum KasetExtension {
    static func isInstalled() -> Bool { false }
    static func performPrimaryAction() {}
}

@MainActor
func openFinderServicesSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
        NSWorkspace.shared.open(url)
    }
}

@MainActor
func droppyRunExtensionEnable(_ _: ExtensionType, action: () -> Void = {}) {
    action()
}

@MainActor
func droppySetExtensionEnabledPreference(_ type: ExtensionType, enabled: Bool) {
    type.setRemoved(!enabled)
}

@MainActor
func droppySetExtensionEnabledPreference(_ type: ExtensionType, _ enabled: Bool) {
    type.setRemoved(!enabled)
}

struct ClipboardSelectionPayload: Sendable {
    enum TextFlavor: Sendable {
        case string
        case stringAndFile
    }

    var text: String = ""
    var items: [ClipboardItem] = []
    var writings: [any Sendable] = []

    static func resolve(
        _ items: [ClipboardItem],
        textFlavor _: TextFlavor = .stringAndFile,
        fileURL _: (ClipboardItem) -> URL? = { _ in nil }
    ) -> ClipboardSelectionPayload {
        ClipboardSelectionPayload(text: "", items: items, writings: [])
    }
}

enum DroppyWebLink {
    static let homepage = URL(string: "https://github.com")!
    @MainActor static func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}

enum ThunderstormEmojiUsage {
    static func record(_ _: String) {}
    static func record(_ _: ThunderstormEmoji) {}
    static func counts() -> [String: Int] { [:] }
}

enum ThunderstormEmojiTagging {
    static func tags(for _: String) -> [String] { [] }
    @MainActor static func promptToAddTag(for _: ThunderstormEmoji, completion: (() -> Void)? = nil) {
        completion?()
    }
}
