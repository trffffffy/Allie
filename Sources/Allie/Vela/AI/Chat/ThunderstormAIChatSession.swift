import DroppyKit
//
//  ThunderstormAIChatSession.swift
//  Droppy
//
//  One chat while it is open somewhere: what is being typed and attached,
//  and the reply being written. A reply belongs to the session, not to the
//  screen or window showing it, so it keeps streaming when the launcher
//  closes, is saved when it ends, and says so in the notch when nobody was
//  watching. Return while it streams stops it when nothing is typed; with a
//  follow-up typed, Return keeps it and sends it when the reply finishes.
//
//  A reply that calls tools (MCP servers) runs them between rounds: each
//  call asks first unless the user allowed it for the chat or for good,
//  shows inline with a spinner while it runs, and stays in the chat. The
//  number of rounds one reply may take is the user's limit.
//

import AppKit
import Combine
import Foundation

/// A tool call waiting for the user's word.
struct ThunderstormAIToolApproval: Identifiable {
    let id: String
    let serverName: String
    let toolName: String
    let arguments: String
    fileprivate let answer: @MainActor (ThunderstormAIToolDecision) -> Void
}

enum ThunderstormAIToolDecision: Sendable {
    case allowOnce
    case allowInChat
    case alwaysAllow
    case deny
}

/// What is being typed in one chat, kept apart from the chat itself: a
/// keystroke redraws the field and the send button that reads it, never the
/// transcript, the composer around them or anything observing the session.
@MainActor
final class ThunderstormAIChatDraft: ObservableObject {
    @Published var text = ""
    /// A follow-up typed while a reply was being written, sent as soon as
    /// that reply ends. Empty for one that is only its attachments.
    @Published fileprivate(set) var queued: String?

    /// Nothing but white space is typed.
    var isBlank: Bool { text.allSatisfy(\.isWhitespace) }
}

@MainActor
final class ThunderstormAIChatSession: ObservableObject, Identifiable {
    @Published private(set) var conversation: ThunderstormAIConversation
    /// The reply being written, redrawn at most twenty times a second.
    @Published private(set) var live: ThunderstormAIChatMessage?
    @Published private(set) var isResponding = false
    @Published private(set) var pendingApproval: ThunderstormAIToolApproval?
    /// Attached, not yet sent.
    @Published private(set) var draftAttachments: [ThunderstormAIAttachment] = []
    /// While an attachment is being read in.
    @Published private(set) var isAttaching = false
    /// Deleting a chat is terminal, even while a provider or file import
    /// still has an asynchronous completion on its way.
    @Published private(set) var isDiscarded = false

    /// What is being typed. Its own object, so typing never redraws what
    /// observes the session (`ThunderstormAIChatDraft`).
    let draft = ThunderstormAIChatDraft()

    /// The draft's text, for whoever moves a chat between the launcher and
    /// the window or decides which chat to continue.
    var draftText: String {
        get { draft.text }
        set { draft.text = newValue }
    }

    var id: UUID { conversation.id }

    private var responseTask: Task<Void, Never>?
    private var publishScheduled = false
    private var pendingLive: ThunderstormAIChatMessage?
    private var attachmentImports = 0
    /// The model resolved for the chat's choice, until the choice or what
    /// can answer changes (`ThunderstormAIModelCatalog.generation`).
    private var resolvedModel: (key: String?, generation: UInt64, model: ThunderstormAIModel?)?
    /// Where a queued follow-up says why it could not go, when it cannot.
    private var queuedRefusal: (@MainActor (String) -> Void)?
    private var queuedHint: ThunderstormAIModelSwitchHint = .launcher

    init(conversation: ThunderstormAIConversation) {
        self.conversation = conversation
    }

    // MARK: Model

    /// The model this chat answers with: its own choice when that can still
    /// answer, else the default. Resolved once per change of either, since
    /// every redraw of a chat asks.
    var model: ThunderstormAIModel? {
        let generation = ThunderstormAIModelCatalog.shared.generation
        if let resolvedModel, resolvedModel.key == conversation.modelKey, resolvedModel.generation == generation {
            return resolvedModel.model
        }
        let model = conversation.modelKey.flatMap(ThunderstormAI.model(forKey:)) ?? ThunderstormAI.defaultModel
        resolvedModel = (conversation.modelKey, generation, model)
        return model
    }

