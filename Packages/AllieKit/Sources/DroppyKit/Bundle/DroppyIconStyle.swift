//
//  DroppyIconStyle.swift
//  DroppyKit
//
//  The icon and widget style the user picked in System Settings, and the
//  system's own renderer that draws an icon in it.
//
//  macOS 26 lets a user draw every app icon Default, Clear or Tinted, each
//  light or dark, with a tint colour of their choosing. The Dock, Finder and
//  Launchpad follow it live. Droppy draws droplet icons itself, so without
//  this every droplet stayed Default light while the Dock beside it went
//  clear or tinted.
//
//  There is no public API for either half. The style lives in the global
//  defaults domain (`AppleIconAppearanceTheme`, strings confirmed in the
//  macOS 27 shared cache), the tint is resolved by AppKit's
//  `SLSIconAppearanceConfiguration` category, and the renderer is
//  IconServices' `ISBundleIcon`, the same one that draws the Dock. Every
//  private call below is looked up by name, checked with
//  `responds(to:)` first, and falls back to something public when it is not
//  there: Default plus the interface style for the style, the accent colour
//  for the tint, and `nil` from the renderer so the caller draws its own
//  pre-rendered artwork. Droppy ships under Developer ID, so this is a
//  stability risk to guard, not a review risk.
//

import Accelerate
import AppKit
import Foundation
import Observation
import SwiftUI

// MARK: - Style

/// One of the six ways macOS 26 and later draws an app icon, plus the tint.
///
/// Read the user's current choice from ``DroppyIconStyleObserver/shared``,
/// which updates live when it changes in System Settings ▸ Appearance, or
/// from `@Environment(\.droppyIconStyle)` inside a surface the host draws.
/// On macOS 14 and 15, which have no icon style, it is always ``Variant/default``
/// in the interface's light or dark.
public struct DroppyIconStyle: Hashable, Sendable, CustomStringConvertible {
    /// Light or dark: the icon's own appearance, which is not always the
    /// window's. `ClearLight` stays light on a dark desktop.
    public enum Appearance: String, Hashable, Sendable, CaseIterable {
        case light
        case dark
    }

    /// The material family.
    public enum Variant: String, Hashable, Sendable, CaseIterable {
        /// Full colour, the icon as designed.
        case `default`
        /// Frosted glass, no hue: hierarchy from luminance and opacity.
        case clear
        /// The clear treatment washed in ``DroppyIconStyle/tint``.
        case tinted
    }

    /// A tint colour, as extended sRGB components.
    public struct Tint: Hashable, Sendable, CustomStringConvertible {
        public var red: Double
        public var green: Double
        public var blue: Double

        public init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        /// The colour's sRGB components, or `nil` for a pattern or catalog
        /// colour that has none.
        public init?(_ color: NSColor) {
            guard let srgb = color.usingColorSpace(.extendedSRGB) else { return nil }
            self.init(
                red: Double(srgb.redComponent),
                green: Double(srgb.greenComponent),
                blue: Double(srgb.blueComponent)
            )
        }

        public var nsColor: NSColor {
            NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: 1)
        }

        /// Quantised to 8 bits a channel, so two reads of the same system
        /// colour through different colour spaces do not count as a change.
        public var hexString: String {
            func byte(_ value: Double) -> Int {
                // Clamp before conversion: extended channels can exceed Int,
                // and a non-finite component must not trap hashing the tint.
                guard value > 0 else { return 0 }
                if value >= 1 { return 255 }
                return Int((value * 255).rounded())
            }
            return String(format: "%02X%02X%02X", byte(red), byte(green), byte(blue))
        }

        public var description: String { "#\(hexString)" }

