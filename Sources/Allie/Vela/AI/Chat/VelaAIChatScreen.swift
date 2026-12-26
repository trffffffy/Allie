import DroppyKit
//
//  ThunderstormAIChatScreen.swift
//  Droppy
//
//  AI chat inside the launcher: a Tab mode after root search, opened by Tab
//  (with typed text it becomes a new chat's first question, sent to the
//  quick-question model), by "AI Chat", by "Ask AI" at the end of a search,
//  and by ⌘K "Ask AI About This" on a row. The chat's composer
//  (`ThunderstormAIComposer`) is the launcher's footer while the chat is up:
//  one full-width capsule in the place of the menu circle and the action
//  buttons, in their glass (`makeFooter`). The search field steps aside and
//  names the chat.
//
//  Keys: ↵ sends; while a reply streams it keeps a typed follow-up for when
//  the reply finishes, and with nothing typed it stops the reply (or allows
//  a waiting tool call once). ⌘. stops a reply too. ⌘P (or a click on the
//  model chip) opens Droppy Code's model popover on the chip: ← → set the
//  effort, Return opens the model list, ↑ ↓ and Return choose a model, and
//  Escape closes it before anything else. ⌘N starts a new chat; ⌘Y opens
//  the chat history; ⌘D moves the chat to its own window. ⌘V pastes a
//  picture or files as attachments (text, also from Word or Numbers, pastes
//  as text); Delete in an empty field removes the last one. ↑ in an empty
//  field brings back what was asked last. Escape leaves the chat, which
//  keeps what was typed.
//

