import DroppyKit
//
//  ThunderstormClipboardPreview.swift
//  Droppy
//
//  The right-hand pane of the Clipboard screen: the highlighted entry in
//  full, then what is known about it. Text reads in full (scrolling), a
//  picture fills the pane, a file shows its preview or icon with its path, a
//  colour its swatch in every notation, a link its page title, and a video
//  or a recording its player, which waits for the play button rather than
//  playing on its own. An entry from a password manager shows nothing of
//  what it holds.
//

import AppKit
import AVKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct ThunderstormClipboardPreview: View {
    let item: ClipboardItem
    let title: String
    /// What the entry is, as the listing worked it out
    /// (`ThunderstormClipboardMatch.kind`): the pane never reads a long clip
    /// to find out again.
    let kind: ThunderstormClipboardKind?
    /// Text read out of a copied PDF or image file
    /// (`ThunderstormClipboardTextIndex`), when that is on.
    var recognizedText: String?

    private typealias Style = ThunderstormStyle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Style.Gap.loose) {
                header
                content
                if let recognized = shownRecognizedText {
                    recognizedSection(recognized)
                }
                Rectangle()
                    .fill(Style.Ink.divider)
                    .frame(height: Style.Metric.hairline)
                ThunderstormClipboardFields(item: item, kind: kind)
            }
            .padding(Style.Gap.loose)
            .padding(.bottom, Style.Metric.footerHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Style.Gap.standard) {
            Image(systemName: kind?.symbolName ?? "shippingbox")
                .font(.system(size: Style.scaled(13), weight: .medium))
                .foregroundStyle(Style.Ink.secondary)
            Text(verbatim: title)
                .font(.system(size: Style.scaled(15), weight: .semibold))
                .foregroundStyle(Style.Ink.primary)
                .lineLimit(2)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private var content: some View {
        if item.isConcealed {
            ThunderstormClipboardConcealedPreview()
        } else if kind == .color, let color = ThunderstormClipboardService.colorValue(of: item) {
            ThunderstormClipboardColorPreview(color: color)
        } else {
            switch item.type {
            case .image:
                ThunderstormClipboardImagePreview(item: item)
            case .file:
                ThunderstormClipboardFilePreview(path: item.content ?? "")
            case .url:
                if kind == .email {
                    ThunderstormClipboardTextPreview(text: item.content ?? "", isMonospaced: false)
                } else {
                    ThunderstormClipboardLinkPreview(link: item.content ?? "")
                }
            case .text:
                if kind == .link, let link = item.content {
                    ThunderstormClipboardLinkPreview(link: link.trimmingCharacters(in: .whitespacesAndNewlines))
                } else {
                    ThunderstormClipboardTextPreview(text: item.content ?? "", isMonospaced: Self.looksLikeCode(item))
                }
            case .object, .color:
                ThunderstormClipboardObjectPreview(item: item)
            }
        }
    }

    /// The words recognized in a picture or a file, under the preview.
    private var shownRecognizedText: String? {
        guard !item.isConcealed else { return nil }
        let text = (recognizedText ?? (item.type == .image ? item.ocrText : nil))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    private func recognizedSection(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: Style.Gap.tight) {
            Text("Recognized text")
                .font(Style.Fonts.sectionTitle)
                .foregroundStyle(Style.Ink.tertiary)
            Text(verbatim: String(text.prefix(1_200)))
                .font(Style.Fonts.listAccessory)
                .foregroundStyle(Style.Ink.secondary)
                .lineLimit(8)
                .textSelection(.enabled)
        }
    }

    /// Copied from a code editor or a terminal, or shaped like code.
    private static func looksLikeCode(_ item: ClipboardItem) -> Bool {
        let source = item.sourceApp?.lowercased() ?? ""
        let editors = ["xcode", "terminal", "iterm", "visual studio code", "code", "cursor", "zed", "nova", "sublime", "bbedit", "ghostty", "warp"]
        if editors.contains(where: { source == $0 || source.hasPrefix($0 + " ") }) { return true }
        guard let content = item.content?.prefix(2_000) else { return false }
        let lines = content.split(whereSeparator: \.isNewline)
        guard lines.count >= 3 else { return false }
        let indented = lines.filter { $0.hasPrefix("    ") || $0.hasPrefix("\t") }.count
        let braces = content.filter { "{};".contains($0) }.count
        return indented * 3 >= lines.count || braces >= lines.count
    }
}

// MARK: - Kinds

private struct ThunderstormClipboardTextPreview: View {
    let text: String
    let isMonospaced: Bool

