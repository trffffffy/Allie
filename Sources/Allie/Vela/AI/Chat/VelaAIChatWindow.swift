import DroppyKit
//
//  ThunderstormAIChatWindow.swift
//  Droppy
//
//  The chat window: the same chats as the launcher's AI Chat, in a window of
//  their own with the conversation list in a sidebar (pinned, then by day,
//  searchable). It opens from ⌘K "Open in Window" in a chat, the "AI Chat
//  Window" command or its hotkey, and remembers its size and place. A reply
//  streaming in the launcher carries on here, and the other way round.
//
//  The composer (`ThunderstormAIComposer`) floats over the bottom of the
//  transcript in Liquid Glass, and both share one centred column.
//
//  Keys: ↵ sends (⌥↵ starts a new line), and while a reply is written
//  keeps a typed follow-up for when it finishes or, with nothing typed,
//  stops it; ⌘. stops it too. ⌘N new chat, ⌘V pastes a picture or files as
//  attachments (text, also from Word or Numbers, pastes as text), ⌃X
//  deletes the chat, ⌃⇧X deletes every chat but the pinned ones (asked
//  first), ⌘W closes the window.
//

import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ThunderstormAIChatWindowModel: ObservableObject {
    @Published var session: ThunderstormAIChatSession?
    @Published var selection: UUID? {
        didSet {
            guard selection != oldValue, let selection, selection != session?.id,
                  let chosen = ThunderstormAIChats.shared.session(for: selection) else { return }
            session = chosen
        }
    }
    private var observer: AnyCancellable?

    init() {
        // A chat sent for the first time joins the list, selected.
        observer = ThunderstormAIHistory.shared.$summaries
            .receive(on: DispatchQueue.main)
            .sink { [weak self] conversations in
                guard let self else { return }
                if self.session?.isDiscarded == true {
                    self.newChat()
                    return
                }
                guard let id = self.session?.id, self.selection != id,
                      conversations.contains(where: { $0.id == id }) else { return }
                self.selection = id
            }
    }

    func show(_ session: ThunderstormAIChatSession) {
        self.session = session
        selection = session.conversation.isEmpty ? nil : session.id
    }

    func newChat() {
        show(ThunderstormAIChats.shared.newSession())
    }
}

@MainActor
final class ThunderstormAIChatWindowController {
    static let shared = ThunderstormAIChatWindowController()

    static let frameAutosaveName = "ThunderstormAIChatWindow"

    let model = ThunderstormAIChatWindowModel()
    private var window: ThunderstormAIChatNSWindow?
    /// A sidebar search keeps its own paste command. Only the chat's native
    /// field may turn files and pictures on the clipboard into attachments.
    var composerHasFocus = false

    private init() {}

    var isVisible: Bool { window?.isVisible == true }

    func isShowing(_ session: ThunderstormAIChatSession) -> Bool {
        guard let window, window.isVisible, !window.isMiniaturized else { return false }
        return model.session === session
    }

    /// The window on `session`.
    func show(_ session: ThunderstormAIChatSession) {
        model.show(session)
        present()
    }

    /// The window on the chat Tab would open in the launcher.
    func showContinuing() {
        if model.session == nil {
            model.show(ThunderstormAIChats.shared.sessionToContinue())
        }
        present()
    }

    func toggle() {
        if let window, window.isVisible, window.isKeyWindow, NSApp.isActive {
            window.orderOut(nil)
        } else {
            showContinuing()
        }
    }

    private func present() {
        let window = ensureWindow()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        ThunderstormAIModelCatalog.shared.refreshStaleProviders()
        // Once the window is up, not while it opens.
        ThunderstormMCPManager.shared.warmUpSoon()
    }

