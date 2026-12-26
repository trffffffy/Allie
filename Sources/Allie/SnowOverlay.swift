import AppKit
import QuartzCore

/// Renders a lightweight, click-through snow particle overlay across every screen using
/// CoreAnimation (`CAEmitterLayer`), keeping CPU usage near zero.
/// Tears down all windows immediately when disabled or when Reduce Motion is enabled.
@MainActor
final class SnowOverlayController {
    static let shared = SnowOverlayController()

    private var windows: [CGDirectDisplayID: NSWindow] = [:]
    private var isEnabled = false
    private var screenObserver: NSObjectProtocol?
    private var motionObserver: NSObjectProtocol?

    private init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
    }

    func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        sync()
    }

    func sync() {
        let shouldShow = isEnabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard shouldShow else {
            removeAllWindows()
            return
        }

        let screens = NSScreen.screens
        let activeIDs = Set(screens.map(\.displayID))
        for (id, window) in windows where !activeIDs.contains(id) {
            window.orderOut(nil)
            windows.removeValue(forKey: id)
        }

        for screen in screens {
            if let existing = windows[screen.displayID] {
                existing.setFrame(screen.frame, display: false)
                if let emitter = existing.contentView?.layer?.sublayers?.first as? CAEmitterLayer {
                    configureEmitter(emitter, for: screen.frame.size)
                }
            } else {
                let window = makeSnowWindow(for: screen)
                window.orderFrontRegardless()
                windows[screen.displayID] = window
            }
        }
    }

    private func removeAllWindows() {
        for window in windows.values {
            window.orderOut(nil)
        }
        windows.removeAll()
    }

    private func makeSnowWindow(for screen: NSScreen) -> NSWindow {
        let window = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let root = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.clear.cgColor
        root.layer?.masksToBounds = true

        let emitter = CAEmitterLayer()
        configureEmitter(emitter, for: screen.frame.size)
        emitter.emitterCells = [
            makeFlakeCell(name: "near", birthRate: 4.5, scale: 0.28, velocity: 42, alpha: 0.78),
            makeFlakeCell(name: "mid", birthRate: 7.0, scale: 0.18, velocity: 28, alpha: 0.54),
            makeFlakeCell(name: "far", birthRate: 9.0, scale: 0.11, velocity: 18, alpha: 0.34),
        ]
        root.layer?.addSublayer(emitter)
        window.contentView = root
        return window
    }

    private func configureEmitter(_ emitter: CAEmitterLayer, for size: CGSize) {
        emitter.frame = CGRect(origin: .zero, size: size)
        emitter.emitterPosition = CGPoint(x: size.width * 0.5, y: size.height + 16)
        emitter.emitterSize = CGSize(width: size.width * 1.15, height: 1)
        emitter.emitterShape = .line
        emitter.renderMode = .unordered
    }

    private func makeFlakeCell(name: String, birthRate: Float, scale: CGFloat, velocity: CGFloat, alpha: CGFloat) -> CAEmitterCell {
        let cell = CAEmitterCell()
        cell.name = name
        cell.contents = Self.snowflakeImage
        cell.birthRate = birthRate
        cell.lifetime = 26
        cell.lifetimeRange = 8
        cell.velocity = velocity
        cell.velocityRange = velocity * 0.35
        // CoreAnimation on macOS uses +Y up, so emit downward toward -pi/2.
        cell.emissionLongitude = -.pi / 2
        cell.emissionRange = .pi / 9
        cell.xAcceleration = 1.8
        cell.yAcceleration = -1.2
        cell.scale = scale
        cell.scaleRange = scale * 0.4
        cell.alphaSpeed = -0.012
        cell.color = NSColor(white: 1.0, alpha: alpha).cgColor
        return cell
    }

    private static let snowflakeImage: CGImage? = {
        let size = 24
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        let center = CGPoint(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
        let radius = CGFloat(size) / 2
        let colors = [
            NSColor(white: 1.0, alpha: 1.0).cgColor,
            NSColor(white: 1.0, alpha: 0.72).cgColor,
            NSColor(white: 1.0, alpha: 0.0).cgColor,
        ] as CFArray
        let locations: [CGFloat] = [0.0, 0.45, 1.0]
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) {
            ctx.drawRadialGradient(
                gradient,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: radius,
                options: [.drawsAfterEndLocation]
            )
        }
        return ctx.makeImage()
    }()
}
