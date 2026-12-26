import DroppyKit
//
//  ThunderstormPaletteSettings.swift
//  Droppy
//
//  How the launcher looks and behaves, as Settings, Thunderstorm, General
//  sets it: its launcher size, background and appearance, which display it
//  opens on, what Escape does, how long it keeps its place after it closes,
//  the keyboard it switches to, and whether a click or a double click opens
//  a row. Device-specific ones (the input source) never travel in a backup.
//

import AppKit
import SwiftUI

enum ThunderstormPaletteSettings {
    // MARK: Keys

    static let launcherSizeKey = "thunderstormInterfaceSize"
    static let velaLookKey = "velaLook"
    static let transparencyKey = "thunderstormBackgroundTransparency"
    static let appearanceKey = "thunderstormAppearance"
    static let openOnKey = "thunderstormOpenOn"
    static let escapeKey = "thunderstormEscapeBehavior"
    static let returnToRootKey = "thunderstormReturnToRootDelay"
    static let inputSourceKey = "thunderstormInputSource"
    static let openWithKey = "thunderstormOpenWith"
    static let favoritesStripKey = "thunderstormCompactFavoritesStrip"

    // MARK: Launcher size

    enum LauncherSize: String, CaseIterable, Identifiable {
        case regular
        case roomy
        case roomier

        var id: String { rawValue }

        /// A stored choice, including the values earlier builds stored, so
        /// nobody loses the size they picked.
        init?(storedValue: String) {
            if let current = LauncherSize(rawValue: storedValue) {
                self = current
                return
            }
            switch storedValue {
            case "default": self = .regular
            case "large": self = .roomy
            case "larger": self = .roomier
            default: return nil
            }
        }

        /// Steps of an eighth, so the launcher's whole and half point
        /// metrics stay on half points at every size.
        var scale: CGFloat {
            switch self {
            case .regular: return 1
            case .roomy: return 1.125
            case .roomier: return 1.25
            }
        }

        var title: String {
            switch self {
            case .regular: return String(localized: "Default")
            case .roomy: return String(localized: "Large")
            case .roomier: return String(localized: "Larger")
            }
        }
    }

    static var launcherSize: LauncherSize {
        UserDefaults.standard.string(forKey: launcherSizeKey).flatMap(LauncherSize.init(storedValue:)) ?? .regular
    }

    // MARK: Vela Look

    enum VelaLook: String, CaseIterable, Identifiable {
        case spotlight
        case island

        var id: String { rawValue }

        var title: String {
            switch self {
            case .spotlight: return String(localized: "Spotlight Look")
            case .island: return String(localized: "Island Look")
            }
        }
    }

    static var velaLook: VelaLook {
        UserDefaults.standard.string(forKey: velaLookKey).flatMap(VelaLook.init(rawValue:)) ?? .spotlight
    }

    // MARK: Background

    /// 0 is a solid panel, 1 the clearest glass; the default leaves the
    /// panel exactly as Droppy's surface settings draw it.
    static let defaultTransparency: Double = 0.5

    static var transparency: Double {
        guard UserDefaults.standard.object(forKey: transparencyKey) != nil else { return defaultTransparency }
        return min(max(UserDefaults.standard.double(forKey: transparencyKey), 0), 1)
    }

    // MARK: Appearance

    /// The launcher's own scheme. `.system` (shown as Automatic, the
    /// default) follows Droppy: the system appearance, like every floating
    /// surface (docs-internal/appearance-policy.md). Light and Dark pin the
    /// launcher's window to that scheme; the surface stays THE floating
    /// surface in the floating finish, drawn in that scheme.
    enum Appearance: String, CaseIterable, Identifiable {
        case system
        case light
        case dark

        var id: String { rawValue }

        var title: String {
            switch self {
            case .system: return String(localized: "Automatic")
            case .light: return String(localized: "Light")
            case .dark: return String(localized: "Dark")
            }
        }
    }

    static var appearance: Appearance {
        UserDefaults.standard.string(forKey: appearanceKey).flatMap(Appearance.init(rawValue:)) ?? .system
    }

    // MARK: Placement

    enum OpenOn: String, CaseIterable, Identifiable {
        case pointerScreen = "pointer"
        case mainDisplay = "main"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .pointerScreen: return String(localized: "Screen with the pointer")
            case .mainDisplay: return String(localized: "Main display")
            }
        }
    }

    static var openOn: OpenOn {
        UserDefaults.standard.string(forKey: openOnKey).flatMap(OpenOn.init(rawValue:)) ?? .pointerScreen
    }

    // MARK: Escape

    enum EscapeBehavior: String, CaseIterable, Identifiable {
        /// Clears the text, then goes back a screen, then closes.
        case goBack = "back"
        /// Closes at once, and the next open starts over.
        case closeAndReset = "close"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .goBack: return String(localized: "Go back, then close")
            case .closeAndReset: return String(localized: "Close and reset")
            }
        }
    }

    static var escapeBehavior: EscapeBehavior {
        UserDefaults.standard.string(forKey: escapeKey).flatMap(EscapeBehavior.init(rawValue:)) ?? .goBack
    }

    // MARK: Return to root search

    /// Seconds the launcher keeps its screen, text and highlight after it
    /// closes; 0 starts every open at the root.
    static let returnToRootChoices: [Int] = [0, 5, 15, 30, 60, 90]

    static var returnToRootDelay: Int {
        let stored = UserDefaults.standard.integer(forKey: returnToRootKey)
        return returnToRootChoices.contains(stored) ? stored : 0
    }

    static func returnToRootTitle(_ seconds: Int) -> String {
        switch seconds {
        case 5: return String(localized: "After 5 seconds")
        case 15: return String(localized: "After 15 seconds")
        case 30: return String(localized: "After 30 seconds")
        case 60: return String(localized: "After 1 minute")
        case 90: return String(localized: "After 90 seconds")
        default: return String(localized: "Immediately")
        }
    }

    // MARK: Keyboard while searching

    /// The input source the launcher switches to while it is open, by its
    /// identifier; empty leaves the keyboard alone.
    static var inputSourceID: String {
        UserDefaults.standard.string(forKey: inputSourceKey) ?? ""
    }

    // MARK: Clicks

    enum OpenWith: String, CaseIterable, Identifiable {
        case singleClick = "single"
        /// A click selects, a double click opens.
        case doubleClick = "double"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .singleClick: return String(localized: "Single click")
            case .doubleClick: return String(localized: "Double click")
            }
        }
    }

    static var openWith: OpenWith {
        UserDefaults.standard.string(forKey: openWithKey).flatMap(OpenWith.init(rawValue:)) ?? .singleClick
    }

    // MARK: Compact bar

    /// Up to five favourites at the end of the compact bar. On unless turned
    /// off.
    static var showsFavoritesStrip: Bool {
        UserDefaults.standard.object(forKey: favoritesStripKey) as? Bool ?? true
    }
}
