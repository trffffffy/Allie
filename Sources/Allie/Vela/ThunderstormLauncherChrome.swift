import DroppyKit
//
//  ThunderstormLauncherChrome.swift
//  Droppy
//
//  The small pieces the launcher is assembled from: key caps, the footer's
//  glass controls, the header's back button, section titles, the empty
//  state, the right-click catcher, the window drag region and the result
//  row itself.
//

import AppKit
import SwiftUI

// MARK: - Key caps

struct ThunderstormKeyCap: View {
    enum Style {
        /// A hairline outline: key hints beside text.
        case outline
        /// A soft filled tile: key hints on a highlighted row.
        case filled
    }

    let text: String
    var style: Style = .outline

    private typealias Tokens = ThunderstormStyle

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Corner.keycap, style: .continuous)
        Text(verbatim: text)
            .font(Tokens.Fonts.keycap)
            .foregroundStyle(Tokens.Ink.secondary)
            .lineLimit(1)
            .padding(.horizontal, Tokens.Gap.tight)
            .frame(minWidth: Tokens.Metric.keycap, minHeight: Tokens.Metric.keycap)
            .background {
                switch style {
                case .outline:
                    shape.strokeBorder(Tokens.Ink.outline, lineWidth: Tokens.Metric.hairline)
                case .filled:
                    shape.fill(Tokens.Ink.controlFill)
                }
            }
            .accessibilityHidden(true)
    }
}

struct ThunderstormKeyCaps: View {
    let caps: [String]
    var style: ThunderstormKeyCap.Style = .outline

    var body: some View {
        HStack(spacing: ThunderstormStyle.Gap.hair) {
            ForEach(Array(caps.enumerated()), id: \.offset) { _, cap in
                ThunderstormKeyCap(text: cap, style: style)
            }
        }
    }
}

// MARK: - Footer controls

enum ThunderstormBarButtonChrome {
    case capsule
    case rounded

    var shape: AnyShape {
        switch self {
        case .capsule:
            return AnyShape(Capsule(style: .continuous))
        case .rounded:
            return AnyShape(RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.footerButton, style: .continuous))
        }
    }
}

/// A plain button inside a footer glass group: it shows a faint fill under
/// the pointer, a firmer one when selected.
struct ThunderstormBarButton<Label: View>: View {
    var chrome: ThunderstormBarButtonChrome = .capsule
    var isSelected = false
    var isCompact = false
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var hovered = false

    init(
        chrome: ThunderstormBarButtonChrome = .capsule,
        isSelected: Bool = false,
        isCompact: Bool = false,
        action: @escaping () -> Void,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.chrome = chrome
        self.isSelected = isSelected
        self.isCompact = isCompact
        self.action = action
        self.label = label
    }

    var body: some View {
        Button(action: action) {
            label()
                .padding(.horizontal, isCompact ? ThunderstormStyle.Gap.standard : ThunderstormStyle.Gap.relaxed)
                .frame(height: ThunderstormStyle.Metric.footerButtonHeight)
                .background(chrome.shape.fill(fill))
                .contentShape(chrome.shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: ThunderstormStyle.Motion.hoverFade), value: hovered)
    }

    private var fill: Color {
        if isSelected { return ThunderstormStyle.Ink.selectedRow }
        if hovered { return ThunderstormStyle.Ink.hoveredRow }
        return .clear
    }
}

/// The footer's round glass button that opens the launcher's own menu.
struct ThunderstormMenuCircleButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "ellipsis")
                .font(.system(size: ThunderstormStyle.Fonts.menuGlyphPointSize, weight: .semibold))
                .foregroundStyle(ThunderstormStyle.Ink.secondary)
                .frame(width: ThunderstormStyle.Metric.footerCircle, height: ThunderstormStyle.Metric.footerCircle)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .thunderstormFrostedGlass(in: Circle())
        .help(String(localized: "More"))
        .accessibilityLabel(Text("More"))
    }
}

// MARK: - Header

/// Sits in the search glyph's slot on every sub-screen and leaves it. Under
/// the chevron, one faint dot per screen beyond the first: how deep the
/// stack is, at a glance.
struct ThunderstormHeaderBackButton: View {
    var depth: Int = 1
    let action: () -> Void

    @State private var hovered = false

