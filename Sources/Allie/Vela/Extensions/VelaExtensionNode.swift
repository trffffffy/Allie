import DroppyKit
//
//  ThunderstormExtensionNode.swift
//  Droppy
//
//  What an extension command draws, as the host script sends it: a tree of
//  typed nodes with plain-JSON props. Functions arrive as `{"$fn": id}`
//  handles Droppy calls back through the session, dates as `{"$date": …}`.
//  The helpers below read the props the way the extension API defines them
//  (a title that may be a string or `{value, tooltip}`, an icon that may be a
//  name, a path, a URL or `{source, tintColor, mask}`), so the renderer never
//  looks at raw JSON.
//

import AppKit
import Foundation
import SwiftUI

// MARK: - JSON

enum ThunderstormJSON: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([ThunderstormJSON])
    case object([String: ThunderstormJSON])

    init(any value: Any?) {
        switch value {
        case nil, is NSNull:
            self = .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else {
                self = .number(number.doubleValue)
            }
        case let string as String:
            self = .string(string)
        case let array as [Any]:
            self = .array(array.map { ThunderstormJSON(any: $0) })
        case let object as [String: Any]:
            self = .object(object.mapValues { ThunderstormJSON(any: $0) })
        default:
            self = .null
        }
    }

    /// Foundation form, for `JSONSerialization`.
    var foundationValue: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let value): return value
        case .number(let value): return value
        case .string(let value): return value
        case .array(let values): return values.map(\.foundationValue)
        case .object(let values): return values.mapValues(\.foundationValue)
        }
    }

    subscript(key: String) -> ThunderstormJSON? {
        if case .object(let values) = self { return values[key] }
        return nil
    }

    var string: String? {
        switch self {
        case .string(let value): return value
        case .number(let value):
            return Int(exactly: value).map(String.init) ?? String(value)
        default: return nil
        }
    }

    var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var number: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    var integer: Int? {
        number.flatMap { Int(exactly: $0) }
    }

    var array: [ThunderstormJSON]? {
        if case .array(let values) = self { return values }
        return nil
    }

    var object: [String: ThunderstormJSON]? {
        if case .object(let values) = self { return values }
        return nil
    }

    var isNull: Bool { self == .null }

    /// The handler id of a `{"$fn": id}` value.
    var handlerID: String? { self["$fn"]?.string }

    /// A `{"$date": iso}` value, or an ISO string.
    var date: Date? {
        if let iso = self["$date"]?.string ?? string {
            return ThunderstormJSON.isoFormatter.date(from: iso) ?? ThunderstormJSON.isoFormatterPlain.date(from: iso)
        }
        return nil
    }

    nonisolated(unsafe) private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    nonisolated(unsafe) private static let isoFormatterPlain = ISO8601DateFormatter()
}

// MARK: - Nodes

struct ThunderstormExtensionNode: Identifiable, Equatable, Sendable {
    let type: String
    let props: [String: ThunderstormJSON]
    let children: [ThunderstormExtensionNode]
    /// Stable within one tree: the path of child indexes from the root.
    let id: String

    init(json: ThunderstormJSON, path: String = "0") {
        type = json["type"]?.string ?? "unknown"
        props = json["props"]?.object ?? [:]
        let childJSON = json["children"]?.array ?? []
        children = childJSON.enumerated().map { ThunderstormExtensionNode(json: $1, path: path + "." + String($0)) }
        id = path
    }

    subscript(prop: String) -> ThunderstormJSON? { props[prop] }

    func string(_ prop: String) -> String? {
        guard let value = props[prop] else { return nil }
        if let text = value.string { return text }
        // `{ value, tooltip }` titles and accessories.
        return value["value"]?.string
    }

    func bool(_ prop: String) -> Bool? { props[prop]?.bool }
    func handler(_ prop: String) -> String? { props[prop]?.handlerID }

    /// The children of a named slot (`actions`, `detail`, `metadata`, …).
    func slot(_ name: String) -> ThunderstormExtensionNode? {
        children.first { $0.type == "slot" && $0.props["name"]?.string == name }?.children.first
    }

    /// Children that are not slots.
    var content: [ThunderstormExtensionNode] {
        children.filter { $0.type != "slot" }
    }

    /// Descends through the wrappers the host script adds (navigation,
    /// screen, a component that rendered nothing of its own).
    var screen: ThunderstormExtensionNode? {
        switch type {
        case "root", "navigation", "screen":
            for child in children {
                if let screen = child.screen { return screen }
            }
            return nil
        default:
            return self
        }
    }

    /// Every node of `type` below this one, in order, not descending into
    /// slots.
    func descendants(ofType type: String) -> [ThunderstormExtensionNode] {
        var out: [ThunderstormExtensionNode] = []
        for child in content {
            if child.type == type { out.append(child) } else { out += child.descendants(ofType: type) }
        }
        return out
    }
}

