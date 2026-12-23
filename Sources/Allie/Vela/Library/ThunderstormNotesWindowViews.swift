import DroppyKit
//
//  ThunderstormNotesWindowViews.swift
//  Droppy
//
//  The notes window's face: THE floating surface (`DroppyFloatingSurface`,
//  docs-internal/appearance-policy.md) in the system's scheme, with the
//  note's title on top (the file name; edit it to rename), an optional formatting bar that
//  lights up the styles at the caret, Droppy's Markdown editor, a line for
//  anything the window needs to say (a change made elsewhere, Undo after
//  the Trash), and the ⌘P note switcher over it all.
//

import AppKit
import SwiftUI

struct ThunderstormNotesWindowView: View {
    @ObservedObject var session: ThunderstormNotesSession
    let onClose: () -> Void
    let onSnap: () -> Void
    let onFocusEditor: () -> Void
    let onTrash: () -> Void

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                ThunderstormNotesHeader(
                    session: session,
                    onClose: onClose,
                    onSnap: onSnap,
                    onFocusEditor: onFocusEditor,
                    onTrash: onTrash
                )
                if session.hasFolder, session.hasNote, session.showsFormattingBar {
                    ThunderstormNotesFormattingBar(session: session, caretStyles: session.caretStyles)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                }
                if let banner = session.banner {
                    ThunderstormNotesBannerView(banner: banner, session: session)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 6)
                        .transition(.opacity)
                }
                content
            }
            if session.isSwitcherShown {
                ThunderstormNotesSwitcherView(session: session, onFocusEditor: onFocusEditor)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DroppyFloatingSurface(cornerRadius: ThunderstormNotesWindowController.Metrics.cornerRadius))
        // A floating surface: the system's scheme, adaptive ink. The editor's
        // ink (`MarkdownEditorVisualStyle.ink`) is a dynamic colour, so it
        // follows the window's appearance on its own.
        .droppySurfaceRole(.floating)
        .animation(DroppyAnimation.hoverQuick, value: session.banner)
        .animation(DroppyAnimation.hoverQuick, value: session.isSwitcherShown)
    }

    @ViewBuilder
    private var content: some View {
        if !session.hasFolder {
            ThunderstormNotesEmptyState(
                symbol: "folder.badge.plus",
                title: String(localized: "Choose a folder for your notes"),
                detail: String(localized: "Each note is a Markdown file in that folder."),
                actionTitle: String(localized: "Choose Folder…"),
                action: { session.chooseFolder() }
            )
        } else if session.hasNote {
            ThunderstormNotesEditorHost(
                session: session,
                document: session.document,
                identity: session.editorIdentity,
                isEditable: session.isEditable,
                restoreCaret: session.restoreCaret
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ThunderstormNotesEmptyState(
                symbol: "note.text",
                title: String(localized: "No note open"),
                detail: String(localized: "Start one, or pick one with ⌘P."),
                actionTitle: String(localized: "New Note"),
                action: {
                    session.startNewNote()
                    onFocusEditor()
                }
            )
        }
    }
}

// MARK: - Editor

/// Droppy's Markdown editor on the open note. The only view that observes
/// the document, so a keystroke redraws it and nothing around it.
private struct ThunderstormNotesEditorHost: View {
    let session: ThunderstormNotesSession
    @ObservedObject var document: ThunderstormNotesDocument
    let identity: ThunderstormNoteEditorIdentity
    let isEditable: Bool
    let restoreCaret: Int?

    var body: some View {
        MarkdownTextEditor(
            text: $document.text,
            noteID: AnyHashable(identity),
            commands: session.commands,
            onFocusChange: { _ in session.augmenter.refresh() },
            isEditable: isEditable,
            autoFocus: true,
            restoreSelectionLocation: restoreCaret,
            onSelectionChange: { session.caretMoved(to: $0) }
        )
    }
}

// MARK: - Header

private struct ThunderstormNotesHeader: View {
    @ObservedObject var session: ThunderstormNotesSession
    let onClose: () -> Void
    let onSnap: () -> Void
    let onFocusEditor: () -> Void
    let onTrash: () -> Void

