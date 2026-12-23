import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import ImageIO
import Observation
import PDFKit
import UniformTypeIdentifiers
@preconcurrency import Vision
import DroppyKit

// MARK: - Global shortcuts

/// A persisted keyboard chord used by Vela's library and imported shortcuts.
struct VelaSavedShortcut: Codable, Equatable {
    var keyCode: Int
    var modifiers: UInt
    var doubleTapModifierKeyCode: Int?
    var mouseButton: Int?

    var isDoubleTap: Bool { doubleTapModifierKeyCode != nil }

    init(keyCode: Int, modifiers: UInt, doubleTapModifierKeyCode: Int? = nil, mouseButton: Int? = nil) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.doubleTapModifierKeyCode = doubleTapModifierKeyCode
        self.mouseButton = mouseButton
    }

    var hotKeyChord: VelaSavedShortcut { self }
    var description: String {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        var value = ""
        if flags.contains(.control) { value += "⌃" }
        if flags.contains(.option) { value += "⌥" }
        if flags.contains(.shift) { value += "⇧" }
        if flags.contains(.command) { value += "⌘" }
        value += keyCode == 49 ? "Space" : AllieKeyCode.string(for: UInt16(clamping: keyCode))
        return value
    }
}

enum AllieKeyCode {
    private static let labels: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "Esc", 71: "Clear",
        115: "Home", 116: "Page Up", 117: "Forward Delete", 119: "End", 121: "Page Down",
        123: "←", 124: "→", 125: "↓", 126: "↑"
    ]

    static func string(for code: UInt16) -> String {
        if let label = labels[code] { return label }
        if let character = keyCharacters[code] { return character.uppercased() }
        return "Key \(code)"
    }

    static func isModifierKey(code: UInt16) -> Bool {
        [54, 55, 56, 57, 58, 59, 60, 61, 62, 63].contains(code)
    }

    private static let keyCharacters: [UInt16: String] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v",
        11: "b", 12: "q", 13: "w", 14: "e", 15: "r", 16: "y", 17: "t", 18: "1", 19: "2",
        20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
        29: "0", 30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 37: "l", 38: "j",
        39: "'", 40: "k", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "n", 46: "m", 47: ".",
        50: "`", 65: ".", 67: "*", 69: "+", 75: "/", 76: "↩", 78: "-"
    ]
}

@MainActor
final class AllieGlobalHotKey {
    private let id = "vela.runtime.\(UUID().uuidString)"
    private var isValid = true

    init(keyCode: Int, modifiers: UInt, enableIOHIDFallback: Bool = false,
         block: @escaping @MainActor @Sendable () -> Void) {
        let chord = DropletKeyboardShortcut(keyCode: UInt16(clamping: keyCode), modifiers: modifiers)
        AllieShortcutCenter.shared.registerBuiltIn(
            id: id,
            title: "Vela action",
            subtitle: "Temporary Vela shortcut",
            symbol: "command",
            defaultShortcut: chord,
            handler: block
        )
        _ = enableIOHIDFallback // AllieShortcutCenter is the sole Carbon shortcut owner.
    }

    func invalidate() {
        guard isValid else { return }
        isValid = false
        AllieShortcutCenter.shared.unregisterBuiltIn(id: id)
    }

    static func isChordTaken(_ chord: VelaSavedShortcut) -> Bool {
        let candidate = DropletKeyboardShortcut(keyCode: UInt16(clamping: chord.keyCode), modifiers: chord.modifiers)
        return AllieShortcutCenter.shared.entries.contains { $0.shortcut == candidate }
    }

    static func suppressTriggers(keyCode: Int, modifiers: UInt, for duration: TimeInterval = 0.25) {
        AllieShortcutCenter.shared.suppressTriggers(keyCode: keyCode, modifiers: modifiers, for: duration)
    }
}

typealias GlobalHotKey = AllieGlobalHotKey
typealias SavedShortcut = VelaSavedShortcut

// MARK: - macOS permissions and haptics

enum AlliePermissionRequestContext { case userInitiated }

@MainActor
final class AlliePermissionManager {
    static let shared = AlliePermissionManager()
    private init() {}

    var isInputMonitoringUndetermined: Bool { !CGPreflightListenEventAccess() }

    @discardableResult
    func requestAccessibility(context: AlliePermissionRequestContext) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func openAccessibilitySettings() {
        openPrivacyPane("Privacy_Accessibility")
    }

    func openInputMonitoringSettings() {
        openPrivacyPane("Privacy_ListenEvent")
    }

