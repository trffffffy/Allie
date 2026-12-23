import DroppyKit
//
//  ThunderstormCamera.swift
//  Droppy
//
//  The launcher's camera: "Open Camera" and the camera check before an
//  auto-joined meeting.
//
//  Its own short-lived capture session rather than the Camera droplet's
//  long-lived one, for three reasons: it works without that droplet, it
//  turns the camera off the moment it closes (the droplet's session waits
//  a second and a half for a reopen), and it can take a full photo
//  (`AVCapturePhotoOutput`) rather than a snapshot of the preview. It keeps
//  the droplet's hard-won rules: the preview layer is wired to the session
//  before the session starts (a layer attached to a running session can
//  show nothing, forever), every capture-graph change runs on one serial
//  queue, the mirror is a transform on the preview layer applied on the
//  main thread, and the layer's hosting is re-checked from `layout()`
//  (`CameraPreviewLayerHosting`).
//

import AppKit
@preconcurrency import AVFoundation
import Combine
import ImageIO
import SwiftUI

// MARK: - The capture graph

/// The session and its photo output, changed only on `queue`.
final class ThunderstormCameraEngine: NSObject, @unchecked Sendable {
    struct Report: Sendable {
        enum Status: Sendable {
            case running
            case noCamera
            case failed
        }

        let status: Status
        let deviceID: String?
        let deviceName: String?
        let deviceCount: Int
    }

    let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "app.getdroppy.thunderstorm.camera", qos: .userInitiated)
    // Touched on `queue` only.
    private var input: AVCaptureDeviceInput?
    private var isStopped = false
    private var captures: [UUID: ThunderstormPhotoCapture] = [:]

    /// Starts the camera `preferredID` names, else the Mac's preferred one.
    func start(preferredID: String?, report: @escaping @Sendable (Report) -> Void) {
        queue.async { [self] in
            isStopped = false
            let devices = Self.connectedCameras()
            guard !devices.isEmpty else {
                report(Report(status: .noCamera, deviceID: nil, deviceName: nil, deviceCount: 0))
                return
            }
            var chosen: AVCaptureDevice?
            if let preferredID {
                for device in devices where device.uniqueID == preferredID {
                    chosen = device
                    break
                }
            }
            if chosen == nil, let systemPreferred = AVCaptureDevice.systemPreferredCamera {
                for device in devices where device.uniqueID == systemPreferred.uniqueID {
                    chosen = device
                    break
                }
            }
            let device = chosen ?? devices[0]

            session.beginConfiguration()
            if session.canSetSessionPreset(.high) {
                session.sessionPreset = .high
            }
            if !session.outputs.contains(photoOutput), session.canAddOutput(photoOutput) {
                session.addOutput(photoOutput)
            }
            let attached = attach(device)
            session.commitConfiguration()
            guard attached else {
                report(Report(status: .failed, deviceID: nil, deviceName: nil, deviceCount: devices.count))
                return
            }
            if !session.isRunning {
                session.startRunning()
            }
            report(Report(
                status: session.isRunning ? .running : .failed,
                deviceID: device.uniqueID,
                deviceName: device.localizedName,
                deviceCount: devices.count
            ))
        }
    }

    /// The next (`step` 1) or previous (-1) camera.
    func switchCamera(step: Int, report: @escaping @Sendable (Report) -> Void) {
        queue.async { [self] in
            guard !isStopped else { return }
            let devices = Self.connectedCameras()
            guard !devices.isEmpty else {
                report(Report(status: .noCamera, deviceID: nil, deviceName: nil, deviceCount: 0))
                return
            }
            let currentID = input?.device.uniqueID
            var index = 0
            for (position, device) in devices.enumerated() where device.uniqueID == currentID {
                index = position
            }
            let next = devices[((index + step) % devices.count + devices.count) % devices.count]
            session.beginConfiguration()
            let attached = attach(next)
            session.commitConfiguration()
            if attached, !session.isRunning {
                session.startRunning()
            }
            report(Report(
                status: attached && session.isRunning ? .running : .failed,
                deviceID: next.uniqueID,
                deviceName: next.localizedName,
                deviceCount: devices.count
            ))
        }
    }

    /// Camera off now: the session stops and lets go of the device.
    func stop() {
        queue.async { [self] in
            isStopped = true
            if session.isRunning {
                session.stopRunning()
            }
            session.beginConfiguration()
            if let input {
                session.removeInput(input)
                self.input = nil
            }
            session.commitConfiguration()
        }
    }

    /// A full photo as PNG, flipped to match a mirrored preview.
    func capturePhoto(mirrored: Bool, completion: @escaping @Sendable (Data?) -> Void) {
        queue.async { [self] in
            guard session.isRunning, !isStopped else {
                completion(nil)
                return
            }
            let connectionMirrors = photoOutput.connection(with: .video)?.isVideoMirrored ?? false
            let settings: AVCapturePhotoSettings
            if photoOutput.availablePhotoCodecTypes.contains(.jpeg) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            } else {
                settings = AVCapturePhotoSettings()
            }
            let token = UUID()
            let capture = ThunderstormPhotoCapture(flipsHorizontally: mirrored != connectionMirrors) { [weak self] data in
                completion(data)
                guard let self else { return }
                self.queue.async { self.captures[token] = nil }
            }
            captures[token] = capture
            photoOutput.capturePhoto(with: settings, delegate: capture)
        }
    }

    /// Must run on `queue`, inside a configuration.
    private func attach(_ device: AVCaptureDevice) -> Bool {
        if let input {
            session.removeInput(input)
            self.input = nil
        }
        guard let newInput = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(newInput) else { return false }
        session.addInput(newInput)
        input = newInput
        return true
    }

    static func connectedCameras() -> [AVCaptureDevice] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        )
        var cameras: [AVCaptureDevice] = []
        for device in discovery.devices where device.isConnected {
            cameras.append(device)
        }
        return cameras
    }
}

