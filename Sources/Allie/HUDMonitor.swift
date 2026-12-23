import AppKit
import AudioToolbox
import CoreAudio
import DroppyKit
import IOKit
import SwiftUI

// MARK: - HUD Event

enum HUDEvent: Equatable {
    case volume(Float)
    case brightness(Float)
    case keyboardBacklight(Float)
}

// MARK: - HUD Monitor

/// Detects system volume, display brightness, and keyboard backlight changes
/// and fires them to the notch HUD presentation layer.
///
/// Volume: CoreAudio property listener on the default output device.
/// Brightness: NSWorkspace notification (macOS 14+) + IODisplayConnect polling on change.
/// Keyboard backlight: IOHIDSystem read; not available on all Macs. Gracefully absent when unsupported.
final class HUDMonitor {
    static let shared = HUDMonitor()

    var onEvent: ((HUDEvent) -> Void)?

    // MARK: State

    private var volumeDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var started = false
    private var defaultOutputListener: AudioObjectPropertyListenerBlock?
    private var volumeListeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var lastVolume: Float = -1
    private var lastMuted: Bool?
    private var lastBrightness: Float = -1
    private var lastKeyboard: Float = -1

    // Brightness polling is only done immediately after a change notification to avoid CPU overhead.
    private var brightnessWorkItem: DispatchWorkItem?

    private var observers: [NSObjectProtocol] = []

    private init() {}

    // MARK: Start

    func start() {
        guard !started else { return }
        started = true
        installVolumeListener()
        installBrightnessListener()
        // Initial reads so we have baseline values.
        lastVolume = currentVolume() ?? 0
        lastBrightness = currentBrightness() ?? 0
        lastKeyboard = currentKeyboardBacklight() ?? 0
    }

    // MARK: - Volume (CoreAudio)

    private func installVolumeListener() {
        guard defaultOutputListener == nil else { return }
        // Watch the default output device for changes.
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let listener: AudioObjectPropertyListenerBlock = {
            [weak self] _, _ in self?.defaultDeviceChanged()
        }
        let result = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        guard result == noErr else { return }
        defaultOutputListener = listener
        defaultDeviceChanged()
    }

