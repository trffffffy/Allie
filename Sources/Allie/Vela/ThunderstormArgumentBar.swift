import DroppyKit
//
//  ThunderstormArgumentBar.swift
//  Droppy
//
//  The one place the launcher asks for typed values. When an entry needs
//  values before it can run (a quicklink with `{argument}`, a script with
//  arguments, an extension command, a custom command, an AI action), small
//  labelled fields appear inline in the search bar after the entry's name:
//
//  - Tab and ⇧Tab move between the fields.
//  - Return runs once every required field is filled; otherwise it moves to
//    the first empty required field. A required field turns red only after
//    it was visited and left empty.
//  - Escape clears the field; on an empty field it goes back to search.
//  - Delete in an empty field moves to the previous field, and from the
//    first one leaves the bar.
//  - Fields are text, secret (dots) or a dropdown that filters as you type.
//  - Typing an entry's alias or keyword and a space opens its bar, and what
//    follows the space fills the first field.
//
//  An entry provides its fields through `ThunderstormArgumentProviding` on its
//  library provider, or anything can present a request directly with
//  `ThunderstormWindowController.presentArguments(_:standalone:)`.
//

import AppKit
import Combine
import SwiftUI

// MARK: - What an entry asks for

struct ThunderstormArgument: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case text
        /// Typed as dots, never shown, never logged.
        case secret
        case dropdown([Option])
    }

    struct Option: Hashable, Sendable {
        let title: String
        let value: String

        init(title: String, value: String) {
            self.title = title
            self.value = value
        }
    }

    /// Unique within its request; the key its value is handed back under.
    let id: String
    /// What the empty field shows: the argument's name.
    let placeholder: String
    let kind: Kind
    let isRequired: Bool
    /// What the field starts with (for a dropdown, an option's value).
    let defaultValue: String?

    init(id: String, placeholder: String, kind: Kind = .text, isRequired: Bool = true, defaultValue: String? = nil) {
        self.id = id
        self.placeholder = placeholder
        self.kind = kind
        self.isRequired = isRequired
        self.defaultValue = defaultValue
    }

    var options: [Option] {
        if case .dropdown(let options) = kind { return options }
        return []
    }

    var isDropdown: Bool {
        if case .dropdown = kind { return true }
        return false
    }
}

/// The values the bar collected, in field order and by argument id. A
/// field left empty is an empty string.
struct ThunderstormArgumentValues: Sendable {
    let ordered: [String]
    let byID: [String: String]

    subscript(id: String) -> String { byID[id] ?? "" }
}

/// One entry's request for values.
struct ThunderstormArgumentRequest {
    enum Completion: Sendable {
        /// The panel closes, then the entry runs (it acts on the app
        /// behind: opens a link, pastes, runs a script).
        case closesPanel
        /// The entry runs with the panel up (it opens a screen of its own).
        case keepsPanelOpen
    }

    /// The command it runs (its library command id), for ranking.
    let commandID: String
    let title: String
    let symbolName: String
    /// The row whose icon the bar shows, when it has one.
    var iconSource: ThunderstormSearchResult?
    let arguments: [ThunderstormArgument]
    /// The footer's primary button; "Run" when nil.
    var actionTitle: String?
    var completion: Completion = .closesPanel
    let perform: @MainActor @Sendable (ThunderstormArgumentValues) -> Void

    init(
        commandID: String,
        title: String,
        symbolName: String,
        iconSource: ThunderstormSearchResult? = nil,
        arguments: [ThunderstormArgument],
        actionTitle: String? = nil,
        completion: Completion = .closesPanel,
        perform: @escaping @MainActor @Sendable (ThunderstormArgumentValues) -> Void
    ) {
        self.commandID = commandID
        self.title = title
        self.symbolName = symbolName
        self.iconSource = iconSource
        self.arguments = arguments
        self.actionTitle = actionTitle
        self.completion = completion
        self.perform = perform
    }
}

/// A library provider whose commands take values.
@MainActor
protocol ThunderstormArgumentProviding: ThunderstormLibraryProvider {
    /// The request for `commandID`, or nil when it needs no values or the
    /// id already carries them (a row with its argument filled in).
    func argumentRequest(for commandID: String) -> ThunderstormArgumentRequest?

    /// The command a keyword or alias names, for "keyword, then Space".
    func argumentCommandID(forKeyword keyword: String) -> String?
}

extension ThunderstormArgumentProviding {
    func argumentCommandID(forKeyword keyword: String) -> String? { nil }
}

