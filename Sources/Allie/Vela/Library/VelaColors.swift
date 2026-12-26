import DroppyKit
//
//  ThunderstormColors.swift
//  Droppy
//
//  Colours: a typed colour (#1219ED, rgb(18 25 237), hsl(237 86% 50%),
//  oklch(45% 0.27 264)) answers as one card with a swatch, in the
//  calculator's place at the top of the list. Return copies the card's
//  notation; ⌘K copies it as hex, rgba(), hsl(), oklch(), a SwiftUI Color
//  or an NSColor.
//

import AppKit
import Foundation

// MARK: - Colours

/// Typed colours answer as a card from the calculator now
/// (`ThunderstormColors.answer`). The provider keeps its command ids
/// working for anything that stored one.
@MainActor
final class ThunderstormColorProvider: ThunderstormLibraryProvider {
    static let shared = ThunderstormColorProvider()
    let commandPrefix = "color"

    var commandDescriptors: [ThunderstormCommandDescriptor] { [] }

    func queryResults(for query: String) -> [ThunderstormSearchResult] { [] }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        let value = payload(of: commandID).removingPercentEncoding ?? payload(of: commandID)
        return {
            ThunderstormColors.copy(value)
        }
    }
}

@MainActor
enum ThunderstormColors {
    /// The card for a typed colour. A hex colour answers as rgb(); any
    /// other notation answers as hex.
    static func answer(for query: String) -> ThunderstormCalcAnswer? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let color = ThunderstormColorValue(parsing: trimmed) else { return nil }
        let typedHex = trimmed.hasPrefix("#")
        let title = typedHex ? color.rgb : color.hex
        let others = typedHex ? [color.hsl, color.oklch] : [color.rgb, color.oklch]
        return ThunderstormCalcAnswer(
            title: title,
            subtitle: others.joined(separator: " · "),
            copyText: title,
            label: .colour,
            identity: color.hex
        )
    }

    /// The ⌘K copies on a colour card. Like every ⌘K copy in the
    /// launcher, each one says so and leaves the launcher open.
    static func copyItems(for color: ThunderstormColorValue) -> [ThunderstormMenuItem] {
        color.notations.enumerated().map { offset, notation in
            ThunderstormMenuItem(
                id: "color.copy.\(notation.id)",
                title: String(localized: "Copy as \(notation.name)"),
                symbolName: "doc.on.doc",
                startsSection: offset == 0
            ) {
                Self.copy(notation.text)
                ThunderstormStatus.success(String(localized: "Color copied"))
            }
        }
    }

    static func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        HapticFeedback.copy()
    }
}

