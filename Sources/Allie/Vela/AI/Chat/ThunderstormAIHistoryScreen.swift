import DroppyKit
//
//  ThunderstormAIHistoryScreen.swift
//  Droppy
//
//  Chat history in the launcher: pinned chats, then by day, newest first.
//  Typing searches titles and everything said. ↵ opens a chat, ⌘. pins or
//  unpins it, ⌃X deletes it, ⌃⇧X deletes every chat but the pinned ones
//  (asked first), ⌘D opens it in the chat window.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class ThunderstormAIHistoryScreen: ThunderstormScreen {
    static let screenID = "ai.history"

    @Published private(set) var sections: [ThunderstormAIHistory.Section] = []
    @Published private(set) var selectedID: UUID?
    @Published private(set) var revealToken = 0
    private var observer: AnyCancellable?

    init() {
        super.init(
            id: Self.screenID,
            title: String(localized: "Chat History"),
            symbolName: "clock.arrow.circlepath",
            searchPlaceholder: String(localized: "Search chats…")
        )
        refresh()
        observer = ThunderstormAIHistory.shared.$summaries
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
    }

    private var rows: [ThunderstormAIConversationSummary] { sections.flatMap(\.conversations) }

    private func refresh() {
        sections = ThunderstormAIHistory.shared.sections(matching: query)
        let ids = rows.map(\.id)
        if selectedID == nil || !ids.contains(selectedID!) {
            selectedID = ids.first
            revealToken &+= 1
        }
    }

    override func queryDidChange(_ query: String) {
        selectedID = nil
        refresh()
    }

    var selected: ThunderstormAIConversationSummary? {
        rows.first { $0.id == selectedID }
    }

    func select(_ id: UUID) { selectedID = id }

    func move(by step: Int) {
        let list = rows
        guard !list.isEmpty else { return }
        let index = list.firstIndex { $0.id == selectedID } ?? -1
        selectedID = list[min(max(index + step, 0), list.count - 1)].id
        revealToken &+= 1
    }

    /// Opens the chat: in the chat screen under this one, or in a new one.
    func open(_ id: UUID? = nil) {
        guard let id = id ?? selectedID, let session = ThunderstormAIChats.shared.session(for: id) else { return }
        let palette = ThunderstormWindowController.shared.palette
        let below = palette.screens.dropLast().last as? ThunderstormAIChatScreen
        if let below {
            palette.pop()
            below.show(session)
        } else {
            palette.replaceTop(with: ThunderstormAIChatScreen(session: session))
        }
    }

    func openInWindow() {
        guard let id = selectedID, let session = ThunderstormAIChats.shared.session(for: id) else { return }
        ThunderstormWindowController.shared.close()
        ThunderstormAIChatWindowController.shared.show(session)
    }

    // MARK: Screen

    override func makeBody() -> AnyView {
        AnyView(ThunderstormAIHistoryView(screen: self))
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        if ThunderstormKeyChord.nextRow.matches(event) {
            move(by: 1)
            return true
        }
        if ThunderstormKeyChord.previousRow.matches(event) {
            move(by: -1)
            return true
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers.isEmpty else { return false }
        switch event.keyCode {
        case 125:
            move(by: 1)
            return true
        case 126:
            move(by: -1)
            return true
        default:
            return false
        }
    }

    override var primaryAction: ThunderstormMenuItem? {
        guard selected != nil else { return nil }
        return ThunderstormMenuItem(id: "ai.openChat", title: String(localized: "Open Chat"), symbolName: "bubble.left.and.bubble.right", shortcut: ["↵"]) { [weak self] in
            self?.open()
        }
    }

    override var actionsTitle: String? { selected?.displayTitle }

    override var actions: [ThunderstormMenuItem] {
        var menu: [ThunderstormMenuItem] = []
        if let primary = primaryAction { menu.append(primary) }
        if let conversation = selected {
            menu.append(ThunderstormMenuItem(id: "ai.window", title: String(localized: "Open in Window"), symbolName: "macwindow", chord: ThunderstormKeyChord("d", [.command])) { [weak self] in
                self?.openInWindow()
            })
            menu.append(ThunderstormMenuItem(
                id: "ai.pin",
                title: conversation.isPinned ? String(localized: "Unpin Chat") : String(localized: "Pin Chat"),
                symbolName: conversation.isPinned ? "pin.slash" : "pin",
                startsSection: true,
                chord: ThunderstormKeyChord(".", [.command])
            ) {
                ThunderstormAIHistory.shared.setPinned(!conversation.isPinned, conversation.id)
            })
            menu.append(ThunderstormMenuItem(id: "ai.delete", title: String(localized: "Delete Chat"), symbolName: "trash", startsSection: true, chord: ThunderstormKeyChord("x", [.control]), isDestructive: true) {
                ThunderstormAIHistory.shared.delete(conversation.id)
                ThunderstormStatus.success(String(localized: "Chat deleted"))
            })
        }
        menu.append(ThunderstormMenuItem(id: "ai.deleteAll", title: String(localized: "Delete All Chats…"), symbolName: "trash.slash", startsSection: selected == nil, chord: ThunderstormKeyChord("x", [.control, .shift]), isDestructive: true) {
            ThunderstormAIChatCommands.confirmDeleteAll(then: nil)
        })
        return menu
    }
}

