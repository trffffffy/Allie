import AllieKit
//
//  VelaAIChatScreen.swift
//  Droppy
//
//  AI chat inside the launcher: a Tab mode after root search, opened by Tab
//  (with typed text it becomes a new chat's first question, sent to the
//  quick-question model), by "AI Chat", by "Ask AI" at the end of a search,
//  and by ⌘K "Ask AI About This" on a row. The chat's composer
//  (`VelaAIComposer`) is the launcher's footer while the chat is up:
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
final class VelaAIChatScreen: VelaScreen {
    static let screenID = "ai.chat"

    @Published private(set) var session: VelaAIChatSession
    /// The composer's model popover, here so ⌘P, Escape and the arrows
    /// reach it from the launcher's keys.
    let modelPopover = VelaAIModelPopover()
    private var sessionObservers: Set<AnyCancellable> = []
    private var presentationObserver: AnyCancellable?
    private var pendingFirstMessage: String?

    /// `send`: a question to send as the screen opens (Tab with text, a
    /// fallback).
    init(session: VelaAIChatSession, send firstMessage: String? = nil) {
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
        presentationObserver = VelaWindowController.shared.palette.presentations
            .sink { [weak self] _ in self?.modelPopover.dismiss() }
    }

    /// The chat Tab or "AI Chat" opens: the last one, unless it went quiet
    /// longer than Settings allow.
    static func continuing() -> VelaAIChatScreen {
        VelaAIChatScreen(session: VelaAIChats.shared.sessionToContinue())
    }

    /// A new chat whose first question is `text`, on the quick-question model.
    static func quickQuestion(_ text: String) -> VelaAIChatScreen {
        VelaAIChatScreen(session: VelaAIChats.shared.newSession(model: VelaAI.quickModel), send: text)
    }

    func show(_ session: VelaAIChatSession) {
        guard session !== self.session else { return }
        // The popover's picker belongs to the chat it opened on.
        modelPopover.dismiss()
        self.session = session
        observe(session)
        refreshPlaceholder()
    }

    private func observe(_ session: VelaAIChatSession) {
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
        AnyView(VelaAIChatScreenView(screen: self))
    }

