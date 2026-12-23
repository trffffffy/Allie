import DroppyKit
//
//  ThunderstormAITypes.swift
//  Droppy
//
//  The values Thunderstorm's AI layer passes around: which model, what is
//  said to it, how, and what comes back while it answers. Every type here is
//  a plain Sendable value, so a request is built on the main actor and
//  streamed off it.
//
//  The public entry point is `ThunderstormAI` (ThunderstormAI.swift).
//

import Foundation

// MARK: - Models

/// A model by provider and the provider's own id: "openai/gpt-5",
/// "openrouter/anthropic/claude-sonnet-4.5", "apple/on-device". The provider
/// id never holds a slash; the model id may.
struct ThunderstormAIModelRef: Hashable, Codable, Sendable {
    let providerID: String
    let modelID: String

    init(providerID: String, modelID: String) {
        self.providerID = providerID
        self.modelID = modelID
    }

    /// "provider/model", the form settings and history store.
    var key: String { providerID + "/" + modelID }

    init?(key: String) {
        guard let slash = key.firstIndex(of: "/") else { return nil }
        let provider = String(key[..<slash])
        let model = String(key[key.index(after: slash)...])
        guard !provider.isEmpty, !model.isEmpty else { return nil }
        self.init(providerID: provider, modelID: model)
    }

    /// The Mac's own model, the default for everything.
    static let onDevice = ThunderstormAIModelRef(providerID: ThunderstormAIProviderID.apple, modelID: "on-device")
}

/// What a model can take and do. The chat refuses an attachment the model
/// cannot read before anything is sent.
struct ThunderstormAICapabilities: OptionSet, Hashable, Codable, Sendable {
    let rawValue: Int

    init(rawValue: Int) { self.rawValue = rawValue }

    /// Pictures, sent as pictures.
    static let images = ThunderstormAICapabilities(rawValue: 1 << 0)
    /// PDFs, sent as documents. Without it a PDF goes as its text.
    static let pdfs = ThunderstormAICapabilities(rawValue: 1 << 1)
    /// Calls tools (MCP servers).
    static let tools = ThunderstormAICapabilities(rawValue: 1 << 2)
    /// Searches the web itself when asked to.
    static let webSearch = ThunderstormAICapabilities(rawValue: 1 << 3)
    /// Takes a reasoning effort.
    static let reasoningEffort = ThunderstormAICapabilities(rawValue: 1 << 4)

    static let textOnly: ThunderstormAICapabilities = []
}

/// One model the picker can offer.
struct ThunderstormAIModel: Identifiable, Hashable, Sendable {
    let ref: ThunderstormAIModelRef
    /// As the provider names it ("GPT-5", "Claude Sonnet 4.5").
    let name: String
    /// The provider's name ("OpenAI", "On this Mac").
    let providerName: String
    let capabilities: ThunderstormAICapabilities
    /// Runs on this Mac: nothing leaves it.
    let isLocal: Bool
    /// The provider's description, when its catalog supplies one.
    var detail: String? = nil
    /// A CLI's model-specific scale. Nil retains the API providers' scale.
    var supportedReasoningEfforts: [ThunderstormAIReasoningEffort]? = nil
    var defaultReasoningEffort: ThunderstormAIReasoningEffort? = nil
    var supportsFastMode = false
    /// The exact faster service tier returned by a CLI's model catalog.
    var fastServiceTier: String? = nil

    var id: String { ref.key }

    /// "Claude Sonnet 4.5 · Anthropic".
    var fullName: String { name + " · " + providerName }

    /// The efforts the picker offers for it.
    var reasoningEfforts: [ThunderstormAIReasoningEffort] {
        supportedReasoningEfforts ?? (capabilities.contains(.reasoningEffort) ? ThunderstormAIReasoningEffort.standard : [])
    }
}

/// How hard a reasoning model thinks. `automatic` leaves it to the model
/// (and, for a model that only thinks when asked, means it does not).
enum ThunderstormAIReasoningEffort: String, CaseIterable, Codable, Sendable {
    case automatic
    case none
    case minimal
    case low
    case medium
    case high
    case xhigh
    case max

    /// The shared scale used by HTTP providers and quick actions.
    static let standard: [Self] = [.automatic, .low, .medium, .high]

    var title: String {
        switch self {
        case .automatic: return String(localized: "Automatic")
        case .none: return String(localized: "None")
        case .minimal: return String(localized: "Minimal")
        case .low: return String(localized: "Low")
        case .medium: return String(localized: "Medium")
        case .high: return String(localized: "High")
        case .xhigh: return String(localized: "Extra High")
        case .max: return String(localized: "Max")
        }
    }
}

