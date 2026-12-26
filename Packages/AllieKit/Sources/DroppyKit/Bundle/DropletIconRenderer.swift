//
//  DropletIconRenderer.swift
//  DroppyKit
//
//  Composites an Icon Composer document into an NSImage.
//
//  This is a PREVIEW, not the shipping renderer. Xcode compiles a `.icon` into
//  `Assets.car` and macOS composites it with material, specular and tinting
//  passes this cannot reproduce. What it does reproduce is what a reader
//  actually needs: which layers are present, their order, their scale and
//  offset, and whether the mark survives the safe area.
//
//  It lives in the SDK rather than in the harness because BOTH sides need it
//  and they must agree. The harness draws a droplet's icon so its author can
//  check it before submitting; Droppy draws the same icon in its widget picker
//  and its Store, out of the installed `.droplet` bundle, where there is no
//  compiled asset catalogue to read instead. Two renderers would be two answers
//  to "what does my icon look like", and the developer would only ever see one
//  of them.
//

import AppKit
import Foundation

public enum DropletIconRenderer {
    /// Renders the icon document at `url` at `pixelSize` points square.
    ///
    /// Returns `nil` when the document cannot be read; the caller shows the
    /// placeholder and reports the validation error separately.
    public static func render(documentAt url: URL, pixelSize: CGFloat = 512) -> NSImage? {
        guard let data = try? Data(contentsOf: url.appendingPathComponent(DropletIcon.documentFileName)),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let groups = root["groups"] as? [[String: Any]] else {
            return nil
        }

        let assetsURL = url.appendingPathComponent(DropletIcon.assetsDirectoryName)
        let canvas = NSImage(size: NSSize(width: pixelSize, height: pixelSize))

        canvas.lockFocus()
        defer { canvas.unlockFocus() }

        let bounds = NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize)
        drawBackground(fills: root["fill-specializations"] as? [[String: Any]], in: bounds)

        // Layers are stored back to front, which is also draw order.
        for group in groups {
            for layer in group["layers"] as? [[String: Any]] ?? [] {
                if let hidden = layer["hidden"] as? Bool, hidden { continue }
                if let opacity = layerOpacity(layer), opacity == 0 { continue }
                guard let imageName = layer["image-name"] as? String,
                      let image = NSImage(contentsOf: assetsURL.appendingPathComponent(imageName)) else {
                    continue
                }
                draw(image, layer: layer, in: bounds)
            }
        }

