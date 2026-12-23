import DroppyKit
//
//  ThunderstormTranslatorScreen.swift
//  Droppy
//
//  The translator: Translate run with nothing selected, or ⌘K Translate on
//  a text row. Two columns, what is typed in the search field on the left
//  and its translation on the right, translated a moment after typing
//  stops. It translates into the Mac's language (or the one in Settings);
//  text that is already in that language goes the other way on its own.
//
//  Keys: ↵ copies the translation, ⌘↵ pastes it into the app behind the
//  launcher, ⌘S swaps the languages (and puts the translation in the
//  field), ⌘L chooses the language to translate into, ⇧⌘L the language to
//  translate from.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class ThunderstormTranslatorScreen: ThunderstormScreen {
    static let screenID = "ai.translator"

    enum Phase: Equatable {
        case idle
        case translating
        case done
        case failed(String)
    }

    @Published private(set) var translation = ""
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var plan: ThunderstormTranslation.Plan?
    /// Who translated: "On this Mac", or a model's name.
    @Published private(set) var engineName = ""
    /// Chosen here; nil follows Settings and the text.
    @Published private(set) var chosenTarget: Locale.Language?
    @Published private(set) var chosenSource: Locale.Language?
    @Published private(set) var languages: [Locale.Language] = ThunderstormTranslation.commonIdentifiers.map { Locale.Language(identifier: $0) }

    let translationQueue = ThunderstormTranslationQueue()
    private var pending: Task<Void, Never>?
    private var modelTask: Task<Void, Never>?
    private var modelPublishTask: Task<Void, Never>?
    private var modelOutput = ""
    private var generation = 0

    init(text: String? = nil) {
        super.init(
            id: Self.screenID,
            title: String(localized: "Translate"),
            symbolName: "translate",
            searchPlaceholder: String(localized: "Type or paste text to translate…")
        )
        Task { @MainActor [weak self] in
            let languages = await ThunderstormTranslation.languages()
            self?.languages = languages
        }
        if let text, !text.isEmpty {
            query = text
        }
    }

    /// Opens the translator: over what the launcher shows, or on its own
    /// when the launcher is closed.
    static func open(text: String? = nil) {
        let controller = ThunderstormWindowController.shared
        if controller.isVisible, !controller.isClosing {
            controller.push(ThunderstormTranslatorScreen(text: text))
            return
        }
        controller.showStandalone(key: ThunderstormHotkeysFeature.screenPrefix + screenID) { _ in
            controller.palette.push(ThunderstormTranslatorScreen(text: text))
        }
    }

    // MARK: Translating

    override func queryDidChange(_ query: String) {
        schedule()
    }

    private func schedule(after delay: Duration = .milliseconds(350)) {
        pending?.cancel()
        cancelModelTranslation()
        generation += 1
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            translation = ""
            phase = .idle
            plan = nil
            engineName = ""
            translationQueue.job = nil
            return
        }
        let generation = self.generation
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, generation == self.generation else { return }
            await self.translate(text, generation: generation)
        }
    }

    private func translate(_ text: String, generation: Int) async {
        let plan = ThunderstormTranslation.plan(for: text, target: chosenTarget, source: chosenSource)
        self.plan = plan
        phase = .translating
        let engine = await ThunderstormTranslation.engine(for: text, source: plan.source, target: plan.target)
        guard !Task.isCancelled, generation == self.generation else { return }
        switch engine {
        case .onDevice:
            engineName = String(localized: "On this Mac")
            translationQueue.job = ThunderstormTranslationJob(text: text, source: plan.source, target: plan.target) { [weak self] result in
                guard let self, generation == self.generation else { return }
                switch result {
                case .success(let output):
                    if let source = output.source {
                        ThunderstormTranslationSettings.shared.noteSource(source)
                        self.plan?.source = source
                    }
                    self.translation = output.text
                    self.phase = .done
                case .failure(let error):
                    if ThunderstormTranslation.shouldUseModel(after: error),
                       case .model(let model) = ThunderstormTranslation.fallbackEngine() {
                        self.translateWithModel(text, into: plan.target, model: model, generation: generation)
                    } else if !(error is CancellationError) {
                        self.phase = .failed(ThunderstormQuickActions.message(for: error))
                    }
                }
            }
        case .model(let model):
            translateWithModel(text, into: plan.target, model: model, generation: generation)
        case .unavailable(let message):
            phase = .failed(message)
        }
    }

    private func translateWithModel(_ text: String, into target: Locale.Language, model: ThunderstormAIModel, generation: Int) {
        engineName = model.name
        translation = ""
        modelOutput = ""
        let stream = ThunderstormTranslation.modelStream(text, into: target, model: model)
        modelTask = Task { @MainActor [weak self] in
            do {
                for try await delta in stream {
                    guard !Task.isCancelled, let self, generation == self.generation else { return }
                    self.appendModelOutput(delta, generation: generation)
                }
                guard !Task.isCancelled, let self, generation == self.generation else { return }
                self.cancelModelPublication()
                self.translation = ThunderstormQuickActionPrompts.finished(self.modelOutput, source: text)
                self.modelOutput = ""
                self.modelTask = nil
                self.phase = .done
            } catch {
                guard !Task.isCancelled, let self, generation == self.generation else { return }
                self.cancelModelPublication()
                self.publishModelOutput()
                self.modelOutput = ""
                self.modelTask = nil
                guard !(error is CancellationError) else { return }
                self.phase = .failed(ThunderstormQuickActions.message(for: error))
            }
        }
    }

    /// Keep one raw buffer while streaming, and redraw at the quick actions'
    /// 40 ms cadence instead of rebuilding the full translation per token.
    private func appendModelOutput(_ delta: String, generation: Int) {
        modelOutput += delta
        guard modelPublishTask == nil else { return }
        modelPublishTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(40))
            } catch {
                return
            }
            guard !Task.isCancelled, let self, generation == self.generation else { return }
            self.modelPublishTask = nil
            self.publishModelOutput()
        }
    }

    private func publishModelOutput() {
        let text = ThunderstormQuickActionPrompts.streamingText(modelOutput)
        if text != translation { translation = text }
    }

    private func cancelModelPublication() {
        modelPublishTask?.cancel()
        modelPublishTask = nil
    }

    private func cancelModelTranslation() {
        guard modelTask != nil else { return }
        modelTask?.cancel()
        modelTask = nil
        cancelModelPublication()
        // Preserve everything received before cancellation, including the
        // last batch that had not yet reached its publication turn.
        publishModelOutput()
        modelOutput = ""
    }

    override func willDisappear() {
        pending?.cancel()
        pending = nil
        cancelModelTranslation()
    }

    // MARK: Doing

    func choose(_ language: Locale.Language?, for side: ThunderstormTranslatorLanguageScreen.Side) {
        switch side {
        case .source: chosenSource = language
        case .target: chosenTarget = language
        }
        schedule(after: .zero)
    }

    func swapLanguages() {
        guard let plan else {
            ThunderstormStatus.neutral(String(localized: "Type something to translate first."))
            return
        }
        chosenTarget = plan.source ?? ThunderstormTranslationSettings.shared.target
        chosenSource = plan.target
        if !translation.isEmpty, phase == .done {
            // `query` asks for a new translation itself.
            query = translation
        } else {
            schedule(after: .zero)
        }
    }

    func copyTranslation() {
        guard !translation.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(translation, forType: .string)
        HapticFeedback.copy()
        ThunderstormWindowController.shared.close()
        ThunderstormStatus.success(String(localized: "Translation copied"))
    }

    func pasteTranslation() {
        let text = translation
        guard !text.isEmpty else { return }
        ThunderstormWindowController.shared.dismissForExternalAction {
            ThunderstormTextInsertion.paste(text)
        }
    }

    func copyOriginal() {
        let text = query
        guard !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        HapticFeedback.copy()
        ThunderstormStatus.success(String(localized: "Original copied"))
    }

    func chooseLanguage(_ side: ThunderstormTranslatorLanguageScreen.Side) {
        ThunderstormWindowController.shared.palette.push(ThunderstormTranslatorLanguageScreen(side: side, translator: self))
    }

    // MARK: Screen

    override func makeBody() -> AnyView {
        AnyView(ThunderstormTranslatorView(screen: self))
    }

    override var primaryAction: ThunderstormMenuItem? {
        guard !translation.isEmpty else { return nil }
        return ThunderstormMenuItem(id: "translator.copy", title: String(localized: "Copy Translation"), symbolName: "doc.on.doc", shortcut: ["↵"]) { [weak self] in
            self?.copyTranslation()
        }
    }

    override var actionsTitle: String? { String(localized: "Translate") }

    override var actions: [ThunderstormMenuItem] {
        var menu: [ThunderstormMenuItem] = []
        if let primary = primaryAction { menu.append(primary) }
        if !translation.isEmpty {
            menu.append(ThunderstormMenuItem(
                id: "translator.paste",
                title: String(localized: "Paste Translation"),
                symbolName: "doc.on.clipboard",
                chord: ThunderstormKeyChord(.returnKey, [.command])
            ) { [weak self] in
                self?.pasteTranslation()
            })
        }
        menu.append(ThunderstormMenuItem(
            id: "translator.swap",
            title: String(localized: "Swap Languages"),
            symbolName: "arrow.left.arrow.right",
            startsSection: true,
            chord: ThunderstormKeyChord("s", [.command])
        ) { [weak self] in
            self?.swapLanguages()
        })
        menu.append(ThunderstormMenuItem(
            id: "translator.target",
            title: String(localized: "Translate Into…"),
            symbolName: "globe",
            chord: ThunderstormKeyChord("l", [.command])
        ) { [weak self] in
            self?.chooseLanguage(.target)
        })
        menu.append(ThunderstormMenuItem(
            id: "translator.source",
            title: String(localized: "Translate From…"),
            symbolName: "text.magnifyingglass",
            chord: ThunderstormKeyChord("l", [.command, .shift])
        ) { [weak self] in
            self?.chooseLanguage(.source)
        })
        if !query.isEmpty {
            menu.append(ThunderstormMenuItem(
                id: "translator.copyOriginal",
                title: String(localized: "Copy Original"),
                symbolName: "doc.on.doc",
                startsSection: true,
                chord: ThunderstormKeyChord("c", [.command, .shift])
            ) { [weak self] in
                self?.copyOriginal()
            })
        }
        menu.append(ThunderstormMenuItem(
            id: "translator.settings",
            title: String(localized: "Quick Action Settings…"),
            symbolName: "gearshape",
            startsSection: true
        ) {
            ThunderstormQuickActionsSettingsPage.open()
        })
        return menu
    }
}

