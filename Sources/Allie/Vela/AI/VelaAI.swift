import DroppyKit
//
//  ThunderstormAI.swift
//  Droppy
//
//  Thunderstorm's AI, as the rest of Droppy uses it. One small API over
//  every provider: the model on this Mac (Apple's Foundation Models), API
//  keys for OpenAI, Anthropic, Google Gemini, OpenRouter and any
//  OpenAI-compatible server (local ones included), and command-line AI
//  tools the user already signed in to. AI chat, the quick actions and
//  extensions' AI all go through here.
//
//  Use it like this (everything on the main actor):
//
//      guard ThunderstormAI.isEnabled else { return }        // the user's consent
//      let model = ThunderstormAI.quickModel                 // or .defaultModel, or a picked one
//      var options = ThunderstormAIOptions(reasoningEffort: .low)
//      options.systemPrompt = "Fix the grammar. Answer with the text only."
//      for try await event in ThunderstormAI.stream(
//          messages: [.user(selection)], model: model, options: options
//      ) {
//          if case .text(let delta) = event { output += delta }
//      }
//
//  - `isEnabled`: AI is on. Off until the user turns it on in Settings;
//    every call fails with `ThunderstormAIError.disabled` while it is off.
//  - `models`: every model the user can pick now (enabled providers that
//    can take requests), on this Mac first. `model(_:)` finds one by ref,
//    `model(forExternalName:)` maps another app's model name ("OpenAI_GPT4o",
//    "Anthropic_Claude_Sonnet") to the nearest enabled model.
//  - `defaultModel` (Settings, "Default model") and `quickModel` (for a
//    question sent from root search with Tab; falls back to the default).
//  - `defaultReasoningEffort`, `defaultSystemPrompt`: the user's choices.
//  - `stream(messages:model:options:)`: the answer as it arrives (text,
//    reasoning, tool calls, web searches and sources, then `.finished`).
//    Cancel the task that iterates it to stop the request. Attachments a
//    model cannot read fail before anything is sent
//    (`unsupportedAttachmentReason`).
//  - `text(messages:model:options:)`: only the answer's text, as it arrives.
//  - `complete(messages:model:options:)`: the whole answer at once.
//
//  Nothing leaves the Mac unless the model belongs to a cloud provider the
//  user added. Keys are read from the Keychain per request and never kept.
//

import Foundation

@MainActor
enum ThunderstormAI {
    // MARK: State

    /// The user turned AI on (Settings, Thunderstorm, AI).
    static var isEnabled: Bool {
        ThunderstormAISettings.shared.isEnabled
    }

    /// On, with at least one model to answer.
    static var isReady: Bool {
        isEnabled && defaultModel != nil
    }

    // MARK: Models

    /// Every model the user can pick now, on this Mac first.
    static var models: [ThunderstormAIModel] {
        ThunderstormAIModelCatalog.shared.availableModels
    }

    static func model(_ ref: ThunderstormAIModelRef) -> ThunderstormAIModel? {
        guard let config = ThunderstormAISettings.shared.provider(ref.providerID),
              ThunderstormAISettings.shared.isUsable(config) else { return nil }
        return ThunderstormAIModelCatalog.shared.model(for: ref)
    }

    /// A stored "provider/model" key, when that model can answer now.
    static func model(forKey key: String) -> ThunderstormAIModel? {
        ThunderstormAIModelRef(key: key).flatMap { model($0) }
    }

    /// The default model in Settings, else the first that can answer.
    static var defaultModel: ThunderstormAIModel? {
        model(forKey: ThunderstormAISettings.shared.defaultModelKey) ?? models.first
    }

    /// For a quick question (text sent from root search with Tab, "Ask AI").
    static var quickModel: ThunderstormAIModel? {
        model(forKey: ThunderstormAISettings.shared.quickModelKey) ?? defaultModel
    }

    static var defaultReasoningEffort: ThunderstormAIReasoningEffort {
        ThunderstormAISettings.shared.reasoningEffort
    }

    /// The user's own instructions; empty for none.
    static var defaultSystemPrompt: String {
        ThunderstormAISettings.shared.systemPrompt
    }

