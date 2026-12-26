//
//  DropletAI.swift
//  DroppyKit
//
//  Host-bridged AI providers and models configured in Droppy Settings (1.34.0).
//
//  A droplet never needs to ask the user for separate API keys or shell out to
//  command-line AI tools on its own. Droppy already manages on-device Apple
//  Intelligence, cloud provider keys in the Keychain, custom OpenAI-compatible
//  servers, and installed CLI subscriptions under Settings, Thunderstorm, AI.
//  Through `host.ai`, any droplet with the `ai` capability can inspect the
//  available models and stream text responses while Droppy handles provider
//  selection, authentication, cancellation, and account usage tracking.
//

import Combine
import Foundation

// MARK: - Models & state

/// One AI model offered by the host (1.34.0).
///
/// Available from DroppyKit 1.34.0.
public struct DropletAIModel: Identifiable, Hashable, Codable, Sendable {
    /// Stable host identifier in `"providerID/modelID"` form (for example,
    /// `"apple/on-device"` or `"openai/gpt-5"`). Pass this as
    /// ``DropletAIRequest/modelID`` to target this model explicitly.
    public let id: String
    /// User-visible model name (for example, `"Apple Intelligence"` or `"GPT-5"`).
    public let name: String
    /// Identifier of the host provider owning this model.
    public let providerID: String
    /// User-visible provider name (for example, `"On this Mac"`, `"OpenAI"`,
    /// or `"Claude Code"`).
    public let providerName: String
    /// `true` when requests stay on this Mac or the local network (such as
    /// Apple Intelligence or a local OpenAI-compatible server).
    public let isLocal: Bool
    /// `true` when this model runs through a signed-in command-line AI
    /// subscription tool configured on this Mac.
    public let isSubscriptionTool: Bool
    /// Optional provider description or summary for the model.
    public let detail: String?
    /// Supported reasoning effort identifiers for this model (for example,
    /// `["automatic", "low", "medium", "high"]`), or empty when the model
    /// does not expose selectable reasoning efforts.
    public let reasoningEfforts: [String]
    /// Whether this model offers a faster service tier via
    /// ``DropletAIRequest/fastMode``.
    public let supportsFastMode: Bool

    /// The model name followed by a middle dot and its provider name.
    public var fullName: String {
        name + " · " + providerName
    }

    public init(
        id: String,
        name: String,
        providerID: String,
        providerName: String,
        isLocal: Bool = false,
        isSubscriptionTool: Bool = false,
        detail: String? = nil,
        reasoningEfforts: [String] = [],
        supportsFastMode: Bool = false
    ) {
        self.id = id
        self.name = name
        self.providerID = providerID
        self.providerName = providerName
        self.isLocal = isLocal
        self.isSubscriptionTool = isSubscriptionTool
        self.detail = detail
        self.reasoningEfforts = reasoningEfforts
        self.supportsFastMode = supportsFastMode
    }
}

/// Snapshot of the host AI service's availability, configured models, and
/// default selections (1.34.0).
///
/// Available from DroppyKit 1.34.0.
public struct DropletAIState: Equatable, Sendable {
    /// `true` when the running host implements host-bridged AI (DroppyKit
    /// 1.34.0 or newer).
    public let isSupportedByHost: Bool
    /// `true` when host AI is enabled in Droppy Settings and licensed for use.
    public let isEnabled: Bool
    /// `true` while the host is still discovering enabled command-line AI tools
    /// in the user's login shell.
    public let isDiscoveringTools: Bool
    /// Optional human-readable status explaining why AI is disabled, still
    /// discovering tools, or has no available model.
    public let statusMessage: String?
    /// Every model currently usable on this Mac, with on-device models first.
    public let models: [DropletAIModel]
    /// Identifier (`"providerID/modelID"`) of the user's default model, or
    /// `nil` if none is ready yet.
    public let defaultModelID: String?
    /// Identifier (`"providerID/modelID"`) of the user's quick-question model,
    /// or `nil` if none is ready yet.
    public let quickModelID: String?

    /// `true` when host AI is supported, enabled, and at least one model can
    /// take requests.
    public var isReady: Bool {
        isSupportedByHost && isEnabled && !models.isEmpty
    }