// MARK: - The two columns

private struct ThunderstormTranslatorView: View {
    @ObservedObject var screen: ThunderstormTranslatorScreen

    private typealias Style = ThunderstormStyle

    var body: some View {
        VStack(spacing: 0) {
            languageBar
            HStack(alignment: .top, spacing: Style.Gap.standard) {
                column {
                    if screen.query.isEmpty {
                        Text(verbatim: String(localized: "Type or paste text to translate…"))
                            .foregroundStyle(Style.Ink.tertiary)
                    } else {
                        Text(verbatim: screen.query)
                            .foregroundStyle(Style.Ink.primary)
                            .textSelection(.enabled)
                    }
                }
                column {
                    translationContent
                }
            }
            .padding(.horizontal, Style.Gap.wide)
            .padding(.top, Style.Gap.snug)
            statusLine
        }
        .padding(.bottom, Style.Metric.footerHeight)
        .thunderstormTranslationTask(screen.translationQueue)
    }

    // MARK: Languages

    private var languageBar: some View {
        HStack(spacing: Style.Gap.snug) {
            languageMenu(
                title: sourceTitle,
                options: screen.languages,
                includesDetect: true,
                select: { screen.choose($0, for: .source) }
            )
            Button {
                screen.swapLanguages()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: Style.scaled(11), weight: .semibold))
                    .foregroundStyle(Style.Ink.secondary)
                    .frame(width: Style.scaled(26), height: Style.scaled(22))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "Swap Languages"))
            .accessibilityLabel(Text(verbatim: String(localized: "Swap Languages")))
            languageMenu(
                title: targetTitle,
                options: screen.languages,
                includesDetect: false,
                select: { screen.choose($0, for: .target) }
            )
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Style.Gap.wide)
        .padding(.top, Style.Gap.standard)
    }

    private var sourceTitle: String {
        if let chosen = screen.chosenSource { return ThunderstormTranslation.displayName(chosen) }
        if let detected = screen.plan?.source {
            return String(localized: "\(ThunderstormTranslation.displayName(detected)), detected")
        }
        return String(localized: "Detect language")
    }

    private var targetTitle: String {
        if let plan = screen.plan { return ThunderstormTranslation.displayName(plan.target) }
        return ThunderstormTranslation.displayName(screen.chosenTarget ?? ThunderstormTranslationSettings.shared.target)
    }

    private func languageMenu(
        title: String,
        options: [Locale.Language],
        includesDetect: Bool,
        select: @escaping @MainActor (Locale.Language?) -> Void
    ) -> some View {
        Menu {
            if includesDetect {
                Button(String(localized: "Detect language")) { select(nil) }
                Divider()
            }
            ForEach(options, id: \.minimalIdentifier) { language in
                Button(ThunderstormTranslation.displayName(language)) { select(language) }
            }
        } label: {
            HStack(spacing: Style.Gap.tight) {
                Text(verbatim: title)
                    .font(Style.Fonts.chip)
                    .foregroundStyle(Style.Ink.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: Style.scaled(8), weight: .bold))
                    .foregroundStyle(Style.Ink.tertiary)
            }
            .padding(.horizontal, Style.Gap.standard)
            .frame(height: Style.scaled(24))
            .background(Capsule().fill(Style.Ink.controlFill))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    // MARK: Columns

    private func column<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            content()
                .font(.system(size: Style.scaled(14)))
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(Style.Gap.loose)
        }
        .scrollIndicators(.automatic)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                .fill(Style.Ink.iconBackdrop)
        )
    }

    @ViewBuilder
    private var translationContent: some View {
        switch screen.phase {
        case .idle:
            Text(verbatim: String(localized: "The translation shows here."))
                .foregroundStyle(Style.Ink.tertiary)
        case .translating where screen.translation.isEmpty:
            HStack(spacing: Style.Gap.snug) {
                ProgressView()
                    .controlSize(.small)
                Text(verbatim: String(localized: "Translating…"))
                    .foregroundStyle(Style.Ink.tertiary)
            }
        case .failed(let message):
            Text(verbatim: message)
                .foregroundStyle(Style.Ink.secondary)
        default:
            Text(verbatim: screen.translation)
                .foregroundStyle(Style.Ink.primary)
                .textSelection(.enabled)
        }
    }

    // MARK: Status

    @ViewBuilder
    private var statusLine: some View {
        HStack(spacing: Style.Gap.snug) {
            if let plan = screen.plan, plan.turnedAround, let source = plan.source {
                Image(systemName: "arrow.uturn.left")
                Text(verbatim: String(localized: "Already in \(ThunderstormTranslation.displayName(source)), so into \(ThunderstormTranslation.displayName(plan.target))."))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if !screen.engineName.isEmpty {
                Text(verbatim: screen.engineName)
                    .lineLimit(1)
            }
        }
        .font(Style.Fonts.listAccessory)
        .foregroundStyle(Style.Ink.tertiary)
        .padding(.horizontal, Style.Gap.wide)
        .frame(height: Style.scaled(26))
    }
}

