import DroppyKit
//
//  ThunderstormMCPSettings.swift
//  Droppy
//
//  The MCP servers chats may use, and whether they may use any. An MCP
//  server runs code (a local one is a program on this Mac), so it is off
//  until the user turns it on, asked in a glass dialog, and neither the
//  switch nor the servers ever come back from a backup. A local server is a
//  command run in the login shell; a remote one is an address, with headers
//  or a sign-in. Every secret (header values, environment values, sign-in
//  tokens) lives in the Keychain; the servers file holds names only.
//
//  Each tool has a policy: ask (the default), always allow, or never. A chat
//  can also allow a tool for the rest of that chat.
//

import AppKit
import Combine
import Foundation

enum ThunderstormMCPToolPolicy: String, Codable, CaseIterable, Sendable {
    case ask
    case always
    case never

    var title: String {
        switch self {
        case .ask: return String(localized: "Ask")
        case .always: return String(localized: "Always allow")
        case .never: return String(localized: "Never")
        }
    }
}

struct ThunderstormMCPServer: Codable, Hashable, Identifiable, Sendable {
    enum Transport: String, Codable, Sendable {
        /// A program on this Mac, spoken to over its standard input and output.
        case local
        /// An address, spoken to over HTTP (Streamable HTTP).
        case remote
    }

    var id = UUID()
    var name = ""
    var transport: Transport = .local
    /// A local server's command, run in the login shell.
    var command = ""
    /// A remote server's address.
    var url = ""
    /// Header names (remote) and environment variable names (local) whose
    /// values are in the Keychain.
    var headerNames: [String] = []
    var environmentNames: [String] = []
    /// A remote server that signs in with OAuth.
    var usesOAuth = false
    var isEnabled = true
    var toolPolicies: [String: ThunderstormMCPToolPolicy] = [:]
    /// The tools it offered when last reached, for the policy list.
    var knownTools: [String] = []

    var displayName: String {
        if !name.isEmpty { return name }
        switch transport {
        case .local:
            return command.split(separator: " ").first.map { (String($0) as NSString).lastPathComponent } ?? String(localized: "Local server")
        case .remote:
            return URL(string: url)?.host ?? String(localized: "Remote server")
        }
    }

    /// A name safe inside a tool's name in a request.
    var slug: String {
        let allowed = displayName.lowercased().unicodeScalars.map { scalar -> Character in
            scalar.isASCII && CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : "_"
        }
        let text = String(allowed).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return text.isEmpty ? "mcp" : String(text.prefix(20))
    }
}

@MainActor
final class ThunderstormMCPSettings: ObservableObject {
    static let shared = ThunderstormMCPSettings()

    /// Consent: never backed up or restored.
    nonisolated static let enabledKey = "thunderstormMCPEnabled"

    @Published private(set) var isEnabled: Bool
    @Published private(set) var servers: [ThunderstormMCPServer] = []

    private var fileURL: URL { ThunderstormAIStorage.directory.appendingPathComponent("mcp-servers.json") }

    private init() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([ThunderstormMCPServer].self, from: data) {
            servers = decoded
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(servers) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: Consent

    func requestEnabled(_ enabled: Bool) {
        guard enabled else {
            setEnabled(false)
            return
        }
        guard !isEnabled else { return }
        Task { @MainActor in
            let confirmed = await DroppyNativeAlert.confirm(
                title: String(localized: "Use MCP servers?"),
                message: String(localized: "A local server is a program that runs on this Mac with your account's access, and a remote one receives what a chat sends it. Add only servers you trust. Each tool asks before it runs."),
                actionButtonTitle: String(localized: "Turn On"),
                style: .warning,
                symbol: "server.rack"
            )
            if confirmed { self.setEnabled(true) }
        }
    }

    private func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if !enabled { ThunderstormMCPManager.shared.stopAll() }
    }

    // MARK: Servers

    func server(_ id: UUID) -> ThunderstormMCPServer? {
        servers.first { $0.id == id }
    }