    @FocusState private var isTitleFocused: Bool

    init(
        session: ThunderstormNotesSession,
        onClose: @escaping () -> Void,
        onSnap: @escaping () -> Void,
        onFocusEditor: @escaping () -> Void,
        onTrash: @escaping () -> Void
    ) {
        self.session = session
        self.onClose = onClose
        self.onSnap = onSnap
        self.onFocusEditor = onFocusEditor
        self.onTrash = onTrash
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onClose) {
                Image(systemName: "xmark")
            }
            .buttonStyle(ShelfWashCircleButtonStyle(diameter: ShelfWashSize.row, usesAdaptiveForegrounds: true))
            .help(String(localized: "Hide Notes"))

            if session.hasFolder, session.hasNote {
                TextField("", text: $session.titleDraft, prompt: Text("Title"))
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .lineLimit(1)
                    .focused($isTitleFocused)
                    .onSubmit {
                        session.commitTitle()
                        onFocusEditor()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 4)
            } else {
                Text("Notes")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 4)
            }

            if session.hasFolder {
                Button {
                    session.showsFormattingBar.toggle()
                } label: {
                    Image(systemName: "textformat")
                }
                .buttonStyle(ShelfWashCircleButtonStyle(
                    diameter: ShelfWashSize.row,
                    tone: session.showsFormattingBar ? .accent(.accentColor) : .neutral,
                    usesAdaptiveForegrounds: true
                ))
                .help(String(localized: "Formatting Bar"))

                Button {
                    session.toggleSwitcher()
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(ShelfWashCircleButtonStyle(diameter: ShelfWashSize.row, usesAdaptiveForegrounds: true))
                .help(String(localized: "Switch Notes"))

                Button {
                    session.startNewNote()
                    onFocusEditor()
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .buttonStyle(ShelfWashCircleButtonStyle(diameter: ShelfWashSize.row, usesAdaptiveForegrounds: true))
                .help(String(localized: "New Note"))
            }

            moreMenu
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        // The bare strip behind the controls: drag to move, double-click to
        // send the window to the top-right corner.
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2, perform: onSnap)
        }
        .onChange(of: isTitleFocused) { _, focused in
            if !focused { session.commitTitle() }
        }
    }

    private var moreMenu: some View {
        Menu {
            if session.hasFolder {
                Toggle(String(localized: "Formatting Bar"), isOn: $session.showsFormattingBar)
                Toggle(String(localized: "Show Markdown While Editing"), isOn: $session.revealsSyntax)
                Divider()
                Button(String(localized: "New Note")) {
                    session.startNewNote()
                    onFocusEditor()
                }
                Button(String(localized: "Switch Note…")) {
                    session.showSwitcher()
                }
                Divider()
                if session.hasNote {
                    Button(String(localized: "Show in Finder")) {
                        session.revealInFinder()
                    }
                    Button(String(localized: "Open in Default App")) {
                        session.openInDefaultApp()
                    }
                }
            }
            Button(String(localized: "Choose Notes Folder…")) {
                session.chooseFolder()
            }
            if session.hasFolder, session.hasNote {
                Divider()
                Button(String(localized: "Move to Trash…"), role: .destructive) {
                    onTrash()
                }
            }
        } label: {
            // The wash disc beside it: a menu's label takes no button style.
            Image(systemName: "ellipsis")
                .shelfWashCircle(diameter: ShelfWashSize.row, usesAdaptiveForegrounds: true)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "More"))
    }
}

// MARK: - Formatting bar

/// Every style the editor writes, the ones at the caret lit. It always fits:
/// when the window is narrow, the trailing groups fold into More.
private struct ThunderstormNotesFormattingBar: View {
    /// Its commands. The bar observes the styles at the caret alone, never
    /// the text, so typing that keeps them redraws nothing here.
    let session: ThunderstormNotesSession
    @ObservedObject var caretStyles: ThunderstormNotesCaretStyles

    private enum Item: CaseIterable {
        case heading1, heading2, heading3
        case bold, italic, underline, strikethrough, highlight, code
        case bullet, numbered, checklist
        case link