// MARK: - Choosing a language

/// ⌘L and ⇧⌘L in the translator: every language, filtered as you type.
@MainActor
final class ThunderstormTranslatorLanguageScreen: ThunderstormScreen {
    enum Side {
        case source
        case target
    }

    struct Option: Identifiable, Equatable {
        let id: String
        let title: String
        /// Nil for "Detect language".
        let language: Locale.Language?
    }

    let side: Side
    private weak var translator: ThunderstormTranslatorScreen?
    @Published private(set) var options: [Option] = []
    @Published private(set) var selectedID: String?
    @Published private(set) var revealToken = 0
    private var all: [Option] = []

    init(side: Side, translator: ThunderstormTranslatorScreen) {
        self.side = side
        self.translator = translator
        super.init(
            id: "ai.translator.language",
            title: side == .source ? String(localized: "Translate From") : String(localized: "Translate Into"),
            symbolName: "globe",
            searchPlaceholder: String(localized: "Search languages…")
        )
        build(from: translator.languages)
        selectedID = side == .source
            ? (translator.chosenSource?.minimalIdentifier ?? Self.detectID)
            : (translator.plan?.target ?? translator.chosenTarget ?? ThunderstormTranslationSettings.shared.target).minimalIdentifier
        refresh()
    }

    private static let detectID = "detect"

