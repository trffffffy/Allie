import DroppyKit
//
//  ThunderstormAICommandLineProvider.swift
//  Droppy
//
//  Command-line AI tools the user already installed and signed in to, as
//  providers. Each is off until switched on, found on the login shell's PATH
//  (or at a path the user gives), and labelled for what it is: the tool runs
//  with its own account, settings and limits, and its output can change
//  with its versions. The prompt goes in on standard input, never as an
//  argument, and the answer is read as it is printed. Text only.
//

import Combine
import Foundation

struct ThunderstormAICommandLineTool: Sendable, Identifiable {
    let id: String
    /// The product's own name, shown as is.
    let name: String
    let executable: String
    /// What makes it answer once and exit, reading the prompt from stdin.
    let arguments: [String]

    var providerID: String { ThunderstormAIProviderID.commandLinePrefix + id }

    var hasModelCatalog: Bool { id == "claude" || id == "codex" }

    /// Keep the provider's own model ids intact, including aliases such as
    /// Claude's `opus[1m]`. Only Default leaves its model choice to the CLI.
    func arguments(model: String, options: ThunderstormAIOptions, fastServiceTier: String? = nil) throws -> [String] {
        var result = arguments
        let readsPromptFromStandardInput = id == "codex" && result.last == "-"
        if readsPromptFromStandardInput { result.removeLast() }
        if !model.isEmpty, model != "default" { result += ["--model", model] }
        switch id {
        case "claude":
            if options.reasoningEffort != .automatic { result += ["--effort", options.reasoningEffort.rawValue] }
            result += ["--settings", options.fastMode ? #"{"fastMode":true}"# : #"{"fastMode":false}"#]
        case "codex":
            if options.reasoningEffort != .automatic {
                result += ["--config", "model_reasoning_effort=\"\(options.reasoningEffort.rawValue)\""]
            }
            if let fastServiceTier {
                // Codex's config uses the same tier ids as app-server.
                // Explicit Default also overrides a faster user config.
                let tier = options.fastMode ? fastServiceTier : "default"
                let encoder = JSONEncoder()
                encoder.outputFormatting = .withoutEscapingSlashes
                let encoded = try encoder.encode(tier)
                result += ["--config", "service_tier=" + String(decoding: encoded, as: UTF8.self)]
            }
        default:
            break
        }
        if readsPromptFromStandardInput { result.append("-") }
        return result
    }

    static let all: [ThunderstormAICommandLineTool] = [
        ThunderstormAICommandLineTool(id: "claude", name: "Claude Code", executable: "claude", arguments: ["-p", "--output-format", "text"]),
        ThunderstormAICommandLineTool(id: "codex", name: "Codex", executable: "codex", arguments: ["exec", "--skip-git-repo-check", "-"]),
        ThunderstormAICommandLineTool(id: "gemini", name: "Gemini CLI", executable: "gemini", arguments: []),
    ]

    static func tool(forProviderID id: String) -> ThunderstormAICommandLineTool? {
        all.first { $0.providerID == id }
    }
}

/// Where each tool is, as the login shell finds it.
@MainActor
final class ThunderstormAICommandLineTools: ObservableObject {
    static let shared = ThunderstormAICommandLineTools()

    /// Found paths by tool id; a missing entry was not found (or not looked for).
    @Published private(set) var paths: [String: String] = [:]
    @Published private(set) var isSearching = false
    private var searched = false

    private init() {}

    /// The path to run: the user's own when set, else the one found.
    func path(for tool: ThunderstormAICommandLineTool) -> String? {
        let override = ThunderstormAISettings.shared.provider(tool.providerID)?.commandPath
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !override.isEmpty {
            let expanded = (override as NSString).expandingTildeInPath
            return FileManager.default.isExecutableFile(atPath: expanded) ? expanded : nil
        }
        return paths[tool.id]
    }

    func searchIfNeeded() {
        guard !searched else { return }
        search()
    }

    /// Catalog discovery may be the first caller, before the Settings
    /// search has finished. Resolve the same executable without racing it.
    func resolvePath(for tool: ThunderstormAICommandLineTool) async -> String? {
        if let resolved = path(for: tool) { return resolved }
        let override = ThunderstormAISettings.shared.provider(tool.providerID)?.commandPath
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard override.isEmpty, let resolved = await Self.locate(tool.executable) else { return nil }
        paths[tool.id] = resolved
        return path(for: tool)
    }

