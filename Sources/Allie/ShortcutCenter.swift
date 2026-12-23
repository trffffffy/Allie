import AppKit
import Carbon
import DroppyKit
import Observation

struct AllieShortcut: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let group: String
    let extensionID: String?
    let symbol: String
    let shortcut: DropletKeyboardShortcut?
    let defaultShortcut: DropletKeyboardShortcut?
}

/// Owns the saved key bindings and the app-wide registrations used by built-in features and
/// installed droplets. One owner keeps collision checks and rebinding consistent.
@Observable
@MainActor
final class AllieShortcutCenter {
    static let shared = AllieShortcutCenter()
    private static let defaultsKey = "allie.shortcuts.bindings"

    private struct Registration {
        var title: String
        var subtitle: String?
        var group: String
        var extensionID: String?
        var symbol: String
        var defaultShortcut: DropletKeyboardShortcut?
        var handler: @MainActor @Sendable () -> Void
    }

    private var registrations: [String: Registration] = [:]
    var recordingID: String?
    private var saved: [String: DropletKeyboardShortcut] =
        (try? JSONDecoder().decode([String: DropletKeyboardShortcut].self,
                                   from: UserDefaults.standard.data(forKey: defaultsKey) ?? Data())) ?? [:]
    @ObservationIgnored private var eventHandler: EventHandlerRef?
    @ObservationIgnored private var hotKeys: [UInt32: EventHotKeyRef] = [:]
    @ObservationIgnored private var handlersByHotKeyID: [UInt32: String] = [:]
    private struct ShortcutChordKey: Hashable {
        let keyCode: UInt16
        let modifiers: UInt

        init(_ shortcut: DropletKeyboardShortcut) {
            keyCode = shortcut.keyCode
            modifiers = shortcut.modifiers
        }
    }
    @ObservationIgnored private var suppressedUntil: [ShortcutChordKey: Date] = [:]

