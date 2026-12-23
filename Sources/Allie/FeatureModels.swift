import Foundation

enum HUDStyle: String, CaseIterable, Identifiable, Codable {
    case minimalBar
    case segmented
    case compactPill

    var id: Self { self }
    var title: String {
        switch self {
        case .minimalBar: "Minimal Bar"
        case .segmented: "Segmented"
        case .compactPill: "Compact Pill"
        }
    }
}

struct HUDSettings: Codable, Equatable {
    var soundEnabled: Bool = true
    // Kept for decoding existing preferences. The HUD now uses one shared island layout.
    var soundStyle: HUDStyle = .compactPill
    var brightnessEnabled: Bool = true
    var brightnessStyle: HUDStyle = .compactPill
    var keyboardBacklightEnabled: Bool = true
    var keyboardBacklightStyle: HUDStyle = .compactPill

}

enum SystemStatusLook: String, CaseIterable, Identifiable, Codable {
    case minimal
    case detailed

    var id: Self { self }
    var title: String {
        switch self {
        case .minimal: "Minimal"
        case .detailed: "Detailed"
        }
    }
}

struct SystemStatusSettings: Codable, Equatable {
    var look: SystemStatusLook = .minimal
    var cpuOverheatAlert: Bool = true
    var cpuThresholdPercent: Double = 90
}

struct DownloadsSettings: Codable, Equatable {
    var enabled: Bool = true
    var showProgressRing: Bool = true
    var showSpeed: Bool = true
}

struct BluetoothSettings: Codable, Equatable {
    var enabled: Bool = true
    var showBatteryRings: Bool = true
    var showDeviceLevels: Bool = true
}

struct TimerSettings: Codable, Equatable {
    var defaultMinutes: Int = 5
    var playCompletionSound: Bool = true
    var showInCompactNotch: Bool = true
}

enum LaunchpadEntry: Identifiable, Codable, Equatable {
    case feature(String)
    case folder(id: UUID, name: String, items: [String])

    var id: String {
        switch self {
        case .feature(let key): "feature-\(key)"
        case .folder(let id, _, _): "folder-\(id.uuidString)"
        }
    }
}
