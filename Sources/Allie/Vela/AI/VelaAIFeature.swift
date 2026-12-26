import AllieKit
//
//  VelaAIFeature.swift
//  Droppy
//
//  AI chat in the launcher, registered once from `VelaBootstrap`
//  ("// AI chat"). Everything here exists only while the user has AI on:
//
//  - the AI Chat screen and the chat history screen, by id, so a hotkey or a
//    link opens them on their own;
//  - the Tab mode after root search (order 10): Tab opens the chat, and Tab
//    with text typed sends that text to a new chat on the quick-question
//    model;
//  - the commands "AI Chat", "New AI Chat", "AI Chat Window" and "AI Chat
//    History", each of which can have a hotkey on the Shortcuts page;
//  - the "Ask AI" fallback at the end of a search;
//  - ⌘K "Ask AI About This" (⌘J) on file, clipboard and text rows, which
//    opens a new chat with the row attached.
//

import AppKit
import Foundation

@MainActor
enum VelaAIFeature {
    /// The Tab mode's place: first after root search.
    static let tabModeOrder = 10

    static func register() {
        VelaScreens.register(id: VelaAIChatScreen.screenID) {
            VelaAIChatScreen.continuing()
        }
        VelaScreens.register(id: VelaAIHistoryScreen.screenID) {
            VelaAIHistoryScreen()
        }
        VelaTabModes.register(VelaTabMode(
            id: VelaAIChatScreen.screenID,
            order: tabModeOrder,
            acceptsTypedText: true,
            isEnabled: { VelaAI.isEnabled },
            make: { typedText in
                if let typedText, !typedText.isEmpty {
                    return VelaAIChatScreen.quickQuestion(typedText)
                }
                return VelaAIChatScreen.continuing()
            }
        ))

        // The commands' hotkeys and links open their screens the way the
        // screens' own entries do: on their own, and pressed again they close.
        for (commandID, screenID) in [
            (VelaAIChatCommands.chatCommandID, VelaAIChatScreen.screenID),
            (VelaAIChatCommands.historyCommandID, VelaAIHistoryScreen.screenID),
        ] {
            let entryID = VelaEntryID.command(commandID)
            VelaEntryRunner.register(entryIDPrefix: entryID) { id, run in
                guard id == entryID, VelaAI.isEnabled else { return false }
                return VelaEntryRunner.run(entryID: VelaHotkeysFeature.screenPrefix + screenID, run)
            }
        }

        VelaFallbacks.register(VelaFallback(
            id: "ai.ask",
            name: { String(localized: "Ask AI") },
            symbolName: { "sparkles" },
            order: 30,
            isOnByDefault: true,
            isAvailable: { VelaAI.isEnabled },
            detail: { String(localized: "Sends what you typed to a new chat, on your model for quick questions.") },
            run: { text in
                VelaWindowController.shared.push(VelaAIChatScreen.quickQuestion(text))
            }
        ))

        // Built every time the footer or ⌘K asks what a row can do, so it
        // only looks at the row. Reading the clipboard entry, the file or
        // the text happens when the action runs.
        VelaRowActions.register(id: "ai.askAbout", placement: .secondary) { result, _ in
            guard VelaAI.isEnabled, VelaAIAskAbout.mayHaveSource(result) else { return [] }
            return [VelaMenuItem(
                id: "ai.askAbout",
                title: String(localized: "Ask AI About This"),
                symbolName: "sparkles",
                startsSection: true,
                chord: VelaKeyChord("j", [.command])
            ) {
                guard let source = VelaAIAskAbout.source(for: result) else {
                    VelaStatus.failure(String(localized: "A chat cannot read this item."))
                    return
                }
                VelaAIAskAbout.open(source)
            }]
        }

        // Never in a backup, never brought in from one: the consent
        // switches, the endpoints, and everything else AI keeps (its
        // chats, MCP servers and keys live in files and the Keychain, which
        // the backup never reads).
        VelaLibraryBackup.registerNeverBackedUp(neverBackedUpKeys)
        VelaLibraryBackup.registerNeverBackedUpFallbacks(["ai.ask"])

        if VelaAI.isEnabled {
            VelaAIModelCatalog.shared.refreshStaleProviders()
        }
    }

