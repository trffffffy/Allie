import DroppyKit
//
//  ThunderstormAIAnthropicProvider.swift
//  Droppy
//
//  Anthropic's Messages API (`POST /messages`, streamed), from its public
//  reference: pictures and PDFs as content blocks, thinking and effort in the
//  shape the chosen model takes, tools, and Anthropic's own web search tool.
//
//  Claude models do not all take the same request (`ThunderstormAIAnthropicShape`):
//  current ones (Opus and Sonnet 4.6 and later, every 5.x, Fable, Mythos)
//  think adaptively and take an effort, and refuse a thinking budget or a
//  temperature with a 400; 3.7 to 4.5 take a thinking budget; older ones
//  take neither. The Models API says which when the provider's list came
//  from it, and the model's family says otherwise.
//
//  Within one reply's tool loop each round's assistant turn goes back
//  exactly as it was streamed: every thinking block with its own
//  signature (even one whose text is empty), server tool blocks, text and
//  tool calls, in order. A signed block is only valid beside what it was
//  produced with, so nothing is dropped, merged or rebuilt.
//

import Foundation

// MARK: - Which request a model takes

/// How one Claude model takes a request.
struct ThunderstormAIAnthropicShape: Equatable, Sendable {
    enum Thinking: Equatable, Sendable {
        /// `thinking: {type: adaptive}`, depth set by `output_config.effort`.
        /// A budget or a temperature is a 400.
        case adaptive
        /// `thinking: {type: enabled, budget_tokens}`.
        case budget
        /// No thinking at all.
        case none
    }

    var thinking: Thinking
    /// `output_config.effort` (low, medium, high), with adaptive thinking.
    var takesEffort: Bool
    /// `thinking.display`. Opus and Sonnet 4.6 summarize by default and
    /// never needed it; newer models omit the text unless asked.
    var takesThinkingDisplay: Bool
    /// `temperature`, when no thinking goes with the request. Never on a
    /// model that thinks adaptively (4.7 and later refuse it outright), and
    /// never on a name Droppy cannot place.
    var takesTemperature: Bool
    /// The most `max_tokens` the model allows.
    var maxOutputTokens: Int

    /// The model's shape: the Models API's word when the list came from it,
    /// else what its family takes.
    static func resolve(modelID: String, metadata: ThunderstormAIModelCatalog.Listed? = nil) -> ThunderstormAIAnthropicShape {
        var shape = family(modelID)
        guard let metadata else { return shape }
        if let thinking = metadata.thinking {
            switch thinking {
            case ThunderstormAIModelCatalog.Listed.adaptiveThinking:
                shape.thinking = .adaptive
                shape.takesEffort = metadata.takesEffort ?? true
                shape.takesThinkingDisplay = !isVersion46(modelID)
                shape.takesTemperature = false
            case ThunderstormAIModelCatalog.Listed.budgetThinking:
                shape.thinking = .budget
                shape.takesEffort = false
                shape.takesThinkingDisplay = false
            default:
                shape.thinking = .none
                shape.takesEffort = false
                shape.takesThinkingDisplay = false
            }
        }
        if let limit = metadata.maxOutputTokens, limit > 0 { shape.maxOutputTokens = limit }
        return shape
    }

