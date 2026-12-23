import DroppyKit
//
//  ThunderstormQuickActionsFeature.swift
//  Droppy
//
//  AI quick actions and translation in the launcher, registered once from
//  `ThunderstormBootstrap` ("// AI quick actions and translation"). Like AI
//  chat, everything here exists only while the user has AI on:
//
//  - every action as a launcher entry ("aiaction:grammar", "aiaction:<uuid>"),
//    found by name and keywords, each with its own group on the Shortcuts
//    page so it can have a hotkey, and an alias, a favourite and a hidden
//    switch like any entry. Run from the launcher, an action closes the
//    panel first and works on the app behind it;
//  - Translate with nothing selected in the app behind opens the
//    translator screen ("ai.translator") right there;
//  - ⌘K Translate (⌥⌘T) on clipboard text, recognized text and transcripts;
//  - the user's own actions in the backup, as their own list, and the
//    choices for the built-in actions and translation as settings.
//

import AppKit
import Foundation

@MainActor
enum ThunderstormQuickActionsFeature {
    /// The Shortcuts page's group of quick actions.
    static let hotkeyGroupID = "aiQuickActions"

    static func register() {
        ThunderstormScreens.register(id: ThunderstormTranslatorScreen.screenID) {
            ThunderstormTranslatorScreen()
        }

        ThunderstormHotkeyCatalog.registerCommandGroup(
            prefix: ThunderstormQuickActionStore.commandPrefix + ":",
            id: hotkeyGroupID,
            title: String(localized: "AI quick actions"),
            order: 27
        )

        ThunderstormRowActions.register(id: "aiaction.translateRow", placement: .secondary) { result, _ in
            guard ThunderstormAI.isEnabled, let text = translatableText(of: result) else { return [] }
            return [ThunderstormMenuItem(
                id: "aiaction.translateRow",
                title: String(localized: "Translate"),
                symbolName: "translate",
                chord: ThunderstormKeyChord("t", [.command, .option])
            ) {
                ThunderstormTranslatorScreen.open(text: text)
            }]
        }

        registerBackup()
    }

    /// The text a row stands for, when translating it makes sense: a text
    /// clipboard entry, recognized text, a transcript.
    static func translatableText(of result: ThunderstormSearchResult) -> String? {
        switch result.dropletItemKind {
        case .clipboard(let id):
            guard let item = ClipboardManager.shared.history.first(where: { $0.id == id }),
                  item.type == .text, !item.isConcealed,
                  let content = item.content, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return content
        case .ocr, .voiceTranscript:
            guard let text = ThunderstormLibraryActions.snippetText(for: result),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return text
        default:
            return nil
        }
    }

    // MARK: Backup

    private static func registerBackup() {
        ThunderstormLibraryBackup.registerList(
            id: ThunderstormQuickActionStore.backupCategoryID,
            order: 70,
            title: { String(localized: "AI quick actions") },
            items: { ThunderstormQuickActionStore.shared.customActions.filter { !$0.isBlank } },
            bringIn: { incoming, context in
                ThunderstormQuickActionStore.shared.bringIn(incoming, context: context)
            }
        )

        // Ordinary preferences: none turns AI on, and AI's own keys (its
        // consent and its providers) never travel.
        let quickActionSettings: [(String, ThunderstormBackupSettingKind)] = [
            (ThunderstormQuickActionStore.modelKey, .string),
            (ThunderstormQuickActionStore.builtInsKey, .data),
        ]
        for (key, kind) in quickActionSettings {
            ThunderstormLibraryBackup.registerSetting(key, kind: kind, apply: { value, _ in
                let changed = ThunderstormLibraryBackup.writeDefault(value, forKey: key)
                ThunderstormQuickActionStore.shared.reloadSettings()
                return changed
            })
        }
        for key in [ThunderstormTranslationSettings.targetKey, ThunderstormTranslationSettings.secondLanguageKey] {
            ThunderstormLibraryBackup.registerSetting(key, kind: .string, apply: { value, _ in
                let changed = ThunderstormLibraryBackup.writeDefault(value, forKey: key)
                ThunderstormTranslationSettings.shared.reload()
                return changed
            })
        }
    }
}

// MARK: - Launcher entries

/// Every quick action as a command search finds, the Shortcuts page lists
/// and a hotkey runs, while AI is on.
@MainActor
final class ThunderstormQuickActionProvider: ThunderstormLibraryProvider, ThunderstormPanelCommandProviding {
    static let shared = ThunderstormQuickActionProvider()

    let commandPrefix = ThunderstormQuickActionStore.commandPrefix

    private init() {}

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        guard ThunderstormAI.isEnabled else { return [] }
        var descriptors = ThunderstormQuickActionBuiltIn.allCases.map { builtIn in
            ThunderstormCommandDescriptor(
                id: builtIn.commandID,
                title: builtIn.title,
                subtitle: String(localized: "AI"),
                detail: builtIn.detail,
                symbolName: builtIn.symbolName,
                keywords: builtIn.keywords,
                rankingBias: 24
            )
        }
        for action in ThunderstormQuickActionStore.shared.customActions where !action.isBlank {
            let firstLine = action.prompt
                .split(whereSeparator: \.isNewline)
                .first
                .map { String($0.prefix(120)) } ?? ""
            descriptors.append(ThunderstormCommandDescriptor(
                id: action.commandID,
                title: action.displayName,
                subtitle: String(localized: "AI"),
                detail: firstLine,
                symbolName: action.symbolName.isEmpty ? ThunderstormCustomQuickAction.defaultSymbol : action.symbolName,
                keywords: ["ai", "quick action"],
                rankingBias: 22
            ))
        }
        return descriptors
    }

    /// From a hotkey, a link, or Return once the launcher has closed: the
    /// app in front is the one the action works on.
    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        guard ThunderstormAI.isEnabled, owns(commandID) else { return nil }
        return {
            ThunderstormQuickActions.shared.run(commandID: commandID)
        }
    }

    /// Return on Translate with the launcher up: with text selected in the
    /// app behind, the launcher closes and Translate works on it; with
    /// nothing selected there, the translator opens in the launcher.
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        guard ThunderstormAI.isEnabled, commandID == ThunderstormQuickActionBuiltIn.translate.commandID else { return nil }
        return {
            let controller = ThunderstormWindowController.shared
            guard let application = controller.pasteTargetApplication else {
                controller.push(ThunderstormTranslatorScreen())
                return
            }
            // Asked off the main thread, with a deadline of its own.
            Task { @MainActor in
                if await ThunderstormSelectionCapture.accessibilitySelection(in: application) != nil {
                    controller.dismissForExternalAction {
                        ThunderstormQuickActions.shared.run(commandID: commandID)
                    }
                } else {
                    controller.push(ThunderstormTranslatorScreen())
                }
            }
        }
    }
}
