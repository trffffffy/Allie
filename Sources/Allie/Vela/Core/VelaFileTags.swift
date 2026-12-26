import DroppyKit
//
//  ThunderstormFileTags.swift
//  Droppy
//
//  Finder tags, as file search shows and filters them. A file's tags come
//  from the attribute Finder writes them to, which also carries each tag's
//  colour, so a row can wear the right dots without asking Finder. A search
//  narrows to one tag by typing "tag:Red" (any tag's name, or a colour's
//  name in English or the Mac's language) or by picking a colour in the
//  filter menu (⌘P).
//

import AppKit
import Darwin
import Foundation
import SwiftUI

/// One Finder tag on a file.
struct ThunderstormFileTag: Hashable, Sendable {
    let name: String
    /// Finder's colour number: 0 none, 1 grey, 2 green, 3 purple, 4 blue,
    /// 5 yellow, 6 red, 7 orange.
    let colorIndex: Int
}

enum ThunderstormFileTags {
    /// The seven colours in the order Finder lists them.
    static let colorOrder = [6, 7, 5, 2, 4, 3, 1]

    private static let attributeName = "com.apple.metadata:_kMDItemUserTags"

    /// The English names Finder gives its colour tags, by colour number.
    private static let englishNames: [Int: [String]] = [
        1: ["gray", "grey"],
        2: ["green"],
        3: ["purple"],
        4: ["blue"],
        5: ["yellow"],
        6: ["red"],
        7: ["orange"],
    ]

    /// A file's tags, read from the attribute Finder keeps them in. Safe off
    /// the main thread; an untagged file costs one failed attribute read.
    static func read(atPath path: String) -> [ThunderstormFileTag] {
        let length = getxattr(path, attributeName, nil, 0, 0, 0)
        guard length > 0, length < 64 * 1024 else { return [] }
        var buffer = [UInt8](repeating: 0, count: length)
        let read = getxattr(path, attributeName, &buffer, length, 0, 0)
        guard read > 0 else { return [] }
        let data = Data(buffer.prefix(read))
        guard let entries = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String] else {
            return []
        }
        return entries.compactMap { entry in
            // "Name\n6": the name, then the colour number when it has one.
            let parts = entry.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            guard let first = parts.first, !first.isEmpty else { return nil }
            let name = String(first)
            var color = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
            if color == 0 { color = standardColorIndex(forName: name) ?? 0 }
            return ThunderstormFileTag(name: name, colorIndex: (0...7).contains(color) ? color : 0)
        }
    }

    /// The colour a standard tag's English name stands for.
    static func standardColorIndex(forName name: String) -> Int? {
        let lowered = name.lowercased()
        return englishNames.first { $0.value.contains(lowered) }?.key
    }

    /// The colour a row's dot is drawn in.
    static func color(forIndex index: Int) -> Color? {
        switch index {
        case 1: return .gray
        case 2: return .green
        case 3: return .purple
        case 4: return .blue
        case 5: return .yellow
        case 6: return .red
        case 7: return .orange
        default: return nil
        }
    }

    /// The colour's name in the Mac's language, as the filter menu lists it.
    static func colorTitle(forIndex index: Int) -> String {
        switch index {
        case 1: return String(localized: "Gray")
        case 2: return String(localized: "Green")
        case 3: return String(localized: "Purple")
        case 4: return String(localized: "Blue")
        case 5: return String(localized: "Yellow")
        case 6: return String(localized: "Red")
        case 7: return String(localized: "Orange")
        default: return String(localized: "None")
        }
    }

    /// Every name a colour tag may carry on this Mac: English, Droppy's
    /// word for it and the label name Finder shows.
    @MainActor
    static func names(ofColor index: Int) -> [String] {
        var names = englishNames[index] ?? []
        names.append(colorTitle(forIndex: index))
        let labels = NSWorkspace.shared.fileLabels
        if labels.indices.contains(index) { names.append(labels[index]) }
        var seen = Set<String>()
        return names.filter { seen.insert(ThunderstormStringUtilities.normalized($0)).inserted }
    }

    /// The colour `name` stands for, in any of its names.
    @MainActor
    static func colorIndex(named name: String) -> Int? {
        let wanted = ThunderstormStringUtilities.normalized(name)
        guard !wanted.isEmpty else { return nil }
        return colorOrder.first { index in
            names(ofColor: index).contains { ThunderstormStringUtilities.normalized($0) == wanted }
        }
    }
}

