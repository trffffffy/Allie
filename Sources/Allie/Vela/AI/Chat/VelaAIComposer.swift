import DroppyKit
//
//  ThunderstormAIComposer.swift
//  Droppy
//
//  A chat's composer, the same view in the chat window and in the launcher,
//  after Droppy Code's: one pill with the text column on the left (a kept
//  follow-up and the attachments above the text) and, on its bottom line,
//  the attach button, the model and effort chip and the send button, a white
//  arrow on a tinted circle that turns into stop while a reply is written.
//
//  In the window the pill is Liquid Glass over the transcript. In the
//  launcher it is the launcher's footer, one full-width capsule in the
//  place of its bottom controls and wearing their frosted glass, exactly the
//  menu circle's, at the circle's height while it holds one line.
//
//  Typing reaches the field alone. The pill reads what it shows from a
//  small snapshot (`ThunderstormAIComposerState`) that changes only when
//  something it draws does, so a streamed reply never redraws it.
//

import AppKit
import Combine
import SwiftUI

/// What the composer draws, taken from its chat whenever the chat, the
/// models or the tools change, and published only when it differs.
@MainActor
final class ThunderstormAIComposerState: ObservableObject {
    struct Snapshot: Equatable {
        var isReady = false
        var isResponding = false
        var isNewChat = true
        /// Something to show above the composer: a message, or a reply
        /// being written.
        var hasTranscript = false
        var title = ""
        var attachments: [ThunderstormAIAttachment] = []
        var isAttaching = false
        var queued: String?
        var modelID: String?
        var modelName: String?
        var model: ThunderstormAIModel?
        var fastMode = false
        var modelFullName: String?
        var modelIsLocal = false
        var efforts: [ThunderstormAIReasoningEffort] = []
        var effort: ThunderstormAIReasoningEffort = .automatic
        var canSearchWeb = false
        var usesWebSearch = false
        var isStartingTools = false
    }

    @Published private(set) var snapshot = Snapshot()
    private weak var session: ThunderstormAIChatSession?
    private var observers: Set<AnyCancellable> = []
    private var refreshScheduled = false

    init(session: ThunderstormAIChatSession) {
        self.session = session
        snapshot = Self.snapshot(of: session)
        let changes: [AnyPublisher<Void, Never>] = [
            session.objectWillChange.eraseToAnyPublisher(),
            session.draft.$queued.map { _ in () }.eraseToAnyPublisher(),
            ThunderstormAIModelCatalog.shared.objectWillChange.eraseToAnyPublisher(),
            ThunderstormAISettings.shared.objectWillChange.eraseToAnyPublisher(),
            ThunderstormAICommandLineTools.shared.objectWillChange.eraseToAnyPublisher(),
            ThunderstormMCPManager.shared.objectWillChange.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(changes)
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &observers)
    }

    /// Changes arrive before they land, and many at a time while a reply
    /// streams: one look per run loop turn, after them.
    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            withMainThreadIsolation {
                guard let self else { return }
                self.refreshScheduled = false
                guard let session = self.session else { return }
                let next = Self.snapshot(of: session)
                if next != self.snapshot { self.snapshot = next }
            }
        }
    }

    private static func snapshot(of session: ThunderstormAIChatSession) -> Snapshot {
        let model = session.model
        var snapshot = Snapshot()
        snapshot.isReady = ThunderstormAI.isEnabled && model != nil
        snapshot.isResponding = session.isResponding
        snapshot.isNewChat = session.conversation.isEmpty
        snapshot.hasTranscript = !session.conversation.messages.isEmpty || session.live != nil
        snapshot.title = session.conversation.isEmpty ? String(localized: "New Chat") : session.conversation.displayTitle
        snapshot.attachments = session.draftAttachments
        snapshot.isAttaching = session.isAttaching
        snapshot.queued = session.draft.queued
        snapshot.modelID = model?.id
        snapshot.modelName = model?.chipName
        snapshot.model = model
        snapshot.fastMode = session.fastMode
        snapshot.modelFullName = model?.fullName
        snapshot.modelIsLocal = model?.isLocal ?? false
        snapshot.efforts = model?.reasoningEfforts ?? []
        snapshot.effort = session.reasoningEffort
        snapshot.canSearchWeb = session.canSearchWeb
        snapshot.usesWebSearch = session.conversation.usesWebSearch
        snapshot.isStartingTools = (model?.capabilities.contains(.tools) ?? false) && ThunderstormMCPManager.shared.isStartingTools
        return snapshot
    }
}

