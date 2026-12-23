import DroppyKit
//
//  ThunderstormMCPServerPage.swift
//  Droppy
//
//  One MCP server's page in Settings, Thunderstorm, AI: its switch and name,
//  the command that starts a local server (with environment values kept in
//  the Keychain) or a remote server's address (with headers kept in the
//  Keychain, or an OAuth sign-in), "Test connection", which reports how many
//  tools it offers, and each tool's policy: ask, always allow, or never.
//

import AppKit
import Combine
import SwiftUI

struct ThunderstormMCPServerPage: View {
    let serverID: UUID

    @ObservedObject private var settings = ThunderstormMCPSettings.shared
    @ObservedObject private var manager = ThunderstormMCPManager.shared
    @State private var nameDraft = ""
    @State private var commandDraft = ""
    @State private var urlDraft = ""
    @State private var secretName = ""
    @State private var secretValue = ""
    @State private var testResult: String?
    @State private var isSigningIn = false
    @State private var loaded = false

    private var server: ThunderstormMCPServer? { settings.server(serverID) }

    // Examples in empty fields, never translated.
    private static let commandExample = "npx -y @modelcontextprotocol/server-filesystem ~/Documents"
    private static let addressExample = "https://example.com/mcp"
    private static let variableExample = "API_KEY"
    private static let headerExample = "Authorization"

