import AppKit

/// Persistent native Apple glass surface for Dynamic Glass and Pill Dock.
/// Clarity controls how strongly Apple's material is composited; 100% removes the material so
/// the desktop below remains sharp. No private AppKit or Core Animation filters are used.
@MainActor
final class NativeGlassHostView: NSView {
    var isClearStyle = true {
        didSet { applyConfiguration() }
    }

    var glassClarity = 0.85 {
        didSet { applyConfiguration() }
    }

    private var glassView: NSView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: bounds)
            glass.autoresizingMask = [.width, .height]
            addSubview(glass)
            glassView = glass
            applyConfiguration()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func applyConfiguration() {
        guard #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView else { return }
        let clarity = min(max(glassClarity, 0), 1)
        glass.style = isClearStyle ? .clear : .regular
        glass.alphaValue = 1 - clarity
        glass.isHidden = clarity >= 1
    }
}
