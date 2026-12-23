import DroppyKit
//
//  ThunderstormInputSourceSwitcher.swift
//  Droppy
//
//  "Keyboard while searching": the launcher switches to a chosen keyboard
//  input source while it is open (a Latin layout for someone who usually
//  types Russian, say), and puts the previous one back when it closes. The
//  previous source lives in memory only, so a crash can never leave it
//  recorded anywhere.
//

import Carbon
import Foundation

@MainActor
final class ThunderstormInputSourceSwitcher {
    static let shared = ThunderstormInputSourceSwitcher()

    /// One keyboard input source the Mac can switch to.
    struct Source: Identifiable, Hashable {
        let id: String
        let name: String
    }

    /// The source to go back to, while the launcher holds another.
    private var previousSourceID: String?
    /// The source the launcher switched to.
    private var appliedSourceID: String?

    private init() {}

    /// The keyboard layouts and input methods the user has added, by name.
    static func availableSources() -> [Source] {
        let filter: [String: Any] = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
            kTISPropertyInputSourceIsSelectCapable as String: true,
        ]
        guard let list = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }
        var sources: [Source] = []
        var seen: Set<String> = []
        for source in list {
            guard let id = string(source, kTISPropertyInputSourceID),
                  let name = string(source, kTISPropertyLocalizedName),
                  seen.insert(id).inserted else { continue }
            sources.append(Source(id: id, name: name))
        }
        return sources.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The launcher opened: switch to the chosen source, remembering the
    /// one in use.
    func apply() {
        let targetID = ThunderstormPaletteSettings.inputSourceID
        guard !targetID.isEmpty, appliedSourceID == nil,
              let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let currentID = Self.string(current, kTISPropertyInputSourceID),
              currentID != targetID,
              let target = Self.source(withID: targetID) else { return }
        guard TISSelectInputSource(target) == noErr else { return }
        previousSourceID = currentID
        appliedSourceID = targetID
    }

    /// The launcher closed: the previous source comes back, unless the user
    /// picked another one meanwhile.
    func restore() {
        defer {
            previousSourceID = nil
            appliedSourceID = nil
        }
        guard let previousSourceID, let appliedSourceID,
              let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              Self.string(current, kTISPropertyInputSourceID) == appliedSourceID,
              let previous = Self.source(withID: previousSourceID) else { return }
        _ = TISSelectInputSource(previous)
    }

    private static func source(withID id: String) -> TISInputSource? {
        let filter: [String: Any] = [kTISPropertyInputSourceID as String: id]
        guard let list = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource] else {
            return nil
        }
        return list.first
    }

    private static func string(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }
}
