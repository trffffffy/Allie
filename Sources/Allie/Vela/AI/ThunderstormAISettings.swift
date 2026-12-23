import DroppyKit
//
//  ThunderstormAISettings.swift
//  Droppy
//
//  What the user chose for AI: whether it is on at all (off until they turn
//  it on, and a backup can never turn it on), which providers, which model
//  by default and for quick questions, their own instructions, how chats are
//  kept, and whether a model may search the web. Providers' keys are never
//  here: they live in the Keychain (`ThunderstormAIKeychain`).
//
//  Settings keys, for the backup (WP-R). Never backed up or restored:
//  `enabledKey` (consent), `providersKey` (endpoints, which could point a
//  restored Mac's prompts elsewhere), the Keychain, the chats folder and
//  the MCP servers (`ThunderstormMCPSettings`). The rest are ordinary
//  preferences.
//

import AppKit
import Combine
import Foundation

// MARK: - Providers

enum ThunderstormAIProviderID {
    static let apple = "apple"
    static let openAI = "openai"
    static let anthropic = "anthropic"
    static let google = "google"
    static let openRouter = "openrouter"
    /// "custom.<uuid>": an OpenAI-compatible endpoint the user added.
    static let customPrefix = "custom."
    /// "cli.<tool>": a command-line AI tool already signed in on the Mac.
    static let commandLinePrefix = "cli."
}

enum ThunderstormAIProviderKind: String, Codable, Sendable {
    case apple
    case openAI
    case anthropic
    case google
    case openRouter
    /// Any server that speaks OpenAI's chat completions: a local one
    /// (Ollama, LM Studio) or a hosted one.
    case compatible
    case commandLine
}

/// One provider as the user set it up. Its key is in the Keychain under its
/// id; switching it off keeps the key.
struct ThunderstormAIProviderConfig: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var kind: ThunderstormAIProviderKind
    /// A custom endpoint's own name. Built-ins are named by kind.
    var customName: String = ""
    var isEnabled: Bool = false
    /// "" for the provider's own address.
    var baseURL: String = ""
    /// Model ids added by hand, for a server that lists none.
    var manualModels: [String] = []
    /// A command-line tool's path, when not the one on PATH.
    var commandPath: String = ""

    var name: String {
        switch kind {
        case .apple: return String(localized: "On this Mac")
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .google: return "Google Gemini"
        case .openRouter: return "OpenRouter"
        case .compatible: return customName.isEmpty ? String(localized: "Custom server") : customName
        case .commandLine: return ThunderstormAICommandLineTool.tool(forProviderID: id)?.name ?? id
        }
    }

    /// Where requests go when `baseURL` is empty.
    var defaultBaseURL: String {
        switch kind {
        case .openAI: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .google: return "https://generativelanguage.googleapis.com/v1beta"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .compatible: return "http://localhost:11434/v1"
        case .apple, .commandLine: return ""
        }
    }

    var effectiveBaseURL: String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? defaultBaseURL : trimmed
        return base.hasSuffix("/") ? String(base.dropLast()) : base
    }

    /// Whether requests need a key. A custom server may take one, and a
    /// local one usually does not.
    var requiresKey: Bool {
        switch kind {
        case .openAI, .anthropic, .google, .openRouter: return true
        case .apple, .compatible, .commandLine: return false
        }
    }

    var takesKey: Bool { kind != .apple && kind != .commandLine }

    /// Requests leave the Mac (a custom server on this Mac does not).
    var isCloud: Bool {
        switch kind {
        case .apple, .commandLine: return false
        case .compatible:
            let host = URL(string: effectiveBaseURL)?.host?.lowercased() ?? ""
            return !(host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local"))
        default: return true
        }
    }
}

// MARK: - Settings

@MainActor
final class ThunderstormAISettings: ObservableObject {
    static let shared = ThunderstormAISettings()

    // Keys (see the file comment for which are never backed up).
    nonisolated static let enabledKey = "thunderstormAIEnabled"
    nonisolated static let providersKey = "thunderstormAIProviders"
    nonisolated static let defaultModelKey = "thunderstormAIDefaultModel"
    nonisolated static let quickModelKey = "thunderstormAIQuickModel"
    nonisolated static let reasoningEffortKey = "thunderstormAIReasoningEffort"
    nonisolated static let systemPromptKey = "thunderstormAISystemPrompt"
    nonisolated static let continueChatKey = "thunderstormAIContinueChatMinutes"
    nonisolated static let retentionKey = "thunderstormAIHistoryRetentionDays"
    nonisolated static let notifiesKey = "thunderstormAINotifiesWhenDone"
    nonisolated static let webSearchKey = "thunderstormAIWebSearchAllowed"
    nonisolated static let toolRoundLimitKey = "thunderstormAIToolRoundLimit"

    /// Every key above, for the backup's exclusion list.
    nonisolated static let consentAndSecretKeys: Set<String> = [enabledKey, providersKey]

