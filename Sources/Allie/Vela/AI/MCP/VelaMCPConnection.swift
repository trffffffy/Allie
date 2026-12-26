import DroppyKit
//
//  ThunderstormMCPConnection.swift
//  Droppy
//
//  One MCP server, spoken to as the Model Context Protocol's public
//  specification describes (revision 2025-06-18): JSON-RPC 2.0 messages,
//  over a local server's standard input and output one per line, or to a
//  remote server as Streamable HTTP (each message POSTed; the answer comes
//  back as JSON or as a stream of server-sent events, and the session id the
//  server hands out rides on every later request).
//
//  Droppy is a client that only lists and calls tools. A server's own
//  requests are answered (ping) or declined (everything else). Every request
//  has a deadline and stops when the task waiting on it is cancelled; every
//  waiting caller is answered exactly once (`withOneShotThrowingContinuation`).
//

import Foundation

struct ThunderstormMCPError: LocalizedError, Sendable {
    let message: String
    /// The server wants the user to sign in (Settings, the server's page).
    var needsSignIn = false

    var errorDescription: String? { message }
}

/// A tool a server offers.
struct ThunderstormMCPToolInfo: Sendable {
    let name: String
    let description: String
    let inputSchema: ThunderstormJSON
}

actor ThunderstormMCPConnection {
    enum Endpoint: Sendable {
        case local(command: String, environment: [String: String])
        case remote(url: URL, headers: [String: String], serverID: UUID, usesOAuth: Bool)
    }

    private enum ProcessEvent: Sendable {
        case message(ThunderstormJSON)
        case ended(Int32, String)
    }

    static let protocolVersion = "2025-06-18"

    let endpoint: Endpoint
    let name: String
    private(set) var lastUsed = Date()
    private(set) var isOpen = false
    private var transportOpen = false

    private var process: ThunderstormAIProcess?
    private var reader: Task<Void, Never>?
    private var pending: [Int: OneShotContinuation<ThunderstormJSON, any Error>] = [:]
    private var transmissions: [Int: Task<Void, Never>] = [:]
    private var deadlines: [Int: Task<Void, Never>] = [:]
    private var nextID = 1
    private var sessionID: String?

    init(endpoint: Endpoint, name: String) {
        self.endpoint = endpoint
        self.name = name
    }

    var isLocal: Bool {
        if case .local = endpoint { return true }
        return false
    }

    /// A single command runs as the shell itself (`exec`), so stopping the
    /// server signals the server rather than a shell that would leave it
    /// running with the pipes open. A command line with more than one
    /// command in it (`cd … && node …`, a pipe) runs as written.
    static func execCommand(_ command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let compound = ["&&", "||", ";", "|", "&", "\n", "(", ")", "`", "$("]
        guard !trimmed.hasPrefix("exec "), !compound.contains(where: { trimmed.contains($0) }) else { return command }
        // `NAME=value tool …` sets a variable for the tool; after `exec`
        // the shell would look for a program called "NAME=value".
        if let first = trimmed.split(whereSeparator: \.isWhitespace).first, first.contains("=") { return command }
        return "exec " + trimmed
    }

    // MARK: Opening and closing

    func open() async throws {
        try Task.checkCancellation()
        guard !isOpen else { return }
        if case .local(let command, let environment) = endpoint {
            let (stream, continuation) = AsyncStream<ProcessEvent>.makeStream()
            let splitter = ThunderstormMCPLineSplitter()
            let process = ThunderstormAIProcess(
                shellCommand: Self.execCommand(command),
                environment: environment,
                workingDirectory: FileManager.default.homeDirectoryForCurrentUser
            )
            process.onOutput = { text in
                for line in splitter.feed(text) {
                    guard let data = line.data(using: .utf8),
                          let object = try? JSONSerialization.jsonObject(with: data) else { continue }
                    continuation.yield(.message(ThunderstormJSON(any: object)))
                }
            }
            process.onExit = { status, tail in
                // Exit follows every final JSON response in the same reader.
                continuation.yield(.ended(status, tail))
                continuation.finish()
            }
            do {
                try process.start()
            } catch {
                throw ThunderstormMCPError(message: String(localized: "\(name) could not start."))
            }
            self.process = process
            reader = Task { [weak self] in
                for await event in stream {
                    switch event {
                    case .message(let message): await self?.handle(message)
                    case .ended(let status, let tail): await self?.processEnded(status: status, errorTail: tail)
                    }
                }
            }
        }
        transportOpen = true
        do {
            _ = try await request("initialize", params: .object([
                "protocolVersion": .string(Self.protocolVersion),
                "capabilities": .object([:]),
                "clientInfo": .object([
                    "name": .string("Droppy"),
                    "version": .string(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"),
                ]),
            ]), timeout: 60)
            try await notify("notifications/initialized")
            try Task.checkCancellation()
            guard transportOpen else { throw CancellationError() }
            isOpen = true
        } catch {
            close()
            throw error
        }
    }

    func close() {
        isOpen = false
        transportOpen = false
        for id in Array(pending.keys) {
            finish(id, .failure(ThunderstormMCPError(message: String(localized: "\(name) was stopped."))))
        }
        reader?.cancel()
        reader = nil
        if let process {
            // The way the specification ends a local server: its input
            // closes, then it is asked to stop, then made to.
            process.closeInputAfterWriting()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { process.terminate() }
            self.process = nil
        }
        if case .remote(let url, let headers, _, _) = endpoint, let sessionID {
            var request = URLRequest(url: url)
            request.httpMethod = "DELETE"
            request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
            for (header, value) in headers { request.setValue(value, forHTTPHeaderField: header) }
            Task.detached { _ = try? await ThunderstormAIHTTP.session.data(for: request) }
        }
        sessionID = nil
    }

    private func processEnded(status: Int32, errorTail: String) {
        guard transportOpen else { return }
        isOpen = false
        transportOpen = false
        process = nil
        let detail = errorTail.split(whereSeparator: \.isNewline).suffix(2).joined(separator: " ")
        let message = detail.isEmpty
            ? String(localized: "\(name) stopped.")
            : String(localized: "\(name) stopped.") + " " + String(detail.prefix(300))
        for id in Array(pending.keys) {
            finish(id, .failure(ThunderstormMCPError(message: message)))
        }
    }

    // MARK: Tools

    func listTools() async throws -> [ThunderstormMCPToolInfo] {
        var tools: [ThunderstormMCPToolInfo] = []
        var cursor: String?
        repeat {
            let params: ThunderstormJSON? = cursor.map { .object(["cursor": .string($0)]) }
            let result = try await request("tools/list", params: params, timeout: 60)
            for tool in result["tools"]?.array ?? [] {
                guard let name = tool["name"]?.string else { continue }
                tools.append(ThunderstormMCPToolInfo(
                    name: name,
                    description: tool["description"]?.string ?? tool["title"]?.string ?? "",
                    inputSchema: tool["inputSchema"] ?? .object(["type": .string("object"), "properties": .object([:])])
                ))
            }
            cursor = result["nextCursor"]?.string
        } while cursor != nil && tools.count < 500
        return tools
    }

    /// The tool's answer as text, and whether it reports an error.
    func callTool(_ name: String, arguments: ThunderstormJSON) async throws -> (text: String, isError: Bool) {
        let result = try await request("tools/call", params: .object([
            "name": .string(name),
            "arguments": arguments,
        ]), timeout: 300)
        var pieces: [String] = []
        for item in result["content"]?.array ?? [] {
            switch item["type"]?.string {
            case "text":
                if let text = item["text"]?.string { pieces.append(text) }
            case "image":
                pieces.append("[image: \(item["mimeType"]?.string ?? "picture")]")
            case "audio":
                pieces.append("[audio]")
            case "resource":
                let resource = item["resource"]
                pieces.append(resource?["text"]?.string ?? resource?["uri"]?.string ?? "[resource]")
            case "resource_link":
                pieces.append(item["uri"]?.string ?? "[resource]")
            default:
                break
            }
        }
        if pieces.isEmpty, let structured = result["structuredContent"], !structured.isNull {
            pieces.append(structured.thunderstormAIString())
        }
        return (pieces.joined(separator: "\n"), result["isError"]?.bool ?? false)
    }

    // MARK: JSON-RPC

    func request(_ method: String, params: ThunderstormJSON? = nil, timeout: TimeInterval) async throws -> ThunderstormJSON {
        try Task.checkCancellation()
        guard transportOpen else { throw ThunderstormMCPError(message: String(localized: "\(name) is not running.")) }
        lastUsed = Date()
        let id = nextID
        nextID += 1
        var body: [String: ThunderstormJSON] = [
            "jsonrpc": .string("2.0"),
            "id": .number(Double(id)),
            "method": .string(method),
        ]
        if let params { body["params"] = params }
        let message = ThunderstormJSON.object(body)
        let serverName = name
        return try await withTaskCancellationHandler {
            try await withOneShotThrowingContinuation { continuation in
                pending[id] = continuation
                transmissions[id] = Task { await self.transmitRequest(message, id: id) }
                deadlines[id] = Task {
                    do {
                        try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    } catch { return }
                    self.finish(id, .failure(ThunderstormMCPError(message: String(localized: "\(serverName) did not answer in time."))))
                }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func notify(_ method: String, params: ThunderstormJSON? = nil) async throws {
        var body: [String: ThunderstormJSON] = ["jsonrpc": .string("2.0"), "method": .string(method)]
        if let params { body["params"] = params }
        try await transmit(.object(body))
    }

    private func transmitRequest(_ message: ThunderstormJSON, id: Int) async {
        do {
            try Task.checkCancellation()
            try await transmit(message)
        } catch {
            finish(id, .failure(error))
        }
    }

    private func finish(_ id: Int, _ result: Result<ThunderstormJSON, Error>, receivedResponse: Bool = false) {
        guard let continuation = pending.removeValue(forKey: id) else { return }
        let transmission = transmissions.removeValue(forKey: id)
        if receivedResponse, isLocal {
            // A fast child can answer before the stdin worker returns from
            // write. Its response proves that write arrived intact; cancelling
            // it now would stop a healthy shared server.
        } else {
            transmission?.cancel()
        }
        deadlines.removeValue(forKey: id)?.cancel()
        switch result {
        case .success(let value): continuation.resume(returning: value)
        case .failure(let error): continuation.resume(throwing: error)
        }
    }

    private func cancel(_ id: Int) {
        guard pending[id] != nil else { return }
        finish(id, .failure(CancellationError()))
        guard transportOpen else { return }
        Task {
            try? await self.notify("notifications/cancelled", params: .object(["requestId": .number(Double(id))]))
        }
    }

    private func handle(_ message: ThunderstormJSON) async {
        if case .array(let batch) = message {
            for entry in batch { await handle(entry) }
            return
        }
        if let method = message["method"]?.string {
            // A request from the server; notifications need no answer.
            guard let id = message["id"], !id.isNull else { return }
            let reply: ThunderstormJSON = method == "ping"
                ? .object(["jsonrpc": .string("2.0"), "id": id, "result": .object([:])])
                : .object(["jsonrpc": .string("2.0"), "id": id, "error": .object([
                    "code": .number(-32601),
                    "message": .string("Method not found"),
                ])])
            try? await transmit(reply)
            return
        }
        guard let id = message["id"]?.thunderstormAIInt ?? message["id"]?.string.flatMap({ Int($0) }) else { return }
        if let error = message["error"], !error.isNull {
            finish(id, .failure(ThunderstormMCPError(message: error["message"]?.string ?? String(localized: "\(name) reported an error."))), receivedResponse: true)
        } else {
            finish(id, .success(message["result"] ?? .null), receivedResponse: true)
        }
    }

    // MARK: Transports

    private func transmit(_ message: ThunderstormJSON) async throws {
        try Task.checkCancellation()
        guard transportOpen else { throw CancellationError() }
        switch endpoint {
        case .local:
            guard let process else { throw ThunderstormMCPError(message: String(localized: "\(name) is not running.")) }
            try await process.writeAsync(message.thunderstormAIString() + "\n")
        case .remote(let url, let headers, let serverID, let usesOAuth):
            try await post(message, to: url, headers: headers, serverID: serverID, usesOAuth: usesOAuth)
        }
    }

    private func post(_ message: ThunderstormJSON, to url: URL, headers: [String: String], serverID: UUID, usesOAuth: Bool) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = message.thunderstormAIData()
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(Self.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        if let sessionID { request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
        for (header, value) in headers { request.setValue(value, forHTTPHeaderField: header) }
        if usesOAuth {
            guard let token = try await ThunderstormMCPOAuth.accessToken(serverID: serverID, resource: url) else {
                throw ThunderstormMCPError(message: String(localized: "Sign in to \(name) in Settings, Vela, AI."), needsSignIn: true)
            }
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        try Task.checkCancellation()
        guard transportOpen else { throw CancellationError() }

        let answer: (URLSession.AsyncBytes, URLResponse)
        do {
            answer = try await ThunderstormAIHTTP.session.bytes(for: request)
        } catch {
            throw ThunderstormAIHTTP.translate(error)
        }
        let (bytes, response) = answer
        try Task.checkCancellation()
        guard transportOpen else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse else { return }
        if let session = http.value(forHTTPHeaderField: "Mcp-Session-Id"), !session.isEmpty {
            sessionID = session
        }
        switch http.statusCode {
        case 200..<300:
            break
        case 401:
            throw ThunderstormMCPError(
                message: usesOAuth
                    ? String(localized: "Sign in to \(name) again in Settings, Vela, AI.")
                    : String(localized: "\(name) refused the request. Check its headers in Settings."),
                needsSignIn: usesOAuth
            )
        default:
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count > 16_384 { break }
            }
            throw ThunderstormAIHTTP.failure(status: http.statusCode, body: body, providerName: name)
        }
        guard http.statusCode != 202, http.statusCode != 204 else { return }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("text/event-stream") {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard line.hasPrefix("data:") else { continue }
                var payload = line.dropFirst(5)
                if payload.first == " " { payload = payload.dropFirst() }
                guard let data = payload.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) else { continue }
                let json = ThunderstormJSON(any: object)
                await handle(json)
                // The answer this POST was for has arrived.
                if let id = message["id"]?.thunderstormAIInt, pending[id] == nil { break }
            }
        } else {
            var body = Data()
            for try await byte in bytes { body.append(byte) }
            guard !body.isEmpty, let object = try? JSONSerialization.jsonObject(with: body) else { return }
            await handle(ThunderstormJSON(any: object))
        }
    }
}

/// Lines out of a stream of text, across chunk boundaries.
final class ThunderstormMCPLineSplitter: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = ""

    func feed(_ text: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        buffer += text
        var lines: [String] = []
        while let newline = buffer.firstIndex(where: \.isNewline) {
            let line = String(buffer[..<newline]).trimmingCharacters(in: .whitespaces)
            buffer = String(buffer[buffer.index(after: newline)...])
            if !line.isEmpty { lines.append(line) }
        }
        return lines
    }
}