    /// The composer, in the footer's place.
    override func makeFooter() -> AnyView? {
        AnyView(VelaAIChatFooter(screen: self))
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
        VelaAIModelCatalog.shared.refreshStaleProviders()
        // After the launcher's opening animation, not during it.
        VelaMCPManager.shared.warmUpSoon()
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
            VelaStatus.failure(refusal)
        }
    }

    /// What is in the composer: sent, kept for when the reply finishes, or,
    /// with nothing typed, the reply stopped.
    func submit() {
        if let refusal = session.submitDraft(hint: .launcher, onRefusal: { VelaStatus.failure($0) }) {
            VelaStatus.failure(refusal)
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
        show(VelaAIChats.shared.newSession())
        VelaWindowController.shared.palette.requestFocus()
    }

    func toggleWebSearch() {
        let on = session.conversation.usesWebSearch
        session.setWebSearch(!on)
        VelaStatus.success(on ? String(localized: "Web search off for this chat") : String(localized: "Web search on for this chat"))
        objectWillChange.send()
    }

    /// ⌘P: the model popover on the composer's chip, or shut again.
    func chooseModel() {
        modelPopover.toggle(for: session)
    }

    func openHistory() {
        VelaWindowController.shared.palette.push(VelaAIHistoryScreen())
    }

    func openInWindow() {
        // The draft lives on the session, so it moves with the chat.
        let session = self.session
        VelaWindowController.shared.close()
        VelaAIChatWindowController.shared.show(session)
    }

    func attachFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .pdf, .text, .sourceCode, .json, .data]
        panel.prompt = String(localized: "Attach")
        let session = self.session
        VelaWindowController.shared.withLauncherBelowModalLevel {
            guard panel.runModal() == .OK else { return }
            session.attach(files: panel.urls, onRefusal: { VelaStatus.failure($0) })
        }
        VelaWindowController.shared.palette.requestFocus()
    }

    func attachShelf() {
        let urls = VelaAIAttachmentStore.shelfFileURLs
        guard !urls.isEmpty else {
            VelaStatus.neutral(String(localized: "The file tray is empty."))
            return
        }
        session.attach(files: urls, onRefusal: { VelaStatus.failure($0) })
    }

    func attachClipboard() {
        guard let source = VelaAIAttachmentStore.newestClipboardEntry() else {
            VelaStatus.neutral(String(localized: "Nothing on the clipboard to attach."))
            return
        }
        session.attach(source, onRefusal: { VelaStatus.failure($0) })
    }

    /// ⌘V with a picture or files on the pasteboard.
    private func pasteAttachments() -> Bool {
        guard let contents = VelaAIAttachmentStore.pasteboardContents() else { return false }
        switch contents {
        case .files(let urls):
            session.attach(files: urls, onRefusal: { VelaStatus.failure($0) })
        case .image(let data):
            session.attach(imageData: data, name: String(localized: "Pasted picture"), onRefusal: { VelaStatus.failure($0) })
        }
        return true
    }

    func copyLastReply() {
        guard let reply = session.conversation.messages.last(where: { $0.role == .assistant && !$0.text.isEmpty }) else {
            VelaStatus.neutral(String(localized: "No reply to copy yet."))
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(reply.text, forType: .string)
        VelaStatus.success(String(localized: "Reply copied"))
    }

    func deleteChat() {
        let conversation = session.conversation
        guard !conversation.isEmpty else {
            newChat()
            return
        }
        VelaAIHistory.shared.delete(conversation.id)
        newChat()
        VelaStatus.success(String(localized: "Chat deleted"))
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
    private func handlePickerKey(_ event: NSEvent, _ picker: VelaAIModelPicker) -> Bool {
        if picker.showsModels {
            if VelaKeyChord.nextRow.matches(event) {
                picker.move(by: 1)
                return true
            }
            if VelaKeyChord.previousRow.matches(event) {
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

    override var primaryAction: VelaMenuItem? {
        if session.pendingApproval != nil, !hasDraft {
            return VelaMenuItem(id: "ai.allowOnce", title: String(localized: "Allow Once"), symbolName: "checkmark", shortcut: ["↵"]) { [weak self] in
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
        return VelaMenuItem(id: "ai.send", title: String(localized: "Send"), symbolName: "arrow.up", shortcut: ["↵"]) { [weak self] in
            self?.submit()
        }
    }

    /// ⌘. stops a reply, as everywhere on the Mac, whatever Return does now.
    private var stopItem: VelaMenuItem {
        VelaMenuItem(id: "ai.stop", title: String(localized: "Stop"), symbolName: "stop.fill", chord: VelaKeyChord(".", [.command])) { [weak self] in
            self?.session.stop()
        }
    }

    override var actionsTitle: String? {
        session.conversation.isEmpty ? String(localized: "AI Chat") : session.conversation.displayTitle
    }

    override var actions: [VelaMenuItem] {
        var menu: [VelaMenuItem] = []
        let primary = primaryAction
        if let primary { menu.append(primary) }
        if session.isResponding, primary?.id != stopItem.id {
            menu.append(stopItem)
        }
        if let approval = session.pendingApproval {
            menu.append(VelaMenuItem(id: "ai.allowChat", title: String(localized: "Allow in This Chat"), symbolName: "checkmark.circle", chord: VelaKeyChord(.returnKey, [.command])) { [weak self] in
                self?.session.answerApproval(.allowInChat)
            })
            menu.append(VelaMenuItem(id: "ai.allowAlways", title: String(localized: "Always Allow “\(approval.toolName)”"), symbolName: "checkmark.seal", chord: VelaKeyChord(.returnKey, [.command, .option])) { [weak self] in
                self?.session.answerApproval(.alwaysAllow)
            })
            menu.append(VelaMenuItem(id: "ai.deny", title: String(localized: "Don't Allow"), symbolName: "nosign") { [weak self] in
                self?.session.answerApproval(.deny)
            })
        }

        menu.append(VelaMenuItem(id: "ai.model", title: String(localized: "Choose Model…"), symbolName: "cpu", startsSection: true, chord: VelaKeyChord("p", [.command])) { [weak self] in
            self?.chooseModel()
        })
        if session.canSearchWeb {
            let on = session.conversation.usesWebSearch
            menu.append(VelaMenuItem(
                id: "ai.webSearch",
                title: on ? String(localized: "Stop Searching the Web") : String(localized: "Search the Web"),
                symbolName: "globe",
                chord: VelaKeyChord("s", [.command, .shift])
            ) { [weak self] in
                self?.toggleWebSearch()
            })
        }

        menu.append(VelaMenuItem(id: "ai.attachFile", title: String(localized: "Attach File…"), symbolName: "paperclip", startsSection: true, chord: VelaKeyChord("a", [.command, .shift])) { [weak self] in
            self?.attachFiles()
        })
        menu.append(VelaMenuItem(id: "ai.attachShelf", title: String(localized: "Attach Files from File Tray"), symbolName: "tray.full", chord: VelaKeyChord("s", [.command, .option])) { [weak self] in
            self?.attachShelf()
        })
        menu.append(VelaMenuItem(id: "ai.attachClipboard", title: String(localized: "Attach Clipboard"), symbolName: "doc.on.clipboard", chord: VelaKeyChord("v", [.command, .shift])) { [weak self] in
            self?.attachClipboard()
        })
        if !session.draftAttachments.isEmpty {
            menu.append(VelaMenuItem(id: "ai.removeAttachments", title: String(localized: "Remove Attachments"), symbolName: "paperclip.badge.ellipsis") { [weak self] in
                guard let self else { return }
                while self.session.removeLastAttachment() {}
            })
        }

        menu.append(VelaMenuItem(id: "ai.new", title: String(localized: "New Chat"), symbolName: "square.and.pencil", startsSection: true, chord: VelaKeyChord("n", [.command])) { [weak self] in
            self?.newChat()
        })
        menu.append(VelaMenuItem(id: "ai.history", title: String(localized: "Chat History"), symbolName: "clock.arrow.circlepath", chord: VelaKeyChord("y", [.command])) { [weak self] in
            self?.openHistory()
        })
        menu.append(VelaMenuItem(id: "ai.window", title: String(localized: "Open in Window"), symbolName: "macwindow", chord: VelaKeyChord("d", [.command])) { [weak self] in
            self?.openInWindow()
        })
        if !session.conversation.isEmpty {
            menu.append(VelaMenuItem(id: "ai.copyReply", title: String(localized: "Copy Last Reply"), symbolName: "doc.on.doc", chord: VelaKeyChord("c", [.command, .shift])) { [weak self] in
                self?.copyLastReply()
            })
            if !session.isResponding {
                menu.append(VelaMenuItem(id: "ai.regenerate", title: String(localized: "Regenerate Reply"), symbolName: "arrow.clockwise", chord: VelaKeyChord("r", [.command])) { [weak self] in
                    self?.session.regenerate(hint: .launcher)
                })
            }
            let pinned = session.conversation.isPinned
            // ⌘. is Stop while a reply is written.
            let pinChord = session.isResponding ? nil : VelaKeyChord(".", [.command])
            menu.append(VelaMenuItem(id: "ai.pin", title: pinned ? String(localized: "Unpin Chat") : String(localized: "Pin Chat"), symbolName: pinned ? "pin.slash" : "pin", chord: pinChord) { [weak self] in
                guard let self else { return }
                VelaAIHistory.shared.setPinned(!pinned, self.session.id)
                self.objectWillChange.send()
            })
        }

        menu.append(VelaMenuItem(id: "ai.settings", title: String(localized: "AI Settings…"), symbolName: "gearshape", startsSection: true) {
            VelaAISettings.openSettings()
        })
        if !session.conversation.isEmpty {
            menu.append(VelaMenuItem(id: "ai.delete", title: String(localized: "Delete Chat"), symbolName: "trash", chord: VelaKeyChord("x", [.control]), isDestructive: true) { [weak self] in
                self?.deleteChat()
            })
        }
        menu.append(VelaMenuItem(id: "ai.deleteAll", title: String(localized: "Delete All Chats…"), symbolName: "trash.slash", chord: VelaKeyChord("x", [.control, .shift]), isDestructive: true) { [weak self] in
            VelaAIChatCommands.confirmDeleteAll {
                self?.newChat()
            }
        })
        return menu
    }
}

// MARK: - The body

private struct VelaAIChatScreenView: View {
    @ObservedObject var screen: VelaAIChatScreen

    var body: some View {
        VelaAIChatPanelContent(session: screen.session)
            .id(screen.session.id)
    }
}

private struct VelaAIChatPanelContent: View {
    let session: VelaAIChatSession
    /// What the empty state shows, changing only when it would: a
    /// streamed reply never redraws this view, only the transcript.
    @StateObject private var state: VelaAIComposerState

    private typealias Style = VelaStyle

    init(session: VelaAIChatSession) {
        self.session = session
        _state = StateObject(wrappedValue: VelaAIComposerState(session: session))
    }

    var body: some View {
        let snapshot = state.snapshot
        // The composer is the footer (`VelaAIChatFooter`): the
        // transcript runs down to it and scrolls under its glass, its last
        // message kept clear of it by the footer's inset.
        Group {
            if snapshot.hasTranscript {
                VelaAITranscript(session: session, fontSize: Style.scaled(13), horizontalPadding: Style.Gap.wide, bottomPadding: Style.Gap.loose)
            } else {
                emptyState(snapshot)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { providers in
            VelaAIChatDrop.accept(providers, into: session) { VelaStatus.failure($0) }
        }
    }

    private func emptyState(_ snapshot: VelaAIComposerState.Snapshot) -> some View {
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
                    VelaAISettings.openSettings()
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
private struct VelaAIChatFooter: View {
    @ObservedObject var screen: VelaAIChatScreen

    var body: some View {
        let session = screen.session
        VelaAIComposer(
            session: session,
            placement: .launcher,
            actions: VelaAIComposer.Actions(
                attachFile: { screen.attachFiles() },
                attachFileTray: { screen.attachShelf() },
                attachClipboard: { screen.attachClipboard() },
                toggleWebSearch: { screen.toggleWebSearch() },
                refuse: { VelaStatus.failure($0) }
            ),
            modelPopover: screen.modelPopover,
            focusRequests: Self.focusRequests
        )
        .equatable()
        .id(session.id)
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { providers in
            VelaAIChatDrop.accept(providers, into: session) { VelaStatus.failure($0) }
        }
    }

    /// The launcher opened again, or a screen above this one went: the
    /// composer takes the keyboard back. Opens arrive as the palette's
    /// `presentations` signal, which sends nothing until the next open.
    private static var focusRequests: AnyPublisher<Void, Never> {
        let palette = VelaWindowController.shared.palette
        return palette.$focusToken.dropFirst().map { _ in () }
            .merge(with: palette.presentations)
            .eraseToAnyPublisher()
    }
}

// MARK: - Dropping files

@MainActor
enum VelaAIChatDrop {
    /// Files and pictures dropped on a chat become attachments. A refusal
    /// is said where the chat is (`onRefusal`): a pill in the launcher, a
    /// dialog over the chat window.
    static func accept(
        _ providers: [NSItemProvider],
        into session: VelaAIChatSession,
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
