import DroppyKit
//
//  ThunderstormInputSources.swift
//  Droppy
//
//  The keyboard input sources the Mac has (the ones in its Input menu), as
//  launcher commands: one per source ("ABC", "Russian – PC", "Hiragana"),
//  plus "Next Input Source". Each can have a hotkey of its own on the
//  Shortcuts page, in the "Input sources" group. Read through Text Input
//  Sources and read again when the Mac's list changes.
//
//  Switching runs once the launcher has closed, after "Keyboard while
//  searching" has put the previous source back, so the switch is the last
//  word.
//

import AppKit
import Carbon
import Foundation

@MainActor
final class ThunderstormInputSourceProvider: ThunderstormLibraryProvider {
    static let shared = ThunderstormInputSourceProvider()

    static let idPrefix = "inputSource:"
    static let nextCommandID = "inputSource:next"

    let commandPrefix = "inputSource"

    /// The sources by name, read once until the Mac's list changes.
    private var sources: [ThunderstormInputSourceSwitcher.Source]?
    private var observer: NSObjectProtocol?

    private init() {}

    func start() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String),
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                ThunderstormInputSourceProvider.shared.sources = nil
                ThunderstormLibrary.notifyChanged()
            }
        }
    }

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        let sources = loadedSources()
        // With one source there is nothing to switch to.
        guard sources.count > 1 else { return [] }
        var descriptors = [
            ThunderstormCommandDescriptor(
                id: Self.nextCommandID,
                title: String(localized: "Next Input Source"),
                subtitle: String(localized: "Keyboard"),
                detail: String(localized: "Switch the keyboard to the next input source."),
                symbolName: "globe",
                keywords: ["input source", "keyboard layout", "switch keyboard", "language", "next layout"],
                rankingBias: 20
            ),
        ]
        for source in sources {
            descriptors.append(ThunderstormCommandDescriptor(
                id: Self.idPrefix + source.id,
                title: source.name,
                subtitle: String(localized: "Input source"),
                detail: String(localized: "Switch the keyboard to \(source.name)."),
                symbolName: "keyboard",
                keywords: ["input source", "keyboard", "keyboard layout", "language"] + Self.keywords(forSourceID: source.id),
                rankingBias: 16
            ))
        }
        return descriptors
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        if commandID == Self.nextCommandID {
            return { ThunderstormInputSourceProvider.selectNext() }
        }
        guard owns(commandID) else { return nil }
        let sourceID = payload(of: commandID)
        return { ThunderstormInputSourceProvider.select(sourceID: sourceID) }
    }

    private func loadedSources() -> [ThunderstormInputSourceSwitcher.Source] {
        if let sources { return sources }
        let loaded = ThunderstormInputSourceSwitcher.availableSources()
        sources = loaded
        return loaded
    }

    /// "com.apple.keylayout.Russian-PC" also answers to "russian pc".
    private static func keywords(forSourceID sourceID: String) -> [String] {
        guard let last = sourceID.split(separator: ".").last else { return [] }
        let spaced = last
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .lowercased()
        return spaced.isEmpty ? [] : [spaced]
    }

    // MARK: Switching

    static func select(sourceID: String) {
        guard let source = enabledSources().first(where: { identifier(of: $0) == sourceID }) else {
            ThunderstormStatus.failure(String(localized: "That input source is no longer on this Mac."))
            return
        }
        apply(source)
    }

    /// The source after the current one, in the Input menu's order.
    static func selectNext() {
        let sources = enabledSources()
        guard sources.count > 1 else {
            ThunderstormStatus.neutral(String(localized: "This Mac has one input source."))
            return
        }
        var currentID: String?
        if let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() {
            currentID = identifier(of: current)
        }
        let index = sources.firstIndex { identifier(of: $0) == currentID } ?? -1
        apply(sources[(index + 1) % sources.count])
    }

    private static func apply(_ source: TISInputSource) {
        guard TISSelectInputSource(source) == noErr else {
            ThunderstormStatus.failure(String(localized: "macOS did not switch the input source."))
            return
        }
        let name = string(source, kTISPropertyLocalizedName) ?? identifier(of: source) ?? ""
        ThunderstormStatus.success(String(localized: "Keyboard switched to \(name)"))
    }

    /// The sources the Input menu offers, in its order.
    private static func enabledSources() -> [TISInputSource] {
        let filter: [String: Any] = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
            kTISPropertyInputSourceIsSelectCapable as String: true,
        ]
        guard let list = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }
        return list
    }

    private static func identifier(of source: TISInputSource) -> String? {
        string(source, kTISPropertyInputSourceID)
    }

    private static func string(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }
}
