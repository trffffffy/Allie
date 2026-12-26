import DroppyKit
//
//  ThunderstormCommandIcons.swift
//  Droppy
//
//  The icons script commands and shell commands wear on their rows, the
//  argument bar and the favourites strip:
//
//  - an emoji, drawn at the row's icon size,
//  - an image file, beside the script or anywhere on disk,
//  - an https image, fetched once and kept in Thunderstorm's folder,
//  - a script's dark-appearance variant (`iconDark`) while the Mac is dark.
//
//  An SF Symbol name is left to the row's own symbol. Files and downloads
//  are read off the main thread and decoded there, straight to a bitmap of
//  the row's size (a PDF has its page drawn into one, sharp at any size),
//  so neither the full artwork nor a resample ever reaches the main thread;
//  until one lands the row shows its symbol
//  (`ThunderstormIconProvider` asks `lookup` first and `load` when told to
//  wait). An image that cannot be read is not asked for again this session.
//  At most `imageLimit` row icons are kept, the least recently stored going
//  first.
//

import AppKit
import CryptoKit
import Foundation
import ImageIO

@MainActor
enum ThunderstormCommandIcons {
    enum Lookup {
        /// No icon of its own: the row's symbol.
        case noIcon
        case ready(NSImage)
        /// Being read; `load` waits for it.
        case loading
    }

    private enum Source: Hashable {
        case emoji(String)
        case file(URL)
        case remote(URL)
    }

