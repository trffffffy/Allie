import DroppyKit
//
//  ThunderstormAISettingsPage.swift
//  Droppy
//
//  Settings, Thunderstorm, AI. A category page of Thunderstorm's droplet
//  page (`ThunderstormSettingsPages`), so a native Form: a `Group` of
//  sections. The switch that turns AI on comes first and asks in a glass
//  dialog; everything else shows once it is on: the models, the providers
//  (each on a page of its own, with its key, address and models), the
//  command-line tools, how chats are kept, the user's own instructions
//  (hidden until asked for), web search, and MCP servers (a switch of their
//  own, asked first, then a page per server).
//
//  Pages: "ai" (this one), "ai.provider:<provider id>", "ai.mcp:<server id>".
//

import SwiftUI

struct ThunderstormAISettingsPage: View {
    nonisolated static let categoryID = "ai"
    nonisolated static let providerPagePrefix = "ai.provider:"
    nonisolated static let mcpPagePrefix = "ai.mcp:"

    /// The page for a Thunderstorm page id this file owns.
    @MainActor
    static func page(id: String) -> AnyView? {
        if id == categoryID { return AnyView(ThunderstormAISettingsPage()) }
        if id.hasPrefix(providerPagePrefix) {
            return AnyView(ThunderstormAIProviderPage(providerID: String(id.dropFirst(providerPagePrefix.count))))
        }
        if id.hasPrefix(mcpPagePrefix), let uuid = UUID(uuidString: String(id.dropFirst(mcpPagePrefix.count))) {
            return AnyView(ThunderstormMCPServerPage(serverID: uuid))
        }
        return nil
    }

    @ObservedObject private var settings = ThunderstormAISettings.shared
    @ObservedObject private var catalog = ThunderstormAIModelCatalog.shared
    @ObservedObject private var mcp = ThunderstormMCPSettings.shared
    @ObservedObject private var tools = ThunderstormAICommandLineTools.shared
    @State private var showsInstructions = false

