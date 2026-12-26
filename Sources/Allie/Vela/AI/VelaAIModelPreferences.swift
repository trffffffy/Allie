import AllieKit
import Foundation

/// The same model keeps its effort and fast-mode preference across chats.
@MainActor
enum VelaAIModelPreferences {
    struct Preference: Codable {
        var effort: VelaAIReasoningEffort?
        var fastMode = false
    }

    private static let preferencesKey = "velaAIModelPreferences"

    static func preference(for ref: VelaAIModelRef) -> Preference {
        preferences()[ref.key] ?? Preference()
    }

    static func remember(_ ref: VelaAIModelRef, effort: VelaAIReasoningEffort?, fastMode: Bool) {
        var stored = preferences()
        stored[ref.key] = Preference(effort: effort, fastMode: fastMode)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        UserDefaults.standard.set(data, forKey: preferencesKey)
    }

    private static func preferences() -> [String: Preference] {
        guard let data = UserDefaults.standard.data(forKey: preferencesKey),
              let stored = try? JSONDecoder().decode([String: Preference].self, from: data) else { return [:] }
        return stored
    }
}
