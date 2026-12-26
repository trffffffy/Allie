import DroppyKit
//
//  ThunderstormCameraScreen.swift
//  Droppy
//
//  "Open Camera": a live preview in the launcher.
//
//  Space or Return takes a photo: it goes straight to the clipboard (and
//  into clipboard history), and the launcher closes. ← and → (or ⌘N) go
//  through the cameras, ⌘M mirrors the preview and the choice is kept.
//  Escape or a click outside closes it, and the camera turns off the
//  moment it does: when the screen leaves the stack, and when the panel
//  stops being visible, whichever comes first.
//
//  The first time, the screen says what it is for before macOS asks for
//  the camera; a camera refused before opens System Settings with Droppy's
//  guide.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class ThunderstormCameraScreen: ThunderstormScreen {
    static let screenID = "thunderstorm.camera"

    let camera = ThunderstormCamera()
    private var cameraObserver: AnyCancellable?
    private var visibilityObserver: NSObjectProtocol?
    private var isTakingPhoto = false
    private var isMounted = false
    private var isContentVisible = false
    private var isPresented = false
    private var presentationID = UUID()
    private var photoTask: Task<Void, Never>?
    private var permissionTask: Task<Void, Never>?

    init() {
        super.init(
            id: Self.screenID,
            title: String(localized: "settings.permission.camera", defaultValue: "Camera"),
            symbolName: "camera.fill"
        )
        cameraObserver = camera.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }

    override var usesSearchField: Bool { false }

    override func makeBody() -> AnyView {
        AnyView(ThunderstormCameraScreenView(screen: self, camera: camera).id(ObjectIdentifier(self)))
    }

    override func didAppear() {
        guard !isMounted else { return }
        isMounted = true
        // The panel ordering out takes the camera with it, whatever the
        // stack still holds.
        visibilityObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: ThunderstormWindowController.shared.window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.panelVisibilityChanged() }
        }
        panelVisibilityChanged()
    }

    override func willDisappear() {
        isMounted = false
        stopPresentation()
        if let visibilityObserver {
            NotificationCenter.default.removeObserver(visibilityObserver)
            self.visibilityObserver = nil
        }
    }

    private func panelVisibilityChanged() {
        guard isMounted else { return }
        if canPresent {
            if !isPresented {
                isPresented = true
                presentationID = UUID()
            }
            camera.start()
        } else {
            stopPresentation()
        }
    }

    private var canPresent: Bool {
        let controller = ThunderstormWindowController.shared
        guard isMounted, isContentVisible, !controller.isClosing,
              controller.palette.topScreen === self, controller.palette.argumentBar == nil,
              let window = controller.window else { return false }
        return window.isVisible && window.occlusionState.contains(.visible)
    }

    fileprivate func contentAppeared() {
        isContentVisible = true
        panelVisibilityChanged()
    }

    fileprivate func contentDisappeared() {
        isContentVisible = false
        stopPresentation()
    }

    private func stopPresentation() {
        isPresented = false
        presentationID = UUID()
        photoTask?.cancel()
        photoTask = nil
        permissionTask?.cancel()
        permissionTask = nil
        isTakingPhoto = false
        camera.stop()
    }

    fileprivate func requestPermission() {
        guard canPresent, isPresented, permissionTask == nil else { return }
        let owner = presentationID
        permissionTask = Task { @MainActor in
            let granted = await camera.requestPermission()
            guard !Task.isCancelled, presentationID == owner, isPresented, canPresent else { return }
            permissionTask = nil
            if granted { camera.start() }
        }
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers.isEmpty else { return false }
        switch event.keyCode {
        case 49, 36, 76:
            // Space, Return, the keypad's Enter.
            primaryAction?.action()
            return true
        case 124:
            camera.cycle(step: 1)
            return true
        case 123:
            camera.cycle(step: -1)
            return true
        default:
            return false
        }
    }

    override var actionsTitle: String? { camera.deviceName ?? String(localized: "settings.permission.camera", defaultValue: "Camera") }

    override var primaryAction: ThunderstormMenuItem? {
        switch camera.phase {
        case .running:
            return ThunderstormMenuItem(
                id: "camera.takePhoto",
                title: String(localized: "Take Photo"),
                symbolName: "camera.shutter.button",
                shortcut: ["↵"]
            ) { [weak self] in
                self?.takePhoto()
            }
        case .needsPermission:
            return ThunderstormMenuItem(
                id: "camera.allow",
                title: String(localized: "Allow"),
                symbolName: "camera.fill",
                shortcut: ["↵"]
            ) { [weak self] in
                self?.requestPermission()
            }
        case .denied:
            return ThunderstormMenuItem(
                id: "camera.settings",
                title: String(localized: "Open Settings"),
                symbolName: "gearshape",
                shortcut: ["↵"]
            ) {
                ThunderstormMeetingsAccess.openCameraSettings()
                ThunderstormWindowController.shared.close(resetting: true)
            }
        case .starting, .noCamera, .failed:
            return nil
        }
    }

    override var actions: [ThunderstormMenuItem] {
        var items: [ThunderstormMenuItem] = []
        if let primary = primaryAction { items.append(primary) }
        guard camera.phase == .running else { return items }
        items.append(ThunderstormMenuItem(
            id: "camera.mirror",
            title: camera.isMirrored
                ? String(localized: "Turn Mirror Off")
                : String(localized: "Turn Mirror On"),
            symbolName: "arrow.left.and.right.righttriangle.left.righttriangle.right",
            chord: ThunderstormKeyChord("m", [.command])
        ) { [weak self] in
            self?.camera.toggleMirror()
        })
        if camera.deviceCount > 1 {
            items.append(ThunderstormMenuItem(
                id: "camera.next",
                title: String(localized: "Next Camera"),
                symbolName: "arrow.triangle.2.circlepath.camera",
                chord: ThunderstormKeyChord("n", [.command])
            ) { [weak self] in
                self?.camera.cycle(step: 1)
            })
        }
        return items
    }

    /// The photo goes to the clipboard and its history, the camera goes off,
    /// the launcher closes, and the notch says so.
    private func takePhoto() {
        guard canPresent, isPresented, !isTakingPhoto, camera.phase == .running else { return }
        isTakingPhoto = true
        let owner = presentationID
        photoTask = Task { @MainActor in
            let photo = await camera.takePhoto()
            guard !Task.isCancelled, presentationID == owner, isPresented, canPresent else { return }
            photoTask = nil
            camera.stop()
            isTakingPhoto = false
            guard let photo else {
                ThunderstormStatus.failure(String(localized: "Couldn't take a photo"))
                camera.start()
                return
            }
            Self.copy(photo: photo)
            ThunderstormWindowController.shared.close(resetting: true)
            ThunderstormStatus.success(String(localized: "Photo copied"))
        }
    }

    static func copy(photo png: Data) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        // One history entry for it, rather than a second capture of the
        // same write when the clipboard is next read.
        let clipboard = ClipboardManager.shared
        if clipboard.isEnabled {
            _ = clipboard.addGeneratedImageToHistory(png)
            clipboard.markSelfInitiatedPasteboardWrite()
        }
        HapticFeedback.copy()
    }
}

