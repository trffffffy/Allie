//
//  HarnessHostServicesPages.swift
//  DroppyKitHarness
//
//  Live simulators for DroppyKit's host-bridged services and integration
//  protocols:
//  - Host AI (`host.ai` / `HarnessAIService`, 1.34.0)
//  - MCP Tools (`MCPToolProviding`, 1.21.0)
//  - Media Player Integration (`MediaPlayerIntegrating`, 1.31.0)
//

import AppKit
import SwiftUI
import DroppyKit

// MARK: - 1. Host AI Simulator (1.34.0)

struct HarnessHostAIPage: View {
    @EnvironmentObject private var session: HarnessSession

    @State private var promptText = "Summarize the current droplet state in two concise sentences."
    @State private var systemPrompt = ""
    @State private var selectedModelID = "default"
    @State private var useStreaming = true
    @State private var isRunning = false
    @State private var outputText = ""
    @State private var errorText: String?
    @State private var lastLatencyMs: Int?
    @State private var activeTask: Task<Void, Never>?

    private static let presetModels: [DropletAIModel] = [
        HarnessAIService.defaultModel,
        DropletAIModel(
            id: "openai/gpt-5",
            name: "GPT-5",
            providerID: "openai",
            providerName: "OpenAI",
            isLocal: false,
            isSubscriptionTool: false,
            detail: "Cloud API key in Keychain",
            reasoningEfforts: ["low", "medium", "high"],
            supportsFastMode: true
        ),
        DropletAIModel(
            id: "claude-code/sonnet",
            name: "Claude Sonnet",
            providerID: "claude-code",
            providerName: "Claude Code",
            isLocal: false,
            isSubscriptionTool: true,
            detail: "Signed-in CLI subscription",
            reasoningEfforts: ["automatic", "high"],
            supportsFastMode: false
        ),
        DropletAIModel(
            id: "local/llama-3.3",
            name: "Llama 3.3",
            providerID: "local",
            providerName: "Local server",
            isLocal: true,
            isSubscriptionTool: false,
            detail: "OpenAI-compatible localhost endpoint",
            reasoningEfforts: [],
            supportsFastMode: true
        )
    ]

    private var service: HarnessAIService {
        session.workspace.ai
    }

    private var aiState: DropletAIState {
        service.state
    }

    private var hasCapability: Bool {
        session.recorder.grantedCapabilities.contains(.ai)
    }

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            DropletSettingsHeroHeader(
                title: "Host AI",
                subtitle: "Simulate Droppy's connected on-device, API, and CLI models through host.ai with live streaming.",
                badge: "DroppyKit 1.34"
            ) { size, radius in
                HarnessCategoryIcon(
                    symbol: "cpu.fill",
                    tint: HarnessClearSkyPalette.ultramarine,
                    size: size,
                    cornerRadius: radius
                )
            }

            if !hasCapability {
                DropletSettingsCard {
                    DropletControlRow(
                        title: "Missing \"ai\" capability",
                        infoTip: "Grant the ai capability so calls to host.ai succeed in this harness session."
                    ) {
                        Button("Grant ai") {
                            session.setCapability(.ai, granted: true)
                        }
                        .buttonStyle(DroppyAccentButtonStyle(size: .small))
                    }
                }
            }

