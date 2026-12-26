import DroppyKit
//
//  ThunderstormMCPOAuth.swift
//  Droppy
//
//  Signing in to a remote MCP server, the way the MCP specification's
//  authorization section describes it with OAuth 2.1 for a public client:
//
//  1. Find the authorization server: the server's protected resource
//     metadata (RFC 9728, from its 401 answer or the well-known address),
//     then that server's own metadata (RFC 8414, or OpenID discovery).
//  2. Register Droppy as a client when the server allows it (RFC 7591).
//  3. Sign in in the system's web authentication window with PKCE (S256),
//     asking for this server as the resource (RFC 8707).
//  4. Keep the tokens in the Keychain and refresh them when they expire.
//
//  Started only from the server's page in Settings ("Sign In"); a chat that
//  needs it says so instead of opening a window on its own.
//

import AppKit
import AuthenticationServices
import CryptoKit
import Foundation

enum ThunderstormMCPOAuth {
    static let callbackScheme = "droppy-mcp"
    static let redirectURI = "droppy-mcp://oauth/callback"

    private struct Tokens: Codable {
        var clientID: String
        var accessToken: String
        var refreshToken: String?
        var expiresAt: Date?
        var tokenEndpoint: String
        var resource: String
    }

    private struct Endpoints {
        var authorization: URL
        var token: URL
        var registration: URL?
        var scopes: [String]
    }

    @MainActor
    private static var refreshes: [String: (id: UUID, stored: String, task: Task<String?, Error>)] = [:]

    // MARK: Tokens

    static func isSignedIn(serverID: UUID) -> Bool {
        ThunderstormAIKeychain.mcpSecrets.contains(ThunderstormMCPSettings.oauthAccount(serverID))
    }

    /// The token for a request, refreshed when it ran out; nil when the
    /// user has not signed in.
    @MainActor
    static func accessToken(serverID: UUID, resource: URL) async throws -> String? {
        try Task.checkCancellation()
        let account = ThunderstormMCPSettings.oauthAccount(serverID)
        guard let stored = ThunderstormAIKeychain.mcpSecrets.read(account),
              let data = stored.data(using: .utf8),
              let tokens = try? decoder.decode(Tokens.self, from: data),
              tokens.resource == resource.absoluteString else { return nil }
        if let expiry = tokens.expiresAt, expiry.addingTimeInterval(-60) < Date() {
            let task: Task<String?, Error>
            if let current = refreshes[account], current.stored == stored {
                task = current.task
            } else {
                let id = UUID()
                task = Task { @MainActor in
                    defer {
                        if refreshes[account]?.id == id { refreshes[account] = nil }
                    }
                    return try await refresh(tokens, stored: stored, account: account)
                }
                refreshes[account] = (id, stored, task)
            }
            // A rotating refresh token is spent once, even when two chats
            // ask together. The shared task owns persistence if one stops.
            let token = try await task.value
            try Task.checkCancellation()
            return token
        }
        return tokens.accessToken
    }

    @MainActor
    private static func refresh(_ original: Tokens, stored: String, account: String) async throws -> String? {
        guard let refresh = original.refreshToken, let endpoint = URL(string: original.tokenEndpoint) else { return nil }
        let answer = try await tokenRequest(endpoint, form: [
            "grant_type": "refresh_token",
            "refresh_token": refresh,
            "client_id": original.clientID,
            "resource": original.resource,
        ])
        // Sign-out or a changed server address owns the newer Keychain
        // value. Never restore credentials after that change.
        guard ThunderstormAIKeychain.mcpSecrets.read(account) == stored,
              let access = answer["access_token"]?.string else { return nil }
        var tokens = original
        tokens.accessToken = access
        if let newRefresh = answer["refresh_token"]?.string { tokens.refreshToken = newRefresh }
        tokens.expiresAt = answer["expires_in"]?.number.map { Date().addingTimeInterval($0) }
        store(tokens, account: account)
        return tokens.accessToken
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private static func store(_ tokens: Tokens, account: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(tokens), let text = String(data: data, encoding: .utf8) else { return }
        ThunderstormAIKeychain.mcpSecrets.write(account, value: text, label: "Allie Vela MCP")
    }

    // MARK: Signing in

    @MainActor
    static func signIn(server: ThunderstormMCPServer) async throws {
        guard let resource = URL(string: server.url.trimmingCharacters(in: .whitespacesAndNewlines)), resource.scheme?.lowercased() == "https" || resource.host == "localhost" || resource.host == "127.0.0.1" else {
            throw ThunderstormMCPError(message: String(localized: "The server address is not valid."))
        }
        let endpoints = try await discover(resource: resource)
        let clientID = try await register(endpoints)

        var verifierBytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, verifierBytes.count, &verifierBytes)
        let verifier = base64URL(Data(verifierBytes))
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var stateBytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, stateBytes.count, &stateBytes)
        let state = base64URL(Data(stateBytes))