        var label: String? {
            switch self {
            case .heading1: return "H1"
            case .heading2: return "H2"
            case .heading3: return "H3"
            case .bold: return "B"
            case .italic: return "I"
            case .underline: return "U"
            case .strikethrough: return "S"
            default: return nil
            }
        }

        var symbol: String {
            switch self {
            case .highlight: return "highlighter"
            case .code: return "chevron.left.forwardslash.chevron.right"
            case .bullet: return "list.bullet"
            case .numbered: return "list.number"
            case .checklist: return "checklist"
            case .link: return "link"
            default: return "textformat"
            }
        }

        var style: ThunderstormNotesStyle {
            switch self {
            case .heading1: return .heading(1)
            case .heading2: return .heading(2)
            case .heading3: return .heading(3)
            case .bold: return .bold
            case .italic: return .italic
            case .underline: return .underline
            case .strikethrough: return .strikethrough
            case .highlight: return .highlight
            case .code: return .code
            case .bullet: return .bullet
            case .numbered: return .numbered
            case .checklist: return .checklist
            case .link: return .link
            }
        }

        var title: String {
            switch self {
            case .heading1: return String(localized: "Heading 1")
            case .heading2: return String(localized: "Heading 2")
            case .heading3: return String(localized: "Heading 3")
            case .bold: return String(localized: "Bold")
            case .italic: return String(localized: "Italic")
            case .underline: return String(localized: "Underline")
            case .strikethrough: return String(localized: "Strikethrough")
            case .highlight: return String(localized: "Highlight")
            case .code: return String(localized: "Code")
            case .bullet: return String(localized: "Bulleted list")
            case .numbered: return String(localized: "Numbered list")
            case .checklist: return String(localized: "Checklist")
            case .link: return String(localized: "Link")
            }
        }
    }

