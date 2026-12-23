import AppKit
import Observation
import SwiftUI

enum ClipboardKind: String, Codable, CaseIterable, Identifiable {
    case color, link, image, code, work, ideas, email, phone, files, text
    var id: String { rawValue }
    var label: String {
        switch self {
        case .color: "Color"
        case .link: "Link"
        case .email: "Email"
        case .code: "Code"
        case .phone: "Phone"
        case .image: "Image"
        case .files: "Files"
        case .work: "Work"
        case .ideas: "Ideas"
        case .text: "Text"
        }
    }
    var symbol: String {
        switch self {
        case .color: "paintpalette.fill"
        case .link: "link"
        case .email: "envelope"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .phone: "phone"
        case .image: "photo"
        case .files: "doc.on.doc"
        case .work: "circle.fill"
        case .ideas: "circle.fill"
        case .text: "text.alignleft"
        }
    }
}

struct ClipboardEntry: Identifiable, Codable, Equatable {
    var id: UUID
    var createdAt: Date
    var kind: ClipboardKind
    var text: String
    var imageData: Data?
    var sourceApp: String?
    var sourceAppBundleID: String?
    var isPinned: Bool
    var isFavorite: Bool
    var isConcealed: Bool
    var customTitle: String?
    var tagID: String?
    var rtfData: Data?
    var pasteboardData: [String: Data]?
    var ocrText: String?
    var imageFilePath: String?
    var contentRevision: Int

    enum CodingKeys: String, CodingKey {
        case id, createdAt, kind, text, imageData, sourceApp, sourceAppBundleID
        case isPinned, isFavorite, isConcealed, customTitle, tagID, rtfData
        case pasteboardData, ocrText, imageFilePath, contentRevision
    }

    init(
        id: UUID, createdAt: Date, kind: ClipboardKind, text: String,
        imageData: Data? = nil, sourceApp: String? = nil, sourceAppBundleID: String? = nil,
        isPinned: Bool = false, isFavorite: Bool = false, isConcealed: Bool = false,
        customTitle: String? = nil, tagID: String? = nil, rtfData: Data? = nil,
        pasteboardData: [String: Data]? = nil, ocrText: String? = nil,
        imageFilePath: String? = nil, contentRevision: Int = 0
    ) {
        self.id = id
        self.createdAt = createdAt
        self.kind = kind
        self.text = text
        self.imageData = imageData
        self.sourceApp = sourceApp
        self.sourceAppBundleID = sourceAppBundleID
        self.isPinned = isPinned
        self.isFavorite = isFavorite
        self.isConcealed = isConcealed
        self.customTitle = customTitle
        self.tagID = tagID
        self.rtfData = rtfData
        self.pasteboardData = pasteboardData
        self.ocrText = ocrText
        self.imageFilePath = imageFilePath
        self.contentRevision = contentRevision
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        kind = try values.decode(ClipboardKind.self, forKey: .kind)
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
        imageData = try values.decodeIfPresent(Data.self, forKey: .imageData)
        sourceApp = try values.decodeIfPresent(String.self, forKey: .sourceApp)
        sourceAppBundleID = try values.decodeIfPresent(String.self, forKey: .sourceAppBundleID)
        isPinned = try values.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        isFavorite = try values.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        isConcealed = try values.decodeIfPresent(Bool.self, forKey: .isConcealed) ?? false
        customTitle = try values.decodeIfPresent(String.self, forKey: .customTitle)
        tagID = try values.decodeIfPresent(String.self, forKey: .tagID)
        rtfData = try values.decodeIfPresent(Data.self, forKey: .rtfData)
        pasteboardData = try values.decodeIfPresent([String: Data].self, forKey: .pasteboardData)
        ocrText = try values.decodeIfPresent(String.self, forKey: .ocrText)
        imageFilePath = try values.decodeIfPresent(String.self, forKey: .imageFilePath)
        contentRevision = try values.decodeIfPresent(Int.self, forKey: .contentRevision) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(createdAt, forKey: .createdAt)
        try values.encode(kind, forKey: .kind)
        try values.encode(text, forKey: .text)
        try values.encodeIfPresent(imageData, forKey: .imageData)
        try values.encodeIfPresent(sourceApp, forKey: .sourceApp)
        try values.encodeIfPresent(sourceAppBundleID, forKey: .sourceAppBundleID)
        try values.encode(isPinned, forKey: .isPinned)
        try values.encode(isFavorite, forKey: .isFavorite)
        try values.encode(isConcealed, forKey: .isConcealed)
        try values.encodeIfPresent(customTitle, forKey: .customTitle)
        try values.encodeIfPresent(tagID, forKey: .tagID)
        try values.encodeIfPresent(rtfData, forKey: .rtfData)
        try values.encodeIfPresent(pasteboardData, forKey: .pasteboardData)
        try values.encodeIfPresent(ocrText, forKey: .ocrText)
        try values.encodeIfPresent(imageFilePath, forKey: .imageFilePath)
        try values.encode(contentRevision, forKey: .contentRevision)
    }