    /// Keep row-sized rasters, never the source artwork's representations.
    /// At the standard 24pt row size, 256 Retina icons occupy about 2.25MB.
    private static var images: [String: NSImage] = [:]
    private static var imageOrder: [String] = []
    private static let imageLimit = 256
    private static var failed: Set<String> = []
    private struct Request {
        let token: UUID
        let task: Task<NSImage?, Never>
    }
    private static var inFlight: [String: Request] = [:]

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "icns", "tif", "tiff", "pdf", "heic", "webp", "bmp"]

    // MARK: Asking

    static func lookup(forCommandID commandID: String) -> Lookup {
        guard let resolved = resolve(commandID) else { return .noIcon }
        let side = ThunderstormStyle.Metric.listIcon
        let isDark = ThunderstormWindowController.shared.launcherIsDark
        let key = cacheKey(resolved.key, side: side, isDark: isDark)
        if let image = images[key] { return .ready(image) }
        if failed.contains(key) { return .noIcon }
        if case .emoji(let text) = resolved.source {
            let image = emojiImage(text, side: side)
            store(image, for: key)
            return .ready(image)
        }
        return .loading
    }

    /// The icon, once read or fetched; nil when there is none to show.
    static func load(forCommandID commandID: String) async -> NSImage? {
        guard !Task.isCancelled, let resolved = resolve(commandID) else { return nil }
        let side = ThunderstormStyle.Metric.listIcon
        let isDark = ThunderstormWindowController.shared.launcherIsDark
        let key = cacheKey(resolved.key, side: side, isDark: isDark)
        if let image = images[key] { return image }
        if failed.contains(key) { return nil }
        switch resolved.source {
        case .emoji(let text):
            let image = emojiImage(text, side: side)
            store(image, for: key)
            return image
        case .file(let url):
            return await fetch(key: key, side: side) { await readFile(url) }
        case .remote(let url):
            return await fetch(key: key, side: side) { await download(url) }
        }
    }

    /// The scripts were read again: their icons may have changed too.
    static func forgetScriptIcons() {
        forgetKeys(withPrefix: "script:")
    }

    /// A shell command was edited.
    static func forget(commandID: String) {
        forgetKeys(withPrefix: commandID + "|")
    }

    private static func forgetKeys(withPrefix prefix: String) {
        images = images.filter { !$0.key.hasPrefix(prefix) }
        imageOrder.removeAll { $0.hasPrefix(prefix) }
        failed = failed.filter { !$0.hasPrefix(prefix) }
        let forgotten = inFlight.keys.filter { $0.hasPrefix(prefix) }
        for key in forgotten {
            inFlight.removeValue(forKey: key)?.task.cancel()
        }
    }

    // MARK: Which icon

    private static func resolve(_ commandID: String) -> (key: String, source: Source)? {
        let base = ThunderstormEntryID.baseCommandID(commandID)
        if let script = ThunderstormScriptCommandProvider.shared.script(forCommandID: base) {
            // The launcher's own appearance, not the system's: a launcher set
            // to Dark, or on Dynamic Glass chrome, in light mode is dark.
            let isDark = ThunderstormWindowController.shared.launcherIsDark
            let folder = script.url.deletingLastPathComponent()
            if isDark, let dark = script.iconDark, let source = source(of: dark, relativeTo: folder) {
                return (base + "|dark|" + dark, source)
            }
            if let icon = script.icon, let source = source(of: icon, relativeTo: folder) {
                return (base + "|" + icon, source)
            }
            return nil
        }
        if let command = ThunderstormCustomCommandStore.shared.command(forCommandID: base),
           let source = source(of: command.icon, relativeTo: FileManager.default.homeDirectoryForCurrentUser) {
            return (base + "|" + command.icon, source)
        }
        return nil
    }

    private static func source(of icon: String, relativeTo folder: URL) -> Source? {
        let trimmed = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("https://") {
            return URL(string: trimmed).map(Source.remote)
        }
        if trimmed.lowercased().hasPrefix("http://") { return nil }
        let pathExtension = (trimmed as NSString).pathExtension.lowercased()
        if trimmed.contains("/") || imageExtensions.contains(pathExtension) {
            let path = (trimmed as NSString).expandingTildeInPath
            let url = path.hasPrefix("/")
                ? URL(fileURLWithPath: path)
                : folder.appendingPathComponent(path).standardizedFileURL
            return .file(url)
        }
        // An SF Symbol is the row's own symbol.
        if NSImage(systemSymbolName: trimmed, accessibilityDescription: nil) != nil { return nil }
        // An emoji, or a letter or two.
        if trimmed.count <= 2 { return .emoji(trimmed) }
        return nil
    }

    // MARK: Drawing and reading

    private static func cacheKey(_ sourceKey: String, side: CGFloat, isDark: Bool) -> String {
        "\(sourceKey)|\(side)|\(isDark)"
    }

    private static func store(_ image: NSImage, for key: String) {
        images.removeValue(forKey: key)
        imageOrder.removeAll { $0 == key }
        while images.count >= imageLimit {
            images.removeValue(forKey: imageOrder.removeFirst())
        }
        images[key] = image
        imageOrder.append(key)
    }

    /// A decoded row icon on its way from the reading thread.
    private struct RowRaster: @unchecked Sendable {
        let image: CGImage
    }

    /// A bitmap of at most `pixels` on its longer side, decoded straight
    /// from the file's bytes, off the main thread. Never through
    /// `IconDownsampler`: its shared cache keys on the source image, which
    /// is gone the moment this returns, so each icon left a dead entry that
    /// pushed live Settings and sidebar icons out.
    nonisolated private static func rowRaster(from data: Data, pixels: Int) -> RowRaster? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              (CGImageSourceGetType(source) as String?) != pdfTypeIdentifier else {
            // A PDF is vector art: its page is drawn at the row's size.
            // ImageIO hands one back at the page's own 1x size (a 24 point
            // icon as 24 pixels), soft on a Retina row.
            return pdfRaster(from: data, pixels: pixels)
        }
        let count = CGImageSourceGetCount(source)
        // An .icns or a .tiff carries several sizes: the smallest that is at
        // least the row's, else the largest there is.
        var best: (index: Int, width: Int)?
        if count > 1 {
            for index in 0..<count {
                guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                      let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue else { continue }
                guard let current = best else {
                    best = (index, width)
                    continue
                }
                let fits = width >= pixels
                let currentFits = current.width >= pixels
                let isBetter = fits
                    ? !currentFits || width < current.width
                    : !currentFits && width > current.width
                if isBetter { best = (index, width) }
            }
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, best?.index ?? 0, options as CFDictionary) else {
            return nil
        }
        return RowRaster(image: image)
    }

    /// ImageIO's type for a PDF (`UTType.pdf`).
    nonisolated private static let pdfTypeIdentifier = "com.adobe.pdf"

    /// A PDF's first page, drawn to `pixels` on its longer side with its
    /// shape and rotation kept; nil when the bytes are not a PDF.
    nonisolated private static func pdfRaster(from data: Data, pixels: Int) -> RowRaster? {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox)
        let quarterTurns = ((Int(page.rotationAngle) / 90) % 4 + 4) % 4
        let isSideways = quarterTurns % 2 == 1
        let width = isSideways ? box.height : box.width
        let height = isSideways ? box.width : box.height
        guard width > 0, height > 0, pixels > 0 else { return nil }
        let scale = CGFloat(pixels) / max(width, height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: max(1, Int((width * scale).rounded())),
                  height: max(1, Int((height * scale).rounded())),
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)
        // The page's own rotation (clockwise, in quarter turns), so it reads
        // the way a PDF viewer shows it.
        switch quarterTurns {
        case 1:
            context.translateBy(x: 0, y: height)
            context.rotate(by: -.pi / 2)
        case 2:
            context.translateBy(x: width, y: height)
            context.rotate(by: .pi)
        case 3:
            context.translateBy(x: width, y: 0)
            context.rotate(by: .pi / 2)
        default:
            break
        }
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { return nil }
        return RowRaster(image: image)
    }

    /// Whether `data` is an image ImageIO decodes, or a PDF.
    nonisolated private static func isIconData(_ data: Data) -> Bool {
        if let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 {
            return true
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider) else { return false }
        return document.numberOfPages > 0
    }

    /// The decoded bitmap at the row's size in points, its shape kept.
    private static func rowImage(_ raster: RowRaster, side: CGFloat) -> NSImage {
        let width = CGFloat(raster.image.width)
        let height = CGFloat(raster.image.height)
        let scale = side / max(width, height, 1)
        return NSImage(cgImage: raster.image, size: NSSize(width: width * scale, height: height * scale))
    }

    /// Drawn whenever AppKit draws it, on whatever thread that is.
    nonisolated private static func emojiImage(_ text: String, side: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let font = NSFont.systemFont(ofSize: rect.height * 0.8)
            let attributed = NSAttributedString(string: text, attributes: [.font: font])
            let size = attributed.size()
            attributed.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
            return true
        }
        // A letter or two draws in the attributed string's default black,
        // which vanished on the dark launcher. As a template it takes the
        // row's ink in both appearances; an emoji keeps its own colours.
        image.isTemplate = !containsEmoji(text)
        return image
    }

    /// True when `text` has a character that draws in colour.
    nonisolated private static func containsEmoji(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let properties = scalar.properties
            return properties.isEmojiPresentation
                || scalar.value == 0xFE0F
                || (properties.isEmoji && properties.generalCategory == .otherSymbol)
        }
    }

    /// One read or download per icon, however many rows ask at once. The
    /// bytes are read and decoded together, off the main thread; only the
    /// finished row bitmap comes back.
    private static func fetch(
        key: String,
        side: CGFloat,
        _ work: @escaping @Sendable () async -> Data?
    ) async -> NSImage? {
        if let running = inFlight[key] { return await running.task.value }
        let token = UUID()
        let pixels = Int((side * 2).rounded(.up))
        let task = Task { () -> NSImage? in
            defer {
                if inFlight[key]?.token == token {
                    inFlight.removeValue(forKey: key)
                }
            }
            let readTask = Task.detached(priority: .utility) { () -> RowRaster? in
                guard let data = await work(), !Task.isCancelled else { return nil }
                return ThunderstormCommandIcons.rowRaster(from: data, pixels: pixels)
            }
            let raster = await withTaskCancellationHandler {
                await readTask.value
            } onCancel: {
                readTask.cancel()
            }
            guard !Task.isCancelled, inFlight[key]?.token == token else { return nil }
            guard let raster else {
                failed.insert(key)
                return nil
            }
            let image = rowImage(raster, side: side)
            store(image, for: key)
            return image
        }
        inFlight[key] = Request(token: token, task: task)
        return await task.value
    }

    nonisolated private static func readFile(_ url: URL) async -> Data? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber, size.intValue <= 4_000_000 else { return nil }
        return try? Data(contentsOf: url)
    }

    /// An https image, kept on disk by its address so it is fetched once.
    nonisolated private static func download(_ url: URL) async -> Data? {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        let folder = ThunderstormLibrary.storageDirectory.appendingPathComponent("ScriptIcons", isDirectory: true)
        let cached = folder.appendingPathComponent(digest)
        if let data = try? Data(contentsOf: cached) { return data }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              data.count <= 2_000_000,
              isIconData(data) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: cached, options: .atomic)
        return data
    }
}