    private func defaultDeviceChanged() {
        removeVolumeListeners()
        volumeDeviceID = kAudioObjectUnknown
        // Find the new default output device.
        var deviceID: AudioDeviceID = kAudioObjectUnknown
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID)
        guard deviceID != kAudioObjectUnknown else { return }
        volumeDeviceID = deviceID
        // The system's virtual main volume is the value changed by the Mac volume keys. Many
        // HDMI, USB, and virtual outputs do not publish a hardware scalar volume property.
        let virtualVolumeAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        addVolumeListener(deviceID: deviceID, address: virtualVolumeAddress) { [weak self] _, _ in
            self?.volumeChanged()
        }
        // Install listener on master (0) and left/right channels (1, 2) + mute.
        for element: UInt32 in [kAudioObjectPropertyElementMain, 1, 2] {
            let volAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            addVolumeListener(deviceID: deviceID, address: volAddr) { [weak self] _, _ in
                self?.volumeChanged()
            }
        }
        let muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        addVolumeListener(deviceID: deviceID, address: muteAddr) { [weak self] _, _ in
            self?.volumeChanged()
        }
        lastVolume = currentVolume() ?? -1
        lastMuted = currentMuted()
    }

    private func addVolumeListener(
        deviceID: AudioDeviceID,
        address: AudioObjectPropertyAddress,
        listener: @escaping AudioObjectPropertyListenerBlock
    ) {
        var listenerAddress = address
        guard AudioObjectHasProperty(deviceID, &listenerAddress) else { return }
        guard AudioObjectAddPropertyListenerBlock(deviceID, &listenerAddress, .main, listener) == noErr else { return }
        volumeListeners.append((address, listener))
    }

    private func removeVolumeListeners() {
        for (storedAddress, listener) in volumeListeners {
            var address = storedAddress
            AudioObjectRemovePropertyListenerBlock(volumeDeviceID, &address, .main, listener)
        }
        volumeListeners.removeAll()
    }

    private func volumeChanged() {
        guard AppSettings.shared.hudSettings.soundEnabled else { return }
        guard let vol = currentVolume() else { return }
        let muted = currentMuted() ?? false
        // Suppress micro-changes (rounding noise from CoreAudio).
        guard abs(vol - lastVolume) > 0.01 || muted != lastMuted else { return }
        lastVolume = vol
        lastMuted = muted
        onEvent?(.volume(muted ? 0 : vol))
    }

    func currentVolume() -> Float? {
        guard volumeDeviceID != kAudioObjectUnknown else { return nil }
        // Read the OS-controlled volume first. A device's hardware scalar is absent on many
        // external outputs even though macOS still has a software volume for them.
        var virtualAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<Float32>.size)
        var volume: Float32 = 0
        if AudioObjectHasProperty(volumeDeviceID, &virtualAddress),
           AudioObjectGetPropertyData(volumeDeviceID, &virtualAddress, 0, nil, &size, &volume) == noErr,
           volume.isFinite {
            return min(1, max(0, volume))
        }

        // Try hardware master scalar, then fall back to a left/right channel average.
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        size = UInt32(MemoryLayout<Float32>.size)
        volume = 0
        let result = AudioObjectGetPropertyData(volumeDeviceID, &addr, 0, nil, &size, &volume)
        if result == noErr, volume.isFinite { return min(1, max(0, volume)) }

        // No master level — average across the first few channels.
        var channelVols: [Float32] = []
        for channel: UInt32 in 1...2 {
            addr.mElement = channel
            var v: Float32 = 0
            if AudioObjectGetPropertyData(volumeDeviceID, &addr, 0, nil, &size, &v) == noErr {
                channelVols.append(v)
            }
        }
        guard !channelVols.isEmpty else { return nil }
        let average = channelVols.reduce(0, +) / Float(channelVols.count)
        return average.isFinite ? min(1, max(0, average)) : nil
    }

    private func currentMuted() -> Bool? {
        guard volumeDeviceID != kAudioObjectUnknown else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(volumeDeviceID, &address) else { return nil }
        var size = UInt32(MemoryLayout<UInt32>.size)
        var muted: UInt32 = 0
        guard AudioObjectGetPropertyData(volumeDeviceID, &address, 0, nil, &size, &muted) == noErr else { return nil }
        return muted != 0
    }

    // MARK: - Brightness (IODisplay)

    private func installBrightnessListener() {
        // The reliable cross-version approach: listen to the distributed notification
        // that System Preferences / Control Center posts.
        let distributed = DistributedNotificationCenter.default()
        let obs = distributed.addObserver(
            forName: Notification.Name("com.apple.screenbrightness.change"),
            object: nil, queue: .main
        ) { [weak self] _ in self?.scheduleBrightnessCheck() }
        observers.append(obs)

        // Also listen via IOKit display connect notification for immediate response.
        installIODisplayListener()
    }

    private func scheduleBrightnessCheck() {
        brightnessWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.checkBrightness() }
        brightnessWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    private func checkBrightness() {
        guard AppSettings.shared.hudSettings.brightnessEnabled else { return }
        guard let b = currentBrightness() else { return }
        guard abs(b - lastBrightness) > 0.01 else { return }
        lastBrightness = b
        onEvent?(.brightness(b))
    }

    /// Read brightness via CoreDisplay / IOKit.
    func currentBrightness() -> Float? {
        // Use the main display's brightness via IOKit.
        let mainDisplayID = CGMainDisplayID()
        return IODisplayBrightnessReader.read(displayID: mainDisplayID)
    }

    private var displayNotifyPort: IONotificationPortRef?
    private var displayIterator: io_iterator_t = 0

    private func installIODisplayListener() {
        // Register for IODisplayConnect service notifications so we catch brightness changes
        // that come through IOKit rather than distributed notifications.
        let port = IONotificationPortCreate(kIOMainPortDefault)
        guard let port else { return }
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        var iterator: io_iterator_t = 0
        let result = IOServiceAddMatchingNotification(
            port,
            kIOFirstMatchNotification,
            IOServiceMatching("IODisplayConnect"),
            { ctx, _ in
                guard let ctx else { return }
                let monitor = Unmanaged<HUDMonitor>.fromOpaque(ctx).takeUnretainedValue()
                monitor.scheduleBrightnessCheck()
            },
            Unmanaged.passUnretained(self).toOpaque(),
            &iterator
        )
        if result == KERN_SUCCESS {
            displayNotifyPort = port
            displayIterator = iterator
            // Drain the initial notification.
            var service: io_object_t = IOIteratorNext(iterator)
            while service != 0 {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
        } else {
            IONotificationPortDestroy(port)
        }
    }

    // MARK: - Keyboard Backlight (IOHIDSystem)

    /// Keyboard backlight is hardware-dependent. MacBooks have it; external keyboards and
    /// iMacs/Mac minis do not. Returns nil when unsupported.
    func currentKeyboardBacklight() -> Float? {
        return KeyboardBacklightReader.currentLevel()
    }

    // MARK: - Public Key-down Trigger (for brightness F-key presses)

    func volumeKeyPressed() {
        // CoreAudio may publish the updated virtual volume just after the system-defined key
        // event, so this is a fallback alongside the device property listener.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.volumeChanged()
        }
    }

    /// Called by the global key monitor when F1/F2 or brightness keys are pressed,
    /// so we immediately check brightness without waiting for the distributed notification.
    func brightnessKeyPressed() {
        scheduleBrightnessCheck()
    }

    /// Called when F5/F6 or keyboard backlight keys are pressed.
    func keyboardBacklightKeyPressed() {
        guard AppSettings.shared.hudSettings.keyboardBacklightEnabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            guard let level = self.currentKeyboardBacklight() else { return }
            guard abs(level - self.lastKeyboard) > 0.02 else { return }
            self.lastKeyboard = level
            self.onEvent?(.keyboardBacklight(level))
        }
    }
}