    private static let maximumDots = 3

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(ThunderstormStyle.Fonts.searchGlyph)
                .foregroundStyle(hovered ? ThunderstormStyle.Ink.primary : ThunderstormStyle.Ink.secondary)
                .frame(width: ThunderstormStyle.Metric.searchGlyphSlot, height: ThunderstormStyle.Metric.searchGlyphSlot)
                .overlay(alignment: .bottom) {
                    if depth > 1 {
                        HStack(spacing: ThunderstormStyle.scaled(2)) {
                            ForEach(0..<min(depth - 1, Self.maximumDots), id: \.self) { _ in
                                Circle()
                                    .fill(ThunderstormStyle.Ink.tertiary)
                                    .frame(width: ThunderstormStyle.scaled(3), height: ThunderstormStyle.scaled(3))
                            }
                        }
                        .offset(y: ThunderstormStyle.scaled(6))
                        .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(String(localized: "Back"))
        .accessibilityLabel(Text("Back"))
        .animation(.easeOut(duration: ThunderstormStyle.Motion.hoverFade), value: depth)
    }
}

// MARK: - List pieces

/// A group title in a list ("Favorites", "Applications", "Results"). The
/// first one hugs the top; the others leave room for the group above.
struct ThunderstormSectionHeader: View {
    let title: String
    var isFirst = false

    var body: some View {
        Text(verbatim: title)
            .font(ThunderstormStyle.Fonts.sectionTitle)
            .foregroundStyle(ThunderstormStyle.Ink.tertiary)
            .lineLimit(1)
            .padding(.horizontal, ThunderstormStyle.Gap.standard)
            .padding(.top, isFirst ? ThunderstormStyle.Gap.tight : ThunderstormStyle.Gap.betweenSections)
            .padding(.bottom, ThunderstormStyle.Gap.underSectionTitle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// What a list shows when it has no rows: a line of status under a glyph,
/// or a spinner while a search is still running.
struct ThunderstormEmptyResults: View {
    let text: String
    var isSearching = false
    var symbolName = "magnifyingglass"

    var body: some View {
        VStack(spacing: ThunderstormStyle.Gap.relaxed) {
            if isSearching {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: symbolName)
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(ThunderstormStyle.Ink.tertiary)
            }
            Text(verbatim: text)
                .font(ThunderstormStyle.Fonts.listAccessory)
                .foregroundStyle(ThunderstormStyle.Ink.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(ThunderstormStyle.Gap.wide)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Right click

extension View {
    /// Runs `action` on a right click (or a control click) and lets every
    /// other click through to the view underneath.
    func thunderstormRightClick(perform action: @escaping () -> Void) -> some View {
        overlay(ThunderstormRightClickCatcher(action: action))
    }
}

private struct ThunderstormRightClickCatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.action = action
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.action = action
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CatcherView, context: Context) -> CGSize? {
        DroppyPlatformViewSizing.fill(proposal)
    }

    final class CatcherView: NSView {
        var action: () -> Void = {}

        /// Claims only the secondary clicks; for anything else the view is
        /// not there, so SwiftUI's own gestures and hover keep working.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, isSecondaryClick(event) else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) {
            action()
        }

        override func mouseDown(with event: NSEvent) {
            if isSecondaryClick(event) {
                action()
            } else {
                super.mouseDown(with: event)
            }
        }

        private func isSecondaryClick(_ event: NSEvent) -> Bool {
            switch event.type {
            case .rightMouseDown, .rightMouseUp:
                return true
            case .leftMouseDown, .leftMouseUp:
                return event.modifierFlags.contains(.control)
            default:
                return false
            }
        }
    }
}

// MARK: - Window drag

/// A part of the search bar with nothing to press on it (its margins, the
/// gaps between its pieces, the search glyph): a press there picks the
/// launcher up and moves it. See `ThunderstormPanel.dragLauncher(with:)`.
///
/// A real platform view mounted as an element or an overlay, never as a
/// `.background`: a SwiftUI background never receives AppKit's hit test when
/// anything is drawn above it.
struct ThunderstormWindowDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> ThunderstormWindowDragRegionView {
        // Direct `init(frame:)`: a bare `init()` round-trips through the @objc
        // `initWithFrame:` thunk whose executor check faults inside
        // re-entrant AttributeGraph updates on macOS 27 (see
        // `PopOutWindowDragHandle.makeNSView`).
        ThunderstormWindowDragRegionView(frame: .zero)
    }

    func updateNSView(_ nsView: ThunderstormWindowDragRegionView, context: Context) {}

    // Size straight from the proposal: AppKit's constraint engine never
    // measures this view mid animated pass.
    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: ThunderstormWindowDragRegionView,
        context: Context
    ) -> CGSize? {
        DroppyPlatformViewSizing.fill(proposal)
    }
}

final class ThunderstormWindowDragRegionView: NSView {
    override var isOpaque: Bool { false }