            serviceStateCard
            modelsCatalogCard
            promptTesterCard
            requestLogCard
        }
        .onDisappear {
            activeTask?.cancel()
        }
    }

    private var serviceStateCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Service state", trailing: aiState.isReady ? "ready" : "unavailable")
            DropletSettingsCard {
                DropletToggleRow(
                    title: "AI enabled in Settings",
                    subtitle: "Toggle off to verify how your droplet handles DropletAIError.disabled.",
                    isOn: Binding(
                        get: { aiState.isEnabled },
                        set: { service.setEnabled($0) }
                    )
                )
                DropletSettingsDivider()
                DropletToggleRow(
                    title: "Discovering CLI tools",
                    subtitle: "Simulates login-shell discovery of signed-in CLI providers.",
                    isOn: Binding(
                        get: { aiState.isDiscoveringTools },
                        set: { service.setDiscoveringTools($0, statusMessage: $0 ? "Checking installed AI CLI tools..." : nil) }
                    )
                )
                DropletSettingsDivider()
                DropletControlRow(
                    title: "Status",
                    infoTip: aiState.statusMessage ?? "Host AI is ready to stream."
                ) {
                    HStack(spacing: 8) {
                        HarnessPill(
                            text: aiState.isReady ? "\(aiState.models.count) model(s) ready" : "Not ready",
                            tone: aiState.isReady ? .good : .warning
                        )
                        Button("Refresh") {
                            session.host.ai.refresh()
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))
                    }
                }
            }
        }
    }

    private var modelsCatalogCard: some View {
        let activeIDs = Set(aiState.models.map(\.id))
        let items: [DropletSettingsToggleTileItem] = Self.presetModels.map { model in
            DropletSettingsToggleTileItem(
                id: model.id,
                title: model.name,
                subtitle: model.providerName,
                systemImage: model.isLocal ? "desktopcomputer" : (model.isSubscriptionTool ? "terminal.fill" : "cloud.fill"),
                isEnabled: activeIDs.contains(model.id)
            )
        }

        return DropletSettingsToggleTileGrid(
            title: "Simulated connected providers",
            items: items,
            columns: 4,
            showsEnabledCount: true
        ) { toggledID in
            var next = aiState.models
            if let existingIndex = next.firstIndex(where: { $0.id == toggledID }) {
                next.remove(at: existingIndex)
            } else if let preset = Self.presetModels.first(where: { $0.id == toggledID }) {
                next.append(preset)
            }
            service.setModels(next)
        }
    }

    private var promptTesterCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Live prompt test", trailing: lastLatencyMs.map { "\($0) ms" })
            DropletSettingsCard {
                DropletControlRow(title: "Target model") {
                    Picker("Model", selection: $selectedModelID) {
                        Text("Default").tag("default")
                        Text("Quick").tag("quick")
                        ForEach(aiState.models) { model in
                            Text(verbatim: model.fullName).tag(model.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
                DropletSettingsDivider()
                DropletToggleRow(
                    title: "Stream incremental deltas",
                    subtitle: "Off uses DropletAIService.complete(_:) for a single collected response.",
                    isOn: $useStreaming
                )
                DropletSettingsDivider()
                DropletStackedRow(title: "Prompt") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Enter a test prompt...", text: $promptText)
                            .dropletGlassTextField()
                        TextField("Optional system prompt...", text: $systemPrompt)
                            .dropletGlassTextField()
                        HStack(spacing: 8) {
                            Button(isRunning ? "Cancel" : "Send through host.ai") {
                                if isRunning {
                                    activeTask?.cancel()
                                    isRunning = false
                                } else {
                                    runPromptTest()
                                }
                            }
                            .buttonStyle(DroppyAccentButtonStyle(size: .small))
                            .disabled(promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isRunning)

                            if !outputText.isEmpty || errorText != nil {
                                Button("Clear") {
                                    outputText = ""
                                    errorText = nil
                                    lastLatencyMs = nil
                                }
                                .buttonStyle(DroppyQuietButtonStyle(size: .small))
                            }
                        }
                    }
                }

                if !outputText.isEmpty || errorText != nil {
                    DropletSettingsDivider()
                    DropletStackedRow(title: errorText == nil ? "Response" : "Error") {
                        Text(verbatim: errorText ?? outputText)
                            .font(.system(size: 12.5, design: errorText == nil ? .default : .monospaced))
                            .foregroundStyle(errorText == nil ? AdaptiveColors.primaryTextAuto : Color.red)
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(HarnessClearSkyPalette.wellFill)
                            )
                    }
                }
            }
        }
    }

    private var requestLogCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Recorded host.ai requests")
            DropletSettingsCard {
                if service.recordedRequests.isEmpty {
                    DropletStackedRow(
                        title: "No requests yet",
                        infoTip: "Every call to host.ai.stream(_:) or host.ai.complete(_:) from your droplet or the tester above appears here."
                    ) { EmptyView() }
                } else {
                    ForEach(Array(service.recordedRequests.suffix(15).reversed().enumerated()), id: \.offset) { index, request in
                        if index > 0 { DropletSettingsDivider() }
                        DropletControlRow(
                            title: request.messages.last?.text ?? "(empty)",
                            infoTip: "Model: \(request.modelID ?? "default") · \(request.messages.count) message(s)"
                        ) {
                            DropletValuePill(text: request.modelID ?? "default")
                        }
                    }
                }
            }
        }
    }

    private func runPromptTest() {
        activeTask?.cancel()
        outputText = ""
        errorText = nil
        lastLatencyMs = nil
        isRunning = true

        let request = DropletAIRequest(
            prompt: promptText,
            systemPrompt: systemPrompt.isEmpty ? nil : systemPrompt,
            modelID: selectedModelID
        )
        let startedAt = Date()
        let streaming = useStreaming

        activeTask = Task { @MainActor in
            do {
                if streaming {
                    for try await delta in session.host.ai.stream(request) {
                        guard !Task.isCancelled else { break }
                        outputText += delta
                    }
                } else {
                    outputText = try await session.host.ai.complete(request)
                }
                lastLatencyMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            }
            isRunning = false
        }
    }
}