    @discardableResult
    func requestInputMonitoring() -> Bool { CGRequestListenEventAccess() }

    private func openPrivacyPane(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}

typealias PermissionManager = AlliePermissionManager

enum AllieHaptics {
    static func tap() { perform(.levelChange) }
    static func select() { perform(.alignment) }
    static func copy() { perform(.generic) }
    static func expand() { perform(.alignment) }
    static func toggle() { perform(.levelChange) }
    static func sliderTick() { perform(.alignment) }
    static func error() { perform(.generic) }
    static func delete() { perform(.generic) }

    private static func perform(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        Task { @MainActor in
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        }
    }
}

typealias HapticFeedback = AllieHaptics

// MARK: - Window accessibility

struct AllieWindowReference: Hashable, @unchecked Sendable {
    let pid: pid_t
    let element: AXUIElement

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.pid == rhs.pid && CFEqual(lhs.element, rhs.element) }
    func hash(into hasher: inout Hasher) { hasher.combine(pid); hasher.combine(CFHash(element)) }
}

struct AllieWindowInfo: Sendable {
    let window: AllieWindowReference
    let title: String
    let frame: CGRect
    let isMinimized: Bool
    let isFullScreen: Bool
}

/// The single Accessibility owner used for window management and other
/// Allie features that inspect another app's UI.
enum AllieWindowAccessibility {
    static let messagingTimeout: Float = 0.25

    static func application(_ pid: pid_t) -> AXUIElement { AXUIElementCreateApplication(pid) }

    static func element(_ source: AXUIElement?, _ attribute: String) -> AXUIElement? {
        guard let source, let value = copy(source, attribute),
              CFGetTypeID(value as CFTypeRef) == AXUIElementGetTypeID() else { return nil }
        return value as! AXUIElement
    }

    static func string(_ source: AXUIElement?, _ attribute: String) -> String? {
        copy(source, attribute) as? String
    }

    static func windows(of pid: pid_t) -> [AllieWindowReference] {
        let app = application(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        guard let elements = copy(app, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        return elements.map { AXUIElementSetMessagingTimeout($0, messagingTimeout); return AllieWindowReference(pid: pid, element: $0) }
    }

    static func focusedWindow(of pid: pid_t) -> AllieWindowReference? {
        let app = application(pid)
        guard let window = element(app, kAXFocusedWindowAttribute) else { return nil }
        return AllieWindowReference(pid: pid, element: window)
    }

    static func info(_ window: AllieWindowReference) -> AllieWindowInfo? {
        guard let frame = frame(of: window.element) else { return nil }
        return AllieWindowInfo(window: window, title: string(window.element, kAXTitleAttribute) ?? "",
                               frame: frame, isMinimized: isMinimized(window), isFullScreen: isFullScreen(window.element))
    }

    static func isMinimized(_ window: AllieWindowReference) -> Bool {
        (copy(window.element, kAXMinimizedAttribute) as? Bool) ?? false
    }

    static func isStandard(_ window: AllieWindowReference) -> Bool {
        string(window.element, kAXRoleAttribute) == kAXWindowRole
    }

    static func raise(_ window: AllieWindowReference) {
        _ = AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        _ = AXUIElementSetAttributeValue(window.element, kAXMainAttribute as CFString, kCFBooleanTrue)
    }

    static func setMinimized(_ window: AllieWindowReference, _ minimized: Bool) {
        _ = AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString,
                                         (minimized ? kCFBooleanTrue : kCFBooleanFalse))
    }

    static func isFullScreen(_ element: AXUIElement) -> Bool {
        (copy(element, "AXFullScreen") as? Bool) ?? false
    }

    static func setFullScreen(_ window: AllieWindowReference, _ fullScreen: Bool) {
        _ = AXUIElementSetAttributeValue(window.element, "AXFullScreen" as CFString,
                                         (fullScreen ? kCFBooleanTrue : kCFBooleanFalse))
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        guard let rawPosition = copy(element, kAXPositionAttribute),
              let rawSize = copy(element, kAXSizeAttribute),
              CFGetTypeID(rawPosition as CFTypeRef) == AXValueGetTypeID(),
              CFGetTypeID(rawSize as CFTypeRef) == AXValueGetTypeID() else { return nil }
        let position = rawPosition as! AXValue
        let size = rawSize as! AXValue
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &point), AXValueGetValue(size, .cgSize, &dimensions),
              dimensions.width > 0, dimensions.height > 0 else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    static func setFrame(_ frame: CGRect, of window: AllieWindowReference) {
        let size = CGSize(width: max(frame.width, 1), height: max(frame.height, 1))
        setSize(size, of: window.element)
        setPosition(frame.origin, of: window)
    }

    static func setPosition(_ point: CGPoint, of window: AllieWindowReference) {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        _ = AXUIElementSetAttributeValue(window.element, kAXPositionAttribute as CFString, value)
    }

    private static func setSize(_ size: CGSize, of element: AXUIElement) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        _ = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
    }