    /// What a family takes, from the model id: "claude-opus-5-5",
    /// "claude-sonnet-4-5-20250929", "claude-3-7-sonnet-20250219",
    /// "anthropic.claude-haiku-4-5", "claude-fable-5-1".
    static func family(_ modelID: String) -> ThunderstormAIAnthropicShape {
        let adaptive = ThunderstormAIAnthropicShape(
            thinking: .adaptive, takesEffort: true, takesThinkingDisplay: true, takesTemperature: false, maxOutputTokens: 128_000
        )
        guard let parsed = parse(modelID) else {
            // A name Droppy cannot place (a proxy's alias): the request
            // every model takes, with room every model allows.
            return ThunderstormAIAnthropicShape(
                thinking: .none, takesEffort: false, takesThinkingDisplay: false, takesTemperature: false, maxOutputTokens: 8192
            )
        }
        if parsed.tier == "fable" || parsed.tier == "mythos" { return adaptive }
        let (major, minor) = (parsed.major, parsed.minor)
        if major >= 5 { return adaptive }
        if major == 4, minor >= 6, parsed.tier == "opus" || parsed.tier == "sonnet" {
            var shape = adaptive
            shape.takesThinkingDisplay = minor > 6
            return shape
        }
        if major == 4 {
            // Haiku 4.5, Sonnet 4 and 4.5, Opus 4, 4.1 and 4.5.
            let limit = parsed.tier == "opus" && minor < 5 ? 32_000 : 64_000
            return ThunderstormAIAnthropicShape(
                thinking: .budget, takesEffort: false, takesThinkingDisplay: false, takesTemperature: true, maxOutputTokens: limit
            )
        }
        if major == 3, minor >= 7 {
            return ThunderstormAIAnthropicShape(
                thinking: .budget, takesEffort: false, takesThinkingDisplay: false, takesTemperature: true, maxOutputTokens: 64_000
            )
        }
        let limit = major == 3 && minor >= 5 ? 8192 : 4096
        return ThunderstormAIAnthropicShape(
            thinking: .none, takesEffort: false, takesThinkingDisplay: false, takesTemperature: true, maxOutputTokens: limit
        )
    }

    private static func isVersion46(_ modelID: String) -> Bool {
        guard let parsed = parse(modelID) else { return false }
        return parsed.major == 4 && parsed.minor == 6
    }

    /// The tier ("opus", "sonnet", "haiku", "fable", "mythos") and version
    /// of a Claude model id. Dates (eight digits) are not versions.
    private static func parse(_ modelID: String) -> (tier: String, major: Int, minor: Int)? {
        let tiers: Set<String> = ["opus", "sonnet", "haiku", "fable", "mythos"]
        let tokens = modelID.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        guard let tierIndex = tokens.firstIndex(where: { tiers.contains($0) }) else { return nil }
        let tier = tokens[tierIndex]
        func version(_ slice: ArraySlice<String>) -> (Int, Int)? {
            let numbers = slice.prefix { $0.count <= 2 && Int($0) != nil }.compactMap { Int($0) }
            guard let major = numbers.first else { return nil }
            return (major, numbers.dropFirst().first ?? 0)
        }
        // "claude-opus-4-6": the version follows the tier.
        if let after = version(tokens[(tierIndex + 1)...]) {
            return (tier, after.0, after.1)
        }
        // "claude-3-7-sonnet": it comes before.
        if let claude = tokens[..<tierIndex].lastIndex(of: "claude"),
           let before = version(tokens[(claude + 1)..<tierIndex]) {
            return (tier, before.0, before.1)
        }
        // "claude-fable" with no number is still Fable.
        return tier == "fable" || tier == "mythos" ? (tier, 5, 0) : nil
    }

    // MARK: The request's numbers

    /// A thinking budget for an effort, on models that take one.
    static func thinkingBudget(_ effort: ThunderstormAIReasoningEffort) -> Int? {
        switch effort {
        case .automatic, .none: return nil
        case .minimal, .low: return 2048
        case .medium: return 8192
        case .high, .xhigh, .max: return 24_576
        }
    }

    /// Room for the answer itself, on top of any thinking budget.
    static let answerTokens = 8192
    /// Room for adaptive thinking and the answer together. A stream has no
    /// timeout to fear, and a high effort thinks at length before it writes.
    static let adaptiveTokens = 32_000
}

// MARK: - Client

struct ThunderstormAIAnthropicClient: ThunderstormAIProviderClient {
    let baseURL: String
    let apiKey: String
    let providerName: String
    let capabilities: ThunderstormAICapabilities
    let shape: ThunderstormAIAnthropicShape