    /// Asks the login shell where each tool is (`command -v`).
    func search() {
        guard !isSearching else { return }
        isSearching = true
        searched = true
        Task { @MainActor in
            var found: [String: String] = [:]
            for tool in ThunderstormAICommandLineTool.all {
                if let path = await Self.locate(tool.executable) { found[tool.id] = path }
            }
            self.paths = found
            self.isSearching = false
        }
    }

    @concurrent
    private nonisolated static func locate(_ executable: String) async -> String? {
        let process = ThunderstormAIProcess(shellCommand: "command -v \"$1\"", arguments: [executable])
        let collected = ThunderstormAILineCollector()
        let exit = ThunderstormAIProcessExit()
        process.onOutput = { collected.append($0) }
        process.onExit = { status, _ in exit.finish(status) }
        let watchdog = Task {
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            process.terminate()
            exit.finish(-1)
        }
        defer { watchdog.cancel() }
        let status: Int32 = await withTaskCancellationHandler {
            await withOneShotContinuation { continuation in
                exit.install(continuation)
                do {
                    try Task.checkCancellation()
                    try process.start()
                    process.closeInput()
                } catch {
                    exit.finish(-1)
                }
            }
        } onCancel: {
            process.terminate()
            exit.finish(-1)
        }
        guard status == 0 else { return nil }
        let path = collected.text.split(whereSeparator: \.isNewline).last.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return path.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }
}

/// A process may exit while its timeout or cancellation is also arriving.
private final class ThunderstormAIProcessExit: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Int32?
    private var continuation: OneShotContinuation<Int32, Never>?

    func install(_ continuation: OneShotContinuation<Int32, Never>) {
        lock.lock()
        if let result {
            lock.unlock()
            continuation.resume(returning: result)
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    func finish(_ status: Int32) {
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        result = status
        let continuation = continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: status)
    }
}

/// Text gathered from a process's output, read once it ended.
final class ThunderstormAILineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = ""

