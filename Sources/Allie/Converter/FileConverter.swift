import AppKit
import AVFoundation
import CoreGraphics
import ImageIO
import Observation
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Targets

enum ConversionTarget: String, CaseIterable, Identifiable, Hashable {
    case png, jpeg, heic, tiff
    case pdf, rtf, html, txt, docx
    case m4a, wav, aiff
    case mp4, mov, m4v

    enum Category {
        case image, document, audio, video
    }

    var id: Self { self }

    var category: Category {
        switch self {
        case .png, .jpeg, .heic, .tiff: .image
        case .pdf, .rtf, .html, .txt, .docx: .document
        case .m4a, .wav, .aiff: .audio
        case .mp4, .mov, .m4v: .video
        }
    }

    var title: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        case .tiff: "TIFF"
        case .pdf: "PDF"
        case .rtf: "RTF"
        case .html: "HTML"
        case .txt: "Plain Text"
        case .docx: "Word (DOCX)"
        case .m4a: "M4A"
        case .wav: "WAV"
        case .aiff: "AIFF"
        case .mp4: "MP4"
        case .mov: "MOV"
        case .m4v: "M4V"
        }
    }

    var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        case .tiff: "tiff"
        case .pdf: "pdf"
        case .rtf: "rtf"
        case .html: "html"
        case .txt: "txt"
        case .docx: "docx"
        case .m4a: "m4a"
        case .wav: "wav"
        case .aiff: "aiff"
        case .mp4: "mp4"
        case .mov: "mov"
        case .m4v: "m4v"
        }
    }

    var systemImage: String {
        switch self {
        case .png, .jpeg, .heic, .tiff: "photo"
        case .pdf: "doc.richtext"
        case .rtf, .docx: "doc.text"
        case .html: "globe"
        case .txt: "doc.plaintext"
        case .m4a, .wav, .aiff: "waveform"
        case .mp4, .mov, .m4v: "film"
        }
    }

    var outputType: UTType? {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        case .tiff: .tiff
        case .pdf: .pdf
        case .rtf: .rtf
        case .html: .html
        case .txt: .plainText
        case .docx: UTType(filenameExtension: "docx")
        case .m4a: .mpeg4Audio
        case .wav: .wav
        case .aiff: .aiff
        case .mp4: .mpeg4Movie
        case .mov: .quickTimeMovie
        case .m4v: UTType(filenameExtension: "m4v") ?? .mpeg4Movie
        }
    }
}

enum ConversionSourceKind: Hashable {
    case image, document, audio, video, other

    static func detect(_ url: URL) -> ConversionSourceKind {
        let ext = url.pathExtension.lowercased()
        if let values = try? url.resourceValues(forKeys: [.contentTypeKey]), let type = values.contentType {
            if type.conforms(to: .image) { return .image }
            if type.conforms(to: .audio) { return .audio }
            if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
            if type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .rtf)
                || type.conforms(to: .html) {
                return .document
            }
        }
        switch ext {
        case "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "bmp", "gif", "webp", "avif":
            return .image
        case "mp3", "m4a", "aac", "wav", "aiff", "aif", "flac", "caf", "alac", "ogg", "opus":
            return .audio
        case "mp4", "mov", "m4v", "mkv", "avi", "webm", "ts", "flv", "mpg", "mpeg":
            return .video
        case "pdf", "txt", "rtf", "rtfd", "html", "htm", "doc", "docx", "odt", "md", "markdown",
             "csv", "json", "xml", "webarchive", "pages", "numbers", "key":
            return .document
        default:
            return .other
        }
    }
}

struct ConversionFailure: Equatable {
    let name: String
    let reason: String
}

struct ConversionSummary: Equatable {
    let target: ConversionTarget
    let outputs: [URL]
    let failures: [ConversionFailure]
    let finishedAt: Date

    var succeeded: Bool { failures.isEmpty && !outputs.isEmpty }
}

// MARK: - Converter state

/// Native file conversion queue for items selected on the Shelf. Uses macOS's own image, document,
/// audio and video frameworks — nothing leaves the Mac. Publishes progress and results through
/// `LiveActivityCenter` so the notch (and its minimal bubbles) report conversions live.
@MainActor
@Observable
final class FileConverter {
    static let shared = FileConverter()
    static let activityID = "allie.fileConverter"

    private(set) var isConverting = false
    private(set) var currentItemName: String?
    private(set) var target: ConversionTarget?
    private(set) var completedCount = 0
    private(set) var totalCount = 0
    private(set) var progress: Double = 0
    private(set) var lastSummary: ConversionSummary?