/// Where the launcher looks for a request.
@MainActor
enum ThunderstormArguments {
    /// Requests for rows that are not a library provider's commands.
    private static var resolvers: [(ThunderstormSearchResult) -> ThunderstormArgumentRequest?] = []

    static func registerResolver(_ resolver: @escaping (ThunderstormSearchResult) -> ThunderstormArgumentRequest?) {
        resolvers.append(resolver)
    }

    /// What `result` needs before it can run, or nil when it runs as it is.
    static func request(for result: ThunderstormSearchResult) -> ThunderstormArgumentRequest? {
        if let commandID = result.commandID, var request = Self.request(forCommandID: commandID) {
            if request.iconSource == nil { request.iconSource = result }
            return request
        }
        for resolver in resolvers {
            if let request = resolver(result), !request.arguments.isEmpty { return request }
        }
        return nil
    }

    static func request(forCommandID commandID: String) -> ThunderstormArgumentRequest? {
        guard let provider = ThunderstormLibrary.provider(for: commandID) as? ThunderstormArgumentProviding,
              let request = provider.argumentRequest(for: commandID),
              !request.arguments.isEmpty else { return nil }
        return request
    }

    /// What the entry `entryID` (`ThunderstormEntryID`) needs, when it is a
    /// command that takes values.
    static func request(forEntryID entryID: String) -> ThunderstormArgumentRequest? {
        guard let commandID = ThunderstormEntryID.commandID(of: entryID) else { return nil }
        return Self.request(forCommandID: commandID)
    }

    /// The entry a typed alias (any entry's, from the entry store) or a
    /// provider's keyword names, when that entry takes values.
    static func request(forKeyword keyword: String) -> ThunderstormArgumentRequest? {
        let trimmed = keyword.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        if let entry = ThunderstormEntryStore.shared.aliasArgument(in: trimmed + " "),
           ThunderstormStringUtilities.normalized(entry.alias) == ThunderstormStringUtilities.normalized(trimmed),
           let request = Self.request(forEntryID: entry.entryID) {
            return request
        }
        for provider in ThunderstormLibrary.providers {
            guard let provider = provider as? ThunderstormArgumentProviding,
                  let commandID = provider.argumentCommandID(forKeyword: trimmed),
                  let request = Self.request(forCommandID: commandID) else { continue }
            return request
        }
        return nil
    }

    /// "keyword rest": the keyword's entry, with the rest for its first
    /// field. Nil unless the first word names an entry that takes values.
    static func request(forTypedText text: String) -> (request: ThunderstormArgumentRequest, prefill: String)? {
        let trimmedLeading = String(text.drop(while: { $0 == " " }))
        guard let space = trimmedLeading.firstIndex(of: " ") else { return nil }
        let head = String(trimmedLeading[..<space])
        let rest = String(trimmedLeading[trimmedLeading.index(after: space)...])
        guard let request = Self.request(forKeyword: head) else { return nil }
        return (request, rest)
    }
}

// MARK: - The bar's state

@MainActor
final class ThunderstormArgumentBarState: ObservableObject {
    let request: ThunderstormArgumentRequest
    /// What each field holds as typed.
    @Published private(set) var texts: [String]
    /// The option each dropdown is set to.
    @Published private(set) var chosen: [String?]
    @Published private(set) var focusedIndex = 0
    /// Fields the keyboard has been in and left.
    @Published private(set) var visited: Set<Int> = []
    /// The highlighted row of the focused dropdown's options.
    @Published private(set) var highlightedOption = 0
    /// The search text to put back when the bar is left.
    let restoreQuery: String
    /// Opened by a hotkey: leaving the bar closes the panel.
    let isStandalone: Bool
    /// Running it teaches the ranking: not when a hotkey or a number key
    /// opened it, which is a habit rather than a choice among matches.
    let teachesRanking: Bool

