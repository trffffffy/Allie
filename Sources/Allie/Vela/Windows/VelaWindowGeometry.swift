import DroppyKit
//
//  ThunderstormWindowGeometry.swift
//  Droppy
//
//  The measuring half of Thunderstorm's window management: displays as the
//  window engine sees them, regions as fractions of a display, gaps, and
//  the queue every multi-window job runs its Accessibility calls on.
//
//  Frames here are in Accessibility's coordinates, the ones the window
//  engine (`WindowSnapEngine`) reads and writes: from the top left of the
//  main display, y down. Displays are measured on the main thread
//  (`ThunderstormDisplays.current()`) and handed to work off it as values.
//

import AppKit
import CoreGraphics
import Foundation

// MARK: - Regions

/// A rectangle in fractions of a display's usable area: x and y from its
/// top left, width and height of the whole.
struct ThunderstormUnitRect: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let full = ThunderstormUnitRect(x: 0, y: 0, width: 1, height: 1)

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// `rect` as fractions of `area`, kept inside it.
    init(_ rect: CGRect, in area: CGRect) {
        let width = max(area.width, 1)
        let height = max(area.height, 1)
        let minX = min(max((rect.minX - area.minX) / width, 0), 1)
        let minY = min(max((rect.minY - area.minY) / height, 0), 1)
        let maxX = min(max((rect.maxX - area.minX) / width, minX), 1)
        let maxY = min(max((rect.maxY - area.minY) / height, minY), 1)
        self.init(x: Double(minX), y: Double(minY), width: Double(maxX - minX), height: Double(maxY - minY))
    }

    /// The rectangle in `area`, on whole points. Edges are rounded, not the
    /// size, so two neighbours share their edge exactly.
    func rect(in area: CGRect) -> CGRect {
        let minX = (area.minX + area.width * CGFloat(x)).rounded()
        let minY = (area.minY + area.height * CGFloat(y)).rounded()
        let maxX = (area.minX + area.width * CGFloat(x + width)).rounded()
        let maxY = (area.minY + area.height * CGFloat(y + height)).rounded()
        return CGRect(x: minX, y: minY, width: max(maxX - minX, 1), height: max(maxY - minY, 1))
    }
}

// MARK: - Displays

/// One display, measured on the main thread.
struct ThunderstormDisplay: Sendable, Identifiable {
    /// The display's lasting identity (its UUID), which survives
    /// reconnecting and rearranging.
    let id: String
    let name: String
    /// The whole display.
    let frame: CGRect
    /// Where windows may go: the display without the menu bar, the Dock,
    /// Window Snap's dead zones and Stage Manager's strip.
    let visibleFrame: CGRect
    let isMain: Bool

    var isPortrait: Bool { frame.height > frame.width }
}

@MainActor
enum ThunderstormDisplays {
    /// Every display, left to right and then top to bottom.
    static func current() -> [ThunderstormDisplay] {
        let screens = NSScreen.screens
        guard let main = screens.first else { return [] }
        let primaryHeight = main.frame.maxY
        let stripInset = ThunderstormStageManager.stripInset()
        var displays: [ThunderstormDisplay] = []
        for (index, screen) in screens.enumerated() {
            let frame = axRect(screen.frame, primaryHeight: primaryHeight)
            var visible = axRect(screen.windowSnapVisibleFrame, primaryHeight: primaryHeight)
            if let stripInset, visible.width > stripInset.width * 3 {
                if stripInset.onLeft {
                    visible = CGRect(x: visible.minX + stripInset.width, y: visible.minY, width: visible.width - stripInset.width, height: visible.height)
                } else {
                    visible = CGRect(x: visible.minX, y: visible.minY, width: visible.width - stripInset.width, height: visible.height)
                }
            }
            displays.append(ThunderstormDisplay(
                id: identifier(of: screen) ?? "display-\(index)",
                name: screen.localizedName,
                frame: frame,
                visibleFrame: visible,
                isMain: index == 0
            ))
        }
        return displays.sorted { lhs, rhs in
            if lhs.frame.minX != rhs.frame.minX { return lhs.frame.minX < rhs.frame.minX }
            return lhs.frame.minY < rhs.frame.minY
        }
    }

    /// The display's UUID, the identity layouts and workspaces keep.
    static func identifier(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let displayID = CGDirectDisplayID(number.uint32Value)
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            return "display-\(displayID)"
        }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    /// The display the pointer is on.
    static func underPointer(in displays: [ThunderstormDisplay]) -> ThunderstormDisplay? {
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        let location = NSEvent.mouseLocation
        let point = CGPoint(x: location.x, y: primaryHeight - location.y)
        return displays.first { $0.frame.insetBy(dx: -1, dy: -1).contains(point) }
            ?? displays.first(where: \.isMain)
            ?? displays.first
    }

