import DroppyKit
//
//  ThunderstormClipboardService.swift
//  Droppy
//
//  What Droppy's clipboard entries need beyond the history itself, shared by
//  the launcher's Clipboard screen and the clipboard windows: reading the
//  text in a picture, removing a picture's background, and the files an
//  entry leaves as when it is dragged out.
//

import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class ThunderstormClipboardService {
    private let manager = ClipboardManager.shared

    // MARK: - OCR

    func performOCR(on item: ClipboardItem) async throws -> String {
        try await performOCRResult(on: item).plainText
    }

    func performOCRResult(on item: ClipboardItem) async throws -> OCRExtraction {
        guard item.type == .image else {
            throw NSError(
                domain: "ThunderstormClipboard", code: 1,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "Item is not an image.")]
            )
        }

        try Task.checkCancellation()
        // Keep the source encoded until OCR admission. An unowned detached
        // NSImage decode kept running after the card closed and retained a
        // full-size bitmap while another request held the Vision permit.
        if let data = item.imageData {
            return try await OCRService.shared.extractResult(fromImageData: data, options: .userPreferred)
        }
        if let fileURL = item.getImageFileURL() {
            return try await OCRService.shared.extractResult(from: fileURL, options: .userPreferred)
        }
        throw NSError(
            domain: "ThunderstormClipboard", code: 2,
            userInfo: [NSLocalizedDescriptionKey: String(localized: "Could not load image data.")]
        )
    }

    /// The colour an entry is: a picked colour, or text that spells one.
    nonisolated static func colorValue(of item: ClipboardItem) -> ThunderstormColorValue? {
        if item.type == .color, let content = item.content {
            return ThunderstormColorValue(parsing: content)
        }
        return ThunderstormClipboardKind.cssColor(of: item)
    }

    // MARK: - Background Removal

    func removeBackground(from item: ClipboardItem) async throws {
        guard item.type == .image else { return }
        guard !ExtensionType.aiBackgroundRemoval.isRemoved else { return }
        guard AIInstallManager.shared.isInstalled else { return }

        let sourceURL = item.getImageFileURL()
        let fallbackImageData = sourceURL == nil ? item.loadImageData() : nil
        let imagesDirectory = manager.imagesDirectory
        let (inputURL, cleanupInputURL) = try await Self.makeBackgroundRemovalInput(
            sourceURL: sourceURL,
            fallbackImageData: fallbackImageData,
            itemID: item.id,
            imagesDirectory: imagesDirectory
        )
        defer {
            if cleanupInputURL {
                try? FileManager.default.removeItem(at: inputURL)
            }
        }

        guard let outputURL = await BackgroundRemovalManager.shared.removeBackground(from: inputURL) else { return }
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let outputData = try await Self.loadOutputData(from: outputURL)

        _ = manager.addGeneratedImageToHistory(outputData, basedOn: item)
    }

    private static func makeBackgroundRemovalInput(
        sourceURL: URL?,
        fallbackImageData: Data?,
        itemID: UUID,
        imagesDirectory: URL
    ) async throws -> (URL, Bool) {
        try await Task.detached(priority: .userInitiated) {
            if let sourceURL,
               FileManager.default.fileExists(atPath: sourceURL.path) {
                return (sourceURL, false)
            }

            guard let fallbackImageData else {
                throw NSError(
                    domain: "ClipboardBackgroundRemoval",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: String(localized: "Failed to load image data from clipboard item.")]
                )
            }

            let workingDirectory = imagesDirectory.appendingPathComponent("bg-removal-work", isDirectory: true)
            try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)

            let fileURL = workingDirectory.appendingPathComponent("bg_input_\(itemID.uuidString).png")
            try fallbackImageData.write(to: fileURL, options: .atomic)
            return (fileURL, true)
        }
        .value
    }

    private static func loadOutputData(from url: URL) async throws -> Data {
        try await Task.detached(priority: .utility) {
            try Data(contentsOf: url)
        }
        .value
    }

    // MARK: - Drag Export

    static func canDrag(_ item: ClipboardItem) -> Bool {
        let requiresExportDirectory: Bool

        switch item.type {
        case .text, .url:
            requiresExportDirectory = true
            guard item.content?.isEmpty == false else { return false }
        case .file:
            requiresExportDirectory = false
            guard let path = item.content, !path.isEmpty else { return false }
            return FileManager.default.fileExists(atPath: path)
        case .image:
            requiresExportDirectory = true
            if let imageData = item.imageData {
                guard !imageData.isEmpty else { return false }
            } else {
                guard let imageURL = item.getImageFileURL() else { return false }
                guard FileManager.default.fileExists(atPath: imageURL.path) else { return false }
            }
        case .color:
            return false
        case .object:
            // No exportable file representation exists for vendor payloads.
            return false
        }

        if requiresExportDirectory {
            return canWriteExportFiles
        }

        return true
    }

    /// Whether drag files can be written: the folder is made the first time
    /// this is asked, so the rows asking on every redraw cost nothing.
    /// Writing a file makes the folder again if the system cleared it.
    private static var canWriteExportFiles: Bool {
        if exportDirectoryWasMade { return true }
        exportDirectoryWasMade = exportDirectory() != nil
        return exportDirectoryWasMade
    }

    private static var exportDirectoryWasMade = false

    static func dragItemProvider(for item: ClipboardItem) -> NSItemProvider? {
        guard let fileURL = temporaryFileURL(for: item) else { return nil }
        return NSItemProvider(object: fileURL as NSURL)
    }

    /// Returns file URLs for all provided items (for multi-item drag).
    static func temporaryFileURLs(for items: [ClipboardItem]) -> [URL] {
        items.compactMap { temporaryFileURL(for: $0) }
    }

    /// One writer per entry for a drag of several, in list order: the same
    /// payload Droppy's clipboard drags out (text as text and as a file, a
    /// picture or a file as a file), each with the icon it travels under.
    static func dragWriters(for items: [ClipboardItem]) -> [ThunderstormDragWriter] {
        let resolved = ClipboardSelectionPayload.resolve(
            items.filter { !$0.isConcealed },
            textFlavor: .stringAndFile,
            fileURL: { temporaryFileURL(for: $0) }
        )
        return []
    }

    private static func dragIcon(for item: ClipboardItem) -> NSImage {
        switch item.type {
        case .image:
            if let thumbnail = ThumbnailCache.shared.cachedThumbnail(for: item) { return thumbnail }
            return NSWorkspace.shared.icon(for: .image)
        case .file:
            if let path = item.content { return NSWorkspace.shared.icon(forFile: path) }
            return NSWorkspace.shared.icon(for: .data)
        case .url:
            return NSWorkspace.shared.icon(for: .internetShortcut)
        default:
            return NSWorkspace.shared.icon(for: .plainText)
        }
    }

    static func canDrag(_ result: ThunderstormSearchResult) -> Bool {
        guard let url = result.url else { return false }
        return url.isFileURL
    }

    static func dragItemProvider(for result: ThunderstormSearchResult) -> NSItemProvider? {
        guard let url = result.url, url.isFileURL else { return nil }
        return NSItemProvider(object: url as NSURL)
    }

    private static func temporaryFileURL(for item: ClipboardItem) -> URL? {
        guard let tempDir = exportDirectory() else { return nil }

        let uniqueSuffix = String(item.id.uuidString.prefix(8))

        switch item.type {
        case .text:
            guard let content = item.content else { return nil }
            let fileName = sanitizedFileName(item.title) + "_\(uniqueSuffix).txt"
            let fileURL = tempDir.appendingPathComponent(fileName)
            do {
                try content.write(to: fileURL, atomically: true, encoding: .utf8)
                return fileURL
            } catch {
                return nil
            }

        case .url:
            guard let content = item.content else { return nil }
            let fileName = sanitizedFileName(item.title) + "_\(uniqueSuffix).webloc"
            let fileURL = tempDir.appendingPathComponent(fileName)
            let plist = ["URL": content]
            do {
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try data.write(to: fileURL, options: .atomic)
                return fileURL
            } catch {
                return nil
            }

        case .file:
            guard let path = item.content else { return nil }
            return URL(fileURLWithPath: path)

        case .image:
            guard let data = item.loadImageData() else { return nil }
            let fileName = sanitizedFileName(item.title) + "_\(uniqueSuffix)"
            let fileExtension: String

            if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
                fileExtension = "png"
            } else if data.starts(with: [0xFF, 0xD8, 0xFF]) {
                fileExtension = "jpg"
            } else {
                fileExtension = "png"
            }

            let fileURL = tempDir.appendingPathComponent(fileName).appendingPathExtension(fileExtension)
            do {
                try data.write(to: fileURL, options: .atomic)
                return fileURL
            } catch {
                return nil
            }

        case .color:
            return nil
        case .object:
            return nil
        }
    }

    private static func exportDirectory() -> URL? {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("DroppyClipboard", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            return tempDir
        } catch {
            return nil
        }
    }

    private static func sanitizedFileName(_ name: String) -> String {
        let invalidCharacters = CharacterSet(charactersIn: "/\\:*?\"<>|")
        var sanitized = name.components(separatedBy: invalidCharacters).joined(separator: "_")
        sanitized = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
        if sanitized.isEmpty {
            sanitized = String(localized: "Clipboard Item")
        }
        if sanitized.count > 50 {
            sanitized = String(sanitized.prefix(50))
        }
        return sanitized
    }
}
