import Combine
import AllieKit
import Foundation

/// Exposes Vela's configured AI to droplets through AllieKit's host AI API.
/// The droplet's manifest grant is checked per workspace instance, while
/// provider keys and model execution stay owned by Vela.
@MainActor
final class AllieVelaAIService: DropletAIService {
    private let isAuthorized: Bool
    private let stateChanges: CurrentValueSubject<DropletAIState, Never>
    private var observers = Set<AnyCancellable>()

    init(isAuthorized: Bool) {
        self.isAuthorized = isAuthorized
        self.stateChanges = CurrentValueSubject(
            DropletAIState(isSupportedByHost: true, isEnabled: false)
        )

        let settings = VelaAISettings.shared
        let catalog = VelaAIModelCatalog.shared
        let tools = VelaAICommandLineTools.shared
        let changes: [AnyPublisher<Void, Never>] = [
            settings.objectWillChange.eraseToAnyPublisher(),
            catalog.objectWillChange.eraseToAnyPublisher(),
            tools.objectWillChange.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(changes)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.stateChanges.send(self.makeState())
                }
            }
            .store(in: &observers)
        stateChanges.send(makeState())
    }

    var state: DropletAIState { makeState() }

    var stateDidChange: AnyPublisher<DropletAIState, Never> {
        stateChanges.eraseToAnyPublisher()
    }

    func refresh() {
        guard isAuthorized else { return }
        VelaAIModelCatalog.shared.refreshStaleProviders()
    }

    func stream(_ request: DropletAIRequest) -> AsyncThrowingStream<String, Error> {
        guard isAuthorized else {
            return Self.failed(.unavailable("This extension needs the ai capability to use Vela AI."))
        }

        let model: VelaAIModel?
        switch request.modelID ?? "default" {
        case "default": model = VelaAI.defaultModel
        case "quick": model = VelaAI.quickModel
        case let key: model = VelaAI.model(forKey: key)
        }
        guard let model else {
            return Self.failed(.noModel("No enabled Vela AI model matches this request."))
        }

        let messages = request.messages.map { message in
            switch message.role {
            case .user: VelaAIMessage.user(message.text)
            case .assistant: VelaAIMessage.assistant(message.text)
            @unknown default: VelaAIMessage.user(message.text)
            }
        }
        let options = VelaAIOptions(
            systemPrompt: request.systemPrompt,
            reasoningEffort: request.reasoningEffort.flatMap(VelaAIReasoningEffort.init(rawValue:)) ?? .automatic,
            fastMode: request.fastMode,
            temperature: request.temperature,
            maxOutputTokens: request.maxOutputTokens
        )
        let upstream = VelaAI.text(messages: messages, model: model, options: options)

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await delta in upstream {
                        continuation.yield(delta)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: DropletAIError.cancelled)
                } catch {
                    continuation.finish(throwing: Self.map(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    @discardableResult
    func openSettings() -> Bool {
        guard isAuthorized else { return false }
        return AppDelegate.openVelaSettingsPage(pageID: VelaAISettingsPage.categoryID, title: "AI")
    }

    private func makeState() -> DropletAIState {
        let settings = VelaAISettings.shared
        let tools = VelaAICommandLineTools.shared
        let models: [DropletAIModel] = isAuthorized ? VelaAI.models.map { model -> DropletAIModel in
            let isSubscriptionTool = settings.provider(model.ref.providerID)?.kind == .commandLine
            return DropletAIModel(
                id: model.ref.key,
                name: model.name,
                providerID: model.ref.providerID,
                providerName: model.providerName,
                isLocal: model.isLocal,
                isSubscriptionTool: isSubscriptionTool,
                detail: model.detail,
                reasoningEfforts: model.reasoningEfforts.map(\.rawValue),
                supportsFastMode: model.supportsFastMode
            )
        } : []

        let statusMessage: String?
        if !isAuthorized {
            statusMessage = "This extension has not been granted Vela AI access."
        } else if !settings.isEnabled {
            statusMessage = "Turn on AI in Settings, Vela, AI."
        } else if models.isEmpty, tools.isSearching {
            statusMessage = "Vela is finding signed-in AI tools."
        } else if models.isEmpty {
            statusMessage = "Enable an AI provider in Settings, Vela, AI."
        } else {
            statusMessage = nil
        }

        return DropletAIState(
            isSupportedByHost: true,
            isEnabled: isAuthorized && settings.isEnabled,
            isDiscoveringTools: isAuthorized && tools.isSearching,
            statusMessage: statusMessage,
            models: models,
            defaultModelID: isAuthorized ? VelaAI.defaultModel?.ref.key : nil,
            quickModelID: isAuthorized ? VelaAI.quickModel?.ref.key : nil
        )
    }

    private static func map(_ error: Error) -> Error {
        guard let error = error as? VelaAIError else {
            return DropletAIError.provider(error.localizedDescription)
        }
        switch error.kind {
        case .disabled:
            return DropletAIError.disabled(error.message)
        case .noModel, .missingKey:
            return DropletAIError.noModel(error.message)
        case .unavailable:
            return DropletAIError.unavailable(error.message)
        default:
            return DropletAIError.provider(error.message)
        }
    }

    private static func failed(_ error: DropletAIError) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: error)
        }
    }
}