    private func ensureWindow() -> ThunderstormAIChatNSWindow {
        if let window { return window }
        let root = ThunderstormAIChatWindowView(model: model)
        let hosting = NSHostingController(rootView: root)
        hosting.sceneBridgingOptions = [.toolbars, .title]
        let window = ThunderstormAIChatNSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hosting
        window.title = String(localized: "AI Chat")
        window.applyDroppySurfaceRole(.floating)
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 380)
        window.collectionBehavior = [.fullScreenPrimary, .moveToActiveSpace]
        window.onPaste = { [weak self] in self?.pasteAttachments() ?? false }
        if !window.setFrameUsingName(Self.frameAutosaveName) {
            window.center()
        }
        window.setFrameAutosaveName(Self.frameAutosaveName)
        self.window = window
        return window
    }

    /// ⌘V with a picture or files on the pasteboard.
    private func pasteAttachments() -> Bool {
        guard composerHasFocus, let session = model.session,
              let contents = ThunderstormAIAttachmentStore.pasteboardContents() else { return false }
        switch contents {
        case .files(let urls):
            session.attach(files: urls, onRefusal: { ThunderstormAIChatWindowController.refuse($0) })
        case .image(let data):
            session.attach(imageData: data, name: String(localized: "Pasted picture"), onRefusal: { ThunderstormAIChatWindowController.refuse($0) })
        }
        return true
    }

    /// A refusal, said in a glass dialog over the window. The title says
    /// what could not be done: attaching (the default) or sending.
    static func refuse(_ message: String, title: String = String(localized: "Cannot attach this")) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK"))
        DroppyNativeAlert.present(alert, for: shared.window) { _ in }
    }

    /// A message that could not be sent.
    static func refuseSending(_ message: String) {
        refuse(message, title: String(localized: "Cannot send this"))
    }
}

/// Handles ⌘V for attachments and ⌘W before the text field sees them.
final class ThunderstormAIChatNSWindow: NSWindow {
    var onPaste: (() -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if modifiers == [.command] {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "v":
                    if onPaste?() == true { return }
                case "w":
                    performClose(nil)
                    return
                default:
                    break
                }
            }
        }
        super.sendEvent(event)
    }
}

// MARK: - The view