    /// What the pane shows of a long text: enough to read, never a whole
    /// book laid out at once.
    private static let shownLength = 8_000

    var body: some View {
        VStack(alignment: .leading, spacing: ThunderstormStyle.Gap.tight) {
            Text(verbatim: String(text.prefix(Self.shownLength)))
                .font(isMonospaced
                    ? .system(size: ThunderstormStyle.scaled(12), design: .monospaced)
                    : .system(size: ThunderstormStyle.scaled(13)))
                .foregroundStyle(ThunderstormStyle.Ink.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            // Only whether there is more than is shown: a cheap code-unit
            // bound first, then at most `shownLength` characters walked.
            if ThunderstormClipboardKind.codeUnitCount(text) > Self.shownLength,
               let shownEnd = text.index(text.startIndex, offsetBy: Self.shownLength, limitedBy: text.endIndex),
               shownEnd < text.endIndex {
                Text("The rest is pasted with it.")
                    .font(ThunderstormStyle.Fonts.listAccessory)
                    .foregroundStyle(ThunderstormStyle.Ink.tertiary)
            }
        }
    }
}

private struct ThunderstormClipboardConcealedPreview: View {
    var body: some View {
        HStack(spacing: ThunderstormStyle.Gap.standard) {
            Image(systemName: "lock.fill")
                .foregroundStyle(ThunderstormStyle.Ink.secondary)
            Text("Copied from a password manager. Its content stays hidden here, and pastes as usual.")
                .font(ThunderstormStyle.Fonts.listAccessory)
                .foregroundStyle(ThunderstormStyle.Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ThunderstormClipboardColorPreview: View {
    let color: ThunderstormColorValue

    private struct Notation {
        let label: String
        let value: String
    }

    private var notations: [Notation] {
        [
            Notation(label: "HEX", value: color.hex),
            Notation(label: "RGB", value: color.rgb),
            Notation(label: "HSL", value: color.hsl),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ThunderstormStyle.Gap.standard) {
            RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.listRow, style: .continuous)
                .fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha))
                .frame(height: ThunderstormStyle.scaled(96))
                .overlay(
                    RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.listRow, style: .continuous)
                        .strokeBorder(ThunderstormStyle.Ink.outline, lineWidth: ThunderstormStyle.Metric.hairline)
                )
            ForEach(notations, id: \.label) { notation in
                HStack(spacing: ThunderstormStyle.Gap.standard) {
                    Text(verbatim: notation.label)
                        .font(ThunderstormStyle.Fonts.listAccessory)
                        .foregroundStyle(ThunderstormStyle.Ink.tertiary)
                        .frame(width: ThunderstormStyle.scaled(40), alignment: .leading)
                    Text(verbatim: notation.value)
                        .font(.system(size: ThunderstormStyle.scaled(12), design: .monospaced))
                        .foregroundStyle(ThunderstormStyle.Ink.primary)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

private struct ThunderstormClipboardImagePreview: View {
    let item: ClipboardItem

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.listRow, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.listRow, style: .continuous)
                    .fill(ThunderstormStyle.Ink.iconBackdrop)
                    .frame(height: ThunderstormStyle.scaled(180))
                    .overlay(ProgressView().controlSize(.small))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: ThunderstormStyle.scaled(300))
        .task(id: item.contentRevision) {
            if let url = item.getImageFileURL() {
                image = await ThumbnailCache.shared.loadFileThumbnailAsync(
                    path: url.path,
                    size: CGSize(width: 520, height: 320)
                )
            }
            if image == nil, !Task.isCancelled {
                image = await ThumbnailCache.shared.cardThumbnailAsync(for: item)
            }
        }
    }
}

private struct ThunderstormClipboardFilePreview: View {
    let path: String

    @State private var thumbnail: NSImage?

    private var url: URL { URL(fileURLWithPath: path) }

    private var isPlayable: Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .audiovisualContent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ThunderstormStyle.Gap.standard) {
            if !FileManager.default.fileExists(atPath: path) {
                Label {
                    Text("This file is no longer available.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .font(ThunderstormStyle.Fonts.listAccessory)
                .foregroundStyle(ThunderstormStyle.Ink.secondary)
            } else if isPlayable {
                ThunderstormClipboardMediaPlayer(url: url)
                    .frame(height: ThunderstormStyle.scaled(200))
                    .clipShape(RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.listRow, style: .continuous))
            } else {
                Image(nsImage: thumbnail ?? NSWorkspace.shared.icon(forFile: path))
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: ThunderstormStyle.scaled(200))
            }
            Text(verbatim: (path as NSString).abbreviatingWithTildeInPath)
                .font(.system(size: ThunderstormStyle.scaled(11), design: .monospaced))
                .foregroundStyle(ThunderstormStyle.Ink.secondary)
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        .task(id: path) {
            guard !isPlayable, FileManager.default.fileExists(atPath: path) else { return }
            thumbnail = await ThumbnailCache.shared.loadFileThumbnailAsync(
                path: path,
                size: CGSize(width: 320, height: 220)
            )
        }
    }
}

private struct ThunderstormClipboardLinkPreview: View {
    let link: String

