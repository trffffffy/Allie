import DroppyKit
//
//  ThunderstormExtensionImages.swift
//  Droppy
//
//  The pictures extension commands draw (asset files, `data:` images and web
//  images) in launcher rows, details, grids, menus and Command Center tiles,
//  and the extension icons Settings and the launcher show.
//
//  - Every bitmap is decoded at the size it is drawn at
//    (`CGImageSourceCreateThumbnailAtIndex`), off the main thread, and kept
//    in one bounded cache. A view asks the cache in its body: a hit draws at
//    once; a miss draws the image's fallback (or nothing) while the picture
//    is decoded, and the view wakes when it lands (`signal`). Nothing reads,
//    decodes or resamples a full-size image in a view body.
//  - A small `data:` image (a progress ring, an avatar) is decoded on the
//    spot: a command that sends a new one every render never shows a gap.
//  - A web image goes through Droppy's extension icon cache (memory and
//    disk). A favicon (`getFavicon`) first asks the site, on this Mac, for
//    the icon its pages declare, then falls back to `/favicon.ico`.
//

import AppKit
import CryptoKit
import ImageIO
import Observation
import SwiftUI

/// One decoded picture in `ThunderstormExtensionImageCache`: where it comes
/// from and the size it was decoded at. Plain values, so they are the same
/// on every thread.
private struct ThunderstormExtensionImageKey: Hashable, Sendable {
    enum Source: Hashable, Sendable {
        case file(URL)
        /// A `data:` image by the digest of its text, so the cache never
        /// keeps a second copy of the encoded image.
        case data(SHA256.Digest)
        case remote(URL)
    }

    let source: Source
    /// The longest side, in pixels.
    let pixels: Int
    /// The backing scale the point size follows, in hundredths.
    let scale: Int
}

/// `NSCache` wants an object key; this one compares by its key's value.
private final class ThunderstormExtensionImageKeyBox: NSObject {
    let key: ThunderstormExtensionImageKey
    init(_ key: ThunderstormExtensionImageKey) { self.key = key }
    override var hash: Int { key.hashValue }
    override func isEqual(_ object: Any?) -> Bool { (object as? ThunderstormExtensionImageKeyBox)?.key == key }
}

/// What one decode reads.
private enum ThunderstormExtensionImageWork: Sendable {
    case file(URL)
    case data(String)
    case remote(URL)
}

@MainActor
final class ThunderstormExtensionImageCache {
    static let shared = ThunderstormExtensionImageCache()

    /// Posted on the main thread when images asked for have landed, at most
    /// once per main-queue turn. The Command Center tiles and an open menu
    /// redraw on it; view bodies follow `signal` instead.
    static let didLoadImages = Notification.Name("ThunderstormExtensionImageCache.didLoadImages")

    /// The URL fragment `getFavicon` marks its `/favicon.ico` source with.
    nonisolated static let faviconMarker = "droppy-favicon"

    /// Wakes the view bodies that asked for an image still being decoded.
    @MainActor
    @Observable
    final class Signal {
        var revision: UInt64 = 0
    }

    let signal = Signal()

    /// The sharpest attached screen's backing scale: what every image is
    /// decoded for, so a view that is not in a window yet (it reads 1x on a
    /// Retina Mac) never caches a soft picture.
    private(set) var screenScale: CGFloat

    private typealias Key = ThunderstormExtensionImageKey
    private typealias KeyBox = ThunderstormExtensionImageKeyBox
    private typealias Work = ThunderstormExtensionImageWork

    private struct Pending {
        let id: UUID
        let task: Task<NSImage?, Never>
    }

    private static let costLimit = 32 * 1024 * 1024
    /// `data:` images have a cache of their own: a command that animates
    /// one (a meter, a progress ring) sends a new image every render, and
    /// those must not push the icons out.
    private static let dataCostLimit = 8 * 1024 * 1024
    /// A `data:` image up to this many characters decodes in place.
    private static let synchronousDataLimit = 48 * 1024
    /// A source that could not be read is asked for again after this long.
    private static let retryInterval: TimeInterval = 60

    private let cache: NSCache<KeyBox, NSImage> = {
        let cache = NSCache<KeyBox, NSImage>()
        cache.countLimit = 256
        cache.totalCostLimit = ThunderstormExtensionImageCache.costLimit
        return cache
    }()
    private let dataCache: NSCache<KeyBox, NSImage> = {
        let cache = NSCache<KeyBox, NSImage>()
        cache.countLimit = 48
        cache.totalCostLimit = ThunderstormExtensionImageCache.dataCostLimit
        return cache
    }()
    private var inFlight: [Key: Pending] = [:]
    private var failures: [Key: Date] = [:]
    private var isWakeScheduled = false
    private var screenObserver: NSObjectProtocol?