    /// The move goes through the panel, which records where it landed;
    /// AppKit's own background drag would not.
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let panel = window as? ThunderstormPanel else {
            super.mouseDown(with: event)
            return
        }
        panel.dragLauncher(with: event)
    }
}

// MARK: - Result row

/// One search result: icon, title, an optional grey detail, and what kind
/// of thing it is at the trailing edge. While ⌘ is held, the first ten rows
/// show the number that opens them instead.
///
/// An equatable value of what it draws, observing nothing broad: hover is
/// its own (`thunderstormArmedHover`), ⌘ is read only by the first ten rows'
/// slot (`ThunderstormQuickOpenSlot`), so a hover arming or ⌘ going down
/// redraws the rows it concerns and no others.
struct ThunderstormLauncherRow: View, Equatable {
    let result: ThunderstormSearchResult
    let isSelected: Bool
    /// "1" to "0" for the first ten rows.
    var slotKey: String? = nil
    /// The entry's alias, worn as a small tag after the title.
    var alias: String? = nil
    /// Changes when an entry's alias or hotkey changes, so the row draws its
    /// hotkey again (`ThunderstormSearchModel.entryRevision`).
    var entryRevision: UInt64 = 0

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.result == rhs.result
            && lhs.isSelected == rhs.isSelected
            && lhs.slotKey == rhs.slotKey
            && lhs.alias == rhs.alias
            && lhs.entryRevision == rhs.entryRevision
    }

    /// Script and shell commands: running, and an inline script's output.
    /// Changes when a command starts or ends, never on pointer moves.
    @ObservedObject private var commandActivity = ThunderstormCommandActivity.shared
    @State private var hovered = false
    @State private var loadedIcon: ThunderstormLoadedIcon?
    /// A file row's Finder tags, once this row read them off the main thread
    /// (`ThunderstormFileTagCache`). Tags the cache already holds are drawn
    /// straight from it (`shownFileTags`).
    @State private var loadedFileTags: ThunderstormLoadedFileTags?
    /// Script and extension icons have light and dark variants: a switch of
    /// the launcher's appearance while it is up loads the row's icon again.
    @Environment(\.colorScheme) private var colorScheme

    private typealias Tokens = ThunderstormStyle

    /// The loaded icon belongs to this row in this appearance.
    private var iconIdentity: String {
        result.id + (colorScheme == .dark ? "|dark" : "|light")
    }

