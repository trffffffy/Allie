import DroppyKit
//
//  ThunderstormEmojiSurface.swift
//  Droppy
//
//  The in-panel emoji grid Thunderstorm shows when the query starts with the
//  emoji trigger. It renders inside Thunderstorm's own Dynamic Glass surface
//  (no separate floating window), with labeled sections (Frequently Used /
//  Recent / All when idle), driven by the same keyboard the search field
//  already owns: type to filter, arrows to move, return to pick.
//
//  Return pastes the emoji into the app the launcher opened over (or copies
//  it, when Emoji Picker is set to copy); ⌘Return does the other one;
//  ⌥Return pastes it and keeps the grid open for the next. The footer names
//  the selected emoji and the app it goes to.
//

import AppKit
import ApplicationServices
import Combine
import SwiftUI

struct ThunderstormEmojiSurface: View {
    let layout: ThunderstormEmojiGridLayout
    let selectedIndex: Int
    /// Bumped only by keyboard navigation, so the grid follows arrow keys but
    /// never auto-scrolls on open, typing, or hover.
    let navigationTick: Int
    var onHover: (Int) -> Void
    var onPick: (ThunderstormEmoji) -> Void
    var onTagsChanged: (() -> Void)?

    /// The emoji under the pointer, held here rather than in the search
    /// model: a pointer crossing the grid repaints two cells, not the
    /// launcher. The model takes it once the pointer settles, or at the
    /// next key (`ThunderstormEmojiActions.handleKey`).
    @ObservedObject private var pointer = ThunderstormEmojiPointerSelection.shared

    private var cellSize: CGFloat {
        (ThunderstormLayout.emojiGridWidth - CGFloat(ThunderstormSearchModel.emojiColumns - 1) * spacing)
            / CGFloat(ThunderstormSearchModel.emojiColumns)
    }
    private let spacing: CGFloat = 6