    private static let inline: [Item] = [.bold, .italic, .underline, .strikethrough, .highlight, .code]
    private static let headings: [Item] = [.heading1, .heading2, .heading3]
    private static let lists: [Item] = [.bullet, .numbered, .checklist, .link]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(groups: [Self.headings, Self.inline, Self.lists], folded: [])
                .fixedSize(horizontal: true, vertical: false)
            row(groups: [Self.inline, Self.lists], folded: Self.headings)
                .fixedSize(horizontal: true, vertical: false)
            row(groups: [Self.inline], folded: Self.headings + Self.lists)
                .fixedSize(horizontal: true, vertical: false)
            row(groups: [], folded: Self.inline + Self.headings + Self.lists)
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(groups: [[Item]], folded: [Item]) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                if index > 0 { divider }
                ForEach(group, id: \.self) { item in
                    button(item)
                }
            }
            if !folded.isEmpty {
                if !groups.isEmpty { divider }
                Menu {
                    ForEach(folded, id: \.self) { item in
                        Button {
                            perform(item)
                        } label: {
                            if caretStyles.styles.contains(item.style) {
                                Label(item.title, systemImage: "checkmark")
                            } else {
                                Text(item.title)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .shelfWashCircle(diameter: ShelfWashSize.row, usesAdaptiveForegrounds: true)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(String(localized: "More"))
            }
        }
    }

    private func button(_ item: Item) -> some View {
        let isActive = caretStyles.styles.contains(item.style)
        return Button {
            perform(item)
        } label: {
            if let label = item.label {
                Text(verbatim: label)
                    .font(.system(
                        size: ShelfWashSize.glyph(forDiameter: ShelfWashSize.row),
                        weight: item == .bold ? .black : .semibold,
                        design: .rounded
                    ))
                    .italic(item == .italic)
                    .underline(item == .underline)
                    .strikethrough(item == .strikethrough)
            } else {
                Image(systemName: item.symbol)
            }
        }
        .buttonStyle(ShelfWashCircleButtonStyle(
            diameter: ShelfWashSize.row,
            tone: isActive ? .accent(.accentColor) : .neutral,
            usesAdaptiveForegrounds: true
        ))
        .help(item.title)
        .accessibilityLabel(Text(item.title))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var divider: some View {
        Rectangle()
            .fill(AdaptiveColors.overlayAuto(0.12))
            .frame(width: 1, height: 14)
            .padding(.horizontal, 2.5)
    }

    private func perform(_ item: Item) {
        let commands = session.commands
        switch item {
        case .heading1: commands.apply(.heading(1))
        case .heading2: commands.apply(.heading(2))
        case .heading3: commands.apply(.heading(3))
        case .bold: commands.apply(.bold)
        case .italic: commands.apply(.italic)
        case .underline: commands.apply(.underline)
        case .highlight: commands.apply(.highlight)
        case .bullet: commands.apply(.bullet)
        case .numbered: commands.apply(.numbered)
        case .checklist: commands.apply(.checklist)
        case .strikethrough:
            if let textView = session.textView { ThunderstormNotesFormatting.wrap("~~", "~~", in: textView) }
        case .code:
            if let textView = session.textView { ThunderstormNotesFormatting.wrap("`", "`", in: textView) }
        case .link:
            if let textView = session.textView { ThunderstormNotesFormatting.insertLink(in: textView) }
        }
    }
}

// MARK: - Banner

private struct ThunderstormNotesBannerView: View {
    let banner: ThunderstormNotesSession.Banner
    @ObservedObject var session: ThunderstormNotesSession

    var body: some View {
        // Beside the message while everything fits on one row with room
        // for the message to wrap; under it otherwise (three choices in a
        // narrow window).
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                icon
                messageText
                    .frame(minWidth: 120, idealWidth: 160, maxWidth: .infinity, alignment: .leading)
                actions
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    icon
                    messageText
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    actions
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AdaptiveColors.overlayAuto(0.08))
        )
    }

    private var icon: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint)
    }

    private var messageText: some View {
        Text(verbatim: message)
            .font(.system(size: 12))
            .foregroundStyle(AdaptiveColors.primaryTextAuto)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var symbol: String {
        switch banner {
        case .changedOnDisk: return "arrow.triangle.2.circlepath"
        case .missing: return "questionmark.folder"
        case .readOnly: return "lock"
        case .saveFailed: return "exclamationmark.triangle"
        case .trashed: return "trash"
        case .recovered: return "lifepreserver"
        }
    }

    private var tint: Color {
        switch banner {
        case .changedOnDisk, .saveFailed: return .orange
        case .missing: return .yellow
        case .readOnly, .trashed, .recovered: return AdaptiveColors.secondaryTextAuto
        }
    }

    private var message: String {
        switch banner {
        case .changedOnDisk:
            return String(localized: "This note changed in another app while you were typing.")
        case .missing:
            return String(localized: "This note was moved or deleted outside Allie.")
        case .readOnly:
            return String(localized: "This note is not UTF-8 text, so it opens read-only.")
        case .saveFailed:
            return String(localized: "This note could not be saved.")
        case .trashed(let title, _, _):
            return String(localized: "\(title) moved to the Trash")
        case .recovered(let url):
            return String(localized: "When Allie quit, unsaved text went to “\(ThunderstormNotesSession.title(of: url))”.")
        }
    }

    /// The window's own flat wash, as its header is: the choice that keeps
    /// the typing in the accent, the others plain.
    private var primaryStyle: ShelfWashPillButtonStyle {
        ShelfWashPillButtonStyle(height: ShelfWashSize.row, tone: .accent(.accentColor), usesAdaptiveForegrounds: true)
    }

    private var plainStyle: ShelfWashPillButtonStyle {
        ShelfWashPillButtonStyle(height: ShelfWashSize.row, usesAdaptiveForegrounds: true)
    }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 6) {
            switch banner {
            case .changedOnDisk:
                Button(String(localized: "Use Their Version")) { session.useVersionOnDisk() }
                    .buttonStyle(plainStyle)
                Button(String(localized: "Keep Mine")) { session.keepThisVersion() }
                    .buttonStyle(primaryStyle)
            case .missing:
                Button(String(localized: "Close")) { session.closeMissingNote() }
                    .buttonStyle(plainStyle)
                Button(String(localized: "Save Again")) { session.saveAgain() }
                    .buttonStyle(primaryStyle)
            case .readOnly:
                Button(String(localized: "Open in Default App")) { session.openInDefaultApp() }
                    .buttonStyle(plainStyle)
            case .saveFailed:
                Button(String(localized: "Discard Changes")) {
                    session.confirmDiscardChanges(in: ThunderstormNotesWindowController.shared.window)
                }
                .buttonStyle(plainStyle)
                Button(String(localized: "Save a Copy…")) { session.saveCopy() }
                    .buttonStyle(plainStyle)
                Button(String(localized: "Try Again")) { session.retrySave() }
                    .buttonStyle(primaryStyle)
            case .trashed:
                Button(String(localized: "Undo")) { session.undoTrash() }
                    .buttonStyle(primaryStyle)
            case .recovered(let url):
                Button(String(localized: "Dismiss")) { session.dismissBanner() }
                    .buttonStyle(plainStyle)
                Button(session.isNoteInFolder(url) ? String(localized: "Open") : String(localized: "Show in Finder")) {
                    session.openRecoveredCopy(url)
                }
                .buttonStyle(primaryStyle)
            }
        }
    }
}

