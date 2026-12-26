//
//  SettingsSidebarLayout.swift
//  Droppy
//
//  Geometry of the Settings window's top-leading corner.
//
//  The Settings window is a `NavigationSplitView` whose sidebar is the native
//  source list (`List(selection:)` with `.listStyle(.sidebar)`, see
//  `SettingsView.settingsLeftPanel`), so macOS owns the sidebar's width,
//  collapsing, selection and resizing. The hand-built sidebar this file used to
//  hold (a SwiftUI split with an AppKit drag handle, its width limits, shared
//  drag state and collapsed reveal handle) went with that move; what is left
//  is the window-chrome geometry the page chrome still measures against.
//
//  The file keeps its name because `scripts/sync_droppykit.sh` copies it into
//  DroppyKit's harness by path.
//

import AppKit
import SwiftUI
import DroppyKit

// MARK: - Window chrome metrics

/// Geometry of the Settings window's top-leading corner: the native window
/// buttons AppKit draws there, and the clearance a chrome row keeps from them.
///
/// One source of truth because the native buttons are drawn by the window
/// server in the title bar (never inside the SwiftUI tree), so every inset
/// that clears them has to agree on where they end.
enum SettingsWindowChromeMetrics {
    /// Measured AppKit window-button geometry on WindowsServer (macOS 26):
    /// three 14pt buttons, pitched 23pt (9pt gaps), defaulted to (9, 9) in
    /// the title bar. The buttons themselves are drawn by AppKit; these
    /// numbers only drive the clearance math and where we pin them.
    static let nativeButtonDiameter: CGFloat = 14
    static let nativeButtonSpacing: CGFloat = 9
    static let nativeButtonPitch: CGFloat = nativeButtonDiameter + nativeButtonSpacing
    /// The placement the window's chrome is designed around, and where the
    /// native buttons are pinned: the same 18/16 inset the previous
    /// hand-drawn traffic lights used, so the cluster aligns with the
    /// sidebar's top-leading corner and clears the 26pt corner curve.
    static let trafficLightButtonLeading: CGFloat = 18
    static let trafficLightButtonTop: CGFloat = 16

    /// Width of the native button cluster.
    static var trafficLightsWidth: CGFloat {
        (nativeButtonDiameter * 3) + (nativeButtonSpacing * 2)
    }

    /// Breathing room a chrome row keeps from the native buttons
    /// (`DroppyWindowTrafficLights.Inset.rowClearance`).
    static let collapsedClusterClearance: CGFloat = 10

    /// The surface wash Droppy Code lays over its window, sheet, veil and
    /// glass capsules: near-black in dark, white in light. Resolves at draw
    /// time, so one value serves every appearance.
    static let surfaceTint = Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0x1E / 255.0, green: 0x1E / 255.0, blue: 0x20 / 255.0, alpha: 1.0)
            : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    }))
}