import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ThunderstormAIChatScreen: ThunderstormScreen {
    static let screenID = "ai.chat"

    @Published private(set) var session: ThunderstormAIChatSession
    /// The composer's model popover, here so ⌘P, Escape and the arrows
    /// reach it from the launcher's keys.
    let modelPopover = ThunderstormAIModelPopover()
    private var sessionObservers: Set<AnyCancellable> = []
    private var presentationObserver: AnyCancellable?
    private var pendingFirstMessage: String?

    /// `send`: a question to send as the screen opens (Tab with text, a
    /// fallback).
    init(session: ThunderstormAIChatSession, send firstMessage: String? = nil) {
        self.session = session
        super.init(
            id: Self.screenID,
            title: String(localized: "AI Chat"),
            symbolName: "sparkles",
            searchPlaceholder: String(localized: "New Chat")
        )
        pendingFirstMessage = firstMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
        observe(session)
        refreshPlaceholder()
        // The launcher opening again starts with the popover shut: its
        // window went with the panel.
        presentationObserver = ThunderstormWindowController.shared.palette.presentations
            .sink { [weak self] _ in self?.modelPopover.dismiss() }
    }

    /// The chat Tab or "AI Chat" opens: the last one, unless it went quiet
    /// longer than Settings allow.
    static func continuing() -> ThunderstormAIChatScreen {
        ThunderstormAIChatScreen(session: ThunderstormAIChats.shared.sessionToContinue())
    }

    /// A new chat whose first question is `text`, on the quick-question model.
    static func quickQuestion(_ text: String) -> ThunderstormAIChatScreen {
        ThunderstormAIChatScreen(session: ThunderstormAIChats.shared.newSession(model: ThunderstormAI.quickModel), send: text)
    }

    func show(_ session: ThunderstormAIChatSession) {
        guard session !== self.session else { return }
        // The popover's picker belongs to the chat it opened on.
        modelPopover.dismiss()
        self.session = session
        observe(session)
        refreshPlaceholder()
    }

    private func observe(_ session: ThunderstormAIChatSession) {
        sessionObservers = []
        // Only what the header and footer show; the reply's text and the
        // composer redraw on their own.
        session.$isResponding.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &sessionObservers)
        session.$pendingApproval.map { $0?.id }.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &sessionObservers)
        session.$draftAttachments.map(\.count).removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &sessionObservers)
        // The footer's Send comes and goes with whether something is typed,
        // never with each keystroke.
        session.draft.$text.map { $0.allSatisfy(\.isWhitespace) }.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &sessionObservers)
        session.$conversation.map(\.displayTitle).removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshPlaceholder() }
            .store(in: &sessionObservers)
        session.$isDiscarded.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] discarded in
                guard discarded else { return }
                self?.newChat()
            }
            .store(in: &sessionObservers)
    }

    /// The header's field steps aside for the composer and names the chat.
    private func refreshPlaceholder() {
        let title = session.conversation.isEmpty ? String(localized: "New Chat") : session.conversation.displayTitle
        if searchPlaceholder != title { searchPlaceholder = title }
    }

    // MARK: Screen

    /// The chat has its own composer at the bottom.
    override var usesSearchField: Bool { false }

    /// Text handed to the screen as a query lands in the composer instead.
    override func queryDidChange(_ query: String) {
        guard !query.isEmpty else { return }
        session.draft.text = query
        self.query = ""
    }

    override func makeBody() -> AnyView {
        AnyView(ThunderstormAIChatScreenView(screen: self))
    }

    /// The composer, in the footer's place.
    override func makeFooter() -> AnyView? {
        AnyView(ThunderstormAIChatFooter(screen: self))
    }

    override func willDisappear() {
        modelPopover.dismiss()
    }

    /// Escape closes the model popover before it clears, goes back or
    /// closes anything else.
    override func dismissOverlay() -> Bool {
        modelPopover.dismiss()
    }

    /// The back button and Delete on an empty field close the popover first.
    override func goBack() -> Bool {
        modelPopover.dismiss()
    }

    override func didAppear() {
        ThunderstormAIModelCatalog.shared.refreshStaleProviders()
        // After the launcher's opening animation, not during it.
        ThunderstormMCPManager.shared.warmUpSoon()
        guard let text = pendingFirstMessage, !text.isEmpty else { return }
        pendingFirstMessage = nil
        // After the screen is up, so a refusal shows over it.
        Task { @MainActor [weak self] in
            self?.send(text)
        }
    }

    // MARK: Doing

    /// A question to send as it is (Tab with text, a fallback).
    func send(_ text: String) {
        if let refusal = session.send(text, hint: .launcher) {
            ThunderstormStatus.failure(refusal)
        }
    }

    /// What is in the composer: sent, kept for when the reply finishes, or,
    /// with nothing typed, the reply stopped.
    func submit() {
        if let refusal = session.submitDraft(hint: .launcher, onRefusal: { ThunderstormStatus.failure($0) }) {
            ThunderstormStatus.failure(refusal)
        }
    }

    /// What the footer's ↵ item says (`primaryAction`): Allow Once only
    /// while nothing is typed or attached.
    func performReturn() {
        if session.pendingApproval != nil, !hasDraft {
            session.answerApproval(.allowOnce)
        } else {
            submit()
        }
    }

    func newChat() {
        show(ThunderstormAIChats.shared.newSession())
        ThunderstormWindowController.shared.palette.requestFocus()
    }

    func toggleWebSearch() {
        let on = session.conversation.usesWebSearch
        session.setWebSearch(!on)
        ThunderstormStatus.success(on ? String(localized: "Web search off for this chat") : String(localized: "Web search on for this chat"))
        objectWillChange.send()
    }

    /// ⌘P: the model popover on the composer's chip, or shut again.
    func chooseModel() {
        modelPopover.toggle(for: session)
    }

    func openHistory() {
        ThunderstormWindowController.shared.palette.push(ThunderstormAIHistoryScreen())
    }

    func openInWindow() {
        // The draft lives on the session, so it moves with the chat.
        let session = self.session
        ThunderstormWindowController.shared.close()
        ThunderstormAIChatWindowController.shared.show(session)
    }

    func attachFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .pdf, .text, .sourceCode, .json, .data]
        panel.prompt = String(localized: "Attach")
        let session = self.session
        ThunderstormWindowController.shared.withLauncherBelowModalLevel {
            guard panel.runModal() == .OK else { return }
            session.attach(files: panel.urls, onRefusal: { ThunderstormStatus.failure($0) })
        }
        ThunderstormWindowController.shared.palette.requestFocus()
    }

    func attachShelf() {
        let urls = ThunderstormAIAttachmentStore.shelfFileURLs
        guard !urls.isEmpty else {
            ThunderstormStatus.neutral(String(localized: "The file tray is empty."))
            return
        }
        session.attach(files: urls, onRefusal: { ThunderstormStatus.failure($0) })
    }

    func attachClipboard() {
        guard let source = ThunderstormAIAttachmentStore.newestClipboardEntry() else {
            ThunderstormStatus.neutral(String(localized: "Nothing on the clipboard to attach."))
            return
        }
        session.attach(source, onRefusal: { ThunderstormStatus.failure($0) })
    }

    /// ⌘V with a picture or files on the pasteboard.
    private func pasteAttachments() -> Bool {
        guard let contents = ThunderstormAIAttachmentStore.pasteboardContents() else { return false }
        switch contents {
        case .files(let urls):
            session.attach(files: urls, onRefusal: { ThunderstormStatus.failure($0) })
        case .image(let data):
            session.attach(imageData: data, name: String(localized: "Pasted picture"), onRefusal: { ThunderstormStatus.failure($0) })
        }
        return true
    }

    func copyLastReply() {
        guard let reply = session.conversation.messages.last(where: { $0.role == .assistant && !$0.text.isEmpty }) else {
            ThunderstormStatus.neutral(String(localized: "No reply to copy yet."))
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(reply.text, forType: .string)
        ThunderstormStatus.success(String(localized: "Reply copied"))
    }

    func deleteChat() {
        let conversation = session.conversation
        guard !conversation.isEmpty else {
            newChat()
            return
        }
        ThunderstormAIHistory.shared.delete(conversation.id)
        newChat()
        ThunderstormStatus.success(String(localized: "Chat deleted"))
    }

    // MARK: Keys

    /// The composer's keys, before its field sees them: Return sends (⌥↵
    /// is a new line), Delete in an empty field takes off the last
    /// attachment, ↑ in an empty field brings back the last question.
    override func handleKey(_ event: NSEvent) -> Bool {
        if modelPopover.isPresented, let picker = modelPopover.picker, handlePickerKey(event, picker) {
            return true
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let isEmpty = session.draft.text.isEmpty
        switch event.keyCode {
        case 36 where modifiers.isEmpty, 76 where modifiers.isEmpty:
            performReturn()
            return true
        case 51 where modifiers.isEmpty && isEmpty:
            return session.removeLastAttachment()
        case 126 where modifiers.isEmpty && isEmpty:
            if let last = session.conversation.messages.last(where: { $0.role == .user })?.text, !last.isEmpty {
                session.draft.text = last
                return true
            }
            return false
        default:
            break
        }
        if modifiers == [.command], event.keyCode == 9 {
            return pasteAttachments()
        }
        return false
    }

    /// The model popover's keys while the launcher keeps the keyboard (a
    /// popover over a panel that stays key): ← → step the effort on the
    /// slider, Return opens the model list, and in the list ↑ ↓ (or ⌃N ⌃P)
    /// move and Return chooses. Anything else still reaches the composer.
    private func handlePickerKey(_ event: NSEvent, _ picker: ThunderstormAIModelPicker) -> Bool {
        if picker.showsModels {
            if ThunderstormKeyChord.nextRow.matches(event) {
                picker.move(by: 1)
                return true
            }
            if ThunderstormKeyChord.previousRow.matches(event) {
                picker.move(by: -1)
                return true
            }
        }
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        switch event.keyCode {
        case 125 where picker.showsModels:
            picker.move(by: 1)
        case 126 where picker.showsModels:
            picker.move(by: -1)
        case 123 where !picker.showsModels:
            picker.stepEffort(by: -1)
        case 124 where !picker.showsModels:
            picker.stepEffort(by: 1)
        case 36, 76:
            if picker.showsModels {
                picker.choose()
            } else {
                picker.showsModels = true
            }
        default:
            return false
        }
        return true
    }

    // MARK: Footer and ⌘K

    private var hasDraft: Bool {
        !session.draft.isBlank || !session.draftAttachments.isEmpty
    }

    override var primaryAction: ThunderstormMenuItem? {
        if session.pendingApproval != nil, !hasDraft {
            return ThunderstormMenuItem(id: "ai.allowOnce", title: String(localized: "Allow Once"), symbolName: "checkmark", shortcut: ["↵"]) { [weak self] in
                self?.session.answerApproval(.allowOnce)
            }
        }
        if session.isResponding, !hasDraft {
            // Return stops too (`handleKey`); the footer shows ⌘., which
            // stops whatever is typed.
            return stopItem
        }
        // While a reply is written, the follow-up waits for it to finish.
        guard hasDraft else { return nil }
        return ThunderstormMenuItem(id: "ai.send", title: String(localized: "Send"), symbolName: "arrow.up", shortcut: ["↵"]) { [weak self] in
            self?.submit()
        }
    }

    /// ⌘. stops a reply, as everywhere on the Mac, whatever Return does now.
    private var stopItem: ThunderstormMenuItem {
        ThunderstormMenuItem(id: "ai.stop", title: String(localized: "Stop"), symbolName: "stop.fill", chord: ThunderstormKeyChord(".", [.command])) { [weak self] in
            self?.session.stop()
        }
    }

    override var actionsTitle: String? {
        session.conversation.isEmpty ? String(localized: "AI Chat") : session.conversation.displayTitle
    }

    override var actions: [ThunderstormMenuItem] {
        var menu: [ThunderstormMenuItem] = []
        let primary = primaryAction
        if let primary { menu.append(primary) }
        if session.isResponding, primary?.id != stopItem.id {
            menu.append(stopItem)
        }
        if let approval = session.pendingApproval {
            menu.append(ThunderstormMenuItem(id: "ai.allowChat", title: String(localized: "Allow in This Chat"), symbolName: "checkmark.circle", chord: ThunderstormKeyChord(.returnKey, [.command])) { [weak self] in
                self?.session.answerApproval(.allowInChat)
            })
            menu.append(ThunderstormMenuItem(id: "ai.allowAlways", title: String(localized: "Always Allow “\(approval.toolName)”"), symbolName: "checkmark.seal", chord: ThunderstormKeyChord(.returnKey, [.command, .option])) { [weak self] in
                self?.session.answerApproval(.alwaysAllow)
            })
            menu.append(ThunderstormMenuItem(id: "ai.deny", title: String(localized: "Don't Allow"), symbolName: "nosign") { [weak self] in
                self?.session.answerApproval(.deny)
            })
        }

        menu.append(ThunderstormMenuItem(id: "ai.model", title: String(localized: "Choose Model…"), symbolName: "cpu", startsSection: true, chord: ThunderstormKeyChord("p", [.command])) { [weak self] in
            self?.chooseModel()
        })
        if session.canSearchWeb {
            let on = session.conversation.usesWebSearch
            menu.append(ThunderstormMenuItem(
                id: "ai.webSearch",
                title: on ? String(localized: "Stop Searching the Web") : String(localized: "Search the Web"),
                symbolName: "globe",
                chord: ThunderstormKeyChord("s", [.command, .shift])
            ) { [weak self] in
                self?.toggleWebSearch()
            })
        }

        menu.append(ThunderstormMenuItem(id: "ai.attachFile", title: String(localized: "Attach File…"), symbolName: "paperclip", startsSection: true, chord: ThunderstormKeyChord("a", [.command, .shift])) { [weak self] in
            self?.attachFiles()
        })
        menu.append(ThunderstormMenuItem(id: "ai.attachShelf", title: String(localized: "Attach Files from File Tray"), symbolName: "tray.full", chord: ThunderstormKeyChord("s", [.command, .option])) { [weak self] in
            self?.attachShelf()
        })
        menu.append(ThunderstormMenuItem(id: "ai.attachClipboard", title: String(localized: "Attach Clipboard"), symbolName: "doc.on.clipboard", chord: ThunderstormKeyChord("v", [.command, .shift])) { [weak self] in
            self?.attachClipboard()
        })
        if !session.draftAttachments.isEmpty {
            menu.append(ThunderstormMenuItem(id: "ai.removeAttachments", title: String(localized: "Remove Attachments"), symbolName: "paperclip.badge.ellipsis") { [weak self] in
                guard let self else { return }
                while self.session.removeLastAttachment() {}
            })
        }

        menu.append(ThunderstormMenuItem(id: "ai.new", title: String(localized: "New Chat"), symbolName: "square.and.pencil", startsSection: true, chord: ThunderstormKeyChord("n", [.command])) { [weak self] in
            self?.newChat()
        })
        menu.append(ThunderstormMenuItem(id: "ai.history", title: String(localized: "Chat History"), symbolName: "clock.arrow.circlepath", chord: ThunderstormKeyChord("y", [.command])) { [weak self] in
            self?.openHistory()
        })
        menu.append(ThunderstormMenuItem(id: "ai.window", title: String(localized: "Open in Window"), symbolName: "macwindow", chord: ThunderstormKeyChord("d", [.command])) { [weak self] in
            self?.openInWindow()
        })
        if !session.conversation.isEmpty {
            menu.append(ThunderstormMenuItem(id: "ai.copyReply", title: String(localized: "Copy Last Reply"), symbolName: "doc.on.doc", chord: ThunderstormKeyChord("c", [.command, .shift])) { [weak self] in
                self?.copyLastReply()
            })
            if !session.isResponding {
                menu.append(ThunderstormMenuItem(id: "ai.regenerate", title: String(localized: "Regenerate Reply"), symbolName: "arrow.clockwise", chord: ThunderstormKeyChord("r", [.command])) { [weak self] in
                    self?.session.regenerate(hint: .launcher)
                })
            }
            let pinned = session.conversation.isPinned
            // ⌘. is Stop while a reply is written.
            let pinChord = session.isResponding ? nil : ThunderstormKeyChord(".", [.command])
            menu.append(ThunderstormMenuItem(id: "ai.pin", title: pinned ? String(localized: "Unpin Chat") : String(localized: "Pin Chat"), symbolName: pinned ? "pin.slash" : "pin", chord: pinChord) { [weak self] in
                guard let self else { return }
                ThunderstormAIHistory.shared.setPinned(!pinned, self.session.id)
                self.objectWillChange.send()
            })
        }

        menu.append(ThunderstormMenuItem(id: "ai.settings", title: String(localized: "AI Settings…"), symbolName: "gearshape", startsSection: true) {
            ThunderstormAISettings.openSettings()
        })
        if !session.conversation.isEmpty {
            menu.append(ThunderstormMenuItem(id: "ai.delete", title: String(localized: "Delete Chat"), symbolName: "trash", chord: ThunderstormKeyChord("x", [.control]), isDestructive: true) { [weak self] in
                self?.deleteChat()
            })
        }
        menu.append(ThunderstormMenuItem(id: "ai.deleteAll", title: String(localized: "Delete All Chats…"), symbolName: "trash.slash", chord: ThunderstormKeyChord("x", [.control, .shift]), isDestructive: true) { [weak self] in
            ThunderstormAIChatCommands.confirmDeleteAll {
                self?.newChat()
            }
        })
        return menu
    }
}

// MARK: - The body

private struct ThunderstormAIChatScreenView: View {
    @ObservedObject var screen: ThunderstormAIChatScreen

    var body: some View {
        ThunderstormAIChatPanelContent(session: screen.session)
            .id(screen.session.id)
    }
}

private struct ThunderstormAIChatPanelContent: View {
    let session: ThunderstormAIChatSession
    /// What the empty state shows, changing only when it would: a
    /// streamed reply never redraws this view, only the transcript.
    @StateObject private var state: ThunderstormAIComposerState

    private typealias Style = ThunderstormStyle

    init(session: ThunderstormAIChatSession) {
        self.session = session
        _state = StateObject(wrappedValue: ThunderstormAIComposerState(session: session))
    }

    var body: some View {
        let snapshot = state.snapshot
        // The composer is the footer (`ThunderstormAIChatFooter`): the
        // transcript runs down to it and scrolls under its glass, its last
        // message kept clear of it by the footer's inset.
        Group {
            if snapshot.hasTranscript {
                ThunderstormAITranscript(session: session, fontSize: Style.scaled(13), horizontalPadding: Style.Gap.wide, bottomPadding: Style.Gap.loose)
            } else {
                emptyState(snapshot)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { providers in
            ThunderstormAIChatDrop.accept(providers, into: session) { ThunderstormStatus.failure($0) }
        }
    }

    private func emptyState(_ snapshot: ThunderstormAIComposerState.Snapshot) -> some View {
        VStack(spacing: Style.Gap.relaxed) {
            Spacer(minLength: 0)
            Image(systemName: "sparkles")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(Style.Ink.tertiary)
            if snapshot.isReady {
                Text(verbatim: snapshot.modelIsLocal
                    ? String(localized: "Answers come from \(snapshot.modelName ?? ""), on this Mac.")
                    : String(localized: "Answers come from \(snapshot.modelFullName ?? "")."))
                    .font(Style.Fonts.listTitle)
                    .foregroundStyle(Style.Ink.secondary)
                    .multilineTextAlignment(.center)
                Text(verbatim: String(localized: "Return sends · ⌘P model · ⌘K more"))
                    .font(Style.Fonts.listAccessory)
                    .foregroundStyle(Style.Ink.tertiary)
            } else {
                Text(verbatim: String(localized: "No model can answer yet."))
                    .font(Style.Fonts.listTitle)
                    .foregroundStyle(Style.Ink.secondary)
                Button(String(localized: "Open AI Settings")) {
                    ThunderstormAISettings.openSettings()
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, Style.Gap.wide)
    }
}

// MARK: - The footer

/// The chat's composer as the launcher's footer, spanning it at the insets
/// its controls kept. It follows the screen to the chat it shows.
private struct ThunderstormAIChatFooter: View {
    @ObservedObject var screen: ThunderstormAIChatScreen

    var body: some View {
        let session = screen.session
        ThunderstormAIComposer(
            session: session,
            placement: .launcher,
            actions: ThunderstormAIComposer.Actions(
                attachFile: { screen.attachFiles() },
                attachFileTray: { screen.attachShelf() },
                attachClipboard: { screen.attachClipboard() },
                toggleWebSearch: { screen.toggleWebSearch() },
                refuse: { ThunderstormStatus.failure($0) }
            ),
            modelPopover: screen.modelPopover,
            focusRequests: Self.focusRequests
        )
        .equatable()
        .id(session.id)
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { providers in
            ThunderstormAIChatDrop.accept(providers, into: session) { ThunderstormStatus.failure($0) }
        }
    }

    /// The launcher opened again, or a screen above this one went: the
    /// composer takes the keyboard back. Opens arrive as the palette's
    /// `presentations` signal, which sends nothing until the next open.
    private static var focusRequests: AnyPublisher<Void, Never> {
        let palette = ThunderstormWindowController.shared.palette
        return palette.$focusToken.dropFirst().map { _ in () }
            .merge(with: palette.presentations)
            .eraseToAnyPublisher()
    }
}

// MARK: - Dropping files

@MainActor
enum ThunderstormAIChatDrop {
    /// Files and pictures dropped on a chat become attachments. A refusal
    /// is said where the chat is (`onRefusal`): a pill in the launcher, a
    /// dialog over the chat window.
    static func accept(
        _ providers: [NSItemProvider],
        into session: ThunderstormAIChatSession,
        onRefusal: @escaping @MainActor (String) -> Void
    ) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        session.attach(files: [url], onRefusal: onRefusal)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in
                        session.attach(imageData: data, name: String(localized: "Dropped picture"), onRefusal: onRefusal)
                    }
                }
            }
        }
        return accepted
    }
}
