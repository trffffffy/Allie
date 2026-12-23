import AppKit
import SwiftUI

enum SettingsDensity: String, CaseIterable, Identifiable, Codable {
    case comfortable, compact

    var id: Self { self }
    var title: String { rawValue.capitalized }
    var rowPadding: CGFloat { self == .comfortable ? 8 : 5 }
    var sectionSpacing: CGFloat { self == .comfortable ? 16 : 12 }
}

enum SettingsMotionStyle: String, CaseIterable, Identifiable, Codable {
    case spring, smooth

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

/// Preferences for the Settings window. Island appearance remains independently configurable.
struct SettingsPresentation: Codable, Equatable {
    static let defaultAccent = "#8658D9"
    var density: SettingsDensity = .comfortable
    var accentHex = defaultAccent
    var tintStrength = 0.0
    var glassIntensity = 0.98
    var motionStyle: SettingsMotionStyle = .spring
    var motionSpeed = 1.0

    var accent: Color { Color(hex: accentHex) ?? Color(hex: Self.defaultAccent)! }

    func animation(reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        let duration = 0.24 / min(max(motionSpeed, 0.5), 1.5)
        return motionStyle == .spring
            ? .spring(duration: duration, bounce: 0.12)
            : .easeInOut(duration: duration)
    }
}