private struct ThunderstormCameraScreenView: View {
    @ObservedObject var screen: ThunderstormCameraScreen
    @ObservedObject var camera: ThunderstormCamera

    private typealias Style = ThunderstormStyle

    var body: some View {
        ZStack {
            ThunderstormCameraPreview(camera: camera, cornerRadius: Style.Corner.listRow)
                .opacity(camera.phase == .running ? 1 : 0)
            overlay
            if camera.isFlashing {
                RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                    .fill(Color.white.opacity(0.75))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if camera.phase == .running, let name = camera.deviceName {
                deviceChip(name)
                    .padding(Style.Gap.standard)
            }
        }
        .padding(.horizontal, Style.Gap.standard)
        .padding(.top, Style.Gap.tight)
        .padding(.bottom, Style.Metric.footerHeight + Style.Gap.standard)
        .onAppear { screen.contentAppeared() }
        .onDisappear { screen.contentDisappeared() }
    }

    @ViewBuilder
    private var overlay: some View {
        switch camera.phase {
        case .running:
            EmptyView()
        case .starting:
            ProgressView()
                .controlSize(.small)
        case .needsPermission:
            message(
                symbol: "camera.fill",
                text: String(localized: "Vela shows your camera here, on this Mac only. Allow access to see it."),
                button: String(localized: "Allow")
            ) {
                screen.requestPermission()
            }
        case .denied:
            message(
                symbol: "video.slash.fill",
                text: String(localized: "Allie can't use the camera. Turn it on in System Settings."),
                button: String(localized: "Open Settings")
            ) {
                ThunderstormMeetingsAccess.openCameraSettings()
                ThunderstormWindowController.shared.close(resetting: true)
            }
        case .noCamera:
            ThunderstormEmptyResults(text: String(localized: "No camera found"), symbolName: "video.slash")
        case .failed:
            ThunderstormEmptyResults(text: String(localized: "The camera couldn't start"), symbolName: "exclamationmark.triangle")
        }
    }

    private func message(symbol: String, text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: Style.Gap.relaxed) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(Style.Ink.tertiary)
            Text(verbatim: text)
                .font(Style.Fonts.listAccessory)
                .foregroundStyle(Style.Ink.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: Style.scaled(360))
            Button(button, action: action)
        }
        .padding(Style.Gap.wide)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func deviceChip(_ name: String) -> some View {
        HStack(spacing: Style.Gap.snug) {
            Text(verbatim: name)
                .font(Style.Fonts.chip)
                .foregroundStyle(.white)
                .lineLimit(1)
            if camera.deviceCount > 1 {
                ThunderstormKeyCaps(caps: ["←", "→"])
            }
        }
        .padding(.horizontal, Style.Gap.standard)
        .padding(.vertical, Style.Gap.tight)
        .background(Capsule(style: .continuous).fill(Color.black.opacity(0.45)))
    }
}
