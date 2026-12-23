import AppKit
import SwiftUI
import WebKit

// MARK: - Colours and tokens

/// Colours used inside Vela's floating panels.
enum DroppyDialogColors {
    static var primary: Color {
        Color(nsColor: NSColor.labelColor)
    }

    static var secondaryText: Color {
        Color(nsColor: NSColor.secondaryLabelColor)
    }

    static var buttonFill: Color {
        Color.primary.opacity(0.10)
    }
}

enum DroppySurfaceTokens {
    /// Ink colour for controls and copy drawn over the glass shelf.
    static var shelfInk: Color {
        Color(nsColor: .labelColor)
    }

    /// Opaque panel colour for surfaces that must not be transparent (for
    /// example when transparency is off or Low Power Mode is on).
    static func opaquePanelColor(tint: NSColor) -> NSColor {
        let isDark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let base = isDark ? NSColor(calibratedWhite: 0.12, alpha: 1) : NSColor(calibratedWhite: 0.96, alpha: 1)
        return base.blended(withFraction: 0.08, of: tint)?.withAlphaComponent(1) ?? base
    }
}

/// The kind of surface a floating panel is.
enum DroppySurfaceRole: Equatable, Sendable {
    case floating
    case panel
    case hud
    case window
}

/// How a floating panel is rendered on this Mac.
struct DroppyFloatingMaterial {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    /// Whether the user's appearance renders Liquid Glass (and so can thin
    /// the smoke without making text unreadable).
    let rendersGlass: Bool
}

@MainActor
final class DroppySurfaceAppearance {
    static let shared = DroppySurfaceAppearance()

    private init() {}

    var windowTintNSColor: NSColor {
        let isDark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.14, alpha: 1)
            : NSColor(calibratedRed: 0.96, green: 0.96, blue: 0.98, alpha: 1)
    }

    func colorScheme(for role: DroppySurfaceRole) -> ColorScheme {
        switch role {
        case .floating, .panel:
            return NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        case .hud, .window:
            return NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        }
    }

    func floatingMaterial(in scheme: ColorScheme) -> DroppyFloatingMaterial {
        // macOS 26+ draws Liquid Glass for these materials; older systems
        // draw a regular material. Either way the panel keeps its shape.
        let glass = scheme == .dark
            ? NSVisualEffectView.Material.hudWindow
            : NSVisualEffectView.Material.hudWindow
        return DroppyFloatingMaterial(
            material: glass,
            blendingMode: .behindWindow,
            rendersGlass: true
        )
    }

    static func windowAppearance(for role: DroppySurfaceRole) -> NSAppearance? {
        NSApp?.effectiveAppearance
    }
}

enum DroppyFloatingSurfaceStyle {
    /// Extra room the floating surface's shadow needs outside the panel.
    static let shadowInset: CGFloat = 24
}

// MARK: - Floating surface

/// The glass surface behind Vela's floating panels.
struct DroppyFloatingSurface: View {
    let cornerRadius: CGFloat
    var smokeScale: CGFloat = 1

    @Environment(\.colorScheme) private var colorScheme

