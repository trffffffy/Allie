import SwiftUI

// MARK: - Settings models (ported from DynamicNotch LockScreen)

enum LockScreenWidgetAppearanceStyle: String, CaseIterable, Codable, Identifiable {
    case ultraThinMaterial
    case ultraThickMaterial
    case liquidGlass

    var id: Self { self }

    var title: String {
        switch self {
        case .ultraThinMaterial: "Soft"
        case .ultraThickMaterial: "Solid"
        case .liquidGlass: "Liquid Glass"
        }
    }
}

enum LockScreenWidgetTintStyle: String, CaseIterable, Codable, Identifiable {
    case neutral
    case accent

    var id: Self { self }

    var title: String {
        switch self {
        case .neutral: "Neutral"
        case .accent: "Accent"
        }
    }

    var resolvedColor: Color? {
        switch self {
        case .neutral: nil
        case .accent: .accentColor
        }
    }
}

enum LockScreenMediaPanelBackgroundStyle: String, CaseIterable, Codable, Identifiable {
    case animatedArtwork
    case staticArtwork
    case black

    var id: Self { self }

    var title: String {
        switch self {
        case .animatedArtwork: "Animated Artwork"
        case .staticArtwork: "Static Artwork"
        case .black: "Black"
        }
    }
}

enum LockScreenCustomSoundKind: String, CaseIterable, Identifiable {
    case lock, unlock

    var id: Self { self }

    var title: String { self == .lock ? "Lock Sound" : "Unlock Sound" }
    var description: String {
        self == .lock
            ? "Played when the screen locks. Choose an audio file, or use the built-in sound."
            : "Played when the screen unlocks. Choose an audio file, or use the built-in sound."
    }
    var systemImage: String { self == .lock ? "lock.fill" : "lock.open.fill" }
    var color: Color { self == .lock ? .orange : .green }
}

/// Everything the lock screen feature remembers (keys mirror DynamicNotch's LockScreenSettings).
struct LockScreenSettings: Codable, Equatable {
    var isLiveActivityEnabled = true
    var isMediaPanelEnabled = true
    var isSoundEnabled = true
    var customSoundPath: String?
    var customLockSoundPath: String?
    var customUnlockSoundPath: String?
    var widgetAppearanceStyle: LockScreenWidgetAppearanceStyle = .ultraThinMaterial
    var widgetTintStyle: LockScreenWidgetTintStyle = .neutral
    var liquidGlassVariant: Int?
    var mediaPanelBackgroundStyle: LockScreenMediaPanelBackgroundStyle = .staticArtwork
    var lyricsEnabled = false
    var isArtworkExpanded = false
    var isLockScreenLyricsShown = false
    var mediaPanelVerticalOffset: Double = 0

    static let mediaPanelVerticalOffsetRange = -100.0...100.0

    var clampedVerticalOffset: Double {
        min(max(mediaPanelVerticalOffset, Self.mediaPanelVerticalOffsetRange.lowerBound),
            Self.mediaPanelVerticalOffsetRange.upperBound)
    }