    init(
        request: ThunderstormArgumentRequest,
        prefill: String? = nil,
        restoreQuery: String,
        isStandalone: Bool,
        teachesRanking: Bool? = nil
    ) {
        self.request = request
        self.restoreQuery = restoreQuery
        self.isStandalone = isStandalone
        self.teachesRanking = teachesRanking ?? !isStandalone
        var texts: [String] = []
        var chosen: [String?] = []
        for argument in request.arguments {
            if argument.isDropdown {
                let option = argument.options.first { $0.value == argument.defaultValue }
                texts.append(option?.title ?? "")
                chosen.append(option?.value)
            } else {
                texts.append(argument.defaultValue ?? "")
                chosen.append(nil)
            }
        }
        if let prefill, !prefill.isEmpty, !texts.isEmpty {
            texts[0] = prefill
            if request.arguments[0].isDropdown {
                chosen[0] = request.arguments[0].options.first {
                    $0.title.compare(prefill, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                }?.value
            }
        }
        self.texts = texts
        self.chosen = chosen
        // The first field still waiting for something.
        focusedIndex = texts.firstIndex(where: \.isEmpty) ?? 0
    }

    var arguments: [ThunderstormArgument] { request.arguments }

    var focusedArgument: ThunderstormArgument? {
        arguments.indices.contains(focusedIndex) ? arguments[focusedIndex] : nil
    }

    // MARK: Editing

    func text(at index: Int) -> String {
        texts.indices.contains(index) ? texts[index] : ""
    }

    func setText(_ text: String, at index: Int) {
        guard texts.indices.contains(index), texts[index] != text else { return }
        texts[index] = text
        if arguments[index].isDropdown {
            // Typing filters; the choice holds only while the text is its title.
            if let value = chosen[index], arguments[index].options.first(where: { $0.value == value })?.title != text {
                chosen[index] = nil
            }
            highlightedOption = 0
        }
    }

    func binding(at index: Int) -> Binding<String> {
        Binding(
            get: { [weak self] in self?.text(at: index) ?? "" },
            set: { [weak self] in self?.setText($0, at: index) }
        )
    }

    /// The keyboard went to a field by a click.
    func focus(_ index: Int) {
        guard arguments.indices.contains(index), index != focusedIndex else { return }
        commitTypedOption()
        visited.insert(focusedIndex)
        focusedIndex = index
        highlightedOption = 0
    }

    func moveFocus(by step: Int) {
        guard !arguments.isEmpty else { return }
        commitTypedOption()
        visited.insert(focusedIndex)
        focusedIndex = (focusedIndex + step + arguments.count) % arguments.count
        highlightedOption = 0
    }

    func clearFocused() {
        guard texts.indices.contains(focusedIndex) else { return }
        texts[focusedIndex] = ""
        chosen[focusedIndex] = nil
        highlightedOption = 0
    }

    // MARK: Dropdowns

    /// The focused dropdown's options that hold what is typed (all of them
    /// while the text is the chosen option's title, or nothing is typed).
    var visibleOptions: [ThunderstormArgument.Option] {
        guard let argument = focusedArgument, argument.isDropdown else { return [] }
        let typed = text(at: focusedIndex).trimmingCharacters(in: .whitespaces)
        if typed.isEmpty || chosen[focusedIndex] != nil { return argument.options }
        return argument.options.filter { $0.title.localizedStandardContains(typed) }
    }

    var showsOptions: Bool { focusedArgument?.isDropdown == true }

    func moveHighlight(by step: Int) {
        let count = visibleOptions.count
        guard count > 0 else { return }
        highlightedOption = (highlightedOption + step + count) % count
    }

    func choose(_ option: ThunderstormArgument.Option) {
        guard texts.indices.contains(focusedIndex) else { return }
        texts[focusedIndex] = option.title
        chosen[focusedIndex] = option.value
        highlightedOption = 0
    }

    /// Leaving a dropdown with something typed takes the highlighted option.
    private func commitTypedOption() {
        guard showsOptions, chosen[focusedIndex] == nil,
              !text(at: focusedIndex).trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let options = visibleOptions
        guard !options.isEmpty else { return }
        choose(options[min(highlightedOption, options.count - 1)])
    }

    // MARK: Values

    func value(at index: Int) -> String {
        guard arguments.indices.contains(index) else { return "" }
        if arguments[index].isDropdown {
            if let value = chosen[index] { return value }
            let typed = text(at: index)
            return arguments[index].options.first {
                $0.title.compare(typed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }?.value ?? ""
        }
        return text(at: index)
    }

    func isMissing(_ index: Int) -> Bool {
        guard arguments.indices.contains(index), arguments[index].isRequired else { return false }
        return value(at: index).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Red only once the field was visited and left empty.
    func showsError(at index: Int) -> Bool {
        visited.contains(index) && index != focusedIndex && isMissing(index)
    }

    var firstMissingRequired: Int? {
        arguments.indices.first(where: isMissing)
    }

    /// Moves the keyboard to the first empty required field. False when
    /// every required field is filled, so the entry can run.
    func revealMissingRequired() -> Bool {
        guard let missing = firstMissingRequired else { return false }
        if missing != focusedIndex {
            commitTypedOption()
            visited.insert(focusedIndex)
            focusedIndex = missing
            highlightedOption = 0
        } else {
            visited.insert(focusedIndex)
        }
        return true
    }

    var values: ThunderstormArgumentValues {
        var ordered: [String] = []
        var byID: [String: String] = [:]
        for index in arguments.indices {
            let value = value(at: index)
            ordered.append(value)
            byID[arguments[index].id] = value
        }
        return ThunderstormArgumentValues(ordered: ordered, byID: byID)
    }

    // MARK: Keys

    enum KeyOutcome {
        /// The bar used the key.
        case handled
        /// Typing: the key goes on to the field.
        case passThrough
        /// Run the entry.
        case submit
        /// Back to search (or, standalone, close the panel).
        case leave
    }

    /// Every key while the bar is up comes here first.
    func handle(_ event: NSEvent) -> KeyOutcome {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        case 48: // Tab, ⇧Tab
            guard modifiers.isEmpty || modifiers == [.shift] else { return .passThrough }
            moveFocus(by: modifiers.contains(.shift) ? -1 : 1)
            return .handled
        case 36, 76: // Return
            guard modifiers.isEmpty || modifiers == [.command] else { return .passThrough }
            if showsOptions, chosen[focusedIndex] == nil {
                let options = visibleOptions
                if !text(at: focusedIndex).isEmpty, !options.isEmpty {
                    choose(options[min(highlightedOption, options.count - 1)])
                }
            }
            return revealMissingRequired() ? .handled : .submit
        case 53: // Escape
            guard modifiers.isEmpty else { return .passThrough }
            if !text(at: focusedIndex).isEmpty || chosen.indices.contains(focusedIndex) && chosen[focusedIndex] != nil {
                clearFocused()
                return .handled
            }
            return .leave
        case 51: // Delete
            guard modifiers.isEmpty, text(at: focusedIndex).isEmpty else { return .passThrough }
            if focusedIndex == 0 { return .leave }
            moveFocus(by: -1)
            return .handled
        case 125, 126: // ↓ ↑ through a dropdown's options
            guard modifiers.isEmpty, showsOptions else { return .passThrough }
            moveHighlight(by: event.keyCode == 125 ? 1 : -1)
            return .handled
        default:
            if modifiers == [.control], showsOptions {
                // ⌃N ⌃P, as in every list of the launcher.
                if ThunderstormKeyChord.nextRow.matches(event) { moveHighlight(by: 1); return .handled }
                if ThunderstormKeyChord.previousRow.matches(event) { moveHighlight(by: -1); return .handled }
            }
            return .passThrough
        }
    }
}

// MARK: - The bar

/// The entry's name in a pill, then one field per argument, in the search
/// bar where the search field was.
struct ThunderstormArgumentBarView: View {
    @ObservedObject var state: ThunderstormArgumentBarState

    private typealias Style = ThunderstormStyle

    /// How much of a dropdown field's text end its arrows keep clear.
    private static var dropdownArrowRoom: CGFloat { Style.scaled(14) }

    var body: some View {
        HStack(spacing: Style.Gap.snug) {
            titlePill
            ForEach(Array(state.arguments.enumerated()), id: \.element.id) { index, argument in
                field(argument, at: index)
            }
            Spacer(minLength: 0)
        }
        // The fields are the system's own, as tall as AppKit draws them for
        // their font; the title pill stretches to the same height, so the
        // row lines up whatever the launcher size.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: .infinity)
    }

    private var titlePill: some View {
        HStack(spacing: Style.Gap.snug) {
            ThunderstormArgumentEntryIcon(request: state.request)
            Text(verbatim: state.request.title)
                .font(Style.Fonts.chip)
                .lineLimit(1)
        }
        .foregroundStyle(Style.Ink.primary)
        .padding(.horizontal, Style.Gap.relaxed)
        .padding(.vertical, Style.Gap.hair)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.footerButton, style: .continuous)
                .fill(Style.Ink.selectedRow)
        )
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
    }