    func add(_ transport: ThunderstormMCPServer.Transport) -> UUID {
        var server = ThunderstormMCPServer()
        server.transport = transport
        server.isEnabled = false
        servers.append(server)
        save()
        return server.id
    }

    func update(_ id: UUID, _ change: (inout ThunderstormMCPServer) -> Void) {
        guard let index = servers.firstIndex(where: { $0.id == id }) else { return }
        var server = servers[index]
        change(&server)
        guard server != servers[index] else { return }
        let connectionChanged = server.command != servers[index].command || server.url != servers[index].url
            || server.transport != servers[index].transport || server.usesOAuth != servers[index].usesOAuth
            || server.isEnabled != servers[index].isEnabled
            || server.headerNames != servers[index].headerNames || server.environmentNames != servers[index].environmentNames
        if server.url != servers[index].url || server.transport != servers[index].transport {
            // A sign-in made for one address never goes to another.
            ThunderstormAIKeychain.mcpSecrets.delete(Self.oauthAccount(id))
        }
        servers[index] = server
        save()
        if connectionChanged { ThunderstormMCPManager.shared.stop(id) }
    }

    func remove(_ id: UUID) {
        ThunderstormMCPManager.shared.stop(id)
        servers.removeAll { $0.id == id }
        save()
        ThunderstormAIKeychain.mcpSecrets.deleteAll(withPrefix: id.uuidString + "|")
    }

    func policy(serverID: UUID, tool: String) -> ThunderstormMCPToolPolicy {
        server(serverID)?.toolPolicies[tool] ?? .ask
    }

    func setPolicy(_ policy: ThunderstormMCPToolPolicy, serverID: UUID, tool: String) {
        update(serverID) { $0.toolPolicies[tool] = policy == .ask ? nil : policy }
    }

    func noteTools(_ names: [String], serverID: UUID) {
        update(serverID) { $0.knownTools = names.sorted() }
    }

    // MARK: Secrets

    nonisolated static func headerAccount(_ id: UUID, _ name: String) -> String { id.uuidString + "|header|" + name }
    nonisolated static func environmentAccount(_ id: UUID, _ name: String) -> String { id.uuidString + "|env|" + name }
    nonisolated static func oauthAccount(_ id: UUID) -> String { id.uuidString + "|oauth" }

    func setSecret(_ value: String, account: String) {
        ThunderstormAIKeychain.mcpSecrets.write(account, value: value, label: "Allie Vela MCP")
        objectWillChange.send()
    }

    func hasSecret(_ account: String) -> Bool {
        ThunderstormAIKeychain.mcpSecrets.contains(account)
    }

    func addHeader(_ name: String, value: String, serverID: UUID) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        setSecret(value, account: Self.headerAccount(serverID, trimmed))
        update(serverID) { if !$0.headerNames.contains(trimmed) { $0.headerNames.append(trimmed) } }
        // Replacing a value leaves the names unchanged but still replaces
        // the credentials the connection captured when it was opened.
        ThunderstormMCPManager.shared.stop(serverID)
    }

    func removeHeader(_ name: String, serverID: UUID) {
        ThunderstormAIKeychain.mcpSecrets.delete(Self.headerAccount(serverID, name))
        update(serverID) { $0.headerNames.removeAll { $0 == name } }
    }

    func addEnvironment(_ name: String, value: String, serverID: UUID) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        setSecret(value, account: Self.environmentAccount(serverID, trimmed))
        update(serverID) { if !$0.environmentNames.contains(trimmed) { $0.environmentNames.append(trimmed) } }
        ThunderstormMCPManager.shared.stop(serverID)
    }

    func removeEnvironment(_ name: String, serverID: UUID) {
        ThunderstormAIKeychain.mcpSecrets.delete(Self.environmentAccount(serverID, name))
        update(serverID) { $0.environmentNames.removeAll { $0 == name } }
    }

    func signOut(_ id: UUID) {
        ThunderstormAIKeychain.mcpSecrets.delete(Self.oauthAccount(id))
        ThunderstormMCPManager.shared.stop(id)
        objectWillChange.send()
    }
}
