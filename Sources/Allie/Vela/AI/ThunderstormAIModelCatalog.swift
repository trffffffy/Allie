import DroppyKit
//
//  ThunderstormAIModelCatalog.swift
//  Droppy
//
//  Which models each provider offers. A provider's list comes from the
//  provider itself (its models endpoint), fetched when its key is saved or
//  it is switched on and at most once a day after that, and kept in a small
//  file so the picker opens at once. Until a list arrives, a few well-known
//  models stand in; models typed by hand are always offered.
//
//  What a model can do (pictures, PDFs, tools, web search, reasoning
//  effort) is read from the provider's own metadata where it gives it
//  (OpenRouter) and otherwise from the model's family.
//

import AppKit
import Combine
import Foundation

@MainActor
final class ThunderstormAIModelCatalog: ObservableObject {
    static let shared = ThunderstormAIModelCatalog()

    /// A model as a provider listed it.
    struct Listed: Codable, Hashable, Sendable {
        var id: String
        var name: String
        /// Raw capability bits when the provider said; nil to infer.
        var capabilities: Int?
        /// What the provider's Models API said about the request the model
        /// takes (Anthropic): the most `max_tokens` it allows, how it thinks
        /// (`adaptiveThinking`, `budgetThinking` or "none") and whether it
        /// takes an effort. Nil where it said nothing; older caches lack them.
        var maxOutputTokens: Int?
        var thinking: String?
        var takesEffort: Bool?
        var detail: String?
        var reasoningEfforts: [ThunderstormAIReasoningEffort]?
        var defaultReasoningEffort: ThunderstormAIReasoningEffort?
        var supportsFastMode: Bool?
        var fastServiceTier: String?

        static let adaptiveThinking = "adaptive"
        static let budgetThinking = "budget"
        static let noThinking = "none"

        init(id: String, name: String, capabilities: Int? = nil, maxOutputTokens: Int? = nil, thinking: String? = nil, takesEffort: Bool? = nil, detail: String? = nil, reasoningEfforts: [ThunderstormAIReasoningEffort]? = nil, defaultReasoningEffort: ThunderstormAIReasoningEffort? = nil, supportsFastMode: Bool? = nil, fastServiceTier: String? = nil) {
            self.id = id
            self.name = name
            self.capabilities = capabilities
            self.maxOutputTokens = maxOutputTokens
            self.thinking = thinking
            self.takesEffort = takesEffort
            self.detail = detail
            self.reasoningEfforts = reasoningEfforts
            self.defaultReasoningEffort = defaultReasoningEffort
            self.supportsFastMode = supportsFastMode
            self.fastServiceTier = fastServiceTier
        }
    }

    private struct Cache: Codable {
        var lists: [String: [Listed]] = [:]
        var fetchedAt: [String: Date] = [:]
    }

    @Published private(set) var lists: [String: [Listed]] = [:]
    @Published private(set) var refreshing: Set<String> = []
    /// The last fetch's failure per provider, for its settings page.
    @Published private(set) var failures: [String: String] = [:]
    private var fetchedAt: [String: Date] = [:]
    /// A CLI's catalog follows its installed version and account, so ask once
    /// per launch even when yesterday's cached list is already on screen.
    private var commandLineSources: [String: String] = [:]
    private var refreshTasks: [String: Task<Void, Never>] = [:]
    private var refreshIDs: [String: UUID] = [:]

    /// Bumped whenever which models can answer may have changed (a list
    /// arrived, a provider, key or default changed, a command-line tool was
    /// found, the app came back to the front). A chat keeps the model it
    /// resolved until this moves (`ThunderstormAIChatSession.model`), so a
    /// redraw never rebuilds a provider's whole list to find one model.
    private(set) var generation: UInt64 = 0
    private var generationObservers: Set<AnyCancellable> = []

    private var cacheURL: URL { ThunderstormAIStorage.directory.appendingPathComponent("models.json") }

    private init() {
        if let data = try? Data(contentsOf: cacheURL),
           let cache = try? JSONDecoder().decode(Cache.self, from: data) {
            lists = cache.lists
            fetchedAt = cache.fetchedAt
        }
        observeAvailability()
    }