        public static func == (lhs: Tint, rhs: Tint) -> Bool { lhs.hexString == rhs.hexString }
        public func hash(into hasher: inout Hasher) { hasher.combine(hexString) }
    }

    public var appearance: Appearance
    public var variant: Variant
    /// The tint colour. Only ``Variant/tinted`` uses it; it is `nil` for the
    /// other variants so they compare equal whatever the tint setting is.
    public var tint: Tint?

    public init(appearance: Appearance, variant: Variant, tint: Tint? = nil) {
        self.appearance = appearance
        self.variant = variant
        self.tint = variant == .tinted ? (tint ?? Self.fallbackTint) : nil
    }

    /// Default light: what every icon looked like before macOS 26.
    public static let light = DroppyIconStyle(appearance: .light, variant: .default)
    /// Default dark.
    public static let dark = DroppyIconStyle(appearance: .dark, variant: .default)

    /// The tint used when the system offers none: the blue of the Automatic
    /// swatch in System Settings.
    public static let fallbackTint = Tint(red: 0.0, green: 0.533, blue: 1.0)

    /// All six renditions, tinted ones in `tint`. Useful for a preview grid.
    public static func allRenditions(tint: Tint = fallbackTint) -> [DroppyIconStyle] {
        [
            DroppyIconStyle(appearance: .light, variant: .default),
            DroppyIconStyle(appearance: .dark, variant: .default),
            DroppyIconStyle(appearance: .light, variant: .clear),
            DroppyIconStyle(appearance: .dark, variant: .clear),
            DroppyIconStyle(appearance: .light, variant: .tinted, tint: tint),
            DroppyIconStyle(appearance: .dark, variant: .tinted, tint: tint),
        ]
    }

    /// The rendition's file-safe name: `default`, `dark`, `clear-light`,
    /// `clear-dark`, `tinted-light` or `tinted-dark`.
    public var renditionName: String {
        switch (variant, appearance) {
        case (.default, .light): return "default"
        case (.default, .dark): return "dark"
        case (.clear, .light): return "clear-light"
        case (.clear, .dark): return "clear-dark"
        case (.tinted, .light): return "tinted-light"
        case (.tinted, .dark): return "tinted-dark"
        }
    }

    /// A key that differs for every distinct picture, tint included.
    public var cacheKey: String {
        if let tint { return "\(renditionName)#\(tint.hexString)" }
        return renditionName
    }

    public var description: String { cacheKey }

    // MARK: Resolving

    /// The global defaults keys macOS 26 and later write.
    public enum DefaultsKey {
        public static let theme = "AppleIconAppearanceTheme"
        public static let tintColor = "AppleIconAppearanceTintColor"
        public static let customTintColor = "AppleIconAppearanceCustomTintColor"
        public static let interfaceStyle = "AppleInterfaceStyle"
    }

    /// The style a theme string names. `nil` or empty is Default, and the
    /// `…Automatic` themes follow `interfaceIsDark`, as do unknown ones.
    public static func resolve(themeName: String?, interfaceIsDark: Bool, tint: Tint?) -> DroppyIconStyle {
        let name = (themeName ?? "").lowercased()
        let variant: Variant
        if name.hasPrefix("clear") {
            variant = .clear
        } else if name.hasPrefix("tinted") {
            variant = .tinted
        } else {
            variant = .default
        }
        let appearance: Appearance
        if name.hasSuffix("light") {
            appearance = .light
        } else if name.hasSuffix("dark") {
            appearance = .dark
        } else {
            appearance = interfaceIsDark ? .dark : .light
        }
        return DroppyIconStyle(appearance: appearance, variant: variant, tint: tint)
    }

    /// The user's style right now, read from the global defaults.
    ///
    /// Cheap: three defaults reads, plus the tint lookup when the style is
    /// tinted. On macOS 14 and 15 it is always Default.
    public static func readCurrent() -> DroppyIconStyle {
        let defaults = UserDefaults.standard
        let interfaceIsDark = defaults.string(forKey: DefaultsKey.interfaceStyle)?.lowercased() == "dark"
        guard #available(macOS 26, *) else {
            return interfaceIsDark ? .dark : .light
        }
        let theme = defaults.string(forKey: DefaultsKey.theme)
        var style = resolve(themeName: theme, interfaceIsDark: interfaceIsDark, tint: nil)
        if style.variant == .tinted {
            style.tint = DroppyIconTintResolver.currentTint() ?? fallbackTint
        }
        return style
    }
}

// MARK: - Tint

/// Where the tint colour comes from. Every step is guarded.
enum DroppyIconTintResolver {
    static func currentTint() -> DroppyIconStyle.Tint? {
        if let color = resolvedFromWorkspace(), let tint = DroppyIconStyle.Tint(color) {
            return tint
        }
        if let color = resolvedFromConfiguration(), let tint = DroppyIconStyle.Tint(color) {
            return tint
        }
        if let tint = parsedCustomTint() {
            return tint
        }
        return DroppyIconStyle.Tint(NSColor.controlAccentColor)
    }