// MARK: - IODisplay Brightness Reader

enum IODisplayBrightnessReader {
    static func read(displayID: CGDirectDisplayID) -> Float? {
        ioKitBrightness(displayID: displayID)
    }

    private static func ioKitBrightness(displayID: CGDirectDisplayID) -> Float? {
        // CGDisplayIOServicePort was removed in macOS 12. Find the service via IOKit matching.
        let matching = IOServiceMatching("IODisplayConnect") as NSMutableDictionary
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        let vendor = CGDisplayVendorNumber(displayID)
        let product = CGDisplayModelNumber(displayID)
        let serial = CGDisplaySerialNumber(displayID)
        var matchingService: io_service_t = 0
        var service = IOIteratorNext(iterator)
        while service != 0 {
            let displayInfo = IODisplayCreateInfoDictionary(service, UInt32(kIODisplayOnlyPreferredName))?
                .takeRetainedValue() as? NSDictionary ?? NSDictionary()
            let serviceVendor = (displayInfo["DisplayVendorID"] as? NSNumber)?.uint32Value
            let serviceProduct = (displayInfo["DisplayProductID"] as? NSNumber)?.uint32Value
            let serviceSerial = (displayInfo["DisplaySerialNumber"] as? NSNumber)?.uint32Value
            if serviceVendor == vendor, serviceProduct == product,
               serial == 0 || serviceSerial == serial {
                matchingService = service
                break
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        if service != 0, service != matchingService { IOObjectRelease(service) }
        guard matchingService != 0 else { return nil }
        defer { IOObjectRelease(matchingService) }
        var brightness: Float = 0
        guard IODisplayGetFloatParameter(matchingService, 0, kIODisplayBrightnessKey as CFString, &brightness) == kIOReturnSuccess else {
            return nil
        }
        return brightness
    }
}

// MARK: - Keyboard Backlight Reader

enum KeyboardBacklightReader {
    /// Returns the keyboard backlight level in 0…1, or nil if not supported on this Mac.
    ///
    /// Uses IOHIDSystem's keyboard backlight property. Supported on MacBook Pro/Air with
    /// built-in keyboards. Not supported on Mac mini, Mac Pro, Mac Studio, or iMac.
    /// Not supported on external keyboards.
    static func currentLevel() -> Float? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("AppleHIDKeyboard"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        // The keyboard backlight lives in the IOHIDSystem service, not AppleHIDKeyboard directly.
        // Try the standard IOHIDSystem approach.
        return readFromHIDSystem()
    }

    private static func readFromHIDSystem() -> Float? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var iterator: io_connect_t = 0
        let result = IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &iterator)
        guard result == KERN_SUCCESS else { return nil }
        defer { IOServiceClose(iterator) }

        var level: Double = 0
        // IOHIDGetParameter with kHIDKeyboardIlluminationKey is a private API path.
        // We use the public IOHIDGetModifierLockState analogue: NX_KEYBOARDBACKLIGHTLEVEL
        let key = "KeyboardBacklightLevel" as CFString
        var typeRef: Unmanaged<CFTypeRef>?
        let r = IOHIDCopyCFTypeParameter(iterator, key, &typeRef)
        guard r == KERN_SUCCESS, let ref = typeRef?.takeRetainedValue() else { return nil }
        if CFGetTypeID(ref) == CFNumberGetTypeID() {
            CFNumberGetValue((ref as! CFNumber), .doubleType, &level)
            return Float(max(0, min(1, level)))
        }
        return nil
    }
}

// MARK: - HUD Presentation Controller

/// Owns the HUD overlay window that appears above everything (including fullscreen apps).
/// Manages show/hide with debounce so rapid keypresses update the existing HUD rather
/// than creating new ones.
final class HUDController {
    static let shared = HUDController()

