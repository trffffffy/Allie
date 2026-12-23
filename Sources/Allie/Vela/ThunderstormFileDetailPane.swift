import DroppyKit
//
//  ThunderstormFileDetailPane.swift
//  Droppy
//
//  The right half of Search Files: a large preview of the highlighted file
//  (a picture, a PDF to scroll, code and text in a monospaced face, a video
//  or a song behind a play button that never plays on its own, or what
//  Quick Look draws for anything else), then its name, tags, where it is,
//  its kind, size and dates. ⌘Y opens the full Quick Look. It sits on the
//  launcher's glass as plain content, like the Clipboard screen's preview.
//
//  Every preview is read off the main thread and kept in a small cache,
//  and the rows on either side of the highlight are read ahead, so holding
//  ↓ moves through the list without waiting on a file. While a key is held
//  the pane waits for the row it settles on before reading a large one.
//

import AppKit
import AVKit
import Combine
import CoreServices
@preconcurrency import PDFKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

// MARK: - What the pane shows

/// What the pane says about one file, read off the main thread.
struct ThunderstormFileDetails: Sendable {
    enum PreviewKind: Sendable {
        case image, pdf, text, video, audio, other
    }

    let path: String
    let kind: String?
    let size: Int64?
    let created: Date?
    let modified: Date?
    let lastOpened: Date?
    let pixelSize: (width: Int, height: Int)?
    let duration: Double?
    let pageCount: Int?
    let previewKind: PreviewKind
}

/// The preview itself, made on the main actor from what was read.
enum ThunderstormFilePreview {
    case image(NSImage)
    case pdf(PDFDocument)
    case text(String)
    case video(poster: NSImage?)
    case audio(artwork: NSImage?)
    /// Quick Look's picture of any other file, or its icon.
    case picture(NSImage)
    /// Nothing to draw: the file's icon stands in.
    case nothing
}

/// Carries what a background read made across to the main actor; each is
/// built there once and never touched again off it.
private struct ThunderstormPreviewParts: @unchecked Sendable {
    var image: NSImage?
    var document: PDFDocument?
    var text: String?
}

// MARK: - The loader

@MainActor
final class ThunderstormFilePreviewLoader: ObservableObject {
    @Published private(set) var details: ThunderstormFileDetails?
    @Published private(set) var preview: ThunderstormFilePreview?
    /// The file `preview` belongs to.
    @Published private(set) var previewPath: String?

    private final class DetailsBox: NSObject {
        let details: ThunderstormFileDetails
        init(_ details: ThunderstormFileDetails) { self.details = details }
    }

    private final class PreviewBox: NSObject {
        let preview: ThunderstormFilePreview
        init(_ preview: ThunderstormFilePreview) { self.preview = preview }
    }

    private let detailsCache = NSCache<NSString, DetailsBox>()
    private let previewCache = NSCache<NSString, PreviewBox>()
    private var currentPath: String?
    private var loadTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var lastChange = Date.distantPast

    /// The preview's size in points.
    nonisolated static let previewSize = CGSize(width: 420, height: 280)

    init() {
        detailsCache.countLimit = 300
        // Pictures and documents: enough for a few rows either way.
        previewCache.countLimit = 24
    }

    /// The highlight moved to `hit`. `neighbors` are read ahead once it is
    /// shown.
    func show(_ hit: ThunderstormFileHit?, neighbors: [ThunderstormFileHit]) {
        guard hit?.path != currentPath else { return }
        loadTask?.cancel()
        prefetchTask?.cancel()
        currentPath = hit?.path
        guard let hit else {
            details = nil
            preview = nil
            previewPath = nil
            return
        }
        let key = Self.key(for: hit)
        details = detailsCache.object(forKey: key)?.details
        if let cached = previewCache.object(forKey: key)?.preview {
            preview = cached
            previewPath = hit.path
        }
        let now = Date()
        let isHeld = now.timeIntervalSince(lastChange) < 0.12
        lastChange = now
        if details != nil, previewPath == hit.path {
            prefetch(neighbors)
            return
        }

        loadTask = Task { [weak self] in
            guard let self else { return }
            var loaded = self.detailsCache.object(forKey: key)?.details
            if loaded == nil {
                let read = await Self.readDetails(path: hit.path, isFolder: hit.isFolder)
                guard !Task.isCancelled, self.currentPath == hit.path else { return }
                self.detailsCache.setObject(DetailsBox(read), forKey: key)
                self.details = read
                loaded = read
            }
            guard let loaded, self.previewPath != hit.path else {
                self.prefetch(neighbors)
                return
            }
            // A held arrow: wait for the row it stops on.
            if isHeld {
                try? await Task.sleep(nanoseconds: 90_000_000)
                guard !Task.isCancelled, self.currentPath == hit.path else { return }
            }
            let made = await Self.makePreview(path: hit.path, kind: loaded.previewKind, isFolder: hit.isFolder)
            guard !Task.isCancelled, self.currentPath == hit.path else { return }
            self.previewCache.setObject(PreviewBox(made), forKey: key)
            self.preview = made
            self.previewPath = hit.path
            self.prefetch(neighbors)
        }
    }