private struct ThunderstormAIHistoryView: View {
    @ObservedObject var screen: ThunderstormAIHistoryScreen

    private typealias Style = ThunderstormStyle

    var body: some View {
        Group {
            if screen.sections.isEmpty {
                ThunderstormEmptyResults(
                    text: screen.query.isEmpty ? String(localized: "No chats yet.") : String(localized: "No chats match."),
                    symbolName: "bubble.left.and.bubble.right"
                )
            } else {
                list
            }
        }
        .padding(.bottom, Style.Metric.footerHeight)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(screen.sections.enumerated()), id: \.element.id) { offset, section in
                        ThunderstormSectionHeader(title: section.title, isFirst: offset == 0)
                        ForEach(section.conversations) { conversation in
                            row(conversation)
                                .id(conversation.id)
                        }
                    }
                }
                .padding(.horizontal, Style.Gap.standard)
                .padding(.top, Style.Gap.tight)
                .padding(.bottom, Style.Gap.standard)
            }
            .scrollIndicators(.hidden)
            .onChange(of: screen.revealToken) { _, _ in
                if let id = screen.selectedID { proxy.scrollTo(id) }
            }
        }
    }

    private func row(_ conversation: ThunderstormAIConversationSummary) -> some View {
        ThunderstormAIHistoryRow(conversation: conversation, isSelected: conversation.id == screen.selectedID)
            .equatable()
            .onTapGesture(count: 2) { screen.open(conversation.id) }
            .simultaneousGesture(TapGesture().onEnded { screen.select(conversation.id) })
    }
}

/// One chat in the history. Equatable on what it draws (its index entry),
/// so a selection step redraws the two rows it moves between.
private struct ThunderstormAIHistoryRow: View, Equatable {
    let conversation: ThunderstormAIConversationSummary
    let isSelected: Bool

    private typealias Style = ThunderstormStyle

    var body: some View {
        let lastReply = conversation.preview
        HStack(spacing: Style.Gap.standard) {
            Image(systemName: conversation.isPinned ? "pin.fill" : "bubble.left")
                .font(.system(size: Style.scaled(12)))
                .foregroundStyle(Style.Ink.tertiary)
                .frame(width: Style.Metric.listIcon)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: conversation.displayTitle)
                    .font(Style.Fonts.listTitle)
                    .foregroundStyle(Style.Ink.primary)
                    .lineLimit(1)
                if !lastReply.isEmpty {
                    Text(verbatim: lastReply)
                        .font(Style.Fonts.listAccessory)
                        .foregroundStyle(Style.Ink.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Style.Gap.standard)
            Text(verbatim: conversation.updatedAt.formatted(date: .omitted, time: .shortened))
                .font(Style.Fonts.listAccessory)
                .foregroundStyle(Style.Ink.tertiary)
        }
        .padding(.horizontal, Style.Gap.standard)
        .frame(height: Style.Metric.listRowHeight + Style.Gap.standard)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                .fill(isSelected ? Style.Ink.selectedRow : Color.clear)
        )
        .contentShape(Rectangle())
    }
}