    /// `-[NSWorkspace currentIconAppearanceConfiguration]` and AppKit's
    /// `-resolvedIconTintColor` on it: the colour the Dock tints with,
    /// Automatic, wallpaper and custom tints already resolved.
    private static func resolvedFromWorkspace() -> NSColor? {
        let workspace = NSWorkspace.shared
        let configurationSelector = NSSelectorFromString("currentIconAppearanceConfiguration")
        guard workspace.responds(to: configurationSelector),
              let configuration = workspace.perform(configurationSelector)?.takeUnretainedValue() as? NSObject
        else { return nil }
        return resolvedTint(of: configuration)
    }

    private static func resolvedFromConfiguration() -> NSColor? {
        guard let type = NSClassFromString("SLSIconAppearanceConfiguration") as? NSObject.Type else { return nil }
        let fetch = NSSelectorFromString("fetchCurrentIconAppearanceConfiguration")
        guard type.responds(to: fetch),
              let configuration = type.perform(fetch)?.takeUnretainedValue() as? NSObject
        else { return nil }
        return resolvedTint(of: configuration)
    }

    private static func resolvedTint(of configuration: NSObject) -> NSColor? {
        let selector = NSSelectorFromString("resolvedIconTintColor")
        guard configuration.responds(to: selector) else { return nil }
        return configuration.perform(selector)?.takeUnretainedValue() as? NSColor
    }

    /// `AppleIconAppearanceCustomTintColor`, whose format is not documented:
    /// accepted as a string of three or four numbers, or an array of them.
    private static func parsedCustomTint() -> DroppyIconStyle.Tint? {
        let value = UserDefaults.standard.object(forKey: DroppyIconStyle.DefaultsKey.customTintColor)
        var numbers: [Double] = []
        if let string = value as? String {
            numbers = string
                .split(whereSeparator: { $0 == " " || $0 == "," })
                .compactMap { Double($0) }
        } else if let array = value as? [Any] {
            numbers = array.compactMap { ($0 as? NSNumber)?.doubleValue ?? Double("\($0)") }
        }
        guard numbers.count >= 3, numbers.prefix(3).allSatisfy({ (0...1).contains($0) }) else { return nil }
        return DroppyIconStyle.Tint(red: numbers[0], green: numbers[1], blue: numbers[2])
    }
}

// MARK: - Observer

/// The user's icon style, kept current.
///
/// It refreshes on the notification AppKit posts when the icon style changes,
/// on the interface theme change, when Droppy becomes active, and on any
/// write to the global keys it reads. Reading ``style`` from a SwiftUI body
/// subscribes the view, so an icon redraws the moment the user picks another
/// style.
@MainActor
@Observable
public final class DroppyIconStyleObserver {
    public static let shared = DroppyIconStyleObserver()

    /// The current style.
    public private(set) var style: DroppyIconStyle

    @ObservationIgnored private var tokens: [NSObjectProtocol] = []
    @ObservationIgnored private var defaultsObserver: DefaultsKeyObserver?

    private init() {
        style = DroppyIconStyle.readCurrent()
        startObserving()
    }

    /// Re-reads the style now. The observers call this; a caller that knows
    /// something changed may too.
    public func refresh() {
        let next = DroppyIconStyle.readCurrent()
        if next != style {
            style = next
        }
    }

    private func startObserving() {
        // AppKit posts this from NSWorkspace when the icon appearance
        // configuration changes. The constant exists in AppKit but not in the
        // SDK headers, so it is spelled out. Observed on both centres because
        // the private poster's choice is not documented.
        let iconChange = Notification.Name("NSWorkspaceIconAppearanceConfigurationDidChangeNotification")
        let handler: @Sendable (Notification) -> Void = { _ in
            Task { @MainActor in DroppyIconStyleObserver.shared.refresh() }
        }
        tokens.append(NSWorkspace.shared.notificationCenter.addObserver(forName: iconChange, object: nil, queue: .main, using: handler))
        tokens.append(NotificationCenter.default.addObserver(forName: iconChange, object: nil, queue: .main, using: handler))
        for name in ["AppleInterfaceThemeChangedNotification", "AppleColorPreferencesChangedNotification"] {
            tokens.append(DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main, using: handler
            ))
        }
        tokens.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: handler
        ))
        // AppKit posts this once it has applied a new accent colour. The
        // distributed colour-preferences post can arrive before that, so its
        // re-read still sees the old tint and changes nothing; Droppy is an
        // agent app that rarely becomes active, so without this the shelf
        // kept a Tinted icon in the previous accent.
        tokens.append(NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main, using: handler
        ))
        defaultsObserver = DefaultsKeyObserver(keys: [
            DroppyIconStyle.DefaultsKey.theme,
            DroppyIconStyle.DefaultsKey.tintColor,
            DroppyIconStyle.DefaultsKey.customTintColor,
            DroppyIconStyle.DefaultsKey.interfaceStyle,
        ]) {
            Task { @MainActor in DroppyIconStyleObserver.shared.refresh() }
        }
    }
}