    @State private var pageTitle: String?
    @State private var pageDescription: String?
    @State private var icon: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: ThunderstormStyle.Gap.standard) {
            HStack(alignment: .top, spacing: ThunderstormStyle.Gap.standard) {
                Group {
                    if let icon {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                    } else {
                        Image(systemName: "globe")
                            .resizable()
                            .foregroundStyle(ThunderstormStyle.Ink.secondary)
                    }
                }
                .aspectRatio(contentMode: .fit)
                .frame(width: ThunderstormStyle.scaled(20), height: ThunderstormStyle.scaled(20))

                VStack(alignment: .leading, spacing: ThunderstormStyle.Gap.hair) {
                    Text(verbatim: pageTitle ?? host ?? link)
                        .font(.system(size: ThunderstormStyle.scaled(13), weight: .semibold))
                        .foregroundStyle(ThunderstormStyle.Ink.primary)
                        .lineLimit(2)
                    if let pageDescription, !pageDescription.isEmpty {
                        Text(verbatim: pageDescription)
                            .font(ThunderstormStyle.Fonts.listAccessory)
                            .foregroundStyle(ThunderstormStyle.Ink.secondary)
                            .lineLimit(3)
                    }
                }
            }
            Text(verbatim: link)
                .font(.system(size: ThunderstormStyle.scaled(11), design: .monospaced))
                .foregroundStyle(ThunderstormStyle.Ink.secondary)
                .lineLimit(4)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        .task(id: link) {
            guard let url = URL(string: link), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { return }
            let metadata = await LinkPreviewService.shared.fetchMetadata(for: link)
            guard !Task.isCancelled, let metadata else { return }
            pageTitle = metadata.title
            pageDescription = metadata.description
            if let data = metadata.icon { icon = NSImage(data: data) }
        }
    }

    private var host: String? {
        URL(string: link)?.host
    }
}

private struct ThunderstormClipboardObjectPreview: View {
    let item: ClipboardItem

    var body: some View {
        VStack(alignment: .leading, spacing: ThunderstormStyle.Gap.tight) {
            Text(verbatim: item.sourceApp.map { String(localized: "Copied from \($0)") } ?? String(localized: "Clip"))
                .font(ThunderstormStyle.Fonts.listTitle)
                .foregroundStyle(ThunderstormStyle.Ink.primary)
            Text("Pastes back into apps that understand it.")
                .font(ThunderstormStyle.Fonts.listAccessory)
                .foregroundStyle(ThunderstormStyle.Ink.secondary)
        }
    }
}

// MARK: - Fields

/// Where the entry came from, when, what it is, and how big.
private struct ThunderstormClipboardFields: View {
    let item: ClipboardItem
    let kind: ThunderstormClipboardKind?

    @State private var pixelSize: CGSize?
    @State private var fileSize: Int64?
    /// A text's characters and lines. A short text is counted at once, so
    /// the pane's first frame already has them and nothing pops in while
    /// the highlight steps; a long one is counted off the main thread, once
    /// per entry, never in a redraw.
    @State private var textCounts: TextCounts?

    private struct TextCounts: Equatable, Sendable {
        let characters: Int
        let lines: Int
    }

    /// The longest text, in code units, counted on the spot.
    private static let inlineCountLimit = 4_096

