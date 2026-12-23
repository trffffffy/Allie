//
//  ThunderstormQuickActionRunner.swift
//  Droppy
//
//  Runs an AI quick action on the selected text, one at a time:
//
//  1. Refuses while AI is off, while another action runs, and while no
//     model can answer; then reads the selection
//     (`ThunderstormSelectionCapture`), which refuses password fields,
//     secure input and Droppy's own panels.
//  2. An action that replaces works out of sight, with its progress in
//     Droppy's notch and ⌘. to stop it, and puts the result in place when
//     it is done. One that previews (and Translate, always) opens the
//     preview panel at once and streams the result into it.
//  3. A result is never lost: when the app the text came from is no longer
//     in front once the result is ready, the result waits in the panel
//     instead of being pasted somewhere else. When putting it in place
//     fails, it is copied and a pill says so.
//
//  Fix Grammar on text with nothing to fix says so and leaves it alone.
//  Translate with nothing selected opens the translator screen.
//

import AppKit
import Carbon.HIToolbox
import Combine
import DroppyKit
import SwiftUI

// MARK: - One run

@MainActor
final class ThunderstormQuickActionRun: ObservableObject, Identifiable {
    enum Phase: Equatable {
        case working
        case done
        case failed(String)
        case cancelled
    }

    let id = UUID()
    let definition: ThunderstormQuickActionDefinition
    /// The selected text.
    let source: String
    let target: ThunderstormSelectionTarget

    @Published private(set) var phase: Phase = .working
    /// The result as the panel shows it while it arrives.
    @Published private(set) var text = ""
    /// What changed, word by word, for an action that marks changes.
    @Published private(set) var changes: [ThunderstormTextDiff.Segment]?
    @Published var showsChanges = true
    /// Who answered: the model's name, or "On this Mac".
    @Published var engineName = ""
    /// A line under the result: the languages of a translation.
    @Published var note: String?
    /// Why the result waits here rather than in place.
    @Published var waitingNote: String?
    /// Whether the panel shows this run.
    var showsPanel = false

    /// The finished result, as it goes into place.
    private(set) var result = ""
    let translationQueue = ThunderstormTranslationQueue()
    var task: Task<Void, Never>?
    private var raw = ""
    private var flushScheduled = false

    init(definition: ThunderstormQuickActionDefinition, source: String, target: ThunderstormSelectionTarget) {
        self.definition = definition
        self.source = source
        self.target = target
    }

    var isWorking: Bool { phase == .working }
    var isDone: Bool { phase == .done }