/// KVO on the global keys `UserDefaults.standard` can see.
private final class DefaultsKeyObserver: NSObject, @unchecked Sendable {
    private let keys: [String]
    private let onChange: @Sendable () -> Void

    init(keys: [String], onChange: @escaping @Sendable () -> Void) {
        self.keys = keys
        self.onChange = onChange
        super.init()
        for key in keys {
            UserDefaults.standard.addObserver(self, forKeyPath: key, options: [.new], context: nil)
        }
    }

    deinit {
        for key in keys {
            UserDefaults.standard.removeObserver(self, forKeyPath: key)
        }
    }

    override func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        onChange()
    }
}

// MARK: - Environment

private struct DroppyIconStyleKey: EnvironmentKey {
    static let defaultValue: DroppyIconStyle? = nil
}

extension EnvironmentValues {
    /// An icon style a host or preview pins for the views below it.
    ///
    /// `nil`, the default, means "the user's": read
    /// ``DroppyIconStyleObserver/shared`` instead. Droppy pins a style only
    /// for previews of all six renditions.
    public var droppyIconStyle: DroppyIconStyle? {
        get { self[DroppyIconStyleKey.self] }
        set { self[DroppyIconStyleKey.self] = newValue }
    }
}

// MARK: - System renderer

/// Draws an icon the way the Dock does, in any ``DroppyIconStyle``, through
/// the system's own icon renderer.
///
/// The input is a bundle whose `Info.plist` names an icon, either an Icon
/// Composer icon compiled into `Contents/Resources/Assets.car`
/// (`CFBundleIconName`), which is where the real Liquid Glass comes from, or
/// an `.icns` (`CFBundleIconFile`). A compiled droplet is such a bundle.
///
/// Returns `nil` before macOS 26, when the private renderer is missing, or
/// when it produced nothing; the caller then draws its own artwork. Call it
/// off the main thread: the picture is composited in `iconservicesagent`.
public enum DroppySystemIconRenderer {
    /// Whether the system renderer can be used on this Mac at all.
    public static var isAvailable: Bool {
        guard #available(macOS 26, *) else { return false }
        return Runtime.shared != nil
    }

    /// The fraction of a rendered canvas the icon's squircle occupies. The
    /// system pads an icon to 1024 with the squircle at 100...924, room for
    /// its shadow; Droppy draws icons flush, so the padding is cropped.
    public static let iconShapeInset: CGFloat = 100.0 / 1024.0

    private static let displayP3ColorSpace: CGColorSpace =
        CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

    /// Bounded, thread-safe cache of cropped 8-bit Display P3 master renders
    /// keyed by bundle path, on-disk stamp, style, and crop mode so rendering
    /// the same icon at multiple pixel sizes runs IconServices, edge-inset
    /// measurement, cropping, and 16-bit-to-8-bit conversion only once.
    private final class MasterCache: @unchecked Sendable {
        final class Entry: NSObject {
            let image: CGImage
            init(_ image: CGImage) { self.image = image }
        }

        static let shared = MasterCache()

        private let cache: NSCache<NSString, Entry> = {
            let cache = NSCache<NSString, Entry>()
            cache.countLimit = 24
            cache.totalCostLimit = 16 * 1024 * 1024
            return cache
        }()

        func object(forKey key: NSString) -> CGImage? {
            cache.object(forKey: key)?.image
        }

        func setObject(_ image: CGImage, forKey key: NSString) {
            let cost = max(image.width * image.height * 4, image.bytesPerRow * image.height)
            cache.setObject(Entry(image), forKey: key, cost: cost)
        }

        func removeAll() {
            cache.removeAllObjects()
        }
    }