// MARK: - Actions

/// One action of an action panel, with the section it sits in.
struct ThunderstormExtensionAction: Identifiable, Equatable {
    let id: String
    let node: ThunderstormExtensionNode
    let section: String?

    var kind: String { node.string("kind") ?? "custom" }
    var title: String { node.string("title") ?? String(localized: "Action") }
    var isDestructive: Bool { node.string("style") == "destructive" }
    var shortcut: String? { ThunderstormExtensionAction.describe(shortcut: node["shortcut"]) }

    /// One row of a panel's menu: an action, or a submenu that opens a level
    /// of its own (`ActionPanel.Submenu`).
    enum Entry: Identifiable, Equatable {
        case action(ThunderstormExtensionAction)
        case submenu(ThunderstormExtensionNode, section: String?)

        var id: String {
            switch self {
            case .action(let action): return action.id
            case .submenu(let node, _): return node.id
            }
        }

        var section: String? {
            switch self {
            case .action(let action): return action.section
            case .submenu(_, let section): return section
            }
        }
    }

    /// The rows of one level of a panel (or of a submenu): its actions and
    /// its submenus, sections kept, submenus not opened.
    static func entries(_ panel: ThunderstormExtensionNode?) -> [Entry] {
        guard let panel else { return [] }
        var out: [Entry] = []
        func walk(_ node: ThunderstormExtensionNode, section: String?) {
            for child in node.content {
                switch child.type {
                case "action":
                    out.append(.action(ThunderstormExtensionAction(id: child.id, node: child, section: section)))
                case "action-panel-section":
                    walk(child, section: child.string("title") ?? child.id)
                case "action-panel-submenu":
                    out.append(.submenu(child, section: section))
                default:
                    walk(child, section: section)
                }
            }
        }
        walk(panel, section: nil)
        return out
    }

    /// The actions of a panel's first level, in order: the first is the
    /// primary action (↵), the second the secondary one (⌘↵). A submenu's
    /// actions wait for it to open.
    static func flatten(_ panel: ThunderstormExtensionNode?) -> [ThunderstormExtensionAction] {
        entries(panel).compactMap { entry in
            if case .action(let action) = entry { return action }
            return nil
        }
    }

    /// Every action of a panel, its submenus' included, in order: what a
    /// declared shortcut can reach without the submenu being open. The ⌘K
    /// menu still shows one level at a time (`entries`).
    static func allActions(_ panel: ThunderstormExtensionNode?) -> [ThunderstormExtensionAction] {
        guard let panel else { return [] }
        var out: [ThunderstormExtensionAction] = []
        func walk(_ node: ThunderstormExtensionNode, section: String?) {
            for child in node.content {
                switch child.type {
                case "action":
                    out.append(ThunderstormExtensionAction(id: child.id, node: child, section: section))
                case "action-panel-section":
                    walk(child, section: child.string("title") ?? child.id)
                default:
                    walk(child, section: section)
                }
            }
        }
        walk(panel, section: nil)
        return out
    }

    /// The node of the submenu `id` anywhere in `panel`.
    static func submenu(_ id: String, in panel: ThunderstormExtensionNode?) -> ThunderstormExtensionNode? {
        guard let panel else { return nil }
        for child in panel.content {
            if child.type == "action-panel-submenu", child.id == id { return child }
            if child.type != "action", let found = submenu(id, in: child) { return found }
        }
        return nil
    }

    /// "⌘⇧C" for `{ modifiers: ["cmd", "shift"], key: "c" }`.
    static func describe(shortcut: ThunderstormJSON?) -> String? {
        guard let shortcut else { return nil }
        let value = shortcut["macOS"] ?? shortcut
        guard let key = value["key"]?.string else { return nil }
        let order = ["ctrl": "⌃", "opt": "⌥", "shift": "⇧", "cmd": "⌘"]
        let modifiers = (value["modifiers"]?.array ?? []).compactMap(\.string)
        let prefix = ["ctrl", "opt", "shift", "cmd"].filter(modifiers.contains).compactMap { order[$0] }.joined()
        let keyNames = [
            "return": "↵", "enter": "↵", "delete": "⌫", "backspace": "⌫", "deleteForward": "⌦",
            "arrowUp": "↑", "arrowDown": "↓", "arrowLeft": "←", "arrowRight": "→",
            "tab": "⇥", "escape": "⎋", "space": "Space", "pageUp": "⇞", "pageDown": "⇟", "home": "↖", "end": "↘",
        ]
        return prefix + (keyNames[key] ?? key.uppercased())
    }
}

// MARK: - Images