/// What a search is narrowed to: a tag typed by name ("tag:Work",
/// "tag:Red") or a colour picked in the filter menu.
struct ThunderstormFileTagFilter: Hashable, Sendable {
    /// The typed name, normalized; nil for a picked colour.
    let name: String?
    /// The colour it stands for, when it names one.
    let colorIndex: Int?
    /// The tag names Spotlight is asked for.
    let spotlightNames: [String]

    /// "tag:" typed with `text` after it.
    @MainActor
    static func typed(_ text: String) -> ThunderstormFileTagFilter {
        let color = ThunderstormFileTags.colorIndex(named: text)
        var names = [text]
        if let color { names += ThunderstormFileTags.names(ofColor: color) }
        var seen = Set<String>()
        return ThunderstormFileTagFilter(
            name: ThunderstormStringUtilities.normalized(text),
            colorIndex: color,
            spotlightNames: names.filter { seen.insert($0.lowercased()).inserted }
        )
    }

    /// A colour picked in the filter menu.
    @MainActor
    static func color(_ index: Int) -> ThunderstormFileTagFilter {
        ThunderstormFileTagFilter(name: nil, colorIndex: index, spotlightNames: ThunderstormFileTags.names(ofColor: index))
    }

    /// Whether a file with `tags` passes.
    func admits(_ tags: [ThunderstormFileTag]) -> Bool {
        tags.contains { tag in
            if let colorIndex, tag.colorIndex == colorIndex { return true }
            if let name, ThunderstormStringUtilities.normalized(tag.name) == name { return true }
            return false
        }
    }
}

/// Finder tags by file, for root search's file rows: each is read off the
/// main thread when its row first shows, and kept a minute, so scrolling
/// and pointing never read a file again. Two rows asking for one file at
/// once share the read.
@MainActor
final class ThunderstormFileTagCache {
    static let shared = ThunderstormFileTagCache()

    private struct Entry {
        let tags: [ThunderstormFileTag]
        let readAt: Date
    }

    /// Long enough for a session of typing, short enough that a tag added
    /// in Finder shows on the next search a minute later.
    private static let lifetime: TimeInterval = 60
    private static let capacity = 2000

    private var entries: [String: Entry] = [:]
    private var reads: [String: Task<[ThunderstormFileTag], Never>] = [:]

    private init() {}

    /// The standardized path of a row that can carry Finder tags: a file
    /// or folder, never an app, a command or a droplet's item.
    static func taggablePath(of result: ThunderstormSearchResult) -> String? {
        guard result.kind == .file || result.kind == .folder,
              result.dropletItemKind == nil, result.commandID == nil,
              let url = result.url, url.isFileURL else { return nil }
        let standardized = url.standardizedFileURL
        guard standardized.pathExtension.lowercased() != "app" else { return nil }
        return standardized.path
    }

    /// What is known without reading, or nil when it has to be read.
    func cachedTags(forPath path: String) -> [ThunderstormFileTag]? {
        guard let entry = entries[path], Date().timeIntervalSince(entry.readAt) < Self.lifetime else { return nil }
        return entry.tags
    }

    func tags(forPath path: String) async -> [ThunderstormFileTag] {
        if let cached = cachedTags(forPath: path) { return cached }
        if let read = reads[path] { return await read.value }
        let read = Task.detached(priority: .utility) {
            ThunderstormFileTags.read(atPath: path)
        }
        reads[path] = read
        let tags = await read.value
        reads[path] = nil
        if entries.count >= Self.capacity { entries.removeAll(keepingCapacity: true) }
        entries[path] = Entry(tags: tags, readAt: Date())
        return tags
    }
}

/// A row's tags as small colour dots, overlapping a little the way Finder
/// draws them; a tag without a colour draws as an outline.
struct ThunderstormFileTagDots: View {
    let tags: [ThunderstormFileTag]
    var diameter: CGFloat = ThunderstormStyle.scaled(8)

    var body: some View {
        HStack(spacing: -diameter * 0.3) {
            ForEach(Array(tags.prefix(5).enumerated()), id: \.offset) { _, tag in
                Group {
                    if let color = ThunderstormFileTags.color(forIndex: tag.colorIndex) {
                        Circle().fill(color)
                    } else {
                        Circle().strokeBorder(ThunderstormStyle.Ink.secondary, lineWidth: 1)
                    }
                }
                .frame(width: diameter, height: diameter)
                .overlay(Circle().stroke(Color.black.opacity(0.15), lineWidth: 0.5))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: tags.map(\.name).joined(separator: ", ")))
    }
}