    /// Drops cached full-resolution cropped master renders. Safe from any
    /// thread; call on memory pressure, bundle invalidation, or style changes.
    public static func clearRenderCache() {
        MasterCache.shared.removeAll()
    }

    /// The icon of the bundle at `bundleURL` in `style`, `pixelSize` pixels
    /// square, cropped flush to the squircle unless `cropToIconShape` is
    /// false. Thread-safe and reentrant: calls from several threads run
    /// side by side. Blocking.
    ///
    /// The renderer draws at its own standard sizes (it rounds a request up
    /// to 16, 32, 64, ... 1024), so the result is cropped and then resampled
    /// to exactly `pixelSize`.
    public static func image(
        forBundleAt bundleURL: URL,
        style: DroppyIconStyle,
        pixelSize: Int,
        cropToIconShape: Bool = true
    ) -> CGImage? {
        guard #available(macOS 26, *), let runtime = Runtime.shared, pixelSize > 0 else { return nil }
        // Always the renderer's full-resolution canvas, whatever the target.
        // It snaps a request to its own sizes (16, 24, 32, 128, 256, 1024)
        // and draws the small ones with a softer pipeline: a 64 pt hero cut
        // from its 256 px render measured 15 to 25 % less edge contrast than
        // the 1024 render scaled down, which read as blurry. One 1024 px
        // render costs about 30 ms, off the main thread, and the cropped 8-bit
        // Display P3 master is reused across pixel sizes.
        guard let master = croppedMaster(
            forBundleAt: bundleURL,
            style: style,
            cropToIconShape: cropToIconShape,
            runtime: runtime
        ) else {
            return nil
        }
        if master.width == pixelSize, master.height == pixelSize { return master }
        return highQualityResized(master, to: pixelSize)
    }

    private static func croppedMaster(
        forBundleAt bundleURL: URL,
        style: DroppyIconStyle,
        cropToIconShape: Bool,
        runtime: Runtime
    ) -> CGImage? {
        let key = masterCacheKey(forBundleAt: bundleURL, style: style, cropToIconShape: cropToIconShape)
        if let cached = MasterCache.shared.object(forKey: key) {
            return cached
        }
        guard let rendered = runtime.render(bundleURL: bundleURL, style: style, canvas: fullResolutionCanvas) else {
            return nil
        }
        let width = CGFloat(rendered.width)
        // Where the squircle's edge actually is: measured, not assumed, so
        // the crop never cuts into the anti-aliased rim.
        let inset: CGFloat
        if cropToIconShape {
            inset = measuredEdgeInset(of: rendered) ?? (width * iconShapeInset)
        } else {
            inset = 0
        }
        let origin = inset.rounded()
        let side = rendered.width - 2 * Int(origin)
        guard side > 0,
              let cropped = rendered.cropping(to: CGRect(x: origin, y: origin, width: CGFloat(side), height: CGFloat(side)))
        else { return nil }
        let master = normalizedDisplayP3Master(cropped) ?? cropped
        MasterCache.shared.setObject(master, forKey: key)
        return master
    }

    /// Converts a cropped system-renderer canvas (often 16-bit half-float
    /// extended Display P3) once into 8-bit premultiplied RGBA Display P3 so
    /// every subsequent resize reads 8-bit bytes directly with no per-size
    /// format conversion and detaches from the larger 1024 px backing store.
    private static func normalizedDisplayP3Master(_ image: CGImage) -> CGImage? {
        let space = displayP3ColorSpace
        if image.bitsPerComponent == 8,
           image.bitsPerPixel == 32,
           image.alphaInfo == .premultipliedLast,
           image.colorSpace == space {
            return image
        }
        if let format = vImage_CGImageFormat(
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            colorSpace: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        ), let buffer = try? vImage_Buffer(cgImage: image, format: format, flags: .noFlags) {
            defer { buffer.free() }
            if let converted = try? buffer.createCGImage(format: format, flags: .noFlags) {
                return converted
            }
        }
        // Single 8-bit Display P3 fallback when vImage cannot ingest an
        // unexpected system-renderer pixel format, so MasterCache always stores
        // an 8-bit master and subsequent resizes stay on fast vImageScale_ARGB8888.
        return draw(
            image,
            in: CGRect(x: 0, y: 0, width: image.width, height: image.height),
            canvasWidth: image.width,
            canvasHeight: image.height
        )
    }