    @ObservationIgnored private var task: Task<Void, Never>?

    var statusLine: String {
        if isConverting {
            return "File Converter Active"
        }
        if let summary = lastSummary {
            return summary.succeeded ? "Success" : "Failed"
        }
        return "Converter"
    }

    /// Targets that make sense for the selected files, grouped in a stable order.
    static func availableTargets(for urls: [URL]) -> [ConversionTarget] {
        let kinds = Set(urls.map { ConversionSourceKind.detect($0) })
        guard !kinds.isEmpty else { return [] }
        var targets: [ConversionTarget] = []
        func append(_ list: [ConversionTarget]) {
            for item in list where !targets.contains(item) { targets.append(item) }
        }
        if kinds.contains(.image) { append([.png, .jpeg, .heic, .tiff, .pdf]) }
        if kinds.contains(.document) { append([.pdf, .rtf, .docx, .html, .txt]) }
        if kinds.contains(.audio) { append([.m4a, .wav, .aiff]) }
        if kinds.contains(.video) { append([.mp4, .mov, .m4v, .m4a]) }
        return targets
    }

    func start(items: [ShelfItem], target: ConversionTarget, shelf: ShelfStore) {
        guard !isConverting, !items.isEmpty else { return }
        isConverting = true
        self.target = target
        completedCount = 0
        totalCount = items.count
        progress = 0
        currentItemName = items.first?.name
        lastSummary = nil

        LiveActivityCenter.shared.start(NotchLiveActivity(
            id: Self.activityID,
            title: "Converter",
            subtitle: "Converting • Target: \(target.title)",
            symbol: "arrow.triangle.2.circlepath",
            tint: .orange,
            progress: 0,
            priority: LiveActivityPriority.converter
        ))

        task = Task { [weak self] in
            guard let self else { return }
            var outputs: [URL] = []
            var failures: [ConversionFailure] = []

            for (index, item) in items.enumerated() {
                if Task.isCancelled { break }
                self.currentItemName = item.name
                LiveActivityCenter.shared.update(id: Self.activityID) { activity in
                    activity.title = "Converting"
                    activity.subtitle = "Target: \(target.title) • \(item.name)"
                    activity.progress = Double(index) / Double(max(items.count, 1))
                }

                let url = item.url
                let result = await Task.detached(priority: .userInitiated) {
                    Self.convertFile(at: url, to: target)
                }.value

                switch result {
                case .success(let output):
                    outputs.append(output)
                case .failure(let error):
                    failures.append(ConversionFailure(name: item.name, reason: error.message))
                }

                self.completedCount = index + 1
                self.progress = Double(index + 1) / Double(max(items.count, 1))
                let currentProgress = self.progress
                LiveActivityCenter.shared.update(id: Self.activityID) { activity in
                    activity.progress = currentProgress
                }
            }

            self.finish(outputs: outputs, failures: failures, target: target,
                        shelf: shelf, cancelled: Task.isCancelled)
        }
    }

    func cancel() {
        task?.cancel()
    }

    private func finish(outputs: [URL], failures: [ConversionFailure], target: ConversionTarget,
                        shelf: ShelfStore, cancelled: Bool) {
        isConverting = false
        currentItemName = nil
        progress = 1
        lastSummary = ConversionSummary(target: target, outputs: outputs, failures: failures,
                                        finishedAt: Date())
        if !outputs.isEmpty {
            shelf.add(outputs)
        }
        LiveActivityCenter.shared.end(id: Self.activityID)

        guard !cancelled else { return }
        let succeeded = failures.isEmpty && !outputs.isEmpty
        let title = succeeded ? "Success" : "Failed"
        let subtitle: String
        if succeeded {
            subtitle = outputs.count == 1
                ? "Target: \(target.title)"
                : "\(outputs.count) files → \(target.title)"
        } else if outputs.isEmpty {
            subtitle = failures.first?.reason ?? "Could not convert to \(target.title)"
        } else {
            subtitle = "\(outputs.count) converted • \(failures.count) failed"
        }
        LiveActivityCenter.shared.showTemporary(NotchLiveActivity(
            id: "allie.fileConverter.result",
            title: title,
            subtitle: subtitle,
            symbol: succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
            tint: succeeded ? .green : .orange,
            priority: LiveActivityPriority.converter + 1
        ), duration: 3.4)
    }
}

// MARK: - Native conversion engine