    func stream(model: String, messages: [ThunderstormAIMessage], options: ThunderstormAIOptions) -> AsyncThrowingStream<ThunderstormAIStreamEvent, Error> {
        makeStream { continuation in
            let request = ThunderstormAIHTTP.request(
                try ThunderstormAIHTTP.url(baseURL, "/messages"),
                headers: [
                    "x-api-key": apiKey,
                    "anthropic-version": "2023-06-01",
                    "Accept": "text/event-stream",
                ],
                json: requestBody(model: model, messages: messages, options: options)
            )
            var finish = ThunderstormAIFinish()
            // Every block of the turn by index, as it is built up, so the
            // turn can go back exactly as it came within a tool loop.
            var blocks: [Int: [String: ThunderstormJSON]] = [:]
            var order: [Int] = []
            // A tool call's or a server tool's arguments as they arrive.
            var inputJSON: [Int: String] = [:]
            for try await event in ThunderstormAIHTTP.events(request, providerName: providerName) {
                switch event["type"]?.string ?? "" {
                case "message_start":
                    finish.inputTokens = event["message"]?["usage"]?["input_tokens"]?.thunderstormAIInt
                case "content_block_start":
                    let index = event["index"]?.thunderstormAIInt ?? 0
                    guard case .object(var block)? = event["content_block"] else { break }
                    if block["type"]?.string == "tool_use" || block["type"]?.string == "server_tool_use" {
                        inputJSON[index] = ""
                    }
                    if block["type"]?.string == "tool_use", block["id"]?.string == nil {
                        block["id"] = .string("toolu_" + UUID().uuidString.replacingOccurrences(of: "-", with: ""))
                    }
                    if blocks[index] == nil { order.append(index) }
                    blocks[index] = block
                case "content_block_delta":
                    let index = event["index"]?.thunderstormAIInt ?? 0
                    let delta = event["delta"]
                    switch delta?["type"]?.string {
                    // Each delta reads the block's text before writing it
                    // back: an optional-chained write holds `blocks`
                    // exclusively while its right-hand side runs.
                    case "text_delta":
                        if let text = delta?["text"]?.string {
                            let soFar = blocks[index]?["text"]?.string ?? ""
                            blocks[index]?["text"] = .string(soFar + text)
                            continuation.yield(.text(text))
                        }
                    case "thinking_delta":
                        if let text = delta?["thinking"]?.string {
                            let soFar = blocks[index]?["thinking"]?.string ?? ""
                            blocks[index]?["thinking"] = .string(soFar + text)
                            continuation.yield(.reasoning(text))
                        }
                    case "signature_delta":
                        if let signature = delta?["signature"]?.string {
                            let soFar = blocks[index]?["signature"]?.string ?? ""
                            blocks[index]?["signature"] = .string(soFar + signature)
                            continuation.yield(.reasoningSignature(signature))
                        }
                    case "input_json_delta":
                        if let partial = delta?["partial_json"]?.string { inputJSON[index, default: ""] += partial }
                    case "citations_delta":
                        if let citation = delta?["citation"] {
                            var citations = blocks[index]?["citations"]?.array ?? []
                            citations.append(citation)
                            blocks[index]?["citations"] = .array(citations)
                            if let url = citation["url"]?.string {
                                continuation.yield(.source(ThunderstormAISource(title: citation["title"]?.string ?? url, url: url)))
                            }
                        }
                    default:
                        break
                    }
                case "content_block_stop":
                    let index = event["index"]?.thunderstormAIInt ?? 0
                    guard let block = blocks[index] else { break }
                    if let json = inputJSON.removeValue(forKey: index) {
                        // An empty argument list streams no JSON at all.
                        let input = json.isEmpty ? (block["input"] ?? .object([:])) : ThunderstormJSON.thunderstormAIParse(json)
                        blocks[index]?["input"] = input
                        if block["type"]?.string == "server_tool_use" {
                            if block["name"]?.string == "web_search" {
                                continuation.yield(.webSearch(query: input["query"]?.string))
                            }
                        } else {
                            continuation.yield(.toolCall(ThunderstormAIToolCall(
                                id: block["id"]?.string ?? "",
                                name: block["name"]?.string ?? "",
                                arguments: json.isEmpty ? "{}" : json
                            )))
                        }
                    }
                case "message_delta":
                    switch event["delta"]?["stop_reason"]?.string {
                    case "tool_use": finish.reason = .toolCalls
                    case "max_tokens": finish.reason = .maxTokens
                    case "refusal": finish.reason = .refused
                    case "pause_turn": finish.reason = .paused
                    default: break
                    }
                    if let output = event["usage"]?["output_tokens"]?.thunderstormAIInt { finish.outputTokens = output }
                case "error":
                    let message = event["error"]?["message"]?.string ?? String(localized: "\(providerName) could not answer.")
                    throw ThunderstormAIError(kind: .provider, message: message)
                default:
                    break
                }
            }
            // A block still open was cut off; nothing of it can go back.
            let turn: [ThunderstormJSON] = order.compactMap { index in
                guard inputJSON[index] == nil, let block = blocks[index] else { return nil }
                return Self.replayable(block)
            }
            if !turn.isEmpty { continuation.yield(.assistantContent(.array(turn))) }
            continuation.yield(.finished(finish))
        }
    }