    func append(_ text: String) {
        lock.lock()
        storage += text
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

// MARK: - Model catalogs

/// The same discovery protocols Droppy Code uses: Claude's initialize
/// control response and Codex's app-server model/list. No user turn is sent.
enum ThunderstormAICommandLineCatalog {
    private static let claudeEfforts: [ThunderstormAIReasoningEffort] = [.low, .medium, .high, .xhigh, .max]

    /// Claude's primary catalog policy is shared with Droppy Code: these
    /// stable aliases remain selectable while the CLI supplies current
    /// names, capabilities and any additional models for this account.
    private static let claudeSeed: [ThunderstormAIModelCatalog.Listed] = [
        .init(id: "default", name: "Default", capabilities: ThunderstormAICapabilities.reasoningEffort.rawValue, detail: "Claude Code's recommended model", reasoningEfforts: claudeEfforts, supportsFastMode: true),
        .init(id: "opus", name: "Opus", capabilities: ThunderstormAICapabilities.reasoningEffort.rawValue, reasoningEfforts: claudeEfforts, supportsFastMode: true),
        .init(id: "claude-fable-5-1[1m]", name: "Fable", capabilities: ThunderstormAICapabilities.reasoningEffort.rawValue, detail: "Fable 5.1 · Most capable for your hardest and longest-running tasks", reasoningEfforts: claudeEfforts),
        .init(id: "sonnet", name: "Sonnet", capabilities: ThunderstormAICapabilities.reasoningEffort.rawValue, reasoningEfforts: claudeEfforts),
        .init(id: "haiku", name: "Haiku", capabilities: 0, reasoningEfforts: []),
    ]

    static func initialModels(for tool: ThunderstormAICommandLineTool) -> [ThunderstormAIModelCatalog.Listed] {
        tool.id == "claude" ? claudeSeed : []
    }

    private nonisolated static func mergedClaudeCatalog(_ live: [ThunderstormAIModelCatalog.Listed]) -> [ThunderstormAIModelCatalog.Listed] {
        var merged = claudeSeed
        for option in live {
            if let index = merged.firstIndex(where: { $0.id == option.id }) {
                var kept = merged[index]
                if option.id != "default", !option.name.isEmpty, option.name != option.id { kept.name = option.name }
                if let efforts = option.reasoningEfforts, !efforts.isEmpty {
                    kept.reasoningEfforts = efforts
                    kept.capabilities = ThunderstormAICapabilities.reasoningEffort.rawValue
                }
                if let detail = option.detail, !detail.isEmpty { kept.detail = detail }
                if option.supportsFastMode == true { kept.supportsFastMode = true }
                if option.defaultReasoningEffort != nil { kept.defaultReasoningEffort = option.defaultReasoningEffort }
                merged[index] = kept
            } else {
                merged.append(option)
            }
        }
        return merged
    }

    @concurrent
    nonisolated static func fetch(tool: ThunderstormAICommandLineTool, path: String) async throws -> [ThunderstormAIModelCatalog.Listed] {
        let arguments: [String]
        switch tool.id {
        case "claude":
            arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--no-session-persistence", "--setting-sources", "user,project,local"]
        case "codex":
            arguments = ["app-server"]
        default:
            return []
        }
        let connection = ThunderstormAICatalogConnection(path: path, arguments: arguments, tool: tool)
        let watchdog = Task {
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            connection.stop(ThunderstormAIError(kind: .unavailable, message: String(localized: "\(tool.name) model discovery timed out. Try refreshing again.")))
        }
        defer {
            watchdog.cancel()
            connection.stop(CancellationError())
        }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try connection.start()
            if tool.id == "claude" {
                let response = try await connection.request(id: "models", message: .object([
                    "type": .string("control_request"),
                    "request_id": .string("models"),
                    "request": .object(["subtype": .string("initialize"), "hooks": .null]),
                ]))
                guard let entries = response["models"]?.array else {
                    throw ThunderstormAIError(kind: .provider, message: String(localized: "Claude Code did not return its models."))
                }
                let models = entries.compactMap(claudeModel)
                guard !models.isEmpty else {
                    throw ThunderstormAIError(kind: .provider, message: String(localized: "Claude Code did not return any available models."))
                }
                return mergedClaudeCatalog(models)
            }

            _ = try await connection.request(id: "initialize", message: .object([
                "id": .string("initialize"), "method": .string("initialize"),
                "params": .object([
                    "clientInfo": .object(["name": .string("droppy-thunderstorm"), "title": .string("Droppy Thunderstorm"), "version": .string(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1")]),
                    "capabilities": .object(["experimentalApi": .bool(true)]),
                ]),
            ]))
            try await connection.send(.object(["method": .string("initialized")]))
            var models: [ThunderstormAIModelCatalog.Listed] = []
            var cursor: ThunderstormJSON = .null
            var seenCursors: Set<String> = []
            for page in 0..<10 {
                var params: [String: ThunderstormJSON] = [:]
                if !cursor.isNull { params["cursor"] = cursor }
                let id = "models-\(page)"
                let response = try await connection.request(id: id, message: .object([
                    "id": .string(id), "method": .string("model/list"), "params": .object(params),
                ]))
                guard let entries = response["data"]?.array else {
                    throw ThunderstormAIError(kind: .provider, message: String(localized: "Codex did not return its models."))
                }
                models += entries.compactMap(codexModel)
                cursor = response["nextCursor"] ?? .null
                if cursor.isNull {
                    guard !models.isEmpty else {
                        throw ThunderstormAIError(kind: .provider, message: String(localized: "Codex did not return any available models."))
                    }
                    return models
                }
                guard let key = cursor.string, seenCursors.insert(key).inserted else { break }
            }
            throw ThunderstormAIError(kind: .provider, message: String(localized: "Codex did not finish returning its model list."))
        } onCancel: {
            connection.stop(CancellationError())
        }
    }

    private nonisolated static func claudeModel(_ entry: ThunderstormJSON) -> ThunderstormAIModelCatalog.Listed? {
        guard let id = entry["value"]?.string, !id.isEmpty else { return nil }
        let efforts = (entry["supportedEffortLevels"]?.array ?? []).compactMap { $0.string.flatMap(ThunderstormAIReasoningEffort.init(rawValue:)) }
        return ThunderstormAIModelCatalog.Listed(
            id: id,
            name: entry["displayName"]?.string ?? id,
            capabilities: efforts.isEmpty ? 0 : ThunderstormAICapabilities.reasoningEffort.rawValue,
            detail: entry["description"]?.string,
            reasoningEfforts: efforts,
            supportsFastMode: entry["supportsFastMode"]?.bool ?? false
        )
    }

    private nonisolated static func codexModel(_ entry: ThunderstormJSON) -> ThunderstormAIModelCatalog.Listed? {
        guard entry["hidden"]?.bool != true, let id = entry["id"]?.string, !id.isEmpty else { return nil }
        let efforts = (entry["supportedReasoningEfforts"]?.array ?? []).compactMap { $0["reasoningEffort"]?.string.flatMap(ThunderstormAIReasoningEffort.init(rawValue:)) }
        let fastTier = (entry["serviceTiers"]?.array ?? []).lazy.compactMap { tier -> String? in
            guard let id = tier["id"]?.string else { return nil }
            let label = "\(id) \(tier["name"]?.string ?? "")".lowercased()
            return label.contains("fast") || label.contains("priority") ? id : nil
        }.first
        return ThunderstormAIModelCatalog.Listed(
            id: id,
            name: entry["displayName"]?.string ?? id,
            capabilities: efforts.isEmpty ? 0 : ThunderstormAICapabilities.reasoningEffort.rawValue,
            detail: entry["description"]?.string,
            reasoningEfforts: efforts,
            defaultReasoningEffort: entry["defaultReasoningEffort"]?.string.flatMap(ThunderstormAIReasoningEffort.init(rawValue:)),
            supportsFastMode: fastTier != nil,
            fastServiceTier: fastTier
        )
    }
}

/// A short-lived, bounded JSON-lines connection. A response, process exit,
/// timeout and cancellation all remove a pending reply under the same lock.
private final class ThunderstormAICatalogConnection: @unchecked Sendable {
    private let process: ThunderstormAIProcess
    private let tool: ThunderstormAICommandLineTool
    private let lock = NSLock()
    private var buffer = ""
    private var pending: [String: OneShotContinuation<ThunderstormJSON, any Error>] = [:]
    private var failure: (any Error)?

    init(path: String, arguments: [String], tool: ThunderstormAICommandLineTool) {
        self.tool = tool
        process = ThunderstormAIProcess(shellCommand: "exec " + ThunderstormShell.quoted(path) + " \"$@\"", arguments: arguments)
    }

    func start() throws {
        process.onOutput = { [weak self] in self?.receive($0) }
        process.onExit = { [weak self] _, tail in
            guard let self else { return }
            let detail = tail.split(whereSeparator: \.isNewline).suffix(3).joined(separator: " ")
            let message = String(localized: "\(self.tool.name) model discovery stopped before it finished.")
            self.stop(ThunderstormAIError(kind: .provider, message: detail.isEmpty ? message : message + " " + String(detail.prefix(300))))
        }
        try process.start()
    }

    func request(id: String, message: ThunderstormJSON) async throws -> ThunderstormJSON {
        try Task.checkCancellation()
        return try await withOneShotThrowingContinuation { continuation in
            lock.lock()
            if let failure {
                lock.unlock()
                continuation.resume(throwing: failure)
                return
            }
            pending[id] = continuation
            lock.unlock()
            Task {
                do { try await send(message) } catch { stop(error) }
            }
        }
    }

    func send(_ message: ThunderstormJSON) async throws {
        let data = try JSONSerialization.data(withJSONObject: message.foundationValue)
        try await process.writeAsync(String(decoding: data, as: UTF8.self) + "\n")
    }

    func stop(_ error: any Error) {
        lock.lock()
        guard failure == nil else { lock.unlock(); return }
        failure = error
        let replies = Array(pending.values)
        pending.removeAll()
        buffer = ""
        lock.unlock()
        for reply in replies { reply.resume(throwing: error) }
        process.terminate()
    }

    private func receive(_ text: String) {
        lock.lock()
        guard failure == nil else { lock.unlock(); return }
        buffer += text
        guard buffer.utf8.count <= 4 * 1024 * 1024 else {
            lock.unlock()
            stop(ThunderstormAIError(kind: .provider, message: String(localized: "\(tool.name) returned a model response that was too large.")))
            return
        }
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: "\n") {
            lines.append(String(buffer[..<newline]))
            buffer.removeSubrange(...newline)
        }
        lock.unlock()
        for line in lines {
            guard let data = line.data(using: .utf8), let value = try? JSONSerialization.jsonObject(with: data) else { continue }
            let message = ThunderstormJSON(any: value)
            let id: String?
            let result: ThunderstormJSON?
            let error: ThunderstormJSON?
            if tool.id == "claude" {
                guard message["type"]?.string == "control_response" else { continue }
                id = message["response"]?["request_id"]?.string
                result = message["response"]?["response"]
                error = message["response"]?["error"]
            } else {
                id = message["id"]?.string
                result = message["result"]
                error = message["error"]
            }
            guard let id else { continue }
            lock.lock()
            let reply = pending.removeValue(forKey: id)
            lock.unlock()
            guard let reply else { continue }
            if let error, !error.isNull {
                let detail = error.string ?? error["message"]?.string ?? String(localized: "Model discovery failed.")
                reply.resume(throwing: ThunderstormAIError(kind: .provider, message: String(detail.prefix(500))))
            } else if let result {
                reply.resume(returning: result)
            } else {
                reply.resume(throwing: ThunderstormAIError(kind: .provider, message: String(localized: "\(tool.name) returned an incomplete model response.")))
            }
        }
    }
}

// MARK: - Client

struct ThunderstormAICommandLineClient: ThunderstormAIProviderClient {
    let tool: ThunderstormAICommandLineTool
    let path: String
    let fastServiceTier: String?

    init(tool: ThunderstormAICommandLineTool, path: String, fastServiceTier: String? = nil) {
        self.tool = tool
        self.path = path
        self.fastServiceTier = fastServiceTier
    }

    func stream(model: String, messages: [ThunderstormAIMessage], options: ThunderstormAIOptions) -> AsyncThrowingStream<ThunderstormAIStreamEvent, Error> {
        let tool = self.tool
        let path = self.path
        let systemPrompt = options.systemPrompt
        let arguments: [String]
        do {
            arguments = try tool.arguments(model: model, options: options, fastServiceTier: fastServiceTier)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
        return AsyncThrowingStream { continuation in
            let process = ThunderstormAIProcess(
                shellCommand: "exec " + ThunderstormShell.quoted(path) + " \"$@\"",
                arguments: arguments
            )
            process.onOutput = { text in continuation.yield(.text(text)) }
            process.onExit = { status, errorTail in
                if status == 0 {
                    continuation.yield(.finished(ThunderstormAIFinish()))
                    continuation.finish()
                } else {
                    let detail = errorTail.split(whereSeparator: \.isNewline).suffix(3).joined(separator: " ")
                    let message = detail.isEmpty
                        ? String(localized: "\(tool.name) stopped with an error.")
                        : String(localized: "\(tool.name) stopped with an error.") + " " + String(detail.prefix(300))
                    continuation.finish(throwing: ThunderstormAIError(kind: .provider, message: message))
                }
            }
            let writer = Task.detached(priority: .userInitiated) {
                do {
                    // The whole conversation: these tools have large
                    // contexts, and a long chat has to remember how it
                    // began. Built here, since attached files are read in.
                    var input = ThunderstormAIOnDeviceClient.prompt(from: messages, budget: nil)
                    if let systemPrompt, !systemPrompt.isEmpty {
                        input = systemPrompt + "\n\n" + input
                    }
                    try Task.checkCancellation()
                    try process.start()
                    try Task.checkCancellation()
                    // A long prompt can fill the pipe while the CLI starts.
                    // Writing it must never hold the chat's main actor.
                    process.write(input)
                    process.closeInput()
                } catch is CancellationError {
                    process.terminate()
                    continuation.finish(throwing: CancellationError())
                } catch {
                    process.terminate()
                    continuation.finish(throwing: ThunderstormAIError(
                        kind: .unavailable,
                        message: String(localized: "\(tool.name) could not start.")
                    ))
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination {
                    writer.cancel()
                    process.terminate()
                }
            }
        }
    }
}