    /// Every preference AI and MCP keep in the defaults.
    static let neverBackedUpKeys: [String] = [
        VelaAISettings.enabledKey,
        VelaAISettings.providersKey,
        VelaAISettings.defaultModelKey,
        VelaAISettings.quickModelKey,
        VelaAISettings.reasoningEffortKey,
        VelaAISettings.systemPromptKey,
        VelaAISettings.continueChatKey,
        VelaAISettings.retentionKey,
        VelaAISettings.notifiesKey,
        VelaAISettings.webSearchKey,
        VelaAISettings.toolRoundLimitKey,
        VelaMCPSettings.enabledKey,
    ]
}

// MARK: - Ask AI about a row

@MainActor
enum VelaAIAskAbout {
    enum Source {
        case file(URL)
        case clipboard(VelaAIAttachmentStore.ClipboardEntrySource)
        case text(String, name: String)
    }

    /// Whether a row can hand a chat something, decided cheaply: no file
    /// system and no image read. A clipboard entry is looked up in memory,
    /// as the row's other actions do, so a password or an app's own object
    /// never offers it.
    static func mayHaveSource(_ result: VelaSearchResult) -> Bool {
        switch result.dropletItemKind {
        case .clipboard(let id):
            guard let item = ClipboardManager.shared.history.first(where: { $0.id == id }) else { return false }
            return VelaAIAttachmentStore.mayHaveClipboardSource(item)
        case .ocr, .voiceTranscript:
            return true
        case .shelfItem(let url):
            return mayBeFile(url)
        default:
            break
        }
        if result.kind == .file, let url = result.url, url.isFileURL { return mayBeFile(url) }
        if result.kind == .utility, let text = result.utilityCopyText, !text.isEmpty { return true }
        return false
    }

    private static func mayBeFile(_ url: URL) -> Bool {
        !url.hasDirectoryPath && url.pathExtension.lowercased() != "app"
    }

    /// What a row can hand a chat: its file, its clipboard entry, its text.
    static func source(for result: VelaSearchResult) -> Source? {
        switch result.dropletItemKind {
        case .clipboard(let id):
            guard let item = ClipboardManager.shared.history.first(where: { $0.id == id }),
                  let source = VelaAIAttachmentStore.clipboardSource(item) else { return nil }
            return .clipboard(source)
        case .shelfItem(let url):
            return isFile(url) ? .file(url) : nil
        case .ocr, .voiceTranscript:
            guard let text = VelaLibraryActions.snippetText(for: result), !text.isEmpty else { return nil }
            return .text(text, name: result.title)
        default:
            break
        }
        if result.kind == .file, let url = result.url, url.isFileURL, isFile(url) {
            return .file(url)
        }
        if result.kind == .utility, let text = result.utilityCopyText, !text.isEmpty {
            return .text(result.title + "\n" + text, name: result.title)
        }
        return nil
    }

    private static func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
            && url.pathExtension.lowercased() != "app"
    }

    /// A new chat with the row attached, the composer waiting for the question.
    static func open(_ source: Source) {
        let session = VelaAIChats.shared.newSession(model: VelaAI.quickModel)
        let refuse: @MainActor (String) -> Void = { VelaStatus.failure($0) }
        switch source {
        case .file(let url):
            session.attach(files: [url], onRefusal: refuse)
        case .clipboard(let entry):
            session.attach(entry, onRefusal: refuse)
        case .text(let text, let name):
            session.attach(text: text, name: name, onRefusal: refuse)
        }
        VelaWindowController.shared.push(VelaAIChatScreen(session: session))
    }
}

// MARK: - Commands

/// "AI Chat", "New AI Chat", "AI Chat Window" and "AI Chat History", as
/// commands search finds and the Shortcuts page lists, while AI is on.
@MainActor
final class VelaAIChatCommands: VelaLibraryProvider, VelaPanelCommandProviding {
    static let shared = VelaAIChatCommands()

    static let chatCommandID = "ai:chat"
    static let newChatCommandID = "ai:new"
    static let windowCommandID = "ai:window"
    static let historyCommandID = "ai:history"

    let commandPrefix = "ai"

    private init() {}

