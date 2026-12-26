//
//  PanelHostShims.swift
//  DroppyKitHarness
//
//  The handful of host symbols the copied panel sources reach for.
//
//  Every one of these is something Droppy owns and the SDK cannot carry: its
//  preference-key catalogue, and its Settings window controller. The values are
//  copied from the host so the panel behaves identically; the behaviours are
//  reduced to what a harness actually needs.
//

import AppKit
import SwiftUI
import DroppyKit

/// Preference keys the panel reads, copied from Droppy's `UserPreferences`.
///
/// The harness writes them under its own bundle identifier, so dragging the
/// harness's sidebar can never move the real Settings sidebar, or the reverse.
enum AppPreferenceKey {
    /// Last Settings sidebar width in points. Zero or absent means auto-fit to
    /// the longest sidebar label.
    static let settingsSidebarWidth = "settingsSidebarWidth"
}

/// Defaults for ``AppPreferenceKey``, copied from Droppy's `PreferenceDefault`.
enum PreferenceDefault {
    static let settingsSidebarWidth = 0.0
}

/// Stands in for the host's `SettingsWindowController`.
///
/// The panel asks it for the live Settings window so the sidebar's resize clamp
/// can seed itself from the real width instead of flashing the stored one for a
/// frame. In the harness that window is simply the key window.
enum SettingsWindowController {
    static let shared = Proxy()

    struct Proxy {
        @MainActor
        var activeSettingsWindow: NSWindow? {
            NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible }
        }
    }
}

extension View {
    /// Publishes the hero's scroll position so the sticky chrome's compact
    /// title can morph in as the hero leaves.
    ///
    /// In Droppy this lives in `SettingsPageHeaderMorph`, which is bound to the
    /// app's tabs, its update checker and its droplet catalogue and so is not
    /// copyable. The mechanism it provides is: DroppyKit's
    /// ``DroppySettingsScrollAnchor``, mounted at the hero's top edge, reporting
    /// into the same preference the chrome reads. The copied
    /// `SettingsHeroHeader` calls this unchanged.
    func settingsMorphHeroAnchor(title: String, usesContentHero: Bool = true) -> some View {
        overlay(alignment: .top) {
            DroppySettingsScrollAnchor(usesContentHero: usesContentHero)
        }
    }
}

extension DroppyAnimation {
    /// Droppy spells this `panelSlide(for:)` because it reads the screen's
    /// refresh rate; the SDK's is a plain property. The function form exists so
    /// the copied sources call it unchanged.
    static func panelSlide(for screen: NSScreen? = nil) -> Animation {
        _ = screen
        return DroppyAnimation.panelSlide
    }
}