/// One photo on its way: answers once, PNG or nil.
private final class ThunderstormPhotoCapture: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let flipsHorizontally: Bool
    private let lock = NSLock()
    private var finish: (@Sendable (Data?) -> Void)?

    init(flipsHorizontally: Bool, finish: @escaping @Sendable (Data?) -> Void) {
        self.flipsHorizontally = flipsHorizontally
        self.finish = finish
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let png = error == nil
            ? Self.png(from: photo.fileDataRepresentation(), flipsHorizontally: flipsHorizontally)
            : nil
        complete(png)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        // Only answers when the photo never arrived.
        complete(nil)
    }

    private func complete(_ data: Data?) {
        lock.lock()
        let finish = self.finish
        self.finish = nil
        lock.unlock()
        finish?(data)
    }

    private static func png(from data: Data?, flipsHorizontally: Bool) -> Data? {
        guard let data,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              var image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        if flipsHorizontally, let flipped = flipped(image) {
            image = flipped
        }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    private static func flipped(_ image: CGImage) -> CGImage? {
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: image.width,
                  height: image.height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: sRGB,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.translateBy(x: CGFloat(image.width), y: 0)
        context.scaleBy(x: -1, y: 1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}

// MARK: - The camera, as views see it

@MainActor
final class ThunderstormCamera: ObservableObject {
    enum Phase: Equatable {
        /// macOS has not asked yet: the screen explains, then asks.
        case needsPermission
        case denied
        case starting
        case running
        case noCamera
        case failed
    }

    @Published private(set) var phase: Phase
    @Published private(set) var deviceName: String?
    @Published private(set) var deviceCount = 0
    @Published private(set) var isMirrored: Bool
    /// The short white flash as a photo is taken.
    @Published private(set) var isFlashing = false

    let engine: ThunderstormCameraEngine
    /// Wired to the session here, before anything starts it.
    let previewLayer: AVCaptureVideoPreviewLayer
    private var isOn = false
    private var wantsRunning = false
    private var lifecycleID = UUID()
    private var reportID = UUID()

    init() {
        let engine = ThunderstormCameraEngine()
        self.engine = engine
        let layer = AVCaptureVideoPreviewLayer(session: engine.session)
        layer.videoGravity = .resizeAspectFill
        previewLayer = layer
        isMirrored = ThunderstormMeetingsSettings.cameraMirrors
        phase = Self.phaseBeforeStart()
    }

    private static func phaseBeforeStart() -> Phase {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .starting
        case .notDetermined: return .needsPermission
        default: return .denied
        }
    }

    /// Turns the camera on when access is granted; otherwise shows why not.
    func start() {
        if !wantsRunning {
            wantsRunning = true
            lifecycleID = UUID()
        }
        guard !isOn else { return }
        let before = Self.phaseBeforeStart()
        guard before == .starting else {
            phase = before
            return
        }
        isOn = true
        phase = .starting
        let reportID = UUID()
        self.reportID = reportID
        engine.start(preferredID: ThunderstormMeetingsSettings.cameraDeviceID) { report in
            Task { @MainActor [weak self] in self?.apply(report, owner: reportID) }
        }
    }

    func stop() {
        // A hidden preview also invalidates a permission request that has
        // not started its capture graph yet.
        wantsRunning = false
        lifecycleID = UUID()
        reportID = UUID()
        isFlashing = false
        guard isOn else { return }
        isOn = false
        engine.stop()
    }

    /// The caller rechecks its visible presentation before starting capture.
    func requestPermission() async -> Bool {
        guard wantsRunning, !Task.isCancelled else { return false }
        let owner = lifecycleID
        let granted = await ThunderstormMeetingsAccess.requestCameraAccess()
        guard !Task.isCancelled, wantsRunning, lifecycleID == owner else { return false }
        if !granted { phase = .denied }
        return granted
    }

    func cycle(step: Int) {
        guard isOn, phase == .running, deviceCount > 1 else { return }
        let reportID = UUID()
        self.reportID = reportID
        engine.switchCamera(step: step) { report in
            Task { @MainActor [weak self] in self?.apply(report, owner: reportID) }
        }
    }

    func toggleMirror() {
        isMirrored.toggle()
        ThunderstormMeetingsSettings.cameraMirrors = isMirrored
        applyMirroring()
    }

    /// A photo of what the preview shows, as PNG.
    func takePhoto() async -> Data? {
        guard wantsRunning, isOn, phase == .running, !Task.isCancelled else { return nil }
        let owner = lifecycleID
        withAnimation(.easeOut(duration: 0.08)) { isFlashing = true }
        let mirrored = isMirrored
        let engine = self.engine
        let data: Data? = await withOneShotContinuation { continuation in
            engine.capturePhoto(mirrored: mirrored) { data in
                continuation.resume(returning: data)
            }
        }
        guard !Task.isCancelled, wantsRunning, isOn, lifecycleID == owner else { return nil }
        withAnimation(.easeIn(duration: 0.2)) { isFlashing = false }
        return data
    }

    private func apply(_ report: ThunderstormCameraEngine.Report, owner: UUID) {
        // A previous start or camera choice cannot publish into its successor.
        guard wantsRunning, isOn, reportID == owner else { return }
        deviceName = report.deviceName
        deviceCount = report.deviceCount
        switch report.status {
        case .running:
            phase = .running
            if let id = report.deviceID {
                ThunderstormMeetingsSettings.cameraDeviceID = id
            }
            applyMirroring()
        case .noCamera:
            phase = .noCamera
        case .failed:
            phase = .failed
        }
    }

    /// The mirror is a flip of the preview layer, on the main thread, of
    /// whatever the connection does not already do itself (a Continuity
    /// Camera can arrive mirrored).
    private func applyMirroring() {
        let connectionMirrors = previewLayer.connection?.isVideoMirrored ?? false
        let flips = isMirrored != connectionMirrors
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.setAffineTransform(flips ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
        CATransaction.commit()
    }
}

// MARK: - The preview

/// Hosts the camera's preview layer. Layer-hosting (the layer is set before
/// `wantsLayer`), so AppKit never swaps it out; `layout()` still re-checks
/// the parenting, which costs one comparison when nothing is wrong.
final class ThunderstormCameraPreviewNSView: NSView {
    private let previewLayer: AVCaptureVideoPreviewLayer

    init(previewLayer: AVCaptureVideoPreviewLayer, cornerRadius: CGFloat) {
        self.previewLayer = previewLayer
        super.init(frame: .zero)
        let host = CALayer()
        host.masksToBounds = true
        host.cornerRadius = cornerRadius
        host.cornerCurve = .continuous
        host.backgroundColor = NSColor.black.cgColor
        layer = host
        wantsLayer = true
        previewLayer.removeFromSuperlayer()
        host.addSublayer(previewLayer)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override func layout() {
        super.layout()
        CameraPreviewLayerHosting.adoptIfOrphaned(previewLayer, into: self)
        // Centre-anchored, so the mirror's flip stays in place.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        previewLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        previewLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }
}

struct ThunderstormCameraPreview: NSViewRepresentable {
    let camera: ThunderstormCamera
    var cornerRadius: CGFloat = 12

    func makeNSView(context: Context) -> ThunderstormCameraPreviewNSView {
        ThunderstormCameraPreviewNSView(previewLayer: camera.previewLayer, cornerRadius: cornerRadius)
    }

    func updateNSView(_ nsView: ThunderstormCameraPreviewNSView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ThunderstormCameraPreviewNSView, context: Context) -> CGSize? {
        DroppyPlatformViewSizing.fill(proposal)
    }
}

// MARK: - Camera check

/// Auto-join's camera check: the meeting is starting, here is the camera,
/// join when ready. Replaces the plain question. Taken back unanswered, and
/// the camera stopped, once it is too late to join on time or the Mac locks
/// (`ThunderstormAutoJoinQuestion`).
@MainActor
enum ThunderstormCameraCheck {
    static func ask(before meeting: ThunderstormMeeting) async -> Bool {
        // Too late already, or nobody there: the camera never turns on.
        guard ThunderstormAutoJoinQuestion.canStillAsk(meeting) else { return false }
        let camera = ThunderstormCamera()
        camera.start()
        let preview = ThunderstormCameraPreviewNSView(previewLayer: camera.previewLayer, cornerRadius: 12)
        preview.frame = NSRect(x: 0, y: 0, width: 360, height: 203)

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(localized: "\(meeting.title) is starting")
        alert.informativeText = String(localized: "Check your camera, then join.")
        alert.droppySymbol = "camera.fill"
        alert.accessoryView = preview
        alert.addButton(withTitle: String(localized: "Join Meeting"))
        alert.addButton(withTitle: String(localized: "Not now"))
        let response = await ThunderstormAutoJoinQuestion.ask(alert, for: meeting)

        // Off the moment the question is answered or taken back.
        camera.stop()
        withExtendedLifetime(preview) {}
        return response == .alertFirstButtonReturn
    }
}
