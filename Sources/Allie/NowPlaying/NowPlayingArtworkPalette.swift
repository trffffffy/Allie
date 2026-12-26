import AppKit
import CoreImage

/// The artwork's average color turned into two readable tones for the equalizer, plus its luminance
/// so artwork can stay legible on dark surfaces.
struct ArtworkPalette: Equatable {
    let baseColor: NSColor
    let highlightColor: NSColor
    let luminance: Double

    static let fallback = ArtworkPalette(
        baseColor: NSColor(white: 0.72, alpha: 0.72),
        highlightColor: NSColor(white: 0.86, alpha: 0.95),
        luminance: 0.5
    )

    /// Top (highlight) to bottom (base), drawn across the equalizer.
    var equalizerColors: [NSColor] { [highlightColor, baseColor] }
    var equalizerGradient: [NSColor] { [highlightColor, baseColor] }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.baseColor.isApproximatelyEqual(to: rhs.baseColor)
            && lhs.highlightColor.isApproximatelyEqual(to: rhs.highlightColor)
            && abs(lhs.luminance - rhs.luminance) < 0.01
    }
}

enum ArtworkPaletteExtractor {
    private static let context = CIContext()

    /// Extracts the palette from an image without retaining it. Cheap enough for track changes.
    static func extract(from image: NSImage?) -> ArtworkPalette {
        guard let image, let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return .fallback
        }
        let input = CIImage(cgImage: cgImage)
        let extent = input.extent.integral
        guard !extent.isEmpty,
              let filter = CIFilter(name: "CIAreaAverage", parameters: [
                  kCIInputImageKey: input,
                  kCIInputExtentKey: CIVector(x: extent.origin.x, y: extent.origin.y,
                                              z: extent.size.width, w: extent.size.height)
              ]),
              let output = filter.outputImage else { return .fallback }

        var bitmap = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        context.render(output, toBitmap: &bitmap, rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: colorSpace)
        let average = NSColor(srgbRed: CGFloat(bitmap[0]) / 255, green: CGFloat(bitmap[1]) / 255,
                              blue: CGFloat(bitmap[2]) / 255, alpha: CGFloat(bitmap[3]) / 255)
        return normalize(average)
    }

    static func luminance(of image: NSImage?) -> Double {
        extract(from: image).luminance
    }

    private static func normalize(_ color: NSColor) -> ArtworkPalette {
        guard let resolved = color.usingColorSpace(.sRGB) else { return .fallback }
        let luminance = Double(0.2126 * resolved.redComponent
                               + 0.7152 * resolved.greenComponent
                               + 0.0722 * resolved.blueComponent)

        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        resolved.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)

        // Grayscale art gets neutral, slightly translucent white bars.
        if saturation < 0.08 {
            let neutral = min(max(brightness, 0.7), 0.92)
            return ArtworkPalette(
                baseColor: NSColor(white: neutral, alpha: 0.72),
                highlightColor: NSColor(white: min(neutral + 0.12, 1), alpha: 0.95),
                luminance: luminance
            )
        }

        let sat = min(max(saturation * 1.12, 0.42), 0.92)
        let bri = min(max(brightness * 1.04, 0.58), 0.94)
        return ArtworkPalette(
            baseColor: NSColor(hue: hue, saturation: sat, brightness: bri, alpha: 0.88),
            highlightColor: NSColor(hue: hue, saturation: max(sat * 0.74, 0.22),
                                    brightness: min(bri + 0.12, 1), alpha: 1),
            luminance: luminance
        )
    }
}

private extension NSColor {
    func isApproximatelyEqual(to other: NSColor, tolerance: CGFloat = 0.002) -> Bool {
        guard let lhs = usingColorSpace(.sRGB), let rhs = other.usingColorSpace(.sRGB) else { return false }
        return abs(lhs.redComponent - rhs.redComponent) <= tolerance
            && abs(lhs.greenComponent - rhs.greenComponent) <= tolerance
            && abs(lhs.blueComponent - rhs.blueComponent) <= tolerance
            && abs(lhs.alphaComponent - rhs.alphaComponent) <= tolerance
    }
}
