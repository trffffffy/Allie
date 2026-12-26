import DroppyKit
//
//  ThunderstormExtensionAI.swift
//  Droppy
//
//  AI for extensions: `AI.ask` from the API and the `useAI` hook from the
//  utilities, answered by Thunderstorm's own AI (`ThunderstormAI`) with the
//  providers and models the user set up there. There is no second provider
//  layer here: this file only decides whether an extension may ask, and
//  turns its question into one `ThunderstormAI.stream` request.
//
//  - Thunderstorm AI is off: every question fails, and the host script's
//    `environment.canAccess(AI)` is false.
//  - Each extension asks once. The first question shows a glass dialog naming
//    the extension; the answer (allow or not) is kept per extension in a
//    setting (`consentKeyPrefix`), listed on the extension's page in
//    Settings with Remove, and removed when the extension is uninstalled.
//    The key starts with "thunderstormExtension" and says "consent", so a
//    backup never carries it (`ThunderstormLibraryBackup.isNeverBackedUp`).
//  - A command in the background never asks: it may use AI only when its
//    extension was allowed before.
//  - Model names as extensions give them ("openai-gpt-4o",
//    "Anthropic_Claude_Sonnet") go to the nearest model the user enabled
//    (`ThunderstormAI.model(forExternalName:)`); none uses the default
//    model. Creativity becomes a temperature
//    (`ThunderstormAIOptions.temperature(forCreativity:)`); none leaves the
//    provider's own.
//
//  The session (`ThunderstormExtensionSession`) runs the request: the host
//  script sends `req` "ai.ask", each piece of the answer goes back as a
//  `chunk` line with the request's id, and the whole answer as its `res`.
//  The command's AbortSignal sends `cancel`, which stops the request.
//

import AppKit
import Foundation

@MainActor
enum ThunderstormExtensionAI {
    enum Decision: Equatable {
        case allowed
        case denied
    }

    /// One setting per extension: true allowed, false not, missing unasked.
    nonisolated static let consentKeyPrefix = "thunderstormExtensionAIConsent."

    /// Posted when an extension's answer changes; its page follows it.
    nonisolated static let didChange = Notification.Name("ThunderstormExtensionAI.didChange")

