import AllieKit
//
//  VelaAI.swift
//  Droppy
//
//  Vela's AI, as the rest of Droppy uses it. One small API over
//  every provider: the model on this Mac (Apple's Foundation Models), API
//  keys for OpenAI, Anthropic, Google Gemini, OpenRouter and any
//  OpenAI-compatible server (local ones included), and command-line AI
//  tools the user already signed in to. AI chat, the quick actions and
//  extensions' AI all go through here.
//
//  Use it like this (everything on the main actor):
//
//      guard VelaAI.isEnabled else { return }        // the user's consent
//      let model = VelaAI.quickModel                 // or .defaultModel, or a picked one
//      var options = VelaAIOptions(reasoningEffort: .low)
//      options.systemPrompt = "Fix the grammar. Answer with the text only."
//      for try await event in VelaAI.stream(
//          messages: [.user(selection)], model: model, options: options
//      ) {
//          if case .text(let delta) = event { output += delta }
//      }
//
//  - `isEnabled`: AI is on. Off until the user turns it on in Settings;
//    every call fails with `VelaAIError.disabled` while it is off.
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
enum VelaAI {
    // MARK: State

    /// The user turned AI on (Settings, Vela, AI).
    static var isEnabled: Bool {
        VelaAISettings.shared.isEnabled
    }

    /// On, with at least one model to answer.
    static var isReady: Bool {
        isEnabled && defaultModel != nil
    }

    // MARK: Models

    /// Every model the user can pick now, on this Mac first.
    static var models: [VelaAIModel] {
        VelaAIModelCatalog.shared.availableModels
    }

    static func model(_ ref: VelaAIModelRef) -> VelaAIModel? {
        guard let config = VelaAISettings.shared.provider(ref.providerID),
              VelaAISettings.shared.isUsable(config) else { return nil }
        return VelaAIModelCatalog.shared.model(for: ref)
    }

    /// A stored "provider/model" key, when that model can answer now.
    static func model(forKey key: String) -> VelaAIModel? {
        VelaAIModelRef(key: key).flatMap { model($0) }
    }

    /// The default model in Settings, else the first that can answer.
    static var defaultModel: VelaAIModel? {
        model(forKey: VelaAISettings.shared.defaultModelKey) ?? models.first
    }

    /// For a quick question (text sent from root search with Tab, "Ask AI").
    static var quickModel: VelaAIModel? {
        model(forKey: VelaAISettings.shared.quickModelKey) ?? defaultModel
    }

    static var defaultReasoningEffort: VelaAIReasoningEffort {
        VelaAISettings.shared.reasoningEffort
    }

    /// The user's own instructions; empty for none.
    static var defaultSystemPrompt: String {
        VelaAISettings.shared.systemPrompt
    }

