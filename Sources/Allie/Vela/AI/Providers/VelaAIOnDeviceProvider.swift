import DroppyKit
//
//  ThunderstormAIOnDeviceProvider.swift
//  Droppy
//
//  The model on this Mac, through Apple's Foundation Models framework:
//  nothing leaves the Mac, no key, text only. It needs macOS 26 and Apple
//  Intelligence on Apple silicon; anywhere else it reports why it is not
//  there and the chat offers the providers the user added instead.
//
//  The on-device model has a small context. The new message, its files and
//  the instructions always go whole, and a request where they alone do not
//  fit is refused before it is sent (`ThunderstormAI.prepare`), with how to
//  choose another model; earlier turns fill what room is left, newest first.
//

import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum ThunderstormAIOnDevice {
    enum Status: Equatable, Sendable {
        case available
        case deviceNotEligible
        case intelligenceOff
        case modelNotReady
        case needsNewerMacOS
    }

    static var status: Status {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return .deviceNotEligible
                case .appleIntelligenceNotEnabled: return .intelligenceOff
                case .modelNotReady: return .modelNotReady
                @unknown default: return .modelNotReady
                }
            }
        }
        #endif
        return .needsNewerMacOS
    }

    /// Why it cannot be used, for Settings and a failed reply.
    static var statusText: String {
        switch status {
        case .available: return String(localized: "Ready")
        case .deviceNotEligible: return String(localized: "This Mac cannot run the on-device model.")
        case .intelligenceOff: return String(localized: "Turn on Apple Intelligence in System Settings to use it.")
        case .modelNotReady: return String(localized: "The on-device model is still downloading.")
        case .needsNewerMacOS: return String(localized: "Needs macOS 26 or later.")
        }
    }

    /// Roughly what fits its context with room left for the answer, in
    /// characters: the instructions, the new message, its files, and as
    /// many earlier turns as still fit.
    static let promptBudget = 10_000
}

struct ThunderstormAIOnDeviceClient: ThunderstormAIProviderClient {
    /// For a refusal that names it.
    var modelName = "Apple Intelligence"

    func stream(model: String, messages: [ThunderstormAIMessage], options: ThunderstormAIOptions) -> AsyncThrowingStream<ThunderstormAIStreamEvent, Error> {
        let modelName = self.modelName
        return makeStream { continuation in
            #if canImport(FoundationModels)
            if #available(macOS 26.0, *) {
                try await Self.respond(messages: messages, options: options, modelName: modelName, into: continuation)
                return
            }
            #endif
            throw ThunderstormAIError(kind: .unavailable, message: ThunderstormAIOnDevice.statusText)
        }
    }

    /// What has to go whole, in characters: the instructions, the new
    /// message and the files attached to it. Cheap enough to check on the
    /// main actor before anything is sent: a text file counts by its size
    /// (never shorter than its text), and a PDF's text is only read when
    /// the request goes, where an overflow is still caught.
    static func requiredLength(messages: [ThunderstormAIMessage], systemPrompt: String?) -> Int {
        var length = systemPrompt?.utf8.count ?? 0
        guard let last = messages.last(where: { $0.role == .user }) else { return length }
        length += last.text.utf8.count
        for attachment in last.attachments where attachment.kind == .text {
            let size = (try? attachment.fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            length += size
        }
        return length
    }

    /// Whether the new message has files a refusal can tell the user to
    /// take off (`ThunderstormAIError.tooLong`).
    static func newMessageHasAttachments(_ messages: [ThunderstormAIMessage]) -> Bool {
        !(messages.last(where: { $0.role == .user })?.attachments.isEmpty ?? true)
    }

    /// The conversation as one prompt: the latest turns that fit, oldest
    /// first, then the new message whole. `budget` nil sends every turn (a
    /// command-line tool with a large context remembers the first one).
    static func prompt(from messages: [ThunderstormAIMessage], budget: Int? = ThunderstormAIOnDevice.promptBudget, reserved: Int = 0) -> String {
        guard let lastIndex = messages.lastIndex(where: { $0.role == .user }) else { return "" }
        let last = messages[lastIndex]
        var latest = last.text
        for attachment in last.attachments {
            if let inlined = attachment.inlinedText() { latest = inlined + "\n\n" + latest }
        }
        let earlier = messages[..<lastIndex]
        var lines: [String] = []
        var used = reserved + latest.count
        for message in earlier.reversed() {
            let speaker: String
            switch message.role {
            case .user: speaker = "User"
            case .assistant: speaker = "Assistant"
            case .tool: continue
            }
            guard !message.text.isEmpty else { continue }
            let line = speaker + ": " + message.text
            if let budget {
                guard used + line.count < budget else { break }
            }
            used += line.count
            lines.append(line)
        }
        guard !lines.isEmpty else { return latest }
        return "Conversation so far:\n" + lines.reversed().joined(separator: "\n\n") + "\n\nUser: " + latest
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private static func respond(
        messages: [ThunderstormAIMessage],
        options: ThunderstormAIOptions,
        modelName: String,
        into continuation: AsyncThrowingStream<ThunderstormAIStreamEvent, Error>.Continuation
    ) async throws {
        guard SystemLanguageModel.default.availability == .available else {
            throw ThunderstormAIError(kind: .unavailable, message: ThunderstormAIOnDevice.statusText)
        }
        let instructions: String? = (options.systemPrompt?.isEmpty == false) ? options.systemPrompt : nil
        let session = LanguageModelSession(instructions: instructions)
        let generation = GenerationOptions(
            temperature: options.temperature.map { min($0, 2) },
            maximumResponseTokens: options.maxOutputTokens
        )
        let text = prompt(from: messages, reserved: instructions?.count ?? 0)
        var previous = ""
        do {
            for try await snapshot in session.streamResponse(to: text, options: generation) {
                let current = snapshot.content
                if current.hasPrefix(previous) {
                    let delta = String(current.dropFirst(previous.count))
                    if !delta.isEmpty { continuation.yield(.text(delta)) }
                } else {
                    // A snapshot that rewrote what came before: the rest,
                    // after what both share.
                    let shared = current.commonPrefix(with: previous)
                    let delta = String(current.dropFirst(shared.count))
                    if !delta.isEmpty { continuation.yield(.text(delta)) }
                }
                previous = current
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as LanguageModelSession.GenerationError {
            // A PDF's text, or a language that takes more tokens per
            // character, can still overflow what the size check let through.
            if case .exceededContextWindowSize = error {
                throw ThunderstormAIError.tooLong(
                    for: modelName,
                    hint: options.modelSwitchHint,
                    hasAttachments: newMessageHasAttachments(messages)
                )
            }
            throw ThunderstormAIError(kind: .provider, message: String(localized: "The on-device model could not answer: \(error.localizedDescription)"))
        } catch {
            throw ThunderstormAIError(kind: .provider, message: String(localized: "The on-device model could not answer: \(error.localizedDescription)"))
        }
        continuation.yield(.finished(ThunderstormAIFinish()))
    }
    #endif
}