    private func field(_ argument: ThunderstormArgument, at index: Int) -> some View {
        let isFocused = state.focusedIndex == index
        let showsError = state.showsError(at: index)
        let placeholder = argument.isRequired
            ? argument.placeholder
            : String(localized: "\(argument.placeholder) (optional)")
        // The system's own rounded field and focus ring draw it; a missing
        // value shows as its placeholder in red with a warning glyph, never
        // a box drawn around it. A dropdown's arrows sit inside the bezel,
        // where a pop-up keeps them, and the text stops short of them.
        return HStack(spacing: Style.Gap.tight) {
            ThunderstormInlineField(
                text: state.binding(at: index),
                placeholder: placeholder,
                role: .argument,
                isSecure: argument.kind == .secret,
                isFocused: isFocused,
                showsError: showsError,
                trailingInset: argument.isDropdown ? Self.dropdownArrowRoom : 0,
                onFocus: { state.focus(index) }
            )
            .id("\(argument.id)|\(argument.kind == .secret)")
            .overlay(alignment: .trailing) {
                if argument.isDropdown {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: Style.scaled(9), weight: .semibold))
                        .foregroundStyle(Style.Ink.tertiary)
                        .padding(.trailing, Style.Gap.snug)
                        // A click on the arrows is a click in the field.
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            if showsError {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: Style.scaled(11), weight: .semibold))
                    .foregroundStyle(.red)
                    .transition(.opacity)
                    .accessibilityLabel(Text("Required"))
            }
        }
        .frame(minWidth: Style.Metric.argumentFieldMinWidth, maxWidth: Style.Metric.argumentFieldMaxWidth)
        .animation(.easeOut(duration: ThunderstormStyle.Motion.hoverFade), value: showsError)
    }
}

