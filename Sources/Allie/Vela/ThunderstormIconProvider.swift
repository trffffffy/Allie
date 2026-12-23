import AppKit
import DroppyKit
import SwiftUI

struct ThunderstormLoadedIcon {
    let identity: String
    let image: NSImage
}

@MainActor
final class ThunderstormIconProvider {
    static let shared = ThunderstormIconProvider()

    private let cache = NSCache<NSString, NSImage>()
    /// The background fill of row icons not cached yet
    /// (`prewarmRowIcons(for:)`).
    private var prewarmTask: Task<Void, Never>?

    /// Room for every application's row icon and then some. A row icon is
    /// about 9 KB (48 px square), so the byte limit below is what really
    /// bounds the cache; at 256 entries, scrolling the idle listing's few
    /// hundred applications evicted the icons above it and every row came
    /// back as a placeholder that swapped.
    private static let rowIconCountLimit = 2048

    private init() {
        cache.countLimit = Self.rowIconCountLimit
        // Keyed by file path, so the key space is unbounded and a launcher
        // heavy session will reach the count limit. Bound the bytes too.
        cache.totalCostLimit = 16 * 1024 * 1024
    }

    /// Fills in the row icons of `results` that are not cached yet, one at a
    /// time, the decode and the rasterising off the main thread, so a row
    /// scrolled to later draws its icon on its first frame instead of a
    /// placeholder that swaps. A newer call replaces one still running.
    func prewarmRowIcons(for results: [ThunderstormSearchResult]) {
        let missing = results.filter { $0.url != nil && iconIfAvailable(for: $0) == nil }
        guard !missing.isEmpty else { return }
        prewarmTask?.cancel()
        prewarmTask = Task(priority: .utility) { [weak self] in
            for result in missing.prefix(Self.rowIconCountLimit) {
                guard !Task.isCancelled, let self else { return }
                _ = try? await self.loadIcon(for: result)
            }
        }
    }

    func purge() {
        cache.removeAllObjects()
    }

    /// Approximate decoded footprint, matching ThumbnailCache's convention.
    private nonisolated static func estimatedCost(for image: NSImage) -> Int {
        max(Int(max(image.size.width, 1)) * Int(max(image.size.height, 1)) * 4, 1)
    }

    /// Returns immediately available icons without consulting Launch Services.
    /// Symbol-backed results remain synchronous because they do not touch disk.
    func iconIfAvailable(for result: ThunderstormSearchResult) -> NSImage? {
        // A colour card wears its colour, as a copied colour does.
        if result.kind == .utility,
           ThunderstormCalcLabel(utilityIdentifier: result.utilityIdentifier) == .colour,
           let text = result.utilityCopyText,
           let color = ThunderstormColorValue(parsing: text) {
            return colorSwatchIcon(for: String(color.hex.prefix(7)))
        }

        // A System Settings page wears the icon System Settings gives it,
        // once drawn; until then the row shows the page's symbol.
        if let pageID = result.systemSettingsPageID {
            return MacSystemSettingsPaneIcons.shared.cachedIcon(for: pageID, points: ThunderstormStyle.Metric.listIcon)
        }

        // An extension's command wears its own icon, its extension's or the
        // custom one; one still being read waits in `loadIcon`.
        if let commandID = result.commandID, commandID.hasPrefix("extension:") {
            switch ThunderstormExtensionCommandProvider.shared.iconLookup(forCommandID: commandID) {
            case .ready(let icon): return icon
            case .loading: return nil
            case .noIcon: break
            }
        }

        // Droppy Cloud's commands wear its official icon, never the symbol.
        if result.commandID?.hasPrefix("quickshare.") == true,
           let official = catalogIcon(for: .builtIn(DroppyCloudSource.droppyCloud.catalogIconKey)) {
            return official
        }

        // A droplet's settings page or widget wears that droplet's catalog
        // icon (or its installed bundle's), the one Settings and the Store
        // show, never the symbol.
        if let integrationID = result.integrationID,
           let source = ThunderstormIntegrationCatalog.shared.descriptor(for: integrationID)?.iconSource,
           let icon = catalogIcon(for: source) {
            return icon
        }

        // A quicklink wears its site's, file's or app's icon once known.
        if let commandID = result.commandID, commandID.hasPrefix("quicklink:"),
           let icon = ThunderstormQuicklinkIcons.shared.icon(forCommandID: commandID) {
            return icon
        }

        // A script or shell command wears its own icon (an emoji, an image
        // file, an https image); one still being read waits in `loadIcon`.
        if let commandID = result.commandID, commandID.hasPrefix("script:") || commandID.hasPrefix("shell:") {
            switch ThunderstormCommandIcons.lookup(forCommandID: commandID) {
            case .ready(let icon): return icon
            case .loading: return nil
            case .noIcon: break
            }
        }

        // A window command wears the region it puts the window in.
        if let commandID = result.commandID,
           let icon = ThunderstormWindowIcons.icon(forCommandID: commandID) {
            return icon
        }

        // Calendar, meetings and camera: a meeting wears its calendar's
        // colour.
        if let icon = ThunderstormMeetingIcons.icon(forCommandID: result.commandID) {
            return icon
        }

        if let symbolName = result.symbolName {
            return symbolIcon(named: symbolName)
        }

        if let command = result.command {
            return commandIcon(for: command)
        }

        guard let path = result.url?.path as NSString? else {
            return commandIcon(for: .openDroppySettings)
        }

        if let cached = cache.object(forKey: path) {
            return cached
        }
        return nil
    }