/// Equatable on its chat and its place: the closures it is handed do the
/// same thing for the same chat, so a parent that redraws (a window title,
/// a toolbar) never redraws the pill. Its own state still redraws it.
struct ThunderstormAIComposer: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.session === rhs.session && lhs.placement == rhs.placement && lhs.modelPopover === rhs.modelPopover
    }

    enum Placement {
        /// The chat window: Liquid Glass, 14 point text.
        case window
        /// The launcher's footer: the footer controls' frosted glass, the
        /// launcher's own type size.
        case launcher
    }

    /// What the composer's buttons do where it is.
    struct Actions {
        var attachFile: @MainActor () -> Void
        var attachFileTray: @MainActor () -> Void
        var attachClipboard: @MainActor () -> Void
        var toggleWebSearch: (@MainActor () -> Void)?
        /// Why something could not be sent or attached, said there.
        var refuse: @MainActor (String) -> Void
    }

    let session: ThunderstormAIChatSession
    let placement: Placement
    let actions: Actions
    /// The model popover when something besides the chip opens and closes
    /// it (the launcher's ⌘P and Escape); nil keeps one of the composer's own.
    var modelPopover: ThunderstormAIModelPopover?
    /// Takes the keyboard back whenever this fires (the launcher opened
    /// again, a screen above it went).
    var focusRequests: AnyPublisher<Void, Never>?
    var onFocusChange: ((Bool) -> Void)?

    @StateObject private var state: ThunderstormAIComposerState
    @StateObject private var ownModelPopover = ThunderstormAIModelPopover()
    @FocusState private var isFocused: Bool
    @State private var showsAttachMenu = false
    @State private var naturalModelWidth: CGFloat?
    @State private var lockedModelWidth: CGFloat?

    init(
        session: ThunderstormAIChatSession,
        placement: Placement,
        actions: Actions,
        modelPopover: ThunderstormAIModelPopover? = nil,
        focusRequests: AnyPublisher<Void, Never>? = nil,
        onFocusChange: ((Bool) -> Void)? = nil
    ) {
        self.session = session
        self.placement = placement
        self.actions = actions
        self.modelPopover = modelPopover
        self.focusRequests = focusRequests
        self.onFocusChange = onFocusChange
        _state = StateObject(wrappedValue: ThunderstormAIComposerState(session: session))
    }

    private var fontSize: CGFloat {
        placement == .window ? 14 : ThunderstormStyle.scaled(13)
    }

    /// A length at the composer's size: in the launcher it follows the
    /// launcher's size (Settings, Thunderstorm, General), in the
    /// window it stays as Droppy Code draws it.
    private func metric(_ value: CGFloat) -> CGFloat {
        placement == .window ? value : ThunderstormStyle.scaled(value)
    }

    private var sendDiameter: CGFloat { metric(28) }

    /// In the launcher one line is as tall as the menu circle the footer
    /// had, with the send button concentric in the capsule's end.
    private var insets: EdgeInsets {
        switch placement {
        case .window:
            return EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 8)
        case .launcher:
            let ring = (ThunderstormStyle.Metric.footerCircle - sendDiameter) / 2
            return EdgeInsets(top: ring, leading: metric(14), bottom: ring, trailing: ring)
        }
    }

    /// A capsule while it holds one line; taller, its ends keep that radius.
    private var cornerRadius: CGFloat {
        placement == .window ? 22 : ThunderstormStyle.Metric.footerCircle / 2
    }

    private var hint: ThunderstormAIModelSwitchHint {
        placement == .window ? .chatWindow : .launcher
    }

    var body: some View {
        let snapshot = state.snapshot
        // The controls sit on the pill's bottom line, so they stay put while
        // the text grows upward.
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                if let queued = snapshot.queued {
                    queuedNote(queued)
                        .padding(.bottom, 8)
                }
                if !snapshot.attachments.isEmpty || snapshot.isAttaching {
                    HStack(spacing: 6) {
                        ThunderstormAIAttachmentStrip(attachments: snapshot.attachments, fontSize: fontSize - 1) { id in
                            session.removeAttachment(id)
                        }
                        if snapshot.isAttaching { ProgressView().controlSize(.small) }
                    }
                    .padding(.bottom, 8)
                }
                ThunderstormAIComposerField(
                    draft: session.draft,
                    placeholder: placeholder(snapshot),
                    fontSize: fontSize,
                    minHeight: metric(20),
                    // The launcher's own ink and caret, as its search field
                    // had; the window keeps the system's.
                    ink: placement == .launcher ? ThunderstormStyle.Ink.primary : nil,
                    isFocused: $isFocused,
                    onSubmit: submit,
                    onDeleteWhenEmpty: { session.removeLastAttachment() }
                )
            }
            // One line of text is as tall as the send button.
            .padding(.vertical, metric(4))

            controls(snapshot)
        }
        .padding(insets)
        .modifier(ThunderstormAIComposerSurface(placement: placement, cornerRadius: cornerRadius))
        // The surface that shows the composer starts the chat's tools
        // (`ThunderstormMCPManager.warmUpSoon`), once it has finished opening.
        .onAppear { requestFocus() }
        .onReceive(focusRequests ?? Empty().eraseToAnyPublisher()) { _ in requestFocus() }
        .onChange(of: isFocused) { _, focused in onFocusChange?(focused) }
    }

    private func placeholder(_ snapshot: ThunderstormAIComposerState.Snapshot) -> String {
        if !snapshot.isReady { return String(localized: "Add a model in Settings to chat") }
        if snapshot.isResponding { return String(localized: "Return stops the reply") }
        return snapshot.isNewChat ? String(localized: "Ask anything…") : String(localized: "Ask a follow-up…")
    }

    private func submit() {
        if let refusal = session.submitDraft(hint: hint, onRefusal: actions.refuse) {
            actions.refuse(refusal)
        }
    }

    /// SwiftUI can hand the keyboard elsewhere as the surface opens; asking
    /// again a moment later lands it here once that settles. The last ask
    /// comes after the launcher's own last focus pass on its search field
    /// (about 390 ms after it opens), which would otherwise have the final
    /// word even while that field is stepped aside.
    private func requestFocus() {
        Task { @MainActor in
            isFocused = true
            for delay in [40, 140, 140, 150] {
                try? await Task.sleep(for: .milliseconds(delay))
                if !isFocused { isFocused = true }
            }
        }
    }

    // MARK: A kept follow-up

    private func queuedNote(_ queued: String) -> some View {
        Button {
            session.unqueue()
            isFocused = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "clock")
                    .font(.system(size: fontSize - 3, weight: .semibold))
                Text(verbatim: String(localized: "Sends when the reply finishes"))
                    .font(.system(size: fontSize - 2, weight: .medium))
                if !queued.isEmpty {
                    Text(verbatim: queued.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: fontSize - 2))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .foregroundStyle(.secondary)
        }
        .buttonStyle(ThunderstormAIComposerChipStyle())
        .focusable(false)
        .help(String(localized: "Edit it before it sends"))
    }

    // MARK: Controls

    private func controls(_ snapshot: ThunderstormAIComposerState.Snapshot) -> some View {
        HStack(spacing: 2) {
            attachControl
            if placement == .launcher, snapshot.canSearchWeb, let toggle = actions.toggleWebSearch {
                Button(action: toggle) {
                    Image(systemName: "globe")
                        .font(.system(size: fontSize - 2, weight: .semibold))
                }
                .buttonStyle(ThunderstormAIComposerChipStyle(isActive: snapshot.usesWebSearch))
                .focusable(false)
                .help(snapshot.usesWebSearch ? String(localized: "Stop Searching the Web") : String(localized: "Search the Web"))
                .accessibilityLabel(Text(verbatim: snapshot.usesWebSearch ? String(localized: "Stop Searching the Web") : String(localized: "Search the Web")))
            }
            if snapshot.isStartingTools {
                ProgressView()
                    .controlSize(.mini)
                    .padding(.horizontal, 4)
                    .help(String(localized: "Starting tools…"))
                    .accessibilityLabel(Text(verbatim: String(localized: "Starting tools…")))
            }
            modelChip(snapshot)
            ThunderstormAIComposerSendButton(
                draft: session.draft,
                isResponding: snapshot.isResponding,
                hasAttachments: !snapshot.attachments.isEmpty,
                isAttaching: snapshot.isAttaching,
                diameter: sendDiameter,
                glyphSize: metric(12),
                send: submit,
                stop: { session.stop() }
            )
        }
        .fixedSize()
    }

    @ViewBuilder
    private var attachControl: some View {
        switch placement {
        case .window:
            Button {
                showsAttachMenu.toggle()
            } label: {
                Image(systemName: "paperclip")
                    .font(.system(size: fontSize - 2, weight: .semibold))
            }
            .buttonStyle(ThunderstormAIComposerChipStyle(isActive: showsAttachMenu))
            .focusable(false)
            .help(String(localized: "Attach"))
            .accessibilityLabel(Text(verbatim: String(localized: "Attach")))
            .popover(isPresented: $showsAttachMenu, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    attachRow(String(localized: "Attach File…"), symbol: "doc", action: actions.attachFile)
                    attachRow(String(localized: "Attach Files from File Tray"), symbol: "tray.full", action: actions.attachFileTray)
                    attachRow(String(localized: "Attach Clipboard"), symbol: "doc.on.clipboard", action: actions.attachClipboard)
                }
                .padding(6)
                .frame(minWidth: 240)
            }
        case .launcher:
            ThunderstormAIComposerAttachMenu(fontSize: fontSize, actions: actions)
        }
    }

    private func attachRow(_ title: String, symbol: String, action: @escaping @MainActor () -> Void) -> some View {
        Button {
            showsAttachMenu = false
            action()
        } label: {
            Label {
                Text(verbatim: title)
            } icon: {
                Image(systemName: symbol)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(ThunderstormAIComposerRowStyle(isSelected: false))
    }

    @ViewBuilder
    private func modelChip(_ snapshot: ThunderstormAIComposerState.Snapshot) -> some View {
        let modelName = snapshot.modelName ?? String(localized: "No model")
        let effortTitle: String? = !snapshot.efforts.isEmpty && snapshot.effort != .automatic ? snapshot.effort.title : nil
        let label = HStack(spacing: 5) {
            if let model = snapshot.model {
                ThunderstormAIModelIcon(model: model, size: fontSize)
            }
            if snapshot.fastMode {
                Image(systemName: "bolt.fill")
                    .font(.system(size: fontSize - 3, weight: .semibold))
                    .foregroundStyle(.yellow)
            }
            Text(verbatim: modelName)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 180, alignment: .leading)
            if let effortTitle {
                Text(verbatim: effortTitle)
                    .foregroundStyle(.primary.opacity(0.72))
                    .lineLimit(1)
                    .fixedSize()
            }
            Image(systemName: "chevron.down")
                .font(.system(size: fontSize - 5, weight: .bold))
                .foregroundStyle(.secondary)
        }
        .font(.system(size: fontSize - 2, weight: .medium))
        .frame(width: lockedModelWidth)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if lockedModelWidth == nil { naturalModelWidth = width }
        }
        let help = placement == .launcher ? String(localized: "Choose model (⌘P)") : String(localized: "Choose model")
        // VoiceOver names the control, then says which model and effort
        // answer; the shortcut is its hint.
        let spokenValue = [modelName, effortTitle].compactMap { $0 }.joined(separator: ", ")
        // The slider and the model list hang from the chip in a native
        // popover, as Droppy Code's composer opens them, in the launcher too:
        // the popover's window is a child of the launcher's panel, so a click
        // in it never reads as a click outside the launcher.
        ThunderstormAIModelPopoverReader(popover: modelPopover ?? ownModelPopover) { popover in
            Button {
                popover.toggle(for: session)
            } label: {
                label
            }
            .buttonStyle(ThunderstormAIComposerChipStyle(isActive: popover.isPresented))
            .focusable(false)
            .help(help)
            .accessibilityLabel(Text(verbatim: String(localized: "Model")))
            .accessibilityValue(Text(verbatim: spokenValue))
            .accessibilityHint(Text(verbatim: help))
            .popover(isPresented: popover.binding(for: session), arrowEdge: .bottom) {
                if let picker = popover.picker {
                    ThunderstormAIModelPanel(picker: picker)
                        .droppySurfaceRole(.floating)
                }
            }
            .onChange(of: popover.isPresented) { _, isOpen in
                lockedModelWidth = isOpen ? naturalModelWidth : nil
                // Typing goes back to the text once the popover has gone.
                if !isOpen { isFocused = true }
            }
        }
    }
}

