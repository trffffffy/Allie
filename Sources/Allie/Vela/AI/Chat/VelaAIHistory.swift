import DroppyKit
//
//  ThunderstormAIHistory.swift
//  Droppy
//
//  Chats as they are kept: one JSON file per chat in the AI folder, with
//  their attachments beside them. A chat is saved from its first message
//  (an empty one never is), pinned chats stay on top, and chats older than
//  the retention the user chose go, pinned ones excepted. Chats never leave
//  the Mac and are never in a backup.
//
//  The lists read a small index (`chat-index.json`, beside the Chats folder:
//  each chat's id, title, date, pin, model and the start of its last reply),
//  read at once. The chats themselves are read in the background; one that
//  is opened before that finishes is read on its own, and a save or a delete
//  that happens before it finishes wins over what the background read finds.
//  With no index yet (the first launch that keeps one), the chats are read
//  at once, that one time, and the index is written from them.
//

import Combine
import Foundation

// MARK: - A chat

/// A tool call as the chat shows and keeps it.
struct ThunderstormAIToolCallRecord: Codable, Hashable, Identifiable, Sendable {
    enum Status: String, Codable, Sendable {
        case waiting
        case running
        case done
        case failed
        case denied
    }

    var id: String
    var serverName: String
    var toolName: String
    var arguments: String
    var result: String?
    var status: Status
}

struct ThunderstormAIChatMessage: Codable, Hashable, Identifiable, Sendable {
    enum Role: String, Codable, Sendable {
        case user
        case assistant
    }

    var id = UUID()
    var role: Role
    var text: String
    var reasoning: String?
    var attachments: [ThunderstormAIAttachment] = []
    var toolCalls: [ThunderstormAIToolCallRecord] = []
    var sources: [ThunderstormAISource] = []
    var searchedWeb = false
    /// The model that wrote a reply, as "provider/model", and its name.
    var modelKey: String?
    var modelName: String?
    /// Why a reply failed or stopped short.
    var error: String?
    var date = Date()
}

struct ThunderstormAIConversation: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var title = ""
    var createdAt = Date()
    var updatedAt = Date()
    var isPinned = false
    /// The model this chat uses, as "provider/model"; nil for the default.
    var modelKey: String?
    var reasoningEffort: ThunderstormAIReasoningEffort?
    /// Optional so chats saved before fast mode still decode.
    var fastMode: Bool?
    /// The models may search the web in this chat.
    var usesWebSearch = false
    var messages: [ThunderstormAIChatMessage] = []
    /// Tools allowed for the rest of this chat, as "server id/tool".
    var allowedTools: Set<String> = []

    var isEmpty: Bool { !messages.contains { $0.role == .user } }

    /// The title, or the first thing asked.
    var displayTitle: String {
        if !title.isEmpty { return title }
        return Self.title(from: messages.first { $0.role == .user }?.text ?? "")
    }

    static func title(from text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if line.isEmpty { return String(localized: "New Chat") }
        return line.count > 60 ? String(line.prefix(59)) + "…" : line
    }

    var attachments: [ThunderstormAIAttachment] { messages.flatMap(\.attachments) }
}

// MARK: - The index

/// A chat as the lists show it, without its messages.
struct ThunderstormAIConversationSummary: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    /// The chat's title, or the first thing asked.
    var title: String
    var updatedAt: Date
    var isPinned: Bool
    var modelKey: String?
    /// The start of the last reply, on one line.
    var preview: String

    init(_ conversation: ThunderstormAIConversation) {
        id = conversation.id
        title = conversation.displayTitle
        updatedAt = conversation.updatedAt
        isPinned = conversation.isPinned
        modelKey = conversation.modelKey
        let reply = conversation.messages.last { $0.role == .assistant }?.text ?? ""
        preview = String(reply.prefix(160)).replacingOccurrences(of: "\n", with: " ")
    }

    var displayTitle: String { title.isEmpty ? String(localized: "New Chat") : title }
}

// MARK: - The store

@MainActor
final class ThunderstormAIHistory: ObservableObject {
    static let shared = ThunderstormAIHistory()

    /// Every kept chat, newest first.
    @Published private(set) var summaries: [ThunderstormAIConversationSummary] = []
    /// The index was read (or found missing).
    private var loaded = false
    /// Every chat file was read in the background.
    private(set) var isFullyLoaded = false
    /// Every chat read or saved so far, by id.
    private var full: [UUID: ThunderstormAIConversation] = [:]
    /// Deleted before the background read finished, which must not bring
    /// them back.
    private var deletedBeforeLoad: Set<UUID> = []
    private let writer = DispatchQueue(label: "app.droppy.thunderstorm.ai.history", qos: .utility)