    public init(
        isSupportedByHost: Bool = false,
        isEnabled: Bool = false,
        isDiscoveringTools: Bool = false,
        statusMessage: String? = nil,
        models: [DropletAIModel] = [],
        defaultModelID: String? = nil,
        quickModelID: String? = nil
    ) {
        self.isSupportedByHost = isSupportedByHost
        self.isEnabled = isEnabled
        self.isDiscoveringTools = isDiscoveringTools
        self.statusMessage = statusMessage
        self.models = models
        self.defaultModelID = defaultModelID
        self.quickModelID = quickModelID
    }
}

// MARK: - Requests & errors

/// One turn of a conversation sent through ``DropletAIService`` (1.34.0).
///
/// Available from DroppyKit 1.34.0.
public struct DropletAIMessage: Hashable, Codable, Sendable {
    /// Who authored a ``DropletAIMessage`` (1.34.0).
    ///
    /// Non-frozen: switch with `@unknown default`.
    public enum Role: String, Hashable, Codable, Sendable, CaseIterable {
        /// A user prompt or instruction.
        case user
        /// A prior reply produced by the assistant.
        case assistant
    }

    /// The speaker role for this message.
    public let role: Role
    /// The plain text content of this turn.
    public let text: String

    public init(role: Role, text: String) {
        self.role = role
        self.text = text
    }

    /// Creates a user turn with `text`.
    public static func user(_ text: String) -> DropletAIMessage {
        DropletAIMessage(role: .user, text: text)
    }

    /// Creates an assistant turn with `text`.
    public static func assistant(_ text: String) -> DropletAIMessage {
        DropletAIMessage(role: .assistant, text: text)
    }
}

/// A text generation request sent through ``DropletAIService`` (1.34.0).
///
/// Available from DroppyKit 1.34.0.
public struct DropletAIRequest: Hashable, Codable, Sendable {
    /// Ordered conversation turns to send to the model.
    public let messages: [DropletAIMessage]
    /// Optional system instructions for the model. Passing `nil` falls back to
    /// the user's default system instructions in Droppy Settings; passing `""`
    /// sends no system prompt.
    public let systemPrompt: String?
    /// Which model to ask:
    /// - `nil` or `"default"` uses the user's default model.
    /// - `"quick"` uses the user's quick-question model (falling back to the
    ///   default model).
    /// - An explicit `"providerID/modelID"` targets a specific model from
    ///   ``DropletAIState/models``.
    public let modelID: String?
    /// Optional reasoning effort identifier (for example `"low"`, `"medium"`,
    /// `"high"`, or `"automatic"`). Passing `nil` leaves the choice automatic.
    public let reasoningEffort: String?
    /// When `true`, requests the model's faster service tier if supported.
    public let fastMode: Bool
    /// Optional sampling temperature (typically `0.0` to `2.0`). `nil` uses
    /// the provider's default.
    public let temperature: Double?
    /// Optional upper bound on generated output tokens. `nil` uses the
    /// provider's default.
    public let maxOutputTokens: Int?

    public init(
        messages: [DropletAIMessage],
        systemPrompt: String? = nil,
        modelID: String? = nil,
        reasoningEffort: String? = nil,
        fastMode: Bool = false,
        temperature: Double? = nil,
        maxOutputTokens: Int? = nil
    ) {
        self.messages = messages
        self.systemPrompt = systemPrompt
        self.modelID = modelID
        self.reasoningEffort = reasoningEffort
        self.fastMode = fastMode
        self.temperature = temperature
        self.maxOutputTokens = maxOutputTokens
    }

    /// Convenience initializer for a single user prompt.
    public init(
        prompt: String,
        systemPrompt: String? = nil,
        modelID: String? = nil,
        reasoningEffort: String? = nil,
        fastMode: Bool = false,
        temperature: Double? = nil,
        maxOutputTokens: Int? = nil
    ) {
        self.init(
            messages: [.user(prompt)],
            systemPrompt: systemPrompt,
            modelID: modelID,
            reasoningEffort: reasoningEffort,
            fastMode: fastMode,
            temperature: temperature,
            maxOutputTokens: maxOutputTokens
        )
    }
}