/// Redraws the model chip, and only the chip, as its popover opens and
/// closes, whoever opened or closed it.
private struct ThunderstormAIModelPopoverReader<Content: View>: View {
    @ObservedObject var popover: ThunderstormAIModelPopover
    @ViewBuilder let content: (ThunderstormAIModelPopover) -> Content

    var body: some View {
        content(popover)
    }
}

// MARK: - Attaching (the launcher)

/// The launcher's attach button: a native menu, which works over the
/// launcher's non-activating panel where a popover's own window would not.
/// A menu's label takes no button style, so it draws the chips' padding and
/// hover wash itself and matches the chips beside it.
private struct ThunderstormAIComposerAttachMenu: View {
    let fontSize: CGFloat
    let actions: ThunderstormAIComposer.Actions

    @State private var isHovering = false

    var body: some View {
        Menu {
            Button(String(localized: "Attach File…"), action: actions.attachFile)
            Button(String(localized: "Attach Files from File Tray"), action: actions.attachFileTray)
            Button(String(localized: "Attach Clipboard"), action: actions.attachClipboard)
        } label: {
            Image(systemName: "paperclip")
                .font(.system(size: fontSize - 2, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background { Capsule().fill(.primary.opacity(isHovering ? 0.07 : 0)) }
                .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { isHovering = $0 }
        .help(String(localized: "Attach"))
        .accessibilityLabel(Text(verbatim: String(localized: "Attach")))
    }
}

// MARK: - The field

/// The text itself. The only part of the composer that reads the draft, so
/// a keystroke redraws the field and nothing around it.
private struct ThunderstormAIComposerField: View {
    @ObservedObject var draft: ThunderstormAIChatDraft
    let placeholder: String
    let fontSize: CGFloat
    let minHeight: CGFloat
    /// The text and caret colour; nil keeps the system's.
    let ink: Color?
    @FocusState.Binding var isFocused: Bool
    let onSubmit: () -> Void
    let onDeleteWhenEmpty: () -> Bool

    var body: some View {
        TextField(placeholder, text: $draft.text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: fontSize))
            .foregroundStyle(ink.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary))
            .tint(ink)
            .lineLimit(1...8)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .focused($isFocused)
            .onSubmit(onSubmit)
            .onKeyPress(.delete) {
                guard draft.text.isEmpty else { return .ignored }
                return onDeleteWhenEmpty() ? .handled : .ignored
            }
    }
}

// MARK: - Send and stop

/// Send, or stop for as long as a reply is written, as in Droppy Code: a
/// follow-up typed meanwhile waits through Return (`submitDraft`), so the
/// reply is always one click from stopping. It watches only whether
/// something is typed, never the text.
private struct ThunderstormAIComposerSendButton: View {
    let draft: ThunderstormAIChatDraft
    let isResponding: Bool
    let hasAttachments: Bool
    let isAttaching: Bool
    let diameter: CGFloat
    let glyphSize: CGFloat
    let send: () -> Void
    let stop: () -> Void