    /// The displayed stop follows the model's default while Automatic is
    /// kept unset in the request, just as in Droppy Code.
    var reasoningEffort: ThunderstormAIReasoningEffort {
        guard let model else { return .automatic }
        let requested = requestReasoningEffort
        if model.reasoningEfforts.contains(requested) { return requested }
        return model.defaultReasoningEffort
            ?? (model.reasoningEfforts.contains(.medium) ? .medium : model.reasoningEfforts.first)
            ?? .automatic
    }

    private var requestReasoningEffort: ThunderstormAIReasoningEffort {
        let requested = conversation.reasoningEffort ?? ThunderstormAI.defaultReasoningEffort
        guard model?.reasoningEfforts.contains(requested) == true else { return .automatic }
        return requested
    }

    var fastMode: Bool {
        model?.supportsFastMode == true && conversation.fastMode == true
    }

    func choose(_ model: ThunderstormAIModel, effort: ThunderstormAIReasoningEffort?) {
        let changed = conversation.modelKey != model.ref.key
        if changed {
            let preference = ThunderstormAIModelPreferences.preference(for: model.ref)
            conversation.reasoningEffort = preference.effort.flatMap {
                model.reasoningEfforts.contains($0) ? $0 : nil
            }
            conversation.fastMode = model.supportsFastMode && preference.fastMode
        }
        conversation.modelKey = model.ref.key
        ThunderstormAISettings.shared.defaultModelKey = model.ref.key
        if let effort, model.reasoningEfforts.contains(effort) {
            conversation.reasoningEffort = effort
        }
        rememberModelPreference()
        persist(touch: false)
    }

    func setReasoningEffort(_ effort: ThunderstormAIReasoningEffort) {
        guard let model, model.reasoningEfforts.contains(effort) else { return }
        conversation.reasoningEffort = effort
        rememberModelPreference()
        persist(touch: false)
    }

    func setFastMode(_ enabled: Bool) {
        guard model?.supportsFastMode == true else { return }
        conversation.fastMode = enabled
        rememberModelPreference()
        persist(touch: false)
    }

    func resetModelPreference() {
        conversation.reasoningEffort = model?.defaultReasoningEffort ?? .automatic
        conversation.fastMode = false
        rememberModelPreference()
        persist(touch: false)
    }

    private func rememberModelPreference() {
        guard let model else { return }
        ThunderstormAIModelPreferences.remember(
            model.ref,
            effort: conversation.reasoningEffort,
            fastMode: fastMode
        )
    }

    func setWebSearch(_ on: Bool) {
        conversation.usesWebSearch = on
        persist(touch: false)
    }

    /// Settings allow web search, and this chat's model can do it.
    var canSearchWeb: Bool {
        ThunderstormAISettings.shared.allowsWebSearch && (model?.capabilities.contains(.webSearch) ?? false)
    }

    // MARK: Attachments

    func attach(_ attachment: ThunderstormAIAttachment) {
        guard !isDiscarded else {
            ThunderstormAIAttachmentStore.delete([attachment])
            return
        }
        draftAttachments.append(attachment)
    }

    func removeAttachment(_ id: UUID) {
        guard let index = draftAttachments.firstIndex(where: { $0.id == id }) else { return }
        let removed = draftAttachments.remove(at: index)
        ThunderstormAIAttachmentStore.delete([removed])
    }

    /// Delete in an empty composer.
    @discardableResult
    func removeLastAttachment() -> Bool {
        guard let last = draftAttachments.last else { return false }
        removeAttachment(last.id)
        return true
    }

    /// Reads files in, refusing what cannot be attached with a reason.
    func attach(files urls: [URL], onRefusal: @escaping @MainActor (String) -> Void) {
        guard !isDiscarded, !urls.isEmpty else { return }
        beginAttachmentImport()
        Task { @MainActor in
            defer { self.endAttachmentImport() }
            for url in urls.prefix(10) {
                guard !self.isDiscarded else { return }
                switch await ThunderstormAIAttachmentStore.importFile(url) {
                case .success(let attachment): self.attach(attachment)
                case .failure(let error):
                    if !self.isDiscarded { onRefusal(error.message) }
                }
            }
        }
    }