    /// Reads the rows beside the highlight, lightest first, so stepping
    /// onto them shows at once. Documents and media wait to be reached.
    private func prefetch(_ neighbors: [ThunderstormFileHit]) {
        prefetchTask?.cancel()
        let pending = neighbors.filter { previewCache.object(forKey: Self.key(for: $0)) == nil }
        guard !pending.isEmpty else { return }
        prefetchTask = Task(priority: .utility) { [weak self] in
            for hit in pending {
                guard !Task.isCancelled, let self else { return }
                let key = Self.key(for: hit)
                var details = self.detailsCache.object(forKey: key)?.details
                if details == nil {
                    let read = await Self.readDetails(path: hit.path, isFolder: hit.isFolder)
                    guard !Task.isCancelled else { return }
                    self.detailsCache.setObject(DetailsBox(read), forKey: key)
                    details = read
                }
                guard let kind = details?.previewKind, kind == .image || kind == .text || kind == .other else { continue }
                let made = await Self.makePreview(path: hit.path, kind: kind, isFolder: hit.isFolder)
                guard !Task.isCancelled else { return }
                self.previewCache.setObject(PreviewBox(made), forKey: key)
            }
        }
    }

    func cancel() {
        loadTask?.cancel()
        prefetchTask?.cancel()
    }

    private static func key(for hit: ThunderstormFileHit) -> NSString {
        "\(hit.path)|\(hit.modified?.timeIntervalSinceReferenceDate ?? 0)" as NSString
    }

    // MARK: Reading

    @concurrent
    nonisolated private static func readDetails(path: String, isFolder: Bool) async -> ThunderstormFileDetails {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [
            .localizedTypeDescriptionKey, .totalFileSizeKey, .fileSizeKey, .creationDateKey,
            .contentModificationDateKey, .contentTypeKey, .isDirectoryKey, .isPackageKey,
        ]
        let values = try? url.resourceValues(forKeys: keys)
        let isDirectory = values?.isDirectory == true && values?.isPackage != true
        var lastOpened: Date?
        var duration: Double?
        var pixelSize: (width: Int, height: Int)?
        var pageCount: Int?
        if let item = MDItemCreate(kCFAllocatorDefault, path as CFString) {
            lastOpened = MDItemCopyAttribute(item, "kMDItemLastUsedDate" as CFString) as? Date
            duration = (MDItemCopyAttribute(item, "kMDItemDurationSeconds" as CFString) as? NSNumber)?.doubleValue
            if let width = (MDItemCopyAttribute(item, "kMDItemPixelWidth" as CFString) as? NSNumber)?.intValue,
               let height = (MDItemCopyAttribute(item, "kMDItemPixelHeight" as CFString) as? NSNumber)?.intValue,
               width > 0, height > 0 {
                pixelSize = (width, height)
            }
            pageCount = (MDItemCopyAttribute(item, "kMDItemNumberOfPages" as CFString) as? NSNumber)?.intValue
        }
        let size: Int64? = (isFolder || isDirectory)
            ? nil
            : (values?.totalFileSize ?? values?.fileSize).map { Int64($0) }
        return ThunderstormFileDetails(
            path: path,
            kind: values?.localizedTypeDescription,
            size: size,
            created: values?.creationDate,
            modified: values?.contentModificationDate,
            lastOpened: lastOpened,
            pixelSize: pixelSize,
            duration: duration.flatMap { $0 > 0 ? $0 : nil },
            pageCount: pageCount.flatMap { $0 > 0 ? $0 : nil },
            previewKind: (isFolder || isDirectory) ? .other : previewKind(for: values?.contentType)
        )
    }

