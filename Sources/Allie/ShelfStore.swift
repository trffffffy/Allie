import AppKit
import Observation
import QuickLookThumbnailing

struct ShelfItem: Identifiable, Codable, Hashable {
    let id: UUID
    let url: URL

    var name: String { url.lastPathComponent }
}

/// Files kept on the shelf. Holds references to the files where they are (nothing is copied), saved
/// across launches; items whose files have since been deleted or moved drop off when loaded.
@Observable
final class ShelfStore {
    private(set) var items: [ShelfItem] = []
    /// Quick Look thumbnails, filled in as they're generated.
    private(set) var thumbnails: [UUID: NSImage] = [:]
    /// Cached file size / dimension strings shown below each shelf item name.
    private(set) var metadata: [UUID: String] = [:]
    /// Items currently multi-selected on the shelf (via Command+click or selection mode).
    var selectedIDs: Set<UUID> = []

    @ObservationIgnored private let storeURL: URL?
    @ObservationIgnored private let persists: Bool

    init(persists: Bool = true) {
        self.persists = persists
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        storeURL = support?.appendingPathComponent("Allie", isDirectory: true).appendingPathComponent("shelf.json")
        if persists { load() }
    }

    var isEmpty: Bool { items.isEmpty }

    func add(_ urls: [URL]) {
        let known = Set(items.map { $0.url.standardizedFileURL })
        let fresh = urls.map(\.standardizedFileURL).filter { !known.contains($0) }
        guard !fresh.isEmpty else { return }
        let added = fresh.map { ShelfItem(id: UUID(), url: $0) }
        items.append(contentsOf: added)
        added.forEach {
            makeThumbnail(for: $0)
            loadMetadata(for: $0)
        }
        save()
    }

    func remove(_ item: ShelfItem) {
        items.removeAll { $0.id == item.id }
        thumbnails[item.id] = nil
        metadata[item.id] = nil
        selectedIDs.remove(item.id)
        save()
    }

    func clear() {
        items.removeAll()
        thumbnails.removeAll()
        metadata.removeAll()
        selectedIDs.removeAll()
        save()
    }

    func toggleSelection(_ item: ShelfItem) {
        if selectedIDs.contains(item.id) {
            selectedIDs.remove(item.id)
        } else {
            selectedIDs.insert(item.id)
        }
    }

    func clearSelection() {
        selectedIDs.removeAll()
    }