/// Where an icon comes from, resolved against the extension's assets.
indirect enum ThunderstormExtensionImage: Equatable {
    case symbol(String, tint: Color?)
    case file(URL, tint: Color?, circle: Bool)
    /// A web or `data:` image, and what draws while it loads or when it
    /// cannot (`Image.fallback`).
    case remote(URL, circle: Bool, fallback: ThunderstormExtensionImage?)
    case fileIcon(URL)
    case text(String)
    case color(Color)
    case none

    static func resolve(_ value: ThunderstormJSON?, assets: URL, appearanceIsDark: Bool = true) -> ThunderstormExtensionImage {
        guard let value, !value.isNull else { return .none }
        if let text = value.string {
            return resolveSource(text, assets: assets, tint: nil, circle: false, fallback: nil)
        }
        if let path = value["fileIcon"]?.string {
            return .fileIcon(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        }
        let tint = ThunderstormExtensionColor.resolve(value["tintColor"], appearanceIsDark: appearanceIsDark)
        let circle = value["mask"]?.string == "circle"
        // A fallback is a whole image of its own (an Icon, a file, a URL);
        // one that names no source draws nothing, so it is left out.
        let fallback: ThunderstormExtensionImage? = value["fallback"].flatMap { candidate in
            guard !candidate.isNull else { return nil }
            let resolved = resolve(candidate, assets: assets, appearanceIsDark: appearanceIsDark)
            return resolved == .none ? nil : resolved
        }
        let source = value["source"]
        if let text = source?.string {
            return resolveSource(text, assets: assets, tint: tint, circle: circle, fallback: fallback)
        }
        if let themed = source?[appearanceIsDark ? "dark" : "light"]?.string ?? source?["light"]?.string {
            return resolveSource(themed, assets: assets, tint: tint, circle: circle, fallback: fallback)
        }
        if let light = value["light"]?.string ?? value["dark"]?.string {
            return resolveSource(
                appearanceIsDark ? (value["dark"]?.string ?? light) : light,
                assets: assets,
                tint: tint,
                circle: circle,
                fallback: fallback
            )
        }
        return fallback ?? .none
    }

    private static func resolveSource(
        _ source: String,
        assets: URL,
        tint: Color?,
        circle: Bool,
        fallback: ThunderstormExtensionImage?
    ) -> ThunderstormExtensionImage {
        if source.hasPrefix("droppy-icon:") {
            return .symbol(ThunderstormExtensionIcons.symbolName(forIcon: String(source.dropFirst("droppy-icon:".count))), tint: tint)
        }
        if source.hasPrefix("http://") || source.hasPrefix("https://"), let url = URL(string: source) {
            return .remote(url, circle: circle, fallback: fallback)
        }
        if source.hasPrefix("data:"), let url = URL(string: source) {
            return .remote(url, circle: circle, fallback: fallback)
        }
        if source.hasPrefix("/") || source.hasPrefix("~") {
            let file = URL(fileURLWithPath: (source as NSString).expandingTildeInPath)
            // A missing file draws its fallback, when the command gave one.
            if let fallback, !FileManager.default.fileExists(atPath: file.path) {
                return fallback
            }
            return .file(file, tint: tint, circle: circle)
        }
        if source.count <= 2, source.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) {
            return .text(source)
        }
        let file = assets.appendingPathComponent(source)
        if FileManager.default.fileExists(atPath: file.path) {
            return .file(file, tint: tint, circle: circle)
        }
        return fallback ?? .text(source)
    }
}

enum ThunderstormExtensionColor {
    static func resolve(_ value: ThunderstormJSON?, appearanceIsDark: Bool = true) -> Color? {
        guard let value, !value.isNull else { return nil }
        if let text = value.string { return named(text) }
        if let themed = value[appearanceIsDark ? "dark" : "light"]?.string ?? value["light"]?.string {
            return named(themed)
        }
        return nil
    }

    static func named(_ name: String) -> Color? {
        switch name {
        case "raycast-blue": return .blue
        case "raycast-green": return .green
        case "raycast-magenta": return .pink
        case "raycast-orange": return .orange
        case "raycast-purple": return .purple
        case "raycast-red": return .red
        case "raycast-yellow": return .yellow
        case "raycast-primary-text": return .primary
        case "raycast-secondary-text": return .secondary
        default: return hex(name)
        }
    }

    private static func hex(_ text: String) -> Color? {
        var value = text.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6 || value.count == 8, let number = UInt64(value, radix: 16) else {
            return nil
        }
        let hasAlpha = value.count == 8
        let red = Double((number >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let green = Double((number >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let blue = Double((number >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let alpha = hasAlpha ? Double(number & 0xFF) / 255 : 1
        return Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}