    /// A streamed block as a request carries it back: unchanged, except
    /// that a text block nothing was written into is left out (the API
    /// refuses an empty text block). A thinking block is never left out,
    /// even with empty text: its signature is what counts.
    private static func replayable(_ block: [String: ThunderstormJSON]) -> ThunderstormJSON? {
        // A field the stream opened as null (a text block's citations) is
        // one the request leaves out.
        let block = block.filter { !$0.value.isNull }
        if block["type"]?.string == "text", (block["text"]?.string ?? "").isEmpty, block["citations"] == nil {
            return nil
        }
        return .object(block)
    }

    private func requestBody(model: String, messages: [ThunderstormAIMessage], options: ThunderstormAIOptions) -> ThunderstormJSON {
        // Turns alternate: tool results ride in a user turn, and two turns
        // of the same side in a row (a reply that failed) become one.
        var turns: [(role: String, content: [ThunderstormJSON])] = []
        func append(_ role: String, _ blocks: [ThunderstormJSON]) {
            guard !blocks.isEmpty else { return }
            if let last = turns.last, last.role == role {
                turns[turns.count - 1].content += blocks
            } else {
                turns.append((role, blocks))
            }
        }

        for message in messages {
            switch message.role {
            case .user:
                var blocks: [ThunderstormJSON] = []
                var text = message.text
                for attachment in message.attachments {
                    switch attachment.kind {
                    case .image where capabilities.contains(.images):
                        if let data = attachment.data() {
                            blocks.append(.object([
                                "type": .string("image"),
                                "source": .object([
                                    "type": .string("base64"),
                                    "media_type": .string(attachment.mimeType),
                                    "data": .string(data.base64EncodedString()),
                                ]),
                            ]))
                        }
                    case .pdf where capabilities.contains(.pdfs):
                        if let data = attachment.data() {
                            blocks.append(.object([
                                "type": .string("document"),
                                "title": .string(attachment.name),
                                "source": .object([
                                    "type": .string("base64"),
                                    "media_type": .string("application/pdf"),
                                    "data": .string(data.base64EncodedString()),
                                ]),
                            ]))
                        }
                    default:
                        if let inlined = attachment.inlinedText() { text = inlined + "\n\n" + text }
                    }
                }
                if !text.isEmpty || blocks.isEmpty {
                    blocks.append(.object(["type": .string("text"), "text": .string(text.isEmpty ? " " : text)]))
                }
                append("user", blocks)
            case .assistant:
                // A round of this reply's tool loop: back exactly as it came.
                if case .array(let streamed)? = message.providerContent, !streamed.isEmpty {
                    append("assistant", streamed)
                    continue
                }
                var blocks: [ThunderstormJSON] = []
                if !message.text.isEmpty {
                    blocks.append(.object(["type": .string("text"), "text": .string(message.text)]))
                }
                for call in message.toolCalls {
                    blocks.append(.object([
                        "type": .string("tool_use"),
                        "id": .string(call.id),
                        "name": .string(call.name),
                        "input": ThunderstormJSON.thunderstormAIParse(call.arguments),
                    ]))
                }
                append("assistant", blocks)
            case .tool:
                append("user", [.object([
                    "type": .string("tool_result"),
                    "tool_use_id": .string(message.toolCallID ?? ""),
                    "content": .string(message.text.isEmpty ? " " : message.text),
                    "is_error": .bool(message.toolFailed),
                ])])
            }
        }
        // The conversation must open with the user.
        while turns.first?.role == "assistant" { turns.removeFirst() }

        var body: [String: ThunderstormJSON] = [
            "model": .string(model),
            "messages": .array(turns.map { .object(["role": .string($0.role), "content": .array($0.content)]) }),
            "stream": .bool(true),
        ]
        let limit = shape.maxOutputTokens
        var maxTokens: Int
        switch shape.thinking {
        case .adaptive:
            // Thinking is the model's to decide; the effort says how deep.
            // Never a budget and never a temperature: both are a 400.
            var thinking: [String: ThunderstormJSON] = ["type": .string("adaptive")]
            if shape.takesThinkingDisplay { thinking["display"] = .string("summarized") }
            body["thinking"] = .object(thinking)
            if shape.takesEffort, options.reasoningEffort != .automatic {
                body["output_config"] = .object(["effort": .string(options.reasoningEffort.rawValue)])
            }
            maxTokens = options.maxOutputTokens ?? ThunderstormAIAnthropicShape.adaptiveTokens
        case .budget:
            maxTokens = options.maxOutputTokens ?? ThunderstormAIAnthropicShape.answerTokens
            var thinks = false
            if var budget = ThunderstormAIAnthropicShape.thinkingBudget(options.reasoningEffort) {
                maxTokens = min(max(maxTokens, budget + ThunderstormAIAnthropicShape.answerTokens), limit)
                // The budget must stay under max_tokens, and at least 1024.
                budget = min(budget, maxTokens - 1024)
                if budget >= 1024 {
                    body["thinking"] = .object(["type": .string("enabled"), "budget_tokens": .number(Double(budget))])
                    thinks = true
                }
            }
            // Thinking and a temperature never go together.
            if !thinks, shape.takesTemperature, let temperature = options.temperature {
                body["temperature"] = .number(min(max(temperature, 0), 1))
            }
        case .none:
            maxTokens = options.maxOutputTokens ?? ThunderstormAIAnthropicShape.answerTokens
            if shape.takesTemperature, let temperature = options.temperature {
                body["temperature"] = .number(min(max(temperature, 0), 1))
            }
        }
        body["max_tokens"] = .number(Double(min(max(maxTokens, 1), limit)))
        if let system = options.systemPrompt, !system.isEmpty {
            body["system"] = .string(system)
        }
        var tools: [ThunderstormJSON] = options.tools.map { tool in
            .object([
                "name": .string(tool.name),
                "description": .string(tool.description),
                "input_schema": tool.inputSchema,
            ])
        }
        if options.webSearch, capabilities.contains(.webSearch) {
            tools.append(.object([
                "type": .string("web_search_20250305"),
                "name": .string("web_search"),
                "max_uses": .number(5),
            ]))
        }
        if !tools.isEmpty { body["tools"] = .array(tools) }
        return .object(body)
    }
}