    /// The nearest enabled model for another app's model name, as
    /// extensions name them ("OpenAI_GPT4o-mini", "Anthropic_Claude_Opus",
    /// "Google_Gemini_2.5_Flash"). Same maker first (directly, else through
    /// OpenRouter), then the same size class; the default model when
    /// nothing is close.
    static func model(forExternalName name: String) -> ThunderstormAIModel? {
        let available = models
        guard !available.isEmpty else { return nil }
        let normalized = name.lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        let words = Set(normalized.split(separator: " ").map(String.init))

        let maker: ThunderstormAIProviderKind?
        let routerPrefix: String?
        if normalized.contains("openai") || normalized.contains("gpt") || words.contains("o1") || words.contains("o3") || words.contains("o4") {
            maker = .openAI
            routerPrefix = "openai/"
        } else if normalized.contains("anthropic") || normalized.contains("claude") {
            maker = .anthropic
            routerPrefix = "anthropic/"
        } else if normalized.contains("google") || normalized.contains("gemini") {
            maker = .google
            routerPrefix = "google/"
        } else {
            maker = nil
            routerPrefix = words.first.map { $0 + "/" }
        }

        let small = ["mini", "nano", "haiku", "flash", "lite", "small", "fast"]
        let large = ["opus", "pro", "large", "ultra", "max"]
        func sizeClass(_ text: String) -> Int {
            if small.contains(where: { text.contains($0) }) { return 0 }
            if large.contains(where: { text.contains($0) }) { return 2 }
            return 1
        }
        let wanted = sizeClass(normalized)

        let settings = ThunderstormAISettings.shared
        let candidates: [ThunderstormAIModel] = {
            if let maker {
                let direct = available.filter { settings.provider($0.ref.providerID)?.kind == maker }
                if !direct.isEmpty { return direct }
            }
            if let routerPrefix {
                let routed = available.filter {
                    settings.provider($0.ref.providerID)?.kind == .openRouter && $0.ref.modelID.lowercased().hasPrefix(routerPrefix)
                }
                if !routed.isEmpty { return routed }
            }
            return []
        }()
        guard !candidates.isEmpty else { return defaultModel }

        func score(_ model: ThunderstormAIModel) -> Int {
            let id = (model.ref.modelID + " " + model.name).lowercased()
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
            var points = words.reduce(0) { $0 + (id.contains($1) ? 2 : 0) }
            if sizeClass(id) == wanted { points += 3 }
            return points
        }
        return candidates.max { score($0) < score($1) }
    }

    // MARK: Asking

    /// Why `attachments` cannot go to `model`, or nil when they can, said
    /// with how the surface asking chooses another model.
    static func unsupportedAttachmentReason(
        _ attachments: [ThunderstormAIAttachmentPayload],
        for model: ThunderstormAIModel,
        hint: ThunderstormAIModelSwitchHint = .settings
    ) -> String? {
        guard attachments.contains(where: { $0.kind == .image }), !model.capabilities.contains(.images) else { return nil }
        switch hint {
        case .launcher:
            return String(localized: "\(model.name) cannot read pictures. Remove them, or choose another model with ⌘P.")
        case .chatWindow:
            return String(localized: "\(model.name) cannot read pictures. Remove them, or choose another model from the model button.")
        case .settings:
            return String(localized: "\(model.name) cannot read pictures. Choose another model in Settings.")
        }
    }