    private init() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let center = Unmanaged<AllieShortcutCenter>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in center.invoke(hotKeyID.id) }
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
    }

    var entries: [AllieShortcut] {
        registrations.keys.sorted { lhs, rhs in
            let left = registrations[lhs]!, right = registrations[rhs]!
            if left.group != right.group { return left.group.localizedCaseInsensitiveCompare(right.group) == .orderedAscending }
            return left.title.localizedCaseInsensitiveCompare(right.title) == .orderedAscending
        }.compactMap { id in
            guard let item = registrations[id] else { return nil }
            return AllieShortcut(id: id, title: item.title, subtitle: item.subtitle, group: item.group,
                                 extensionID: item.extensionID, symbol: item.symbol,
                                 shortcut: shortcut(for: id), defaultShortcut: item.defaultShortcut)
        }
    }

    func registerBuiltIn(id: String, title: String, subtitle: String, symbol: String,
                         defaultShortcut: DropletKeyboardShortcut? = nil,
                         handler: @escaping @MainActor @Sendable () -> Void) {
        registrations[id] = Registration(title: title, subtitle: subtitle, group: "Built-in Features",
                                          extensionID: nil, symbol: symbol,
                                          defaultShortcut: defaultShortcut, handler: handler)
        rebuildHotKeys()
    }

    func unregisterBuiltIn(id: String) {
        guard registrations[id]?.extensionID == nil else { return }
        registrations.removeValue(forKey: id)
        saved.removeValue(forKey: id)
        persist()
        rebuildHotKeys()
    }

    /// Suppress a chord briefly when Allie synthesizes that key event, such
    /// as when copying a selection from another app.
    func suppressTriggers(keyCode: Int, modifiers: UInt, for duration: TimeInterval = 0.25) {
        let chord = DropletKeyboardShortcut(keyCode: UInt16(clamping: keyCode), modifiers: modifiers)
        suppressedUntil[ShortcutChordKey(chord)] = Date().addingTimeInterval(max(0, duration))
    }

    func registerExtension(dropletID: String, shortcutID: String, title: String, defaultShortcut: DropletKeyboardShortcut?,
                           handler: @escaping @MainActor @Sendable () -> Void) {
        let key = "extension.\(dropletID).\(shortcutID)"
        registrations[key] = Registration(title: title, subtitle: "\(dropletID) extension",
                                           group: "Extensions", extensionID: dropletID,
                                           symbol: "puzzlepiece.extension.fill",
                                           defaultShortcut: defaultShortcut, handler: handler)
        rebuildHotKeys()
    }

    func unregisterExtension(dropletID: String, shortcutID: String? = nil) {
        let prefix = "extension.\(dropletID)."
        for id in Array(registrations.keys) where id.hasPrefix(prefix) &&
            (shortcutID.map { id == prefix + $0 } ?? true) {
            registrations.removeValue(forKey: id)
        }
        if shortcutID == nil {
            saved = saved.filter { !$0.key.hasPrefix(prefix) }
        } else if let shortcutID {
            saved.removeValue(forKey: prefix + shortcutID)
        }
        persist()
        rebuildHotKeys()
    }

    func shortcut(for id: String) -> DropletKeyboardShortcut? {
        saved[id] ?? registrations[id]?.defaultShortcut
    }

    func setShortcut(_ shortcut: DropletKeyboardShortcut?, for id: String) {
        guard registrations[id] != nil else { return }
        if let shortcut, isTaken(shortcut, excluding: id) { return }
        if let shortcut { saved[id] = shortcut } else { saved.removeValue(forKey: id) }
        persist()
        rebuildHotKeys()
    }

    func beginRecording(for id: String) {
        recordingID = id
        rebuildHotKeys()
    }

    func endRecording() {
        recordingID = nil
        rebuildHotKeys()
    }

    func endRecording(for id: String) {
        guard recordingID == id else { return }
        endRecording()
    }

    func isTaken(_ shortcut: DropletKeyboardShortcut, excluding id: String) -> Bool {
        entries.contains { $0.id != id && $0.shortcut == shortcut }
    }

    private func rebuildHotKeys() {
        for ref in hotKeys.values { UnregisterEventHotKey(ref) }
        hotKeys.removeAll()
        handlersByHotKeyID.removeAll()
        guard recordingID == nil else { return }
        var numericID: UInt32 = 1
        for id in registrations.keys.sorted() {
            guard let registration = registrations[id], let chord = shortcut(for: id),
                  !isTakenByEarlier(chord, before: id) else { continue }
            var flags = UInt32(0)
            let modifiers = NSEvent.ModifierFlags(rawValue: chord.modifiers)
            if modifiers.contains(.control) { flags |= UInt32(controlKey) }
            if modifiers.contains(.option) { flags |= UInt32(optionKey) }
            if modifiers.contains(.command) { flags |= UInt32(cmdKey) }
            if modifiers.contains(.shift) { flags |= UInt32(shiftKey) }
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: 0x414C4C49, id: numericID)
            if RegisterEventHotKey(UInt32(chord.keyCode), flags, hotKeyID, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                hotKeys[numericID] = ref
                handlersByHotKeyID[numericID] = id
                numericID &+= 1
            }
            _ = registration
        }
    }

    private func isTakenByEarlier(_ chord: DropletKeyboardShortcut, before id: String) -> Bool {
        for candidate in registrations.keys.sorted() {
            if candidate == id { return false }
            if shortcut(for: candidate) == chord { return true }
        }
        return false
    }

    private func invoke(_ numericID: UInt32) {
        guard let id = handlersByHotKeyID[numericID] else { return }
        if let chord = shortcut(for: id) {
            let key = ShortcutChordKey(chord)
            if let until = suppressedUntil[key] {
                if until > Date() { return }
                suppressedUntil.removeValue(forKey: key)
            }
        }
        registrations[id]?.handler()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}

/// Requests the in-place shortcut recorder sheet for one extension. Extensions call
/// `workspace.openShortcuts()` from their own settings pane; instead of jumping to the global
/// Shortcuts page, the sheet lets the user record each of that extension's shortcuts right there.
@Observable
final class ExtensionShortcutPrompt {
    static let shared = ExtensionShortcutPrompt()
    var extensionID: String?
    private init() {}

    func present(for dropletID: String) {
        extensionID = dropletID
    }

    func dismiss() {
        extensionID = nil
    }
}