    /// AI is off until the user turns it on.
    @Published private(set) var isEnabled: Bool
    @Published private(set) var providers: [ThunderstormAIProviderConfig]
    /// "provider/model"; empty for the automatic choice.
    @Published var defaultModelKey: String { didSet { store(defaultModelKey, Self.defaultModelKey) } }
    /// For a question typed in root search and sent with Tab; empty for the
    /// default model.
    @Published var quickModelKey: String { didSet { store(quickModelKey, Self.quickModelKey) } }
    @Published var reasoningEffort: ThunderstormAIReasoningEffort {
        didSet { store(reasoningEffort.rawValue, Self.reasoningEffortKey) }
    }
    /// The user's own instructions, sent with every chat.
    @Published var systemPrompt: String { didSet { store(systemPrompt, Self.systemPromptKey) } }
    /// Minutes since the last message within which opening chat continues
    /// it: 0 always starts over, -1 always continues.
    @Published var continueChatMinutes: Int { didSet { store(continueChatMinutes, Self.continueChatKey) } }
    /// Days chats are kept; 0 keeps them.
    @Published var retentionDays: Int {
        didSet {
            store(retentionDays, Self.retentionKey)
            ThunderstormAIHistory.shared.applyRetention()
        }
    }
    /// A reply that finishes while no chat shows it says so in the notch.
    @Published var notifiesWhenDone: Bool { didSet { store(notifiesWhenDone, Self.notifiesKey) } }
    /// Models may search the web when a chat asks them to (off by default).
    @Published var allowsWebSearch: Bool { didSet { store(allowsWebSearch, Self.webSearchKey) } }
    /// Tool rounds one reply may take; 0 for no limit.
    @Published var toolRoundLimit: Int { didSet { store(toolRoundLimit, Self.toolRoundLimitKey) } }

    static let continueOptions = [0, 2, 5, 10, 30, -1]
    static let retentionOptions = [7, 30, 90, 0]
    static let toolRoundOptions = [10, 25, 50, 100, 0]

    /// Availability alone, never credentials. Model menus and streaming
    /// replies read this many times per frame; none should repeat Keychain
    /// IPC. A missing or temporarily locked item is retried after one second.
    private var keyPresence: [String: (present: Bool, expires: TimeInterval)] = [:]
    private var keyPresenceObserver: AnyCancellable?