    /// The answer as it arrives. `model` nil uses the default model; the
    /// options' system prompt nil uses the user's own.
    static func stream(
        messages: [ThunderstormAIMessage],
        model: ThunderstormAIModel? = nil,
        options: ThunderstormAIOptions = ThunderstormAIOptions()
    ) -> AsyncThrowingStream<ThunderstormAIStreamEvent, Error> {
        do {
            let (client, prepared) = try prepare(messages: messages, model: model, options: options)
            return client.stream(model: prepared.model, messages: messages, options: prepared.options)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
    }

    /// Only the answer's text, as it arrives.
    static func text(
        messages: [ThunderstormAIMessage],
        model: ThunderstormAIModel? = nil,
        options: ThunderstormAIOptions = ThunderstormAIOptions()
    ) -> AsyncThrowingStream<String, Error> {
        let events = stream(messages: messages, model: model, options: options)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in events {
                        if case .text(let delta) = event { continuation.yield(delta) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The whole answer.
    static func complete(
        messages: [ThunderstormAIMessage],
        model: ThunderstormAIModel? = nil,
        options: ThunderstormAIOptions = ThunderstormAIOptions()
    ) async throws -> String {
        var result = ""
        for try await delta in text(messages: messages, model: model, options: options) {
            result += delta
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Building a request

    private struct Prepared {
        let model: String
        let options: ThunderstormAIOptions
    }

    private static func prepare(
        messages: [ThunderstormAIMessage],
        model requested: ThunderstormAIModel?,
        options: ThunderstormAIOptions
    ) throws -> (any ThunderstormAIProviderClient, Prepared) {
        guard isEnabled else { throw ThunderstormAIError.disabled }
        guard let model = requested ?? defaultModel else {
            throw ThunderstormAIError(kind: .noModel, message: String(localized: "No model can answer. Add a provider in Settings, Vela, AI."))
        }
        let settings = ThunderstormAISettings.shared
        guard let config = settings.provider(model.ref.providerID), config.isEnabled else {
            throw ThunderstormAIError(kind: .noModel, message: String(localized: "\(model.providerName) is switched off in Settings."))
        }
        if let reason = unsupportedAttachmentReason(messages.flatMap(\.attachments), for: model, hint: options.modelSwitchHint) {
            throw ThunderstormAIError(kind: .unsupportedAttachment, message: reason)
        }

        var prepared = options
        if prepared.systemPrompt == nil { prepared.systemPrompt = defaultSystemPrompt }
        if !model.capabilities.contains(.tools) { prepared.tools = [] }
        prepared.webSearch = prepared.webSearch && settings.allowsWebSearch && model.capabilities.contains(.webSearch)

        let caps = model.capabilities
        let client: any ThunderstormAIProviderClient
        switch config.kind {
        case .apple:
            guard ThunderstormAIOnDevice.status == .available else {
                throw ThunderstormAIError(kind: .unavailable, message: ThunderstormAIOnDevice.statusText)
            }
            // The whole prompt has to fit its small context: the
            // instructions, the new message and every file inlined into it.
            // Earlier turns are left out as needed; what was just asked
            // never is, so a request that cannot fit says so before it goes.
            let required = ThunderstormAIOnDeviceClient.requiredLength(messages: messages, systemPrompt: prepared.systemPrompt)
            guard required <= ThunderstormAIOnDevice.promptBudget else {
                throw ThunderstormAIError.tooLong(
                    for: model.name,
                    hint: options.modelSwitchHint,
                    hasAttachments: ThunderstormAIOnDeviceClient.newMessageHasAttachments(messages)
                )
            }
            client = ThunderstormAIOnDeviceClient(modelName: model.name)
        case .openAI:
            client = ThunderstormAIOpenAIResponsesClient(baseURL: config.effectiveBaseURL, apiKey: try key(config), providerName: config.name, capabilities: caps)
        case .anthropic:
            client = ThunderstormAIAnthropicClient(
                baseURL: config.effectiveBaseURL,
                apiKey: try key(config),
                providerName: config.name,
                capabilities: caps,
                shape: ThunderstormAIAnthropicShape.resolve(
                    modelID: model.ref.modelID,
                    metadata: ThunderstormAIModelCatalog.shared.listed(model.ref)
                )
            )
        case .google:
            client = ThunderstormAIGeminiClient(baseURL: config.effectiveBaseURL, apiKey: try key(config), providerName: config.name, capabilities: caps)
        case .openRouter:
            client = ThunderstormAIChatCompletionsClient(baseURL: config.effectiveBaseURL, apiKey: try key(config), providerName: config.name, capabilities: caps, isOpenRouter: true)
        case .compatible:
            client = ThunderstormAIChatCompletionsClient(baseURL: config.effectiveBaseURL, apiKey: settings.key(for: config.id), providerName: config.name, capabilities: caps, isOpenRouter: false)
        case .commandLine:
            guard let tool = ThunderstormAICommandLineTool.tool(forProviderID: config.id),
                  let path = ThunderstormAICommandLineTools.shared.path(for: tool) else {
                throw ThunderstormAIError(kind: .unavailable, message: String(localized: "\(config.name) was not found on this Mac."))
            }
            client = ThunderstormAICommandLineClient(tool: tool, path: path, fastServiceTier: model.fastServiceTier)
        }
        return (client, Prepared(model: model.ref.modelID, options: prepared))
    }

    private static func key(_ config: ThunderstormAIProviderConfig) throws -> String {
        guard let key = ThunderstormAISettings.shared.key(for: config.id), !key.isEmpty else {
            throw ThunderstormAIError.missingKey(config.name)
        }
        return key
    }
}
