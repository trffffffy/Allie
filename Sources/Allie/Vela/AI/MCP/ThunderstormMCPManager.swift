import DroppyKit
//
//  ThunderstormMCPManager.swift
//  Droppy
//
//  The MCP servers that are running, and the tools they offer chats.
//
//  Servers start in the background, all at once, once a chat has appeared
//  (`warmUpSoon`, after its opening animation; their Keychain secrets are
//  read off the main actor), and a reply takes the tools of the servers
//  that are ready when it starts. It never waits for one: a server still
//  starting joins the next reply, and one that failed is left alone for a
//  minute (its page in Settings says why, and "Test connection" tries it at
//  once). The tool list of a reply stays as it began, round after round.
//
//  A local server that has not been used for ten minutes is stopped; its
//  tools stay listed and it starts again when one of them is called.
//

import Combine
import Foundation

/// One tool as a chat offers it to a model.
struct ThunderstormMCPTool: Sendable {
    let serverID: UUID
    let serverName: String
    /// The server's name for it.
    let name: String
    /// Its name in the request: unique across servers.
    let exposedName: String
    let description: String
    let inputSchema: ThunderstormJSON

    /// "server id/tool", the key a chat's allowance uses.
    var key: String { serverID.uuidString + "/" + name }
}

@MainActor
final class ThunderstormMCPManager: ObservableObject {
    static let shared = ThunderstormMCPManager()

    /// Local servers idle this long are stopped.
    static let idleLimit: TimeInterval = 600
    /// A server that failed is not tried again by a chat for this long.
    static let retryDelay: TimeInterval = 60

    /// Why each server last failed, for its page.
    @Published private(set) var failures: [UUID: String] = [:]
    @Published private(set) var testing: Set<UUID> = []
    /// Servers whose tools are being found now, for a chat's "starting" note.
    @Published private(set) var starting: Set<UUID> = []

    private var connections: [UUID: ThunderstormMCPConnection] = [:]
    private var initializations: [UUID: Task<Void, Error>] = [:]
    private var toolLists: [UUID: [ThunderstormMCPToolInfo]] = [:]
    /// The background search for a server's tools, by a token of its own so
    /// a stopped search never clears the one that replaced it.
    private var discoveries: [UUID: (token: UUID, task: Task<Void, Never>)] = [:]
    /// When each server last failed to start or to list its tools.
    private var failedAt: [UUID: Date] = [:]
    /// How many times each server was stopped, so a start that was reading
    /// its secrets meanwhile knows the settings it read are no longer wanted.
    private var stops: [UUID: Int] = [:]
    /// A `warmUpSoon` is waiting for its surface to finish opening.
    private var warmUpScheduled = false
    private var idleTimer: Timer?

    private init() {}

    private var settings: ThunderstormMCPSettings { .shared }

    /// Chats may use tools now.
    var isActive: Bool {
        ThunderstormAI.isEnabled && settings.isEnabled && settings.servers.contains(where: \.isEnabled)
    }

    // MARK: Tools

    /// The tools one reply offers: every tool of every enabled server whose
    /// tools are known now, never one whose policy is "Never". Servers not
    /// ready yet start in the background and join the next reply. Nothing
    /// here waits on a server, so a slow or unreachable one never holds up
    /// the first word of an answer.
    func tools() -> [ThunderstormMCPTool] {
        guard isActive else { return [] }
        warmUp()
        var result: [ThunderstormMCPTool] = []
        var used: Set<String> = []
        for server in settings.servers where server.isEnabled {
            guard let list = toolLists[server.id] else { continue }
            for tool in list where settings.policy(serverID: server.id, tool: tool.name) != .never {
                var exposed = Self.exposedName(server: server.slug, tool: tool.name)
                var suffix = 2
                while used.contains(exposed) {
                    exposed = String(Self.exposedName(server: server.slug, tool: tool.name).prefix(60)) + "_\(suffix)"
                    suffix += 1
                }
                used.insert(exposed)
                result.append(ThunderstormMCPTool(
                    serverID: server.id,
                    serverName: server.displayName,
                    name: tool.name,
                    exposedName: exposed,
                    description: tool.description,
                    inputSchema: tool.inputSchema
                ))
            }
        }
        return result
    }

    /// Starts finding the tools of every enabled server that has none yet,
    /// all at once and without waiting, so a chat's first reply finds them
    /// ready. A reply that starts calls it too.
    func warmUp() {
        guard isActive else { return }
        for server in settings.servers where server.isEnabled {
            discover(server)
        }
    }