    @State private var hasText = false

    var body: some View {
        let isEnabled = isResponding || ((hasText || hasAttachments) && !isAttaching)
        let title = isResponding ? String(localized: "Stop") : String(localized: "Send")
        Button {
            if isResponding { stop() } else { send() }
        } label: {
            Image(systemName: isResponding ? "stop.fill" : "arrow.up")
                .font(.system(size: glyphSize, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: diameter, height: diameter)
                .background(isEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(!isEnabled)
        .padding(.leading, 4)
        .help(title)
        .accessibilityLabel(Text(verbatim: title))
        .onReceive(draft.$text.map { !$0.allSatisfy(\.isWhitespace) }.removeDuplicates()) { hasText = $0 }
    }
}

// MARK: - Chrome

/// The pill: Liquid Glass in the window; in the launcher the frosted glass
/// of the footer's controls (`thunderstormFrostedGlass`, the menu circle's),
/// drawn behind the content so its clear tint never reaches the send
/// button's.
///
/// In the window the transcript scrolls under the pill, so the glass sits on
/// a legible base, as Droppy Code's composer does: what scrolls past never
/// shows through what is being typed. No outline.
private struct ThunderstormAIComposerSurface: ViewModifier {
    let placement: ThunderstormAIComposer.Placement
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        switch placement {
        case .launcher:
            content.background {
                Color.clear.thunderstormFrostedGlass(in: shape)
            }
        case .window:
            if #available(macOS 26.0, *) {
                content
                    .glassEffect(.regular, in: shape)
                    .background { Self.legibleBase(shape) }
                    .clipShape(shape)
            } else {
                content
                    .background(.regularMaterial, in: shape)
                    .background { Self.legibleBase(shape) }
                    .clipShape(shape)
            }
        }
    }

    private static func legibleBase(_ shape: RoundedRectangle) -> some View {
        shape
            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.92))
            .background(shape.fill(Color(nsColor: .windowBackgroundColor)))
    }
}