    private var window: HUDPanel?
    private var hostingController: NSHostingController<HUDView>?
    private var dismissWork: DispatchWorkItem?
    private var currentEvent: HUDEvent?

    private init() {}

    func show(event: HUDEvent) {
        currentEvent = event

        if window == nil {
            let view = HUDView(event: event)
            let controller = NSHostingController(rootView: view)
            let panel = HUDPanel(contentViewController: controller)
            hostingController = controller
            window = panel
        } else {
            hostingController?.rootView = HUDView(event: event)
        }

        guard let panel = window else { return }
        positionPanel(panel)
        panel.orderFrontRegardless()

        // Animate in if not yet visible.
        if panel.alphaValue < 0.5 {
            panel.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                panel.animator().alphaValue = 1
            }
        }

        scheduleDismiss()
    }

    private func positionPanel(_ panel: HUDPanel) {
        guard let screen = NSScreen.main else { return }
        let panelSize = HUDView.panelSize
        let x = screen.frame.midX - panelSize.width / 2
        let y = screen.frame.midY - panelSize.height / 2 + screen.frame.height * 0.1
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func scheduleDismiss() {
        dismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.window else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                panel.animator().alphaValue = 0
            }, completionHandler: {
                panel.orderOut(nil)
            })
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }
}

// MARK: - HUD Panel

