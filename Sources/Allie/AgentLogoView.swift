import AppKit
import SwiftUI
import WebKit

/// The animated logo for a coding agent, drawn from the bundled SVG rather than a
/// generic spinner. Each agent uses its matching bundled artwork.
struct AgentLogo: View {
    let agent: String
    var size: CGFloat = 15

    /// The SVG resource (without extension) shown for this agent.
    static func resource(for agent: String) -> String? {
        switch agent.lowercased() {
        case "codex": return "codex"
        case "claude", "claude-code", "claudecode": return "claude-code"
        default: return nil
        }
    }

    var body: some View {
        if let resource = Self.resource(for: agent), AnimatedSVGView.hasResource(resource) {
            AnimatedSVGView(resource: resource, size: size)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            AgentSpinner()
                .frame(width: 12, height: 12)
                .frame(width: size, height: size)
        }
    }
}

/// A short arc going round, kept as a fallback if the bundled agent artwork is missing.
/// Uses a compositor-driven rotation animation instead of a per-frame `TimelineView`.
struct AgentSpinner: View {
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.62)
            .stroke(AngularGradient(colors: [.orange.opacity(0), .orange], center: .center,
                                    startAngle: .degrees(0), endAngle: .degrees(223)),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .onAppear {
                withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                    spinning = true
                }
            }
            .onDisappear { spinning = false }
            .frame(width: 12, height: 12)
    }
}

/// Renders a bundled SMIL-animated SVG in a transparent, click-through WKWebView.
struct AnimatedSVGView: NSViewRepresentable {
    let resource: String
    let size: CGFloat

    static func svgURL(_ name: String) -> URL? {
        let bundles = [Bundle.main, Bundle(for: BundleToken.self)]
        for bundle in bundles {
            if let url = bundle.url(forResource: name, withExtension: "svg", subdirectory: "PinnedAssets") {
                return url
            }
            if let url = bundle.url(forResource: name, withExtension: "svg") {
                return url
            }
        }
        // Development fallback: look next to the package source tree.
        let candidates = [
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Resources/PinnedAssets/\(name).svg"),
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Resources/PinnedAssets/\(name).svg")
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func hasResource(_ name: String) -> Bool { svgURL(name) != nil }

    static func html(for name: String) -> String? {
        if let cached = Self.cache[name] { return cached }
        guard let url = svgURL(name), let svg = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let document = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <style>
        html, body {
            margin: 0;
            padding: 0;
            width: 100%;
            height: 100%;
            overflow: hidden;
            background: transparent;
        }
        body {
            display: flex;
            align-items: center;
            justify-content: center;
        }
        svg {
            width: 100% !important;
            height: 100% !important;
            display: block;
        }
        </style>
        </head>
        <body>\(svg)</body>
        </html>
        """
        Self.cache[name] = document
        return document
    }

    private final class Cache: @unchecked Sendable {
        var documents: [String: String] = [:]
    }
    private static let store = Cache()
    private static var cache: [String: String] {
        get { store.documents }
        set { store.documents = newValue }
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.suppressesIncrementalRendering = false
        configuration.preferences.isElementFullscreenEnabled = false
        let webView = PassthroughWebView(frame: .zero, configuration: configuration)
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .clear
        webView.allowsMagnification = false
        webView.allowsBackForwardNavigationGestures = false
        if let html = Self.html(for: resource) {
            webView.loadHTMLString(html, baseURL: nil)
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if context.coordinator.resource != resource {
            context.coordinator.resource = resource
            if let html = Self.html(for: resource) {
                webView.loadHTMLString(html, baseURL: nil)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(resource: resource) }

    final class Coordinator {
        var resource: String
        init(resource: String) { self.resource = resource }
    }
}

private final class PassthroughWebView: WKWebView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }
}

private final class BundleToken {}
