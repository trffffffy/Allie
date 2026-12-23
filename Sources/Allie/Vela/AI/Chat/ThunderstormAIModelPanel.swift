import DroppyKit
import AppKit
import Combine
import SwiftUI

extension ThunderstormAIModel {
    /// The same compact labels used by Droppy Code's model picker.
    var shortName: String {
        let trimmed = name.lowercased().hasPrefix("gpt-") ? String(name.dropFirst(4)) : name
        return trimmed.replacingOccurrences(of: "-", with: " ")
    }

    var chipName: String {
        var text = shortName
        for separator in [" (", " · ", " - ", ": "] {
            if let range = text.range(of: separator) { text = String(text[..<range.lowerBound]) }
        }
        for vendor in ["claude ", "gpt ", "gemini ", "deepseek ", "openai ", "anthropic ", "google ", "meta ", "muse ", "glm "] {
            if text.lowercased().hasPrefix(vendor), text.count > vendor.count {
                text = String(text.dropFirst(vendor.count))
                break
            }
        }
        let cleaned = text.trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? shortName : cleaned
    }
}

struct ThunderstormAIModelIcon: View {
    let model: ThunderstormAIModel
    var size: CGFloat = 14

    private var assetName: String? {
        let id = model.ref.providerID
        if id == ThunderstormAIProviderID.anthropic || id == ThunderstormAIProviderID.commandLinePrefix + "claude" { return "ThunderstormAIClaude" }
        if id == ThunderstormAIProviderID.openAI || id == ThunderstormAIProviderID.commandLinePrefix + "codex" { return "ThunderstormAICodex" }
        return nil
    }

