import DroppyKit
//
//  ThunderstormTranslation.swift
//  Droppy
//
//  Translation for the Translate quick action and the translator screen.
//
//  On macOS 15 and later it is Apple's translation on this Mac (the
//  Translation framework): nothing leaves the Mac, and a language that is
//  not downloaded yet is offered for download by macOS the first time.
//  Where Apple's translation cannot help (macOS 14, or a pair of languages it
//  does not know) the text goes to the AI model the Translate action uses,
//  with the same instructions every quick action gets.
//
//  The language it translates into is the Mac's own unless Settings say
//  otherwise. Text that is already in that language goes the other way: to
//  the second language in Settings, else the language last translated
//  from, else the Mac's next preferred language.
//
//  Apple's sessions only come from SwiftUI (`translationTask`) before macOS
//  26, so a view that shows a translation carries
//  `thunderstormTranslationTask(_:)` with a queue, and a translation is a
//  job put in that queue.
//

import AppKit
import Combine
import NaturalLanguage
import SwiftUI
@preconcurrency import Translation

// MARK: - Settings

@MainActor
final class ThunderstormTranslationSettings: ObservableObject {
    static let shared = ThunderstormTranslationSettings()

    /// The language to translate into; empty for the Mac's language.
    nonisolated static let targetKey = "thunderstormTranslateTarget"
    /// Where text already in that language goes; empty for automatic.
    nonisolated static let secondLanguageKey = "thunderstormTranslateSecondLanguage"
    /// The language last translated from (this Mac's, never in a backup).
    nonisolated static let lastSourceKey = "thunderstormTranslateLastSource"

    @Published var targetIdentifier: String {
        didSet { UserDefaults.standard.set(targetIdentifier, forKey: Self.targetKey) }
    }
    @Published var secondLanguageIdentifier: String {
        didSet { UserDefaults.standard.set(secondLanguageIdentifier, forKey: Self.secondLanguageKey) }
    }
    private var lastSourceIdentifier: String

    private init() {
        let defaults = UserDefaults.standard
        targetIdentifier = defaults.string(forKey: Self.targetKey) ?? ""
        secondLanguageIdentifier = defaults.string(forKey: Self.secondLanguageKey) ?? ""
        lastSourceIdentifier = defaults.string(forKey: Self.lastSourceKey) ?? ""
    }

    /// After a backup wrote the keys.
    func reload() {
        let defaults = UserDefaults.standard
        let target = defaults.string(forKey: Self.targetKey) ?? ""
        if target != targetIdentifier { targetIdentifier = target }
        let second = defaults.string(forKey: Self.secondLanguageKey) ?? ""
        if second != secondLanguageIdentifier { secondLanguageIdentifier = second }
    }

    var target: Locale.Language {
        targetIdentifier.isEmpty ? ThunderstormTranslation.macLanguage : Locale.Language(identifier: targetIdentifier)
    }

    /// The language for text that is already in `target`.
    func secondLanguage(avoiding target: Locale.Language) -> Locale.Language {
        var candidates: [String] = [secondLanguageIdentifier, lastSourceIdentifier]
        candidates += ThunderstormTranslation.macLanguageIdentifiers.dropFirst()
        for identifier in candidates where !identifier.isEmpty {
            let language = Locale.Language(identifier: identifier)
            if !ThunderstormTranslation.isSame(language, target) { return language }
        }
        let english = Locale.Language(identifier: "en")
        return ThunderstormTranslation.isSame(english, target) ? Locale.Language(identifier: "es") : english
    }

    /// Remembers what was translated from, for text going the other way.
    func noteSource(_ language: Locale.Language) {
        guard !ThunderstormTranslation.isSame(language, target) else { return }
        let identifier = language.minimalIdentifier
        guard identifier != lastSourceIdentifier else { return }
        lastSourceIdentifier = identifier
        UserDefaults.standard.set(identifier, forKey: Self.lastSourceKey)
    }
}

// MARK: - Languages and direction

@MainActor
enum ThunderstormTranslation {
    /// Where a translation goes.
    struct Plan: Equatable {
        /// Nil when the text's language is not clear; Apple's translation
        /// then tells it itself.
        var source: Locale.Language?
        var target: Locale.Language
        /// The text was already in the preferred language and goes the
        /// other way.
        var turnedAround: Bool
    }