    /// The nearest enabled model for another app's model name, as
    /// extensions name them ("OpenAI_GPT4o-mini", "Anthropic_Claude_Opus",
    /// "Google_Gemini_2.5_Flash"). Same maker first (directly, else through
    /// OpenRouter), then the same size class; the default model when
    /// nothing is close.
    static func model(forExternalName name: String) -> VelaAIModel? {
        let available = models
        guard !available.isEmpty else { return nil }
        let normalized = name.lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        let words = Set(normalized.split(separator: " ").map(String.init))

        let maker: VelaAIProviderKind?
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

        let settings = VelaAISettings.shared
        let candidates: [VelaAIModel] = {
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

        func score(_ model: VelaAIModel) -> Int {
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
        _ attachments: [VelaAIAttachmentPayload],
        for model: VelaAIModel,
        hint: VelaAIModelSwitchHint = .settings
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
        messages: [VelaAIMessage],
        model: VelaAIModel? = nil,
        options: VelaAIOptions = VelaAIOptions()
    ) -> AsyncThrowingStream<VelaAIStreamEvent, Error> {
        do {
            let (client, prepared) = try prepare(messages: messages, model: model, options: options)
            return client.stream(model: prepared.model, messages: messages, options: prepared.options)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
    }

    /// Only the answer's text, as it arrives.
    static func text(
        messages: [VelaAIMessage],
        model: VelaAIModel? = nil,
        options: VelaAIOptions = VelaAIOptions()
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
        messages: [VelaAIMessage],
        model: VelaAIModel? = nil,
        options: VelaAIOptions = VelaAIOptions()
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
        let options: VelaAIOptions
    }

    private static func prepare(
        messages: [VelaAIMessage],
        model requested: VelaAIModel?,
        options: VelaAIOptions
    ) throws -> (any VelaAIProviderClient, Prepared) {
        guard isEnabled else { throw VelaAIError.disabled }
        guard let model = requested ?? defaultModel else {
            throw VelaAIError(kind: .noModel, message: String(localized: "No model can answer. Add a provider in Settings, Vela, AI."))
        }
        let settings = VelaAISettings.shared
        guard let config = settings.provider(model.ref.providerID), config.isEnabled else {
            throw VelaAIError(kind: .noModel, message: String(localized: "\(model.providerName) is switched off in Settings."))
        }
        if let reason = unsupportedAttachmentReason(messages.flatMap(\.attachments), for: model, hint: options.modelSwitchHint) {
            throw VelaAIError(kind: .unsupportedAttachment, message: reason)
        }

        var prepared = options
        if prepared.systemPrompt == nil { prepared.systemPrompt = defaultSystemPrompt }
        if !model.capabilities.contains(.tools) { prepared.tools = [] }
        prepared.webSearch = prepared.webSearch && settings.allowsWebSearch && model.capabilities.contains(.webSearch)

        let caps = model.capabilities
        let client: any VelaAIProviderClient
        switch config.kind {
        case .apple:
            guard VelaAIOnDevice.status == .available else {
                throw VelaAIError(kind: .unavailable, message: VelaAIOnDevice.statusText)
            }
            // The whole prompt has to fit its small context: the
            // instructions, the new message and every file inlined into it.
            // Earlier turns are left out as needed; what was just asked
            // never is, so a request that cannot fit says so before it goes.
            let required = VelaAIOnDeviceClient.requiredLength(messages: messages, systemPrompt: prepared.systemPrompt)
            guard required <= VelaAIOnDevice.promptBudget else {
                throw VelaAIError.tooLong(
                    for: model.name,
                    hint: options.modelSwitchHint,
                    hasAttachments: VelaAIOnDeviceClient.newMessageHasAttachments(messages)
                )
            }
            client = VelaAIOnDeviceClient(modelName: model.name)
        case .openAI:
            client = VelaAIOpenAIResponsesClient(baseURL: config.effectiveBaseURL, apiKey: try key(config), providerName: config.name, capabilities: caps)
        case .anthropic:
            client = VelaAIAnthropicClient(
                baseURL: config.effectiveBaseURL,
                apiKey: try key(config),
                providerName: config.name,
                capabilities: caps,
                shape: VelaAIAnthropicShape.resolve(
                    modelID: model.ref.modelID,
                    metadata: VelaAIModelCatalog.shared.listed(model.ref)
                )
            )
        case .google:
            client = VelaAIGeminiClient(baseURL: config.effectiveBaseURL, apiKey: try key(config), providerName: config.name, capabilities: caps)
        case .openRouter:
            client = VelaAIChatCompletionsClient(baseURL: config.effectiveBaseURL, apiKey: try key(config), providerName: config.name, capabilities: caps, isOpenRouter: true)
        case .compatible:
            client = VelaAIChatCompletionsClient(baseURL: config.effectiveBaseURL, apiKey: settings.key(for: config.id), providerName: config.name, capabilities: caps, isOpenRouter: false)
        case .commandLine:
            guard let tool = VelaAICommandLineTool.tool(forProviderID: config.id),
                  let path = VelaAICommandLineTools.shared.path(for: tool) else {
                throw VelaAIError(kind: .unavailable, message: String(localized: "\(config.name) was not found on this Mac."))
            }
            client = VelaAICommandLineClient(tool: tool, path: path, fastServiceTier: model.fastServiceTier)
        }
        return (client, Prepared(model: model.ref.modelID, options: prepared))
    }

    private static func key(_ config: VelaAIProviderConfig) throws -> String {
        guard let key = VelaAISettings.shared.key(for: config.id), !key.isEmpty else {
            throw VelaAIError.missingKey(config.name)
        }
        return key
    }
}