/// A colour read from text, in sRGB 0...1.
struct ThunderstormColorValue: Equatable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
    }

    /// `#RGB`, `#RGBA`, `#RRGGBB`, `#RRGGBBAA`, `rgb()`/`rgba()` with commas
    /// or spaces and numbers or percentages, `hsl()`/`hsla()`, and
    /// `oklch()`.
    init?(parsing input: String) {
        let text = input.trimmingCharacters(in: .whitespaces).lowercased()
        if text.hasPrefix("#") {
            var hex = String(text.dropFirst())
            if hex.count == 3 || hex.count == 4 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard [6, 8].contains(hex.count), let value = UInt64(hex, radix: 16) else { return nil }
            let hasAlpha = hex.count == 8
            let r = Double((value >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
            let g = Double((value >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
            let b = Double((value >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
            let a = hasAlpha ? Double(value & 0xFF) / 255 : 1
            self.init(red: r, green: g, blue: b, alpha: a)
            return
        }
        if let parts = Self.components(of: text, function: "rgb") {
            func channel(_ part: (value: Double, isPercent: Bool)) -> Double {
                part.isPercent ? part.value / 100 : part.value / 255
            }
            self.init(
                red: channel(parts[0]), green: channel(parts[1]), blue: channel(parts[2]),
                alpha: parts.count > 3 ? Self.alpha(parts[3]) : 1
            )
            return
        }
        if let parts = Self.components(of: text, function: "hsl") {
            let (r, g, b) = Self.rgb(hue: parts[0].value / 360, saturation: parts[1].value / 100, lightness: parts[2].value / 100)
            self.init(red: r, green: g, blue: b, alpha: parts.count > 3 ? Self.alpha(parts[3]) : 1)
            return
        }
        if let parts = Self.components(of: text, function: "oklch") {
            let lightness = parts[0].isPercent ? parts[0].value / 100 : parts[0].value
            // A chroma percentage is of 0.4.
            let chroma = parts[1].isPercent ? parts[1].value / 100 * 0.4 : parts[1].value
            let (r, g, b) = Self.srgb(lightness: lightness, chroma: chroma, hue: parts[2].value)
            self.init(red: r, green: g, blue: b, alpha: parts.count > 3 ? Self.alpha(parts[3]) : 1)
            return
        }
        return nil
    }

    /// The numbers inside `function(…)` or `functiona(…)`, each with
    /// whether it was a percentage. Three or four of them.
    private static func components(of text: String, function: String) -> [(value: Double, isPercent: Bool)]? {
        guard text.hasPrefix(function), text.hasSuffix(")"), let open = text.firstIndex(of: "(") else { return nil }
        let name = text[..<open].trimmingCharacters(in: .whitespaces)
        guard name == function || name == function + "a" else { return nil }
        let inner = text[text.index(after: open)..<text.index(before: text.endIndex)]
        let parts = inner.split(whereSeparator: { ", /".contains($0) })
        var values: [(value: Double, isPercent: Bool)] = []
        for part in parts {
            var token = String(part)
            let isPercent = token.hasSuffix("%")
            token = token.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "deg", with: "")
            guard let value = Double(token) else { return nil }
            values.append((value, isPercent))
        }
        return (3...4).contains(values.count) ? values : nil
    }

    private static func alpha(_ part: (value: Double, isPercent: Bool)) -> Double {
        part.isPercent || part.value > 1 ? part.value / 100 : part.value
    }

    private static func rgb(hue: Double, saturation: Double, lightness: Double) -> (Double, Double, Double) {
        guard saturation > 0 else { return (lightness, lightness, lightness) }
        let q = lightness < 0.5 ? lightness * (1 + saturation) : lightness + saturation - lightness * saturation
        let p = 2 * lightness - q
        func channel(_ t: Double) -> Double {
            var t = t
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1 / 6 { return p + (q - p) * 6 * t }
            if t < 1 / 2 { return q }
            if t < 2 / 3 { return p + (q - p) * (2 / 3 - t) * 6 }
            return p
        }
        return (channel(hue + 1 / 3), channel(hue), channel(hue - 1 / 3))
    }

    // MARK: OKLCH

    /// OKLCH to sRGB through OKLab, clipped to what sRGB can show.
    private static func srgb(lightness: Double, chroma: Double, hue: Double) -> (Double, Double, Double) {
        let radians = hue * Double.pi / 180
        let a = chroma * cos(radians)
        let b = chroma * sin(radians)
        let l_ = lightness + 0.3963377774 * a + 0.2158037573 * b
        let m_ = lightness - 0.1055613458 * a - 0.0638541728 * b
        let s_ = lightness - 0.0894841775 * a - 1.2914855480 * b
        let l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let bl = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        return (gamma(r), gamma(g), gamma(bl))
    }

    private static func gamma(_ linear: Double) -> Double {
        let value = min(max(linear, 0), 1)
        return value <= 0.0031308 ? 12.92 * value : 1.055 * Foundation.pow(value, 1 / 2.4) - 0.055
    }

    private static func linear(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : Foundation.pow((channel + 0.055) / 1.055, 2.4)
    }

    /// This colour in OKLCH: lightness 0...1, chroma, hue in degrees.
    var oklchComponents: (lightness: Double, chroma: Double, hue: Double) {
        let r = Self.linear(red), g = Self.linear(green), b = Self.linear(blue)
        let l = cbrt(0.4122214708 * r + 0.5363015719 * g + 0.0514770982 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let labA = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let labB = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let chroma = (labA * labA + labB * labB).squareRoot()
        var hue = atan2(labB, labA) * 180 / Double.pi
        if hue < 0 { hue += 360 }
        return (lightness, chroma, chroma < 0.0001 ? 0 : hue)
    }

    // MARK: Notations

    private var byte: (Int, Int, Int) {
        (Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    private var alphaText: String {
        Self.decimal(alpha, digits: 2)
    }

    private static func decimal(_ value: Double, digits: Int) -> String {
        var text = String(format: "%.\(digits)f", value)
        while text.contains("."), text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    var hex: String {
        let (r, g, b) = byte
        let base = String(format: "#%02X%02X%02X", r, g, b)
        return alpha < 1 ? base + String(format: "%02X", Int((alpha * 255).rounded())) : base
    }

    var rgb: String {
        let (r, g, b) = byte
        return alpha < 1
            ? "rgba(\(r), \(g), \(b), \(alphaText))"
            : "rgb(\(r), \(g), \(b))"
    }

    /// Always with its alpha, as rgba() is.
    var rgba: String {
        let (r, g, b) = byte
        return "rgba(\(r), \(g), \(b), \(alphaText))"
    }

    var hsl: String {
        let maxValue = max(red, green, blue), minValue = min(red, green, blue)
        let lightness = (maxValue + minValue) / 2
        var hue = 0.0, saturation = 0.0
        let delta = maxValue - minValue
        if delta > 0 {
            saturation = lightness > 0.5 ? delta / (2 - maxValue - minValue) : delta / (maxValue + minValue)
            switch maxValue {
            case red: hue = (green - blue) / delta + (green < blue ? 6 : 0)
            case green: hue = (blue - red) / delta + 2
            default: hue = (red - green) / delta + 4
            }
            hue /= 6
        }
        let body = "\(Int((hue * 360).rounded())), \(Int((saturation * 100).rounded()))%, \(Int((lightness * 100).rounded()))%"
        return alpha < 1 ? "hsla(\(body), \(alphaText))" : "hsl(\(body))"
    }

    var oklch: String {
        let (lightness, chroma, hue) = oklchComponents
        let body = "\(Self.decimal(lightness * 100, digits: 2))% \(Self.decimal(chroma, digits: 4)) \(Self.decimal(hue, digits: 2))"
        return alpha < 1 ? "oklch(\(body) / \(alphaText))" : "oklch(\(body))"
    }

    var swiftUI: String {
        let base = String(format: "Color(red: %.3f, green: %.3f, blue: %.3f", red, green, blue)
        return alpha < 1 ? base + ", opacity: \(alphaText))" : base + ")"
    }

    var nsColor: String {
        String(format: "NSColor(srgbRed: %.3f, green: %.3f, blue: %.3f, alpha: ", red, green, blue) + alphaText + ")"
    }

    struct Notation {
        let id: String
        let name: String
        let text: String
    }

    /// Every notation ⌘K copies, in menu order.
    var notations: [Notation] {
        [
            Notation(id: "hex", name: "HEX", text: hex),
            Notation(id: "rgba", name: "rgba()", text: rgba),
            Notation(id: "hsl", name: "hsl()", text: hsl),
            Notation(id: "oklch", name: "oklch()", text: oklch),
            Notation(id: "swiftUI", name: "SwiftUI Color", text: swiftUI),
            Notation(id: "nsColor", name: "NSColor", text: nsColor),
        ]
    }
}