    private init() {
        screenScale = Self.currentScreenScale()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                ThunderstormExtensionImageCache.shared.screenScale = ThunderstormExtensionImageCache.currentScreenScale()
            }
        }
    }

    private static func currentScreenScale() -> CGFloat {
        max(NSScreen.screens.map(\.backingScaleFactor).max() ?? 2, 1)
    }

    /// Pixels for the longest side of an image shown `points` large, or as
    /// wide as the launcher when its frame decides.
    func pixels(forPoints points: CGFloat?) -> Int {
        let side = points ?? ThunderstormStyle.Metric.windowWidth
        return max(1, Int((side * screenScale).rounded(.up)))
    }

    // MARK: - Asking from a view body

    /// The file at `url`, its longest side `pixels`: cached, or nil while it
    /// is decoded off the main thread (the asking body is woken).
    func image(file url: URL, pixels: Int) -> NSImage? {
        let key = fileKey(url, pixels: pixels)
        if let hit = cached(key) { return hit }
        request(key, .file(url))
        return nil
    }

    /// A `data:` image. A small one is decoded here, at its drawn size; a
    /// large one off the main thread like a file.
    func image(dataURI: String, pixels: Int) -> NSImage? {
        let key = Key(source: .data(Self.digest(of: dataURI)), pixels: pixels, scale: scaleKey)
        if let hit = cached(key) { return hit }
        guard dataURI.utf8.count <= Self.synchronousDataLimit else {
            request(key, .data(dataURI))
            return nil
        }
        guard failures[key] == nil else { return nil }
        let image = Self.decode(dataURI: dataURI, pixels: pixels, scale: screenScale)
        store(image, for: key)
        return image
    }

    /// A web image: cached, or nil while it loads (the asking body is woken,
    /// and draws the image's fallback meanwhile).
    func image(remote url: URL, pixels: Int) -> NSImage? {
        let key = Key(source: .remote(url), pixels: pixels, scale: scaleKey)
        if let hit = cached(key) { return hit }
        request(key, .remote(url))
        return nil
    }

    // MARK: - Waiting for one

    func loadImage(file url: URL, pixels: Int) async -> NSImage? {
        let key = fileKey(url, pixels: pixels)
        if let hit = cached(key) { return hit }
        request(key, .file(url))
        return await inFlight[key]?.task.value ?? cached(key)
    }

    // MARK: - Keeping

    /// Everything goes: an extension was installed, updated or removed, and
    /// its files may hold new pictures at the same paths. A decode still
    /// running lands nowhere, so the bodies waiting on one are woken to ask
    /// again.
    func removeAll() {
        cache.removeAllObjects()
        dataCache.removeAllObjects()
        inFlight.removeAll()
        failures.removeAll()
        scheduleWake()
    }

    /// Wakes the bodies that asked, for a caller that settled something
    /// they were waiting on without an image landing.
    func wake() {
        scheduleWake()
    }

    private var scaleKey: Int { Int((screenScale * 100).rounded()) }

    private func fileKey(_ url: URL, pixels: Int) -> Key {
        Key(source: .file(url.standardizedFileURL), pixels: pixels, scale: scaleKey)
    }

    private func storage(for key: Key) -> NSCache<KeyBox, NSImage> {
        if case .data = key.source { return dataCache }
        return cache
    }

    private func cached(_ key: Key) -> NSImage? {
        storage(for: key).object(forKey: KeyBox(key))
    }

    /// Starts `work` off the main thread once per key. The asking body
    /// reads `signal` first, so it is woken when the picture lands.
    private func request(_ key: Key, _ work: Work) {
        _ = signal.revision
        guard inFlight[key] == nil else { return }
        if let failedAt = failures[key] {
            guard Date().timeIntervalSince(failedAt) >= Self.retryInterval else { return }
            failures.removeValue(forKey: key)
        }
        let id = UUID()
        let pixels = key.pixels
        let scale = screenScale
        let task = Task { [weak self] () -> NSImage? in
            let image = await Task.detached(priority: .userInitiated) {
                await ThunderstormExtensionImageCache.perform(work, pixels: pixels, scale: scale)
            }.value
            guard let self, self.inFlight[key]?.id == id else { return image }
            self.inFlight.removeValue(forKey: key)
            self.store(image, for: key)
            self.scheduleWake()
            return image
        }
        inFlight[key] = Pending(id: id, task: task)
    }

    private func store(_ image: NSImage?, for key: Key) {
        guard let image else {
            if failures.count > 512 { failures.removeAll() }
            failures[key] = Date()
            return
        }
        let cost = Self.cost(of: image)
        let target = storage(for: key)
        guard cost <= target.totalCostLimit else { return }
        target.setObject(image, forKey: KeyBox(key), cost: cost)
    }

    private func scheduleWake() {
        guard !isWakeScheduled else { return }
        isWakeScheduled = true
        DispatchQueue.main.async {
            withMainThreadIsolation {
                let cache = ThunderstormExtensionImageCache.shared
                cache.isWakeScheduled = false
                cache.signal.revision &+= 1
                NotificationCenter.default.post(name: ThunderstormExtensionImageCache.didLoadImages, object: nil)
            }
        }
    }

    // MARK: - Decoding, off the main thread

    nonisolated private static func perform(_ work: Work, pixels: Int, scale: CGFloat) async -> NSImage? {
        switch work {
        case .file(let url): return decode(fileAt: url, pixels: pixels, scale: scale)
        case .data(let dataURI): return decode(dataURI: dataURI, pixels: pixels, scale: scale)
        case .remote(let url): return await fetch(url, pixels: pixels, scale: scale)
        }
    }

    nonisolated private static func cost(of image: NSImage) -> Int {
        guard let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return max(Int(image.size.width * image.size.height * 4), 1)
        }
        return max(bitmap.bytesPerRow * bitmap.height, 1)
    }

    nonisolated private static func decode(fileAt url: URL, pixels: Int, scale: CGFloat) -> NSImage? {
        autoreleasepool {
            if let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
               let image = thumbnail(of: source, pixels: pixels) {
                return wrap(image, scale: scale)
            }
            // A format Image I/O does not read (SVG): drawn at its size.
            guard let vector = NSImage(contentsOf: url) else { return nil }
            return rasterize(vector, pixels: pixels, scale: scale)
        }
    }

    nonisolated private static func decode(dataURI: String, pixels: Int, scale: CGFloat) -> NSImage? {
        guard let data = payload(ofDataURI: dataURI) else { return nil }
        return decode(data: data, pixels: pixels, scale: scale)
    }

    nonisolated static func decode(data: Data, pixels: Int, scale: CGFloat) -> NSImage? {
        autoreleasepool {
            if let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
               let image = thumbnail(of: source, pixels: pixels) {
                return wrap(image, scale: scale)
            }
            guard let vector = NSImage(data: data) else { return nil }
            return rasterize(vector, pixels: pixels, scale: scale)
        }
    }

    /// A `data:` URI's bytes (base64 or percent-encoded).
    nonisolated private static func payload(ofDataURI dataURI: String) -> Data? {
        guard let comma = dataURI.firstIndex(of: ",") else { return nil }
        let header = dataURI[..<comma]
        let payload = String(dataURI[dataURI.index(after: comma)...])
        return header.hasSuffix(";base64")
            ? Data(base64Encoded: payload.removingPercentEncoding ?? payload, options: .ignoreUnknownCharacters)
            : (payload.removingPercentEncoding ?? payload).data(using: .utf8)
    }

    /// A web image, decoded at `pixels` by the extension icon cache. A
    /// favicon asks the site for the icon its pages declare first.
    nonisolated private static func fetch(_ url: URL, pixels: Int, scale: CGFloat) async -> NSImage? {
        var plain = url
        if url.fragment == faviconMarker,
           var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.fragment = nil
            plain = components.url ?? url
            components.path = ""
            components.query = nil
            if let site = components.url?.absoluteString,
               let icon = await LinkPreviewService.shared.fetchMetadata(for: site)?.icon,
               let image = decode(data: icon, pixels: pixels, scale: scale) {
                return image
            }
        }
        guard let loaded = await ExtensionIconCache.shared.loadImage(for: plain, decodeSize: .maxPixels(pixels)),
              let bitmap = loaded.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        // The icon cache sizes its images in pixels; these are in points.
        return wrap(bitmap, scale: scale)
    }

    nonisolated private static func thumbnail(of source: CGImageSource, pixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(pixels, 1),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    nonisolated private static func wrap(_ image: CGImage, scale: CGFloat) -> NSImage {
        let scale = max(scale, 1)
        return NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
    }

    /// A vector image drawn once into a bitmap `pixels` on its longest side.
    nonisolated private static func rasterize(_ image: NSImage, pixels: Int, scale: CGFloat) -> NSImage? {
        let size = image.size
        guard size.width > 0, size.height > 0, pixels > 0 else { return nil }
        let ratio = CGFloat(pixels) / max(size.width, size.height)
        let width = max(1, Int((size.width * ratio).rounded()))
        let height = max(1, Int((size.height * ratio).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let rendered = context.makeImage() else { return nil }
        return wrap(rendered, scale: scale)
    }

    /// SHA-256 of the text's UTF-8, read where it lies: no `Data` copy of a
    /// long `data:` URI per lookup.
    nonisolated private static func digest(of text: String) -> SHA256.Digest {
        var hasher = SHA256()
        let hashedInPlace: Void? = text.utf8.withContiguousStorageIfAvailable { bytes in
            hasher.update(bufferPointer: UnsafeRawBufferPointer(bytes))
        }
        if hashedInPlace == nil {
            var native = text
            native.withUTF8 { hasher.update(bufferPointer: UnsafeRawBufferPointer($0)) }
        }
        return hasher.finalize()
    }
}

// MARK: - Views

/// An extension's image, drawn from the cache above: what is cached draws
/// at once, the rest (and a web image's fallback while it loads) a frame or
/// two later, never decoded in the body.
struct ThunderstormExtensionImageView: View {
    let image: ThunderstormExtensionImage
    /// A fixed square size, or nil to fit the frame.
    let size: CGFloat?
    /// The longest side the image can be shown at, in points, when `size` is
    /// nil and the frame is smaller than the launcher (a grid cell).
    var maxSide: CGFloat? = nil

    var body: some View {
        switch image {
        case .symbol(let name, let tint):
            Image(systemName: name)
                .resizable()
                .scaledToFit()
                .foregroundStyle(tint ?? ThunderstormStyle.Ink.secondary)
                .padding((size ?? 24) * 0.12)
        case .file(let url, let tint, let circle):
            let cache = ThunderstormExtensionImageCache.shared
            if let nsImage = cache.image(file: url, pixels: cache.pixels(forPoints: size ?? maxSide)) {
                bitmap(nsImage, tint: tint, circle: circle)
            } else {
                Color.clear
            }
        case .remote(let url, let circle, let fallback):
            if let nsImage = remoteImage(url) {
                bitmap(nsImage, tint: nil, circle: circle)
            } else if let fallback {
                ThunderstormExtensionImageView(image: fallback, size: size, maxSide: maxSide)
            } else {
                Color.clear
            }
        case .fileIcon(let url):
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .scaledToFit()
        case .text(let text):
            Text(verbatim: text)
                .font(.system(size: (size ?? 24) * 0.75))
                .minimumScaleFactor(0.5)
        case .color(let color):
            Circle().fill(color)
        case .none:
            Color.clear
        }
    }

    private func remoteImage(_ url: URL) -> NSImage? {
        let cache = ThunderstormExtensionImageCache.shared
        let pixels = cache.pixels(forPoints: size ?? maxSide)
        // A `data:` image is decoded, not fetched: a command that animates
        // one (a speed test's meter) sends a new one every render.
        if url.scheme == "data" {
            return cache.image(dataURI: url.absoluteString, pixels: pixels)
        }
        return cache.image(remote: url, pixels: pixels)
    }

    @ViewBuilder
    private func bitmap(_ nsImage: NSImage, tint: Color?, circle: Bool) -> some View {
        let base = Image(nsImage: nsImage).resizable().interpolation(.high)
        Group {
            if let tint {
                base.renderingMode(.template).foregroundStyle(tint)
            } else {
                base
            }
        }
        .scaledToFit()
        .clipShape(circle ? AnyShape(Circle()) : AnyShape(Rectangle()))
    }
}

/// A store listing's icon, from the web through the same cache: a puzzle
/// piece until it lands, or when the listing has none.
struct ThunderstormStoreListingIcon: View {
    let url: URL?
    let side: CGFloat

    var body: some View {
        let cache = ThunderstormExtensionImageCache.shared
        if let url, let image = cache.image(remote: url, pixels: cache.pixels(forPoints: side)) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: side, height: side)
        } else {
            Image(systemName: "puzzlepiece.extension")
                .foregroundStyle(.secondary)
                .frame(width: side, height: side)
        }
    }
}
