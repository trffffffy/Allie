import DroppyKit
//
//  ThunderstormAIAttachments.swift
//  Droppy
//
//  Files that go with a message: pictures (downscaled so the longest side is
//  at most 1568 pixels, the size providers read best), PDFs, and text files.
//  Each is copied into the AI folder the moment it is attached, so the chat
//  keeps it even when the original moves, and removed with its chat. Kinds a
//  chat cannot carry (folders, apps, movies…) are refused when attached,
//  with a reason; kinds the chosen model cannot read are refused before
//  sending (`ThunderstormAI.unsupportedAttachmentReason`).
//
//  Sources: a file dropped or pasted, Attach File…, the shelf's files, the
//  newest clipboard item, or a launcher row (⌘K Ask AI About This).
//

import AppKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// An attached file, as a chat stores it.
struct ThunderstormAIAttachment: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var kind: ThunderstormAIAttachmentPayload.Kind
    /// What the user called it ("Invoice.pdf", "Clipboard text").
    var name: String
    var mimeType: String
    /// The copy's file name in the attachments folder.
    var storedName: String
    var byteCount: Int

    var fileURL: URL { ThunderstormAIAttachmentStore.directory.appendingPathComponent(storedName) }

    var payload: ThunderstormAIAttachmentPayload {
        ThunderstormAIAttachmentPayload(kind: kind, fileURL: fileURL, mimeType: mimeType, name: name)
    }

    var symbolName: String {
        switch kind {
        case .image: return "photo"
        case .pdf: return "doc.richtext"
        case .text: return "doc.text"
        }
    }
}

enum ThunderstormAIAttachmentText {
    /// The text of a PDF, for a model that cannot read PDFs itself.
    static func pdfText(at url: URL) -> String? {
        guard let document = PDFDocument(url: url), let text = document.string else { return nil }
        return text.count > ThunderstormAIAttachmentStore.textLimit
            ? String(text.prefix(ThunderstormAIAttachmentStore.textLimit))
            : text
    }
}

enum ThunderstormAIAttachmentStore {
    /// The longest side of a picture, in pixels.
    static let imageSide = 1568
    static let pdfLimit = 32 * 1024 * 1024
    /// Characters of text one file brings.
    static let textLimit = 200_000
    /// Bytes read from a file that might be text.
    static let textFileLimit = 2 * 1024 * 1024

    nonisolated static var directory: URL { ThunderstormAIStorage.folder("Attachments") }

    // MARK: Importing