    func loadIcon(for result: ThunderstormSearchResult) async throws -> NSImage {
        try Task.checkCancellation()
        if let available = iconIfAvailable(for: result) {
            return available
        }

        if let pageID = result.systemSettingsPageID, let entry = MacSystemSettingsCatalog.entry(id: pageID) {
            return await MacSystemSettingsPaneIcons.shared.icon(for: entry, points: ThunderstormStyle.Metric.listIcon)
        }

        if let commandID = result.commandID, commandID.hasPrefix("script:") || commandID.hasPrefix("shell:") {
            if let icon = await ThunderstormCommandIcons.load(forCommandID: commandID) { return icon }
            return symbolIcon(named: result.symbolName ?? "terminal")
        }

        // An extension's icon file, found and decoded off the main thread.
        if let commandID = result.commandID, commandID.hasPrefix("extension:") {
            if let icon = await ThunderstormExtensionCommandProvider.shared.loadIcon(forCommandID: commandID) { return icon }
            return symbolIcon(named: result.symbolName ?? "puzzlepiece.extension")
        }

        guard let path = result.url?.path else {
            return commandIcon(for: .openDroppySettings)
        }

        let nativeIcon = try await ThumbnailCache.shared.resolveRawNativeIconAsync(forPath: path)
        try Task.checkCancellation()
        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let rowIcon = await Self.rasterizedRowIcon(nativeIcon)
        try Task.checkCancellation()
        if let cached = cache.object(forKey: key) {
            return cached
        }
        cache.setObject(rowIcon.image, forKey: key, cost: rowIcon.cost)
        return rowIcon.image
    }

    /// A freshly rasterised, thereafter immutable bitmap is safe to hand back
    /// across the actor boundary.
    private struct RasterizedIcon: @unchecked Sendable {
        let image: NSImage
        let cost: Int
    }

    private struct UnsafeImageBox: @unchecked Sendable {
        let image: NSImage
    }

    /// A row draws its icon at `rowIcon` points. The icon Launch Services
    /// hands back carries every representation up to 1024px, and drawing
    /// that through SwiftUI meant resampling it on every frame a row moved
    /// or lit up, which is what made a pointer sweep stutter. Rasterise once,
    /// off the main thread, at a fixed 2x (`NSScreen` is main-thread-only).
    private nonisolated static func rasterizedRowIcon(_ source: NSImage) async -> RasterizedIcon {
        let box = UnsafeImageBox(image: source)
        return await Task.detached(priority: .userInitiated) { () -> RasterizedIcon in
            autoreleasepool { rasterizeRowIcon(box.image) }
        }.value
    }

    private nonisolated static func unscaledCopy(of source: NSImage, points: CGFloat) -> NSImage {
        let copy = source.copy() as! NSImage
        copy.size = NSSize(width: points, height: points)
        return copy
    }