// MARK: - Messages

enum ThunderstormAIRole: String, Codable, Sendable {
    case user
    case assistant
    /// A tool's answer to an assistant's call.
    case tool
}

/// A file going to a model. Read off the main actor by the provider when the
/// request is built, never before.
struct ThunderstormAIAttachmentPayload: Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case image
        case pdf
        case text
    }

    let kind: Kind
    /// The file to read: a downscaled image, the PDF, or the text.
    let fileURL: URL
    /// "image/jpeg", "application/pdf", "text/plain".
    let mimeType: String
    /// What the user called it, for the model and the pill.
    let name: String

    func data() -> Data? {
        try? Data(contentsOf: fileURL, options: .mappedIfSafe)
    }

    /// A text attachment's text, or a PDF's when the model cannot read PDFs.
    func text() -> String? {
        switch kind {
        case .text:
            guard let data = data() else { return nil }
            return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        case .pdf:
            return ThunderstormAIAttachmentText.pdfText(at: fileURL)
        case .image:
            return nil
        }
    }

    /// The way a text-only request carries it: its name and its text.
    func inlinedText() -> String? {
        guard let text = text(), !text.isEmpty else { return nil }
        return "<file name=\"\(name)\">\n\(text)\n</file>"
    }
}

/// A model's request to run a tool.
struct ThunderstormAIToolCall: Hashable, Codable, Sendable {
    /// The provider's id for the call, echoed back with its result.
    let id: String
    let name: String
    /// The arguments as a JSON object, as text.
    let arguments: String
    /// What some providers need back with the call (a thought signature).
    var signature: String?
}

/// One turn of a conversation, as a provider receives it.
struct ThunderstormAIMessage: Sendable {
    var role: ThunderstormAIRole
    var text: String
    var attachments: [ThunderstormAIAttachmentPayload] = []
    /// The calls an assistant turn made.
    var toolCalls: [ThunderstormAIToolCall] = []
    /// For a `.tool` turn: which call it answers, and that tool's name.
    var toolCallID: String?
    var toolName: String?
    /// For a `.tool` turn: the tool failed.
    var toolFailed = false
    /// An assistant turn's reasoning and its signature, which a provider
    /// that signs its reasoning needs back while a tool loop runs.
    var reasoning: String?
    var reasoningSignature: String?
    /// An assistant turn exactly as its provider streamed it (Anthropic's
    /// content blocks: every thinking block with its own signature, server
    /// tool blocks, text and tool calls, in order). A provider that keeps
    /// one replays it verbatim within the reply's tool loop, since a signed
    /// thinking block is only valid next to what it was produced with.
    var providerContent: ThunderstormJSON?

    static func user(_ text: String, attachments: [ThunderstormAIAttachmentPayload] = []) -> ThunderstormAIMessage {
        ThunderstormAIMessage(role: .user, text: text, attachments: attachments)
    }

    static func assistant(_ text: String) -> ThunderstormAIMessage {
        ThunderstormAIMessage(role: .assistant, text: text)
    }
}

// MARK: - Tools

/// A tool a model may call: an MCP server's tool, by its name in the request.
struct ThunderstormAIToolDefinition: Sendable {
    /// Unique within the request, letters, digits, "_" and "-" only.
    let name: String
    let description: String
    /// Its arguments' JSON Schema (an object schema).
    let inputSchema: ThunderstormJSON
}

// MARK: - Options

/// How to ask. Everything is optional; a provider ignores what its model
/// cannot do.
struct ThunderstormAIOptions: Sendable {
    /// The instructions above the conversation. Nil uses the user's own
    /// from Settings (`ThunderstormAI.defaultSystemPrompt`); "" sends none.
    var systemPrompt: String?
    var reasoningEffort: ThunderstormAIReasoningEffort = .automatic
    var fastMode = false
    /// 0 to 2; nil leaves the provider's default.
    var temperature: Double?
    var maxOutputTokens: Int?
    /// Let a model that can search the web do so.
    var webSearch = false
    var tools: [ThunderstormAIToolDefinition] = []
    /// Where the request comes from, so a refusal says how to choose
    /// another model there (⌘P only exists in the launcher).
    var modelSwitchHint: ThunderstormAIModelSwitchHint = .settings

    init(
        systemPrompt: String? = nil,
        reasoningEffort: ThunderstormAIReasoningEffort = .automatic,
        fastMode: Bool = false,
        temperature: Double? = nil,
        maxOutputTokens: Int? = nil,
        webSearch: Bool = false,
        tools: [ThunderstormAIToolDefinition] = [],
        modelSwitchHint: ThunderstormAIModelSwitchHint = .settings
    ) {
        self.systemPrompt = systemPrompt
        self.reasoningEffort = reasoningEffort
        self.fastMode = fastMode
        self.temperature = temperature
        self.maxOutputTokens = maxOutputTokens
        self.webSearch = webSearch
        self.tools = tools
        self.modelSwitchHint = modelSwitchHint
    }