    /// The highlighted emoji: the pointer's, while it still names the emoji
    /// at its place in this grid, else the keyboard's.
    private var shownIndex: Int {
        if let cell = pointer.cell, layout.emoji(at: cell.index)?.character == cell.character {
            return cell.index
        }
        return selectedIndex
    }

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.fixed(cellSize), spacing: spacing),
            count: ThunderstormSearchModel.emojiColumns
        )
    }

    var body: some View {
        let shownIndex = shownIndex
        ZStack(alignment: .bottom) {
            Group {
                if layout.isEmpty {
                    Text("No emoji found")
                        .font(.system(size: 13))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(layout.sections, id: \.title) { section in
                                    if let title = section.title {
                                        Text(verbatim: title)
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                                            .padding(.leading, 4)
                                    }
                                    LazyVGrid(columns: columns, spacing: spacing) {
                                        ForEach(ThunderstormEmojiCellSlots(layout: layout, section: section)) { slot in
                                            ThunderstormEmojiCell(
                                                emoji: slot.emoji,
                                                glyph: EmojiPickerPreferences.character(for: slot.emoji),
                                                index: slot.index,
                                                cellSize: cellSize,
                                                isSelected: slot.index == shownIndex,
                                                onHover: { index, emoji in pointer.point(at: index, character: emoji.character) },
                                                onPick: onPick,
                                                onTagsChanged: onTagsChanged
                                            )
                                            .equatable()
                                            .id(slot.id)
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, ThunderstormLayout.resultsSurfaceVerticalPadding)
                            .padding(.bottom, 56)
                        }
                        // Scroll ONLY on keyboard navigation, never on open, typing,
                        // or hover.
                        .onChange(of: navigationTick) { _, _ in
                            guard let target = ThunderstormEmojiCellSlots.id(at: selectedIndex, in: layout) else { return }
                            withAnimation(.easeOut(duration: 0.14)) {
                                proxy.scrollTo(target, anchor: .center)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            ThunderstormEmojiSelectionFooter(
                emoji: layout.emoji(at: shownIndex),
                style: .thunderstorm,
                target: ThunderstormEmojiActions.pasteTarget
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The keyboard moved, or the grid changed under the pointer: the
        // keyboard's highlight is the one that counts again.
        .onChange(of: navigationTick) { _, _ in pointer.reset() }
        .onChange(of: selectedIndex) { _, index in
            if index != pointer.taken?.index { pointer.reset() }
        }
        .onDisappear { pointer.reset() }
        // Once the pointer rests on an emoji, the model takes it, so the
        // footer's button, Return and Tab act on what is highlighted.
        .task(id: pointer.cell) {
            guard let cell = pointer.cell else { return }
            try? await Task.sleep(nanoseconds: ThunderstormEmojiPointerSelection.settleDelay)
            guard !Task.isCancelled, pointer.cell == cell else { return }
            guard layout.emoji(at: cell.index)?.character == cell.character else {
                pointer.reset()
                return
            }
            onHover(cell.index)
            pointer.settle()
        }
    }
}

/// The emoji the pointer chose in the launcher's grid, until the search model
/// takes it. Hover counts only after the pointer really moved
/// (`ThunderstormPointerState.hoverArmed`), so a grid scrolling or opening
/// under a resting pointer chooses nothing.
@MainActor
final class ThunderstormEmojiPointerSelection: ObservableObject {
    static let shared = ThunderstormEmojiPointerSelection()

    struct Cell: Equatable {
        let index: Int
        let character: String
    }

    /// How long the pointer rests on an emoji before the model takes it.
    static let settleDelay: UInt64 = 90_000_000

    /// The emoji the pointer is on, while the model does not have it yet.
    @Published private(set) var cell: Cell?
    /// The last one the model took from the pointer: the pointer moving on
    /// inside it chooses nothing new.
    private(set) var taken: Cell?

    private init() {}

    func point(at index: Int, character: String) {
        guard ThunderstormPointerState.shared.hoverArmed else { return }
        let next = Cell(index: index, character: character)
        guard next != cell, !(cell == nil && next == taken) else { return }
        cell = next
    }

    /// The model took the pointer's emoji.
    func settle() {
        guard let cell else { return }
        taken = cell
        self.cell = nil
    }

    /// The keyboard (or a new grid) decides again.
    func reset() {
        taken = nil
        if cell != nil { cell = nil }
    }

    /// Hands the pointer's emoji to the model before a key acts on the
    /// selection, when it still names the emoji at that place.
    func commit(to model: ThunderstormSearchModel) {
        guard let cell else { return }
        guard model.emojiLayout.emoji(at: cell.index)?.character == cell.character else {
            reset()
            return
        }
        model.emojiSelect(index: cell.index)
        settle()
    }
}

/// One grid cell's identity: its section and its emoji, never its position,
/// so a filtered grid never hands one emoji's cell to another.
private struct ThunderstormEmojiCellID: Hashable {
    let section: String?
    let character: String
}

/// A section's cells over the layout's flat list, without copying it.
private struct ThunderstormEmojiCellSlots: RandomAccessCollection {
    struct Slot: Identifiable {
        let index: Int
        let emoji: ThunderstormEmoji
        let section: String?
        var id: ThunderstormEmojiCellID { ThunderstormEmojiCellID(section: section, character: emoji.character) }
    }

    let flat: [ThunderstormEmoji]
    let range: Range<Int>
    let section: String?

    init(layout: ThunderstormEmojiGridLayout, section: ThunderstormEmojiGridLayout.SectionRange) {
        flat = layout.flat
        range = section.range
        self.section = section.title
    }

    var startIndex: Int { range.lowerBound }
    var endIndex: Int { range.upperBound }

    subscript(position: Int) -> Slot {
        Slot(index: position, emoji: flat[position], section: section)
    }

    /// The scroll target for a flat index.
    static func id(at index: Int, in layout: ThunderstormEmojiGridLayout) -> ThunderstormEmojiCellID? {
        guard let emoji = layout.emoji(at: index),
              let section = layout.sections.first(where: { $0.range.contains(index) }) else { return nil }
        return ThunderstormEmojiCellID(section: section.title, character: emoji.character)
    }
}

/// One emoji, redrawn only when what it shows changed.
private struct ThunderstormEmojiCell: View, Equatable {
    let emoji: ThunderstormEmoji
    /// The emoji as drawn (with the chosen skin tone).
    let glyph: String
    let index: Int
    let cellSize: CGFloat
    let isSelected: Bool
    let onHover: (Int, ThunderstormEmoji) -> Void
    let onPick: (ThunderstormEmoji) -> Void
    let onTagsChanged: (() -> Void)?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.glyph == rhs.glyph
            && lhs.emoji.name == rhs.emoji.name
            && lhs.index == rhs.index
            && lhs.cellSize == rhs.cellSize
            && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        Text(verbatim: glyph)
            .font(.system(size: cellSize * 0.575))
            .frame(width: cellSize, height: cellSize)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.85) : Color.clear)
            )
            .scaleEffect(isSelected ? 1.06 : 1)
            .animation(DroppyAnimation.segmentedSelection, value: isSelected)
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            // Continuous, so a pointer that starts moving inside a cell (and
            // only then arms hover) still picks it.
            .onContinuousHover { phase in
                if case .active = phase { onHover(index, emoji) }
            }
            .onTapGesture { onPick(emoji) }
            .accessibilityLabel(Text(verbatim: emoji.name))
            .contextMenu {
                Button("Add Search Label…") {
                    ThunderstormEmojiTagging.promptToAddTag(for: emoji) {
                        onTagsChanged?()
                    }
                }
            }
            .help(emoji.name)
    }
}

enum ThunderstormEmojiGridFade {
    /// `isDark` is the surface's appearance: the fade lifts the caption off
    /// the grid in the surface's own colour (a black fade under dark caption
    /// ink made it unreadable on a light surface). The launcher and the
    /// floating picker both follow the appearance policy.
    static func bottomStops(isDark: Bool = true) -> [Gradient.Stop] {
        let shade: Color = isDark ? .black : .white
        return [
            .init(color: .clear, location: 0),
            .init(color: shade.opacity(0.12), location: 0.35),
            .init(color: shade.opacity(0.42), location: 0.68),
            .init(color: shade.opacity(0.62), location: 1)
        ]
    }

    static let bottomFadeHeight: CGFloat = 72
}

/// Selected-emoji caption floated over the grid with a bottom gradient fade.
struct ThunderstormEmojiSelectionFooter: View {
    enum Style {
        case thunderstorm
    }

    let emoji: ThunderstormEmoji?
    var style: Style = .thunderstorm
    /// Where Return sends the emoji, named on the trailing edge (the
    /// launcher's grid only).
    var target: ThunderstormEmojiPasteTarget?

    private let horizontalPadding: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    init(emoji: ThunderstormEmoji?, style: Style = .thunderstorm, target: ThunderstormEmojiPasteTarget? = nil) {
        self.emoji = emoji
        self.style = style
        self.target = target
        horizontalPadding = 14
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ZStack(alignment: .bottom) {
                fadeGradient
                labelContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    private var fadeGradient: some View {
        LinearGradient(
            stops: ThunderstormEmojiGridFade.bottomStops(isDark: colorScheme == .dark),
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: ThunderstormEmojiGridFade.bottomFadeHeight)
        .frame(maxWidth: .infinity, alignment: .bottom)
    }

    @ViewBuilder
    private var labelContent: some View {
        HStack(spacing: 8) {
            if let emoji {
                Text(verbatim: EmojiPickerPreferences.character(for: emoji))
                    .font(.system(size: 18))
                Text(verbatim: emoji.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(nameColor)
                    .lineLimit(1)
                let customTags = ThunderstormEmojiCustomTags.tags(for: emoji.character)
                if !customTags.isEmpty {
                    Text(verbatim: customTags.joined(separator: ", "))
                        .font(.system(size: 11))
                        .foregroundStyle(tagsColor)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if emoji != nil, let target {
                ThunderstormEmojiTargetHints(target: target)
                    .layoutPriority(1)
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.bottom, 12)
        .padding(.top, 34)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var nameColor: Color {
        switch style {
        case .thunderstorm: AdaptiveColors.secondaryTextAuto
        }
    }

    private var tagsColor: Color {
        switch style {
        case .thunderstorm: AdaptiveColors.secondaryTextAuto.opacity(0.72)
        }
    }
}

// MARK: - Where the emoji goes

/// The app a picked emoji lands in, and which key does what there.
struct ThunderstormEmojiPasteTarget {
    let appName: String?
    let icon: NSImage?
    /// Emoji Picker set to copy: Return copies and ⌘Return pastes.
    let returnCopies: Bool
}

/// "Paste into Safari ↵   Copy ⌘↵   Keep open ⌥↵", trailing the emoji's name.
private struct ThunderstormEmojiTargetHints: View {
    let target: ThunderstormEmojiPasteTarget

    var body: some View {
        HStack(spacing: 10) {
            hint(caps: ["↵"]) {
                if target.returnCopies {
                    Text(verbatim: String(localized: "Copy"))
                } else {
                    pasteLabel
                }
            }
            hint(caps: ["⌘", "↵"]) {
                if target.returnCopies {
                    pasteLabel
                } else {
                    Text(verbatim: String(localized: "Copy"))
                }
            }
            hint(caps: ["⌥", "↵"]) {
                Text(verbatim: String(localized: "Keep open"))
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
        .lineLimit(1)
        .fixedSize()
    }

    @ViewBuilder
    private var pasteLabel: some View {
        HStack(spacing: 4) {
            if let appName = target.appName {
                Text(verbatim: String(localized: "Paste into \(appName)"))
                if let icon = target.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 14, height: 14)
                        .accessibilityHidden(true)
                }
            } else {
                Text(verbatim: String(localized: "Paste"))
            }
        }
    }

    private func hint<Label: View>(caps: [String], @ViewBuilder label: () -> Label) -> some View {
        HStack(spacing: 5) {
            label()
            ThunderstormKeyCaps(caps: caps)
        }
    }
}

// MARK: - ⌘Return and ⌥Return

@MainActor
enum ThunderstormEmojiActions {
    /// The footer's answer for the grid on screen now.
    static var pasteTarget: ThunderstormEmojiPasteTarget {
        let app = ThunderstormWindowController.shared.pasteTargetApplication
        return ThunderstormEmojiPasteTarget(
            appName: app?.localizedName,
            icon: app?.icon,
            returnCopies: EmojiPickerPreferences.copiesToClipboard
        )
    }

    /// ⌘Return and ⌥Return on the grid; true when the key was one of them.
    /// Return itself stays the launcher's (`commitSelectedEmoji`).
    static func handleKey(_ event: NSEvent, model: ThunderstormSearchModel) -> Bool {
        // Whatever the key does, it acts on the emoji the pointer chose.
        ThunderstormEmojiPointerSelection.shared.commit(to: model)
        guard model.isInEmojiMode, event.keyCode == 36 || event.keyCode == 76 else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers == [.command] || modifiers == [.option] else { return false }
        guard let emoji = model.emojiLayout.emoji(at: model.emojiSelectionIndex) else { return true }
        if modifiers == [.option] {
            pasteKeepingOpen(emoji)
        } else if EmojiPickerPreferences.copiesToClipboard {
            paste(emoji)
        } else {
            copy(emoji)
        }
        return true
    }

    /// Closes the launcher and puts the emoji on the clipboard.
    static func copy(_ emoji: ThunderstormEmoji) {
        let character = EmojiPickerPreferences.character(for: emoji)
        ThunderstormEmojiUsage.record(emoji)
        ThunderstormWindowController.shared.dismissForExternalAction {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(character, forType: .string)
            ThunderstormStatus.success(String(localized: "Copied to clipboard"))
        }
    }

    /// Closes the launcher and types the emoji into the app behind it,
    /// whatever Emoji Picker's Return does.
    static func paste(_ emoji: ThunderstormEmoji) {
        let character = EmojiPickerPreferences.character(for: emoji)
        ThunderstormEmojiUsage.record(emoji)
        ThunderstormWindowController.shared.dismissForExternalAction {
            ThunderstormTextInsertion.insert(character)
        }
    }

    /// Puts the emoji where the caret is in the app behind the launcher,
    /// without closing the grid: straight into its text field through
    /// Accessibility. An app that does not take text that way gets it the
    /// usual way, and the grid closes. The Accessibility calls run off the
    /// main thread, so an app that is slow to answer never stalls the grid.
    static func pasteKeepingOpen(_ emoji: ThunderstormEmoji) {
        let character = EmojiPickerPreferences.character(for: emoji)
        guard let app = ThunderstormWindowController.shared.pasteTargetApplication else {
            paste(emoji)
            return
        }
        let processIdentifier = app.processIdentifier
        let name = app.localizedName
        Task {
            let inserted = await ThunderstormEmojiAccessibilityInsertion.insert(character, intoProcess: processIdentifier)
            guard inserted else {
                Self.paste(emoji)
                return
            }
            ThunderstormEmojiUsage.record(emoji)
            HapticFeedback.copy()
            if let name {
                ThunderstormStatus.success(String(localized: "Pasted into \(name)"))
            }
        }
    }
}

/// Text into another app's focused field through Accessibility, which works
/// while that app is not in front. Off the main thread, one insertion at a
/// time and in order, by process identifier.
enum ThunderstormEmojiAccessibilityInsertion {
    private static let queue = DispatchQueue(label: "iordv.Droppy.thunderstorm.emoji-insertion", qos: .userInitiated)

    /// How long each check waits for the app. Someone is waiting on a
    /// keystroke, so a short wait.
    private static let timeout: Float = 0.15

    /// How long the insertion itself waits. A slow app (Electron, Xcode)
    /// can take longer to set the text than to answer the checks, and
    /// nothing on this queue holds up the grid.
    private static let insertionTimeout: Float = 0.5

    static func insert(_ text: String, intoProcess processIdentifier: pid_t) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: Self.insertNow(text, intoProcess: processIdentifier))
            }
        }
    }

    private static func insertNow(_ text: String, intoProcess processIdentifier: pid_t) -> Bool {
        // Never Droppy itself: it would be asked to answer its own request.
        guard AXIsProcessTrusted(),
              processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
        let application = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(application, timeout)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let value = focused, CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, timeout)
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue else { return false }
        AXUIElementSetMessagingTimeout(element, insertionTimeout)
        let result = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString)
        // A timeout means the request reached the app, which sets the text
        // once it gets to it. Pasting as well would put the emoji in twice.
        return result == .success || result == .cannotComplete
    }
}