    func attach(imageData data: Data, name: String, onRefusal: @escaping @MainActor (String) -> Void) {
        guard !isDiscarded else { return }
        beginAttachmentImport()
        Task { @MainActor in
            defer { self.endAttachmentImport() }
            switch await ThunderstormAIAttachmentStore.importImage(data, name: name) {
            case .success(let attachment): self.attach(attachment)
            case .failure(let error):
                if !self.isDiscarded { onRefusal(error.message) }
            }
        }
    }

    private func beginAttachmentImport() {
        attachmentImports += 1
        if !isAttaching { isAttaching = true }
    }

    private func endAttachmentImport() {
        attachmentImports -= 1
        if attachmentImports == 0 { isAttaching = false }
    }

    func attach(text: String, name: String, onRefusal: @escaping @MainActor (String) -> Void) {
        guard !isDiscarded else { return }
        switch ThunderstormAIAttachmentStore.store(text: text, name: name) {
        case .success(let attachment): attach(attachment)
        case .failure(let error): onRefusal(error.message)
        }
    }

    func attach(_ source: ThunderstormAIAttachmentStore.ClipboardEntrySource, onRefusal: @escaping @MainActor (String) -> Void) {
        switch source {
        case .text(let text, let name): attach(text: text, name: name, onRefusal: onRefusal)
        case .image(let data, let name): attach(imageData: data, name: name, onRefusal: onRefusal)
        case .file(let url): attach(files: [url], onRefusal: onRefusal)
        }
    }

    // MARK: Sending

    /// Return in a composer. With something typed or attached it sends, or,
    /// while a reply is being written, keeps it and sends it when that reply
    /// finishes; with nothing typed or attached it stops the reply. Nil when
    /// that went, else why not (`onRefusal` hears about a kept follow-up
    /// that could not go once the reply finished).
    func submitDraft(hint: ThunderstormAIModelSwitchHint, onRefusal: @escaping @MainActor (String) -> Void) -> String? {
        let hasContent = !draft.isBlank || !draftAttachments.isEmpty
        if isResponding {
            if hasContent {
                queue(draft.text, hint: hint, onRefusal: onRefusal)
            } else {
                stop()
            }
            return nil
        }
        guard hasContent else { return nil }
        if let refusal = send(draft.text, hint: hint) { return refusal }
        draft.text = ""
        return nil
    }

    /// Sends `text` with the attachments. Nil when it went, else why not.
    func send(_ text: String, hint: ThunderstormAIModelSwitchHint = .launcher) -> String? {
        guard !isDiscarded else { return String(localized: "This chat was deleted. Start a new chat.") }
        guard !isAttaching else { return String(localized: "Wait for the attachments to finish loading.") }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !draftAttachments.isEmpty else { return nil }
        guard !isResponding else { return String(localized: "Wait for the reply, or stop it with Return.") }
        guard ThunderstormAI.isEnabled else { return ThunderstormAIError.disabled.message }
        guard let model else {
            return String(localized: "No model can answer. Add a provider in Settings, Vela, AI.")
        }
        if let reason = ThunderstormAI.unsupportedAttachmentReason(draftAttachments.map(\.payload), for: model, hint: hint) {
            return reason
        }
        let message = ThunderstormAIChatMessage(role: .user, text: trimmed, attachments: draftAttachments)
        draftAttachments = []
        conversation.messages.append(message)
        if conversation.title.isEmpty {
            conversation.title = ThunderstormAIConversation.title(from: trimmed.isEmpty ? (message.attachments.first?.name ?? "") : trimmed)
        }
        persist(touch: true)
        respond(with: model, hint: hint)
        return nil
    }

