import DroppyKit
//
//  ThunderstormKeyChord.swift
//  Droppy
//
//  A keyboard shortcut the launcher understands: modifiers and one key. Every
//  action in a ⌘K menu may carry one; the menu shows it on the right, and the
//  launcher runs it straight from the list while the row is highlighted,
//  without opening the menu. Nothing about a particular action lives in the
//  key handling: a package adds an action with a chord and it works.
//
//  A chord names its key by what that key types on a US keyboard ("k") and
//  by where it sits (the ANSI key code). On a layout that types Latin
//  letters the letter decides, so ⌘Z is the key labelled Z on a German
//  keyboard too. On any other layout (Cyrillic, Greek, Arabic, Hebrew…) the
//  key's place decides, so ⌘K is the key where K is on a US keyboard. Digits
//  always go by place: the number row.
//

import AppKit

struct ThunderstormKeyChord: Hashable, Sendable {
    /// Keys that type nothing printable.
    enum Special: String, CaseIterable, Sendable {
        case returnKey, tab, space, delete, forwardDelete, escape
        case upArrow, downArrow, leftArrow, rightArrow
        case home, end, pageUp, pageDown

        var keyCode: UInt16 {
            switch self {
            case .returnKey: return 36
            case .tab: return 48
            case .space: return 49
            case .delete: return 51
            case .forwardDelete: return 117
            case .escape: return 53
            case .upArrow: return 126
            case .downArrow: return 125
            case .leftArrow: return 123
            case .rightArrow: return 124
            case .home: return 115
            case .end: return 119
            case .pageUp: return 116
            case .pageDown: return 121
            }
        }

        var glyph: String {
            switch self {
            case .returnKey: return "↵"
            case .tab: return "⇥"
            case .space: return "Space"
            case .delete: return "⌫"
            case .forwardDelete: return "⌦"
            case .escape: return "⎋"
            case .upArrow: return "↑"
            case .downArrow: return "↓"
            case .leftArrow: return "←"
            case .rightArrow: return "→"
            case .home: return "↖"
            case .end: return "↘"
            case .pageUp: return "⇞"
            case .pageDown: return "⇟"
            }
        }

        /// The names a key cap or an extension's shortcut may use.
        static func named(_ name: String) -> Special? {
            switch name {
            case "↵", "⏎", "⌅", "return", "enter", "Return", "Enter": return .returnKey
            case "⇥", "tab", "Tab": return .tab
            case "Space", "space", "␣": return .space
            case "⌫", "delete", "backspace", "Delete", "Backspace": return .delete
            case "⌦", "deleteForward", "forwardDelete": return .forwardDelete
            case "⎋", "esc", "escape", "Esc", "Escape": return .escape
            case "↑", "arrowUp", "up": return .upArrow
            case "↓", "arrowDown", "down": return .downArrow
            case "←", "arrowLeft", "left": return .leftArrow
            case "→", "arrowRight", "right": return .rightArrow
            case "↖", "home": return .home
            case "↘", "end": return .end
            case "⇞", "pageUp": return .pageUp
            case "⇟", "pageDown": return .pageDown
            default: return nil
            }
        }
    }

    /// Where the key sits on an ANSI keyboard.
    let keyCode: UInt16
    /// What the key types on a US layout, lowercased; nil for a special key.
    let character: Character?
    /// What the key cap shows.
    let glyph: String
    private let modifierBits: UInt

