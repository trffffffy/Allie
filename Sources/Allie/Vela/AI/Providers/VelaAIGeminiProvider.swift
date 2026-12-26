import DroppyKit
//
//  ThunderstormAIGeminiProvider.swift
//  Droppy
//
//  Google's Gemini API (`models/{model}:streamGenerateContent?alt=sse`),
//  from its public reference: pictures and PDFs as inline data, thinking
//  with a budget and its thoughts included, function calling, and grounding
//  with Google Search. A function call's thought signature goes back with
//  the call inside a tool loop, as the API asks.
//

import Foundation

struct ThunderstormAIGeminiClient: ThunderstormAIProviderClient {
    let baseURL: String
    let apiKey: String
    let providerName: String
    let capabilities: ThunderstormAICapabilities

    static func thinkingBudget(_ effort: ThunderstormAIReasoningEffort) -> Int? {
        switch effort {
        case .automatic, .none: return nil
        case .minimal, .low: return 1024
        case .medium: return 8192
        case .high, .xhigh, .max: return 24_576
        }
    }

    func stream(model: String, messages: [ThunderstormAIMessage], options: ThunderstormAIOptions) -> AsyncThrowingStream<ThunderstormAIStreamEvent, Error> {
        makeStream { continuation in
            let path = "/models/" + (model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model)
                + ":streamGenerateContent?alt=sse"
            let request = ThunderstormAIHTTP.request(
                try ThunderstormAIHTTP.url(baseURL, path),
                headers: ["x-goog-api-key": apiKey, "Accept": "text/event-stream"],
                json: requestBody(messages: messages, options: options)
            )
            var finish = ThunderstormAIFinish()
            var callIndex = 0
            var reportedSearch = false
            var sources: Set<String> = []
            for try await chunk in ThunderstormAIHTTP.events(request, providerName: providerName) {
                if let message = chunk["error"]?["message"]?.string {
                    throw ThunderstormAIError(kind: .provider, message: message)
                }
                if let usage = chunk["usageMetadata"] {
                    finish.inputTokens = usage["promptTokenCount"]?.thunderstormAIInt ?? finish.inputTokens
                    finish.outputTokens = usage["candidatesTokenCount"]?.thunderstormAIInt ?? finish.outputTokens
                }
                if chunk["promptFeedback"]?["blockReason"]?.string != nil {
                    finish.reason = .refused
                }
                guard let candidate = chunk["candidates"]?.array?.first else { continue }
                for part in candidate["content"]?["parts"]?.array ?? [] {
                    if let call = part["functionCall"] {
                        let id = call["id"]?.string ?? "call_\(callIndex)"
                        callIndex += 1
                        var toolCall = ThunderstormAIToolCall(
                            id: id,
                            name: call["name"]?.string ?? "",
                            arguments: (call["args"] ?? .object([:])).thunderstormAIString()
                        )
                        toolCall.signature = part["thoughtSignature"]?.string
                        continuation.yield(.toolCall(toolCall))
                        finish.reason = .toolCalls
                    } else if let text = part["text"]?.string, !text.isEmpty {
                        continuation.yield(part["thought"]?.bool == true ? .reasoning(text) : .text(text))
                    }
                }
                if let grounding = candidate["groundingMetadata"] {
                    if !reportedSearch, let queries = grounding["webSearchQueries"]?.array, !queries.isEmpty {
                        reportedSearch = true
                        continuation.yield(.webSearch(query: queries.compactMap(\.string).joined(separator: ", ")))
                    }
                    for source in grounding["groundingChunks"]?.array ?? [] {
                        guard let uri = source["web"]?["uri"]?.string, sources.insert(uri).inserted else { continue }
                        continuation.yield(.source(ThunderstormAISource(title: source["web"]?["title"]?.string ?? uri, url: uri)))
                    }
                }
                switch candidate["finishReason"]?.string {
                case "MAX_TOKENS": finish.reason = .maxTokens
                case "SAFETY", "PROHIBITED_CONTENT", "BLOCKLIST", "SPII", "RECITATION": finish.reason = .refused
                default: break
                }
            }
            continuation.yield(.finished(finish))
        }
    }