    /// `warmUp`, once the chat screen or window that asks has finished
    /// opening: starting a server reads its secrets and starts a program,
    /// work that must not land in the launcher's opening animation.
    func warmUpSoon() {
        guard isActive, !warmUpScheduled else { return }
        warmUpScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self else { return }
            self.warmUpScheduled = false
            self.warmUp()
        }
    }

    /// Whether a chat has tools on their way (for its "starting" note).
    var isStartingTools: Bool { isActive && !starting.isEmpty }

    private func discover(_ server: ThunderstormMCPServer) {
        let id = server.id
        guard toolLists[id] == nil, discoveries[id] == nil else { return }
        if let failed = failedAt[id], Date().timeIntervalSince(failed) < Self.retryDelay { return }
        let token = UUID()
        starting.insert(id)
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.tools(of: server)
                self.failedAt[id] = nil
            } catch is CancellationError {
                // Stopped, or replaced: whoever did that decides what next.
            } catch {
                self.failedAt[id] = Date()
            }
            guard self.discoveries[id]?.token == token else { return }
            self.discoveries[id] = nil
            self.starting.remove(id)
        }
        discoveries[id] = (token, task)
    }

    private func tools(of server: ThunderstormMCPServer) async throws -> [ThunderstormMCPToolInfo] {
        try Task.checkCancellation()
        if let cached = toolLists[server.id], let connection = connections[server.id], await connection.isOpen {
            try Task.checkCancellation()
            guard connections[server.id] === connection else { throw CancellationError() }
            return cached
        }
        let connection = try await connect(server)
        let list: [ThunderstormMCPToolInfo]
        do {
            list = try await connection.listTools()
        } catch {
            guard connections[server.id] === connection else { throw CancellationError() }
            if !(error is CancellationError) { failures[server.id] = error.localizedDescription }
            throw error
        }
        try Task.checkCancellation()
        guard connections[server.id] === connection else { throw CancellationError() }
        toolLists[server.id] = list
        failures[server.id] = nil
        settings.noteTools(list.map(\.name), serverID: server.id)
        return list
    }

    func call(_ tool: ThunderstormMCPTool, arguments: String) async throws -> (text: String, isError: Bool) {
        try Task.checkCancellation()
        guard isActive, let server = settings.server(tool.serverID), server.isEnabled else {
            throw ThunderstormMCPError(message: String(localized: "This server was switched off."))
        }
        let connection = try await connect(server)
        try Task.checkCancellation()
        guard isActive, settings.server(tool.serverID)?.isEnabled == true,
              connections[server.id] === connection else { throw CancellationError() }
        return try await connection.callTool(tool.name, arguments: ThunderstormJSON.thunderstormAIParse(arguments))
    }

    func policy(for tool: ThunderstormMCPTool) -> ThunderstormMCPToolPolicy {
        settings.policy(serverID: tool.serverID, tool: tool.name)
    }

    func setPolicy(_ policy: ThunderstormMCPToolPolicy, for tool: ThunderstormMCPTool) {
        settings.setPolicy(policy, serverID: tool.serverID, tool: tool.name)
    }

    /// "Test connection": the number of tools the server offers.
    func test(_ serverID: UUID) async -> Result<Int, Error> {
        guard let server = settings.server(serverID) else {
            return .failure(ThunderstormMCPError(message: String(localized: "This server is gone.")))
        }
        testing.insert(serverID)
        defer { testing.remove(serverID) }
        // Tried at once, whatever the last failure was.
        stop(serverID)
        do {
            let list = try await tools(of: server)
            failedAt[serverID] = nil
            return .success(list.count)
        } catch {
            if !(error is CancellationError) { failedAt[serverID] = Date() }
            return .failure(error)
        }
    }

    // MARK: Connections

    private func connect(_ server: ThunderstormMCPServer) async throws -> ThunderstormMCPConnection {
        try Task.checkCancellation()
        if let existing = connections[server.id] {
            if let initialization = initializations[server.id] {
                try await waitForInitialization(initialization)
                guard connections[server.id] === existing else { throw CancellationError() }
                return existing
            }
            let isOpen = await existing.isOpen
            try Task.checkCancellation()
            guard connections[server.id] === existing else { throw CancellationError() }
            if isOpen { return existing }
            connections[server.id] = nil
            Task { await existing.close() }
        }
        // Settings may have changed while checking the previous connection.
        guard let current = settings.server(server.id) else { throw CancellationError() }
        // Its secrets are read off the main actor: the Keychain can take a
        // moment, or wait on the user, while a chat is opening or typed in.
        let stopsBefore = stops[server.id, default: 0]
        let built = await Task.detached(priority: .userInitiated) {
            Result<ThunderstormMCPConnection.Endpoint, any Error> { try ThunderstormMCPManager.endpoint(for: current) }
        }.value
        try Task.checkCancellation()
        // Stopped meanwhile (its settings changed, or a test began): what
        // was read is no longer what is wanted.
        guard stops[server.id, default: 0] == stopsBefore else { throw CancellationError() }
        let configuredEndpoint: ThunderstormMCPConnection.Endpoint
        switch built {
        case .success(let endpoint):
            configuredEndpoint = endpoint
        case .failure(let error):
            failures[server.id] = error.localizedDescription
            throw error
        }
        // Another reply or a test started it meanwhile: that connection
        // serves this one too.
        if connections[server.id] != nil { return try await connect(server) }
        let connection = ThunderstormMCPConnection(endpoint: configuredEndpoint, name: current.displayName)
        connections[server.id] = connection
        let initialization = Task { @MainActor in
            do {
                try await connection.open()
                try Task.checkCancellation()
                guard self.connections[server.id] === connection else { throw CancellationError() }
                self.initializations[server.id] = nil
                self.startIdleTimer()
            } catch {
                let superseded = Task.isCancelled || self.connections[server.id] !== connection
                if self.connections[server.id] === connection {
                    // Publish only while this failing connection still owns
                    // the server. A later waiter cannot overwrite its replacement.
                    if !superseded, !(error is CancellationError) {
                        self.failures[server.id] = error.localizedDescription
                    }
                    self.connections[server.id] = nil
                    self.initializations[server.id] = nil
                }
                await connection.close()
                if superseded || self.connections[server.id] != nil { throw CancellationError() }
                throw error
            }
        }
        initializations[server.id] = initialization
        try await waitForInitialization(initialization)
        guard connections[server.id] === connection else { throw CancellationError() }
        return connection
    }

    /// One chat stopping must not cancel initialization another chat uses.
    /// Its wait still ends promptly, without waiting for the server timeout.
    private func waitForInitialization(_ task: Task<Void, Error>) async throws {
        let completion = AsyncThrowingStream<Void, Error> { continuation in
            let waiter = Task {
                do {
                    try await task.value
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in waiter.cancel() }
        }
        for try await _ in completion {}
        try Task.checkCancellation()
    }

    /// What reaching `server` takes, its Keychain secrets read in. Off the
    /// main actor (`connect`).
    private nonisolated static func endpoint(for server: ThunderstormMCPServer) throws -> ThunderstormMCPConnection.Endpoint {
        let keychain = ThunderstormAIKeychain.mcpSecrets
        switch server.transport {
        case .local:
            let command = server.command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !command.isEmpty else {
                throw ThunderstormMCPError(message: String(localized: "Add the command that starts this server."))
            }
            var environment: [String: String] = [:]
            for name in server.environmentNames {
                environment[name] = keychain.read(ThunderstormMCPSettings.environmentAccount(server.id, name)) ?? ""
            }
            return .local(command: command, environment: environment)
        case .remote:
            guard let url = URL(string: server.url.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
                throw ThunderstormMCPError(message: String(localized: "The server address is not valid."))
            }
            var headers: [String: String] = [:]
            for name in server.headerNames {
                headers[name] = keychain.read(ThunderstormMCPSettings.headerAccount(server.id, name)) ?? ""
            }
            return .remote(url: url, headers: headers, serverID: server.id, usesOAuth: server.usesOAuth)
        }
    }

    /// Stops a server and forgets its tools and its last failure: its
    /// settings changed, or it is about to be tested.
    func stop(_ serverID: UUID) {
        stops[serverID, default: 0] += 1
        failures[serverID] = nil
        toolLists[serverID] = nil
        failedAt[serverID] = nil
        if let discovery = discoveries.removeValue(forKey: serverID) {
            discovery.task.cancel()
            starting.remove(serverID)
        }
        suspend(serverID)
    }

    /// Stops a server's process or session and keeps its tools listed: the
    /// next call to one of them starts it again.
    private func suspend(_ serverID: UUID) {
        initializations.removeValue(forKey: serverID)?.cancel()
        guard let connection = connections.removeValue(forKey: serverID) else { return }
        Task { await connection.close() }
    }

    func stopAll() {
        let ids = Set(connections.keys).union(toolLists.keys).union(discoveries.keys).union(failedAt.keys)
        for id in ids { stop(id) }
        idleTimer?.invalidate()
        idleTimer = nil
    }

    // MARK: Idle servers

    private func startIdleTimer() {
        guard idleTimer == nil else { return }
        let timer = Timer(timeInterval: 60, repeats: true) { _ in
            Task { @MainActor in ThunderstormMCPManager.shared.stopIdleServers() }
        }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    private func stopIdleServers() {
        let candidates = connections
        Task { @MainActor in
            for (id, connection) in candidates {
                let local = await connection.isLocal
                let lastUsed = await connection.lastUsed
                if local, self.connections[id] === connection,
                   Date().timeIntervalSince(lastUsed) > Self.idleLimit {
                    self.suspend(id)
                }
            }
            if self.connections.isEmpty {
                self.idleTimer?.invalidate()
                self.idleTimer = nil
            }
        }
    }

    // MARK: Names

    /// "server__tool", letters, digits, "_" and "-" only, at most 64.
    static func exposedName(server: String, tool: String) -> String {
        let cleaned = tool.unicodeScalars.map { scalar -> Character in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-") ? Character(scalar) : "_"
        }
        return String((server + "__" + String(cleaned)).prefix(64))
    }
}