    private static func copy(_ element: AXUIElement?, _ attribute: String) -> CFTypeRef? {
        guard let element else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }
}

typealias WindowSnapEngine = AllieWindowAccessibility
typealias WindowSnapWindow = AllieWindowReference
typealias WindowSnapWindowInfo = AllieWindowInfo

// MARK: - OCR

enum OCRRecognitionOptions: Sendable { case userPreferred }
enum OCRHistorySource: String, Codable, Sendable { case thunderstorm }

struct OCRExtraction: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var plainText: String
    var createdAt: Date
    var source: OCRHistorySource?
    var sourceName: String?

    init(id: UUID = UUID(), plainText: String, createdAt: Date = .now,
         source: OCRHistorySource? = nil, sourceName: String? = nil) {
        self.id = id
        self.plainText = plainText
        self.createdAt = createdAt
        self.source = source
        self.sourceName = sourceName
    }
}

enum AllieOCRError: LocalizedError {
    case unsupportedFileType, unreadableImage, unreadablePDF
    var errorDescription: String? {
        switch self {
        case .unsupportedFileType: "This file type cannot be read by Allie's text recognition service."
        case .unreadableImage: "Allie could not read image data from this file."
        case .unreadablePDF: "Allie could not open this PDF."
        }
    }
}

/// Vision OCR used by Vela and available to other Allie features.
actor AllieOCRService {
    static let shared = AllieOCRService()
    private init() {}

    func extractText(from url: URL) async throws -> String {
        try await extractResult(from: url, options: .userPreferred).plainText
    }

    func extractResult(from url: URL, options: OCRRecognitionOptions) async throws -> OCRExtraction {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
            ?? UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .pdf) == true { return try extractPDF(url) }
        guard type?.conforms(to: .image) == true else { throw AllieOCRError.unsupportedFileType }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return try await extractResult(fromImageData: data, options: options)
    }

    func extractResult(fromImageData data: Data, options: OCRRecognitionOptions) async throws -> OCRExtraction {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw AllieOCRError.unreadableImage }
        return OCRExtraction(plainText: try recognize(image, options: options))
    }

    private func extractPDF(_ url: URL) throws -> OCRExtraction {
        guard let document = PDFDocument(url: url) else { throw AllieOCRError.unreadablePDF }
        var pages: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            if let embedded = page.string?.trimmingCharacters(in: .whitespacesAndNewlines), !embedded.isEmpty {
                pages.append(embedded)
                continue
            }
            let bounds = page.bounds(for: .mediaBox)
            let scale = min(2, 3600 / max(max(bounds.width, bounds.height), 1))
            let thumbnail = page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
            guard let image = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            pages.append(try recognize(image, options: .userPreferred))
        }
        return OCRExtraction(plainText: pages.enumerated().map { "--- Page \($0.offset + 1) ---\n\n\($0.element)" }.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func recognize(_ image: CGImage, options: OCRRecognitionOptions) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

typealias OCRService = AllieOCRService

@MainActor
@Observable
final class AllieOCRHistoryStore {
    static let shared = AllieOCRHistoryStore()
    private(set) var items: [OCRExtraction] = []
    private let url: URL
    private let limit = 500

    private init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Allie/OCR", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("history.json")
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode([OCRExtraction].self, from: data) {
            items = Array(saved.prefix(limit))
        }
    }

    func record(_ extraction: OCRExtraction, source: OCRHistorySource, sourceName: String) {
        let saved = OCRExtraction(id: extraction.id, plainText: extraction.plainText,
                                  createdAt: extraction.createdAt, source: source, sourceName: sourceName)
        items.removeAll { $0.id == saved.id }
        items.insert(saved, at: 0)
        if items.count > limit { items.removeLast(items.count - limit) }
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: url, options: .atomic)
    }

    func remove(_ item: OCRExtraction) {
        items.removeAll { $0.id == item.id }
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

typealias OCRHistoryStore = AllieOCRHistoryStore
