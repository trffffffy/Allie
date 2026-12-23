import AppKit
import DroppyKit
import QuickLookThumbnailing
import SwiftUI

// MARK: - Shelf wash sizes and styles

enum ShelfWashSize {
    static let glyph: CGFloat = 14
    static let compact: CGFloat = 24
    static let row: CGFloat = 28
    static let paired: CGFloat = 32
    static let primary: CGFloat = 36

    static func glyph(forDiameter diameter: CGFloat) -> CGFloat {
        max(11, diameter * 0.44)
    }
}

enum ShelfWashTone {
    case plain
    case neutral
    case accent(Color)
    case destructive
}

struct ShelfWashCircleButtonStyle: ButtonStyle {
    var diameter: CGFloat = ShelfWashSize.row
    var tone: ShelfWashTone = .plain
    var usesAdaptiveForegrounds: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: max(11, diameter * 0.44), weight: .semibold))
            .foregroundStyle(foregroundColor)
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(backgroundColor(pressed: configuration.isPressed)))
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(DroppyAnimation.hoverQuick, value: configuration.isPressed)
    }

    private var foregroundColor: Color {
        switch tone {
        case .plain, .neutral:
            return usesAdaptiveForegrounds ? .primary : .white
        case .accent:
            return .white
        case .destructive:
            return .red
        }
    }

    private func backgroundColor(pressed: Bool) -> Color {
        let boost = pressed ? 0.08 : 0.0
        switch tone {
        case .plain, .neutral:
            return (usesAdaptiveForegrounds ? Color.primary : Color.white).opacity(0.12 + boost)
        case .accent(let color):
            return color.opacity(pressed ? 0.85 : 1.0)
        case .destructive:
            return Color.red.opacity(0.16 + boost)
        }
    }
}

struct ShelfWashPillButtonStyle: ButtonStyle {
    var height: CGFloat = ShelfWashSize.row
    var tone: ShelfWashTone = .plain
    var usesAdaptiveForegrounds: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 12)
            .frame(height: height)
            .background(Capsule().fill(backgroundColor(pressed: configuration.isPressed)))
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(DroppyAnimation.hoverQuick, value: configuration.isPressed)
    }

    private var foregroundColor: Color {
        switch tone {
        case .plain, .neutral:
            return usesAdaptiveForegrounds ? .primary : .white
        case .accent:
            return .white
        case .destructive:
            return .red
        }
    }

    private func backgroundColor(pressed: Bool) -> Color {
        let boost = pressed ? 0.08 : 0.0
        switch tone {
        case .plain, .neutral:
            return (usesAdaptiveForegrounds ? Color.primary : Color.white).opacity(0.12 + boost)
        case .accent(let color):
            return color.opacity(pressed ? 0.85 : 1.0)
        case .destructive:
            return Color.red.opacity(0.16 + boost)
        }
    }
}

extension View {
    func shelfWashCircle(
        diameter: CGFloat = ShelfWashSize.row,
        usesAdaptiveForegrounds: Bool = false
    ) -> some View {
        self
            .font(.system(size: max(11, diameter * 0.44), weight: .semibold))
            .foregroundStyle(usesAdaptiveForegrounds ? Color.primary : Color.white)
            .frame(width: diameter, height: diameter)
            .background(
                Circle().fill((usesAdaptiveForegrounds ? Color.primary : Color.white).opacity(0.12))
            )
    }

    func notchButtonTransition() -> some View {
        self.transition(.scale(scale: 0.88).combined(with: .opacity))
    }

    func notchElementTransition() -> some View {
        self.transition(.scale(scale: 0.94).combined(with: .opacity))
    }
}

// MARK: - Animation tokens

enum DroppyAnimation {
    static let hoverQuick: Animation = .easeOut(duration: 0.14)
    static let segmentedSelection: Animation = .spring(response: 0.28, dampingFraction: 0.82)
    static let blurReplace: Animation = .easeInOut(duration: 0.2)

    static func notchSurfaceSwapTransition(for _: Any? = nil) -> AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.97)),
            removal: .opacity.combined(with: .scale(scale: 0.97))
        )
    }

    static func shelfSurfaceContainer(for _: Any? = nil) -> Animation {
        .spring(response: 0.34, dampingFraction: 0.84)
    }
}

// MARK: - FileManager helpers

extension FileManager {
    func uniqueDestinationURL(for proposed: URL) -> URL {
        guard fileExists(atPath: proposed.path) else { return proposed }
        let directory = proposed.deletingLastPathComponent()
        let ext = proposed.pathExtension
        let stem = proposed.deletingPathExtension().lastPathComponent
        var index = 2
        while true {
            let name = ext.isEmpty ? "\(stem) \(index)" : "\(stem) \(index).\(ext)"
            let candidate = directory.appendingPathComponent(name)
            if !fileExists(atPath: candidate.path) {
                return candidate
            }
            index += 1
        }
    }

    @discardableResult
    func copyItemToUniqueDestination(at source: URL, to proposed: URL) throws -> URL {
        let target = uniqueDestinationURL(for: proposed)
        try copyItem(at: source, to: target)
        return target
    }
}

