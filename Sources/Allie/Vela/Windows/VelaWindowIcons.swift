import AllieKit
//
//  VelaWindowIcons.swift
//  Droppy
//
//  Each window command's icon draws where it puts the window: a small
//  screen outline with the target region filled, and for a command that
//  moves or resizes from where the window is, a dashed outline of where it
//  starts. Drawn once per command at 2x into a template bitmap (so it takes
//  the row's ink like every symbol) and kept for the session; never per
//  frame. Commands that are not a region (Restore, display moves, full
//  screen, Spaces) keep their symbol.
//

import AppKit

/// What a command's icon shows, in fractions of a landscape screen.
struct VelaWindowIconSpec: Sendable, Hashable {
    let filled: VelaUnitRect
    var ghost: VelaUnitRect?
}

extension VelaWindowCommand {
    var iconSpec: VelaWindowIconSpec? {
        switch self {
        case .center:
            return VelaWindowIconSpec(
                filled: VelaUnitRect(x: 0.25, y: 0.22, width: 0.5, height: 0.56),
                ghost: VelaUnitRect(x: 0.06, y: 0.08, width: 0.5, height: 0.56)
            )
        case .reasonableSize:
            return VelaWindowIconSpec(filled: VelaUnitRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6))
        case .maximizeHeight:
            return VelaWindowIconSpec(
                filled: VelaUnitRect(x: 0.3, y: 0, width: 0.4, height: 1),
                ghost: VelaUnitRect(x: 0.3, y: 0.25, width: 0.4, height: 0.5)
            )
        case .maximizeWidth:
            return VelaWindowIconSpec(
                filled: VelaUnitRect(x: 0, y: 0.3, width: 1, height: 0.4),
                ghost: VelaUnitRect(x: 0.25, y: 0.3, width: 0.5, height: 0.4)
            )
        case .makeLarger:
            return VelaWindowIconSpec(
                filled: VelaUnitRect(x: 0.15, y: 0.15, width: 0.7, height: 0.7),
                ghost: VelaUnitRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
            )
        case .makeSmaller:
            return VelaWindowIconSpec(
                filled: VelaUnitRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4),
                ghost: VelaUnitRect(x: 0.15, y: 0.15, width: 0.7, height: 0.7)
            )
        case .nudgeLeft, .nudgeRight, .nudgeUp, .nudgeDown:
            let start = VelaUnitRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
            var moved = start
            switch self {
            case .nudgeLeft: moved.x = 0.12
            case .nudgeRight: moved.x = 0.48
            case .nudgeUp: moved.y = 0.1
            default: moved.y = 0.5
            }
            return VelaWindowIconSpec(filled: moved, ghost: start)
        default:
            guard let unit = unitRect(isPortrait: false) else { return nil }
            return VelaWindowIconSpec(filled: unit)
        }
    }
}

@MainActor
enum VelaWindowIcons {
    private static var cache: [VelaWindowIconSpec: NSImage] = [:]

    /// The drawn icon for a window command's row, or nil for a row that
    /// keeps its symbol.
    static func icon(forCommandID commandID: String) -> NSImage? {
        guard let command = VelaWindowCommand(commandID: commandID),
              let spec = command.iconSpec else { return nil }
        return icon(for: spec)
    }

    /// The command's icon for Settings: drawn, or its symbol.
    static func image(for command: VelaWindowCommand) -> NSImage {
        if let spec = command.iconSpec { return icon(for: spec) }
        let symbol = NSImage(systemSymbolName: command.symbolName, accessibilityDescription: nil) ?? NSImage()
        symbol.isTemplate = true
        return symbol
    }

    /// A region on a screen outline, for previews of layouts and
    /// workspaces' arrangements.
    static func icon(for spec: VelaWindowIconSpec) -> NSImage {
        if let cached = cache[spec] { return cached }
        let image = render(spec)
        cache[spec] = image
        return image
    }

    // MARK: Drawing

    /// The icon's canvas, the size a symbol row icon is drawn at.
    private static let points: CGFloat = 36

    private static func render(_ spec: VelaWindowIconSpec) -> NSImage {
        let size = NSSize(width: points, height: points)
        let image = NSImage(size: size)
        let pixels = Int(points * 2)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            image.isTemplate = true
            return image
        }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            draw(spec, in: NSRect(origin: .zero, size: size))
            context.flushGraphics()
        }
        NSGraphicsContext.restoreGraphicsState()
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }

    private static func draw(_ spec: VelaWindowIconSpec, in bounds: NSRect) {
        // A 16:11 screen in the middle of the canvas.
        let screen = NSRect(x: 3, y: 7.5, width: 30, height: 21)
        let outline = NSBezierPath(roundedRect: screen, xRadius: 3.5, yRadius: 3.5)
        outline.lineWidth = 1.6
        NSColor.black.withAlphaComponent(0.55).setStroke()
        outline.stroke()

        let inner = screen.insetBy(dx: 2.6, dy: 2.6)
        if let ghost = spec.ghost {
            let path = NSBezierPath(roundedRect: rect(ghost, in: inner), xRadius: 1.2, yRadius: 1.2)
            path.lineWidth = 1
            path.setLineDash([1.6, 1.4], count: 2, phase: 0)
            NSColor.black.withAlphaComponent(0.6).setStroke()
            path.stroke()
        }
        let filled = NSBezierPath(roundedRect: rect(spec.filled, in: inner), xRadius: 1.5, yRadius: 1.5)
        NSColor.black.setFill()
        filled.fill()
    }

    /// A unit rect (from the top left) in a drawing rect (from the bottom
    /// left), a hair apart from its neighbours.
    private static func rect(_ unit: VelaUnitRect, in area: NSRect) -> NSRect {
        let x = area.minX + area.width * CGFloat(unit.x)
        let width = area.width * CGFloat(unit.width)
        let height = area.height * CGFloat(unit.height)
        let y = area.maxY - area.height * CGFloat(unit.y) - height
        return NSRect(x: x, y: y, width: width, height: height).insetBy(dx: 0.5, dy: 0.5)
    }
}