private struct ThunderstormAIChatWindowView: View {
    @ObservedObject var model: ThunderstormAIChatWindowModel
    @ObservedObject private var history = ThunderstormAIHistory.shared
    @State private var search = ""

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } detail: {
            if let session = model.session {
                ThunderstormAIChatWindowDetail(session: session)
                    .id(session.id)
            } else {
                Text(verbatim: String(localized: "Choose a chat, or start a new one."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    model.newChat()
                } label: {
                    Label(String(localized: "New Chat"), systemImage: "square.and.pencil")
                }
                .keyboardShortcut("n", modifiers: .command)
                .help(String(localized: "New chat (⌘N)"))
            }
        }
        .background {
            // Keys with no button of their own.
            Group {
                Button(action: deleteSelected) { EmptyView() }
                    .keyboardShortcut("x", modifiers: .control)
                Button {
                    ThunderstormAIChatCommands.confirmDeleteAll { model.newChat() }
                } label: {
                    EmptyView()
                }
                .keyboardShortcut("x", modifiers: [.control, .shift])
            }
            .opacity(0)
            .accessibilityHidden(true)
        }
    }

    private var sidebar: some View {
        List(selection: $model.selection) {
            ForEach(history.sections(matching: search)) { section in
                Section(section.title) {
                    ForEach(section.conversations) { conversation in
                        HStack(spacing: 6) {
                            if conversation.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                            Text(verbatim: conversation.displayTitle)
                                .lineLimit(1)
                        }
                        .tag(conversation.id)
                        .contextMenu { contextMenu(for: conversation) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $search, placement: .sidebar, prompt: Text(verbatim: String(localized: "Search chats…")))
        .overlay {
            if history.summaries.isEmpty {
                Text(verbatim: String(localized: "No chats yet."))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for conversation: ThunderstormAIConversationSummary) -> some View {
        Button(conversation.isPinned ? String(localized: "Unpin Chat") : String(localized: "Pin Chat")) {
            ThunderstormAIHistory.shared.setPinned(!conversation.isPinned, conversation.id)
        }
        Button(String(localized: "Rename…")) {
            ThunderstormAIChatCommands.rename(conversation)
        }
        Divider()
        Button(String(localized: "Delete Chat"), role: .destructive) {
            delete(conversation.id)
        }
    }

    private func deleteSelected() {
        guard let id = model.selection ?? model.session?.id else { return }
        delete(id)
    }

    private func delete(_ id: UUID) {
        let wasOpen = model.session?.id == id
        ThunderstormAIHistory.shared.delete(id)
        if wasOpen { model.newChat() }
    }
}

private struct ThunderstormAIChatWindowDetail: View {
    let session: ThunderstormAIChatSession
    /// What the title, the toolbar and the empty state show. It changes
    /// only when one of them would, never per streamed word.
    @StateObject private var state: ThunderstormAIComposerState

    init(session: ThunderstormAIChatSession) {
        self.session = session
        _state = StateObject(wrappedValue: ThunderstormAIComposerState(session: session))
    }

    /// The column the transcript and the composer share, as in Droppy Code.
    private static let columnWidth: CGFloat = 820

    var body: some View {
        let snapshot = state.snapshot
        conversation(snapshot)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            // The composer floats over the transcript, which scrolls under
            // its glass, and both centre on the same column.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ThunderstormAIComposer(
                    session: session,
                    placement: .window,
                    actions: ThunderstormAIComposer.Actions(
                        attachFile: attachFiles,
                        attachFileTray: attachFileTray,
                        attachClipboard: attachClipboard,
                        toggleWebSearch: nil,
                        refuse: { ThunderstormAIChatWindowController.refuseSending($0) }
                    ),
                    onFocusChange: { focused in
                        ThunderstormAIChatWindowController.shared.composerHasFocus = focused
                    }
                )
                .equatable()
                .frame(maxWidth: Self.columnWidth)
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle(snapshot.title)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if snapshot.canSearchWeb {
                        Toggle(isOn: Binding(get: { session.conversation.usesWebSearch }, set: { session.setWebSearch($0) })) {
                            Label(String(localized: "Search the Web"), systemImage: "globe")
                        }
                        .help(String(localized: "Let the model search the web in this chat"))
                    }
                }
            }
            .background {
                // ⌘. stops a reply, as everywhere on the Mac.
                Button(action: { session.stop() }) { EmptyView() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!snapshot.isResponding)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
            .onDrop(of: [.fileURL, .image], isTargeted: nil) { providers in
                ThunderstormAIChatDrop.accept(providers, into: session) { ThunderstormAIChatWindowController.refuse($0) }
            }
            .onDisappear {
                ThunderstormAIChatWindowController.shared.composerHasFocus = false
            }
    }

    @ViewBuilder
    private func conversation(_ snapshot: ThunderstormAIComposerState.Snapshot) -> some View {
        if !snapshot.hasTranscript {
            VStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 30))
                    .foregroundStyle(.tertiary)
                Text(verbatim: snapshot.isReady
                    ? (snapshot.modelFullName.map { String(localized: "Answers come from \($0).") } ?? "")
                    : String(localized: "No model can answer yet."))
                    .foregroundStyle(.secondary)
                if !snapshot.isReady {
                    Button(String(localized: "Open AI Settings")) { ThunderstormAISettings.openSettings() }
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
        } else {
            ThunderstormAITranscript(
                session: session,
                fontSize: 14,
                horizontalPadding: 20,
                bottomPadding: 16,
                maxContentWidth: Self.columnWidth
            )
        }
    }

    private func attachFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = String(localized: "Attach")
        guard panel.runModal() == .OK else { return }
        session.attach(files: panel.urls, onRefusal: { ThunderstormAIChatWindowController.refuse($0) })
    }

    private func attachFileTray() {
        let urls = ThunderstormAIAttachmentStore.shelfFileURLs
        if urls.isEmpty {
            ThunderstormAIChatWindowController.refuse(String(localized: "The file tray is empty."))
        } else {
            session.attach(files: urls, onRefusal: { ThunderstormAIChatWindowController.refuse($0) })
        }
    }

    private func attachClipboard() {
        if let source = ThunderstormAIAttachmentStore.newestClipboardEntry() {
            session.attach(source, onRefusal: { ThunderstormAIChatWindowController.refuse($0) })
        } else {
            ThunderstormAIChatWindowController.refuse(String(localized: "Nothing on the clipboard to attach."))
        }
    }
}
