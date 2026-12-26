//
//  SettingsWindowChrome.swift
//  DroppyKit
//
//  The Settings window itself: the rounded backdrop, the inset detail sheet,
//  and the clearance the native window buttons need.
//
//  Droppy does not use `NavigationSplitView` - it needs a resizable sidebar the
//  split view does not expose - so the window is a plain `HStack` of a sidebar
//  sitting directly on a shared backdrop and a detail pane floating on an inset
//  sheet. Reproducing that shape is the difference between a harness that looks
//  like the Settings panel and one that merely has a sidebar.
//
//  Every number here is mirrored from the host by
//  `scripts/sync_droppykit_tokens.sh`, which fails when the two drift.
//

import SwiftUI
import AppKit
import DroppyKit

// MARK: - Window metrics

/// Geometry of Droppy's Settings window.
public enum DroppySettingsWindowMetrics {
    /// Corner radius of the window itself. The window is transparent and
    /// clipped to this, so the radius is drawn rather than supplied by AppKit.
    public static let windowCornerRadius: CGFloat = 26

    /// Inset of the floating detail sheet from the window's trailing and
    /// vertical edges.
    public static let sheetInset: CGFloat = 10

    /// Corner radius of the detail sheet.
    ///
    /// Derived, never restated: an inset rounded rect stays concentric with its
    /// container only when its radius is the container's minus the inset. Type
    /// a literal here and the two curves stop being parallel.
    public static var sheetCornerRadius: CGFloat { windowCornerRadius - sheetInset }

    /// Fill of the detail sheet on a dark window.
    public static let sheetDarkFillOpacity: Double = 0.34
    /// Fill of the detail sheet on a light window.
    public static let sheetLightFillOpacity: Double = 0.42

    /// Tint laid over the window's material.
    public static let backdropDarkTintOpacity: Double = 0.26
    /// The light counterpart.
    public static let backdropLightTintOpacity: Double = 0.18

    /// Hairline around the window.
    public static let backdropBorderOpacity: Double = 0.14

}

/// Geometry of the native window buttons, and the clearance the sidebar keeps
/// from them.
///
/// Measured on macOS 26: three 14pt buttons pitched 23pt. AppKit draws the
/// buttons; these numbers only drive where content has to start so it does not
/// collide with them.
public enum DroppySettingsWindowChromeMetrics {
    public static let nativeButtonDiameter: CGFloat = 14
    public static let nativeButtonSpacing: CGFloat = 9
    public static var nativeButtonPitch: CGFloat { nativeButtonDiameter + nativeButtonSpacing }

    /// Where the cluster is pinned. The same 18/16 inset aligns it with the
    /// sidebar's top-leading corner and clears the 26pt corner curve.
    public static let trafficLightButtonLeading: CGFloat = 18
    public static let trafficLightButtonTop: CGFloat = 16

    /// Leading inset of the sidebar's header spacer from the window edge.
    public static var leadingInset: CGFloat { trafficLightButtonLeading }
    /// Top inset of that spacer.
    public static var topInset: CGFloat { trafficLightButtonTop }

    /// Width of the native button cluster.
    public static var trafficLightsWidth: CGFloat {
        (nativeButtonDiameter * 3) + (nativeButtonSpacing * 2)
    }

    /// Height the chrome row occupies in the sidebar, pinned to the buttons so
    /// the sidebar's own content clears them.
    public static var rowHeight: CGFloat { nativeButtonDiameter }

    /// Pins AppKit's standard window buttons at the inset Droppy's window
    /// chrome is designed around: leading 18, top 16, at AppKit's native 23pt
    /// pitch.
    ///
    /// Left alone, AppKit lays the buttons out at (9, 9) in the title bar,
    /// hard against the 26pt corner curve, so they read as crammed into the
    /// corner rather than aligned with the sidebar content below them.
    ///
    /// The buttons live inside the window's private theme frame and their
    /// frames are driven by its internal Auto Layout, so a plain
    /// `setFrameOrigin` survives only until the next layout pass - a resize,
    /// or the window being ordered out and back in. Constraints against the
    /// title bar's own view are public API and win the layout pass for good.
    /// The `translatesAutoresizingMaskIntoConstraints` guard keeps a re-run
    /// from installing the pins twice, which would make the layout ambiguous.
    ///
    /// Call this once the window exists and is configured with
    /// `.fullSizeContentView` and a transparent titlebar.
    @MainActor
    public static func pinTrafficLights(in window: NSWindow) {
        window.standardWindowButton(.closeButton)?.isHidden = false
        window.standardWindowButton(.miniaturizeButton)?.isHidden = false
        window.standardWindowButton(.zoomButton)?.isHidden = false

        guard let titlebar = window.standardWindowButton(.closeButton)?.superview else { return }

        let positions: [(type: NSWindow.ButtonType, x: CGFloat)] = [
            (.closeButton, trafficLightButtonLeading),
            (.miniaturizeButton, trafficLightButtonLeading + nativeButtonPitch),
            (.zoomButton, trafficLightButtonLeading + (2 * nativeButtonPitch))
        ]

        for entry in positions {
            guard let button = window.standardWindowButton(entry.type) else { continue }
            guard button.translatesAutoresizingMaskIntoConstraints else { continue }
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.leadingAnchor.constraint(equalTo: titlebar.leadingAnchor, constant: entry.x),
                button.topAnchor.constraint(equalTo: titlebar.topAnchor, constant: trafficLightButtonTop),
                button.widthAnchor.constraint(equalToConstant: nativeButtonDiameter),
                button.heightAnchor.constraint(equalToConstant: nativeButtonDiameter)
            ])
        }
    }
}