    nonisolated private static func previewKind(for type: UTType?) -> ThunderstormFileDetails.PreviewKind {
        guard let type else { return .other }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .plainText) || type.conforms(to: .sourceCode) || type.conforms(to: .json)
            || type.conforms(to: .xml) || type.conforms(to: .yaml) || type.conforms(to: .html)
            || type.conforms(to: .script) {
            return .text
        }
        return .other
    }

    private static func makePreview(path: String, kind: ThunderstormFileDetails.PreviewKind, isFolder: Bool) async -> ThunderstormFilePreview {
        let parts = await readPreview(path: path, kind: kind)
        switch kind {
        case .pdf:
            if let document = parts.document { return .pdf(document) }
            if let image = parts.image { return .picture(image) }
            return .nothing
        case .text:
            if let text = parts.text { return .text(text) }
            if let image = parts.image { return .picture(image) }
            return .nothing
        case .image:
            if let image = parts.image { return .image(image) }
            return .nothing
        case .video:
            return .video(poster: parts.image)
        case .audio:
            return .audio(artwork: parts.image)
        case .other:
            if let image = parts.image { return .picture(image) }
            return .nothing
        }
    }

    @concurrent
    nonisolated private static func readPreview(path: String, kind: ThunderstormFileDetails.PreviewKind) async -> ThunderstormPreviewParts {
        let url = URL(fileURLWithPath: path)
        var parts = ThunderstormPreviewParts()
        switch kind {
        case .pdf:
            parts.document = PDFDocument(url: url)
            if parts.document == nil { parts.image = await thumbnail(of: url, types: .all) }
        case .text:
            parts.text = textPrefix(of: url)
            if parts.text == nil { parts.image = await thumbnail(of: url, types: .all) }
        case .image, .video:
            parts.image = await thumbnail(of: url, types: .thumbnail)
        case .audio:
            parts.image = await thumbnail(of: url, types: .thumbnail)
        case .other:
            parts.image = await thumbnail(of: url, types: .all)
        }
        return parts
    }

    nonisolated private static func thumbnail(of url: URL, types: QLThumbnailGenerator.Request.RepresentationTypes) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: previewSize,
            scale: 2,
            representationTypes: types
        )
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else {
            return nil
        }
        return representation.nsImage
    }

    /// The first 24 KB as text, at most 400 lines; nil for a file that is
    /// not text after all.
    nonisolated private static func textPrefix(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 24 * 1024) else { return nil }
        guard !data.isEmpty else { return "" }
        if data.prefix(1024).contains(0) { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.count > 400 ? lines.prefix(400).joined(separator: "\n") : text
    }
}

// MARK: - The pane

struct ThunderstormFileDetailPane: View {
    let hit: ThunderstormFileHit
    @ObservedObject var loader: ThunderstormFilePreviewLoader

    private typealias Style = ThunderstormStyle

