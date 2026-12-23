import DroppyKit
//
//  ThunderstormAIOpenAIProvider.swift
//  Droppy
//
//  Two wires from OpenAI's public API reference:
//
//  - OpenAI itself through the Responses API (`POST /responses`), which
//    streams reasoning summaries, runs its own web search tool, and reads
//    pictures and PDFs. Nothing is stored on OpenAI's side (`store: false`).
//  - OpenRouter and any OpenAI-compatible server through Chat Completions
//    (`POST /chat/completions`), the shape local servers speak. Reasoning
//    arrives as `reasoning` or `reasoning_content` deltas, or between
//    <think> tags in the text, and is shown apart from the answer either way.
//

import Foundation

/// Every provider streams the same events for the same messages.
protocol ThunderstormAIProviderClient: Sendable {
    func stream(model: String, messages: [ThunderstormAIMessage], options: ThunderstormAIOptions) -> AsyncThrowingStream<ThunderstormAIStreamEvent, Error>
}

extension ThunderstormAIProviderClient {
    /// Runs `body` as the stream's producer; cancelling the consumer cancels it.
    func makeStream(
        _ body: @escaping @Sendable (AsyncThrowingStream<ThunderstormAIStreamEvent, Error>.Continuation) async throws -> Void
    ) -> AsyncThrowingStream<ThunderstormAIStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await body(continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: ThunderstormAIHTTP.translate(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

enum ThunderstormAIDataURL {
    static func make(mimeType: String, data: Data) -> String {
        "data:" + mimeType + ";base64," + data.base64EncodedString()
    }
}

// MARK: - OpenAI (Responses)

struct ThunderstormAIOpenAIResponsesClient: ThunderstormAIProviderClient {
    let baseURL: String
    let apiKey: String
    let providerName: String
    let capabilities: ThunderstormAICapabilities

    func stream(model: String, messages: [ThunderstormAIMessage], options: ThunderstormAIOptions) -> AsyncThrowingStream<ThunderstormAIStreamEvent, Error> {
        makeStream { continuation in
            let body = requestBody(model: model, messages: messages, options: options)
            let request = ThunderstormAIHTTP.request(
                try ThunderstormAIHTTP.url(baseURL, "/responses"),
                headers: ["Authorization": "Bearer " + apiKey, "Accept": "text/event-stream"],
                json: body
            )
            var finish = ThunderstormAIFinish()
            var sawToolCall = false
            for try await event in ThunderstormAIHTTP.events(request, providerName: providerName) {
                switch event["type"]?.string ?? "" {
                case "response.output_text.delta":
                    if let delta = event["delta"]?.string { continuation.yield(.text(delta)) }
                case "response.reasoning_summary_text.delta":
                    if let delta = event["delta"]?.string { continuation.yield(.reasoning(delta)) }
                case "response.reasoning_summary_part.added":
                    if (event["summary_index"]?.thunderstormAIInt ?? 0) > 0 { continuation.yield(.reasoning("\n\n")) }
                case "response.output_text.annotation.added":
                    let annotation = event["annotation"]
                    if annotation?["type"]?.string == "url_citation", let url = annotation?["url"]?.string {
                        continuation.yield(.source(ThunderstormAISource(title: annotation?["title"]?.string ?? url, url: url)))
                    }
                case "response.output_item.done":
                    let item = event["item"]
                    switch item?["type"]?.string {
                    case "function_call":
                        sawToolCall = true
                        continuation.yield(.toolCall(ThunderstormAIToolCall(
                            id: item?["call_id"]?.string ?? UUID().uuidString,
                            name: item?["name"]?.string ?? "",
                            arguments: item?["arguments"]?.string ?? "{}"
                        )))
                    case "web_search_call":
                        continuation.yield(.webSearch(query: item?["action"]?["query"]?.string))
                    default:
                        break
                    }
                case "response.completed", "response.incomplete":
                    let response = event["response"]
                    finish.inputTokens = response?["usage"]?["input_tokens"]?.thunderstormAIInt
                    finish.outputTokens = response?["usage"]?["output_tokens"]?.thunderstormAIInt
                    if response?["incomplete_details"]?["reason"]?.string == "max_output_tokens" {
                        finish.reason = .maxTokens
                    } else if response?["incomplete_details"]?["reason"]?.string == "content_filter" {
                        finish.reason = .refused
                    }
                case "response.failed":
                    let message = event["response"]?["error"]?["message"]?.string ?? String(localized: "\(providerName) could not answer.")
                    throw ThunderstormAIError(kind: .provider, message: message)
                case "error":
                    let message = event["message"]?.string ?? event["error"]?["message"]?.string ?? String(localized: "\(providerName) could not answer.")
                    throw ThunderstormAIError(kind: .provider, message: message)
                default:
                    break
                }
            }
            if sawToolCall, finish.reason == .completed { finish.reason = .toolCalls }
            continuation.yield(.finished(finish))
        }
    }

    private func requestBody(model: String, messages: [ThunderstormAIMessage], options: ThunderstormAIOptions) -> ThunderstormJSON {
        var input: [ThunderstormJSON] = []
        for message in messages {
            switch message.role {
            case .user:
                var content: [ThunderstormJSON] = []
                var text = message.text
                for attachment in message.attachments {
                    switch attachment.kind {
                    case .image where capabilities.contains(.images):
                        if let data = attachment.data() {
                            content.append(.object([
                                "type": .string("input_image"),
                                "image_url": .string(ThunderstormAIDataURL.make(mimeType: attachment.mimeType, data: data)),
                            ]))
                        }
                    case .pdf where capabilities.contains(.pdfs):
                        if let data = attachment.data() {
                            content.append(.object([
                                "type": .string("input_file"),
                                "filename": .string(attachment.name),
                                "file_data": .string(ThunderstormAIDataURL.make(mimeType: "application/pdf", data: data)),
                            ]))
                        }
                    default:
                        if let inlined = attachment.inlinedText() { text = inlined + "\n\n" + text }
                    }
                }
                content.insert(.object(["type": .string("input_text"), "text": .string(text)]), at: 0)
                input.append(.object(["role": .string("user"), "content": .array(content)]))
            case .assistant:
                if !message.text.isEmpty {
                    input.append(.object(["role": .string("assistant"), "content": .string(message.text)]))
                }
                for call in message.toolCalls {
                    input.append(.object([
                        "type": .string("function_call"),
                        "call_id": .string(call.id),
                        "name": .string(call.name),
                        "arguments": .string(call.arguments),
                    ]))
                }
            case .tool:
                input.append(.object([
                    "type": .string("function_call_output"),
                    "call_id": .string(message.toolCallID ?? ""),
                    "output": .string(message.text),
                ]))
            }
        }

        var body: [String: ThunderstormJSON] = [
            "model": .string(model),
            "input": .array(input),
            "stream": .bool(true),
            "store": .bool(false),
        ]
        if let system = options.systemPrompt, !system.isEmpty {
            body["instructions"] = .string(system)
        }
        if capabilities.contains(.reasoningEffort) {
            var reasoning: [String: ThunderstormJSON] = ["summary": .string("auto")]
            if options.reasoningEffort != .automatic {
                reasoning["effort"] = .string(options.reasoningEffort.rawValue)
            }
            body["reasoning"] = .object(reasoning)
        } else if let temperature = options.temperature {
            body["temperature"] = .number(temperature)
        }
        if let maxTokens = options.maxOutputTokens {
            body["max_output_tokens"] = .number(Double(maxTokens))
        }
        var tools: [ThunderstormJSON] = options.tools.map { tool in
            .object([
                "type": .string("function"),
                "name": .string(tool.name),
                "description": .string(tool.description),
                "parameters": tool.inputSchema,
            ])
        }
        if options.webSearch, capabilities.contains(.webSearch) {
            tools.append(.object(["type": .string("web_search")]))
        }
        if !tools.isEmpty { body["tools"] = .array(tools) }
        return .object(body)
    }
}

// MARK: - Chat Completions (OpenRouter, compatible servers)

struct ThunderstormAIChatCompletionsClient: ThunderstormAIProviderClient {
    let baseURL: String
    let apiKey: String?
    let providerName: String
    let capabilities: ThunderstormAICapabilities
    /// OpenRouter's own fields: its web plugin and reasoning switch.
    let isOpenRouter: Bool

    func stream(model: String, messages: [ThunderstormAIMessage], options: ThunderstormAIOptions) -> AsyncThrowingStream<ThunderstormAIStreamEvent, Error> {
        makeStream { continuation in
            var headers = ["Accept": "text/event-stream"]
            if let apiKey, !apiKey.isEmpty { headers["Authorization"] = "Bearer " + apiKey }
            if isOpenRouter {
                headers["HTTP-Referer"] = "https://getdroppy.app"
                headers["X-Title"] = "Droppy"
            }
            let request = ThunderstormAIHTTP.request(
                try ThunderstormAIHTTP.url(baseURL, "/chat/completions"),
                headers: headers,
                json: requestBody(model: model, messages: messages, options: options)
            )
            var finish = ThunderstormAIFinish()
            var calls: [Int: (id: String, name: String, arguments: String)] = [:]
            var splitter = ThunderstormAIThinkTagSplitter()
            var searched = false
            for try await chunk in ThunderstormAIHTTP.events(request, providerName: providerName) {
                if let message = chunk["error"]?["message"]?.string {
                    throw ThunderstormAIError(kind: .provider, message: message)
                }
                if let usage = chunk["usage"], !usage.isNull {
                    finish.inputTokens = usage["prompt_tokens"]?.thunderstormAIInt
                    finish.outputTokens = usage["completion_tokens"]?.thunderstormAIInt
                }
                guard let choice = chunk["choices"]?.array?.first else { continue }
                let delta = choice["delta"]
                if let reasoning = delta?["reasoning"]?.string ?? delta?["reasoning_content"]?.string, !reasoning.isEmpty {
                    continuation.yield(.reasoning(reasoning))
                }
                if let content = delta?["content"]?.string, !content.isEmpty {
                    for piece in splitter.feed(content) {
                        continuation.yield(piece.isReasoning ? .reasoning(piece.text) : .text(piece.text))
                    }
                }
                for annotation in delta?["annotations"]?.array ?? [] {
                    guard let citation = annotation["url_citation"], let url = citation["url"]?.string else { continue }
                    if !searched {
                        searched = true
                        continuation.yield(.webSearch(query: nil))
                    }
                    continuation.yield(.source(ThunderstormAISource(title: citation["title"]?.string ?? url, url: url)))
                }
                for call in delta?["tool_calls"]?.array ?? [] {
                    let index = call["index"]?.thunderstormAIInt ?? 0
                    var entry = calls[index] ?? (id: "", name: "", arguments: "")
                    if let id = call["id"]?.string, !id.isEmpty { entry.id = id }
                    if let name = call["function"]?["name"]?.string { entry.name += name }
                    if let arguments = call["function"]?["arguments"]?.string { entry.arguments += arguments }
                    calls[index] = entry
                }
                switch choice["finish_reason"]?.string {
                case "length": finish.reason = .maxTokens
                case "content_filter": finish.reason = .refused
                case "tool_calls": finish.reason = .toolCalls
                default: break
                }
            }
            for piece in splitter.flush() {
                continuation.yield(piece.isReasoning ? .reasoning(piece.text) : .text(piece.text))
            }
            for index in calls.keys.sorted() {
                guard let call = calls[index], !call.name.isEmpty else { continue }
                continuation.yield(.toolCall(ThunderstormAIToolCall(
                    id: call.id.isEmpty ? "call_\(index)" : call.id,
                    name: call.name,
                    arguments: call.arguments.isEmpty ? "{}" : call.arguments
                )))
                finish.reason = .toolCalls
            }
            continuation.yield(.finished(finish))
        }
    }

    private func requestBody(model: String, messages: [ThunderstormAIMessage], options: ThunderstormAIOptions) -> ThunderstormJSON {
        var list: [ThunderstormJSON] = []
        if let system = options.systemPrompt, !system.isEmpty {
            list.append(.object(["role": .string("system"), "content": .string(system)]))
        }
        for message in messages {
            switch message.role {
            case .user:
                var parts: [ThunderstormJSON] = []
                var text = message.text
                for attachment in message.attachments {
                    switch attachment.kind {
                    case .image where capabilities.contains(.images):
                        if let data = attachment.data() {
                            parts.append(.object([
                                "type": .string("image_url"),
                                "image_url": .object(["url": .string(ThunderstormAIDataURL.make(mimeType: attachment.mimeType, data: data))]),
                            ]))
                        }
                    case .pdf where capabilities.contains(.pdfs) && isOpenRouter:
                        if let data = attachment.data() {
                            parts.append(.object([
                                "type": .string("file"),
                                "file": .object([
                                    "filename": .string(attachment.name),
                                    "file_data": .string(ThunderstormAIDataURL.make(mimeType: "application/pdf", data: data)),
                                ]),
                            ]))
                        }
                    default:
                        if let inlined = attachment.inlinedText() { text = inlined + "\n\n" + text }
                    }
                }
                if parts.isEmpty {
                    // Plain text, the form every server takes.
                    list.append(.object(["role": .string("user"), "content": .string(text)]))
                } else {
                    parts.insert(.object(["type": .string("text"), "text": .string(text)]), at: 0)
                    list.append(.object(["role": .string("user"), "content": .array(parts)]))
                }
            case .assistant:
                var entry: [String: ThunderstormJSON] = [
                    "role": .string("assistant"),
                    "content": message.text.isEmpty && !message.toolCalls.isEmpty ? .null : .string(message.text),
                ]
                if !message.toolCalls.isEmpty {
                    entry["tool_calls"] = .array(message.toolCalls.map { call in
                        .object([
                            "id": .string(call.id),
                            "type": .string("function"),
                            "function": .object(["name": .string(call.name), "arguments": .string(call.arguments)]),
                        ])
                    })
                }
                list.append(.object(entry))
            case .tool:
                list.append(.object([
                    "role": .string("tool"),
                    "tool_call_id": .string(message.toolCallID ?? ""),
                    "content": .string(message.text),
                ]))
            }
        }

        var body: [String: ThunderstormJSON] = [
            "model": .string(model),
            "messages": .array(list),
            "stream": .bool(true),
            "stream_options": .object(["include_usage": .bool(true)]),
        ]
        if let temperature = options.temperature { body["temperature"] = .number(temperature) }
        if let maxTokens = options.maxOutputTokens { body["max_tokens"] = .number(Double(maxTokens)) }
        if !options.tools.isEmpty {
            body["tools"] = .array(options.tools.map { tool in
                .object([
                    "type": .string("function"),
                    "function": .object([
                        "name": .string(tool.name),
                        "description": .string(tool.description),
                        "parameters": tool.inputSchema,
                    ]),
                ])
            })
        }
        if isOpenRouter {
            if capabilities.contains(.reasoningEffort) {
                var reasoning: [String: ThunderstormJSON] = [:]
                if options.reasoningEffort != .automatic { reasoning["effort"] = .string(options.reasoningEffort.rawValue) }
                body["reasoning"] = .object(reasoning)
            }
            if options.webSearch {
                body["plugins"] = .array([.object(["id": .string("web")])])
            }
        }
        return .object(body)
    }
}

// MARK: - <think> tags

/// Splits text that carries its reasoning between <think> and </think>
/// (what local reasoning models do) into reasoning and answer, across
/// chunk boundaries.
struct ThunderstormAIThinkTagSplitter: Sendable {
    struct Piece: Sendable {
        let text: String
        let isReasoning: Bool
    }

    private var inside = false
    private var pending = ""
    private var sawAnswer = false

    mutating func feed(_ chunk: String) -> [Piece] {
        pending += chunk
        var pieces: [Piece] = []
        while true {
            let tag = inside ? "</think>" : "<think>"
            if let range = pending.range(of: tag) {
                let before = String(pending[..<range.lowerBound])
                // Only an opening tag before any answer counts.
                if !inside, sawAnswer || !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    emit(String(pending[..<range.upperBound]), into: &pieces)
                    pending = String(pending[range.upperBound...])
                    continue
                }
                emit(before, into: &pieces)
                inside.toggle()
                pending = String(pending[range.upperBound...])
                continue
            }
            // Keep back what could be the start of a tag.
            let keep = partialTagSuffix(of: pending, tag: tag)
            let ready = String(pending.dropLast(keep))
            emit(ready, into: &pieces)
            pending = String(pending.suffix(keep))
            return pieces
        }
    }

    mutating func flush() -> [Piece] {
        var pieces: [Piece] = []
        emit(pending, into: &pieces)
        pending = ""
        return pieces
    }

    private mutating func emit(_ text: String, into pieces: inout [Piece]) {
        guard !text.isEmpty else { return }
        if !inside { sawAnswer = sawAnswer || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        pieces.append(Piece(text: text, isReasoning: inside))
    }

    private func partialTagSuffix(of text: String, tag: String) -> Int {
        var length = min(tag.count - 1, text.count)
        while length > 0 {
            if tag.hasPrefix(String(text.suffix(length))) { return length }
            length -= 1
        }
        return 0
    }
}