    var commandDescriptors: [VelaCommandDescriptor] {
        guard VelaAI.isEnabled else { return [] }
        return [
            VelaCommandDescriptor(
                id: Self.chatCommandID,
                title: String(localized: "AI Chat"),
                subtitle: String(localized: "AI"),
                detail: String(localized: "Chat with your AI model, on this Mac first."),
                symbolName: "sparkles",
                keywords: ["ai", "chat", "ask", "assistant", "llm", "gpt", "claude", "gemini"],
                rankingBias: 34
            ),
            VelaCommandDescriptor(
                id: Self.newChatCommandID,
                title: String(localized: "New AI Chat"),
                subtitle: String(localized: "AI"),
                detail: String(localized: "Starts a new chat."),
                symbolName: "square.and.pencil",
                keywords: ["ai", "chat", "new", "ask"],
                rankingBias: 24
            ),
            VelaCommandDescriptor(
                id: Self.windowCommandID,
                title: String(localized: "AI Chat Window"),
                subtitle: String(localized: "AI"),
                detail: String(localized: "Your chats in a window, with the list beside them."),
                symbolName: "macwindow",
                keywords: ["ai", "chat", "window", "conversations"],
                rankingBias: 22
            ),
            VelaCommandDescriptor(
                id: Self.historyCommandID,
                title: String(localized: "AI Chat History"),
                subtitle: String(localized: "AI"),
                detail: String(localized: "Every chat, pinned first, then by day."),
                symbolName: "clock.arrow.circlepath",
                keywords: ["ai", "chat", "history", "conversations"],
                rankingBias: 22
            ),
        ]
    }

    /// From outside the launcher (a hotkey, a link).
    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        guard VelaAI.isEnabled else { return nil }
        switch commandID {
        case Self.chatCommandID:
            return { VelaWindowController.shared.toggleStandaloneScreen(id: VelaAIChatScreen.screenID) }
        case Self.newChatCommandID:
            return {
                VelaWindowController.shared.showStandalone(key: VelaHotkeysFeature.screenPrefix + "ai.new") { _ in
                    VelaWindowController.shared.palette.push(VelaAIChatScreen(session: VelaAIChats.shared.newSession()))
                }
            }
        case Self.windowCommandID:
            return { VelaAIChatWindowController.shared.toggle() }
        case Self.historyCommandID:
            return { VelaWindowController.shared.toggleStandaloneScreen(id: VelaAIHistoryScreen.screenID) }
        default:
            return nil
        }
    }

    /// Return in the launcher: the screen slides in over the search.
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        guard VelaAI.isEnabled else { return nil }
        switch commandID {
        case Self.chatCommandID:
            return { VelaWindowController.shared.push(VelaAIChatScreen.continuing()) }
        case Self.newChatCommandID:
            return { VelaWindowController.shared.push(VelaAIChatScreen(session: VelaAIChats.shared.newSession())) }
        case Self.historyCommandID:
            return { VelaWindowController.shared.push(VelaAIHistoryScreen()) }
        default:
            return nil
        }
    }

    // MARK: Shared actions

    /// ⌃⇧X: every chat but the pinned ones, asked first in a glass dialog.
    static func confirmDeleteAll(then done: (@MainActor () -> Void)?) {
        Task { @MainActor in
            let confirmed = await DroppyNativeAlert.confirm(
                title: String(localized: "Delete all chats?"),
                message: String(localized: "Every chat and its attachments go, except pinned chats. This cannot be undone."),
                actionButtonTitle: String(localized: "Delete"),
                style: .warning,
                destructive: true,
                symbol: "trash"
            )
            guard confirmed else { return }
            let count = VelaAIHistory.shared.deleteAll(keepingPinned: true)
            done?()
            if count == 0 {
                VelaStatus.neutral(String(localized: "No chats to delete."))
            } else {
                VelaStatus.success(String(localized: "Chats deleted"))
            }
        }
    }

    /// A new title for a chat, asked in a glass dialog.
    static func rename(_ conversation: VelaAIConversationSummary) {
        let field = NSTextField(string: conversation.displayTitle)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(localized: "Rename chat")
        alert.informativeText = String(localized: "The name shown in the chat list.")
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Rename"))
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        DroppyNativeAlert.present(alert, for: NSApp.keyWindow) { response in
            guard response == .alertFirstButtonReturn else { return }
            VelaAIHistory.shared.rename(conversation.id, to: field.stringValue)
        }
    }
}