    private nonisolated static var folder: URL { ThunderstormAIStorage.folder("Chats") }
    private nonisolated static var indexURL: URL { ThunderstormAIStorage.directory.appendingPathComponent("chat-index.json") }

    private init() {}

    func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        let folder = Self.folder
        guard let data = try? Data(contentsOf: Self.indexURL),
              let index = try? Self.decoder().decode([ThunderstormAIConversationSummary].self, from: data) else {
            // No index yet (the first launch that keeps one, or it was
            // lost): the chats are read here, this once, so the last chat
            // can be continued and the lists are whole from the start. The
            // index written from them makes every later launch quick.
            adoptLoaded(Self.readAll(in: folder))
            return
        }
        summaries = index.sorted { $0.updatedAt > $1.updatedAt }
        applyRetention()
        Task.detached(priority: .utility) { [weak self] in
            let all = Self.readAll(in: folder)
            await self?.adoptLoaded(all)
        }
    }

    /// Every chat file in `folder`, read off the main actor.
    private nonisolated static func readAll(in folder: URL) -> [ThunderstormAIConversation] {
        let decoder = decoder()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names
            .filter { $0.hasSuffix(".json") }
            .compactMap { name in
                guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
                return try? decoder.decode(ThunderstormAIConversation.self, from: data)
            }
    }

    private func adoptLoaded(_ loadedChats: [ThunderstormAIConversation]) {
        // What was saved or deleted meanwhile is newer than the files.
        for conversation in loadedChats where full[conversation.id] == nil && !deletedBeforeLoad.contains(conversation.id) {
            full[conversation.id] = conversation
        }
        deletedBeforeLoad = []
        isFullyLoaded = true
        let rebuilt = full.values
            .filter { !$0.isEmpty }
            .map(ThunderstormAIConversationSummary.init)
            .sorted { $0.updatedAt > $1.updatedAt }
        if rebuilt != summaries { summaries = rebuilt }
        writeIndex()
        applyRetention()
        let referenced = Set(full.values.flatMap(\.attachments).map(\.storedName))
        let draftNames = Set(ThunderstormAIChats.shared.draftAttachmentNames)
        writer.async {
            ThunderstormAIAttachmentStore.sweep(keeping: referenced.union(draftNames))
        }
    }

    private nonisolated static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private nonisolated static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    /// The whole chat: from memory, or read on its own when the background
    /// read has not reached it yet.
    func conversation(_ id: UUID) -> ThunderstormAIConversation? {
        loadIfNeeded()
        if let conversation = full[id] { return conversation }
        guard !isFullyLoaded, !deletedBeforeLoad.contains(id) else { return nil }
        let url = Self.folder.appendingPathComponent(id.uuidString + ".json")
        guard let data = try? Data(contentsOf: url),
              let conversation = try? Self.decoder().decode(ThunderstormAIConversation.self, from: data) else { return nil }
        full[id] = conversation
        return conversation
    }

    /// Keeps `conversation`, unless nothing was asked in it yet.
    func save(_ conversation: ThunderstormAIConversation) {
        loadIfNeeded()
        guard !conversation.isEmpty else { return }
        full[conversation.id] = conversation
        deletedBeforeLoad.remove(conversation.id)
        let summary = ThunderstormAIConversationSummary(conversation)
        if let index = summaries.firstIndex(where: { $0.id == conversation.id }) {
            if summaries[index] != summary {
                var updated = summaries
                updated[index] = summary
                if summary.updatedAt != summaries[index].updatedAt { updated.sort { $0.updatedAt > $1.updatedAt } }
                summaries = updated
                writeIndex()
            }
        } else {
            var updated = summaries
            updated.append(summary)
            updated.sort { $0.updatedAt > $1.updatedAt }
            summaries = updated
            writeIndex()
        }
        write(conversation)
    }

    private func write(_ conversation: ThunderstormAIConversation) {
        let url = Self.folder.appendingPathComponent(conversation.id.uuidString + ".json")
        writer.async {
            guard let data = try? Self.encoder().encode(conversation) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    /// The index after every change, written in order with the chats.
    private func writeIndex() {
        let snapshot = summaries
        let url = Self.indexURL
        writer.async {
            guard let data = try? Self.encoder().encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    func setPinned(_ pinned: Bool, _ id: UUID) {
        guard var conversation = conversation(id) else { return }
        conversation.isPinned = pinned
        save(conversation)
        ThunderstormAIChats.shared.conversationDidChange(conversation)
    }

    func rename(_ id: UUID, to title: String) {
        guard var conversation = conversation(id) else { return }
        conversation.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        save(conversation)
        ThunderstormAIChats.shared.conversationDidChange(conversation)
    }

    func delete(_ id: UUID) {
        loadIfNeeded()
        ThunderstormAIChats.shared.discard(id)
        forget([id])
    }

    /// Every chat but the pinned ones. Returns how many went.
    @discardableResult
    func deleteAll(keepingPinned: Bool = true) -> Int {
        loadIfNeeded()
        let doomed = summaries.filter { !(keepingPinned && $0.isPinned) }.map(\.id)
        for id in doomed { ThunderstormAIChats.shared.discard(id) }
        forget(doomed)
        return doomed.count
    }

    /// Takes chats out of the lists, then their files and attachments off
    /// the disk. A chat not read yet is read there for its attachments.
    private func forget(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let doomed = Set(ids)
        var known: [UUID: [ThunderstormAIAttachment]] = [:]
        for id in ids {
            if let conversation = full.removeValue(forKey: id) { known[id] = conversation.attachments }
            if !isFullyLoaded { deletedBeforeLoad.insert(id) }
        }
        let remaining = summaries.filter { !doomed.contains($0.id) }
        if remaining.count != summaries.count {
            summaries = remaining
            writeIndex()
        }
        let folder = Self.folder
        writer.async {
            for id in ids {
                let url = folder.appendingPathComponent(id.uuidString + ".json")
                var attachments = known[id]
                if attachments == nil, let data = try? Data(contentsOf: url),
                   let conversation = try? Self.decoder().decode(ThunderstormAIConversation.self, from: data) {
                    attachments = conversation.attachments
                }
                try? FileManager.default.removeItem(at: url)
                ThunderstormAIAttachmentStore.delete(attachments ?? [])
            }
        }
    }

    /// Chats older than the retention go; pinned chats stay.
    func applyRetention() {
        let days = ThunderstormAISettings.shared.retentionDays
        guard days > 0, loaded else { return }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        let expired = summaries.filter { !$0.isPinned && $0.updatedAt < cutoff }.map(\.id)
        guard !expired.isEmpty else { return }
        for id in expired { ThunderstormAIChats.shared.discard(id) }
        forget(expired)
    }

    // MARK: Listing

    struct Section: Identifiable {
        let id: String
        let title: String
        let conversations: [ThunderstormAIConversationSummary]
    }

    /// Pinned first, then by day, newest first; only chats matching
    /// `query` (in their title or, once read, anything said in them).
    func sections(matching query: String) -> [Section] {
        loadIfNeeded()
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = needle.isEmpty ? summaries : summaries.filter { summary in
            summary.displayTitle.localizedStandardContains(needle)
                || (full[summary.id]?.messages.contains { $0.text.localizedStandardContains(needle) } ?? false)
        }
        var sections: [Section] = []
        let pinned = matching.filter(\.isPinned)
        if !pinned.isEmpty {
            sections.append(Section(id: "pinned", title: String(localized: "Pinned"), conversations: pinned))
        }
        let calendar = Calendar.current
        var byDay: [(day: Date, items: [ThunderstormAIConversationSummary])] = []
        for summary in matching where !summary.isPinned {
            let day = calendar.startOfDay(for: summary.updatedAt)
            if let index = byDay.firstIndex(where: { $0.day == day }) {
                byDay[index].items.append(summary)
            } else {
                byDay.append((day, [summary]))
            }
        }
        for group in byDay {
            sections.append(Section(id: "day-\(group.day.timeIntervalSince1970)", title: Self.dayTitle(group.day), conversations: group.items))
        }
        return sections
    }

    static func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return String(localized: "Today") }
        if calendar.isDateInYesterday(day) { return String(localized: "Yesterday") }
        if let days = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: Date())).day, days < 7 {
            return day.formatted(.dateTime.weekday(.wide))
        }
        return day.formatted(date: .abbreviated, time: .omitted)
    }

    /// The chat with the newest message.
    var latest: ThunderstormAIConversationSummary? {
        loadIfNeeded()
        return summaries.first
    }
}