    var body: some View {
        Group {
            DropletSettingsCard {
                DropletToggleRow(
                    title: String(localized: "Turn on AI"),
                    subtitle: String(localized: "Off until you turn it on; chats use this Mac's model first."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: Binding(get: { settings.isEnabled }, set: { settings.requestEnabled($0) })
                )
                .settingsSearchAnchor("droplet-thunderstorm-ai-enabled")
            }
            if settings.isEnabled {
                modelsSection
                providersSection
                commandLineSection
                chatsSection
                instructionsSection
                webSearchSection
                mcpSection
                shortcutsSection
            }
        }
        .onAppear {
            catalog.refreshStaleProviders()
            if settings.providers.contains(where: { $0.kind == .commandLine && $0.isEnabled }) {
                tools.searchIfNeeded()
            }
        }
    }

    // MARK: Models

    private var modelsSection: some View {
        DropletSettingsSection {
            settingsSectionHeader("Models")
        } content: {
            DropletSettingsCard {
                ThunderstormAIModelPickerRow(
                    title: String(localized: "Default model"),
                    subtitle: String(localized: "What new chats use."),
                    automaticTitle: String(localized: "Automatic"),
                    selection: $settings.defaultModelKey,
                    groupPosition: .top
                )
                .settingsSearchAnchor("droplet-thunderstorm-ai-models")
                ThunderstormAIModelPickerRow(
                    title: String(localized: "Quick questions"),
                    subtitle: String(localized: "For text sent from search with Tab, and Ask AI."),
                    automaticTitle: String(localized: "Same as default"),
                    selection: $settings.quickModelKey,
                    groupPosition: .middle
                )
                settingsUnifiedPickerRow(
                    title: String(localized: "Reasoning effort"),
                    subtitle: String(localized: "How hard a reasoning model thinks, unless a chat says otherwise."),
                    options: ThunderstormAIReasoningEffort.standard,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .bottom,
                    isSelected: { $0 == settings.reasoningEffort },
                    action: { settings.reasoningEffort = $0 },
                    content: { effort, _, _ in
                        SettingsPickerLabel(title: effort.title, localizesTitle: false)
                    }
                )
            }
        }
    }

    // MARK: Providers

    private var providersSection: some View {
        Section {
            ForEach(Array(settings.providers.filter { $0.kind != .commandLine }.enumerated()), id: \.element.id) { index, config in
                DropletPageRow(
                    title: config.name,
                    subtitle: Self.providerSubtitle(config),
                    value: Self.providerState(config, settings: settings),
                    page: Self.providerPagePrefix + config.id,
                    pageTitle: config.name
                )
                .settingsSearchAnchorIfPresent(index == 0 ? "droplet-thunderstorm-ai-providers" : nil)
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Providers")
                settingsSectionNote("Nothing leaves this Mac unless you choose a cloud model.")
            }
        } footer: {
            settingsFooterButtonBar {
                Button(String(localized: "Add server…")) {
                    let id = settings.addCustomProvider()
                    AppDelegate.openVelaSettingsPage(
                        pageID: Self.providerPagePrefix + id,
                        title: String(localized: "Custom server")
                    )
                }
            }
        }
    }

    static func providerSubtitle(_ config: ThunderstormAIProviderConfig) -> String {
        switch config.kind {
        case .apple: return String(localized: "Private, free, text only.")
        case .openAI, .anthropic, .google: return String(localized: "With your API key.")
        case .openRouter: return String(localized: "Many models with one key.")
        case .compatible: return config.effectiveBaseURL
        case .commandLine: return String(localized: "Uses the tool's own sign-in.")
        }
    }

    @MainActor
    static func providerState(_ config: ThunderstormAIProviderConfig, settings: ThunderstormAISettings) -> String {
        guard config.isEnabled else { return String(localized: "Off") }
        switch config.kind {
        case .apple:
            return ThunderstormAIOnDevice.status == .available ? String(localized: "On") : String(localized: "Unavailable")
        case .commandLine:
            return settings.isUsable(config) ? String(localized: "On") : String(localized: "Not found")
        default:
            return settings.isUsable(config) ? String(localized: "On") : String(localized: "Needs a key")
        }
    }

    // MARK: Command-line tools

    private var commandLineSection: some View {
        Section {
            ForEach(Array(settings.providers.filter { $0.kind == .commandLine }.enumerated()), id: \.element.id) { index, config in
                DropletPageRow(
                    title: config.name,
                    subtitle: tools.paths[ThunderstormAICommandLineTool.tool(forProviderID: config.id)?.id ?? ""] ?? String(localized: "Not found on this Mac yet"),
                    value: Self.providerState(config, settings: settings),
                    page: Self.providerPagePrefix + config.id,
                    pageTitle: config.name
                )
                .settingsSearchAnchorIfPresent(index == 0 ? "droplet-thunderstorm-ai-command-line" : nil)
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Command-line tools")
                settingsSectionNote("AI tools you already signed in to, each off until you turn it on.")
            }
        } footer: {
            settingsFooterButtonBar {
                Button(String(localized: "Find again")) { tools.search() }
                    .disabled(tools.isSearching)
            }
        }
    }

    // MARK: Chats

    private var chatsSection: some View {
        Section {
            DropletSettingsCard {
                settingsUnifiedPickerRow(
                    title: String(localized: "Continue the last chat"),
                    subtitle: String(localized: "Opening chat goes back to the last one unless it has been quiet this long."),
                    options: ThunderstormAISettings.continueOptions,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .top,
                    isSelected: { $0 == settings.continueChatMinutes },
                    action: { settings.continueChatMinutes = $0 },
                    content: { minutes, _, _ in
                        SettingsPickerLabel(title: Self.continueTitle(minutes), localizesTitle: false)
                    }
                )
                .settingsSearchAnchor("droplet-thunderstorm-ai-chats")
                settingsUnifiedPickerRow(
                    title: String(localized: "Keep chats"),
                    subtitle: String(localized: "Older chats go; pinned chats stay."),
                    options: ThunderstormAISettings.retentionOptions,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .middle,
                    isSelected: { $0 == settings.retentionDays },
                    action: { settings.retentionDays = $0 },
                    content: { days, _, _ in
                        SettingsPickerLabel(title: Self.retentionTitle(days), localizesTitle: false)
                    }
                )
                DropletToggleRow(
                    title: String(localized: "Say when a reply is ready"),
                    subtitle: String(localized: "In the notch, when the chat is not on screen."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $settings.notifiesWhenDone
                )
            }
            .settingsSectionOwnsCard()
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Chats")
                settingsSectionNote("Kept on this Mac only, never in a backup.")
            }
        } footer: {
            settingsFooterButtonBar {
                Button(String(localized: "Open chat window")) {
                    ThunderstormAIChatWindowController.shared.showContinuing()
                }
                Button(String(localized: "Delete all chats…")) {
                    ThunderstormAIChatCommands.confirmDeleteAll(then: nil)
                }
            }
        }
    }

    static func continueTitle(_ minutes: Int) -> String {
        switch minutes {
        case 0: return String(localized: "Always start a new chat")
        case -1: return String(localized: "Always continue")
        default: return String(localized: "Within \(minutes) minutes")
        }
    }

    static func retentionTitle(_ days: Int) -> String {
        switch days {
        case 0: return String(localized: "Forever")
        case 7: return String(localized: "7 days")
        case 30: return String(localized: "30 days")
        default: return String(localized: "3 months")
        }
    }

    // MARK: Instructions

    private var instructionsSection: some View {
        DropletSettingsSection {
            settingsSectionHeader("Instructions")
        } content: {
            DropletSettingsCard {
                DropletControlRow(
                    title: String(localized: "Custom instructions"),
                    subtitle: String(localized: "Sent with every chat, to every model."),
                    localizesTitle: false,
                    localizesInfoTip: false
                ) {
                    Button(showsInstructions ? String(localized: "Hide") : (settings.systemPrompt.isEmpty ? String(localized: "Add…") : String(localized: "Show"))) {
                        showsInstructions.toggle()
                    }
                }
                .settingsSearchAnchor("droplet-thunderstorm-ai-instructions")
                if showsInstructions {
                    DropletStackedRow(
                        title: String(localized: "Instructions"),
                        localizesTitle: false,
                        alwaysStacks: true
                    ) {
                        TextEditor(text: $settings.systemPrompt)
                            .font(.body)
                            .frame(minHeight: 90, maxHeight: 180)
                            .scrollContentBackground(.hidden)
                            .padding(4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                    }
                }
            }
        }
    }

    // MARK: Web search

    private var webSearchSection: some View {
        DropletSettingsCard {
            DropletToggleRow(
                title: String(localized: "Allow web search"),
                subtitle: String(localized: "A chat can let its model search the web, with ⇧⌘S."),
                localizesTitle: false,
                localizesInfoTip: false,
                isOn: $settings.allowsWebSearch
            )
            .settingsSearchAnchor("droplet-thunderstorm-ai-web-search")
        }
    }

    // MARK: MCP

    private var mcpSection: some View {
        Section {
            DropletToggleRow(
                title: String(localized: "Use MCP servers"),
                subtitle: String(localized: "Tools chats can call; each asks before it runs."),
                localizesTitle: false,
                localizesInfoTip: false,
                isOn: Binding(get: { mcp.isEnabled }, set: { mcp.requestEnabled($0) })
            )
            .settingsSearchAnchor("droplet-thunderstorm-ai-mcp")
            if mcp.isEnabled {
                settingsUnifiedPickerRow(
                    title: String(localized: "Tool rounds per reply"),
                    subtitle: String(localized: "How many times one reply may call tools."),
                    options: ThunderstormAISettings.toolRoundOptions,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .bottom,
                    isSelected: { $0 == settings.toolRoundLimit },
                    action: { settings.toolRoundLimit = $0 },
                    content: { rounds, _, _ in
                        SettingsPickerLabel(title: rounds == 0 ? String(localized: "No limit") : "\(rounds)", localizesTitle: false)
                    }
                )
                ForEach(mcp.servers) { server in
                    DropletPageRow(
                        title: server.displayName,
                        subtitle: server.transport == .local ? server.command : server.url,
                        value: server.isEnabled ? String(localized: "On") : String(localized: "Off"),
                        page: Self.mcpPagePrefix + server.id.uuidString,
                        pageTitle: server.displayName
                    )
                }
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("MCP servers")
                settingsSectionNote("A local server runs on this Mac; add only servers you trust.")
            }
        } footer: {
            if mcp.isEnabled {
                settingsFooterButtonBar {
                    Button(String(localized: "Add local server…")) { addServer(.local) }
                    Button(String(localized: "Add remote server…")) { addServer(.remote) }
                }
            }
        }
    }

    private func addServer(_ transport: ThunderstormMCPServer.Transport) {
        let id = mcp.add(transport)
        AppDelegate.openVelaSettingsPage(
            pageID: Self.mcpPagePrefix + id.uuidString,
            title: transport == .local ? String(localized: "Local server") : String(localized: "Remote server")
        )
    }

    // MARK: Shortcuts

    private var shortcutsSection: some View {
        DropletSettingsCard {
            ShortcutsSettingsLinkRow(
                sectionID: ThunderstormHotkeyCatalog.sectionID,
                entryID: ThunderstormHotkeyCatalog.anchorID(forEntryID: ThunderstormEntryID.command(ThunderstormAIChatCommands.chatCommandID)),
                subtitle: String(localized: "Give AI Chat or the chat window a hotkey of its own.")
            )
        }
    }
}

// MARK: - A model picker row

/// A Settings row that picks a model: an automatic choice, then every model
/// the enabled providers offer, one section per provider. Selection is a
/// "provider/model" key, "" for automatic. For AI quick actions' model
/// override too.
struct ThunderstormAIModelPickerRow: View {
    let title: String
    let subtitle: String
    let automaticTitle: String
    @Binding var selection: String
    var groupPosition: SettingsGroupPosition = .bottom

    @ObservedObject private var settings = ThunderstormAISettings.shared
    @ObservedObject private var catalog = ThunderstormAIModelCatalog.shared

    var body: some View {
        // Once per pass: every provider's list is walked here and nowhere
        // else, and labels come from a dictionary rather than a search.
        let models = catalog.availableModels
        DropletGroupedPickerRow(
            title: title,
            subtitle: subtitle,
            localizesTitle: false,
            localizesInfoTip: false
        ) {
            ThunderstormAIModelSectionedPicker(
                accessibilityLabel: title,
                automaticTitle: automaticTitle,
                models: models,
                selection: $selection
            )
        }
    }
}

/// The pop-up itself: a native menu with a section per provider. In a
/// grouped Form it is the row (it takes the row's label); elsewhere it is a
/// plain menu pop-up beside the row's title.
private struct ThunderstormAIModelSectionedPicker: View, SettingsPickerRowLabelConsuming {
    let accessibilityLabel: String
    let automaticTitle: String
    let models: [ThunderstormAIModel]
    @Binding var selection: String

    @Environment(\.settingsNativeForm) private var isNativeForm
    @Environment(\.settingsPickerRowLabel) private var rowLabel

    private struct Provider: Identifiable {
        let name: String
        var models: [ThunderstormAIModel]
        var id: String { name }
    }

    var body: some View {
        var providers: [Provider] = []
        var byKey: [String: ThunderstormAIModel] = [:]
        for model in models {
            byKey[model.id] = model
            if let index = providers.firstIndex(where: { $0.name == model.providerName }) {
                providers[index].models.append(model)
            } else {
                providers.append(Provider(name: model.providerName, models: [model]))
            }
        }
        let unavailable = !selection.isEmpty && byKey[selection] == nil
        return Picker(selection: $selection) {
            Text(verbatim: automaticTitle).tag("")
            ForEach(providers) { provider in
                Section(provider.name) {
                    ForEach(provider.models) { model in
                        Text(verbatim: model.name).tag(model.id)
                    }
                }
            }
            // A chosen model that cannot answer now stays visible as chosen.
            if unavailable {
                Section {
                    Text(verbatim: String(localized: "\(selection) (unavailable)")).tag(selection)
                }
            }
        } label: {
            if isNativeForm, let rowLabel {
                rowLabel
            }
        }
        .pickerStyle(.menu)
        .settingsLabelsHidden(!(isNativeForm && rowLabel != nil))
        .fixedSize(horizontal: !isNativeForm, vertical: false)
        .accessibilityLabel(Text(verbatim: accessibilityLabel))
    }
}