// MARK: - Note switcher

/// ⌘P: recent notes first; type to search titles and everything the notes
/// say. ↑ ↓ choose, Return opens, Escape closes (the window's keys).
private struct ThunderstormNotesSwitcherView: View {
    @ObservedObject var session: ThunderstormNotesSession
    let onFocusEditor: () -> Void

    @FocusState private var isFieldFocused: Bool

    init(session: ThunderstormNotesSession, onFocusEditor: @escaping () -> Void) {
        self.session = session
        self.onFocusEditor = onFocusEditor
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.35)
                .contentShape(Rectangle())
                .onTapGesture {
                    session.hideSwitcher()
                    onFocusEditor()
                }

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    TextField("", text: $session.switcherQuery, prompt: Text("Search notes"))
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($isFieldFocused)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                Rectangle()
                    .fill(AdaptiveColors.overlayAuto(0.08))
                    .frame(height: 1)

                if session.switcherRows.isEmpty {
                    Text(verbatim: session.switcherQuery.isEmpty
                        ? String(localized: "No notes yet")
                        : String(localized: "No notes found"))
                        .font(.system(size: 12))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                } else {
                    rows
                }
            }
            .frame(maxWidth: 400)
            .background(
                // Opaque, on the glass sheet (never glass on glass): the
                // policy's opaque panel, so it follows the scheme and tint.
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: DroppySurfaceTokens.opaquePanelColor(
                        tint: DroppySurfaceAppearance.shared.windowTintNSColor
                    )))
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 52)
            .padding(.bottom, 16)
        }
        .onAppear { isFieldFocused = true }
    }

    private var rows: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 2) {
                    ForEach(Array(session.switcherRows.enumerated()), id: \.element.id) { index, match in
                        row(match, isSelected: index == session.switcherSelection)
                            .id(index)
                            .contentShape(Rectangle())
                            .onTapGesture { open(at: index) }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(index == session.switcherSelection ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { open(at: index) }
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 320)
            .onChange(of: session.switcherNavigationTick) { _, _ in
                proxy.scrollTo(session.switcherSelection)
            }
        }
    }

    private func open(at index: Int) {
        session.selectSwitcherRow(index)
        session.openSwitcherSelection()
        onFocusEditor()
    }

    private func row(_ match: ThunderstormNoteMatch, isSelected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: match.record.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                .lineLimit(1)
            Text(verbatim: match.excerpt.isEmpty ? Self.relativeDate(match.record.modified) : match.excerpt)
                .font(.system(size: 11))
                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.55) : Color.clear)
        )
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    static func relativeDate(_ date: Date) -> String {
        relativeFormatter.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - Empty states

private struct ThunderstormNotesEmptyState: View {
    let symbol: String
    let title: String
    let detail: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            Text(verbatim: title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                .multilineTextAlignment(.center)
            Text(verbatim: detail)
                .font(.system(size: 12))
                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                .multilineTextAlignment(.center)
            Button(actionTitle, action: action)
                .buttonStyle(ShelfWashPillButtonStyle(height: ShelfWashSize.paired, usesAdaptiveForegrounds: true))
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