    /// Above the launcher, as an extension's own questions are.
    private static let alertLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)

    // MARK: - The answer, per extension

    static func decision(for extensionID: String) -> Decision? {
        guard let allowed = UserDefaults.standard.object(forKey: consentKeyPrefix + extensionID) as? Bool else { return nil }
        return allowed ? .allowed : .denied
    }

    static func setDecision(_ decision: Decision?, for extensionID: String) {
        let key = consentKeyPrefix + extensionID
        guard Self.decision(for: extensionID) != decision else { return }
        switch decision {
        case .allowed: UserDefaults.standard.set(true, forKey: key)
        case .denied: UserDefaults.standard.set(false, forKey: key)
        case nil: UserDefaults.standard.removeObject(forKey: key)
        }
        NotificationCenter.default.post(name: didChange, object: extensionID)
    }

    /// Remove on the extension's page, and uninstalling: the next question
    /// asks again.
    static func forget(_ extensionID: String) {
        setDecision(nil, for: extensionID)
    }

    /// What the host script needs for `environment.canAccess(AI)`:
    /// whether AI is on, and the extension's answer (null when unasked).
    static func hostState(for extensionID: String) -> [String: Any] {
        let answer: Any
        switch decision(for: extensionID) {
        case .allowed: answer = true
        case .denied: answer = false
        case nil: answer = NSNull()
        }
        return ["enabled": ThunderstormAI.isEnabled, "decision": answer]
    }

    // MARK: - Asking once

    private struct PendingQuestion {
        let installedExtension: ThunderstormInstalledExtension
        let window: NSWindow?
    }

    /// Callers waiting for an extension's answer, by extension id: a command
    /// that asks several questions at once gets one dialog.
    private static var waiting: [String: [@MainActor (Bool) -> Void]] = [:]
    /// Extensions whose dialog has not been shown yet, in order. One dialog
    /// at a time, never one over another.
    private static var queue: [PendingQuestion] = []
    private static var isAsking = false

    /// The extension's answer, asking for it the first time in a glass
    /// dialog over `window` (the launcher, when the command is on it).
    static func requestAccess(
        for installedExtension: ThunderstormInstalledExtension,
        over window: NSWindow?,
        completion: @escaping @MainActor (Bool) -> Void
    ) {
        if let decision = decision(for: installedExtension.id) {
            completion(decision == .allowed)
            return
        }
        if waiting[installedExtension.id] != nil {
            waiting[installedExtension.id]?.append(completion)
            return
        }
        waiting[installedExtension.id] = [completion]
        queue.append(PendingQuestion(installedExtension: installedExtension, window: window))
        askNext()
    }

    private static func askNext() {
        guard !isAsking, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        let extensionID = next.installedExtension.id
        // Answered while it waited in line: no dialog.
        if let decision = decision(for: extensionID) {
            finish(extensionID, allowed: decision == .allowed)
            askNext()
            return
        }
        isAsking = true
        let title = next.installedExtension.title
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(localized: "Allow \(title) to use AI?")
        alert.informativeText = String(localized: "\(title) wants to send questions to the models you set up in Vela AI. A cloud model's provider sees what it sends. You can change this on its page in Settings.")
        alert.droppySymbol = "sparkles"
        alert.addButton(withTitle: String(localized: "Allow"))
        alert.addButton(withTitle: String(localized: "Don't Allow")).keyEquivalent = "\u{1b}"
        let owner = next.window.flatMap { $0.isVisible ? $0 : nil }
        DroppyNativeAlert.present(alert, for: owner, level: alertLevel) { response in
            isAsking = false
            switch response {
            case .alertFirstButtonReturn:
                setDecision(.allowed, for: extensionID)
                finish(extensionID, allowed: true)
            case .alertSecondButtonReturn:
                setDecision(.denied, for: extensionID)
                finish(extensionID, allowed: false)
            default:
                // Closed without an answer: refused this time, asked again
                // next time.
                finish(extensionID, allowed: false)
            }
            askNext()
        }
    }

    private static func finish(_ extensionID: String, allowed: Bool) {
        for completion in waiting.removeValue(forKey: extensionID) ?? [] {
            completion(allowed)
        }
    }

    // MARK: - The question

    struct Question {
        let messages: [ThunderstormAIMessage]
        /// Nil uses the default model.
        let model: ThunderstormAIModel?
        let options: ThunderstormAIOptions
    }

    /// An "ai.ask" request's question: `{ prompt, model, creativity }`, the
    /// model as the extension named it (an `AI.Model` value, or the id of
    /// `{ id }`), creativity as a level or a number from 0 to 2.
    static func question(from params: ThunderstormJSON) -> Question {
        let prompt = params["prompt"]?.string ?? ""
        let model: ThunderstormAIModel?
        if let name = params["model"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            model = ThunderstormAI.model(forExternalName: name)
        } else {
            model = ThunderstormAI.defaultModel
        }
        // The extension's prompt is the whole question: the user's own
        // instructions for chat ("answer in Dutch") would change what the
        // extension gets back, so none are added.
        var options = ThunderstormAIOptions(systemPrompt: "", reasoningEffort: ThunderstormAI.defaultReasoningEffort)
        if let creativity = params["creativity"]?.string {
            options.temperature = ThunderstormAIOptions.temperature(forCreativity: creativity)
        }
        return Question(messages: [.user(prompt)], model: model, options: options)
    }

    // MARK: - Why a question was refused

    static func notAllowedMessage(_ installedExtension: ThunderstormInstalledExtension) -> String {
        String(localized: "\(installedExtension.title) is not allowed to use AI. Change this on its page in Settings, Vela, Extensions.")
    }

    static func needsAnswerMessage(_ installedExtension: ThunderstormInstalledExtension) -> String {
        String(localized: "\(installedExtension.title) can use AI once you allow it. Run it from Vela first.")
    }
}