    var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierBits) }

    private static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// A chord on a letter, digit or punctuation key, named by what it types
    /// on a US keyboard. Nil for a character no ANSI key types.
    init?(_ character: Character, _ modifiers: NSEvent.ModifierFlags = []) {
        let lowered = Character(String(character).lowercased())
        guard let code = Self.ansiKeyCodes[lowered] else { return nil }
        keyCode = code
        self.character = lowered
        glyph = String(lowered).uppercased()
        modifierBits = modifiers.intersection(Self.relevantModifiers).rawValue
    }

    init(_ special: Special, _ modifiers: NSEvent.ModifierFlags = []) {
        keyCode = special.keyCode
        character = nil
        glyph = special.glyph
        modifierBits = modifiers.intersection(Self.relevantModifiers).rawValue
    }

    /// Reads key caps as a menu shows them (["⇧", "⌘", "F"], ["⌘", "↵"])
    /// or as one string ("⌘⇧C", "⌃⌥Space"). Nil when no key is named.
    init?(caps: [String]) {
        var modifiers: NSEvent.ModifierFlags = []
        var rest = ""
        for character in caps.joined() {
            switch character {
            case "⌘": modifiers.insert(.command)
            case "⌥": modifiers.insert(.option)
            case "⌃": modifiers.insert(.control)
            case "⇧": modifiers.insert(.shift)
            default: rest.append(character)
            }
        }
        let name = rest.trimmingCharacters(in: .whitespaces)
        if let special = Special.named(name) {
            self.init(special, modifiers)
        } else if name.count == 1, let character = name.first {
            self.init(character, modifiers)
        } else {
            return nil
        }
    }

    /// The caps a menu row shows: modifiers in the order macOS writes them
    /// (⌃ ⌥ ⇧ ⌘), then the key.
    var caps: [String] {
        var caps: [String] = []
        let modifiers = self.modifiers
        if modifiers.contains(.control) { caps.append("⌃") }
        if modifiers.contains(.option) { caps.append("⌥") }
        if modifiers.contains(.shift) { caps.append("⇧") }
        if modifiers.contains(.command) { caps.append("⌘") }
        caps.append(glyph)
        return caps
    }

    /// Whether `event` is this chord: the same modifiers, and the same key
    /// by letter on a Latin layout or by place on any other.
    @MainActor
    func matches(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        guard event.modifierFlags.intersection(Self.relevantModifiers) == modifiers else { return false }
        guard let character else {
            // Return and the keypad's Enter are one key to everyone.
            if keyCode == Special.returnKey.keyCode, event.keyCode == 76 { return true }
            return event.keyCode == keyCode
        }
        if character.isNumber { return event.keyCode == keyCode }
        if let typed = event.characters(byApplyingModifiers: [])?.lowercased(),
           typed.count == 1,
           let first = typed.first,
           first.isASCII,
           !first.isWhitespace {
            return first == character
        }
        return event.keyCode == keyCode
    }

    /// A chord the launcher may run straight from the list. It needs ⌘ or
    /// ⌃: anything else is typing. And it must not be one the search field
    /// edits text with (⌘C, ⌘V, ⌃A…).
    var isDispatchable: Bool {
        let modifiers = self.modifiers
        guard modifiers.contains(.command) || modifiers.contains(.control) else { return false }
        return !Self.reservedForText.contains(self)
    }

    /// The text field's own chords: copy and paste, undo, select all, the
    /// caret's line and word moves, and the Emacs keys macOS fields honour.
    static let reservedForText: Set<ThunderstormKeyChord> = {
        var reserved: Set<ThunderstormKeyChord> = []
        for character in "acvxz" {
            if let chord = ThunderstormKeyChord(character, [.command]) { reserved.insert(chord) }
        }
        if let redo = ThunderstormKeyChord("z", [.command, .shift]) { reserved.insert(redo) }
        reserved.insert(ThunderstormKeyChord(.leftArrow, [.command]))
        reserved.insert(ThunderstormKeyChord(.rightArrow, [.command]))
        reserved.insert(ThunderstormKeyChord(.delete, [.command]))
        reserved.insert(ThunderstormKeyChord(.delete, [.option]))
        for character in "aekydhtov" {
            if let chord = ThunderstormKeyChord(character, [.control]) { reserved.insert(chord) }
        }
        return reserved
    }()

    /// What each ANSI key types on a US layout, by key code.
    private static let ansiKeyCodes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
        "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "n": 45, "m": 46, ".": 47, "`": 50,
    ]
}

// MARK: - The launcher's own chords

extension ThunderstormKeyChord {
    static let actions = ThunderstormKeyChord("k", [.command])!
    static let settings = ThunderstormKeyChord(",", [.command])!
    static let closePanel = ThunderstormKeyChord("w", [.command])!
    static let backToRoot = ThunderstormKeyChord(.escape, [.command])
    static let nextRow = ThunderstormKeyChord("n", [.control])!
    static let previousRow = ThunderstormKeyChord("p", [.control])!
    static let forwardInGrid = ThunderstormKeyChord("f", [.control])!
    static let backwardInGrid = ThunderstormKeyChord("b", [.control])!
    static let dropdown = ThunderstormKeyChord("p", [.command])!
    static let previousScreen = ThunderstormKeyChord("[", [.command])!

    /// ⌘1 through ⌘9, then ⌘0: the first ten rows of a list.
    static func quickOpen(slot: Int) -> ThunderstormKeyChord {
        let digit: Character = slot == 9 ? "0" : Character(String(slot + 1))
        return ThunderstormKeyChord(digit, [.command])!
    }
}

/// The shortcuts of the launcher's standard actions, by the id the ⌘K menu
/// gives each row. A row that names its own shortcut keeps it; these fill
/// in the rest, following Finder where Finder has one (⌥⌘C copies a path,
/// ⌘D duplicates). ⌘C, ⌘V and the other text chords are never used: they
/// belong to the search field.
enum ThunderstormActionShortcuts {
    static func standardChord(forActionID id: String) -> ThunderstormKeyChord? {
        switch id {
        case "open", "openSettings": return ThunderstormKeyChord(.returnKey)
        case "browse": return ThunderstormKeyChord(.rightArrow)
        case "reveal": return ThunderstormKeyChord(.returnKey, [.command])
        case "copyPath": return ThunderstormKeyChord("c", [.command, .option])
        case "copyName": return ThunderstormKeyChord("c", [.command, .shift])
        case "quickLook": return ThunderstormKeyChord("y", [.command])
        case "favorite": return ThunderstormKeyChord("f", [.command, .shift])
        case "favoriteUp": return ThunderstormKeyChord(.upArrow, [.command, .option])
        case "favoriteDown": return ThunderstormKeyChord(.downArrow, [.command, .option])
        case "action:addToBasket": return ThunderstormKeyChord("b", [.command, .shift])
        case "action:addToShelf": return ThunderstormKeyChord("s", [.command, .shift])
        case "action:copyToClipboard": return ThunderstormKeyChord("c", [.command, .control])
        case "duplicate": return ThunderstormKeyChord("d", [.command])
        case "rename": return ThunderstormKeyChord("r", [.command, .shift])
        case "trash": return ThunderstormKeyChord("x", [.control])
        case "quit": return ThunderstormKeyChord("q", [.control, .shift])
        case "thunderstormSettings": return .settings
        default: return nil
        }
    }
}