    var body: some View {
        Group {
            if let assetName {
                Image(assetName).resizable().scaledToFit()
            } else {
                Image(systemName: model.isLocal ? "desktopcomputer" : "cloud")
                    .font(.system(size: size, weight: .semibold))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - The picker

/// What a chat's model popover shows and does, after Droppy Code's
/// `ModelEffortPanel`: the effort slider for the chat's model, and, once the
/// slider's title is clicked, every model of the providers the user switched
/// on, the one in use ticked. Made fresh each time the popover opens, so it
/// always opens on the slider, as Droppy Code's does.
@MainActor
final class ThunderstormAIModelPicker: ObservableObject {
    let session: ThunderstormAIChatSession
    @Published private(set) var models: [ThunderstormAIModel] = []
    /// The row the launcher's ↑ ↓ move through and its Return chooses.
    @Published private(set) var highlightedID: String?
    /// Bumped when the highlight moves by key, so the list scrolls to it.
    @Published private(set) var revealToken = 0
    /// The model list in place of the slider.
    @Published var showsModels = false {
        didSet {
            guard showsModels, !oldValue else { return }
            highlightedID = session.model?.id ?? models.first?.id
        }
    }
    private var observers: Set<AnyCancellable> = []

    init(session: ThunderstormAIChatSession) {
        self.session = session
        refresh()
        Publishers.MergeMany([
            ThunderstormAIModelCatalog.shared.objectWillChange.eraseToAnyPublisher(),
            ThunderstormAISettings.shared.objectWillChange.eraseToAnyPublisher(),
            ThunderstormAICommandLineTools.shared.objectWillChange.eraseToAnyPublisher(),
        ])
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.refresh() }
        .store(in: &observers)
    }

    private func refresh() {
        models = ThunderstormAI.models
        if highlightedID == nil || !models.contains(where: { $0.id == highlightedID }) {
            highlightedID = session.model?.id ?? models.first?.id
        }
    }

    /// ↑ ↓ in the list.
    func move(by step: Int) {
        guard !models.isEmpty else { return }
        let index = models.firstIndex { $0.id == highlightedID } ?? -1
        highlightedID = models[min(max(index + step, 0), models.count - 1)].id
        revealToken &+= 1
    }

    /// ← → on the slider: the chat model's effort, one stop at a time.
    func stepEffort(by step: Int) {
        guard let model = session.model, !model.reasoningEfforts.isEmpty else { return }
        let all = model.reasoningEfforts
        let index = all.firstIndex(of: session.reasoningEffort) ?? 0
        let next = min(max(index + step, 0), all.count - 1)
        guard next != index else { return }
        withAnimation(.snappy(duration: 0.2)) { session.setReasoningEffort(all[next]) }
    }

    /// A model from the list, or the highlighted one; the popover goes back
    /// to the slider for it, as Droppy Code's does.
    func choose(_ model: ThunderstormAIModel? = nil) {
        guard let model = model ?? models.first(where: { $0.id == highlightedID }) else { return }
        session.choose(model, effort: nil)
        showsModels = false
    }
}

/// A composer's model popover: whether it is open and, while it is, the
/// picker it shows. Held where something besides the chip opens and closes
/// it too: the launcher's ⌘P, Escape and keys (`ThunderstormAIChatScreen`).
@MainActor
final class ThunderstormAIModelPopover: ObservableObject {
    @Published private(set) var isPresented = false
    /// Kept after the popover closes, so it still has something to draw
    /// while it goes.
    private(set) var picker: ThunderstormAIModelPicker?

    func present(for session: ThunderstormAIChatSession) {
        guard !isPresented else { return }
        picker = ThunderstormAIModelPicker(session: session)
        isPresented = true
    }

    /// False when it was not open.
    @discardableResult
    func dismiss() -> Bool {
        guard isPresented else { return false }
        isPresented = false
        return true
    }

    func toggle(for session: ThunderstormAIChatSession) {
        if isPresented {
            dismiss()
        } else {
            present(for: session)
        }
    }

    /// The popover's own presentation: the chip, and AppKit closing it (a
    /// click outside, Escape while it has the keyboard).
    func binding(for session: ThunderstormAIChatSession) -> Binding<Bool> {
        Binding(
            get: { self.isPresented },
            set: { isOn in
                if isOn {
                    self.present(for: session)
                } else {
                    self.dismiss()
                }
            }
        )
    }
}

// MARK: - The panel

/// The popover's content, the same in the launcher and the chat window:
/// Droppy Code's slider first, the model list behind its title.
struct ThunderstormAIModelPanel: View {
    @ObservedObject var picker: ThunderstormAIModelPicker
    @ObservedObject private var session: ThunderstormAIChatSession
    @ObservedObject private var catalog = ThunderstormAIModelCatalog.shared

    private static let maximumListHeight: CGFloat = 440

    init(picker: ThunderstormAIModelPicker) {
        self.picker = picker
        session = picker.session
    }

    var body: some View {
        Group {
            if picker.showsModels || session.model == nil {
                modelList.transition(.opacity)
            } else if let model = session.model {
                ThunderstormAIEffortSliderCard(
                    model: model,
                    effort: Binding(get: { session.reasoningEffort }, set: { session.setReasoningEffort($0) }),
                    fastMode: Binding(get: { session.fastMode }, set: { session.setFastMode($0) }),
                    onTitleTap: { picker.showsModels = true },
                    onReset: { session.resetModelPreference() }
                )
                .transition(.opacity)
            }
        }
        .frame(width: 330)
        .animation(.easeOut(duration: 0.12), value: picker.showsModels)
        .task { ThunderstormAIModelCatalog.shared.refreshStaleProviders() }
    }

    private var showsProviders: Bool {
        Set(picker.models.map(\.ref.providerID)).count > 1
    }

    private var rowHeight: CGFloat { showsProviders ? 46 : 34 }

    private var modelList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button { picker.showsModels = false } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(.subheadline, weight: .semibold))
                        .frame(width: 20, height: 20)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(String(localized: "Back"))
                .accessibilityLabel(Text("Back"))
                Text("Select model")
                    .font(.body)
                    .foregroundStyle(.secondary)
                Spacer()
                if !catalog.refreshing.isEmpty {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 4)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(picker.models) { model in
                            ThunderstormAIModelListRow(
                                model: model,
                                showsProvider: showsProviders,
                                rowHeight: rowHeight,
                                isSelected: model.id == session.model?.id,
                                isHighlighted: model.id == picker.highlightedID
                            ) { picker.choose(model) }
                            .id(model.id)
                        }
                        if picker.models.isEmpty {
                            Text(catalog.refreshing.isEmpty ? "No models match." : "Loading models…")
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .padding(10)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                // Fixed row heights let the popover size itself in one pass.
                .frame(height: min(CGFloat(max(picker.models.count, 1)) * (rowHeight + 1), Self.maximumListHeight))
                .onChange(of: picker.revealToken) { _, _ in
                    if let highlighted = picker.highlightedID { proxy.scrollTo(highlighted) }
                }
                .onAppear {
                    if let current = session.model?.id { proxy.scrollTo(current, anchor: .center) }
                }
            }
            if session.model == nil {
                Button("AI Settings…") { ThunderstormAISettings.openSettings() }
                    .padding(10)
            }
        }
        .padding(6)
    }
}

private struct ThunderstormAIModelListRow: View {
    let model: ThunderstormAIModel
    let showsProvider: Bool
    let rowHeight: CGFloat
    let isSelected: Bool
    let isHighlighted: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if showsProvider {
                    ThunderstormAIModelIcon(model: model, size: 14)
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: model.shortName)
                        .font(.system(size: 14))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if showsProvider {
                        Text(verbatim: model.providerName)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 12)
                if model.supportsFastMode {
                    Image(systemName: "bolt")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "checkmark")
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(.primary)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(.horizontal, 10)
            .frame(height: rowHeight)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(.primary.opacity(isHovering || isHighlighted ? 0.1 : 0))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .help(model.detail ?? model.fullName)
    }
}