    private func build(from languages: [Locale.Language]) {
        var options: [Option] = []
        if side == .source {
            options.append(Option(id: Self.detectID, title: String(localized: "Detect language"), language: nil))
        }
        options += languages.map { Option(id: $0.minimalIdentifier, title: ThunderstormTranslation.displayName($0), language: $0) }
        all = options
    }

    private func refresh() {
        let needle = query.trimmingCharacters(in: .whitespaces)
        options = needle.isEmpty ? all : all.filter { $0.title.localizedStandardContains(needle) || $0.id.localizedStandardContains(needle) }
        if selectedID == nil || !options.contains(where: { $0.id == selectedID }) {
            selectedID = options.first?.id
        }
        revealToken &+= 1
    }

    override func queryDidChange(_ query: String) {
        refresh()
    }

    var selected: Option? {
        options.first { $0.id == selectedID }
    }

    func select(_ id: String) {
        selectedID = id
    }

    func move(by step: Int) {
        guard !options.isEmpty else { return }
        let index = options.firstIndex { $0.id == selectedID } ?? -1
        selectedID = options[min(max(index + step, 0), options.count - 1)].id
        revealToken &+= 1
    }

    func choose(_ option: Option? = nil) {
        guard let option = option ?? selected else { return }
        let translator = self.translator
        ThunderstormWindowController.shared.palette.pop()
        translator?.choose(option.language, for: side)
    }