    /// Keeps a follow-up for when the reply finishes. A second one joins
    /// the first, and the field is free for a third.
    private func queue(_ text: String, hint: ThunderstormAIModelSwitchHint, onRefusal: @escaping @MainActor (String) -> Void) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.queued = [draft.queued ?? "", trimmed].filter { !$0.isEmpty }.joined(separator: "\n\n")
        draft.text = ""
        queuedHint = hint
        queuedRefusal = onRefusal
    }

    /// The kept follow-up goes back into the field, ahead of what is there.
    func unqueue() {
        guard let queued = draft.queued else { return }
        draft.queued = nil
        queuedRefusal = nil
        draft.text = [queued, draft.text].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The reply ended: a kept follow-up goes now.
    private func sendQueued() {
        guard let queued = draft.queued else { return }
        draft.queued = nil
        let refusal = queuedRefusal
        queuedRefusal = nil
        guard !isDiscarded else { return }
        if let reason = send(queued, hint: queuedHint) {
            // Nothing is lost: it waits in the field to be sent again.
            draft.text = [queued, draft.text].filter { !$0.isEmpty }.joined(separator: "\n\n")
            refusal?(reason)
        }
    }

    /// Writes the last reply again.
    func regenerate(hint: ThunderstormAIModelSwitchHint = .launcher) {
        guard !isDiscarded, !isResponding, let model else { return }
        if conversation.messages.last?.role == .assistant {
            conversation.messages.removeLast()
        }
        guard conversation.messages.last?.role == .user else { return }
        persist(touch: true)
        respond(with: model, hint: hint)
    }

    func stop() {
        pendingApproval?.answer(.deny)
        responseTask?.cancel()
    }

    fileprivate func discard() {
        guard !isDiscarded else { return }
        isDiscarded = true
        draft.queued = nil
        queuedRefusal = nil
        stop()
        ThunderstormAIAttachmentStore.delete(draftAttachments)
        draftAttachments = []
        draft.text = ""
    }

    func answerApproval(_ decision: ThunderstormAIToolDecision) {
        pendingApproval?.answer(decision)
    }

    // MARK: The reply

    private func respond(with model: ThunderstormAIModel, hint: ThunderstormAIModelSwitchHint) {
        isResponding = true
        let effort = requestReasoningEffort
        let fastMode = self.fastMode
        let webSearch = conversation.usesWebSearch
        let start = ThunderstormAIChatMessage(role: .assistant, text: "", modelKey: model.ref.key, modelName: model.name)
        live = start
        let history = conversation.messages
        responseTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var reply = start
            do {
                try await self.run(model: model, history: history, effort: effort, fastMode: fastMode, webSearch: webSearch, hint: hint, reply: &reply)
            } catch is CancellationError {
                if reply.text.isEmpty, reply.toolCalls.isEmpty { reply.error = String(localized: "Stopped") }
            } catch let error as ThunderstormAIError {
                reply.error = error.message
            } catch {
                reply.error = error.localizedDescription
            }
            self.finish(reply)
        }
    }

    private func run(
        model: ThunderstormAIModel,
        history: [ThunderstormAIChatMessage],
        effort: ThunderstormAIReasoningEffort,
        fastMode: Bool,
        webSearch: Bool,
        hint: ThunderstormAIModelSwitchHint,
        reply: inout ThunderstormAIChatMessage
    ) async throws {
        var messages = history.map(Self.apiMessage)
        let mcp = ThunderstormMCPManager.shared
        // The tools of the servers that are ready now, the same for every
        // round of this reply. One still starting joins the next reply.
        let tools: [ThunderstormMCPTool] = model.capabilities.contains(.tools) ? mcp.tools() : []
        var options = ThunderstormAIOptions(reasoningEffort: effort, webSearch: webSearch, modelSwitchHint: hint)
        options.fastMode = fastMode
        options.tools = tools.map { ThunderstormAIToolDefinition(name: $0.exposedName, description: $0.description, inputSchema: $0.inputSchema) }
        let limit = ThunderstormAISettings.shared.toolRoundLimit
        var rounds = 0
        var pauses = 0

        while true {
            try Task.checkCancellation()
            var turnText = ""
            var turnReasoning = ""
            var signature: String?
            var turnContent: ThunderstormJSON?
            var calls: [ThunderstormAIToolCall] = []
            var stopReason: ThunderstormAIFinish.Reason = .completed
            let before = reply.text
            for try await event in ThunderstormAI.stream(messages: messages, model: model, options: options) {
                switch event {
                case .text(let delta):
                    turnText += delta
                    reply.text = before + turnText
                case .reasoning(let delta):
                    turnReasoning += delta
                    reply.reasoning = (reply.reasoning ?? "") + delta
                case .reasoningSignature(let value):
                    signature = (signature ?? "") + value
                case .toolCall(let call):
                    calls.append(call)
                case .webSearch:
                    reply.searchedWeb = true
                case .source(let source):
                    if !reply.sources.contains(where: { $0.url == source.url }) { reply.sources.append(source) }
                case .assistantContent(let content):
                    turnContent = content
                case .finished(let finish):
                    stopReason = finish.reason
                    if finish.reason == .maxTokens {
                        reply.error = String(localized: "The reply was cut off at the model's length limit.")
                    } else if finish.reason == .refused, turnText.isEmpty {
                        reply.error = String(localized: "The model declined to answer.")
                    }
                }
                publish(reply)
            }
            // Stopped while it streamed: no tool runs after that.
            try Task.checkCancellation()

            // The provider paused its own tool loop (a long web search):
            // the turn goes back as it is and the provider carries on.
            if stopReason == .paused, calls.isEmpty, let turnContent, pauses < 5 {
                pauses += 1
                var paused = ThunderstormAIMessage(role: .assistant, text: turnText)
                paused.providerContent = turnContent
                messages.append(paused)
                continue
            }
            guard !calls.isEmpty else { break }

            rounds += 1
            if limit > 0, rounds > limit {
                reply.error = String(localized: "Stopped after \(limit) tool rounds. Raise the limit in Settings to let it go on.")
                break
            }
            if !turnText.isEmpty, !reply.text.hasSuffix("\n") { reply.text += "\n\n" }

            // The round goes back exactly as it was streamed where the
            // provider kept it (every thinking block with its signature).
            var assistant = ThunderstormAIMessage(role: .assistant, text: turnText)
            assistant.toolCalls = calls
            assistant.reasoning = turnReasoning.isEmpty ? nil : turnReasoning
            assistant.reasoningSignature = signature
            assistant.providerContent = turnContent
            messages.append(assistant)

            for call in calls {
                try Task.checkCancellation()
                let tool = tools.first { $0.exposedName == call.name }
                var record = ThunderstormAIToolCallRecord(
                    id: call.id,
                    serverName: tool?.serverName ?? "",
                    toolName: tool?.name ?? call.name,
                    arguments: call.arguments,
                    result: nil,
                    status: .waiting
                )
                reply.toolCalls.append(record)
                publish(reply)
                let index = reply.toolCalls.count - 1

                var resultText: String
                var failed = false
                if let tool, await isAllowed(tool, call: call) {
                    record.status = .running
                    reply.toolCalls[index] = record
                    publish(reply)
                    do {
                        // Stop or deletion can arrive after approval was
                        // answered but before this task gets its next turn.
                        try Task.checkCancellation()
                        let result = try await mcp.call(tool, arguments: call.arguments)
                        resultText = result.text
                        failed = result.isError
                        record.status = result.isError ? .failed : .done
                    } catch is CancellationError {
                        record.status = .failed
                        record.result = String(localized: "Stopped")
                        reply.toolCalls[index] = record
                        throw CancellationError()
                    } catch {
                        resultText = error.localizedDescription
                        failed = true
                        record.status = .failed
                    }
                } else {
                    resultText = tool == nil
                        ? "There is no tool named \(call.name)."
                        : "The user did not allow this tool call. Do not try it again; answer without it."
                    failed = true
                    record.status = .denied
                }
                record.result = String(resultText.prefix(4000))
                reply.toolCalls[index] = record
                publish(reply)

                var result = ThunderstormAIMessage(role: .tool, text: String(resultText.prefix(100_000)))
                result.toolCallID = call.id
                result.toolName = call.name
                result.toolFailed = failed
                messages.append(result)
            }
        }
    }

    /// The user's policy, the chat's allowance, or their answer now.
    private func isAllowed(_ tool: ThunderstormMCPTool, call: ThunderstormAIToolCall) async -> Bool {
        let mcp = ThunderstormMCPManager.shared
        switch mcp.policy(for: tool) {
        case .always: return true
        case .never: return false
        case .ask: break
        }
        if conversation.allowedTools.contains(tool.key) { return true }
        if Task.isCancelled { return false }
        let decision: ThunderstormAIToolDecision = await withOneShotContinuation { continuation in
            self.pendingApproval = ThunderstormAIToolApproval(
                id: call.id,
                serverName: tool.serverName,
                toolName: tool.name,
                arguments: call.arguments,
                answer: { decision in continuation.resume(returning: decision) }
            )
            self.noteWaitingForApproval(tool)
        }
        pendingApproval = nil
        switch decision {
        case .allowOnce:
            return true
        case .allowInChat:
            conversation.allowedTools.insert(tool.key)
            return true
        case .alwaysAllow:
            mcp.setPolicy(.always, for: tool)
            return true
        case .deny:
            return false
        }
    }

    private static func apiMessage(_ message: ThunderstormAIChatMessage) -> ThunderstormAIMessage {
        switch message.role {
        case .user:
            return .user(message.text, attachments: message.attachments.map(\.payload))
        case .assistant:
            return .assistant(message.text)
        }
    }

    /// Redraws the reply, at most every 50 ms.
    private func publish(_ reply: ThunderstormAIChatMessage) {
        pendingLive = reply
        guard !publishScheduled else { return }
        publishScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 50_000_000)
            guard let self else { return }
            self.publishScheduled = false
            if self.isResponding, let pending = self.pendingLive { self.live = pending }
        }
    }

    private func finish(_ reply: ThunderstormAIChatMessage) {
        var reply = reply
        reply.date = Date()
        responseTask = nil
        pendingApproval = nil
        pendingLive = nil
        // The reply leaves `live` and joins the messages in one change, under
        // the same id, so its row stays the row it was while it streamed.
        live = nil
        isResponding = false
        guard !isDiscarded else { return }
        if !reply.text.isEmpty || !reply.toolCalls.isEmpty || reply.error != nil {
            conversation.messages.append(reply)
        }
        persist(touch: true)
        if draft.queued != nil {
            sendQueued()
            return
        }
        if reply.error == nil || !reply.text.isEmpty {
            announceIfUnseen(
                String(localized: "Reply ready in “\(conversation.displayTitle)”"),
                message: Self.notificationPreview(of: reply.text)
            )
        }
    }

    private func persist(touch: Bool) {
        guard !isDiscarded else { return }
        if touch { conversation.updatedAt = Date() }
        ThunderstormAIHistory.shared.save(conversation)
    }

    /// From the history: a rename or a pin made elsewhere.
    func adopt(_ conversation: ThunderstormAIConversation) {
        guard conversation.id == self.conversation.id else { return }
        self.conversation.title = conversation.title
        self.conversation.isPinned = conversation.isPinned
    }

    // MARK: Being seen

    /// A launcher screen or the chat window shows this chat now.
    var isOnScreen: Bool {
        let controller = ThunderstormWindowController.shared
        if controller.isVisible, !controller.isClosing,
           let screen = controller.palette.topScreen as? ThunderstormAIChatScreen, screen.session === self {
            return true
        }
        return ThunderstormAIChatWindowController.shared.isShowing(self)
    }

    private func announceIfUnseen(_ title: String, message: String?) {
        guard !isOnScreen, ThunderstormAISettings.shared.notifiesWhenDone else { return }
        notifyInNotch(title, message: message)
    }

    private func noteWaitingForApproval(_ tool: ThunderstormMCPTool) {
        guard !isOnScreen else { return }
        notifyInNotch(String(localized: "A chat is waiting for you to allow “\(tool.name)”."), message: nil)
    }

    /// Droppy's own expanded notification, the banner Pomodoro and due
    /// to-dos show: Droppy's icon, the title, the reply's opening words. A
    /// click on it brings the chat back.
    private func notifyInNotch(_ title: String, message: String?) {
        NotificationHUDManager.shared.showDueSoonNotification(
            title: title,
            subtitle: message ?? "",
            body: nil,
            playChime: false,
            onOpen: { [weak self] in self?.reveal() }
        )
    }

    /// The chat on screen again: in the chat window when the window holds
    /// it, else in the launcher, on the chat screen already up there or on
    /// a new one.
    func reveal() {
        let chatWindow = ThunderstormAIChatWindowController.shared
        if chatWindow.model.session === self {
            chatWindow.show(self)
            return
        }
        let launcher = ThunderstormWindowController.shared
        if launcher.isVisible, !launcher.isClosing,
           let screen = launcher.palette.topScreen as? ThunderstormAIChatScreen {
            screen.show(self)
            return
        }
        launcher.push(ThunderstormAIChatScreen(session: self))
    }

    /// A reply's opening words for its notification, on one line: code
    /// blocks and Markdown marks left out, cut to what the banner shows.
    private static func notificationPreview(of text: String) -> String? {
        let plain = text
            .replacingOccurrences(of: "```[\\s\\S]*?(```|$)", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "[*`#>]+", with: "", options: .regularExpression)
        let line = plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty else { return nil }
        return line.count > 160 ? String(line.prefix(159)) + "…" : line
    }
}

