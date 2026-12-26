//
//  DroppyFilledSymbol.swift
//  DroppyKit
//
//  Droppy draws SF Symbols in their filled variant. SwiftUI gets that from
//  the host's window roots (`symbolVariants = .fill`); AppKit's
//  `NSImage(systemSymbolName:)` has no variant and draws exactly the name it
//  is given, so DroppyKit's AppKit images (a droplet's settings menu rows, a
//  picker face) resolve the filled name here first. Mirror of the host's
//  `DroppyFilledSymbol`.
//

import AppKit

enum DroppyFilledSymbol {
    /// The filled name when the system has one, else `name` unchanged
    /// (chevrons, arrows, `plus`, `xmark` have no filled variant).
    static func name(_ name: String) -> String {
        guard !name.isEmpty else { return name }
        cacheLock.lock()
        let cached = resolved[name]
        cacheLock.unlock()
        if let cached { return cached }

        let filled = candidates(for: name).first(where: exists) ?? name
        cacheLock.lock()
        if resolved.count >= 256 {
            resolved.removeAll()
        }
        resolved[name] = filled
        cacheLock.unlock()
        return filled
    }

    /// `NSImage(systemSymbolName:)` for the filled variant of `name`.
    static func image(_ name: String, accessibilityDescription: String? = nil) -> NSImage? {
        NSImage(systemSymbolName: self.name(name), accessibilityDescription: accessibilityDescription)
    }

    private static func candidates(for name: String) -> [String] {
        let parts = name.split(separator: ".").map(String.init)
        if parts.contains("fill") || parts.contains("filled") { return [] }

        var list = [name + ".fill"]
        if let on = parts.firstIndex(of: "on"), on > 0 {
            var compound = parts
            compound.insert("fill", at: on)
            compound.append("fill")
            list.append(compound.joined(separator: "."))
        }
        if parts.count > 1 {
            for index in stride(from: parts.count - 1, through: 1, by: -1) {
                var inserted = parts
                inserted.insert("fill", at: index)
                list.append(inserted.joined(separator: "."))
            }
        }
        return list
    }

    private static func exists(_ name: String) -> Bool {
        NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
    }

    private static let cacheLock = NSLock()
    private static var resolved: [String: String] = [:]
}