    var body: some View {
        Group {
            if let server {
                generalSection(server)
                if server.transport == .local {
                    commandSection(server)
                } else {
                    addressSection(server)
                }
                secretsSection(server)
                toolsSection(server)
            } else {
                DropletSettingsCard {
                    Text("This server was removed.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded, let server else { return }
        loaded = true
        nameDraft = server.name
        commandDraft = server.command
        urlDraft = server.url
    }

    // MARK: General

    private func generalSection(_ server: ThunderstormMCPServer) -> some View {
        Section {
            DropletToggleRow(
                title: String(localized: "Use this server"),
                subtitle: server.transport == .local
                    ? String(localized: "Starts when a chat needs it; stops after ten idle minutes.")
                    : String(localized: "Chats can call its tools."),
                localizesTitle: false,
                localizesInfoTip: false,
                isOn: Binding(get: { server.isEnabled }, set: { value in settings.update(serverID) { $0.isEnabled = value } })
            )
            DropletControlRow(
                title: String(localized: "Name"),
                subtitle: String(localized: "How chats name it."),
                localizesTitle: false,
                localizesInfoTip: false
            ) {
                TextField(server.displayName, text: $nameDraft)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .onChange(of: nameDraft) { _, value in
                        settings.update(serverID) { $0.name = value.trimmingCharacters(in: .whitespaces) }
                    }
            }
        } footer: {
            settingsFooterButtonBar {
                if let testResult {
                    Text(verbatim: testResult)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            } buttons: {
                Button(String(localized: "Test connection")) { test() }
                    .disabled(manager.testing.contains(serverID))
                Button(String(localized: "Remove server…"), role: .destructive) { remove(server) }
            }
        }
    }

    private func test() {
        testResult = String(localized: "Connecting…")
        Task { @MainActor in
            switch await manager.test(serverID) {
            case .success(let count):
                testResult = String(localized: "Tools offered: \(count)")
            case .failure(let error):
                testResult = error.localizedDescription
            }
        }
    }

    private func remove(_ server: ThunderstormMCPServer) {
        Task { @MainActor in
            let confirmed = await DroppyNativeAlert.confirm(
                title: String(localized: "Remove \(server.displayName)?"),
                message: String(localized: "Its secrets leave the Keychain and chats can no longer call its tools."),
                actionButtonTitle: String(localized: "Remove"),
                style: .warning,
                destructive: true,
                symbol: "server.rack"
            )
            guard confirmed else { return }
            settings.remove(serverID)
            AppDelegate.openVelaSettingsPage(
                pageID: ThunderstormAISettingsPage.categoryID,
                title: String(localized: "AI")
            )
        }
    }

    // MARK: Local

    private func commandSection(_ server: ThunderstormMCPServer) -> some View {
        Section {
            DropletStackedRow(
                title: String(localized: "Command"),
                subtitle: String(localized: "Runs in your login shell, like Terminal."),
                localizesTitle: false,
                localizesInfoTip: false,
                alwaysStacks: true
            ) {
                HStack(spacing: 8) {
                    TextField(Self.commandExample, text: $commandDraft)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .onSubmit(saveCommand)
                    Button(String(localized: "Save"), action: saveCommand)
                        .disabled(commandDraft == server.command)
                }
            }
        }
    }

    private func saveCommand() {
        settings.update(serverID) { $0.command = commandDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    // MARK: Remote

    private func addressSection(_ server: ThunderstormMCPServer) -> some View {
        Section {
            DropletControlRow(
                title: String(localized: "Address"),
                subtitle: String(localized: "The server's Streamable HTTP address."),
                localizesTitle: false,
                localizesInfoTip: false
            ) {
                HStack(spacing: 8) {
                    TextField(Self.addressExample, text: $urlDraft)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                        .onSubmit(saveURL)
                    Button(String(localized: "Save"), action: saveURL)
                        .disabled(urlDraft == server.url)
                }
            }
            DropletToggleRow(
                title: String(localized: "Sign in with OAuth"),
                subtitle: String(localized: "For servers that sign you in through your browser."),
                localizesTitle: false,
                localizesInfoTip: false,
                isOn: Binding(get: { server.usesOAuth }, set: { value in settings.update(serverID) { $0.usesOAuth = value } })
            )
            if server.usesOAuth {
                let signedIn = ThunderstormMCPOAuth.isSignedIn(serverID: serverID)
                DropletControlRow(
                    title: signedIn ? String(localized: "Signed in") : String(localized: "Not signed in"),
                    subtitle: String(localized: "Tokens stay in your Keychain."),
                    localizesTitle: false,
                    localizesInfoTip: false
                ) {
                    if signedIn {
                        Button(String(localized: "Sign out")) { settings.signOut(serverID) }
                    } else {
                        Button(String(localized: "Sign in")) { signIn(server) }
                            .disabled(isSigningIn || server.url.isEmpty)
                    }
                }
            }
        }
    }

    private func saveURL() {
        settings.update(serverID) { $0.url = urlDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private func signIn(_ server: ThunderstormMCPServer) {
        isSigningIn = true
        Task { @MainActor in
            do {
                try await ThunderstormMCPOAuth.signIn(server: server)
                testResult = String(localized: "Signed in")
                ThunderstormMCPManager.shared.stop(serverID)
                settings.objectWillChange.send()
            } catch {
                testResult = error.localizedDescription
            }
            isSigningIn = false
        }
    }

    // MARK: Secrets

    private func secretsSection(_ server: ThunderstormMCPServer) -> some View {
        let isLocal = server.transport == .local
        let names = isLocal ? server.environmentNames : server.headerNames
        return Section {
            ForEach(names, id: \.self) { name in
                DropletControlRow(
                    title: name,
                    subtitle: String(localized: "Value in your Keychain."),
                    localizesTitle: false,
                    localizesInfoTip: false
                ) {
                    Button(String(localized: "Remove")) {
                        if isLocal {
                            settings.removeEnvironment(name, serverID: serverID)
                        } else {
                            settings.removeHeader(name, serverID: serverID)
                        }
                    }
                }
            }
            DropletControlRow(
                title: isLocal ? String(localized: "Add a variable") : String(localized: "Add a header"),
                subtitle: isLocal ? String(localized: "An API key the server reads, for example.") : String(localized: "An Authorization header, for example."),
                localizesTitle: false,
                localizesInfoTip: false
            ) {
                HStack(spacing: 6) {
                    TextField(isLocal ? Self.variableExample : Self.headerExample, text: $secretName)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 120)
                    SecureField(String(localized: "Value"), text: $secretValue)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 140)
                    Button(String(localized: "Add")) {
                        if isLocal {
                            settings.addEnvironment(secretName, value: secretValue, serverID: serverID)
                        } else {
                            settings.addHeader(secretName, value: secretValue, serverID: serverID)
                        }
                        secretName = ""
                        secretValue = ""
                    }
                    .disabled(secretName.trimmingCharacters(in: .whitespaces).isEmpty || secretValue.isEmpty)
                }
            }
        } header: {
            settingsSectionHeader(isLocal ? "Environment" : "Headers")
        }
    }

    // MARK: Tools

    private func toolsSection(_ server: ThunderstormMCPServer) -> some View {
        Section {
            if server.knownTools.isEmpty {
                Text("Test the connection to list its tools.")
                    .foregroundStyle(.secondary)
            }
            ForEach(server.knownTools, id: \.self) { tool in
                settingsUnifiedPickerRow(
                    title: tool,
                    subtitle: "",
                    options: ThunderstormMCPToolPolicy.allCases,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .bottom,
                    isSelected: { $0 == settings.policy(serverID: serverID, tool: tool) },
                    action: { settings.setPolicy($0, serverID: serverID, tool: tool) },
                    content: { policy, _, _ in
                        SettingsPickerLabel(title: policy.title, localizesTitle: false)
                    }
                )
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Tools")
                settingsSectionNote("Ask runs a tool only after you allow it in the chat.")
            }
        }
    }
}