// MARK: - File sizing

struct FileByteSize: Equatable, Sendable {
    let bytes: Int64
}

enum FileSizing {
    static func allocatedSize(of url: URL) -> FileByteSize {
        let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey])
        let size = values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? values?.fileSize ?? 0
        return FileByteSize(bytes: Int64(max(0, size)))
    }
}

// MARK: - Screen & Notification helpers

extension NSScreen {
    var windowSnapVisibleFrame: NSRect {
        visibleFrame
    }
}

extension NSNotification.Name {
    static let windowSnapShortcutChanged = NSNotification.Name("allie.windowSnapShortcutChanged")
}

extension NSAttributedString.Key {
    static let droppyDrawnMarker = NSAttributedString.Key("allie.droppyDrawnMarker")
    static let droppyRenderedTableRow = NSAttributedString.Key("allie.droppyRenderedTableRow")
}

// MARK: - Diagnostic file log

final class DiagnosticFileLog: @unchecked Sendable {
    private let queue: DispatchQueue
    private let fileURL: URL

    init(fileName: String, label: String) {
        self.queue = DispatchQueue(label: label, qos: .utility)
        let logsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Allie", isDirectory: true)
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        self.fileURL = logsDir.appendingPathComponent(fileName)
    }

    func append(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        queue.async { [fileURL] in
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }
}

// MARK: - Thumbnail cache

final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let imageCache = NSCache<NSString, NSImage>()
    private let iconCache = NSCache<NSString, NSImage>()

    private init() {
        imageCache.countLimit = 120
        imageCache.totalCostLimit = 64 * 1024 * 1024
        iconCache.countLimit = 256
    }

    @MainActor
    func cachedThumbnail(for item: ClipboardItem) -> NSImage? {
        if let cached = imageCache.object(forKey: item.id.uuidString as NSString) {
            return cached
        }
        if let url = item.getImageFileURL(), let image = NSImage(contentsOf: url) {
            imageCache.setObject(image, forKey: item.id.uuidString as NSString)
            return image
        }
        return nil
    }

    func cardThumbnailAsync(for item: ClipboardItem) async -> NSImage? {
        if let cached = imageCache.object(forKey: item.id.uuidString as NSString) {
            return cached
        }
        guard let data = item.imageData, let image = NSImage(data: data) else { return nil }
        imageCache.setObject(image, forKey: item.id.uuidString as NSString)
        return image
    }

    func loadFileThumbnailAsync(path: String, size: CGSize) async -> NSImage? {
        let key = "\(path)#\(Int(size.width))x\(Int(size.height))" as NSString
        if let cached = imageCache.object(forKey: key) { return cached }
        let url = URL(fileURLWithPath: path)
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: await MainActor.run { NSScreen.main?.backingScaleFactor ?? 2.0 },
            representationTypes: .thumbnail
        )
        if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
            imageCache.setObject(rep.nsImage, forKey: key)
            return rep.nsImage
        }
        if let image = NSImage(contentsOf: url) {
            imageCache.setObject(image, forKey: key)
            return image
        }
        return nil
    }

    func resolveRawNativeIconAsync(forPath path: String) async throws -> NSImage {
        let key = path as NSString
        if let cached = iconCache.object(forKey: key) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: path)
        iconCache.setObject(icon, forKey: key)
        return icon
    }

    func cachedIconIfAvailable(forPath path: String) -> NSImage? {
        iconCache.object(forKey: path as NSString)
    }

    func thumbnailAsync(forPath path: String, size: CGSize) async -> NSImage? {
        await loadFileThumbnailAsync(path: path, size: size)
    }

    func thumbnailAsync(for item: ClipboardItem) async -> NSImage? {
        await cardThumbnailAsync(for: item)
    }

    func loadNativeIconAsync(forPath path: String) async -> NSImage {
        (try? await resolveRawNativeIconAsync(forPath: path)) ?? NSWorkspace.shared.icon(forFile: path)
    }
}

// MARK: - CachedAsyncImage

private let cachedAsyncImageCache: NSCache<NSURL, NSImage> = {
    let c = NSCache<NSURL, NSImage>()
    c.countLimit = 80
    c.totalCostLimit = 32 * 1024 * 1024
    return c
}()

struct CachedAsyncImage<Content: View, Placeholder: View>: View {
    enum DrawnSize: Equatable {
        case auto
        case height(CGFloat)
        case size(CGSize)
    }

    let url: URL?
    var drawnSize: DrawnSize = .auto
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loadedImage: NSImage?

    var body: some View {
        Group {
            if let loadedImage {
                content(Image(nsImage: loadedImage))
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else {
                loadedImage = nil
                return
            }
            if let cached = cachedAsyncImageCache.object(forKey: url as NSURL) {
                loadedImage = cached
                return
            }
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: data) else {
                return
            }
            cachedAsyncImageCache.setObject(image, forKey: url as NSURL)
            if !Task.isCancelled {
                loadedImage = image
            }
        }
    }
}
