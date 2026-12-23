import AppKit
import Combine
import CoreGraphics
import Foundation
import SwiftUI

/// Clipboard kinds exposed by Vela. All captured items remain stored by
/// `ClipboardStore`; this enum is only the view-facing classification.
enum ClipboardType: String, Codable, CaseIterable, Sendable {
    case text
    case image
    case file
    case url
    case color
    case object
}

struct ClipboardTag: Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var colorHex: String

    var color: Color {
        let value = colorHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        let number = UInt64(value, radix: 16) ?? 0x8A8A8A
        return Color(.sRGB,
                     red: Double((number >> 16) & 0xFF) / 255,
                     green: Double((number >> 8) & 0xFF) / 255,
                     blue: Double(number & 0xFF) / 255,
                     opacity: 1)
    }
}

struct ClipboardItem: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var type: ClipboardType
    var content: String?
    var imageData: Data?
    var imageFilePath: String?
    var date: Date
    var sourceApp: String?
    var sourceAppBundleID: String?
    var isFavorite: Bool
    var isPinned: Bool
    var isConcealed: Bool
    var customTitle: String?
    var tagId: UUID?
    var rtfData: Data?
    var pasteboardData: [String: Data]?
    var ocrText: String?
    var contentRevision: Int

    init(
        id: UUID = UUID(), type: ClipboardType, content: String? = nil,
        imageData: Data? = nil, imageFilePath: String? = nil, date: Date = Date(),
        sourceApp: String? = nil, sourceAppBundleID: String? = nil,
        isFavorite: Bool = false, isPinned: Bool = false, isConcealed: Bool = false,
        customTitle: String? = nil, tagId: UUID? = nil, rtfData: Data? = nil,
        pasteboardData: [String: Data]? = nil, ocrText: String? = nil,
        contentRevision: Int = 0
    ) {
        self.id = id
        self.type = type
        self.content = content
        self.imageData = imageData
        self.imageFilePath = imageFilePath
        self.date = date
        self.sourceApp = sourceApp
        self.sourceAppBundleID = sourceAppBundleID
        self.isFavorite = isFavorite
        self.isPinned = isPinned
        self.isConcealed = isConcealed
        self.customTitle = customTitle
        self.tagId = tagId
        self.rtfData = rtfData
        self.pasteboardData = pasteboardData
        self.ocrText = ocrText
        self.contentRevision = contentRevision
    }

    enum CodingKeys: String, CodingKey {
        case id, type, content, imageData, imageFilePath, date, sourceApp, sourceAppBundleID
        case isFavorite, isPinned, isConcealed, customTitle, tagId, rtfData, pasteboardData
        case ocrText, contentRevision
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        type = try values.decode(ClipboardType.self, forKey: .type)
        content = try values.decodeIfPresent(String.self, forKey: .content)
        imageData = try values.decodeIfPresent(Data.self, forKey: .imageData)
        imageFilePath = try values.decodeIfPresent(String.self, forKey: .imageFilePath)
        date = try values.decodeIfPresent(Date.self, forKey: .date) ?? .distantPast
        sourceApp = try values.decodeIfPresent(String.self, forKey: .sourceApp)
        sourceAppBundleID = try values.decodeIfPresent(String.self, forKey: .sourceAppBundleID)
        isFavorite = try values.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        isPinned = try values.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        isConcealed = try values.decodeIfPresent(Bool.self, forKey: .isConcealed) ?? false
        customTitle = try values.decodeIfPresent(String.self, forKey: .customTitle)
        tagId = try values.decodeIfPresent(UUID.self, forKey: .tagId)
        rtfData = try values.decodeIfPresent(Data.self, forKey: .rtfData)
        pasteboardData = try values.decodeIfPresent([String: Data].self, forKey: .pasteboardData)
        ocrText = try values.decodeIfPresent(String.self, forKey: .ocrText)
        contentRevision = try values.decodeIfPresent(Int.self, forKey: .contentRevision) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(type, forKey: .type)
        try values.encodeIfPresent(content, forKey: .content)
        try values.encodeIfPresent(imageData, forKey: .imageData)
        try values.encodeIfPresent(imageFilePath, forKey: .imageFilePath)
        try values.encode(date, forKey: .date)
        try values.encodeIfPresent(sourceApp, forKey: .sourceApp)
        try values.encodeIfPresent(sourceAppBundleID, forKey: .sourceAppBundleID)
        try values.encode(isFavorite, forKey: .isFavorite)
        try values.encode(isPinned, forKey: .isPinned)
        try values.encode(isConcealed, forKey: .isConcealed)
        try values.encodeIfPresent(customTitle, forKey: .customTitle)
        try values.encodeIfPresent(tagId, forKey: .tagId)
        try values.encodeIfPresent(rtfData, forKey: .rtfData)
        try values.encodeIfPresent(pasteboardData, forKey: .pasteboardData)
        try values.encodeIfPresent(ocrText, forKey: .ocrText)
        try values.encode(contentRevision, forKey: .contentRevision)
    }

    var title: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        switch type {
        case .text: return content?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50).description ?? "Text"
        case .image: return "Image"
        case .file: return content.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "File"
        case .url: return content ?? "Link"
        case .color: return "Color"
        case .object: return "Copied item"
        }
    }

    @MainActor
    func getImageFileURL() -> URL? {
        guard type == .image else { return nil }
        let directory = ClipboardManager.shared.imagesDirectory
        if let imageFilePath {
            let candidate = directory.appendingPathComponent(imageFilePath).standardizedFileURL
            guard candidate.path.hasPrefix(directory.standardizedFileURL.path + "/") else { return nil }
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        guard let imageData, !imageData.isEmpty else { return nil }
        let destination = directory.appendingPathComponent("\(id.uuidString).png")
        if !FileManager.default.fileExists(atPath: destination.path) {
            try? imageData.write(to: destination, options: .atomic)
        }
        return FileManager.default.fileExists(atPath: destination.path) ? destination : nil
    }

    @MainActor
    func loadImageData() -> Data? {
        if let imageData { return imageData }
        guard let url = getImageFileURL() else { return nil }
        return try? Data(contentsOf: url)
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static func == (lhs: ClipboardItem, rhs: ClipboardItem) -> Bool {
        lhs.id == rhs.id && lhs.contentRevision == rhs.contentRevision
            && lhs.isPinned == rhs.isPinned && lhs.isFavorite == rhs.isFavorite
            && lhs.isConcealed == rhs.isConcealed && lhs.customTitle == rhs.customTitle
            && lhs.tagId == rhs.tagId
    }
}

enum ClipboardImportReader {
    struct Batch {
        var items: [ClipboardItem] = []
        var unsupported = 0
        var privacy = 0
    }

    enum ImportError: LocalizedError {
        case invalidArchive
        case corruptExport

        var errorDescription: String? {
            switch self {
            case .invalidArchive: "The clipboard archive is invalid or unsupported."
            case .corruptExport: "The export file is corrupt or incomplete."
            }
        }
    }

    static func raycastClipboard(in root: URL) throws -> Batch? {
        let candidate = root.appendingPathComponent("clipboard.json")
        guard FileManager.default.fileExists(atPath: candidate.path) else { return nil }
        return Batch()
    }
}

@MainActor
final class ClipboardManager: ObservableObject {
    static let shared = ClipboardManager()

    nonisolated static var isFeatureEnabled: Bool {
        UserDefaults.standard.object(forKey: "allie.clipboard.capture") as? Bool ?? true
    }

    nonisolated static var pinnedBeforeFavorites: Bool {
        UserDefaults.standard.object(forKey: "allie.clipboard.pinnedBeforeFavorites") as? Bool ?? true
    }

    var isEnabled: Bool {
        get { store.isCapturing }
        set { store.setCaptureEnabled(newValue) }
    }

    var retentionDays: Int {
        get { UserDefaults.standard.object(forKey: AppPreferenceKey.clipboardRetentionDays) as? Int ?? 30 }
        set { UserDefaults.standard.set(max(1, newValue), forKey: AppPreferenceKey.clipboardRetentionDays) }
    }

    @Published private(set) var history: [ClipboardItem] = []
    @Published private(set) var tags: [ClipboardTag] = []
    @Published private(set) var isSafeToExportForSync = true
    private let store: ClipboardStore
    private var observer: NSObjectProtocol?
    private let tagsKey = "allie.clipboard.tags"

    var imagesDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Allie/Clipboard/Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    var unkeptHistoryCount: Int {
        history.filter { !$0.isPinned && !$0.isFavorite && $0.tagId == nil }.count
    }

    private init() {
        self.store = ClipboardStore.shared
        restoreTags()
        refreshHistory()
        observer = NotificationCenter.default.addObserver(
            forName: ClipboardStore.historyDidChange, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshHistory() }
        }
    }

    func bootstrapIfNeeded() { store.startMonitoring() }
    func awaitPersistedHistoryRestoredForSync() async { refreshHistory() }
    func markSelfInitiatedPasteboardWrite() { store.markSelfInitiatedPasteboardWrite() }
    func holdCaptureForSelfInitiatedCopy(for duration: TimeInterval) {
        store.holdCaptureForSelfInitiatedCopy(for: duration)
    }
    func endSelfInitiatedCopyHold() { store.endSelfInitiatedCopyHold() }

    func getTag(by id: UUID?) -> ClipboardTag? {
        guard let id else { return nil }
        return tags.first { $0.id == id }
    }

    func setPinned(_ pinned: Bool, ids: Set<UUID>) {
        store.setPinned(pinned, ids: ids)
    }

    func unpinAsNewest(_ item: ClipboardItem) { store.unpinAsNewest(item.id) }
    func delete(ids: Set<UUID>) { store.delete(ids: ids) }
    func clearHistoryExceptKept() { store.clearUnpinned() }

    func rename(item: ClipboardItem, to title: String) {
        store.rename(item.id, to: title)
    }

    func toggleFavorite(_ item: ClipboardItem) { store.toggleFavorite(item.id) }

    func assignTag(_ tag: ClipboardTag, to item: ClipboardItem) {
        store.assignTag(tag.id.uuidString, to: item.id)
    }

    func removeTagFromItem(_ item: ClipboardItem) { store.assignTag(nil, to: item.id) }

    func paste(item: ClipboardItem) { paste(items: [item]) }

    func paste(items: [ClipboardItem], unformatted: Bool = false) {
        guard !items.isEmpty, items.allSatisfy({ !$0.isConcealed }) else { return }
        ClipboardWindowItemIO.copy(items, unformatted: unformatted)
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    @discardableResult
    func addGeneratedImageToHistory(_ data: Data, basedOn item: ClipboardItem? = nil) -> ClipboardItem? {
        guard !data.isEmpty, data.count <= 8_000_000 else { return nil }
        let entry = ClipboardEntry(
            id: UUID(), createdAt: Date(), kind: .image, text: "", imageData: data,
            sourceApp: item?.sourceApp ?? "Allie", sourceAppBundleID: item?.sourceAppBundleID,
            isPinned: false, isFavorite: false, isConcealed: false
        )
        guard store.importEntry(entry) else { return nil }
        return history.first { $0.id == entry.id }
    }

    @discardableResult
    func importHistory(_ batch: ClipboardImportReader.Batch) -> ImportSummary {
        var summary = ImportSummary()
        summary.unsupported = max(0, batch.unsupported)
        summary.privacy = max(0, batch.privacy)
        for item in batch.items {
            guard !item.isConcealed else { summary.privacy += 1; continue }
            guard let entry = Self.entry(from: item),
                  (entry.text.utf8.count <= 1_000_000), (entry.imageData?.count ?? 0) <= 4_000_000 else {
                summary.unsupported += 1
                continue
            }
            if store.importEntry(entry) { summary.imported += 1 } else { summary.duplicates += 1 }
        }
        return summary
    }

    struct ImportSummary {
        var imported = 0
        var duplicates = 0
        var privacy = 0
        var limited = 0
        var unsupported = 0
    }

    private func refreshHistory() {
        history = store.displayedEntries.map(Self.item(from:))
    }

    private func restoreTags() {
        if let data = UserDefaults.standard.data(forKey: tagsKey),
           let saved = try? JSONDecoder().decode([SavedTag].self, from: data) {
            tags = saved.map { ClipboardTag(id: $0.id, name: $0.name, colorHex: $0.colorHex) }
            return
        }
        tags = [
            ClipboardTag(id: UUID(uuidString: "F1100000-0000-4000-8000-000000000001")!, name: "Work", colorHex: "75A7FF"),
            ClipboardTag(id: UUID(uuidString: "F1100000-0000-4000-8000-000000000002")!, name: "Personal", colorHex: "C38BFF"),
            ClipboardTag(id: UUID(uuidString: "F1100000-0000-4000-8000-000000000003")!, name: "Ideas", colorHex: "F2B95F")
        ]
        saveTags()
    }

    private func saveTags() {
        let saved = tags.map { SavedTag(id: $0.id, name: $0.name, colorHex: $0.colorHex) }
        guard let data = try? JSONEncoder().encode(saved) else { return }
        UserDefaults.standard.set(data, forKey: tagsKey)
    }

    private struct SavedTag: Codable {
        var id: UUID
        var name: String
        var colorHex: String
    }

    private static func item(from entry: ClipboardEntry) -> ClipboardItem {
        ClipboardItem(
            id: entry.id, type: itemType(for: entry.kind), content: entry.text,
            imageData: entry.imageData, imageFilePath: entry.imageFilePath,
            date: entry.createdAt, sourceApp: entry.sourceApp,
            sourceAppBundleID: entry.sourceAppBundleID, isFavorite: entry.isFavorite,
            isPinned: entry.isPinned, isConcealed: entry.isConcealed,
            customTitle: entry.customTitle, tagId: entry.tagID.flatMap(UUID.init(uuidString:)),
            rtfData: entry.rtfData, pasteboardData: entry.pasteboardData,
            ocrText: entry.ocrText, contentRevision: entry.contentRevision
        )
    }

    private static func entry(from item: ClipboardItem) -> ClipboardEntry? {
        guard item.type != .object || item.pasteboardData?.isEmpty == false else { return nil }
        let kind: ClipboardKind
        switch item.type {
        case .image: kind = .image
        case .file: kind = .files
        case .url: kind = .link
        case .color: kind = .color
        case .text, .object: kind = .text
        }
        return ClipboardEntry(
            id: item.id, createdAt: item.date, kind: kind, text: item.content ?? "",
            imageData: item.imageData, sourceApp: item.sourceApp,
            sourceAppBundleID: item.sourceAppBundleID, isPinned: item.isPinned,
            isFavorite: item.isFavorite, isConcealed: item.isConcealed,
            customTitle: item.customTitle, tagID: item.tagId?.uuidString,
            rtfData: item.rtfData, pasteboardData: item.pasteboardData,
            ocrText: item.ocrText, imageFilePath: item.imageFilePath,
            contentRevision: item.contentRevision
        )
    }

    private static func itemType(for kind: ClipboardKind) -> ClipboardType {
        switch kind {
        case .image: .image
        case .files: .file
        case .link: .url
        case .color: .color
        case .code, .work, .ideas, .email, .phone, .text: .text
        }
    }
}

@MainActor
enum ClipboardWindowItemIO {
    static func copy(_ items: [ClipboardItem], unformatted: Bool = false) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        if unformatted {
            let strings = items.compactMap(\.content).filter { !$0.isEmpty }
            if !strings.isEmpty { pasteboard.setString(strings.joined(separator: "\n"), forType: .string) }
            ClipboardManager.shared.markSelfInitiatedPasteboardWrite()
            return
        }

        if items.count > 1 && items.allSatisfy({ $0.type == .text || $0.type == .url || $0.type == .color }) {
            let strings = items.compactMap(\.content).filter { !$0.isEmpty }
            pasteboard.setString(strings.joined(separator: "\n"), forType: .string)
        } else if items.allSatisfy({ $0.type == .file }) {
            let urls = items.compactMap(\.content).map { URL(fileURLWithPath: $0) }
            pasteboard.writeObjects(urls as [NSURL])
        } else if items.count == 1, let item = items.first {
            write(item, to: pasteboard)
        } else {
            let nativeItems = items.map(nativeItem)
            pasteboard.writeObjects(nativeItems)
        }
        ClipboardManager.shared.markSelfInitiatedPasteboardWrite()
    }

    private static func write(_ item: ClipboardItem, to pasteboard: NSPasteboard) {
        if item.type == .file, let path = item.content {
            pasteboard.writeObjects([URL(fileURLWithPath: path) as NSURL])
            return
        }
        if let data = item.pasteboardData, !data.isEmpty {
            let value = nativeItem(item)
            pasteboard.writeObjects([value])
            return
        }
        switch item.type {
        case .image:
            if let data = item.loadImageData(), let image = NSImage(data: data) { pasteboard.writeObjects([image]) }
        case .text, .url, .color, .object:
            if let rtf = item.rtfData { pasteboard.setData(rtf, forType: .rtf) }
            pasteboard.setString(item.content ?? "", forType: .string)
        case .file:
            break
        }
    }

    private static func nativeItem(_ item: ClipboardItem) -> NSPasteboardItem {
        let result = NSPasteboardItem()
        for (rawType, data) in item.pasteboardData ?? [:] {
            result.setData(data, forType: NSPasteboard.PasteboardType(rawType))
        }
        if let rtf = item.rtfData { result.setData(rtf, forType: .rtf) }
        if item.type == .image, let data = item.loadImageData() { result.setData(data, forType: .tiff) }
        if let text = item.content, !text.isEmpty { result.setString(text, forType: .string) }
        return result
    }
}