    func zipItems(_ selected: [ShelfItem], deleteSources: Bool, completion: @escaping (Bool) -> Void = { _ in }) {
        guard !selected.isEmpty else {
            completion(false)
            return
        }
        let snapshots = selected
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let destDir = Self.writableDirectory(preferred: snapshots[0].url.deletingLastPathComponent())
            let baseName = snapshots.count == 1
                ? snapshots[0].url.deletingPathExtension().lastPathComponent
                : "Archive"
            let zipURL = Self.uniqueDestinationURL(in: destDir, baseName: baseName, ext: "zip")

            let ok: Bool
            if snapshots.count == 1 {
                ok = Self.runDitto(["-c", "-k", "--sequesterRsrc", "--keepParent", snapshots[0].url.path, zipURL.path])
            } else {
                let stageDir = fm.temporaryDirectory.appendingPathComponent("allie-zip-\(UUID().uuidString)", isDirectory: true)
                defer { try? fm.removeItem(at: stageDir) }
                do {
                    try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
                    for item in snapshots {
                        let target = Self.uniqueDestinationURL(
                            in: stageDir,
                            baseName: item.url.deletingPathExtension().lastPathComponent,
                            ext: item.url.pathExtension
                        )
                        try fm.copyItem(at: item.url, to: target)
                    }
                    ok = Self.runDitto(["-c", "-k", "--sequesterRsrc", stageDir.path, zipURL.path])
                } catch {
                    ok = false
                }
            }

            DispatchQueue.main.async {
                guard ok else {
                    completion(false)
                    return
                }
                self.add([zipURL])
                if deleteSources {
                    for item in snapshots {
                        self.remove(item)
                        try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                    }
                }
                completion(true)
            }
        }
    }

    func unzipItem(_ item: ShelfItem, deleteZip: Bool, completion: @escaping (Bool) -> Void = { _ in }) {
        guard item.url.pathExtension.lowercased() == "zip" else {
            completion(false)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let destDir = Self.writableDirectory(preferred: item.url.deletingLastPathComponent())
            let stageDir = fm.temporaryDirectory.appendingPathComponent("allie-unzip-\(UUID().uuidString)", isDirectory: true)
            do {
                try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
            } catch {
                DispatchQueue.main.async { completion(false) }
                return
            }

            guard Self.runDitto(["-x", "-k", item.url.path, stageDir.path]) else {
                try? fm.removeItem(at: stageDir)
                DispatchQueue.main.async { completion(false) }
                return
            }

            var addedURLs: [URL] = []
            do {
                let rawEntries = try fm.contentsOfDirectory(
                    at: stageDir,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ).filter { $0.lastPathComponent != "__MACOSX" }

                if rawEntries.count == 1, let single = rawEntries.first {
                    let ext = single.pathExtension
                    let base = ext.isEmpty ? single.lastPathComponent : single.deletingPathExtension().lastPathComponent
                    let finalURL = Self.uniqueDestinationURL(in: destDir, baseName: base, ext: ext)
                    try fm.moveItem(at: single, to: finalURL)
                    addedURLs = [finalURL]
                    try? fm.removeItem(at: stageDir)
                } else {
                    let macOSX = stageDir.appendingPathComponent("__MACOSX")
                    if fm.fileExists(atPath: macOSX.path) { try? fm.removeItem(at: macOSX) }
                    let base = item.url.deletingPathExtension().lastPathComponent
                    let finalURL = Self.uniqueDestinationURL(in: destDir, baseName: base.isEmpty ? "Extracted" : base, ext: "")
                    try fm.moveItem(at: stageDir, to: finalURL)
                    addedURLs = [finalURL]
                }
            } catch {
                try? fm.removeItem(at: stageDir)
                DispatchQueue.main.async { completion(false) }
                return
            }

            DispatchQueue.main.async {
                self.add(addedURLs)
                if deleteZip {
                    self.remove(item)
                    try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                }
                completion(true)
            }
        }
    }

    private nonisolated static func runDitto(_ arguments: [String]) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        task.arguments = arguments
        task.standardOutput = Pipe()
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus == 0
        } catch {
            return false
        }
    }

    private nonisolated static func writableDirectory(preferred: URL) -> URL {
        let fm = FileManager.default
        if fm.isWritableFile(atPath: preferred.path) {
            return preferred
        }
        let fallback = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Allie/Archives", isDirectory: true)
            ?? fm.temporaryDirectory.appendingPathComponent("AllieArchives", isDirectory: true)
        try? fm.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }

    private nonisolated static func uniqueDestinationURL(in directory: URL, baseName: String, ext: String) -> URL {
        let fm = FileManager.default
        let cleanBase = baseName.isEmpty ? "Item" : baseName
        for index in 1...999 {
            let suffix = index == 1 ? "" : " \(index)"
            let filename = ext.isEmpty ? "\(cleanBase)\(suffix)" : "\(cleanBase)\(suffix).\(ext)"
            let candidate = directory.appendingPathComponent(filename)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        let uuidName = ext.isEmpty ? "\(cleanBase)-\(UUID().uuidString)" : "\(cleanBase)-\(UUID().uuidString).\(ext)"
        return directory.appendingPathComponent(uuidName)
    }

    // MARK: Thumbnails

    private func makeThumbnail(for item: ShelfItem) {
        thumbnails[item.id] = NSWorkspace.shared.icon(forFile: item.url.path)   // until Quick Look answers
        let side = Metrics.shelfThumb
        let request = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: side, height: side),
                                                   scale: 2, representationTypes: .all)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] thumbnail, _ in
            guard let image = thumbnail?.nsImage else { return }
            DispatchQueue.main.async {
                guard let self, self.items.contains(where: { $0.id == item.id }) else { return }
                self.thumbnails[item.id] = image
            }
        }
    }

    private func loadMetadata(for item: ShelfItem) {
        let url = item.url
        let itemID = item.id
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var parts: [String] = []
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey]),
               values.isDirectory != true,
               let size = values.fileSize {
                parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
            }
            if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
               let w = props[kCGImagePropertyPixelWidth] as? Int,
               let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 {
                parts.append("\(w)×\(h)")
            }
            let text = parts.isEmpty ? "File" : parts.joined(separator: " · ")
            DispatchQueue.main.async {
                guard let self, self.items.contains(where: { $0.id == itemID }) else { return }
                self.metadata[itemID] = text
            }
        }
    }

    // MARK: Persistence

    private func load() {
        guard let storeURL, let data = try? Data(contentsOf: storeURL),
              let saved = try? JSONDecoder().decode([ShelfItem].self, from: data) else { return }
        items = saved.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        items.forEach {
            makeThumbnail(for: $0)
            loadMetadata(for: $0)
        }
        if items.count != saved.count { save() }
    }

    private func save() {
        guard persists, let storeURL else { return }
        try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: storeURL, options: .atomic)
    }
}