    /// The temperature for a "creativity" level as extensions name them
    /// ("none", "low", "medium", "high", "maximum", or a number 0 to 2).
    static func temperature(forCreativity creativity: String) -> Double? {
        switch creativity.lowercased() {
        case "none": return 0
        case "low": return 0.4
        case "medium": return 0.7
        case "high": return 1.0
        case "maximum": return 1.5
        default:
            guard let value = Double(creativity) else { return nil }
            return min(max(value, 0), 2)
        }
    }
}

/// How the place a request comes from chooses another model, for the end of
/// a refusal that tells the user to.
enum ThunderstormAIModelSwitchHint: Sendable {
    /// The launcher's chat: ⌘P.
    case launcher
    /// The chat window: the model button in its composer.
    case chatWindow
    /// Quick actions and extensions: their model is set in Settings.
    case settings
}

// MARK: - What comes back

/// A source a model cited (a web search's page).
struct ThunderstormAISource: Hashable, Codable, Sendable {
    let title: String
    let url: String
}

/// Something that arrived while a model answers, in order.
enum ThunderstormAIStreamEvent: Sendable {
    /// More of the answer.
    case text(String)
    /// More of its visible reasoning.
    case reasoning(String)
    /// The signature over its reasoning (kept for a tool loop).
    case reasoningSignature(String)
    /// It wants a tool run; the answer continues once the result is back.
    case toolCall(ThunderstormAIToolCall)
    /// It searched the web, for what when known.
    case webSearch(query: String?)
    case source(ThunderstormAISource)
    /// The whole turn as the provider wrote it, just before `.finished`,
    /// for a provider that needs it back verbatim within a tool loop
    /// (`ThunderstormAIMessage.providerContent`).
    case assistantContent(ThunderstormJSON)
    /// The end, and why it stopped.
    case finished(ThunderstormAIFinish)
}

struct ThunderstormAIFinish: Sendable {
    enum Reason: Sendable {
        case completed
        /// It stopped to have tools run.
        case toolCalls
        /// It ran out of room for its answer.
        case maxTokens
        /// The provider refused for safety.
        case refused
        /// The provider paused its own tool loop (a long web search) and
        /// goes on when the turn is sent back as it is.
        case paused
    }

    var reason: Reason = .completed
    var inputTokens: Int?
    var outputTokens: Int?
}

/// Why a request failed, in words a pill or a reply can show.
struct ThunderstormAIError: LocalizedError, Sendable {
    enum Kind: Sendable {
        case disabled
        case noModel
        case missingKey
        case unsupportedAttachment
        case http(Int)
        case network
        case provider
        case unavailable
        /// The request does not fit the model's context.
        case tooLong
    }

    let kind: Kind
    let message: String

    var errorDescription: String? { message }

    static var disabled: ThunderstormAIError {
        ThunderstormAIError(kind: .disabled, message: String(localized: "AI is off. Turn it on in Settings, Vela, AI."))
    }

    static func missingKey(_ providerName: String) -> ThunderstormAIError {
        ThunderstormAIError(kind: .missingKey, message: String(localized: "Add your \(providerName) API key in Settings, Vela, AI."))
    }

    /// What was asked does not fit `modelName`'s context, said with how the
    /// surface it came from chooses another model. `hasAttachments`: the new
    /// message has files to take off; without any, the message itself is
    /// what has to be shorter.
    static func tooLong(for modelName: String, hint: ThunderstormAIModelSwitchHint, hasAttachments: Bool) -> ThunderstormAIError {
        let message: String
        switch (hint, hasAttachments) {
        case (.launcher, true):
            message = String(localized: "This is too long for \(modelName). Remove an attachment, or choose another model with ⌘P.")
        case (.launcher, false):
            message = String(localized: "This is too long for \(modelName). Shorten it, or choose another model with ⌘P.")
        case (.chatWindow, true):
            message = String(localized: "This is too long for \(modelName). Remove an attachment, or choose another model from the model button.")
        case (.chatWindow, false):
            message = String(localized: "This is too long for \(modelName). Shorten it, or choose another model from the model button.")
        case (.settings, _):
            message = String(localized: "This is too long for \(modelName). Choose another model in Settings.")
        }
        return ThunderstormAIError(kind: .tooLong, message: message)
    }
}