private struct ConverterError: Error {
    let message: String
}

private enum ConverterResult {
    case success(URL)
    case failure(ConverterError)
}

private extension FileConverter {
    struct ConversionStepError: Error {
        let message: String
    }

    nonisolated static func convertFile(at source: URL, to target: ConversionTarget) -> ConverterResult {
        do {
            let output = try performConversion(source: source, target: target)
            return .success(output)
        } catch let error as ConversionStepError {
            return .failure(ConverterError(message: error.message))
        } catch {
            return .failure(ConverterError(message: error.localizedDescription))
        }
    }

    nonisolated static func performConversion(source: URL, target: ConversionTarget) throws -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else {
            throw ConversionStepError(message: "File no longer exists")
        }
        if source.pathExtension.lowercased() == target.fileExtension {
            throw ConversionStepError(message: "Already \(target.title)")
        }
        let directory = writableDirectory(preferred: source.deletingLastPathComponent())
        let base = source.deletingPathExtension().lastPathComponent
        let output = uniqueDestinationURL(in: directory, baseName: base, ext: target.fileExtension)
        let sourceKind = ConversionSourceKind.detect(source)

        switch target.category {
        case .image:
            try convertImage(source: source, output: output, target: target, kind: sourceKind)
        case .document:
            try convertDocument(source: source, output: output, target: target, kind: sourceKind)
        case .audio:
            try convertAudio(source: source, output: output, target: target, kind: sourceKind)
        case .video:
            try convertVideo(source: source, output: output, target: target, kind: sourceKind)
        }
        guard fm.fileExists(atPath: output.path),
              let size = (try? fm.attributesOfItem(atPath: output.path)[.size] as? NSNumber)?.intValue,
              size > 0 else {
            throw ConversionStepError(message: "Converter produced an empty \(target.title) file")
        }
        return output
    }

    // MARK: Images

    nonisolated static func convertImage(source: URL, output: URL, target: ConversionTarget,
                                         kind: ConversionSourceKind) throws {
        guard kind == .image || source.pathExtension.lowercased() == "pdf" else {
            throw ConversionStepError(message: "Not an image")
        }
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(
                imageSource, 0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
              ) else {
            throw ConversionStepError(message: "Could not read image")
        }

        if target == .pdf {
            let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            guard let page = PDFPage(image: image) else {
                throw ConversionStepError(message: "Could not create PDF page")
            }
            let document = PDFDocument()
            document.insert(page, at: 0)
            guard document.write(to: output) else {
                throw ConversionStepError(message: "Could not write PDF")
            }
            return
        }

        guard let type = target.outputType else {
            throw ConversionStepError(message: "Unsupported image target")
        }
        var finalImage = cgImage
        if target == .jpeg, hasAlpha(cgImage) {
            finalImage = try flattenedOnWhite(cgImage)
        }
        guard let destination = CGImageDestinationCreateWithURL(
            output as CFURL, type.identifier as CFString, 1, nil
        ) else {
            throw ConversionStepError(message: "Could not write \(target.title)")
        }
        var properties: [CFString: Any] = [:]
        if target == .jpeg || target == .heic {
            properties[kCGImageDestinationLossyCompressionQuality] = 0.9
        }
        CGImageDestinationAddImage(destination, finalImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ConversionStepError(message: "Could not finish \(target.title)")
        }
    }

    nonisolated static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .premultipliedLast, .premultipliedFirst, .last, .first, .alphaOnly:
            return true
        default:
            return false
        }
    }

    nonisolated static func flattenedOnWhite(_ image: CGImage) throws -> CGImage {
        let width = image.width
        let height = image.height
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            throw ConversionStepError(message: "Could not prepare JPEG")
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        guard let result = context.makeImage() else {
            throw ConversionStepError(message: "Could not prepare JPEG")
        }
        return result
    }

    // MARK: Documents

    nonisolated static func convertDocument(source: URL, output: URL, target: ConversionTarget,
                                            kind: ConversionSourceKind) throws {
        switch kind {
        case .image:
            throw ConversionStepError(message: "Use an image target for images")
        case .audio, .video:
            throw ConversionStepError(message: "Not a document")
        case .other:
            break
        case .document:
            break
        }

        let sourceIsPDF = source.pathExtension.lowercased() == "pdf"
        if target == .pdf {
            let attributed: NSAttributedString
            if sourceIsPDF {
                let text = PDFDocument(url: source)?.string ?? ""
                attributed = styledPlainText(text)
            } else {
                attributed = try attributedString(from: source)
            }
            try writeTextPDF(attributed, to: output)
            return
        }

        if sourceIsPDF {
            let text = PDFDocument(url: source)?.string ?? ""
            let attributed = styledPlainText(text)
            try writeDocument(attributed, to: output, target: target)
            return
        }

        // textutil is macOS's native document converter (txt, rtf, rtfd, html, doc, docx, odt…).
        let textutilFormat: String
        switch target {
        case .txt: textutilFormat = "txt"
        case .rtf: textutilFormat = "rtf"
        case .html: textutilFormat = "html"
        case .docx: textutilFormat = "docx"
        default: textutilFormat = target.fileExtension
        }
        if let error = runTextutil(source: source, output: output, format: textutilFormat) {
            // Fall back to Foundation's attributed-string exporter for formats it understands.
            if let attributed = try? attributedString(from: source) {
                try writeDocument(attributed, to: output, target: target)
            } else {
                throw ConversionStepError(message: error)
            }
        }
    }

    nonisolated static func styledPlainText(_ text: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.black,
            .paragraphStyle: paragraph,
        ])
    }

    nonisolated static func attributedString(from source: URL) throws -> NSAttributedString {
        if let attributed = try? NSAttributedString(
            url: source, options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        ) {
            return attributed
        }
        if let attributed = try? NSAttributedString(
            url: source, options: [:], documentAttributes: nil
        ) {
            return withBlackText(attributed)
        }
        // Plain text fallback (Markdown, CSV, JSON, unknown text files).
        if let text = try? String(contentsOf: source, encoding: .utf8) {
            return styledPlainText(text)
        }
        // Try textutil's rich-text bridge for formats Foundation doesn't parse directly.
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("allie-doc-\(UUID().uuidString).rtf")
        defer { try? FileManager.default.removeItem(at: temp) }
        if runProcess("/usr/bin/textutil", ["-convert", "rtf", "-output", temp.path, source.path]).status == 0,
           let attributed = try? NSAttributedString(
            url: temp, options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
           ) {
            return attributed
        }
        throw ConversionStepError(message: "Could not read document")
    }

    nonisolated static func withBlackText(_ attributed: NSAttributedString) -> NSAttributedString {
        let copy = NSMutableAttributedString(attributedString: attributed)
        let full = NSRange(location: 0, length: copy.length)
        copy.addAttribute(.foregroundColor, value: NSColor.black, range: full)
        copy.enumerateAttribute(.font, in: full) { value, range, _ in
            if value == nil {
                copy.addAttribute(.font, value: NSFont.systemFont(ofSize: 12), range: range)
            }
        }
        return copy
    }

    nonisolated static func writeDocument(_ attributed: NSAttributedString, to output: URL,
                                          target: ConversionTarget) throws {
        let data: Data?
        switch target {
        case .txt:
            data = attributed.string.data(using: .utf8)
        case .rtf:
            data = try? attributed.data(from: NSRange(location: 0, length: attributed.length),
                                        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        case .html:
            data = try? attributed.data(from: NSRange(location: 0, length: attributed.length),
                                        documentAttributes: [.documentType: NSAttributedString.DocumentType.html])
        case .docx:
            data = try? attributed.data(from: NSRange(location: 0, length: attributed.length),
                                        documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        default:
            data = nil
        }
        guard let data, !data.isEmpty else {
            throw ConversionStepError(message: "Could not write \(target.title)")
        }
        try data.write(to: output, options: .atomic)
    }

    nonisolated static func runTextutil(source: URL, output: URL, format: String) -> String? {
        let result = runProcess("/usr/bin/textutil", ["-convert", format, "-output", output.path, source.path])
        if result.status == 0 { return nil }
        let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return detail.isEmpty ? "Could not convert to \(format.uppercased())" : detail
    }

    /// Renders rich or plain text into a paginated US Letter PDF using Core Text.
    nonisolated static func writeTextPDF(_ attributed: NSAttributedString, to output: URL) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(output as CFURL, mediaBox: &mediaBox, nil) else {
            throw ConversionStepError(message: "Could not write PDF")
        }
        let margin: CGFloat = 48
        let textRect = mediaBox.insetBy(dx: margin, dy: margin)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        var location = 0
        let total = attributed.length
        if total == 0 {
            context.beginPDFPage(nil)
            context.endPDFPage()
            context.closePDF()
            return
        }
        var pages = 0
        while location < total {
            context.beginPDFPage(nil)
            let path = CGPath(rect: textRect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path, nil)
            CTFrameDraw(frame, context)
            let visible = CTFrameGetVisibleStringRange(frame)
            context.endPDFPage()
            pages += 1
            if visible.length <= 0 { break }
            location += visible.length
            if pages > 400 { break }
        }
        context.closePDF()
        guard pages > 0 else {
            throw ConversionStepError(message: "Could not write PDF")
        }
    }

    // MARK: Audio

    nonisolated static func convertAudio(source: URL, output: URL, target: ConversionTarget,
                                         kind: ConversionSourceKind) throws {
        switch kind {
        case .audio:
            try afconvert(source: source, output: output, target: target)
        case .video:
            if target == .m4a {
                try exportVideo(source: source, output: output, fileType: .m4a, preset: AVAssetExportPresetAppleM4A)
            } else {
                throw ConversionStepError(message: "Use M4A to extract audio from a video")
            }
        default:
            throw ConversionStepError(message: "Not an audio file")
        }
    }

    nonisolated static func afconvert(source: URL, output: URL, target: ConversionTarget) throws {
        let args: [String]
        switch target {
        case .m4a:
            args = [source.path, output.path, "-f", "m4af", "-d", "aac", "-b", "256000"]
        case .wav:
            args = [source.path, output.path, "-f", "WAVE", "-d", "LEI16"]
        case .aiff:
            args = [source.path, output.path, "-f", "AIFF", "-d", "BEI16"]
        default:
            throw ConversionStepError(message: "Unsupported audio target")
        }
        let result = runProcess("/usr/bin/afconvert", args)
        guard result.status == 0 else {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ConversionStepError(message: detail.isEmpty ? "Could not convert audio" : detail)
        }
    }

    // MARK: Video

    nonisolated static func convertVideo(source: URL, output: URL, target: ConversionTarget,
                                         kind: ConversionSourceKind) throws {
        guard kind == .video else {
            throw ConversionStepError(message: "Not a video")
        }
        let fileType: AVFileType
        switch target {
        case .mp4: fileType = .mp4
        case .mov: fileType = .mov
        case .m4v: fileType = .m4v
        default:
            throw ConversionStepError(message: "Unsupported video target")
        }
        try exportVideo(source: source, output: output, fileType: fileType,
                        preset: AVAssetExportPresetHighestQuality)
    }

    nonisolated static func exportVideo(source: URL, output: URL, fileType: AVFileType,
                                        preset: String) throws {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ConversionStepError(message: "Could not prepare video")
        }
        guard session.supportedFileTypes.contains(fileType) else {
            throw ConversionStepError(message: "This video can't be exported to that format")
        }
        session.outputURL = output
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = true

        let semaphore = DispatchSemaphore(value: 0)
        session.exportAsynchronously {
            semaphore.signal()
        }
        semaphore.wait()
        if session.status != .completed {
            let detail = session.error?.localizedDescription
            try? FileManager.default.removeItem(at: output)
            throw ConversionStepError(message: detail ?? "Video conversion failed")
        }
    }

    // MARK: Process + paths

    nonisolated static func runProcess(_ executable: String, _ arguments: [String]) -> (status: Int32, stderr: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        task.standardOutput = outPipe
        task.standardError = errPipe
        do {
            try task.run()
            task.waitUntilExit()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8) ?? ""
            return (task.terminationStatus, errText)
        } catch {
            return (1, error.localizedDescription)
        }
    }

    nonisolated static func writableDirectory(preferred: URL) -> URL {
        let fm = FileManager.default
        if fm.isWritableFile(atPath: preferred.path) { return preferred }
        let fallback = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Allie/Converted", isDirectory: true)
            ?? fm.temporaryDirectory.appendingPathComponent("AllieConverted", isDirectory: true)
        try? fm.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }

    nonisolated static func uniqueDestinationURL(in directory: URL, baseName: String, ext: String) -> URL {
        let fm = FileManager.default
        let clean = baseName.isEmpty ? "Converted" : baseName
        for index in 1...999 {
            let suffix = index == 1 ? "" : " \(index)"
            let name = ext.isEmpty ? "\(clean)\(suffix)" : "\(clean)\(suffix).\(ext)"
            let candidate = directory.appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
        }
        let name = ext.isEmpty ? "\(clean)-\(UUID().uuidString)" : "\(clean)-\(UUID().uuidString).\(ext)"
        return directory.appendingPathComponent(name)
    }
}