    /// `objectWillChange` fires before the change lands: the generation
    /// moves at once, so nothing caches across the change, and once more
    /// after it, so nothing read in between outlives it.
    private func observeAvailability() {
        let changes = Publishers.MergeMany(
            objectWillChange.eraseToAnyPublisher(),
            ThunderstormAISettings.shared.objectWillChange.eraseToAnyPublisher(),
            ThunderstormAICommandLineTools.shared.objectWillChange.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).map { _ in () }.eraseToAnyPublisher()
        )
        changes
            .sink { [weak self] _ in self?.invalidate() }
            .store(in: &generationObservers)
        changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.invalidate() }
            .store(in: &generationObservers)
    }

    private func invalidate() {
        generation &+= 1
    }

    private func save() {
        let cache = Cache(lists: lists, fetchedAt: fetchedAt)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }

    // MARK: Models

    /// Every model of every provider that can take requests now, providers
    /// in their settings order, on this Mac first.
    var availableModels: [ThunderstormAIModel] {
        let settings = ThunderstormAISettings.shared
        return settings.providers
            .filter { settings.isUsable($0) }
            .flatMap { models(for: $0) }
    }

    func models(for config: ThunderstormAIProviderConfig) -> [ThunderstormAIModel] {
        switch config.kind {
        case .apple:
            return [ThunderstormAIModel(
                ref: .onDevice,
                name: "Apple Intelligence",
                providerName: config.name,
                capabilities: .textOnly,
                isLocal: true
            )]
        case .commandLine:
            guard ThunderstormAICommandLineTool.tool(forProviderID: config.id) != nil else { return [] }
        default:
            break
        }
        var listed: [Listed]
        if let cached = lists[config.id] {
            listed = cached
        } else if let tool = ThunderstormAICommandLineTool.tool(forProviderID: config.id) {
            listed = ThunderstormAICommandLineCatalog.initialModels(for: tool)
        } else {
            listed = Self.suggested(for: config.kind)
        }
        if config.kind == .commandLine, !listed.contains(where: { $0.id == "default" }) {
            listed.insert(Listed(id: "default", name: String(localized: "Default"), reasoningEfforts: []), at: 0)
        }
        for manual in config.manualModels where !listed.contains(where: { $0.id == manual }) {
            listed.append(Listed(id: manual, name: manual, capabilities: nil))
        }
        let isLocal = !config.isCloud
        return listed.map { entry in
            ThunderstormAIModel(
                ref: ThunderstormAIModelRef(providerID: config.id, modelID: entry.id),
                name: entry.name,
                providerName: config.name,
                capabilities: entry.capabilities.map(ThunderstormAICapabilities.init(rawValue:))
                    ?? Self.inferredCapabilities(kind: config.kind, modelID: entry.id, listed: entry),
                isLocal: isLocal,
                detail: entry.detail,
                supportedReasoningEfforts: entry.reasoningEfforts ?? (config.kind == .commandLine ? [] : nil),
                defaultReasoningEffort: entry.defaultReasoningEffort,
                supportsFastMode: entry.supportsFastMode ?? false,
                fastServiceTier: entry.fastServiceTier
            )
        }
    }

    /// What the provider's list said about `ref`'s model, when it listed it.
    func listed(_ ref: ThunderstormAIModelRef) -> Listed? {
        lists[ref.providerID]?.first { $0.id == ref.modelID }
    }

    func model(for ref: ThunderstormAIModelRef) -> ThunderstormAIModel? {
        guard let config = ThunderstormAISettings.shared.provider(ref.providerID) else { return nil }
        if let model = models(for: config).first(where: { $0.ref == ref }) { return model }
        // A model the list no longer names (renamed, or typed in an
        // extension) still works if the provider takes it.
        guard config.kind != .apple else { return nil }
        return ThunderstormAIModel(
            ref: ref,
            name: ref.modelID,
            providerName: config.name,
            capabilities: Self.inferredCapabilities(kind: config.kind, modelID: ref.modelID),
            isLocal: !config.isCloud,
            supportedReasoningEfforts: config.kind == .commandLine ? [] : nil
        )
    }

    // MARK: Suggestions before a list arrives

    private static func suggested(for kind: ThunderstormAIProviderKind) -> [Listed] {
        switch kind {
        case .openAI:
            return [Listed(id: "gpt-5", name: "GPT-5"), Listed(id: "gpt-5-mini", name: "GPT-5 mini")]
        case .anthropic:
            return [
                Listed(id: "claude-opus-5-5", name: "Claude Opus 5.5"),
                Listed(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"),
                Listed(id: "claude-haiku-4-5", name: "Claude Haiku 4.5"),
            ]
        case .google:
            return [Listed(id: "gemini-2.5-pro", name: "Gemini 2.5 Pro"), Listed(id: "gemini-2.5-flash", name: "Gemini 2.5 Flash")]
        case .openRouter:
            return [Listed(id: "openrouter/auto", name: "Auto")]
        default:
            return []
        }
    }

    // MARK: Capabilities

    static func inferredCapabilities(kind: ThunderstormAIProviderKind, modelID: String, listed: Listed? = nil) -> ThunderstormAICapabilities {
        let id = modelID.lowercased()
        switch kind {
        case .apple, .commandLine:
            return .textOnly
        case .openAI:
            var caps: ThunderstormAICapabilities = [.tools, .webSearch]
            let isReasoning = id.hasPrefix("o1") || id.hasPrefix("o3") || id.hasPrefix("o4") || id.hasPrefix("gpt-5")
            if isReasoning { caps.insert(.reasoningEffort) }
            if !id.hasPrefix("gpt-3.5") { caps.formUnion([.images, .pdfs]) }
            return caps
        case .anthropic:
            var caps: ThunderstormAICapabilities = [.images, .pdfs, .tools, .webSearch]
            // An effort means something only to a model that thinks, in
            // whichever shape it takes (see `ThunderstormAIAnthropicShape`).
            if ThunderstormAIAnthropicShape.resolve(modelID: modelID, metadata: listed).thinking != .none {
                caps.insert(.reasoningEffort)
            }
            return caps
        case .google:
            var caps: ThunderstormAICapabilities = [.images, .pdfs, .tools, .webSearch]
            if id.contains("2.5") || id.contains("gemini-3") || id.contains("thinking") { caps.insert(.reasoningEffort) }
            return caps
        case .openRouter:
            // OpenRouter reads PDFs for any model; the rest comes from its list.
            var caps: ThunderstormAICapabilities = [.pdfs, .webSearch]
            if id.contains("vision") || id.contains("gpt-4o") || id.contains("claude") || id.contains("gemini") || id.contains("gpt-5") {
                caps.insert(.images)
            }
            return caps
        case .compatible:
            // A local server says nothing about its models; the user knows
            // what they loaded, so pictures and tools are tried.
            return [.images, .tools]
        }
    }

    // MARK: Fetching

    /// Fetches the list when it is older than a day.
    func refreshIfStale(_ providerID: String) {
        if let config = ThunderstormAISettings.shared.provider(providerID), config.kind == .commandLine {
            guard commandLineSources[providerID] != config.commandPath else { return }
            refresh(providerID)
            return
        }
        if let date = fetchedAt[providerID], Date().timeIntervalSince(date) < 86_400 { return }
        refresh(providerID)
    }

    /// Every enabled provider's list that is older than a day, and where
    /// the enabled command-line tools are.
    func refreshStaleProviders() {
        let settings = ThunderstormAISettings.shared
        for config in settings.enabledProviders {
            refreshIfStale(config.id)
        }
        if settings.enabledProviders.contains(where: { $0.kind == .commandLine }) {
            ThunderstormAICommandLineTools.shared.searchIfNeeded()
        }
    }

    func refresh(_ providerID: String, replacingCurrent: Bool = false) {
        if replacingCurrent { cancelRefresh(providerID) }
        let settings = ThunderstormAISettings.shared
        guard let config = settings.provider(providerID), !refreshing.contains(providerID) else { return }
        switch config.kind {
        case .apple: return
        case .commandLine:
            guard let tool = ThunderstormAICommandLineTool.tool(forProviderID: providerID), tool.hasModelCatalog else { return }
        default: break
        }
        let key = settings.key(for: providerID)
        if config.requiresKey, key == nil { return }
        let refreshID = UUID()
        refreshIDs[providerID] = refreshID
        refreshing.insert(providerID)
        refreshTasks[providerID] = Task { @MainActor in
            defer {
                // A replaced request must not clear its successor's task or spinner.
                if self.refreshIDs[providerID] == refreshID {
                    self.refreshIDs[providerID] = nil
                    self.refreshTasks[providerID] = nil
                    self.refreshing.remove(providerID)
                }
            }
            do {
                try Task.checkCancellation()
                let listed: [Listed]
                if config.kind == .commandLine,
                   let tool = ThunderstormAICommandLineTool.tool(forProviderID: providerID) {
                    guard let path = await ThunderstormAICommandLineTools.shared.resolvePath(for: tool) else {
                        throw ThunderstormAIError(kind: .unavailable, message: String(localized: "\(tool.name) could not be found."))
                    }
                    try Task.checkCancellation()
                    listed = try await ThunderstormAICommandLineCatalog.fetch(tool: tool, path: path)
                } else {
                    listed = try await Self.fetch(config: config, key: key)
                }
                try Task.checkCancellation()
                guard self.refreshIDs[providerID] == refreshID else { return }
                if config.kind == .commandLine {
                    self.commandLineSources[providerID] = config.commandPath
                }
                self.lists[providerID] = listed
                self.fetchedAt[providerID] = Date()
                self.failures[providerID] = nil
                self.save()
            } catch is CancellationError {
                // A new key, address or command path owns the next result.
            } catch {
                guard !Task.isCancelled, self.refreshIDs[providerID] == refreshID else { return }
                self.failures[providerID] = error.localizedDescription
            }
        }
    }

    /// Stops an obsolete request while retaining the last usable list.
    func cancelRefresh(_ providerID: String) {
        refreshIDs[providerID] = nil
        refreshTasks.removeValue(forKey: providerID)?.cancel()
        refreshing.remove(providerID)
    }

    func forget(_ providerID: String) {
        cancelRefresh(providerID)
        lists[providerID] = nil
        fetchedAt[providerID] = nil
        commandLineSources[providerID] = nil
        failures[providerID] = nil
        save()
    }

    @concurrent
    private nonisolated static func fetch(config: ThunderstormAIProviderConfig, key: String?) async throws -> [Listed] {
        let base = config.effectiveBaseURL
        switch config.kind {
        case .openAI:
            let json = try await ThunderstormAIHTTP.json(
                ThunderstormAIHTTP.request(try ThunderstormAIHTTP.url(base, "/models"), method: "GET", headers: ["Authorization": "Bearer " + (key ?? "")]),
                providerName: config.name
            )
            let excluded = ["audio", "realtime", "transcribe", "tts", "image", "embedding", "moderation", "search", "whisper", "dall-e", "davinci", "babbage", "instruct", "computer-use"]
            return (json["data"]?.array ?? [])
                .compactMap { $0["id"]?.string }
                .filter { id in
                    (id.hasPrefix("gpt-") || id.hasPrefix("o1") || id.hasPrefix("o3") || id.hasPrefix("o4") || id.hasPrefix("chatgpt-"))
                        && !excluded.contains(where: { id.contains($0) })
                }
                .sorted(by: modelOrder)
                .map { Listed(id: $0, name: prettyName($0)) }
        case .anthropic:
            let json = try await ThunderstormAIHTTP.json(
                ThunderstormAIHTTP.request(
                    try ThunderstormAIHTTP.url(base, "/models?limit=100"),
                    method: "GET",
                    headers: ["x-api-key": key ?? "", "anthropic-version": "2023-06-01"]
                ),
                providerName: config.name
            )
            return (json["data"]?.array ?? []).compactMap { entry in
                guard let id = entry["id"]?.string else { return nil }
                return anthropicListed(entry, id: id)
            }
        case .google:
            var request = ThunderstormAIHTTP.request(try ThunderstormAIHTTP.url(base, "/models?pageSize=200"), method: "GET")
            request.setValue(key ?? "", forHTTPHeaderField: "x-goog-api-key")
            let json = try await ThunderstormAIHTTP.json(request, providerName: config.name)
            return (json["models"]?.array ?? []).compactMap { entry in
                guard let name = entry["name"]?.string, name.contains("gemini"),
                      (entry["supportedGenerationMethods"]?.array ?? []).contains(.string("generateContent")) else { return nil }
                let id = name.hasPrefix("models/") ? String(name.dropFirst("models/".count)) : name
                guard !id.contains("embedding"), !id.contains("tts"), !id.contains("image") else { return nil }
                return Listed(id: id, name: entry["displayName"]?.string ?? id)
            }
        case .openRouter:
            var headers: [String: String] = [:]
            if let key { headers["Authorization"] = "Bearer " + key }
            let json = try await ThunderstormAIHTTP.json(
                ThunderstormAIHTTP.request(try ThunderstormAIHTTP.url(base, "/models"), method: "GET", headers: headers),
                providerName: config.name
            )
            return (json["data"]?.array ?? []).compactMap { entry in
                guard let id = entry["id"]?.string else { return nil }
                let outputs = entry["architecture"]?["output_modalities"]?.array?.compactMap(\.string) ?? ["text"]
                guard outputs.contains("text") else { return nil }
                let inputs = entry["architecture"]?["input_modalities"]?.array?.compactMap(\.string) ?? []
                let parameters = entry["supported_parameters"]?.array?.compactMap(\.string) ?? []
                var caps: ThunderstormAICapabilities = [.pdfs, .webSearch]
                if inputs.contains("image") { caps.insert(.images) }
                if parameters.contains("tools") { caps.insert(.tools) }
                if parameters.contains("reasoning") || parameters.contains("include_reasoning") { caps.insert(.reasoningEffort) }
                return Listed(id: id, name: entry["name"]?.string ?? id, capabilities: caps.rawValue)
            }
        case .compatible:
            var headers: [String: String] = [:]
            if let key, !key.isEmpty { headers["Authorization"] = "Bearer " + key }
            let json = try await ThunderstormAIHTTP.json(
                ThunderstormAIHTTP.request(try ThunderstormAIHTTP.url(base, "/models"), method: "GET", headers: headers),
                providerName: config.name
            )
            return (json["data"]?.array ?? json["models"]?.array ?? []).compactMap { entry in
                guard let id = entry["id"]?.string ?? entry["name"]?.string ?? entry["model"]?.string else { return nil }
                return Listed(id: id, name: id)
            }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        case .apple, .commandLine:
            return []
        }
    }

    /// A model as Anthropic's Models API describes it: its name, the most
    /// `max_tokens` it allows, and whether it thinks adaptively, on a
    /// budget, or not at all. Every leaf of `capabilities` says `supported`.
    private nonisolated static func anthropicListed(_ entry: ThunderstormJSON, id: String) -> Listed {
        let capabilities = entry["capabilities"]
        let thinking = capabilities?["thinking"]
        let thinkingKind: String?
        if thinking == nil {
            thinkingKind = nil
        } else if thinking?["types"]?["adaptive"]?["supported"]?.bool == true {
            thinkingKind = Listed.adaptiveThinking
        } else if thinking?["types"]?["enabled"]?["supported"]?.bool == true || thinking?["supported"]?.bool == true {
            thinkingKind = Listed.budgetThinking
        } else {
            thinkingKind = Listed.noThinking
        }
        return Listed(
            id: id,
            name: entry["display_name"]?.string ?? id,
            maxOutputTokens: entry["max_tokens"]?.thunderstormAIInt,
            thinking: thinkingKind,
            takesEffort: capabilities?["effort"]?["supported"]?.bool
        )
    }

    /// Newest families first, then by name.
    private nonisolated static func modelOrder(_ lhs: String, _ rhs: String) -> Bool {
        lhs.localizedStandardCompare(rhs) == .orderedDescending
    }

    /// "gpt-5-mini" reads "GPT-5 mini"; "o4-mini" stays.
    private nonisolated static func prettyName(_ id: String) -> String {
        guard id.hasPrefix("gpt-") else { return id }
        let rest = id.dropFirst(4).replacingOccurrences(of: "-", with: " ")
        guard let space = rest.firstIndex(of: " ") else { return "GPT-" + rest }
        return "GPT-" + rest[..<space] + rest[space...]
    }
}

// MARK: - Storage

enum ThunderstormAIStorage {
    /// `~/Library/Application Support/Droppy/Thunderstorm/AI/`: the model
    /// lists, the chats and their attachments. Never in a backup.
    nonisolated static var directory: URL {
        let url = ThunderstormLibrary.storageDirectory.appendingPathComponent("AI", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    nonisolated static func folder(_ name: String) -> URL {
        let url = directory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