/// The entry's own icon when its row has one, its symbol otherwise.
private struct ThunderstormArgumentEntryIcon: View {
    let request: ThunderstormArgumentRequest

    @State private var loaded: NSImage?

    var body: some View {
        Group {
            if let image = loaded ?? request.iconSource.flatMap({ ThunderstormIconProvider.shared.iconIfAvailable(for: $0) }) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: request.symbolName)
                    .font(.system(size: ThunderstormStyle.scaled(11), weight: .semibold))
                    .foregroundStyle(ThunderstormStyle.Ink.secondary)
            }
        }
        .frame(width: ThunderstormStyle.scaled(16), height: ThunderstormStyle.scaled(16))
        .task(id: request.commandID) {
            guard loaded == nil, let source = request.iconSource,
                  ThunderstormIconProvider.shared.iconIfAvailable(for: source) == nil,
                  let image = try? await ThunderstormIconProvider.shared.loadIcon(for: source),
                  !Task.isCancelled else { return }
            loaded = image
        }
    }
}

/// The focused dropdown's options, under the bar.
struct ThunderstormArgumentOptionsList: View {
    @ObservedObject var state: ThunderstormArgumentBarState

    private typealias Style = ThunderstormStyle

    /// Height for `count` rows, up to the menu's scrolling limit.
    static func height(for count: Int) -> CGFloat {
        guard count > 0 else { return Style.Metric.menuItemHeight + Style.Gap.tight * 2 }
        let rows = CGFloat(count) * (Style.Metric.menuItemHeight + Style.Metric.menuItemGap)
        return min(rows, Style.Metric.menuListMaxHeight) + Style.Gap.tight * 2
    }

    var body: some View {
        let options = state.visibleOptions
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: Style.Metric.menuItemGap) {
                    if options.isEmpty {
                        Text(verbatim: String(localized: "No matching options"))
                            .font(Style.Fonts.menuItem)
                            .foregroundStyle(Style.Ink.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: Style.Metric.menuItemHeight)
                            .padding(.horizontal, Style.Gap.standard)
                    }
                    ForEach(Array(options.enumerated()), id: \.element.value) { index, option in
                        optionRow(option, isHighlighted: index == state.highlightedOption)
                            .id(index)
                    }
                }
                .padding(Style.Gap.tight)
            }
            .onChange(of: state.highlightedOption) { _, index in
                proxy.scrollTo(index)
            }
        }
    }

    private func optionRow(_ option: ThunderstormArgument.Option, isHighlighted: Bool) -> some View {
        HStack(spacing: Style.Gap.standard) {
            Text(verbatim: option.title)
                .font(Style.Fonts.menuItem)
                .foregroundStyle(Style.Ink.primary)
                .lineLimit(1)
            Spacer(minLength: Style.Gap.standard)
            if state.value(at: state.focusedIndex) == option.value {
                Image(systemName: "checkmark")
                    .font(.system(size: Style.scaled(11), weight: .semibold))
                    .foregroundStyle(Style.Ink.secondary)
            }
        }
        .padding(.horizontal, Style.Gap.standard)
        .frame(height: Style.Metric.menuItemHeight)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.menuItem, style: .continuous)
                .fill(isHighlighted ? Style.Ink.hoveredMenuItem : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { state.choose(option) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// While no dropdown is open: what the bar is for, under it.
struct ThunderstormArgumentHint: View {
    let request: ThunderstormArgumentRequest

    var body: some View {
        ThunderstormEmptyResults(
            text: String(localized: "Fill in the fields, then press Return."),
            symbolName: request.symbolName
        )
    }
}