    private enum CodingKeys: String, CodingKey {
        case isLiveActivityEnabled, isMediaPanelEnabled, isSoundEnabled
        case customSoundPath, customLockSoundPath, customUnlockSoundPath
        case widgetAppearanceStyle, widgetTintStyle, liquidGlassVariant
        case mediaPanelBackgroundStyle, lyricsEnabled, isArtworkExpanded, isLockScreenLyricsShown
        case mediaPanelVerticalOffset
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isLiveActivityEnabled = try c.decodeIfPresent(Bool.self, forKey: .isLiveActivityEnabled) ?? true
        isMediaPanelEnabled = try c.decodeIfPresent(Bool.self, forKey: .isMediaPanelEnabled) ?? true
        isSoundEnabled = try c.decodeIfPresent(Bool.self, forKey: .isSoundEnabled) ?? true
        customSoundPath = try c.decodeIfPresent(String.self, forKey: .customSoundPath)
        customLockSoundPath = try c.decodeIfPresent(String.self, forKey: .customLockSoundPath)
        customUnlockSoundPath = try c.decodeIfPresent(String.self, forKey: .customUnlockSoundPath)
        widgetAppearanceStyle = try c.decodeIfPresent(LockScreenWidgetAppearanceStyle.self, forKey: .widgetAppearanceStyle) ?? .ultraThinMaterial
        widgetTintStyle = try c.decodeIfPresent(LockScreenWidgetTintStyle.self, forKey: .widgetTintStyle) ?? .neutral
        liquidGlassVariant = try c.decodeIfPresent(Int.self, forKey: .liquidGlassVariant)
        mediaPanelBackgroundStyle = try c.decodeIfPresent(LockScreenMediaPanelBackgroundStyle.self, forKey: .mediaPanelBackgroundStyle) ?? .staticArtwork
        lyricsEnabled = try c.decodeIfPresent(Bool.self, forKey: .lyricsEnabled) ?? false
        isArtworkExpanded = try c.decodeIfPresent(Bool.self, forKey: .isArtworkExpanded) ?? false
        isLockScreenLyricsShown = try c.decodeIfPresent(Bool.self, forKey: .isLockScreenLyricsShown) ?? false
        mediaPanelVerticalOffset = try c.decodeIfPresent(Double.self, forKey: .mediaPanelVerticalOffset) ?? 0
    }

    func customSoundPath(for kind: LockScreenCustomSoundKind) -> String? {
        let value: String?
        switch kind {
        case .lock: value = customLockSoundPath ?? customSoundPath
        case .unlock: value = customUnlockSoundPath ?? customSoundPath
        }
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

// MARK: - Minimal live activity bubble settings

/// Behaviour of the detached minimal live-activity bubble beside the closed notch.
struct LiveActivitySettings: Codable, Equatable {
    /// Show remaining/minimal services as detached bubbles beside the main capsule.
    var showsMinimalBubbles = true
    /// Show a bubble for the primary activity too (otherwise only secondary ones).
    var showsPrimaryBubble = false
    /// Expand the notch when a bubble is clicked.
    var clickExpands = true
    /// Expand the notch after holding a bubble down.
    var holdExpands = true
    var holdDuration: Double = 0.22
    /// Expand the notch when the pointer hovers a bubble.
    var hoverExpands = false
    /// Horizontal drag stretches the bubble and pulls it toward the capsule.
    var swipeStretch = true
    /// Maximum horizontal stretch while dragging, in points.
    var maxSwipeShift: Double = 14

    init() {}

    private enum CodingKeys: String, CodingKey {
        case showsMinimalBubbles, showsPrimaryBubble, clickExpands, holdExpands, holdDuration
        case hoverExpands, swipeStretch, maxSwipeShift
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showsMinimalBubbles = try c.decodeIfPresent(Bool.self, forKey: .showsMinimalBubbles) ?? true
        showsPrimaryBubble = try c.decodeIfPresent(Bool.self, forKey: .showsPrimaryBubble) ?? false
        clickExpands = try c.decodeIfPresent(Bool.self, forKey: .clickExpands) ?? true
        holdExpands = try c.decodeIfPresent(Bool.self, forKey: .holdExpands) ?? true
        holdDuration = try c.decodeIfPresent(Double.self, forKey: .holdDuration) ?? 0.22
        hoverExpands = try c.decodeIfPresent(Bool.self, forKey: .hoverExpands) ?? false
        swipeStretch = try c.decodeIfPresent(Bool.self, forKey: .swipeStretch) ?? true
        maxSwipeShift = try c.decodeIfPresent(Double.self, forKey: .maxSwipeShift) ?? 14
    }

    var clampedHoldDuration: Double { min(max(holdDuration, 0.1), 1.2) }
    var clampedSwipeShift: Double { min(max(maxSwipeShift, 6), 32) }
}
