import DroppyKit
//
//  ThunderstormAIProviderPage.swift
//  Droppy
//
//  One provider's page in Settings, Thunderstorm, AI: its switch (which
//  never deletes its key), its API key (saved to the Keychain, shown only as
//  saved), its address (a new one forgets the key, so it is asked for
//  again), its models (fetched from the provider, plus any typed by hand),
//  and, for a command-line tool, where it was found.
//

import AppKit
import SwiftUI

struct ThunderstormAIProviderPage: View {
    let providerID: String

    @ObservedObject private var settings = ThunderstormAISettings.shared
    @ObservedObject private var catalog = ThunderstormAIModelCatalog.shared
    @ObservedObject private var tools = ThunderstormAICommandLineTools.shared
    @State private var keyDraft = ""
    @State private var addressDraft = ""
    @State private var nameDraft = ""
    @State private var modelDraft = ""
    @State private var pathDraft = ""
    @State private var loaded = false

    private var config: ThunderstormAIProviderConfig? { settings.provider(providerID) }

    var body: some View {
        Group {
            if let config {
                switchSection(config)
                switch config.kind {
                case .apple:
                    appleSection
                case .commandLine:
                    commandLineSection(config)
                default:
                    if config.kind == .compatible { nameSection }
                    keySection(config)
                    addressSection(config)
                    modelsSection(config)
                }
            } else {
                DropletSettingsCard {
                    Text("This provider was removed.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded, let config else { return }
        loaded = true
        addressDraft = config.baseURL
        nameDraft = config.customName
        pathDraft = config.commandPath
        if config.kind == .commandLine { tools.searchIfNeeded() }
    }

    // MARK: Switch

    private func switchSection(_ config: ThunderstormAIProviderConfig) -> some View {
        Section {
            DropletToggleRow(
                title: String(localized: "Use \(config.name)"),
                subtitle: config.isCloud
                    ? String(localized: "Chats you send to its models leave this Mac.")
                    : String(localized: "Runs on this Mac."),
                localizesTitle: false,
                localizesInfoTip: false,
                isOn: Binding(get: { config.isEnabled }, set: { settings.setEnabled($0, provider: providerID) })
            )
        } footer: {
            if config.kind == .compatible {
                settingsFooterButtonBar {
                    Button(String(localized: "Remove server…"), role: .destructive) { remove(config) }
                }
            }
        }
    }

    private func remove(_ config: ThunderstormAIProviderConfig) {
        Task { @MainActor in
            let confirmed = await DroppyNativeAlert.confirm(
                title: String(localized: "Remove \(config.name)?"),
                message: String(localized: "Its key leaves the Keychain. Chats that used it keep their replies."),
                actionButtonTitle: String(localized: "Remove"),
                style: .warning,
                destructive: true,
                symbol: "server.rack"
            )
            guard confirmed else { return }
            settings.removeProvider(config.id)
            AppDelegate.openVelaSettingsPage(
                pageID: ThunderstormAISettingsPage.categoryID,
                title: String(localized: "AI")
            )
        }
    }

    // MARK: On this Mac

    private var appleSection: some View {
        DropletSettingsCard {
            DropletControlRow(
                title: String(localized: "Apple Intelligence"),
                subtitle: String(localized: "Text only; pictures need a cloud model."),
                localizesTitle: false,
                localizesInfoTip: false
            ) {
                Text(verbatim: ThunderstormAIOnDevice.statusText)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Name

    private var nameSection: some View {
        DropletSettingsCard {
            DropletControlRow(
                title: String(localized: "Name"),
                subtitle: String(localized: "How the model picker names it."),
                localizesTitle: false,
                localizesInfoTip: false
            ) {
                TextField(String(localized: "Custom server"), text: $nameDraft)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .onSubmit { settings.update(providerID) { $0.customName = nameDraft.trimmingCharacters(in: .whitespaces) } }
                    .onChange(of: nameDraft) { _, value in
                        settings.update(providerID) { $0.customName = value.trimmingCharacters(in: .whitespaces) }
                    }
            }
        }
    }

    // MARK: Key

    private func keySection(_ config: ThunderstormAIProviderConfig) -> some View {
        let hasKey = settings.hasKey(providerID)
        return Section {
            if hasKey {
                DropletControlRow(
                    title: String(localized: "API key"),
                    subtitle: String(localized: "Saved in your Keychain."),
                    localizesTitle: false,
                    localizesInfoTip: false
                ) {
                    Button(String(localized: "Remove")) { settings.removeKey(for: providerID) }
                }
            } else {
                DropletControlRow(
                    title: String(localized: "API key"),
                    subtitle: config.requiresKey
                        ? String(localized: "Kept in your Keychain.")
                        : String(localized: "Only if the server asks for one."),
                    localizesTitle: false,
                    localizesInfoTip: false
                ) {
                    HStack(spacing: 8) {
                        SecureField(String(localized: "Paste your key"), text: $keyDraft)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 200)
                            .onSubmit(saveKey)
                        Button(String(localized: "Save"), action: saveKey)
                            .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    private func saveKey() {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        settings.setKey(key, for: providerID)
        keyDraft = ""
    }

    // MARK: Address

    private func addressSection(_ config: ThunderstormAIProviderConfig) -> some View {
        Section {
            DropletControlRow(
                title: String(localized: "Server address"),
                subtitle: String(localized: "A new address asks for the key again."),
                localizesTitle: false,
                localizesInfoTip: false
            ) {
                HStack(spacing: 8) {
                    TextField(config.defaultBaseURL, text: $addressDraft)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                        .onSubmit { settings.setBaseURL(addressDraft, provider: providerID) }
                    Button(String(localized: "Save")) { settings.setBaseURL(addressDraft, provider: providerID) }
                        .disabled(addressDraft.trimmingCharacters(in: .whitespaces) == config.baseURL)
                }
            }
        } footer: {
            if config.kind == .compatible {
                Text("Ollama, LM Studio and other local servers work here; nothing leaves this Mac for them.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Models

    private func modelsSection(_ config: ThunderstormAIProviderConfig) -> some View {
        let models = catalog.models(for: config)
        return Section {
            DropletControlRow(
                title: String(localized: "Models"),
                subtitle: catalog.failures[providerID] ?? String(localized: "\(models.count) available"),
                localizesTitle: false,
                localizesInfoTip: false
            ) {
                HStack(spacing: 8) {
                    if catalog.refreshing.contains(providerID) {
                        ProgressView().controlSize(.small)
                    }
                    Button(String(localized: "Refresh")) { catalog.refresh(providerID) }
                        .disabled(catalog.refreshing.contains(providerID) || (config.requiresKey && !settings.hasKey(providerID)))
                }
            }
            DropletControlRow(
                title: String(localized: "Add a model by its id"),
                subtitle: String(localized: "For a model the list does not show."),
                localizesTitle: false,
                localizesInfoTip: false
            ) {
                HStack(spacing: 8) {
                    TextField(String(localized: "Model id"), text: $modelDraft)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .onSubmit(addModel)
                    Button(String(localized: "Add"), action: addModel)
                        .disabled(modelDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            ForEach(config.manualModels, id: \.self) { model in
                DropletControlRow(title: model, localizesTitle: false, localizesInfoTip: false) {
                    Button(String(localized: "Remove")) {
                        settings.update(providerID) { $0.manualModels.removeAll { $0 == model } }
                    }
                }
            }
        }
    }

    private func addModel() {
        let id = modelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        settings.update(providerID) { if !$0.manualModels.contains(id) { $0.manualModels.append(id) } }
        modelDraft = ""
    }

    // MARK: Command-line tool

    private func commandLineSection(_ config: ThunderstormAIProviderConfig) -> some View {
        let tool = ThunderstormAICommandLineTool.tool(forProviderID: providerID)
        let found = tool.flatMap { tools.path(for: $0) }
        return Section {
            DropletControlRow(
                title: String(localized: "Found at"),
                subtitle: String(localized: "Looked up on your login shell's PATH."),
                localizesTitle: false,
                localizesInfoTip: false
            ) {
                HStack(spacing: 8) {
                    if tools.isSearching { ProgressView().controlSize(.small) }
                    Text(verbatim: found ?? String(localized: "Not found"))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            DropletControlRow(
                title: String(localized: "Path"),
                subtitle: String(localized: "Use this one instead of the one found."),
                localizesTitle: false,
                localizesInfoTip: false
            ) {
                HStack(spacing: 8) {
                    TextField(tool.map { "/opt/homebrew/bin/" + $0.executable } ?? "", text: $pathDraft)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onSubmit { settings.update(providerID) { $0.commandPath = pathDraft } }
                    Button(String(localized: "Save")) { settings.update(providerID) { $0.commandPath = pathDraft } }
                }
            }
        } header: {
            settingsSectionNote("It runs with its own account and limits, and may change between versions.")
        } footer: {
            settingsFooterButtonBar {
                Button(String(localized: "Find again")) { tools.search() }
                    .disabled(tools.isSearching)
            }
        }
    }
}