final class HUDPanel: NSPanel {
    init(contentViewController: NSViewController) {
        super.init(
            contentRect: NSRect(origin: .zero, size: HUDView.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.contentViewController = contentViewController
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
    }
}

// MARK: - HUD View

struct IslandHUDPresentation: Identifiable {
    let id: String
    let event: HUDEvent?
    let content: AnyView?
    let expandedContent: AnyView?
    let expandedContentHeight: CGFloat?
    let card: DropletHUDCard?
    let isExpanded: Bool
    /// Arbitration band (0 low, 500 normal, 1000 high), mirroring DropletHUDPriority.
    let priority: Int

    init(id: String, event: HUDEvent) {
        self.id = id
        self.event = event
        self.content = nil
        self.expandedContent = nil
        self.expandedContentHeight = nil
        self.card = nil
        self.isExpanded = false
        self.priority = 500
    }

    init(id: String, content: AnyView, expandedContent: AnyView? = nil,
         expandedContentHeight: CGFloat? = nil, isExpanded: Bool = false,
         card: DropletHUDCard? = nil,
         priority: Int = 500) {
        self.id = id
        self.event = nil
        self.content = content
        self.expandedContent = expandedContent
        self.expandedContentHeight = expandedContentHeight
        self.card = card
        self.isExpanded = isExpanded
        self.priority = priority
    }

    var showsExpandedContent: Bool {
        isExpanded && expandedContent != nil && event == nil
    }

    /// The content size of an expanded extension HUD, fitted to its data and display.
    func expandedSize(in geometry: NotchGeometry) -> CGSize {
        let width: CGFloat
        let defaultHeight: CGFloat
        var minimumHeight: CGFloat = 120
        if let card {
            let hasArt: Bool
            if let _ = card.art { hasArt = true } else { hasArt = false }
            let hasAccessory = hasArt || card.progress != nil || card.systemImage != nil
            let titleWidth = Self.textWidth(card.title, size: 14, weight: .semibold)
            let messageWidth = min(300, Self.textWidth(card.message ?? "", size: 11, weight: .medium))
            let trailingWidth = Self.textWidth(card.trailingText ?? "", size: 11, weight: .regular)
            let topRowWidth = (hasAccessory ? 54 : 0) + max(titleWidth + trailingWidth, messageWidth)
            let actionsWidth = card.actions.reduce(CGFloat.zero) {
                $0 + max(84, min(150, Self.textWidth($1.title, size: 12, weight: .semibold) + 28))
            } + (card.actions.count > 1 ? 8 : 0)
            width = min(geometry.maxTransientWidth, max(300, max(topRowWidth, actionsWidth) + 48))
            defaultHeight = 74 + (card.message?.isEmpty == false ? 14 : 0)
                + (card.actions.isEmpty ? 0 : 38)
            if expandedContentHeight == nil { minimumHeight = 76 }
        } else {
            width = min(480, geometry.maxTransientWidth)
            defaultHeight = 180
        }

        let requestedHeight = expandedContentHeight ?? defaultHeight
        let height = min(geometry.maxHUDContentHeight, max(minimumHeight, requestedHeight))
        return CGSize(width: width, height: height)
    }

    private static func textWidth(_ text: String, size: CGFloat, weight: NSFont.Weight) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
}

struct IslandHUDView: View {
    let presentation: IslandHUDPresentation

    var body: some View {
        GeometryReader { geometry in
            Group {
                if presentation.showsExpandedContent, let expanded = presentation.expandedContent {
                    expanded
                } else if let content = presentation.content {
                    content
                } else if let event = presentation.event {
                    HUDView(event: event, fillsAvailableSpace: true)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct HUDView: View {
    let event: HUDEvent
    var fillsAvailableSpace = false

    static let panelSize = CGSize(width: 256, height: 58)

    private var level: Float {
        switch event {
        case .volume(let v): return v
        case .brightness(let b): return b
        case .keyboardBacklight(let k): return k
        }
    }

    private var symbol: String {
        switch event {
        case .volume(let v):
            if v == 0 { return "speaker.slash.fill" }
            if v < 0.33 { return "speaker.wave.1.fill" }
            if v < 0.66 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        case .brightness: return "sun.max.fill"
        case .keyboardBacklight: return "keyboard.badge.ellipsis"
        }
    }

    private var tint: Color {
        switch event {
        case .volume: return .white
        case .brightness: return Color(red: 0.96, green: 0.85, blue: 0.5)
        case .keyboardBacklight: return Color(red: 0.6, green: 0.85, blue: 1.0)
        }
    }

    private var label: String {
        switch event {
        case .volume: return "Volume"
        case .brightness: return "Brightness"
        case .keyboardBacklight: return "Keyboard Brightness"
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let shape = RoundedRectangle(cornerRadius: min(size.height / 2, 29), style: .continuous)

            ZStack {
                shape.fill(Color.black)
                    .overlay(shape.strokeBorder(.white.opacity(0.1), lineWidth: 1))
                if fillsAvailableSpace || size.height < 48 {
                    compactIslandContent(height: size.height)
                } else {
                    compactPillContent(height: size.height)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .environment(\.colorScheme, .dark)
        }
        .frame(
            minWidth: fillsAvailableSpace ? 0 : Self.panelSize.width,
            idealWidth: Self.panelSize.width,
            maxWidth: fillsAvailableSpace ? .infinity : Self.panelSize.width,
            minHeight: fillsAvailableSpace ? 0 : Self.panelSize.height,
            idealHeight: Self.panelSize.height,
            maxHeight: fillsAvailableSpace ? .infinity : Self.panelSize.height
        )
    }

    // MARK: Minimal Bar Style

    private var minimalBarContent: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(height: 40)
            HUDLevelBar(level: CGFloat(level), tint: tint)
                .frame(height: 6)
                .padding(.horizontal, 24)
            Text("\(Int(level * 100))%")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 24)
    }

    // MARK: Segmented Style

    private var segmentedContent: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
            HUDSegmentBar(level: CGFloat(level), tint: tint, segments: 16)
                .frame(height: 28)
                .padding(.horizontal, 16)
            Text("\(Int(level * 100))%")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(20)
    }

    // MARK: Compact Pill Style

    private func compactPillContent(height: CGFloat) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 6) {
                Text(label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                HUDLevelBar(level: CGFloat(level), tint: tint)
                    .frame(height: 5)
                Text("\(Int(level * 100))%")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, max(3, min(7, (height - 40) / 2)))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label), \(Int(level * 100)) percent")
    }

    /// On camera-notch Macs the HUD shares the menu-bar-height alert area. Keep its useful
    /// controls visible there instead of drawing a 58-point panel and letting the notch crop it.
    private func compactIslandContent(height: CGFloat) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: min(22, max(16, height - 8)), weight: .semibold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
            HUDSegmentBar(level: CGFloat(level), tint: tint, segments: 16)
                .frame(height: min(8, max(5, height * 0.18)))
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label), \(Int(level * 100)) percent")
    }
}

// MARK: - HUD Level Bar

struct HUDLevelBar: View {
    let level: CGFloat
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.14))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.7), tint],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(4, geo.size.width * level))
            }
        }
    }
}

// MARK: - HUD Segment Bar

struct HUDSegmentBar: View {
    let level: CGFloat
    let tint: Color
    let segments: Int

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<segments, id: \.self) { index in
                let threshold = CGFloat(index) / CGFloat(segments)
                let isLit = level > threshold
                Capsule()
                    .fill(isLit ? tint.opacity(0.85 + 0.15 * Double(index) / Double(segments)) : Color.white.opacity(0.12))
                    .animation(.snappy(duration: 0.18), value: isLit)
            }
        }
    }
}