    init(item: ClipboardItem, kind: ThunderstormClipboardKind?) {
        self.item = item
        self.kind = kind
        _textCounts = State(initialValue: Self.inlineCounts(of: item))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ThunderstormStyle.Gap.snug) {
            if let source = item.sourceApp, !source.isEmpty {
                field(String(localized: "Application"), source)
            }
            field(String(localized: "Copied"), item.date.formatted(date: .abbreviated, time: .shortened))
            field(String(localized: "Type"), ThunderstormClipboardSearch.typeLabel(forKind: kind))
            if let textCounts {
                field(String(localized: "Characters"), textCounts.characters.formatted())
                if textCounts.lines > 1 {
                    field(String(localized: "Lines"), textCounts.lines.formatted())
                }
            }
            if let pixelSize {
                field(String(localized: "Dimensions"), "\(Int(pixelSize.width)) × \(Int(pixelSize.height))")
            }
            if let fileSize {
                field(String(localized: "Size"), ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))
            }
            if ThunderstormClipboardScreen.tagsEnabled, let tag = ClipboardManager.shared.getTag(by: item.tagId) {
                field(String(localized: "Tag"), tag.name)
            }
            if item.isPinned {
                field(String(localized: "Status"), String(localized: "Pinned"))
            }
        }
        .task(id: item.contentRevision) {
            await loadCounts()
            await loadSizes()
        }
    }

    private func loadCounts() async {
        guard !item.isConcealed, item.type == .text, let content = item.content else {
            textCounts = nil
            return
        }
        let counted: TextCounts
        if ThunderstormClipboardKind.codeUnitCount(content) <= Self.inlineCountLimit {
            counted = Self.tally(content)
        } else {
            counted = await Self.count(content)
            guard !Task.isCancelled else { return }
        }
        if textCounts != counted { textCounts = counted }
    }

    /// A short text's counts, worked out now; nil for anything else.
    private static func inlineCounts(of item: ClipboardItem) -> TextCounts? {
        guard !item.isConcealed, item.type == .text, let content = item.content,
              ThunderstormClipboardKind.codeUnitCount(content) <= inlineCountLimit else { return nil }
        return tally(content)
    }

    /// A long text's counts, off the main thread.
    @concurrent
    private nonisolated static func count(_ text: String) async -> TextCounts {
        tally(text)
    }

    /// Characters as the reader sees them (graphemes, so an emoji or an
    /// accented letter is one, and so is "\r\n") and lines, in one walk.
    private nonisolated static func tally(_ text: String) -> TextCounts {
        var characters = 0
        var lines = 1
        for character in text {
            characters += 1
            if character.isNewline { lines += 1 }
        }
        return TextCounts(characters: characters, lines: lines)
    }

    private func field(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: ThunderstormStyle.Gap.standard) {
            Text(verbatim: title)
                .font(ThunderstormStyle.Fonts.listAccessory)
                .foregroundStyle(ThunderstormStyle.Ink.tertiary)
                .frame(width: ThunderstormStyle.scaled(86), alignment: .leading)
            Text(verbatim: value)
                .font(ThunderstormStyle.Fonts.listAccessory)
                .foregroundStyle(ThunderstormStyle.Ink.primary)
                .lineLimit(2)
                .textSelection(.enabled)
        }
    }

    private func loadSizes() async {
        guard !item.isConcealed else { return }
        let fileURL: URL?
        switch item.type {
        case .image: fileURL = item.getImageFileURL()
        case .file: fileURL = item.content.map { URL(fileURLWithPath: $0) }
        default: fileURL = nil
        }
        let inlineData = item.type == .image && fileURL == nil ? item.imageData : nil
        let isImage = item.type == .image
        let measured = await Self.measure(fileURL: fileURL, inlineData: inlineData, isImage: isImage)
        guard !Task.isCancelled else { return }
        pixelSize = measured.pixels
        fileSize = item.type == .file ? measured.bytes : nil
    }

    /// The picture's size in pixels and the file's in bytes, read off the
    /// main thread.
    @concurrent
    private nonisolated static func measure(fileURL: URL?, inlineData: Data?, isImage: Bool) async -> (pixels: CGSize?, bytes: Int64?) {
        var bytes: Int64?
        if let fileURL, let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            bytes = Int64(size)
        }
        let source: CGImageSource?
        if let fileURL {
            let isImageFile = isImage || (UTType(filenameExtension: fileURL.pathExtension)?.conforms(to: .image) ?? false)
            source = isImageFile ? CGImageSourceCreateWithURL(fileURL as CFURL, nil) : nil
        } else if let inlineData {
            source = CGImageSourceCreateWithData(inlineData as CFData, nil)
        } else {
            source = nil
        }
        guard let source,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            return (nil, bytes)
        }
        return (CGSize(width: width, height: height), bytes)
    }
}

// MARK: - Player

/// A video or a recording, with the system's controls. It never starts on
/// its own; it stops when the entry is left.
private struct ThunderstormClipboardMediaPlayer: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView(frame: .zero)
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = false
        view.player = AVPlayer(url: url)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        guard (view.player?.currentItem?.asset as? AVURLAsset)?.url != url else { return }
        view.player?.pause()
        view.player = AVPlayer(url: url)
    }

    // Fills the frame it is given; never asks AppKit to measure the video.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AVPlayerView, context: Context) -> CGSize? {
        DroppyPlatformViewSizing.fill(proposal)
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