    /// Who translates.
    enum Engine {
        /// Apple's translation, on this Mac.
        case onDevice
        case model(ThunderstormAIModel)
        case unavailable(String)
    }

    /// Whether Apple's translation exists on this Mac (macOS 15 and later).
    static var hasOnDeviceTranslation: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }

    /// The Mac's preferred languages, first first.
    static var macLanguageIdentifiers: [String] {
        if let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String],
           !global.isEmpty {
            return global
        }
        return Locale.preferredLanguages
    }

    static var macLanguage: Locale.Language {
        Locale.Language(identifier: macLanguageIdentifiers.first ?? "en")
    }

    /// The text's language, when it is clear.
    static func detect(_ text: String) -> Locale.Language? {
        let sample = String(text.prefix(2_000)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard sample.count >= 2 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let hypothesis = recognizer.languageHypotheses(withMaximum: 1).first,
              hypothesis.key != .undetermined, hypothesis.value >= 0.5 else { return nil }
        return Locale.Language(identifier: hypothesis.key.rawValue)
    }

    /// The same language, simplified and traditional Chinese told apart.
    static func isSame(_ lhs: Locale.Language, _ rhs: Locale.Language) -> Bool {
        guard let left = lhs.languageCode, let right = rhs.languageCode, left == right else { return false }
        let leftScript = Locale.Language(identifier: lhs.maximalIdentifier).script
        let rightScript = Locale.Language(identifier: rhs.maximalIdentifier).script
        return leftScript == nil || rightScript == nil || leftScript == rightScript
    }

    /// Where `text` goes: into `target` (the setting when nil), or the
    /// other way when it is already in that language.
    static func plan(for text: String, target preferred: Locale.Language? = nil, source chosen: Locale.Language? = nil) -> Plan {
        let settings = ThunderstormTranslationSettings.shared
        let target = preferred ?? settings.target
        let source = chosen ?? detect(text)
        if let source, isSame(source, target) {
            return Plan(source: source, target: settings.secondLanguage(avoiding: target), turnedAround: true)
        }
        return Plan(source: source, target: target, turnedAround: false)
    }

    /// The language's name in Droppy's language ("Spanish").
    static func displayName(_ language: Locale.Language) -> String {
        let identifier = language.minimalIdentifier
        let name = Locale.current.localizedString(forIdentifier: identifier) ?? identifier
        guard let first = name.first else { return identifier }
        return String(first).uppercased(with: Locale.current) + name.dropFirst()
    }

    /// Its name in English, for a model's instructions.
    static func englishName(_ language: Locale.Language) -> String {
        let identifier = language.minimalIdentifier
        return Locale(identifier: "en").localizedString(forIdentifier: identifier) ?? identifier
    }

    /// The languages Apple's translation knows, as a fallback list.
    static let commonIdentifiers = [
        "ar", "zh-Hans", "zh-Hant", "nl", "en", "fr", "de", "hi", "id", "it",
        "ja", "ko", "pl", "pt", "ru", "es", "th", "tr", "uk", "vi",
    ]

    /// The languages to choose from, by name.
    static func languages() async -> [Locale.Language] {
        var languages: [Locale.Language] = []
        if #available(macOS 15.0, *) {
            languages = await LanguageAvailability().supportedLanguages
        }
        if languages.isEmpty {
            languages = commonIdentifiers.map { Locale.Language(identifier: $0) }
        }
        var seen = Set<String>()
        return languages
            .filter { seen.insert($0.minimalIdentifier).inserted }
            .sorted { displayName($0).localizedStandardCompare(displayName($1)) == .orderedAscending }
    }

    /// Who translates `text` from `source` into `target`: Apple's
    /// translation when it knows the pair, else the Translate action's
    /// model.
    static func engine(for text: String, source: Locale.Language?, target: Locale.Language) async -> Engine {
        if #available(macOS 15.0, *) {
            let availability = LanguageAvailability()
            if let source {
                if await availability.status(from: source, to: target) != .unsupported { return .onDevice }
            } else if let status = try? await availability.status(for: text, to: target), status != .unsupported {
                return .onDevice
            }
        }
        return fallbackEngine()
    }

    /// The Translate action's model, for what Apple's translation cannot do.
    static func fallbackEngine() -> Engine {
        let store = ThunderstormQuickActionStore.shared
        if let model = store.model(for: store.definition(for: .translate)) {
            return .model(model)
        }
        return .unavailable(hasOnDeviceTranslation
            ? String(localized: "This Mac cannot translate between these languages, and no AI model can answer.")
            : String(localized: "Translating needs macOS 15, or an AI model in Settings, Vela, AI."))
    }

    /// Whether Apple's translation failed in a way a model can make up for.
    static func shouldUseModel(after error: Error) -> Bool {
        if #available(macOS 15.0, *) {
            switch error {
            case TranslationError.unsupportedLanguagePairing,
                 TranslationError.unsupportedSourceLanguage,
                 TranslationError.unsupportedTargetLanguage,
                 TranslationError.unableToIdentifyLanguage:
                return true
            default:
                return false
            }
        }
        return false
    }

    /// The model's way: the text translated into `target`, as it arrives.
    static func modelStream(_ text: String, into target: Locale.Language, model: ThunderstormAIModel) -> AsyncThrowingStream<String, Error> {
        let store = ThunderstormQuickActionStore.shared
        let preferences = store.preferences(for: .translate)
        let options = ThunderstormAIOptions(
            systemPrompt: ThunderstormQuickActionPrompts.systemPrompt(
                ThunderstormQuickActionPrompts.translation(into: englishName(target))
            ),
            reasoningEffort: preferences.reasoningEffort
        )
        return ThunderstormAI.text(
            messages: [.user(ThunderstormQuickActionPrompts.message(for: text))],
            model: model,
            options: options
        )
    }
}