        return canvas
    }

    /// The layer's light-appearance opacity, if it declares one.
    ///
    /// A document commonly carries a dark-only layer at `opacity: 0` for light,
    /// which must not be drawn over the light one. Only the unqualified
    /// specialization is read, because the harness previews light.
    private static func layerOpacity(_ layer: [String: Any]) -> Double? {
        guard let specializations = layer["opacity-specializations"] as? [[String: Any]] else { return nil }
        for specialization in specializations where specialization["appearance"] == nil {
            return specialization["value"] as? Double
        }
        return nil
    }

    private static func drawBackground(fills: [[String: Any]]?, in bounds: NSRect) {
        // The unqualified specialization is the light one; the harness previews
        // light because that is the appearance the Store's rows are drawn on.
        let fill = fills?.first { $0["appearance"] == nil }
        guard let value = fill?["value"] as? [String: Any],
              let stops = value["linear-gradient"] as? [String],
              let start = color(fromSpecifier: stops.first),
              let end = color(fromSpecifier: stops.last) else {
            NSColor.clear.setFill()
            bounds.fill()
            return
        }
        NSGradient(starting: start, ending: end)?.draw(in: bounds, angle: -90)
    }

    /// Parses Icon Composer's colour specifier, `"<space>:r,g,b,a"`.
    private static func color(fromSpecifier specifier: String?) -> NSColor? {
        guard let specifier, let separator = specifier.firstIndex(of: ":") else { return nil }
        let space = String(specifier[specifier.startIndex..<separator])
        let components = specifier[specifier.index(after: separator)...]
            .split(separator: ",")
            .compactMap { Double($0) }
        guard components.count == 4 else { return nil }
        let colorSpace: NSColorSpace = space == "display-p3" ? .displayP3 : .sRGB
        return NSColor(
            colorSpace: colorSpace,
            components: components.map { CGFloat($0) },
            count: 4
        )
    }

    private static func draw(_ image: NSImage, layer: [String: Any], in bounds: NSRect) {
        let position = layer["position"] as? [String: Any]
        let scale = CGFloat(position?["scale"] as? Double ?? 1)

        // Icon Composer authors against a 1024pt canvas and stores the offset
        // in those points, so it has to be rescaled to the render size rather
        // than applied raw.
        let translation = position?["translation-in-points"] as? [Double] ?? [0, 0]
        let unit = bounds.width / DropletIcon.canvasSize
        let dx = CGFloat(translation.first ?? 0) * unit
        let dy = CGFloat(translation.count > 1 ? translation[1] : 0) * unit

        let side = bounds.width * scale
        let rect = NSRect(
            x: bounds.midX - side / 2 + dx,
            // AppKit's origin is bottom-left and Icon Composer's y grows
            // downward, so the offset is subtracted here, not added.
            y: bounds.midY - side / 2 - dy,
            width: side,
            height: side
        )

        let opacity = layerOpacity(layer) ?? 1
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: CGFloat(opacity))
    }

    /// The icon of an installed `.droplet` bundle, or `nil` when it ships none.
    ///
    /// A bundle carries its Icon Composer document under `Contents/Resources`
    /// as `<Name>.icon`, which is a directory. `Bundle.url(forResource:)` finds
    /// it by extension without the caller having to know the name the droplet
    /// chose.
    public static func icon(inBundleAt bundleURL: URL, pixelSize: CGFloat = 512) -> NSImage? {
        let resources = bundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: resources,
            includingPropertiesForKeys: nil
        ) else { return nil }

        // The compiled icon first. `droppykit build` runs the same `actool`
        // Xcode runs on an app's icon, which composites the document into the
        // real macOS icon: the squircle, the material, the specular edge and
        // the shadow. Nothing here can reproduce those, and a droplet drawn by
        // the preview instead sat in the Store as a flat mark beside the
        // shaped icons of Droppy's own droplets.
        if let compiled = entries.first(where: { $0.pathExtension == "icns" }),
           let image = NSImage(contentsOf: compiled) {
            // `actool` bakes the shadow into transparent padding around the
            // squircle (about 6-7% per edge), while Droppy's own widget icons
            // are cropped flush to the artwork. Drawing the `.icns` as-is
            // into the same frame left every external droplet visibly smaller
            // than its neighbours in the widget picker. Trim the fully
            // transparent border so the squircle fills the frame like a
            // built-in. The crop is symmetric, so it is identical whether the
            // pixel buffer reads top-down or bottom-up.
            return trimmedCompiledIcon(image) ?? image
        }

        // A bundle built before 1.6.2 carries only the document. It still gets
        // a picture, which is what this renderer is for.
        guard let document = entries.first(where: { $0.pathExtension == DropletIcon.documentExtension }) else {
            return nil
        }
        return render(documentAt: document, pixelSize: pixelSize)
    }

    /// The icon of an installed `.droplet` bundle in `style`, the way the Dock
    /// would draw it: Default, Clear or Tinted, light or dark, with the real
    /// Liquid Glass of the compiled Icon Composer icon.
    ///
    /// Drawn by the system's icon renderer (``DroppySystemIconRenderer``)
    /// from the bundle's `Assets.car`, which `droppykit build` has written
    /// since 1.6.2 and which carries every appearance. Falls back to
    /// ``icon(inBundleAt:pixelSize:)``, the Default rendition, before macOS
    /// 26, for a bundle built before 1.6.2, or when the renderer draws
    /// nothing. Square, flush to the squircle, `pixelSize` pixels. Blocking;
    /// call it off the main thread.
    public static func icon(inBundleAt bundleURL: URL, style: DroppyIconStyle, pixelSize: CGFloat) -> NSImage? {
        guard let roundedPixels = Int(exactly: pixelSize.rounded()) else { return nil }
        let pixels = max(1, roundedPixels)
        if DroppySystemIconRenderer.bundleHasCompiledIcon(at: bundleURL),
           let image = DroppySystemIconRenderer.image(forBundleAt: bundleURL, style: style, pixelSize: pixels) {
            return NSImage(cgImage: image, size: NSSize(width: pixels, height: pixels))
        }
        return icon(inBundleAt: bundleURL, pixelSize: pixelSize)
    }

    /// The creator's avatar from an installed bundle, or `nil` when it ships
    /// none. The submission rules require one, so `nil` here means a bundle
    /// that predates the rule or was assembled by hand.
    public static func creatorAvatar(inBundleAt bundleURL: URL) -> NSImage? {
        let resources = bundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        let manifestURL = resources.appendingPathComponent("droplet.json")
        let avatarName: String

        if let data = try? Data(contentsOf: manifestURL),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let creator = object["creator"] as? [String: Any],
           let candidate = creator["avatar"] as? String,
           candidate.lowercased().hasSuffix(".png"),
           !candidate.contains("/"),
           !candidate.contains("\\"),
           !candidate.contains("..") {
            avatarName = candidate
        } else {
            avatarName = DropletCreatorAvatar.fileName
        }

        let url = resources
            .appendingPathComponent("Assets", isDirectory: true)
            .appendingPathComponent(avatarName)
        return NSImage(contentsOf: url)
    }

    // MARK: - Compiled-icon trim

    /// The largest bitmap in `image`, for the alpha scan below.
    ///
    /// An `.icns` carries the same artwork at many sizes. Scanning the
    /// largest keeps a one-pixel feather from rounding to nothing, and the
    /// crop that comes out of it scales down cleanly.
    private static func largestCGImage(from image: NSImage) -> CGImage? {
        var best: CGImage?
        var bestPixels = 0
        for representation in image.representations {
            let candidate: CGImage?
            if let bitmap = representation as? NSBitmapImageRep {
                candidate = bitmap.cgImage
            } else {
                candidate = representation.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
            if let candidate, candidate.width * candidate.height > bestPixels {
                bestPixels = candidate.width * candidate.height
                best = candidate
            }
        }
        return best ?? image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// Where a compiled icon's squircle body starts, as alpha.
    private static let opaqueAlpha: UInt8 = 160

    /// The compiled `.icns` cropped to its opaque squircle, or `nil` when
    /// there is nothing worth trimming.
    ///
    /// The crop follows the squircle's opaque body (alpha at least
    /// `opaqueAlpha`, the threshold of the Store's `droplet_icon_trim.py`) and
    /// lets `actool`'s soft shadow go, because the squircle is what lines up
    /// with Droppy's own icons, cropped flush to their artwork. Trimming only
    /// the fully transparent border kept that feather, a few percent of the
    /// width, and external droplets still drew a point or two smaller than
    /// their built-in neighbours (Trench 3265f475). The inset is the smallest
    /// on any of the four sides, applied uniformly, so the result stays square
    /// and centred and the crop reads the same from either vertical
    /// orientation.
    private static func trimmedCompiledIcon(_ image: NSImage) -> NSImage? {
        guard let source = largestCGImage(from: image) else { return nil }
        let width = source.width
        let height = source.height
        guard width > 4, height > 4 else { return nil }
        guard
            let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }
        // `context.data` is borrowed: the buffer belongs to the context, and
        // an optimized build may release the context after its last use.
        // Three returns below come after the scan and never touch the
        // context again, so without this the scan could read freed memory
        // (the crash Droppy 15.3.0-insider.20260926 shipped in the clipboard
        // card's edge tone sampler, since removed). Keep it alive to the end
        // of the function.
        defer { withExtendedLifetime(context) {} }
        context.interpolationQuality = .none
        context.draw(source, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        guard let data = context.data else { return nil }

        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for y in 0..<height {
            let rowBase = y * width * 4
            for x in 0..<width {
                // Alpha lives in the last byte of each premultiplied-last
                // pixel. Only the squircle's body counts, not its shadow.
                if pixels[rowBase + x * 4 + 3] >= opaqueAlpha {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }

        let inset = min(min(minX, minY), min(width - 1 - maxX, height - 1 - maxY))
        // One pixel or less is anti-aliasing, not padding: keep the original.
        guard inset > 1 else { return nil }
        let side = min(width, height) - inset * 2
        guard side > 0 else { return nil }
        // Centre the square on the opaque bounds rather than on the canvas,
        // so a mark sitting a point or two off-centre (Icon Composer lets an
        // author nudge it) stays where the author put it instead of drifting
        // to the canvas middle.
        let boundsCenterX = CGFloat(minX + maxX + 1) / 2
        let boundsCenterY = CGFloat(minY + maxY + 1) / 2
        var originX = Int(round(boundsCenterX - CGFloat(side) / 2))
        var originY = Int(round(boundsCenterY - CGFloat(side) / 2))
        originX = max(0, min(width - side, originX))
        originY = max(0, min(height - side, originY))
        let crop = CGRect(x: CGFloat(originX), y: CGFloat(originY), width: CGFloat(side), height: CGFloat(side))
        // The crop rect is symmetric up to the mark's own offset, and the
        // uniform-inset square is exactly flip-invariant; either vertical
        // orientation of the scan buffer addresses the same pixels here.
        guard let cropped = context.makeImage()?.cropping(to: crop) else { return nil }
        let representation = NSBitmapImageRep(cgImage: cropped)
        let trimmed = NSImage(size: NSSize(width: CGFloat(cropped.width), height: CGFloat(cropped.height)))
        trimmed.addRepresentation(representation)
        return trimmed
    }

}