// MARK: - Open chats

@MainActor
final class ThunderstormAIChats {
    static let shared = ThunderstormAIChats()

    private var sessions: [UUID: ThunderstormAIChatSession] = [:]

    private init() {}

    /// The session of a kept chat, or of a new one.
    func session(for id: UUID) -> ThunderstormAIChatSession? {
        if let session = sessions[id] { return session }
        guard let conversation = ThunderstormAIHistory.shared.conversation(id) else { return nil }
        let session = ThunderstormAIChatSession(conversation: conversation)
        sessions[id] = session
        return session
    }

    func newSession(model: ThunderstormAIModel? = nil) -> ThunderstormAIChatSession {
        trimIdleSessions()
        var conversation = ThunderstormAIConversation()
        let selected = model ?? ThunderstormAI.defaultModel
        conversation.modelKey = selected?.ref.key
        if let selected {
            let preference = ThunderstormAIModelPreferences.preference(for: selected.ref)
            conversation.reasoningEffort = preference.effort
            conversation.fastMode = selected.supportsFastMode && preference.fastMode
        }
        let session = ThunderstormAIChatSession(conversation: conversation)
        sessions[conversation.id] = session
        return session
    }

    /// Opening chat: the last chat, unless it has been quiet longer than
    /// the user's "Continue the last chat" allows; a new one otherwise.
    func sessionToContinue() -> ThunderstormAIChatSession {
        if let responding = sessions.values.first(where: \.isResponding) { return responding }
        let minutes = ThunderstormAISettings.shared.continueChatMinutes
        if minutes != 0, let latest = ThunderstormAIHistory.shared.latest {
            let quiet = Date().timeIntervalSince(latest.updatedAt)
            if minutes < 0 || quiet <= Double(minutes) * 60, let session = session(for: latest.id) {
                return session
            }
        }
        // A new chat still empty from a moment ago is that chat.
        if let empty = sessions.values.first(where: {
            $0.conversation.isEmpty && (!$0.draftText.isEmpty || !$0.draftAttachments.isEmpty || $0.isAttaching)
        }) {
            return empty
        }
        return newSession()
    }

    var draftAttachmentNames: [String] {
        sessions.values.flatMap { $0.draftAttachments.map(\.storedName) }
    }

    func conversationDidChange(_ conversation: ThunderstormAIConversation) {
        sessions[conversation.id]?.adopt(conversation)
    }

    /// A deleted chat: its reply stops and its session goes.
    func discard(_ id: UUID) {
        guard let session = sessions.removeValue(forKey: id) else { return }
        session.discard()
    }

    func stopAll() {
        for session in sessions.values { session.stop() }
    }

    /// Sessions nobody shows and nothing runs in are let go.
    private func trimIdleSessions() {
        guard sessions.count > 8 else { return }
        for (id, session) in sessions where !session.isResponding && !session.isOnScreen
            && session.draftAttachments.isEmpty && session.draftText.isEmpty && !session.isAttaching {
            sessions[id] = nil
        }
    }
}