// MARK: - Apple's translation, from a view

/// A translation's result: the text, and the language it came from when
/// the translator said.
struct ThunderstormTranslationOutput: Sendable {
    let text: String
    let source: Locale.Language?
}

/// One piece of text to translate on this Mac.
@MainActor
final class ThunderstormTranslationJob: Identifiable {
    let id = UUID()
    let text: String
    let source: Locale.Language?
    let target: Locale.Language
    private(set) var isFinished = false
    private let completion: @MainActor (Result<ThunderstormTranslationOutput, Error>) -> Void

    init(
        text: String,
        source: Locale.Language?,
        target: Locale.Language,
        completion: @escaping @MainActor (Result<ThunderstormTranslationOutput, Error>) -> Void
    ) {
        self.text = text
        self.source = source
        self.target = target
        self.completion = completion
    }

    func finish(_ result: Result<ThunderstormTranslationOutput, Error>) {
        guard !isFinished else { return }
        isFinished = true
        completion(result)
    }
}

/// The job a view's translation task works on.
@MainActor
final class ThunderstormTranslationQueue: ObservableObject {
    @Published var job: ThunderstormTranslationJob?

    @available(macOS 15.0, *)
    func perform(with session: TranslationSession) async {
        guard let job, !job.isFinished else { return }
        do {
            let response = try await session.translate(job.text)
            job.finish(.success(ThunderstormTranslationOutput(text: response.targetText, source: response.sourceLanguage)))
        } catch {
            job.finish(.failure(error))
        }
    }
}

extension View {
    /// Runs the queue's jobs with Apple's translation (macOS 15 and later;
    /// nothing before).
    @ViewBuilder
    func thunderstormTranslationTask(_ queue: ThunderstormTranslationQueue) -> some View {
        if #available(macOS 15.0, *) {
            modifier(ThunderstormOnDeviceTranslationModifier(queue: queue))
        } else {
            self
        }
    }
}

@available(macOS 15.0, *)
private struct ThunderstormOnDeviceTranslationModifier: ViewModifier {
    @ObservedObject var queue: ThunderstormTranslationQueue
    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        let queue = self.queue
        return content
            .translationTask(configuration) { session in
                await queue.perform(with: session)
            }
            .onAppear { configure(for: queue.job) }
            .onChange(of: queue.job?.id) { _, _ in configure(for: queue.job) }
    }

    /// A new job runs the task again: a new pair of languages starts a new
    /// session, the same pair asks the current one again.
    private func configure(for job: ThunderstormTranslationJob?) {
        guard let job, !job.isFinished else { return }
        if var current = configuration, current.source == job.source, current.target == job.target {
            current.invalidate()
            configuration = current
        } else {
            configuration = TranslationSession.Configuration(source: job.source, target: job.target)
        }
    }
}