    /// Copies `url` in as an attachment, or says why it cannot be one.
    @concurrent
    nonisolated static func importFile(_ url: URL) async -> Result<ThunderstormAIAttachment, ThunderstormAIError> {
        let name = url.lastPathComponent
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return .failure(refusal(String(localized: "“\(name)” is no longer there.")))
        }
        guard !isDirectory.boolValue else {
            return .failure(refusal(String(localized: "Folders cannot be attached. Attach the files in it instead.")))
        }
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            ?? UTType(filenameExtension: url.pathExtension)
        if let type, type.conforms(to: .image) {
            guard let attachment = image(from: CGImageSourceCreateWithURL(url as CFURL, nil), name: name) else {
                return .failure(refusal(String(localized: "“\(name)” could not be read as a picture.")))
            }
            return .success(attachment)
        }
        if let type, type.conforms(to: .pdf) {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size <= pdfLimit else {
                return .failure(refusal(String(localized: "“\(name)” is too large to attach.")))
            }
            let stored = UUID().uuidString + ".pdf"
            do {
                try FileManager.default.copyItem(at: url, to: directory.appendingPathComponent(stored))
            } catch {
                return .failure(refusal(String(localized: "“\(name)” could not be copied.")))
            }
            return .success(ThunderstormAIAttachment(kind: .pdf, name: name, mimeType: "application/pdf", storedName: stored, byteCount: size))
        }
        // Anything that reads as text: source code, notes, data files.
        let textual = type.map { $0.conforms(to: .text) || $0.conforms(to: .sourceCode) || $0.conforms(to: .json) || $0.conforms(to: .xml) || $0.conforms(to: .propertyList) } ?? false
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        if textual || size <= textFileLimit,
           let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            let data = (try? handle.read(upToCount: textFileLimit)) ?? Data()
            if let text = String(data: data, encoding: .utf8), !text.contains("\u{0}") {
                return store(text: text, name: name)
            }
        }
        return .failure(refusal(String(localized: "“\(name)” is not a picture, a PDF or a text file, so it cannot be attached.")))
    }

    /// A picture from the pasteboard or a clipboard entry.
    @concurrent
    nonisolated static func importImage(_ data: Data, name: String) async -> Result<ThunderstormAIAttachment, ThunderstormAIError> {
        guard let attachment = image(from: CGImageSourceCreateWithData(data as CFData, nil), name: name) else {
            return .failure(refusal(String(localized: "The picture could not be read.")))
        }
        return .success(attachment)
    }

    nonisolated static func store(text: String, name: String) -> Result<ThunderstormAIAttachment, ThunderstormAIError> {
        let trimmed = text.count > textLimit ? String(text.prefix(textLimit)) : text
        let stored = UUID().uuidString + ".txt"
        guard let data = trimmed.data(using: .utf8),
              (try? data.write(to: directory.appendingPathComponent(stored), options: .atomic)) != nil else {
            return .failure(refusal(String(localized: "“\(name)” could not be copied.")))
        }
        return .success(ThunderstormAIAttachment(kind: .text, name: name, mimeType: "text/plain", storedName: stored, byteCount: data.count))
    }

    private nonisolated static func image(from source: CGImageSource?, name: String) -> ThunderstormAIAttachment? {
        guard let source else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: imageSide,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let alpha = image.alphaInfo
        let hasAlpha = !(alpha == .none || alpha == .noneSkipFirst || alpha == .noneSkipLast)
        let type: UTType = hasAlpha ? .png : .jpeg
        let stored = UUID().uuidString + (hasAlpha ? ".png" : ".jpg")
        let url = directory.appendingPathComponent(stored)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return nil }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return ThunderstormAIAttachment(kind: .image, name: name, mimeType: hasAlpha ? "image/png" : "image/jpeg", storedName: stored, byteCount: size)
    }

    private nonisolated static func refusal(_ message: String) -> ThunderstormAIError {
        ThunderstormAIError(kind: .unsupportedAttachment, message: message)
    }

    // MARK: Removing

    nonisolated static func delete(_ attachments: [ThunderstormAIAttachment]) {
        for attachment in attachments {
            try? FileManager.default.removeItem(at: attachment.fileURL)
        }
    }

    /// Copies no chat refers to any more (attached, then never sent).
    nonisolated static func sweep(keeping referenced: Set<String>) {
        let folder = directory
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        let cutoff = Date().addingTimeInterval(-3600)
        for name in names where !referenced.contains(name) {
            let url = folder.appendingPathComponent(name)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            // A draft's attachment from the last hour may still be sent.
            guard modified < cutoff else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: Sources

    /// What the pasteboard holds that a chat should attach rather than
    /// paste as text: files first, then a picture. Nil when it holds text
    /// the field should paste.
    ///
    /// Word, Excel, Numbers and Keynote put a picture of what was copied
    /// beside its text, so a picture is attached only when there is no text
    /// at all, or when the only text is the address of that picture (a web
    /// browser's "Copy Image"). Rich text, or any plain text that is more
    /// than one address, is pasted as text.
    @MainActor
    static func pasteboardContents(_ pasteboard: NSPasteboard = .general) -> PasteboardContents? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return .files(urls)
        }
        if let text = pasteboard.string(forType: .string), !text.allSatisfy(\.isWhitespace), !isOnlyAddress(text) {
            return nil
        }
        // Styled text with no plain copy is still text. HTML alone is not:
        // a browser describes a copied picture with an <img> tag.
        let types = pasteboard.types ?? []
        let richText: [NSPasteboard.PasteboardType] = [.rtf, .rtfd, NSPasteboard.PasteboardType("com.apple.flat-rtfd")]
        if types.contains(where: richText.contains) { return nil }
        for type in [NSPasteboard.PasteboardType.png, .tiff, NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic")] {
            if let data = pasteboard.data(forType: type) {
                return .image(data)
            }
        }
        return nil
    }

    /// One web address and nothing else: what a browser puts beside a
    /// picture it copies.
    private static func isOnlyAddress(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: \.isWhitespace), let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https" || scheme == "data"
    }

    enum PasteboardContents {
        case files([URL])
        case image(Data)
    }

    /// The shelf's files (not folders).
    @MainActor
    static var shelfFileURLs: [URL] {
        DroppyState.shared.shelfItems
            .filter { !$0.isDirectory }
            .map(\.url)
    }

    /// The newest clipboard entry, as something a chat can attach.
    @MainActor
    static func newestClipboardEntry() -> ClipboardEntrySource? {
        guard ClipboardManager.isFeatureEnabled, let item = ClipboardManager.shared.history.first else {
            if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
                return .text(text, name: String(localized: "Clipboard text"))
            }
            return nil
        }
        return clipboardSource(item)
    }

    /// Whether `clipboardSource` can make something of `item`, without
    /// reading it: the same rules, minus a picture's bytes. Cheap enough for
    /// a row's footer and ⌘K.
    @MainActor
    static func mayHaveClipboardSource(_ item: ClipboardItem) -> Bool {
        guard !item.isConcealed else { return false }
        switch item.type {
        case .image:
            return true
        case .file, .text, .url, .color:
            return !(item.content ?? "").isEmpty
        case .object:
            return false
        }
    }

    @MainActor
    static func clipboardSource(_ item: ClipboardItem) -> ClipboardEntrySource? {
        guard !item.isConcealed else { return nil }
        switch item.type {
        case .image:
            return item.loadImageData().map { .image($0, name: item.customTitle ?? String(localized: "Clipboard picture")) }
        case .file:
            guard let path = item.content, !path.isEmpty else { return nil }
            return .file(URL(fileURLWithPath: path))
        case .text, .url, .color:
            guard let text = item.content, !text.isEmpty else { return nil }
            return .text(text, name: item.customTitle ?? String(localized: "Clipboard text"))
        case .object:
            return nil
        }
    }

    enum ClipboardEntrySource {
        case text(String, name: String)
        case image(Data, name: String)
        case file(URL)
    }
}