// MARK: - Backdrop

/// The Settings window's shared pane: a rounded material with a tint over it
/// and a hairline around it.
///
/// The sidebar sits directly on this - it paints no background of its own -
/// and the detail sheet floats above it.
///
/// - Note: Droppy fills this with its own Dynamic Glass material. The SDK
///   cannot reach that, so it uses the closest system vibrancy and the same
///   tint and border on top. Set `solid` to skip the material entirely, which
///   matches the host's "solid settings background" preference exactly.
public struct DroppySettingsWindowBackdrop: View {
    private let solid: Bool
    private let isDark: Bool
    private let cornerRadius: CGFloat

    public init(
        solid: Bool = false,
        isDark: Bool = true,
        cornerRadius: CGFloat = DroppySettingsWindowMetrics.windowCornerRadius
    ) {
        self.solid = solid
        self.isDark = isDark
        self.cornerRadius = cornerRadius
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    public var body: some View {
        Group {
            if solid {
                shape.fill(AdaptiveColors.panelBackgroundAuto)
            } else {
                shape
                    .fill(.clear)
                    .background {
                        DroppyVibrancyView(material: .underWindowBackground)
                    }
                    .overlay {
                        shape
                            .fill(isDark ? Color.black : Color.white)
                            .opacity(
                                isDark
                                    ? DroppySettingsWindowMetrics.backdropDarkTintOpacity
                                    : DroppySettingsWindowMetrics.backdropLightTintOpacity
                            )
                    }
                    .clipShape(shape)
            }
        }
        .overlay {
            shape.strokeBorder(
                AdaptiveColors.contrastTintAuto.opacity(DroppySettingsWindowMetrics.backdropBorderOpacity),
                lineWidth: 1
            )
        }
    }
}

/// An AppKit vibrancy layer, so a surface is the material macOS actually
/// provides rather than a flat colour chosen to resemble one.
public struct DroppyVibrancyView: NSViewRepresentable {
    private let material: NSVisualEffectView.Material
    private let blendingMode: NSVisualEffectView.BlendingMode

    public init(
        material: NSVisualEffectView.Material,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        // Direct init(frame:), never a bare init() (macOS 27 executor check).
        let view = NSVisualEffectView(frame: .zero)
        view.material = material
        view.blendingMode = blendingMode
        view.state = .followsWindowActiveState
        return view
    }

    public func updateNSView(_ view: NSVisualEffectView, context: Context) {
        if view.material != material {
            view.material = material
        }
        if view.blendingMode != blendingMode {
            view.blendingMode = blendingMode
        }
    }
}

// MARK: - Detail sheet

public extension View {
    /// Presents this content as Droppy's floating detail sheet: a rounded,
    /// darker pane inset from the window's trailing and vertical edges.
    ///
    /// This is the shape a droplet's settings pane is actually shown on, and
    /// the reason the pane's own cards read as cards: they sit on a surface
    /// that is already darker than the window around it.
    ///
    /// - Parameters:
    ///   - isDark: Whether the window is drawn in dark chrome, which decides
    ///     the sheet's fill.
    ///   - leadingInset: The inset on the leading edge. Zero while the sidebar
    ///     is showing, because the sidebar already provides that gap.
    func droppySettingsDetailSheet(
        isDark: Bool = true,
        leadingInset: CGFloat = 0
    ) -> some View {
        let shape = RoundedRectangle(
            cornerRadius: DroppySettingsWindowMetrics.sheetCornerRadius,
            style: .continuous
        )
        return self
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                shape.fill(
                    isDark
                        ? Color.black.opacity(DroppySettingsWindowMetrics.sheetDarkFillOpacity)
                        : Color.white.opacity(DroppySettingsWindowMetrics.sheetLightFillOpacity)
                )
            }
            .clipShape(shape)
            .padding(.leading, leadingInset)
            .padding(.trailing, DroppySettingsWindowMetrics.sheetInset)
            .padding(.vertical, DroppySettingsWindowMetrics.sheetInset)
    }
}