// MARK: - 2. MCP Tools Inspector & Runner (1.21.0)

struct HarnessMCPToolsPage: View {
    @EnvironmentObject private var session: HarnessSession

    @State private var selectedToolName: String?
    @State private var argumentsJSON = "{}"
    @State private var isRunning = false
    @State private var resultOutput: String?
    @State private var resultError: String?
    @State private var elapsedMs: Int?

    private var provider: (any MCPToolProviding)? {
        session.droplet as? any MCPToolProviding
    }

    private var tools: [DropletMCPTool] {
        provider?.mcpTools ?? []
    }

    private var selectedTool: DropletMCPTool? {
        tools.first { $0.name == selectedToolName } ?? tools.first
    }

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            DropletSettingsHeroHeader(
                title: "MCP tools",
                subtitle: "Inspect JSON schemas and invoke MCPToolProviding actions directly as Claude, Cursor, or Codex would.",
                badge: "DroppyKit 1.21"
            ) { size, radius in
                HarnessCategoryIcon(
                    symbol: "hammer.fill",
                    tint: .orange,
                    size: size,
                    cornerRadius: radius
                )
            }

            if let provider {
                if tools.isEmpty {
                    DropletSettingsCard {
                        DropletStackedRow(
                            title: "No MCP tools returned",
                            infoTip: "Return DropletMCPTool values from mcpTools to expose them through Droppy's MCP server."
                        ) { EmptyView() }
                    }
                } else {
                    toolsListCard
                    if let tool = selectedTool {
                        runnerCard(provider: provider, tool: tool)
                    }
                }
            } else {
                HarnessMissingSurface(
                    surface: "MCP tools",
                    protocolName: "MCPToolProviding",
                    manifestValue: "MCPToolProviding conformance"
                )
            }
        }
    }

    private var toolsListCard: some View {
        let dropletID = type(of: session.droplet).id.rawValue
        return VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Registered tools (\(tools.count))")
            DropletSettingsCard {
                ForEach(Array(tools.enumerated()), id: \.element.name) { index, tool in
                    if index > 0 { DropletSettingsDivider() }
                    let isSelected = selectedTool?.name == tool.name
                    Button {
                        selectedToolName = tool.name
                        resultOutput = nil
                        resultError = nil
                        elapsedMs = nil
                    } label: {
                        DropletControlRow(
                            title: tool.title,
                            infoTip: "\(tool.summary) (Server name: droplet_\(dropletID)_\(tool.name))"
                        ) {
                            HStack(spacing: 6) {
                                if tool.isDestructive {
                                    HarnessPill(text: "Destructive", tone: .bad)
                                }
                                HarnessPill(
                                    text: isSelected ? "Selected" : tool.name,
                                    tone: isSelected ? .good : .neutral
                                )
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func runnerCard(provider: any MCPToolProviding, tool: DropletMCPTool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Invoke · \(tool.name)", trailing: elapsedMs.map { "\($0) ms" })
            DropletSettingsCard {
                DropletStackedRow(title: "Input JSON Schema") {
                    Text(verbatim: prettyPrintedJSON(tool.inputSchemaJSON))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(HarnessClearSkyPalette.wellFill)
                        )
                }
                DropletSettingsDivider()
                DropletStackedRow(title: "Arguments JSON") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("{\"key\": \"value\"}", text: $argumentsJSON)
                            .font(.system(size: 12.5, design: .monospaced))
                            .dropletGlassTextField()

                        HStack(spacing: 8) {
                            Button(isRunning ? "Running..." : "Run tool") {
                                runTool(provider: provider, tool: tool)
                            }
                            .buttonStyle(DroppyAccentButtonStyle(size: .small))
                            .disabled(isRunning)

                            Button("Reset {}") {
                                argumentsJSON = "{}"
                            }
                            .buttonStyle(DroppyQuietButtonStyle(size: .small))
                        }
                    }
                }

                if let resultOutput {
                    DropletSettingsDivider()
                    DropletStackedRow(title: "Output") {
                        Text(verbatim: prettyPrintedJSON(resultOutput))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(AdaptiveColors.primaryTextAuto)
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(HarnessClearSkyPalette.wellFill)
                            )
                    }
                }

                if let resultError {
                    DropletSettingsDivider()
                    DropletStackedRow(title: "Error") {
                        Text(verbatim: resultError)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Color.red)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func runTool(provider: any MCPToolProviding, tool: DropletMCPTool) {
        isRunning = true
        resultOutput = nil
        resultError = nil
        elapsedMs = nil
        let payload = argumentsJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : argumentsJSON
        let startedAt = Date()

        Task { @MainActor in
            do {
                let output = try await provider.performMCPTool(named: tool.name, argumentsJSON: payload)
                resultOutput = output
                elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
            } catch {
                resultError = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
                elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
            }
            isRunning = false
        }
    }

    private func prettyPrintedJSON(_ raw: String) -> String {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let string = String(data: pretty, encoding: .utf8) else {
            return raw
        }
        return string
    }
}

// MARK: - 3. Media Player Simulator (1.31.0)

struct HarnessMediaPlayerPage: View {
    @EnvironmentObject private var session: HarnessSession

    @State private var isSessionActive = false
    @State private var sampleTrackTitle = "Moonlit Water"
    @State private var sampleTrackArtist = "Droppy Studio"
    @State private var sampleTrackAlbum = "Clear Sky Sessions"
    @State private var fetchedLyrics: DropletMediaLyrics?
    @State private var isFetchingLyrics = false
    @State private var lastTransportNote: String?

    private var provider: (any MediaPlayerIntegrating)? {
        session.droplet as? any MediaPlayerIntegrating
    }

    private var playerState: DropletMediaPlayerState {
        session.mediaPlayerState ?? .empty
    }

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            DropletSettingsHeroHeader(
                title: "Media player",
                subtitle: "Simulate active music sessions, Now Playing feeds, favorites, Playing Next queues, transport, and lyrics.",
                badge: "DroppyKit 1.31"
            ) { size, radius in
                HarnessCategoryIcon(
                    symbol: "music.note",
                    tint: .pink,
                    size: size,
                    cornerRadius: radius
                )
            }

            if let provider {
                descriptorCard(provider.mediaPlayerDescriptor)
                sessionAndNowPlayingCard(provider: provider)
                queueCard(provider: provider)
                lyricsCard(provider: provider)
            } else {
                HarnessMissingSurface(
                    surface: "media player integration",
                    protocolName: "MediaPlayerIntegrating",
                    manifestValue: "media-read / media-transport (capabilities)"
                )
            }
        }
    }

    private func descriptorCard(_ descriptor: DropletMediaPlayerDescriptor) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Player descriptor")
            DropletSettingsCard {
                DropletControlRow(title: "Display name") {
                    DropletValuePill(text: descriptor.displayName)
                }
                DropletSettingsDivider()
                DropletControlRow(title: "Bundle identifiers") {
                    DropletValuePill(text: descriptor.bundleIdentifiers.joined(separator: ", "))
                }
                DropletSettingsDivider()
                DropletControlRow(title: "Favorite style") {
                    DropletValuePill(text: descriptor.favoriteStyle.rawValue)
                }
                DropletSettingsDivider()
                DropletStackedRow(title: "Declared capabilities") {
                    let labels = capabilityLabels(descriptor.capabilities)
                    if labels.isEmpty {
                        Text(verbatim: "None")
                            .font(.system(size: 12))
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(labels, id: \.self) { label in
                                    HarnessPill(text: label, tone: .good)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func sessionAndNowPlayingCard(provider: any MediaPlayerIntegrating) -> some View {
        let descriptor = provider.mediaPlayerDescriptor
        let nowPlaying = playerState.nowPlaying

        return VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader(
                "Session & transport",
                trailing: isSessionActive ? "active" : "inactive"
            )
            DropletSettingsCard {
                DropletStackedRow(title: "Lifecycle simulation") {
                    HStack(spacing: 8) {
                        Button(isSessionActive ? "Deactivate session" : "Activate session") {
                            if isSessionActive {
                                provider.mediaSessionDidDeactivate()
                                isSessionActive = false
                            } else {
                                let bundleID = descriptor.bundleIdentifiers.first ?? "com.example.player"
                                provider.mediaSessionDidActivate(bundleIdentifier: bundleID)
                                isSessionActive = true
                            }
                        }
                        .buttonStyle(DroppyAccentButtonStyle(size: .small))

                        Button("Emit trackDidChange") {
                            let track = DropletMediaTrack(
                                title: sampleTrackTitle,
                                artist: sampleTrackArtist,
                                album: sampleTrackAlbum,
                                duration: 214,
                                bundleIdentifier: descriptor.bundleIdentifiers.first
                            )
                            provider.trackDidChange(track)
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))
                    }
                }
                DropletSettingsDivider()
                DropletControlRow(
                    title: nowPlaying?.title ?? sampleTrackTitle,
                    infoTip: nowPlaying.map { "\($0.artist) · \($0.album)" } ?? "No nowPlayingFeed snapshot published yet."
                ) {
                    HarnessPill(
                        text: nowPlaying?.isPlaying == true ? "Playing" : "Paused / Idle",
                        tone: nowPlaying?.isPlaying == true ? .good : .neutral
                    )
                }
                DropletSettingsDivider()
                DropletStackedRow(title: "Controls", infoTip: lastTransportNote) {
                    HStack(spacing: 8) {
                        Button {
                            provider.toggleFavorite()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: favoriteSymbol(descriptor.favoriteStyle))
                                Text(playerState.isFavorite ? "Favorited" : "Favorite")
                            }
                        }
                        .buttonStyle(
                            playerState.isFavorite
                                ? AnyButtonStyleBox(DroppyAccentButtonStyle(size: .small))
                                : AnyButtonStyleBox(DroppyQuietButtonStyle(size: .small))
                        )

                        Button(playerState.isShuffleEnabled ? "Shuffle: On" : "Shuffle: Off") {
                            provider.toggleShuffle()
                        }
                        .buttonStyle(
                            playerState.isShuffleEnabled
                                ? AnyButtonStyleBox(DroppyAccentButtonStyle(size: .small))
                                : AnyButtonStyleBox(DroppyQuietButtonStyle(size: .small))
                        )

                        Button("Repeat: \(playerState.repeatMode.rawValue)") {
                            provider.cycleRepeatMode()
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))

                        if descriptor.capabilities.contains(.customTransport) {
                            Button("Play/Pause") {
                                let handled = provider.performMediaTransport(.togglePlayPause)
                                lastTransportNote = handled ? "Handled togglePlayPause" : "Returned false (fallback to MediaRemote)"
                            }
                            .buttonStyle(DroppyQuietButtonStyle(size: .small))

                            Button("Next") {
                                let handled = provider.performMediaTransport(.nextTrack)
                                lastTransportNote = handled ? "Handled nextTrack" : "Returned false"
                            }
                            .buttonStyle(DroppyQuietButtonStyle(size: .small))
                        }
                    }
                }
            }
        }
    }

    private func queueCard(provider: any MediaPlayerIntegrating) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Playing Next queue (\(playerState.queue.count))")
            DropletSettingsCard {
                DropletControlRow(
                    title: "Queue status",
                    infoTip: playerState.queueStatusMessage
                ) {
                    Button("Refresh queue") {
                        provider.refreshQueue()
                    }
                    .buttonStyle(DroppyQuietButtonStyle(size: .small))
                }

                if !playerState.queue.isEmpty {
                    ForEach(playerState.queue.prefix(10)) { item in
                        DropletSettingsDivider()
                        DropletControlRow(
                            title: item.title,
                            infoTip: item.artist + (item.album.map { " · \($0)" } ?? "")
                        ) {
                            HStack(spacing: 6) {
                                if item.isCurrent {
                                    HarnessPill(text: "Current", tone: .good)
                                }
                                Button("Play") {
                                    provider.playQueueItem(id: item.id)
                                }
                                .buttonStyle(DroppyQuietButtonStyle(size: .small))

                                Button("Play next") {
                                    provider.promoteQueueItemToNext(id: item.id)
                                }
                                .buttonStyle(DroppyQuietButtonStyle(size: .small))
                            }
                        }
                    }
                }
            }
        }
    }

    private func lyricsCard(provider: any MediaPlayerIntegrating) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Lyrics lookup")
            DropletSettingsCard {
                DropletStackedRow(title: "Track query") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("Track title", text: $sampleTrackTitle)
                                .dropletGlassTextField()
                            TextField("Artist", text: $sampleTrackArtist)
                                .dropletGlassTextField()
                        }
                        Button(isFetchingLyrics ? "Fetching..." : "Fetch lyrics") {
                            isFetchingLyrics = true
                            let track = DropletMediaTrack(
                                title: sampleTrackTitle,
                                artist: sampleTrackArtist,
                                album: sampleTrackAlbum,
                                duration: 214,
                                bundleIdentifier: provider.mediaPlayerDescriptor.bundleIdentifiers.first
                            )
                            Task { @MainActor in
                                fetchedLyrics = await provider.fetchLyrics(for: track)
                                isFetchingLyrics = false
                            }
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))
                        .disabled(isFetchingLyrics)
                    }
                }

                if let fetchedLyrics {
                    DropletSettingsDivider()
                    DropletStackedRow(title: "Returned lyrics") {
                        Text(verbatim: describeLyrics(fetchedLyrics))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(AdaptiveColors.primaryTextAuto)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(HarnessClearSkyPalette.wellFill)
                            )
                    }
                }
            }
        }
    }

    private func favoriteSymbol(_ style: DropletMediaFavoriteStyle) -> String {
        switch style {
        case .heart: return "heart.fill"
        case .star: return "star.fill"
        case .thumbsUp: return "hand.thumbsup.fill"
        @unknown default: return "heart.fill"
        }
    }

    private func capabilityLabels(_ caps: DropletMediaCapabilities) -> [String] {
        var result: [String] = []
        if caps.contains(.favorite) { result.append("Favorite") }
        if caps.contains(.shuffle) { result.append("Shuffle") }
        if caps.contains(.repeatMode) { result.append("Repeat") }
        if caps.contains(.repeatOne) { result.append("Repeat One") }
        if caps.contains(.queue) { result.append("Queue") }
        if caps.contains(.queuePlayItem) { result.append("Queue Play") }
        if caps.contains(.queuePromoteNext) { result.append("Play Next") }
        if caps.contains(.customTransport) { result.append("Custom Transport") }
        if caps.contains(.lyrics) { result.append("Lyrics") }
        if caps.contains(.nowPlayingFeed) { result.append("Now Playing Feed") }
        return result
    }

    private func describeLyrics(_ lyrics: DropletMediaLyrics) -> String {
        switch lyrics {
        case .lrc(let text):
            return text.isEmpty ? "(empty LRC)" : text
        case .synced(let lines):
            return lines.prefix(12).map { line in
                String(format: "[%05.2f] %@", line.timestamp, line.text)
            }.joined(separator: "\n")
        case .plain(let lines):
            return lines.prefix(12).joined(separator: "\n")
        @unknown default:
            return "(unsupported lyrics format)"
        }
    }
}