    private static func axRect(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// Stage Manager's strip of recent apps, which windows should not cover.
/// macOS reports no frame for it, so its side and a measured width stand
/// in: the side opposite the Dock when the Dock is on the left, the left
/// otherwise.
enum ThunderstormStageManager {
    /// The strip's thumbnails and their margin, in points.
    static let stripWidth: CGFloat = 190

    /// The width to keep clear and on which side, or nil when Stage Manager
    /// is off or its strip is hidden.
    static func stripInset() -> (width: CGFloat, onLeft: Bool)? {
        var enabled = false
        var stripHidden = false
        var dockOnLeft = false
        // Other apps' preferences domains: fenced like every foreign read.
        _ = DroppyExceptionFence.guarding("ThunderstormStageManager.read") {
            let windowManager = "com.apple.WindowManager" as CFString
            CFPreferencesAppSynchronize(windowManager)
            enabled = (CFPreferencesCopyAppValue("GloballyEnabled" as CFString, windowManager) as? Bool) ?? false
            stripHidden = (CFPreferencesCopyAppValue("AutoHide" as CFString, windowManager) as? Bool) ?? false
            let orientation = CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString) as? String
            dockOnLeft = orientation == "left"
        }
        guard enabled, !stripHidden else { return nil }
        return (stripWidth, !dockOnLeft)
    }
}

// MARK: - Geometry

enum ThunderstormWindowGeometry {
    /// The display that holds most of `frame`, or the nearest one.
    static func display(containing frame: CGRect, in displays: [ThunderstormDisplay]) -> ThunderstormDisplay? {
        var best: ThunderstormDisplay?
        var bestArea: CGFloat = 0
        for display in displays {
            let overlap = display.frame.intersection(frame)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            if area > bestArea {
                bestArea = area
                best = display
            }
        }
        if let best { return best }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return displays.min { distance(center, $0.frame) < distance(center, $1.frame) }
    }

    private static func distance(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }

    /// Gaps between windows: a full gap where the window meets the edge of
    /// `area`, half a gap where it meets a neighbour, so two neighbours end
    /// up a full gap apart.
    static func applyingGap(_ rect: CGRect, in area: CGRect, gap: CGFloat) -> CGRect {
        guard gap > 0 else { return rect }
        let tolerance: CGFloat = 2
        let left = abs(rect.minX - area.minX) <= tolerance ? gap : gap / 2
        let right = abs(rect.maxX - area.maxX) <= tolerance ? gap : gap / 2
        let top = abs(rect.minY - area.minY) <= tolerance ? gap : gap / 2
        let bottom = abs(rect.maxY - area.maxY) <= tolerance ? gap : gap / 2
        let width = rect.width - left - right
        let height = rect.height - top - bottom
        // A gap never squeezes a window to nothing.
        guard width >= 80, height >= 60 else { return rect }
        return CGRect(x: rect.minX + left, y: rect.minY + top, width: width, height: height).integral
    }

    /// `rect` no bigger than `area` and inside it.
    static func clamped(_ rect: CGRect, to area: CGRect) -> CGRect {
        let width = min(rect.width, area.width)
        let height = min(rect.height, area.height)
        let x = min(max(rect.minX, area.minX), area.maxX - width)
        let y = min(max(rect.minY, area.minY), area.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// `frame` carried from one display to another: the same place and
    /// share of the usable area, no bigger than the new display allows.
    static func carried(_ frame: CGRect, from source: ThunderstormDisplay, to target: ThunderstormDisplay) -> CGRect {
        let unit = ThunderstormUnitRect(frame, in: source.visibleFrame)
        let scaled = unit.rect(in: target.visibleFrame)
        // A window that fitted keeps its size where it still fits.
        let width = frame.width <= target.visibleFrame.width ? frame.width : scaled.width
        let height = frame.height <= target.visibleFrame.height ? frame.height : scaled.height
        let resized = CGRect(x: scaled.minX, y: scaled.minY, width: width, height: height)
        return clamped(resized, to: target.visibleFrame)
    }

    /// Where a window of `size` sits out of view: tucked behind a corner of
    /// `display` with a sliver showing, at the first corner no other display
    /// touches. macOS keeps a sliver of every window on screen, so the
    /// window stays reachable and nothing about it changes.
    static func hidingOrigin(for size: CGSize, on display: ThunderstormDisplay, among displays: [ThunderstormDisplay]) -> CGPoint {
        let sliver: CGFloat = 1
        let frame = display.frame
        let candidates = [
            CGPoint(x: frame.maxX - sliver, y: frame.maxY - sliver),
            CGPoint(x: frame.minX - size.width + sliver, y: frame.maxY - sliver),
            CGPoint(x: frame.maxX - sliver, y: display.visibleFrame.minY),
            CGPoint(x: frame.minX - size.width + sliver, y: display.visibleFrame.minY),
        ]
        let others = displays.filter { $0.id != display.id }
        for origin in candidates {
            let rect = CGRect(origin: origin, size: size)
            if !others.contains(where: { $0.frame.intersects(rect) }) {
                return origin
            }
        }
        return candidates[0]
    }

    /// Whether two frames are the same to within a couple of points (apps
    /// round sizes to their own steps).
    static func isSame(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat = 3) -> Bool {
        abs(lhs.minX - rhs.minX) <= tolerance
            && abs(lhs.minY - rhs.minY) <= tolerance
            && abs(lhs.width - rhs.width) <= tolerance
            && abs(lhs.height - rhs.height) <= tolerance
    }
}

// MARK: - Work off the main thread

/// The queue window jobs that touch many windows run their Accessibility
/// calls on: one at a time, never on the main thread, never on the
/// cooperative pool (each call can wait on another app for a quarter
/// second).
enum ThunderstormWindowWork {
    private static let queue = DispatchQueue(label: "app.getdroppy.thunderstorm.windows", qos: .userInitiated)

    @discardableResult
    static func run<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withOneShotContinuation { continuation in
            queue.async {
                continuation.resume(returning: body())
            }
        }
    }

    /// The same, for the quit path, which cannot wait for a later turn.
    @discardableResult
    static func runAndWait<T: Sendable>(_ body: @escaping @Sendable () -> T) -> T {
        queue.sync(execute: body)
    }
}