    var body: some View {
        let tagPath = ThunderstormFileTagCache.taggablePath(of: result)
        let fileTags = shownFileTags(path: tagPath)
        HStack(spacing: Tokens.Gap.relaxed) {
            icon

            // An extension command wears the language picker's alpha mark.
            Text(DroppyAppLanguage.optionLabel(result.title, markedAlpha: result.isAlphaFeature))
                .font(Tokens.Fonts.listTitle)
                .foregroundStyle(Tokens.Ink.primary)
                .lineLimit(1)

            if !fileTags.isEmpty {
                ThunderstormFileTagDots(tags: fileTags)
            }

            if let alias, !alias.isEmpty {
                Text(verbatim: alias)
                    .font(Tokens.Fonts.chip)
                    .foregroundStyle(Tokens.Ink.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, Tokens.Gap.snug)
                    .padding(.vertical, Tokens.Gap.hair)
                    .background(
                        RoundedRectangle(cornerRadius: Tokens.Corner.keycap, style: .continuous)
                            .fill(Tokens.Ink.controlFill)
                    )
                    .fixedSize()
                    .accessibilityLabel(Text(verbatim: String(localized: "Alias") + " " + alias))
            }

            if let detail = result.inlineSubtitle ?? commandActivity.inlineOutput(for: result) {
                Text(verbatim: detail)
                    .font(Tokens.Fonts.listTitle)
                    .foregroundStyle(Tokens.Ink.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
            }

            Spacer(minLength: Tokens.Gap.standard)

            if let slotKey {
                ThunderstormQuickOpenSlot(slotKey: slotKey) { trailing }
            } else {
                trailing
            }
        }
        .padding(.horizontal, Tokens.Gap.standard)
        .padding(.vertical, Tokens.Gap.snug)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Tokens.Corner.listRow, style: .continuous)
                .fill(fill)
        )
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
        .task(id: iconIdentity) {
            let identity = iconIdentity
            // A cached icon already drew on the first frame (`resolvedIcon`);
            // only a genuine miss loads, and only then does the row redraw.
            guard loadedIcon?.identity != identity,
                  ThunderstormIconProvider.shared.iconIfAvailable(for: result) == nil else { return }
            guard let image = try? await ThunderstormIconProvider.shared.loadIcon(for: result),
                  !Task.isCancelled, iconIdentity == identity else { return }
            loadedIcon = ThunderstormLoadedIcon(identity: identity, image: image)
        }
        .background {
            // Only a file row whose tags nobody has read yet starts a read;
            // every other row runs no task for them.
            if let path = fileTagPathNeedingRead(tagPath) {
                Color.clear.task(id: path) {
                    await readFileTags(atPath: path)
                }
            }
        }
    }

    /// The trailing edge without ⌘ held: the entry's hotkey, then what kind
    /// of thing it is (or that its command is running).
    @ViewBuilder
    private var trailing: some View {
        // The entry's own global hotkey, from any app.
        if let hotkeyCaps {
            ThunderstormKeyCaps(caps: hotkeyCaps)
                .accessibilityLabel(Text(verbatim: hotkeyDescription ?? ""))
        }
        if commandActivity.isRunning(result) {
            ThunderstormCommandRunningLabel()
        } else if ThunderstormMeetingRow.isMeeting(result.commandID) {
            // A meeting counts down to its start while the launcher stays
            // up. The label is never stored in the row (an equal row would
            // never redraw); it is worked out here, every minute.
            meetingCountdown(commandID: result.commandID, fallback: result.trailingLabel)
        } else {
            trailingText(result.trailingLabel)
        }
    }

    private func trailingText(_ label: String) -> some View {
        ThunderstormRowTrailingText(label: label)
    }

    /// A meeting row's countdown, redrawn every minute. Built in a
    /// `nonisolated` factory: a TimelineView closure written inline in a
    /// body inherits the main actor, and the compiler puts a dynamic executor
    /// check in it that SwiftUI can run where no executor is set up (the
    /// macOS 27 crash class, `executor_check_hoist_contract`). The closure
    /// here only builds a leaf, which works the label out in its own body.
    nonisolated private func meetingCountdown(commandID: String?, fallback: String) -> some View {
        TimelineView(.everyMinute) { context in
            ThunderstormMeetingCountdownLeaf(commandID: commandID, fallback: fallback, date: context.date)
        }
    }

    // MARK: File tags

    /// A file row's Finder tags as drawn: what this row read, or what the
    /// cache already knows, so a row scrolled back into view (or the same
    /// file in the next search) draws its dots on its first frame, the way
    /// `resolvedIcon` draws a cached icon.
    private func shownFileTags(path: String?) -> [ThunderstormFileTag] {
        guard let path else { return [] }
        if let loadedFileTags, loadedFileTags.path == path { return loadedFileTags.tags }
        return ThunderstormFileTagCache.shared.cachedTags(forPath: path) ?? []
    }

    /// The path whose tags still have to be read, or nil when they are
    /// known: only then does the row start a read.
    private func fileTagPathNeedingRead(_ path: String?) -> String? {
        guard let path, loadedFileTags?.path != path,
              ThunderstormFileTagCache.shared.cachedTags(forPath: path) == nil else { return nil }
        return path
    }

    /// Reads a file row's tags off the main thread
    /// (`ThunderstormFileTagCache`). An untagged file redraws nothing.
    private func readFileTags(atPath path: String) async {
        let tags = await ThunderstormFileTagCache.shared.tags(forPath: path)
        guard !Task.isCancelled, !tags.isEmpty else { return }
        loadedFileTags = ThunderstormLoadedFileTags(path: path, tags: tags)
    }

    private var icon: some View {
        Image(nsImage: resolvedIcon)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: Tokens.Metric.listIcon, height: Tokens.Metric.listIcon)
            .overlay(alignment: .bottom) {
                // An application's dot follows the app live, through its
                // own flag: a launch or a quit redraws this dot alone.
                if let path = result.runningIndicatorPath {
                    ThunderstormRunningDot(flag: ThunderstormRunningApps.shared.flag(forPath: path))
                } else if result.isRunning {
                    ThunderstormRunningDot.dot
                }
            }
    }

    /// The hotkey set for this row's entry on the Shortcuts page.
    private var hotkey: SavedShortcut? {
        guard let entryID = result.entryID else { return nil }
        return ThunderstormEntryStore.shared.hotkey(for: entryID)
    }

    /// Its caps as the Shortcuts page draws them (the Hyper key as one cap,
    /// a double tap as the key twice).
    private var hotkeyCaps: [String]? {
        guard let hotkey else { return nil }
        let caps = ShortcutKeycapCatalog.caps(for: hotkey).map { cap in
            cap.symbol ?? (cap.symbolName == "globe" ? "fn" : "")
        }
        return caps.isEmpty ? nil : caps
    }

    private var hotkeyDescription: String? {
        hotkey.map { String(localized: "Hotkey") + " " + $0.description }
    }

    private var resolvedIcon: NSImage {
        if let loadedIcon, loadedIcon.identity == iconIdentity {
            return loadedIcon.image
        }
        return ThunderstormIconProvider.shared.iconIfAvailable(for: result)
            ?? ThunderstormIconProvider.shared.placeholderIcon(for: result)
    }

    private var fill: Color {
        if isSelected { return Tokens.Ink.selectedRow }
        if hovered { return Tokens.Ink.hoveredRow }
        return .clear
    }
}