/// Errors thrown by ``DropletAIService/stream(_:)`` (1.34.0).
///
/// Non-frozen: switch with `@unknown default`.
///
/// Available from DroppyKit 1.34.0.
public enum DropletAIError: Error, LocalizedError, Equatable, Sendable {
    /// Host AI is unavailable on this host, the droplet lacks the `ai`
    /// capability, or required command-line tools are still being discovered.
    case unavailable(String)
    /// Host AI is switched off in Settings or requires an active license.
    case disabled(String)
    /// No configured model matched the request or can answer right now.
    case noModel(String)
    /// The underlying AI provider rejected or failed the request.
    case provider(String)
    /// The request was cancelled before completion.
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .unavailable(let message),
             .disabled(let message),
             .noModel(let message),
             .provider(let message):
            return message
        case .cancelled:
            return "The AI request was cancelled."
        }
    }
}

// MARK: - Service

/// Streams text responses from the AI providers and models configured in
/// Droppy Settings (1.34.0).
///
/// Requires the `ai` capability (``DropletPermission/ai``). Read it as
/// ``DropletHost/ai``.
///
/// Available from DroppyKit 1.34.0: declare `minAPI` 1.34.0.
@MainActor public protocol DropletAIService: AnyObject {
    /// Current availability, models, and default selections.
    var state: DropletAIState { get }

    /// Fires on the main actor whenever ``state`` changes (for example, AI is
    /// toggled in Settings, a provider key is saved, model catalogs update, or
    /// command-line tool discovery settles).
    var stateDidChange: AnyPublisher<DropletAIState, Never> { get }

    /// Asks the host to refresh stale provider model lists and trigger
    /// command-line tool discovery if needed.
    func refresh()

    /// Streams incremental text deltas for `request`.
    ///
    /// Cancel the consuming `Task` to abort the in-flight provider request.
    /// Throws ``DropletAIError`` when unavailable, disabled, missing a model,
    /// cancelled, or when the provider fails.
    func stream(_ request: DropletAIRequest) -> AsyncThrowingStream<String, Error>

    /// Opens Droppy Settings directly on the AI configuration page.
    ///
    /// Returns `false` if this droplet lacks the `ai` capability or the host
    /// does not support host AI.
    @discardableResult
    func openSettings() -> Bool
}

public extension DropletAIService {
    /// Collects the full streamed reply for `request`, trimmed of surrounding
    /// whitespace and newlines.
    func complete(_ request: DropletAIRequest) async throws -> String {
        var result = ""
        for try await delta in stream(request) {
            result += delta
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Adopted by a host's workspace service when the host carries host-bridged AI
/// (1.34.0). Droplets never adopt it; read ``DropletHost/ai`` instead.
///
/// Available from DroppyKit 1.34.0.
@MainActor public protocol DropletAIHosting: AnyObject {
    /// The AI service for the droplet this workspace service belongs to.
    var dropletAI: any DropletAIService { get }
}

public extension DropletHost {
    /// Host-bridged AI providers and models configured in Droppy Settings.
    /// Requires the `ai` capability (``DropletPermission/ai``).
    ///
    /// On a host older than 1.34.0, ``DropletAIState/isSupportedByHost`` is
    /// `false` and every request fails with ``DropletAIError/unavailable(_:)``.
    ///
    /// Available from DroppyKit 1.34.0: declare `minAPI` 1.34.0.
    var ai: any DropletAIService {
        (workspace as? any DropletAIHosting)?.dropletAI
            ?? DropletUnavailableAIService.shared
    }
}

/// What ``DropletHost/ai`` returns on a host without host-bridged AI.
@MainActor
final class DropletUnavailableAIService: DropletAIService {
    static let shared = DropletUnavailableAIService()

    var state: DropletAIState {
        DropletAIState(
            isSupportedByHost: false,
            isEnabled: false,
            isDiscoveringTools: false,
            statusMessage: "Host AI requires DroppyKit 1.34.0 or newer."
        )
    }

    var stateDidChange: AnyPublisher<DropletAIState, Never> {
        Empty(completeImmediately: false).eraseToAnyPublisher()
    }

    func refresh() {}

    func stream(_ request: DropletAIRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(
                throwing: DropletAIError.unavailable("Host AI requires a newer version of Droppy.")
            )
        }
    }

    @discardableResult
    func openSettings() -> Bool { false }
}