    var preview: String {
        if isConcealed { return "Sensitive content" }
        if let customTitle, !customTitle.isEmpty { return customTitle }
        if kind == .image { return "Copied image" }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.label : text
    }
}

@MainActor
@Observable
final class ClipboardStore {
    static let historyDidChange = Notification.Name("allie.clipboard.historyDidChange")
    static let shared = ClipboardStore()
    static let maximumItems = 100
    private(set) var entries: [ClipboardEntry] = []
    private(set) var isCapturing = UserDefaults.standard.object(forKey: "allie.clipboard.capture") as? Bool ?? true
    @ObservationIgnored private var poller: Timer?
    @ObservationIgnored private var monitoringStarted = false
    private var lastChangeCount = NSPasteboard.general.changeCount
    /// A short window around Vela's synthetic ⌘C. The temporary selection and
    /// the clipboard restored immediately afterward are both user data, so
    /// neither should enter history or sync as a fresh clip.
    private var selfInitiatedCopyHoldUntil: Date?
    private let fileURL: URL
    private let excludedAppsDefaultsKey = "allie.clipboard.excludedAppBundleIDs"

    var latest: ClipboardEntry? { entries.first }
    var displayedEntries: [ClipboardEntry] {
        entries.sorted { lhs, rhs in
            lhs.isPinned == rhs.isPinned ? lhs.createdAt > rhs.createdAt : lhs.isPinned
        }
    }

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Allie", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        fileURL = support.appendingPathComponent("clipboard-history.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([ClipboardEntry].self, from: data) {
            entries = Array(decoded.prefix(Self.maximumItems))
        }
    }

    func startMonitoring() {
        monitoringStarted = true
        updatePolling()
    }

    func stopMonitoring() {
        monitoringStarted = false
        updatePolling()
    }

    func setCaptureEnabled(_ enabled: Bool) {
        guard isCapturing != enabled else { return }
        isCapturing = enabled
        UserDefaults.standard.set(enabled, forKey: "allie.clipboard.capture")
        updatePolling()
    }

    func markSelfInitiatedPasteboardWrite() {
        lastChangeCount = NSPasteboard.general.changeCount
    }

    func holdCaptureForSelfInitiatedCopy(for duration: TimeInterval) {
        selfInitiatedCopyHoldUntil = Date().addingTimeInterval(max(0, duration))
        lastChangeCount = NSPasteboard.general.changeCount
    }

    func endSelfInitiatedCopyHold() {
        selfInitiatedCopyHoldUntil = nil
        // The clipboard is restored by the caller before ending the hold.
        // Advancing the baseline also covers a complete copy/restore between
        // two timer ticks, where polling never observed the temporary value.
        lastChangeCount = NSPasteboard.general.changeCount
    }

    private func updatePolling() {
        guard monitoringStarted && isCapturing else {
            poller?.invalidate()
            poller = nil
            return
        }
        guard poller == nil else { return }
        lastChangeCount = NSPasteboard.general.changeCount
        let timer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollPasteboard() }
        }
        timer.tolerance = 0.5
        poller = timer
    }

    func copy(_ entry: ClipboardEntry) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let native = entry.pasteboardData, !native.isEmpty {
            let item = NSPasteboardItem()
            for (rawType, data) in native {
                item.setData(data, forType: NSPasteboard.PasteboardType(rawType))
            }
            if let rtf = entry.rtfData { item.setData(rtf, forType: .rtf) }
            if let imageData = entry.imageData { item.setData(imageData, forType: .tiff) }
            if !entry.text.isEmpty { item.setString(entry.text, forType: .string) }
            pasteboard.writeObjects([item])
        } else if entry.kind == .files {
            let urls = entry.text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
            pasteboard.writeObjects(urls as [NSURL])
        } else if let rtfData = entry.rtfData {
            pasteboard.setData(rtfData, forType: .rtf)
            pasteboard.setString(entry.text, forType: .string)
        } else if let imageData = entry.imageData, let image = NSImage(data: imageData) {
            pasteboard.writeObjects([image])
        } else {
            pasteboard.setString(entry.text, forType: .string)
        }
        lastChangeCount = pasteboard.changeCount
    }

    func togglePin(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isPinned.toggle()
        entries[index].contentRevision &+= 1
        persist()
    }

    func setPinned(_ pinned: Bool, ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        var changed = false
        for index in entries.indices where ids.contains(entries[index].id) && entries[index].isPinned != pinned {
            entries[index].isPinned = pinned
            entries[index].contentRevision &+= 1
            changed = true
        }
        if changed { persist() }
    }

    func unpinAsNewest(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].isPinned else { return }
        entries[index].isPinned = false
        entries[index].createdAt = Date()
        entries[index].contentRevision &+= 1
        entries.sort { $0.createdAt > $1.createdAt }
        persist()
    }

    func toggleFavorite(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isFavorite.toggle()
        entries[index].contentRevision &+= 1
        persist()
    }

    func rename(_ id: UUID, to title: String?) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        entries[index].customTitle = title?.isEmpty == true ? nil : title
        entries[index].contentRevision &+= 1
        persist()
    }

    func assignTag(_ tagID: String?, to id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].tagID != tagID else { return }
        entries[index].tagID = tagID
        entries[index].contentRevision &+= 1
        persist()
    }

    func delete(_ id: UUID) {
        entries.removeAll { $0.id == id }
        persist()
    }

    func delete(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        entries.removeAll { ids.contains($0.id) }
        persist()
    }

    func clearUnpinned() {
        entries.removeAll { !$0.isPinned && !$0.isFavorite && $0.tagID == nil }
        persist()
    }

    @discardableResult
    func importEntry(_ entry: ClipboardEntry) -> Bool {
        guard entry.text.utf8.count <= 1_000_000,
              (entry.imageData?.count ?? 0) <= 4_000_000,
              !entries.contains(where: { $0.id == entry.id || ($0.kind == entry.kind && $0.text == entry.text && $0.imageData == entry.imageData) }) else {
            return false
        }
        entries.insert(entry, at: 0)
        trimHistory()
        persist()
        return entries.contains(where: { $0.id == entry.id })
    }

    private func pollPasteboard() {
        guard isCapturing && monitoringStarted else { return }
        let pasteboard = NSPasteboard.general
        if let holdUntil = selfInitiatedCopyHoldUntil {
            if Date() < holdUntil {
                lastChangeCount = pasteboard.changeCount
                return
            }
            selfInitiatedCopyHoldUntil = nil
            lastChangeCount = pasteboard.changeCount
            return
        }
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount
        guard isCapturing else { return }

        let frontmostApp = NSWorkspace.shared.frontmostApplication
        let bundleID = frontmostApp?.bundleIdentifier
        let excluded = UserDefaults.standard.stringArray(forKey: excludedAppsDefaultsKey) ?? []
        guard bundleID.map({ !excluded.contains($0) }) ?? true else { return }
        let concealed = pasteboard.availableType(from: [NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")]) != nil
        guard !concealed || !(UserDefaults.standard.object(forKey: "allie.clipboard.skipConcealed") as? Bool ?? true) else { return }
        let app = frontmostApp?.localizedName
        let native = Self.captureNativeData(from: pasteboard)
        if let text = pasteboard.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            insert(text: text, source: app, sourceBundleID: bundleID, concealed: concealed, rtfData: pasteboard.data(forType: .rtf), nativeData: native)
        } else if let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            insert(text: files.map(\.path).joined(separator: "\n"), kind: .files, source: app, sourceBundleID: bundleID, concealed: concealed)
        } else if let data = pasteboard.data(forType: .tiff), data.count <= 2_000_000 {
            insert(text: "", kind: .image, imageData: data, source: app, sourceBundleID: bundleID, concealed: concealed, nativeData: native)
        }
    }

    private func insert(text: String, kind: ClipboardKind? = nil, imageData: Data? = nil, source: String?, sourceBundleID: String? = nil, concealed: Bool = false, rtfData: Data? = nil, nativeData: [String: Data]? = nil) {
        guard !entries.contains(where: { $0.text == text && $0.imageData == imageData }) else { return }
        let value = ClipboardEntry(id: UUID(), createdAt: Date(), kind: kind ?? Self.classify(text),
                                   text: text, imageData: imageData, sourceApp: source,
                                   sourceAppBundleID: sourceBundleID, isPinned: false,
                                   isConcealed: concealed, rtfData: rtfData, pasteboardData: nativeData)
        entries.insert(value, at: 0)
        trimHistory()
        persist()
    }

    private func trimHistory() {
        while entries.count > Self.maximumItems,
              let index = entries.lastIndex(where: { !$0.isPinned && !$0.isFavorite && $0.tagID == nil }) {
            entries.remove(at: index)
        }
    }

    private static func captureNativeData(from pasteboard: NSPasteboard) -> [String: Data]? {
        let forbidden = Set([NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType").rawValue])
        var result: [String: Data] = [:]
        var size = 0
        for type in pasteboard.types ?? [] where !forbidden.contains(type.rawValue) {
            guard let data = pasteboard.data(forType: type), data.count <= 1_000_000,
                  size + data.count <= 4_000_000 else { continue }
            result[type.rawValue] = data
            size += data.count
        }
        return result.isEmpty ? nil : result
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
        NotificationCenter.default.post(name: Self.historyDidChange, object: self)
    }

    private static func classify(_ text: String) -> ClipboardKind {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.range(of: #"^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6})$"#, options: .regularExpression) != nil { return .color }
        if value.range(of: #"(?i)^[\w.+-]+@[\w.-]+\.[a-z]{2,}$"#, options: .regularExpression) != nil { return .email }
        if let url = URL(string: value), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) { return .link }
        if value.range(of: #"(?m)(\{\s*$|;\s*$|^\s*(func|class|struct|import|const|let|var|def|function)\b|</?[A-Za-z][^>]*>)"#, options: .regularExpression) != nil { return .code }
        if value.range(of: #"^\+?[0-9][0-9 ()-]{7,}$"#, options: .regularExpression) != nil { return .phone }
        return .text
    }
}

struct ClipboardFeatureView: View {
    @Environment(\.islandPageActive) private var isPageActive
    @State private var store = ClipboardStore.shared
    @State private var kind: ClipboardKind?
    @State private var copiedID: UUID?
    @State private var hoveredID: UUID?

    private let categories: [(ClipboardKind?, String, String)] = [
        (nil, "Clipboard", "clipboard"),
        (.color, "Colors", "paintpalette.fill"),
        (.link, "Links", "link"),
        (.image, "Images", "photo.fill"),
        (.code, "Code", "chevron.left.forwardslash.chevron.right"),
        (.work, "Work", "circle.fill"),
        (.ideas, "Ideas", "bolt.fill"),
    ]

    private var entries: [ClipboardEntry] {
        store.displayedEntries.filter { entry in
            kind == nil || entry.kind == kind
        }
    }

    var body: some View {
        let reduced = ReduceMotionObserver.shared.isReduced
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.card) {
            header
            if entries.isEmpty {
                emptyState
                    .layoutDebugProbe("clipboard-empty", color: .orange)
            } else {
                WheelStepScrollView(ids: entries.map(\.id), regionID: "clipboard-cards",
                                    spacing: DesignTokens.Spacing.card,
                                    fillsCrossAxis: false) { id in
                    if let entry = entries.first(where: { $0.id == id }) {
                        clipboardCard(entry)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: DesignTokens.Size.clipboardCardHeight, alignment: .top)
                .layoutDebugProbe("clipboard-card-row", color: .green)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .layoutDebugProbe("clipboard-content", color: .cyan)
        .onAppear {
            store.startMonitoring()
        }
        .animation(reduced ? nil : Motion.open, value: kind)
    }

    private var header: some View {
        WheelStepScrollView(ids: Array(categories.indices), regionID: "clipboard-pills", spacing: 8,
                            selectedID: categories.firstIndex(where: { $0.0 == kind }) ?? 0,
                            trailingContentMargin: 18, fadesTrailingEdge: true,
                            fillsCrossAxis: false) { index in
            let cat = categories[index]
            categoryPill(cat.0, title: cat.1, symbol: cat.2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The tab scroller is a single row. Its fixed height keeps it from taking the page's
        // flexible height and leaving the cards stranded below it.
        .frame(height: DesignTokens.Size.clipboardPillHeight, alignment: .topLeading)
        .layoutDebugProbe("clipboard-tabs", color: .yellow)
        .layoutDebugProbe("clipboard-tab-row", color: .orange)
    }

    private func categoryPill(_ value: ClipboardKind?, title: String, symbol: String) -> some View {
        let active = kind == value
        return Button {
            withIslandAnimation(Motion.open) { kind = value }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(active ? 1 : 0.82))
                Text(title)
                    .font(DesignTokens.Fonts.pill)
                    .foregroundStyle(.white.opacity(active ? 1 : 0.82))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 14)
            .frame(height: DesignTokens.Size.clipboardPillHeight)
            .background(active ? DesignTokens.Palette.accent : DesignTokens.Palette.pill, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(active ? 0.14 : 0.05), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(CushionButtonStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var emptyState: some View {
        Group {
            if kind == .color {
                VStack(spacing: 8) {
                    Image(systemName: "paintpalette")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(DesignTokens.Palette.textTertiary)
                    Text("No colors yet")
                        .font(DesignTokens.Fonts.emptyTitle)
                        .foregroundStyle(DesignTokens.Palette.textPrimary)
                    Text("Copy a color value to see it here")
                        .font(DesignTokens.Fonts.emptyBody)
                        .foregroundStyle(DesignTokens.Palette.textSecondary)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "clipboard")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(DesignTokens.Palette.textTertiary)
                    Text("Nothing copied yet")
                        .font(DesignTokens.Fonts.emptyTitle)
                        .foregroundStyle(DesignTokens.Palette.textPrimary)
                    Text("Text, links, colors and images you copy will appear here.")
                        .font(DesignTokens.Fonts.emptyBody)
                        .foregroundStyle(DesignTokens.Palette.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func clipboardCard(_ entry: ClipboardEntry) -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
        return VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                cardPreview(entry)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if hoveredID == entry.id {
                    Button { copy(entry) } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.94))
                            .frame(width: 28, height: 28)
                            .background(.black.opacity(0.48), in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .help("Click to copy")
                    .accessibilityLabel("Copy item")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(10)
                }
                menuButton(entry)
                    .padding(10)
                if copiedID == entry.id {
                    Label("Copied", systemImage: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.72), in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 12)
                        .allowsHitTesting(false)
                        .transition(.scale.combined(with: .opacity))
                        .zIndex(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            footer(entry)
                .padding(.horizontal, 12)
                .padding(.bottom, 11)
                .padding(.top, 8)
        }
        .frame(width: DesignTokens.Size.clipboardCardWidth, height: DesignTokens.Size.clipboardCardHeight)
        .background {
            shape.fill(.black.opacity(0.48))
                .overlay { shape.fill(DesignTokens.Palette.card) }
        }
        .overlay(shape.strokeBorder(DesignTokens.Palette.cardBorder, lineWidth: 0.8))
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture { copy(entry) }
        .onHover { inside in hoveredID = inside ? entry.id : (hoveredID == entry.id ? nil : hoveredID) }
        .cushionHover()
        .accessibilityHint("Click to copy")
        .layoutDebugProbe("clipboard-card", color: .pink)
    }

    private func copy(_ entry: ClipboardEntry) {
        store.copy(entry)
        withIslandAnimation(Motion.contentIn) { copiedID = entry.id }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard copiedID == entry.id else { return }
            withIslandAnimation(Motion.contentOut) { copiedID = nil }
        }
    }

    private func menuButton(_ entry: ClipboardEntry) -> some View {
        Menu {
            Button("Copy") { copy(entry) }
            Button(entry.isPinned ? "Unpin" : "Pin") { store.togglePin(entry.id) }
            Divider()
            Button("Delete", role: .destructive) { store.delete(entry.id) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 28, height: 28)
                .background(.black.opacity(0.42), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Clipboard item options")
    }

    private func footer(_ entry: ClipboardEntry) -> some View {
        HStack(spacing: 6) {
            SourceAppBadge(appName: entry.sourceApp)
            Circle()
                .fill(entry.isPinned ? Color.yellow : DesignTokens.Palette.positive)
                .frame(width: 6, height: 6)
            Text(entry.kind.label)
                .font(DesignTokens.Fonts.semibold)
                .foregroundStyle(DesignTokens.Palette.textPrimary)
                .lineLimit(1)
            Text("·")
                .font(DesignTokens.Fonts.semibold)
                .foregroundStyle(DesignTokens.Palette.textTertiary)
            if isPageActive {
                TimelineView(.periodic(from: entry.createdAt, by: 30)) { context in
                    timestamp(entry, now: context.date)
                }
            } else {
                timestamp(entry, now: .now)
            }
            Spacer(minLength: 0)
            if entry.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.yellow)
            }
        }
    }

    private func timestamp(_ entry: ClipboardEntry, now: Date) -> some View {
        Text(Self.relativeTime(entry.createdAt, now: now))
            .font(DesignTokens.Fonts.secondary)
            .foregroundStyle(DesignTokens.Palette.textSecondary)
            .lineLimit(1)
    }

    private static let imageCache: NSCache<NSUUID, NSImage> = {
        let cache = NSCache<NSUUID, NSImage>()
        cache.countLimit = 40
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    private static func decodedImage(for entry: ClipboardEntry) -> NSImage? {
        guard let data = entry.imageData else { return nil }
        let key = entry.id as NSUUID
        if let cached = imageCache.object(forKey: key) { return cached }
        guard let image = NSImage(data: data) else { return nil }
        imageCache.setObject(image, forKey: key, cost: data.count)
        return image
    }

    @ViewBuilder
    private func cardPreview(_ entry: ClipboardEntry) -> some View {
        if entry.kind == .image, let nsImage = Self.decodedImage(for: entry) {
            // Full-bleed thumbnail, aspect fill.
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        } else if entry.kind == .color, let color = Color(hex: entry.text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.media, style: .continuous)
                    .fill(color)
                Text(entry.text.uppercased())
                    .font(DesignTokens.Fonts.clipboardHex)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.42), in: Capsule())
                    .padding(8)
                    .padding(.bottom, 20)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 4)
        } else if entry.kind == .link {
            VStack(spacing: 10) {
                LinkFavicon(urlString: entry.text, side: DesignTokens.Size.clipboardLinkIcon)
                Text(entry.text)
                    .font(DesignTokens.Fonts.bodyMedium)
                    .foregroundStyle(DesignTokens.Palette.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 18)
            .padding(.top, 22)
        } else {
            ScrollView(.vertical) {
                Text(entry.preview)
                    .font(entry.kind == .code ? DesignTokens.Fonts.clipboardCode : DesignTokens.Fonts.clipboardText)
                    .foregroundStyle(DesignTokens.Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.leading, 14)
                    .padding(.top, 14)
                    .padding(.trailing, 34)
                    .padding(.bottom, 6)
            }
            .defaultScrollAnchor(.top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .scrollIndicators(.visible)
        }
    }

    static func relativeTime(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "\(max(1, seconds)) sec ago" }
        if seconds < 3600 { return "\(seconds / 60) min ago" }
        if seconds < 86_400 { return "\(seconds / 3600) hr ago" }
        return "\(seconds / 86_400) d ago"
    }
}

/// The source app's icon, at 16pt, falling back to a quiet placeholder when the app isn't running.
private struct SourceAppBadge: View {
    let appName: String?

    var body: some View {
        Group {
            if let image = Self.icon(for: appName) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(.white.opacity(0.16))
                    .overlay {
                        Image(systemName: "app.dashed")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }
            }
        }
        .frame(width: DesignTokens.Size.clipboardSourceIcon, height: DesignTokens.Size.clipboardSourceIcon)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private static var iconCache: [String: NSImage] = [:]

    static func icon(for name: String?) -> NSImage? {
        guard let name, !name.isEmpty else { return nil }
        if let cached = iconCache[name] { return cached }
        let workspace = NSWorkspace.shared
        if let app = workspace.runningApplications.first(where: {
            $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame
        }), let icon = app.icon {
            iconCache[name] = icon
            return icon
        }
        if let url = workspace.urlForApplication(withBundleIdentifier: name) {
            let icon = workspace.icon(forFile: url.path)
            iconCache[name] = icon
            return icon
        }
        if let path = workspace.fullPath(forApplication: name) {
            let icon = workspace.icon(forFile: path)
            iconCache[name] = icon
            return icon
        }
        return nil
    }
}

/// A favicon-like rounded tile for link entries, tinted from the URL's host so links look distinct.
private struct LinkFavicon: View {
    let urlString: String
    let side: CGFloat

    private var host: String {
        URL(string: urlString)?.host?.replacingOccurrences(of: "www.", with: "") ?? "link"
    }

    var body: some View {
        let tint = Self.tint(for: host)
        RoundedRectangle(cornerRadius: side * 0.26, style: .continuous)
            .fill(LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.62)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                Image(systemName: "globe")
                    .font(.system(size: side * 0.46, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .overlay(RoundedRectangle(cornerRadius: side * 0.26, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.6))
            .frame(width: side, height: side)
    }

    private static func tint(for host: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.29, green: 0.36, blue: 0.95),
            Color(red: 0.36, green: 0.52, blue: 0.98),
            Color(red: 0.52, green: 0.36, blue: 0.92),
            Color(red: 0.22, green: 0.62, blue: 0.88),
            Color(red: 0.86, green: 0.38, blue: 0.36),
        ]
        let sum = host.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[sum % palette.count]
    }
}