/// A row's trailing label: what kind of thing it is, or a meeting's
/// countdown.
private struct ThunderstormRowTrailingText: View {
    let label: String

    var body: some View {
        Text(verbatim: label)
            .font(ThunderstormStyle.Fonts.listAccessory)
            .foregroundStyle(ThunderstormStyle.Ink.secondary)
            .lineLimit(1)
    }
}

/// One minute of a meeting row's countdown
/// (`ThunderstormLauncherRow.meetingCountdown`), drawn in an ordinary body
/// pass rather than inside the timeline's closure.
private struct ThunderstormMeetingCountdownLeaf: View {
    let commandID: String?
    let fallback: String
    let date: Date

    /// Explicitly `nonisolated`: the implicit memberwise initialiser would
    /// bring the executor check back into the timeline's closure.
    nonisolated init(commandID: String?, fallback: String, date: Date) {
        self.commandID = commandID
        self.fallback = fallback
        self.date = date
    }

    var body: some View {
        ThunderstormRowTrailingText(
            label: ThunderstormMeetingRow.trailingLabel(commandID: commandID, now: date) ?? fallback
        )
    }
}

/// The trailing edge of one of the first ten rows: while ⌘ is held, the
/// number that opens the row, otherwise the row's usual trailing edge. The
/// only part of a row that reads ⌘, so pressing it redraws these ten slots
/// rather than every row on screen.
private struct ThunderstormQuickOpenSlot<Trailing: View>: View {
    let slotKey: String
    @ViewBuilder let trailing: () -> Trailing

    @ObservedObject private var command = ThunderstormPointerState.shared.command

    var body: some View {
        if command.isHeld {
            ThunderstormKeyCaps(caps: ["⌘", slotKey], style: .filled)
        } else {
            trailing()
        }
    }
}

/// An application row's running dot, from its own flag
/// (`ThunderstormRunningApps`): the only view an app launching or quitting
/// redraws.
private struct ThunderstormRunningDot: View {
    @ObservedObject var flag: ThunderstormRunningFlag

    var body: some View {
        if flag.isRunning {
            Self.dot
        }
    }

    static var dot: some View {
        Circle()
            .fill(ThunderstormStyle.Ink.secondary)
            .frame(width: 3, height: 3)
            .offset(y: ThunderstormStyle.Gap.tight)
    }
}

/// A file row's tags as that row read them, with the path they belong to.
private struct ThunderstormLoadedFileTags: Equatable {
    let path: String
    let tags: [ThunderstormFileTag]
}
