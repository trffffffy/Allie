//
//  PanelColorShims.swift
//  DroppyKitHarness
//
//  The two `Color` helpers the copied panel sources call.
//
//  In Droppy they live on `Color` in `ClipboardManager.swift`, next to the tag
//  colours they were written for, which is not a file the SDK can carry. The
//  bodies below are that file's, unchanged, so the sidebar's gradient tiles
//  resolve to the same stops as the host's.
//

import AppKit
import SwiftUI
import DroppyKit

extension Color {
    /// A darker variant, by scaling HSB brightness and keeping hue and
    /// saturation, so saturated colours stay legible behind white text.
    func darkened(by fraction: Double) -> Color {
        let base = (NSColor(self).usingColorSpace(.sRGB)) ?? NSColor(self)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let scaled = max(0, min(1, brightness * CGFloat(1 - fraction)))
        return Color(hue: Double(hue), saturation: Double(saturation), brightness: Double(scaled), opacity: Double(alpha))
    }

    /// A lighter, slightly more pastel variant: brightness raised toward white
    /// with saturation eased, hue kept.
    func lightened(by fraction: Double) -> Color {
        let base = (NSColor(self).usingColorSpace(.sRGB)) ?? NSColor(self)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let clamped = CGFloat(max(0, min(1, fraction)))
        let newBrightness = brightness + (1 - brightness) * clamped
        let newSaturation = saturation * (1 - clamped * 0.35)
        return Color(hue: Double(hue), saturation: Double(newSaturation), brightness: Double(newBrightness), opacity: Double(alpha))
    }
}