    private init() {
        let defaults = UserDefaults.standard
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        providers = Self.loadProviders()
        defaultModelKey = defaults.string(forKey: Self.defaultModelKey) ?? ""
        quickModelKey = defaults.string(forKey: Self.quickModelKey) ?? ""
        reasoningEffort = defaults.string(forKey: Self.reasoningEffortKey)
            .flatMap(ThunderstormAIReasoningEffort.init(rawValue:)) ?? .automatic
        systemPrompt = defaults.string(forKey: Self.systemPromptKey) ?? ""
        continueChatMinutes = defaults.object(forKey: Self.continueChatKey) as? Int ?? 10
        retentionDays = defaults.object(forKey: Self.retentionKey) as? Int ?? 0
        notifiesWhenDone = defaults.object(forKey: Self.notifiesKey) as? Bool ?? true
        allowsWebSearch = defaults.bool(forKey: Self.webSearchKey)
        toolRoundLimit = defaults.object(forKey: Self.toolRoundLimitKey) as? Int ?? 25
        keyPresenceObserver = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.keyPresence.removeAll() }
    }

    private func store(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }

    // MARK: Consent

    /// Turning AI on asks first, in a glass dialog; turning it off asks
    /// nothing and keeps keys and chats.
    func requestEnabled(_ enabled: Bool) {
        guard enabled else {
            setEnabled(false)
            return
        }
        guard !isEnabled else { return }
        Task { @MainActor in
            let confirmed = await DroppyNativeAlert.confirm(
                title: String(localized: "Turn on AI?"),
                message: String(localized: "Chats use the model on this Mac first. Nothing leaves your Mac unless you choose a model from a provider you added."),
                actionButtonTitle: String(localized: "Turn On"),
                style: .informational,
                symbol: "sparkles"
            )
            if confirmed { self.setEnabled(true) }
        }
    }

    private func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if !enabled {
            ThunderstormAIChats.shared.stopAll()
            ThunderstormMCPManager.shared.stopAll()
        }
        ThunderstormLibrary.notifyChanged()
    }

    // MARK: Providers

    private static let builtInKinds: [(String, ThunderstormAIProviderKind)] = [
        (ThunderstormAIProviderID.apple, .apple),
        (ThunderstormAIProviderID.openAI, .openAI),
        (ThunderstormAIProviderID.anthropic, .anthropic),
        (ThunderstormAIProviderID.google, .google),
        (ThunderstormAIProviderID.openRouter, .openRouter),
    ]

    private static func loadProviders() -> [ThunderstormAIProviderConfig] {
        var stored: [ThunderstormAIProviderConfig] = []
        if let data = UserDefaults.standard.data(forKey: providersKey),
           let decoded = try? JSONDecoder().decode([ThunderstormAIProviderConfig].self, from: data) {
            stored = decoded
        }
        var result: [ThunderstormAIProviderConfig] = []
        for (id, kind) in builtInKinds {
            if let existing = stored.first(where: { $0.id == id }) {
                result.append(existing)
            } else {
                // The model on this Mac is the one provider on from the start.
                result.append(ThunderstormAIProviderConfig(id: id, kind: kind, isEnabled: kind == .apple))
            }
        }
        result += stored.filter { $0.kind == .compatible }
        for tool in ThunderstormAICommandLineTool.all {
            if let existing = stored.first(where: { $0.id == tool.providerID }) {
                result.append(existing)
            } else {
                result.append(ThunderstormAIProviderConfig(id: tool.providerID, kind: .commandLine))
            }
        }
        return result
    }

    private func saveProviders() {
        guard let data = try? JSONEncoder().encode(providers) else { return }
        UserDefaults.standard.set(data, forKey: Self.providersKey)
    }

    func provider(_ id: String) -> ThunderstormAIProviderConfig? {
        providers.first { $0.id == id }
    }

    var enabledProviders: [ThunderstormAIProviderConfig] {
        providers.filter(\.isEnabled)
    }

    func update(_ id: String, _ change: (inout ThunderstormAIProviderConfig) -> Void) {
        guard let index = providers.firstIndex(where: { $0.id == id }) else { return }
        var config = providers[index]
        change(&config)
        guard config != providers[index] else { return }
        let changedCommandPath = config.commandPath != providers[index].commandPath
        providers[index] = config
        saveProviders()
        if changedCommandPath { ThunderstormAIModelCatalog.shared.forget(id) }
    }

    func setEnabled(_ enabled: Bool, provider id: String) {
        keyPresence[id] = nil
        update(id) { $0.isEnabled = enabled }
        if enabled { ThunderstormAIModelCatalog.shared.refreshIfStale(id) }
    }

    /// A new address forgets the key: a key meant for one server never goes
    /// to another unasked.
    func setBaseURL(_ url: String, provider id: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let current = provider(id), current.baseURL != trimmed else { return }
        update(id) { $0.baseURL = trimmed }
        if current.takesKey {
            ThunderstormAIKeychain.providerKeys.delete(id)
            keyPresence[id] = nil
            objectWillChange.send()
        }
        ThunderstormAIModelCatalog.shared.forget(id)
    }

    func addCustomProvider() -> String {
        let id = ThunderstormAIProviderID.customPrefix + UUID().uuidString
        providers.append(ThunderstormAIProviderConfig(id: id, kind: .compatible, customName: "", isEnabled: true))
        saveProviders()
        return id
    }

    func removeProvider(_ id: String) {
        guard let config = provider(id), config.kind == .compatible else { return }
        providers.removeAll { $0.id == id }
        saveProviders()
        ThunderstormAIKeychain.providerKeys.delete(id)
        keyPresence[id] = nil
        ThunderstormAIModelCatalog.shared.forget(id)
    }

    // MARK: Keys

    func hasKey(_ providerID: String) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = keyPresence[providerID], now < cached.expires { return cached.present }
        let present = ThunderstormAIKeychain.providerKeys.contains(providerID)
        keyPresence[providerID] = (present, now + (present ? 60 : 1))
        return present
    }

    nonisolated func key(for providerID: String) -> String? {
        ThunderstormAIKeychain.providerKeys.read(providerID)
    }

    func setKey(_ key: String, for providerID: String) {
        let label = "Droppy Thunderstorm AI (" + (provider(providerID)?.name ?? providerID) + ")"
        ThunderstormAIKeychain.providerKeys.write(providerID, value: key, label: label)
        keyPresence[providerID] = nil
        objectWillChange.send()
        ThunderstormAIModelCatalog.shared.refresh(providerID, replacingCurrent: true)
    }

    func removeKey(for providerID: String) {
        ThunderstormAIKeychain.providerKeys.delete(providerID)
        keyPresence[providerID] = nil
        objectWillChange.send()
        ThunderstormAIModelCatalog.shared.cancelRefresh(providerID)
    }

    /// Whether the provider can take requests now.
    func isUsable(_ config: ThunderstormAIProviderConfig) -> Bool {
        guard config.isEnabled else { return false }
        switch config.kind {
        case .apple:
            return ThunderstormAIOnDevice.status == .available
        case .commandLine:
            guard let tool = ThunderstormAICommandLineTool.tool(forProviderID: config.id) else { return false }
            return ThunderstormAICommandLineTools.shared.path(for: tool) != nil
        default:
            return !config.requiresKey || hasKey(config.id)
        }
    }

    // MARK: Pages

    /// Settings, Thunderstorm, AI.
    static func openSettings(page: String = ThunderstormAISettingsPage.categoryID, title: String? = nil) {
        if ThunderstormWindowController.shared.isVisible {
            ThunderstormWindowController.shared.close()
        }
        AppDelegate.openVelaSettingsPage(pageID: page, title: title ?? String(localized: "AI"))
    }
}