    /// Picks the icon representation nearest a 2x row icon, draws it once
    /// into a Core Graphics bitmap of exactly that size, and wraps the result
    /// at the row's point size. Pixels stay inside Core Graphics: the image
    /// comes out of `makeImage()`, never from a pointer into the buffer.
    private nonisolated static func rasterizeRowIcon(_ source: NSImage) -> RasterizedIcon {
        let points = ThunderstormStyle.Metric.listIcon
        let side = Int(points * 2)
        let fallback = RasterizedIcon(image: unscaledCopy(of: source, points: points), cost: estimatedCost(for: source))
        var wanted = CGRect(x: 0, y: 0, width: side, height: side)
        guard let best = source.cgImage(forProposedRect: &wanted, context: nil, hints: nil),
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(
                  data: nil,
                  width: side,
                  height: side,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: sRGB,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return fallback }
        canvas.interpolationQuality = .high
        canvas.draw(best, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let rendered = canvas.makeImage() else { return fallback }
        return RasterizedIcon(
            image: NSImage(cgImage: rendered, size: NSSize(width: points, height: points)),
            cost: rendered.bytesPerRow * rendered.height
        )
    }

    func placeholderIcon(for result: ThunderstormSearchResult) -> NSImage {
        symbolIcon(named: result.symbolName ?? result.kind.symbolName)
    }

    /// Returns cached or inexpensive clipboard icons without reading image files
    /// or asking Launch Services for a native file icon.
    func iconIfAvailable(for match: ThunderstormClipboardMatch) -> NSImage? {
        let key = "clipboard:\(match.item.id.uuidString)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        switch match.item.type {
        case .image:
            guard let thumbnail = ThumbnailCache.shared.cachedThumbnail(for: match.item) else {
                return nil
            }
            return cachePreparedCopy(of: thumbnail, forKey: key)
        case .file:
            if let path = match.item.content, !path.isEmpty {
                guard let nativeIcon = ThumbnailCache.shared.cachedIconIfAvailable(forPath: path) else {
                    return nil
                }
                return cachePreparedCopy(of: nativeIcon, forKey: key)
            }
            return symbolIcon(named: "doc")
        case .url:
            return symbolIcon(named: "link")
        case .color:
            return colorSwatchIcon(for: match.item.content)
        case .text:
            if let color = ThunderstormClipboardKind.cssColor(of: match.item) {
                return colorSwatchIcon(for: String(color.hex.prefix(7)))
            }
            return symbolIcon(named: "doc.on.clipboard")
        case .object:
            return symbolIcon(named: "shippingbox")
        }
    }

    func loadIcon(for match: ThunderstormClipboardMatch) async throws -> NSImage {
        try Task.checkCancellation()
        if let available = iconIfAvailable(for: match) {
            return available
        }

        let key = "clipboard:\(match.item.id.uuidString)" as NSString
        let image: NSImage

        switch match.item.type {
        case .image:
            image = await ThumbnailCache.shared.thumbnailAsync(for: match.item)
                ?? symbolIcon(named: "photo")
            try Task.checkCancellation()
        case .file:
            if let path = match.item.content, !path.isEmpty {
                image = try await ThumbnailCache.shared.loadNativeIconAsync(forPath: path)
            } else {
                image = symbolIcon(named: "doc")
            }
        case .url:
            image = symbolIcon(named: "link")
        case .color:
            image = colorSwatchIcon(for: match.item.content)
        case .text:
            if let color = ThunderstormClipboardKind.cssColor(of: match.item) {
                image = colorSwatchIcon(for: String(color.hex.prefix(7)))
            } else {
                image = symbolIcon(named: "doc.on.clipboard")
            }
        case .object:
            image = symbolIcon(named: "shippingbox")
        }

        try Task.checkCancellation()
        if let cached = cache.object(forKey: key) {
            return cached
        }
        try Task.checkCancellation()
        return cachePreparedCopy(of: image, forKey: key)
    }