    init(cornerRadius: CGFloat, smokeScale: CGFloat = 1) {
        self.cornerRadius = cornerRadius
        self.smokeScale = smokeScale
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = colorScheme == .dark
        ZStack {
            VisualEffectBackdrop(material: .hudWindow, blendingMode: .behindWindow)
            shape.fill(isDark ? Color.black.opacity(0.30 * Double(smokeScale)) : Color.white.opacity(0.34 * Double(smokeScale)))
            shape.fill(
                LinearGradient(
                    colors: isDark
                        ? [Color.white.opacity(0.10), Color.white.opacity(0.02)]
                        : [Color.white.opacity(0.35), Color.white.opacity(0.05)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                LinearGradient(
                    colors: isDark
                        ? [Color.white.opacity(0.22), Color.white.opacity(0.06)]
                        : [Color.white.opacity(0.75), Color.white.opacity(0.22)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
        )
    }
}

private struct VisualEffectBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

// MARK: - Surface modifiers

extension View {
    func droppySurfaceRole(_ role: DroppySurfaceRole) -> some View {
        self
    }

    func droppyFilledSymbols() -> some View {
        self
    }

    func droppyFloatingSurfaceShadow(cornerRadius: CGFloat) -> some View {
        self.shadow(color: Color.black.opacity(0.28), radius: 22, x: 0, y: 12)
    }

    func droppyPopover<Content: View>(
        isPresented: Binding<Bool>,
        arrowEdge: Edge = .top,
        usesNativeChrome: Bool = true,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        self.popover(isPresented: isPresented, arrowEdge: arrowEdge, content: content)
    }

    func droppyPanelCloseAction(_ action: @escaping DroppyPanelCloseAction) -> some View {
        self
    }
}

typealias DroppyPanelCloseAction = () -> Void

extension NSWindow {
    func applyDroppySurfaceRole(_ role: DroppySurfaceRole) {
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        titlebarAppearsTransparent = true
    }
}

// MARK: - AppKit motion

enum AppKitMotion {
    @MainActor
    static func prepareForPresent(_ window: NSWindow, initialScale: CGFloat) {
        window.alphaValue = 0
        window.contentView?.wantsLayer = true
        if let layer = window.contentView?.layer {
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.transform = CATransform3DMakeScale(initialScale, initialScale, 1)
        }
    }

    @MainActor
    static func animateIn(_ window: NSWindow, initialScale: CGFloat, duration: Double) {
        window.contentView?.wantsLayer = true
        if let layer = window.contentView?.layer {
            layer.transform = CATransform3DMakeScale(initialScale, initialScale, 1)
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1
            if let layer = window.contentView?.layer {
                layer.transform = CATransform3DIdentity
            }
        }
    }

    @MainActor
    static func animateOut(
        _ window: NSWindow,
        targetScale: CGFloat,
        duration: Double,
        completion: @escaping () -> Void
    ) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().alphaValue = 0
            if let layer = window.contentView?.layer {
                layer.transform = CATransform3DMakeScale(targetScale, targetScale, 1)
            }
        } completionHandler: {
            completion()
        }
    }

    @MainActor
    static func resetPresentationState(_ window: NSWindow) {
        window.alphaValue = 1
        if let layer = window.contentView?.layer {
            layer.transform = CATransform3DIdentity
        }
    }
}

// MARK: - Hosting containers

/// An `NSView` wrapper Vela uses to place a SwiftUI root in a borderless
/// panel.
final class DroppyFixedWindowHostingView<Content: View>: NSHostingView<Content> {
    required init(rootView: Content) {
        super.init(rootView: rootView)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// A container that holds a hosting view and lets it fill the panel.
final class DroppyHostingContainerView: NSView {
    init(hosting: NSView) {
        super.init(frame: .zero)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: trailingAnchor),
            hosting.topAnchor.constraint(equalTo: topAnchor),
            hosting.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

enum DroppyPlatformViewSizing {
    static func fill(_ proposal: ProposedViewSize, ideal: CGSize = CGSize(width: 320, height: 160)) -> CGSize {
        CGSize(
            width: proposal.width ?? ideal.width,
            height: proposal.height ?? ideal.height
        )
    }
}

// MARK: - Focus, exception and web view lifetime guards

enum DroppyFocusAudit {
    nonisolated(unsafe) static var selfActivationRequests: UInt64 = 0

    static func note(_ message: String) {
        selfActivationRequests &+= 1
        _ = message
    }
}

enum DroppyExceptionFence {
    @discardableResult
    static func guarding<T>(_ name: String, _ body: () throws -> T) -> Bool {
        _ = name
        do {
            _ = try body()
            return true
        } catch {
            return false
        }
    }
}

enum WebViewLifetimeOwner {
    case thunderstormInlineExtractor
    case thunderstormGooglePreview
}

enum WebViewLifetime {
    @discardableResult
    static func track<T: WKWebView>(_ webView: T, owner: WebViewLifetimeOwner) -> T {
        webView.isHidden = false
        return webView
    }

    static func dismantle(_ webView: WKWebView, owner: WebViewLifetimeOwner) {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }
}

/// Keeps a non-activating panel looking key while it is on screen.
@MainActor
final class GlassKeyAppearanceClaim {
    private weak var window: NSWindow?

    func install(on window: NSWindow) {
        self.window = window
    }

    func release() {
        window = nil
    }
}

enum CalloutSafeScreens {
    static func underMouse(_ location: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(location, $0.frame, false) }
    }
}

// MARK: - Rename popover and search field

struct DroppyRenamePopover: View {
    let text: String
    let title: String
    let placeholder: String
    var activatesOwningPanel: Bool = false
    let onSave: () -> Void
    let onCancel: () -> Void

    @State private var draft: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            TextField(placeholder, text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { onSave() }
                .onExitCommand { onCancel() }
            HStack(spacing: 8) {
                Spacer()
                Button(String(localized: "Cancel")) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Rename")) { onSave() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 280)
        .onAppear {
            draft = text
            focused = true
        }
    }
}

struct DroppySearchField: View {
    @Binding var text: String
    var prompt: String = ""

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