        guard var components = URLComponents(url: endpoints.authorization, resolvingAgainstBaseURL: false) else {
            throw ThunderstormMCPError(message: String(localized: "The sign-in address is not valid."))
        }
        var items = components.queryItems ?? []
        items += [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "resource", value: resource.absoluteString),
        ]
        if !endpoints.scopes.isEmpty {
            items.append(URLQueryItem(name: "scope", value: endpoints.scopes.joined(separator: " ")))
        }
        components.queryItems = items
        guard let authorizationURL = components.url else {
            throw ThunderstormMCPError(message: String(localized: "The sign-in address is not valid."))
        }

        let callback = try await authenticate(authorizationURL)
        let query = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        if let refusal = value("error") {
            throw ThunderstormMCPError(message: String(localized: "The sign-in was refused: \(value("error_description") ?? refusal)"))
        }
        guard value("state") == state, let code = value("code") else {
            throw ThunderstormMCPError(message: String(localized: "The sign-in answer did not match the request."))
        }
        let answer = try await tokenRequest(endpoints.token, form: [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "client_id": clientID,
            "code_verifier": verifier,
            "resource": resource.absoluteString,
        ])
        guard let access = answer["access_token"]?.string else {
            throw ThunderstormMCPError(message: String(localized: "The server sent no access token."))
        }
        try Task.checkCancellation()
        guard let current = ThunderstormMCPSettings.shared.server(server.id),
              current.transport == .remote, current.usesOAuth,
              URL(string: current.url.trimmingCharacters(in: .whitespacesAndNewlines))?.absoluteString == resource.absoluteString else {
            throw CancellationError()
        }
        store(Tokens(
            clientID: clientID,
            accessToken: access,
            refreshToken: answer["refresh_token"]?.string,
            expiresAt: answer["expires_in"]?.number.map { Date().addingTimeInterval($0) },
            tokenEndpoint: endpoints.token.absoluteString,
            resource: resource.absoluteString
        ), account: ThunderstormMCPSettings.oauthAccount(server.id))
    }

    // MARK: Discovery

    private static func discover(resource: URL) async throws -> Endpoints {
        var authorizationServer: URL?
        // The server's own 401 names its metadata.
        var probe = URLRequest(url: resource)
        probe.httpMethod = "POST"
        probe.setValue("application/json", forHTTPHeaderField: "Content-Type")
        probe.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        probe.httpBody = Data("{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ping\"}".utf8)
        var metadataURLs: [URL] = []
        if let probed = try? await ThunderstormAIHTTP.session.data(for: probe),
           let header = (probed.1 as? HTTPURLResponse)?.value(forHTTPHeaderField: "WWW-Authenticate"),
           let range = header.range(of: "resource_metadata=\"") {
            let rest = header[range.upperBound...]
            if let end = rest.firstIndex(of: "\""), let url = URL(string: String(rest[..<end])) {
                metadataURLs.append(url)
            }
        }
        metadataURLs += wellKnown("oauth-protected-resource", for: resource)
        for url in metadataURLs {
            if let json = try? await getJSON(url), let server = json["authorization_servers"]?.array?.first?.string {
                authorizationServer = URL(string: server)
                break
            }
        }
        let issuer = authorizationServer ?? origin(of: resource)
        var candidates = wellKnown("oauth-authorization-server", for: issuer)
        candidates += wellKnown("openid-configuration", for: issuer)
        candidates.append(issuer.appendingPathComponent(".well-known/openid-configuration"))
        for url in candidates {
            guard let json = try? await getJSON(url),
                  let authorization = json["authorization_endpoint"]?.string.flatMap({ URL(string: $0) }),
                  let token = json["token_endpoint"]?.string.flatMap({ URL(string: $0) }) else { continue }
            return Endpoints(
                authorization: authorization,
                token: token,
                registration: json["registration_endpoint"]?.string.flatMap { URL(string: $0) },
                scopes: []
            )
        }
        // The 2025-03 fallback: the endpoints at the server's own origin.
        let root = origin(of: resource)
        return Endpoints(
            authorization: root.appendingPathComponent("authorize"),
            token: root.appendingPathComponent("token"),
            registration: root.appendingPathComponent("register"),
            scopes: []
        )
    }

    /// RFC 8615 addresses: the well-known suffix between the host and the
    /// path, then at the root.
    private static func wellKnown(_ suffix: String, for url: URL) -> [URL] {
        let base = origin(of: url)
        let path = url.path
        var urls: [URL] = []
        if !path.isEmpty, path != "/", let inserted = URL(string: base.absoluteString + "/.well-known/" + suffix + path) {
            urls.append(inserted)
        }
        if let root = URL(string: base.absoluteString + "/.well-known/" + suffix) {
            urls.append(root)
        }
        return urls
    }

    private static func origin(of url: URL) -> URL {
        var components = URLComponents()
        components.scheme = url.scheme
        components.host = url.host
        components.port = url.port
        return components.url ?? url
    }

    private static func getJSON(_ url: URL) async throws -> ThunderstormJSON {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(ThunderstormMCPConnection.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        return try await ThunderstormAIHTTP.json(request, providerName: url.host ?? "")
    }

    /// A client id: registered on the spot when the server allows it.
    private static func register(_ endpoints: Endpoints) async throws -> String {
        guard let registration = endpoints.registration else {
            throw ThunderstormMCPError(message: String(localized: "This server does not let apps register for sign-in."))
        }
        let request = ThunderstormAIHTTP.request(registration, json: .object([
            "client_name": .string("Droppy"),
            "redirect_uris": .array([.string(redirectURI)]),
            "grant_types": .array([.string("authorization_code"), .string("refresh_token")]),
            "response_types": .array([.string("code")]),
            "token_endpoint_auth_method": .string("none"),
        ]))
        let answer = try await ThunderstormAIHTTP.json(request, providerName: registration.host ?? "")
        guard let clientID = answer["client_id"]?.string else {
            throw ThunderstormMCPError(message: String(localized: "This server does not let apps register for sign-in."))
        }
        return clientID
    }

    private static func tokenRequest(_ endpoint: URL, form: [String: String]) async throws -> ThunderstormJSON {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=")
        request.httpBody = Data(form.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)
        }.joined(separator: "&").utf8)
        return try await ThunderstormAIHTTP.json(request, providerName: endpoint.host ?? "")
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: The window

    @MainActor
    private static func authenticate(_ url: URL) async throws -> URL {
        let anchor = ThunderstormMCPAuthAnchor()
        NSApp.activate(ignoringOtherApps: true)
        return try await withOneShotThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: ThunderstormMCPError(message: String(localized: "The sign-in was canceled.")))
                } else {
                    continuation.resume(throwing: error ?? ThunderstormMCPError(message: String(localized: "The sign-in was canceled.")))
                }
            }
            session.presentationContextProvider = anchor
            session.prefersEphemeralWebBrowserSession = false
            activeSession = session
            activeAnchor = anchor
            if !session.start() {
                continuation.resume(throwing: ThunderstormMCPError(message: String(localized: "The sign-in window could not open.")))
            }
        }
    }

    /// Kept alive while the window is up.
    @MainActor private static var activeSession: ASWebAuthenticationSession?
    @MainActor private static var activeAnchor: ThunderstormMCPAuthAnchor?
}

/// Places the sign-in window against Droppy's front window.
private final class ThunderstormMCPAuthAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    let window: NSWindow

    @MainActor
    override init() {
        window = NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible) ?? NSWindow()
        super.init()
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window
    }
}