    func placeholderIcon(for match: ThunderstormClipboardMatch) -> NSImage {
        switch match.item.type {
        case .image:
            return symbolIcon(named: "photo")
        case .file:
            return symbolIcon(named: "doc")
        case .url:
            return symbolIcon(named: "link")
        case .color:
            return colorSwatchIcon(for: match.item.content)
        case .text:
            if let color = ThunderstormClipboardKind.cssColor(of: match.item) {
                return colorSwatchIcon(for: String(color.hex.prefix(7)))
            }
            return symbolIcon(named: "doc.on.clipboard")
        case .object:
            return symbolIcon(named: "shippingbox")
        }
    }

    private func cachePreparedCopy(of source: NSImage, forKey key: NSString) -> NSImage {
        let image = source.copy() as! NSImage
        image.size = NSSize(width: 36, height: 36)
        cache.setObject(image, forKey: key, cost: Self.estimatedCost(for: image))
        return image
    }

    private func commandIcon(for command: ThunderstormCommand) -> NSImage {
        let key = "command:\(command.rawValue)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let configuration = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
        let image = NSImage(
            systemSymbolName: "gearshape.fill",
            accessibilityDescription: nil
        )?
        .withSymbolConfiguration(configuration) ?? NSImage()
        image.size = NSSize(width: 36, height: 36)
        cache.setObject(image, forKey: key, cost: Self.estimatedCost(for: image))
        return image
    }

    /// A catalog or droplet-bundle icon at row size, with the tile in the
    /// launcher window's own scheme (`launcherIsDark`), in the user's icon
    /// style. The shared key also tracks the bundle and each completed render,
    /// so a previous-style picture cannot stay cached after its replacement.
    private func catalogIcon(for source: DropletIconSource) -> NSImage? {
        let scheme: ColorScheme = ThunderstormWindowController.shared.launcherIsDark ? .dark : .light
        guard let snapshotKey = DropletIconStore.shared.nsImageCacheKey(
            for: source, pointSize: ThunderstormStyle.Metric.listIcon, scheme: scheme
        ) else { return nil }
        let key = "catalog|\(snapshotKey)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let image = DropletIconStore.shared.nsImage(
            for: source, pointSize: ThunderstormStyle.Metric.listIcon, scheme: scheme
        ) else {
            return nil
        }
        cache.setObject(image, forKey: key, cost: Self.estimatedCost(for: image))
        return image
    }

    private func symbolIcon(named systemName: String) -> NSImage {
        let key = "symbol:\(systemName)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let configuration = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
        let image = NSImage(
            systemSymbolName: systemName,
            accessibilityDescription: nil
        )?
        .withSymbolConfiguration(configuration) ?? NSImage()
        image.size = NSSize(width: 36, height: 36)
        cache.setObject(image, forKey: key, cost: Self.estimatedCost(for: image))
        return image
    }

    private func colorSwatchIcon(for hexString: String?) -> NSImage {
        let key = "color:\(hexString ?? "default")" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let size = NSSize(width: 36, height: 36)
        let image = NSImage(size: size)
        image.lockFocus()

        let bounds = NSRect(origin: .zero, size: size)
        let outerPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 3), xRadius: 9, yRadius: 9)
        NSColor.white.withAlphaComponent(0.14).setStroke()
        outerPath.lineWidth = 1

        let color = NSColor(hexString: hexString) ?? .systemGray
        color.setFill()
        outerPath.fill()
        outerPath.stroke()

        image.unlockFocus()
        cache.setObject(image, forKey: key, cost: Self.estimatedCost(for: image))
        return image
    }
}

private extension NSColor {
    convenience init?(hexString: String?) {
        guard var hexString else { return nil }
        hexString = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        hexString = hexString.replacingOccurrences(of: "#", with: "")

        guard hexString.count == 6 else { return nil }

        var rgbValue: UInt64 = 0
        guard Scanner(string: hexString).scanHexInt64(&rgbValue) else { return nil }

        self.init(
            red: CGFloat((rgbValue & 0xFF0000) >> 16) / 255,
            green: CGFloat((rgbValue & 0x00FF00) >> 8) / 255,
            blue: CGFloat(rgbValue & 0x0000FF) / 255,
            alpha: 1
        )
    }
}