/// A compact, borderless control inside the pill, where another layer of
/// glass would muddy it: a flat wash under the pointer, the tint when on.
private struct ThunderstormAIComposerChipStyle: ButtonStyle {
    var isActive = false

    func makeBody(configuration: Configuration) -> some View {
        ChipBody(configuration: configuration, isActive: isActive)
    }

    private struct ChipBody: View {
        let configuration: Configuration
        let isActive: Bool
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .background { Capsule().fill(fill) }
                .contentShape(Capsule())
                .onHover { isHovering = $0 }
                .animation(.easeOut(duration: 0.12), value: isHovering)
        }

        private var fill: AnyShapeStyle {
            if isActive { return AnyShapeStyle(.tint.opacity(configuration.isPressed ? 0.26 : 0.16)) }
            if configuration.isPressed { return AnyShapeStyle(.primary.opacity(0.12)) }
            return AnyShapeStyle(.primary.opacity(isHovering ? 0.07 : 0))
        }
    }
}

/// A row of a composer popover: full width, a wash under the pointer.
private struct ThunderstormAIComposerRowStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration, isSelected: isSelected)
    }

    private struct RowBody: View {
        let configuration: Configuration
        let isSelected: Bool
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 13))
                .padding(.horizontal, 8)
                .frame(height: 26)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.primary.opacity(configuration.isPressed ? 0.12 : (isHovering || isSelected ? 0.07 : 0)))
                }
                .contentShape(Rectangle())
                .onHover { isHovering = $0 }
        }
    }
}