    override func makeBody() -> AnyView {
        AnyView(ThunderstormTranslatorLanguageView(screen: self))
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
        case 36, 76:
            choose()
            return true
        default:
            return false
        }
    }

    override var primaryAction: ThunderstormMenuItem? {
        guard selected != nil else { return nil }
        return ThunderstormMenuItem(id: "translator.useLanguage", title: String(localized: "Choose"), symbolName: "checkmark", shortcut: ["↵"]) { [weak self] in
            self?.choose()
        }
    }

    override var actions: [ThunderstormMenuItem] {
        primaryAction.map { [$0] } ?? []
    }
}

private struct ThunderstormTranslatorLanguageView: View {
    @ObservedObject var screen: ThunderstormTranslatorLanguageScreen

    private typealias Style = ThunderstormStyle

    var body: some View {
        Group {
            if screen.options.isEmpty {
                ThunderstormEmptyResults(text: String(localized: "No languages match."), symbolName: "globe")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(screen.options) { option in
                                row(option)
                                    .id(option.id)
                            }
                        }
                        .padding(.horizontal, Style.Gap.standard)
                        .padding(.vertical, Style.Gap.tight)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: screen.revealToken) { _, _ in
                        if let id = screen.selectedID { proxy.scrollTo(id) }
                    }
                    .onAppear {
                        if let id = screen.selectedID { proxy.scrollTo(id, anchor: .center) }
                    }
                }
            }
        }
        .padding(.bottom, Style.Metric.footerHeight)
    }

    private func row(_ option: ThunderstormTranslatorLanguageScreen.Option) -> some View {
        let isSelected = option.id == screen.selectedID
        return HStack(spacing: Style.Gap.standard) {
            Image(systemName: option.language == nil ? "wand.and.stars" : "globe")
                .font(.system(size: Style.scaled(12), weight: .semibold))
                .foregroundStyle(Style.Ink.tertiary)
                .frame(width: Style.Metric.listIcon)
            Text(verbatim: option.title)
                .font(Style.Fonts.listTitle)
                .foregroundStyle(Style.Ink.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Style.Gap.standard)
        .frame(height: Style.Metric.listRowHeight)
        .background(
            RoundedRectangle(cornerRadius: Style.Corner.listRow, style: .continuous)
                .fill(isSelected ? Style.Ink.selectedRow : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { screen.choose(option) }
        .simultaneousGesture(TapGesture().onEnded { screen.select(option.id) })
    }
}