    private static func masterCacheKey(
        forBundleAt bundleURL: URL,
        style: DroppyIconStyle,
        cropToIconShape: Bool
    ) -> NSString {
        let path = bundleURL.path
        let stamp = bundleStamp(atPath: path)
        return "\(path)|\(stamp)|\(style.cacheKey)|\(cropToIconShape ? 1 : 0)" as NSString
    }

    private static func bundleStamp(atPath bundlePath: String) -> String {
        let infoStamp = fileStamp(atPath: "\(bundlePath)/Contents/Info.plist")
        let carStamp = fileStamp(atPath: "\(bundlePath)/Contents/Resources/Assets.car")
        if carStamp != "none" {
            return "\(infoStamp):\(carStamp)"
        }
        let icnsStamp = fileStamp(atPath: "\(bundlePath)/Contents/Resources/icon.icns")
        if icnsStamp != "none" {
            return "\(infoStamp):\(icnsStamp)"
        }
        return "\(infoStamp):\(fileStamp(atPath: bundlePath))"
    }

    private static func fileStamp(atPath path: String) -> String {
        var info = stat()
        guard stat(path, &info) == 0 else { return "none" }
        return "\(info.st_size).\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec).\(info.st_ino)"
    }

    /// The renderer's largest canvas.
    static let fullResolutionCanvas = 1024

    /// `image` scaled to `side` square with vImage's high-quality
    /// (Lanczos) resampling, which weighs every source pixel: sharp at a
    /// 64 pt hero and smooth-edged at a 16 pt row alike. Never used to
    /// enlarge: callers render at least as large as they draw.
    static func highQualityResized(_ image: CGImage, to side: Int) -> CGImage? {
        guard side > 0 else { return nil }
        let space = displayP3ColorSpace
        guard let format = vImage_CGImageFormat(
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            colorSpace: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        ), var source = try? vImage_Buffer(cgImage: image, format: format, flags: .noFlags) else {
            return contextResized(image, to: side)
        }
        defer { source.free() }
        guard var destination = try? vImage_Buffer(width: side, height: side, bitsPerPixel: 32) else {
            return contextResized(image, to: side)
        }
        defer { destination.free() }
        // Premultiplied RGBA scales channel-wise exactly like ARGB.
        // Disable internal vImage GCD tiling because callers already bound
        // concurrency across render operations.
        let flags = vImage_Flags(kvImageHighQualityResampling | kvImageDoNotTile)
        let error = vImageScale_ARGB8888(&source, &destination, nil, flags)
        guard error == kvImageNoError, let result = try? destination.createCGImage(format: format, flags: .noFlags) else {
            return contextResized(image, to: side)
        }
        return result
    }

    /// Core Graphics' high-quality filter, halving first: the fallback when
    /// vImage cannot take the image.
    private static func contextResized(_ image: CGImage, to side: Int) -> CGImage? {
        downsampled(image, sourceRect: CGRect(x: 0, y: 0, width: image.width, height: image.height), to: side)
    }

