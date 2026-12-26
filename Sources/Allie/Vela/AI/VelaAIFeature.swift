import DroppyKit
//
//  ThunderstormAIFeature.swift
//  Droppy
//
//  AI chat in the launcher, registered once from `ThunderstormBootstrap`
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
enum ThunderstormAIFeature {
    /// The Tab mode's place: first after root search.
    static let tabModeOrder = 10

    static func register() {
        ThunderstormScreens.register(id: ThunderstormAIChatScreen.screenID) {
            ThunderstormAIChatScreen.continuing()
        }
        ThunderstormScreens.register(id: ThunderstormAIHistoryScreen.screenID) {
            ThunderstormAIHistoryScreen()
        }
        ThunderstormTabModes.register(ThunderstormTabMode(
            id: ThunderstormAIChatScreen.screenID,
            order: tabModeOrder,
            acceptsTypedText: true,
            isEnabled: { ThunderstormAI.isEnabled },
            make: { typedText in
                if let typedText, !typedText.isEmpty {
                    return ThunderstormAIChatScreen.quickQuestion(typedText)
                }
                return ThunderstormAIChatScreen.continuing()
            }
        ))

        // The commands' hotkeys and links open their screens the way the
        // screens' own entries do: on their own, and pressed again they close.
        for (commandID, screenID) in [
            (ThunderstormAIChatCommands.chatCommandID, ThunderstormAIChatScreen.screenID),
            (ThunderstormAIChatCommands.historyCommandID, ThunderstormAIHistoryScreen.screenID),
        ] {
            let entryID = ThunderstormEntryID.command(commandID)
            ThunderstormEntryRunner.register(entryIDPrefix: entryID) { id, run in
                guard id == entryID, ThunderstormAI.isEnabled else { return false }
                return ThunderstormEntryRunner.run(entryID: ThunderstormHotkeysFeature.screenPrefix + screenID, run)
            }
        }

        ThunderstormFallbacks.register(ThunderstormFallback(
            id: "ai.ask",
            name: { String(localized: "Ask AI") },
            symbolName: { "sparkles" },
            order: 30,
            isOnByDefault: true,
            isAvailable: { ThunderstormAI.isEnabled },
            detail: { String(localized: "Sends what you typed to a new chat, on your model for quick questions.") },
            run: { text in
                ThunderstormWindowController.shared.push(ThunderstormAIChatScreen.quickQuestion(text))
            }
        ))

        // Built every time the footer or ⌘K asks what a row can do, so it
        // only looks at the row. Reading the clipboard entry, the file or
        // the text happens when the action runs.
        ThunderstormRowActions.register(id: "ai.askAbout", placement: .secondary) { result, _ in
            guard ThunderstormAI.isEnabled, ThunderstormAIAskAbout.mayHaveSource(result) else { return [] }
            return [ThunderstormMenuItem(
                id: "ai.askAbout",
                title: String(localized: "Ask AI About This"),
                symbolName: "sparkles",
                startsSection: true,
                chord: ThunderstormKeyChord("j", [.command])
            ) {
                guard let source = ThunderstormAIAskAbout.source(for: result) else {
                    ThunderstormStatus.failure(String(localized: "A chat cannot read this item."))
                    return
                }
                ThunderstormAIAskAbout.open(source)
            }]
        }

        // Never in a backup, never brought in from one: the consent
        // switches, the endpoints, and everything else AI keeps (its
        // chats, MCP servers and keys live in files and the Keychain, which
        // the backup never reads).
        ThunderstormLibraryBackup.registerNeverBackedUp(neverBackedUpKeys)
        ThunderstormLibraryBackup.registerNeverBackedUpFallbacks(["ai.ask"])

        if ThunderstormAI.isEnabled {
            ThunderstormAIModelCatalog.shared.refreshStaleProviders()
        }
    }

    /// Every preference AI and MCP keep in the defaults.
    static let neverBackedUpKeys: [String] = [
        ThunderstormAISettings.enabledKey,
        ThunderstormAISettings.providersKey,
        ThunderstormAISettings.defaultModelKey,
        ThunderstormAISettings.quickModelKey,
        ThunderstormAISettings.reasoningEffortKey,
        ThunderstormAISettings.systemPromptKey,
        ThunderstormAISettings.continueChatKey,
        ThunderstormAISettings.retentionKey,
        ThunderstormAISettings.notifiesKey,
        ThunderstormAISettings.webSearchKey,
        ThunderstormAISettings.toolRoundLimitKey,
        ThunderstormMCPSettings.enabledKey,
    ]
}

// MARK: - Ask AI about a row

@MainActor
enum ThunderstormAIAskAbout {
    enum Source {
        case file(URL)
        case clipboard(ThunderstormAIAttachmentStore.ClipboardEntrySource)
        case text(String, name: String)
    }