    private func requestBody(messages: [ThunderstormAIMessage], options: ThunderstormAIOptions) -> ThunderstormJSON {
        var contents: [(role: String, parts: [ThunderstormJSON])] = []
        func append(_ role: String, _ parts: [ThunderstormJSON]) {
            guard !parts.isEmpty else { return }
            if let last = contents.last, last.role == role {
                contents[contents.count - 1].parts += parts
            } else {
                contents.append((role, parts))
            }
        }

        for message in messages {
            switch message.role {
            case .user:
                var parts: [ThunderstormJSON] = []
                var text = message.text
                for attachment in message.attachments {
                    switch attachment.kind {
                    case .image where capabilities.contains(.images), .pdf where capabilities.contains(.pdfs):
                        if let data = attachment.data() {
                            parts.append(.object(["inlineData": .object([
                                "mimeType": .string(attachment.kind == .pdf ? "application/pdf" : attachment.mimeType),
                                "data": .string(data.base64EncodedString()),
                            ])]))
                        }
                    default:
                        if let inlined = attachment.inlinedText() { text = inlined + "\n\n" + text }
                    }
                }
                if !text.isEmpty || parts.isEmpty { parts.append(.object(["text": .string(text.isEmpty ? " " : text)])) }
                append("user", parts)
            case .assistant:
                var parts: [ThunderstormJSON] = []
                if !message.text.isEmpty { parts.append(.object(["text": .string(message.text)])) }
                for call in message.toolCalls {
                    var part: [String: ThunderstormJSON] = [
                        "functionCall": .object([
                            "name": .string(call.name),
                            "args": ThunderstormJSON.thunderstormAIParse(call.arguments),
                        ]),
                    ]
                    if let signature = call.signature { part["thoughtSignature"] = .string(signature) }
                    parts.append(.object(part))
                }
                append("model", parts)
            case .tool:
                append("user", [.object(["functionResponse": .object([
                    "name": .string(message.toolName ?? ""),
                    "response": .object([
                        (message.toolFailed ? "error" : "result"): .string(message.text),
                    ]),
                ])])])
            }
        }
        if contents.first?.role == "model" { contents.removeFirst() }

        var body: [String: ThunderstormJSON] = [
            "contents": .array(contents.map { .object(["role": .string($0.role), "parts": .array($0.parts)]) }),
        ]
        if let system = options.systemPrompt, !system.isEmpty {
            body["systemInstruction"] = .object(["parts": .array([.object(["text": .string(system)])])])
        }
        var generation: [String: ThunderstormJSON] = [:]
        if let temperature = options.temperature { generation["temperature"] = .number(temperature) }
        if let maxTokens = options.maxOutputTokens { generation["maxOutputTokens"] = .number(Double(maxTokens)) }
        if capabilities.contains(.reasoningEffort) {
            var thinking: [String: ThunderstormJSON] = ["includeThoughts": .bool(true)]
            if let budget = Self.thinkingBudget(options.reasoningEffort) {
                thinking["thinkingBudget"] = .number(Double(budget))
            }
            generation["thinkingConfig"] = .object(thinking)
        }
        if !generation.isEmpty { body["generationConfig"] = .object(generation) }
        if !options.tools.isEmpty {
            body["tools"] = .array([.object(["functionDeclarations": .array(options.tools.map { tool in
                .object([
                    "name": .string(tool.name),
                    "description": .string(tool.description),
                    "parameters": Self.openAPISchema(tool.inputSchema),
                ])
            })])])
        } else if options.webSearch, capabilities.contains(.webSearch) {
            // Search grounding goes alone: it does not mix with functions.
            body["tools"] = .array([.object(["google_search": .object([:])])])
        }
        return .object(body)
    }

    /// The part of JSON Schema Gemini's function declarations accept.
    static func openAPISchema(_ schema: ThunderstormJSON) -> ThunderstormJSON {
        let kept: Set<String> = ["type", "description", "properties", "required", "items", "enum", "format",
                                 "nullable", "anyOf", "minimum", "maximum", "minItems", "maxItems", "title"]
        switch schema {
        case .object(let fields):
            var result: [String: ThunderstormJSON] = [:]
            for (key, value) in fields where kept.contains(key) {
                switch key {
                case "properties":
                    if case .object(let properties) = value {
                        result[key] = .object(properties.mapValues(openAPISchema))
                    }
                case "items":
                    result[key] = openAPISchema(value)
                case "anyOf":
                    result[key] = .array((value.array ?? []).map(openAPISchema))
                case "type":
                    // A list of types ("string", "null") becomes one, nullable.
                    if let types = value.array?.compactMap(\.string) {
                        let real = types.filter { $0 != "null" }
                        result[key] = .string(real.first ?? "string")
                        if types.contains("null") { result["nullable"] = .bool(true) }
                    } else {
                        result[key] = value
                    }
                default:
                    result[key] = value
                }
            }
            if result["type"] == nil, result["properties"] != nil { result["type"] = .string("object") }
            return .object(result)
        default:
            return schema
        }
    }
}