    /// The distance from the canvas edge to the squircle's 50 % alpha
    /// crossing along the middle row, to sub-pixel precision, averaged over
    /// both sides. The middle row misses the drop shadow, which sits below.
    private static func measuredEdgeInset(of image: CGImage) -> CGFloat? {
        let width = image.width
        let height = image.height
        guard width >= 8, height >= 8 else { return nil }
        // 8-bit alpha-only context (space: nil): avoids any ColorSync float
        // color-space conversion on extended Display P3 renders while using
        // 4x less memory and reading identical alpha values.
        var row = [UInt8](repeating: 0, count: width)
        let drawn: Bool = row.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: 1, bitsPerComponent: 8, bytesPerRow: width,
                space: nil, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.alphaOnly.rawValue)
            ) else { return false }
            context.interpolationQuality = .none
            // Draw so that only the middle row lands in the 1 px context.
            context.draw(image, in: CGRect(x: 0, y: -CGFloat(height / 2), width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard drawn else { return nil }
        func alpha(_ x: Int) -> CGFloat { CGFloat(row[x]) / 255 }
        func crossing(from start: Int, step: Int) -> CGFloat? {
            var x = start
            var previous = alpha(x)
            while x + step >= 0, x + step < width {
                let next = alpha(x + step)
                if previous < 0.5, next >= 0.5 {
                    let t = (0.5 - previous) / max(next - previous, 0.0001)
                    // Pixel centres sit at +0.5; the edge lies between them.
                    let position = CGFloat(x) + 0.5 + CGFloat(step) * t
                    return step > 0 ? position : CGFloat(width) - position
                }
                previous = next
                x += step
            }
            return nil
        }
        guard let left = crossing(from: 0, step: 1), let right = crossing(from: width - 1, step: -1) else { return nil }
        let inset = (left + right) / 2
        guard inset > 0, inset < CGFloat(width) * 0.2 else { return nil }
        return inset
    }

    /// `sourceRect` of `image` drawn into a `side` square: halved with
    /// Core Graphics' high-quality filter while more than twice the target,
    /// then one last high-quality step, so every source pixel is averaged in
    /// and small sizes keep smooth edges.
    static func downsampled(_ image: CGImage, sourceRect: CGRect, to side: Int) -> CGImage? {
        var current = image
        var rect = sourceRect
        while rect.width > CGFloat(side) * 2, current.width >= 4 {
            let halfWidth = current.width / 2
            let halfHeight = current.height / 2
            guard let half = draw(current, in: CGRect(x: 0, y: 0, width: halfWidth, height: halfHeight),
                                  canvasWidth: halfWidth, canvasHeight: halfHeight) else { break }
            let scaleX = CGFloat(halfWidth) / CGFloat(current.width)
            let scaleY = CGFloat(halfHeight) / CGFloat(current.height)
            rect = CGRect(x: rect.minX * scaleX, y: rect.minY * scaleY, width: rect.width * scaleX, height: rect.height * scaleY)
            current = half
        }
        // Map `rect` onto the whole target.
        let scaleX = CGFloat(side) / rect.width
        let scaleY = CGFloat(side) / rect.height
        let destination = CGRect(
            x: -rect.minX * scaleX,
            // CG's origin is bottom-left; the inset is symmetric, so the
            // same offset applies from the bottom.
            y: -(CGFloat(current.height) - rect.maxY) * scaleY,
            width: CGFloat(current.width) * scaleX,
            height: CGFloat(current.height) * scaleY
        )
        return draw(current, in: destination, canvasWidth: side, canvasHeight: side)
    }

    private static func draw(_ image: CGImage, in rect: CGRect, canvasWidth: Int, canvasHeight: Int) -> CGImage? {
        // Display P3 whatever the source's space: the renderer may hand back
        // an extended-range space an 8-bit context cannot be created in.
        let space = displayP3ColorSpace
        guard let context = CGContext(
            data: nil, width: canvasWidth, height: canvasHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// Whether `bundleURL` carries an icon the system renderer can draw in
    /// every style: a compiled Icon Composer icon, not a lone `.icns`.
    public static func bundleHasCompiledIcon(at bundleURL: URL) -> Bool {
        let contents = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        guard FileManager.default.fileExists(atPath: contents.appendingPathComponent("Resources/Assets.car").path),
              let info = NSDictionary(contentsOf: contents.appendingPathComponent("Info.plist")),
              let name = info["CFBundleIconName"] as? String, !name.isEmpty
        else { return false }
        return true
    }

    /// The looked-up classes and selectors. `nil` when any is missing.
    private final class Runtime: @unchecked Sendable {
        static let shared: Runtime? = Runtime()

        private let iconClass: NSObject.Type
        private let descriptorClass: NSObject.Type
        private let colorClass: NSObject.Type?

        private let initBundle = NSSelectorFromString("initWithBundleURL:")
        private let initDescriptor = NSSelectorFromString("initWithSize:scale:")
        private let setAppearance = NSSelectorFromString("setAppearance:")
        private let setVariant = NSSelectorFromString("setAppearanceVariant:")
        private let setTint = NSSelectorFromString("setTintColor:")
        private let prepare = NSSelectorFromString("prepareImageForDescriptor:")
        private let imageObjectFor = NSSelectorFromString("imageForImageDescriptor:")
        private let isPlaceholderSelector = NSSelectorFromString("placeholder")
        private let imageFor = NSSelectorFromString("CGImageForImageDescriptor:")
        private let initColor = NSSelectorFromString("initWithCGColor:")

        private init?() {
            _ = dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_NOW)
            _ = dlopen("/System/Library/PrivateFrameworks/IconFoundation.framework/IconFoundation", RTLD_NOW)
            guard let icon = NSClassFromString("ISBundleIcon") as? NSObject.Type,
                  let descriptor = NSClassFromString("ISImageDescriptor") as? NSObject.Type,
                  icon.instancesRespond(to: initBundle),
                  icon.instancesRespond(to: imageFor),
                  descriptor.instancesRespond(to: initDescriptor),
                  descriptor.instancesRespond(to: setAppearance),
                  descriptor.instancesRespond(to: setVariant)
            else { return nil }
            iconClass = icon
            descriptorClass = descriptor
            let color = NSClassFromString("IFColor") as? NSObject.Type
            colorClass = color?.instancesRespond(to: initColor) == true ? color : nil
        }

        /// Not serialised. Every call builds its own icon and descriptor and
        /// this object holds nothing that changes, and IconServices draws
        /// for the Dock and Finder from many threads at once. A process-wide
        /// lock here queued every droplet icon Droppy draws behind every
        /// other: thirty Settings icons took 2.1 s one at a time against
        /// 1.2 s four at a time when `iconservicesagent` had to composite
        /// them, and 663 ms against 59 ms when it had them already. The
        /// caller bounds how many run at once (Droppy's
        /// `DropletIconRenderPipeline` runs two).
        func render(bundleURL: URL, style: DroppyIconStyle, canvas: Int) -> CGImage? {
            autoreleasepool { () -> CGImage? in
                guard let allocatedIcon = iconClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
                      // `init` returns its object retained.
                      let icon = allocatedIcon.perform(initBundle, with: bundleURL as NSURL)?.takeRetainedValue() as? NSObject,
                      let allocatedDescriptor = descriptorClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
                      let initImp = class_getMethodImplementation(descriptorClass, initDescriptor)
                else { return nil }

                typealias InitDescriptor = @convention(c) (AnyObject, Selector, CGSize, CGFloat) -> Unmanaged<AnyObject>?
                let side = CGFloat(canvas)
                guard let descriptor = unsafeBitCast(initImp, to: InitDescriptor.self)(
                    allocatedDescriptor, initDescriptor, CGSize(width: side, height: side), 1
                )?.takeRetainedValue() as? NSObject else { return nil }

                typealias SetInteger = @convention(c) (AnyObject, Selector, Int) -> Void
                guard let appearanceImp = class_getMethodImplementation(descriptorClass, setAppearance),
                      let variantImp = class_getMethodImplementation(descriptorClass, setVariant)
                else { return nil }
                unsafeBitCast(appearanceImp, to: SetInteger.self)(descriptor, setAppearance, style.appearance == .dark ? 1 : 0)
                let variant: Int
                switch style.variant {
                case .default: variant = 0
                case .tinted: variant = 2
                case .clear: variant = 3
                }
                unsafeBitCast(variantImp, to: SetInteger.self)(descriptor, setVariant, variant)

                if style.variant == .tinted,
                   let tint = style.tint,
                   let colorClass,
                   descriptor.responds(to: setTint),
                   let allocatedColor = colorClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
                   let color = allocatedColor.perform(initColor, with: tint.nsColor.cgColor)?.takeRetainedValue() {
                    _ = descriptor.perform(setTint, with: color)
                }

                if icon.responds(to: prepare) {
                    _ = icon.perform(prepare, with: descriptor)
                }
                if icon.responds(to: imageObjectFor),
                   let imageObject = icon.perform(imageObjectFor, with: descriptor)?.takeUnretainedValue() as? NSObject,
                   imageObject.responds(to: isPlaceholderSelector),
                   let placeholderImp = class_getMethodImplementation(type(of: imageObject), isPlaceholderSelector) {
                    typealias GetBool = @convention(c) (AnyObject, Selector) -> ObjCBool
                    if unsafeBitCast(placeholderImp, to: GetBool.self)(imageObject, isPlaceholderSelector).boolValue {
                        return nil
                    }
                }
                guard let imageImp = class_getMethodImplementation(type(of: icon), imageFor) else { return nil }
                typealias ImageFor = @convention(c) (AnyObject, Selector, AnyObject) -> Unmanaged<CGImage>?
                return unsafeBitCast(imageImp, to: ImageFor.self)(icon, imageFor, descriptor)?.takeUnretainedValue()
            }
        }
    }
}