    /// More of the answer. The panel redraws a few times a second at most.
    func append(_ delta: String) {
        guard isWorking else { return }
        raw += delta
        guard !flushScheduled else { return }
        flushScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(40))
            guard let self else { return }
            self.flushScheduled = false
            guard self.isWorking else { return }
            self.text = ThunderstormQuickActionPrompts.streamingText(self.raw)
        }
    }

    /// The whole answer at once (Apple's translation).
    func setAnswer(_ answer: String) {
        guard isWorking else { return }
        raw = answer
    }

    /// Starts over with a model after Apple's translation could not help.
    func restartAnswer() {
        raw = ""
        text = ""
    }

    /// The answer is complete: cleaned up, compared with the selection.
    func complete() async {
        guard isWorking else { return }
        let finished = ThunderstormQuickActionPrompts.finished(raw, source: source)
        result = finished
        text = finished
        if definition.highlightsChanges {
            let old = source
            let new = finished
            let segments = await Task.detached(priority: .userInitiated) {
                ThunderstormTextDiff.segments(from: old, to: new)
            }.value
            if let segments, ThunderstormTextDiff.hasVisibleChanges(segments) {
                changes = segments
            }
        }
        guard isWorking else { return }
        phase = .done
    }

    func fail(_ message: String) {
        guard isWorking else { return }
        phase = .failed(message)
    }

    func cancel() {
        guard isWorking else { return }
        phase = .cancelled
        task?.cancel()
        task = nil
    }

    /// The result left the selection as it was.
    var changedNothing: Bool {
        result.trimmingCharacters(in: .whitespacesAndNewlines) == source.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - The runner

@MainActor
final class ThunderstormQuickActions {
    static let shared = ThunderstormQuickActions()

    private(set) var current: ThunderstormQuickActionRun?
    private var isReading = false
    private var stopHotKey: GlobalHotKey?

    private init() {}

    /// Reading the selection, or an action at work.
    var isBusy: Bool { isReading || current?.isWorking == true }

    /// The chord that stops a running action, as this keyboard shows it.
    static var stopChordText: String {
        SavedShortcut(keyCode: kVK_ANSI_Period, modifiers: NSEvent.ModifierFlags.command.rawValue).description
    }

    // MARK: Starting

    func run(commandID: String) {
        ThunderstormBootstrap.run()
        guard let definition = ThunderstormQuickActionStore.shared.definition(forCommandID: commandID) else {
            ThunderstormStatus.failure(String(localized: "Vela could not find that."))
            return
        }
        run(definition)
    }

    func run(_ definition: ThunderstormQuickActionDefinition) {
        guard ThunderstormAI.isEnabled else {
            ThunderstormStatus.failure(
                String(localized: "Quick actions need AI. Turn it on in Settings."),
                openSettings: { ThunderstormAISettings.openSettings() }
            )
            return
        }
        guard !isBusy else {
            ThunderstormStatus.failure(String(localized: "A quick action is already running."))
            return
        }
        if !definition.isTranslation, ThunderstormQuickActionStore.shared.model(for: definition) == nil {
            ThunderstormStatus.failure(
                String(localized: "No model can answer. Add a provider in Settings, Vela, AI."),
                openSettings: { ThunderstormAISettings.openSettings() }
            )
            return
        }

        isReading = true
        // A result still waiting in the panel goes; the panel must not hold
        // the keyboard while the selection is read.
        let panel = ThunderstormQuickActionPanelController.shared
        let hadPanel = panel.isShowing
        if let waiting = current, !waiting.isWorking { dismiss(waiting) }
        panel.close()

        Task { @MainActor in
            if hadPanel { try? await Task.sleep(for: .milliseconds(90)) }
            let captured = await ThunderstormSelectionCapture.capture()
            self.isReading = false
            switch captured {
            case .success(let selection):
                self.start(definition, on: selection)
            case .failure(let failure):
                if definition.isTranslation, failure == .nothingSelected || failure == .insideDroppy {
                    ThunderstormTranslatorScreen.open()
                } else if failure == .needsAccessibility {
                    ThunderstormStatus.failure(failure.message, openSettings: {
                        PermissionManager.shared.openAccessibilitySettings()
                    })
                } else {
                    ThunderstormStatus.failure(failure.message)
                }
            }
        }
    }

    private func start(_ definition: ThunderstormQuickActionDefinition, on selection: ThunderstormCapturedSelection) {
        let run = ThunderstormQuickActionRun(definition: definition, source: selection.text, target: selection.target)
        current = run
        armStop()
        run.showsPanel = definition.isTranslation || definition.output == .preview
        if run.showsPanel {
            ThunderstormQuickActionPanelController.shared.show(run)
        } else {
            showProgress(run)
        }
        if definition.isTranslation {
            translate(run)
        } else {
            ask(run)
        }
    }

    // MARK: Asking a model

    private func ask(_ run: ThunderstormQuickActionRun, model chosen: ThunderstormAIModel? = nil, instructions: String? = nil) {
        guard let model = chosen ?? ThunderstormQuickActionStore.shared.model(for: run.definition) else {
            run.fail(String(localized: "No model can answer. Add a provider in Settings, Vela, AI."))
            didFinish(run)
            return
        }
        run.engineName = model.name
        let options = ThunderstormAIOptions(
            systemPrompt: ThunderstormQuickActionPrompts.systemPrompt(instructions ?? run.definition.instructions),
            reasoningEffort: run.definition.reasoningEffort
        )
        let stream = ThunderstormAI.text(
            messages: [.user(ThunderstormQuickActionPrompts.message(for: run.source))],
            model: model,
            options: options
        )
        consume(stream, into: run)
    }

    private func consume(_ stream: AsyncThrowingStream<String, Error>, into run: ThunderstormQuickActionRun) {
        run.task = Task { @MainActor [weak self, weak run] in
            do {
                for try await delta in stream {
                    guard let run, run.isWorking else { return }
                    run.append(delta)
                }
                guard let run, run.isWorking else { return }
                await run.complete()
                self?.didFinish(run)
            } catch {
                guard let run, run.isWorking else { return }
                run.fail(Self.message(for: error))
                self?.didFinish(run)
            }
        }
    }

    static func message(for error: Error) -> String {
        if let described = (error as? LocalizedError)?.errorDescription, !described.isEmpty { return described }
        return error.localizedDescription
    }

    // MARK: Translating

    private func translate(_ run: ThunderstormQuickActionRun) {
        let plan = ThunderstormTranslation.plan(for: run.source)
        run.note = Self.directionNote(source: plan.source, target: plan.target)
        run.task = Task { @MainActor [weak self, weak run] in
            guard let run else { return }
            let engine = await ThunderstormTranslation.engine(for: run.source, source: plan.source, target: plan.target)
            guard let self, run.isWorking else { return }
            switch engine {
            case .onDevice:
                run.engineName = String(localized: "On this Mac")
                run.translationQueue.job = ThunderstormTranslationJob(
                    text: run.source,
                    source: plan.source,
                    target: plan.target
                ) { [weak self, weak run] result in
                    guard let self, let run, run.isWorking else { return }
                    self.translationEnded(run, plan: plan, result: result)
                }
            case .model(let model):
                self.askToTranslate(run, model: model, into: plan.target)
            case .unavailable(let message):
                run.fail(message)
                self.didFinish(run)
            }
        }
    }

    private func translationEnded(
        _ run: ThunderstormQuickActionRun,
        plan: ThunderstormTranslation.Plan,
        result: Result<ThunderstormTranslationOutput, Error>
    ) {
        switch result {
        case .success(let output):
            if let source = output.source {
                ThunderstormTranslationSettings.shared.noteSource(source)
                run.note = Self.directionNote(source: source, target: plan.target)
            }
            run.setAnswer(output.text)
            Task { @MainActor [weak self] in
                await run.complete()
                self?.didFinish(run)
            }
        case .failure(let error):
            if ThunderstormTranslation.shouldUseModel(after: error),
               case .model(let model) = ThunderstormTranslation.fallbackEngine() {
                run.restartAnswer()
                askToTranslate(run, model: model, into: plan.target)
            } else if error is CancellationError {
                run.cancel()
            } else {
                run.fail(Self.message(for: error))
                didFinish(run)
            }
        }
    }

    private func askToTranslate(_ run: ThunderstormQuickActionRun, model: ThunderstormAIModel, into target: Locale.Language) {
        run.engineName = model.name
        consume(ThunderstormTranslation.modelStream(run.source, into: target, model: model), into: run)
    }

    /// "Spanish to English", or the target alone when the source is unclear.
    static func directionNote(source: Locale.Language?, target: Locale.Language) -> String {
        let targetName = ThunderstormTranslation.displayName(target)
        guard let source else { return String(localized: "Into \(targetName)") }
        return String(localized: "\(ThunderstormTranslation.displayName(source)) to \(targetName)")
    }

    // MARK: Ending

    private func didFinish(_ run: ThunderstormQuickActionRun) {
        guard current === run else { return }
        hideProgress()
        disarmStop()
        switch run.phase {
        case .done:
            guard !run.showsPanel else { return }
            if run.changedNothing {
                current = nil
                ThunderstormStatus.neutral(run.definition.kind == .builtIn(.fixGrammar)
                    ? String(localized: "No mistakes found")
                    : String(localized: "Nothing to change"))
                return
            }
            if run.target.isFrontmost {
                Task { @MainActor in await self.replace(run) }
            } else {
                // The user moved on while it worked: the result waits for
                // them, without taking the keyboard from where they are now.
                run.waitingNote = String(localized: "You switched apps. Return puts it back in \(run.target.applicationName).")
                run.showsPanel = true
                ThunderstormQuickActionPanelController.shared.show(run, takesKeyboard: false)
            }
        case .failed(let message):
            guard !run.showsPanel else { return }
            current = nil
            ThunderstormStatus.failure(message)
        case .cancelled, .working:
            break
        }
    }

    /// Puts the result where the selection was, or copies it when it cannot.
    func replace(_ run: ThunderstormQuickActionRun) async {
        guard run.isDone else { return }
        let panel = ThunderstormQuickActionPanelController.shared
        if panel.isShowing(run) {
            panel.close()
            // The app's window takes the keyboard back first.
            try? await Task.sleep(for: .milliseconds(90))
        }
        if current === run { current = nil }
        let text = run.result
        if await ThunderstormSelectionReplacement.replace(text, at: run.target) {
            ThunderstormStatus.success(run.definition.kind == .builtIn(.fixGrammar)
                ? String(localized: "Grammar fixed")
                : String(localized: "Selection replaced"))
        } else {
            Self.copyToClipboard(text)
            ThunderstormStatus.show(ThunderstormStatusMessage(
                kind: .neutral,
                title: String(localized: "Could not replace the text, so it was copied."),
                customSymbolName: "doc.on.clipboard"
            ))
        }
    }

    /// Copies the result and closes the panel.
    func copy(_ run: ThunderstormQuickActionRun) {
        let text = run.isDone ? run.result : run.text
        guard !text.isEmpty else { return }
        Self.copyToClipboard(text)
        dismiss(run)
        ThunderstormStatus.success(String(localized: "Result copied"))
    }

    /// The same action on the same text again.
    func retry(_ run: ThunderstormQuickActionRun) {
        let definition = ThunderstormQuickActionStore.shared.definition(forCommandID: run.definition.commandID) ?? run.definition
        let selection = ThunderstormCapturedSelection(text: run.source, target: run.target)
        run.cancel()
        ThunderstormQuickActionPanelController.shared.close()
        if current === run { current = nil }
        hideProgress()
        disarmStop()
        guard ThunderstormAI.isEnabled else { return }
        start(definition, on: selection)
    }

    /// Stops a run and takes its panel down.
    func dismiss(_ run: ThunderstormQuickActionRun) {
        run.cancel()
        if ThunderstormQuickActionPanelController.shared.isShowing(run) {
            ThunderstormQuickActionPanelController.shared.close()
        }
        if current === run {
            current = nil
            hideProgress()
            disarmStop()
        }
    }

    /// ⌘., or the notch's hint: stops whatever runs.
    func stop() {
        guard let run = current, run.isWorking else { return }
        let showedPanel = run.showsPanel
        dismiss(run)
        if !showedPanel {
            ThunderstormStatus.neutral(String(localized: "Quick action stopped"))
        }
    }

    private static func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        HapticFeedback.copy()
    }

    // MARK: Stopping with ⌘.

    private func armStop() {
        guard stopHotKey == nil else { return }
        let chord = SavedShortcut(keyCode: kVK_ANSI_Period, modifiers: NSEvent.ModifierFlags.command.rawValue)
        // A hotkey of the user's own on ⌘. keeps it.
        guard !GlobalHotKey.isChordTaken(chord) else { return }
        stopHotKey = GlobalHotKey(keyCode: chord.keyCode, modifiers: chord.modifiers, enableIOHIDFallback: false) { [weak self] in
            self?.stop()
        }
    }

    private func disarmStop() {
        stopHotKey?.invalidate()
        stopHotKey = nil
    }

    // MARK: Progress in the notch

    private static let hudOwner = DropletID("droppy.thunderstorm.quickactions")
    private static let progressHUDID = "quick-action-progress"

    private func showProgress(_ run: ThunderstormQuickActionRun) {
        let displayID = DropletSurfaceDisplay.underCursor
        let title = run.definition.progressTitle
        let symbol = run.definition.symbolName
        let hint = String(localized: "\(Self.stopChordText) stops it")
        let request = DropletHUDRequest(
            id: Self.progressHUDID,
            duration: nil,
            priority: .high,
            accessibilityLabel: title,
            isExpanded: true,
            expandedContentHeight: ThunderstormQuickActionNotchCard.contentHeight,
            content: { ThunderstormQuickActionNotchStrip(symbol: symbol) },
            expanded: { ThunderstormQuickActionNotchCard(symbol: symbol, title: title, hint: hint) }
        )
        let shownInNotch = !DroppyState.shared.isExpanded(for: displayID)
            && DropletHUDPresenter.shared.present(request, from: Self.hudOwner, on: displayID)
        if !shownInNotch {
            // The shelf holds the notch: the line near the bottom of the
            // screen extensions use.
            ThunderstormExtensionFeedback.showHUD(title)
        }
    }

    private func hideProgress() {
        DropletHUDPresenter.shared.dismiss(requestID: Self.progressHUDID, from: Self.hudOwner)
    }
}

// MARK: - In the notch

private struct ThunderstormQuickActionNotchStrip: View {
    let symbol: String

    var body: some View {
        HStack {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DroppySurfaceTokens.shelfInk.opacity(0.85))
            Spacer(minLength: 4)
            ProgressView()
                .controlSize(.small)
                .tint(DroppySurfaceTokens.shelfInk)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ThunderstormQuickActionNotchCard: View {
    static let contentHeight: CGFloat = 44

    let symbol: String
    let title: String
    let hint: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DroppySurfaceTokens.shelfInk.opacity(0.85))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DroppySurfaceTokens.shelfInk)
                    .lineLimit(1)
                Text(verbatim: hint)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DroppySurfaceTokens.shelfInk.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            ProgressView()
                .controlSize(.small)
                .tint(DroppySurfaceTokens.shelfInk)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