    var body: some View {
        let details = loader.details?.path == hit.path ? loader.details : nil
        let preview = loader.previewPath == hit.path ? loader.preview : nil
        // Laid out like the Clipboard screen's preview: plain content on the
        // launcher's own glass, a hairline above the details. Never a glass
        // card of its own (never glass on glass).
        VStack(alignment: .leading, spacing: Style.Gap.loose) {
            ThunderstormFilePreviewArea(hit: hit, preview: preview)
                .frame(maxWidth: .infinity, minHeight: Style.scaled(110), maxHeight: .infinity)
                .id(hit.path)

            VStack(alignment: .leading, spacing: Style.Gap.tight) {
                Text(verbatim: hit.name)
                    .font(.system(size: Style.scaled(14), weight: .semibold))
                    .foregroundStyle(Style.Ink.primary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                if !hit.tags.isEmpty {
                    HStack(spacing: Style.Gap.snug) {
                        ThunderstormFileTagDots(tags: hit.tags)
                        Text(verbatim: hit.tags.map(\.name).joined(separator: ", "))
                            .font(Style.Fonts.listAccessory)
                            .foregroundStyle(Style.Ink.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Rectangle()
                .fill(Style.Ink.divider)
                .frame(height: Style.Metric.hairline)

            VStack(alignment: .leading, spacing: Style.Gap.hair) {
                field(String(localized: "Location"), hit.location)
                if let kind = details?.kind {
                    field(String(localized: "Kind"), kind)
                }
                if let size = details?.size {
                    field(String(localized: "Size"), ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                }
                if let pixelSize = details?.pixelSize {
                    field(String(localized: "Dimensions"), "\(pixelSize.width) × \(pixelSize.height)")
                }
                if let duration = details?.duration {
                    field(String(localized: "Duration"), Self.durationText(duration))
                }
                if let pages = details?.pageCount, details?.previewKind == .pdf {
                    field(String(localized: "Pages"), pages.formatted())
                }
                if let created = details?.created {
                    field(String(localized: "Created"), created.formatted(date: .abbreviated, time: .shortened))
                }
                if let modified = details?.modified ?? hit.modified {
                    field(String(localized: "Modified"), modified.formatted(date: .abbreviated, time: .shortened))
                }
                if let opened = details?.lastOpened ?? hit.lastUsed {
                    field(String(localized: "Last opened"), opened.formatted(date: .abbreviated, time: .shortened))
                }
            }
        }
        .padding(Style.Gap.loose)
        .padding(.bottom, Style.Metric.footerHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func field(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Style.Gap.standard) {
            Text(verbatim: title)
                .font(Style.Fonts.listAccessory)
                .foregroundStyle(Style.Ink.tertiary)
                .lineLimit(1)
                .frame(width: Style.scaled(84), alignment: .leading)
            Text(verbatim: value)
                .font(Style.Fonts.listAccessory)
                .foregroundStyle(Style.Ink.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private static func durationText(_ seconds: Double) -> String {
        let duration = Duration.seconds(seconds.rounded())
        return seconds >= 3600
            ? duration.formatted(.time(pattern: .hourMinuteSecond))
            : duration.formatted(.time(pattern: .minuteSecond))
    }
}

/// The preview at the top of the pane.
private struct ThunderstormFilePreviewArea: View {
    let hit: ThunderstormFileHit
    let preview: ThunderstormFilePreview?

    @State private var player: AVPlayer?
    @State private var icon: NSImage?

    private typealias Style = ThunderstormStyle

    var body: some View {
        Group {
            switch preview {
            case .image(let image)?, .picture(let image)?:
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .pdf(let document)?:
                ThunderstormPDFPreview(document: document)
                    .clipShape(RoundedRectangle(cornerRadius: Style.Corner.thumbnail, style: .continuous))
            case .text(let text)?:
                ScrollView([.vertical, .horizontal]) {
                    Text(verbatim: text.isEmpty ? " " : text)
                        .font(.system(size: Style.scaled(11), design: .monospaced))
                        .foregroundStyle(Style.Ink.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(Style.Gap.standard)
                }
                .background(
                    RoundedRectangle(cornerRadius: Style.Corner.thumbnail, style: .continuous)
                        .fill(Style.Ink.iconBackdrop)
                )
            case .video(let poster)?:
                media(poster: poster, symbolName: "film", isVideo: true)
            case .audio(let artwork)?:
                media(poster: artwork, symbolName: "music.note", isVideo: false)
            case .nothing?, nil:
                iconView
            }
        }
        .task(id: hit.path) {
            guard icon == nil else { return }
            icon = try? await ThunderstormIconProvider.shared.loadIcon(for: hit.searchResult)
        }
    }

    /// The file's own icon while the preview is read, and for files with
    /// nothing better to show.
    private var iconView: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: Style.scaled(96), height: Style.scaled(96))
            } else {
                Image(systemName: hit.isFolder ? "folder" : "doc")
                    .font(.system(size: Style.scaled(48), weight: .light))
                    .foregroundStyle(Style.Ink.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// A poster with a play button; the player starts only when pressed.
    @ViewBuilder
    private func media(poster: NSImage?, symbolName: String, isVideo: Bool) -> some View {
        if let player {
            ThunderstormFilePlayerView(player: player, isVideo: isVideo)
                .clipShape(RoundedRectangle(cornerRadius: Style.Corner.thumbnail, style: .continuous))
        } else {
            ZStack {
                if let poster {
                    Image(nsImage: poster)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: symbolName)
                        .font(.system(size: Style.scaled(44), weight: .light))
                        .foregroundStyle(Style.Ink.tertiary)
                }
                Button {
                    let player = AVPlayer(url: hit.url)
                    self.player = player
                    player.play()
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: Style.scaled(18), weight: .semibold))
                        .foregroundStyle(Style.Ink.primary)
                        .frame(width: Style.scaled(44), height: Style.scaled(44))
                        .thunderstormFrostedGlass(in: Circle())
                }
                .buttonStyle(.plain)
                .help(String(localized: "Play"))
                .accessibilityLabel(Text("Play"))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A PDF to scroll through, fitted to the pane's width.
private struct ThunderstormPDFPreview: NSViewRepresentable {
    let document: PDFDocument

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PDFView, context: Context) -> CGSize? {
        DroppyPlatformViewSizing.fill(proposal)
    }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .clear
        view.document = document
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document {
            view.document = document
        }
    }
}

/// The system player for a video or a song, after Play was pressed. It
/// stops when the row changes.
private struct ThunderstormFilePlayerView: NSViewRepresentable {
    let player: AVPlayer
    let isVideo: Bool

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AVPlayerView, context: Context) -> CGSize? {
        DroppyPlatformViewSizing.fill(proposal)
    }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = isVideo ? .floating : .inline
        view.showsFullScreenToggleButton = false
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player {
            view.player = player
        }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