    /// Whether a row can hand a chat something, decided cheaply: no file
    /// system and no image read. A clipboard entry is looked up in memory,
    /// as the row's other actions do, so a password or an app's own object
    /// never offers it.
    static func mayHaveSource(_ result: ThunderstormSearchResult) -> Bool {
        switch result.dropletItemKind {
        case .clipboard(let id):
            guard let item = ClipboardManager.shared.history.first(where: { $0.id == id }) else { return false }
            return ThunderstormAIAttachmentStore.mayHaveClipboardSource(item)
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
    static func source(for result: ThunderstormSearchResult) -> Source? {
        switch result.dropletItemKind {
        case .clipboard(let id):
            guard let item = ClipboardManager.shared.history.first(where: { $0.id == id }),
                  let source = ThunderstormAIAttachmentStore.clipboardSource(item) else { return nil }
            return .clipboard(source)
        case .shelfItem(let url):
            return isFile(url) ? .file(url) : nil
        case .ocr, .voiceTranscript:
            guard let text = ThunderstormLibraryActions.snippetText(for: result), !text.isEmpty else { return nil }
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
        let session = ThunderstormAIChats.shared.newSession(model: ThunderstormAI.quickModel)
        let refuse: @MainActor (String) -> Void = { ThunderstormStatus.failure($0) }
        switch source {
        case .file(let url):
            session.attach(files: [url], onRefusal: refuse)
        case .clipboard(let entry):
            session.attach(entry, onRefusal: refuse)
        case .text(let text, let name):
            session.attach(text: text, name: name, onRefusal: refuse)
        }
        ThunderstormWindowController.shared.push(ThunderstormAIChatScreen(session: session))
    }
}

// MARK: - Commands

/// "AI Chat", "New AI Chat", "AI Chat Window" and "AI Chat History", as
/// commands search finds and the Shortcuts page lists, while AI is on.
@MainActor
final class ThunderstormAIChatCommands: ThunderstormLibraryProvider, ThunderstormPanelCommandProviding {
    static let shared = ThunderstormAIChatCommands()

    static let chatCommandID = "ai:chat"
    static let newChatCommandID = "ai:new"
    static let windowCommandID = "ai:window"
    static let historyCommandID = "ai:history"

    let commandPrefix = "ai"

    private init() {}

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        guard ThunderstormAI.isEnabled else { return [] }
        return [
            ThunderstormCommandDescriptor(
                id: Self.chatCommandID,
                title: String(localized: "AI Chat"),
                subtitle: String(localized: "AI"),
                detail: String(localized: "Chat with your AI model, on this Mac first."),
                symbolName: "sparkles",
                keywords: ["ai", "chat", "ask", "assistant", "llm", "gpt", "claude", "gemini"],
                rankingBias: 34
            ),
            ThunderstormCommandDescriptor(
                id: Self.newChatCommandID,
                title: String(localized: "New AI Chat"),
                subtitle: String(localized: "AI"),
                detail: String(localized: "Starts a new chat."),
                symbolName: "square.and.pencil",
                keywords: ["ai", "chat", "new", "ask"],
                rankingBias: 24
            ),
            ThunderstormCommandDescriptor(
                id: Self.windowCommandID,
                title: String(localized: "AI Chat Window"),
                subtitle: String(localized: "AI"),
                detail: String(localized: "Your chats in a window, with the list beside them."),
                symbolName: "macwindow",
                keywords: ["ai", "chat", "window", "conversations"],
                rankingBias: 22
            ),
            ThunderstormCommandDescriptor(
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
        guard ThunderstormAI.isEnabled else { return nil }
        switch commandID {
        case Self.chatCommandID:
            return { ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormAIChatScreen.screenID) }
        case Self.newChatCommandID:
            return {
                ThunderstormWindowController.shared.showStandalone(key: ThunderstormHotkeysFeature.screenPrefix + "ai.new") { _ in
                    ThunderstormWindowController.shared.palette.push(ThunderstormAIChatScreen(session: ThunderstormAIChats.shared.newSession()))
                }
            }
        case Self.windowCommandID:
            return { ThunderstormAIChatWindowController.shared.toggle() }
        case Self.historyCommandID:
            return { ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormAIHistoryScreen.screenID) }
        default:
            return nil
        }
    }

    /// Return in the launcher: the screen slides in over the search.
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        guard ThunderstormAI.isEnabled else { return nil }
        switch commandID {
        case Self.chatCommandID:
            return { ThunderstormWindowController.shared.push(ThunderstormAIChatScreen.continuing()) }
        case Self.newChatCommandID:
            return { ThunderstormWindowController.shared.push(ThunderstormAIChatScreen(session: ThunderstormAIChats.shared.newSession())) }
        case Self.historyCommandID:
            return { ThunderstormWindowController.shared.push(ThunderstormAIHistoryScreen()) }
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
            let count = ThunderstormAIHistory.shared.deleteAll(keepingPinned: true)
            done?()
            if count == 0 {
                ThunderstormStatus.neutral(String(localized: "No chats to delete."))
            } else {
                ThunderstormStatus.success(String(localized: "Chats deleted"))
            }
        }
    }

    /// A new title for a chat, asked in a glass dialog.
    static func rename(_ conversation: ThunderstormAIConversationSummary) {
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
            ThunderstormAIHistory.shared.rename(conversation.id, to: field.stringValue)
        }
    }
}
